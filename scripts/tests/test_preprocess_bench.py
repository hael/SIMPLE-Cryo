"""Independent fixtures for the standalone preprocessing report and product checks."""
import math
from pathlib import Path
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import preprocess_bench as bench
import preprocess_compare as compare


class Benchmark(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)

    def record(self, family, context, times):
        fields = lambda d: ''.join('{} {} : {}\n'.format(family.lower(), k, v) for k, v in d.items())
        text = ('*** BENCHMARK RECORD ***\nrecord family : ' + family +
                '\nrecord partition : 1\n*** BENCHMARK CONTEXT ***\n' +
                fields({'threads': 1, 'process pid': 23, **context}) +
                '*** TIMINGS (s) ***\n' +
                fields({'total time': 100, '% accounted for': 99, **times}) +
                '*** THREAD-SECONDS ***\n' + fields({'patch search': 111}))
        path = self.folder / (family + '_BENCH_PART1.txt')
        with path.open('a') as f:
            f.write(text)

    def make_list(self, **changes):
        self.record('PREPROCESS', {'exposures given': 2, 'movies motion corrected': 2,
                    'micrographs CTF estimated': 2, 'stream': 'F', 'peak RSS (bytes)': 3456}, {})
        for label in ('one', 'two'):
            self.record('MOTION_CORRECT', {'movie': label + '.a.mrc', 'native size': '10 x 8',
                        'scaled size': '6 x 4', 'frames': 7, 'patches searched': 9, 'patches': '3 x 3',
                        'patch continuous iterations': 15, 'patch model accepted': 'T'},
                        {'setup': 1, 'header and dimensions': 1, 'frame allocation': 1, 'frame reading': 2,
                         'EER decoding': 1, 'gain correction': 2, 'outlier curation': 1,
                         'transform and crop': 4, 'frame shift': 5, 'frames to real space': 6,
                         'patch search': 7, 'sum for the CTF': 2, 'dose weighting': 3, 'weighted sum': 4})
            self.record('CTF_ESTIMATE', {'micrograph': label + '.a_forctf.mrc', 'size': '6 x 4',
                        'grid scores': 200, 'DE scores': 41, 'continuous evaluations': 16,
                        **changes}, {})

    def test_totals_and_movie_order(self):
        self.make_list()
        row, = bench.summarize(self.folder)
        self.assertEqual([row[k] for k in ('input_s', 'shift_and_real_s', 'combined_sums_s',
                         'patch_search_s', 'worker_peak_rss_bytes')], [18, 22, 18, 14, 3456])
        self.assertEqual((row['ctf_grid_scores'], row['ctf_de_scores'],
                          row['ctf_continuous_evaluations']), (400, 82, 32))
        self.assertEqual(row['gpu_calls'], '')
        movies = list(bench.summarize(self.folder, True))
        self.assertEqual([m['movie'] for m in movies], ['one.a.mrc', 'two.a.mrc'])
        self.assertNotIn('worker_peak_rss_bytes', movies[0])

    def test_bad_records(self):
        self.make_list()
        path = self.folder / 'CTF_ESTIMATE_BENCH_PART1.txt'
        text = path.read_text()
        for field, change in [('accounted for : 99', 'accounted for : 94'), ('total time : 100', 'total time : nan'),
                              ('process pid : 23', 'process pid : 2'), ('threads : 1', 'threads : 8'),
                              ('one.a_forctf', 'two.a_forctf'), ('6 x 4', '8 x 6'),
                              ('DE scores', 'no counter'), ('DE scores : 41', 'DE scores : -1')]:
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
            out, err = compare.refit(n, ref, coords, offsets)
            self.assertLess(err, 1.e-10)
            expected = [truth(p, i) for p in compare.GRID for i in range(n)]
            self.assertLess(compare.max_delta(out, expected), 1.e-10)
        offsets[0] = 3
        with self.assertRaises(ValueError):
            compare.refit(n, 1, coords, offsets)

    def test_pixels(self):
        with tempfile.TemporaryDirectory() as folder:
            a, b = Path(folder)/'a', Path(folder)/'b'
            header = struct.pack('<256i', 2, 2, 1, 2, *([0]*19 + [4] + [0]*232)) + b'EXTD'
            a.write_bytes(header + struct.pack('<4f', 1, 0, 0, 2))
            b.write_bytes(header + struct.pack('<4f', 1, 3, 0, -2))
            self.assertEqual(compare.pixels(a, b, (2, 2)), (4, 2.5))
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
                _, values = compare.ctf_values(path, 'test', (8, 6))
                self.assertEqual(values['angle_deg'], [5])
                self.assertEqual(values['major_grid_um'], [2]*25)
                self.assertEqual(values['minor_grid_um'], [1]*25)
