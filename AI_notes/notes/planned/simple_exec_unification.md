# One SIMPLE executable

**Design review only · 2026-12-23 · master `5f41394e2`**

No implementation authorised. This plan can run with either cluster scheduling model. **Planned order (review,
2026-12-23): this plan first, then the [cluster placement plan](cluster_job_placement.md).** It needs no open
decision and no scheduler, and its first phase fixes the lane lookup behind the 1JXY failure.

## What changes

Use `simple_exec` for programs, the stream, tests, worker processes and resident lanes.
Keep the same placement, resource requests and completion rules. Change the commands in scripts and the path by
which a master starts its own lanes and restarts. The [cluster placement plan](cluster_job_placement.md) owns
changes to placement, requests and completion.

| Caller | Proposed invocation |
| --- | --- |
| Scientist or NICE | `simple_exec prg=refine3D …` |
| Stream launcher | `simple_exec prg=master …` |
| Test runner | `simple_exec test=unit_parallel` in a test build |
| Scheduler launching a persistent worker | `simple_exec prg=persistent_worker …` |
| Parent starting a lane | Its own executable with `--resident` and inherited pipes |

In the reported 1JXY failure a new master found an older lane through `SIMPLE_PATH`. A lane built before
`eef3c5a92` could finish motion correction and exit on REST. CTF estimation then found a broken pipe.
Neither the build nor the predicted exit code 3 was recorded. The fix belongs here because
[the lane launcher](../../../src/utils/qsys/simple_qsys_env.f90) currently uses the executable selected for
queue scripts. A local child must come from the running build even when the queue names another installation.

## Decisions

Original decisions 1 and 6 were settled on 2026-12-23. Decision 7 records the path rule.

| Decision | Contract |
| --- | --- |
| 1 | `simple_exec` replaces `simple_private_exec`, `simple_stream`, `simple_test_exec` and `simple_persistent_worker`. SINGLE keeps `single_exec`. GTK keeps `simple_viewer`. All four retire in this plan, whichever plan runs first; `simple_private_exec` is not kept for part scripts (maintainer, 2026-12-23). |
| 6 | `prg=` selects a public, stream or internal program. Only `--resident` enters the lane loop and dispatches JOB frames. No `--private`. `test=` exists only with `BUILD_TESTS=ON`. |
| 7 | Lanes and restarts use `self_exe_path()`. SINGLE starts the sibling `simple_exec` for lanes. Job scripts use the configured absolute `<simple_path>/bin/simple_exec`. |

**Default taken without a question.** The temporary internal entries for part scripts are named
`<program>_part`; Phase 0 confirms that no such name exists.

### If cluster part scripts still exist

[The script writer](../../../src/utils/qsys/simple_qsys_ctrl.f90) currently invokes the private executable.
Changing the executable alone can select the wrong commander. Names such as `refine3D` have different meanings
in the [private router](../../../production/simple_private_exec_driver.f90) and the public one.

**Compatibility rule while this plan runs first** — `simple_private_exec` is retired with the other three
targets, so every command a cluster part script runs gets an internal `prg=` entry, not only the names that
select a different commander. A part run as a public program would differ in two ways:

- `simple_exec` appends a job-history entry to the `projfile` after the program
  ([`update_job_descriptions_in_project`](../../../src/main/strategies/parallelization/simple_exec_helpers.f90),
  lines 89–106). For a part that file is the master's project, written by every part at once.
- A public run makes a run directory when `mkdir=yes`
  ([parameter setup](../../../src/main/params/simple_parameters_phases.f90), lines 125–126); the private role
  ignores the key.

Each entry is named `<program>_part`, calls the existing worker commander with its original parameters, keeps
its files, seed and exit status, and writes no history and makes no run directory. Lanes keep dispatching JOB
frames through the lane dispatcher under the original names. Do not infer the role from `part=` or add a generic
private switch. Phase 0 lists the entries: one for each command the part scripts of
`gen_scripts_and_schedule_jobs` run (about twenty; `schedule_dealt_jobs` runs on lanes only). The report lists
them for removal with their callers in the placement plan's last phase.

Without a scheduler these scripts are proven locally. Phase 0 captures the part scripts that `slurm`, `lsf`,
`pbs` and `sge` write for a fixed fixture (`script=yes` writes them offline) and runs each command with the base's
`simple_private_exec`. Phase 3 runs the migrated commands on the same fixture and compares products byte for
byte.

If the placement plan ran first, omit these entries entirely. In either order this plan retires all four
old targets. It leaves queue names, scheduler requests, worker lifetime and placement unchanged, and changes
cancellation only by the local-job record fix in Phase 1.

### Preserve program behaviour when the executable name disappears

Move role selection ahead of parsing, directory creation, seeding and project history. Audit the private
router against public and SINGLE commanders. The same name can run different code on a lane.

- Keep all eight stream programs, `dir_exec` and NICE launch behaviour. Filter batch menus by category.
- Internal jobs include `refine2D_distr`, `calc_pspec`, `make_pickrefs`, `assign_cavgs_states`,
  `persistent_worker` and `pick_extract_set`. The last name leaves `pick_extract` to the stage.
  Hide them from lists, help, UI JSON and NICE. Preserve their parsing, working directories and lack of history.
