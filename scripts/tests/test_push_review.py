"""Exercise the Review-before-push line in a disposable checkout with its own remote: the list and the two git hooks."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
HOUSE = ROOT / 'scripts' / 'house'


class PushReview(unittest.TestCase):
    def setUp(self):
        parent = os.environ.get('TMPDIR') or (ROOT if os.access(ROOT, os.W_OK) else None)
        tmp = tempfile.TemporaryDirectory(prefix='SIMPLE_TEST_push_', dir=parent)
        self.addCleanup(tmp.cleanup)
        self.cwd = Path(tmp.name)
        self.repo = self.cwd / 'checkout'
        house = self.repo / 'scripts' / 'house'
        shutil.copytree(str(HOUSE / 'githooks'), str(house / 'githooks'))
        shutil.copy(str(HOUSE / 'push_review.py'), str(house))
        self.env = dict(os.environ, HOME=str(self.cwd), GIT_CONFIG_NOSYSTEM='1', GIT_AUTHOR_NAME='test',
                        GIT_AUTHOR_EMAIL='test@example.org', GIT_COMMITTER_NAME='test',
                        GIT_COMMITTER_EMAIL='test@example.org')
        self.env.pop('CLAUDECODE', None)
        subprocess.run(('git', 'init', '-q', '--bare', str(self.cwd / 'remote.git')), env=self.env, check=True)
        self.git('init', '-q')
        self.git('config', 'core.hooksPath', 'scripts/house/githooks')
        self.git('remote', 'add', 'origin', str(self.cwd / 'remote.git'))
        self.commit('base', 'the hooks')
        self.assertEqual(self.push().returncode, 0)

    def git(self, *args, **more):
        env = dict(self.env, **more.pop('env', {}))
        return subprocess.run(('git',) + args, cwd=str(self.repo), env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, universal_newlines=True, **more)

    def commit(self, name, message, env=None):
        (self.repo / name).write_text(message)
        self.git('add', '.')
        return self.git('commit', '-q', '-m', message, env=env or {})

    def push(self):
        return self.git('push', '-q', 'origin', 'HEAD:refs/heads/main')

    def listed(self, *revisions):
        return subprocess.run((sys.executable, '-I', '-B', str(HOUSE / 'push_review.py'), 'list') + revisions,
                              cwd=str(self.repo), env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              universal_newlines=True)

    def test_self_test(self):
        done = subprocess.run((sys.executable, '-I', '-B', str(HOUSE / 'push_review.py'), '--self-test'))
        self.assertEqual(done.returncode, 0)

    def test_list_tells_the_three_marks_apart(self):
        self.commit('a', 'a person, no line')
        self.commit('b', 'an agent, nothing to read\n\nReview-before-push: none')
        self.commit('c', 'an agent, a boundary\n\nReview-before-push: the worker now writes the project')
        out = self.listed().stdout
        self.assertIn('3 commit(s): 1 to read before pushing, 1 without a Review-before-push line', out)
        self.assertRegex(out, r'READ \w{9} an agent, a boundary\n +the worker now writes the project')
        self.assertRegex(out, r'ok   \w{9} an agent, nothing to read')
        self.assertRegex(out, r'\?    \w{9} a person, no line')
        self.assertIn('1 commit(s): 0 to read', self.listed('HEAD~2..HEAD~1').stdout)

    def test_list_outside_a_checkout(self):
        # Without TMPDIR the scratch directory can be inside SIMPLE. Stop Git before it finds that checkout.
        env = dict(self.env, GIT_CEILING_DIRECTORIES=str(self.cwd.resolve().parent))
        done = subprocess.run((sys.executable, '-I', '-B', str(HOUSE / 'push_review.py'), 'list'), cwd=str(self.cwd),
                              env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(done.returncode, 2)

    def test_unmarked_commits_are_pushed_at_once(self):
        self.commit('a', 'a person, no line')
        self.commit('b', 'an agent\n\nReview-before-push: none')
        self.assertEqual(self.push().returncode, 0)
        self.assertIn('0 commit(s)', self.listed().stdout)

    def test_marked_commit_stops_the_first_push_only(self):
        self.commit('c', 'an agent, a default\n\nReview-before-push: the default of nparts changed')
        first = self.push()
        self.assertNotEqual(first.returncode, 0)
        self.assertIn('the default of nparts changed', first.stderr)
        self.assertIn('push again', first.stderr)
        self.assertIn('1 commit(s): 1 to read', self.listed().stdout)
        second = self.push()
        self.assertEqual(second.returncode, 0)
        self.assertIn('shown before', second.stderr)
        self.assertIn('0 commit(s)', self.listed().stdout)

    def test_another_marked_commit_stops_the_push_again(self):
        self.commit('c', 'one\n\nReview-before-push: first reason')
        self.assertNotEqual(self.push().returncode, 0)
        self.commit('d', 'two\n\nReview-before-push: second reason')
        again = self.push()
        self.assertNotEqual(again.returncode, 0)
        self.assertIn('second reason', again.stderr)
        self.assertEqual(self.push().returncode, 0)

    def test_commit_of_an_agent_needs_the_line(self):
        agent = {'CLAUDECODE': '1'}
        refused = self.commit('e', 'an agent forgets', env=agent)
        self.assertNotEqual(refused.returncode, 0)
        self.assertIn('Review-before-push: none', refused.stderr)
        self.assertEqual(self.commit('e', 'an agent\n\nReview-before-push: none', env=agent).returncode, 0)
        self.assertEqual(self.commit('f', 'a person, no line').returncode, 0)


if __name__ == '__main__':
    unittest.main()
