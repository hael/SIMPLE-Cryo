"""The values the UI-default generator (scripts/default_audit.py) resolves."""
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import default_audit as da  # noqa: E402


class DefaultAudit(unittest.TestCase):

    def test_literals_and_products(self):
        for text, value in (('29*60', '1740'), ('29.0*60.0', '1740'), ('8.', '8.'), ("'yes'", 'yes'), ('N', '7')):
            self.assertEqual(da.is_literal(text, {'n': '7'})[0], value)
        for text in ('29*n2', 'f(3)', 'a*2'):
            self.assertIsNone(da.is_literal(text, {})[0])

    def test_a_file_s_own_constants_go_first(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'a.f90'
            path.write_text('real, parameter :: LP = 6.0\ninteger, parameter :: TWICE = 1\n'
                            'integer, parameter :: TWICE = 2\ninteger, parameter :: DERIVED = f(2)\n')
            seen = da.with_file_constants(path, {'lp': '20.', 'twice': '9', 'derived': '9', 'shared': '3'})
        self.assertEqual(seen, {'lp': '6.0', 'shared': '3'})

    def test_every_executable_is_followed(self):
        # every router an entry program calls leads its programs to commanders, the stream programs' among them
        root = Path(__file__).resolve().parents[2]
        procedures = da.extract_procedures(sorted((root / 'src/main/exec').rglob('*.f90')))
        for executable in ('simple_exec', 'single_exec', 'simple_viewer'):
            routers, _ = da.extract_entry_rules(root, executable, {})
            routes = da.extract_router_routes(root, procedures, executable, routers, {})
            own = {r for r in routers if any(p.path.stem.startswith(executable + '_') for p in procedures.get(r, []))}
            self.assertEqual(sorted({r[0]['router'] for r in routes.values()}), sorted(own), executable)
            self.assertEqual([p for p, r in routes.items() if r[0]['commander_type'] is None], [], executable)
        self.assertIn('master', da.extract_router_routes(root, procedures, 'simple_exec', ['exec_stream_commander'], {}))


if __name__ == '__main__':
    unittest.main()
