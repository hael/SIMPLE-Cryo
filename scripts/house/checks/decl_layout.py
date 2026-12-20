"""decl_layout -- declarations, imports and trailing comments follow the one layout of the three repositories.

The rule is declaration_layout.md and its formatter align_fortran_decls.py, both in this shared folder: a file is in
form when the formatter leaves it as it is. No ledger: every source is in form.

    scripts/house/check.py decl_layout
    scripts/house/align_fortran_decls.py FILE ...     the fix
"""
import os

from house.align_fortran_decls import reformat

NAME = 'decl_layout'
SUMMARY = 'declarations, imports and trailing comments follow the layout rule (fix: scripts/house/align_fortran_decls.py)'

# (a source out of form, the same in form); a check that misses the first or touches the second is broken
PLANTS = [
    ('subroutine f( a, bc )\n    integer, intent(in) :: a\n    real, intent(inout) :: bc\nend subroutine f',
     'subroutine f( a, bc )\n    integer, intent(in)    :: a\n    real,    intent(inout) :: bc\nend subroutine f'),
    ('module m\nuse a, only: x\nuse longer, only: y\nend module m',
     'module m\nuse a,      only: x\nuse longer, only: y\nend module m'),
    ('subroutine f()\n    integer :: n  ! two spaces\nend subroutine f',
     'subroutine f()\n    integer :: n ! two spaces\nend subroutine f'),
]


def self_test():
    for ragged, clean in PLANTS:
        if reformat(ragged) != clean or reformat(clean) != clean:
            print('decl_layout: the formatter fails its own case:\n' + ragged)
            return 1
    return 0


def breaks_layout(path):
    with open(path, encoding='utf-8', errors='surrogateescape', newline='') as fh:
        text = fh.read()
    return reformat(text) != text


def run(ctx):
    if self_test():
        return 1
    rels = ctx.sources()
    bad = [rel for rel, broken in zip(rels, ctx.map(breaks_layout, [os.path.join(ctx.root, rel) for rel in rels]))
           if broken]
    if bad:
        print('decl_layout: %d file(s) break the layout rule; run scripts/house/align_fortran_decls.py on them:'
              % len(bad))
        for rel in bad[:40]:
            print('   ' + rel)
        if len(bad) > 40:
            print('   ... and %d more' % (len(bad) - 40))
        return 1
    if ctx.verbose:
        print('decl_layout: declarations, imports and trailing comments match the formatter')
    return 0
