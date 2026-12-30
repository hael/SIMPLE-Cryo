# One SIMPLE executable: report of the run

Run `one_exec`, 2026-12-24, unattended on the dell (Linux, Intel Core Ultra 9 285, 24 cores, no scheduler, no GPU
used), base `949232b38`, Phases 0 to 4 of [the plan](simple_exec_unification.md); every change is uncommitted in the
working tree. RUN is `/home/elmlundho/agent_runs/one_exec`: its `review/phase_<n>.diff` holds each phase's diff, its
`state/journal_phase_<n>.md` the journal and `scratch/` the logs and frozen products the plan's Progress cites.

Every identity case held at one compute thread under Phase 0's rules, on the final build of Phase 3, whose code Phase
4 changed only in comments, names and labels: `simulated_workflow suite=1jxy`, the distributed `refine3D` and
`nrestarts=2` equal the base's first runs, and `stream_chains` equals the base on its sieve chain; its movies chain
equals the base whenever preprocessing's job sets finish in the base's order, a race the base build itself now loses
on this machine; on Phase 4's final build both chains gave every final map of the base. Every part command held: 20
clients on `slurm`, `lsf`, `pbs` and `sge` give Phase 0's products, and their scripts differ from the base's in the
executable and the program only, again on Phase 4's final build. The lookups are gone: a master starts its lanes from
the `simple_exec` beside itself, a restart runs the resolved path of the running program, a job script names the
configured `<SIMPLE_PATH>/bin/simple_exec`, and decoys under `SIMPLE_PATH` and first in `PATH` were hit 0 times (2, 2,
14 and 2 times on the base). Taking the tests out recompiles the one entry source `production/simple_exec.f90`;
putting them back compiles the 283 test sources and that entry, the base's count. Not validated: a real scheduler
(part scripts went through stand-in submit commands; the two runs of decision 16 are below), macOS (decision 15), and
NICE against a NICE build (Django is not installed on the dell: NICE's changed files compile, its tests did not run).

## What changed, phase by phase

| Phase | Files | Diff | What |
| --- | --- | --- | --- |
| 0, baseline and inventory | 1 (the plan) | `RUN/review/phase_0.diff` | Base builds and gates, the inventory, the frozen part products and scripts, two (three) base runs of each identity case, the stream cycles, the decoy demonstrations, the rebuild count. |
| 1, the lookup and the local record | 5 and the plan | `phase_1.diff` | Lanes start the executable beside the running one (`lane_executable`), `restarted_exec` its resolved path, bare job executables resolve to `<SIMPLE_PATH>/bin/<name>`; a local job records `local <pgid>` and its cancel never reaches `scancel`. |
| 2, tests through `simple_exec` | 11 and the plan | `phase_2.diff` | `test=` enters the test front door of `production/simple_exec.f90` under `SIMPLE_TESTS`, a definition on that target alone; without it `test=` is refused before any UI is made. `simple_test_exec` retired; CTest and `test_registry` follow. |
| 3, stream, worker and internal programs | 55 and the plan | `phase_3.diff` | The process role (`simple_exec_role`); the stream programs registered for `simple_exec` (`simple_exec_stream`); the internal programs and the 20 `<program>_part` entries (`simple_private_exec_driver`, moved to `src/main/exec/`); `--resident`; `prg=persistent_worker` (`simple_persistent_worker_entry`); NICE's launch strings. `simple_stream` retired. |
| 4, retirement | 140 and the plan, this report, the index | `phase_4.diff` | `simple_private_exec` and `simple_persistent_worker` retired with their sources; calibration, the motion benchmark, the build scripts, the audits and NICE's tag; the test programs' label; comments of 25 sources; the pages for people, policies, guides, specification and skills; the Fortran indexes regenerated; `cli_chain` refuses a retired launch name. |

Against the base, `git diff --stat` counts 184 tracked files, 3081 insertions and 2604 deletions; the four new
sources and this report are untracked (appendix).

## Decisions taken under delegation

Each is recorded in the plan's Progress under its phase.

- P0-1 `-DUSE_MLX=OFF` (a CPU run, R1). P0-2 `-DCMAKE_EXE_LINKER_FLAGS=-static-libgcc`: without it the base does not
  link with gcc-toolset-15 on EL8. P0-3 the rebuild count on a fresh tree. P0-4 the stream runs through NICE's entry,
  since `dir_exec` on the master is a base defect. P0-5 decision 18's settings (stage jobs at most 16 threads,
  `OMP_THREAD_LIMIT=16`). P0-6 the fixtures; `scale_project`, `predict_classes` and `predict_poses` through
  `simple_private_exec`, their one front door at the base. P0-7 identity rules, and `stream_chains` and the cycles
  judged on what repeats. P0-8 decoys log and forward. P0-9 "one compute thread" read as `nthr=1`,
  `OMP_NUM_THREADS=1`.
- P1-1 `restarted_exec` keeps its `executable` argument as the fallback where the platform cannot name the running
  program. P1-2 bare job executables resolve in `qsys_env`, the one place every asynchronous job passes. P1-3 the
  local record keeps its three-line format. P1-4 the new cancel case sets its variables through a local `setenv`.
- P2-1 the test front door stays in `production/simple_exec.f90` under the definition, not in a stub library source.
  P2-2 the target `simple_test_exec` went in Phase 2 with its source. P2-3 and P2-4 left the test programs' label and
  the name in comments, scripts and documents to Phase 4.
- P3-1 the role is one process-wide value set by the front door, which the stream's forked stages inherit. P3-2 a
  stream program is a `simple_exec` program of the stream category, in `prg=list` and in NICE's Batch cards. P3-3
  `simple_stream` went in Phase 3. P3-4 the 20 part entries are an explicit table. P3-5 the stream's preprocessing
  job sets and the initial analysis's extraction jobs run `preprocess_part` and `extract_part`: through the public
  programs each set's project differed by more than one history record (the append rewrites `projname=00003` as
  `3.0000000000000000`). P3-6 `pick_extract_set` checks its keys against its private entry. P3-7 `labels_lane_reset`
  still reads a frozen pass's part scripts. P3-8 the smoke cycle's ice-fraction margin.
