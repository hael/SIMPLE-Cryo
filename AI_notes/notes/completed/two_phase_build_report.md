# A two-phase build: report

Followed by, 2026-12-21: integrated with its jobs capped at the physical cores ([two_phase_build_integration.md](two_phase_build_integration.md)).
Status, 2026-12-21: the run is complete; the verdict fails. Plan: [two_phase_build.md](two_phase_build.md), whose
Progress section holds the detail of each phase. Run `two_phase_build`, unattended, on `fwl-c142338` (40 cores, 80
hardware threads, GNU Fortran 15.2.1), 2026-12-20 23:23 to 2026-12-21 03:35, base `abe7345b0`. No ruling was given.
Evidence is under `/home/elmlundho/agent_runs/two_phase_build/scratch/keep/`.

## 1. What was learned

**Verdict (decision 11): fails.** The three `two` runs at 80 jobs on A took 75.94, 75.72 and 75.20 s. Their median,
75.72 s, is above the frozen 75 s. Decisions 6 and 7 held for that arm and for every other run: objects byte for byte,
modules after decompression, 44 of 44 runs.

**Invest or accept, in numbers.** The clean compile phase with the tests (decision 9: the library's Fortran compiles,
first start to last end; medians; a job count is a number of processes on this 40-core machine):

| jobs | make today | `two` | `two_users` | the driver's one pass |
| --- | --- | --- | --- | --- |
| 80 | 125.9 s | 75.7 s | 74.6 s | 124.5 s |
| 40 | 126.8 s | 66.6 s | 64.7 s | 121.8 s |
| 24 | 141.0 s | 101.8 s | 98.4 s | 122.0 s |
| 12 | 202.9 s | 194.6 s | 187.9 s | 163.9 s |

Without the tests (tree N), make takes 116.8 s at 80 jobs and 123.1 s at 24, and `two` takes 56.6 s and 63.9 s.

A whole build adds about 8.3 s to the compile phase: configure 4.1 s (21.8 s when the tree's mlx-fortran is first
built), 1.0 s before the first library compile, 0.7 s for the archive, 1.7 s for the eight production compiles and
the seven links, and 0.8 s at the end. A build that runs the gate adds 29.9 s (the fast gate, 24.0 s of ctest, with
its static checks of 5.2 s). The install was not timed. So make's whole clean build measured 133.9 s at 80 jobs and
134.7 s at 40, configure included. The two-phase build would be about 84 s at 80 jobs and about 75 s at 40 (`two`).
These two are estimates: the driver compiled only the library.

