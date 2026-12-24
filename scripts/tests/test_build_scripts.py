"""Exercise the build entry points in a disposable checkout without a compiler, and the parallel runner of the
static gate's checks."""
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'scripts'))
import mlx_cuda_preflight as preflight
from house import check
from house.fsrc import depth0, strip_comment
FRESH = ('compile_clean.sh', 'compile_debug.sh', 'compile_gui.sh')


class MetalToolchain(unittest.TestCase):
    def selection(self):
        output = StringIO()
        with patch.object(sys, 'platform', 'darwin'), patch.object(sys, 'argv', ['preflight', '--json']), \
                redirect_stdout(output):
            self.assertEqual(preflight.main(), 0)
        return json.loads(output.getvalue()).get('developer_dir', '')

    def test_xcode_fallback(self):
        xcode = '/Applications/Xcode.app/Contents/Developer'
        tools = '/Library/Developer/CommandLineTools'
        with patch.dict(os.environ, {}, clear=True), patch.object(preflight, 'run', return_value=tools) as select, \
                patch.object(Path, 'is_dir', return_value=True) as installed:
            self.assertEqual(self.selection(), xcode)
            select.assert_called_once_with(['xcode-select', '-p'])
            installed.return_value = False
            self.assertEqual(self.selection(), '')
            installed.return_value = True
            select.return_value = '/Applications/Xcode-beta.app/Contents/Developer'
            self.assertEqual(self.selection(), '')
            select.return_value = tools
            os.environ['DEVELOPER_DIR'] = '/custom/Xcode.app'
            self.assertEqual(self.selection(), '')


class PixiCudaEnvironment(unittest.TestCase):
    """The preflight's --pixi-cuda: whether this host runs the cuda environment of a pixi.toml"""
    MANIFEST = ('[feature.cuda]\nplatforms = ["linux-64"]\n\n[feature.cuda.dependencies]\n'
                'cuda-version = "13.5.*"\ncudnn = "9.*"\n')

    def runs(self, text, host=('Linux', 'x86_64'), driver=13050, device=True):
        with patch.object(Path, 'read_text', return_value=text), \
                patch.object(preflight.platform, 'system', return_value=host[0]), \
                patch.object(preflight.platform, 'machine', return_value=host[1]), \
                patch.object(preflight, 'driver_with_devices', return_value=object() if device else None), \
                patch.object(preflight, 'driver_version', return_value=driver):
            return preflight.runs_pixi_cuda(Path('pixi.toml'))

    def test_the_host_runs_the_cuda_environment(self):
        self.assertTrue(self.runs(self.MANIFEST))
        self.assertTrue(self.runs(self.MANIFEST, driver=14000))
        self.assertFalse(self.runs(self.MANIFEST, driver=12080))  # a driver that runs CUDA 12 only
        self.assertFalse(self.runs(self.MANIFEST, device=False))  # no visible GPU
        self.assertFalse(self.runs(self.MANIFEST, host=('Linux', 'aarch64')))
        self.assertFalse(self.runs(self.MANIFEST, host=('Darwin', 'arm64')))
        self.assertFalse(self.runs('[dependencies]\ncuda-version = "13.5.*"\n'))  # no cuda environment

    def test_the_checkouts_manifest_has_a_cuda_environment(self):
        platforms, major = preflight.pixi_cuda((ROOT / 'pixi.toml').read_text())
        self.assertIn('linux-64', platforms)
        self.assertGreaterEqual(major, 13)


