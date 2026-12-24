# SIMPLE

SIMPLE is a scientific cryo-EM application platform: a large modern-Fortran application with established ownership
boundaries, generated metadata and workflow-specific orchestration layers, not a narrow library.

## Where the decisions are

<!-- house:block Where the decisions are -->
These instructions bind every agent and every developer. `CLAUDE.md` and `.github/copilot-instructions.md`
only point here. The passages between `house` marks, like this one, are the same in SIMPLE, XEMA and
mlx-fortran: their text is in `scripts/house/agents_blocks.md`, SIMPLE holds the master copy, and the static
gate fails on an edit made here.

A policy states the contract the code keeps, this file states how work is done, and a skill is the summary
for a kind of task. Where a skill differs from the other two, they hold, and the difference is a defect to
fix first. Where a document differs from the code, find out which is wrong before you change either.

The documentation has two areas, one per reader (`scripts/house/documentation_policy.md`). `AI_notes/` is the
record the agents keep for each other and the maintainer: `policies/` (the contracts), `specification/` (the code
as built, with `architecture_principles.md`, the register of the rules the three share), `notes/` (one note per
piece of work) and `guides/`. Work that needs a design before code gets one living note with the contract, the
plan, the review findings and the validation criteria. `docs/` holds the pages for people. A change users can see
is written for both: in full in the record, in `docs/` as a user needs it.
<!-- house:end -->

- `AI_notes/policies/` and `AI_notes/notes/` are often more current than code comments: check them before a
  refactoring. `AI_notes/notes/README.md` indexes the open work; a plan for an agent follows
  `AI_notes/guides/how2write_agent_plans.md`.
- `AI_notes/specification/architecture_principles.md` gives the reason of each shared rule. The generated map and the
  indexes of modules, procedures and symbols are beside it; `AI_notes/README.md` has the two commands that regenerate
  them after a relevant change. A map is no authority: verify an important claim in the source, the production caller
  and the Git history.

## Before editing

<!-- house:block Before editing -->
1. See where the tree is: `git --no-optional-locks status --short --branch` and
   `git --no-optional-locks log --oneline -10`. The maintainer's uncommitted work is in the tree: preserve
   it, and do not report it as yours.
2. Read the narrowest skill for the task, and the policy it names. For Fortran, read
   `scripts/house/fortran_policy.md` and the repository's modern-fortran skill.
3. Find the owner of what you change in the generated code map, then with `rg`. Do not guess ownership from
   file names.
<!-- house:end -->

4. A checkout may hold local notes that Git ignores: `.codex/AGENTS-local.md`, and
   `.codex/branch-context/<branch>.md` with `/` in the branch's name written as `-`. Read them when they exist,
   and verify what they claim: they may describe work this checkout does not have. A branch's verified milestones
   and outstanding tests go in its note, as do machine-specific paths and private infrastructure, never here.

## Use the repo skills

Skills live in `.claude/skills/` (a symlink to `.github/skills/`, shared with Copilot and Codex). Each folder's
`CLAUDE.md` imports its guide when a file there is first read. Edit the `SKILL.md`, never the importing `CLAUDE.md`:
Claude Code drops a broken import without a word (`scripts/simple_check.py guide_imports` catches it).

- A task over several subsystems → `simple-architecture` first, then the most specific skill.
- Fortran → `simple-modern-fortran`; `simple-fortran-style` for declarations and their formatter,
  `scripts/house/align_fortran_decls.py`; `simple-utils` for the owners of shared utilities under `src/utils/`.
- A folder of `src/main` → `simple-main-<folder>`. `strategies` is split into `-parallelization`, `-search` and
  `-probabilistic`; `preprocess` is in `motion`, `image_processing` in `image`, `quality` and `cavg_quality` in
  `simple-cluster-cavgs-quality`, and `refine3D` in `simple-refine3d`.
- refine3D / solve3D sampling or reconstruction → `simple-refine3d`, then `simple-solve3d-importance-sampling`,
  `simple-frac-update-trailing` or `simple-nonuniform-regularization` if the task touches those contracts.
