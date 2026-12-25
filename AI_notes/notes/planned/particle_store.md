# One particle store for 2D and 3D, from thousands of particles to millions

**Planned, 2026-12-25.** Written against `aba3dc8bb`, revised the same day for `f15d9159c`. Nothing built. Section 4
holds the decisions: 7, 9 and 10 ruled by the maintainer on 2026-12-25, 8 open until Phase 5. Depends on:

- the kept spectra of 3D (`ptcl_spectra`, validated: yes, in production on both routes);
- resident lanes (validated: yes, the local backend);
- `solve2D` on the card (validated: yes on the M5; on the Blackwell by the runs of section 2);
- a page-locked upload in mlx-fortran (validated: no, does not exist; Phase 4 builds it).

It touches the matcher and the resource estimators. [part_exchange.md](part_exchange.md) edits the same strategies:
run one after the other, not side by side.

**Runs.** Phases 0 to 3 are one unattended run, `particle_store`, on the Blackwell host. Phase 4 starts in mlx-fortran
and is a run there; Phase 5 needs Phase 4. Both are planned from the numbers of Phase 3, since the store takes away
most of what they would speed up. The M5 half of each phase is the maintainer's and holds up no phase.

## 1. The requirement

The maintainer, 2026-12-25: one solution for 2D and 3D, for cards with small and with large memory, and for a few
thousand particles as for millions.

## 2. Why: what was measured

PfCRT (EMPIAR-10330), 16,905 particles, box 300 cropped to 120, `solve2D ncls=80 mskdiam=160`, 48 cores (96 threads),
251 GiB, RTX PRO 5000 Blackwell (48 GB) on PCIe 3, commit `aba3dc8bb`.

