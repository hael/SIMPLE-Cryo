# The host's work between the searches

Status, 2026-12-28: run on dell2 (`host_fixed_cost`), Phases 0 to 3 done, report in `host_fixed_cost_report.md`
beside this plan; the M5 block (decision 7) is outstanding. Base: the run's own HEAD, recorded in Progress; written
against `fafbaf592`. Nothing is pinned, which departs from the plan guide by the maintainer's
standing word. Supersedes: none. Depends on: nothing unvalidated.

## 1. Why

On the GPU route the search is a tenth of a solve3D run; the rest is host work that both routes pay. Measured on
the M5 (30 cores, six parts of five threads) on exp_gate, 97,943 particles, 10,000 sampled an iteration, 153
iterations, from the runs' own BENCH records:

| Where | CPU run, 1106 s | GPU run, 262 s |
| --- | --- | --- |
| The master waits for the slowest part | 85-90 s | 6 s |
| Stage 1, three starts of 20 iterations | 56 s | 38 s |
| The master's assembly and postprocess | 55 s | 50 s |
| A lane's pass outside the matcher's record | 14 s | 15 s |
| Stage starts, stages 3 to 8, in no iteration's record | 27 s | 18 s |

- The parts are equal ranges of particle numbers, cut over the particles with a state. The sampled particles are
  not spread evenly: summed over a stage, the smallest part held 0.62 to 0.78 of the mean and the largest 1.15 to
  1.22, the same parts in every stage. A part's time followed its sampled count (622 s for 110,878 searches, 859 s
  for 176,225).
- An iteration costs about 2 s on the GPU route, of which the search is 0.3 s. In stage 1 it is 1.5 s for a 0.1 s
  search.
- Of the assembly step's 0.54 s an iteration, the volume assembly's own record itemises 0.32 s, with no row
  above 0.07 s; 0.22 s is in no record.

## 2. Contract

1. Phases 1 and 3 change no result: what a run writes is byte for byte the base's at one thread, the BENCH records
   and time stamps apart.
2. Phase 2 changes only which part searches a particle. A particle's pose after one iteration from the same start
   is the base's. The parts' sums are added in another grouping, so maps agree to rounding and later iterations
   may drift as they do between two part counts today.
3. The parts' ranges stay contiguous, disjoint and complete, and do not move within an iteration, the continuous
   follow-up pass included.
4. A run that draws no sample in the master (missing-update, eval and sigma passes, the classic modes) and a
   shared-memory run keep today's cut and today's bytes.
5. No new key, environment variable, record family, CTest entry or second path. Timers are rows of the records
   that exist.
6. The files a run leaves, and the log lines apart from timings, are the same. A product written each iteration is
   there before the next iteration starts.

## 3. Decisions and rulings

1. (2026-12-28, Hans) Host work only. Nothing new goes onto the GPU. About two days.
2. (2026-12-28, proposed) The cut follows the sample: after the master's draw, the distributed master of refine3D
   cuts the parts again over the particles that have a state and are sampled this round, with
   `split_nobjs_active`, the splitter it already uses at a stage's start. No key. Whether this stays the default is
   the maintainer's at the read.
3. (2026-12-28, proposed) Measure, then fix by size. Phase 1 itemises; Phase 3 takes the items in the order of
   their measured seconds, whatever this plan guessed.
4. (2026-12-28, proposed) Keep rule of Phase 3, fixed before any data: an item stays if the identity cases are byte
   for byte and its own timer falls by a third or more in both of two runs. Otherwise it is restored and recorded
   with its mechanism. The third is guessed.
5. (2026-12-28, proposed) An item is taken only if it is 1 % or more of a profile run's wall time on either set
   (guessed).
6. (2026-12-28, proposed) Measurement is light: one seed a set per phase, the seed block once at the close. A number
   judges only its own block on one machine state.
7. (2026-12-28, proposed) The seconds that count are the M5's, on both routes. The run delivers the code, the
   identity and the dell2 numbers; the M5 block is run from the Mac afterwards and is not this run's.

Defaults taken without a question: the method's name on `qsys_env`; the wording of the new record rows; the
identity cases Phase 0 picks.

## 4. Not in this plan

- GPU code (`src/main/pftc/mlx`, the device modules), the search, the tables, the sampling policy (which particles
  are drawn), the stage schedule and the iteration counts, `nsample`.
- The planner's choice of layout. refine2D and solve2D: their master cuts the same way and can follow once the 3D
  gain is seen.
- The final reconstruction, and a part's particle and reference preparation.
- Skills, `AGENTS.md`, `scripts/house/`, `scripts/house_ledger.txt`: proposals go into the report.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | none | builds, fast gate, identity cases twice on the base |
| 1 | identical | identity cases byte for byte against the base |
| 2 | rounding only | unit test with a planted fault; sampled counts a part; one-iteration poses; seed smoke |
| 3 | identical | identity cases byte for byte, item by item; the keep rule |

## 6. Acceptance

- Identity cases (chosen in Phase 0, each under 15 minutes at `nthr=1`, `mlx=no`): a distributed refine3D with
  `refine=prob` over three iterations or more, a short solve3D that crosses a stage change and runs stage 1's
  starts, and the registry's simulated solve3D entry through `simple_exec test=identity`. Each twice on the base;
  the exclusions are declared there and nowhere later. A case the base does not repeat is replaced, and said so.
  (Ruling R4, applied in Phase 0: the registry's entry takes 28.5 minutes at one thread on dell2 and is kept.)
- Phase 1: on the profile runs every stage's wall time is 95 % or more in named rows (guessed; what cannot be
  named is listed with its size).
- Phase 2, counts (by construction): in every iteration where the master drew, the parts' sampled counts differ by
  one at most, read from the parts' records.
- Phase 2, poses (by design: every draw is keyed on the particle): one iteration from the same start, base and
  candidate at the same part count, gives every sampled particle the same projection, in-plane angle, shift and
  state. Phase 0 tests the premise on the base between two part counts. If the base fails it, this gate is
  replaced by the seed smoke and the dependence on the part is reported as a finding.
- Phase 2, seed smoke (a lead, not a finding): bgal, seeds 1 to 3, paired. No run fails; a candidate whose final
  FSC 0.143 is more than two shells poorer than every base run is diagnosed before going on.
- Timing is reported, not gated, except by the keep rule: the wait for the slowest part, the stage walls, the
  rows of Phase 1, before and after, with the load.
- Reported, not gated: the final maps and FSC curves of the closing block, under the run's `scratch/keep`.

## 7. Common rules and stop conditions

- The repository's rules hold. No comment cites this plan, a decision, a phase or a date. The declaration formatter
  runs on every touched `.f90`. Every new check is shown to fail once on a planted fault.
- A comparison is never rerun until it passes. No assertion or tolerance of an existing test is relaxed.
- A file outside the table gets a row first, with its reason in Progress.
- Timed runs run alone on the machine, with `uptime` before and after. Identity runs are not timed.
- An item that is not byte for byte is restored and recorded, and the run goes on. If Phase 2 fails its gates, its
  code is restored, the rows of Phase 1 stay, and Phase 3 proceeds.
- Stop only for: a gate that cannot be made to pass on the final tree, a hang or a leak that cannot be fixed, or a
  change needed outside SIMPLE.
- No ruling waives: the fast gate in Release and Debug at each phase's exit, and the identity cases of Phases 1
  and 3.

## 8. Phases

- **Phase 0, the base.** Release and Debug builds with tests and their fast gates; the base tree kept for every
  later comparison. Re-read the routines named below against HEAD and list what moved. Profile runs with
  `nparts=0`: bgal seeds 1 and 2, TRPV1 seed 1, read by stage. The identity cases, twice. The part-count premise of
  section 6.
  Exit: both gates pass; the identity cases repeat; Progress holds the by-stage table of each profile run (the five
  rows of section 1 for this machine, the sampled counts and seconds of each part by stage) and the premise's
  result. Nothing is edited but this plan.
- **Phase 1, itemise.** Rows in the existing records for the four places that have none:
  the master's step after the parts (the exchange's end, map registration with the FSC plot, the resolution fields,
  the convergence report, the matching limit's refresh, and the particle-field write after the sigma2 commit) and
  inside its wait (the merges, the state write, the heat maps);
  a lane's pass around the matcher (the exchange, the command line, the parameters, the project read, the two
  toolboxes, the teardown);
  a stage's start and end in solve3D's record (the run's end and its project write, the lanes' rest, the stage
  volumes, the reads, the display reprojections, the next run's initialisation, the spherical start-up and whether
  it reconstructed);
  stage 1 (the starts' set-up, their wall time, the scoring, the reconstruction from the stage's poses) and the
  parts of a start's start-up (the halves check, the draw, the batches).
  Exit: the 95 % rule on bgal seed 1 and TRPV1 seed 1; the identity cases; both gates. Progress holds the ranked
  list of every item at or above 1 % of a run.