- 2D workflow or class-average restoration → `simple-solve2d`.
- The stream pipeline → `simple-main-stream` and the matching policy in `AI_notes/policies/stream/`; for a sieve's
  lifecycle or particle-state cleanup, `AI_notes/policies/sieving_and_rejection/ptcl_sieve_policy.md`.
- `model_cavgs_rejection` / class-average quality backend → `simple-cluster-cavgs-quality`.
- Calling code dead, unused or test-only, or making it private, deleting or renaming it → `simple-dead-code`.
- Writing or moving a page of `docs/`, or renaming or removing something a page names → `simple-docs-site`.

## Structure

- The flow of a command is `ui -> exec -> commander -> strategy/domain object`; follow it to find an owner.
- `production/` holds thin entry points. The tests of `simple_exec test=` and the `*_tester` modules are built only with
  `BUILD_TESTS=ON`, the `compile_*.sh` default (`--exclude-tests` turns them off).
- `solve3D` is de novo map determination (ab initio 3D reconstruction coupled with initial 3D refinement), `solve2D`
  its 2D equivalent, and `refine2D` the 2D counterpart of `refine3D`. Before 2026-10-03 they were named `abinitio*`
  (`src/main/abinitio/` is now `src/main/solve/`) and `cluster2D`. The old names are not aliased: use the new ones in
  code and living docs and leave the old ones in dated history docs.

## Working rules

<!-- house:block Working rules -->
- Prefer the repository's existing patterns over new abstractions. Keep a change inside the part of the code
  that owns it: a narrow fix is not a refactoring.
- Before writing a helper, look for its owner and extend it. A second copy of a routine is a defect.
- A second code path for the same computation needs a measured gain above 30 %.
- Whether new behaviour sits behind an opt-in key, and what its default is, is decided case by case with the
  maintainer. Where there is a key, validate it and test both of its paths.
- Delete dead code when you find it, with the tests that exist only for it. That code is dead is proved by the
  compiler, not by a search.
- A generated file is never edited: change its generator or its input.
- Python that the build or the gate runs uses the standard library and nothing newer than 3.7.
- A rule that reading can check gets its check in the same change, with a planted violation shown to fail. The
  findings it still allows are counted in a ledger, and a count may only fall. A rule that holds for SIMPLE,
  XEMA and mlx-fortran alike goes into SIMPLE's `scripts/house/` and is copied from there.
- Never claim a result you do not have. Say what was built and run, with the results, and what is unverified.
<!-- house:end -->

## Rules of this repository

### Layering and project I/O

`AI_notes/policies/layering_and_project_ownership_policy.md` is the rule set; read it before adding or changing a
commander, a strategy routine, a worker step or any code that reads or writes an `sp_project`. Its section 8
lists where the code does not follow it yet; do not add to that list.

- Keep orchestration in commanders, controllers and strategies, and numerical work in domain modules.
- A part of a stage that another workflow or the master runs is a strategy routine on the caller's
  `(params, build)` with a `run_<x>(cline)` entry; its commander is a thin `execute(cline)` wrapper. A strategy
  never calls a commander for a part of a stage.
- One project owner per run: workers read the file and write part files, never the project; the master merges in
  memory and writes the changed segments once per iteration. Do not read what `build` already holds.
- Shared project state (even/odd halves, the sample, sigma2) has one maker and verifying consumers
  (`ensure_field_halves`).

### Parameters, command line and interface

- Reuse `parameters`, `cmdline`, `builder`, project, and orientation APIs instead of ad hoc parsing or parallel
  configuration paths.
- In commanders, normalize and validate `cmdline` before `params%new(cline)`.
- For CLI/UI-visible behavior, update the owning parameter, parser, UI metadata, commander, exec router, and
  project/reporting paths consistently.
- Argument metadata and git-hash sources may be generated during builds: check for generated sources before
  assuming a handwritten file is authoritative.

## Fortran conventions

<!-- house:block Fortran conventions -->
`scripts/house/fortran_policy.md` is the rule set of the three repositories; `src/CLAUDE.md` loads it with the
first Fortran file a session reads. The static gate holds its rules on imports, visibility, the `!@descr:` line,
references in comments, forbidden forms, the order of optional arguments and the layout of declarations. No check
holds these:

