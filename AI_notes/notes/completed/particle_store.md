# One particle store for 2D and 3D, from thousands of particles to millions

**Planned, 2026-12-25.** Written against `aba3dc8bb`, revised the same day for `f15d9159c`. Revised 2026-12-26:
Phase 0 is measured, Phase 1 was built and dropped, and the next run builds the 2D store alone ("The decision of
2026-12-26" below). Section 4 holds the decisions of 2026-12-25: 9 and 10 stand, 7 is withdrawn, 8 closed with Phase 5.
Phase 5 is closed and Phase 4 postponed ("The decision of 2026-12-29" below).
Depends on:

- the kept spectra of 3D (`ptcl_spectra`, validated: yes, in production on both routes);
- resident lanes (validated: yes, the local backend);
- `solve2D` on the card (validated: yes on the M5; on the Blackwell by the runs of section 2);
- a page-locked upload in mlx-fortran (validated: no, does not exist; Phase 4, postponed, would build it).

It touches the matcher and the resource estimators. [part_exchange.md](part_exchange.md) edits the same strategies:
run one after the other, not side by side.

**Runs.** The run `particle_store` on the Blackwell host did Phases 0 and 1 and ended there. The next run,
`particle_store_2d`, does Phase 2 as the decision below shortens it. Phase 3 waits for the maintainer. Phase 4, if it is
taken up, starts in mlx-fortran and is a run there. The M5 half of each phase is the maintainer's and holds up no phase.

## The decision of 2026-12-29

The maintainer's. **Phase 5, the card tier, is closed. Phase 4, the upload, is postponed**: no run of it is planned, and it
starts again only on a new decision. Where this differs from the sections below, it holds.

What is left for either of them to save is a part's particle preparation, the upload and its kernels together:

| | Preparation, s | A part's matching pass, s | Share |
| --- | ---: | ---: | ---: |
| PfCRT, 2D | 0.43 | 1.57 | 27 % |
| EmbB, 2D | 1.10 | 4.03 | 27 % |
| FlhB, 2D | 2.65 | 9.98 | 27 % |
| RYPER, 3D, three states, box 120, 3 lanes of 32 threads | 1.2 | 8.2 | 15 % |

The 2D rows are from the [report](particle_store_report.md). The 3D row is the mean of the passes that read next to no particles,
in two runs of `refine3D_states mlx=yes` at `a173f0d70` on the machine of section 2.

- **Phase 5.** Its verdict asks for more than 30 % of a workflow's matcher passes. Saving the whole preparation would not reach
  that on any of these sets, so the prototype was not built: the phase is closed on this bound, not on a measurement of a card
  tier. Decision 8, fewer lanes for a larger store on the card, closes with it.
- **Phase 4.** It can save at most about 11 of 87 s of `solve2D` on PfCRT and 26 of 200 s on EmbB, some 13 %.
- **The card's memory was not the reason.** On RYPER with three states the card held at most 15.6 of 51.3 GB, though the plan
  charged up to 42.3 GB, and more lanes gained nothing: passes of 30.3 and 30.1 s on 3 lanes, 30.5 on 6 and 34.1 on 12. Many more
  states or larger boxes were not tested.

## The policy of 2026-12-27

Agreed with the maintainer after the 2D store (this note's Phase 2, sized by the matcher) met the 3D planner's store
(`refine_after_prediction_test_report.md`, sections 13 and 14, granted by the plan). Where it differs from the sections
below, it holds; the contract is in `resources_policy.md`, "The particle store".

1. One store for 2D and 3D, in host memory: cropped spectra under a crop, raw images without one.
2. It is spare memory: a demand's host bytes include it and a part's charge leaves it out.
3. The plan sizes it and the JOB carries the grant; the matcher takes the smaller of the grant and what its share has
   beyond its pass as it stands.
4. It fills in part: the first particles of the pass that fit, the others read a batch at a time. Decision 4 of
   section 4 said the same; the 2D store of Phase 2 was whole or empty.
5. Selected particles only, in 2D as in 3D.
6. Both noise regions in 2D when centring, and kept over a stage's end in 2D only.
7. One size for what a lane holds at a pass's start, charged by both plans. This closes the open point of the Phase 2
   report (the 3D plan left it out, with the batch on its way to the card).

**What changed in the code.** `ptcl_store_budget` (`simple_master_layout`) is the one rule, called by both matchers.
`part_charge_bytes` takes the cache limit of the part's JOB. `lane_held_bytes` moved to `simple_resource_demand` and the
3D part demand has it, with a card part's upload. The 2D plan's entries take the selected count as the 3D ones do. The
3D matcher got a `pass_demand` like 2D's.

**Checked on the M5, 2026-12-27** (Release, gfortran 15.3 of Pixi, MLX; the machine was shared with another run, so
no time below is a timing).

- `unit_parallel suite=resource_plan` 802 of 802, 36 of them new (`test_store_budget`, the selected count in the 2D
  plan, a lane's held bytes in the 3D plan). With four violations planted (the charge dropped from the rule, the cache
  limit ignored, the held bytes left out of the 3D plan, the 2D plan counting records) 14 assertions fail. Fast gate 15
  of 15, static gate passes, no warning.
- 3D, planned, `mlx=yes`: the particle records of TRPV1 `refine3D_auto` (`a6b183cc`) and of bgal `solve3D` in c1
  (`c9e06959`) are those of before the merge, with stores whole, in part and empty within the TRPV1 run.
- 2D, `solve2D ncls=100 mlx=yes nparts=0` on streptavidin (11,402 records, 6,821 selected at the end): the particle
  records are identical between origin's `af76b90e4` and this version (`0a8774f4`), both with every store whole (13,642
  spectra made, 190,988 taken from the stores). With the store cut to 30 MB a lane in a scratch build all 180 passes
  fill in part (26,334 made, 122,886 taken, the rest read per batch) and the records are identical again.
- The order of the grants on unified memory, timed on a free M5 with the planned TRPV1 `refine3D_auto` (23,504
  particles, three timed pairs in turn after a warm-up each): with the lane's cache granted first, 80.3 and 80.9 s on
  two lanes of 15 threads; with the store granted first in a scratch build, 91.7, 91.6 and 92.6 s on the same two
  lanes. The cache first is 11 s faster and stays. On these two lanes the cache takes all the spare memory and the
  store gets nothing after a stage's first iteration (0.0 of 3.4 GB a lane); store first fills it and leaves the
  cache 6.3 GB less. The particle records are `a6b183cc` in all eight runs.
- The lane charged 0.7 GB more costs TRPV1 no lane: the plan gives two lanes of 15 where it sees the machine
  (63.8 to 64.1 GB). In two of the four runs with the cache first, the plan of the second stage saw 39.7 and 39.9 GB
  and gave one lane of 30 for its five iterations (89.7 and 89.3 s). The lanes of the stage before were told to rest and
  did not answer, so the next stage's survey could read the node's memory in use before they had given theirs back and
  their footprint after. Origin's version has this too.
- Mended the same day: a lane answers REST with RESTED once it has given its memory back, and the pool's `rest` waits
  for the idle lanes' answers (`RESIDENT_REST_TIMEOUT_MS`, 10 s; a late answer is taken when it comes). Six planned
  TRPV1 runs of six then gave two lanes of 15, the plan seeing 63.6 to 63.8 GB, records `a6b183cc`. The wait is 26 to
  44 ms, four times a run. With the wait cut out, three checks of `qsys resident` and the new check of the
  `resident lanes` cases fail. The six runs took 84.5 to 86.6 s with a system indexing service on three cores, so
  they are no timing.
- Not run: Debug, a build without MLX, Linux, CUDA, several states, a queue system.

## The decision of 2026-12-26

The maintainer's, after Phase 1. Where it differs from sections 4, 8 and 9, it holds.

Phase 1 gave one part count to a whole run and no speed worth having (section 12). It is dropped, and decision 7 with it:
every stage plans its own count, as before. In 2D the store does not need it: `solve2D mlx=yes` changes its lanes once,
after 6 of 36 iterations (19 to 13 on PfCRT, 19 to 14 on EmbB), so a store should be filled again about once. That is read
from the logs and not tested. In 3D one heavy step would hold a whole run to few lanes, with several states above all: a
short run of two states on PfCRT got 2 parts.

**The goal of the next run is a measured speedup of `solve2D mlx=yes`.**

1. It starts from the current master. Phase 1 is not ported. One part of it is taken, the correction of a defect:
   `final_rec_layout` hands `ncunits` to the final reconstruction, with its test.
2. The new base is timed first, `solve2D mlx=yes` on PfCRT and EmbB, seeds 1 to 3. The times of section 12 are of an older
   master and are no bar.
3. Then the smallest working 2D store, reusing the one 3D has, timed the same way.
4. If the mean wall time is not at least 20 % below the new base's on both sets, the run stops and reports. It does not finish
   or polish the store.
5. If it is, the run completes Phase 2 with its identity, memory and test checks, then stops. No Phase 3.

- Identity in Phase 2 is with the new base, since there is no Phase 1 to compare with.
- 2D already holds more host memory than its charge in the base (section 12). The estimate is corrected and the numbers
  reported; that alone is no reason to stop.
- Runs of several states need the card's memory for their references. Before Phase 5 is started, its verdict also has to
  require that such runs lose no lanes to particles held on the card.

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
   30 % for a second code path. *Not built: Phase 5 is closed, 2026-12-29.*
4. **A store that is too small keeps a fixed part and streams the rest.** It fills until full and then evicts nothing
   that is still valid. A cache that evicts the least recently used holds nothing useful when passes sweep the set;
   a fixed part of `K` out of `N` particles serves `K/N` of the visits.
5. **Where host and card share memory there is one tier.** Nothing is held twice.
6. **The store outlives a stage** while the box, the masks, the route and the lane's particles stay the same. The
   validity rules already decide each particle; only the release at REST changes.

Ruled by the maintainer, 2026-12-25:

7. *Withdrawn 2026-12-26.* **One part count throughout, for every job with `nparts=0`**:
   `refine2D`, `solve2D`, `refine3D`, `refine3D_auto`
   and `solve3D`. This replaces the rule that each stage plans its own count. PfCRT goes from 19 parts to 13 after
   stage 1, which moves the particles between lanes and empties most of a store.
9. **A fixed working set in 2D above `nsample` (200,000) waits.** It changes results (section 6) and belongs to
   [solve2D_at_scale.md](solve2D_at_scale.md).
10. **mlx-fortran may be changed** where this plan needs it.

Closed with Phase 5, 2026-12-29:

8. **Fewer lanes for a larger store on the card?** Six to thirteen parts ran equally fast here, and each lane costs a
   runtime reserve of 1 GiB. Without a store on the card the question falls away.

How 7 was carried out in Phase 1 (withdrawn with it):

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
| Large card | the host tier, as on a small card |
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
| 1 | rounding changes | one part count throughout (decision 7); built and dropped, 2026-12-26 |
| 2 | identical | 2D takes the store; it outlives a stage |
| 3 | identical | a store smaller than its pass |
| 4 | identical | the page-locked upload, in mlx-fortran and SIMPLE; postponed, 2026-12-29 |
| 5 | identical, by verdict | the card tier; closed, not built, 2026-12-29 |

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
- **Phase 4, the upload** (postponed, 2026-12-29). A reusable page-locked buffer and an explicit copy in mlx-fortran, for what still goes up:
  first visits, streamed particles, kept spectra and 3D at the full box. It lands in mlx-fortran first, with its
  tests on Metal and CUDA, then in SIMPLE.
  Exit: bytes sent back to the host no more than the bytes fetched, to within the counter's accuracy; identity; the
  seconds of the hand-over and of the page movement before and after, by the probe of section 11.
- **Phase 5, the card tier** (closed, not built, 2026-12-29). First a prototype outside the tree: the held spectra stay on the card behind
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
| `src/main/image/simple_ptcl_prep_device.f90`, `src/main/image/mlx/simple_ptcl_prep_device_mlx.f90` | both noise regions' crops from one upload; the upload; the card tier | 2, 4, 5 |
| `src/main/mlx/simple_gpu_budget.f90`, `src/main/resources/simple_resource_demand.f90` | the host memory of the GPU's library, charged to a 2D lane; a spare host term | 2 |
| `src/main/commanders/test/simple_commanders_test_class.f90` | registering a suite, if one is new | 1, 2, 3, 5 |
| `AI_notes/policies/resources_policy.md`, `AI_notes/policies/2D/solve2D_policy.md`, `AI_notes/policies/3D/solve3D_policy.md`, `AI_notes/policies/3D/refine3D_policy.md`, `AI_notes/policies/particle_read_path_policy.md`, `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/test_environment_policy.md` | the contract as it lands | 1, 2, 3, 4, 5 |
| `src/main/refine3D/simple_final_rec.f90`, `src/main/solve/simple_solve3D_reseed_tester.f90` | the final's `ncunits` and its test, taken from Phase 1 | 2 |
| `docs/guides/project_workflows.md` | what a user sees of the part count | 1 |
| `AI_notes/notes/README.md`, `AI_notes/notes/planned/particle_store_report.md` | the plan's row in the index; the run's report | 2 |
| `AI_notes/specification/` | the generated map and indexes, by their two commands only | 1, 2, 3, 4, 5 |

## 11. Evidence

The benchmark runs are in `PfCRT_bench` and `PfCRT_bench_parts` beside the project on the Blackwell host; the probe's
two patched sources, its build script and its runs are in `~/agent_runs/prep_probe` there.

## 12. Progress

The run's directory is `~/agent_runs/particle_store` on the Blackwell host.

### Phase 0

**Frozen before the runs they judge (2026-12-25 15:07).**

- *Identity outputs.* What `simple_exec test=identity` compares for a one-thread workflow, with its exclusions: in the
  run directory `*.mrc`, `*.mrcs`, `*.box`, `*.bin`, `solve3D_manifest.txt` and `*.simple`, and `*.simple` beside it. A
  pattern a program writes nothing for is not an output of that case. A file that differs between the two base runs
  is described and left out; nothing else is.
- *Identity cases.* 2,114 PfCRT particles in pairs (both halves), `nparts=4 nthr=1 ncpus=1`, seed 1, `mlx=no` and `yes`:
  `solve2D ncls=20`; the same with `nsample=1000`; `solve3D nsample=1000` with the keys of the PfCRT runs.
- *The count for 3D.* The rule of section 4, applied to means of the wall time of `run.txt` over seeds 1 to 3, the base
  and the counts interleaved within each seed. "The fewest lanes of any stage" is read per set, from the base's own
  records, the children's plan included, before the first run at a count.
- *A slowdown of the master (added 2026-12-25 17:50, after the 2D runs and before any timed 3D run or the repeat).* In
  most runs of the base some iterations' class-average assembly and JPEG take several times their usual time, while the
  parts' pass does not change and no outside process shows. EmbB `solve2D mlx=yes` seed 1 had it for ten iterations:
  333 s, about 56 s of it this, against 265 and 263 s. The run is repeated once and both are reported. If the repeat is
  free of it, Phase 1's bar takes the repeat in place of the first run, which makes the bar stricter; if not, the first
  run stays. The rule of the 3D count is not touched by this: every one of its runs counts as it was measured.
- *The build and the machine.* PfCRT `solve2D` within 15 % of 119 to 121 s (`mlx=yes`) and 151 to 168 s (`mlx=no`).

**The build.** `e36fe75be` (the code of `f15d9159c`), mlx-fortran `bb8a7ce`, CUDA 13.0, GCC 15.3.0, 48 cores, 251 GiB,
RTX PRO 5000 Blackwell. Fast gate 15 of 15 (`scratch/logs/build_base.log`). Frozen as `scratch/keep/installs/base`.
All paths here are under the run's directory.

**The planner on large particles** (box 336, 200 classes, 751,729 particles, `mlx=yes`; `scratch/logs/plan_large_336.txt`):

| Cropped box | Card | Batch charged whole | Batch charged cut |
| ---: | --- | --- | --- |
| 336 | 46.4 GiB free | refused | 1 lane of 96, batch 1,860 |
| 336 | 8 GiB | refused | refused: 24.7 GB charged at a batch of 1,627 |
| 168 | 46.4 GiB free | 9 lanes of 10, batch 500 | the same |
| 168 | 8 GiB | refused | refused: 13.3 GB charged at a batch of 4,800 |

On the 8 GiB card the cut follows the work share alone, not the charge. Of the 24.7 GB, by hand from the size functions,
the held batch in flight is 3.7, the match's work 4.3, the planes 1.9, the in-plane rows 0.8 and the sums 0.6; with the
safety factor that is 12.4, and the allowance for MLX's cache is about as much again.

**The lanes of each stage** (`mlx=yes`, seed 1, a copy of the base that also writes the plan of an 8 GiB card and the
reason of every spectrum it makes; `scratch/probe_out`, `scratch/runs/probe_*`). Lanes x threads; the batch is 50 a
thread. No batch was cut in the four runs, and at every stage, on both cards, the plan is the same with the batch charged
whole and cut: on these sets Phase 1's correction of the 3D charge changes no lane count.

| Run | Cropped box, search | Here | 8 GiB card |
| --- | --- | ---: | ---: |
| PfCRT 2D | 120, stage 1 | 19 x 5 | 3 x 32 |
| | 120, from stage 2 | 13 x 7 | 1 x 96 |
| EmbB 2D | 100, stage 1 | 19 x 5 | 4 x 24 |
| | 100, from stage 2 | 14 x 6 | 2 x 48 |
| PfCRT 3D | the children, 300 | 7 x 13 | 1 x 96 |
| | 88 and 100, `prob_neigh` | 19 x 5 | 5 x 19, 3 x 32 |
| | 108 and 120, `prob` | 10 x 9, 8 x 12 | 1 x 96 |
| | 130, `prob`, 2,500 directions | 4 x 24 | refused |
| | 140, 150, 160, `prob_neigh` | 6 x 16, 5 x 19, 4 x 24 | refused |
| EmbB 3D | the children, 256 | 10 x 9 | 1 x 96 |
| | 88 and 100, `prob_neigh` | 19 x 5 | 4 x 24, 3 x 32 |
| | 100 and 104, `prob` | 9 x 10 | 1 x 96 |
| | 112, `prob`, 2,500 directions | 4 x 24 | refused |
| | 120, `prob_neigh` | 6 x 16 | 1 x 96 |
| | 128, `prob_neigh` | 5 x 19 | refused |

**One pass, by stage** (medians over the parts and passes; the same runs, `scratch/keep/tools/analyze.py`). In 2D a pass
reads and sends every raw image.

| Run | Cropped box | Pass, s | Preparing, s | Raw read and sent, MB | Spectra sent, MB | Spectra fetched, MB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| PfCRT 2D | 120 | 2.2 to 2.6 | 1.3 to 1.4 | 6,086 | 0 | 0 |
| EmbB 2D | 100 | 5.7 to 7.2 | 3.3 to 3.5 | 15,200 | 0 | 0 |
| PfCRT 3D | 88, 100 | 1.3, 1.8 | 0.4, 0.6 | 0 | 532, 685 | 0 |
| | 108, 120, 130 | 2.0, 2.2, 7.1 | 0.5, 0.6, 0.7 | 862, 440, 162 | 798, 983, 1,152 | 114, 72, 31 |
| | 140, 150, 160 | 3.9, 4.6, 5.6 | 0.7, 0.8, 0.9 | 5 to 7 | 1,335 to 1,740 | 1 to 2 |
| EmbB 3D | 88, 100 | 1.0, 1.4 | 0.2, 0.3 | 0 | 317, 408 | 0 |
| | 100, 104 (`prob`) | 1.4, 1.5 | 0.3 | 231, 189 | 408, 441 | 36, 32 |
| | 112, 120, 128 | 5.2, 3.2, 3.5 | 0.45 | 2,370 to 2,430 | 511 to 666 | 473 to 601 |

**Why a spectrum is made** (3D; a visit is one particle in one pass; `scratch/logs/spectra_pf3.txt`, `spectra_em3.txt`):

| Set | Visits | Held | New to its lane | Not in the lane's last pass | New box | New noise region | Released at a stage end |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| PfCRT | 1,880,144 | 1,671,498 (89 %) | 74,564 | 14,691 | 45,041 | 74,350 | 0 |
| EmbB | 1,001,000 | 577,830 (58 %) | 111,438 | 262,159 | 21,265 | 27,443 | 865 |

Each remade spectrum is counted once, under the first reason that holds, from left to right. A particle is new to its
lane when that process never had it: the first pass, a stage that changes the lanes and so the parts' ranges, or a draw.
Slots, stack and mask were never the reason. EmbB draws freely from box 112 on: there 6 to 9 % of the visits find their
spectrum, and most of the others were on the same lane in an earlier pass.

**The final reconstruction runs every part at once (a defect of the base, found by the counts).** `final_rec_layout`
(`simple_final_rec.f90`) hands the final `nparts` and `nthr` but not `ncunits`, so the final starts as many lanes as it has
parts. A planned run of the base has one part a lane and does not notice; `nparts=8 ncunits=4` as given would. At the counts
8 and 12 on PfCRT and 12 on EmbB the final failed: 8 lanes at box 300 leave each 2.67 GB of the card for a lattice of 2.76.
A count above the children's lanes (7 on PfCRT, 10 on EmbB) therefore needs `ncunits` handed over, which is Phase 1's to
do. For the measurement only the scratch build got that line, before the three runs were repeated and before seeds 2 and 3;
the failed runs are kept (`scratch/runs/over_cnt*`), and the rule is unchanged.

**The count for 3D: the fewest lanes of any stage.** Applied as frozen, by `scratch/keep/tools/rule.py`
(`scratch/logs/rule.txt`). `solve3D mlx=yes`, wall seconds of seeds 1, 2, 3; the fewest lanes are 4 on both sets, at 2,500
directions, in every run of the base. The bar is the base's mean plus its range.

| Set | Count | Seeds 1, 2, 3 | Mean | Bar | Verdict | Seconds a pass |
| --- | --- | --- | ---: | ---: | --- | ---: |
| PfCRT | base, a plan a stage | 622, 682, 628 | 644 | 704 | | 5.64 |
| | 4 | 579, 639, 604 | 607 | | passes | 5.50 |
| | 8 | 764, 808, 724 | 766 | | fails | 6.81 |
| | 12 | 932, 842, 942 | 905 | | fails | 7.98 |
| EmbB | base, a plan a stage | 505, 540, 555 | 533 | 583 | | 4.93 |
| | 4 | 522, 504, 478 | 501 | | passes | 4.71 |
| | 8 | 571, 588, 538 | 566 | | passes | 5.37 |
| | 12 | 595, 626, 604 | 608 | | fails | 5.90 |

- 4 would pass without the range too: its means are 36 and 32 s below the base's. That is no measured gain: three seeds,
  and part of it is fewer passes (331 against 342, 319 against 324).
- The maps agree at every count: FSC=0.143 of the final base pair 3.88 or 3.93 A on PfCRT and 3.61 or 3.66 on EmbB.
- 8 and 12 are slow where a stage has fewer lanes than parts. A lane then runs its parts in turn, and today its store holds
  the spectra of one part only, so every pass reads and sends every raw image: on PfCRT at 8, 6,043 MB a pass at boxes
  130 and 160, where the base has 162 and 5. Section 4's "its store holds those of all of them" is not what the base does.
- "The fewest lanes" is known only from the plans of all stages, so the controllers must plan them all before the first.
- Not covered: a node or a set where the fewest lanes are 1 or 2. In 2D on PfCRT two parts were slow (section 2).
- The runs at 4 of seed 1, and EmbB at 8 of seed 1, are from the scratch build before the final's `ncunits` line. They
  have as many lanes as parts, so the line changes nothing there.

**The same passes on the CPU route** (`mlx=no`, always 19 lanes of 5; medians, seconds; seed 1, PfCRT 3D seed 3):

| Run | Pass, by stage | Preparing |
| --- | --- | --- |
| PfCRT 2D | 1.9, 5.1, 3.3, 4.8 | 0.7 to 0.8 |
| EmbB 2D | 4.5, 23.3, 12.3, 20.0 | 1.5 to 1.9 |
| PfCRT 3D, boxes 88 to 160 | 1.4, 1.7, 10.5, 11.2, 55.1, 16.2, 18.8, 22.8 | 0.3 to 0.9 |
| EmbB 3D, boxes 88 to 128 | 1.1, 1.5, 5.9, 7.3, 33.1, 8.6, 9.8 | 0.2 to 0.4 |

**The charge of a 3D part against its measured MLX peak**, GB a lane (the charge holds the safety factor and the cache
allowance). PfCRT, boxes 88 to 160: 0.5, 0.8, 3.0, 3.8, 8.4, 5.4, 6.5, 8.7 against 0.3, 0.6, 0.9, 1.0, 2.9, 1.7, 2.1, 2.6.
EmbB, 88 to 128: 0.5, 0.8, 3.1, 3.3, 7.5, 5.1, 5.9 against 0.3, 0.6, 0.5, 0.8, 2.9, 1.4, 1.8. In 2D the measured host
memory is above its charge in every stage but the last: up to 1.96 GB a lane against 1.75 on PfCRT and 1.92 against 1.75 on
EmbB. Phase 2, whose exit asks for the memory within the charge, meets this in the base.

**The base's spread, frozen for Phase 1 (2026-12-26 03:50)**, `nparts=0`, seeds 1, 2, 3 (`scratch/keep/tools/spread.py`,
`scratch/logs/spread.txt`). A mean of Phase 1 is no worse than mean plus range (classes: mean less range). Resolution is the
mean over the populated classes in 2D and FSC=0.143 of the final base pair in 3D, both in A.

