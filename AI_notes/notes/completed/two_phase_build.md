# A two-phase build: is the clean build's wall time the module chain, and can the build system remove it?

Status, 2026-12-21: run; the verdict of decision 11 fails (median 75.72 s against 75 s), nothing integrated by the run;
report in `two_phase_build_report.md`. Base: `abe7345b0` (written against `949b83cb4`).
Followed by, 2026-12-21: the maintainer had the build integrated with its jobs capped at the physical cores,
where the run measured 66.6 s against 126.8 s: [two_phase_build_integration.md](two_phase_build_integration.md).
Supersedes: none. Depends on: nothing unvalidated.

One unattended night on `fwl-c142338` (40 cores, 80 threads). Three phases, one session continued. It measures and
prototypes outside the build system; it changes no source, no CMake file and no script. It ends with a verdict by a
rule fixed here, for the maintainer's read; nothing is committed.

## 1. Why

The maintainer, 2026-12-20: the optimized build is "getting unsustainable"; `recompile.sh` is the loop in use and
"also needs to be faster"; quick compiles already use `--exclude-tests`. Earlier attempts are in
`AI_notes/policies/compile_time_policy.md` ("What does not work", "Evidence") and
`AI_notes/notes/rejected/contract_submodule_architecture.md`.

The preparation (section 2) found that on this machine the clean compile phase is the longest chain through the
module graph, 132 s predicted against 128 to 130 s observed, with about 16 of 40 cores busy on average. Neither more
cores nor leaving out the tests shortens it. A front-end-only compile (`gfortran -fsyntax-only`) writes the same
module files as a full compile and costs 22 % of it. If every module's interface is compiled first and the objects
follow without an order among them, a simulation gives 52 s. This run finds out whether a real build does that.

## 2. What the preparation found (`fwl-c142338`, GNU Fortran 15.2.1, Release with tests and MLX, 2026-12-20)

Measured without touching `build/`: every Fortran compile command of `build/compile_commands.json` (1,023) was run
again alone, 32 at a time, with its object and module output in a scratch directory and the modules read from
`build/modules`; the time is the child's user plus system seconds. The build was of 13:07 and the tree of `cc8a4341b`,
so four to seven sources failed on a stale module and are missing from the sums. The scripts and tables are in
`/home/elmlundho/tmp/ctprobe/` (`probe.py`, `analyze.py`, `whatif.py`, `full.tsv`, `syntax.tsv`, `O2.tsv`, `O1.tsv`).

| quantity | value |
| --- | --- |
| summed compile, `-O3` (the Release flags) | 2,058 CPU-s |
| summed compile, `-O2` / `-O1` | 1,761 / 1,177 CPU-s |
| summed compile, `-fsyntax-only` | 449 CPU-s (22 %) |
| test sources (275 files by name) | 793 CPU-s (39 %; the policy says a fifth) |
| longest chain, full compile times, from `depend.make` (1,015 library objects, 7,183 edges) | 131.9 s over 48 files |
| the last build's span from the first object to the library, from file times | 128 s |
| longest chain without the test sources | 127.1 s |
| longest chain, front-end times only | 51.4 s, of which `simple_commanders_test_class.f90` 15.7 s |
| module files of a front-end-only compile against those of `-O3`, decompressed | 1,666 of 1,666 identical |
| the executables' link and the archive, from file times | about 2 s and under 1 s |
| a no-op `recompile.sh`, read from file times, not timed | about 23 s, of which the fast gate 19 s |

The chain's last links are commanders that import commanders: `simple_commanders_refine3D` (20.3 s),
`simple_commanders_solve3D` (11.8 s), `single_commanders_nano3D` (6.7 s), `single_commanders_trajectory_solve3D`
(5.1 s), `simple_commanders_test_single` (10.8 s).

Simulated on the same graph and times (list scheduling, interface tasks first; a simulation of this kind
over-predicted the measured gain by about 20 % in September 2026):

| jobs | one pass | two-phase | one pass, no tests | two-phase, no tests |
| --- | --- | --- | --- | --- |
| 12 | 176 s | 208 s | 128 s | 130 s |
| 24 | 132 s | 104 s | 128 s | 65 s |
| 40 | 132 s | 62 s | 127 s | 47 s |
| 50 and more | 132 s | 52 s | 127 s | 47 s |

Releasing the interface early for single files (what a parent and submodule split buys at best) pays slowly: 118 s
after the first file, 97 s after 12, 76 s after 30, 55 s after 80. Many chains are nearly as long as the longest.

These are hypotheses for Phase 0 and Phase 1 to test, not results of this plan.

## 3. Contract

- The repository's sources, CMake files and scripts are not changed. The build system the maintainer uses is the
  same after the run as before it.
- Every build and every edit of a source (the `touch` and `probe` cases) is made in a `git archive` copy of the base
  under the run's `scratch/`, never in `repo/` and never in `/home/elmlundho/src/SIMPLE`.
- A two-phase build is accepted as the same build only by its bytes (decisions 6 and 7), never by a passing test.

## 4. Decisions and rulings