- **Phase 2, the cut follows the sample.** A method of `qsys_env` that cuts its parts again from a mask, in place,
  so that the controller's view of the ranges stays valid. The distributed master calls it after
  `draw_iteration_sample` when the master drew. Everything sized from the ranges at the stage's start is re-read
  (the largest part, the lanes' shares, the memory terms). The kept spectra of a particle that changes part are
  read again: report the reading time before and after.
  Exit: the tester's new cases with their plant; the counts, on TRPV1 seed 1 as planned and on one iteration at six
  parts; the poses; the seed smoke; both gates; the policy's sentence on the split brought up to date. Progress
  holds the wait for the slowest part before and after.
- **Phase 3, the fixed costs, then the close.** The items of Phase 1's list in order of size, each with the
  smallest change in its owner: keep over a stage what does not change within it, do once what is done every
  pass, take a plot or a write off the master's path through the writer that exists. Candidates from the reading,
  to be confirmed by the rows and not before: the FSC plot's external program every iteration; whole-project loops
  in the resolution fields, the convergence report and the reference set's identity; a lane's whole project read
  and toolbox every pass, with three volumes built and dropped unused; in a stage-1 start the halves check and the
  draw every iteration; the whole project written and read at every stage change. No new item after 40 hours from
  the launch.
  Close: Release and Debug with their gates; the unit suites of the touched areas; the closing block (bgal seeds 1
  to 3, TRPV1 and streptavidin seed 1) against Phase 0; the policies that describe a changed step; the report
  `host_fixed_cost_report.md` beside this plan, in the guide's order, with the M5 block's command lines.

### File table

| File | What | Phases |
| --- | --- | --- |
| `AI_notes/notes/planned/host_fixed_cost.md` | this plan and its Progress | 0, 1, 2, 3 |
| `AI_notes/notes/planned/host_fixed_cost_report.md` | the report | 3 |
| `src/utils/qsys/simple_qsys_env.f90` | the cut from a mask, in place; its tester's review fixes | 2, 3 |
| `src/utils/parallel/simple_map_reduce.f90` | the splitter, if needed | 2 |
| `src/main/strategies/parallelization/simple_refine3D_strategy.f90` | rows, the cut's call, the master's steps | 1, 2, 3 |
| `src/main/strategies/parallelization/simple_refine3D_starts.f90`, `simple_convergence.f90` | rows, stage 1, the report | 1, 3 |
| `src/main/strategies/parallelization/simple_rec3D_exec.f90`, `simple_rec3D_master_assembly.f90`, `simple_rec3D_master_products.f90`, `simple_rec3D_master_chain.f90` | rows, the assembly's steps | 1, 3 |
| `src/main/strategies/search/simple_strategy3D_matcher_bench.f90`, `simple_strategy3D_matcher_setup.f90`, `simple_strategy3D_matcher_output.f90`, `simple_strategy3D_matcher.f90`, `simple_matcher_smpl_and_lplims.f90` | rows, a pass's start-up | 1, 3 |
| `src/utils/qsys/simple_qsys_resident_lane.f90`, `simple_qsys_resident.f90`, `simple_qsys_ctrl.f90` | rows, the lane's pass | 1, 2, 3 |
| `src/main/exec/simple_private_exec_driver.f90` | rows, the pass's set-up | 1, 3 |
| `src/main/commanders/simple/simple_commanders_refine3D.f90`, `simple_commanders_solve3D.f90` | rows, the toolbox, the stages | 1, 3 |
| `src/main/solve/simple_solve3D_utils.f90`, `simple_solve3D_starts.f90`, `simple_solve3D_controller.f90` | rows, the stage change | 1, 3 |
| `src/main/builder/simple_builder.f90` | the toolbox, if needed; the steps of a pass's set-up timed | 1, 3 |
| `src/utils/filter/simple_fsc.f90` | the plot, if needed | 3 |
| `src/main/project/simple_eo_partition.f90` | the halves check, if needed | 3 |
| `AI_notes/policies/3D/refine3D_policy.md`, `solve3D_addon_policy.md`, `solve3D_policy.md` | the split and the changed steps | 2, 3 |
| `AI_notes/policies/resources_policy.md` | if a demand term changed | 2, 3 |

## Progress

(one entry a phase, written by the run)

### Phase 0, the base (2026-12-28, dell2)

Paths below are relative to the run root `~/agent_runs/host_fixed_cost/` on dell2 (`repo/` is this checkout).

**Base and machine.** Base `c75d54ade` (the copy's own HEAD: `fafbaf592` plus this plan; the code is `fafbaf592`'s;
ruling R2, nothing pinned). dell2: Intel Core Ultra 7 366H, 16 cores (4 P, 8 E, 4 low-power E, no hyperthreading),
61 GB, no GPU, Ubuntu 26.04. gfortran 15.2.0, CMake 4.2.3, no modules or conda; every script strips
`~/src/SIMPLE/build` from `PATH` and sets `SIMPLE_PATH`, `PATH` and `SIMPLE_QSYS=local` to its own tree
(`scratch/keep/scripts/env.sh`). Configure, for each tree:
`cmake -S <src> -B <tree> -DCMAKE_BUILD_TYPE=<Release|Debug> -DBUILD_TESTS=ON -DNICE=OFF -DUSE_ARCHOPT=ON -DFORTLS=OFF -DCMAKE_INSTALL_PREFIX=<tree>`,
then `make -j16`, `make install`, `scripts/run_fast_gate.sh <tree>` (`scratch/keep/scripts/build_tree.sh`).

**Builds and gates** (logs `scratch/keep/logs/<tree>/`):

| Tree | Type | Build | Fast gate | Load at the gate |
| --- | --- | --- | --- | --- |
| `scratch/keep/build_base` (from `git archive HEAD` in `scratch/keep/src_base`, never rebuilt) | Release | 126 s | 15/15, `check_tree` passed | 10.6 |
| `repo/build` | Release | 142 s | 15/15, `check_tree` passed | 10.3 |
| `repo/build_debug` | Debug | 68 s | 15/15, `check_tree` passed; 94 s real against the 60 s budget under load (a warning of `ctest_budget`) | 6.8 |

Each build's 6 warning lines are the linker's `DT_TEXTREL` notes on `simple_select2D_window`, `simple_http_post`
and `simple_gtk_tester`, not compiler warnings.

**What moved, read against the base by routine name.** Every routine the phase names exists under its name. The
plan's and the phase notes' descriptions hold except for these (S is `simple_refine3D_strategy.f90`, lines at the base):

1. `distr_initialize` (S:2079) makes the cut once a run with `qenv%new(params, params%nparts,
   l_active=build%spproj_field%included())` (S:2132), after `params%new` and the whole project read
   (`init_params_and_build_spproj`), the plan and its node survey (`apply_plan`, `nparts=0`), a second survey
   (`write_resources_survey`), and before `ensure_field_halves`, the start (`start_distr_refinement`, with the
   sigma2 check) and `ensure_spherical_startup`. `qenv%new` reads `compenv` again. No row covers any of it.
2. `distr_execute_iteration` (S:2439): init row (the model nested in it) -> `draw_iteration_sample` with the field
   write (sample row) -> admission, `begin_iteration_parts`, `fill_planned_lanes`, the sigma2 candidate prep
   (nested), `run_iteration_parts` and then `write_projdir_heatmaps` (all in the matcher/scheduler row: the heat
   maps are after the wait, not inside it, one JPEG a state written in process) -> the assembly row, which holds
   `assemble_distr_iteration`, `refresh_resolution_fields_from_fsc`, `check_conv3D` and
   `refresh_matching_lp_from_project` -> `begin_combined_eo_iteration` (no row) -> the sigma2 commit (its own row,
   outside the record's `% accounted for`, which sums init, sample, scheduler and assembly) -> `trs`, the particle
   field write, `finish_iteration`, `write_master_resources` (total only) -> `map_writer%join` in
   `distr_finalize_iteration` after the total.
3. Inside `run_iteration_parts` (S:2623): the schedule (the wait), `merge_prob_readouts` and `store_state_readout`,
   `merge_algndocs`, `report_sigma2_anchor`, the follow-up's second pass and merge, `rec_parts%seal`,
   `write_iteration_states` (only with `print_states=yes`: the "state write" of the notes is that), the shc
   coverage (bench and `shc` only).
4. A master-assembled iteration writes the particle field three times, not twice: in the draw, in the PCG master's
   commit (`commit_rec_states` from `master%finish`, `simple_rec3D_exec.f90:625`, the REC_ASSEMBLE `project write`
   row) and at the end (S:2546). The skill says so; the phase notes did not.
5. In `assemble_distr_iteration` (S:2685), after the REC_ASSEMBLE record: `rec_parts%finish_pass` (deletes the
   part files), `report_rec_master_phase` (a log line), `register_iteration_maps` (S:2739: `get_state_pops`, one
   pass over all particles a state; per state `add_fsc2os_out`, `plot_refine3D_state_fsc` (S:1042: the FSC file's
   digest by `spherical_fsc_valid`, then `plot_fsc` writes an EPS and runs `gs` for a PDF through `exec_cmdline`,
   `simple_fsc.f90:244`; no gnuplot), `add_vol2os_out`, `adopt_refine3D_reference`; one `write_segment_inside('out')`).
   `check_conv3D` writes `simple_stats.txt`; its plots (`iterstats=yes`) are off by default.
6. `ensure_spherical_startup` (S:683) has no test of the crop: it rebuilds a state whose curve fails
   `spherical_fsc_valid` (box, sampling, diameter, radius, digest) or has another mask convention, which a changed
   crop does. Called at S:2158, S:1748 and `simple_commanders_refine3D.f90:575`.
7. `distr_finalize_run` (S:2904) writes the trail store, closes the assembly lanes, writes the whole project and sets
   `endit`; the lanes' REST is in `distr_cleanup` (`qenv%kill`, S:2934, `rest_process_pool`).
8. `split_nobjs_active(l_active, nparts, szmax)` (`simple_map_reduce.f90:75`): ranges balance the active objects,
   inactive ones join the next active object's part; callers are `qsys_env%new` alone (refine3D S:2132, refine2D,
   the rec3D service, the students). `qsys_env%parts` is a public allocatable; `qsys_ctrl%parts` a pointer to it
   (`simple_qsys_ctrl.f90:83`, bound at :204), read at dispatch (:294-295) and by the bench writer (:1272).
9. `master_draws_sample3D` (`simple_matcher_smpl_and_lplims.f90:366`) is false for the follow-up and the missing
   update, true in the probabilistic modes, else true with a fractional update outside `eval` and `sigma`;
   `draw_iteration_sample` (S:2567) calls `sample_ptcls4prob3D` in the probabilistic modes without asking it.
10. A lane's pass: the JOB's "exchange" is the part exchange of the raw reconstruction contributions in shared
    memory (`adopt_job_exchange`), not the command line. Then `wake_kept_spectra`, the parse with a fresh table of
    the accepted keys, and the worker `exec_refine3D_distr_worker` calls
    `build%init_params_and_build_strategy3D_tbox`, which is in `simple_builder.f90:112`, not in the commanders
    file: `params%new`, the whole project read, the general toolbox (whose `new_vols` builds `vol`, `vol_odd`,
    `vol2` at the cropped box, which the matcher kills unused at its set-up) and the 3D toolbox. The matcher's
    timer starts after all of this and stops after the part is declared finished; the teardown follows. Only
    QSYS_RESIDENT's `entry_ns`..`return_ns` less `match3D total time` covers them.
11. A worker's `ensure_field_halves` is a count (`get_nevenodd`, about three passes over the field), not the full
    check; under `prob` a worker runs `sample4update_reprod` twice ([fromp,top] and [1,nptcls]), each a pass over
    the field. Both are in `match3D startup/setup`.
12. The kept spectra are keyed by particle (no range key): a lane keeps a particle's spectrum while the particle is
    in its pass, empties every other slot, and rebuilds its store when its size leaves `[nmost, slots_for(nslots)]`.
    No REST between iterations.
13. Each pass of parts goes to whichever admitted lane is free first (`schedule_resident`): the lane of a part
    changes from iteration to iteration.
14. Stage 1: `exec_stage1_starts` is a routine contained in `exec_solve3D` (`simple_commanders_solve3D.f90:2297`),
    not in `simple_solve3D_starts.f90`. A start runs on a lane only when the plan fits two or more at once
    (`run_refine3D_starts`, which also makes its own `params%new` and sends REST through its `qenv%kill`);
    otherwise the starts run one after another in process. A start's BENCH folder ends up in
    `BENCH/stage1_start<k>/`. After the starts: score, adopt, `stage1_starts.txt`, `save_stage_volumes`,
    `rec_stage_poses` (a reconstruction at the stage-1 crop), `inject_refine3D_volume`, `write_lowpass_volume`,
    the folders removed.
15. A solve3D stage wall in SOLVE3D_BENCH runs from the stage's command line to its GUI call: the next stage's
    start (`distr_initialize`, the plan, the surveys, `ensure_spherical_startup`) and the previous run's end
    (`distr_finalize_run`, `distr_cleanup` with the REST, `save_stage_volumes`, `print_states`, the reads of
    `cls3D`, `ptcl3D`, `out`, `gen_ortho_reprojs4viz`) are inside stage walls but in no iteration's record.
    `nparts=0` goes back on the command line after each run, so every stage plans again.
16. The registry's comment on `simulated_workflow_6vxx` says 160 particles; it simulates 640 (400 projections on 16
    movies) at box 192.