| Workflow | Wall, s | Mean, range | Resolution: mean, range | Classes: mean, range |
| --- | --- | ---: | ---: | ---: |
| PfCRT 2D, `mlx=yes` | 116.5, 115.4, 116.8 | 116.2, 1.4 | 18.83, 4.75 | 66.3, 9 |
| PfCRT 2D, `mlx=no` | 145.1, 145.6, 145.2 | 145.3, 0.5 | 18.29, 5.28 | 68.0, 3 |
| EmbB 2D, `mlx=yes` | 273.7, 265.2, 263.2 | 267.4, 10.5 | 22.52, 1.48 | 198.3, 1 |
| EmbB 2D, `mlx=no` | 542.0, 545.0, 547.1 | 544.7, 5.1 | 18.95, 2.11 | 199.0, 3 |
| PfCRT 3D, `mlx=yes` | 621.9, 681.8, 627.7 | 643.8, 59.9 | 3.90, 0.05 | |
| EmbB 3D, `mlx=yes` | 505.4, 539.5, 555.3 | 533.4, 49.9 | 3.63, 0.05 | |
| PfCRT 3D, `mlx=no` | 2,355.7, 2,225.4, 2,080.9 | 2,220.7, 274.8 | 3.91, 0.05 | |
| EmbB 3D, `mlx=no` | 1,218.2 (seed 1 only) | no range | 3.61 | |