| Run | Wall (s) |
| --- | --- |
| `mlx=no`, `nparts=0`, seeds 1 to 3 | 151, 168, 153 |
| `mlx=yes`, `nparts=0` (19 parts, then 13), seeds 1 to 3 | 121, 120, 120 |
| `mlx=yes`, 2, 4, 6, 8 parts, seed 1 (SIMPLE's own timer) | 204, 136, 119, 118 |

A GPU pass takes 2.61 s a part, of which preparation is 1.29 s; on the CPU route preparation is 0.69 s. A scratch
build with a forced wait after each step, stage 2, seconds a part and pass:

| Step | 13 parts at once | one part at a time |
| --- | ---: | ---: |
| copies on the host | 0.20 | 0.14 |
| hand-over to MLX (`mlx_from`) | 0.36 | 0.21 |
| pages moving to the card | 0.41 | 0.07 |
| the preparation's kernels | 0.14 | 0.02 |
| the probe's own second read | 0.13 | 0.00 |
| fetch | 0.03 | 0.00 |
| whole preparation | 1.28 | 0.45 |

- Moving data is the cost, not computing. MLX allocates the arrays as CUDA managed memory and never prefetches, so
  pages move by faults. The bus counters (one-second samples, coarse) show about as much traffic back to the host as
  up when parts run alone, which fits reused buffers returning their old contents. That cause is inferred.
- Every pass sends every raw image again: 6.1 GB. The spectra the alignment needs are 1.0 GB.
- Chunks of 163 or 326 images in place of 60 gain nothing beyond the padding they avoid (1.16 and 1.33 s against
  1.28 s; 55, almost without padding, 1.17 s). One run each.

What `solve3D mlx=yes nparts=0` fits today, one part a lane, from the logs of 2026-12-23 and 24 (ten restarts each,
586 to 608 s on EmbB and 641 to 717 s on PfCRT, three starts in stage 1):

| Set | Cropped box, stages 1 to 8 | Lanes, in the order the run changes them |
| --- | --- | --- |
| PfCRT, 16,905 particles, box 300 | 88, 100, 108, 120, 130, 140, 150, 160 | 19, 12, 10, 5, 8, 6, 5 |
| EmbB (EMPIAR-10420), 57,970 particles, box 256 | 88 to 128, two pairs of stages with one box | 19, 12, 11, 6, 8, 7 |

All of these are of builds before `3fdfa5c12` and `f15d9159c`. Those two cut a GPU pass's batch to its lane's share of
the card (`matcher_gpu_pass%cut_batch`), so batches, and with them the lanes of a 2D plan, can differ on large
particles. The largest batch in the PfCRT runs was 840 particles in the stages and 1,527 in the starts;
by its size no cut is expected there (an estimate), and Phase 0 measures the base anew.

The box changes at almost every stage of `solve3D`, so there a store serves the passes of one stage and is then made
again. It lives across stages in `solve2D`, where the box stays.

## 3. What exists

- **3D keeps spectra.** At `box_crop < box` a lane keeps each particle's normalised, unshifted Fourier crop in host
  memory between passes. The rules for when one must be made again are written and tested
  (`simple_ptcl_spectra.f90`, [particle read path policy](../../policies/particle_read_path_policy.md)).
- **2D does not use it.** `build_batch_particles2D` reads and prepares every raw image in every pass, on both routes.
- **The card can start from a crop.** `prepare_spectra` runs the same kernels as the raw path, bit for bit.
- **Three limits of the store today.** It holds a whole pass or nothing (`SPECTRA_OVER_BUDGET` empties it). A lane
  drops it when its run rests, and each stage of `solve2D` and `solve3D` is a run. It serves one cropped box, and
  `solve3D` changes the box between stages.

A spectrum is `8 (b/2+1) b` bytes at cropped box `b`:

| Cropped box | Bytes a particle | Particles in 10 GiB | A million particles |
| ---: | ---: | ---: | ---: |
| 120 | 58,560 | 183,000 | 59 GB |
| 160 | 103,680 | 103,000 | 104 GB |
| 200 | 161,600 | 66,000 | 162 GB |
| 256 | 264,192 | 40,000 | 264 GB |

## 4. Contract and decisions

**Contract.** The store changes where a particle's spectrum comes from, never its value. Results are those of a run
without the store, whatever it holds, however large it is and whichever tier serves a particle. A store of no bytes is
the route of today. The store never sets the batch: a pass cuts its batch first, to the work share and the host budget
as without a store, and the store takes what is left. No key is added. One module owns the slots and the validity
rules, for 2D and 3D, host and card.

Fixed by the code or by a measurement:

1. **The unit is the unshifted cropped spectrum**, not the raw image. It is what every later step starts from, and it
   drops the full-size transform as well as the bytes.
2. **Host memory is the first tier.** It needs nothing of the card, so it serves a small card, a large one and the CPU
   route alike. On PfCRT it cuts the upload by 6.1 and, after the first pass, the reading to none.
3. **The card is the second tier, built only if it earns its place.** Scaled by the bytes, the 0.97 s of data movement
   leaves about 0.16 s of a pass of about 1.6 s once the host tier works (estimate). That is under the repository's
   30 % for a second code path. Larger cropped boxes and faster kernels raise it: Phase 5 decides on measurements.
4. **A store that is too small keeps a fixed part and streams the rest.** It fills until full and then evicts nothing
   that is still valid. A cache that evicts the least recently used holds nothing useful when passes sweep the set;
   a fixed part of `K` out of `N` particles serves `K/N` of the visits.
5. **Where host and card share memory there is one tier.** Nothing is held twice.
6. **The store outlives a stage** while the box, the masks, the route and the lane's particles stay the same. The
   validity rules already decide each particle; only the release at REST changes.

Ruled by the maintainer, 2026-12-25:

7. **One part count throughout, for every job with `nparts=0`**: `refine2D`, `solve2D`, `refine3D`, `refine3D_auto`
   and `solve3D`. This replaces the rule that each stage plans its own count. PfCRT goes from 19 parts to 13 after
   stage 1, which moves the particles between lanes and empties most of a store.
9. **A fixed working set in 2D above `nsample` (200,000) waits.** It changes results (section 6) and belongs to
   [solve2D_at_scale.md](solve2D_at_scale.md).
10. **mlx-fortran may be changed** where this plan needs it.

Open:

8. **Fewer lanes for a larger store on the card?** Six to thirteen parts ran equally fast here, and each lane costs a
   runtime reserve of 1 GiB. Decided with Phase 5, on two data sets.

How 7 is carried out (proposed; a default the maintainer may veto):

- The program that owns the run chooses the count once, before its first part, from the demands of all its stages, and
  hands it to every stage and step, the sigma2 bootstrap and the final averages or volumes included. The lanes, their
  teams and the admission before each iteration stay each stage's own.
- The count is that of the stage that fits the fewest lanes, so that every stage runs in one wave. Fewer lanes take
  larger teams, so no core idles.
- **A larger team makes a larger batch** (fifty particles a thread), which is how a stage came to be refused before
  `3fdfa5c12`: one lane of 112 threads in place of two of 56. This decision moves every plan that way, so it rests on
  the cut. A batch now also depends on the number of lanes, through the work share.
- **The 3D plan still charges the whole team's batch, the 2D plan the cut one** (`lane_batch`). Where a heavy stage's
  batch is cut, 3D is charged too much and fits fewer lanes than it could, and with one count that stage would now set
  the count of the whole run. If Phase 0 finds such a stage, Phase 1 charges the cut batch in 3D as well.
- **The risk is 3D.** Its box grows by stage and the heaviest stages fit 5 or 6 lanes (section 2), so one wave
  throughout would hold the whole run to 5 or 6 parts, and few parts are slow: on PfCRT in 2D, two took 204 s and eight
  118 s. The other way is a larger count with waves in the heavy stages, which the queue does today (more parts than
  admitted lanes). A lane then keeps the parts it had, and its store holds those of all of them.
- **The rule that picks between them, fixed before the runs.** Phase 0 runs `solve3D mlx=yes` on both sets, seeds 1 to
  3, at each of these counts: the fewest lanes of any stage, 8 and 12. The smallest count whose mean wall time on both
  sets is at most the base's mean plus the base's range over its seeds is taken, as a rule on the lanes, not as a
  number. If none is, 3D keeps its planning per stage, Phase 1 delivers 2D alone and the numbers go to the maintainer.
  Phases 2 and 3 do not wait for it.
- The starts of `solve3D nstarts>1` stay outside: there a lane takes a whole run, not a part.

## 5. How it meets the requirement

| Case | What happens |
| --- | --- |
| 2D | the passes take the store as 3D does; one read and one raw upload a particle |
| 3D, `box_crop < box` | as today within a stage; the store lives on only where two stages share a box |
| 3D, `box_crop = box` | no crop to keep: the raw-image buffer of today, unchanged |
| Small card | host tier; the card holds the references and the batches in flight, as now |
| Large card | the host tier; the card tier if Phase 5 adopts it |
| A few thousand particles | everything is held; start-up and the shared steps are then the cost, not this plan's |
| Up to the host's budget | everything is held: the budget is half the node's memory over its processes, 2.3 million particles at box 120 on this node |
| Above it | a fixed part is held, the rest streams from disk |

## 6. Millions of particles

- **The first visit is the disk's.** Five million particles of box 300 are 1.8 TB. No store avoids it; reading ahead
  while the card computes hides part of it.
- **2D.** Above 200,000 particles a pass takes a sample. Stage 1 keeps one subset; later draws prefer the particles
  updated least, so they sweep the set. Thirty passes are about 6 million visits: six a particle at one million, about
  one at five million. The store then gains little by itself.
- **A fixed working set changes that.** The classes are built on 200,000 particles (12 GB at box 120), then the others
  are assigned once or twice as a stream. It is the seed and the spread of the plan at scale. Its risk is scientific:
  a view that is rare in the working set may get no class.
- **3D** already holds one subset through stage 4 in single-state runs, so within each of those stages the store serves
  every pass after the first. From stage 5 the draws are free and the store serves what it holds.

## 7. Not in this plan

Any change to scoring, sampling or class balance (decision 9). Rewriting particles on disk: the
crop cache was retired. Half-precision spectra. The stream's 2D pool. FLEX PCA. Several nodes. Deriving a smaller box
from a larger one's spectra between `solve3D` stages: exact in principle, a follow-up if Phase 0 shows that remaking
them matters.

## 8. Phases

| Phase | Kind | Deliverable |
| --- | --- | --- |
| 0 | measurement | the base's times, bytes and spread; the lanes each stage fits |
| 1 | rounding changes | one part count throughout (decision 7) |
| 2 | identical | 2D takes the store; it outlives a stage |
| 3 | identical | a store smaller than its pass |
| 4 | identical | the page-locked upload, in mlx-fortran and SIMPLE |
| 5 | identical, by verdict | the card tier |

- **Phase 0, the base.** No source is edited. `solve2D` and `solve3D` (`nstarts=1`) on PfCRT and EmbB, `mlx=no` and
  `yes`, seeds 1 to 3 (EmbB's `solve3D mlx=no`: seed 1). PfCRT reaches a cropped box of 160, so it is the larger box
  too. For each pass: seconds and bytes read, prepared and sent. How often a spectrum is remade, and why (stage end,
  box, noise region, sample, lane). For each stage: the lanes that fit, here and on a node described with an 8 GB
  card. The counts of the rule in section 4, by a scratch build whose planner takes its count from the environment.
  The identity cases, each twice: one thread a part, a fixed count and seed, both routes, `solve2D` and `solve3D`, on
  a subset small enough to run in minutes. The two batch fixes left some runs open, and the base covers them:
  `test=gpu_route mlx=yes`, complete `solve2D` runs with `nparts=0`, 3D passes through the shared cut, `mlx=no`
  against `mlx=yes`. For each stage: the batch, whether it was cut, and in 3D what the plan charged for it. On the
  described card, and at a box of 336 with 200 classes, the lanes with the batch charged whole and cut.
  Exit: the table; the outputs that are identical between the two runs, which are the identity gate of Phases 2 to 5;
  the count for 3D by the rule, with the numbers behind it; the base's spread, frozen for Phase 1.
- **Phase 1, one part count.** The planners take the demands of a run's stages; the controllers choose the count and
  hand it down; a stage still plans its lanes and teams. The sums' order depends on the parts, so outputs change by
  rounding. The rule replaces "every stage plans" in the resources, solve2D and refine3D policies.
  Exit: every `RESOURCES` line of a run names one part count, in all five programs and under each value of `mlx`; a
  fixed `nparts` gives the base's bytes; over seeds 1 to 3 the mean resolution, the populated classes and the wall time
  of each workflow of Phase 0 are no worse than the base's mean by more than the base's range (three seeds: a check for
  regressions, not a finding).
- **Phase 2, 2D takes the store.** `build_batch_particles2D` prepares from the kept spectra on both routes, filled by
  `fill_pass_spectra`; the CPU route's class sums take the same crop. The release at REST becomes the validity rules'
  decision, with a release at the program's end and when a run cannot use the store. `refine2D_part_demand` charges
  it. The pass opens its route and cuts its batch before the store is opened.
  Exit: identity with Phase 1 on both routes, at the same lanes and the same batches, which the records show; from the
  second pass on, no raw image sent and no particle read while nothing changed, by the bench records; the measured
  host memory within the charge; the wall time reported, on PfCRT, EmbB and FlhB (162,408 particles, box 288).
- **Phase 3, a store smaller than its pass.** `begin` takes a budget below the pass's need and keeps a fixed part; a
  batch may mix kept and read particles. This replaces the all-or-nothing outcome for 3D too.
  Exit: identity at budgets of 0, 30 and 100 % of the need, in 2D and 3D, with the same batches at each; the share of
  visits served is the share held, to within 5 points (guessed; frozen from Phase 0's sampling). One `solve2D mlx=yes`
  on ryper (787,384 particles, box 180, above `nsample`) at the budget the node gives and one at a tenth of it: both
  end, the memory stays within the charge, and the share served is reported. What an upload still costs is measured
  for Phase 4.
- **Phase 4, the upload.** A reusable page-locked buffer and an explicit copy in mlx-fortran, for what still goes up:
  first visits, streamed particles, kept spectra and 3D at the full box. It lands in mlx-fortran first, with its
  tests on Metal and CUDA, then in SIMPLE.
  Exit: bytes sent back to the host no more than the bytes fetched, to within the counter's accuracy; identity; the
  seconds of the hand-over and of the page movement before and after, by the probe of section 11.
- **Phase 5, the card tier.** First a prototype outside the tree: the held spectra stay on the card behind
  `ptcl_prep_device`, counted by `gpu_budget%hold_resident`. Compared with Phase 4 on both data sets, 2D and 3D.
  Verdict, fixed now: built in the tree if a workflow's matcher passes gain more than 30 % on a card of its own
  memory; otherwise closed with the numbers.
  Exit: the verdict; if adopted, identity, no breach of the memory rule, and a run on a card limited to 8 GB.

## 9. Validation and stop conditions

- Tests extend the suites that exist: `particle spectra` (partial store, survival across a stage, no eviction),
  `particle preparation` and `resource_plan` (one count over a run's stages, a heavy last stage, waves). Each new rule
  has a planted error shown to fail.
- Quality needs no new judgement while a phase is identical. A phase planned as identical that cannot be stops.
- Stop if a store changes a batch or a lane's cut: the rule is then wrong, not the comparison.
- Stop if the store's memory makes the planner choose fewer lanes than the base on either machine without a gain in
  wall time. Stop if 2D needs a second copy of the validity rules.

## 10. Files

Phases 0 to 3 are read from this table by the run's fence. Phase 4's files in mlx-fortran (the transfer modules in its
`src/core/array`) belong to that repository's own plan.

| File | Purpose | Phases |
| --- | --- | --- |
| `src/main/resources/simple_refine2D_demand.f90`, `src/main/resources/simple_refine3D_demand.f90`, `src/main/resources/simple_resource_plan.f90` | one count over a run's stages; the store's charge | 1, 2, 3, 5 |
| `src/main/strategies/search/simple_matcher_memory.f90` | the batch: its cut and its host budget, beside the store | 1, 2, 3 |
| `src/main/resources/simple_master_layout.f90`, `src/main/resources/simple_resource_records.f90` | the layout keys; the records | 1, 2, 3 |
| `src/main/commanders/simple/simple_commanders_solve2D.f90`, `src/main/commanders/simple/simple_commanders_refine2D.f90`, `src/main/commanders/simple/simple_commanders_solve3D.f90`, `src/main/commanders/simple/simple_commanders_refine3D.f90` | choosing the count | 1 |
| `src/main/solve/simple_solve2D_controller.f90`, `src/main/solve/simple_solve3D_controller.f90`, `src/main/solve/simple_solve3D_utils.f90` | handing it to the stages | 1 |
| `src/main/refine3D/simple_refine3D_stage_plan.f90`, `src/main/refine3D/simple_refine3D_states_controller.f90`, `src/main/refine3D/simple_refine3D_workflow_controller.f90`, `src/main/refine3D/simple_final_rec.f90`, `src/main/refine3D/simple_external_reference_pose_initialization.f90` | the same in the refine3D workflows | 1 |
| `src/main/strategies/parallelization/simple_refine2D_strategy.f90`, `src/main/strategies/parallelization/simple_refine3D_strategy.f90` | a stage's plan at a given count; when a store is released | 1, 2 |
| `src/main/strategies/parallelization/simple_refine3D_starts.f90` | stays outside, shown by its test | 1 |
| `src/utils/qsys/simple_qsys_resident.f90` | a part returns to its lane, if waves are taken | 1 |
| `src/main/builder/simple_ptcl_spectra.f90`, `src/main/builder/simple_matcher_ptcl_io.f90` | the store, its validity, opening and release | 2, 3 |
| `src/main/strategies/search/simple_matcher_ptcl_batch.f90`, `src/main/strategies/search/simple_strategy2D_matcher.f90` | the batches; the 2D pass and its records | 2, 3 |
| `src/main/strategies/search/simple_strategy3D_matcher*.f90` | the 3D pass | 2, 3 |
| `src/main/strategies/search/simple_matcher_gpu_ptcls.f90`, `src/main/strategies/search/simple_matcher_gpu_pass.f90` | the 2D pass from kept spectra; mixed batches; the card tier | 2, 3, 5 |
| `src/main/exec/simple_private_exec_driver.f90` | the release at REST | 2 |
| `src/main/image/simple_ptcl_prep_device.f90`, `src/main/image/mlx/simple_ptcl_prep_device_mlx.f90` | the upload; the card tier | 4, 5 |
| `src/main/commanders/test/simple_commanders_test_class.f90` | registering a suite, if one is new | 1, 2, 3, 5 |
| `AI_notes/policies/resources_policy.md`, `AI_notes/policies/2D/solve2D_policy.md`, `AI_notes/policies/3D/solve3D_policy.md`, `AI_notes/policies/3D/refine3D_policy.md`, `AI_notes/policies/particle_read_path_policy.md`, `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/test_environment_policy.md` | the contract as it lands | 1, 2, 3, 4, 5 |
| `docs/guides/project_workflows.md` | what a user sees of the part count | 1 |
| `AI_notes/specification/` | the generated map and indexes, by their two commands only | 1, 2, 3, 4, 5 |

## 11. Evidence

The benchmark runs are in `PfCRT_bench` and `PfCRT_bench_parts` beside the project on the Blackwell host; the probe's
two patched sources, its build script and its runs are in `~/agent_runs/prep_probe` there.

## 12. Progress

None.
