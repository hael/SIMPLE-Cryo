#!/usr/bin/env python3
"""Compare one-thread SIMPLE movie products from two standalone preprocessing directories."""
import argparse
import csv
import filecmp
from functools import lru_cache
from itertools import product
import math
from pathlib import Path
import struct
import sys

from preprocess_bench import read_list


GRID = tuple(product((-.5, -.25, 0., .25, .5), repeat=2))
EXPORT_TOL = .001  # Scaled pixel, for the independent refit of stored offsets only.


def dot(a, b):
    return math.fsum(x * y for x, y in zip(a, b))


def space(x, y):
    return (1., x, x*x, y, y*y, x*y)


def orthogonalize(rows, targets):
    """Modified Gram-Schmidt, applying each column operation at the evaluation points too."""
    columns, points = [], []
    for u, v in zip(zip(*rows), zip(*targets)):
        for q, z in zip(columns, points):
            projection = dot(u, q)
            u = [x - projection*y for x, y in zip(u, q)]
            v = [x - projection*y for x, y in zip(v, z)]
        norm = math.sqrt(dot(u, u))
        if norm < 1e-10:
            raise ValueError('rank-deficient motion fit')
        columns.append([x/norm for x in u])
        points.append([x/norm for x in v])
    return columns, list(zip(*points))


@lru_cache(maxsize=8)
def basis(n, ref, coords):
    temporal = [(t, t*t, t*t*t) for t in ((i + 1 - ref)/n for i in range(n))]
    patches = [space(x, y) for x, y in coords]
    return (orthogonalize(temporal, temporal),
            orthogonalize(patches, patches + [space(x, y) for x, y in GRID]))


def refit(n, ref, coords, offsets):
    """Fit the separable space/time basis independently of SIMPLE's SVD."""
    if not 1 <= ref <= n or len(offsets) != n * len(coords):
        raise ValueError('invalid motion reference or offset count')
    (qt, pt), (qs, ps) = basis(n, ref, coords)
    rows = [offsets[i:i+n] for i in range(0, len(offsets), n)]
    if any(row[0] != 0 for row in rows):
        raise ValueError('saved offsets must be relative to frame one')
    targets = [[v - row[ref-1] for v in row] for row in rows]
    temporal = [[dot(row, col) for row in targets] for col in qt]
    coeff = [[dot(a, b) for a in qs] for b in temporal]
    fits = []
    for loc in ps:
        t = [dot(loc, col) for col in coeff]
        fits.append([dot(k, t) for k in pt])
    residual = math.fsum((a-b)**2 for r, s in zip(targets, fits) for a, b in zip(r, s))
    return [v for row in fits[len(coords):] for v in row], math.sqrt(residual/len(offsets))


def exported(n, coeff):
    values = []
    for point in GRID:
        a, b, c = [dot(coeff[k::3], space(*point)) for k in range(3)]
        values.extend(t*(a + t*(b + t*c)) for t in range(n))
    return values


def max_delta(a, b):
    if len(a) != len(b):
        raise ValueError('different sample counts')
    return max(abs(x-y) for x, y in zip(a, b))


