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


GRID = tuple(product((-.5, -.25, 0., .25, .5), repeat=2))
EXPORT_TOL = .001  # Scaled pixel, for the independent refit of stored offsets only.
PRODUCTS = ('.mmodel', '.star', '_ctf.txt', '_intg.mrc', '_ctf_estimate_diag.jpg', '_thumb.jpg')
# Field: (floor, cap). A floor is what two correct implementations may differ by; a tolerance above the cap says
# little. Shifts in scaled pixels, defoci in microns, the phase in radians, the frame weights over their mean,
# intg_rms over the first micrograph's standard deviation, ctfres in Fourier shells of the spectrum's box.
BOUNDS = {
    **dict.fromkeys(('drift_px', 'local_px', 'local_rms_px', 'export_px', 'export_rms_px', 'total_px',
                     'total_rms_px', 'raw_patch_px'), (.05, .2)),
    **dict.fromkeys(('mean_um', 'astig_cos_um', 'astig_sin_um', 'major_grid_um', 'minor_grid_um'), (.001, .02)),
    'phase_rad': (.05, .5), 'weights': (.05, .5), 'intg_rms': (.13, .5), 'ctfres': (1., 3.),
    'ctfcc': (.01, .1), 'icefrac': (.01, .1)}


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
def anchored_basis(n, ref, coords):
    temporal = [(t, t*t, t*t*t) for t in ((i + 1 - ref)/n for i in range(n))]
    patches = [space(x, y) for x, y in coords]
    return (orthogonalize(temporal, temporal),
            orthogonalize(patches, patches + [space(x, y) for x, y in GRID]))


def anchored_refit(n, ref, coords, offsets):
    """Fit the separable space/time basis independently of SIMPLE's SVD."""
    if not 1 <= ref <= n or len(offsets) != n * len(coords):
        raise ValueError('invalid motion reference or offset count')
    (qt, pt), (qs, ps) = anchored_basis(n, ref, coords)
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
def basis(n, coords):
    # Include the intercept in the orthogonalization, then project it out.
    time = [(1., t, t*t, t*t*t) for t in (i/n for i in range(n))]
    patches = [space(x, y) for x, y in coords]
    qt = orthogonalize(time, time)[0][1:]
    ps = orthogonalize(patches, patches + [space(x, y) for x, y in GRID])[1]
    return qt, ps


def refit(n, ref, coords, offsets):
    """Fit the two axes together, with one offset per patch and a common rejection mask."""
    count = n * len(coords)
    if not 1 <= ref <= n or len(offsets) != 2 or any(len(row) != count for row in offsets):
        raise ValueError('invalid motion reference or offset count')
    if any(any(row[::n]) for row in offsets):
        raise ValueError('saved offsets must be relative to frame one')
    qt, ps = basis(n, coords)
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


def checked_refit(n, ref, coords, offsets, saved):
    """The format has no fit version. Verify the same rule for both axes before using its live field."""
    first, live, residuals = refit(n, ref, coords, offsets)
    if max_delta(saved, first[0] + first[1]) < EXPORT_TOL:
        return live[0] + live[1], residuals
    # Archived baselines used each patch's measurement in the reference frame as its origin.
    old = [anchored_refit(n, 1, coords, axis)[0] for axis in offsets]
    if max_delta(saved, old[0] + old[1]) >= EXPORT_TOL:
        raise ValueError('stored polynomial disagrees with frame-one refit')
    live, residuals = zip(*(anchored_refit(n, ref, coords, axis) for axis in offsets))
    return live[0] + live[1], residuals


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