- P4-1 the test programs' UI label is `simple_exec test=`, not `simple_exec`: three test programs share a public
  program's name (`mini_stream`, `simulate_particles`, `center_ptcls`) and would take that program's display-default
  overrides; nothing prints the label.
- P4-2 the retired names in `cli_chain` are written in two pieces, so the check does not find itself; it reads
  `src/`, `production/`, `scripts/` and `nice/` and skips the ledger (decision 19).
- P4-3 calibration and the motion benchmark lose `--private-exec` (no alias); their worker commands run
  `simple_exec prg=<program>_part`; the campaign's `private` executable is gone.
- P4-4 NICE's synthetic job rows are tagged `pckg="stream"`; every reader compares `pckg` with `simple` or `single`,
  so rows of existing workspaces tagged `simple_stream` behave the same.
- P4-5 under R7, two skill lines say where a file is now: `simple-main-exec` said that the private dispatch and the
  stream programs were "not here", and both are in `src/main/exec/` now; `simple-main-apis` and `cli_change_chain.md`
  named `production/simple_private_exec_driver.f90` and `production/simple_stream.f90`.

## Deviations from the plan

- Section 3 asks to verify public `preprocess` and `extract` with the stream's sets, allowing one history entry per
  project; the history append rewrites more than that, so the sets run the part entries instead (P3-5).
- Section 6 asks to replace `labels_lane_reset`'s reading of part scripts with the part descriptions; the
  descriptions exist only inside the master, so the test reads a frozen pass's scripts of either form (P3-7).
- The `stream_chains` movies chain repeats only when two job sets that start together finish in the base's order;
  the base build lost that race on this machine on 2026-12-24 as the candidate did (Phase 3).
- Phase 4's `rg -w` leaves, besides the notes under `AI_notes/notes/`: `scripts/house_ledger.txt` (decision 19);
  `.claude/settings.json` (allow-list entries; the run may not edit `.claude/`); `.claude/worktrees/` (another
  checkout); `.deps/mlx/src` (mlx-fortran's own records, ignored by git); the generated
  `AI_notes/specification/test_inventory.md` (ignored by git), in rows its generator copies from the closed test review
  record. The plan's text still links
  `production/simple_private_exec_driver.f90` and `production/simple_persistent_worker.f90`, which no longer exist.
- Files outside the table: none. Phase 3 added the row of `docs/reference/programs/` and `mkdocs.yml` (R4) before
  regenerating the command reference.
- Under R7: 40 files, `AGENTS.md` and 39 skill files, listed below.

## Evidence against the baseline

- **Gates.** Every phase: Release and Debug built with 0 compiler warnings and passed the fast gate (15 of 15 suites);
  `scripts/check_tree.sh` and `scripts/simple_check.py all` passed. Phase 4: Release 29 sources compiled, installed,
  fast gate 15 of 15; Debug 29 sources, fast gate 15 of 15 in 200 s. Ledger findings 2108 at the base, 2103 after
  Phase 3, 2095 now; no count rose.
- **Identity cases** (files same / same after normalisation / excluded / differing): 1jxy 738 / 110 / 252 / 0, PASS
  shared and with two parts, FSC = 0.143 at 4.16 Å as the base (Phases 1, 2, 3); distributed `refine3D` 28 / 8 / 15 /
  0, served by the same two lanes from 0.5 to 113 s (Phases 1, 3); `nrestarts=2` 324 / 5 / 12 / 0 (Phases 1, 3);
  `stream_chains` PASS 28/28 in every run, the sieve chain's 101 final maps equal, the movies chain's 240 equal in the
  runs whose sets finished in the base's order (Phases 1, 3, and Phase 4's final build). The base's two first runs
  agreed under the same rules (Phase 0), a third too.
- **Part commands** (Phase 3, final build): 4 backends x 20 clients, every run exit 0, every client's products equal
  to Phase 0's, 232 part scripts differing in the executable and the program only. Phase 4, final build (tag `p4fn`):
  20 clients on each of the four backends, every run exit 0, every product equal to Phase 0's with the same counts as
  Phase 3, and 232 part scripts differing in the executable and the program only.
- **Persistent workers**: two workers per worker backend started as `<SIMPLE_PATH>/bin/simple_exec
  prg=persistent_worker`, registered and ran their parts; 16 scripts differ from the base's in executable and program
  only (Phase 3). Phase 4: the same, two workers per backend, the 16 scripts executable and program only.
