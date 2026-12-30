"""Independent fixtures for the standalone preprocessing report and product checks."""
import contextlib
import io
import json
from itertools import product
import math
from pathlib import Path
import os
import struct
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import preprocess_bench as bench
import preprocess_compare as compare


FRAMES, SHAPE, GRID = 7, (6, 4), (3, 3)


def record(folder, family, context, times, threads=1, steps='PATCH SEARCH STEPS (s; parts of the patch search above)'):
    fields = lambda d: ''.join('{} {} : {}\n'.format(family.lower(), k, v) for k, v in d.items())
    text = ('*** BENCHMARK RECORD ***\nrecord family : ' + family +
            '\nrecord partition : 1\n*** BENCHMARK CONTEXT ***\n' +
            fields({'threads': threads, 'process pid': 23, **context}) +
            '*** TIMINGS (s) ***\n' +
            fields({'total time': 100, '% accounted for': 99, **times}) +
            '*** ' + steps + ' ***\n' + fields({'patch search': 111}))
    path = folder / (family + '_BENCH_PART1.txt')
    with path.open('a') as f:
        f.write(text)


def make_list(folder, movies=('one', 'two'), threads=1, searched=9, accepted='T', counted=True, **changes):
    """counted: the motion records hold the aligner's counts and the patch search's steps, as records written
    since the aligner counts do; without it they are the older layout, with thread-seconds after the timings."""
    count = len(movies)
    counts = {search + ' ' + name: 10*i + j for i, search in enumerate(bench.SEARCHES)
              for j, name in enumerate(bench.SEARCH_COUNTS) if (search, name) != ('patch', 'continuous iterations')}
    record(folder, 'PREPROCESS', {'exposures given': count, 'movies motion corrected': count,
           'micrographs CTF estimated': count, 'stream': 'F', 'peak RSS (bytes)': 3456}, {}, threads)
    for label in movies:
        record(folder, 'MOTION_CORRECT', {'movie': label + '.a.mrc', 'native size': '10 x 8',
               'scaled size': '{} x {}'.format(*SHAPE), 'frames': FRAMES, 'patches searched': searched,
               'patches': '3 x 3', 'patch continuous iterations': 15, 'patch model accepted': accepted,
               **(dict(counts, **{'native frames a batch': 2 + movies.index(label), 'transforms, native size': FRAMES,
                                  'transforms, scaled size': 2*FRAMES}) if counted else {})},
               {'setup': 1, 'header and dimensions': 1, 'frame allocation': 1, 'frame reading': 2,
                'EER decoding': 1, 'gain correction': 2, 'outlier curation': 1,
                'transform and crop': 4, 'frame shift': 5, 'frames to real space': 6,
                'patch search': 7, 'sum for the CTF': 2, 'dose weighting': 3, 'weighted sum': 4}, threads,
               **({} if counted else {'steps': 'THREAD-SECONDS'}))
        record(folder, 'CTF_ESTIMATE', {'micrograph': label + '.a_forctf.mrc', 'size': '{} x {}'.format(*SHAPE),
               'spectrum size': 512, 'grid scores': 200, 'continuous evaluations': 16,
               **({'lattice scores': 41, 'continuous rounds': 7 + movies.index(label), 'continuous fits on the bound': movies.index(label)}
                  if counted else {}), **changes}, {}, threads)