class BuildScripts(unittest.TestCase):
    def setUp(self):
        # Honour TMPDIR. Otherwise prefer the checkout, since /tmp may be mounted noexec.
        parent = os.environ.get('TMPDIR') or (ROOT if os.access(ROOT, os.W_OK) else None)
        tmp = tempfile.TemporaryDirectory(prefix='SIMPLE_TEST_build_', dir=parent)
        self.addCleanup(tmp.cleanup)
        self.cwd = Path(tmp.name)
        self.root = self.cwd / 'source tree'
        self.build = self.root / 'build'
        self.build.mkdir(parents=True)
        (self.root / 'src').mkdir()
        scripts = self.root / 'scripts'
        scripts.mkdir()
        for name in FRESH + ('recompile.sh',):
            shutil.copy(ROOT / name, self.root)
        for path in (ROOT / 'scripts').glob('simple_build*.sh'):
            shutil.copy(path, scripts)
        self.log = self.cwd / 'steps'
        self.env = dict(os.environ, HOME=str(self.cwd), STEP_LOG=str(self.log),
                        PATH=str(self.cwd) + os.pathsep + os.environ['PATH'],
                        NICE_PYTHON3=str(self.cwd / 'nice-python'), CMAKE_BUILD_PARALLEL_LEVEL='3')
        for name in ('SIMPLE_BUILD_DIR', 'SIMPLE_NO_PIXI', 'SIMPLE_PIXI_ENV', 'SIMPLE_CMAKE_ARGS', 'PIXI_PROJECT_ROOT',
                     'PIXI_ENVIRONMENT_NAME', 'CONDA_PREFIX', 'FC'):
            self.env.pop(name, None)
        self.stub('nice-python', 'echo 3.12')
        self.stub('cmake', '''step configure "$@"
while [[ $1 != -B && $# -gt 0 ]]; do shift; done
mkdir -p "$2"''')
        self.stub('make', 'if [[ $* == *install* ]]; then step install "$@"; else step compile "$@"; fi')
        self.stub('source tree/scripts/check_tree.sh', 'step static "$@"')
        self.stub('source tree/scripts/run_fast_gate.sh', 'step gate "$@"')

    def stub(self, name, body):
        path = self.cwd / name
        path.write_text('''#!/bin/bash
step() {
    echo "$*" >> "$STEP_LOG"
    if [[ $1 == "$FAIL" ]]; then exit 17; fi
}
''' + body + '\n')
        path.chmod(0o755)

    def build_with(self, script, *args, fail='', status=0):
        self.log.write_text('')
        result = subprocess.run([str(self.root / script)] + list(args), cwd=self.cwd,
                                env=dict(self.env, FAIL=fail), stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, universal_newlines=True)
        self.assertEqual(result.returncode, status, result.stdout)
        self.commands = self.log.read_text().splitlines()
        return [line.split()[0] for line in self.commands]

    def test_fresh_builds(self):
        for script, option in zip(FRESH, ('-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_BUILD_TYPE=Debug', '-DNICE=ON')):
            with self.subTest(script=script):
                args = ['--traps'] if script == 'compile_debug.sh' else []
                self.assertEqual(self.build_with(script, *args),
                                 ['static', 'configure', 'compile', 'gate', 'install'])
                self.assertIn(option, self.commands[1])
                self.assertIn('-DBUILD_TESTS=ON', self.commands[1])
                self.assertNotIn('USE_ARCHOPT', self.commands[1])
                self.assertIn('-j3', self.commands[2])
                self.assertIn('--after-static', self.commands[3])
                if args:
                    self.assertIn('-DSIMPLE_DEBUG_TRAPS=ON', self.commands[1])
                if script == 'compile_gui.sh':
                    self.assertIn(self.env['NICE_PYTHON3'], self.commands[1])

    def test_exclusions_keep_static_checks_and_protect_callers_build(self):
        other = self.cwd / 'build'
        other.mkdir()
        marker = other / 'keep'
        marker.touch()
        for script in FRESH:
            with self.subTest(script=script):
                self.assertEqual(self.build_with(script, '--exclude-tests', '--exclude-gtk',
                                                 '--exclude-mlx', '--exclude-archopt', '--jobs', '2'),
                                 ['static', 'configure', 'compile', 'install'])
                self.assertTrue(marker.exists())
                for option in ('BUILD_TESTS', 'USE_GTK', 'USE_MLX', 'USE_ARCHOPT'):
                    self.assertIn('-D' + option + '=OFF', self.commands[1])
                self.assertIn('-j2', self.commands[2])

    def test_failures_stop_before_the_next_step(self):
        steps = ['static', 'configure', 'compile', 'gate', 'install']
        for index, step in enumerate(steps):
            with self.subTest(step=step):
                self.assertEqual(self.build_with('compile_debug.sh', fail=step, status=17), steps[:index+1])

    def test_early_exit_preserves_the_existing_build(self):
        marker = self.build / 'keep'
        marker.touch()
        self.assertEqual(self.build_with('compile_clean.sh', '--help'), [])
        self.assertEqual(self.build_with('compile_clean.sh', '--jobs=0', status=1), [])
        self.assertEqual(self.build_with('compile_clean.sh', '--traps', status=1), [])
        self.env['NICE_PYTHON3'] = str(self.cwd / 'missing')
        self.assertEqual(self.build_with('compile_gui.sh', status=1), [])
        self.assertEqual(self.build_with('compile_clean.sh', fail='static', status=17), ['static'])
        self.assertTrue(marker.exists())

    def test_standalone_gate_checks_the_tree(self):
        shutil.copy(ROOT / 'scripts' / 'run_fast_gate.sh', self.root / 'scripts')
        self.stub('nproc', 'echo 2')
        self.stub('ctest', 'step ctest')
        self.stub('python', 'case "$1" in *command_reference.py) step reference ;; *) step budget ;; esac')
        (self.build / 'CTestTestfile.cmake').touch()
        (self.build / 'CMakeCache.txt').write_text('SIMPLE_PYTHON3:INTERNAL=' + str(self.cwd / 'python') + '\n')
        args = ('scripts/run_fast_gate.sh', str(self.build))
        self.assertEqual(self.build_with(*args), ['static', 'reference', 'ctest', 'budget'])
        self.assertEqual(self.build_with(*args, '--after-static'), ['reference', 'ctest', 'budget'])
        self.assertEqual(self.build_with(*args, fail='reference', status=1), ['static', 'reference'])
        self.assertEqual(self.build_with(*args, fail='static', status=17), ['static'])
        # A fast test that compiles a GPU kernel fails the gate, and the next run starts without what it left.
        self.stub('ctest', 'step ctest; mkdir -p "$MLX_PTX_CACHE_DIR"; touch "$MLX_PTX_CACHE_DIR/custom_kernel_planted.cu"')
        self.assertEqual(self.build_with(*args, status=1), ['static', 'reference', 'ctest', 'budget'])
        self.stub('ctest', 'step ctest')
        self.assertEqual(self.build_with(*args), ['static', 'reference', 'ctest', 'budget'])

    def test_missing_cmake_is_not_a_broken_rule(self):
        # A minimal copy prevents the nested gate from running this test again.
        scripts = self.root / 'scripts'
        (scripts / 'house').mkdir()
        for name in ('check_tree.sh', 'house/gate.sh'):
            shutil.copy(ROOT / 'scripts' / name, scripts / name)
        (scripts / 'tests').mkdir()
        for suite in (ROOT / 'scripts/tests').glob('test_*.py'):
            (scripts / 'tests' / suite.name).write_text(
                "import unittest\nclass Stub(unittest.TestCase):\n    def test_pass(self): pass\n")
        shared = scripts / 'house' / 'check.py'
        shared.write_text("print('shared checks ran')\n")
        path = self.cwd / 'no cmake'
        path.mkdir()
        for name in ('dirname', 'mktemp', 'rm', 'tail', 'cat', 'grep', 'wc', 'tr', 'head', 'sed'):
            (path / name).symlink_to(shutil.which(name))
        result = subprocess.run(['/bin/bash', str(scripts / 'check_tree.sh'), sys.executable],
                                env=dict(self.env, PATH=str(path)), stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, universal_newlines=True)
        self.assertEqual(result.returncode, 2, result.stdout)
        self.assertIn('NOT RUN', result.stdout)
        self.assertIn('cmake', result.stdout)
        self.assertIn('shared checks ran', result.stdout)
        shared.write_text("raise SystemExit(1)\n")
        result = subprocess.run(result.args, env=dict(self.env, PATH=str(path)), stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, universal_newlines=True)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('FAILED', result.stdout)

    def test_incremental_compiler_options_and_python(self):
        python = self.cwd / 'nice-python'
        cache = self.build / 'CMakeCache.txt'
        cache.write_text('BUILD_TESTS:BOOL=ON\nSIMPLE_PYTHON3:INTERNAL=' + str(python) + '\n')
        self.build_with('recompile.sh', '--with-tests')
        self.assertEqual(self.commands[0], 'static ' + str(python))
        self.assertNotIn('USE_ARCHOPT', self.commands[1])
        self.assertEqual(self.build_with('recompile.sh', '--with-tests', '--exclude-archopt'),
                         ['static', 'configure', 'compile', 'gate', 'install'])
        self.assertIn('-DUSE_ARCHOPT=OFF', self.commands[1])
        python.unlink()
        self.build_with('recompile.sh', '--with-tests')
        self.assertEqual(self.commands[0], 'static')

    def test_incremental_build(self):
        build = self.cwd / 'other build'
        prefix = self.cwd / 'prefix'
        (build / 'production').mkdir(parents=True)
        (prefix / 'bin').mkdir(parents=True)
        stale = (build / 'CTestTestfile.cmake',)
        # the executables simple_exec replaced, as an earlier build left them (names in two pieces: cli_chain)
        retired = [where / ('simple_' + name) for where in (build / 'production', prefix / 'bin')
                   for name in ('private_exec', 'stream', 'test_exec', 'persistent_worker')]
        cache = build / 'CMakeCache.txt'

        def tree(tests):
            cache.write_text('BUILD_TESTS:BOOL=' + tests + '\nCMAKE_INSTALL_PREFIX:PATH=' + str(prefix) + '\n')
            for path in stale + tuple(retired):
                path.touch()
        args = ('recompile.sh', '--build-dir', build.name)
        # By default the tests leave the tree, with no static checks and no gate, and their executables go too.
        tree('ON')
        self.assertEqual(self.build_with(*args), ['configure', 'compile', 'install'])
        self.assertIn('-DBUILD_TESTS=OFF', self.commands[0])
        self.assertIn(str(build), self.commands[1])
        self.assertFalse(any(path.exists() for path in stale))
        self.assertFalse(any(path.exists() for path in retired))
        tree('OFF')
        self.assertEqual(self.build_with(*args), ['compile', 'install'])
        self.assertEqual(self.build_with(*args, '--no-gate'), ['compile', 'install'])
        # --with-tests is the form before a commit: the tests come back with the static checks and the gate.
        self.assertEqual(self.build_with(*args, '--with-tests'), ['static', 'configure', 'compile', 'gate', 'install'])
        self.assertIn('-DBUILD_TESTS=ON', self.commands[1])
        tree('ON')
        self.assertEqual(self.build_with(*args, '--with-tests'), ['static', 'compile', 'gate', 'install'])
        # a build with the tests removes the retired executables too, and keeps its test list
        self.assertFalse(any(path.exists() for path in retired))
        self.assertTrue(all(path.exists() for path in stale))
        self.assertEqual(self.build_with(*args, '--with-tests', '--no-gate'), ['static', 'compile', 'install'])
        self.assertEqual(self.build_with(*args, '--with-tests', '--exclude-tests'), ['configure', 'compile', 'install'])
        self.assertFalse(any(path.exists() for path in stale))
        tree('ON')
        (self.root / 'src' / 'extra.f90').touch()
        self.assertEqual(self.build_with(*args, '--with-tests', fail='configure', status=17), ['static', 'configure'])
        self.assertEqual(self.build_with(*args, fail='configure', status=17), ['configure'])
        self.assertTrue(all(path.exists() for path in stale))


    def test_run_tests_refuses_a_tree_without_tests(self):
        shutil.copy(ROOT / 'run_tests.sh', self.root)
        self.stub('ctest', 'step ctest "$@"')
        (self.build / 'CTestTestfile.cmake').touch()
        cache = self.build / 'CMakeCache.txt'
        cache.write_text('BUILD_TESTS:BOOL=OFF\n')
        result = subprocess.run([str(self.root / 'run_tests.sh'), 'list'], cwd=self.cwd, env=self.env,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
        self.assertEqual(result.returncode, 2, result.stdout)
        self.assertIn('recompile.sh --with-tests', result.stdout)
        self.assertFalse(self.log.exists() and self.log.read_text())
        cache.write_text('BUILD_TESTS:BOOL=ON\n')
        self.assertEqual(self.build_with('run_tests.sh', 'list'), ['ctest'])

    def test_pixi_fftw(self):
        self.assertNotRegex((ROOT / 'pixi.toml').read_text(), r'(?m)^\s*fftw\s*=')
        self.assertNotIn('/fftw-', (ROOT / 'pixi.lock').read_text())
        dependencies = (ROOT / 'cmake/Dependencies.cmake').read_text()
        self.assertIn('build_pinned_fftw("${SIMPLE_NUMERICS_CACHE_ROOT}" "${name}")', dependencies)
        recipe = (ROOT / 'cmake/PinnedFFTW.cmake').read_text()
        self.assertIn('set(flags "-O3 -fno-fast-math")', recipe)
        self.assertIn('"CFLAGS=${flags}"', recipe)
        self.assertIn('URL_HASH "SHA256=${hash}"', recipe)
        self.assertNotRegex(recipe, r'-(ffast-math|Ofast)\b')

    def stub_pixi(self):
        # The stub enters the "environment" as pixi run does: it names the checkout and runs the command after --.
        (self.root / 'pixi.toml').touch()
        self.stub('pixi', '''step pixi "$@"
while [[ $# -gt 0 && $1 != -- ]]; do
    if [[ $1 == --manifest-path ]]; then manifest=$2; fi
    if [[ $1 == --environment ]]; then environment=$2; fi
    shift
done
shift
PIXI_PROJECT_ROOT=$(dirname "$manifest") PIXI_ENVIRONMENT_NAME=$environment CONDA_PREFIX=/env exec "$@"''')

    def test_pixi_reruns_the_script_inside_its_environment(self):
        self.stub_pixi()
        self.assertEqual(self.build_with('compile_clean.sh', '--exclude-gtk'),
                         ['pixi', 'static', 'configure', 'compile', 'gate', 'install'])
        self.assertIn('--manifest-path ' + str(self.root / 'pixi.toml') + ' --environment default -- '
                      + str(self.root / 'compile_clean.sh') + ' --exclude-gtk', self.commands[0])
        self.assertIn('-DUSE_GTK=OFF', self.commands[2])
        self.assertIn('-DPython3_EXECUTABLE:FILEPATH=/env/bin/python3', self.commands[2])
        self.env['SIMPLE_PIXI_ENV'] = 'cuda'
        self.build_with('compile_debug.sh')
        self.assertIn('--environment cuda', self.commands[0])
        self.assertEqual(self.build_with('compile_clean.sh', '--help'), [])
        self.env['SIMPLE_NO_PIXI'] = '1'
        self.assertEqual(self.build_with('compile_clean.sh'), ['static', 'configure', 'compile', 'gate', 'install'])

    def stub_gpu_host(self):
        # A Linux host on every machine the tests run on, unless $KERNEL names another. python3 is the preflight: it
        # records its arguments in the file returned here and answers with the exit status $GPU.
        self.stub('uname', 'echo "${KERNEL:-Linux}"')
        self.stub('python3', 'echo "$*" >> "$STEP_LOG.gpu"\nexit $GPU')
        self.env.pop('KERNEL', None)
        return Path(str(self.log) + '.gpu')

    def test_a_gpu_host_builds_in_the_cuda_environment(self):
        self.stub_pixi()
        asked = self.stub_gpu_host()
        for gpu, args, environment in (('0', [], 'cuda'), ('1', [], 'default'), ('0', ['--exclude-mlx'], 'default')):
            with self.subTest(gpu=gpu, args=args):
                self.env['GPU'] = gpu
                self.assertEqual(self.build_with('compile_clean.sh', *args)[0], 'pixi')
                self.assertIn('--environment ' + environment + ' --', self.commands[0])
        self.assertEqual(asked.read_text().splitlines(),
                         ['-I ' + str(self.root / 'scripts' / 'mlx_cuda_preflight.py') + ' --pixi-cuda '
                          + str(self.root / 'pixi.toml')] * 2)
        # only Linux has the cuda environment: a Mac takes the default one and is not asked for a GPU
        asked.unlink()
        self.env.update(GPU='0', KERNEL='Darwin')
        self.build_with('compile_clean.sh')
        self.assertIn('--environment default --', self.commands[0])
        self.assertFalse(asked.exists())
        del self.env['KERNEL']
        self.env.update(GPU='0', SIMPLE_PIXI_ENV='default')
        self.build_with('compile_debug.sh')
        self.assertIn('--environment default --', self.commands[0])
        # recompile.sh keeps the environment whose compilers configured the tree, whatever the GPU
        del self.env['SIMPLE_PIXI_ENV']
        cache = self.build / 'CMakeCache.txt'
        for gpu, environment in (('1', 'cuda'), ('0', 'default')):
            with self.subTest(tree=environment):
                self.env.update(GPU=gpu, FC=str(self.root / '.pixi' / 'envs' / environment / 'bin' / 'gfortran'))
                cache.write_text('BUILD_TESTS:BOOL=OFF\nCMAKE_Fortran_COMPILER:FILEPATH=' + self.env['FC'] + '\n')
                self.assertEqual(self.build_with('recompile.sh')[-3:], ['pixi', 'compile', 'install'])
                self.assertIn('--environment ' + environment + ' --', self.commands[0])
        self.assertFalse(asked.exists())

    def test_a_pixi_task_moves_to_the_environment_of_the_build(self):
        # pixi run build starts the script inside the default environment: on a GPU host it moves to cuda, once.
        self.stub_pixi()
        asked = self.stub_gpu_host()
        fresh = ['static', 'configure', 'compile', 'gate', 'install']
        self.env.update(PIXI_PROJECT_ROOT=str(self.root), PIXI_ENVIRONMENT_NAME='default', CONDA_PREFIX='/env', GPU='0')
        self.assertEqual(self.build_with('compile_clean.sh', '--exclude-gtk'), ['pixi'] + fresh)
        self.assertIn('--environment cuda -- ' + str(self.root / 'compile_clean.sh') + ' --exclude-gtk', self.commands[0])
        self.assertEqual(len(asked.read_text().splitlines()), 1)
        # it stays where it is when that is the build's environment
        for inside, gpu, chosen in (('default', '1', ''), ('cuda', '0', ''), ('default', '0', 'default')):
            with self.subTest(inside=inside, gpu=gpu, chosen=chosen):
                self.env.update(PIXI_ENVIRONMENT_NAME=inside, GPU=gpu, SIMPLE_PIXI_ENV=chosen)
                self.assertEqual(self.build_with('compile_clean.sh'), fresh)
        self.env.update(PIXI_ENVIRONMENT_NAME='default', SIMPLE_PIXI_ENV='', GPU='0')
        self.assertEqual(self.build_with('compile_clean.sh', '--exclude-mlx'), fresh)
        # pixi run recompile follows the tree's environment
        self.env['FC'] = str(self.root / '.pixi' / 'envs' / 'cuda' / 'bin' / 'gfortran')
        (self.build / 'CMakeCache.txt').write_text('BUILD_TESTS:BOOL=OFF\nCMAKE_Fortran_COMPILER:FILEPATH='
                                                   + self.env['FC'] + '\n')
        self.assertEqual(self.build_with('recompile.sh')[0], 'pixi')
        self.assertIn('--environment cuda --', self.commands[0])

    def test_inside_pixi_the_platform_arguments_reach_cmake(self):
        (self.root / 'pixi.toml').touch()
        self.env.update(PIXI_PROJECT_ROOT=str(self.root), CONDA_PREFIX='/env', SIMPLE_CMAKE_ARGS='-DA=1 -DB=two')
        self.build_with('compile_clean.sh', '-DB=three')
        configure = self.commands[1]
        self.assertIn('-DA=1 -DB=two', configure)
        self.assertLess(configure.index('-DB=two'), configure.index('-DB=three'))
        self.build_with('compile_gui.sh')
        self.assertNotIn('/env/bin/python3', self.commands[1])

    def test_cmake_definitions_pass_through(self):
        self.build_with('compile_clean.sh', '-DUSE_GTK=OFF', '-DSIMPLE_MLXF_SOURCE_DIR=/a b')
        self.assertTrue(self.commands[1].endswith('-DUSE_GTK=OFF -DSIMPLE_MLXF_SOURCE_DIR=/a b'), self.commands[1])
        self.assertIn('-G Unix Makefiles', self.commands[1])
        (self.build / 'CMakeCache.txt').write_text('BUILD_TESTS:BOOL=OFF\n')
        self.build_with('recompile.sh', '-DUSE_MLX=OFF')
        self.assertEqual(self.commands[0].split()[0], 'configure')
        self.assertIn('-DUSE_MLX=OFF', self.commands[0])
        self.assertNotIn('BUILD_TESTS', self.commands[0])
        self.assertEqual(self.build_with('compile_clean.sh', '-D', status=1), [])

    def test_incremental_stops_on_another_toolchain(self):
        cache = self.build / 'CMakeCache.txt'
        cache.write_text('BUILD_TESTS:BOOL=ON\nCMAKE_Fortran_COMPILER:FILEPATH=/opt/a/bin/gfortran\n')
        self.env['FC'] = '/opt/b/bin/gfortran'
        result = subprocess.run([str(self.root / 'recompile.sh')], cwd=self.cwd, env=self.env,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('/opt/a/bin/gfortran', result.stdout)
        self.assertIn('compile_clean.sh', result.stdout)
        self.assertFalse(self.log.exists() and self.log.read_text())
        self.env['FC'] = '/opt/a/bin/gfortran'
        self.assertEqual(self.build_with('recompile.sh'), ['configure', 'compile', 'install'])

class HouseCheckRunner(unittest.TestCase):
    """check.py spreads file loops over processes and runs `all` a check a process; both give what one process gives"""

    def test_map_keeps_the_order_in_place_and_spread(self):
        ctx = check.Context(str(ROOT), jobs=2)
        lines = ['x = %d ! note %d' % (i, i) for i in range(3 * check.MAP_ITEMS_PER_JOB)]
        for items in (lines[:5], lines):
            self.assertEqual(ctx.map(strip_comment, items), ['x = %d ' % i for i in range(len(items))])
        calls = ['f(a, b), %d' % i for i in range(3 * check.MAP_ITEMS_PER_JOB)]
        self.assertEqual(ctx.map(depth0, calls, ','), [7] * len(calls))

    def test_map_sources_reads_where_it_runs(self):
        parent = os.environ.get('TMPDIR') or (ROOT if os.access(ROOT, os.W_OK) else None)
        with tempfile.TemporaryDirectory(prefix='SIMPLE_TEST_house_', dir=parent) as tmp:
            rels = ['f%03d.f90' % i for i in range(3 * check.MAP_ITEMS_PER_JOB)]
            for i, rel in enumerate(rels):
                Path(tmp, rel).write_text('!' * i)
            self.assertEqual(check.Context(tmp, jobs=2).map_sources(len, rels), list(range(len(rels))))

    def test_checks_apart_report_what_one_process_reports(self):
        err = StringIO()
        with redirect_stdout(StringIO()), redirect_stderr(err):
            statuses, counts, below = check.run_apart(str(ROOT), False, ['visibility', 'no_such_check'], 2)
        ctx = check.Context(str(ROOT), jobs=1)
        with redirect_stdout(StringIO()):
            status = check.run_check('visibility', ctx)
        self.assertEqual(statuses, [status, 2])
        self.assertEqual(counts, ctx.counts)
        self.assertEqual(below, ctx.below)
        self.assertIn('unknown check no_such_check', err.getvalue())


if __name__ == '__main__':
    unittest.main()
