# One SIMPLE executable

Delivered, 2026-12-24: Phases 0 to 4 are done and the work is on master (`9fcb51d3d`). The runs on a real scheduler are
open (decision 16); the `_part` entries go with [cluster_job_placement.md](../planned/cluster_job_placement.md). The
status below is the plan's own, as written.

Status, 2026-12-24: Phases 0 to 4 run unattended on the dell (Linux, 24 cores, no scheduler), uncommitted for the
maintainer's review; the [report](simple_exec_unification_report.md) lists what is left open.
Base: the run's own HEAD, recorded in Progress; written against `5f41394e2` and re-read at `39d7a6cae`.
Supersedes: none. Depends on: resident lanes as the [local backend](local_backend_resident.md) (validated: Linux
yes; macOS no, its Phase 6 is open and decision 15 does not wait for it). **Planned order: this plan first, then
the [cluster placement plan](../planned/cluster_job_placement.md)**, which owns placement, requests and completion.

## 1. Why

SIMPLE has five production executables and one test executable, and a master finds the others by name through
`SIMPLE_PATH`. In the reported 1JXY failure a new master found an older lane that way: a lane built before
`eef3c5a92` could finish motion correction and exit on REST, and CTF estimation then found a broken pipe. Neither
the build nor the predicted exit code 3 was recorded. [The lane launcher](../../../src/utils/qsys/simple_qsys_env.f90)
uses the executable selected for queue scripts, so a local child can come from another installation than its
parent. One executable that starts its own lanes and restarts by its own path removes the lookup, and the
execution layer keeps one front door instead of five.

## 2. Contract

| Caller | Invocation |
| --- | --- |
| Scientist or NICE | `simple_exec prg=refine3D …` |
| Stream launcher | `simple_exec prg=master …` |
| Test runner | `simple_exec test=unit_parallel` in a test build |
| Scheduler launching a persistent worker | `simple_exec prg=persistent_worker …` |
| Parent starting a lane | Its own executable with `--resident` and inherited pipes |

- **Placement unchanged.** Queue names, scheduler requests, worker lifetime, completion rules and where a part
  runs stay as the base has them. Cancellation changes only by the local job record of Phase 1.
- **Behaviour by role, not by name.** Every program keeps its parsing, working directory, seed, exit status and
  project history. A part writes no history and makes no run directory, as today.
- **Identity.** At one compute thread and a fixed seed, the scientific products of every case of section 6 equal
  the base's byte for byte.
- **Scripts.** A generated script differs from the base's only in the executable path, the program name and the
  local record line.
- **Tests off.** With `BUILD_TESTS=OFF` no test code is linked and `test=` is refused before the UI is made.
- **Build.** No new CMake target. Taking the tests in or out recompiles one source file (decision 14).

## 3. Decisions and rulings

Numbers 1 to 11 are those of the combined design of 2026-12-23; 2 to 5 and 8 to 11 are in the placement plan.

| Decision | Contract |
| --- | --- |
| 1 | (2026-12-23, maintainer) `simple_exec` replaces `simple_private_exec`, `simple_stream`, `simple_test_exec` and `simple_persistent_worker`. SINGLE keeps `single_exec`. GTK keeps `simple_viewer`. All four retire in this plan; `simple_private_exec` is not kept for part scripts. |
| 6 | (2026-12-23, maintainer) `prg=` selects a public, stream or internal program. Only `--resident` enters the lane loop and dispatches JOB frames. No `--private`. `test=` exists only with `BUILD_TESTS=ON`. |
| 7 | (2026-12-23) Lanes and restarts use `self_exe_path()`. SINGLE starts the sibling `simple_exec` for lanes. Job scripts use the configured absolute `<simple_path>/bin/simple_exec`. |
| 12 | (2026-12-24, review) No alias for a retired name, as the local backend's decision 9: a user's script that calls `simple_stream` fails with "command not found". The report names it as a change users see. |
| 13 | (2026-12-24, review) A program's role (public, stream or internal) is a property of its entry, read once before parsing. No code decides a role from the executable's name; the places that do today are listed in "What the code check changed". |
| 14 | (2026-12-24, review) The test switch reaches `simple_exec` as a compile definition on that target only (or a stub source the library swaps), never as a global definition: the global `USE_GTK` and `USE_MLX` pattern would recompile every source at each `./recompile.sh --with-tests`. |
| 15 | (2026-12-24, review; confirmed by the maintainer the same day) The run is on Linux and does not wait for the local backend's Phase 6. The macOS check of this plan (both builds, the fast gate, `unit_parallel`, `forked_process`, the decoy checks of Phase 1) is done in a session on the Mac before the push. |
| 16 | (2026-12-24, review; confirmed by the maintainer the same day) No machine of the run has a scheduler. Before the push the maintainer runs one distributed `refine3D` and one `preprocess`, two or more parts each, on a real scheduler from the run's result. Reported, not gated: the report gives both command lines and what to read (the parts' logs, no history entry and no run directory from a part). |
| 17 | (2026-12-24, review; confirmed by the maintainer the same day) Phase 4 may edit the skills under `.github/skills/` and `AGENTS.md`, for the executables' names and command lines only. |
| 18 | (2026-12-24, review) Stream runs on the dell use fixed settings that fit 24 cores (no stage asks for more than 16 threads at once), set in Phase 0 through the stream master's existing overrides, the same for the base and the candidate. "Default concurrency" is not run there. |
| 19 | (2026-12-24, review) The run does not edit the ledger of allowed findings. The rows of a deleted entry program stay for the maintainer's `scripts/house/check.py --lower`; code that moves into the library arrives without a finding, so no row is added and no count rises. |

**Defaults taken without a question.** The temporary internal entries for part scripts are named
`<program>_part`; Phase 0 confirms that no such name exists. NICE keeps the names of its job folders on disk
(`<n>_simple_stream`): they are data of existing workspaces, only the launch string changes.

**Rulings of the run** (maintainer, 2026-12-24; R5, R6 and R7 confirm decisions 15, 16 and 17).
- R1. Phases 0 to 4 on the dell (Linux, 24 cores, no scheduler; the run uses no GPU). Placement, requests,
  completion rules and worker lifetime belong to the placement plan.
- R2. The decisions of this section are fixed; `simple_private_exec` retires in this run, and the commands of
  cluster part scripts get `<program>_part` entries, which the placement plan removes later.
- R3. No pinned base: the run's base is its own HEAD, recorded in Progress; where the code has moved, the routine
  names decide, not the line numbers. Applied in Phase 0.
- R4. The file table guides: a file the work needs beyond its rows gets a row added there first, with its reason
  in Progress; then it is edited.
- R5. Everything runs on Linux here; the macOS check follows in a session on the Mac before the push. Progress
  lists every place where the code differs by platform. Applied from Phase 0.
- R6. No real scheduler is reached: part scripts are proven through stand-in submit commands; the report gives
  the two command lines the maintainer runs on a cluster before the push and what to read in their output.
  Applied in Phase 0.
- R7. Phase 4 edits the skills under `.github/skills/` and `AGENTS.md` for the executables' names and command
  lines only, never between the house marks of `AGENTS.md`, and lists every such file in the report; other skill
  text is proposed in the report. Applied in Phase 4.
- R8. A guessed figure (decision 18's settings, a fixture's size) never stops the run: it is set from what the
  machine runs and recorded. The plan's stops and unwaivable gates do stop it. Applied in Phase 0.

### Part scripts while this plan runs first

[The script writer](../../../src/utils/qsys/simple_qsys_ctrl.f90) invokes the private executable. Changing the
executable alone can select the wrong commander: names such as `refine3D` have different meanings in the
[private router](../../../production/simple_private_exec_driver.f90) and the public one. And a part run as a
public program would differ in two ways:

- `simple_exec` appends a job-history entry to the `projfile` after the program
  (`update_job_descriptions_in_project` in
  [simple_exec_helpers](../../../src/main/strategies/parallelization/simple_exec_helpers.f90)). For a part that
  file is the master's project, written by every part at once.
- A public run makes a run directory when `mkdir=yes` (`parameters` setup in
  [simple_parameters_phases](../../../src/main/params/simple_parameters_phases.f90)); the private role ignores
  the key.

So every command a cluster part script runs gets an internal entry `<program>_part`, not only the names that
select a different commander. It calls the existing worker commander with its original parameters, keeps its
files, seed and exit status, writes no history and makes no run directory. Lanes keep dispatching JOB frames
through the lane dispatcher under the original names. Do not infer the role from `part=`. Phase 0 lists the
entries: one for each command the part scripts of `gen_scripts_and_schedule_jobs` run (19 calling files at
`39d7a6cae`; `schedule_dealt_jobs` runs on lanes only). The report lists them for removal, with their callers,
in the placement plan's last phase. If the placement plan had run first, these entries would not exist.

### Programs that change their front door

- Keep all eight stream programs, `dir_exec` and NICE launch behaviour. Filter batch menus by category.
- Internal jobs include `refine2D_distr`, `calc_pspec`, `make_pickrefs`, `assign_cavgs_states`,
  `persistent_worker` and `pick_extract_set`. The last name leaves `pick_extract` to the stage. Hide them from
  lists, help, UI JSON and NICE. Preserve their parsing, working directories and lack of history.
- Dispatch `prg=persistent_worker` before the general parser. Its arguments (`server`, `port`, `worker_id`) are
  not registered command-line keys, so the parser would refuse them; the worker reads them itself, as
  [`simple_persistent_worker`](../../../production/simple_persistent_worker.f90) does today.
- Verify public `preprocess` and `extract` accept the set arguments. The only project difference allowed is one
  history entry in each affected project.

## 4. Not in this plan

- Placement, resource requests, completion, worker sizing and lifetime, the removal of part scripts: the
  [placement plan](../planned/cluster_job_placement.md).
- `single_exec` and `simple_viewer` stay targets. The persistent worker's protocol and server are not changed;
  only its entry moves.
- No new command-line key and no generic private switch. No alias (decision 12).
- No restructuring of the library's targets, flags or umbrella modules.
- The maintainer's checkout and builds on the dell, and `/data`, are read only.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | Measurement, no edit | Two base runs of every identity case agree; the part commands' base products are frozen |
| 1 | Result-changing for the lookup and the local record only | `unit_parallel`, real child tests, the decoy checks; identity cases unchanged |
| 2 | Identical | Tests ON → OFF → ON; 47 CTest entries and 15 fast suites (measured: `SIMPLE_CTEST_BUDGET`); seeds and child status kept |
| 3 | Identical | Identity cases; part commands byte for byte against Phase 0; menus, JSON, help and generated defaults compared |
| 4 | Identical, names only | Installed binaries; tests-off build; script diffs on every backend; the planted retired name fails the check |

Every phase ends with the Release and Debug builds, the fast gate and `scripts/simple_check.py all`.

## 6. Acceptance

**Identity cases**, each run twice on the base in Phase 0, at one compute thread with a fixed seed, compared
byte for byte with paths, PIDs, times and provenance excluded (the exclusions are declared in Phase 0 and not
extended later): `test=simulated_workflow suite=1jxy`, a distributed `refine3D`, a run with `nrestarts=2`, and
`stream_chains`. A case whose two base runs differ is recorded with what differs and judged on what repeats;
if nothing scientific repeats, that is a stop.