- EmbB 2D `mlx=yes` seed 1 is the repeat, as decided above. The first run took 333.5 s with 192 classes at 21.91 A; with it
  the wall mean is 287.3, the range 70.3. The repeat has three slow iterations (20 to 22, about 8 s), not ten.
- Two CPU runs of PfCRT 3D had a security scan at about 1.2 threads beside them in 22 and 18 % of the samples. The table has
  their repeats, without it: 2,355.7 and 2,225.4 s against 2,350.3 and 2,211.3.
- The ranges of PfCRT 2D's wall time are 1 % and less. A miss by a second or two there is within what three seeds can show
  by chance; it is still a miss, and is reported as one.
- PfCRT `solve2D` is inside the 15 % window set for the build and the machine.

**For Phase 3, the share served against the share held: 2 points a pass, over its parts.** Calculated, not measured, in place
of the guessed 5: where the draw does not depend on what is held, the smallest pass here (10,010 particles) has a standard
deviation of 0.5 points. In 2D without sampling every particle is visited and the two shares are equal.

**What else was checked, and found.**

- *Identity: every declared output is the same between two runs of the base*, in all six cases. The final `input.simple`
  differs in bytes, only by the time in its job history; it stays in the gate, compared segment by segment with the
  history's date and time left out (`scratch/keep/tools/compare.sh`, `projcmp.sh`; reports `scratch/logs/cmp_*.txt`). Two
  different runs do compare as different. `*.mrcs`, `*.box` and, in 2D, the manifest are not written in these cases. The
  references of Phases 2 to 5 are in `scratch/keep/identity`.