- Dispatch `prg=persistent_worker` before the general parser. Its arguments (`server`, `port`, `worker_id`) are
  not registered command-line keys, so the parser would refuse them; the worker reads them itself, as
  [`simple_persistent_worker`](../../../production/simple_persistent_worker.f90) does today (line 111).
- Verify public `preprocess` and `extract` accept the set arguments. The only proposed project difference is
  one history entry in each affected project. Stop if this changes ownership or any other content.

## Execution and acceptance

After [local backend Phase 6](local_backend_resident.md), record the actual starting commit, machine and
build. Recheck the inventory if placement has changed. No worker-sizing decision or cluster redesign is
required. Keep the queue model found at the start throughout this run.

Phase 1 fixes two present-day defects before anything moves, so that the failure behind this plan is closed
first. Lanes are started with the executable chosen for queue scripts, from `SIMPLE_PATH`
(`start_resident_pool` in [qsys_env](../../../src/utils/qsys/simple_qsys_env.f90)). And a job script records
whichever scheduler id it inherits ([`write_job_record`](../../../src/utils/qsys/simple_qsys_ctrl.f90),
lines 463–470): a local job started inside an allocation records the allocation, and cancelling the job sends
`scancel` to the allocation that holds its own master.

| Phase | Owners and change | Evidence required to finish |
| --- | --- | --- |
| 0 | Inventory `production/`, exec routers, UI, CMake, scripts, tests and NICE. Map every private command to its callers and role, and list the `<program>_part` entries part scripts need. | Capture installed targets, CLI lists, UI JSON, scheduler scripts, the fixture's part scripts with their `simple_private_exec` products, and the baseline runs below, including both meanings of shared names. |
| 1 | qsys, SINGLE and `simple_exec_helpers`: lanes start the `simple_private_exec` in the running executable's folder (the running executable itself from Phase 3; SINGLE's sibling `simple_exec`), and `restarted_exec` its resolved path. A job the local backend starts records its own process group and host, whatever scheduler variables it inherits. | Pass `unit_parallel`, real child tests and the decoy checks. Verify the same lane PIDs across REST. Report a lost lane’s exit code or signal when available. With `SLURM_JOB_ID` set and a decoy `scancel` first in `PATH`, cancelling a local job signals its process group and never calls `scancel`. |
| 2 | Move `test=` before public parsing in `simple_exec`. Update the registry, CTest, build tools and CI. | Build tests ON → OFF → ON. Preserve seeds, child status, 47 CTest entries, 15 fast suites and `forked_process`. OFF rejects tests before UI setup. |
| 3 | Move stream, worker and internal programs, the `<program>_part` entries, and `--resident` with the lane dispatcher. Update parameters, UI, script writers and NICE. | Check menus, JSON, help, generated defaults, NICE launches, worker registration, `unit_ui`, `unit_ipc`, `unit_stream`, `stream_preproc` and `stream_chains`. The migrated part commands reproduce the fixture's Phase 0 products byte for byte. |
| 4 | Retire the four targets. Migrate calibration, the motion benchmark, scripts, CI, policies and docs. | Verify installed binaries, test-disabled build, real stream and unchanged queue behaviour. Prove `cli_chain.py` rejects a planted retired launch name. |

- Build Release and Debug and run static and fast gates. Run fixed-seed, one-thread
  `test=simulated_workflow suite=1jxy`, distributed refine3D, `nrestarts=2` and stream chains twice on the
  base. Freeze repeatable scientific products and compare byte for byte, excluding paths, PIDs, times
  and provenance. Stop on unexplained variation or an ambiguous commander.
- Outside the dispatcher that resets the environment, demonstrate the old lookups using decoys under
  `SIMPLE_PATH` for lanes and first in `PATH` for jobs and restarts. Require zero hits after migration.
  Keep the configured absolute installation path for scripts.
- In `run_labels_lane_reset`, use identical seeded commands on fresh and reused lanes. If it still parses
  part scripts, replace that dependency with the actual part descriptions. If already migrated, change
  only the executable lookup. A skipped real lane test fails this check.
- Run the real master twice at default concurrency. Exercise start, stop and restart with `dir_exec`.
  Compare projects, markers, retries and job history. Diff scripts on every backend, allowing only
  executable paths, program selection (including the `<program>_part` names) and the local record line to
  change. Exercise generated commands, including existing part scripts, and record any unavailable scheduler as
  unverified. Stop on changed placement or science.

## Progress

2026-12-23 — Split from the combined design. Source review only. No builds or baseline runs for this plan.
Review the same day: planned to run first; `simple_private_exec` is retired here too (maintainer), so part
scripts get `<program>_part` entries proven on a local fixture; `prg=persistent_worker` is dispatched before
parsing; the lane path and the local job record are fixed in Phase 1.
Record results and deviations here and finish with `simple_exec_unification_report.md` using the
[plan guide](../../guides/how2write_agent_plans.md).