For the file table: `init_params_and_build_strategy3D_tbox` and `new_vols` are in `src/main/builder/simple_builder.f90`
(a row for Phase 3 only); a Phase 1 row of a lane's set-up goes where its two ends are (QSYS_RESIDENT or the part's
record, `simple_strategy3D_matcher_bench.f90` and `simple_private_exec_driver.f90` have rows), and `exec_stage1_starts`
is in `simple_commanders_solve3D.f90` (a row for Phases 1 and 3).

**Profile runs** (`scratch/keep/scripts/run_real.sh`: a copy of the frozen input of
`~/agent_runs/nightly_triage/scratch/keep/real/inputs/<set>/input.simple`, `SIMPLE_SEED=<seed> simple_exec prg=solve3D
projfile=input.simple <set keys> nparts=0`, timed with `/usr/bin/time -v`, alone, after the one-minute load fell to 1).
The planner chose `>>> RESOURCES 3x5 CPU, parts 3, admitted 3` in every stage of the three runs (15 of the 16 cores,
the master assembling). Active particles: bgal 2,756 of 5,513, TRPV1 35,504 of 35,645. Read with
`scratch/keep/tools/bench_by_stage.py` and `parts_by_stage.py` (copies extended from the plan's tool; tables beside each
run under `scratch/keep/profile/<run>/`).

| Run | Wall | Load before / at the end | Peak RSS | Final corrected FSC 0.143 |
| --- | --- | --- | --- | --- |
| bgal seed 1 | 789 s | 0.94 / 10.87 | 5.3 GB | 3.71 A |
| bgal seed 2 | 752 s | 0.90 / 10.43 | 5.3 GB | 3.71 A |
| TRPV1 seed 1 | 2,287 s | 0.86 / 11.08 | 5.3 GB | 3.89 A |

