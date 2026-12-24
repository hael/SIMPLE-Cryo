# One SIMPLE executable

Status, 2026-12-24: planned as one unattended run on the dell (Linux, 24 cores, no scheduler); not launched.
Base: the run's own HEAD, recorded in Progress; written against `5f41394e2` and re-read at `39d7a6cae`.
Supersedes: none. Depends on: resident lanes as the [local backend](local_backend_resident.md) (validated: Linux
yes; macOS no, its Phase 6 is open and decision 15 does not wait for it). **Planned order: this plan first, then
the [cluster placement plan](cluster_job_placement.md)**, which owns placement, requests and completion.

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
  [placement plan](cluster_job_placement.md).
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
