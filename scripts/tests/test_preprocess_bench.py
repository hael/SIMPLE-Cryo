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


# A movie of NATIVE pixels of 1 A, scaled to SHAPE pixels; the CTF document's sampling, 2 A, is the nominal one.
FRAMES, NATIVE, SHAPE, GRID, NOMINAL = 7, (200, 180), (100, 90), (3, 3), 2.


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


def make_list(folder, movies=('one', 'two'), threads=1, searched=9, accepted='T', counted=True, scaled=SHAPE,
              native=NATIVE, sizes=None, **changes):
    """counted: the motion records hold the aligner's counts and the patch search's steps, as records written
    since the aligner counts do; without it they are the older layout, with thread-seconds after the timings.
    sizes: the padded and the work size of a correction whose output and micrograph are scaled: the record then
    holds the sizes of the correction and the transforms at each, where an older one holds the scaled size."""
    count = len(movies)
    counts = {search + ' ' + name: 10*i + j for i, search in enumerate(bench.SEARCHES)
              for j, name in enumerate(bench.SEARCH_COUNTS) if (search, name) != ('patch', 'continuous iterations')}
    record(folder, 'PREPROCESS', {'exposures given': count, 'movies motion corrected': count,
           'micrographs CTF estimated': count, 'stream': 'F', 'peak RSS (bytes)': 3456}, {}, threads)
    grids = ({'scaled size': '{} x {}'.format(*scaled)} if sizes is None else
             {name + ' size': '{} x {}'.format(*size) for name, size in zip(('padded', 'work', 'output', 'micrograph'),
                                                                         tuple(sizes) + (scaled, scaled))})
    transforms = ({'transforms, native size': FRAMES, 'transforms, scaled size': 2*FRAMES} if sizes is None else
                  {'transforms, padded size': FRAMES, 'transforms, work size': 2*FRAMES + 2, 'transforms, output size': 3})
    for label in movies:
        record(folder, 'MOTION_CORRECT', {'movie': label + '.a.mrc', 'native size': '{} x {}'.format(*native),
               **grids, 'frames': FRAMES, 'patches searched': searched,
               'patches': '3 x 3', 'patch continuous iterations': 15, 'patch model accepted': accepted,
               **(dict(counts, **{'native frames a batch': 2 + movies.index(label), **transforms}) if counted else {})},
               {'setup': 1, 'header and dimensions': 1, 'frame allocation': 1, 'frame reading': 2,
                'EER decoding': 1, 'gain correction': 2, 'outlier curation': 1,
                'transform and crop': 4, 'frame shift': 5, 'frames to real space': 6,
                'patch search': 7, 'sum for the CTF': 2, 'dose weighting': 3, 'weighted sum': 4}, threads,
               **({} if counted else {'steps': 'THREAD-SECONDS'}))
        record(folder, 'CTF_ESTIMATE', {'micrograph': label + '.a_forctf.mrc', 'size': '{} x {}'.format(*scaled),
               'spectrum size': 512, 'grid scores': 200, 'continuous evaluations': 16,
               **({'lattice scores': 41, 'continuous rounds': 7 + movies.index(label), 'continuous fits on the bound': movies.index(label)}
                  if counted else {}), **changes}, {}, threads)


def grey(x, y):
    """The fixture's micrograph at a place in Angstrom: five grey levels in stripes of 2 A along x."""
    return int(x / 2 + 1e-9) % 5