**Part commands.** `script=yes` writes the master's own script and exits; it writes no part script. Part
scripts are captured by running the fixture with the queue name of each cluster backend and a stand-in for that
backend's submit command first in `PATH`, which keeps a copy of each script and runs it. Phase 0 does this with
the base's `simple_private_exec`, starting from the client table of the
[local backend's report](local_backend_resident_report.md); Phase 3 repeats it with the migrated commands and
compares the products byte for byte. A backend whose submission cannot be stood in for is listed as unverified,
with the reason; that is not a stop.

**Lookups.** Outside the dispatcher that resets the environment, the old lookups are demonstrated on the base
with decoys under `SIMPLE_PATH` for lanes and first in `PATH` for jobs and restarts; after migration the decoys
are hit zero times. Scripts keep the configured absolute installation path.

**Lanes.** In `run_labels_lane_reset`, identical seeded commands on fresh and reused lanes. If it still parses
part scripts, that dependency is replaced with the actual part descriptions. A skipped real lane test fails
this check. The same lane PIDs serve across REST; a lost lane's exit code or signal is reported.

**Stream.** The real master, started and stopped and restarted with `dir_exec`, twice on the base and twice on
the candidate under decision 18's settings: projects, markers, retries and job history are compared on what the
two base runs showed to repeat.

**Build** (measured on the Mac, Release, 2026-12-24: each entry program compiles in 0.13 to 0.40 s and links in
0.09 to 0.34 s). Phase 0 counts the objects a tests ON → OFF → ON cycle rebuilds on the base; Phase 2's count is
no higher, and the flip itself rebuilds the one entry source.

**Reported, not gated:** the scheduler check (decision 16), the macOS check (decision 15), and NICE launches
against a NICE build: the dell builds with `NICE=OFF`, so the run checks NICE's launch strings statically, runs
NICE's own tests if they run on the base, and lists the rest as not run.

## 7. Common rules and stop conditions

- No new command-line parameter. No floor, tolerance or assertion relaxed. No environment variable read or set
  by SIMPLE to configure this.
- The file table guides: a file the work needs beyond its rows gets a row first, with the reason in Progress.
- Code comments are self-contained: none cites this plan, a decision, a section or any other document.
- A generated file is not edited: the command reference comes from `scripts/command_reference.py`, the display
  defaults from their audit, the code map from its two commands.
- Nothing is done before it is built and run with its exit checked.

**Stop** on: an identity case that changes; a migrated part command whose products differ from Phase 0's; a
name whose role cannot be decided from its entry (two commanders, one name, one role); a script that differs
beyond the three allowed places; a project that differs by more than one history entry; a decision of section 3
the code contradicts under every reading.

**No ruling may waive:** the one-thread identity cases; the part commands' comparison; the script diffs; the
tests-off build refusing `test=`; zero decoy hits; the fast gate with `simple_check.py all`.

## 8. Phases

- **Phase 0, baseline and inventory.** Record the commit, machine, load and both builds; run the static and
  fast gates and the tests-off build. Inventory `production/`, the exec routers, UI, CMake, scripts, tests and
  NICE: every private command with its callers and its role, both meanings of each shared name, the
  `<program>_part` entries, and every place that reads an executable's name. Capture the installed targets,
  the CLI lists, the UI JSON, the scripts of every backend, the part scripts and their products, the identity
  cases twice, the stream runs twice, the decoy demonstrations and the rebuild count.
  Exit: the inventory, the frozen products with their exclusions, the stream settings and the unverified
  backends are in Progress; nothing is edited but this note.
- **Phase 1, the lookup and the local record.** Lanes start the `simple_private_exec` in the running
  executable's folder (SINGLE: the sibling `simple_exec` from Phase 3), and `restarted_exec` its resolved path.
  A job the local backend starts records its own process group and host, whatever scheduler variables it
  inherits: today `write_job_record` records an inherited `SLURM_JOB_ID`, and cancelling a local job inside an
  allocation sends `scancel` to the allocation that holds its own master.
  Exit: `unit_parallel`, the real child tests and the decoy checks pass; the same lane PIDs across REST; with
  `SLURM_JOB_ID` set and a decoy `scancel` first in `PATH`, cancelling a local job signals its process group and
  never calls `scancel`; the identity cases are unchanged.
- **Phase 2, tests through `simple_exec`.** `test=` is selected before public parsing. The registry, CTest,
  the build tools and CI follow.
  Exit: tests ON → OFF → ON builds with the rebuild count of section 6; seeds, child status, 47 CTest entries,
  15 fast suites and `forked_process` as on the base; the tests-off build refuses `test=` before UI setup.
- **Phase 3, stream, worker and internal programs.** They move behind `prg=` with their roles (decision 13),
  with the `<program>_part` entries and `--resident` with the lane dispatcher. Parameters, UI, the script
  writers and NICE's launch strings follow.
  Exit: menus, JSON, help and generated defaults compared with Phase 0; worker registration; `unit_ui`,
  `unit_ipc`, `unit_stream`, `stream_preproc`, `stream_chains`; the identity cases; the part commands byte for
  byte; the stream runs; zero decoy hits.
- **Phase 4, retirement.** The four targets go. Calibration, the motion benchmark, scripts, CI, policies,
  guides, skills and the pages for people follow, and `cli_chain` refuses a retired launch name.
  Exit: `rg -w` for each of the four names finds nothing outside dated notes; the installed binaries; the
  tests-off build; script diffs on every backend within the three allowed places; a planted retired launch name
  fails `scripts/checks/cli_chain.py` and is removed; the report `simple_exec_unification_report.md` is written
  in the order of the [plan guide](../../guides/how2write_agent_plans.md), section 8.

### File table

Paths are from the repository's root. A tester beside a listed source is covered with it.

| File or folder | What | Phases |
| --- | --- | --- |
| `src/utils/qsys/` | The lanes' executable, the local job record, the script writer's executable and program names, cases in the existing suites | 1, 3, 4 |
| `src/main/strategies/parallelization/` | Restarts by the resolved path, history by role, launch names in the strategies | 1, 3, 4 |
| `src/fileio/` | The own-path and process-group helpers, if needed | 1, 3 |
| `production/` | The entry programs, the targets, CTest, the UI contracts and their validator | 1, 2, 3, 4 |
| `CMakeLists.txt`, `src/CMakeLists.txt`, `cmake/` | The test filter and the one definition, if needed | 2, 4 |
| `src/main/exec/`, `src/main/apis/` | Role selection, the routers, the lane dispatcher and the worker entry | 2, 3, 4 |
| `src/main/ui/` | Internal entries hidden from lists and JSON, the test front door, names | 2, 3, 4 |
| `src/main/params/` | The role replaces the executable's name | 2, 3, 4 |
| `src/main/commanders/` | Internal and part entries, the test commanders and their registry | 1, 2, 3, 4 |
| `src/main/stream/`, `src/main/solve/`, `src/main/sieve/` | Launch names of stage jobs, pool iterations and chunks | 3, 4 |
| `src/utils/persistent_worker/` | The worker's entry and launch name; protocol and server logic untouched | 3, 4 |
| `src/utils/testing/`, `src/utils/math/` | Names in messages and comments | 2, 4 |
| `scripts/` | Build tools, the gate, the checks, calibration, the benchmark, the reference generator; not the ledger and not the shared folder of the three repositories | 2, 3, 4 |
| `.github/workflows/` | CI, if a workflow names a retired executable (none does at the base) | 2, 4 |
| `nice/` | Launch strings and their tests | 3, 4 |
| `docs/reference/programs/`, `mkdocs.yml` | The command reference and its navigation, regenerated by `scripts/command_reference.py` when the stream programs are registered for `simple_exec` (the fast gate checks them against the registry) | 3, 4 |
| `docs/`, `mkdocs.yml`, `README.md` | Pages that name a launch; the reference pages through their generator | 4 |
| `AI_notes/policies/`, `AI_notes/guides/`, `AI_notes/specification/` | Names and command lines; generated maps through their commands | 4 |
| `.github/skills/`, `AGENTS.md` | Names and command lines only, under decision 17 | 4 |
| `AI_notes/notes/planned/simple_exec_unification.md`, `AI_notes/notes/planned/simple_exec_unification_report.md`, `AI_notes/notes/README.md` | Progress, the report, the index | 0, 1, 2, 3, 4 |

## What the code check changed

Read at `39d7a6cae` on 2026-12-24; line numbers are of that commit.

- The lines the first draft cited still hold: the history append (`simple_exec_helpers.f90` 89 to 106), the run
  directory (`simple_parameters_phases.f90` 125 to 126), `write_job_record` (`simple_qsys_ctrl.f90` 463 to 470),
  the worker's own argument loop (`simple_persistent_worker.f90` from 108), and the budget of 47 entries.
- `script=yes` does not write part scripts: `script_exec` writes one script for the whole program and exits.
  The dell and dell2 have no `sbatch`, `bsub` or `qsub`. Section 6 now captures part scripts through a stand-in
  submit command.
- The role is read from the executable's name in `parameters` setup (`simple_parameters_phases.f90` 82, 126,
  130, 159) and in `simple_cmdline.f90` (85 to 128). `simple_solve2D_chunk.f90` 277 rewrites `/simple_exec`
  into `/simple_private_exec` in a path. Four stage jobs name `simple_private_exec` as `exec_bin`
  (`simple_stream_stage_refpick.f90` 572, `simple_stream_stage_solve3D.f90` 1511, `simple_stream_pool2D.f90`
  306 and 309), and `simple_qsys_env.f90` names it at 239 and `simple_persistent_worker` at 678. The test
  dispatcher asks for an installed `simple_private_exec` (`simple_test_dispatch.f90` 553). Decision 13 covers
  all of them.
- The build passes `USE_GTK` and `USE_MLX` as global definitions (`cmake/Dependencies.cmake`, `cmake/MLXF.cmake`).
  Decision 14 keeps the test switch off that pattern.
- The ledger holds a `use_only` row for each entry program in `production/` (decision 19); a file below its
  entry passes the gate. The pages under
  `docs/reference/programs/` are generated. Ten files of `nice/` name `simple_stream`, among them the launch
  string in `nice_lite/data_structures/simple.py` and the package name in `batchjob.py`.
- Since `5f41394e2` the persistent worker's server changed (the socket fixes, 248 lines); nothing this plan
  cites moved.

## Progress

2026-12-23. Split from the combined design. Source review only. No builds or baseline runs for this plan.
Review the same day: planned to run first; `simple_private_exec` is retired here too (maintainer), so part
scripts get `<program>_part` entries proven on a local fixture; `prg=persistent_worker` is dispatched before
parsing; the lane path and the local job record are fixed in Phase 1.

2026-12-24. Review against the code at `39d7a6cae` and rewritten as a run plan for the dell: sections in the
order of the plan guide, a file table, stop conditions, decisions 12 to 19, the part-script capture corrected.
Nothing built or run for this plan beyond timing the entry programs' compile and link on the Mac. The maintainer
confirmed decisions 15, 16 and 17 the same day. The run records each phase here and finishes with
`simple_exec_unification_report.md`.

### Phase 0, baseline and inventory (2026-12-24, dell)

RUN below is the run directory `~/agent_runs/one_exec` on the dell (`/data2/agent_runs_home/one_exec`); its
`scratch/keep/` holds what later phases compare against, `scratch/logs/` the logs. No source file changed: this
note is the phase's only edit. Every script of the run sets `SIMPLE_PATH`, `PATH` and `SIMPLE_QSYS=local` to the
build it means (`RUN/scratch/keep/tools/env.sh`, the maintainer's `~/src/SIMPLE/build` removed from `PATH`); the
first lines of every run log are the resolved executable and `uptime`; a process watcher
(`RUN/scratch/keep/tools/procwatch2.py`) records every process a run starts, by a marker in their environment, with
its largest thread count and its `OMP_THREAD_LIMIT`; processes of the run still alive at its end are ended by PID
(`leftovers.py`). The first runs (the 6vxx fixture, the 1jxy and stream_chains base runs) started before the
marker existed and have no check of their own; a scan of all processes after them, and at the phase's end, found
none of the run's builds alive. No run of the phase started a binary of `~/src/SIMPLE` (0 in every table).
Load is the 1-minute load average at the start and the end of a run.

- **Base, machine.** Base `949232b38` (master; the plan was written at `5f41394e2` and re-read at `39d7a6cae`;
  R3). Dell: Oracle Linux 8.10 (EL8), Intel Core Ultra 9 285 (24 cores, no hyperthreading), 62 GB, an NVIDIA RTX
  PRO 2000 that the run does not use (P0-1); GCC 15.2.1 of gcc-toolset-15 (not the maintainer's Pixi toolchain,
  GCC 15.3), CMake 3.26.5, `/usr/bin/python3.12`. Load 0.15 before the first build; the phase's runs overlapped
  (load up to 39). No timing is a gate.
- **Configure line.** `cmake -S <src> -B <tree> -DCMAKE_BUILD_TYPE=<Release|Debug> -DBUILD_TESTS=<ON|OFF>
  -DNICE=OFF -DUSE_ARCHOPT=ON -DFORTLS=OFF -DUSE_MLX=OFF -DCMAKE_EXE_LINKER_FLAGS=-static-libgcc
  -DPython3_EXECUTABLE=/usr/bin/python3.12` (`RUN/scratch/keep/tools/build_tree.sh`). The base source is a
  `git archive` of the base in `RUN/scratch/keep/src_base`, with `~/src/SIMPLE/.deps/{downloads,gtk,numerics}`
  copied in (its numerics are built by GCC 15.3, so OpenBLAS and FFTW were built for 15.2.1 at the first
  configure). The two additions to the run's line hold for every tree of the run (P0-1, P0-2).
- **Builds and gates.** The first Release link failed: `undefined reference to __gcc_nested_func_ptr_created`
  and `_deleted`. `-ftrampoline-impl=heap` (`cmake/CompilerConfig.cmake`) needs libgcc's heap-trampoline
  symbols; gcc-toolset-15 on EL8 links the system's GCC 8 `libgcc_s.so.1`, and the symbols are only in the
  toolset's `libgcc_eh.a`. A 20-line program with an internal procedure passed as an argument reproduces it and
  links with `-static-libgcc`. With the flag: Release `RUN/scratch/keep/build_base`, 0 compiler warnings (the
  one CMake warning: `FORTLS` unused), fast gate 15/15 in 35.4 s (load 12.0 to 7.1); Debug
  `RUN/scratch/keep/build_base_debug`, 0 compiler warnings, fast gate 15/15 in 201 s (load 13.7 to 11.2); a
  tests-off Release built (deleted after the record). Installed with tests: `simple_exec`, `single_exec`,
  `simple_stream`, `simple_private_exec`, `simple_persistent_worker`, `simple_test_exec`, `simple_viewer`;
  without tests the same less `simple_test_exec`. `ctest -N` lists 48: the budget's 47 (15 fast, 8 library, 23
  highlevel, 1 platform) and `gtk`, registered because `USE_GTK=ON`; Phase 2's "47 entries" reads 48 on these
  builds. `scripts/check_tree.sh` passed (6.4 s); `scripts/simple_check.py all` exit 0 (21 checks; 2108 findings
  in the ledger, two files below their entry, not lowered). `unit_parallel`: 11 groups, 1292 assertions;
  `forked_process` in the foreground: 5 groups, 346 assertions (resident lanes 260, local submission 8, test
  dispatcher 35, stream heartbeat 6, forked process 37); all pass. Both gates run again after this note's edit.
