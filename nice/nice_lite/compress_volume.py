"""Prepare compact MRC volumes for the NICE Mol* viewer."""

import tempfile
from pathlib import Path

import mrcfile
import numpy as np
from django.http import FileResponse, HttpResponse, JsonResponse
from django.utils.cache import patch_cache_control


VOLUME_BROWSER_CACHE_SECONDS = 86400


def volume_cache_version(path):
    """Identify the current source file for a versioned browser URL."""
    try:
        stat = Path(path).stat()
    except OSError:
        return None
    return f'{stat.st_mtime_ns}-{stat.st_size}'


def to_int8(data, minimum, maximum):
    values = np.abs(data) if np.iscomplexobj(data) else data
    values = np.asarray(values, dtype=np.float64)
    finite = np.isfinite(values)
    result = np.zeros(values.shape, dtype=np.int8)
    if not finite.any():
        return result

    if not np.isfinite(minimum) or not np.isfinite(maximum) or maximum <= minimum:
        minimum, maximum = values[finite].min(), values[finite].max()
    if maximum > minimum:
        scaled = np.clip((values[finite] - minimum) / (maximum - minimum), 0, 1)
        result[finite] = np.rint(scaled * 255 - 128).astype(np.int8)
    return result


def spherical_mask(shape):
    center = (np.array(shape) - 1) / 2
    radius = min(shape) / 2
    z, y, x = np.ogrid[:shape[0], :shape[1], :shape[2]]
    return ((z - center[0]) ** 2
            + (y - center[1]) ** 2
            + (x - center[2]) ** 2 <= radius ** 2)


def density_statistics_response(path, requested_version=None):
    """Population statistics of finite source voxels, before display masking and quantization."""
    version = volume_cache_version(path)
    count, mean, squared_deviation = 0, 0.0, 0.0
    with mrcfile.mmap(path) as volume:
        voxels = volume.data.reshape(-1)
        # Merge block moments so the temporary float64 arrays stay bounded on large maps.
        for start in range(0, voxels.size, 1024 * 1024):
            block = voxels[start:start + 1024 * 1024]
            if np.iscomplexobj(block):
                block = np.abs(block)
            finite = block[np.isfinite(block)].astype(np.float64, copy=False)
            if not finite.size:
                continue
            block_mean = float(finite.mean())
            delta = block_mean - mean
            total = count + finite.size
            squared_deviation += float(finite.var()) * finite.size + delta**2 * count * finite.size / total
            mean += delta * finite.size / total
            count = total
    if volume_cache_version(path) != version or (requested_version and requested_version != version):
        return HttpResponse(status=409)
    response = JsonResponse({"mean": mean if count else None,
                             "sigma": (squared_deviation / count)**0.5 if count else None})
    if version and version == requested_version:
        patch_cache_control(response, private=True, max_age=VOLUME_BROWSER_CACHE_SECONDS)
    else:
        patch_cache_control(response, private=True, no_store=True)
    return response


def compressed_volume_response(input_file, requested_version=None):
    """Convert a map to a gzip MRC response without keeping a copy."""
    source_version = volume_cache_version(input_file)
    with mrcfile.open(input_file) as source:
        mask = spherical_mask(source.data.shape)
        output_data = np.full(source.data.shape, -128, dtype=np.int8)
        # Viewer metadata uses these same source-header density bounds.
        output_data[mask] = to_int8(
            source.data[mask], float(source.header.dmin), float(source.header.dmax),
        )
        header = source.header.copy()

    with tempfile.TemporaryDirectory() as directory:
        output_path = Path(directory) / 'volume.mrc.gz'
        with mrcfile.new(output_path, compression='gzip') as output:
            output.set_data(output_data)
            for field in (
                'nxstart', 'nystart', 'nzstart', 'mx', 'my', 'mz',
                'cella', 'cellb', 'mapc', 'mapr', 'maps', 'ispg', 'origin',
            ):
                output.header[field] = header[field]
        compressed_data = output_path.read_bytes()

    response = HttpResponse(compressed_data, content_type='application/octet-stream')
    response['Content-Encoding'] = 'gzip'
    response['X-Content-Type-Options'] = 'nosniff'
    cache_version_matches = (
        source_version is not None
        and requested_version == source_version
        and volume_cache_version(input_file) == source_version
    )
    if cache_version_matches:
        patch_cache_control(response, private=True, max_age=VOLUME_BROWSER_CACHE_SECONDS,
                            no_transform=True)
    else:
        patch_cache_control(response, private=True, no_store=True, no_transform=True)
    return response

def associated_mask_response(volume_path):
    """Serve a same-grid sibling mask associated with this authorized map."""
    volume = Path(volume_path)
    stem = volume.stem
    for suffix in ('_unfil', '_pproc', '_even', '_odd'):
        stem = stem.removesuffix(suffix)
    mask = volume.with_name(stem + '_mask' + volume.suffix)
    return _registered_overlay_response(volume, mask, "Mask")


def local_resolution_response(volume_path):
    """Resolve only SIMPLE's same-state Å map beside an already authorized volume."""
    volume = Path(volume_path)
    # nu_filt3D appends the suffix to outvol; reconstruction jobs also emit
    # <state>_nu_filt.mrc and <state>_nu_locres.mrc as sibling products.
    stems = (volume.stem, volume.stem.removesuffix("_nu_filt"))
    for stem in dict.fromkeys(stems):
        candidate = volume.with_name(stem + "_nu_locres" + volume.suffix)
        if candidate.is_file() and not candidate.is_symlink():
            return _registered_overlay_response(volume, candidate, "Local resolution")
    return HttpResponse("No matching SIMPLE local-resolution map.", status=404)


def _registered_overlay_response(volume, path, label):
    if path == volume or path.is_symlink() or not path.is_file():
        return HttpResponse(f"No associated {label.lower()} for this reconstruction.", status=404)
    with mrcfile.mmap(volume) as density, mrcfile.mmap(path) as overlay:
        for field in ('nx', 'ny', 'nz', 'mapc', 'mapr', 'maps', 'nxstart', 'nystart',
                      'nzstart', 'mx', 'my', 'mz', 'cella', 'cellb', 'origin'):
            a, b = density.header[field], overlay.header[field]
            if a.dtype.names:
                matches = all(np.isclose(a[k], b[k], rtol=1e-6, atol=1e-5) for k in a.dtype.names)
            else:
                matches = a == b
            if not matches:
                return HttpResponse(f"{label} and reconstruction grids differ.", status=409)
    return FileResponse(path.open('rb'), content_type='application/octet-stream')
