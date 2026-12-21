"""Exercise scripts/simple_lib_build.py without a compiler: its parsers, and whole builds of a toy library through a
stand-in Fortran compiler that keeps gfortran's contract on module files."""
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import sys
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'scripts'))
import simple_lib_build as slb  # noqa: E402

# The stand-in compiler. A module file holds the module's specification part (the lines before `contains`) and is
# written only when that changes, as gfortran does; a compile fails when a module it reads is not there yet; an
# object holds the source and the content of every module file it read, so an object compiled against a stale
# module differs from a fresh build's.
FAKE_FC = textwrap.dedent('''\
    import hashlib, os, re, sys
    args = sys.argv[1:]
    log = os.environ['FAKE_FC_LOG']
    jdir = [a[2:] for a in args if a.startswith('-J')][-1]
    incs = [jdir] + [a[2:] for a in args if a.startswith('-I')]
    src = args[args.index('-c') + 1]
    obj = args[args.index('-o') + 1] if '-o' in args else None
    text = open(src).read()
    if 'SYNTAX ERROR' in text:
        sys.stderr.write('%s: Error: planted\\n' % src)
        sys.exit(1)
    def find(name):
        for d in incs:
            p = os.path.join(d, name)
            if os.path.exists(p):
                return open(p).read()
        sys.stderr.write('%s: Fatal Error: cannot open module file %s\\n' % (src, name))
        sys.exit(1)
    read = []
    for m in re.finditer(r'^\\s*use\\s+(\\w+)', text, re.M):
        read.append(find(m.group(1).lower() + '.mod'))
    sm = re.search(r'^\\s*submodule\\s*\\((\\w+)\\)\\s*(\\w+)', text, re.M)
    if sm:
        read.append(find(sm.group(1).lower() + '.smod'))
    spec = text.split('contains')[0]
    outs = []
    mm = re.search(r'^\\s*module\\s+(\\w+)\\s*$', text, re.M)
    if mm:
        outs = [(mm.group(1).lower() + '.mod', spec), (mm.group(1).lower() + '.smod', spec)]
    if sm:
        outs = [(sm.group(1).lower() + '@' + sm.group(2).lower() + '.smod', spec)]
    for name, content in outs:
        p = os.path.join(jdir, name)
        if not (os.path.exists(p) and open(p).read() == content):
            open(p + '.tmp', 'w').write(content)
            os.replace(p + '.tmp', p)
    with open(log, 'a') as fh:
        fh.write('%s %s\\n' % ('ifc' if obj is None else 'obj', os.path.basename(src)))
    if obj:
        open(obj, 'w').write(hashlib.sha1((text + '\\0'.join(read)).encode()).hexdigest())
''')

# The stand-in archiver: the archive lists its members with the hash of each.
FAKE_AR = textwrap.dedent('''\
    import hashlib, sys
    out, members = sys.argv[2], sys.argv[3:]
    with open(out, 'w') as fh:
        for m in members:
            fh.write('%s %s\\n' % (m, hashlib.sha1(open(m, 'rb').read()).hexdigest()))
''')

TOY = {
    # base <- mid <- top, base <- side; base_impl is a submodule of base; leaf reads top and nothing reads it
    'base.f90': 'module base\nimplicit none\ninteger, parameter :: NB = 1\ncontains\n! body 1\nend module base\n',
    'base_impl.f90': 'submodule (base) base_impl\ncontains\n! impl 1\nend submodule base_impl\n',
    'mid.f90': 'module mid\nuse base, only: NB\nimplicit none\ninteger, parameter :: NM = 2\ncontains\nend module mid\n',
    'top.f90': 'module top\nuse mid, only: NM\nimplicit none\ninteger, parameter :: NT = 3\ncontains\nend module top\n',
    'side.f90': 'module side\nuse base\nimplicit none\ncontains\nend module side\n',
    'leaf.f90': 'module leaf\nuse top\nuse, intrinsic :: iso_c_binding\nimplicit none\ncontains\nend module leaf\n',
    # reads a module of another library (as mlx-fortran's), found on the include path
    'uses_ext.f90': 'module uses_ext\nuse extlib\nimplicit none\ncontains\nend module uses_ext\n',
}