- **Rebuild count** (`RUN/scratch/logs/rebuild_count_base.log`, `build_base_rc.step{1,2,3}.log`). A fresh tree
  configured and built like `build_base` (tests on; a CMake tree cannot be copied to another path), then
  `recompile.sh` (tests out): 0 sources compiled, 6 executables linked; `recompile.sh --with-tests --no-gate`
  (tests in): 283 compiled (230 testers, 48 test commanders, the 4 test routers and the test API), 7 linked;
  `recompile.sh` (out): 0 and 6 (`SIMPLE_NO_PIXI=1`, `SIMPLE_BUILD_DIR` naming the tree; load about 23). A cycle
  out and in again rebuilds 283 sources: the number Phase 2's count may not exceed.
- **Captures of the base** (`RUN/scratch/keep/capture/base`): `prg=list` of every executable, the usage without
  arguments, `test=list`; the help (`<exe> prg=<name>` without keys) of all 167 programs of `simple_exec`,
  `single_exec` and `simple_stream` and of the 53 names of `simple_private_exec`, with exit statuses
  (`help/`, `help_exit_*.txt`); `print_ui_json` (`simple_exec` and `simple_private_exec` print the same 169
  programs: 123 `simple_exec`, 36 `single_exec`, 8 `simple_stream`, 2 `simple_viewer`), `print_ui_stream`, the
  build's `simple_ui.json`, `simple_ui_default_values.f90`, the default audit, and the stream contracts derived
  as the validator derives them. The opt-in `validate_stream_ui_contract` fails on the base: the reviewed
  `production/stream_ui_contract.json` differs from what the base emits by 122 diff lines; the launcher contract
  matches. Phase 3 compares the candidate's emitted contracts with the base's.
- **NICE.** `/usr/bin/python3.12 nice/manage.py test nice_lite` stops at `ImportError: Couldn't import Django`
  (exit 1); nothing was installed, so NICE's tests are not run on the dell.