1. (2026-12-20, maintainer) The run may recommend changing the policy's rules on one library target and the Make
   generator. It changes neither; the integration is a later run with its own plan.
2. (2026-12-20, maintainer) The run has this machine for the night. The maintainer's benchmarks may run beside it:
   a timing block starts only when the one-minute load is below 3 (the idle desktop measured 1.2 to 1.3), waits
   otherwise, and has `uptime` recorded before and after. The run reads, writes its tools and analyses while it waits.
3. Trees. `scratch/A`: a `git archive` copy of the base with `/home/elmlundho/src/SIMPLE/.deps/` copied in (1 GB;
   no dependency is built again), built with `scripts/profile_build.sh clean -j 80` (Release, tests on, the default
   of its configure). `scratch/A2`: the same, built the same way, for the control of decision 6. `scratch/N`: the
   same with `--no-tests`. The two-phase builds write to directories of their own under `scratch/drv/` and read the
   configured tree, the generated sources and the dependency graph of `A` (or `N`).
4. Per-file times. Every Fortran compile of `A` is timed alone as in section 2 (32 at a time, CPU seconds, modules
   read from `A`, output to scratch), once full and once with `-fsyntax-only`. The preparation's scripts may be
   copied from `/home/elmlundho/tmp/ctprobe/`; if they are gone, section 2 says what they do.
5. The simulator. From `A`'s `src/CMakeFiles/SIMPLE4.0.0.dir/depend.make` (an object's `.mod.stamp` and `.smod.stamp`
   dependencies and each stamp's provider) and decision 4's times: the longest chain, and list scheduling at N jobs
   for one pass and for two phases. It is the instrument that ranks what a later run changes, so Phase 0 states how
   far it is from the measured build.
6. Object identity and its control. Before any two-phase build: the library's Fortran objects of `A` and `A2` are
   compared byte for byte. An object that differs between two one-pass builds is an exclusion, listed in Phase 0
   and never added to later. Every other object of a two-phase build equals `A`'s byte for byte.
7. Module identity. Every `.mod` and `.smod` the interface phase writes equals `A`'s after decompression.
8. The driver. A throwaway program (Python 3.7, standard library) in `scratch/keep/tools/`. It takes the compile
   commands of `A`'s `compile_commands.json` for the library's Fortran sources and the graph of decision 5, and runs
   them with N workers in one of four arms:
   - `one`: one task a source, the command as it is, started when the tasks of the sources it imports from have
     ended. This is make's order without make.
   - `two`: two tasks a source. The interface task is the command with `-fsyntax-only`, started when the interface
     tasks of its imports have ended. The object task is the command as it is, started on the same condition; it
     does not wait for its own interface task.
   - `two_users`: as `two`, with no interface task for a source that no other source imports from.
   - `make`: not the driver: `scripts/profile_build.sh clean`, the build as it is today.
   Interface tasks write modules to one directory, which is on the include path in the place of `A`'s
   `build/modules` and is empty at the start: `A`'s modules are never on a driver build's include path. An object
   task writes its modules to a directory that no compile reads, so two tasks never write one file. Ready tasks are
   started interface first, then by the longest chain that waits for them.
9. What is timed. The compile phase: from the start of the first Fortran compile of the library to the end of the
   last. For `make` it is read from the profile's `compile.tsv` (the library's Fortran rows); for the driver it is
   its own wall time. Configure, the C and C++ sources, the archive, the links, the gate and the install are not
   part of it; Phase 0 gives their times from `A` once, so the report can state a whole build.
10. The measurement block. Arms `make`, `one`, `two` and `two_users`, each at 80, 40, 24 and 12 jobs, on `A`
    (tests on). At 80 jobs three runs an arm, the arms taking turns; at the other counts two. Then `make` and `two`
    at 80 and 24 jobs on `N` (no tests), two runs each. A job count is a number of processes on this machine, not a
    machine with that many cores: the report says so wherever it gives one.
11. The verdict rule, fixed before the run (origin: guessed, from the simulated 52 s plus the 20 % by which the
    September simulation over-predicted, with a margin; agreed with the maintainer 2026-12-20). The idea **passes**
    if the median of the three `two` runs at 80 jobs on `A` is at most 75 s, and decisions 6 and 7 hold for that
    arm. Otherwise it **fails**. Nothing moves the number: a block run on a loaded machine is repeated under
    decision 2, not excused.
12. The recompile cases, in a tree built as `A`, with today's tools: (a) `make -j 80` with nothing changed, three
    times; (b) `profile_build.sh touch src/main/commanders/simple/simple_commanders_refine3D.f90`; (c)
    `profile_build.sh probe` on that file; (d) `probe src/main/pftc/simple_polarft_calc.f90`; (e)
    `probe src/main/ori/simple_oris.f90`. For each: the wall time, the number of compiles, the summed compile
    seconds, and the longest chain among the recompiled sources. For (d) and (e) also the number of recompiled
    sources whose text names no public entity of the probed module (by a word search): an upper bound, by text, of
    the cascade that narrower imports could remove. It is reported, not a proof (the compiler probe of the
    `simple-dead-code` skill is the proof, and is not run here).
