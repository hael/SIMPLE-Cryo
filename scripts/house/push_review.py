#!/usr/bin/env python3
"""push_review.py -- what the maintainer reads before a push: the Review-before-push lines of commits.

    scripts/house/push_review.py list [REVISIONS]   the commits no remote has yet (or those of REVISIONS, as
                                                    git rev-list takes them), each with its mark
    scripts/house/push_review.py pre-push ...       git's pre-push hook
    scripts/house/push_review.py commit-msg FILE    git's commit-msg hook

An agent that commits ends its message with `Review-before-push: none`, or with what a person has to read before
the commit is pushed and why (push_review.md says what counts). `list` shows the marks: READ for a commit to read,
ok for `none`, and `?` for a commit without the line, which nobody judged. Status 0, or 2 outside a git checkout.

The hooks are installed per clone with `git config core.hooksPath scripts/house/githooks`. pre-push stops the
first push of a set of marked commits and lists them; the same push again goes through, and so does a push
without a marked commit. commit-msg refuses a commit made under Claude Code (CLAUDECODE=1) without the line; a
person's commit is not asked for one. Python 3.7, standard library only.
"""
import hashlib
import os
import re
import subprocess
import sys

MARK = re.compile(r'^Review-before-push:[ \t]*(.*)$', re.M | re.I)
NULL = '0' * 40
SEEN = 'push_review.seen'


def marks(message):
    """the values of the Review-before-push lines of a message; None when it has none"""
    found = [m.strip() for m in MARK.findall(message)]
    return found if found else None


def to_read(found):
    """the reasons among the marks: all that is not `none` or empty"""
    return [m for m in found or [] if m and m.lower().rstrip('.') != 'none']


def git(*args):
    done = subprocess.run(('git', '--no-optional-locks') + args, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          universal_newlines=True)
    return done.returncode, done.stdout


def commits(revisions):
    """[(sha, subject, marks)] of git rev-list REVISIONS, newest first; None outside a checkout"""
    status, out = git('rev-list', *revisions)
    if status:
        return None
    rows = []
    for sha in out.split():
        _, message = git('show', '-s', '--format=%B', sha)
        rows.append((sha, message.split('\n', 1)[0], marks(message)))
    return rows


def report(rows, out):
    reading = [r for r in rows if to_read(r[2])]
    unjudged = [r for r in rows if r[2] is None]
    out.write('%d commit(s): %d to read before pushing, %d without a Review-before-push line\n'
              % (len(rows), len(reading), len(unjudged)))
    for sha, subject, found in rows:
        tag = 'READ' if to_read(found) else '?' if found is None else 'ok'
        out.write('  %-4s %s %s\n' % (tag, sha[:9], subject))
        for reason in to_read(found):
            out.write('         %s\n' % reason)
    return reading


def pushed_ranges(lines):
    """the rev-list arguments of each ref a push updates, from the lines git gives a pre-push hook"""
    out = []
    for line in lines:
        words = line.split()
        if len(words) != 4 or words[1] == NULL:
            continue
        out.append([words[1], '--not', '--remotes'] if words[3] == NULL else [words[3] + '..' + words[1]])
    return out


def pre_push(lines):
    rows, seen = [], set()
    for revisions in pushed_ranges(lines):
        for row in commits(revisions) or []:
            if row[0] not in seen:
                seen.add(row[0])
                rows.append(row)
    reading = [r for r in rows if to_read(r[2])]
    if not reading:
        return 0
    key = hashlib.sha256('\n'.join(sorted(r[0] for r in reading)).encode()).hexdigest()
    status, path = git('rev-parse', '--git-path', SEEN)
    path = path.strip()
    if status == 0 and os.path.isfile(path) and open(path).read().strip() == key:
        sys.stderr.write('push_review: %d commit(s) marked for reading, shown before; pushing\n' % len(reading))
        return 0
    report(rows, sys.stderr)
    if status:
        return 0
    with open(path, 'w') as fh:
        fh.write(key + '\n')
    sys.stderr.write('push_review: read the commits marked READ, then push again to send them\n')
    return 1


def commit_msg(path, environ):
    if environ.get('CLAUDECODE') != '1':
        return 0
    with open(path, encoding='utf-8', errors='replace') as fh:
        message = '\n'.join(line for line in fh.read().split('\n') if not line.startswith('#'))
    if marks(message) is not None:
        return 0
    sys.stderr.write('push_review: a commit an agent makes ends with one of\n'
                     '    Review-before-push: none\n'
                     '    Review-before-push: <what the maintainer has to read before pushing, and why>\n'
                     'scripts/house/push_review.md says what counts.\n')
    return 1


def selftest():
    cases = [
        (marks('subject\n\nbody\n'), None),
        (marks('s\n\nReview-before-push: none\n'), ['none']),
        (to_read(marks('s\n\nReview-before-push: None.\n')), []),
        (to_read(marks('s\n\nreview-before-push: the master now writes the sample\nReview-before-push: none\n')),
         ['the master now writes the sample']),
        (to_read(None), []),
        (pushed_ranges(['refs/heads/a 1111 refs/heads/a 2222', 'refs/heads/b 3333 refs/heads/b ' + NULL,
                        '(delete) ' + NULL + ' refs/heads/c 4444', 'short']),
         [['2222..1111'], ['3333', '--not', '--remotes']]),
    ]
    return ['case %d' % n for n, (got, wanted) in enumerate(cases, 1) if got != wanted]


def main(argv):
    if argv[:1] == ['--self-test']:
        bad = selftest()
        for name in bad:
            print('push_review: %s is judged wrongly' % name)
        return 1 if bad else 0
    if argv[:1] == ['list']:
        rows = commits(argv[1:] or ['HEAD', '--not', '--remotes'])
        if rows is None:
            sys.stderr.write('push_review: not a git checkout, or no such revisions\n')
            return 2
        report(rows, sys.stdout)
        return 0
    if argv[:1] == ['pre-push']:
        return pre_push(sys.stdin.read().split('\n'))
    if argv[:1] == ['commit-msg'] and len(argv) == 2:
        return commit_msg(argv[1], os.environ)
    sys.stderr.write(__doc__)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