- *`test=gpu_route mlx=yes`* passes (`scratch/tests/gpu_route_base/log`). `solve2D nparts=0` is complete in every run above.
- *3D through the shared cut:* two parts of 96 threads at box 300, one at a time, cut 4,800 to 2,459 and end; two of 48 at
  once are not cut (batch 2,099). `scratch/tests/cut3d*`.
- *`mlx=no` against `mlx=yes`*, one `refine3D` pass from the same start: FSC=0.143 at 4.20 and 4.25 A, orientation overlap
  0.63 and 0.58, the same direction for 12,353 of 16,905 particles (73 %). Each route agrees with itself in both layouts.
  Whole runs end at the same resolution, the CPU route with less overlap (0.88 against 0.91 on PfCRT). This is the base,
  recorded and not judged.
- *The plan counts deselected particles* (state 0), so the parts' ranges and charges are larger than the work.

**Exit.** The table: above. The identity gate: met. The count for 3D: taken by the frozen rule. The spread: frozen; EmbB 3D
on the CPU has one seed, as planned, so Phase 1 can report it but not judge it.

**Decisions made in this phase.** The project file stays in the identity gate through a comparison without date and time.
One repeat replaces EmbB's disturbed run, which makes the bar stricter. The scratch build got the final's `ncunits` line and
three runs were repeated. The share in Phase 3 is 2 points.