13. The driver's incremental mode, only if decision 11 passed. A source is compiled again when its text changed or
    a module file it reads changed content: the interface task first, and the object task of the same source. Run on
    the edits of cases (c), (d) and (e), it must compile the set make compiled; a difference is listed by file with
    its reason. Its wall time stands beside make's.
14. Documents. On a fail: one row in the policy's "What does not work" table with the measured numbers. On a pass:
    no policy change (decision 1). In both: the plan's row in `AI_notes/notes/README.md` and the report. The report
    also lists the policy's numbers this run found stale (the share of the tests, the count of compiles), for the
    maintainer to correct or not.

Defaults taken without a question: the run's name `two_phase_build`; the 32 workers of decision 4; the load limit 3;
the two mid-tree files of decision 12.

## 5. Not in this plan

The integration into CMake, Ninja or any generator; a compile cache; a change of optimization level (measured in
section 2, not pursued: the maintainer benchmarks at `-O3`); splitting or slimming any source; the umbrella modules;
the fast gate's time; the Debug build; macOS and machines with fewer cores (a named open item of the report). No
file outside the file table is edited.

## 6. Change types and gates

| phase | kind | gate |
| --- | --- | --- |
| 0 | measurement of the base | `scripts/check_tree.sh` and the fast gate pass in `A`; the control of decision 6 |
| 1 | prototype outside the tree | decisions 6 and 7 for every driver arm; the rule of decision 11 |
| 2 | measurement; documents | the sets of decision 13; `scripts/check_tree.sh` on `repo/` |

## 7. Acceptance

- Decision 11's 75 s: guessed, frozen here.
- The simulator against the measured `make` arm at 80 jobs: within 10 % is expected (measured once, 131.9 s against
  128 s from file times). It is reported with its error at every job count; a larger error is a finding, not a stop.
- The `one` arm against the `make` arm at the same job count: reported. If they differ by more than 10 %, the
  driver is not a like-for-like stand-in for make, and the report says which way the comparison leans.
- Noise floor: the spread of the three `make` runs at 80 jobs. A difference between two arms smaller than twice
  that spread is called no difference.
- Reported, not gated: every number of decisions 10, 12 and 13 other than the verdict; the simulated and measured
  walls side by side.

## 8. Common rules and stop conditions

- No new parameter, key, target or flag in the repository. The tools stay in `scratch/keep/tools/`; the report
  gives their paths and says which a later run would move into `scripts/`.
- An object or module that differs under decisions 6 and 7 is diagnosed (which file, which section of the object,
  which task wrote it), never waived and never added to the exclusions.
- Never rerun a block until it passes. A block is repeated only for decision 2's load rule, and the discarded
  block stays in Progress with its load.
- The night is the budget: at 08:00 the run finishes the block it is in and writes the report from what exists.
  What was not measured is listed as not measured.
- Disk: the trees and driver directories take a few GB each; a driver directory is deleted when its arm's
  comparison is recorded. `scratch/keep/` holds the profiles, the tables and the tools.

Stop only for: the base does not build or fails its fast gate in `A`; `-fsyntax-only` does not write the modules of
some source under this compiler, so that the `two` arm cannot be built at all; a step that would need an edit
outside the file table. A failed verdict is a result, not a stop.

Gates no ruling may waive: decisions 6, 7 and 11.

## 9. Phases

### Phase 0: the base

Record the machine (`gfortran --version`, `nproc`, `uptime`) and the base (`git -C repo rev-parse HEAD`). Build `A`,
`A2` and `N` (decision 3) and run the fast gate in `A`. Compare `A` and `A2` (decision 6). Time every source
(decision 4). Write the simulator (decision 5) and run it at 80, 40, 24 and 12 jobs. From `A`'s profile and log give
the times of what decision 9 leaves out.

Exit: `A` builds and passes `scripts/check_tree.sh` and the fast gate; the exclusions of decision 6 are listed, or
there are none; Progress holds the table of section 2 measured again on the base, the simulator's prediction beside
`A`'s measured compile phase, and what the check of the code changed in this plan's premises.

### Phase 1: the two-phase build

Write the driver (decision 8). Build the `one`, `two` and `two_users` arms once at 80 jobs and check decisions 6 and
7 for each before any timing is taken. Then run the block of decision 10. Apply decision 11.

Exit: every driver arm's objects and modules are compared with `A`'s and the result is in Progress by count; the
block's table (arm, jobs, the runs, the median, the load) is in Progress with the simulator's column beside it; the
verdict is stated in one line with its three numbers.

### Phase 2: the recompile cases, the report