def rms_delta(a, b):
    if len(a) != len(b):
        raise ValueError('different sample counts')
    return math.sqrt(math.fsum((x-y)**2 for x, y in zip(a, b)) / len(a))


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
    mean_weight = math.fsum(weights) / n
    if mean_weight <= 0:
        raise ValueError('frame weights without a positive mean')
    values = dict(drift_px=drift, weights=[w/mean_weight for w in weights])
    local = [0.] * (2*n*len(GRID))
    saved = local.copy()
    residuals = [0., 0.]
    raw = []
    if count:
        take('{}i'.format(4*count))
        xy = take('{}f'.format(2*count))
        coords = tuple(((u-1)/(x-1)-.5, (v-1)/(y-1)-.5) for u, v in zip(xy[:count], xy[count:]))
        coeff = take('36d')
        offsets = [take('{}f'.format(n*count)) for _ in range(2)]
        if accepted:
            raw = offsets[0] + offsets[1]
            saved = exported(n, coeff[:18]) + exported(n, coeff[18:])
            local, residuals = checked_refit(n, ref, coords, offsets, saved)
    defects, = take('i')
    if defects < 0 or pos + 8*defects != len(data):
        raise ValueError('invalid motion model trailer')
    total_field = [v + drift[i % n + n*(i//(n*len(GRID)))] for i, v in enumerate(local)]
    values.update(local_px=local, export_px=saved, total_px=total_field,
                  refit_x_px=[residuals[0]], refit_y_px=[residuals[1]])
    geometry = (tuple(names), pixel, sx, sy, sampling, x, y, binning, n, total,
                dose, ref, dw, eer, fraction, upsampling)
    decision = 'accepted={} patches={}x{} box={}x{} searched={}'.format(
        motion['patch model accepted'], nx, ny, bx, by, motion['patches searched'])
    return geometry, (x, y), decision, values, raw


def ctf_values(path, name, shape, box):
    doc = dict(token.split('=', 1) for token in path.read_text().split())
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


def pixels(a, b, shape):
    """Compare a pair of SIMPLE float32 MRC planes with bounded storage: the largest and the RMS difference, and
    the first plane's standard deviation."""
    count = shape[0] * shape[1]
    peak = squared = total = power = 0.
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
            total += math.fsum(x)
            power += math.fsum(u*u for u in x)
    if not math.isfinite(squared) or not math.isfinite(power):
        raise ValueError('nonfinite pixels')
    return peak, math.sqrt(squared/count), math.sqrt(max(power/count - (total/count)**2, 0.))


def read_run(folder):
    """The thread count of one output directory and its movies, in input order, with what a comparison needs."""
    context, _, motion, ctf, _ = read_list(folder / 'BENCH')
    movies = []
    for (record, _), (fit, _) in zip(motion, ctf):
        name = Path(record['movie']).stem
        geometry, shape, decision, values, raw = model(folder / (name + '.mmodel'), record)
        sampling, ctf_fit = ctf_values(folder / (name + '_ctf.txt'), name, shape, int(fit['spectrum size']))
        values.update(ctf_fit)
        movies.append(dict(movie=record['movie'], folder=folder, name=name, inputs=(geometry, sampling),
                           shape=shape, decision=decision, values=values, raw=raw))
    return int(context['threads']), movies


def differences(a, b, identity=False):
    """One movie of two runs. raw_patch_px is None where the two have no accepted patch grid in common."""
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
    files = [m['folder'] / (m['name'] + '_intg.mrc') for m in (a, b)]
    row['intg_max'], rms, deviation = pixels(*files, a['shape'])
    if deviation <= 0:
        raise ValueError('constant micrograph ' + str(files[0]))
    row['intg_rms'] = rms / deviation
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
    tolerance, the larger of the field's floor and twice the movie's spread, marked wide above the cap."""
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
        yield dict(movie=row['movie'], field='intg_max', value=row['intg_max'], verdict='reported')
        for field, (floor, cap) in BOUNDS.items():
            value, width = row[field], frozen['spread'].get(field)
            out = dict(movie=row['movie'], field=field, value=value)
            if value is None:
                # Another grid than the base's, one the baseline holds, or no accepted grid: no patch to pair.
                out.update(value='n/a', verdict='n/a')
            elif width is None:
                out['verdict'] = 'no baseline'
            else:
                tolerance = max(floor, 2 * width)
                out.update(tolerance=tolerance, mark='wide' if tolerance > cap else '',
                           verdict='ok' if value <= tolerance else 'outside')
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
            fields = ('movie', 'field', 'value', 'tolerance', 'mark', 'verdict')
            write([{key: row.get(key, '') for key in fields} for row in rows])
            return 0 if all(row['verdict'] in ('ok', 'n/a', 'reported') for row in rows) else 1
        rows = compare(*args.run, args.identity or args.thread_identity, args.thread_identity)
    except (KeyError, ValueError, TypeError, AttributeError, OSError, struct.error, OverflowError) as exc:
        parser.error(str(exc))
    for row in rows:
        if row['raw_patch_px'] is None:
            row['raw_patch_px'] = 'n/a'
    write(rows)
    return 0 if all(row['same_patch_decision'] and not row.get('changed_products') for row in rows) else 1


if __name__ == '__main__':
    sys.exit(main())