**What it means.** One part count for a `solve3D` run is possible at no loss here, if it is the fewest lanes of any stage. Counts
of 8 and 12 cost 6 to 41 %, because a lane with several parts keeps the spectra of one. In 2D preparation is half of a GPU pass and
every pass sends every raw image, so the store of Phase 2 has that to gain; in 3D it is gained already where the draw is
sticky, and EmbB's free draws from box 112 on are what is left.

Files changed: this note. Not run: the Mac half of anything, which this run cannot reach.

### Phase 1

**2026-12-26. Built, stopped at its last exit item, and dropped by the maintainer.** Nothing of it is in the tree. The diff
against `e36fe75be` is `review/full_after_1.diff` in the run's directory, with the runs and logs under `scratch/`. It conflicts
with the master of 2026-12-26 in the three planner modules of `src/main/resources/` and in the resources policy.

One count for a whole run worked in all five programs, and a fixed `nparts` gave the base's bytes. Four of the 18 bars frozen
in Phase 0 were missed, all in 2D. The base, run again beside it, missed two of the same four, and a third by 0.03 s.
Mean wall seconds, GPU route:

| Workflow | Pairs | Parts, base and new | Base | New |
| --- | ---: | --- | ---: | ---: |
| PfCRT 2D | 6 | 19 then 13; 14 | 118.3 | 119.6 |
| EmbB 2D | 6 | 19 then 14; 14 | 276.2 | 252.7 |
| PfCRT 3D | 3 | 19 to 4 by stage; 4 | 641.1 | 653.5 |
| EmbB 3D | 3 | 19 to 4 by stage; 5 | 534.6 | 512.4 |

