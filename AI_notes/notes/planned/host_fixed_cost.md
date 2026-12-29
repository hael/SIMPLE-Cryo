# The host's work between the searches

Status, 2026-12-28: planned, for an unattended run on dell2 (`host_fixed_cost`). Base: the run's own HEAD, recorded
in Progress; written against `fafbaf592`. Nothing is pinned, which departs from the plan guide by the maintainer's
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
| `src/utils/qsys/simple_qsys_env.f90` | the cut from a mask, in place | 2 |
| `src/utils/parallel/simple_map_reduce.f90` | the splitter, if needed | 2 |
| `src/main/strategies/parallelization/simple_refine3D_strategy.f90` | rows, the cut's call, the master's steps | 1, 2, 3 |
| `src/main/strategies/parallelization/simple_refine3D_starts.f90`, `simple_convergence.f90` | rows, stage 1, the report | 1, 3 |
| `src/main/strategies/parallelization/simple_rec3D_exec.f90`, `simple_rec3D_master_assembly.f90`, `simple_rec3D_master_products.f90`, `simple_rec3D_master_chain.f90` | rows, the assembly's steps | 1, 3 |
| `src/main/strategies/search/simple_strategy3D_matcher_bench.f90`, `simple_strategy3D_matcher_setup.f90`, `simple_strategy3D_matcher_output.f90`, `simple_strategy3D_matcher.f90`, `simple_matcher_smpl_and_lplims.f90` | rows, a pass's start-up | 1, 3 |
| `src/utils/qsys/simple_qsys_resident_lane.f90`, `simple_qsys_resident.f90`, `simple_qsys_ctrl.f90` | rows, the lane's pass | 1, 2, 3 |
| `src/main/exec/simple_private_exec_driver.f90` | rows, the pass's set-up | 1, 3 |
| `src/main/commanders/simple/simple_commanders_refine3D.f90`, `simple_commanders_solve3D.f90` | rows, the toolbox, the stages | 1, 3 |
| `src/main/solve/simple_solve3D_utils.f90`, `simple_solve3D_starts.f90`, `simple_solve3D_controller.f90` | rows, the stage change | 1, 3 |
| `src/main/builder/simple_builder.f90` | the toolbox, if needed | 3 |
| `src/utils/filter/simple_fsc.f90` | the plot, if needed | 3 |
| `src/main/project/simple_eo_partition.f90` | the halves check, if needed | 3 |
| `AI_notes/policies/3D/refine3D_policy.md`, `solve3D_addon_policy.md`, `solve3D_policy.md` | the split and the changed steps | 2, 3 |
| `AI_notes/policies/resources_policy.md` | if a demand term changed | 2, 3 |

## Progress

(one entry a phase, written by the run)