Run decision 12, and decision 13 if the verdict passed. Apply decision 14. Write the report,
`two_phase_build_report.md` beside this plan, in the order of the guide's section 8: what was learned, first the
verdict and the answer to "invest or accept" in numbers (the clean compile phase today and two-phase at each job
count; a whole build with decision 9's parts added; each recompile case); what was done phase by phase; decisions
taken under delegation; deviations; the evidence against the base; left open for the maintainer (the integration and
its candidates if the verdict passed, macOS, the stale policy numbers, the cascade of decision 12 if narrower
imports look worth a run); `git status --porcelain` and `git diff --stat` against the base; a commit message.

Exit: `scripts/check_tree.sh` passes on `repo/`; the report exists; `repo/` differs from the base only in the files
of the table.

### File table

| file | what | phases |
| --- | --- | --- |
| `AI_notes/notes/completed/two_phase_build.md` | Progress | 0 1 2 |
| `AI_notes/notes/completed/two_phase_build_report.md` | the report | 2 |
| `AI_notes/notes/README.md` | the plan's row | 2 |
| `AI_notes/policies/compile_time_policy.md` | on a failed verdict only: one row in "What does not work" (decision 14) | 2 |

## Progress

(one entry per phase, written by the run)

### Phase 0, 2026-12-20 23:23 to 23:52: the base

Machine `fwl-c142338` (`nproc` 80; 40 cores, two sockets), GNU Fortran 15.2.1 20260123 (`gcc-toolset-15`), CMake
3.26.5, Unix Makefiles. Base `abe7345b0af36356e0647b551cbb4327bb2343d4`: the plan's `949b83cb4` plus this plan and its
row in `AI_notes/notes/README.md`, no source change. No ruling was given. Files changed in `repo/`: this Progress entry
only. Evidence is under `/home/elmlundho/agent_runs/two_phase_build/scratch/keep/` (`logs/`, `profiles/`, `tables/`,
`tools/`). The run's journal holds the times of every step.

**Environment.** `keep/tools/env.sh` is sourced by every build: `/etc/profile.d/modules.sh` (the MLX CUDA preflight
finds `cuda/12.8` and `cudnn/9.14.0-cuda12` on `MODULEPATH`; without it the configure stops, first attempt in
`logs/build_A_attempt1_noCUDA.log`), `scl_source enable gcc-toolset-15` (the system `gfortran` is 8.5), and
`GIT_ALLOW_PROTOCOL=file`, which makes the configure's fetch of mlx-fortran fail so that every tree builds the clone
copied from the maintainer's cache, commit `4bc79cdf56af`. The static gate and the fast gate run with `TMPDIR` unset:
this session exported `TMPDIR=/tmp`, `/tmp` is mounted `noexec`, and `test_build_scripts.py` runs copied scripts from
`TMPDIR` when it is set (15 errors, `logs/check_tree_A_attempt1_TMPDIR_tmp_noexec.log`); the maintainer's shell does not
set it.

**Builds** (`scripts/profile_build.sh clean -j 80`, Release, MLX and GTK on; compile phase = the library's 1,015
Fortran compiles of `compile.tsv`, first start to last end, the two generated sources included):

| tree | start, one-minute load | end load | configure | make wall | compile phase |
| --- | --- | --- | --- | --- | --- |
| A, first build | 23:25:01, 1.87 | 12.00 | 21.8 s | 130.8 s | 126.4 s |
| A2, at `scratch/A2` | 23:29:34, 2.41 | 11.11 | 21.4 s | 129.4 s | 125.1 s |
| A, rebuilt in place (the control) | 23:34:08, 2.58 | 11.57 | 4.1 s | 129.7 s | 125.5 s |
| N, `--no-tests` (744 compiles) | 23:38:40, 2.17 | 8.23 | 21.4 s | 120.6 s | 116.8 s |

A first configure of a tree builds its own mlx-fortran (about 17 s); the control reused A's. Profiles:
`profiles/{A_build1,A2path,A_control,N}_clean_*`. The linker warns "requires executable stack" for three objects
(`json_value_module`, `simple_stream_stage_pool2D`, `simple_commanders_cavgs`): base, recorded, not judged.

**Exit items.**
- `A` builds (four builds, all `RC=0`). `scripts/check_tree.sh` passes in A: 21 checks, 1,020 findings in the ledger,
  5.2 s (`logs/check_tree_A.log`). The fast gate passes in A: 15 of 15 entries, ctest 24.0 s against the budget of 60 s,
  29.9 s for `run_fast_gate.sh` with its static checks (`logs/fast_gate_A.log`, `logs/ctest_fast.log*`).
- Decision 6: **no exclusions.** A's first build and the control agree in 1,015 of 1,015 library Fortran objects and
  1,673 of 1,673 module files (`logs/cmp_A_build1_vs_control_{objects,modules}.txt`, empty). The control is a second
  clean build at A's own path, not at `scratch/A2`, for the reason in the first finding below.
- Section 2's table measured again on the base, and the simulator beside A's measured compile phase: the two tables
  below. What the check of the code changed in the premises: the findings below.

| quantity | preparation (`cc8a4341b`) | base (`abe7345b0`) |
| --- | --- | --- |
| Fortran compile commands / library objects / graph edges | 1,023 / 1,015 / 7,183 | 1,023 / 1,015 / 7,182 (plus 12 C and C++) |
| sources that failed alone | 4 to 7 (stale module) | 0 of 1,023, both passes |
| summed compile, `-O3` | 2,058 CPU-s | 2,039 CPU-s (a first pass: 2,032; per file median difference 1.0 %, 90th percentile 3.3 %) |
| summed compile, `-O2` / `-O1` | 1,761 / 1,177 CPU-s | not measured again (decision 4 times full and front end only) |
| summed compile, `-fsyntax-only` | 449 CPU-s (22 %) | 451 CPU-s (22 %) |
| test sources by name (`tester`, `/test/`, `simple_test_*`, `simple_commanders_test*`) | 275 files, 793 CPU-s (39 %) | 274 files, 782 CPU-s (38 % of the library's 2,034) |
| longest chain, full times | 131.9 s over 48 files | 130.2 s over 48 files, ending in `simple_commanders_test_highlevel_suite.f90` |
| measured span, first library compile to last | 128 s (file times, first object to library) | 126.4 / 125.1 / 125.5 s (`compile.tsv`, three builds) |
| longest chain without the test sources | 127.1 s | 125.8 s over 47 files, ending in `single_exec_api.f90` |
| longest chain, front-end times | 51.4 s, `simple_commanders_test_class.f90` 15.7 s | 53.0 s over 43 files, `simple_commanders_test_class.f90` 16.3 s |
| modules of `-fsyntax-only` against `-O3` | 1,666 of 1,666 identical | 1,673 of 1,673 identical, and identical to A's `build/modules` |
| archive; links of the executables | under 1 s; about 2 s | 0.7 s after the last library compile; 1.7 s for 7 executables |
| no-op `recompile.sh` | about 23 s, gate 19 s | not measured here (decision 12a, Phase 2) |

The chain's last links are the same commanders as in section 2: `simple_commanders_refine3D` 19.9 s,
`simple_commanders_solve3D` 11.7 s, `single_commanders_nano3D` 6.8 s, `single_commanders_trajectory_solve3D` 5.0 s,
`simple_commanders_test_single` 10.6 s. The front-end chain is longer than the preparation's because two sources that
failed there are on it: `simple_refine3D_strategy.f90` (5.1 s front end) and `simple_strategy3D_matcher.f90` (2.9 s).

Simulator (decision 5, `tools/simulate.py`; CPU seconds of `tables/full.tsv` and `tables/syntax.tsv`, timed 32 at a
time; A's times on N's graph for the no-test columns; a job count is a number of processes on this 40-core machine):

| jobs | `one` | `two` | `two_users` | `one`, N | `two`, N | `two_users`, N |
| --- | --- | --- | --- | --- | --- | --- |
| 80 | 130.2 s | 53.3 s | 53.3 s | 125.8 s | 48.0 s | 48.1 s |
| 40 | 130.4 s | 62.1 s | 60.1 s | 125.9 s | 48.4 s | 48.4 s |
| 24 | 130.5 s | 103.4 s | 100.1 s | 126.4 s | 64.9 s | 63.9 s |
| 12 | 174.4 s | 206.9 s | 200.3 s | 126.7 s | 129.9 s | 127.7 s |

Against the measured make builds at 80 jobs: A 130.2 s predicted against 125.5 s measured (median of three, spread
1.3 s), +3.7 %; N 125.8 s against 116.8 s, +7.7 %. Both inside the expected 10 %. With the durations the compiles had
inside the build instead of the probe's times the chain gives 123.8 s (A) and 115.3 s (N), 1.4 % and 1.3 % short, so the
probe's times, not the schedule model, carry most of the error. At 40, 24 and 12 jobs there is no measured make build
yet; Phase 1's block gives it. At 80 jobs the `two` arm keeps 47 processes busy on average, more than the 40 cores,
while the times were taken 32 at a time: the prediction leans optimistic there. The simulator reproduces section 2 on
the preparation's own tables (132 / 104 / 62 / 208 s).

Decision 9, the parts outside the compile phase, from the control's profile and file times (`tools/timeline.py`):
configure 4.1 s (21.8 s when the tree's mlx-fortran is built first); before the first library compile 1.0 s; the 12 C
and C++ compiles run inside the first 5.6 s beside the Fortran ones; archive 0.7 s; the 8 production compiles and 7
links 1.7 s; make's tail 0.8 s. The static gate takes 5.2 s and the fast gate 29.9 s with it. The install was not run
(`profile_build.sh` never installs).

**Findings that change the premises.**
1. 772 of the 1,015 library objects contain the absolute path of their source (the runtime's "At line N of file …" and
   "In file '…', around line N" strings), and 563 of the 1,673 module files contain the build directory (the constant
   `simple_build_path` of `simple_defs`, from the generated `SimpleGitVersion.h`). A build at `scratch/A2` differs from A
   in exactly those 772 objects and 563 modules, each of which names the tree's path
   (`logs/cmp_A_vs_A2path_{objects,modules}.txt`). So decision 6's control is only meaningful at one path; it was made as
   a clean rebuild of A in place, compared with a copy of A's first build. Phase 1's driver runs A's commands and keeps
   A's paths.
2. `compile_commands.json` is not make's command verbatim. The define `-D__FILENAME__='"\$(notdir \$<)"'` is expanded by
   make to a backslash and the basename, and the single quotes keep the backslash: every object of the base carries
   `"\simple_….f90"`. A driver must expand it the same way. With that expansion, the 1,023 objects of a compile with
   `-J` and `-o` in scratch directories and A's modules on the include path equal A's byte for byte
   (`logs/probe_objects_vs_A.log`): the output paths do not reach the objects. The backslash itself is a cosmetic
   defect of the base (error messages print `\simple_syslib.f90`), outside this plan, for the report.
3. `-fsyntax-only` writes every module and submodule file this compiler produces (1,673 of 1,673, `logs/modcheck_A.log`):
   the stop "the `two` arm cannot be built at all" does not arise.
4. The profile's compiler launcher adds 20 ms a compile (two Python starts and an `awk`), about 1 s along the 48-file
   chain: make's measured compile phase is not inflated by more than about 1 %.
5. The policy's numbers the report should list as stale: "about 900 compiles" (the base runs 1,035 compile commands,
   1,023 of them Fortran) and "test code is about a fifth of the summed compile time" (38 % by the name rule above).

**Decisions taken under delegation.** (a) The build environment of `env.sh`, as found in the maintainer's build tree
and shell. (b) mlx-fortran pinned to the copied clone, so that a moving dependency cannot make A and A2 differ. (c) The
control of decision 6 at A's own path (finding 1); the tree at `scratch/A2` was kept as a second make timing and as the
measure of the path effect, then deleted. (d) The probe's table is its second full pass, with make's exact text
(finding 2); the first pass is kept as `tables/full_run1_filename_basename.tsv` and served as the repeat. (e) The test
sources are counted by the name rule above (the preparation's `whatif.py`).

What it means, in short: the base builds and passes both gates; one-pass builds are byte-reproducible at one path, with
no exclusions; the clean compile phase is the module chain (125.5 s measured, 130.2 s simulated, 16 processes busy on
average); the simulated two-phase build is 53 s at 80 jobs, under decision 11's 75 s by a margin that Phase 1 must
measure.

### Phase 1, 2026-12-20 23:52 to 2026-12-21 03:15: the two-phase build

Machine, base, compiler and environment as in Phase 0; trees A and N of Phase 0. No ruling was given. Files changed in
`repo/`: this Progress entry only. Evidence under `/home/elmlundho/agent_runs/two_phase_build/scratch/keep/`: the tools
`tools/driver.py` (decision 8), `tools/verify.py` (decisions 6 and 7), `tools/verify_pass.sh`, `tools/block.py`
(decisions 2 and 10), `tools/summarize.py`; the manifests `manifests/{A,N}.json`; the logs `logs/phase1/`; the table
`tables/block.tsv` (one row a run) and `tables/block_summary.md`; make's profiles `profiles/block/`.

**The driver.** It reads A's (or N's) `compile_commands.json` and `depend.make` and runs the 1,015 (744) library
Fortran compiles, the two generated sources included, with N workers. Each command is A's, with four changes: make's
expansion of `__FILENAME__` (Phase 0, finding 2); `-I<tree>/build/modules` replaced by the driver's own interface
directory, empty at the start; `-J` set to that directory (arm `one` and the interface tasks) or to a directory of its
own per source that no compile reads (object tasks); `-o` into the driver's directory, and for an interface task into a
throwaway path, with `-fsyntax-only` added. Ready tasks start interface first, then by the longest chain of tasks that
waits for them (decision 4's CPU seconds as durations). Its wall is the first start to the last end.

**Exit item 1, decisions 6 and 7 for every driver arm, before any timing** (`logs/phase1/verify_pass.log`; reference:
the manifest of A's Phase 0 build, objects byte for byte, modules after decompression; the two module files of
`production/simple_private_exec_driver.f90` are outside the library and left out):

| arm, 80 jobs | tasks | objects identical | interface (arm `one`: shared) modules identical | object tasks' modules |
| --- | --- | --- | --- | --- |
| A `one` | 1,015 | 1,015 of 1,015 | 1,671 of 1,671 | (none of their own) |
| A `two` | 2,030 | 1,015 of 1,015 | 1,671 of 1,671 | 1,671 of 1,671 |
| A `two_users` | 1,871 | 1,015 of 1,015 | 1,506 of 1,506; the other 165 belong to sources no library source imports from, which have no interface task | 1,671 of 1,671 |
| N `two` | 1,488 | 744 of 744 | 1,257 of 1,257 | 1,257 of 1,257 |

Every run of the block was checked the same way, make's builds included: 44 of 44 runs identical. Nothing differed,
so nothing was diagnosed and there are no exclusions.

**Exit item 2, the block** (decision 10; compile phase in seconds as decision 9 defines it; each run one timing block
under decision 2, started at a one-minute load below 3, the load read before and after; the arms took turns in the
order of decision 10, from 00:04 to 03:11; no run was discarded, and other processes kept at most 1.33 hardware
threads busy during any run; the simulator's column is Phase 0's, with make beside the simulated `one`). A job count is
a number of processes on this 40-core, 80-thread machine, not a machine with that many cores.

| tree | jobs | arm | runs | median | spread | load before | load after | simulated |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| A | 80 | `make` | 125.75, 126.29, 125.91 | 125.9 | 0.5 | 2.83, 2.97, 2.94 | 10.49, 11.99, 11.46 | 130.2 |
| A | 80 | `one` | 124.72, 123.48, 124.48 | 124.5 | 1.2 | 2.92, 2.96, 2.89 | 12.59, 11.43, 11.77 | 130.2 |
| A | 80 | `two` | 75.94, 75.72, 75.20 | 75.7 | 0.7 | 2.92, 2.72, 2.80 | 38.62, 40.76, 46.34 | 53.3 |
| A | 80 | `two_users` | 74.62, 74.56, 74.36 | 74.6 | 0.3 | 2.96, 2.94, 2.82 | 37.41, 37.84, 37.08 | 53.3 |
| A | 40 | `make` | 126.79, 126.72 | 126.8 | 0.1 | 2.70, 2.93 | 10.88, 11.21 | 130.4 |
| A | 40 | `one` | 121.56, 122.12 | 121.8 | 0.6 | 2.86, 2.69 | 11.77, 11.65 | 130.4 |
| A | 40 | `two` | 66.45, 66.75 | 66.6 | 0.3 | 2.83, 2.98 | 28.16, 30.46 | 62.1 |
| A | 40 | `two_users` | 64.67, 64.66 | 64.7 | 0.0 | 2.80, 2.80 | 27.34, 28.49 | 60.1 |
| A | 24 | `make` | 141.57, 140.43 | 141.0 | 1.1 | 2.87, 2.86 | 11.63, 10.09 | 130.5 |
| A | 24 | `one` | 122.35, 121.72 | 122.0 | 0.6 | 2.96, 2.94 | 13.22, 12.57 | 130.5 |
| A | 24 | `two` | 101.66, 101.88 | 101.8 | 0.2 | 2.86, 2.92 | 21.67, 21.14 | 103.4 |
| A | 24 | `two_users` | 98.44, 98.33 | 98.4 | 0.1 | 2.80, 2.99 | 21.66, 21.14 | 100.1 |
| A | 12 | `make` | 202.76, 203.10 | 202.9 | 0.3 | 2.69, 2.70 | 7.79, 7.80 | 174.4 |
| A | 12 | `one` | 163.76, 164.00 | 163.9 | 0.2 | 2.74, 2.79 | 12.35, 12.37 | 174.4 |
| A | 12 | `two` | 194.76, 194.43 | 194.6 | 0.3 | 2.93, 2.78 | 12.89, 12.91 | 206.9 |
| A | 12 | `two_users` | 187.52, 188.34 | 187.9 | 0.8 | 2.76, 2.70 | 12.79, 12.66 | 200.3 |
| N | 80 | `make` | 116.84, 116.86 | 116.8 | 0.0 | 2.97, 2.87 | 8.09, 7.87 | 125.8 |
| N | 80 | `two` | 56.50, 56.76 | 56.6 | 0.3 | 2.86, 2.81 | 23.34, 24.41 | 48.0 |
| N | 24 | `make` | 122.87, 123.23 | 123.1 | 0.4 | 2.78, 2.80 | 7.50, 7.77 | 126.4 |
| N | 24 | `two` | 63.84, 63.90 | 63.9 | 0.1 | 2.88, 2.86 | 17.61, 18.17 | 64.9 |

**Exit item 3, the verdict (decision 11): fails.** The median of the three `two` runs at 80 jobs on A is 75.72 s
(75.94, 75.72, 75.20 s) against the frozen 75 s; decisions 6 and 7 hold for that arm.

Read against section 7:
- Noise floor: the three `make` runs at 80 jobs spread 0.54 s, so differences under 1.1 s are no difference.
  `two_users` is faster than `two` by 1.2 s at 80 jobs, just above it, and by 1.9 s at 40 jobs.
- The simulator against make: +3.4 % at 80 jobs, +2.8 % at 40, -7.4 % at 24, -14.0 % at 12 (simulated minus measured,
  over measured); against the driver's `one`: +4.6, +7.1, +7.0 and +6.4 %. For the two-phase arms it is close at 24 and
  12 jobs (within 2 % and 7 %) and over-optimistic at 40 (-7 %) and 80 (-30 % for `two` on A, -15 % on N). The cause
  is in the task logs: at 80 jobs the `two` arm keeps about 58 compiles running on 40 cores, its compiles take
  4,350 CPU-s against 2,200 for make (2,640 at 40 jobs), and the interface tasks on the chain run about 1.7 times as long
  as when they were timed 32 at a time. The front-end chain of 53 s became 75 s
  (`logs/phase1/verify_A_two_tasks.tsv`: the last interface task ends at 74.7 s, the build at 74.9 s). The simulator
  counts processes, not cores, and does not know that two processes on one core run slower.
- The `one` arm against make: within 1.2 % at 80 jobs and 4 % at 40, but make is 15.6 % slower at 24 jobs and 23.8 %
  slower at 12. There the driver is not a like-for-like stand-in for make: its longest-chain-first order beats make's
  order. At 24 and 12 jobs the gain of the two-phase arms over make is part order and part two phases. Against `one`,
  `two` gains 16.6 % at 24 jobs and loses 18.7 % at 12.
- Best measured compile phase: `two_users` at 40 jobs, 64.7 s against make's 126.8 s at 40 and 125.9 s at 80 (-49 %).
  Without the tests (N) `two` gives 56.6 s at 80 jobs and 63.9 s at 24, against make's 116.8 and 123.1 s.

**Decisions taken under delegation.**
(a) A timing block of decision 2 is one run (one arm, one job count, one round), fixed in the journal before the
block: each started below a one-minute load of 3, waiting otherwise. A run during which other processes kept more than
3 hardware threads busy on average (the machine's busy CPU from `/proc/stat` minus the run's own) was to be discarded
and run again; none was.
(b) The identity reference is a manifest (SHA-256 of each object, and of each module after decompression) of A's and
N's Phase 0 builds, so that make's runs, which rebuild A and N, are checked by the same rule as the driver's.
(c) The two module files of `production/simple_private_exec_driver.f90` are not library modules and are left out of
decision 7. The 165 modules of `two_users` that no interface task writes are the modules of sources nobody imports
from, and are checked as such.
(d) Each driver directory was deleted after its run's comparison was recorded (decision 8, section 8).

What it means, in short: a real two-phase build is byte for byte the build make produces, and it cuts the clean
compile phase by 40 to 49 % (126 s to 65 to 76 s with tests, 117 s to 57 s without). At 80 processes it misses the fixed 75 s by
0.72 s, because it oversubscribes the 40 cores. At 40 processes it does better, at 64.7 to 66.6 s, but the verdict rule
names 80 and is not moved.

### Phase 2, 2026-12-21 03:16 to 03:35: the recompile cases, the report

Machine, base and environment as before; tree A as left by Phase 1's last make run (configured by
`profile_build.sh`, its objects equal to A's manifest). No ruling was given. Files changed in `repo/`: this plan (the
status line and this entry), `AI_notes/notes/README.md` (the plan's row), `AI_notes/policies/compile_time_policy.md`
(one row in "What does not work", decision 14 on a failed verdict), `AI_notes/notes/completed/two_phase_build_report.md`
(new). Evidence: `scratch/keep/tools/cases.sh` and `cases_analyze.py`, `logs/phase2/`, `profiles/phase2/`,
`tables/cases.txt`.

**Decision 12, the recompile cases** (`-j 80` in tree A, run back to back from 03:16; each case started below a
one-minute load of 3; the wall is the timed make of `profile_build.sh`, or of the bare `make` for case a; summed
seconds and the chain use the durations of the profile's `compile.tsv`):

| case | load before / after | wall | compiles (library) | summed | longest chain among the recompiled sources |
| --- | --- | --- | --- | --- | --- |
| a, `make -j 80` with nothing changed, three runs | 1.35 / 1.35 | 0.37, 0.35, 0.35 s | 0 | 0 | none |
| b, `touch` `simple_commanders_refine3D.f90` | 1.35 / 1.76 | 20.8 s | 2 (2) | 17.7 s | 16.4 s |
| c, `probe` the same file | 1.76 / 3.47 | 40.3 s | 14 (13) | 70.5 s | 33.3 s |
| d, `probe` `simple_polarft_calc.f90` | 2.77 / 10.74 | 102.6 s | 340 (334) | 1,272 s | 97.8 s |
| e, `probe` `simple_oris.f90` | 2.85 / 12.91 | 118.0 s | 789 (781) | 2,023 s | 112.7 s |

The load after a probe is read after its restoring rebuild. Case a in this copy runs no `git describe` (the copy holds
no repository; the commit-hash target warns and goes on), so a checkout may take a few milliseconds more. An interface
change in `simple_oris` recompiles 77 % of the library in 94 % of a clean build's compile phase.

Word search of decision 12 (`tools/cases_analyze.py`; the module's `public ::` lines, both modules private by default;
case-insensitive, comments included; an upper bound by text, not a proof):
- d: 281 of the 339 other recompiled sources name none of the 23 public entities of `simple_polarft_calc`. They include
  five API modules and six production sources (one of them, `simple_private_exec_driver.f90`, a module).
- e: 581 of the 788 other recompiled sources name none of the four public entities of `simple_oris` (`oris`,
  `population_blend_weights`, `class_sample_quotas`, `class_sample_sweep`).

**Decision 13** was not run: it runs only if decision 11 passed, and it failed (Phase 1).

**Decision 14** (failed verdict): one row in the policy's "What does not work" with the measured numbers; the plan's
row in `AI_notes/notes/README.md`; the report, which also lists the policy's stale numbers for the maintainer.

**Exit items.**
- `scripts/check_tree.sh` passes on `repo/`: 21 checks, 1,020 findings in the ledger, run with `TMPDIR` on an
  executable scratch directory (Phase 0, environment) (`logs/phase2/check_tree_repo.log`).
- The report exists: `AI_notes/notes/completed/two_phase_build_report.md`.
- `repo/` differs from the base only in the four files of the table (`git status --porcelain`, `logs/phase2/git_status.txt`).

**Decisions taken under delegation.** (a) The cases ran in tree A itself, a copy built as A by `profile_build.sh`,
rather than in a fifth copy. (b) The plan's status line was updated to the result; the plan stays in `planned/` as the
run's configuration names it.