- **`script=yes`** (Phase 4, `refine3D` and `preprocess` on `local`, `slurm`, `lsf`, `pbs`, `sge`): the 10 master
  scripts equal the base's once the run folder and the installation path are normalised: both run `simple_exec
  prg=<program>`.
- **Local stream job scripts**: 28 of the 29 of a `stream_chains` run differ in the record line and the executable
  only, the 29th also in `nsample`, a particle count that follows the movies' order (Phase 3). Phase 4, final build:
  the 29 differ in the record line, the executable and, for the initial analysis's two extraction jobs, the program,
  and nowhere else; the two preprocessing sets outside the identity set in the same places; the two reference-picking
  sets also in the set each picks and its index, which the base's own runs vary too. That run's sieve chain (101) and
  movies chain (240) gave every final map of the base.
- **Menus, JSON, help, defaults** (Phase 3): `prg=list` is the base's `simple_exec` menu followed by its stream
  menu; the help of 167 programs, their exit statuses, `test=list` and the usage are the base's; `print_ui_json`
  differs in the 8 stream programs' `"executable"` only; 50 of the 53 private names give the base's text through
  `simple_exec` (two are `single_exec` programs, whose worker meaning is the part entry; `print_ui_json` as above);
  each `<program>_part` prints the usage and status of the base's private name; the generated display defaults are
  the base's.
- **Lookups**: decoys 0 hits for lanes, restarts, stream jobs and worker scripts (base 2, 2, 14, 2; Phases 1, 3).
- **Lanes and tests**: `forked_process` 5 groups, 346 assertions, on real `simple_exec` lanes, none skipped;
  `unit_parallel` 11 groups, 1299 assertions (the base's 1292 and Phase 1's cancel case); `labels_lane_reset` every
  check, lane memory growth 0.4 MiB against 4.0 MiB; children inherit the base's seeds with and without
  `seed_offset` (Phases 1 to 3).
- **Stream cycles** (decision 18's settings): both candidate cycles hold all 86 lines that the base's two repeated;
  master exit 0 on every SIGTERM in 16 to 21 s; no process left (Phase 3).
- **Rebuild count**: tests out 0 library sources and the entry; tests in 283 library sources and the entry, 284
  objects as the base's, 34 s against 42 s (Phase 2). Phase 4, a fresh Release tree of the final sources: tests out 0
  library sources and the entry, tests in 283 and the entry (230 testers, 48 test commanders, 5 test routers and API),
  3 links each way, then `--with-tests` with the gate, exit 0.
- **Tests-off build**: the tests-out steps of that tree install `simple_exec`, `simple_viewer` and `single_exec`;
  `test=unit_parallel`, `test=mini_stream` and `test=list` each exit 1 within 40 ms with `test=<name> needs a build
  with the tests; configure with BUILD_TESTS=ON` and leave no file.
- **Retired name planted**: `# PLANTED: simple_stream prg=master` in `scripts/simple_build.sh` failed the fast gate
  (`cli_chain: scripts/simple_build.sh:7: simple_stream is a retired launch name (simple_exec prg=<stream program>)`);
  removed, the file is byte for byte as before and the gate passes.
- **Installed binaries** (`REPO/build/bin`): `simple_exec`, `simple_viewer`, `single_exec`, and the same in
  `REPO/build_debug/bin`.

## Left open for the maintainer

Reported, not gated:

- **A real scheduler** (decision 16). With a project whose queue is the cluster's:

  ```
  simple_exec prg=update_project projfile=<p>.simple qsys_name=slurm qsys_partition=<partition>
  simple_exec prg=refine3D projfile=<p>.simple pgrp=<pgrp> mskdiam=<diameter> maxits=2 nparts=2 nthr=<n>
  simple_exec prg=preprocess projfile=<movies>.simple nparts=2 nthr=<n>
  ```

  Read: each part script ends in `<SIMPLE_PATH>/bin/simple_exec prg=refine3D_part ...` or `prg=preprocess_part ...`;
  each part's log ends without an error and its exit status is 0; `simple_exec prg=print_project_field
  projfile=<p>.simple oritype=jobproc` shows one new entry per program, none from a part; the program's run folder
  holds no run folder of a part.
- **macOS** (decision 15): Release and Debug builds, the fast gate, `simple_exec test=unit_parallel`,
  `simple_exec test=forked_process` (real `simple_exec` lanes, the local job's process group without `setsid`), the
  tests-off build's refusal, and the decoy checks of Phase 1.
- **NICE** against a NICE build: `nice/manage.py test nice_lite` where Django is installed; a stream started from NICE
  (`simple_exec prg=master`) and a Batch menu without the stream programs. A stream job created before this change
  keeps a `stream_master.script` that names `simple_stream`, and a restart resubmits it unchanged.

For the maintainer to do:

- `scripts/house/check.py --lower` for the ledger rows of the deleted entry programs (decision 19).
- `.claude/settings.json` names `simple_test_exec` in its allow-list.
- Skill text beyond names (R7), proposed: `simple-main-exec` could say that it owns the internal-program dispatch
  (`simple_private_exec_driver.f90`) and the stream router (`simple_exec_stream.f90`); `verify` could say that a build
  without the tests refuses `test=` instead of naming what the build leaves out; `simple-architecture`'s list of
  executables could follow the contract table of the plan.

Data-dependent: the `stream_chains` movies chain depends on the order in which two job sets that start together
finish; the stream cycle's `nmics=16` on 16 movies leaves no margin when one movie's ice fraction crosses 1.0 at these
thread counts.

Found on the base: the gcc-toolset-15 link failure without `-static-libgcc`; `dir_exec` on the master; the reviewed
stream UI contract 122 lines behind the descriptors; FFTW's threads not capped by the OpenMP limit and the PCG
master's threads taken from the machine at `nthr=1`; the SGE job record without a scheduler id; a lost lane's exit
code only in the pass's failure text; the job-history append rewriting a numeric `projname`.

Follow-up run, the [placement plan](../planned/cluster_job_placement.md)'s last phase, removes the 20 `<program>_part` entries
(`PART_PROGRAMS` in `src/main/exec/simple_private_exec_driver.f90`, `PART_ENTRY_SUFFIX` in
`src/utils/qsys/simple_qsys_ctrl.f90`). Their callers, through `gen_scripts_and_schedule_jobs`:

| Entry | Caller |
| --- | --- |
| `prune_project_part`, `scale_part` | `src/main/commanders/simple/simple_commanders_project_ptcl.f90` |
| `tseries_track_particles_part` | `src/main/commanders/single/single_commanders_trajectory.f90` |
| `tseries_motion_correct_part` | `src/main/commanders/single/single_commanders_tseries.f90` |
| `cls_expansion_part`, `ctf_estimate_part`, `extract_part`, `flex_pca_part`, `fractionate_model_part`, `gen_pspecs_and_thumbs_part`, `make_cavgs_part`, `motion_correct_part`, `pick_part`, `preprocess_part`, `reextract_part`, `refine2D_part`, `refine3D_part` (two sites) | the strategy of each name in `src/main/strategies/parallelization/` |
| `reconstruct3D_part` | `src/main/strategies/parallelization/simple_rec3D_service.f90` |
| `predict_poses_part`, `predict_classes_part` | `src/main/strategies/parallelization/simple_strategy_student_common.f90` |
| `preprocess_part` (job sets), `extract_part` (extraction jobs) | the stream's `simple_stream_stage_preprocess.f90` and `simple_stream_stage_initial_analysis.f90` |

## Changes users see

- `simple_private_exec`, `simple_stream`, `simple_test_exec` and `simple_persistent_worker` are gone, with no alias
  (decision 12). The stream is `simple_exec prg=master` and its stages `simple_exec prg=<stage>`; a test is
  `simple_exec test=<name>` in a build with the tests, and a build without them refuses `test=` with a message; the
  persistent worker is `simple_exec prg=persistent_worker`; an internal program is `simple_exec prg=<name>`. A script
  that calls an old name fails with "command not found", or runs an older installation's binary found in `PATH`.
  `make install` into an existing prefix leaves the old binaries in its `bin/`: delete them.
- `simple_exec prg=list` lists the stream programs after the batch programs.
- A cluster part script runs `<SIMPLE_PATH>/bin/simple_exec prg=<program>_part`; a local job script records
  `local <pgid>` and its cancel signals that process group.
- NICE launches `simple_exec`; an existing stream job's `stream_master.script` names `simple_stream` (above).
- For developers: `scripts/resource_planner/calibration.py` and `scripts/memory/benchmark_motion_correct.py` take no
  `--private-exec`; `scripts/checks/cli_chain.py` fails on a retired name in `src/`, `production/`, `scripts/` or
  `nice/`.

## Files under R7

`AGENTS.md` (three lines outside the house marks: `production/`'s entry points, the area's unit suite and the only test
entry). Under `.github/skills/`, 39 files: `simple-architecture/SKILL.md`, `simple-cluster-cavgs-quality/SKILL.md`,
`simple-dead-code/SKILL.md`, `simple-main-apis/SKILL.md`, `simple-main-builder/SKILL.md`, `simple-main-cftc/SKILL.md`,
`simple-main-class/SKILL.md`, `simple-main-commanders/SKILL.md`, `simple-main-ctf/SKILL.md`,
`simple-main-exec/SKILL.md`, `simple-main-flex/SKILL.md`, `simple-main-image/SKILL.md`, `simple-main-interp/SKILL.md`,
`simple-main-motion/SKILL.md`, `simple-main-nano/SKILL.md`, `simple-main-nu-filt/SKILL.md`, `simple-main-opt/SKILL.md`,
`simple-main-ori/SKILL.md`, `simple-main-ori/references/particle_slots.md`, `simple-main-params/SKILL.md`,
`simple-main-pftc/SKILL.md`, `simple-main-pick/SKILL.md`, `simple-main-project/SKILL.md`,
`simple-main-resources/SKILL.md`, `simple-main-sieve/SKILL.md`, `simple-main-sigma2/SKILL.md`,
`simple-main-star/SKILL.md`, `simple-main-strategies-parallelization/SKILL.md`,
`simple-main-strategies-probabilistic/SKILL.md`, `simple-main-strategies-search/SKILL.md`,
`simple-main-strategies/SKILL.md`, `simple-main-stream/SKILL.md`, `simple-main-stream/references/stages_and_files.md`,
`simple-main-ui/SKILL.md`, `simple-main-ui/references/cli_change_chain.md`, `simple-main-volume/SKILL.md`,
`simple-solve2d/SKILL.md`, `simple-utils/SKILL.md`, `verify/SKILL.md`.

## Commit message

```
Make simple_exec SIMPLE's one executable