- Stateful types have `new` and an idempotent `kill`. Constants are written in CAPITALS.
- Fortran does not short-circuit: a guard and the access it protects never share one expression.
- Run the repository's formatters on every Fortran file you touched, and on no other.
<!-- house:end -->

- Before writing a small helper, find its owner in `simple-modern-fortran`'s `references/library_owners.md`. Workflow
  constants go in `src/defs/simple_defs_<domain>.f90`, not in commanders and not in the defs modules
  `simple_core_module_api` re-exports.
- No large type (`parameters`, `cmdline`, a stage, a sieve) as a plain component: the compiler expands its whole tree
  at every declaration and assignment. Never copy a whole `parameters`; copy the fields you need. In testers, declare
  large objects `class(T), allocatable` and `allocate` them.

## Building and testing

<!-- house:block Building and testing -->
- Building and testing are part of the work, not left for the maintainer. Long runs go in the background.
- `scripts/check_tree.sh` is the static gate: every check that needs no compiler, in seconds. Every build
  script runs it first and stops on a broken rule, and `.github/workflows/static_gate.yml` runs it on every
  push. Run it before you hand work over.
- A test can fail, and its failure reaches the exit status. Expected values come from outside the code under
  test, seeds are fixed, and tests leave no files behind. The number of test processes is budgeted: add checks
  to an existing suite before adding a process. `test_environment_policy.md` is the rule set.
- A check that comes with a fix is shown to fail without it.
- A warning is fixed in the code, never silenced. `compile_time_policy.md` is the rule set for targets, flags
  and imports.
<!-- house:end -->

- The skill `verify` has the steps: `./recompile.sh --with-tests` (what changed in the existing `build/`, with the
  tests, the static checks, the fast gate and the install), the touched area's `simple_exec test=unit_<area>`
  and the high-level entries a change affects. Plain `./recompile.sh`, the developers' everyday build, leaves the
  tests, the checks and the gate out. `./compile_clean.sh` and `./compile_debug.sh` rebuild from scratch, and switch
  the build type. Do not claim that tests passed on Linux
  unless you saw their output.
- A unit test is a `simple_<thing>_tester.f90` next to its code, a sub-suite of an area suite that ends in
  `simple_test_utils` assertions; `simple_exec test=` is the only test entry. A program that only runs, prints or
  wraps commanders is not a test, and scratch programs live in a local git worktree, not in a test area.
- `SIMPLE_CTEST_BUDGET` in `production/CMakeLists.txt` fixes the number of CTest entries. Adding or removing one
  changes it and the counts in the policy's "process budget" paragraph in the same change. High-level entries are
  also rows of `src/main/commanders/test/simple_test_registry.f90`.

## Version control

<!-- house:block Version control -->
- Git is read-only by default: `status`, `log`, `diff`, `show`, `blame`, `grep` and `ls-files`, with
  `--no-optional-locks`. Never `stash`, `checkout`, `switch`, `restore`, `reset`, `clean`, `merge`, `rebase`,
  `cherry-pick` or `revert`, not even for a moment: a `stash` has undone uncommitted work before.
- Leave every change unstaged in the working tree, where the maintainer reviews it, and say which changes are
  ready. A rename or deletion the change needs is done with plain `mv` or `rm`, or described for the maintainer.
- Commit only when the maintainer asks for that commit. Add the paths it covers by name, never with a wildcard
  or `-A`, and never the maintainer's own `.claude/settings.json` unless asked. Write no attribution line.
- A commit an agent makes ends with a `Review-before-push:` line: `none`, or what the maintainer has to read
  before pushing and why (a boundary moved, a decision the request did not settle, a change users see, a check
  weakened; `scripts/house/push_review.md`). Work handed over unstaged carries the same judgement in the hand-over.
  `scripts/house/push_review.py list` shows the marks of the commits not yet pushed.
- Never push. An unattended run never commits.
<!-- house:end -->

## Maintaining these instructions

<!-- house:block Maintaining these instructions -->
After a significant task, propose a small update where a pattern or a trap is worth keeping: a contract in its
policy, a way of working here, a summary in the skill, the reason in the register, with a check where reading can
check it. Edit a skill only when the maintainer asks for it or approves it. Keep the texts short and true to what
the repository does; dates, measurements and rejected alternatives belong in the records, not here.
<!-- house:end -->