The recompile cases (decision 12, 80 jobs, today's make):

| case | wall | compiles |
| --- | --- | --- |
| nothing changed (three runs) | 0.35 to 0.37 s | 0 |
| `touch simple_commanders_refine3D.f90` | 20.8 s | 2 |
| interface change in `simple_commanders_refine3D.f90` | 40.3 s | 14 |
| interface change in `simple_polarft_calc.f90` | 102.6 s | 340 |
| interface change in `simple_oris.f90` | 118.0 s | 789 |

**Findings.**
1. The clean build's wall time is the module chain, confirmed on the base. Make's compile phase is 125.9 s with about
   17 compiles running on average. The longest chain over the measured per-file times is 130.2 s over 48 files, and
   it ends in the commanders that import commanders.
2. Compiling the interfaces first cuts the compile phase by 40 % at 80 jobs and 47 % at 40, and does it byte for byte. Every module file that
   `-fsyntax-only` writes equals the full compile's (1,673 of 1,673). Objects compiled against those modules, in any
   order the interfaces allow, equal make's (1,015 of 1,015, in every run).
3. At 80 processes the two-phase build oversubscribes the 40 cores, which is why it missed. It keeps about 58
   compiles running and spends 4,364 CPU-s on the library's compiles alone, against 2,207 for make's whole build
   (configure, C and C++, links included). Two processes on one core each run slower. The interface compiles on the
   chain took a median 1.7 times their time in the probe, and the chain as a whole about 1.4 times: the 53 s
   front-end chain became 75 s. At 40 processes the build spends 2,646 CPU-s and takes 66.6 s. The verdict rule names 80 jobs and was not moved.
4. With few cores the two phases cost more than they save. At 12 jobs `two` takes 194.6 s against 163.9 s for the
   driver's one pass, because the front-end work (22 % of the full compile) is paid twice when no core is idle.
5. Make's own order costs 16 % at 24 jobs and 24 % at 12 against the driver's longest-chain-first order (141.0 against
   122.0 s, 202.9 against 163.9 s), with the same commands and the same graph. At 80 and 40 jobs the two are within 1 %
   and 4 %. This is independent of the two phases and bears on builds with few cores (a laptop at `-j11`); it was not
   measured on macOS.
6. `recompile.sh` is not slow in make. A no-op make takes 0.35 s; the gate (29.9 s) and the install take the rest. An
   edit of a chain commander costs 21 s. An interface change in a mid-tree module costs nearly a clean build: 789
   compiles in 118 s for `simple_oris`. By a word search, 581 of the 788 other sources recompiled for that change name
   none of `simple_oris`'s four public entities (eight API modules and eight production sources among them), and 281
   of 339 for `simple_polarft_calc` (five API modules and six production sources). That is an upper bound by text on
   what narrower imports could save, not a proof.
7. Premises corrected on the way:
   - 772 of the 1,015 objects contain their source's absolute path, and 563 module files contain the build directory.
     A control build must therefore be made at the same path.
   - `compile_commands.json` is not make's command verbatim: make turns the `__FILENAME__` define into a backslash
     plus the file name.
   - The preparation's tables missed two chain sources that failed to compile there. The front-end chain is 53.0 s,
     not 51.4 s.
8. The simulator (decision 5) is within 8 % of every measured build, with two exceptions. It is 30 % optimistic for
   the two-phase arms at 80 jobs (15 % on N), because it counts processes, not cores. It is 14 % optimistic for make at
   12 jobs, where make's order is the cause. As an instrument for ranking it needs a cost per process above the core
   count.

## 2. What changed, phase by phase

No source, CMake file or script of the repository changed. The diffs are in
`/home/elmlundho/agent_runs/two_phase_build/review/`:
- **Phase 0** (`phase_0.diff`): the plan's Progress entry. The base was measured: four clean builds, both gates, the
  identity control, the per-file times and the simulator.
- **Phase 1** (`phase_1.diff`): the plan's Progress entry. The driver was written and verified, the block of 44 runs
  was measured, and the verdict was applied.
- **Phase 2** (`phase_2.diff`):
  - the plan's status line and Progress entry;
  - the plan's row in `AI_notes/notes/README.md`;
  - one row in the "What does not work" table of `AI_notes/policies/compile_time_policy.md` (decision 14 on a failed
    verdict);
  - this report.

The tools stay in `scratch/keep/tools/`:
- `driver.py`, the two-phase driver;
- `verify.py`, manifests and the identity check;
- `simulate.py`, the list-scheduling simulator;
- `probe.py`, the per-file timer;
- `block.py` and `summarize.py`, the measurement block;
- `timeline.py` and `cases_analyze.py`, profile readers;
- `env.sh`, the build environment.

If the work goes on, a later run would move `verify.py`, `simulate.py` (with a core-aware cost) and `probe.py` into
`scripts/`. `driver.py` is a prototype, not a build system.

## 3. Decisions taken under delegation

Each is recorded in the Progress entry of its phase, and in the journals under `state/`.
- Phase 0:
  - the build environment: modules for CUDA, `gcc-toolset-15`, and `TMPDIR` unset for the gates;
  - mlx-fortran pinned to the copied clone, so that the configure's fetch of `main` could not make two trees differ;
  - the control of decision 6 built at A's own path;
  - the per-file table taken from a second full pass, with make's exact command text;
  - the test sources counted by name.
- Phase 1:
  - a timing block is one run, with a rule fixed before the block: discard a run if other processes kept more than 3
    threads busy (none was discarded);
  - identity judged against SHA-256 manifests of the Phase 0 builds;
  - the module of `production/simple_private_exec_driver.f90` left out as not a library module;
  - each driver directory deleted after its comparison.
- Phase 2:
  - the recompile cases run in tree A itself;
  - the plan's status line updated.

## 4. Deviations from the plan

- **The decision 6 control (A2):** it is A rebuilt in place, not a tree at `scratch/A2`. A build at another path
  differs in exactly the 772 objects and 563 modules that carry the path. That tree was measured as such and deleted.
- **Not measured again:** two rows of section 2's table, the `-O2`/`-O1` sums and the no-op `recompile.sh` (decision 4
  times full and front-end compiles only; decision 12a times make). The install was never timed.
- **Section 7's expectations:** the simulator's 10 % does not hold at 80 jobs for the two-phase arms, nor for make at
  12 jobs. The driver's `one` arm is not like-for-like with make at 24 and 12 jobs; there it is faster. Both are
  reported, as section 7 asks.
- **Decision 13** was not run, as the plan says for a failed verdict.
- **The static gate under the Stop hook:** after Phase 0, the session's Stop hook ran `scripts/check_tree.sh` with
  `TMPDIR=/tmp`, which is mounted `noexec`. `test_build_scripts.py` then fails with 15 `PermissionError`s. That test
  runs copies of the build scripts from `TMPDIR`; the failure has nothing to do with this run's changes. With `TMPDIR`
  on an executable directory the gate passes. No check, test or hook was changed.