simple_exec runs the public programs, the stream master and its stages
(prg=master ...), the internal programs, the commands of cluster part
scripts (prg=<program>_part), resident lanes (--resident), the persistent
worker (prg=persistent_worker) and, in a build with the tests, the tests
(test=). A program's role (public, stream or internal) is set once from
its entry before parsing; no code decides a role from the executable's
name.

simple_private_exec, simple_stream, simple_test_exec and
simple_persistent_worker are retired without an alias, and cli_chain
refuses their names in src/, production/, scripts/ and nice/. A master
starts its lanes from the simple_exec beside it and restarts by its own
path; job scripts name the configured installation's simple_exec; a local
job records its own process group, so its cancel never calls scancel. The
test switch is a definition on the simple_exec target alone. NICE,
calibration, the motion benchmark, the documents and the skills follow.

Identity cases, part commands on four stand-in schedulers and the stream
cycles equal the base's at one compute thread.

Review-before-push: users see four executables retired without an alias,
and NICE stream jobs created before keep a script that names
simple_stream; the real-scheduler runs and the macOS check are not done;
the ledger rows of the deleted entry programs wait for check.py --lower.
```

## Appendix: the tree against the base

`git status --porcelain` (189 entries; `D` the deleted entry programs, `??` the four new sources and this report):

```
 M .github/skills/simple-architecture/SKILL.md
 M .github/skills/simple-cluster-cavgs-quality/SKILL.md
 M .github/skills/simple-dead-code/SKILL.md
 M .github/skills/simple-main-apis/SKILL.md
 M .github/skills/simple-main-builder/SKILL.md
 M .github/skills/simple-main-cftc/SKILL.md
 M .github/skills/simple-main-class/SKILL.md
 M .github/skills/simple-main-commanders/SKILL.md
 M .github/skills/simple-main-ctf/SKILL.md
 M .github/skills/simple-main-exec/SKILL.md
 M .github/skills/simple-main-flex/SKILL.md
 M .github/skills/simple-main-image/SKILL.md
 M .github/skills/simple-main-interp/SKILL.md
 M .github/skills/simple-main-motion/SKILL.md
 M .github/skills/simple-main-nano/SKILL.md
 M .github/skills/simple-main-nu-filt/SKILL.md
 M .github/skills/simple-main-opt/SKILL.md
 M .github/skills/simple-main-ori/SKILL.md
 M .github/skills/simple-main-ori/references/particle_slots.md
 M .github/skills/simple-main-params/SKILL.md
 M .github/skills/simple-main-pftc/SKILL.md
 M .github/skills/simple-main-pick/SKILL.md
 M .github/skills/simple-main-project/SKILL.md
 M .github/skills/simple-main-resources/SKILL.md
 M .github/skills/simple-main-sieve/SKILL.md
 M .github/skills/simple-main-sigma2/SKILL.md
 M .github/skills/simple-main-star/SKILL.md
 M .github/skills/simple-main-strategies-parallelization/SKILL.md
 M .github/skills/simple-main-strategies-probabilistic/SKILL.md
 M .github/skills/simple-main-strategies-search/SKILL.md
 M .github/skills/simple-main-strategies/SKILL.md
 M .github/skills/simple-main-stream/SKILL.md
 M .github/skills/simple-main-stream/references/stages_and_files.md
 M .github/skills/simple-main-ui/SKILL.md
 M .github/skills/simple-main-ui/references/cli_change_chain.md
 M .github/skills/simple-main-volume/SKILL.md
 M .github/skills/simple-solve2d/SKILL.md
 M .github/skills/simple-utils/SKILL.md
 M .github/skills/verify/SKILL.md
 M AGENTS.md
 M AI_notes/guides/blackwell_test_handoff.md
 M AI_notes/guides/how2port_to_gpu.md
 M AI_notes/notes/README.md
 M AI_notes/notes/planned/simple_exec_unification.md
 M AI_notes/policies/2D/solve2D_policy.md
 M AI_notes/policies/3D/final_delivery_policy.md
 M AI_notes/policies/3D/reconstruct3D_policy.md
 M AI_notes/policies/blas_policy.md
 M AI_notes/policies/heterogeneity/refine3D_states_cavgs_policy.md
 M AI_notes/policies/heterogeneity/refine3D_states_policy.md
 M AI_notes/policies/layering_and_project_ownership_policy.md
 M AI_notes/policies/mlx_reconstruction_policy.md
 M AI_notes/policies/mlx_reprojection_policy.md
 M AI_notes/policies/motion_gain_analysis_policy.md
 M AI_notes/policies/persistent_worker_policy.md
 M AI_notes/policies/phase_shift_ctf_policy.md
 M AI_notes/policies/resources_policy.md
 M AI_notes/policies/sieving_and_rejection/model_cavgs_rejection.md
 M AI_notes/policies/stream/pool2D_policy.md
 M AI_notes/policies/stream/restart_policy.md
 M AI_notes/policies/stream/stream_3D_ingestion_policy.md
 M AI_notes/policies/test_environment_policy.md
 M AI_notes/policies/ui_layer_policy.md
 M AI_notes/specification/fortran-indexes/api_index.md
 M AI_notes/specification/fortran-indexes/module_graph.dot
 M AI_notes/specification/fortran-indexes/module_index.md
 M AI_notes/specification/fortran-indexes/modules.md
 M AI_notes/specification/fortran-indexes/symbol_index.csv
 M AI_notes/specification/glossary.md
 M docs/algorithms/center_ptcls.md
 M docs/algorithms/class_student.md
 M docs/algorithms/continuous_inplane_refinement_solve2D.md
 M docs/algorithms/pose_student.md
 M docs/algorithms/reconstruction.md
 M docs/algorithms/single/atomic_density_model.md
 M docs/guides/gui_onboarding.md
 M docs/guides/index.md
 M docs/guides/memory_estimator.md
 M docs/guides/project_workflows.md
 M docs/guides/set_up_claude_code.md
 M docs/guides/simulated_workflows.md
 M docs/guides/train_cavg_cnn.md
 M docs/installation.md
 M docs/media/for_developers/onboarding/SIMPLE_developer_onboarding_slides.md
 M docs/reference/programs/assign_optics.md
 M docs/reference/programs/gen_pickrefs.md
 M docs/reference/programs/index.md
 M docs/reference/programs/master.md
 M docs/reference/programs/pick_extract.md
 M docs/reference/programs/pool2D.md
 M docs/reference/programs/preproc.md
 M docs/reference/programs/sieve_cavgs.md
 M docs/reference/programs/solve3D_stream.md
 M mkdocs.yml
 M nice/nice_lite/data_structures/batchjob.py
 M nice/nice_lite/data_structures/simple.py
 M nice/nice_lite/test/test_batch_job.py
 M nice/nice_lite/test/test_batch_views.py
 M nice/nice_lite/test/test_index_jobbuilder_workspace_branches.py
 M nice/nice_lite/test/test_stream_snapshots.py
 M nice/nice_lite/views/batch_views.py
 M nice/nice_lite/views/job_builder_views.py
 M production/CMakeLists.txt
 M production/simple_exec.f90
 D production/simple_persistent_worker.f90
 D production/simple_private_exec.f90
 D production/simple_private_exec_driver.f90
 D production/simple_stream.f90
 D production/simple_test_exec.f90
 M production/stream_ui_contract.json
 M production/validate_complete_ui_json.py
 M scripts/capture_cli_review.py
 M scripts/checks/cli_chain.py
 M scripts/checks/test_registry.py
 M scripts/command_reference.py
 M scripts/default_audit.py
 M scripts/memory/benchmark_motion_correct.py
 M scripts/memory/report_solve3d.py
 M scripts/placeholder_audit.py
 M scripts/probe_entity_users.py
 M scripts/resource_planner/adapters.py
 M scripts/resource_planner/calibration.py
 M scripts/resource_planner/campaign.py
 M scripts/resource_planner/examples/campaign.json
 M scripts/resource_planner/tests/test_calibration.py
 M scripts/resource_planner/tests/test_campaign.py
 M scripts/resource_planner/tests/test_profiles.py
 M scripts/resource_planner/workflows/common.py
 M scripts/resource_planner/workflows/molecular.py
 M scripts/run_mlx_qualification.sh
 M scripts/simple_build.sh
 M scripts/test_review_dossier.py
 M scripts/tests/test_build_scripts.py
 M scripts/tests/test_default_audit.py
 M src/CMakeLists.txt
 M src/main/apis/simple_exec_api.f90
 M src/main/apis/simple_private_exec_api.f90
 M src/main/apis/simple_test_exec_api.f90
 M src/main/commanders/simple/simple_commanders_cavgs.f90
 M src/main/commanders/simple/simple_commanders_class_student.f90
 M src/main/commanders/simple/simple_commanders_flex_pca.f90
 M src/main/commanders/simple/simple_commanders_pose_student.f90
 M src/main/commanders/stream/simple_commanders_stream_p00_master.f90
 M src/main/commanders/test/simple_commanders_test_highlevel_cont.f90
 M src/main/commanders/test/simple_commanders_test_highlevel_fixture.f90
 M src/main/commanders/test/simple_commanders_test_highlevel_masterref.f90
 M src/main/commanders/test/simple_commanders_test_highlevel_msworkflows.f90
 M src/main/commanders/test/simple_commanders_test_highlevel_sieve2.f90
 M src/main/commanders/test/simple_commanders_test_highlevel_suite.f90
 M src/main/commanders/test/simple_commanders_test_stream.f90
 M src/main/commanders/test/simple_test_dispatch.f90
 M src/main/commanders/test/simple_test_registry.f90
 M src/main/params/simple_cmdline.f90
 M src/main/params/simple_parameters.f90
 M src/main/params/simple_parameters_core.f90
 M src/main/params/simple_parameters_phases.f90
 M src/main/params/simple_parameters_tester.f90
 M src/main/solve/simple_solve2D_chunk.f90
 M src/main/strategies/parallelization/simple_exec_helpers.f90
 M src/main/strategies/parallelization/simple_flex_pca_strategy.f90
 M src/main/strategies/parallelization/simple_rec3D_wave_strategy_tester.f90
 M src/main/stream/pool2D/simple_stream_pool2D.f90
 M src/main/stream/stages/simple_stream_stage_initial_analysis.f90
 M src/main/stream/stages/simple_stream_stage_preprocess.f90
 M src/main/stream/stages/simple_stream_stage_preprocess_tester.f90
 M src/main/stream/stages/simple_stream_stage_refpick.f90
 M src/main/stream/stages/simple_stream_stage_solve3D.f90
 M src/main/ui/simple/simple_ui_refine2D.f90
 M src/main/ui/simple/simple_ui_stream.f90
 M src/main/ui/simple_private_prgs.f90
 M src/main/ui/simple_test/simple_test.inf
 M src/main/ui/simple_test/simple_test_ui_class.f90
 M src/main/ui/simple_test/simple_test_ui_highlevel.f90
 M src/main/ui/simple_ui.f90
 M src/main/ui/simple_ui_program.f90
 M src/main/ui/simple_ui_visibility_tester.f90
 M src/utils/math/simple_rnd.f90
 M src/utils/qsys/simple_forked_process.f90
 M src/utils/qsys/simple_qsys_ctrl.f90
 M src/utils/qsys/simple_qsys_ctrl_tester.f90
 M src/utils/qsys/simple_qsys_env.f90
 M src/utils/qsys/simple_qsys_job_record.f90
 M src/utils/qsys/simple_qsys_resident_tester.f90
 M src/utils/testing/simple_test_utils.f90
