"""Check the publication data without requiring the optional plotting libraries."""
import csv
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from plot_refine3d_bench import parse_file


REPORT = """*** BENCHMARK RECORD ***
record family : SOLVE3D
*** BENCHMARK CONTEXT ***
solve3D route : solve3D
solve3D nstates : 1
solve3D first stage : 7
solve3D last stage : 8
solve3D searched particles : 100
solve3D nsample : 20
solve3D box : 128
*** TIMINGS (s) ***
solve3D setup/preparation : .50
solve3D starting state/frozen sets : 29.50
solve3D add-on registration pass : .00
solve3D refine3D stages : 120
solve3D final reconstruction : 60
solve3D epilogue/add-on report : 9
solve3D total time : 219
*** PARTICLE STAGE WALL TIMES (s) ***
solve3D particle stage 7 : 30
solve3D particle stage 8 : 90
"""


class StageTimes(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.paths = []
        for name in ('cpu_old', 'gpu_new', 'M5'):
            for i in (9, 10):
                path = self.root / name / f'{i}_solve3D' / 'BENCH' / 'SOLVE3D_BENCH.txt'
                path.parent.mkdir(parents=True)
                path.write_text(REPORT if i == 9 else REPORT.replace('7 : 30', '7 : 90').replace('8 : 90', '8 : 30'))
                self.paths.append(path)

    def test_reader(self):
        record, = parse_file(self.paths[0], 'SOLVE3D', None, None)
        self.assertEqual(record.seconds['solve3D particle stage 7'], 30)

    def test_accumulate_before_averaging(self):
        from plot_solve3d_timings import collect
        # The two stage durations vary in opposite directions. At stage 8 the SD must vanish.
        groups, rows, counts = collect(self.root, 2)
        self.assertEqual(counts, {'CPU': 2, 'GPU': 2, 'M5': 2})
        self.assertEqual(list(groups), ['CPU', 'GPU', 'M5'])
        self.assertEqual(len(rows), 18)
        self.assertEqual(list(groups['CPU']), [7, 8, 9])
        self.assertEqual(groups['CPU'][7][:2], (1.5, 0.5 ** .5))
        self.assertEqual(groups['GPU'][8][:2], (2.5, 0))
        self.assertEqual(groups['M5'][9], (3.5, 0, 1, 0))

    def test_different_repeat_counts(self):
        from plot_solve3d_timings import collect, tables
        path = self.root / 'cpu_old/11_solve3D/BENCH/SOLVE3D_BENCH.txt'
        path.parent.mkdir(parents=True)
        path.write_text(REPORT)
        groups, rows, counts = collect(self.root, None)
        self.assertEqual(len(rows), 21)
        self.assertAlmostEqual(groups['CPU'][7][0], 4 / 3)
        self.assertAlmostEqual(groups['CPU'][7][1], (1 / 3) ** .5)
        self.assertEqual(groups['GPU'][7][0], 1.5)
        tables(self.root / 'test', groups, rows, counts)
        with (self.root / 'test_summary.csv').open() as handle:
            self.assertEqual([r[1:4] for r in list(csv.reader(handle))[1:]], [['3', '2', '2']] * 3)
        with self.assertRaises(ValueError):
            collect(self.root, 2)

    def test_one_repeat_cannot_give_sample_sd(self):
        from plot_solve3d_timings import collect
        self.paths[-1].parents[1].rename(self.root / 'unused')
        with self.assertRaisesRegex(ValueError, 'at least two'):
            collect(self.root, None)

    def test_incompatible_or_invalid_repeats(self):
        from plot_solve3d_timings import collect
        with self.assertRaises(ValueError):
            collect(self.root, 10)
        for bad in (REPORT * 2, REPORT.replace('128', '256'), REPORT.replace('219', '225'),
                    REPORT.replace('8 : 90', '6 : 90'), REPORT.split('*** PARTICLE')[0]):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                self.paths[-1].write_text(bad)
                collect(self.root, 2)
