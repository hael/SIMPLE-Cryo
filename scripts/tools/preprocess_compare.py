#!/usr/bin/env python3
"""Compare SIMPLE movie products from standalone preprocessing directories.

Two directories give a table of differences. --identity also asks for the same bytes, --thread-identity asks
for them from two thread counts, --within holds a candidate against a base run and the tolerances of a baseline
file, and --spread writes that file from runs of the base at several seeds.
"""
import argparse
import csv
import filecmp
from functools import lru_cache
from itertools import combinations, product
import json
import math
from pathlib import Path
from statistics import median
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))  # An isolated interpreter (-I) leaves the folder out.
from preprocess_bench import read_list


# Where a movie's motion is compared: fractions of the native field, from its first sample to its last, less a half.
GRID = tuple(product((-.5, -.25, 0., .25, .5), repeat=2))
EXPORT_TOL = .001  # Pixel of the model's own grid, for the independent refit of stored offsets only.
LATTICE_PIXELS = 8  # The side of a cell of the lattice two micrographs are averaged onto, in nominal pixels.
EDGE_CELLS = 4      # The cells from the border of the common field that are its edge; the others are its interior.
REGIONS = ('in', 'edge')
LATTICE = tuple('intg_{}_{}'.format(name, region) for region in REGIONS
                for name in ('mean', 'norm', 'lag1x', 'lag2x', 'lag1y', 'lag2y'))
PRODUCTS = ('.mmodel', '.star', '_ctf.txt', '_intg.mrc', '_ctf_estimate_diag.jpg', '_thumb.jpg')
DEFOCI = ('mean_um', 'astig_cos_um', 'astig_sin_um', 'major_grid_um', 'minor_grid_um')
# Field: (floor, cap). A floor is what two correct implementations may differ by; a tolerance above the cap says
# little. Shifts in the micrograph's nominal pixels, defoci in microns, the phase in radians, the frame weights
# over their mean, intg_rms over the first micrograph's standard deviation, ctfres in Fourier shells of the
# spectrum's box. The fields of LATTICE compare two micrographs on the lattice, the interior and the edge apart:
# the means over the first one's deviation, the ratio of the deviations less one, and the correlations of a cell
# with its first and second neighbour along each axis.
LATTICE_BOUNDS = {'mean': (.0005, .01), 'norm': (.006, .05), 'lag': (.013, .1)}
BOUNDS = {
    **dict.fromkeys(('drift_px', 'local_px', 'local_rms_px', 'export_px', 'export_rms_px', 'total_px',
                     'total_rms_px', 'raw_patch_px'), (.05, .2)),
    **dict.fromkeys(DEFOCI, (.001, .02)),
    'phase_rad': (.05, .5), 'weights': (.05, .5), 'intg_rms': (.13, .5), 'ctfres': (1., 3.),
    'ctfcc': (.01, .1), 'icefrac': (.01, .1),
    **{field: LATTICE_BOUNDS[field.split('_')[1].rstrip('xy12')] for field in LATTICE}}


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
def anchored_basis(n, ref, coords, points):
    temporal = [(t, t*t, t*t*t) for t in ((i + 1 - ref)/n for i in range(n))]
    patches = [space(x, y) for x, y in coords]
    return (orthogonalize(temporal, temporal),
            orthogonalize(patches, patches + [space(x, y) for x, y in points]))


def anchored_refit(n, ref, coords, offsets, points=GRID):
    """Fit the separable space/time basis independently of SIMPLE's SVD and evaluate the fit at points, which
    like coords are in the polynomial's own coordinates."""
    if not 1 <= ref <= n or len(offsets) != n * len(coords):
        raise ValueError('invalid motion reference or offset count')
    (qt, pt), (qs, ps) = anchored_basis(n, ref, coords, points)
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


