# A two-phase build: is the clean build's wall time the module chain, and can the build system remove it?

Status, 2026-12-20: planned. Base: the launched copy's HEAD, recorded in Phase 0 (written against `949b83cb4`).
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
| `AI_notes/notes/planned/two_phase_build.md` | Progress | 0 1 2 |
| `AI_notes/notes/planned/two_phase_build_report.md` | the report | 2 |
| `AI_notes/notes/README.md` | the plan's row | 2 |
| `AI_notes/policies/compile_time_policy.md` | on a failed verdict only: one row in "What does not work" (decision 14) | 2 |

## Progress

(one entry per phase, written by the run)