def model(path, motion):
    """Read file/model version 1/0 of simple_motion_model, checking sizes before unpacking."""
    data = path.read_bytes()
    pos = 0

    def take(fmt):
        nonlocal pos
        size = struct.calcsize('<' + fmt)
        if pos + size > len(data):
            raise ValueError('truncated motion model')
        result = struct.unpack_from('<' + fmt, data, pos)
        pos += size
        if any(isinstance(v, float) and not math.isfinite(v) for v in result):
            raise ValueError('nonfinite motion model')
        return result

    if take('ii') != (1, 0):
        raise ValueError('unsupported motion model version')
    names = []
    for _ in range(3):
        length, = take('i')
        if not 0 <= length <= len(data) - pos:
            raise ValueError('invalid motion model string')
        names.append(data[pos:pos+length].decode())
        pos += length
    pixel, sx, sy, sampling, x, y, binning = take('fiifiif')
    n, total = take('ii')
    dose = take('5f')
    _, _, ref = take('ffi')
    dw, eer, accepted, fraction, upsampling = take('BBBii')
    if (Path(names[0]).name != motion['movie'] or n != int(motion['frames']) or
            motion['scaled size'] != '{} x {}'.format(x, y) or min(x, y) < 2 or
            not 1 <= ref <= n or motion['patch model accepted'] not in ('T', 'F') or
            accepted != int(motion['patch model accepted'] == 'T')):
        raise ValueError('model and BENCH disagree on movie, frames, grid or patch acceptance')
    drift = take('{}f'.format(2*n))
    weights = take('{}f'.format(n))
    count, nx, ny, bx, by = take('5i')
    if count != nx * ny or min(count, nx, ny) < 0 or (accepted and not count):
        raise ValueError('invalid patch geometry')
    values = dict(drift_px=drift, weights=weights)
    local = [0.] * (2*n*len(GRID))
    saved = local.copy()
    residuals = [0., 0.]
    raw = []
    if count:
        take('{}i'.format(4*count))
        xy = take('{}f'.format(2*count))
        coords = tuple(((u-1)/(x-1)-.5, (v-1)/(y-1)-.5) for u, v in zip(xy[:count], xy[count:]))
        coeff = take('36d')
        for axis in range(2):
            offsets = take('{}f'.format(n*count))
            if not accepted:
                continue
            raw.extend(offsets)
            stored = exported(n, coeff[axis*18:(axis+1)*18])
            first, _ = refit(n, 1, coords, offsets)
            if max_delta(stored, first) >= EXPORT_TOL:
                raise ValueError('stored polynomial disagrees with frame-one refit')
            live, residuals[axis] = refit(n, ref, coords, offsets)
            start = axis * len(live)
            local[start:start+len(live)] = live
            saved[start:start+len(live)] = stored
    defects, = take('i')
    if defects < 0 or pos + 8*defects != len(data):
        raise ValueError('invalid motion model trailer')
    total_field = [v + drift[i % n + n*(i//(n*len(GRID)))] for i, v in enumerate(local)]
    values.update(local_px=local, export_px=saved, total_px=total_field,
                  refit_x_px=[residuals[0]], refit_y_px=[residuals[1]])
    geometry = (tuple(names), pixel, sx, sy, sampling, x, y, binning, n, total,
                dose, ref, dw, eer, fraction, upsampling)
    return geometry, (x, y), (accepted, nx, ny, bx, by, motion['patches searched']), values, raw


def ctf_values(path, name, shape):
    doc = dict(token.split('=', 1) for token in path.read_text().split())
    if (Path(doc['forctf']).name != name + '_forctf.mrc' or
            (float(doc['xdim']), float(doc['ydim'])) != shape):
        raise ValueError('inconsistent CTF document')
    x, y = float(doc['dfx']), float(doc['dfy'])
    swap = x < y
    values = dict(major_um=[max(x, y)], minor_um=[min(x, y)],
                  angle_deg=[(float(doc['angast']) + 90*swap) % 180],
                  phase_rad=[float(doc['phshift']) % math.tau])
    for key in ('icefrac', 'ctfres', 'ctfcc'):
        values[key] = [float(doc[key])]
    for key, axis in zip(('major_grid_um', 'minor_grid_um'), 'yx' if swap else 'xy'):
        coefs = [float(doc['p' + axis + str(i)]) for i in range(1, 11)]
        values[key] = [dot(coefs, (1, u, u*u, u**3, v, v*v, v**3, u*v, u*v*v, u*u*v))
                       for u, v in GRID]
    if not all(math.isfinite(v) for v in (x, y)):
        raise ValueError('nonfinite defocus')
    if not all(math.isfinite(v) for group in values.values() for v in group):
        raise ValueError('nonfinite CTF result')
    settings = tuple(float(doc[k]) for k in ('smpd', 'kv', 'cs', 'fraca'))
    if not all(math.isfinite(v) for v in settings):
        raise ValueError('nonfinite microscope settings')
    return settings, values


def pixels(a, b, shape):
    """Compare a pair of SIMPLE float32 MRC planes with bounded storage."""
    count = shape[0] * shape[1]
    peak = squared = 0.
    with a.open('rb') as first, b.open('rb') as second:
        for stream in (first, second):
            header = struct.unpack('<256i', stream.read(1024))
            if header[:4] != shape + (1, 2) or header[23] < 0:
                raise ValueError('expected a matching little-endian float32 micrograph')
            stream.seek(header[23], 1)
        for start in range(0, count, 65536):
            size = min(count - start, 65536)
            block = struct.Struct('<{}f'.format(size))
            x, y = (block.unpack(s.read(block.size)) for s in (first, second))
            diff = [abs(u-v) for u, v in zip(x, y)]
            squared += math.fsum(d*d for d in diff)
            peak = max(peak, max(diff))
    if not math.isfinite(squared):
        raise ValueError('nonfinite pixels')
    return peak, math.sqrt(squared/count)


def compare(first, second, identity=False):
    lists = []
    for folder in (first, second):
        context, _, motion, _, _ = read_list(folder / 'BENCH')
        if int(context['threads']) != 1:
            raise ValueError('use one thread for scientific comparisons')
        lists.append([m for m, _ in motion])
    if [m['movie'] for m in lists[0]] != [m['movie'] for m in lists[1]]:
        raise ValueError('movie lists differ')
    for pair in zip(*lists):
        name = Path(pair[0]['movie']).stem
        inputs, decisions, outputs, files, raw = [], [], [], [], []
        for folder, motion in zip((first, second), pair):
            geometry, shape, decision, metrics, offsets = model(folder / (name + '.mmodel'), motion)
            raw.append(offsets)
            sampling, ctf = ctf_values(folder / (name + '_ctf.txt'), name, shape)
            inputs.append((geometry, sampling))
            decisions.append(decision)
            metrics.update(ctf)
            outputs.append(metrics)
            files.append(folder / (name + '_intg.mrc'))
        if inputs[0] != inputs[1]:
            raise ValueError('model metadata or microscope settings differ for ' + name)
        row = dict(movie=pair[0]['movie'], same_patch_decision=decisions[0] == decisions[1])
        row['raw_patch_px'] = max_delta(*raw) if raw[0] and decisions[0] == decisions[1] else ''
        for key, values in outputs[0].items():
            delta = max_delta(values, outputs[1][key])
            if key in ('angle_deg', 'phase_rad'):
                delta = min(delta, (180 if key == 'angle_deg' else math.tau) - delta)
            row[key] = delta
        row['intg_max'], row['intg_rms'] = pixels(*files, shape)
        if identity:
            suffixes = ('.mmodel', '.star', '_ctf.txt', '_intg.mrc', '_ctf_estimate_diag.jpg', '_thumb.jpg')
            row['changed_products'] = ' '.join(s for s in suffixes if not filecmp.cmp(
                first / (name + s), second / (name + s), shallow=False))
        yield row


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--identity', action='store_true', help='require six byte-identical products per movie')
    parser.add_argument('first', type=Path)
    parser.add_argument('second', type=Path)
    args = parser.parse_args()
    try:
        rows = list(compare(args.first, args.second, args.identity))
    except (KeyError, ValueError, OSError, struct.error, OverflowError) as exc:
        parser.error(str(exc))
    writer = csv.DictWriter(sys.stdout, fieldnames=list(rows[0]), lineterminator='\n')
    writer.writeheader()
    writer.writerows(rows)
    return 0 if all(row['same_patch_decision'] and not row.get('changed_products') for row in rows) else 1


if __name__ == '__main__':
    sys.exit(main())