def make_run(folder, movies=('one', 'two'), threads=1, searched=9, drift=0., weights=None, speed=0., noise=0.,
             dfx=2., dfy=1., ctfres=4., phase=0.):
    """A list's output directory written from the documented layouts: a model whose patches all move by speed
    pixels a frame along x, a global drift of drift pixels a frame, a CTF document and a micrograph."""
    folder.mkdir()
    (folder / 'BENCH').mkdir()
    make_list(folder / 'BENCH', movies, threads, searched)
    count = GRID[0] * GRID[1]
    centres = ([1 + (SHAPE[0]-1) * (i % GRID[0]) / (GRID[0]-1) for i in range(count)] +
               [1 + (SHAPE[1]-1) * (i // GRID[0]) / (GRID[1]-1) for i in range(count)])
    for label in movies:
        name = label + '.a'
        data = struct.pack('<ii', 1, 0)
        for text in (name + '.mrc', 'gain.mrc', 'dose'):
            data += struct.pack('<i', len(text)) + text.encode()
        data += struct.pack('<fiifiif', 1., 10, 8, 1., SHAPE[0], SHAPE[1], 1.)
        data += struct.pack('<ii5fffiBBBii', FRAMES, FRAMES, 0., 0., 0., 0., 0., 0., 0., 1, 0, 0, 1, 0, 1)
        data += struct.pack('<{}f'.format(2*FRAMES), *[drift * i for i in range(FRAMES)] * 2)
        data += struct.pack('<{}f'.format(FRAMES), *(weights or [1/FRAMES] * FRAMES))
        data += struct.pack('<5i', count, GRID[0], GRID[1], 2, 2) + bytes(16 * count)
        data += struct.pack('<{}f'.format(2*count), *centres)
        data += struct.pack('<36d', speed, *[0.] * 35)
        data += struct.pack('<{}f'.format(FRAMES*count), *[speed * i for i in range(FRAMES)] * count)
        data += bytes(4 * FRAMES * count) + struct.pack('<i', 0)
        (folder / (name + '.mmodel')).write_bytes(data)
        terms = ['p{}{}={}'.format(axis, i, value if i == 1 else 0)
                 for axis, value in [('x', dfx), ('y', dfy)] for i in range(1, 11)]
        (folder / (name + '_ctf.txt')).write_text(
            'forctf={}_forctf.mrc xdim={} ydim={} smpd=2 kv=300 cs=2.7 fraca=.1 dfx={} dfy={} angast=30 '
            'phshift={} ctfcc=.3 ctfres={} icefrac=.1 '.format(name, SHAPE[0], SHAPE[1], dfx, dfy, phase, ctfres)
            + ' '.join(terms))
        plane = [(i % 5) + noise * (i % 2) for i in range(SHAPE[0] * SHAPE[1])]
        (folder / (name + '_intg.mrc')).write_bytes(
            struct.pack('<256i', SHAPE[0], SHAPE[1], 1, 2, *([0]*252)) + struct.pack('<24f', *plane))
        for suffix in ('.star', '_ctf_estimate_diag.jpg', '_thumb.jpg'):
            (folder / (name + suffix)).write_bytes(b'same bytes')
    return folder


class Benchmark(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)

    def make_list(self, **changes):
        make_list(self.folder, **changes)

    def test_totals_and_movie_order(self):
        self.make_list()
        row, = bench.summarize(self.folder)
        self.assertEqual([row[k] for k in ('input_s', 'shift_and_real_s', 'combined_sums_s',
                         'patch_search_s', 'worker_peak_rss_bytes')], [18, 22, 18, 14, 3456])
        self.assertEqual((row['ctf_grid_scores'], row['ctf_lattice_scores'],
                          row['ctf_continuous_evaluations']), (400, 82, 32))
        self.assertEqual((row['ctf_continuous_rounds'], row['ctf_continuous_fits_on_the_bound']), (15, 1))
        self.assertEqual(row['gpu_calls'], '')
        movies = list(bench.summarize(self.folder, True))
        self.assertEqual([m['movie'] for m in movies], ['one.a.mrc', 'two.a.mrc'])
        self.assertNotIn('worker_peak_rss_bytes', movies[0])

    def test_alignment_counts(self):
        """The aligner's counts are summed over a list's movies; a record written before it counted reads as
        before, with those cells blank; a count that is missing from one search or negative is refused."""
        self.make_list()
        row, = bench.summarize(self.folder)
        self.assertEqual([row[k] for k in ('global_discrete_iterations', 'global_continuous_rows_on_the_bound',
                         'patch_discrete_rounds', 'patch_continuous_solves_on_the_bound', 'patch_cont_iterations')],
                         [0, 16, 22, 34, 30])
        self.assertNotIn('patch_continuous_iterations', row)
        path = self.folder / 'MOTION_CORRECT_BENCH_PART1.txt'
        text = path.read_text()
        for field, change in [('patch discrete rounds', 'no counter'), ('patch discrete rounds : 11', 'patch discrete rounds : -1')]:
            with self.subTest(field=field):
                path.write_text(text.replace(field, change, 1))
                with self.assertRaises(ValueError):
                    bench.read_list(self.folder)
        for field, change in [('transforms, scaled size', 'no count'),
                              ('transforms, native size : {}'.format(FRAMES), 'transforms, native size : {}'.format(FRAMES + 1)),
                              ('transforms, scaled size : {}'.format(2*FRAMES), 'transforms, scaled size : 1')]:
            with self.subTest(field=field):
                path.write_text(text.replace(field, change, 1))
                with self.assertRaises(ValueError):
                    bench.read_list(self.folder)
        path.write_text(text)
        self.assertEqual([row[k] for k in ('native_transforms', 'scaled_transforms', 'frames_a_batch')],
                         [2*FRAMES, 4*FRAMES, 2])
        for old in self.folder.glob('*_BENCH_PART1.txt'):
            old.unlink()
        self.make_list(counted=False)
        row, = bench.summarize(self.folder)
        self.assertEqual((row['ctf_lattice_scores'], row['ctf_continuous_rounds'], row['ctf_continuous_fits_on_the_bound']),
                         ('', '', ''))
        self.assertEqual((row['patch_search_s'], row['patch_discrete_rounds'], row['patch_cont_iterations']), (14, '', 30))

    def test_bad_records(self):
        self.make_list()
        path = self.folder / 'CTF_ESTIMATE_BENCH_PART1.txt'
        text = path.read_text()
        for field, change in [('accounted for : 99', 'accounted for : 94'), ('total time : 100', 'total time : nan'),
                              ('process pid : 23', 'process pid : 2'), ('threads : 1', 'threads : 8'),
                              ('one.a_forctf', 'two.a_forctf'), ('6 x 4', '8 x 6'),
                              ('grid scores', 'no counter'), ('lattice scores : 41', 'lattice scores : -1'),
                              ('continuous rounds', 'no counter'),
                              ('fits on the bound : 0', 'fits on the bound : -1')]:
            with self.subTest(field=field):
                path.write_text(text.replace(field, change, 1))
                with self.assertRaises(ValueError):
                    bench.read_list(self.folder)
        path.write_text(text)
        (self.folder / 'CTF_ESTIMATE_BENCH_PART2.txt').touch()
        with self.assertRaises(ValueError):
            bench.read_list(self.folder)


class Products(unittest.TestCase):
    def test_motion_reference(self):
        n = 17
        coords = tuple((i/8, j/8) for i in range(-3, 4) for j in range(-2, 3))
        for ref in (1, 9, 13):
            def truth(point, i):
                x, y = point
                t = i + 1 - ref
                return (2+3*x+7*y*y)*t + (y-2*x*y)*t**2 + (.5*x*x-y)*t**3
            offsets = [truth(p, i) - truth(p, 0) for p in coords for i in range(n)]
            first, live, err = compare.refit(n, ref, coords, [offsets, offsets])
            expected = [truth(p, i) for p in compare.GRID for i in range(n)]
            for axis in range(2):
                self.assertLess(err[axis], 1.e-10)
                self.assertLess(compare.max_delta(live[axis], expected), 1.e-10)
                self.assertEqual(first[axis][::n], [0.] * len(compare.GRID))
        offsets[0] = 3
        with self.assertRaises(ValueError):
            compare.refit(n, 1, coords, [offsets, offsets])

    def test_motion_rejection(self):
        n, ref = 17, 9
        coords = tuple(product((-.4, 0., .4), repeat=2))
        # A bad measurement in the fixed frame. Only X is large, so Y tests the shared mask.
        def samples(error):
            return [i + (error if i == ref-1 else 0.) for _ in coords for i in range(n)]
        offsets = [samples(12.), samples(.025)]
        saved = list(range(n)) * (2 * len(compare.GRID))
        live, rms = compare.checked_refit(n, ref, coords, offsets, saved)
        expected = [i+1-ref for _ in range(2 * len(compare.GRID)) for i in range(n)]
        self.assertLess(compare.max_delta(live, expected), 1.e-10)
        for value, error in zip(rms, (12., .025)):
            self.assertAlmostEqual(value, error / math.sqrt(n))
        old = [compare.anchored_refit(n, 1, coords, axis)[0] for axis in offsets]
        legacy, _ = compare.checked_refit(n, 1, coords, offsets, old[0] + old[1])
        self.assertEqual(legacy, old[0] + old[1])
        with self.assertRaises(ValueError):
            compare.checked_refit(n, ref, coords, offsets, old[0] + saved[len(old[0]):])

    def test_pixels(self):
        with tempfile.TemporaryDirectory() as folder:
            a, b = Path(folder)/'a', Path(folder)/'b'
            header = struct.pack('<256i', 2, 2, 1, 2, *([0]*19 + [4] + [0]*232)) + b'EXTD'
            a.write_bytes(header + struct.pack('<4f', 1, 0, 0, 2))
            b.write_bytes(header + struct.pack('<4f', 1, 3, 0, -2))
            self.assertEqual(compare.pixels(a, b, (2, 2)), (4, 2.5, math.sqrt(11) / 4))
            b.write_bytes(header + struct.pack('<4f', 1, 3, math.nan, -2))
            with self.assertRaises(ValueError):
                compare.pixels(a, b, (2, 2))

    def test_ctf_axis_swap(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'test_ctf.txt'
            for x, y, angle in ((1, 2, 95), (2, 1, 5)):
                terms = ['p{}{}={}'.format(axis, i, value if i == 1 else 0)
                         for axis, value in [('x', x), ('y', y)] for i in range(1, 11)]
                path.write_text('forctf=test_forctf.mrc xdim=8 ydim=6 smpd=1 kv=300 cs=2.7 fraca=.1 '
                                'dfx={} dfy={} angast={} phshift=0 ctfcc=.3 ctfres=4 icefrac=.1 '.format(x, y, angle)
                                + ' '.join(terms))
                _, values = compare.ctf_values(path, 'test', (8, 6), 512)
                self.assertEqual(values['mean_um'], [1.5])
                self.assertAlmostEqual(values['astig_cos_um'][0], math.cos(math.radians(10)), 12)
                self.assertAlmostEqual(values['astig_sin_um'][0], math.sin(math.radians(10)), 12)
                self.assertEqual(values['ctfres'], [128])
                self.assertEqual(values['major_grid_um'], [2]*25)
                self.assertEqual(values['minor_grid_um'], [1]*25)


class Rules(unittest.TestCase):
    """The thread rule and the quality rule as exit statuses, each shown to fail on a planted fault."""
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.base = make_run(self.root / 'base')
        self.baseline = self.root / 'baseline.json'
        self.status('--spread', self.baseline, self.base, make_run(self.root / 'seed2'),
                    make_run(self.root / 'seed3'))

    def status(self, *words):
        """The exit status of the comparison and its table as rows."""
        out = io.StringIO()
        with mock.patch.object(sys, 'argv', ['preprocess_compare.py'] + [str(w) for w in words]), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            try:
                status = compare.main()
            except SystemExit as stop:
                status = stop.code
        lines = [line.split(',') for line in out.getvalue().splitlines()]
        return status, [dict(zip(lines[0], line)) for line in lines[1:]]

    def verdicts(self, name, **changes):
        status, rows = self.status('--within', self.baseline, self.base, make_run(self.root / name, **changes))
        return status, {(Path(row['movie']).stem, row['field']): row['verdict'] for row in rows}

    def test_within_passes_the_base(self):
        status, rows = self.status('--within', self.baseline, self.base, make_run(self.root / 'same'))
        self.assertEqual(status, 0)
        self.assertEqual({row['verdict'] for row in rows}, {'ok', 'reported'})
        self.assertEqual(len(rows), 2 * (2 + len(compare.BOUNDS)))
        drift, = [row for row in rows if (row['movie'], row['field']) == ('one.a.mrc', 'drift_px')]
        self.assertEqual((float(drift['tolerance']), drift['mark']), (.05, ''))

    def test_floors_and_caps(self):
        """The numbers two correct implementations may differ by, and those above which a tolerance says little."""
        shifts = ('drift_px', 'local_px', 'local_rms_px', 'export_px', 'export_rms_px', 'total_px', 'total_rms_px',
                  'raw_patch_px')
        defoci = ('mean_um', 'astig_cos_um', 'astig_sin_um', 'major_grid_um', 'minor_grid_um')
        expected = dict([(f, (.05, .2)) for f in shifts] + [(f, (.001, .02)) for f in defoci] +
                        [('phase_rad', (.05, .5)), ('weights', (.05, .5)), ('intg_rms', (.13, .5)),
                         ('ctfres', (1, 3)), ('ctfcc', (.01, .1)), ('icefrac', (.01, .1))])
        self.assertEqual(compare.BOUNDS, expected)
        frozen = json.loads(self.baseline.read_text())
        frozen['bounds']['weights'] = [5, 5]
        self.baseline.write_text(json.dumps(frozen))
        self.assertEqual(self.verdicts('same')[0], 2)

    def test_fields(self):
        """Weights over their mean, the micrograph's difference over its standard deviation, the phase modulo
        a turn, and the RMS of a shift beside its largest value."""
        status, verdicts = self.verdicts('scaled', weights=[2/FRAMES] * FRAMES)
        self.assertEqual((status, verdicts['one.a', 'weights']), (0, 'ok'))
        # A fifth of a grey level on every other pixel is 0.14 RMS, and a tenth of the plane's deviation of 1.41.
        self.assertEqual(self.verdicts('noisy', noise=.2)[1]['one.a', 'intg_rms'], 'ok')
        self.assertEqual(self.verdicts('noisier', noise=.4)[1]['one.a', 'intg_rms'], 'outside')
        self.assertEqual(self.verdicts('a turn', phase=math.tau - .01)[1]['one.a', 'phase_rad'], 'ok')
        self.assertEqual(self.verdicts('a tenth', phase=.1)[1]['one.a', 'phase_rad'], 'outside')
        _, rows = self.status('--within', self.baseline, self.base, make_run(self.root / 'moving', speed=.05))
        found = {row['field']: float(row['value']) for row in rows if row['movie'] == 'one.a.mrc' and row['tolerance']}
        self.assertAlmostEqual(found['local_px'], .05 * (FRAMES-1), 6)
        self.assertAlmostEqual(found['local_rms_px'], .05 * math.sqrt(sum(t*t for t in range(FRAMES)) / FRAMES / 2), 6)

    def test_no_spread_is_held_to_the_floor(self):
        """A field that did not move between the seeds is not let go: its floor holds it."""
        status, verdicts = self.verdicts('small', drift=.04/(FRAMES-1))
        self.assertEqual((status, verdicts['one.a', 'drift_px']), (0, 'ok'))
        status, verdicts = self.verdicts('large', drift=.06/(FRAMES-1))
        self.assertEqual((status, verdicts['one.a', 'drift_px'], verdicts['one.a', 'local_px']), (1, 'outside', 'ok'))

    def test_errors_both_thread_counts_share(self):
        """A wrong global drift under an unchanged local field, and two frame weights exchanged: the same bytes
        at two thread counts, so the thread rule passes them, and the quality rule refuses each."""
        weights = [(i + 1) / 28 for i in range(FRAMES)]
        weights[0], weights[6] = weights[6], weights[0]
        for name, fault, field in (('drift', dict(drift=.5), 'drift_px'), ('weights', dict(weights=weights), 'weights')):
            with self.subTest(fault=name):
                many = make_run(self.root / (name + '8'), threads=8, **fault)
                self.assertEqual(self.status('--thread-identity', make_run(self.root / (name + '1'), **fault), many)[0], 0)
                status, verdicts = self.verdicts(name, **fault)
                self.assertEqual((status, verdicts['two.a', field], verdicts['two.a', 'local_px']), (1, 'outside', 'ok'))

    def test_thread_identity(self):
        many = make_run(self.root / 'many', threads=8)
        self.assertEqual(self.status('--thread-identity', self.base, many)[0], 0)
        self.assertEqual(self.status('--thread-identity', self.base, make_run(self.root / 'one'))[0], 2)
        self.assertEqual(self.status(self.base, many)[0], 0)
        self.assertEqual(self.status('--identity', self.base, many)[0], 0)
        unread = -(4 + 8*FRAMES*GRID[0]*GRID[1] + 288 + 8*GRID[0]*GRID[1]) - 1  # a byte of the model's patch limits
        for product in compare.PRODUCTS:
            with self.subTest(product=product):
                path = many / ('two.a' + product)
                kept = bytearray(path.read_bytes())
                kept[unread if product == '.mmodel' else -1] ^= 1
                path.write_bytes(kept)
                status, rows = self.status('--thread-identity', self.base, many)
                kept[unread if product == '.mmodel' else -1] ^= 1
                path.write_bytes(kept)
                self.assertEqual((status, [row['changed_products'] for row in rows]), (1, ['', product]))
        self.assertEqual(len(compare.PRODUCTS), 6)
        self.assertEqual(self.status('--thread-identity', self.base, make_run(self.root / 'retried', threads=8, searched=13))[0], 1)

    def test_movie_without_a_baseline(self):
        base = make_run(self.root / 'base3', movies=('one', 'two', 'three'))
        status, rows = self.status('--within', self.baseline, base,
                                   make_run(self.root / 'candidate3', movies=('one', 'two', 'three')))
        self.assertEqual(status, 1)
        self.assertEqual([row['verdict'] for row in rows if row['movie'] == 'three.a.mrc'], ['no baseline'])
        status, rows = self.status('--within', self.baseline, make_run(self.root / 'base1', movies=('one',)),
                                   make_run(self.root / 'candidate1', movies=('one',)))
        self.assertEqual((status, rows[0]['movie'], rows[0]['verdict']), (1, 'two.a.mrc', 'not in the runs'))

    def test_field_without_a_baseline(self):
        frozen = json.loads(self.baseline.read_text())
        del frozen['movies']['two.a.mrc']['spread']['weights']
        self.baseline.write_text(json.dumps(frozen))
        status, verdicts = self.verdicts('same')
        self.assertEqual((status, verdicts['two.a', 'weights'], verdicts['one.a', 'weights']), (1, 'no baseline', 'ok'))

    def test_spread_widens_and_marks(self):
        """Twice the largest difference between two seeds, where that is above the floor; wide above the cap."""
        self.status('--spread', self.baseline, self.base, make_run(self.root / 'up', drift=.001),
                    make_run(self.root / 'down', drift=-.001))
        frozen = json.loads(self.baseline.read_text())['movies']['one.a.mrc']['spread']
        self.assertAlmostEqual(frozen['drift_px'], .002 * (FRAMES-1), 6)
        self.status('--spread', self.baseline, self.base, make_run(self.root / 'near', speed=.01),
                    make_run(self.root / 'far', speed=.03, dfx=2.03))
        status, rows = self.status('--within', self.baseline, self.base, make_run(self.root / 'moved', speed=.05))
        found = {row['field']: row for row in rows if row['movie'] == 'one.a.mrc'}
        self.assertEqual(status, 0)
        self.assertAlmostEqual(float(found['raw_patch_px']['value']), .05 * (FRAMES-1), 6)
        self.assertAlmostEqual(float(found['raw_patch_px']['tolerance']), 2 * .03 * (FRAMES-1), 6)
        self.assertEqual((found['raw_patch_px']['mark'], found['mean_um']['mark']), ('wide', 'wide'))
        self.assertEqual((float(found['drift_px']['tolerance']), found['drift_px']['mark']), (.05, ''))
        self.assertEqual(self.verdicts('too far', speed=.07)[1]['one.a', 'raw_patch_px'], 'outside')

    def test_patch_decisions(self):
        """A decision the baseline holds passes, and its raw patch shifts are not paired with another grid's."""
        status, verdicts = self.verdicts('retried', searched=13)
        self.assertEqual((status, verdicts['one.a', 'patch_decision']), (1, 'not in the baseline'))
        self.status('--spread', self.baseline, self.base, make_run(self.root / 'seed4', searched=13))
        status, verdicts = self.verdicts('retried too', searched=13)
        self.assertEqual((status, verdicts['one.a', 'patch_decision'], verdicts['one.a', 'raw_patch_px']),
                         (0, 'ok', 'n/a'))
        # No pair of seeds shared a grid, so the baseline has no spread of the raw shifts to hold the base's grid to.
        self.assertEqual(self.verdicts('first grid')[1]['one.a', 'raw_patch_px'], 'no baseline')

    def test_resolution_is_held_one_way(self):
        """512 pixels of 2 A at 4 A are 256 shells: more than a shell poorer fails, any gain passes. With seeds
        at 256 and 250 shells the poorest is 250 and the tolerance 12: 240 passes, though 16 from the base."""
        self.assertEqual(self.verdicts('poorer', ctfres=1024/254.5)[1]['one.a', 'ctfres'], 'outside')
        self.assertEqual(self.verdicts('a little poorer', ctfres=1024/255.5)[1]['one.a', 'ctfres'], 'ok')
        self.assertEqual(self.verdicts('better', ctfres=3.)[1]['one.a', 'ctfres'], 'ok')
        self.status('--spread', self.baseline, self.base, make_run(self.root / 'seed5', ctfres=1024/250))
        self.assertEqual(self.verdicts('within the seeds', ctfres=1024/240)[1]['one.a', 'ctfres'], 'ok')
        self.assertEqual(self.verdicts('below them', ctfres=1024/237)[1]['one.a', 'ctfres'], 'outside')


class Quiet(unittest.TestCase):
    """The measure of a quiet machine on samples made by hand: the command is process 10 with a child 11 that
    is adopted by process 1 half way and has a child 12, and process 20 is somebody else's."""
    def samples(self, strangers, swapped=0, start=0):
        result = []
        for i in range(13):
            processes = {20: (1, 100 + 5 * i * strangers)}
            if start:
                processes.update({10: (1, .1), 11: (10 if i < 6 else 1, 5 * i * 20), 12: (11, 5 * i * 10)})
            result.append(dict(clock=start + 5. * i, processes=processes, swapouts=7 + swapped * (i > 3)))
        return result

    def verdict(self, before, during):
        own = {10}
        for one in during:
            bench.grow(own, one['processes'])
        return bench.verdict(before, during, own)

    def test_an_all_core_run_alone_is_quiet(self):
        early, late, swapped, ok = self.verdict(self.samples(.5), self.samples(1.5, start=60))
        self.assertEqual((early, late, swapped, ok), (.5, 1.5, 0, True))
        own = {10}
        bench.grow(own, {11: (10, 0.), 12: (11, 0.), 13: (12, 0.), 20: (1, 0.)})
        self.assertEqual(own, {10, 11, 12, 13})

    def test_competing_work_is_refused(self):
        self.assertEqual(self.verdict(self.samples(0), self.samples(4, start=60))[1:], (4, 0, False))
        self.assertEqual(self.verdict(self.samples(0), self.samples(1.6, start=60))[1:], (1.6, 0, False))
        self.assertFalse(self.verdict(self.samples(1.6), self.samples(0, start=60))[3])
        self.assertFalse(self.verdict(self.samples(0), self.samples(0, swapped=1, start=60))[3])

    def test_a_process_that_starts_counts_whole(self):
        a, b = self.samples(0)[:2]
        b['processes'][30] = (1, 8.)
        self.assertEqual(bench.cores([a, b], set()), 1.6)

    def test_a_command_under_the_measure(self):
        """The command for real, with a short window: its own status first, then quiet or not by the limit."""
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(bench, 'QUIET_BEFORE', .2), \
                mock.patch.object(bench, 'QUIET_STEP', .05), contextlib.redirect_stderr(io.StringIO()):
            report = Path(folder) / 'quiet.txt'
            for limit, code, status in ((1e9, 'pass', 0), (-1., 'pass', bench.NOT_QUIET), (1e9, 'raise SystemExit(3)', 3),
                                        (1e9, 'import os, signal; os.kill(os.getpid(), signal.SIGTERM)', 143)):
                with self.subTest(limit=limit, code=code), mock.patch.object(bench, 'QUIET_CORES', limit):
                    self.assertEqual(bench.quiet(['--report', str(report), '--', sys.executable, '-c', code]), status)
                    lines = report.read_text().splitlines()
                    self.assertEqual(lines[0], 'quiet: ' + ('yes' if limit > 0 else 'no'))
                    self.assertTrue(any(',during,' in line for line in lines))
            with mock.patch.object(bench, 'QUIET_CORES', -1.):
                bench.quiet(['--wait', '.3', '--report', str(report), '--', sys.executable, '-c', 'pass'])
            self.assertGreaterEqual(float(report.read_text().splitlines()[5].rpartition(' ')[2]), .5)
            with self.assertRaises(SystemExit):
                bench.quiet(['--', str(Path(folder) / 'no such command')])

    def test_the_command_and_its_tree_are_not_outside(self):
        """The loop around a command, on samples made by hand: the command and two generations below it use
        150 cores, somebody else a tenth of one."""
        ticks = [0]
        child = mock.Mock(pid=7000000, returncode=None, wait=lambda step: setattr(child, 'returncode', 0))

        def sample():
            ticks[0] += 1
            busy = 50. * ticks[0]
            return dict(clock=float(ticks[0]), swapouts=0, pressure='', load=0.,
                        processes={20: (1, .1 * ticks[0]), 7000000: (os.getpid(), busy), 7000001: (7000000, busy),
                                   7000002: (7000001, busy)})

        with mock.patch.object(bench, 'sample', sample), mock.patch.object(bench, 'QUIET_BEFORE', 3.), \
                mock.patch.object(bench, 'QUIET_STEP', 0.), contextlib.redirect_stderr(io.StringIO()), \
                mock.patch.object(bench.subprocess, 'Popen', return_value=child):
            self.assertEqual(bench.quiet(['--', sys.executable]), 0)

    def test_ps_times(self):
        self.assertEqual([bench.cpu_seconds(t) for t in ('0:00.03', '123:45.67', '01:02:03', '2-01:02:03')],
                         [.03, 7425.67, 3723, 176523])
