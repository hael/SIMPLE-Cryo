"""Exercise the paper tables and archive reader without a GPU or plotting libraries."""
import io
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from plot_solve2d_timings import collect


def bench(family, context, seconds):
    return f"""*** BENCHMARK RECORD ***
record family : {family}
record iteration : 1
*** BENCHMARK CONTEXT ***
{context}
*** TIMINGS (s) ***
{seconds}
"""


class Solve2DTimings(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.manifest = self.root / 'runs.csv'
        self.manifest.write_text('dataset,particles,box_px,classes,mask_A,archive,member,arms\n'
                                 'sample,10,128,2,90,sample.tar.gz,,cpu gpu\n')
        self.files = {
            'machine.txt': 'date\nmac\nmodel : Apple M5 Pro\nbackend : Metal\n',
            'runs.txt': 'run rc wall_s\nwarmup_gpu 0 200\ncpu_s1 0 40\ngpu_s1 0 10\ncpu_s2 0 50\ngpu_s2 0 20\n',
        }
        for route in ('cpu', 'gpu'):
            for seed in (1, 2):
                run = f'{route}_s{seed}/'
                mlx = 'yes' if route == 'gpu' else 'no'
                self.files[run + 'command.txt'] = (f'SIMPLE_SEED={seed} simple_exec prg=solve2D ncls=2 '
                                                   f'mskdiam=90 nparts=0 mlx={mlx}')
                self.files[run + 'solve2D.log'] = ('IMAGE SIZE (pixels): 128/60\nSIMPLE_SOLVE2D NORMAL STOP\n'
                                                   'SIMPLE Git Commit:  01234567\n')
                d = run + '1_solve2D/'
                self.files[d + 'classdoc_ranked.txt'] = 'pop=4 res=4\npop=6 res=7\n'
                b = d + 'BENCH/'
                ctx = ('solve2D stage : 1\nsolve2D nstages : 1\nsolve2D nclasses : 2\n'
                       'solve2D effective particles : 10\nsolve2D phase : ')
                self.files[b + 'SOLVE2D_BENCH.txt'] = (
                    bench('SOLVE2D', ctx + 'stage', 'solve2D total time : 6') +
                    bench('SOLVE2D', ctx + 'final_cavgs', 'solve2D total time : 8'))
                self.files[b + 'REFINE2D_STRATEGY_BENCH.txt'] = bench(
                    'REFINE2D_STRATEGY', 'refine2D ncls : 2', 'refine2D total time : 5')
                self.files[b + 'REFINE2D_BENCH_PART1.txt'] = bench(
                    'REFINE2D', f'match2D compute route : {route.upper()}\nmatch2D spectra made in this pass : 10\n'
                    'match2D buffer fill particle bytes requested : 100\nmatch2D buffer fill particle bytes read : 120',
                    'match2D total time : 4')

    def read(self, device='m5'):
        with tarfile.open(self.root / 'sample.tar.gz', 'w:gz') as a:
            for name, data in self.files.items():
                info = tarfile.TarInfo('./' + name)
                info.size = len(data.encode())
                a.addfile(info, io.BytesIO(data.encode()))
        return collect(self.manifest, self.root, device, [1, 2])

    def test_paired_wall_means(self):
        (s,), runs, stages, passes = self.read()
        self.assertEqual((len(runs), len(stages), len(passes)), (4, 12, 4))
        self.assertEqual((s['CPU_mean_s'], s['GPU_mean_s'], s['speedup']), (45, 15, 3))
        self.assertAlmostEqual(s['GPU_sd_s'], 50 ** .5)
        self.assertEqual(s['GPU_median_A'], 7)

    def test_incomplete_or_wrong_seed(self):
        self.files['runs.txt'] = self.files['runs.txt'].replace('gpu_s2', 'gpu_s1')
        with self.assertRaisesRegex(ValueError, 'duplicate seeds'):
            self.read()

    def test_failure(self):
        self.files['runs.txt'] = self.files['runs.txt'].replace('cpu_s1 0', 'cpu_s1 1')
        with self.assertRaisesRegex(ValueError, 'failed run'):
            self.read()

    def test_mixed_revisions(self):
        self.files['cpu_s1/solve2D.log'] = self.files['cpu_s1/solve2D.log'].replace('01234567', '76543210')
        with self.assertRaisesRegex(ValueError, 'mixed SIMPLE revisions'):
            self.read()

    def test_cpu_fallback(self):
        key = 'gpu_s2/1_solve2D/BENCH/REFINE2D_BENCH_PART1.txt'
        self.files[key] = self.files[key].replace('GPU', 'CPU')
        with self.assertRaisesRegex(ValueError, 'compute route'):
            self.read()

    def test_wrong_device(self):
        with self.assertRaisesRegex(ValueError, 'Blackwell'):
            self.read('blackwell')