- **Inventory** (read at the base with `rg` and by reading the sources; line numbers at `949232b38`).
  - *Entries, routers and targets.* `production/` holds seven programs. `simple_exec`: `prg=` from the first
    argument, `make_ui`, `print_ui_json` and `prg=list` in the front door, `cline%parse`, `script_exec`, then the
    20 routers of `simple_exec_api` (project, preproc, refine2D, cavgproc, solve3D, refine3D, denoise, filter,
    image, mask, ori, print, sim, volume, sieve, sym, res, dock, validate, other), then the job history.
    `single_exec`: the same pattern, `mkdir=yes` by default, 7 routers (tseries, trajectory, nano2D, nano3D, map,
    atom, validate), history. `simple_stream`: `cline%parse` and its own `select case` over the eight stream
    commanders, history. `simple_private_exec` (`simple_private_exec.f90` and `simple_private_exec_driver.f90`):
    `--resident` enters the lane loop; otherwise `parse_private` and `dispatch_private_prg`, one `select case`
    over 53 names, no history. `simple_persistent_worker`: its own argument loop (108-124: `nthr`, `port`,
    `server`, `worker_id`), no `cmdline`. `simple_test_exec`: `test=`, the test UI, 4 test routers (class,
    highlevel, single, stream). `simple_viewer` with `USE_GTK`. CMake: five targets always, `simple_viewer` with
    `USE_GTK`, `simple_test_exec` with `BUILD_TESTS`; `validate_complete_ui_json` (ALL) runs `simple_exec
    prg=print_ui_json` and `simple_private_exec prg=print_ui_stream`; `validate_stream_ui_contract`,
    `update_stream_ui_contract` and `audit_ui_defaults` run `simple_private_exec`. Callers of `simple_test_exec`
    outside `src/`: the CTest entries of `production/CMakeLists.txt`, `scripts/simple_build.sh`,
    `scripts/run_mlx_qualification.sh`, `scripts/probe_entity_users.py`, `scripts/test_review_dossier.py`,
    `scripts/tests/test_build_scripts.py`, the ledger, `AGENTS.md`; no workflow of `.github/workflows`.
  - *Both meanings of a shared name* (private commander / other executable's commander): `refine2D`
    (`commander_refine2D_distr_worker` / `commander_refine2D`), `make_cavgs` (`commander_make_cavgs` /
    `commander_make_cavgs_distr`), `refine3D` (`commander_refine3D_distr_worker` / `commander_refine3D` or
    `restarted_exec`), `flex_pca` (`commander_flex_pca_worker` / `commander_flex_pca` or `commander_flex_tree`),
    `reconstruct3D` (`commander_rec3D_worker` / `commander_rec3D`), `prune_project` (`commander_prune_project` /
    `commander_prune_project_distr`), `tseries_motion_correct` and `tseries_track_particles` (worker / `single_exec`'s
    `_distr`), `pick_extract` (`commander_pick_extract` / the stream's `commander_stream_p04_refpick_extract`).
    The public master of private `refine2D` is private `refine2D_distr`. Sixteen shared names run the same
    commander everywhere (`preprocess`, `extract`, `reextract`, `motion_correct`, `gen_pspecs_and_thumbs`,
    `ctf_estimate`, `fractionate_model`, `pick`, `cls_expansion`, `postprocess`, `automask`, `maskops`, `scale`,
    `binarize`, `split`, `print_ui_json`). Test names that are also public names: `mini_stream`,
    `simulate_particles`, `solve3D_addon`, `center_ptcls`.
  - *Private-only programs* (28; table `src/main/ui/simple_private_prgs.f90`, not in lists, help or JSON):
    `write_ui_json`, `print_sym_subgroups`, `print_ui_stream`, `make_pickrefs`, `shape_rank_cavgs`, `rank_cavgs`,
    `assign_cavgs_states`, `refine2D_distr`, `cavgassemble`, `export_cavgs`, `refine3D_start`, `calc_pspec`,
    `calc_pspec_assemble`, `commit_sigma2`, `learn_pose_student`, `predict_poses`, `learn_class_student`,
    `predict_classes`, `check_box`, `check_nptcls`, `check_stoch_update`, `check_update_frac`,
    `aggregate_chunks`, `print_project_vals`, `kstest`, `pearsn`, `rotmats2oris`, `scale_project`.
  - *Who launches a private program.* Part scripts and lanes (`gen_scripts_and_schedule_jobs`): the 20 part
    commands below. Dealt lane jobs: `refine3D` (state assembly, lane close; `simple_refine3D_strategy` 865, 898),
    `refine3D_start` (`simple_refine3D_starts` 80-84). Asynchronous jobs: `make_pickrefs` (stream refpick 571-572),
    `assign_cavgs_states` (stream solve3D 1508-1511), `refine2D_distr` and `calc_pspec` (`simple_stream_pool2D`
    585-594), `extract` (stream initial analysis 1307). Stream job sets (`schedule_streaming`, local scripts):
    `preprocess`, `pick_extract`. NICE: `print_ui_json` (`nice_lite/data_structures/simple.py` 73, 347). Scripts:
    `print_ui_json` (`placeholder_audit.py`, `default_audit.py`, `capture_cli_review.py`), `print_ui_stream`
    (the validator), the calibration and the motion benchmark. Run in-process only: `cavgassemble`, `rank_cavgs`,
    `calc_pspec_assemble`, `commit_sigma2`, `learn_pose_student`, `learn_class_student`. No launcher found:
    `print_sym_subgroups`, `shape_rank_cavgs`, `export_cavgs`, the four `check_*`, `aggregate_chunks`, `kstest`,
    `pearsn`, `rotmats2oris`, `print_project_vals`, `split`; `scale_project` is reachable only by hand (its one
    route, `sp_project%scale_projfile`, has no caller).
  - *Roles the names take* (decision 13): every name a part script runs gets a `<program>_part` entry (the 20
    below); lanes keep dispatching JOB frames under the original names (the part commands, the dealt `refine3D`
    jobs and `refine3D_start`); the 28 private-only programs are internal entries, hidden from lists, help, JSON
    and NICE; the shared names with one commander (`postprocess`, `automask`, `maskops`, `binarize`, `split`,
    `print_ui_json`) are public `simple_exec` programs already; the stream's `pick_extract` keeps its name and the
    private set job becomes `pick_extract_set`; the eight stream programs and `persistent_worker` take their own
    roles. No name needs two commanders in one role. `pick_extract_set` and every `<program>_part` name are
    free: no program, router case or `prg=` value in `src`, `production`, `scripts` or `nice` uses them.
  - *The `<program>_part` entries.* 18 files call `gen_scripts_and_schedule_jobs` (20 sites; section 3's 19
    counted the defining `simple_qsys_env.f90`); their parts run 20 commands: `prune_project`, `scale`,
    `tseries_track_particles`, `tseries_motion_correct`, `cls_expansion`, `ctf_estimate`, `extract`, `flex_pca`,
    `fractionate_model`, `gen_pspecs_and_thumbs`, `make_cavgs`, `motion_correct`, `pick`, `preprocess`,
    `reconstruct3D`, `reextract`, `refine2D`, `refine3D`, `predict_poses`, `predict_classes`. Callers:
    `simple_commanders_project_ptcl` (prune 523, scale 913), `single_commanders_trajectory` 113,
    `single_commanders_tseries` 124, and in `src/main/strategies/parallelization/` the cls_expansion 270,
    ctf_estimate 275, extract 583, flex_pca 469, fractionate_model 586, gen_pspecs_and_thumbs 246, make_cavgs 461,
    motion_correct 295, pick 517, preprocess 393, reextract 620, refine2D 417, refine3D 2600 and 2626 strategies,
    `simple_rec3D_service` 245 and `simple_strategy_student_common` 319. Against the client table of the local
    backend's run (`local_backend_resident.md`, Phase 0): the same callers; the `refine3D` fixture here is the
    6vxx stage project at two parts (that table's was the multistate labels route at six parts on two units,
    whose prepared start this machine does not have), and the two time-series clients, which had no fixture
    there, have one here.
  - *Reads of an executable's name* (decision 13): `executable_name()` (`simple_fileio.f90` 627-634, the one
    read of argv[0]) feeds `params%executable` (`simple_parameters_phases.f90` 55): `sp_required` skipped for
    `simple_private_exec` (82), no run directory for it (126), `dir_exec` as given for `simple_stream` (130), no
    log file for it (159); `cmdline%parse` (`simple_cmdline.f90` 83-157: `prg=` or `test=` by executable, the
    program's registered executable must match argv[0] (113-114), `prg=list` per executable); the UI lists and
    `get_ui_default` keyed by executable (`simple_ui.f90` 159-241, `simple_ui_program.f90` 234); the program
    registrations name their executable (`simple_ui_stream.f90` 8 programs, the test UI 58). Names written as
    paths: `simple_solve2D_chunk.f90` 276-277 (`/simple_exec` to `/simple_private_exec`), `exec_bin=
    'simple_private_exec'` in `simple_stream_stage_refpick.f90` 572, `simple_stream_stage_solve3D.f90` 1511,
    `simple_stream_pool2D.f90` 306 and 309, `simple_qsys_env.f90` 239 (the default) and 678
    (`simple_persistent_worker`), `simple_test_dispatch.f90` 553-554 (requires `bin/simple_private_exec`), the
    `script_exec` literals in four entry programs, `restarted_exec(..., 'simple_exec'|'single_exec')` in five exec
    routers, `exec_bin='simple_exec'` at 12 sites (stream solve3D and initial analysis, sieve, flex tree, stream
    utils, solve2D chunk). `is_resident_fixture_lane` (`simple_commanders_test_class.f90` 1058-1061) decides by
    argument, not by name. NICE launches `simple_stream prg=master` (`nice_lite/data_structures/simple.py` 74,
    252) and `simple_private_exec prg=print_ui_json` (73, 347) by name through `PATH`, and tags a synthetic job
    `pckg="simple_stream"` (`batchjob.py` 1067); ten files of `nice/` name `simple_stream` (six as a word).
  - *How each launch finds its executable today.* `$SIMPLE_PATH/bin/<name>`: part scripts, lanes
    (`simple_qsys_resident.f90` 503-506, `posix_spawnp`), `script_exec`, pool2D's queue, the solve2D chunk's
    sigma2 job. Bare name through `PATH`: `restarted_exec` (`simple_exec_helpers.f90` 41-46), the stream stage jobs
    given `exec_bin` (written into the script as given), the persistent worker's job script, NICE. Forked without
    exec: the stream stages, the test dispatcher's children.
  - *Word counts of the four retiring names* (`rg -w`, lines/files; private_exec, stream, test_exec, worker):
    src 48/19, 20/10, 89/21, 3/2; production 11/3, 18/4, 12/2, 4/2; scripts (not house) 19/10, 12/3, 8/6, 1/1;
    nice 4/1, 29/6, 0, 0; `.github/skills` 10/8, 10/7, 48/37, 1/1; docs 10/4, 12/10, 33/14, 0; AI_notes policies
    6/4, 4/4, 55/14, 4/1; guides 0, 0, 4/2, 0; specification 0, 1/1, 0, 0; `.github/workflows` and `cmake/` none;
    AGENTS.md 3 lines of `simple_test_exec`.
- **Part commands through stand-in schedulers** (R6; `RUN/scratch/keep/tools/parts_capture4.sh`). For each part
  command a fresh folder `RUN/scratch/keep/parts/base/<backend>/<client>` receives a copy of its fixture project,
  the project's queue is set to the backend with `simple_exec prg=update_project qsys_name=<backend>` (the queue
  comes from the project's computing environment; `qsys_name` on the command line does not override it), and the
  program runs at `nparts=2 nthr=1 SIMPLE_SEED=20261224`, by the build's absolute path, with that backend's
  stand-ins first in `PATH` (`RUN/scratch/keep/tools/decoys/<backend>`: `sbatch`; `bsub`, which reads the script
  on standard input; `qsub` for PBS and for SGE; `scancel`, `bkill` and `qdel` log their arguments and exit 0).
  A stand-in copies each script to `RUN/scratch/keep/scripts/base/<backend>/<client>/` and runs it in the
  background. The 6vxx fixtures are the stage projects of one base run of `test=simulated_workflow suite=6vxx`
  at one thread (`RUN/scratch/keep/fixtures/sw6vxx`, PASS, FSC=0.143 at 4.23 A, 1923 s): `1_import_movies` (16
  simulated movies), `2_motion_correct`, `3_ctf_estimate`, `4_pick`, `5_extract`, `6_solve2D`, `7_solve3D`.
  Every client ran on `slurm`, `lsf`, `pbs` and `sge` with exit 0 and no process left (load 2 to 39):

  | Part command | Fixture and keys | Scripts per backend | Product files kept / excluded | Wall on slurm (s) |
  | --- | --- | --- | --- | --- |
  | `refine3D` | `7_solve3D`, `pgrp=c3 mskdiam=180 maxits=2` | 6 | 35 / 16 | 127 |
  | `refine2D` | `5_extract`, `ncls=4 maxits=3 mskdiam=180` | 6 | 27 / 10 | 12 |
  | `make_cavgs` | `6_solve2D` | 2 | 5 / 8 | 3 |
  | `reconstruct3D` | `7_solve3D`, `pgrp=c3 mskdiam=180` | 2 | 17 / 7 | 27 |
  | `cls_expansion` | `6_solve2D`, `ncls=8 mskdiam=180` | 2 | 26 / 4 | 11 |
  | `fractionate_model` | `7_solve3D`, `pgrp=c3 mskdiam=180 fromf=1 tof=16 stepf=8` | 6 | 64 / 21 | 56 |
  | `preprocess` | `1_import_movies` | 2 | 96 / 20 | 184 |
  | `motion_correct` | `1_import_movies` | 2 | 80 / 20 | 140 |
  | `ctf_estimate` | `2_motion_correct` | 2 | 32 / 4 | 52 |
  | `gen_pspecs_and_thumbs` | `2_motion_correct` | 2 | 32 / 4 | 7 |
  | `pick` | `3_ctf_estimate`, `picker=segdiam` | 2 | 32 / 4 | 100 |
  | `extract` | `4_pick`, `box=192` | 2 | 16 / 16 | 3 |
  | `reextract` | `6_solve2D`, `box=160` | 2 | 16 / 4 | 3 |
  | `prune_project` | `6_solve2D` | 2 | 17 / 4 | 2 |
  | `scale` | `simple_private_exec prg=scale_project newbox=96 mkdir=yes` on `5_extract`, one folder down (its stacks go to `../stack_parts_sc`) | 2 | 16 / 4 | 1 |
  | `predict_classes` | `simple_private_exec prg=predict_classes` on the class_student test's unseen particles, model and averages, `mskdiam=200` | 2 | 3 / 4 | 2 |
  | `predict_poses` | `simple_private_exec prg=predict_poses` on the pose_student test's master project, model and truth, `mskdiam=100 student_k=0` | 2 | 6 / 7 | 15 |
  | `flex_pca` (and its `reconstruct3D` parts) | the flex_pca_blobs test's phantom and command line, `mlx=no` | 8 | 74 / 17 | 19 |
  | `tseries_motion_correct` | `single_exec`; 12 integrated micrographs of `2_motion_correct` imported as a series (`tseries_import`) | 2 | 24 / 16 | 73 |
  | `tseries_track_particles` | `single_exec`; that series motion-corrected in place, two particles, `ncunits=2 fbody=track` | 2 | 15 / 4 | 2 |

  The class_student, pose_student and flex_pca_blobs fixtures come from one base run of each test (4 threads,
  exit 0), restored at their original paths, which their projects name (`RUN/scratch/keep/harvest`); the
  time-series fixtures were built here (`RUN/scratch/keep/fixtures/tseries`). `scale_project`,
  `predict_classes` and `predict_poses` have no public front door at the base. The products of the four backends
  agree under the identity rules below except for the backend's own name in the job history (the
  `update_project qsys_name=<backend>` line), so every part product repeats over four runs. Nothing parses a
  submit command's output (only its exit status counts), so the stand-ins stand in fully for submission; the
  scripts and products of all four backends are verified. Not verified, since no scheduler runs here: each
  scheduler's tracking. The job record keeps `SLURM_JOB_ID`, `LSB_JOBID` or `PBS_JOBID` when set and `none 0`
  otherwise (every record here is `none 0`). **SGE is listed as unverified for tracking:** its record has no
  branch, so an SGE job is always `none 0`, and its liveness check and cancellation fall back to `kill` on the
  master's host, which cannot reach a job on another node.
- **Scripts of every backend** (`RUN/scratch/keep/scripts/base`): the part scripts above per cluster backend;
  for `slurm_worker`, `lsf_worker`, `pbs_worker` and `sge_worker` (`gen_pspecs_and_thumbs`, two parts) two
  worker job scripts each through the stand-in, which start `simple_persistent_worker nthr=1 port=39000
  server=<ip> worker_id=<n>` by bare name, and the two part scripts the master hands to the workers (header
  `#WRITTEN FOR EXECUTION BY SIMPLE_WORKER`, snapshotted before their deletion); `script=yes` for `local`,
  `slurm`, `lsf`, `pbs` and `sge` (`refine3D` and `preprocess`): one `<prg>_script` naming
  `<SIMPLE_PATH>/bin/simple_exec`, no part script; and the local backend's job scripts of the stream
  (`local_stream`, 33, from a stream_chains run). Of these, 14 name their executable bare: `simple_exec` for
  `cls_expansion` (4), `refine3D` (3), `solve2D` (2) and `solve3D_cavgs` (1), `simple_private_exec` for
  `assign_cavgs_states` (3) and `make_pickrefs` (1). The other 19 name `<SIMPLE_PATH>/bin/`: `simple_exec` for
  `solve2D` (11), `simple_private_exec` for `calc_pspec`, `extract`, `pick_extract` and `preprocess` (2 each).
- **Identity cases**, twice each on the base at one compute thread: `nthr=1`, `OMP_NUM_THREADS=1`,
  `OMP_THREAD_LIMIT=1` (`RUN/scratch/keep/tools/runcase2.sh`), `SIMPLE_SEED=20261224` for the `simple_exec` runs,
  the tests' own fixed seeds otherwise; run folders `RUN/scratch/keep/id/<case>/base_a` and `base_b`. Results
  under the rules below (files byte-equal / equal after normalisation / excluded / differing):
  - `test=simulated_workflow suite=1jxy` (shared-memory and two-part `solve3D`): both PASS with the same metrics
    (FSC=0.143 at 4.16 A shared and distributed; 1734 and 1836 s, load 5 to 10); 738 / 110 / 252 / 0.
  - distributed `refine3D` (6vxx `7_solve3D`, `pgrp=c3 mskdiam=180 maxits=2 nparts=2`, two lanes): 120 and
    131 s (load 3 to 9); 28 / 8 / 15 / 0.
  - `solve2D nrestarts=2` (6vxx `5_extract`, `ncls=4 mskdiam=180`; two restarts through `restarted_exec`):
    182 and 187 s (load 20 to 35); 324 / 5 / 12 / 0.
  - `test=stream_chains`: both PASS 28/28 (1615 and 1573 s, load 9 to 11). The chains run their stages' jobs
    asynchronously, and the test deletes its fixtures on success (they were hard-linked every 2 s into
    snapshots). The sieve chain repeats 1158 files and differs in 7 (38 in one snapshot only); the movies chain
    repeats 2718 and differs in 12 (57 in one only). The repeating files include the simulated truths, the
    multistate assignment maps and the `solve3D_cavgs` maps. The differing ones: the part `algndoc_1.simple` of
    chunks and pool and the chunks' `cavg_state.bin` (caught at different iterations), the raw part
    accumulators, a temporary movie, and two reference-picking sets still in flight when the chain was
    finalised. As section 6 allows, this case is judged on what repeats in all three base runs (the third
    below): the identity set is `RUN/scratch/keep/id/stream_chains/identity_set_{sieve,movies}.txt`, 1123 and
    2689 files, among them each chain's assignment maps and the movies chain's `solve3D_cavgs` maps.

  A third base run of each case (`base_t`, with the team display below) agrees with the first under the rules:
  1jxy 738 / 110 / 252 / 0 (PASS, 1450 s), `refine3D` 28 / 8 / 15 / 0 (100 s), `nrestarts` 324 / 5 / 12 / 0
  (93 s). The third `stream_chains` (PASS 28/28, 1182 s) reproduces 1123 of the 1158 files the sieve chain
  repeated in two runs and 2689 of the movies chain's 2718; the others depend on the chain's timing (optics maps
  published with 10 or 5 micrographs, chunk files cleaned before a snapshot caught them, raw part accumulators,
  the composition of three reference-picking sets, a temporary micrograph).
  *Team sizes inside the regions.* The third runs carried `OMP_DISPLAY_AFFINITY=TRUE` with a format that prints
  the team size; libgomp prints one line per thread for every team of two or more threads and nothing for a team
  of one (a 10-line program prints nothing at limit 1 and `team=2` twice at limit 2; `gen_pspecs_and_thumbs` at
  `nthr=2` prints `team=2` twice). No output of the third runs (logs, part logs, run folders) holds such a line:
  every OpenMP region of the identity cases ran with one thread. Every process of every run carried
  `OMP_THREAD_LIMIT=1` (`procwatch2.py`). Processes still show 2 to 6 threads, none of them OpenMP: a lane's
  parent watchdog, the memory monitor and prefetch threads, and FFTW's threads. The PCG master sets its thread
  count from `rec3D_master_nthr` (24 cores here, logged "12 threads per half of 24 master threads"), not from
  `nthr`: its even and odd solves are an OpenMP `parallel sections` of two on Linux (two POSIX threads on macOS,
  `simple_rec3D_master_halves.f90`), which the limit runs one after the other, and each plans its FFTs with
  `rec_half_nthreads` FFTW threads. FFTW is built with POSIX threads (`--enable-threads`), which
  `OMP_THREAD_LIMIT` does not cap. The reading taken (P0-9): "one compute thread" is `nthr=1` with every OpenMP
  team of one; FFTW's threads in the PCG master are the base's behaviour at any `nthr`, no key turns them off,
  the products repeat byte for byte with them, and the candidate runs under the same settings.
- **Lanes** (section 6). `run_labels_lane_reset` (`test=multistate_workflows suite=labels_lane_reset dir=<pass>`)
  reads the commands of `distr_simple_script_1` and `_2` from a run folder frozen when its first pass was
  submitted (`simple_commanders_test_highlevel_msworkflows.f90` 1780-1802): the dependency section 6 asks to
  replace. A local run writes no part script, so the frozen pass comes from a cluster backend: a stand-in
  `sbatch` that copies the run folder at the first submission of a `refine3D` script (`decoys/slurm_freeze`,
  `RUN/scratch/keep/fixtures/lane_reset_pass1`: 6vxx `7_solve3D`, `maxits=1 nparts=2`). On the base the test
  passes: 36 checks (fresh processes, one lane twice, both orders, fresh lanes, repeated jobs on one lane),
  retained lane memory 0.4 MiB against the 4.0 MiB allowance, 319 s, no lane test skipped
  (`RUN/scratch/logs/id/lane_reset_base_a.log`). The same two lane PIDs served the whole distributed `refine3D`
  case (seen from 0.5 to 119.4 s of 119.6 s, through every pass). A lane that ends fails its slot with "ended
  (state 1, code <exit code>)" or "(state 2, code <signal>)", which the pass's failure message carries;
  `forked_process` covers killed lanes (`case_dealt_lane_killed`, `case_lane_killed_sibling_held`).
- **Identity rules** (declared here, never extended; `RUN/scratch/keep/tools/rules.json`, `idcmp.py`). Every
  file of the two run folders is compared byte for byte; a file that differs is compared again with every run
  root read as `<RUN>` and every install prefix as `<SIMPLE_PATH>`: text line by line, `.simple` projects segment
  by segment and record by record from their header, other binary files bytewise with the paths replaced. Run
  tags have six characters, so fixed-width path fields align. Excluded: `BENCH/`, `memory_usage_*.csv`,
  `*_times.txt` (timing); `*.log`, `simple_log_*`, `*_OUTPUT`, `*_OUTPUT_*`, `SIMPLE_SUBPROC_OUTPUT`,
  `nohup.out`, `fort.*` (console); `stderrout/`, `*.job`, `EXIT_CODE_JOB_*`, `JOB_FINISHED_*`,
  `distr_simple_script_*`, `RESIDENT_PART_*`, `workers/` (bookkeeping); `*.pdf` (Ghostscript writes dates, a
  time-based uuid and an id; the plotted data are compared in their own files); `ptcls_sample_*` (named by
  pid). Skipped bytes: 121-128 of `*sigma2_state.bin`, 41-48 of its `.anchor`, 81-88 of `*sigma2_state*.records`
  (the particle layout digest, a hash of stack paths). Masked: `metadata.json` timestamp, starttime, stoptime,
  pid and created; `time=` and `date=` values; `<name>_seconds=` values; in `*_diagnostics.txt` the
  "label : seconds" profile lines and "is N% of accounted time"; in `solve3D_manifest.txt` the run_id,
  layout_digest, stack_digest and checksum lines (the repository's own rule); `solve3D_run_id=`; in
  `*.provenance` the layout digest of the first line and the recorded digest of `sigma2_state.bin`;
  `ptcls_sample_<pid>`; `test_stream_chain_<chain>_<pid>`.
- **Lookups today** (each decoy logs its call and then runs the build's binary, so a run completes and every
  call is counted; `RUN/scratch/logs/decoys/`). Lanes take `$SIMPLE_PATH/bin/simple_private_exec`: with
  `SIMPLE_PATH` at a decoy installation, a two-part `gen_pspecs_and_thumbs` on the local backend started both
  lanes from the decoy (`--resident 1|2 <master pid>`, 2 hits). Restarts take `simple_exec` from `PATH`:
  `solve2D nrestarts=2` hit the decoy first in `PATH` once per restart (2 hits). Jobs: a stream_chains run with
  decoys first in `PATH` hit them 14 times, the 14 bare names of the local job scripts above, one for one. The
  persistent workers' job scripts start `simple_persistent_worker` by bare name: a `slurm_worker` run hit the
  decoy twice. Every decoy run exited 0 and left no process. Part scripts and `script=yes` name
  `<SIMPLE_PATH>/bin/`, the configured path decision 7 keeps.
- **Stream.** A cycle is two legs, each a start of the master and its stop by SIGTERM. `simple_stream
  prg=master ... dir_exec=<d> mkdir=yes` does not run the stream on the base: the master's command line carries
  `dir_exec` to the preprocessing stage, which takes it as its own folder (`<d>/<d>`), and the stages after it
  read `preprocessing` and wait for nothing (logs `RUN/scratch/logs/stream_trials/`). NICE starts the master in
  its job folder with `mkdir=no` (`nice_lite/data_structures/simple.py` 270); that is the entry used, and a
  restart is the same command in the same folder (`AI_notes/policies/stream/restart_policy.md`, section 1, item
  2). This is the reading taken of section 6's "restarted with `dir_exec`" (P0-4). The master needs
  `smpd_downscale` on its command line. Settings of decision 18 (`RUN/scratch/keep/tools/stream_env.sh`, the
  master's environment overrides): 4 preprocessing jobs of 4 threads, 2 picking jobs of 8, 1 sieve chunk of
  16, 2 pool parts of 8, 2 3D parts of 8, the initial analysis' 2D and 3D jobs 16 threads in 1 part; the
  master logs this table. The initial analysis' own process asks for 32 threads (`INITIAL_ANALYSIS_NTHR`), with
  no override; `OMP_THREAD_LIMIT=16` in the run's environment caps it (P0-5). Data: the 16 simulated movies of
  the 6vxx fixture (a folder of links), `smpd=1.3 smpd_downscale=1.3 kv=300 cs=2.7 fraca=0.1 total_dose=40
  nmics=16 nparts=1 nthr=4`. Leg 1 ends when preprocessing reports 16 movies, leg 2 once the initial analysis
  has published its picking references (`RUN/scratch/keep/tools/stream_cycle.sh`). Cycles `base_a` and `base_b`:
  legs met their condition after 206 and 562 s (`base_a`, load 28 to 20), 195 and 230 s (`base_b`, load 11 to
  7); the master exited 0 on every SIGTERM within 16 to 21 s; no process left. Largest thread counts: 17 in
  leg 1, 78 in leg 2 (the initial analysis); picking jobs 65; FFTW's threads nest inside OpenMP teams there. At
  these thread counts the products do not repeat byte for byte (motion correction and CTF differ in the last
  digits; 729 against 730 picked particles; 3 against 1 `solve3D_cavgs` attempts; a third optics map in
  `base_a` only). What repeats (`RUN/scratch/keep/stream/repeat_set.txt`, 86 lines): each leg's condition,
  exit 0 and no leftover; preprocessing's four job sets (5, 5, 5 and 1 micrographs) and `STREAM_FINISHED`;
  optics maps 1 and 2; `make_pickrefs` exit 0 with its markers; reference picking's sets 1 and 2 and
  `STREAM_FINISHED`; every stage project; the published picking references; no retry folder; and the restart
  lines (16 accepted micrographs imported again, the initial analysis cleared, seven stages "RESTARTING EXISTING
  JOB", optics map 1 restored for 15 micrographs). The stage projects carry no job history (the master has no
  project file).
- **Decisions under delegation.**
  - P0-1. `-DUSE_MLX=OFF`: the dell's RTX PRO 2000 and CUDA 13.5 would make the configure build MLX; the run is
    a CPU run (R1) and tests nothing on a GPU.
  - P0-2. `-DCMAKE_EXE_LINKER_FLAGS=-static-libgcc`: without it the base does not link with gcc-toolset-15 on
    EL8 (above). A link flag on the configure line, no source change, for base and candidate alike.
  - P0-3. The rebuild count runs on a fresh tree configured like the base's, since a CMake tree cannot be copied
    to another path.
  - P0-4. The stream runs use NICE's entry (above); `dir_exec` on the master is a base defect, not this run's.
  - P0-5. The stream settings above (R8); the stages' jobs are set to at most 16 OpenMP threads, and
    `OMP_THREAD_LIMIT=16` is the one cap available for the initial analysis' own process. FFTW's threads nested
    in OpenMP teams exceed the settings at any thread count above one; they are the base's behaviour, recorded.
  - P0-6. The fixtures of the identity cases and of the part commands as listed; the queue is set in the
    fixture project; `scale_project`, `predict_classes` and `predict_poses` run through `simple_private_exec`,
    their only front door at the base; the time-series fixtures are built from the 6vxx micrographs.
  - P0-7. The identity rules above; `stream_chains` and the stream cycles are judged on what repeats.
  - P0-8. Decoys forward to the real binary after logging, so a run completes and every call is counted.
  - P0-9. "One compute thread" as read above.
- **Platform differences met** (R5): the PCG master's half solves (`simple_rec3D_master_halves.f90`: two POSIX
  threads under `MACOSX`, an OpenMP `parallel sections` of two otherwise) and its thread count, clamped to
  `omp_get_thread_limit()` under `MACOSX` only (`simple_rec3D_master_assembly.f90`); `self_exe_path`
  (`simple_posix.c`), which Phase 1 uses, reads `/proc/self/exe` on Linux and `_NSGetExecutablePath` on macOS.
  Phase 0 changed no code.
- **For the maintainer, found on the base:** the gcc-toolset-15 link failure (P0-2); the master with `dir_exec`
  (P0-4); the stale reviewed stream UI contract (122 lines); FFTW's POSIX threads not capped by the OpenMP thread
  limit, and the PCG master's threads taken from the machine at `nthr=1`; the SGE job record without a scheduler
  id; a lost lane's exit reported only through the pass's failure text.
- **Exit.** In this entry: the inventory; the frozen products with their exclusions (identity runs
  `RUN/scratch/keep/id`, part products and scripts `RUN/scratch/keep/parts` and `RUN/scratch/keep/scripts`,
  fixtures `RUN/scratch/keep/fixtures` and `RUN/scratch/keep/harvest`, rules `RUN/scratch/keep/tools/rules.json`);
  the stream settings and what repeats (`RUN/scratch/keep/stream`); the backends (all four stood in for scripts
  and products; SGE unverified for tracking). Two base runs of every identity case agree under the rules
  (`stream_chains` on its set of what repeats), a third agrees too; the part commands' products are frozen;
  Release and Debug built and passed the fast gate; `scripts/check_tree.sh` and `scripts/simple_check.py all`
  pass after this edit; nothing is edited but this note.

### Phase 1, the lookup and the local record (2026-12-24, dell)

RUN is the run directory as in Phase 0. The run's trees: `REPO/build` (Release) and `REPO/build_debug` (Debug),
configured with Phase 0's line (P0-1, P0-2), with the GCC 15.2.1 caches of Phase 0's base source copied into
`REPO/.deps` (ignored by git) beside the Mac's.

- **Changes** (5 source files, all in the table's Phase 1 rows; this note).
  - `src/utils/qsys/simple_qsys_env.f90`: lanes start the `simple_private_exec` beside the running program
    (`lane_executable`, from `self_exe_path`; the configured `<simple_path>/bin/` one only where the platform
    cannot name the running program). A bare executable name given to an asynchronous job
    (`exec_simple_prg_in_queue_async`, `exec_simple_prgs_in_queue_async`) is written into its script as
    `<simple_path>/bin/<name>`, the configured installation (`installed_executable`): the stream stages' jobs,
    the solve2D chunks' per-job executables and the persistent workers' job scripts no longer look their program
    up in `PATH`.
  - `src/main/strategies/parallelization/simple_exec_helpers.f90`: `restarted_exec` runs the resolved path of the
    running program (`self_exe_path`, quoted); its `executable` argument stands in only where the platform cannot
    name the running program, so the exec routers that pass `simple_exec` or `single_exec` are not changed.
  - `src/utils/qsys/simple_qsys_ctrl.f90`: a script of the local backend records `local <pgid>` (`ps -o pgid=`)
    as its third line and reads no scheduler variable; the other backends' record line is byte for byte the
    base's. `on_local_backend` decides by the controller's backend type. The cancel (`cancel_queued_job`) is
    unchanged: a record other than `slurm`, `lsf` or `pbs` already gets a SIGTERM to the script's process group on
    its host, or to the script and its children when it leads none.
  - `src/utils/qsys/simple_qsys_job_record.f90`: its header names the local record (two lines shorter: the static
    gate's `file_header` ledger allows 31 lines and a longer first version failed it).
  - `src/utils/qsys/simple_qsys_ctrl_tester.f90` (suite `qsys control` of `unit_parallel`): the pinned local part
    script takes the new record line (the dispatched one keeps the scheduler line); the new case
    `test_local_job_cancel_in_allocation` starts a real local job with `SLURM_JOB_ID=4242` in the environment and a
    stand-in `scancel` that logs its calls first in `PATH`, and checks that the record holds `local` and the
    script's own process group, that the cancel ends the script and its sleeping child, and that `scancel` is
    never called. The test sets the two variables through its own `setenv` interface, as `simple_rnd` and
    `simple_test_dispatch` do (no shared owner exists).
- **The check fails without the fix.** With the base's `simple_qsys_ctrl.f90` restored for one build and the new
  tester kept, `qsys control` failed 5 of 102 checks: the local part script's line; the record held `slurm`, not
  `local`; its id was 4242, not the process group; the script and its child kept running; the stand-in `scancel`
  was called with `4242` (`RUN/scratch/logs/p1_failcheck_unit_parallel.log`). The fix put back, `unit_parallel`
  passes again.
- **Builds and gates.** Release `REPO/build`: 0 compiler warnings; fast gate 15/15 in 30 s
  (`RUN/scratch/logs/p1_build_release.log`). Debug `REPO/build_debug`: 0 compiler warnings, fast gate 15/15 in
  168 s (`p1_build_debug.log`). `unit_parallel` 11 groups, 1299 assertions (the base's 1292 and 7 new);
  `forked_process` in the foreground 5 groups, 346 assertions, as on the base (`p1_unit_parallel.log`,
  `p1_forked_process.log`). `scripts/check_tree.sh` passed and `scripts/simple_check.py all` exit 0 (2107 ledger
  findings, one fewer than the base's).
- **Lookups** (`RUN/scratch/keep/tools/decoys_demo.sh`, the four demonstrations of Phase 0 on the candidate;
  `RUN/scratch/logs/decoys/p1*`): D1 lanes with `SIMPLE_PATH` at a decoy installation: 0 hits (2 on the base),
  the lanes are `REPO/build/bin/simple_private_exec`; D2 `solve2D nrestarts=2` with decoys first in `PATH`: 0 hits
  (2); D3 stream_chains with decoys first in `PATH`: 0 hits (14; the run passed 28/28 with 154 processes of the build); D4 a `slurm_worker` run: 0 hits (2), its
  worker job script names `<SIMPLE_PATH>/bin/simple_persistent_worker`. Every run exited 0 and left no process.
- **Lanes.** The same two lane PIDs served the whole distributed `refine3D` identity run, through every pass and
  rest (0.5 to 114.9 s of 115 s). `labels_lane_reset` on the frozen pass of Phase 0: 36 checks pass, retained lane
  memory 0.4 MiB against 4.0 MiB, no lane test skipped (`RUN/scratch/logs/id/lane_reset_p1rn_a.log`).
- **Identity cases** on the candidate at one compute thread (tag `p1rn_a`), against the base's first runs under
  Phase 0's rules: distributed `refine3D` 28 / 8 / 15 / 0 (115 s); `nrestarts` 324 / 5 / 12 / 0 (81 s);
  1jxy 738 / 110 / 252 / 0 (PASS with the base's metrics, FSC=0.143 at 4.16 A shared and distributed, 1372 s);
  stream_chains PASS 28/28 (1332 s), judged on the set of what repeated in the base's three runs: of its 1123
  (sieve) and 2689 (movies) files, every final map is byte-identical (26 and 24: the multistate assignment maps,
  their halves and post-processed maps, the `solve3D_cavgs` maps, the truths). The other differences are of the
  classes the base's own runs showed: files the 2 s snapshot catches or not (a raw part accumulator, an assembly
  record, a cleaned chunk's files, two temporary micrographs), job sets still in flight when a chain was
  finalised (`initial_analysis/spprojs/all/00001`, reference picking's `00007` and its `metadata.json`), and the
  set's 29 local job scripts (`distr_<label>`), which the identity rules did not exclude and which this phase
  changes on purpose: by the script rule (`RUN/scratch/keep/tools/scriptdiff.py`,
  `RUN/scratch/logs/id/scriptdiff_stream_chains_p1.txt`) 14 differ in the record line and the executable (a bare
  name became `<SIMPLE_PATH>/bin/<name>`), 15 in the record line only, and nowhere else. All 33 job records of
  the run read `local <pgid>` with the process group equal to the script's pid.
- **Platform** (R5): no C code changed. Places that differ by platform and that this phase relies on:
  `self_exe_path` (`/proc/self/exe` on Linux, `_NSGetExecutablePath` on macOS, blank elsewhere, where the lanes
  and restarts fall back to the configured installation and the `executable` argument); the local backend's
  `setsid`, present on Linux, absent on macOS, where a local job leads no process group, its cancel takes the
  script and its children, and the new case skips its process-group check (`command -v setsid`); `ps -o pgid=`,
  which macOS's `ps` takes as Linux's does. To run on the Mac: the decoy checks and `unit_parallel`.
- **Decisions under delegation.** P1-1: `restarted_exec` keeps its `executable` argument as the fallback, so
  Phase 1 touches no exec router (a Phase 2 to 4 file). P1-2: bare job executables resolve in `qsys_env`, the
  one place every asynchronous job passes, instead of at the stream stages that name them (Phase 3 files); the
  names those stages pass change in Phase 3. P1-3: the local record keeps the three-line format, with `local
  <pgid>` as its third line, so the reader needs no change. P1-4: the new case uses a local `setenv` interface.
- **Exit.** `unit_parallel`, `forked_process` and `labels_lane_reset` pass; the decoy checks hit 0 for lanes, jobs,
  workers and restarts; the same lane PIDs across rests; with `SLURM_JOB_ID` set and a stand-in `scancel` first in
  `PATH`, cancelling a local job signals its process group and never calls `scancel`; the identity cases are
  unchanged; Release and Debug built and passed the fast gate; `check_tree.sh` and `simple_check.py all` pass.

### Phase 2, tests through `simple_exec` (2026-12-24, dell)

RUN and REPO as in Phase 0. The run's trees as in Phase 1: `REPO/build` (Release, tests on) and
`REPO/build_debug` (Debug).

- **Changes** (11 files, all in the table's Phase 2 rows; this note).
  - `production/simple_exec.f90`: the first argument decides. `test=<name>` enters the test front door, the body
    of `simple_test_exec.f90` moved into the contained `run_test`: the fixed seed (`fix_test_seed`) before the test
    UI is made, `seed_offset` moving it and leaving the command line after `script_exec`, the test's name set as
    `prg` before any commander constructs parameters, the four test routers. It is compiled only under the
    definition `SIMPLE_TESTS`; without it `test=` stops before any UI is made, with `test=<name> needs a build
    with the tests; configure with BUILD_TESTS=ON`. The public path is the contained `run_program`, as before; the
    tail (persistent worker, lanes, memory monitor, log, version and timer) is shared.
  - `production/simple_test_exec.f90` removed (`rm`; its body is `run_test`), and with it the target
    `simple_test_exec` (P2-2).
  - `production/CMakeLists.txt`: `target_compile_definitions(simple_exec PRIVATE SIMPLE_TESTS)` under
    `BUILD_TESTS`, on that target alone; the GTK libraries of the `gtk` test link into `simple_exec` under
    `BUILD_TESTS` and `USE_GTK`; the 35 CTest commands run `$<TARGET_FILE:${SIMPLE_EXE}> test=...`; the comments
    name `simple_exec test=`.
  - `src/main/params/simple_cmdline.f90` (`parse`): a test is recognised by its first argument (`test=`),
    whatever the executable's name; the executable check, the `prg=list` cases and the usage on a bare program
    name apply to the public programs only.
  - `src/main/params/simple_parameters_tester.f90`: the executable a test run records is `simple_exec` (the
    expected name; the assertion still checks that the directory is stripped).
  - `src/main/commanders/test/simple_test_dispatch.f90` (a message), `src/main/apis/simple_test_exec_api.f90`
    (its `!@descr:` line), `src/CMakeLists.txt` (the comment of the test filter; the filter is unchanged).
  - `scripts/checks/test_registry.py`: a highlevel CTest entry must read
    `COMMAND $<TARGET_FILE:${SIMPLE_EXE}> test=<args>`. Planted: an entry in the old form fails (not in the form,
    and the registry row has no entry), and an entry whose arguments differ from its registry row fails; restored,
    the check passes (`RUN/scratch/logs/p2_plant1.log`, `p2_plant2.log`).
  - `scripts/run_mlx_qualification.sh`: its test executable is `simple_exec` (checked with `bash -n` only: it
    needs MLX, which the run's trees leave off, P0-1).
  - `scripts/simple_build.sh`: the comment of the tests-off cleanup (CTest's earlier list would run
    `simple_exec test=`, which that build refuses); the cleanup is unchanged. `scripts/tests/test_build_scripts.py`:
    22 tests pass (`p2_test_build_scripts.log`).
- **Decisions under delegation.** P2-1: the front door stays in `production/simple_exec.f90` under the
  definition, not in a stub library source: the tests-in step then compiles the base's library sources and one
  entry source. P2-2: the target `simple_test_exec` goes in Phase 2, since its source moved into `simple_exec`; each
  phase still builds. P2-3: the test programs' UI keeps the executable label `simple_test_exec` until Phase 4's
  names: nothing prints it, `parse` no longer compares it for a test, and `unit_ui` asserts it. P2-4: the name
  `simple_test_exec` in usage comments of the test commanders, in `simple_test_utils`, `simple_rnd`,
  `scripts/probe_entity_users.py`, `scripts/test_review_dossier.py`, `scripts/tests/test_build_scripts.py`, the
  stale-binary removal of `scripts/simple_build.sh`, the policies and the skills is Phase 4's.
- **Builds and gates.** Release `REPO/build`: 0 compiler warnings, fast gate 15/15 in 31 s
  (`p2_build_release.log`). Debug `REPO/build_debug`: the four changed library sources and the entry compiled,
  0 warnings, fast gate 15/15 in 162 s (`p2_build_debug.log`). `ctest -N` lists 48 entries, as on the base: the
  budget's 47 (15 fast, 8 library, 23 highlevel, 1 platform) and `gtk`, which `USE_GTK` adds; every one runs
  `REPO/build/production/simple_exec` (`p2_ctest_N.txt`). The declaration formatter ran on the five Fortran
  files. `scripts/check_tree.sh` passed (2106 ledger findings,
  one fewer than Phase 1's) and `scripts/simple_check.py all` exit 0 (`p2_check_tree.log`,
  `p2_simple_check_all.log`).
- **Tests through `simple_exec`.** `test=unit_parallel` 11 groups, 1299 assertions; `test=forked_process` in the
  foreground 5 groups, 346 assertions (among them the forked children's and the test dispatcher's exit statuses
  and signals), as in Phase 1 (`p2_unit_parallel.log`, `p2_forked_process.log`).
- **Seeds** (`RUN/scratch/keep/tools/seedcheck_p2.sh`: `unit_parallel` under `strace -f -e trace=execve -v`,
  with `SIMPLE_SEED=999` in the environment; `p2_seed_{base0,cand0,base7,cand7}.log`). Every child the run starts
  inherits `SIMPLE_SEED=20260923`: 262 on the base's `simple_test_exec`, 281 on `simple_exec test=` (Phase 1's
  new case starts the 19 more). With `seed_offset=7` every child inherits 18601311250 (20260923 + 7 x 2654435761)
  on both. Both pass.
- **A test's queue script.** `test=unit_parallel script=yes projfile=<fixture> seed_offset=7` writes
  `unit_parallel_script` on both; the two differ in the run directory and the executable's path and name, and both
  export `SIMPLE_SEED=18601311250` and keep `seed_offset=7` (`p2_test_script_base.txt`, `p2_test_script_cand.txt`).
  Each script, run, passes `unit_parallel`.
- **Rebuild count** (`RUN/scratch/keep/tools/rebuild_count2.sh`: Phase 0's cycle on `REPO/build`, counting entry
  objects as well; `p2_rebuild_count.log`, `p2_rc.step1.log` to `step4.log`). Tests out: 0 library sources and
  the entry `simple_exec.f90`, 6 links (base: none, 6 links). Tests in (`--with-tests --no-gate`): 283 library
  sources (230 testers, 48 test commanders, 5 test routers and API) and the entry `simple_exec.f90`, 284 objects,
  6 links, 34 s (base: the same 283 and the entry `simple_test_exec.f90`, 284 objects, 7 links, 42 s). Tests out:
  0 and the entry. A last `--with-tests` put the tests back (the same 284; `check_tree.sh` passed, fast gate 15/15
  in 35 s, 0 warnings). The tests-in step is no higher than the base's, and each flip recompiles the one entry
  source that carries the definition.
- **The tests-off build refuses `test=`** (after both tests-out steps, in an empty directory with a clean
  environment): `simple_exec test=unit_parallel`, `test=mini_stream` (also a public program's name) and
  `test=list` each exit 1 within 35 ms with `test=<name> needs a build with the tests; configure with
  BUILD_TESTS=ON`, raised in the main program before `run_program` makes the UI, and leave no file.
- **End to end.** `simple_exec test=simulated_workflow suite=1jxy` at one compute thread (tag `p2rn_a`): PASS
  shared and with two parts, FSC=0.143 at 4.16 A both, 1303 s, no process left; against the base's first run
  under Phase 0's rules 738 / 110 / 252 / 0, as in Phase 1 (`RUN/scratch/logs/id/sw1jxy_p2rn_a.log`,
  `cmp_sw1jxy_p2.tsv`). `forked_process` again on the final tree, in the foreground: 5 groups, 346 assertions
  (`p2_forked_process_final.log`).
- **Platform** (R5): no C code changed. The definition and the `#ifdef` go through gfortran's preprocessor as
  the entry's `#include` already did, on both platforms; this phase relies on nothing that differs by platform.
  To run on the Mac: the fast gate, `simple_exec test=forked_process`, and the tests-off refusal.
- **Exit.** Tests on, off, on: the tests-in step compiles as many objects as the base's (284) and each flip the
  one entry source; the seeds the children inherit, with and without `seed_offset`, are the base's; the children's
  statuses (`forked_process`), 48 CTest entries (the budget's 47 and `gtk`), the 15 fast suites in Release and
  Debug, and `forked_process` in the foreground as on the base; the tests-off build refuses `test=` with a message
  and status 1 before any UI is made; `check_tree.sh` and `simple_check.py all` pass.

### Phase 3, stream, worker and internal programs behind `prg=` (2026-12-24, dell)

RUN and REPO as in Phase 0; the trees `REPO/build` (Release) and `REPO/build_debug` (Debug) as in Phase 1. The
steps ran in the order of the phase, each built and checked before the next: Release builds after steps 1, 2, 3+4
and 5+6 (`RUN/scratch/logs/p3s1_build_release.log`, `p3s2_`, `p3s34_`, `p3s56_`), the move of step 3 and steps 3, 5
and 6 also in Debug (`p3s3move_build_debug.log`, `p3s3_`, `p3s5_`, `p3s6_`).

- **Changes** (55 files besides this note, 10 of them the regenerated command reference; every file in a row of the
  table that lists Phase 3; one row added, below).
  - *The role.* `src/main/params/simple_exec_role.f90` (new): a process has one role, public (the default), stream
    or internal, which its front door sets once from the entry of the program it runs, before the command line is
    parsed. `simple_parameters_phases.f90` reads it where it read the executable's name: the project requirement,
    the run directory and the log of a public or stream program, `dir_exec` as the run directory of a stream
    program. The component `parameters%executable` is gone (`simple_parameters.f90`, `_core.f90`);
    `simple_parameters_tester.f90` asserts the public role and adds `test_execution_roles` (an internal run makes
    no run directory and needs no project of its own; a stream run takes `dir_exec` unnumbered).
  - *The stream programs.* `src/main/exec/simple_exec_stream.f90` (new) holds the dispatch of
    `production/simple_stream.f90`, which is removed (`rm`) with its target. The eight stream programs are
    registered for `simple_exec` (`simple_ui_stream.f90`); a stream program is one of the stream category
    (`is_stream_program` in `simple_ui.f90`, from the stream module's own descriptor). `simple_exec` sets the stream
    role for one before parsing and calls the stream router after the others (`simple_exec_api.f90`,
    `production/simple_exec.f90`). `simple_exec prg=list` prints the batch menu as before, then the stream menu;
    category orders are checked per menu (`project` and `stream` share order 10). `simple_cmdline.f90` loses its
    `simple_stream` cases. `production/validate_complete_ui_json.py` selects the stream programs by category;
    `production/stream_ui_contract.json` changes in its 8 `"executable"` lines only (`simple_stream` to
    `simple_exec`). `scripts/default_audit.py` follows the stream programs as `simple_exec` routes (its special
    stream path is gone) and requires every router to lead to a commander; `scripts/tests/test_default_audit.py`
    checks that per router. `scripts/command_reference.py` drops `simple_stream` and lists the stream categories
    after the others; the reference pages and `mkdocs.yml` are regenerated by it. The memory monitor's labels of
    the master and its stages name `simple_exec` (`simple_commanders_stream_p00_master.f90`,
    `simple_forked_process.f90`).
  - *The internal programs.* `production/simple_private_exec_driver.f90` moved to `src/main/exec/` (`mv`, one edit,
    built in Debug), then rewritten: imports with only-lists, `is_internal_program` and `run_internal_program` (the
    internal role, `parse_private` with the keys of the program it runs, no job history), the case `pick_extract`
    renamed `pick_extract_set`. `simple_exec` runs a name of the private table or a part entry before its public
    programs, with no public tail. `simple_private_prgs.f90`: `private_prg_exists`; entries for `pick_extract_set`
    (required `dir_target`, the stream stage's one required key) and for the three utilities without keys; the
    usage line names `simple_exec`. `simple_cmdline%parse_private(prgname)`; no `simple_private_exec` case in
    `parse`. Launches: the queue's default executable is `simple_exec` (`simple_qsys_env.f90`); the stream's
    `make_pickrefs`, `assign_cavgs_states` and pool jobs name `simple_exec` (`simple_stream_stage_refpick.f90`,
    `_solve3D.f90`, `simple_stream_pool2D.f90`); the reference-picking job sets run `pick_extract_set`, the
    preprocessing job sets and the initial analysis's extraction jobs their part entries (P3-5;
    `simple_stream_stage_preprocess.f90` and its tester, `simple_stream_stage_initial_analysis.f90`); the solve2D
    chunk's path rewrite to `simple_private_exec` is gone (`simple_solve2D_chunk.f90`); the test dispatcher needs
    `bin/simple_exec` (`simple_test_dispatch.f90`); a message of `simple_flex_pca_strategy.f90`; the CMake targets
    that print the UI JSON, the launcher and the default audit run `simple_exec` (`production/CMakeLists.txt`);
    `scripts/checks/cli_chain.py` reads the driver at its new path.
  - *The part entries.* `simple_qsys_ctrl.f90`: `PART_ENTRY_SUFFIX` (`_part`); `generate_script_part` writes the
    part's program as `prg=<program>_part`, in the scripts of the cluster backends and those handed to persistent
    workers. The driver holds the 20 entries (`PART_PROGRAMS`); a lane keeps the original names.
    `simple_qsys_ctrl_tester.f90` pins `prg=refine3D_part`.
  - *The lanes.* `simple_exec --resident` (first argument) enters the lane loop; a master starts the `simple_exec`
    beside it (`lane_executable`; SINGLE's sibling). `simple_qsys_resident_tester.f90` starts real lanes of
    `simple_exec`; its unread component `l_real` is deleted (the build proved it unused).
    `simple_commanders_test_highlevel_msworkflows.f90` (`labels_lane_reset`): runs `simple_exec`, a fresh part by
    its part entry and a lane by the part's description, read from a script of either form.
  - *The persistent worker.* `production/simple_persistent_worker.f90` became the module
    `src/utils/persistent_worker/simple_persistent_worker_entry.f90` (`run_persistent_worker`: the program's body;
    its declarations module-private, its procedures module procedures; core imports with an only-list; protocol,
    messages and server untouched); the old program calls it. `simple_exec` runs `prg=persistent_worker` before any
    parsing; the worker job scripts name `simple_exec prg=persistent_worker` (`simple_qsys_env.f90`);
    `simple_qsys_ctrl_tester.f90` starts its real worker that way.
  - *NICE.* `nice/nice_lite/data_structures/simple.py` launches `simple_exec prg=master` and
    `simple_exec prg=print_ui_json`; `SIMPLEBatch.is_batch_program` (the executable, not the stream category) filters
    the Batch cards (`views/job_builder_views.py`, `views/batch_views.py`), since the stream programs are
    `simple_exec` programs now; a test in `test/test_index_jobbuilder_workspace_branches.py`.
- **File table.** Row added for `docs/reference/programs/` and `mkdocs.yml` with phases 3 and 4: registering the stream
  programs for `simple_exec` changes the generated command reference, which the fast gate compares with the
  registry (`command_reference.py --check`), so it is regenerated in this phase.
- **Decisions under delegation.**
  - P3-1. The role's carrier is one process-wide value, set once by the front door: the stream master's forked
    stages and every in-process commander inherited the executable's name, so the role must reach them the same way.
  - P3-2. A stream program is a `simple_exec` program of the stream category: the plan's batch menus filtered by
    category, here and in NICE, whose Batch cards filtered by the `"executable"` field that now names `simple_exec`.
  - P3-3. The target `simple_stream` goes in this phase: its programs are registered for `simple_exec`, so a kept
    `simple_stream` would refuse every one (`parse` compares the registration). `simple_private_exec` and
    `simple_persistent_worker` stay as one-call entries over the moved code until Phase 4 retires them.
  - P3-4. The 20 part entries are an explicit table, no generic private switch; the script writer appends the
    suffix to every part script's program, and a part command outside the table fails at once ("not recognized").
    Their callers are the 18 files of Phase 0's inventory (through `gen_scripts_and_schedule_jobs`) and, after P3-5,
    the stream's preprocessing and initial-analysis stages.
  - P3-5. The stream's `preprocess` job sets and the initial analysis's `extract` jobs run through the part entries
    `preprocess_part` and `extract_part`: the worker's command in the internal role, as the base ran them through
    `simple_private_exec`; their command lines are parts (`part=`, `nparts=`). Section 3 asks to verify the public
    programs with these sets and allows one job-history entry per affected project. Verified on the final build
    (`stream_preproc`, `stream_chains`): the public programs accept the sets' arguments, but each set's project then
    differs by more than its history record: the history append reads the project back and writes it again, and
    `projname=00003` comes back as `projname=3.0000000000000000` (`RUN/scratch/keep/tools/proj_history_only.py`,
    `RUN/scratch/logs/id/history_only_stream_chains_movies_p3dg.txt`). The internal route leaves the projects as the
    base's.
  - P3-6. `pick_extract_set` checks its keys against its private table entry (`dir_target` required), as the base
    checked them against the stream stage's registration, which has that one required key and no group.
  - P3-7. `labels_lane_reset` still reads a frozen pass's part scripts, in either form, and runs a fresh part by
    its part entry and a lane by the part's description; section 6's replacement of that dependency by the part
    descriptions themselves is left open: they exist only inside the master, and a pass frozen from a cluster run
    keeps them only in its scripts.
  - P3-8. The smoke cycle of step 2 (`RUN/scratch/keep/stream/p3s2_a`): leg 1 as on the base; in leg 2 preprocessing
    re-imported 15 accepted micrographs of 16 and waited for the 16th, so the initial analysis never started.
    Movie 008's ice fraction was 1.229 against the threshold 1.0 (0.946 and 0.877 in the base's runs, which differ
    as much elsewhere: movie 014 0.69 and 0.90); motion and CTF do not repeat at these thread counts, and
    `nmics=16` on 16 movies needs every one accepted. That build launched the job sets exactly as the base. Leg 2 was
    ended by SIGTERM to its master's recorded PID (exit 0, no process left).
- **Builds and gates.** Release after each step and after P3-5 (`p3s7_build_release.log`): 0 compiler warnings,
  fast gate 15/15 (31 to 41 s); the first gate after step 2 stopped on the generated reference, as expected, until it
  was regenerated. Debug of the final sources: 0 warnings, fast gate 15/15 in 203 s (`p3s7_build_debug.log`).
  `scripts/check_tree.sh` passed and `scripts/simple_check.py all` exit 0, with 2103 ledger findings, 3 fewer than at
  the phase's start (`p3_check_tree.log`, `p3_simple_check_all.log`); `scripts/tests/test_default_audit.py` 3 tests.
- **Menus, JSON, help and generated defaults** against Phase 0 (`RUN/scratch/keep/tools/capture_cli3.sh`,
  `cli_compare3.py`; masked: backtrace frames, the memory figures and commit line of `info_machine`, an error
  message's source line, the capture folder; `p3_cli_compare_final.log`): `prg=list` is the base's `simple_exec` menu
  followed by its `simple_stream` menu without the legend; the usage without arguments, `test=list`, the help of all
  167 programs and their exit statuses are the base's; `print_ui_json` differs only in the 8 stream programs'
  `"executable"`. Of the 53 names of `simple_private_exec`, 50 give the base's text through `simple_exec`;
  `print_ui_json` differs as above; `tseries_motion_correct` and `tseries_track_particles` are `single_exec`
  programs, which `simple_exec` refuses, and their worker meaning is the part entry. Every one of the 20
  `<program>_part` entries prints the usage and exit status the base's private name did
  (`p3s34_part_entries_usage.log`). The emitted stream UI contract differs from the base's in the 8 executable lines,
  the emitted launcher contract is the base's, and the reviewed UI contract still differs from what is emitted by the
  base's 122 lines (`RUN/scratch/keep/tools/emit_contracts.py`). The generated display defaults equal the base's
  (498 baselines, 512 overrides, 0 differences; the stream programs' now under `simple_exec`;
  `RUN/scratch/keep/tools/defaults_map.py`).
- **Part commands** (`RUN/scratch/keep/tools/parts_capture5.sh`, Phase 0's capture with the private masters through
  `simple_exec`; `parts_compare3.sh`; `scriptdiff2.py`, which adds a class for a line whose executable and program
  differ and nothing else). On the final build (tag `p3fn`) and before on the build of steps 3 and 4 (`p3rn`): 20
  clients on each of `slurm`, `lsf`, `pbs` and `sge`, every run exit 0 with no process left, every client's products
  equal to Phase 0's under its rules (0 differing files), and all 232 part scripts differ only in the executable and
  the program (`.../bin/simple_exec prg=refine3D_part ...`; `RUN/scratch/logs/parts/p3fn_<backend>.compare`).
- **Persistent workers** (`workers_capture.sh`, tag `p3rn`): on `slurm_worker`, `lsf_worker`, `pbs_worker` and
  `sge_worker` each run started two workers (`<SIMPLE_PATH>/bin/simple_exec prg=persistent_worker nthr=1 port=...
  server=... worker_id=...`), which registered with the master's server and ran the two part scripts it handed them;
  exit 0, no process left. The 16 scripts differ from Phase 0's in the executable and program only
  (`p3rn_workers.scriptdiff`). The worker entry without a port prints and exits as the base's binary.
- **Tests.** `forked_process` in the foreground: 5 groups, 346 assertions, the resident-lane cases on real
  `simple_exec` lanes, none skipped (`p3_forked_process.log`); `unit_parallel`: 11 groups, 1299 (the real worker
  started as `simple_exec prg=persistent_worker`; `p3_unit_parallel.log`); `unit_ui`, `unit_ipc` and `unit_stream`
  pass in the gates; `unit_core suite=parameters` 129 with the role test (`p3s1_unit_core_parameters.log`).
  `stream_preproc` (8 threads): PASS, 81 s, before and after P3-5; its job set now runs `.../bin/simple_exec
  prg=preprocess_part`, and the set's project holds no job-history record, as on the base
  (`id/stream_preproc_p3rn_b.log`).
  `labels_lane_reset` on Phase 0's frozen pass: exit 0, every check passes, lane memory growth 0.4 MiB against the 4.0
  MiB allowance (`id/lane_reset_p3rn_a.log`).
- **Identity cases** on the final build at one compute thread (tag `p3rn_a`), against the base's first runs under
  Phase 0's rules: 1jxy 738 / 110 / 252 / 0 (PASS shared and with two parts, FSC=0.143 at 4.16 A, 1489 s);
  distributed `refine3D` 28 / 8 / 15 / 0 (114 s; the two lanes are `REPO/build/bin/simple_exec --resident 1|2
  <master pid>`, the same PIDs from 0.5 to 113.3 s); `nrestarts` 324 / 5 / 12 / 0 (110 s). `stream_chains` PASS 28/28
  in every run, judged on the set of what repeated in the base's three runs (`RUN/scratch/keep/tools/chains_judge.py`,
  `RUN/scratch/logs/id/judge_stream_chains_*`):
  - sieve chain, final build (`p3rn_b`): of 1123 files 1109 equal, the 14 others those of Phase 1 (job scripts, a
    raw part accumulator); all 101 final maps equal.
  - movies chain: its micrograph order is that in which preprocessing's job sets finish, and two sets that start
    together finish in a race. In `p3rn_b` sets 3 and 4 finished the other way round (record 11 is `movie_016`, the
    base's `movie_011`) and 233 of the 240 final maps follow that order (in `p3rn_a`, on the build before P3-5,
    sets 7 and 8). Every per-movie product of preprocessing is equal. The base's own run today (`p3db_s`, base
    build) starts its sets in pairs too and lost the same race at sets 3 and 4: against the base's first run, 233
    of its 240 maps differ, with the same record 11. The base's Phase 0 runs started their sets 5 s apart, as the
    machine then let them. Two diagnosis runs of the candidate whose sets finished in the base's order
    (`p3dg_t` on the final build, `p3dg_s` before P3-5; Phase 1's `p1rn_a` too) give all 240 final maps of the
    base, their other misses being the base's timing classes (job scripts, snapshot timing). The work does not
    change this case; its movies chain does not repeat on today's machine for either build.
  - The set's 29 job scripts: 28 differ in the record line and the executable only; one also in `nsample`, a
    particle count downstream of the order (`scriptdiff_stream_chains_p3.txt`).
- **Lookups** (`RUN/scratch/keep/tools/decoys_demo3.sh`, tag `p3`): lanes with `SIMPLE_PATH` at a decoy installation 0
  hits; `solve2D nrestarts=2` with decoys first in `PATH` 0; `stream_chains` with decoys first in `PATH` 0 (PASS,
  157 processes, final build); a `slurm_worker` run 0 (its worker job scripts name `<SIMPLE_PATH>/bin/simple_exec
  prg=persistent_worker`). Every run exit 0, no process left.
- **Stream runs** (`RUN/scratch/keep/tools/stream_cycle3.sh`, Phase 0's cycle with the master started as `simple_exec
  prg=master`; settings of decision 18). On the final build, cycles `p3cy_c` and `p3cy_d`: leg 1 met its condition
  after 195 s both (the base's 206 and 195), leg 2 after 300 and 280 s (562 and 230); the master exited 0 on every
  SIGTERM within 16 to 21 s; no process was left; largest thread counts 17 and 76/77 (the base's 17 and 78). All 86
  lines of what the base's two cycles repeated hold in both (`RUN/scratch/keep/stream/repeat_set.txt`;
  `p3cy_{c,d}.summary.txt` and the 11 restart lines counted in the stage logs: 16 of 16 micrographs re-imported, the
  initial analysis cleared, seven stages "RESTARTING EXISTING JOB", optics map 1 restored for 15). Before P3-5,
  cycles `p3cy_a` and `p3cy_b` matched leg 1 and the restart, but preprocessing re-imported 15 accepted micrographs
  of 16 and leg 2's initial analysis waited for the 16th: one ice fraction above the rejection threshold 1.0 (movie
  008 at 1.226, movie 007 at 1.263; leg 2 ended by SIGTERM to its master's PID, nothing left). Four leg-1 runs side by
  side (`p3dg_*.cycle.log`): the base rejected movie 008 in one (1.045), the candidate movie 009 in one (1.118);
  movies 007 to 009 lie near the threshold in both builds, so 16 movies with `nmics=16` leave no margin (P3-8).
- **For the maintainer, found here.** The public programs' job-history append rewrites a project's non-data
  segments and turns a numeric-looking `projname` (`00003`) into a number (P3-5). `stream_chains`' movies chain and
  the stream cycle depend on timing that this machine no longer reproduces for the base itself (above). NICE: the
  `stream_master.script` of an existing stream job names `simple_stream`, and a restart resubmits it unchanged; NICE's
  tests need Django, which is not installed here, and were not run (the four changed files compile).
- **Platform** (R5): no C code changed. The lanes take the `simple_exec` beside `self_exe_path` (blank on platforms
  that cannot name the running program, where the configured installation is used); nothing else here differs by
  platform. To run on the Mac: the fast gate, `forked_process` (real `simple_exec` lanes), `unit_parallel` (the
  worker started as `simple_exec prg=persistent_worker`).
- **Exit.** Menus, JSON, help and generated defaults compared with Phase 0: equal but for the relabelled stream
  programs and the stream menu that `prg=list` adds. Worker registration: the workers of all four worker backends
  registered and ran their parts. `unit_ui`, `unit_ipc`, `unit_stream`, `stream_preproc` and `stream_chains` pass. The
  identity cases: 1jxy, distributed `refine3D` and `nrestarts` equal; `stream_chains` equal in its sieve chain, and in
  its movies chain whenever the job sets finish in the base's order, which the base itself no longer keeps (above).
  The part commands byte for byte on all four backends. The stream runs: both cycles hold everything the base's two
  repeated. Zero decoy hits. Release and Debug built and passed the fast gate; `check_tree.sh` and
  `simple_check.py all` pass.

### Phase 4, retirement (2026-12-24, dell)

RUN and REPO as in Phase 0; the trees `REPO/build` (Release) and `REPO/build_debug` (Debug) as in Phase 1. The
report is [simple_exec_unification_report.md](simple_exec_unification_report.md).

- **Changes** (140 files besides this note, the report and the index; every file in a row of the table that lists
  Phase 4).
  - *Targets.* `production/simple_private_exec.f90` and `production/simple_persistent_worker.f90` removed (`rm`)
    with their targets; `production/CMakeLists.txt` builds `simple_exec`, `single_exec` and, with GTK,
    `simple_viewer`. `src/CMakeLists.txt`: the stale glob line of `production/simple_stream.f90` is gone, and the test
    filter names the test routers (`simple_test_exec_[^/]*`). CMake leaves a retired target's binary behind: the
    two were removed by hand from `bin/` and `production/` of both trees.
  - *The test programs' label* is `simple_exec test=` (57 registrations in `src/main/ui/simple_test/`, its
    `simple_test.inf`, `simple_ui_visibility_tester.f90`; P4-1).
  - *Comments and messages* naming a retired executable in 25 sources of `src/` (the test commanders, the stream
    stages, the private table and API, `simple_cmdline`, `simple_parameters`, `simple_exec_helpers`, `simple_rnd`,
    `simple_test_utils`, the student commanders, the `qsys` control tester's arbitrary executables).
  - *Scripts.* `scripts/resource_planner/` (calibration, campaign, adapters, the molecular workflow, the example
    campaign, three test files: 70 tests pass; P4-3), `scripts/memory/benchmark_motion_correct.py` (P4-3),
    `scripts/simple_build.sh` (the tests-off cleanup removes CTest's earlier list only) and its test (22 pass),
    `default_audit.py`, `capture_cli_review.py`, `placeholder_audit.py`, `probe_entity_users.py` (its filter of the
    test routers), `test_review_dossier.py`, `memory/report_solve3d.py`; each compiles, their tests pass.
  - *`scripts/checks/cli_chain.py`* refuses a retired launch name as a word in `src/`, `production/`, `scripts/` and
    `nice/` (`RETIRED_LAUNCH_NAMES`, `retired_launch_names`; P4-2).
  - *NICE.* `batchjob.py` tags its synthetic job rows `pckg="stream"` (P4-4), and four tests follow; they compile
    (Django is not installed here).
  - *Pages and record.* 15 pages under `docs/`; 19 policies, 2 guides and the glossary; the Fortran indexes
    regenerated (`gen_fortran_indexes.pl --root src`; the code map and the test inventory are regenerated by the
    build and are not tracked).
  - *Skills and `AGENTS.md`* under R7: 39 skill files and `AGENTS.md` (three lines, outside the house marks), names
    and command lines only; listed in the report.
- **Decisions under delegation.**
  - P4-1. The test programs' label is `simple_exec test=`, not `simple_exec`: `mini_stream`, `simulate_particles`
    and `center_ptcls` are also public programs, whose display-default overrides `get_ui_default` would apply to the
    tests under the label `simple_exec`. Nothing prints the label; `unit_ui` asserts it.
  - P4-2. The check writes the retired names in two pieces, so it does not find itself, and skips the ledger
    (decision 19).
  - P4-3. Calibration and the motion benchmark lose `--private-exec` (no alias): their worker commands run
    `simple_exec prg=<program>_part`, and a campaign has no `private` executable.
  - P4-4. NICE reads `pckg` only to compare it with `simple` or `single`, so the rows of existing workspaces tagged
    `simple_stream` behave as the new ones.
  - P4-5. Under R7, three skill places name where a file is now: `simple-main-exec` called the private dispatch and
    the stream dispatch "not here", and both are in `src/main/exec/`; `simple-main-apis` and `cli_change_chain.md`
    named their old paths under `production/`.
- **Builds and gates.** Release `REPO/build`: 29 sources, 0 compiler warnings, installed, fast gate 15/15 (with
  `check_tree.sh` and `command_reference.py --check`; `p4_build_release.log`). Debug `REPO/build_debug`: 29 sources,
  0 warnings, fast gate 15/15 in 200 s (`p4_build_debug.log`). Installed in both `bin/`: `simple_exec`,
  `simple_viewer`, `single_exec`. The declaration formatter ran on the 53 Fortran files the run touched (no change).
  `scripts/check_tree.sh` passed and `scripts/simple_check.py all` exit 0, with 2095 ledger findings (2103
  after Phase 3).
- **Retired names.** `rg -w` for each of the four names over the tree finds them only in the notes under
  `AI_notes/notes/` (this plan among them), `scripts/house_ledger.txt` (decision 19), `.claude/settings.json` (an
  allow-list the run may not edit), `.claude/worktrees/` (another checkout), `.deps/mlx/src` (mlx-fortran's own
  records, ignored by git), and the generated `AI_notes/specification/test_inventory.md` (ignored by git), in rows its
  generator copies from the closed test review record.
- **The planted name.** `# PLANTED: simple_stream prg=master` as line 7 of `scripts/simple_build.sh`:
  `scripts/run_fast_gate.sh build` exit 1, `cli_chain: scripts/simple_build.sh:7: simple_stream is a retired launch
  name (simple_exec prg=<stream program>)` (`p4_plant_gate.log`). Removed: the file's md5 is the one before, and
  `check_tree.sh` passes.
- **Tests off, and the cycle** (a fresh Release tree of the final sources, `RUN/scratch/p4/build_rc`, deleted after;
  `p4_build_rc_fresh.log`, `p4_rebuild_count.log`): the full build compiled 1064 sources and passed the gate. Tests
  out: 0 library sources and the entry `simple_exec.f90`, 3 links; `bin/` holds `simple_exec`, `simple_viewer` and
  `single_exec`; `test=unit_parallel`, `test=mini_stream` and `test=list` each exit 1 within 40 ms with
  `test=<name> needs a build with the tests; configure with BUILD_TESTS=ON` and leave no file. Tests in: 283 library
  sources and the entry, 3 links. Out again as before; in again with the gate, exit 0.
- **Scripts of every backend** on the final Release build (tag `p4fn`; `RUN/scratch/logs/parts/`):
  - part commands: 20 clients on each of `slurm`, `lsf`, `pbs`, `sge`, every run exit 0 with no process left; every
    client's products equal Phase 0's with the counts of Phase 3; 232 part scripts, every one differing in the
    executable and the program only (`p4fn_<backend>.compare`);
  - persistent workers: on the four worker backends two workers each registered and ran their two parts; the 16
    scripts differ in executable and program only (`p4fn_workers_scriptyes.scriptdiff`);
  - `script=yes` on `local`, `slurm`, `lsf`, `pbs`, `sge` for `refine3D` and `preprocess`: the 10 master scripts equal
    the base's once the run folder and the installation are normalised (both run `simple_exec prg=<program>`);
  - local stream job scripts: a `stream_chains` run (`p4fn_a`: PASS 28/28, 1206 s, no process left). Of the 29 job
    scripts of the identity sets, every one differs from the base's first run in the record line, 18 also in the
    executable and 2 (the initial analysis's extraction) in the executable and the program, and nowhere else
    (`RUN/scratch/logs/id/scriptdiff_stream_chains_p4.txt`). Of the four outside the sets, the two preprocessing job
    sets differ in the record, the executable and the program (`preprocess_part`); the two reference-picking sets in
    the record, the executable and the program (`pick_extract_set`), and in the set each picks and its index
    (`projfile`, `part`), which the base's own three runs vary as well (sets 00004, 00006 and 00002 for the second
    script): the timing for which Phase 0 left them outside the sets. Judged as the identity case: all 101 final maps
    of the sieve chain and all 240 of the movies chain equal the base's (its sets finished in the base's order this
    time); the other misses are the job scripts and the snapshot's timing, among them the pool's project, which the
    pool writes at the test's last second: the 2 s snapshot caught that write here and missed it in all three base
    runs (their copy is a 1196-byte version from 20 minutes before the end), while the log's final class ranks,
    populations and docking correlations are the base's (`judge_stream_chains_{sieve,movies}_p4.txt`).
- **Tests.** `test=unit_parallel` 11 groups, 1299 assertions; `test=forked_process` in the foreground 5 groups, 346
  assertions (`p4_unit_parallel.log`, `p4_forked_process.log`).
- **Platform** (R5): no C code changed, and nothing in this phase differs by platform.
- **Exit.** `rg -w` finds the four names only where listed above; the installed binaries are the three that stay; the
  tests-off build refuses `test=`; the scripts of every backend differ only in the three allowed places; the planted
  name failed `cli_chain` and is removed; Release and Debug built and passed the fast gate; `check_tree.sh` and
  `simple_check.py all` pass; the report is written.
