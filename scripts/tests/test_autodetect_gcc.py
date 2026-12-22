"""Run the pre-project compiler search against isolated toolchains."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
MODULE = ROOT / 'cmake' / 'AutoDetectGCC.cmake'
MACOS_TARGET = ROOT / 'cmake' / 'MacOSTarget.cmake'


class CompilerSearchTests(unittest.TestCase):
    def setUp(self):
        # Honour TMPDIR. Otherwise prefer the checkout, since /tmp may be mounted noexec.
        parent = os.environ.get('TMPDIR') or (ROOT if os.access(ROOT, os.W_OK) else None)
        tmp = tempfile.TemporaryDirectory(prefix='SIMPLE_TEST_gcc_', dir=parent)
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for name, version in [('gfortran-16', '16.1.0'), ('gfortran-15', '15.3.0'),
                              ('gfortran', '16.2.0'), ('gcc-16', ''), ('g++-16', '')]:
            self.compiler(name, version)

    def compiler(self, name, version, status=0):
        path = self.root / name
        path.write_text('#!/bin/sh\necho "{}"\nexit {}\n'.format(version, status))
        path.chmod(0o755)

    def detect(self, settings='', **overrides):
        env = os.environ.copy()
        for key in ('FC', 'CC', 'CXX', 'CMAKE_TOOLCHAIN_FILE'):
            env.pop(key, None)
        env.update(overrides)
        script = self.root / 'probe.cmake'
        script.write_text('''cmake_minimum_required(VERSION 3.25)
set(CMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH FALSE)
set(CMAKE_FIND_USE_CMAKE_SYSTEM_PATH FALSE)
set(CMAKE_PROGRAM_PATH "{root}")
{settings}
include("{module}")
file(WRITE result "${{CMAKE_Fortran_COMPILER}};${{CMAKE_C_COMPILER}};${{CMAKE_CXX_COMPILER}}")
'''.format(root=self.root, settings=settings, module=MODULE))
        subprocess.run(['cmake', '-P', str(script)], cwd=self.root, env=env,
                       check=True, stdout=subprocess.PIPE)
        return [Path(s).name for s in (self.root / 'result').read_text().split(';')]

    def test_checks_each_name_and_picks_newest(self):
        self.assertEqual(self.detect(), ['gfortran', 'gcc-16', 'g++-16'])

    def test_skips_failed_and_old_probes_and_matches_major(self):
        self.compiler('gfortran-16', '16.1.0', 1)
        self.compiler('gfortran', '14.1.0')
        self.compiler('gcc-15', '')
        self.compiler('g++-15', '')
        self.assertEqual(self.detect(), ['gfortran-15', 'gcc-15', 'g++-15'])
        self.compiler('gfortran-15', 'invalid')
        self.assertEqual(self.detect(), ['', '', ''])

    def test_explicit_choices_win(self):
        self.assertEqual(self.detect('set(CMAKE_C_COMPILER custom CACHE FILEPATH "")', CXX='clang++'),
                         ['gfortran', 'custom', ''])
        self.assertEqual(self.detect(FC='custom'), ['', '', ''])
        self.assertEqual(self.detect('set(CMAKE_TOOLCHAIN_FILE custom)'), ['', '', ''])
        self.assertEqual(self.detect('set(CMAKE_Fortran_COMPILER custom)'), ['custom', '', ''])


class MacOSTargetTests(unittest.TestCase):
    """cmake/MacOSTarget.cmake against a stand-in sw_vers, on every platform"""
    def target(self, settings='', version='27.2.1', status=0, **overrides):
        parent = os.environ.get('TMPDIR') or (ROOT if os.access(ROOT, os.W_OK) else None)
        with tempfile.TemporaryDirectory(prefix='SIMPLE_TEST_macos_', dir=parent) as tmp:
            root = Path(tmp)
            stub = root / 'sw_vers'
            stub.write_text('#!/bin/sh\necho "{}"\nexit {}\n'.format(version, status))
            stub.chmod(0o755)
            env = dict(os.environ, PATH=tmp + os.pathsep + os.environ['PATH'])
            for key in ('MACOSX_DEPLOYMENT_TARGET', 'CMAKE_TOOLCHAIN_FILE'):
                env.pop(key, None)
            env.update(overrides)
            script = root / 'probe.cmake'
            script.write_text('set(CMAKE_HOST_APPLE TRUE)\n{}\ninclude("{}")\n'
                              'file(WRITE result "${{CMAKE_OSX_DEPLOYMENT_TARGET}}")\n'.format(settings, MACOS_TARGET))
            subprocess.run(['cmake', '-P', str(script)], cwd=tmp, env=env, check=True,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            return (root / 'result').read_text()

    def test_the_running_release_is_the_target(self):
        self.assertEqual(self.target(), '27.2.1')
        # a build tree configured before the module existed
        self.assertEqual(self.target('set(CMAKE_OSX_DEPLOYMENT_TARGET "" CACHE STRING "")'), '27.2.1')

    def test_a_named_target_wins(self):
        self.assertEqual(self.target('set(CMAKE_OSX_DEPLOYMENT_TARGET 26.2 CACHE STRING "")'), '26.2')
        self.assertEqual(self.target(MACOSX_DEPLOYMENT_TARGET='26.2'), '')  # project() reads it
        self.assertEqual(self.target('set(CMAKE_TOOLCHAIN_FILE custom)'), '')

    def test_no_target_without_a_mac_or_a_version(self):
        self.assertEqual(self.target('set(CMAKE_HOST_APPLE FALSE)'), '')
        self.assertEqual(self.target(version='unknown'), '')
        self.assertEqual(self.target(status=1), '')

    def test_it_is_set_before_the_project(self):
        lists = (ROOT / 'CMakeLists.txt').read_text()
        self.assertLess(lists.index('include(MacOSTarget)'), lists.index('\nproject('))


if __name__ == '__main__':
    unittest.main()