?? AI_notes/notes/planned/simple_exec_unification_report.md
?? src/main/exec/simple_exec_stream.f90
?? src/main/exec/simple_private_exec_driver.f90
?? src/main/params/simple_exec_role.f90
?? src/utils/persistent_worker/simple_persistent_worker_entry.f90
```

`git diff --stat 949232b38`:

```
 .github/skills/simple-architecture/SKILL.md                           |  10 +-
 .github/skills/simple-cluster-cavgs-quality/SKILL.md                  |   2 +-
 .github/skills/simple-dead-code/SKILL.md                              |   2 +-
 .github/skills/simple-main-apis/SKILL.md                              |   8 +-
 .github/skills/simple-main-builder/SKILL.md                           |   2 +-
 .github/skills/simple-main-cftc/SKILL.md                              |   2 +-
 .github/skills/simple-main-class/SKILL.md                             |   2 +-
 .github/skills/simple-main-commanders/SKILL.md                        |   4 +-
 .github/skills/simple-main-ctf/SKILL.md                               |   2 +-
 .github/skills/simple-main-exec/SKILL.md                              |  10 +-
 .github/skills/simple-main-flex/SKILL.md                              |   2 +-
 .github/skills/simple-main-image/SKILL.md                             |   2 +-
 .github/skills/simple-main-interp/SKILL.md                            |   2 +-
 .github/skills/simple-main-motion/SKILL.md                            |   2 +-
 .github/skills/simple-main-nano/SKILL.md                              |   2 +-
 .github/skills/simple-main-nu-filt/SKILL.md                           |   4 +-
 .github/skills/simple-main-opt/SKILL.md                               |   2 +-
 .github/skills/simple-main-ori/SKILL.md                               |   2 +-
 .github/skills/simple-main-ori/references/particle_slots.md           |   2 +-
 .github/skills/simple-main-params/SKILL.md                            |   2 +-
 .github/skills/simple-main-pftc/SKILL.md                              |   2 +-
 .github/skills/simple-main-pick/SKILL.md                              |   2 +-
 .github/skills/simple-main-project/SKILL.md                           |   2 +-
 .github/skills/simple-main-resources/SKILL.md                         |   2 +-
 .github/skills/simple-main-sieve/SKILL.md                             |   2 +-
 .github/skills/simple-main-sigma2/SKILL.md                            |   2 +-
 .github/skills/simple-main-star/SKILL.md                              |   2 +-
 .github/skills/simple-main-strategies-parallelization/SKILL.md        |   4 +-
 .github/skills/simple-main-strategies-probabilistic/SKILL.md          |   2 +-
 .github/skills/simple-main-strategies-search/SKILL.md                 |   2 +-
 .github/skills/simple-main-strategies/SKILL.md                        |   2 +-
 .github/skills/simple-main-stream/SKILL.md                            |   4 +-
 .github/skills/simple-main-stream/references/stages_and_files.md      |   8 +-
 .github/skills/simple-main-ui/SKILL.md                                |   6 +-
 .github/skills/simple-main-ui/references/cli_change_chain.md          |   6 +-
 .github/skills/simple-main-volume/SKILL.md                            |   2 +-
 .github/skills/simple-solve2d/SKILL.md                                |   6 +-
 .github/skills/simple-utils/SKILL.md                                  |   2 +-
 .github/skills/verify/SKILL.md                                        |  12 +-
 AGENTS.md                                                             |   6 +-
 AI_notes/guides/blackwell_test_handoff.md                             |   6 +-
 AI_notes/guides/how2port_to_gpu.md                                    |   2 +-
 AI_notes/notes/README.md                                              |   2 +-
 AI_notes/notes/planned/simple_exec_unification.md                     | 835 +++++++++++++++++++++++++++++++-
 AI_notes/policies/2D/solve2D_policy.md                                |   4 +-
 AI_notes/policies/3D/final_delivery_policy.md                         |   2 +-
 AI_notes/policies/3D/reconstruct3D_policy.md                          |   2 +-
 AI_notes/policies/blas_policy.md                                      |   2 +-
 AI_notes/policies/heterogeneity/refine3D_states_cavgs_policy.md       |   2 +-
 AI_notes/policies/heterogeneity/refine3D_states_policy.md             |   2 +-
 AI_notes/policies/layering_and_project_ownership_policy.md            |   6 +-
 AI_notes/policies/mlx_reconstruction_policy.md                        |   4 +-
 AI_notes/policies/mlx_reprojection_policy.md                          |   2 +-
 AI_notes/policies/motion_gain_analysis_policy.md                      |   2 +-
 AI_notes/policies/persistent_worker_policy.md                         |  13 +-
 AI_notes/policies/phase_shift_ctf_policy.md                           |  22 +-
 AI_notes/policies/resources_policy.md                                 |   2 +-
 AI_notes/policies/sieving_and_rejection/model_cavgs_rejection.md      |   2 +-
 AI_notes/policies/stream/pool2D_policy.md                             |   2 +-
 AI_notes/policies/stream/restart_policy.md                            |   2 +-
 AI_notes/policies/stream/stream_3D_ingestion_policy.md                |   6 +-
 AI_notes/policies/test_environment_policy.md                          |  62 +--
 AI_notes/policies/ui_layer_policy.md                                  |  11 +-
 AI_notes/specification/fortran-indexes/api_index.md                   | 740 ++++++++++++++--------------
 AI_notes/specification/fortran-indexes/module_graph.dot               |  53 +-
 AI_notes/specification/fortran-indexes/module_index.md                | 124 ++++-
 AI_notes/specification/fortran-indexes/modules.md                     |  16 +-
 AI_notes/specification/fortran-indexes/symbol_index.csv               | 747 ++++++++++++++--------------
 AI_notes/specification/glossary.md                                    |   2 +-
 docs/algorithms/center_ptcls.md                                       |   2 +-
 docs/algorithms/class_student.md                                      |   4 +-
 docs/algorithms/continuous_inplane_refinement_solve2D.md              |   2 +-
 docs/algorithms/pose_student.md                                       |   4 +-
 docs/algorithms/reconstruction.md                                     |   2 +-
 docs/algorithms/single/atomic_density_model.md                        |   2 +-
 docs/guides/gui_onboarding.md                                         |  18 +-
 docs/guides/index.md                                                  |   2 +-
 docs/guides/memory_estimator.md                                       |   5 +-
 docs/guides/project_workflows.md                                      |   2 +-
 docs/guides/set_up_claude_code.md                                     |   8 +-
 docs/guides/simulated_workflows.md                                    |  29 +-
 docs/guides/train_cavg_cnn.md                                         |   2 +-
 docs/installation.md                                                  |   8 +-
 .../for_developers/onboarding/SIMPLE_developer_onboarding_slides.md   |   2 +-
 docs/reference/programs/assign_optics.md                              |   2 +-
 docs/reference/programs/gen_pickrefs.md                               |   2 +-
 docs/reference/programs/index.md                                      |  32 +-
 docs/reference/programs/master.md                                     |   2 +-
 docs/reference/programs/pick_extract.md                               |   2 +-
 docs/reference/programs/pool2D.md                                     |   2 +-
 docs/reference/programs/preproc.md                                    |   2 +-
 docs/reference/programs/sieve_cavgs.md                                |   2 +-
 docs/reference/programs/solve3D_stream.md                             |   2 +-
 mkdocs.yml                                                            |  19 +-
 nice/nice_lite/data_structures/batchjob.py                            |   2 +-
 nice/nice_lite/data_structures/simple.py                              |  22 +-
 nice/nice_lite/test/test_batch_job.py                                 |   2 +-
 nice/nice_lite/test/test_batch_views.py                               |   6 +-
 nice/nice_lite/test/test_index_jobbuilder_workspace_branches.py       |  54 ++-
 nice/nice_lite/test/test_stream_snapshots.py                          |   2 +-
 nice/nice_lite/views/batch_views.py                                   |   5 +-
 nice/nice_lite/views/job_builder_views.py                             |   5 +-
 production/CMakeLists.txt                                             | 127 +++--
 production/simple_exec.f90                                            | 222 ++++++---
 production/simple_persistent_worker.f90                               | 448 -----------------
 production/simple_private_exec.f90                                    |  20 -
 production/simple_private_exec_driver.f90                             | 334 -------------
 production/simple_stream.f90                                          |  98 ----
 production/simple_test_exec.f90                                       |  79 ---
 production/stream_ui_contract.json                                    |  16 +-
 production/validate_complete_ui_json.py                               |  14 +-
 scripts/capture_cli_review.py                                         |   6 +-
 scripts/checks/cli_chain.py                                           |  52 +-
 scripts/checks/test_registry.py                                       |   4 +-
 scripts/command_reference.py                                          |  10 +-
 scripts/default_audit.py                                              |  90 +---
 scripts/memory/benchmark_motion_correct.py                            |  17 +-
 scripts/memory/report_solve3d.py                                      |   2 +-
 scripts/placeholder_audit.py                                          |   4 +-
 scripts/probe_entity_users.py                                         |   2 +-
 scripts/resource_planner/adapters.py                                  |   4 +-
 scripts/resource_planner/calibration.py                               |  16 +-
 scripts/resource_planner/campaign.py                                  |  11 +-
 scripts/resource_planner/examples/campaign.json                       |   3 +-
 scripts/resource_planner/tests/test_calibration.py                    |   8 +-
 scripts/resource_planner/tests/test_campaign.py                       |   4 +-
 scripts/resource_planner/tests/test_profiles.py                       |   3 +-
 scripts/resource_planner/workflows/common.py                          |   2 +-
 scripts/resource_planner/workflows/molecular.py                       |   2 +-
 scripts/run_mlx_qualification.sh                                      |   2 +-
 scripts/simple_build.sh                                               |   6 +-
 scripts/test_review_dossier.py                                        |   4 +-
 scripts/tests/test_build_scripts.py                                   |   3 +-
 scripts/tests/test_default_audit.py                                   |  12 +-
 src/CMakeLists.txt                                                    |   9 +-
 src/main/apis/simple_exec_api.f90                                     |  57 +--
 src/main/apis/simple_private_exec_api.f90                             |  16 +-
 src/main/apis/simple_test_exec_api.f90                                |   2 +-
 src/main/commanders/simple/simple_commanders_cavgs.f90                |   2 +-
 src/main/commanders/simple/simple_commanders_class_student.f90        |   4 +-
 src/main/commanders/simple/simple_commanders_flex_pca.f90             |   2 +-
 src/main/commanders/simple/simple_commanders_pose_student.f90         |   4 +-
 src/main/commanders/stream/simple_commanders_stream_p00_master.f90    |   2 +-
 src/main/commanders/test/simple_commanders_test_highlevel_cont.f90    |   4 +-
 src/main/commanders/test/simple_commanders_test_highlevel_fixture.f90 |   2 +-
 .../commanders/test/simple_commanders_test_highlevel_masterref.f90    |   2 +-
 .../commanders/test/simple_commanders_test_highlevel_msworkflows.f90  |  42 +-
 src/main/commanders/test/simple_commanders_test_highlevel_sieve2.f90  |   2 +-
 src/main/commanders/test/simple_commanders_test_highlevel_suite.f90   |  10 +-
 src/main/commanders/test/simple_commanders_test_stream.f90            |   2 +-
 src/main/commanders/test/simple_test_dispatch.f90                     |   8 +-
 src/main/commanders/test/simple_test_registry.f90                     |   4 +-
 src/main/params/simple_cmdline.f90                                    | 117 +++--
 src/main/params/simple_parameters.f90                                 |   3 +-
 src/main/params/simple_parameters_core.f90                            |   1 -
 src/main/params/simple_parameters_phases.f90                          |  14 +-
 src/main/params/simple_parameters_tester.f90                          |  70 ++-
 src/main/solve/simple_solve2D_chunk.f90                               |   6 +-
 src/main/strategies/parallelization/simple_exec_helpers.f90           |  16 +-
 src/main/strategies/parallelization/simple_flex_pca_strategy.f90      |   2 +-
 .../strategies/parallelization/simple_rec3D_wave_strategy_tester.f90  |   2 +-
 src/main/stream/pool2D/simple_stream_pool2D.f90                       |   4 +-
 src/main/stream/stages/simple_stream_stage_initial_analysis.f90       |   4 +-
 src/main/stream/stages/simple_stream_stage_preprocess.f90             |   6 +-
 src/main/stream/stages/simple_stream_stage_preprocess_tester.f90      |   2 +-
 src/main/stream/stages/simple_stream_stage_refpick.f90                |   4 +-
 src/main/stream/stages/simple_stream_stage_solve3D.f90                |   6 +-
 src/main/ui/simple/simple_ui_refine2D.f90                             |   2 +-
 src/main/ui/simple/simple_ui_stream.f90                               |  16 +-
 src/main/ui/simple_private_prgs.f90                                   |  32 +-
 src/main/ui/simple_test/simple_test.inf                               |   2 +-
 src/main/ui/simple_test/simple_test_ui_class.f90                      |  50 +-
 src/main/ui/simple_test/simple_test_ui_highlevel.f90                  |  66 +--
 src/main/ui/simple_ui.f90                                             |  55 ++-
 src/main/ui/simple_ui_program.f90                                     |   2 +-
 src/main/ui/simple_ui_visibility_tester.f90                           |   2 +-
 src/utils/math/simple_rnd.f90                                         |   4 +-
 src/utils/qsys/simple_forked_process.f90                              |   2 +-
 src/utils/qsys/simple_qsys_ctrl.f90                                   |  60 ++-
 src/utils/qsys/simple_qsys_ctrl_tester.f90                            | 161 +++++-
 src/utils/qsys/simple_qsys_env.f90                                    |  67 ++-
 src/utils/qsys/simple_qsys_job_record.f90                             |  13 +-
 src/utils/qsys/simple_qsys_resident_tester.f90                        |  15 +-
 src/utils/testing/simple_test_utils.f90                               |   4 +-
 184 files changed, 3081 insertions(+), 2604 deletions(-)
```