The rows of section 1 on this machine (the M5's were six parts of five threads; here three parts of five):

| Where | bgal s1, 789 s | bgal s2, 752 s | TRPV1 s1, 2,287 s |
| --- | --- | --- | --- |
| The master waits for the slowest part (per iteration the slowest part's seconds less the mean, summed) | 21.9 s | 21.2 s | 60.4 s |
| Stage 1, three starts of 20 iterations side by side on three lanes | 31.7 s | 33.0 s | 90.5 s |
| The master's assembly and postprocess (the strategy's row) | 114.0 s | 106.7 s | 110.0 s |
| A lane's pass outside the matcher's record (QSYS_RESIDENT entry to return less `match3D total time`, mean of the parts, summed) | 3.1 s | 3.0 s | 6.8 s |
| Stage starts, stages 3 to 8, in no iteration's record | 17.6 s | 18.4 s | 67.0 s |

Stage 1's starts: each start (one shared-memory refine3D on one lane) took 30 s on bgal (the matcher's part 16 s of
it) and 73-75 s on TRPV1 (54 s); the rest of stage 1 (the sigma2 seed, the noise volumes, the scoring, the adoption,
the reconstruction from the stage's poses) is about 1.5 s on bgal and 15 s on TRPV1.

By stage, each part's sampled count (`match3D sigma2 rows updated` summed over the stage, with its share of the
parts' mean) and seconds (`match3D total time` summed):

bgal seed 1:

| Stage | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | sum |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| wall (s) | 31.7 | 28.5 | 29.1 | 50.3 | 169.9 | 60.0 | 140.0 | 247.2 | 756.7 |
| iterations | 0 | 20 | 9 | 15 | 11 | 6 | 11 | 16 | 88 |
| in no iteration record (s) | 31.7 | 0.8 | 1.0 | 4.4 | 2.2 | 2.7 | 3.3 | 4.0 | 50.1 |
| assembly/postprocess (s) | 0.0 | 7.5 | 5.1 | 11.1 | 15.5 | 10.1 | 23.2 | 41.6 | 114.0 |
| part 1: sampled (of mean), seconds | - | 8960 (0.88) 13.3 s | 4032 (0.88) 17.7 s | 6720 (0.88) 25.7 s | 5300 (0.95) 126.2 s | 2887 (0.95) 38.4 s | 5300 (0.95) 95.0 s | 7715 (0.95) 170.7 s |  |
| part 2: sampled (of mean), seconds | - | 9600 (0.95) 13.3 s | 4320 (0.95) 18.6 s | 7200 (0.95) 26.3 s | 5633 (1.01) 137.1 s | 3064 (1.01) 41.3 s | 5624 (1.01) 100.6 s | 8172 (1.01) 179.7 s |  |
| part 3: sampled (of mean), seconds | - | 11820 (1.17) 15.1 s | 5319 (1.17) 20.4 s | 8865 (1.17) 29.7 s | 5776 (1.04) 137.0 s | 3163 (1.04) 41.5 s | 5785 (1.04) 101.2 s | 8417 (1.04) 180.4 s |  |
| wait for the slowest part (s) | 0.0 | 1.2 | 1.5 | 2.5 | 5.8 | 1.6 | 3.6 | 5.6 | 21.9 |
| lanes outside the matcher, mean of parts (s) | 0.0 | 0.6 | 0.2 | 0.5 | 0.5 | 0.2 | 0.4 | 0.7 | 3.1 |


bgal seed 2:

| Stage | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | sum |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| wall (s) | 33.0 | 32.0 | 40.2 | 58.2 | 181.2 | 70.7 | 115.9 | 188.6 | 719.9 |
| iterations | 0 | 20 | 11 | 15 | 11 | 7 | 9 | 12 | 85 |
| in no iteration record (s) | 33.0 | 0.9 | 1.1 | 4.8 | 2.4 | 2.8 | 3.3 | 4.0 | 52.3 |
| assembly/postprocess (s) | 0.0 | 8.2 | 7.0 | 12.3 | 16.6 | 12.0 | 19.0 | 31.7 | 106.7 |
| part 1: sampled (of mean), seconds | - | 8960 (0.88) 15.0 s | 4928 (0.88) 25.5 s | 6720 (0.88) 30.9 s | 5304 (0.95) 136.7 s | 3366 (0.95) 46.1 s | 4335 (0.95) 78.5 s | 5777 (0.95) 129.4 s |  |
| part 2: sampled (of mean), seconds | - | 9600 (0.95) 15.1 s | 5280 (0.95) 26.0 s | 7200 (0.95) 32.2 s | 5621 (1.01) 146.7 s | 3585 (1.01) 49.3 s | 4601 (1.01) 82.8 s | 6135 (1.01) 136.1 s |  |
| part 3: sampled (of mean), seconds | - | 11820 (1.17) 17.6 s | 6501 (1.17) 28.9 s | 8865 (1.17) 36.1 s | 5784 (1.04) 145.5 s | 3682 (1.04) 49.6 s | 4735 (1.04) 84.2 s | 6316 (1.04) 135.8 s |  |
| wait for the slowest part (s) | 0.0 | 1.7 | 2.1 | 3.0 | 5.5 | 1.6 | 2.7 | 4.3 | 21.2 |
| lanes outside the matcher, mean of parts (s) | 0.0 | 0.6 | 0.3 | 0.5 | 0.5 | 0.3 | 0.3 | 0.5 | 3.0 |


TRPV1 seed 1:

| Stage | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | sum |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| wall (s) | 90.5 | 55.4 | 75.3 | 163.0 | 831.2 | 247.1 | 407.6 | 348.5 | 2218.6 |
| iterations | 0 | 20 | 7 | 12 | 12 | 9 | 12 | 9 | 81 |
| in no iteration record (s) | 90.5 | 1.9 | 2.3 | 2.7 | 12.9 | 13.6 | 16.6 | 18.9 | 159.4 |
| assembly/postprocess (s) | 0.0 | 9.9 | 5.0 | 10.6 | 19.2 | 16.0 | 26.3 | 22.9 | 110.0 |
| part 1: sampled (of mean), seconds | - | 39560 (1.18) 36.9 s | 13846 (1.18) 65.5 s | 23736 (1.18) 144.3 s | 19116 (0.95) 745.5 s | 14359 (0.95) 199.3 s | 19165 (0.96) 334.6 s | 14308 (0.95) 280.2 s |  |
| part 2: sampled (of mean), seconds | - | 29420 (0.88) 30.5 s | 10297 (0.88) 56.6 s | 17652 (0.88) 124.7 s | 20691 (1.03) 772.3 s | 15494 (1.03) 206.7 s | 20661 (1.03) 348.4 s | 15489 (1.03) 293.3 s |  |
| part 3: sampled (of mean), seconds | - | 31320 (0.94) 32.5 s | 10962 (0.94) 58.5 s | 18792 (0.94) 128.7 s | 20373 (1.02) 770.7 s | 15282 (1.02) 206.4 s | 20354 (1.01) 347.3 s | 15338 (1.02) 291.8 s |  |
| wait for the slowest part (s) | 0.0 | 3.6 | 5.3 | 11.7 | 20.4 | 4.5 | 8.0 | 6.8 | 60.4 |
| lanes outside the matcher, mean of parts (s) | 0.0 | 1.6 | 0.6 | 1.0 | 1.1 | 0.8 | 1.0 | 0.8 | 6.8 |

In the sticky stages 2 to 4 the parts hold 0.88 to 1.18 of the mean, in stages 5 to 8 0.95 to 1.04, and the order
of the parts is the same in every stage of each group (on bgal part 3 is the largest throughout; on TRPV1 part 1 is
the largest of stages 2 to 4 and the smallest of 5 to 8). The parts' seconds follow their counts. With three parts the
spread is smaller than the M5's six (0.62 to 1.22) and so is the wait: 2.6 to 2.8 % of a run here.

**Identity cases** (section 6), each run twice on the base side by side, then a third time in
`scratch/keep/identity/` as the reference later phases compare with (the first two lie where the driver's clean-up
deletes binaries). All at one thread a process, `mlx=no` (this build has no MLX), fixed seed:

| Case | Command | Time a run | Base 1 against base 2 |
| --- | --- | --- | --- |
| A, distributed refine3D | `scratch/keep/scripts/id_refine3D.sh`: `refine3D refine=prob maxits=3 update_frac=0.5 nparts=2 nthr=1 mskdiam=180 pgrp=d2`, `SIMPLE_SEED=1`, from the frozen aligned start `scratch/keep/identity/inputs/aligned_bgal/` (bgal seed 1's final project and `rec_final_state01.mrc`; 2,756 active, 1,378 sampled an iteration) | 6:04-6:21 | 35 files the same, 0 differ |
| B, short distributed solve3D | `scratch/keep/scripts/id_solve3D.sh`: `solve3D nsample=500 mskdiam=180 pgrp=d2 pgrp_start=c1 nstages=3 nparts=2 nthr=1`, `SIMPLE_SEED=1`, on the frozen bgal input: stage 1's three starts on two lanes, crops 88, 128, 162; the change from stage 2 to 3 is between two distributed runs, each stage start rebuilding the spherical start-up | 6:04-6:08 (7:59 beside the others) | 148 files the same, 0 differ |
| C, the registry's simulated solve3D | `scratch/keep/scripts/id_simwf.sh`: `simple_exec test=profile target=simulated_workflow_6vxx nseeds=1 ncunits=4`, compared by `simple_exec test=identity target=simulated_workflow_6vxx` | 28:24-28:34 | 189 files the same, PASS |

A and B are compared by `scratch/keep/tools/idcmp.py` (every file of the run directory, `BENCH/` apart; the
directories' absolute paths put equal; a project file that differs is dumped segment by segment and the differing
keys named). C's size (28.5 minutes) is above the guessed 15 minutes of section 6; it is the registry's entry and has
no smaller form, so it is kept (ruling R4). A seeded selection of 1,000 bgal particles was tried first for B and
refused by solve3D (below).

Exclusions, declared here from the two base runs and not added to later (`scratch/keep/identity/exclusions.txt` and
the normalisers in `idcmp.py`): the logs (`*.log`), `time.txt`, `profile.log`; the project's `jobproc` `date` and
`time`; a PDF (the FSC plot `gs` writes) is compared by its decompressed streams without its creation and modification
dates, document ids and cross-reference stream (its drawing is the same bytes); `*_diagnostics.txt` without the lines
ending in `_seconds=` and the `>>> ... (seconds...)` blocks; `metadata.json` (the GUI's) without `timestamp`,
`starttime`, `stoptime`, `pid` and `created`. C's exclusions are the registry's own. Before the exclusions the two
B runs differed in 61 files, all of them in these fields; every map, FSC, sigma2 file, reprojection model and project
segment was already the same. The comparer was shown to fail on planted faults (a byte of an `.mrc`, another
iteration's PDF, another run's project: three DIFFs, `scratch/identity/plant_idcmp.txt`).

The master is not one thread: a distributed master takes every core of the allowance (`master_threads`), so its PCG
ran eight threads a half in A and B. It repeated byte for byte at that team; later phases run on this machine with
the same team.

**The part-count premise.** One `refine3D` iteration, `refine=prob`, `update_frac=0.5`, from the aligned bgal start,
`nthr=2`, `SIMPLE_SEED=1`, at `nparts=3` and `nparts=6` (`scratch/keep/scripts/premise.sh`; `scratch/premise/`): both
sampled the same 1,378 of 2,756 particles, and all 1,378 have the same `e1 e2 e3 x y state proj inpl`
(`scratch/keep/tools/cmp_poses.py`, `scratch/premise/premise_cmp.txt`). The comparison is not empty: every sampled
particle moved from the start (`proj` 1,378, `inpl` 1,371, shifts 1,345), no unsampled one did. The premise holds on
the base: the poses gate of Phase 2 stands as planned.

**Findings outside this plan** (recorded, not fixed here):
- `selection oritype=ptcl3D infile=<flags> prune=no` on the bgal input set every `cls2D` population and state to 0:
  `map_ptcls_state_to_cls` (`simple_sp_project_ptcl.f90`) subtracts every deselected particle from its class's
  population, including the 2,757 the input had already deselected, whose classes' populations (summing to the
  2,756 selected) no longer counted them.
  solve3D then stops (`balance=class needs selected classes`). Case B uses the whole bgal input instead.
- The registry's comment on `simulated_workflow_6vxx` gives 160 particles; it simulates 640.

**Exit items.** Both gates pass: at the start (above) and again at the exit, after this entry was written
(`scripts/check_tree.sh` 21 checks passed; `repo/build` 15 of 15, 13.5 s; `repo/build_debug` 15 of 15, 67.3 s at load
1.2 with the same budget warning; `scratch/keep/logs/{check_tree,fast_gate_release,fast_gate_debug}_phase0_exit.log`).
The identity cases repeat: A, B and C byte for byte under the declared exclusions, twice, and a third run of each in
`scratch/keep/identity` against the first. Progress holds the by-stage table of each profile run with the rows of
section 1 and the parts' counts and seconds by stage, and the premise's result (it holds). Nothing in the repository
is edited but this plan (`git status`: this file alone).

What it means, in short: on dell2 the planner runs three parts of five threads; the wait for the slowest part is
2.6 to 2.8 % of a run (the M5's six parts lose 8 %), the master's assembly and postprocess 4.8 % (TRPV1) to 14.4 %
(bgal), the stage starts outside every iteration record 2.2 to 2.9 %, a lane's pass outside the matcher under 0.5 %.
A part's seconds follow its sampled count, and the poses of a sampled particle do not depend on the part count.

### Phase 1, itemise (2026-12-28, dell2)

Paths are relative to `~/agent_runs/host_fixed_cost/`. Base `c75d54ade`; this phase's diff is against it with Phase 0's
plan edit.

**Files changed.** `src/main/strategies/parallelization/simple_refine3D_strategy.f90` (the master's rows, the run's
start and end), `src/main/commanders/simple/simple_commanders_solve3D.f90` (the stage rows),
`src/main/commanders/simple/simple_commanders_refine3D.f90` (the worker passes its set-up times to the pass),
`src/main/strategies/search/simple_strategy3D_matcher.f90`, `simple_strategy3D_matcher_setup.f90`,
`simple_strategy3D_matcher_bench.f90` (the part's rows), `src/main/builder/simple_builder.f90` (its row now Phases
1 and 3, ruling R3: `init_params_and_build_strategy3D_tbox` times its four steps for the caller that asks, the worker),
`src/utils/qsys/simple_qsys_resident_lane.f90` (the JOB's entry and exchange times, read like its allocation record),
and this plan (the builder's row). The phase-start texts are in `scratch/keep/phase1_start/`. No key, environment
variable, record family, CTest entry, log line or output file is added; every new number is a row of a record that
exists.

**The rows.**

- REFINE3D_STRATEGY (the distributed master, an iteration a record). New top-level rows `particle field write` and
  `map writer join`; the record's total now runs to the join, which ends the iteration, and `% accounted for` sums
  every disjoint top-level row (it left out the sigma2 commit before). Split rows (nested): of `matcher/scheduler`
  the `parts wait`, the `merges` (readouts, documents, the sigma2 anchor's report), the `states write`, the `heat
  maps`; of `assembly/postprocess` the `volumes` (the PCG master or the lanes, as REC_ASSEMBLE itemises), the
  `exchange finish`, the `map registration` with the `FSC plot` in it, the `resolution fields`, the `convergence
  report`, the `matching limit`. A run's first record holds `RUN START TIMINGS`: parameters and the project read,
  the plan and survey, the partition, the halves check, the references (start or continuation, sigma2, the shift
  state), the spherical start-up and whether it rebuilt, the total of `distr_initialize`. Its last record holds `RUN
  END TIMINGS`: the trailing store, the assembly lanes' close, the project write, the lanes' rest; that record is
  written at the run's cleanup instead of after the last iteration, so that it can hold them.
- SOLVE3D (a run a record): `PARTICLE STAGE STEPS`, per stage the command line (with the sticky subset), the refine3D
  run, the stage volumes, states and symmetry, the project reads, the display reprojections, the GUI; stage 1 with
  starts the starts' set-up, the starts' runs (side by side, each in its own folder's records), scoring and adoption,
  the stage volumes, the reconstruction from the stage's poses, the low-pass volume, the folders.
- REFINE3D_BENCH_PART (a part's pass): `startup halves check`, `startup sample`, `startup batches` nested in
  `startup/setup` (in a stage-1 start too); `BEFORE THE PASS` for a distributed part: the JOB's exchange adoption and
  command line (from the lane's entry and adoption times), the worker's parameters, project read, general toolbox and
  3D toolbox.

**Decisions taken under delegation.**

- The plan asks for the next run's initialisation and the spherical start-up in solve3D's record. solve3D runs
  refine3D in process through the commander's `execute(cline)`, and the only way back is the command line, which may
  carry no new key (section 2.5). So the run's start and end are rows of that run's own REFINE3D_STRATEGY records
  (its first and last), and solve3D's record holds the steps solve3D makes itself; the stage's `refine3D run` row is
  the sum of the run's start, its iterations and its end (the reader checks it).
- A lane's teardown comes after the part's record is written, and QSYS_RESIDENT, which holds the pass's two ends, is
  filled from the lane's DONE frame. One more stamp there is a change of the frame's protocol, out of proportion to
  what Phase 0 measured (a lane's whole time outside the matcher 0.3 to 0.4 % of a run). The teardown is therefore
  the remainder of QSYS_RESIDENT's `entry_ns`..`return_ns` after the part's `BEFORE THE PASS` rows and its `match3D
  total time`, and is listed as such.

**Builds and gates** (after the last code edit and the declaration formatter on every touched `.f90`):
`repo/build` Release, 0 warnings, fast gate 15 of 15 (`scratch/keep/logs/p1_release_1.*`); `repo/build_debug`
Debug, 0 warnings, fast gate 15 of 15 (70.3 s against the 60 s budget, the warning the base shows too;
`scratch/keep/logs/p1_debug_1.*`); `check_tree` passed in both and again after this entry.

**Identity** (section 6's cases against the base's references in `scratch/keep/identity/`, exclusions as declared in
Phase 0): A `A_ph1_1` against `A_keep0` 35 files the same, 0 differ; B `B_ph1_1` against `B_keep0` 148 the same,
0 differ; C `test=identity target=simulated_workflow_6vxx` `C_ph1_1` against `C_keep0` 189 the same, PASS
(`scratch/keep/identity/{A,B}_ph1_1_idcmp.txt`, `C_ph1_1_identity.log`).

**Profile runs** (Phase 1's build, timed alone, `scratch/keep/scripts/run_real.sh`; layout `3x5 CPU, parts 3` as in
Phase 0): bgal seed 1 781 s (load 0.92 before, 10.69 at the end; Phase 0 789 s), TRPV1 seed 1 2,277 s (0.87 before,
12.85 at the end; Phase 0 2,287 s). Read by `scratch/keep/tools/rows_by_stage.py` and `host_items.py`; tables in
`scratch/keep/profile/p1_*/rows_by_stage.txt` and `scratch/keep/profile/p1_host_items{,_all}.md`.

**The 95 % rule** (section 6, guessed; named = solve3D's stage steps, the refine3D run's start and end rows and every
iteration's top-level rows; stage 1 its solve3D rows):

| Stage | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal s1: wall (s) | 32.6 | 28.1 | 29.3 | 49.9 | 166.1 | 57.5 | 138.7 | 246.9 |
| bgal s1: named | 100.0 % | 99.8 % | 99.9 % | 99.9 % | 100.0 % | 99.9 % | 100.0 % | 100.0 % |
| TRPV1 s1: wall (s) | 79.7 | 55.7 | 75.6 | 163.6 | 829.9 | 247.1 | 408.2 | 348.4 |
| TRPV1 s1: named | 100.0 % | 99.7 % | 99.9 % | 99.9 % | 100.0 % | 100.0 % | 100.0 % | 100.0 % |

What no row names is at most 0.2 s a stage: the few statements between rows (the iteration's start-up bookkeeping,
the sticky subset's flag, the memory reports). In Phase 0 the iterations' records left 0.8 to 18.9 s a stage
unnamed and all of stage 1.

**Ranked list: every item at or above 1 % of a run** (decision 5; the rows summed over the run; a part's rows are the
mean over the parts, a stage-1 start's the mean over the starts, which run side by side):

| Item | Where | bgal s1 (s) | share | TRPV1 s1 (s) | share |
| --- | --- | --- | --- | --- | --- |
| search: table fill | a part, mean of the parts | 321.3 | 41.13 % | 1358.5 | 59.66 % |
| search: assignment | a part, mean of the parts | 65.7 | 8.41 % | 208.5 | 9.16 % |
| part: partial reconstruction | a part, mean of the parts | 55.1 | 7.05 % | 142.2 | 6.24 % |
| reprojection model: projection | master, an iteration | 31.9 | 4.08 % | 30.1 | 1.32 % |
| stage 1: the starts side by side (wall) | stage 1 | 31.3 | 4.00 % | 75.1 | 3.30 % |
| volume assembly: base solve | master, assembly step | 28.3 | 3.62 % | 25.2 | 1.11 % |
| part: reference preparation | a part, mean of the parts | 28.0 | 3.59 % | 24.9 | 1.09 % |
| volume assembly: operator finalize | master, assembly step | 25.3 | 3.23 % | 22.7 | 0.99 % |
| run start: spherical start-up | stage change | 13.6 | 1.75 % | 66.7 | 2.93 % |
| volume assembly: nonuniform filter | master, assembly step | 22.2 | 2.84 % | 18.8 | 0.82 % |
| wait for the slowest part | master, in the wait | 21.8 | 2.79 % | 63.6 | 2.79 % |
| stage-1 start: the part (matcher) | stage 1, mean of the starts | 16.7 | 2.13 % | 53.9 | 2.37 % |
| part: particle preparation | a part, mean of the parts | 14.6 | 1.87 % | 37.2 | 1.64 % |
| stage-1 start: assembly/postprocess | stage 1, mean of the starts | 12.0 | 1.54 % | 16.4 | 0.72 % |
| search: orientation search | a part, mean of the parts | 11.5 | 1.47 % | 34.1 | 1.50 % |
| volume assembly: ml solve | master, assembly step | 9.6 | 1.23 % | 8.3 | 0.36 % |
| reprojection model: pad and transform | master, an iteration | 8.0 | 1.03 % | 6.7 | 0.29 % |
| final reconstruction | solve3D, after the stages | 31.9 | 4.08 % | 68.1 | 2.99 % |

Outside this plan (section 4) are the search (table fill, assignment, orientation search), a part's particle and
reference preparation, the search and preparation inside a stage-1 start, and the final reconstruction. A part's
partial reconstruction scales with its sampled particles and is no fixed cost. In the plan's reach and at or above 1 %
remain: the volume assembly's solves and NU filter (by REC_ASSEMBLE's rows, about 11 % of a bgal run and 3.3 % of a
TRPV1 run in all), the reprojection model (its projection and its padding and transform, 5.1 % and 1.6 %), the
spherical start-up at each stage start (1.75 % and 2.93 %: it rebuilt at every stage start of both runs, the
cropped box changing each time), stage 1's three starts side by side (4.0 % and 3.3 %, of which each start's own
assembly 1.54 % and 0.72 %), and the wait for the slowest part (2.79 % and 2.79 %, Phase 2's).

The plan's candidates from the reading measure below 1 % on dell2 (bgal / TRPV1): the FSC plot with its EPS and
`gs` 0.47 % / 0.15 % (3.7 / 3.4 s a run; `gs` is not on the M5); the resolution fields 0.01 / 0.02 %; the
convergence report 0.13 / 0.23 %; the map registration less the plot 0.04 / 0.01 %; a lane's pass around the
matcher about 0.40 / 0.30 % in all (the general toolbox with its three unused volumes 0.24 / 0.08 %, the project
read 0.07 / 0.16 %, parameters, command line and exchange 0.03 / 0.01 %, the teardown 0.06 / 0.05 %); a stage-1
start's halves check 0.05 / 0.58 s a start and its draw 0.01 / 0.07 s; at a stage change the project write 0.01 %,
the lanes' rest 0.02 / 0.01 %, the project reads, display reprojections and stage volumes together 0.03 / 0.01 %,
the next run's parameters and project read 0.01 %. By decision 5 none of them is taken in Phase 3 on these
numbers; the M5 block, where the search is a tenth of the run, may rank them otherwise (ruling R9: not this run's).

**Exit items.** The 95 % rule holds on bgal seed 1 and TRPV1 seed 1 (every stage 99.7 % or more). The identity cases
are byte for byte the base's. Both gates pass. The ranked list is above.

What it means, in short: every second of a solve3D stage now sits in a row. On dell2 the host's fixed costs the plan
read from the source are each well under 1 % of a run; what is large is numeric work done every iteration (the
volume assembly, the reprojection model), the spherical start-up at each stage start, and the wait for the slowest
part.

### Phase 2, the cut follows the sample (2026-12-28, dell2)

Paths are relative to `~/agent_runs/host_fixed_cost/`. The phase-start texts are in `scratch/keep/phase2_start/`.

**Files changed.** `src/utils/qsys/simple_qsys_env.f90`: the method `cut_parts(l_mask)` writes
`split_nobjs_active(l_mask, nparts)` into `parts(:,:)` in place, so the controller, which holds the table by pointer
and reads `fromp`/`top` at dispatch, sends the new ranges.
`src/main/strategies/parallelization/simple_refine3D_strategy.f90`: `draw_iteration_sample` returns, in the probabilistic modes, the rows of the drawn
sample that have a state, found with the parts' own rule (`sample4update_reprod` over all rows); the distributed
master calls `cut_parts` with it right after the draw, once an iteration, before the parts' first pass (the
continuous follow-up keeps the ranges, as sigma2's pending records require). `src/utils/qsys/simple_qsys_env_tester.f90`:
`test_cut_parts`. `AI_notes/policies/3D/refine3D_policy.md` (the split and the empty partition) and
`AI_notes/policies/3D/solve3D_addon_policy.md` (section 9): the sentences on the split. No key; the cut is the default
(ruling R7: whether it stays so is the maintainer's at the read).

**Decision 2, as read.** Contract 2.4 (fixed) names the classic modes among the runs whose master draws no sample and
that keep today's cut and bytes. In the code a classic mode with a fractional update does draw in the master
(`master_draws_sample3D` and `sample_ptcls4iter3D`). To keep the contract, the cut follows the draw in the
probabilistic modes only (every solve3D stage); a classic mode keeps the run's first cut and its bytes.

**What is sized from the ranges** (re-read at the stage's start as the plan asks): the planner and the admission size
a part as `ceil(update_frac * nactive / nparts)` (`updated_ptcls` in `simple_refine3D_demand.f90`), the even share of
the sample, which the cut makes true (before it a part held up to 1.18 of it); a part's memory estimate and batches
come from its own sample at its pass; `qsys_env%new`'s `job_time` for cluster queues comes from the largest active
share, an upper bound of the largest sampled share; the kept spectra are keyed by particle. None needed a change.

**The tester and its plant.** `test_cut_parts` (in `unit_parallel suite=qsys_environment`, part of the fast gate):
60 rows, 50 active, a sample of 26 crowded to the end; the run's first cut gives the parts 4, 6 and 16 of it, the
cut 9, 9 and 8, the ranges the sample-balanced split, contiguous, disjoint and complete; the controller dispatches
every part with its new `fromp` and `top`; the same sample again gives the same ranges. The suite passes 92 of 92 in
Release and Debug (`scratch/unit_p2/qsys_env_suite{,_debug}.log`). The plant
(`scratch/keep/plants/p2_realloc/plant.patch`: the new table moved in by `move_alloc` instead of written in place)
fails the six dispatch checks, 6 of 92 (`scratch/keep/plants/p2_realloc/plant_suite.log`).

**Counts** (section 6: in every iteration where the master drew, the parts' sampled counts differ by one at most;
`scratch/keep/tools/cut_check.py`, tables `scratch/keep/profile/p{1,2}_*/cut_check.txt`):

| Run | Iterations | Largest spread of an iteration's counts before (Phase 1) | after |
| --- | --- | --- | --- |
| TRPV1 seed 1 (3 parts) | 81 before, 86 after | 507 | 1, in every iteration |
| bgal seed 1 (3 parts) | 88 before, 85 after | 143 | 1, in every iteration |
| one iteration at six parts (aligned bgal start, `nthr=2`) | 1 | 225 to 240 (base) | 229 to 230 |

**Poses** (section 6): one `refine=prob` iteration from the aligned bgal start at six parts, `nthr=2`, seed 1, base
(`scratch/keep/premise/P6`, Phase 0's premise run) against the cut (`scratch/keep/p2runs/P6c`): the same 1,378
particles sampled, all 1,378 with the same `e1 e2 e3 x y state proj inpl` (`scratch/keep/p2runs/P6c/poses_vs_base_P6.txt`).

**Seed smoke** (bgal seeds 1 to 3, paired with the base; bound frozen after the base runs and before any candidate:
a candidate is diagnosed below corrected FSC 0.143 shell 74, two shells under the poorest base run): no run failed.

| Seed | base: wall, corrected FSC 0.143 shell (A) | cut: wall, shell (A) |
| --- | --- | --- |
| 1 | 789 s, 88 (3.71) | 734 s, 89 (3.67) |
| 2 | 752 s, 88 (3.71) | 747 s, 88 (3.71) |
| 3 | untimed, 76 (4.29) | 787 s, 80 (4.08) |

TRPV1 seed 1 ends at shell 82 (3.80 A) against 80 (3.89 A) on the base and in Phase 1.

**Contract 2.4.** The registry's simulated solve3D (shared memory, case C) on Phase 2's build against the base: 189
files the same, PASS (`scratch/keep/identity/C_ph2_1_identity.log`). Classic modes keep their first cut by
construction (the cut is called in the probabilistic modes only).

**The wait for the slowest part, before and after** (timed alone; before is Phase 1's run, identical in results to
the base; per iteration the slowest part's `match3D total time` less the parts' mean):

| Run | Wall | Iterations | Wait, run | Wait an iteration, stages 2-4 | stages 5-8 |
| --- | --- | --- | --- | --- | --- |
| TRPV1 s1 before (Phase 1) | 2,277 s | 81 | 63.6 s | 0.57 s | 0.99 s |
| TRPV1 s1 after | 2,399 s | 86 | 33.2 s | 0.10 s | 0.62 s |
| bgal s1 before (Phase 1) | 781 s | 88 | 21.8 s | 0.12 s | 0.37 s |
| bgal s1 after | 734 s | 85 | 14.5 s | 0.06 s | 0.32 s |

The wait falls by half; what is left in stages 5 to 8 comes from the parts' speeds (three lanes of five threads on
three kinds of core), not from their counts. The walls move with the number of iterations, which the results decide:
TRPV1 ran 5 more (stages 6 and 8 ended after 12 iterations instead of 9), bgal 3 fewer. Per iteration, TRPV1's
sticky stages 2 to 4 took 8 to 16 % less (2.31, 8.84, 12.3 s against 2.69, 10.49, 13.4 s) and stages 5 to 8 the same
within 1 %. bgal's passes were slower in every stage (table fill +23 to 29 % in stages 2 to 4), but for the same
work: the first pass of stage 2, which starts from the same state in both runs, scored the same 680,004 references
in 3.30 thread-seconds before and 4.35 after, on all three parts alike, and the master's model, which the cut does not
touch, was 4 to 6 % slower too. That run followed the 40-minute TRPV1 run at once; the machine's state, not the cut,
is the difference. A number judges only its own block (ruling R5).

**Reading** (the kept spectra of a particle that changes part are read again; parts' records, per iteration):

| Run | stages 2-4: buffer fill, spectra made, kept | stages 5-8: buffer fill, spectra made, kept |
| --- | --- | --- |
| TRPV1 s1 before | 0.032 s, 656, 4,359 | 0.201 s, 3,923, 1,092 |
| TRPV1 s1 after | 0.027 s, 657, 4,358 | 0.202 s, 3,922, 1,093 |
| bgal s1 before | 0.008 s, 155, 1,364 | 0.044 s, 847, 672 |
| bgal s1 after | 0.008 s, 144, 1,375 | 0.050 s, 874, 645 |

In the sticky stages the sample repeats and so do the ranges; in the free stages the sample is new every iteration
and the boundaries move little, so a particle drawn again stays in its part about as often as before. The reading
does not grow.

**Determinism.** Cases A and B twice on Phase 2's build: each pair byte for byte (35 and 148 files;
`scratch/keep/identity/{A,B}_ph2_repeat_idcmp.txt`). Against the base they differ from the first iteration's maps on
(A: 24 files, B: 28), as section 2.2 allows. `A_ph2_0` and `B_ph2_0` are Phase 3's identity references; C's stays
`C_keep0`.

**Builds and gates** (after the last code edit, the formatter on every touched `.f90`): `repo/build` Release, 0
warnings, fast gate 15 of 15 (`scratch/keep/logs/p2_release_1.*`); `repo/build_debug` Debug, 0 warnings, fast gate
15 of 15 (77.3 s against the 60 s budget, the base's warning; `scratch/keep/logs/p2_debug_1.*`); `check_tree` passed
in both and again after this entry.

**Exit items.** The tester's new case with its plant: above. The counts: TRPV1 seed 1 and one iteration at six
parts, spread at most 1 in every iteration. The poses: identical. The seed smoke: passed. Both gates: pass. The
policies' sentences on the split: `refine3D_policy.md` and `solve3D_addon_policy.md` brought up to date. The wait
before and after: above.

What it means, in short: the parts now search an even share of each iteration's sample, the sampled poses are those
of the base, and the wait for the slowest part halves. On dell2's three parts the wait was under 3 % of a run, so the
gain is of that size; on the M5's six parts, where the wait was 8 %, it should matter more (not measured here,
ruling R9).

### Phase 3, the fixed costs and the close (2026-12-28, dell2)

Paths are relative to `~/agent_runs/host_fixed_cost/`. Identity references for this phase: `A_ph2_0` and `B_ph2_0`
(Phase 2's tree, which changed their results) and `C_keep0` (shared memory, unchanged since Phase 0).

**The order, fixed from Phase 1's list** (decisions 3 and 5: the items in the order of their measured seconds, an
item taken only at 1 % or more of a profile run on either set). Phase 1's list holds, at or above 1 %:

| Item (Phase 1's rows, bgal s1 / TRPV1 s1) | Owner | A change of the plan's kinds? |
| --- | --- | --- |
| the search (table fill 41/60 %, assignment 8/9 %, orientation search 1.5/1.5 %) | `search/` | no: section 4 |
| a part's partial reconstruction 7.1/6.2 %, reference and particle preparation 3.6/1.1 and 1.9/1.6 % | the matcher | no: per particle; the preparations are section 4 |
| the final reconstruction 4.1/3.0 % | `simple_final_rec.f90` | no: section 4 |
| the reprojection model: projection 4.1/1.3 %, padding and transform 1.0/0.3 % | `simple_matcher_refvol_utils.f90` | no: each iteration projects that iteration's maps |
| the volume assembly: base solve 3.6/1.1, operator finalize 3.2/1.0, NU filter 2.8/0.8, ml solve 1.2/0.4 % | the PCG master | no: each iteration solves that iteration's sums |
| the spherical start-up at a stage's start 1.75/2.93 % | `ensure_spherical_startup` | see below |
| stage 1's starts side by side 4.0/3.3 % (a start's assembly 1.5/0.7 %) | `simple_refine3D_starts.f90`, the starts' own iterations | no: each start's numerics |
| the wait for the slowest part 2.8/2.8 % | Phase 2 | done there |

The spherical start-up, the one stage-change item at or above 1 %, rebuilds at every stage start because the cropped
box changes every stage (the `RUN START` rows: rebuilt at all seven stage starts of both runs). It writes only the
stage's starting curve (`fsc_state0N.bin` with its certificate, registered in `out`); the stage's first iteration
uses it for the band, the filter and the blend in the gold-standard stages and for the insertion cone in the stages
with a low-pass limit, and nothing on disk equals it (another box, all rows, a cold solve on the sphere). Skipping or
deriving it changes results in some stages and always the files and log lines a run leaves (contract 2.6): it is a
design question, left open.

Within the numerical items, two readers of the source looked for work whose inputs do not change within a stage but
which is redone every iteration. They found such work, each piece small on dell2: the NU filter's smoothing norms
(about 0.03 s an iteration, NU stages only), the padded FFT work image made and zeroed again each half and iteration
(0.01 to 0.02 s), the reprojection model's padding buffers zeroed twice (a third of a 1.0 / 0.3 % row at most), the
host projection's Kaiser-Bessel weights computed for the even and the odd half alike (15 to 25 % of its row by
estimate, on the M5's GPU route not host work), deapodization tables, the sphere window and the cFAR cone geometry (a
few ms each). The master's objects are made and killed every call, so keeping any of these is new state across
iterations; each is under 1 % of a run.

**Decision (decisions 3 and 5).** No item is taken: every item in reach at or above 1 % is numerical work on the
iteration's own data or the start-up curve, which no change of the plan's kinds (keep over a stage, do once, take a
plot or a write off the master's path) leaves byte for byte; every fixed cost the plan read from the source is under
1 % of both runs (Phase 1's list). The time from the launch at the decision: 6.5 hours (ruling R8 not reached).

**Review fixes.** An independent read of the run's code diff found no defect that changes a result, and these smaller
ones, fixed here: the shared-memory strategy record printed the distributed master's `particle field write` and
`map writer join` rows as zeros (now distributed only); `draw_iteration_sample`'s header had four lines; its mask
took the impure `included()` as an operand of `.and.` (now a local array); the matcher exported a behaviourless
record (`pass_setup_times`) outside `src/defs` (now the worker passes an array of six seconds, as the builder returns
four); the tester's case compared the ranges with the routine they come from (removed) and read the controller's
pointer through a `qenv` without `target` (added). Kept as it is: the last record of a run, written at its cleanup,
reads the memory context after the run's end. Files: `simple_refine3D_strategy.f90`, `simple_strategy3D_matcher.f90`,
`simple_strategy3D_matcher_bench.f90`, `simple_commanders_refine3D.f90`, `simple_qsys_env_tester.f90` (the qsys_env
row now has Phase 3, ruling R3). The phase-start texts are in `scratch/keep/phase3_start/`, taken from the driver's
snapshot of the phase's start: the policies and this plan were edited before they were saved, and the snapshot holds
them as they were.

**The close.**

- Policies of the changed steps: `AI_notes/policies/3D/refine3D_policy.md` section 11.1 (the strategy record's rows,
  its `% accounted for`, the run's start and end and the last record written at cleanup; a part's start-up split and
  `BEFORE THE PASS`) and `AI_notes/policies/3D/solve3D_policy.md` section 10 (the stage steps). Phase 2 updated the
  split's sentences in `refine3D_policy.md` and `solve3D_addon_policy.md`. `resources_policy.md`: no demand term
  changed. The repository's bench reader `scripts/tools/plot_refine3d_bench.py` reads the new records (rc 0 on base,
  Phase 1 and Phase 2 BENCH; `scratch/plotcheck/`).
- Builds and gates at the exit, after the review fixes: `repo/build` Release, 0 warnings, fast gate 15 of 15
  (`scratch/keep/logs/p3_release_fix.*`); `repo/build_debug` Debug, 0 warnings, fast gate 15 of 15 (84.9 s under
  the identity runs' load, the base's budget warning; `scratch/keep/logs/p3_debug_fix.*`); `check_tree` passed in
  both (with the untracked report noted as a warning) and after this entry. Before the fixes the same held
  (`scratch/keep/logs/p3_{release,debug}_exit.*`).
- Unit suites of the touched areas, Release, after the fixes (`scratch/units_p3/release_fix/`): `unit_parallel`
  1,896 (the tester's removed assertion), `unit_ipc` 387, `unit_pftc_align2D3D` 9,812, `unit_cart_align3D` 1,769,
  `unit_reconstruction` 3,165, `unit_core` 1,283, `unit_project` 3,527 assertions, all passed (before the fixes the
  same, with 1,897; `scratch/units_p3/release/`).
  `simple_exec test=units` stops before any suite on the base and on this tree alike: "too many unit sub-suites; raise
  MAX_SUITES: 200" (`simple_commanders_test_class.f90`; a base defect outside the file table,
  `scratch/units_p3/base/units_base.log`).
- Identity of Phase 3 (the gate no ruling waives) on the final tree against Phase 2's references: A `A_ph3_2` 35
  files and B `B_ph3_2` 148 files the same as `A_ph2_0` and `B_ph2_0`; C `C_ph3_2` against `C_keep0`: 189 files the
  same, PASS (`scratch/keep/identity/{A,B}_ph3_2_idcmp.txt`, `C_ph3_2_identity.log`).
- The closing block (ruling R5: once, at the close). The results of the code did not change after Phase 2 (the
  review fixes change BENCH rows only; the identity cases below), so Phase 2's runs of bgal seeds 1 to 3 and TRPV1
  seed 1, timed alone on `repo/build`, are the block's; streptavidin seed 1 ran at the close, before the review
  fixes. The base side is Phase 0's profile (bgal 1 and 2, TRPV1 1) and, at the close, base bgal seed 3 timed (its
  Phase 2 run was untimed; same shell) and base streptavidin seed 1. All timed alone after the load fell to 1
  (`scratch/keep/profile/<run>/`; tables `cut_check.txt`, `bench_by_stage.txt`):

| Set, seed | base: wall, iterations, wait, spread | final: wall, iterations, wait, spread | corrected FSC 0.143, base / final (direct) |
| --- | --- | --- | --- |
| bgal 1 | 789 s, 88, 21.9 s, 143 | 734 s, 85, 14.5 s, 1 | 88 (3.71 A) / 89 (3.67 A); direct 82 / 81 |
| bgal 2 | 752 s, 85, 21.2 s, 143 | 747 s, 87, 14.3 s, 1 | 88 (3.71 A) / 88 (3.71 A); 83 / 81 |
| bgal 3 | 711 s, 83, 21.5 s, 143 | 787 s, 88, 14.3 s, 1 | 76 (4.29 A) / 80 (4.08 A); 70 / 71 |
| TRPV1 1 | 2,287 s, 81, 60.4 s, 507 | 2,399 s, 86, 33.2 s, 1 | 80 (3.89 A) / 82 (3.80 A); 76 / 76 |
| streptavidin 1 | 1,119 s, 78, 18.6 s, 84 | 1,120 s, 82, 18.6 s, 0 | 50 (2.74 A) / 50 (2.74 A); 44 / 45 |

  Every final run ends at the base's corrected shell or finer; the direct shells are within two of the base's. The spread of an iteration's sampled counts falls to 0 or 1
  everywhere; the wait falls by a third to a half on bgal and TRPV1 and not on streptavidin, whose parts were close
  already (spread 84). The walls follow the iteration counts (bgal seed 3 five more, TRPV1 five more, streptavidin
  four more) and dell2's run-to-run variation (Phase 2's progress). Reported, not gated: the final maps and FSC
  files of every run are in `scratch/keep/profile/<run>/1_solve3D/` (`rec_final_state01{,_pproc}.mrc`,
  `fsc_state01.bin`).
- The report: `AI_notes/notes/planned/host_fixed_cost_report.md`.

**Exit items.** Both gates: pass. The unit suites: pass (`test=units` blocked on the base by its own limit; the
suites run one by one). The closing block: run and tabulated against Phase 0 above. The report: written.
`scripts/check_tree.sh`: passes.

What it means, in short: on dell2 nothing in the host's fixed costs reaches 1 % of a run; the run leaves rows that
name every second of a stage, and a cut of the parts that evens their samples and halves the wait for the slowest
part where the samples were uneven. Whether the cut stays, and whether any fixed cost matters on the M5's GPU route,
is the M5 block's to show.
