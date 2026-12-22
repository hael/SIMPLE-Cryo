"""descr -- every Fortran source and every source folder says in one line what it is.

A source opens with one `!@descr: <text>` line, the only one it has, and holds at most one module or submodule.
A folder that holds sources (Fortran, and what DESCRIBED of the profile adds), and each folder above it up to its
top folder, has <folder>/<folder>.inf, which opens with such a line. The lines make the code map; more description
goes into at most five more comment lines in a Fortran file.
"""
import os

from house.fsrc import source_units

NAME = 'descr'
SUMMARY = 'every source opens with one !@descr: line and holds at most one module unit; every source folder has an .inf'
LEDGER_RULES = ['file_header']
TAG = '!@descr:'
SUFFIXES = ('.c', '.h', '.py', '.sh')


def tag_problem(lines):
    first = next((line.strip() for line in lines if line.strip()), '')
    if not first.startswith(TAG) or not first[len(TAG):].strip():
        return 'does not open with `!@descr: <text>`'
    if sum(1 for line in lines if line.strip().startswith(TAG)) > 1:
        return 'more than one !@descr: line'
    return None


def excess_header(lines):
    """Count each line beyond the sixth, so an existing long header cannot grow."""
    start = next((i for i, line in enumerate(lines) if line.strip()), len(lines))
    excess = []
    for i in range(start, len(lines)):
        line = lines[i].lstrip()
        if not line.startswith('!') or line.startswith('!$'):
            break
        if i >= start + 6:
            excess.append((i + 1, 'file header exceeds six lines including !@descr:'))
    return excess


def source_folders(ctx):
    """the folders that hold a source and those between them and their top folder"""
    found = {os.path.dirname(rel) for rel in ctx.sources()}
    more = tuple(d + '/' for d in getattr(ctx.profile, 'DESCRIBED', []))
    found |= {os.path.dirname(rel) for rel in ctx.files()
              if rel.startswith(more) and (rel.endswith(SUFFIXES) or rel.lower().endswith('.f90'))}
    tops = list(ctx.profile.FORTRAN_DIRS) + list(getattr(ctx.profile, 'DESCRIBED', []))
    out = set()
    for folder in found:
        while folder and any(folder == t or folder.startswith(t + '/') for t in tops):
            out.add(folder)
            folder = os.path.dirname(folder)
    return sorted(out)


def selftest():
    failed = 0
    for text, ok in (('!@descr: a thing\nmodule a', True), ('\n!@descr: a thing\n! more', True), ('module a', False),
                     ('!@descr:  \nmodule a', False), ('!@descr: a\n!@descr: b', False)):
        if (tag_problem(text.split('\n')) is None) != ok:
            print('descr: its %s case is judged wrongly: %r' % ('clean' if ok else 'planted', text))
            failed += 1
    header = ['', '!@descr: test'] + ['! explanation'] * 5
    if excess_header(header + ['!$ use omp_lib', '! body']) or excess_header(header + ['', '! body']):
        print('descr: a six-line header was rejected')
        failed += 1
    if [n for n, _ in excess_header(header + ['  ! seventh', '! eighth'])] != [8, 9]:
        print('descr: extra file header lines were missed')
        failed += 1
    return failed


def run(ctx):
    if selftest():
        return 1
    problems, headers = [], {}
    for rel in ctx.sources():
        lines = ctx.read(rel).split('\n')
        headers[rel] = excess_header(lines)
        problem = tag_problem(lines)
        if problem:
            problems.append('%s: %s' % (rel, problem))
        if len(source_units(lines)) > 1:
            problems.append('%s: more than one module or submodule' % rel)
    folders = source_folders(ctx)
    for folder in folders:
        inf = '%s/%s.inf' % (folder, os.path.basename(folder))
        if not os.path.isfile(os.path.join(ctx.root, inf)):
            problems.append('%s: missing (one line, `!@descr: <what the folder holds>`)' % inf)
            continue
        problem = tag_problem(ctx.read(inf).split('\n'))
        if problem:
            problems.append('%s: %s' % (inf, problem))
    for problem in problems:
        print('descr: ' + problem)
    if ctx.verbose and not problems:
        print('descr: %d sources and %d folders are described' % (len(ctx.sources()), len(folders)))
    status = ctx.judge('file_header', headers, 'keep the description and at most five more comment lines')
    return 1 if problems else status
