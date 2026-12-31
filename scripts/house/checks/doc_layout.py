"""doc_layout -- the documentation is in two areas, AI_notes/ for the agents' record and docs/ for people.

The folders of each area are those of scripts/house/documentation_policy.md, the same in the three repositories:
  - the top of AI_notes/, of AI_notes/notes/ and of docs/ holds only the policy's entries, and in docs/ those the
    profile adds (DOCS_EXTRA, what a site generator needs);
  - AI_notes/README.md, a landing page of docs/ (README.md or index.md) and AI_notes/notes/README.md exist;
  - AI_notes/CLAUDE.md and docs/CLAUDE.md import the documentation policy, so that it loads with either area;
  - no doc/ folder is left at the top of the repository: the record is AI_notes/, the pages for people docs/;
  - in notes/completed/ and notes/rejected/ no report (<work>_report.md) has its plan (<work>.md) beside it: the
    report is the record of closed work. The pairs older than the rule are in the ledger (report_record).
Files that git tracks or would track are read; the check's own plants are checked on every run.
"""
import os
import re

NAME = 'doc_layout'
SUMMARY = 'the record is in AI_notes/ and the pages for people in docs/, each with the shared folders'

NOTES = 'AI_notes'
HUMAN = 'docs'
REGISTER = NOTES + '/specification/architecture_principles.md'
POLICIES = NOTES + '/policies'
POLICY = 'scripts/house/documentation_policy.md'
TOPS = {
    NOTES: ['README.md', 'CLAUDE.md', 'policies', 'specification', 'notes', 'guides', 'history'],
    NOTES + '/notes': ['README.md', 'planned', 'completed', 'rejected', 'data'],
    HUMAN: ['README.md', 'index.md', 'CLAUDE.md', 'algorithms', 'guides', 'reference', 'release_notes', 'tutorials',
            'media'],
}
LEDGER_RULES = ['report_record']
CLOSED = (NOTES + '/notes/completed/', NOTES + '/notes/rejected/')
REPORT = '_report.md'
NEEDED = [NOTES + '/README.md', NOTES + '/CLAUDE.md', NOTES + '/notes/README.md', HUMAN + '/CLAUDE.md']
IMPORT = re.compile(r'^@(\S+)\s*$', re.M)


def layout_problems(paths, extra=()):
    """what is wrong with the documentation of a tree whose files are paths"""
    out = []
    have = set(paths)
    for folder, allowed in sorted(TOPS.items()):
        ok = set(allowed) | (set(extra) if folder == HUMAN else set())
        seen = set()
        for p in paths:
            if p.startswith(folder + '/'):
                seen.add(p[len(folder) + 1:].split('/', 1)[0])
        for entry in sorted(seen - ok):
            out.append('%s/%s: not one of the folders of %s/ (%s)' % (folder, entry, folder, ', '.join(allowed)))
    for p in NEEDED:
        if p not in have:
            out.append('%s: missing' % p)
    if HUMAN + '/README.md' not in have and HUMAN + '/index.md' not in have:
        out.append('%s/: no landing page (README.md or index.md)' % HUMAN)
    for p in sorted(have):
        if p.startswith('doc/'):
            out.append('doc/: the record belongs in %s/ and the pages for people in %s/ (%s)' % (NOTES, HUMAN, p))
            break
    return out


def plans_beside_reports(paths):
    """{report: [(1, text)]} of every report of closed work whose plan is still beside it"""
    have, out = set(paths), {}
    for p in sorted(have):
        plan = p[:-len(REPORT)] + '.md'
        if p.startswith(CLOSED) and p.endswith(REPORT) and plan in have:
            out[p] = [(1, 'the plan %s is still beside its report' % os.path.basename(plan))]
    return out


def imports_policy(folder, text):
    """does a CLAUDE.md in folder import the documentation policy"""
    for target in IMPORT.findall(text):
        if os.path.normpath(os.path.join(folder, target)) == POLICY:
            return True
    return False


GOOD = ['AI_notes/README.md', 'AI_notes/CLAUDE.md', 'AI_notes/notes/README.md', 'AI_notes/notes/planned/a.md',
        'AI_notes/specification/x.md', 'docs/CLAUDE.md', 'docs/index.md', 'docs/guides/a.md', 'docs/media/x.ai']
PLANTS = [
    (GOOD + ['AI_notes/plans/a.md'], 'AI_notes/plans'),
    (GOOD + ['AI_notes/notes/design/a.md'], 'AI_notes/notes/design'),
    (GOOD + ['docs/notes.md'], 'docs/notes.md'),
    (GOOD + ['doc/policies/a.md'], 'doc/'),
    ([p for p in GOOD if p != 'docs/index.md'], 'no landing page'),
    ([p for p in GOOD if p != 'AI_notes/CLAUDE.md'], 'AI_notes/CLAUDE.md: missing'),
]


def selftest():
    failed = 0
    if layout_problems(GOOD) or layout_problems(GOOD + ['docs/assets/a.png'], ['assets']):
        print('doc_layout: a clean tree is reported')
        failed += 1
    for paths, word in PLANTS:
        if not any(word in p for p in layout_problems(paths)):
            print('doc_layout: the plant "%s" is not caught' % word)
            failed += 1
    pair = ['AI_notes/notes/%s/w.md', 'AI_notes/notes/%s/w_report.md']
    if sorted(plans_beside_reports([p % d for p in pair for d in ('completed', 'rejected', 'planned')])) != \
            ['AI_notes/notes/completed/w_report.md', 'AI_notes/notes/rejected/w_report.md'] or \
            plans_beside_reports(['AI_notes/notes/completed/w_report.md', 'AI_notes/notes/completed/v.md']):
        print('doc_layout: a plan beside its report is judged wrongly')
        failed += 1
    if not imports_policy('AI_notes', '@../scripts/house/documentation_policy.md\n') or \
            imports_policy('docs', '@../scripts/house/fortran_policy.md\n'):
        print('doc_layout: an import of the policy is judged wrongly')
        failed += 1
    return failed


def run(ctx):
    if selftest():
        return 1
    files = ctx.files()
    problems = layout_problems(files, getattr(ctx.profile, 'DOCS_EXTRA', ()))
    for rel in (NOTES + '/CLAUDE.md', HUMAN + '/CLAUDE.md'):
        if rel in files and not imports_policy(os.path.dirname(rel), ctx.read(rel)):
            problems.append('%s: does not import %s' % (rel, POLICY))
    for p in problems:
        print('doc_layout: ' + p)
    if ctx.verbose and not problems:
        print('doc_layout: %s/ and %s/ have the shared folders' % (NOTES, HUMAN))
    status = ctx.judge('report_record', plans_beside_reports(files),
                       'the report is the record of closed work: delete its plan in the same change')
    return 1 if problems else status
