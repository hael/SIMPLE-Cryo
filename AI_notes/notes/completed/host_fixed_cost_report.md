# The host's work between the searches: report of the run

Run `host_fixed_cost`, unattended on dell2 (Intel Core Ultra 7 366H, 16 cores of three kinds, 61 GB, no GPU),
2026-12-28. Base: the copy's HEAD `c75d54ade` (code of `fafbaf592`). Plan: `host_fixed_cost.md` beside this report;
its Progress section holds every number below with its log path. The diffs per phase are in
`~/agent_runs/host_fixed_cost/review/phase_N.diff`; paths below are relative to `~/agent_runs/host_fixed_cost/`.

## 1. What was learned

1. **On dell2 the host's fixed costs are small.** With the planner's layout (three parts of five threads, the CPU
   route) every fixed cost the plan read from the source is well under 1 % of a run on bgal and on TRPV1: the FSC
   plot with its EPS and `gs` 0.47 / 0.15 %, the convergence report 0.13 / 0.23 %, a lane's pass around the matcher
   (parameters, project read, toolboxes with their three unused volumes, teardown) 0.40 / 0.30 %, a stage-1 start's
   halves check and draw under 0.6 s a start, the project writes and reads at a stage change under 0.05 %. What is
   not the search is mostly numerical work on each iteration's data: the PCG volume assembly (11 % of a bgal run,
   3.3 % of TRPV1), the reprojection model (5.1 / 1.6 % in its projection and transform), a part's partial
   reconstruction (7 / 6 %), and the spherical start-up at every stage start (1.75 / 2.93 %).
2. **Every second of a solve3D stage now has a row.** At least 99.7 % of every stage's wall is in named rows of the
   records that existed (Phase 0's iteration records left 0.8 to 18.9 s a stage unnamed, and all of stage 1).
3. **The parts' samples were uneven; the cut makes them even.** Before, an iteration's parts differed by up to 507
   sampled particles on TRPV1 (143 on bgal), the same parts largest throughout the sticky stages 2 to 4. After the
   cut every iteration's parts differ by at most one. The wait for the slowest part falls by a third to a half (TRPV1
   63.6 to 33.2 s, bgal 21.8 to 14.5 s); what remains comes from the lanes' speeds on three kinds of core. A sampled
   particle's pose after one iteration is the base's (tested at three and at six parts: every draw is keyed on the
   particle), and the kept spectra are not read more often.
4. **dell2's timings are noisy beyond what the counts change.** The same work (680,004 scored references) took 32 %
   more thread-seconds in a run that followed a 40-minute run at full load; the master's model, untouched by any
   change, was slower in the same run. The walls follow the number of iterations, which the cut's rounding changes
   (TRPV1 five more, streptavidin four more, bgal from three fewer to five more). A wall judges only its own block.
5. **The spherical start-up rebuilds at every stage start** (the cropped box changes every stage) and serves only
   the stage's first iteration: the band, the filter and the blend in the gold-standard stages, the insertion cone
   in the stages with a low-pass limit. It cannot be skipped without changing results in some stages and always the
   files and log lines a run leaves.
6. **Stage-constant work recomputed every iteration exists, each piece small** (from the reading, under 0.5 % each
   on dell2): the NU filter's smoothing norms, the padded FFT buffers made and zeroed twice, the host projection's
   Kaiser-Bessel weights computed for the even and the odd half alike, the lane's three unused volumes.

## 2. What changed, phase by phase

- **Phase 0** (`review/phase_0.diff`; 1 file): the plan's Progress (base, builds, the profile by stage, the identity
  cases and their exclusions, the part-count premise) and one sentence in section 6 (ruling R4).
- **Phase 1** (`review/phase_1.diff`; 8 Fortran files, the plan): timer rows in records that exist. REFINE3D_STRATEGY:
  the scheduler's and the assembly's steps, the particle field write, the map writer's join, the run's start (with
  the spherical start-up and whether it rebuilt) in its first record and its end in its last. SOLVE3D: every
  stage's steps and stage 1's starts. A part's record: the start-up's halves check, sample and batches, and the
  lane's set-up (exchange, command line, parameters, project read, the two toolboxes). Files:
  `simple_refine3D_strategy.f90`, `simple_commanders_solve3D.f90`, `simple_commanders_refine3D.f90`,
  `simple_strategy3D_matcher{,_setup,_bench}.f90`, `simple_builder.f90`, `simple_qsys_resident_lane.f90`.