- EmbB 2D is the one gain outside the scatter: every new run was faster than every base run.
- On the CPU route the parts are 19 in both, and no difference stands out of the scatter.
- Three runs are too few for a bar of 1 % on `solve2D`: the master's slow assemblies (up to 14 s a run) and a pause of
  about 7 s at the start or end of the process scatter the times. The next run asks for 20 %, which three seeds can show.

### Phase 2

The run's directory is `~/agent_runs/particle_store_2d` on the Blackwell host; paths below are under it.

**2026-12-26. The base.** `4a9be1fc1`, mlx-fortran `bb8a7ce`, CUDA 13.0, GCC 15.3.0; fast gate 15 of 15
(`scratch/logs/build_base.log`). Frozen as `scratch/keep/installs/base`.
`solve2D mlx=yes nparts=0`, seeds 1 to 3, after a warm-up of each set, no outside process in any sample
(`scratch/logs/queue_base.log`, `scratch/runs/b0_*`, `scratch/keep/tools/passes2d.py`):

| Set | Wall, s | Mean | Preparing particles, s (slowest part, 30 passes) | Share of the wall | Mean the verdict asks for |
| --- | --- | ---: | ---: | ---: | ---: |
| PfCRT | 112.3, 112.8, 115.6 | 113.6 | 48.3, 48.0, 48.5 | 42 to 43 % | 90.9 or less |
| EmbB | 259.6, 261.5, 274.1 | 265.1 | 119.4, 119.9, 119.9 | 44 to 46 % | 212.1 or less |

Both shares are above the 20 % under which no store could pass. A pass prepares for 1.6 s of 2.6 on PfCRT and 4.0 s of 6.6 on EmbB.
The verdict runs its own base in turn with the new build; the last column is an orientation, not the bar.

**2026-12-26. The smallest 2D store, on the GPU route.** A 2D pass in a resident lane opens the store after its batch and its
lane budget are cut, fills it once from the raw images and prepares every batch from it. Frozen as
`scratch/keep/installs/store1`; its diff is `review/verdict_store1.diff`. The first build (`s1`) gave the base's output but did
not serve as asked, and two things were changed before any verdict:

- *The release at REST.* Each stage of `solve2D` is a run, and a lane dropped its store at each: five refills on PfCRT where the
  lanes ask for one. Now a lane keeps its store over a REST. It gives it back at a second REST without a part between, or when
  the next run's first part is no matcher's.
- *Both noise regions.* A centring 2D pass changes a particle's noise region when its shift settles, and 14,065 of 16,905
  spectra were made again in pass 7. The 2D store holds the spectrum of both regions, made from one upload, so a change of
  region reads nothing and the values stay the base's to the bit. Where both do not fit the budget it holds one. 3D holds one,
  its charge unchanged.

Evidence that it is right: fast gate 15 of 15 (`scratch/logs/build_s2.log`); `2d_gpu` and `2ds_gpu` give the base's files (95 and
98) and project; `test=gpu_route mlx=yes` 19 of 19 suites (`scratch/logs/gpu_route_s2.log`); the static gate passes. Records of
a run on each set (`scratch/runs/rec_s2_pf2`, `rec_s2_em2`): raw images are read and sent in pass 1 and in pass 6, where the lanes
change, and in no other pass. On real data the base does not repeat its own output to the bit, so identity rests on the two cases.