class Parsers(unittest.TestCase):
    def test_split_command_matches_shlex(self):
        for cmd in ['gfortran -DX=1 -I/a/b -c /s/x.f90 -o x.o',
                    """gfortran -D__FILENAME__='"\\$(notdir \\$<)"' -O3 -J../modules -c /s/y.f90 -o y.o""",
                    'gcc "-DNAME=a b" -c x.c', "cc -D'Q=\"z\"' -c q.c"]:
            self.assertEqual(slb.split_command(cmd), shlex.split(cmd), cmd)

    def test_filename_define_becomes_the_base_name(self):
        e = {'directory': '/b/src', 'file': '/s/src/x.f90',
             'command': """gfortran -D__FILENAME__='"\\$(notdir \\$<)"' -J../modules -c /s/src/x.f90 -o O/x.f90.o"""}
        s = slb.Source(e, '/b/src/O', '/b/state')
        self.assertIn('-D__FILENAME__="x.f90"', s.args)
        self.assertEqual(s.moddir, '/b/modules')
        self.assertEqual(s.rel, 'x.f90.o')

    def test_scan_text(self):
        provides, submodule, uses, incs = slb.scan_text([
            'module simple_a\n', '  use simple_b, only: x\n', 'use :: simple_c\n', 'use, intrinsic :: iso_c_binding\n',
            'use, non_intrinsic :: simple_d\n', 'useful = 1\n', 'module procedure foo\n', 'module subroutine bar()\n',
            '#include "simple_local_flags.inc"\n', "include 'other.inc'\n", '! use simple_e\n'])
        self.assertEqual(provides, ['simple_a'])
        self.assertIsNone(submodule)
        self.assertEqual(uses, ['simple_b', 'simple_c', 'simple_d'])
        self.assertEqual(incs, ['simple_local_flags.inc', 'other.inc'])
        provides, submodule, _, _ = slb.scan_text(['submodule (simple_a:simple_a_part) simple_a_more\n'])
        self.assertEqual(provides, ['simple_a@simple_a_more'])
        self.assertEqual(submodule, ('simple_a', 'simple_a_part'))

    def test_make_jobs(self):
        self.assertEqual(slb.make_jobs('j80 --jobserver-auth=3,4'), 80)
        self.assertEqual(slb.make_jobs(' -j8 --jobserver-fds=3,4'), 8)
        self.assertEqual(slb.make_jobs('w -- '), None)
        self.assertEqual(slb.make_jobs(''), None)