def make_run(folder, movies=('one', 'two'), threads=1, searched=9, drift=0., weights=None, speed=0., noise=0.,
             dfx=2., dfy=1., ctfres=4., phase=0., scaled=SHAPE, tilt=0., climb=0., converted=True, image=grey,
             native=NATIVE, box=2, version=1, padded=None):
    """A list's output directory written from the documented layouts, for a movie stated physically: a global
    drift of drift nominal pixels a frame; patches that move along x by speed nominal pixels a frame, and by
    tilt more from the middle of the native field to its last sample along x, and along y by climb from the
    middle to the last sample along y; a CTF document; and a micrograph that samples image, a function of the
    place in Angstrom, plus noise on every other pixel. A model of file version 1 holds that in pixels of its
    scaled grid and a polynomial over that array. One of version 2 holds it in native pixels and a polynomial
    over the native field, with the sizes of its correction: the frame padded to padded and cropped to scaled,
    the micrograph's size. With converted false either holds the nominal numbers as they are."""
    folder.mkdir()
    (folder / 'BENCH').mkdir()
    count = GRID[0] * GRID[1]
    padded = padded or native
    # a correction that writes version 2 records its sizes: the frames are worked on the padded grid here
    make_list(folder / 'BENCH', movies, threads, searched, scaled=scaled, native=native,
              sizes=None if version == 1 else (padded, padded))
    # the grid the model's positions are on, its pixel in Angstrom (the native pixel is 1 A), and the micrograph's
    grid = scaled if version == 1 else native
    pixel = [n / m for n, m in zip(native, grid)]
    pitch = [n / m for n, m in zip(native if version == 1 else padded, scaled)]
    centres = ([1 + (grid[0]-1) * (i % GRID[0]) / (GRID[0]-1) for i in range(count)] +
               [1 + (grid[1]-1) * (i // GRID[0]) / (GRID[1]-1) for i in range(count)])
    # a nominal pixel in the model's pixels, an axis; a place as a fraction of the native field less a half, from
    # a one-based position on the model's grid and from the polynomial's own coordinate
    unit = [NOMINAL / p for p in pixel] if converted else [1., 1.]
    stretch = [(m - 1) * n / (m * (n - 1)) if converted else 1. for n, m in zip(native, grid)]
    places = [[(c - 1) * pixel[axis] / (native[axis] - 1) - .5 if converted else (c - 1) / (grid[axis] - 1) - .5
               for c in centres[axis*count:(axis+1)*count]] for axis in range(2)]
    for label in movies:
        name = label + '.a'
        data = struct.pack('<ii', version, 0)
        for text in (name + '.mrc', 'gain.mrc', 'dose'):
            data += struct.pack('<i', len(text)) + text.encode()
        if version == 1:
            data += struct.pack('<fiifiif', 1., native[0], native[1], pitch[0], scaled[0], scaled[1], pitch[0])
        else:
            # native, padded, output, micrograph and work sizes, then the micrograph's nominal sampling
            data += struct.pack('<f10if', 1., *native, *padded, *scaled, *scaled, *scaled, NOMINAL)
        data += struct.pack('<ii5fffiBBBii', FRAMES, FRAMES, 0., 0., 0., 0., 0., 0., 0., 1, 0, 0, 1, 0, 1)
        data += struct.pack('<{}f'.format(2*FRAMES), *[drift * i * u for u in unit for i in range(FRAMES)])
        data += struct.pack('<{}f'.format(FRAMES), *(weights or [1/FRAMES] * FRAMES))
        # the patches' counts, in version 1 their size, and their bounds, which no reader uses
        data += struct.pack('<3i', count, GRID[0], GRID[1]) + (struct.pack('<2i', box, box) if version == 1 else b'')
        data += bytes(16 * count)
        data += struct.pack('<{}f'.format(2*count), *centres)
        coefficients = [0.] * 36
        # along x the terms t and x*t, along y the terms t and y*t
        coefficients[0] = (speed + tilt * (stretch[0] - 1) / 2) * unit[0]
        coefficients[3] = tilt * stretch[0] * unit[0]
        coefficients[18] = climb * (stretch[1] - 1) / 2 * unit[1]
        coefficients[27] = climb * stretch[1] * unit[1]
        data += struct.pack('<36d', *coefficients)
        data += struct.pack('<{}f'.format(FRAMES*count),
                            *[(speed + tilt * place) * i * unit[0] for place in places[0] for i in range(FRAMES)])
        data += struct.pack('<{}f'.format(FRAMES*count),
                            *[climb * place * i * unit[1] for place in places[1] for i in range(FRAMES)])
        data += struct.pack('<i', 0)
        (folder / (name + '.mmodel')).write_bytes(data)
        terms = ['p{}{}={}'.format(axis, i, value if i == 1 else 0)
                 for axis, value in [('x', dfx), ('y', dfy)] for i in range(1, 11)]
        (folder / (name + '_ctf.txt')).write_text(
            'forctf={}_forctf.mrc xdim={} ydim={} smpd={} kv=300 cs=2.7 fraca=.1 dfx={} dfy={} angast=30 '
            'phshift={} ctfcc=.3 ctfres={} icefrac=.1 '.format(name, scaled[0], scaled[1], NOMINAL, dfx, dfy, phase,
                                                               ctfres) + ' '.join(terms))
        plane = [image(i * pitch[0], j * pitch[1]) + noise * (i % 2) for j in range(scaled[1]) for i in range(scaled[0])]
        (folder / (name + '_intg.mrc')).write_bytes(
            struct.pack('<256i', scaled[0], scaled[1], 1, 2, *([0]*252)) + struct.pack('<{}f'.format(len(plane)), *plane))
        for suffix in ('.star', '_ctf_estimate_diag.jpg', '_thumb.jpg'):
            (folder / (name + suffix)).write_bytes(b'same bytes')
    return folder


def run_compare(*words):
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
        self.assertEqual([row[k] for k in ('padded_transforms', 'work', 'micrograph')], ['', '', ''])
        for old in self.folder.glob('*_BENCH_PART1.txt'):
            old.unlink()
        self.make_list(counted=False)
        row, = bench.summarize(self.folder)
        self.assertEqual((row['ctf_lattice_scores'], row['ctf_continuous_rounds'], row['ctf_continuous_fits_on_the_bound']),
                         ('', '', ''))
        self.assertEqual((row['patch_search_s'], row['patch_discrete_rounds'], row['patch_cont_iterations']), (14, '', 30))

    def test_sizes_of_the_correction(self):
        """A record with the padded, work, output and micrograph sizes: their columns and the transforms at each
        size, summed over the list. Refused: a size out of its order, the output smaller than the micrograph
        among them, a frame not transformed once, sums with fewer than two inverses (than one, where the work
        size is the output size), a micrograph the CTF was not fitted on, and a row that is missing."""
        self.make_list(sizes=((210, 190), (120, 96)))
        row, = bench.summarize(self.folder)
        self.assertEqual([row[k] for k in ('padded', 'work', 'output', 'micrograph')],
                         ['210 x 190', '120 x 96', '100 x 90', '100 x 90'])
        self.assertEqual([row[k] for k in ('padded_transforms', 'work_transforms', 'output_transforms',
                                           'native_transforms', 'scaled_transforms')],
                         [2*FRAMES, 2*(2*FRAMES + 2), 6, '', ''])
        self.assertEqual(next(bench.summarize(self.folder, True))['work'], '120 x 96')
        path = self.folder / 'MOTION_CORRECT_BENCH_PART1.txt'
        text = path.read_text()
        # a movie worked on at its output size delivers a warped sum as it is: one inverse there, for the display
        same = text.replace('work size : 120 x 96', 'work size : 100 x 90').replace('transforms, output size : 3', 'transforms, output size : 1')
        path.write_text(same)
        row, = bench.summarize(self.folder)
        self.assertEqual(row['output_transforms'], 2)
        path.write_text(same.replace('transforms, output size : 1', 'transforms, output size : 0', 1))
        with self.assertRaises(ValueError):
            bench.read_list(self.folder)
        # a list whose movies were worked on two sizes: the list's column says so, a movie's row has its own
        path.write_text(text.replace('work size : 120 x 96', 'work size : 128 x 96', 1))
        row, = bench.summarize(self.folder)
        self.assertEqual([row[k] for k in ('padded', 'work', 'output')], ['210 x 190', 'mixed', '100 x 90'])
        self.assertEqual([r['work'] for r in bench.summarize(self.folder, True)], ['128 x 96', '120 x 96'])
        for field, change in [('work size : 120 x 96', 'work size : 98 x 96'), ('work size : 120 x 96', 'work size : 120 x 192'),
                              ('padded size : 210 x 190', 'padded size : 198 x 190'),
                              ('micrograph size : 100 x 90', 'micrograph size : 100 x 92'),
                              ('micrograph size : 100 x 90', 'micrograph size : 100 x 88'),
                              ('output size : 100 x 90', 'output size : 100 x 88'),
                              ('transforms, padded size : {}'.format(FRAMES), 'transforms, padded size : {}'.format(FRAMES - 1)),
                              ('transforms, output size : 3', 'transforms, output size : 1'),
                              ('transforms, work size', 'no count'), ('output size : 100 x 90', 'no size : 100 x 90')]:
            with self.subTest(field=field, change=change):
                self.assertEqual(text.count(field), 2)
                path.write_text(text.replace(field, change, 1))
                with self.assertRaises(ValueError):
                    bench.read_list(self.folder)

    def test_bad_records(self):
        self.make_list()
        path = self.folder / 'CTF_ESTIMATE_BENCH_PART1.txt'
        text = path.read_text()
        for field, change in [('accounted for : 99', 'accounted for : 94'), ('total time : 100', 'total time : nan'),
                              ('process pid : 23', 'process pid : 2'), ('threads : 1', 'threads : 8'),
                              ('one.a_forctf', 'two.a_forctf'), ('100 x 90', '98 x 90'),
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

    def test_picks(self):
        """The records of picking and extraction in long form: a row for every timing of every record, by family,
        partition file and order, with the share accounted for and the picker's lines of its state's lifetimes beside
        it (blank in extraction's records and in those written before the lines); the sections after the timings
        (the thread-seconds) are not rows. A partition file's number may carry leading zeros. Refused: a folder
        without such a record, a file without one, a time that is negative or not a number, a record without a
        total, the partition, the timings or its micrograph, one of another family, one whose partition is not its
        file's, and lifetime lines that are not whole numbers in their form."""
        with self.assertRaises(ValueError):
            list(bench.pick_rows(self.folder))
        threads = 'THREAD-SECONDS (summed over threads; not wall time)'
        held = {'geometry builds': '1 of 2', 'bytes held': 'process 0 geometry 7 micrograph 123456789012'}
        record(self.folder, 'SEGPICK', {'micrograph': 'a.mrc', **held}, {'reading': 1, 'cascade ICM': 2})
        record(self.folder, 'SEGPICK', {'micrograph': 'b.mrc'}, {'reading': 1, 'cascade ICM': 2})
        record(self.folder, 'PICK', {'micrograph': 'a.mrc', 'geometry builds': '3 of 5',
               'bytes held': 'process 11 geometry 0 micrograph 13'}, {'coarse ice': 3}, threads=4, steps=threads)
        (self.folder / 'PICK_BENCH_PART1.txt').rename(self.folder / 'PICK_BENCH_PART00001.txt')
        record(self.folder, 'EXTRACT', {'micrograph': 'a.mrc'}, {'stack writing': 5}, steps=threads)
        rows = list(bench.pick_rows(self.folder))
        self.assertEqual([(r['family'], r['record'], r['micrograph'], r['step'], r['seconds']) for r in rows],
                         [('SEGPICK', 1, 'a.mrc', 'total time', 100.), ('SEGPICK', 1, 'a.mrc', 'reading', 1.),
                          ('SEGPICK', 1, 'a.mrc', 'cascade ICM', 2.), ('SEGPICK', 2, 'b.mrc', 'total time', 100.),
                          ('SEGPICK', 2, 'b.mrc', 'reading', 1.), ('SEGPICK', 2, 'b.mrc', 'cascade ICM', 2.),
                          ('PICK', 1, 'a.mrc', 'total time', 100.), ('PICK', 1, 'a.mrc', 'coarse ice', 3.),
                          ('EXTRACT', 1, 'a.mrc', 'total time', 100.), ('EXTRACT', 1, 'a.mrc', 'stack writing', 5.)])
        self.assertEqual({(r['part'], r['threads'], r['accounted_pct']) for r in rows}, {(1, '1', 99.), (1, '4', 99.)})
        cells = ('geometry_builds', 'micrographs_picked', 'bytes_process', 'bytes_geometry', 'bytes_micrograph')
        self.assertEqual({(r['family'], r['micrograph']) + tuple(r[c] for c in cells) for r in rows},
                         {('SEGPICK', 'a.mrc', 1, 2, 0, 7, 123456789012), ('SEGPICK', 'b.mrc', '', '', '', '', ''),
                          ('PICK', 'a.mrc', 3, 5, 11, 0, 13), ('EXTRACT', 'a.mrc', '', '', '', '', '')})
        path = self.folder / 'SEGPICK_BENCH_PART1.txt'
        text = path.read_text()
        for field, change in [('reading : 1', 'reading : -1'), ('cascade ICM : 2', 'cascade ICM : nan'),
                              ('total time', 'no total'), ('record partition', 'no partition'),
                              ('*** TIMINGS', '*** NO TIMINGS'), ('family : SEGPICK', 'family : PICK'),
                              ('record partition : 1', 'record partition : 2'), ('segpick micrograph', 'segpick no'),
                              ('builds : 1 of 2', 'builds : 1 or 2'), ('builds : 1 of 2', 'builds : -1 of 2'),
                              ('geometry 7 micrograph', 'geometry 7.5 micrograph'), ('process 0 ', 'process '),
                              (text, '')]:
            with self.subTest(field=field[:40]):
                path.write_text(text.replace(field, change, 1))
                with self.assertRaises(ValueError):
                    list(bench.pick_rows(self.folder))
        path.write_text(text)
        (self.folder / 'PICK_BENCH_PART00001.txt').rename(self.folder / 'PICK_BENCH_PART00002.txt')
        with self.assertRaises(ValueError):
            list(bench.pick_rows(self.folder))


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
                _, values = compare.ctf_values(compare.document(path), 'test', (8, 6), 512)
                self.assertEqual(values['mean_um'], [1.5])
                self.assertAlmostEqual(values['astig_cos_um'][0], math.cos(math.radians(10)), 12)
                self.assertAlmostEqual(values['astig_sin_um'][0], math.sin(math.radians(10)), 12)
                self.assertEqual(values['ctfres'], [128])
                self.assertEqual(values['major_grid_um'], [2]*25)
                self.assertEqual(values['minor_grid_um'], [1]*25)


# the floors and caps of the fields on the lattice, the interior's and the edge's alike
LATTICE_FLOORS_AND_CAPS = ([('mean', (.0005, .01)), ('norm', (.006, .05))] +
                           [(lag, (.013, .1)) for lag in ('lag1x', 'lag2x', 'lag1y', 'lag2y')])


def scene(x, y):
    """A micrograph as a function of the place in Angstrom: waves of 138, 107 and 82 A, five cells of the
    lattice and more, and a ripple too fine for the pixels, which two samplings see differently as they do a
    micrograph's noise. A wave of two or three cells would not do: a cell's mean by area weakens it by up to
    1 % where the cell's borders fall between pixels, and one of the two fixtures has them on the pixels' own."""
    return 3 + math.sin(x/22 + 1) * math.cos(y/17) + .5 * math.sin((x + y) / 13) + .05 * math.sin(1.9*x) * math.sin(2.3*y)


class TwoGrids(unittest.TestCase):
    """Two runs that hold one movie on two grids: its motion compared at common places in nominal pixels, and
    its sums of two sizes on one lattice. Each case with the pair that must agree and the faults that must not."""
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def within(self, base, candidate):
        baseline = self.root / 'baseline.json'
        if not baseline.exists():
            run_compare('--spread', baseline, base, base)
        status, rows = run_compare('--within', baseline, base, candidate)
        return status, {row['field']: row for row in rows if row['movie'] == 'one.a.mrc'}

    def test_motion_at_common_places(self):
        """A drift of 0.3 nominal pixels a frame, a local motion along x of 0.1 a frame at the middle of the
        field and 0.3 at its last sample, and one along y of nothing at the middle and 0.25 at the last sample,
        held on 100 x 90 and on 80 x 60 pixels. A pixel of the second grid is 1.25 nominal pixels along x and
        1.5 along y, and its polynomial runs over another array with another stretch on each axis."""
        motion = dict(drift=.3, speed=.1, tilt=.4, climb=.5)
        wide = make_run(self.root / 'wide', **motion)
        status, rows = run_compare(wide, make_run(self.root / 'narrow', scaled=(80, 60), **motion))
        self.assertEqual(status, 0)
        for row in rows:
            for field in ('drift_px', 'local_px', 'export_px', 'total_px', 'refit_x_px', 'refit_y_px'):
                self.assertLess(float(row[field]), 1e-5, field)
            # The two grids' patches are paired as they are: the last ones are a native pixel apart along y,
            # where the motion grows by 0.5 / 179 a pixel and a frame, 0.017 at the seventh frame.
            self.assertAlmostEqual(float(row['raw_patch_px']), 6 * .5 / 179, 3)
            self.assertEqual((row['intg_rms'], row['intg_max']), ('n/a', 'n/a'))
        _, found = self.within(wide, self.root / 'narrow')
        self.assertEqual([found[f]['verdict'] for f in ('drift_px', 'local_px', 'total_px', 'raw_patch_px')], ['ok'] * 4)
        # The fault: the second grid's numbers taken for nominal pixels over the native field. The drift of the
        # last frame along y reads 1.5 * 1.8. The local motion of that frame at the last sample reads
        # 1.25 * 6 * (0.1 + 0.4 * 0.50759) along x, 0.47 too much, and 1.5 * 6 * 0.5 * 0.51130 along y, 0.80 too much.
        _, found = self.within(wide, make_run(self.root / 'copied', scaled=(80, 60), converted=False, **motion))
        self.assertAlmostEqual(float(found['drift_px']['value']), .9, 5)
        self.assertAlmostEqual(7.5 * (.1 + .4 * (199*80/(200*79) - .5)) - 1.8, .47278, 4)
        self.assertAlmostEqual(float(found['local_px']['value']), 9 * .5 * (179*60/(180*59) - .5) - 1.5, 5)
        self.assertEqual([found[f]['verdict'] for f in ('drift_px', 'local_px', 'total_px', 'raw_patch_px')], ['outside'] * 4)

    def test_both_versions_of_the_model(self):
        """The same movie held by a file of version 1, in scaled pixels over the scaled array, and by files of
        version 2, in native pixels over the native field: on the same micrograph grid and on another. A native
        pixel is half a nominal one here, on both axes."""
        motion = dict(drift=.3, speed=.1, tilt=.4, climb=.5)
        old = make_run(self.root / 'old', **motion)
        for name, scaled in (('new', SHAPE), ('new and narrow', (80, 60))):
            status, rows = run_compare(old, make_run(self.root / name, version=2, scaled=scaled, **motion))
            self.assertEqual(status, 0)
            for row in rows:
                for field in ('drift_px', 'local_px', 'export_px', 'total_px', 'refit_x_px', 'refit_y_px'):
                    self.assertLess(float(row[field]), 1e-5, field)
        self.assertEqual([row['intg_rms'] for row in rows], ['n/a'] * 2)
        status, rows = run_compare(old, self.root / 'new')
        # The same micrograph. The patches are paired as they are: the last ones of the fixture's two files are a
        # native pixel apart along y, where the motion grows by 0.5 / 179 a pixel and a frame.
        for row in rows:
            self.assertEqual(float(row['intg_rms']), 0.)
            self.assertAlmostEqual(float(row['raw_patch_px']), 6 * .5 / 179, 3)
        # The fault: the file of version 2 holding the nominal numbers. Read as native pixels they are half:
        # the drift of the last frame 0.9 too little, the local motion along y at the last sample 0.75.
        _, found = self.within(old, make_run(self.root / 'copied', version=2, converted=False, **motion))
        self.assertAlmostEqual(float(found['drift_px']['value']), .9, 5)
        self.assertAlmostEqual(float(found['local_px']['value']), .9, 5)
        self.assertEqual([found[f]['verdict'] for f in ('drift_px', 'local_px', 'total_px', 'raw_patch_px')], ['outside'] * 4)
        # a file of a version the comparison does not know is an incompatible input
        newest = self.root / 'new' / 'one.a.mmodel'
        newest.write_bytes(struct.pack('<ii', 3, 0) + newest.read_bytes()[8:])
        self.assertEqual(run_compare(old, self.root / 'new')[0], 2)

    def test_frames_without_a_weight(self):
        """A frame that has no weight in either run enters no sum: its shift is listed apart and judges nothing.
        The drift of the fixture grows by its rate a frame, so two runs whose rates differ by 0.009 pixel differ
        by 0.045 in the sixth frame and by 0.054, above the floor of 0.05, in the seventh."""
        idle = [1/6] * 6 + [0.]
        base = make_run(self.root / 'base', weights=idle)
        status, found = self.within(base, make_run(self.root / 'idle', drift=.009, weights=idle))
        self.assertAlmostEqual(float(found['drift_px']['value']), .045, 6)
        self.assertAlmostEqual(float(found['drift_idle_px']['value']), .054, 6)
        self.assertEqual((found['drift_px']['verdict'], found['drift_idle_px']['verdict']), ('ok', 'reported'))
        # the other fields a frame are as they were: the whole motion of the seventh frame is still judged
        self.assertEqual((status, [f for f, row in found.items() if row['verdict'] == 'outside']), (1, ['total_px']))
        _, rows = run_compare(base, self.root / 'idle')
        self.assertAlmostEqual(float(rows[0]['drift_idle_px']), .054, 6)
        # with a weight in one of the two runs the frame judges, and no frame is listed apart
        status, found = self.within(base, make_run(self.root / 'weighted', drift=.009))
        self.assertAlmostEqual(float(found['drift_px']['value']), .054, 6)
        self.assertEqual((status, found['drift_px']['verdict'], 'drift_idle_px' in found), (1, 'outside', False))
        _, rows = run_compare(base, self.root / 'weighted')
        self.assertEqual(rows[0]['drift_idle_px'], 'n/a')

    def test_defoci_of_two_pitches(self):
        """Two micrographs of one field whose pixels differ by one per cent along x, 2.02 A against 2 A, both
        fitted at the asked 2 A: at the base's mean defocus of 1.5 um the five fields in microns may differ by
        2 x 1.5 x 0.01 = 0.03 um more than their tolerance of 0.001. Between two micrographs of one pitch they
        may not."""
        base = make_run(self.root / 'base')
        fields = ('mean_um', 'astig_cos_um', 'astig_sin_um', 'major_grid_um', 'minor_grid_um')
        # dfx larger by 0.02 um at 30 degrees: the mean moves by 0.01, the astigmatism by 0.01 and 0.0173, the grid by 0.02
        _, found = self.within(base, make_run(self.root / 'strained', version=2, padded=(202, 180), dfx=2.02))
        self.assertEqual([found[f]['verdict'] for f in fields], ['ok'] * 5)
        for field in fields:
            self.assertAlmostEqual(float(found[field]['allowance']), .03, 9)
            self.assertAlmostEqual(float(found[field]['tolerance']), .031, 9)
        self.assertAlmostEqual(float(found['astig_sin_um']['value']), .02 * math.sin(math.radians(60)), 9)
        self.assertEqual(found['ctfcc']['allowance'], '')
        # beyond what the pixel explains
        _, found = self.within(base, make_run(self.root / 'beyond', version=2, padded=(202, 180), dfx=2.08))
        self.assertEqual([found[f]['verdict'] for f in fields], ['outside'] * 4 + ['ok'])
        # one pitch: no allowance, and the same change of the fit is outside
        _, found = self.within(base, make_run(self.root / 'same pitch', version=2, dfx=2.02))
        self.assertEqual([found[f]['verdict'] for f in fields], ['outside'] * 4 + ['ok'])
        self.assertEqual([found[f]['allowance'] for f in fields], [''] * 5)
        self.assertAlmostEqual(float(found['mean_um']['tolerance']), .001, 9)

    def test_record_against_model(self):
        """The record of a correction names the grid of its sums, which the model's file holds too: the output
        size beside a file of version 2. A record whose sums are on another grid than the model's is an
        incompatible input, though the record alone is in order."""
        old = make_run(self.root / 'old')
        new = make_run(self.root / 'new', version=2)
        self.assertEqual(run_compare(old, new)[0], 0)
        path = new / 'BENCH' / 'MOTION_CORRECT_BENCH_PART1.txt'
        text = path.read_text()
        field = 'output size : {} x {}'.format(*SHAPE)
        self.assertEqual(text.count(field), 2)
        path.write_text(text.replace(field, 'output size : {} x {}'.format(SHAPE[0] + 2, SHAPE[1])))
        bench.read_list(new / 'BENCH')
        self.assertEqual(run_compare(old, new)[0], 2)

    def test_a_padded_frame(self):
        """A file of version 2 whose frame was padded from 400 x 360 to 420 x 378 pixels before the crop to
        200 x 180: the micrograph's pixel is the native one times the padded size over the output size, 2.1 A,
        and it shows a wider field than the micrograph of 2 A it is compared with. The lattice holds the two."""
        sizes = dict(native=(400, 360), movies=('one',), scaled=(200, 180), image=scene)
        base = make_run(self.root / 'base', **sizes)
        status, found = self.within(base, make_run(self.root / 'padded', version=2, padded=(420, 378), **sizes))
        self.assertEqual({found[f]['verdict'] for f in compare.LATTICE}, {'reported'})
        self.assertEqual(status, 1)
        self.assertEqual(found['intg_rms']['verdict'], 'outside')
        for field in compare.LATTICE:
            self.assertLessEqual(float(found[field]['value']), float(found[field]['tolerance']), field)

    def test_sums_of_two_sizes(self):
        """One scene sampled on 200 x 180 and on 198 x 178 pixels over the same 400 x 360 A: the lattice holds
        the two to its floors, and no pixels are paired. Then the faults, each in the field it belongs to."""
        sizes = dict(native=(400, 360), movies=('one',))
        base = make_run(self.root / 'base', scaled=(200, 180), image=scene, **sizes)
        status, found = self.within(base, make_run(self.root / 'other', scaled=(198, 178), image=scene, **sizes))
        self.assertEqual(status, 0)
        self.assertEqual({found[f]['verdict'] for f in compare.LATTICE}, {'ok'})
        self.assertEqual([found[f]['verdict'] for f in ('intg_rms', 'intg_max')], ['n/a', 'n/a'])
        self.assertEqual(float(found['intg_norm_in']['tolerance']), .006)
        interior = {f for f in compare.LATTICE if f.endswith('_in')}
        lags = {f for f in compare.LATTICE if '_lag' in f}
        # a fault's image, the fields it must put outside and those it must leave alone
        faults = dict(
            brighter=(lambda x, y: scene(x, y) + .01, {'intg_mean_in', 'intg_mean_edge'}, set(compare.LATTICE)),
            stronger=(lambda x, y: 3 + 1.05 * (scene(x, y) - 3), {'intg_norm_in', 'intg_norm_edge'}, set(compare.LATTICE)),
            smoother=(lambda x, y: scene(x, y) - .5 * math.sin((x + y) / 13), lags, {'intg_mean_in'}),
            # the last 24 A along x at the scene's level, as a margin left in a sum would be
            margin=(lambda x, y: scene(x, y) if x < 376 else 3., {'intg_mean_edge', 'intg_norm_edge'}, interior))
        for name, (image, must, alone) in faults.items():
            with self.subTest(fault=name):
                status, found = self.within(base, make_run(self.root / name, scaled=(198, 178), image=image, **sizes))
                self.assertEqual(status, 1)
                self.assertEqual({found[f]['verdict'] for f in must}, {'outside'})
                self.assertEqual({found[f]['verdict'] for f in alone - must}, {'ok'})
        # Sums of one size are judged pixel by pixel, and the lattice is listed beside that.
        status, found = self.within(base, make_run(self.root / 'same size', scaled=(200, 180), image=faults['stronger'][0], **sizes))
        self.assertEqual({found[f]['verdict'] for f in compare.LATTICE}, {'reported'})
        self.assertEqual((status, found['intg_rms']['verdict']), (0, 'ok'))
        self.assertGreater(float(found['intg_norm_in']['value']), float(found['intg_norm_in']['tolerance']))

    def test_lattice(self):
        """Cells of 16 A over pixels of 2 A and of 2.5 A: a cell's mean by area, and the regions' numbers."""
        self.assertEqual(compare.spans(10, 2., -1., 16., 1), [(0, 7, 1., 1., 1/8)])
        (first, last, head, tail, scale), = compare.spans(10, 2.5, -1., 16., 1)
        self.assertEqual((first, last), (0, 6))
        self.assertAlmostEqual(head, .9, 12)
        self.assertAlmostEqual(tail, .5, 12)
        self.assertAlmostEqual(scale, 1/6.4, 12)
        with self.assertRaises(ValueError):
            compare.spans(10, 2., -1., 16., 2)
        # a lattice of 11 x 11 cells whose value is the column's index: the interior is columns 4 to 6
        rows = [[float(i) for i in range(11)] for _ in range(11)]
        found = compare.regions(rows)
        self.assertEqual(found['in'][:2], [5., math.sqrt(2/3)])
        # lag 1 along x pairs 4 with 5 and 5 with 6: (-1 * 0 + 0 * 1) / 2 over 2/3; lag 2 pairs 4 with 6
        self.assertEqual(found['in'][2:4], [0., -1.5])
        self.assertAlmostEqual(found['in'][4], 1., 12)
        self.assertAlmostEqual(found['in'][5], 1., 12)
        with self.assertRaises(ValueError):
            compare.regions([row[:10] for row in rows])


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
        return run_compare(*words)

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
                         ('ctfres', (1, 3)), ('ctfcc', (.01, .1)), ('icefrac', (.01, .1))] +
                        [('intg_{}_{}'.format(name, region), pair) for region in ('in', 'edge')
                         for name, pair in LATTICE_FLOORS_AND_CAPS])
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
        # A patch's size in pixels follows from the grid a run worked on: it is no part of the decision.
        self.assertEqual(self.verdicts('larger patches', searched=13, box=4)[1]['one.a', 'patch_decision'], 'ok')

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