@lru_cache(maxsize=8)
def basis(n, coords, points):
    # Include the intercept in the orthogonalization, then project it out.
    time = [(1., t, t*t, t*t*t) for t in (i/n for i in range(n))]
    patches = [space(x, y) for x, y in coords]
    qt = orthogonalize(time, time)[0][1:]
    ps = orthogonalize(patches, patches + [space(x, y) for x, y in points])[1]
    return qt, ps


def refit(n, ref, coords, offsets, points=GRID):
    """Fit the two axes together, with one offset per patch and a common rejection mask, and evaluate the fit at
    points, which like coords are in the polynomial's own coordinates. A shift is left out by its length in the
    pixels of the offsets: movie pixels in file version 2, in which SIMPLE judges it on every grid, and the scaled
    pixels of the builds that wrote version 1."""
    count = n * len(coords)
    if not 1 <= ref <= n or len(offsets) != 2 or any(len(row) != count for row in offsets):
        raise ValueError('invalid motion reference or offset count')
    if any(any(row[::n]) for row in offsets):
        raise ValueError('saved offsets must be relative to frame one')
    qt, ps = basis(n, coords, points)
    inputs = [[row[i:i+n] for i in range(0, count, n)] for row in offsets]
    frames = list(range(n))
    keep = [frames] * len(coords)
    for _ in range(20):
        # Compress each patch to the three time columns and two targets, centred on the retained frames.
        gram = [[0.] * 18 for _ in range(18)]
        rhs = [[0.] * 18 for _ in range(2)]
        for p, use in enumerate(keep):
            if not use:
                continue
            columns = []
            for col in qt:
                avg = math.fsum(col[i] for i in use) / len(use)
                columns.append([col[i] - avg for i in use])
            for j, a in enumerate(columns):
                for k, b in enumerate(columns):
                    scale = dot(a, b)
                    for u, x in enumerate(ps[p]):
                        row = gram[6*j+u]
                        for v, y in enumerate(ps[p]):
                            row[6*k+v] += x*y*scale
                for data, r in zip(inputs, rhs):
                    val = dot(a, (data[p][i] for i in use))
                    for u, x in enumerate(ps[p]):
                        r[6*j+u] += x*val
        # Solve by QR in the orthonormal basis of the complete grid.
        ident = [[float(i == j) for j in range(18)] for i in range(18)]
        q, inv_r = orthogonalize(gram, ident)
        fields, errors = [], []
        for data, r in zip(inputs, rhs):
            z = [dot(col, r) for col in q]
            c = [dot(row, z) for row in inv_r]
            fitted, residual = [], []
            for p, loc in enumerate(ps):
                a, b, d = [dot(loc, c[k:k+6]) for k in (0, 6, 12)]
                y = [a*u + b*v + d*w for u, v, w in zip(*qt)]
                if p < len(coords):
                    e = [u-v for u, v in zip(data[p], y)]
                    use = keep[p] or frames
                    avg = math.fsum(e[i] for i in use) / len(use)
                    residual.extend(v-avg for v in e)
                else:
                    fitted.append(y)
            fields.append(fitted)
            errors.append(residual)
        lengths = [math.hypot(u, v) for u, v in zip(*errors)]
        cutoff = 4 * max(.01, median(lengths)/1.17741)
        mask = [[i for i in frames if lengths[p*n+i] <= cutoff] for p in range(len(coords))]
        if mask == keep:
            break
        keep = mask

    def at(frame):
        return [[v-y[frame-1] for y in axis for v in y] for axis in fields]

    return at(1), at(ref), [math.sqrt(dot(e, e) / count) for e in errors]


def checked_refit(n, ref, coords, offsets, saved, points=GRID):
    """The format has no fit version. Verify the same rule for both axes before using its live field."""
    first, live, residuals = refit(n, ref, coords, offsets, points)
    if max_delta(saved, first[0] + first[1]) < EXPORT_TOL:
        return live[0] + live[1], residuals
    # Archived baselines used each patch's measurement in the reference frame as its origin.
    old = [anchored_refit(n, 1, coords, axis, points)[0] for axis in offsets]
    if max_delta(saved, old[0] + old[1]) >= EXPORT_TOL:
        raise ValueError('stored polynomial disagrees with frame-one refit')
    live, residuals = zip(*(anchored_refit(n, ref, coords, axis, points) for axis in offsets))
    return live[0] + live[1], residuals