Both records runs were the first of their install on the set, in which the alignment programs' first use costs about 5 s (PfCRT)
and 8 s (EmbB), as in the base's own warm-up of EmbB. `pairs.sh` warms PfCRT alone; `store1` gets the warm-up of EmbB that the
base had in `base.sh`, before the queue. The script and the rule are unchanged. The records runs' wall times were seen before the
verdict: 93.1 and 198.9 s; nothing was changed after them.

**2026-12-26. The verdict runs start** (`pairs.sh store1`, once; `verdict.py b1 n1`).

**2026-12-26. The verdict: PASSED.** `scratch/logs/queue_verdict.log`, `scratch/runs/b1_*` and `n1_*`, no outside process in any sample.

| Set | Base, s (seeds 1 to 3) | Mean | `store1`, s | Mean | Less time | Preparing, s | Matcher passes, s |
| --- | --- | ---: | --- | ---: | ---: | --- | --- |
| PfCRT | 115.6, 126.2, 114.3 | 118.7 | 95.9, 87.5, 88.8 | 90.7 | 23.6 % | 48.2 to 17.9 | 84.4 to 56.8 |
| EmbB | 259.5, 268.8, 285.1 | 271.2 | 189.4, 190.9, 190.1 | 190.1 | 29.9 % | 119.7 to 43.5 | 207.4 to 137.1 |

PfCRT's margin leans on the base's noise: its second run lost about 10 s in assembly and outside the iterations. Against the mean of the
earlier base runs (113.6 s) the store is 20.1 % faster on PfCRT and 28.3 % on EmbB. The matcher's own time, which does not
vary, fell by 33 and 34 %.

**2026-12-27. Phase 2 finished.** The verdict's build passed; what follows was done after it. The final build is
`scratch/keep/installs/s5`; `s4`, which the timings use, differs from it in one term of the memory charge.

*Changed after the verdict.* The CPU route takes the store. A run of `refine2D` keeps its store over a REST and any other run gives
it back, since 3D's boxes change between stages and its master needs the room for the final. The estimate of a 2D lane has what its
process holds, the GPU library's host memory (0.8 GB on a card with its own memory), the batch on its way up and the reader's
window. The store is a spare term: charged as fixed it refused a node of 8 GB that runs without it, which section 9 forbids. The
matcher opens it with what the lane's share has beyond the part's charge.

Files: those of the table's rows for Phase 2, the four policies `particle_read_path`, `resources`, `mlx_backend` and `solve2D`, and
`AI_notes/notes/README.md`.

| Exit | Evidence |
| --- | --- |
| Identity with the base, same lanes and batches | `2d`, `2ds`, `3d` on both routes, files and project (`scratch/logs/s4_id.log`); the four 2D cases on `s5` (`s5_queue.log`); 30 passes on the real PfCRT particles, one thread a part, `mlx=yes`, on `store1`: 154 files to the bit (`runs/det_*`) |
| From pass 2 on no raw image read or sent while nothing changed | passes 1 and 6 alone, on PfCRT, EmbB and FlhB (`passes2d.py`). Pass 6 has two causes: the lanes change, and the search starts to centre, which moves every particle to the box's region; it is filled again with fixed lanes too |
| Host memory within the charge | the largest measured of the estimate: GPU parts 1.03, CPU parts 1.00, under the safety factor of 1.10 (base 1.2 and 1.3, 2.8 in the first pass; `hostmem.py`) |
| Wall time | the verdict above; again on `s4`: PfCRT 119.2 to 86.8 s, EmbB 264.1 to 203.4 s; FlhB seed 1 717.7 to 464.0 s |
| CPU route no slower on PfCRT | 153.3, 151.1, 141.3 to 137.5, 133.7, 131.3 s |
| Tests | fast gate 15 of 15, `test=gpu_route mlx=yes` 19 of 19 (`gpu_route_s5.log`), static gate; every planted error fails its check (`scratch/logs/plant.py`, `build_p1b.log`, `build_p2.log`, `build_p3.log`) |

*The second pairs, as run.* The machine's security scan slowed the disk in three of the twelve runs (new EmbB 392.6 and 264.4 s, base
PfCRT 196.7 s; assembly and JPEG 90 to 218 s, the matcher as always). With them the means are PfCRT 143.8 to 86.3 s and EmbB 266.3
to 287.9 s. The numbers of the table have those three pairs run again in turn (`b3_`, `n3_`). FlhB's first base run, 1088 s, read
its file from a cold disk and was run again.

*Correction.* The mask does not change at stage 3 when `mskdiam` is given: the estimate is adopted only for `mskdiam=0`.

*Meaning.* `solve2D` reads its particles once a layout, and its matching takes a third less time on the GPU with the same result.
What is left of preparing is the kept spectra going up: 0.43 of 1.57 s a pass on PfCRT, 1.10 of 4.03 on EmbB, 2.65 of 9.98 on FlhB.
Phases 4 and 5 were decided on these numbers ("The decision of 2026-12-29"); the report is `particle_store_report.md`.

### After Phase 2: a 2D store with room for the whole part

**2026-12-27. Built and measured.** Asked for by the maintainer after a benchmark of
`af76b90e4` on TAT (463,070 particles, box 208, `ncls=150 mskdiam=150`): above `nsample` a pass takes 200,000 particles and the next
prefers those left out, while the store emptied every slot whose particle was not in the pass. Every pass from 6 on read raw images.

*What changed.* `begin` takes `nroom`, the particles the passes draw from. The 2D matcher gives its part's count. Where the budget
holds them all, a spectrum stays while its particle sits passes out, and a stack seen to have changed takes along those too. Where
it does not, the store is that of the pass, as before: a fixed share of a part is still Phase 3. The layouts do not change, since
the plan charged the whole part's store already; the part's record now does as well (`nstore`). 3D does not ask for room.