class ToyBuilds(unittest.TestCase):
    def setUp(self):
        parent = os.environ.get('TMPDIR') or (ROOT if os.access(str(ROOT), os.W_OK) else None)
        tmp = tempfile.TemporaryDirectory(prefix='SIMPLE_TEST_libbuild_', dir=None if parent is None else str(parent))
        self.addCleanup(tmp.cleanup)
        self.d = Path(tmp.name)
        self.src = self.d / 'src'
        self.src.mkdir()
        (self.d / 'fake_fc.py').write_text(FAKE_FC)
        (self.d / 'fake_ar.py').write_text(FAKE_AR)
        self.log = self.d / 'compiles.log'
        os.environ['FAKE_FC_LOG'] = str(self.log)
        self.addCleanup(os.environ.pop, 'FAKE_FC_LOG', None)
        for name, text in TOY.items():
            (self.src / name).write_text(text)
        self.ext = self.d / 'ext'
        self.ext.mkdir()
        (self.ext / 'extlib.mod').write_text('extlib version 1')
        self.write_commands()

    def write_commands(self):
        build = self.d / 'build'
        (build / 'src').mkdir(parents=True, exist_ok=True)
        entries = [{'directory': str(build / 'src'), 'file': str(f),
                    'command': '%s %s -I%s -I%s -J../modules -c %s -o CMakeFiles/lib.dir/%s.o'
                               % (sys.executable, self.d / 'fake_fc.py', build / 'modules', self.ext, f, f.name)}
                   for f in sorted(self.src.glob('*.f90'))]
        (build / 'compile_commands.json').write_text(json.dumps(entries))

    def build(self, mode, state='state', expect=0):
        if self.log.exists():
            self.log.unlink()
        b = self.d / 'build'
        argv = ['--build', str(b), '--objects', str(b / 'src' / 'CMakeFiles' / 'lib.dir'),
                '--archive', str(self.d / ('lib_%s.a' % state)), '--state', str(self.d / state),
                '--ar', sys.executable, '--mode', mode, '--jobs', '4']
        # the stand-in archiver is a script: run it through the interpreter
        old = slb.subprocess.check_call
        slb.subprocess.check_call = lambda cmd, **kw: old([cmd[0], str(self.d / 'fake_ar.py')] + cmd[1:], **kw)
        try:
            from contextlib import redirect_stdout
            from io import StringIO
            with redirect_stdout(StringIO()) as out:
                rc = slb.main(argv)
        finally:
            slb.subprocess.check_call = old
        self.assertEqual(rc, expect, out.getvalue())
        return sorted(self.log.read_text().split('\n')[:-1]) if self.log.exists() else []

    def objects(self, state='state'):
        objdir = self.d / state / 'obj'
        return {p.name: p.read_text() for p in objdir.glob('*.o')}

    def fresh_objects(self, mode):
        shutil.rmtree(str(self.d / 'build' / 'modules'))
        self.build(mode, state='fresh')
        return self.objects('fresh')

    def edit(self, name, old, new):
        p = self.src / name
        text = p.read_text()
        self.assertIn(old, text)
        p.write_text(text.replace(old, new))

    def check_mode(self, mode):
        two = mode == 'two'
        first = self.build(mode)
        self.assertEqual(sorted(c for c in first if c.startswith('obj')), sorted('obj ' + n for n in TOY))
        self.assertEqual(self.build(mode), [], 'a build with nothing changed compiles nothing')

        self.edit('base.f90', '! body 1', '! body 2')
        got = self.build(mode)
        self.assertEqual(got, ['ifc base.f90', 'obj base.f90'] if two else ['obj base.f90'], 'a body edit')

        self.edit('base.f90', 'NB = 1', 'NB = 1, NB2 = 5')
        got = set(self.build(mode))
        # base's interface changed: its readers compile again; mid's own interface did not change, so top and
        # leaf do not
        for c in ('obj base.f90', 'obj base_impl.f90', 'obj mid.f90', 'obj side.f90'):
            self.assertIn(c, got)
        for c in ('obj top.f90', 'obj leaf.f90'):
            self.assertNotIn(c, got)

        os.remove(str(self.d / 'build' / 'modules' / 'top.mod'))
        self.assertIn('obj leaf.f90' if not two else 'ifc top.f90', self.build(mode), 'a missing module file')

        self.edit('mid.f90', 'NM = 2', 'NM = 7')
        got = self.build(mode)
        self.assertIn('obj top.f90', got, 'a reader of the changed module')
        self.assertNotIn('obj leaf.f90', got, 'top.mod did not change: its reader stays')

        incremental = self.objects()
        self.assertEqual(incremental, self.fresh_objects(mode), 'the rebuilt objects equal a fresh build')

        os.remove(str(self.src / 'side.f90'))
        self.write_commands()
        self.build(mode)
        self.assertNotIn('side.f90.o', self.objects())
        self.assertFalse((self.d / 'build' / 'modules' / 'side.mod').exists())
        self.assertNotIn('side.f90.o', (self.d / 'lib_state.a').read_text())

        (self.ext / 'extlib.mod').write_text('extlib version 2')
        self.assertEqual(self.build(mode), ['obj uses_ext.f90'], 'a new version of a module of another library')
        ext_mod = self.ext / 'extlib.mod'
        copy = self.ext / 'extlib.mod.copy'
        shutil.copy(str(ext_mod), str(copy))
        os.replace(str(copy), str(ext_mod))
        self.assertEqual(self.build(mode), [], "another library's install copied its module again, unchanged")

        self.edit('top.f90', 'NT = 3', 'NT = 3 ! SYNTAX ERROR')
        before = (self.d / 'lib_state.a').read_text()
        self.build(mode, expect=1)
        self.assertEqual((self.d / 'lib_state.a').read_text(), before, 'a failed build leaves the archive alone')
        self.edit('top.f90', 'NT = 3 ! SYNTAX ERROR', 'NT = 4')
        self.assertIn('obj leaf.f90', self.build(mode), 'the build after a failure catches up')

    def test_interfaces_first(self):
        self.check_mode('two')

    def test_one_pass(self):
        self.check_mode('one')

    def test_planted_staleness_is_caught(self):
        """The fresh-build comparison of check_mode fails when a reader of a changed module is not compiled."""
        real = slb.mod_token
        slb.mod_token = lambda path: os.path.exists(path)     # the build no longer sees module files change
        try:
            self.build('two')
            self.edit('base.f90', 'NB = 1', 'NB = 9')
            self.assertEqual(self.build('two'), ['ifc base.f90', 'obj base.f90'])
        finally:
            slb.mod_token = real
        self.assertNotEqual(self.objects(), self.fresh_objects('two'))


if __name__ == '__main__':
    unittest.main()
