"""The generator of the program pages (scripts/command_reference.py) on a small registry of its own."""
import contextlib
import copy
import io
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import command_reference as cr  # noqa: E402


def entry(key, **changes):
    out = dict(key=key, keytype='num', label='Size', help='Size of the box', placeholder='', required=False,
               has_default=True, default=8.0, visibility='advanced', options=[])
    out.update(changes)
    return out


def program(name, inputs=(), **changes):
    about = dict(name=name, category='c', category_display_name='Tools', category_order=10, display_name='A Tool',
                 summary='Does one thing', help='is a program to do one thing', executable='simple_exec',
                 visibility='standard', requires_project=False, requirements=[])
    about.update(changes)
    out = {key: [] for key, _ in cr.SECTIONS}
    out['program'] = about
    out['search controls'] = list(inputs)
    return out


class CommandReference(unittest.TestCase):

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = folder.name
        os.makedirs(os.path.join(self.root, 'docs', 'reference'))
        with open(os.path.join(self.root, 'mkdocs.yml'), 'w') as handle:
            handle.write('nav:\n  - Reference:\n%s\n%s\n      - Last: last.md\n' % (cr.NAV_START, cr.NAV_END))
        self.registry = {'alpha': program('alpha', [entry('box')]), 'beta': program('beta')}

    def run_script(self, *args, registry=None):
        path = os.path.join(self.root, 'registry.json')
        with open(path, 'w') as handle:
            json.dump(registry or self.registry, handle)
        self.out, self.err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(self.out), contextlib.redirect_stderr(self.err):
            return cr.main(['--root', self.root, '--registry', path] + list(args))

    def path(self, name):
        return os.path.join(self.root, cr.PAGES, name)

    def test_written_pages_pass_the_check(self):
        self.assertEqual(self.run_script('--check'), 1)
        self.assertEqual(self.run_script(), 0)
        self.assertEqual(self.run_script('--check'), 0)
        with open(os.path.join(self.root, 'mkdocs.yml')) as handle:
            nav = handle.read()
        self.assertIn('- alpha: reference/programs/alpha.md', nav)
        self.assertTrue(nav.endswith('      - Last: last.md\n'))

    def test_check_finds_each_kind_of_drift(self):
        self.run_script()
        changed = copy.deepcopy(self.registry)
        changed['alpha']['search controls'][0]['default'] = 9.0
        self.assertEqual(self.run_script('--check', registry=changed), 1)
        self.assertIn('alpha.md: differs', self.err.getvalue())
        added = dict(self.registry, gamma=program('gamma'))
        self.assertEqual(self.run_script('--check', registry=added), 1)
        self.assertIn('gamma.md: missing', self.err.getvalue())
        removed = {'alpha': self.registry['alpha']}
        self.assertEqual(self.run_script('--check', registry=removed), 1)
        self.assertIn('beta.md: no such program', self.err.getvalue())
        self.run_script(registry=removed)
        self.assertFalse(os.path.exists(self.path('beta.md')))
        with open(self.path('alpha.md'), 'a') as handle:
            handle.write('by hand\n')
        self.assertEqual(self.run_script('--check', registry=removed), 1)

    def test_a_missing_registry_is_an_error(self):
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(cr.main(['--root', self.root, '--registry', os.path.join(self.root, 'none.json')]), 2)

    def test_defaults(self):
        self.assertEqual(cr.default_cell(entry('a', default=172740.0)), '`172740`')
        self.assertEqual(cr.default_cell(entry('a', default=0.05, units='Angstroms')), '`0.05` Å')
        self.assertEqual(cr.default_cell(entry('a', default='')), '—')
        self.assertEqual(cr.default_cell(entry('a', help='Size{8 A}')), '`8`')
        self.assertEqual(cr.default_cell(entry('a', help='Size; by default half the box')), '—')

    def test_two_defaults_fail(self):
        for bad in (entry('a', help='Size{35}'), entry('a', help='Size{35}(pixels)'), entry('a', help='Go(yes|no){yes}', default='no', options=['yes', 'no'])):
            registry = {'alpha': program('alpha', [bad])}
            self.assertEqual(self.run_script(registry=registry), 1)
            self.assertEqual(self.run_script('--check', registry=registry), 1)
            self.assertIn('alpha a: the help says', self.err.getvalue())
        self.assertEqual(self.run_script(registry={'alpha': program('alpha', [entry('a', help='Size{8 A}')])}), 0)

    def test_description(self):
        text = cr.describe(entry('a', label='Mode', help='Mode of the search(x|y|z){x}', options=['x', 'y', 'z'],
                                 activation={'key': 'go', 'equals_any': ['yes']}))
        self.assertEqual(text, 'Mode of the search. One of `x`, `y`, `z`. Used with `go=yes`.')
        self.assertEqual(cr.describe(entry('a', label='Ring', help='from 1|2 to {3} <n>')),
                         'Ring. From 1\\|2 to \\{3\\} &lt;n&gt;.')

    def test_page(self):
        need = entry('vol1', keytype='file', label='Volume', help='Volume', required=True, visibility='standard')
        other = entry('stk', keytype='file')
        group = dict(id='i', label='Input data', help='Give one', min_selected=1, max_selected=1, keys=['vol1', 'stk'])
        text = cr.page('alpha', program('alpha', [need, other, entry('box')], requires_project=True, visibility='developer',
                                        requirements=[group]), True)
        for part in ('**A Tool.** `alpha` is a program to do one thing.', 'simple_exec prg=alpha \\\n  vol1=<file>',
                     'works on a SIMPLE project', 'is for developers', '[alpha](../alpha.md)',
                     'Give exactly 1 of `vol1`, `stk`.', '## Advanced options'):
            self.assertIn(part, text)
        self.assertEqual(text.count('| `vol1` |'), 1)
        self.assertEqual(text.count('| `stk` |'), 1)
        self.assertLess(text.index('| `stk` |'), text.index('## Advanced options'))
        plain = cr.page('beta', program('beta'), False)
        self.assertIn('takes no inputs of its own', plain)
        self.assertNotIn('works on a SIMPLE project', plain)


if __name__ == '__main__':
    unittest.main()