- **Phase 2** (`review/phase_2.diff`; 3 Fortran files, 2 policies, the plan): `qsys_env%cut_parts`, one call in the
  distributed refine3D master after its draw, a tester case; `refine3D_policy.md` and `solve3D_addon_policy.md` on
  the split.
- **Phase 3** (`review/phase_3.diff`; 5 Fortran files, 2 policies, the plan, this report): no item of the plan's
  kinds (decision below). Fixes of an independent review of the run's code, none changing a result: the shared-memory
  record prints no distributed rows, a header shortened, an impure function out of an `.and.`, the worker's set-up
  seconds passed as an array instead of an exported record, the tester's self-referential assertion removed and its
  `target` added. The policies of the changed records (`refine3D_policy.md` section 11.1, `solve3D_policy.md`
  section 10).

## 3. Decisions taken under delegation

| Decision | Reason | Where |
| --- | --- | --- |
| Identity cases A (distributed refine3D, `refine=prob`, 3 iterations), B (short distributed solve3D, 3 stages) and C (`simulated_workflow_6vxx` by `test=identity`), with declared exclusions (logs, PDF dates, `_seconds=` lines, GUI time stamps) | the plan leaves the cases to Phase 0 | Progress, Phase 0 |
| Case C kept at 28.5 min, above the guessed 15 | it is the registry's entry; ruling R4 | Progress, Phase 0; section 6 |
| A refine3D run's start and end are rows of its own first and last strategy records, not of solve3D's | solve3D runs refine3D through `execute(cline)` and has no other way back; no new key | Progress, Phase 1 |
| The run's last strategy record is written at cleanup | so that it can hold the run's end | Progress, Phase 1 |
| `% accounted for` of the strategy record sums every disjoint top-level row, the sigma2 commit included | it left the commit out | Progress, Phase 1 |
| A lane's teardown is the remainder of QSYS_RESIDENT's entry to return | a timer would need a change of the lanes' DONE frame for 0.06 % of a run | Progress, Phase 1 |
| The builder's row gets Phase 1 | `init_params_and_build_strategy3D_tbox` times its four steps for the worker; ruling R3 | file table; Progress, Phase 1 |
| The cut follows the draw in the probabilistic modes only (decision 2 as read) | contract 2.4 names the classic modes among the runs that keep today's cut and bytes, though in the code a fractional classic mode draws in the master | Progress, Phase 2 |
| The seed smoke's bound: corrected FSC 0.143 shell 74 | two shells under the poorest base run, frozen before any candidate | Progress, Phase 2 |
| No item taken in Phase 3 | decisions 3 and 5: the in-reach items at or above 1 % are numerical work on each iteration's data or the start-up curve; the fixed costs are under 1 % | Progress, Phase 3 |
| The review's small findings fixed in Phase 3; the last record's memory context read at cleanup kept | rules of the Fortran policy and readers' clarity; the kept one touches BENCH only | Progress, Phase 3 |
| The closing block's bgal and TRPV1 runs are Phase 2's | the results did not change after Phase 2 (identity A, B, C); ruling R5 (light measurement) | Progress, Phase 3 |

## 4. Deviations from the plan

- The plan's Phase 1 puts the next run's initialisation and the spherical start-up in solve3D's record; they are in
  the refine3D run's own record (above).