*Identity.* PfCRT, `ncls=20 nsample=5000 nparts=4 nthr=1`, seed 1, against the committed code: every output the same to the bit,
162 files on the CPU and 161 on the GPU, the project file left out. The two builds must have the same mlx-fortran: `main` moved
from `bb8a7ce` to `f3f95cd` (batched 2D inverse FFTs) during the work, and with it the GPU outputs differ from pass 1 on.

*Time.* TAT, `mlx=yes nparts=0`, both builds on `f3f95cd`, one warm-up each, then in turn. RTX PRO 5000 (48 GB), 56 cores, 251 GB.

| | Seeds 1, 2, 3, s | Mean, s | Pass 10 to 30, s | Particles made, passes 6 to 30 | Raw read, GB a run |
| --- | --- | ---: | ---: | ---: | ---: |
| Committed | 911, 900, 901 | 904 | 26.4 | 3.91 million | 1,314 |
| With room | 674, 682, 683 | 680 | 16.6 | 463,070 | 277 |

24.8 % less time. The parts' host peak is the same (69 GB), since the last pass held a store of all particles already.

*Tests.* Fast gate 15 of 15, `test=unit_parallel` and the static gate pass; the new checks fail with the old rule planted, and with
the changed stack ignored. `test=gpu_route mlx=yes` fails one check of `network device` (the volume's gradients), and so does the
committed code on `f3f95cd`; whether it fails on `bb8a7ce` was not run.

*Carried onto the policy of 2026-12-27, 2026-12-28.* The plan's grant, the store filled in part and the count of selected particles
stand as they are. `nroom` counts the part's selected particles, as the plan does: counting records, a project with unselected ones
could ask for more than its grant and get the store of the pass. PfCRT against `29e4daae6`, both on `f3f95cd`, `nthr=1`, seed 1:
class averages and particle records are the same to the bit on the CPU and the GPU, and on a planned layout with 11,000 of 16,905
particles selected; the spectra made fall from 135,124 to 21,905, from 135,124 to 38,810 and from 111,193 to 16,000. With the store
cut in a scratch build to a part of the pass, and to the pass without the part, the class averages are the same too.

*TAT on the policy, 2026-12-28.* `a173f0d70` against the same tree with the seven store files of before, `mlx=yes nparts=0`, one
warm-up, seeds 1 and 2 in turn, on the machine above: 898 and 901 s without the room, 670 and 687 s with it, 24.6 % less (means 900
and 678). Passes 10 to 30 take 16.2 s in place of 26.3, passes 6 to 30 make 463,070 spectra in place of 3.91 million, and a run reads
277 GB of raw images in place of 1,314. The plan gave every lane the store of its whole part (22 lanes at 1.0 GB, then 14 at 3.0 GB)
and the parts' host peak stays at 69 GB. The last pass took 72.8 s in place of 62.7, cause not looked for. A system security scan
read the disks for part of the time.

*TAT on the CPU and the GPU, 2026-12-28.* `a173f0d70`, `nparts=0`, seeds 1, 2 and 3, the stack in the file cache throughout, on the
machine above: 1647, 1657 and 1640 s with `mlx=no` (mean 1648), 670, 687 and 675 s with `mlx=yes` (mean 677), a factor of 2.43.

### The last pass takes the card's spectra

**2026-12-28. Built and measured.** The last pass is `greedy`, which had no GPU route (it has one since, see the last section of
[solve2D on the card](../completed/solve2D_on_card.md); what follows holds for a last pass on the host). Its layout, masks and particles are those of the
pass before, and its lanes held every spectrum; the store was emptied because another route had made it, and 80 GB were read again.

*What changed.* A host pass keeps a store in the card's form and takes its spectra. The two forms differ by the phase origin, a sign
alternating with h+k, which `turn_origin` applies on the way in and out. A card pass still takes only its own form. The host then
works on what the card prepared: equal to its own within float32 rounding, no longer to the bit.

*Results.* PfCRT, `ncls=20 nsample=5000 nparts=4 nthr=1`, seed 1: all files up to the last pass are the same to the bit. In the last
pass classes, in-plane angles and the class resolutions compared are the same; the median shift gap is 2.4e-7 px, and 9 of 16,905 particles
move by 0.001 to 0.08 px, where the shift search stops elsewhere on a flat optimum.

*Time.* The last pass, `mlx=yes`, the stack in the file cache, one pair of runs each:

| | Before, s | After, s | Read before, GB | Read after, GB |
| --- | ---: | ---: | ---: | ---: |
| PfCRT, two runs side by side | 20.0 | 15.0 | 6.1 | 0 |
| TAT | 61.8 | 53.7 | 80.1 | 0 |

The whole TAT run took 658 s in place of 664. The gain with the stack on a cold disk was not measured.

*Tests.* Fast gate 15 of 15, `unit_parallel suite=particle_spectra` 273 of 273; the new checks fail with the sign left out and with the
old rule planted. On an Apple M3 Pro (Metal) `gpu_route` passes 3,575 of 3,575 and the card's crop is the host's to 2.6e-7 (2.5e-7
with CUDA). With CUDA `gpu_route` fails one check, the gradients of the `volume` network: block 3's gate biases differ by 3.2e-2 for a bound
of 2e-2. With `MLX_ENABLE_TF32=0` the gap is 1.6e-6, so it is the card's reduced-precision products and not the gradient.

*`solve2D` on Metal.* M3 Pro, 18 GB shared by the CPU and the GPU, one run each. With 5,000 PfCRT particles (`ncls=10 nsample=2000 nparts=2
nthr=3`) the last pass keeps all of them and reads nothing. With all 16,905 (`ncls=20 nsample=5000 nparts=0`) `mlx=yes` takes 88 s and `mlx=no`
91 s, with class resolutions alike, but the GPU lanes' store does not fit: the last pass got 0.1 of the 1.1 GB a lane, kept nothing and read
6.2 GB. With `nparts=1` no pass uses the store.

*Open.* On a machine short of memory the plan runs two GPU lanes with a store of 0.1 GB where one lane would have more room: which is
faster was not measured. 3D's free draws may gain the same way.
