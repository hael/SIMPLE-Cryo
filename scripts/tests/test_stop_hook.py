"""Exercise the Stop hook of Claude Code sessions in a disposable checkout with a stand-in static gate."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
HOOK = ROOT / 'scripts' / 'house' / 'on_stop.sh'
# the stand-in gate counts its runs and ends as the control file says: "<status> <what it prints>"
GATE = '''#!/bin/bash
echo run >> "$GATE_RUNS"
read -r status text < "$GATE_CONTROL"
echo "$text"
exit "$status"
'''


class StopHook(unittest.TestCase):
    def setUp(self):
        parent = os.environ.get('TMPDIR') or (ROOT if os.access(ROOT, os.W_OK) else None)
        tmp = tempfile.TemporaryDirectory(prefix='SIMPLE_TEST_hook_', dir=parent)
        self.addCleanup(tmp.cleanup)
        self.cwd = Path(tmp.name)
        self.repo = self.cwd / 'checkout'
        (self.repo / 'scripts').mkdir(parents=True)
        (self.repo / 'scripts' / 'check_tree.sh').write_text(GATE)
        (self.repo / 'source.f90').write_text('first\n')
        self.control = self.cwd / 'control'
        self.runs = self.cwd / 'runs'
        (self.cwd / 'tmp').mkdir()
        self.env = dict(os.environ, HOME=str(self.cwd), TMPDIR=str(self.cwd / 'tmp'), GIT_CONFIG_NOSYSTEM='1',
                        CLAUDE_PROJECT_DIR=str(self.repo), GATE_CONTROL=str(self.control), GATE_RUNS=str(self.runs))
        self.git('init', '-q')
        self.git('add', 'scripts/check_tree.sh', 'source.f90')
        self.git('-c', 'user.name=test', '-c', 'user.email=test@example.org', 'commit', '-q', '-m', 'base')
        self.gate(0, 'check_tree: passed')

    def git(self, *args):
        subprocess.run(('git',) + args, cwd=str(self.repo), env=self.env, check=True,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def gate(self, status, text):
        self.control.write_text('%d %s\n' % (status, text))

    def gate_runs(self):
        return len(self.runs.read_text().split()) if self.runs.exists() else 0

    def edit(self, text, name='source.f90'):
        (self.repo / name).write_text(text)

    def hook(self, *args, session='s1'):
        return subprocess.run(('bash', str(HOOK)) + args, cwd=str(self.cwd), env=self.env,
                              input=json.dumps({'session_id': session, 'hook_event_name': 'Stop'}),
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)

    def test_unchanged_tree_runs_no_gate(self):
        self.gate(1, 'a finding the session did not cause')
        self.assertEqual(self.hook('baseline').returncode, 0)
        done = self.hook()
        self.assertEqual((done.returncode, done.stdout, self.gate_runs()), (0, '', 0))

    def test_without_baseline_the_gate_runs_once(self):
        self.assertEqual(self.hook().returncode, 0)
        self.assertEqual(self.hook().returncode, 0)
        self.assertEqual(self.gate_runs(), 1)

    def test_resume_keeps_the_baseline(self):
        self.hook('baseline')
        self.edit('second\n')
        self.hook('baseline')
        self.hook()
        self.assertEqual(self.gate_runs(), 1)

    def test_failure_sends_back_once_per_finding(self):
        self.hook('baseline')
        self.edit('second\n')
        self.gate(1, 'use_only: source.f90:1')
        back = self.hook()
        self.assertEqual(back.returncode, 2)
        self.assertIn('use_only: source.f90:1', back.stderr)
        self.assertIn("maintainer's work in progress", back.stderr)
        self.assertTrue(back.stdout.strip())
        self.edit('third\n')
        again = self.hook()
        self.assertEqual(again.returncode, 0)
        self.assertIn('still fails', json.loads(again.stdout)['systemMessage'])
        quiet = self.hook()
        self.assertEqual((quiet.returncode, quiet.stdout, self.gate_runs()), (0, '', 2))

    def test_at_most_three_returns_then_a_pass_resets(self):
        self.hook('baseline')
        codes = []
        for n in range(5):
            self.edit('edit %d\n' % n)
            self.gate(1, 'finding %d' % n)
            codes.append(self.hook().returncode)
        self.assertEqual(codes, [2, 2, 2, 0, 0])
        self.edit('repaired\n')
        self.gate(0, 'check_tree: passed')
        self.assertEqual(self.hook().returncode, 0)
        self.edit('broken again\n')
        self.gate(1, 'a new finding')
        self.assertEqual(self.hook().returncode, 2)

    def test_gate_that_cannot_run_lets_go(self):
        self.hook('baseline')
        self.edit('second\n')
        self.gate(2, 'check_tree: NOT RUN')
        done = self.hook()
        self.assertEqual(done.returncode, 0)
        self.assertIn('could not run', json.loads(done.stdout)['systemMessage'])

    def test_untracked_content_and_sessions_are_told_apart(self):
        self.hook('baseline')
        self.edit('new module\n', name='new.f90')
        self.hook()
        self.edit('new module, changed\n', name='new.f90')
        self.hook()
        self.assertEqual(self.gate_runs(), 2)
        self.hook(session='s2')
        self.assertEqual(self.gate_runs(), 3)


if __name__ == '__main__':
    unittest.main()