def exported(n, coeff, points=GRID):
    values = []
    for point in points:
        a, b, c = [dot(coeff[k::3], space(*point)) for k in range(3)]
        values.extend(t*(a + t*(b + t*c)) for t in range(n))
    return values


def max_delta(a, b):
    if len(a) != len(b):
        raise ValueError('different sample counts')
    return max(abs(x-y) for x, y in zip(a, b))


def rms_delta(a, b):
    if len(a) != len(b):
        raise ValueError('different sample counts')
    return math.sqrt(math.fsum((x-y)**2 for x, y in zip(a, b)) / len(a))


def model(path, motion, nominal):
    """Read file version 1 or 2 of simple_motion_model, model version 0, checking sizes before unpacking. The
    shifts come back in the micrograph's nominal pixels of nominal Angstrom, the fields at the fractions GRID of
    the native field, whatever pixels and coordinates the file holds them in."""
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

    version, terms = take('ii')
    if version not in (1, 2) or terms != 0:
        raise ValueError('unsupported motion model version')
    names = []
    for _ in range(3):
        length, = take('i')
        if not 0 <= length <= len(data) - pos:
            raise ValueError('invalid motion model string')
        names.append(data[pos:pos+length].decode())
        pos += length
    if version == 1:
        # Scaled pixels and a polynomial over the scaled array, on which the micrograph is delivered. A scaled
        # pixel is the native one times the sizes' ratio of its axis; a native position is a scaled one times
        # that ratio, both counted from the first sample, so GRID is stretched into the array's coordinates.
        pixel, sx, sy, _, x, y, _ = take('fiifiif')
        native, grid, shape = (sx, sy), (x, y), (x, y)
        if min(pixel, nominal) <= 0 or min(native + shape) < 2:
            raise ValueError('invalid sampling or size')
        pitch = tuple(pixel * a / b for a, b in zip(native, shape))
        unit = tuple(p / nominal for p in pitch)
        stretch = tuple((a - 1) * b / (a * (b - 1)) for a, b in zip(native, shape))
        points = tuple(((u + .5) * stretch[0] - .5, (v + .5) * stretch[1] - .5) for u, v in GRID)
        extent = (x - 1, y - 1)
    else:
        # Native pixels and a polynomial over the native field. The micrograph is the output of a crop of the
        # padded frame, trimmed: its pixel is the native one times the padded size over the output size.
        pixel, sx, sy, px, py, ox, oy, mx, my, _, _, _ = take('fiiiiiiiiiif')
        native, grid, shape = (sx, sy), (ox, oy), (mx, my)
        if (min(pixel, nominal) <= 0 or min(native + shape) < 2 or px < sx or py < sy or mx > ox or my > oy):
            raise ValueError('invalid sampling or size')
        pitch = (pixel * px / ox, pixel * py / oy)
        unit = (pixel / nominal, pixel / nominal)
        points = GRID
        extent = (sx - 1, sy - 1)
    n, total = take('ii')
    dose = take('5f')
    _, _, ref = take('ffi')
    dw, eer, accepted, fraction, upsampling = take('BBBii')
    if (Path(names[0]).name != motion['movie'] or n != int(motion['frames']) or
            motion['output size' if 'output size' in motion else 'scaled size'] != '{} x {}'.format(*grid) or
            not 1 <= ref <= n or motion['patch model accepted'] not in ('T', 'F') or
            accepted != int(motion['patch model accepted'] == 'T')):
        raise ValueError('model and BENCH disagree on movie, frames, grid or patch acceptance')
    drift = take('{}f'.format(2*n))
    drift = [v * unit[i // n] for i, v in enumerate(drift)]
    weights = take('{}f'.format(n))
    # version 1 holds the patches' size in scaled pixels after their counts
    count, nx, ny = take('5i')[:3] if version == 1 else take('3i')
    if count != nx * ny or min(count, nx, ny) < 0 or (accepted and not count):
        raise ValueError('invalid patch geometry')
    mean_weight = math.fsum(weights) / n
    if mean_weight <= 0:
        raise ValueError('frame weights without a positive mean')
    values = dict(drift_px=drift, weights=[w/mean_weight for w in weights])
    local = [0.] * (2*n*len(GRID))
    saved = local.copy()
    residuals = [0., 0.]
    raw = []
    if count:
        # the patches' bounds, whole pixels in version 1 and positions in version 2, then their centres
        take('{}{}'.format(4*count, 'i' if version == 1 else 'f'))
        xy = take('{}f'.format(2*count))
        coords = tuple(((u-1)/extent[0]-.5, (v-1)/extent[1]-.5) for u, v in zip(xy[:count], xy[count:]))
        coeff = take('36d')
        offsets = [take('{}f'.format(n*count)) for _ in range(2)]
        if accepted:
            raw = [v * unit[axis] for axis in range(2) for v in offsets[axis]]
            stored = exported(n, coeff[:18], points) + exported(n, coeff[18:], points)
            live, residuals = checked_refit(n, ref, coords, offsets, stored, points)
            half = len(live) // 2
            local = [v * unit[i // half] for i, v in enumerate(live)]
            saved = [v * unit[i // half] for i, v in enumerate(stored)]
            residuals = [r * u for r, u in zip(residuals, unit)]
    defects, = take('i')
    if defects < 0 or pos + 8*defects != len(data):
        raise ValueError('invalid motion model trailer')
    total_field = [v + drift[i % n + n*(i//(n*len(GRID)))] for i, v in enumerate(local)]
    values.update(local_px=local, export_px=saved, total_px=total_field,
                  refit_x_px=[residuals[0]], refit_y_px=[residuals[1]])
    # What was acquired and asked for. The sizes of the correction and the pixels the file is in say how the
    # movie was represented, and two runs may differ in them.
    acquired = (tuple(names), pixel, sx, sy, n, total, dose, ref, dw, eer, fraction, upsampling)
    # The patches' size in pixels follows from the grid of the run and is no decision.
    decision = 'accepted={} patches={}x{} searched={}'.format(
        motion['patch model accepted'], nx, ny, motion['patches searched'])
    return acquired, shape, pitch, decision, values, raw


def document(path):
    """A SIMPLE text document of one line as its keys and values."""
    return dict(token.split('=', 1) for token in path.read_text().split())


def ctf_values(doc, name, shape, box):
    if (Path(doc['forctf']).name != name + '_forctf.mrc' or
            (float(doc['xdim']), float(doc['ydim'])) != shape):
        raise ValueError('inconsistent CTF document')
    x, y = float(doc['dfx']), float(doc['dfy'])
    swap = x < y
    twice = 2 * math.radians(float(doc['angast']))
    # The difference of the defoci as a vector at twice the angle: the same for both orders of the axes, and an
    # angle at no astigmatism weighs nothing.
    values = dict(mean_um=[(x + y) / 2], astig_cos_um=[(x - y) * math.cos(twice)],
                  astig_sin_um=[(x - y) * math.sin(twice)], phase_rad=[float(doc['phshift']) % math.tau])
    if float(doc['ctfres']) <= 0:
        raise ValueError('nonpositive ctfres')
    values['ctfres'] = [box * float(doc['smpd']) / float(doc['ctfres'])]
    for key in ('icefrac', 'ctfcc'):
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


def plane(stream, shape):
    """Leave a SIMPLE float32 MRC file of one plane of this shape at its first pixel."""
    header = struct.unpack('<256i', stream.read(1024))
    if header[:4] != shape + (1, 2) or header[23] < 0:
        raise ValueError('expected a matching little-endian float32 micrograph')
    stream.seek(header[23], 1)


def pixels(a, b, shape):
    """Compare a pair of SIMPLE float32 MRC planes with bounded storage: the largest and the RMS difference, and
    the first plane's standard deviation."""
    count = shape[0] * shape[1]
    peak = squared = total = power = 0.
    with a.open('rb') as first, b.open('rb') as second:
        for stream in (first, second):
            plane(stream, shape)
        for start in range(0, count, 65536):
            size = min(count - start, 65536)
            block = struct.Struct('<{}f'.format(size))
            x, y = (block.unpack(s.read(block.size)) for s in (first, second))
            diff = [abs(u-v) for u, v in zip(x, y)]
            squared += math.fsum(d*d for d in diff)
            peak = max(peak, max(diff))
            total += math.fsum(x)
            power += math.fsum(u*u for u in x)
    if not math.isfinite(squared) or not math.isfinite(power):
        raise ValueError('nonfinite pixels')
    return peak, math.sqrt(squared/count), math.sqrt(max(power/count - (total/count)**2, 0.))


def spans(count, pitch, low, cell, cells):
    """Along one axis, for every cell of the lattice: the first and the last pixel it reaches, the shares of
    those two that lie in it, and the reciprocal of its width in pixels. Pixel i is the interval from i - 1/2
    to i + 1/2 times the pitch; the lattice starts at low and its cells are cell wide, both in Angstrom."""
    result = []
    for k in range(cells):
        a, b = ((low + edge*cell) / pitch + .5 for edge in (k, k + 1))
        if a < -1e-6 or b > count + 1e-6:
            raise ValueError('a cell of the lattice outside the micrograph')
        a, b = max(a, 0.), min(b, float(count))
        first, last = int(a), min(int(math.ceil(b)) - 1, count - 1)
        result.append((first, last, first + 1 - a, b - last, 1 / (b - a)))
    return result


@lru_cache(maxsize=32)
def lattice(path, shape, pitch, low, cell, cells):
    """A micrograph averaged by area onto a lattice of physical cells, as rows of cell means. Averaging by area
    is no band-limited mapping: what it leaves of the finest detail depends on where a cell's borders fall
    between the pixels, so the statistics of two samplings of one image agree to the floors only."""
    across = spans(shape[0], pitch[0], low[0], cell, cells[0])
    shares = [[] for _ in range(shape[1])]
    for k, (first, last, head, tail, scale) in enumerate(spans(shape[1], pitch[1], low[1], cell, cells[1])):
        if first == last:
            shares[first].append((k, 1.))
            continue
        shares[first].append((k, head * scale))
        shares[last].append((k, tail * scale))
        for j in range(first + 1, last):
            shares[j].append((k, scale))
    rows = [[0.] * cells[0] for _ in range(cells[1])]
    block = struct.Struct('<{}f'.format(shape[0]))
    with path.open('rb') as stream:
        plane(stream, shape)
        for share in shares:
            row = block.unpack(stream.read(block.size))
            if not share:
                continue
            means = [row[first] if first == last else
                     (head * row[first] + math.fsum(row[first+1:last]) + tail * row[last]) * scale
                     for first, last, head, tail, scale in across]
            for k, weight in share:
                rows[k] = [x + weight * y for x, y in zip(rows[k], means)]
    if not all(math.isfinite(v) for row in rows for v in row):
        raise ValueError('nonfinite pixels')
    return regions(rows)


def regions(rows):
    """The interior of a lattice and its edge, each as its mean, its deviation and the correlations of a cell
    with the first and the second neighbour along x and along y, both cells in the region."""
    nx, ny = len(rows[0]), len(rows)
    if min(nx, ny) < 2*EDGE_CELLS + 3:
        raise ValueError('the micrographs are too small for the lattice')

    def interior(i, j):
        return EDGE_CELLS <= i < nx - EDGE_CELLS and EDGE_CELLS <= j < ny - EDGE_CELLS

    result = {}
    for region in REGIONS:
        chosen = [[interior(i, j) == (region == 'in') for i in range(nx)] for j in range(ny)]
        values = [rows[j][i] for j in range(ny) for i in range(nx) if chosen[j][i]]
        mean = math.fsum(values) / len(values)
        variance = math.fsum((v - mean)**2 for v in values) / len(values)
        if variance <= 0:
            raise ValueError('constant micrograph on the lattice')
        entry = [mean, math.sqrt(variance)]
        for dx, dy in ((1, 0), (2, 0), (0, 1), (0, 2)):
            pairs = [(rows[j][i] - mean) * (rows[j+dy][i+dx] - mean) for j in range(ny - dy)
                     for i in range(nx - dx) if chosen[j][i] and chosen[j+dy][i+dx]]
            entry.append(math.fsum(pairs) / len(pairs) / variance)
        result[region] = entry
    return result


def on_lattice(a, b):
    """Two micrographs of one field, of any two sizes, compared on one lattice over what they have in common.
    The first sample of both is the same place, and a pixel reaches half its pitch to either side."""
    cell = LATTICE_PIXELS * a['nominal']
    low = tuple(-min(p, q) / 2 for p, q in zip(a['pitch'], b['pitch']))
    high = [min((m['shape'][axis] - .5) * m['pitch'][axis] for m in (a, b)) for axis in range(2)]
    cells = tuple(int((h - l) / cell + 1e-9) for h, l in zip(high, low))
    if min(cells) < 1:
        raise ValueError('the micrographs are too small for the lattice')
    first, second = (lattice(m['folder'] / (m['name'] + '_intg.mrc'), m['shape'], m['pitch'], low, cell, cells)
                     for m in (a, b))
    row = {}
    for region in REGIONS:
        (mean, deviation, *lags), (other, spread, *others) = first[region], second[region]
        row['intg_mean_' + region] = abs(other - mean) / deviation
        row['intg_norm_' + region] = abs(spread / deviation - 1)
        for name, x, y in zip(('lag1x', 'lag2x', 'lag1y', 'lag2y'), lags, others):
            row['intg_{}_{}'.format(name, region)] = abs(x - y)
    return row


def read_run(folder):
    """The thread count of one output directory and its movies, in input order, with what a comparison needs."""
    context, _, motion, ctf, _ = read_list(folder / 'BENCH')
    movies = []
    for (record, _), (fit, _) in zip(motion, ctf):
        name = Path(record['movie']).stem
        doc = document(folder / (name + '_ctf.txt'))
        # the micrograph's nominal sampling is the one its CTF was fitted with
        nominal = float(doc['smpd'])
        acquired, shape, pitch, decision, values, raw = model(folder / (name + '.mmodel'), record, nominal)
        sampling, ctf_fit = ctf_values(doc, name, shape, int(fit['spectrum size']))
        values.update(ctf_fit)
        movies.append(dict(movie=record['movie'], folder=folder, name=name, inputs=(acquired, sampling),
                           shape=shape, pitch=pitch, nominal=nominal, decision=decision, values=values, raw=raw))
    return int(context['threads']), movies


def differences(a, b, identity=False):
    """One movie of two runs. raw_patch_px is None where the two have no accepted patch grid in common, and
    intg_max and intg_rms where the micrographs have two sizes: the fields of LATTICE compare those. drift_px is
    taken over the frames that have a weight in either run; a frame without one enters no sum, and the largest
    difference over such frames is drift_idle_px, None where every frame has a weight."""
    if a['movie'] != b['movie']:
        raise ValueError('movie lists differ')
    if a['inputs'] != b['inputs']:
        raise ValueError('model metadata or microscope settings differ for ' + a['name'])
    same = a['decision'] == b['decision']
    row = dict(movie=a['movie'], same_patch_decision=same,
               raw_patch_px=max_delta(a['raw'], b['raw']) if a['raw'] and same else None)
    for key, values in a['values'].items():
        delta = max_delta(values, b['values'][key])
        if key == 'phase_rad':
            delta = min(delta, math.tau - delta)
        row[key] = delta
        if key in ('local_px', 'export_px', 'total_px'):
            row[key.replace('_px', '_rms_px')] = rms_delta(values, b['values'][key])
    live = [u > 0 or v > 0 for u, v in zip(a['values']['weights'], b['values']['weights'])]
    gaps = [abs(u - v) for u, v in zip(a['values']['drift_px'], b['values']['drift_px'])]
    row['drift_px'] = max((gap for i, gap in enumerate(gaps) if live[i % len(live)]), default=0.)
    row['drift_idle_px'] = max((gap for i, gap in enumerate(gaps) if not live[i % len(live)]), default=None)
    files = [m['folder'] / (m['name'] + '_intg.mrc') for m in (a, b)]
    row['intg_max'] = row['intg_rms'] = None
    if a['shape'] == b['shape']:
        row['intg_max'], rms, deviation = pixels(*files, a['shape'])
        if deviation <= 0:
            raise ValueError('constant micrograph ' + str(files[0]))
        row['intg_rms'] = rms / deviation
    row.update(on_lattice(a, b))
    if identity:
        row['changed_products'] = ' '.join(s for s in PRODUCTS if not filecmp.cmp(
            a['folder'] / (a['name'] + s), b['folder'] / (b['name'] + s), shallow=False))
    return row


def compare(first, second, identity=False, threads=False):
    """Rows of differences, a movie each. With threads the two runs must come from different thread counts."""
    (n, a), (m, b) = (read_run(folder) for folder in (first, second))
    if threads and n == m:
        raise ValueError('thread identity needs two different thread counts')
    if len(a) != len(b):
        raise ValueError('movie lists differ')
    return [differences(x, y, identity) for x, y in zip(a, b)]


def spread(folders):
    """The baseline of every movie from runs of the base at several seeds: for each field the largest difference
    between two runs, the patch decisions the movie showed and its poorest ctfres in shells."""
    runs = [read_run(folder)[1] for folder in folders]
    if len(runs) < 2 or len({len(run) for run in runs}) != 1:
        raise ValueError('a spread needs two or more runs of one list')
    movies = {}
    for seeds in zip(*runs):
        widths = {}
        for a, b in combinations(seeds, 2):
            for field, value in differences(a, b).items():
                if field in BOUNDS and value is not None:
                    widths[field] = max(widths.get(field, 0.), value)
        movies[seeds[0]['movie']] = dict(decisions=sorted({m['decision'] for m in seeds}),
                                         poorest_ctfres=min(m['values']['ctfres'][0] for m in seeds),
                                         spread=widths)
    return dict(bounds={field: list(pair) for field, pair in BOUNDS.items()}, movies=movies)


def within(baseline, base, candidate):
    """A candidate against the base at the same seed and each movie's baseline: a row for every field, with its
    tolerance, the larger of the field's floor and twice the movie's spread, marked wide above the cap. Both CTFs
    are fitted at the asked sampling. Where the two micrographs' own pixels differ, by e along an axis, the defocus
    fitted along that axis differs by 2 e D for a defocus D: the tolerance of a field in microns is wider by
    2 D (|ex| + |ey|), the row's allowance, which is zero for two micrographs of one pitch."""
    if baseline['bounds'] != {field: list(pair) for field, pair in BOUNDS.items()}:
        raise ValueError('the baseline holds other fields, floors or caps than this reader')
    (_, a), (_, b) = read_run(base), read_run(candidate)
    if len(a) != len(b):
        raise ValueError('movie lists differ')
    for movie in sorted(set(baseline['movies']) - {m['movie'] for m in a}):
        yield dict(movie=movie, field='movie', verdict='not in the runs')
    for first, second in zip(a, b):
        row = differences(first, second)
        frozen = baseline['movies'].get(row['movie'])
        if frozen is None:
            yield dict(movie=row['movie'], field='movie', verdict='no baseline')
            continue
        yield dict(movie=row['movie'], field='patch_decision', value=second['decision'],
                   verdict='ok' if second['decision'] in frozen['decisions'] else 'not in the baseline')
        # Resolution is held one way: no poorer than the poorest the base showed.
        row['ctfres'] = frozen['poorest_ctfres'] - second['values']['ctfres'][0]
        sized = first['shape'] == second['shape']
        yield dict(movie=row['movie'], field='intg_max', value=row['intg_max'] if sized else 'n/a',
                   verdict='reported' if sized else 'n/a')
        if row['drift_idle_px'] is not None:
            yield dict(movie=row['movie'], field='drift_idle_px', value=row['drift_idle_px'], verdict='reported')
        strain = sum(abs(q / p - 1) for p, q in zip(first['pitch'], second['pitch']))
        allowance = 2 * abs(first['values']['mean_um'][0]) * strain
        for field, (floor, cap) in BOUNDS.items():
            value, width = row[field], frozen['spread'].get(field)
            out = dict(movie=row['movie'], field=field, value=value)
            if value is None:
                # Another grid than the base's, one the baseline holds, or no accepted grid: no patch to pair.
                # Micrographs of two sizes: no pixels to pair, and the lattice judges them.
                out.update(value='n/a', verdict='n/a')
            elif width is None:
                out['verdict'] = 'no baseline'
            else:
                tolerance = max(floor, 2 * width)
                out['mark'] = 'wide' if tolerance > cap else ''
                if field in DEFOCI and allowance > 0:
                    tolerance += allowance
                    out['allowance'] = allowance
                out.update(tolerance=tolerance, verdict='ok' if value <= tolerance else 'outside')
                # Micrographs of one size are judged pixel by pixel, and their lattice is listed beside that.
                if field in LATTICE and sized:
                    out['verdict'] = 'reported'
            yield out


def write(rows):
    writer = csv.DictWriter(sys.stdout, fieldnames=list(rows[0]), lineterminator='\n')
    writer.writeheader()
    writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--identity', action='store_true', help='require six byte-identical products per movie')
    mode.add_argument('--thread-identity', action='store_true',
                      help='require them of two runs of one build and seed at different thread counts')
    mode.add_argument('--within', type=Path, metavar='FILE',
                      help='hold the second run to the first, the base, by the tolerances of this baseline')
    mode.add_argument('--spread', type=Path, metavar='FILE',
                      help='write the baseline from runs of the base at two or more seeds')
    parser.add_argument('run', nargs='+', type=Path, help='output directory of a standalone preprocessing list')
    args = parser.parse_args()
    if not args.spread and len(args.run) != 2:
        parser.error('expected two runs')
    try:
        if args.spread:
            args.spread.write_text(json.dumps(spread(args.run), indent=1) + '\n')
            return 0
        if args.within:
            rows = list(within(json.loads(args.within.read_text()), *args.run))
            fields = ('movie', 'field', 'value', 'tolerance', 'allowance', 'mark', 'verdict')
            write([{key: row.get(key, '') for key in fields} for row in rows])
            return 0 if all(row['verdict'] in ('ok', 'n/a', 'reported') for row in rows) else 1
        rows = compare(*args.run, args.identity or args.thread_identity, args.thread_identity)
    except (KeyError, ValueError, TypeError, AttributeError, OSError, struct.error, OverflowError) as exc:
        parser.error(str(exc))
    for row in rows:
        for field in ('raw_patch_px', 'drift_idle_px', 'intg_max', 'intg_rms'):
            if row[field] is None:
                row[field] = 'n/a'
    write(rows)
    return 0 if all(row['same_patch_decision'] and not row.get('changed_products') for row in rows) else 1


if __name__ == '__main__':
    sys.exit(main())
