# Review instructions

SIMPLE computes the maps, class averages and alignments that people publish. The worst a change can do here is
make a result wrong while every run still finishes and the output looks right. The rules of the repository are
in `AGENTS.md` and the policies it names; this page only says how to weigh what a review finds.

## What Important means here

- A number changes and no test says so: a normalisation, an origin, a sign, a unit, an index base, a band limit
  or a seed. The same holds for a tolerance that is widened, or an expected value that is edited, in the change
  whose code it judges.
- The even and odd halves stop being independent: particles, references or noise spectra of one half reach the
  other before the FSC is taken.
- A second writer of the project: a worker or a strategy routine that writes the `sp_project` file its master
  owns, or code that reads again from disk what `build` already holds and then acts on the older copy.
- A restart, or a later stage, that picks up a file an earlier run left and takes it for its own.
- The GPU route (`mlx=yes`) departs from the host route (`mlx=no`) by more than the bound of its test. The host
  route is the reference.
- Shared state written inside an OpenMP region, or a guard and the access it protects in one expression:
  Fortran evaluates both.
- A check made weaker to let the change through: a ledger count raised, a test or an assertion removed, a
  budget raised without its reason.

## Always check

- A claim about behaviour names a file and a line. A claim that nothing uses a procedure comes from the compiler
  probe (`scripts/probe_entity_users.py`), not from a search.
- If a defect is one case of a pattern, say so and list the other cases, so that all of them are fixed.
- When a command-line key is added or changed: the parameter, its parsing, the UI metadata, the commander and
  the exec router changed together, and both values of an opt-in key have a test.
- When a type gains state: `kill` releases it and can be called twice.
- When a test is added: it ends in assertions, its expected values come from outside the code under test, its
  seed is fixed and it leaves no files.
- When a routine is added: no owner of the same computation already exists
  (`.github/skills/simple-modern-fortran/references/library_owners.md`).
- When something a page under `docs/` names is renamed or removed: the page changed too.

## Do not report

- What the static gate checks (`scripts/check_tree.sh`): the layout of declarations, `use, only:`, module
  visibility, the `!@descr:` line, comments that cite documents, import tiers, the order of optional arguments,
  the registry of tests.
- Generated files: `AI_notes/specification/fortran-indexes/`, `AI_notes/specification/code_base_map.md`,
  `scripts/house/MANIFEST`.
- Third-party code under `.deps/` and anything in a build tree.

## Cap the nits

Style, naming and wording are Nits. Report at most five Nits per review, the five that would help a reader most.