- **Files:** no file outside the file table was changed.

## 5. Evidence against the base

- **Gates.** In A:
  - `scripts/check_tree.sh` passes: 21 checks, 1,020 findings in the ledger.
  - The fast gate passes: 15 of 15 entries, 24.0 s against the budget of 60 s.
  - On `repo/` after Phase 2, `scripts/check_tree.sh` passes (`logs/phase2/check_tree_repo.log`).
- **Identity:**
  - between two clean builds at one path, 1,015 of 1,015 objects and 1,673 of 1,673 modules (no exclusions);
  - every driver arm, before the block and in each of its runs, against the manifests;
  - make's own runs in the block, the same way;
  - 44 of 44 identical.
- **Noise floor:** the spread of the three make runs at 80 jobs is 0.54 s. `two_users` beats `two` by 1.2 s at 80
  jobs, just over twice that spread, and by 1.9 s at 40.
- **Load:** every timing block started below a one-minute load of 3. Other processes kept at most 1.33 hardware
  threads busy during any run.
- **Tables:**
  - `tables/block.tsv` and `tables/block_summary.md` (the block);
  - `tables/cases.txt` (the recompile cases);
  - `tables/sim_*.txt` (the simulator);
  - `tables/full.tsv` and `tables/syntax.tsv` (the per-file times).
- **Logs:** under `logs/`, `logs/phase1/` and `logs/phase2/`. The profiles are under `profiles/`.

## 6. Left open for the maintainer

Reported, not gated:
- **Whether two phases are worth an integration despite the verdict.** At 40 jobs they give 64.7 to 66.6 s against
  127 s, byte for byte. Two things in Phase 1 bear on it. Most of the miss at 80 jobs comes from oversubscribing the
  cores. Make's own order loses at few jobs. Any integration needs its own plan (decision 1), with the job count tied
  to cores rather than hardware threads, and with macOS measured.
- **The policy's stale numbers**, to correct or not:
  - "A clean build runs about 900 compiles with the tests and about 740 without": the base runs 1,035 and 763 compile
    commands (1,023 and 751 of them Fortran).
  - "Test code is about a fifth of the summed compile time": 38 % by name (782 of 2,034 CPU-s).
- **The import cascade.** Of the sources an interface change in `simple_oris` recompiles, 581 of 788 name none of its
  public entities; for `simple_polarft_calc`, 281 of 339. Narrower imports, and the umbrella API modules in particular,
  look worth a run. That run would use the compiler probe of the `simple-dead-code` skill, which was not run here.
- **A small base defect:** the define in `cmake/CompilerConfig.cmake` gives every object `__FILENAME__` with a leading
  backslash, so error messages print `\simple_syslib.f90`.
- **`scripts/tests/test_build_scripts.py` fails when `TMPDIR` is on a `noexec` file system**, as in this session's
  environment.

Follow-up runs, if wanted:
- macOS and machines with fewer cores (named open in the plan, not measured);
- make's order against a longest-chain-first order at few jobs;
- the cascade of narrower imports.

Data-dependent items: none.

## 7. The tree against the base

`git status --porcelain`:

```
 M AI_notes/notes/README.md
 M AI_notes/notes/completed/two_phase_build.md
 M AI_notes/policies/compile_time_policy.md
?? AI_notes/notes/completed/two_phase_build_report.md
```

`git diff --stat` (tracked files; the report is new and untracked):

```
 AI_notes/notes/README.md                  |   2 +-
 AI_notes/notes/completed/two_phase_build.md | 266 +++++++++++++++++++++++++++++-
 AI_notes/policies/compile_time_policy.md  |   1 +
 3 files changed, 267 insertions(+), 2 deletions(-)
```

Both are also in `logs/phase2/git_status.txt`. The report adds 232 lines.

## 8. Commit message

```
Measure a two-phase build: interfaces first cuts the compile phase 40 %, misses the 75 s bar

The run two_phase_build (2026-12-20/21, fwl-c142338, base abe7345b0) built
SIMPLE's library with a driver outside the build. It compiles every module's
interface first (-fsyntax-only) and each object as soon as the interfaces it
imports exist. Objects and modules were byte-identical to make's in 44 of 44
runs. With tests, the clean compile phase went from 125.9 s to 75.7 s at 80
jobs and from 126.8 s to 66.6 s at 40. The fixed bar of 75 s at 80 jobs was
missed (median 75.72 s) because twice the tasks oversubscribe 40 cores, so
nothing is integrated.

Records the run's Progress and report, a row in the compile-time policy's
"What does not work", and the plan's row in the notes index. No source,
CMake file or script changes.

Review-before-push: the policy gains a row, and the report leaves the
policy's stale numbers (compile counts, the tests' share) and an integration
at 40 jobs to the maintainer's decision.
```