- The lane's teardown is a remainder, not a timer.
- Classic modes keep their first cut (contract 2.4 over decision 2's wording).
- Phase 3 took no fixed-cost item: the plan's candidates from the reading measured under 1 % on dell2. Its code
  changes are the review's fixes.
- Phase 3's policies and plan were edited before their phase-start texts were saved; the texts were taken from the
  driver's snapshot of the phase's start, which holds them exactly.
- Expected effects that did not arise on dell2: the wait for the slowest part was 2.6 to 2.8 % of a run (the M5's six
  parts lost 8 %), and the cut gains nothing per iteration in the free stages 5 to 8, where the parts were within 5 %
  of each other already.
- Files outside the file table: none. `simple_builder.f90` got Phase 1 in its row before its edit,
  `simple_qsys_env.f90` (its tester) Phase 3 before the review's fix.

## 5. Evidence against the baseline

- **Gates**: Release and Debug, each with the fast gate (15 of 15) and `check_tree`, at the start of the run and at
  the exit of every phase; 0 compiler warnings (the six linker `DT_TEXTREL` notes are the base's). The Debug gate
  runs over its 60 s budget, as on the base (a warning).
- **Unit suites** at the close, Release, on the final tree: `unit_parallel`, `unit_ipc`, `unit_pftc_align2D3D`,
  `unit_cart_align3D`, `unit_reconstruction`, `unit_core`, `unit_project`, 21,839 assertions, all passed.
  `simple_exec test=units` stops before any suite, on the base too ("raise MAX_SUITES: 200"). The new case
  `test_cut_parts` (in `unit_parallel suite=qsys_environment`) fails on its plant (the table moved in by
  `move_alloc`: its six dispatch checks).
- **Identity** (Phases 1 and 3; one thread a part, seed 1, exclusions declared in Phase 0 from two base runs): A
  (distributed refine3D) 35 files, B (short distributed solve3D) 148 files and C (`test=identity`
  `simulated_workflow_6vxx`) 189 files byte for byte after Phase 1. After Phase 2, C (shared memory) is still byte for
  byte; A and B repeat byte for byte on Phase 2's tree and differ from the base, as section 2.2 allows. On the final
  tree A and B are byte for byte Phase 2's, and C the base's: 189 files, PASS.
- **The rows** (Phase 1): every stage of bgal seed 1 and TRPV1 seed 1 is 99.7 % or more in named rows.
- **The cut** (Phase 2): counts within one in every iteration (TRPV1 seed 1, 86 iterations; one iteration at six
  parts); one iteration's poses at six parts identical to the base's for all 1,378 sampled particles; the part-count
  premise held on the base (Phase 0: 3 against 6 parts, all 1,378 identical); seed smoke on bgal seeds 1 to 3 passed
  against a bound frozen before the candidates.
- **The closing block**, timed alone against the base (Progress, Phase 3; walls in seconds, corrected FSC 0.143
  shell):

  | Set, seed | base wall, iterations, wait | final wall, iterations, wait | shell base / final |
  | --- | --- | --- | --- |
  | bgal 1 | 789, 88, 21.9 | 734, 85, 14.5 | 88 / 89 |
  | bgal 2 | 752, 85, 21.2 | 747, 87, 14.3 | 88 / 88 |
  | bgal 3 | 711, 83, 21.5 | 787, 88, 14.3 | 76 / 80 |
  | TRPV1 1 | 2,287, 81, 60.4 | 2,399, 86, 33.2 | 80 / 82 |
  | streptavidin 1 | 1,119, 78, 18.6 | 1,120, 82, 18.6 | 50 / 50 |

  The walls follow the iteration counts, which the cut's rounding changes, and dell2's variation between runs
  (section 1, item 4); per iteration the sticky stages of TRPV1 were 8 to 16 % faster and the free stages unchanged.
  The final maps and FSC files of every run are kept (`scratch/keep/profile/<run>/1_solve3D/`), reported, not gated.

## 6. Left open for the maintainer

- **Whether the cut stays the default** (ruling R7; it has no key). Side by side, before and after (Progress, Phase
  2):

  | | before | after |
  | --- | --- | --- |
  | largest spread of an iteration's sampled counts, TRPV1 s1 / bgal s1 | 507 / 143 | 1 / 1 |
  | the same at six parts, one iteration | 15 (225 to 240) | 1 (229 to 230) |
  | sampled poses after one iteration, six parts (1,378 particles) | the base | all 1,378 identical |
  | buffer fill an iteration, TRPV1 stages 5-8 / bgal stages 5-8 | 0.201 / 0.044 s | 0.202 / 0.050 s |
  | spectra kept from earlier passes an iteration, TRPV1 stages 5-8 | 1,092 | 1,093 |
  | wait for the slowest part, TRPV1 s1 / bgal s1 | 63.6 / 21.8 s | 33.2 / 14.5 s |

- **The M5 block** (ruling R9, section 8 below): it ranks the same rows on the route where the search is a tenth of a
  run. There the plan's fixed costs may reach 1 %: the M5's section-1 table had 0.22 s an iteration of its assembly
  step in no record and 14 to 15 s a run of lane time outside the matcher, both of which now have rows.
- **The spherical start-up** (1.75 / 2.93 % on dell2): a design question, not a fixed cost (learned, item 5).
- **Small stage-constant recomputations** (learned, item 6): for a later plan if the M5 ranks them.
- **Proposals for the skills** (ruling R10; not edited): `simple-main-strategies-parallelization`, in the refine3D
  master's order, "sample and field write -> the parts cut again over the sample (`qsys_env%cut_parts`,
  probabilistic modes)"; `simple-utils`, the `qsys/` row: "`qsys_env%cut_parts` re-cuts the partition in place";
  `simple-refine3d`, Common Traps: "the master's last strategy record of a run is written at its cleanup". No change
  to `AGENTS.md` is proposed.
- **Found outside the plan, not fixed**: `simple_exec test=units` stops before any suite ("raise MAX_SUITES: 200",
  on the base too); `selection` (`map_ptcls_state_to_cls`) zeroes every class population when the
  input already holds deselected particles; the registry's comment on `simulated_workflow_6vxx` says 160 particles
  (it simulates 640); `solve2D_policy.md` says the 2D partitions balance the active particles "as in 3D", true of 3D's
  first cut only now; refine2D's master could cut the same way (section 4 left it out).

## 7. A commit message

```text
Itemise the host's work between the searches; cut the parts over the sample

Timer rows in the records that exist for the distributed refine3D master's
steps and a run's start and end, solve3D's stages and stage 1's starts, a
part's start-up and a resident lane's set-up. The distributed refine3D master
cuts its parts again after each probabilistic draw, over the rows it sampled
(qsys_env%cut_parts, in place), so that every part searches an even share of
the sample; classic modes and shared memory keep their first cut and bytes.

Review-before-push: the cut changes which part searches a particle, so maps and
later iterations differ by rounding; it is the default without a key (ruling
R7). The strategy's last record of a run is now written at its cleanup, and its
% accounted for counts the sigma2 commit.
```

## 8. The M5 block

Run from the Mac on the M5 (30 cores), on the base (`c75d54ade`) and on this tree, one seed each:

```text
SIMPLE_SEED=1 simple_exec prg=solve3D projfile=<exp_gate>.simple nsample=10000 mskdiam=155 pgrp=c1 pgrp_start=c1 nparts=0
SIMPLE_SEED=1 simple_exec prg=solve3D projfile=<exp_gate>.simple nsample=10000 mskdiam=155 pgrp=c1 pgrp_start=c1 nparts=0 mlx=yes
```

The rows to read, in `1_solve3D/BENCH/`:

- `SOLVE3D_BENCH.txt`, `PARTICLE STAGE STEPS (s)`: each stage's command line, refine3D run, stage volumes, states,
  project reads, display reprojections, GUI; stage 1's starts' set-up, runs, scoring, reconstruction, low-pass volume.
- `REFINE3D_STRATEGY_BENCH.txt`: `particle field write`, `map writer join`; `SPLIT TIMINGS`: `scheduler parts wait`,
  `merges`, `states write`, `heat maps`, `assembly volumes`, `exchange finish`, `map registration`, `FSC plot`,
  `resolution fields`, `convergence report`, `matching limit`; `RUN START TIMINGS` (the spherical start-up and
  whether it rebuilt) in a run's first record, `RUN END TIMINGS` in its last.
- `REFINE3D_BENCH_PART<n>.txt`: `match3D sigma2 rows updated` (the counts) and `match3D total time` (the wait);
  `startup halves check`, `sample`, `batches`; `BEFORE THE PASS (s)`.
- `QSYS_RESIDENT_BENCH.txt`: `entry_ns` and `return_ns`, whose span less the part's rows is the lane's teardown.

The readers used here (`~/agent_runs/host_fixed_cost/scratch/keep/tools/` on dell2: `rows_by_stage.py`,
`host_items.py`, `cut_check.py`, `parts_by_stage.py`; `python3 -I <tool> <run directory>`, the run's log as
`<run>/solve3D.log`) rank the rows by their share of the run and check the counts.
