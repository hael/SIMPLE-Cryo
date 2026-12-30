# flex_pca on a CUDA card: state maps, insertion and plane preparation

Status, 2026-12-30: done on Blackwell and on master (`994339c7c`); the [report](flex_cuda_report.md) is the verdict. The deconvolution below is a
follow-on (`8f25cc495`). Open: Metal, H200, A100, L40S. Base: `0b318d32b`. Supersedes: none. Continues the open NVIDIA items of
[flex_fit_gpu](../completed/flex_fit_gpu.md) and [flex_distributed_gpu](../completed/flex_distributed_gpu.md). Depends on: the PCG
reconstruction's GPU route (validated on this card by the hemoglobin solve3D of 2026-12-29: yes; for
`m_estimator=flex` on CUDA: no, on Metal only).

Terms. *R1* is the default recipe: K = 10 components, `nparts=0`, UMAP on. *R2* is the recipe of Afan's report of
2026-12-29: K = 20, `lp=20`, `npreimages=5`, `umap=no`, 24 cores. A *tap* is one sample's contribution to one slot of
the packed lattice.

## 1. Why

Afan measured `mlx=yes` at 0.94 to 1.17 times the CPU's speed at box 64 on H200, A100 and L40S (EMPIAR-10180, 46,783
particles, R2), with correct results, and traced the loss to insertion. On the RTX PRO 5000 Blackwell of `new-box1` the
hemoglobin set (200,457 particles, box 192, R1) already runs 1.45 times faster than the CPU (390 against 564 s), and
insertion is not what limits it. One run per arm, `/usr/local/data2/hans/flex_cuda_test/{yes,no}`, `BENCH/`:

| Stage of R1 (s) | `mlx=yes`, 19 lanes | `mlx=no`, 22 lanes | Runs on with `mlx=yes` |
| --- | ---: | ---: | --- |
| State-map delivery | 175.4 | 210.8 | CPU |
| Paired iterations (4) | 66.5 | 162.8 | mixed, split below |
| UMAP readouts (two) | 68.0 | 71.5 | CPU |
| Contrast embedding | 30.3 | 37.2 | CPU |
| Deconvolution | 13.9 | 27.6 | CPU |
| Joint fit | 11.9 | 22.7 | mixed |
| Paired setup | 8.6 | 10.5 | CPU |
| Everything else | 12.2 | 19.2 | |
| Total | 386.8 | 562.3 | |

Worker medians summed over the five rounds: reading and preparing planes 33.3 s, insertion 8.5 s, E-step with its banks
2.6 s. So in R1:

- A free insertion would save about 2 % of the run. Delivery is 45 %.
- Delivery's worker (part 1: 118.6 s) spends 80.0 s accumulating and 29.0 s preparing; the assembly takes 47.4 s, of
  which 26.3 s are the two solves. All of it has a GPU route that `deliver_state_maps` never asks for: it does not
  forward `mlx`.
- Planes are prepared again in every round, and once more for the embedding.

R2 differs where it hurts insertion: its cost grows with the channels, K(K+1)/2 + 2K, 250 at K = 20 against 75 at
K = 10, and few lanes leave the host's list building exposed. R2 has not been run on this card.

What the code check confirmed in the report, at the base: `insert_tiles` packs, submits and waits one tile at a time;
`mlx_from` allocates with `cudaMallocManaged` (MLX's `CudaAllocator::malloc`), while kernel outputs come from the
device pool; the kernel removed in `6642aaefa` scattered with `atomicAdd`. What it corrects: 180 tiles a pass at the
report's 46 ms a launch are 8.3 s of kernel time, so building the lists on the card cannot by itself reach the
report's estimate of 3 to 5 s. The gather has to become cheaper too.

## 2. Contract

- `mlx=no` makes no MLX call and keeps its bytes at one thread in every phase.
- `mlx=yes` stops on refusal and `auto` falls back stage by stage, as `mlx_flex_policy.md` says. After work has
  started nothing is replayed on the CPU.
- No atomic addition and no library matrix product. A device sum has one fixed order (particle, operator, h, k),
  whatever the tile, the lanes or the batch.
- One kernel text for Metal and CUDA. No CUDA-only path beside it.
- Workers never write the project. Delivery stays `run_rec3D` on its own command line, after the fit's session closed.

## 3. Decisions and rulings

Approved by the maintainer with the plan on 2026-12-29.

1. The work is done on `new-box1` in `~/src/SIMPLE` (clean, at the base), as one uncommitted diff. The base's
   installed build is copied to `/usr/local/data2/hans/flex_cuda/base` first. Runs go to
   `/usr/local/data2/hans/flex_cuda/runs`.
2. The input is `8_solve3D/hemoglob_selected.simple` of the hemoglobin project, **copied** into each run's folder:
   flex_pca writes labels and maps into the project it is given. `8_solve3D` itself is only read.
   The baseline above used `7_selection`'s project, whose `ptcl3D` poses may differ, so R1 is measured again.
3. Order: delivery, insertion, planes. Phase 0 may reorder 2 and 3 on its numbers and says why.
4. Delivery forwards the user's `mlx` key (`no`, `auto`, `yes`), with no new parameter. Its lanes come from its own
   resource plan at the native box, not from the fit's part count, when `nparts=0`.
5. Insertion keeps the ordered gather. The lists move to the card; the atomic scatter does not come back.
6. The key's default stays `mlx=no`. Changing it is a separate decision after Metal has been measured.
7. UMAP (68 s) stays on the CPU and out of this plan. `umap=no` removes it.

Defaults taken without a question: seed 20261229 as in the baseline; the folder and note names.

## 4. Not in this plan

`mode=tree` (Afan's); UMAP and the deconvolution; the E-step's numerics; a GPU path for particle reading;
patching MLX's allocator; `cls_expansion` and `trajectory_denoise`; the polar-matching bound that fails at 3.1e-5
against 2e-5 on every CUDA card (a separate precision question; it is recorded, not judged).

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | measurement | two runs an arm, spreads recorded, thresholds frozen |
| 1 | result-changing under `mlx=yes/auto`, identical under `no` | map comparison, memory, identity |
| 2 | result-changing within the insertion test's bound | `flex_insert_device`, both recipes, identity |
| 3 | identical | bytes at one thread; memory within the plan |
| 4 | planner only | `resource_plan` suite |
| 5 | conditional | as Phase 2 |
| 6 | verdict, Metal, documents | section 6 in full |

## 6. Acceptance

- *Identity:* `nthr=1`, `mlx=no`, on a fixed subset of the set; the files the base repeats in two runs, byte for byte.
- *Insertion:* the bound the tester already holds, twice the host's float32 error against the double-precision
  scatter (measured, frozen in `flex_fit_gpu_report.md`). Repeats and different tile sizes agree in bytes.
- *Science, `mlx=yes` against `mlx=no`:* the baseline pair gave the same labels and state-map correlations of 1.0000.
  Phase 0 measures the same comparison between two `mlx=no` runs and between two `mlx=yes` runs. A later build may
  not be further from `mlx=no` than twice the larger of those spreads, or than the base's own GPU-to-CPU distance.
- *Speed:* medians of three interleaved runs an arm on the otherwise idle box, load recorded. A phase keeps its code
  if the stage it changes takes at least 30 % less wall time (the repository's rule for a second path) and the whole
  run is not slower in either recipe.
- *Memory:* measured peaks within the plan's charge, for the device and for the host.
- *Reported, not gated:* the state maps of each phase's last run, with their paths, for the maintainer's eye; the
  speed on H200, A100 and L40S, which only Afan can measure.

## 7. Common rules and stop conditions

- No tolerance is relaxed and no parameter added without a ruling. Comments in code cite no document.
- One GPU job at a time during a timed block, nobody else's process is stopped. The card also drives the desktop.
- Before a kernel is written: the CUDA guide's pages on unified memory and memory performance, and
  `custom_kernel.cpp` and `allocator.cpp` of the MLX the build pins. The published MLX page on CUDA kernels says
  nothing on evaluation order or on initialising outputs, so the source decides.
- Stop and report when: the base fails its own acceptance; a stage tolerance would have to move; an atomic is the only
  way left; a file outside the table needs an edit; delivery's maps differ by more than section 6 allows.
- No ruling waives: identity at `mlx=no`; the build without MLX; `scripts/check_tree.sh`; `test=gpu_route mlx=yes`
  on this card.

## 8. Phases

- **Phase 0, baseline.** Build Release and Debug with tests at the base; `gpu_route` and the fast gate.
  1. R1, `mlx=yes` and `no`, two runs each.
  2. R2 on hemoglobin, box 64, `nparts=0` and `nparts=1`, both arms. This shows whether the report's profile appears
     here. Box 128 at K = 20 needs about 64 GB and cannot run on this 48 GB card; box 128 is run at K = 10.
  3. R1 `mlx=yes` with `cache_dir` on local disk: the existing cropped-plane cache, no code, prices Phase 3.
  4. The delivery alone, replayed from the published weights with `reconstruct3D m_estimator=flex`, `mlx=no` and
     `yes`: prices Phase 1 before any edit.
  5. The third paired iteration's solve took 9.5 s against 1.4 to 1.7 s in the others: find out why.
  6. A timeline of R2. Nsight Systems was not found on this box; without it, the benchmark laps, the traffic record
     and `nvidia-smi dmon`.

  Exit: a table per recipe and arm with spreads, the frozen numbers of section 6, and the order of Phases 2 and 3.
- **Phase 1, state maps on the card.** Forward `mlx` in `deliver_state_maps`; let the reconstruction plan its own
  lanes; admission of the assembly's solve; refusal and fallback per key; the log names delivery's route separately.
  Exit: every part and the assembly report the GPU in R1, section 6 holds, `flex_pca_blobs nthr=4` passes with
  `mlx=no`, `auto` and `yes`, and a refused reconstruction falls back under `auto` and stops under `yes`.
- **Phase 2, insertion.** Three steps, each measured on R2 before the next; a step that gains nothing is taken out.
  1. *Wider gather.* A thread takes a slot and a block of channels instead of one channel, so a tap is read once a
     block instead of 75 or 250 times. Same order, same bytes.
  2. *Lists on the card.* Send rotations and per-particle scales only; the residuals are already held there. A
     counting kernel, a prefix sum and a filling kernel in which each slot finds the samples that reach it, by the
     plane and window tests `rec_insert_device_mlx` already uses, in the host's order. Period wrap and symmetry are
     covered or the tile takes the host's lists. Its cost against the sort it replaces is unknown: that is the risk.
  3. *Overlap.* `mlx_async_eval` with at most three tiles in flight, as the reconstruction's insertion does, counted
     in `flex_insert_fit`.

  If step 2 fails its speed rule, the fallback is host packing of tile n + 1 while tile n runs.
  Managed memory is not attacked directly: with step 2 the 216 bytes of taps a sample are no longer uploaded.
  Exit: the insertion suite on this card, R2's insertion at least 30 % faster, R1 not slower.
- **Phase 3, prepare planes once.** A resident lane keeps the planes it prepared in the first round for the later ones
  and, where the shards match, for the embedding. Native planes of this set take 75 GB of host memory (20 bytes on
  193 x 97 points, 200,457 particles) against 232 GB planned; cropped ones about a ninth. The plan charges them and
  leaves them out when they do not fit. The cropped form goes only if it keeps the bytes.
  Exit: bytes at one thread, preparation counted once per particle in the record, host peak within the charge.
- **Phase 4, planner at box 128.** The plan charges the master's solve and a cache of the same size, times 1.17, while
  the pass itself already cuts the cache to the room that is left (`lend`). Charge the solve with its safety factor
  and give the cache the remainder, not below its floor. Exit: the described 141 GB card admits K = 20 at box 128,
  one that cannot hold the solve is refused, and the peak of a box 128, K = 10 run here is within the charge.
- **Phase 5, only if Phase 0 shows it.** The report has the coupled solve and the paired setup about three times slower
  than the CPU at `nparts=1`. In R1 the solve is faster on the card (1.4 to 1.7 against 15.1 to 17.7 s in three of
  four iterations) and the paired setup is no slower. If R2 reproduces the loss, find the lap that causes it.
- **Phase 6, verdict.** Section 6 in full on the final build; the build without MLX; `gpu_route`, `flex_pca_blobs` and
  the R1 pair on Metal; a short recipe for Afan's three cards; `mlx_flex_policy.md`, the skill's lines (proposed), the
  user guide's sentence, the index row, the report. Exit: a hand-over of an uncommitted diff with its
  `Review-before-push` judgement.

### File table

| File | What | Phases |
| --- | --- | --- |
| `src/main/flex/run/simple_flex_pca_project_gateway.f90` | delivery's key and layout | 1 |
| `src/main/flex/run/simple_flex_pca_application.f90`, `src/main/strategies/parallelization/simple_flex_pca_strategy.f90` | release before delivery, the retained planes' owner, log | 1, 3 |
| `src/main/resources/simple_flex_demand.f90`, `src/main/resources/simple_resource_plan_tester.f90` | delivery, held planes, the cache's charge | 1, 3, 4 |
| `src/main/flex/simple_flex_insert_device.f90`, its `_tester`, `mlx/simple_flex_insert_device_mlx.f90` | gather, lists, flight, sizes, tests | 2 |
| `src/main/flex/fit/simple_flex_pca_coupled_op.f90`, `src/main/flex/fit/simple_flex_pca_mstep.f90` | what a tile holds; the host's lists stay for the CPU consumer and the fallback | 2 |
| `src/main/mlx/mlx/simple_gpu_kb_window.f90`, `src/main/mlx/simple_gpu_traffic.f90` | shared window, categories (if needed) | 2 |
| `src/main/flex/fit/simple_flex_pca_planes.f90`, `src/main/flex/fit/simple_flex_pca_embed.f90` | planes held across rounds | 3 |
| `src/main/flex/mlx/simple_flex_solve_device_mlx.f90` | only if Phase 5 runs | 5 |
| `src/main/flex/run/simple_flex_pca_application_tester.f90` | delivery's routes and refusals | 1 |
| `scripts/mlx_cuda_text.py` | the new kernels' cases and plants | 2 |
| `AI_notes/policies/mlx_flex_policy.md`, `AI_notes/policies/resources_policy.md`, `docs/guides/process_heterogeneous_datasets.md`, `AI_notes/notes/README.md`, this note and its report | documents | 6, Progress each |

## Progress

- **Phase 0, closed 2026-12-30.** Base 0b318d32b, Release and Debug; two runs an arm on the otherwise idle box. Walls and
  stages in seconds, median (spread):

  | Stage | R1 GPU | R1 CPU | R2 `nparts=0` GPU | CPU | R2 `nparts=1` GPU | CPU |
  | --- | --- | --- | --- | --- | --- | --- |
  | whole run | 418.4 (20.5) | 458.2 (16.2) | 1025.1 (24.9) | 938.3 (9.7) | 823.3 (10.4) | 1396.4 (.2) |
  | paired iterations | 77.1 (6.2) | 92.5 (1.2) | 93.9 (3.7) | 167.4 (.9) | 136.4 (1.0) | 382.7 (1.0) |
  | joint fit | 11.9 (.4) | 19.5 (.1) | 20.0 (1.0) | 35.9 (.2) | 30.3 (.5) | 88.8 (1.8) |
  | contrast embedding | 34.5 (8.2) | 36.7 (3.6) | 28.4 (.2) | 28.8 (.6) | 27.8 (.1) | 28.3 (.4) |
  | reliability, deconvolution | 16.1 (.6) | 16.3 (.2) | 480.5 (4.0) | 459.8 (4.6) | 191.5 (5.3) | 481.9 (4.8) |
  | state map delivery | 183.9 (.9) | 196.4 (21.8) | 374.6 (22.7) | 217.6 (2.7) | 409.1 (1.7) | 386.7 (7.2) |

  - *Science, frozen.* Every arm repeats itself: labels and subspace the same, map correlations 1.0000, so the spreads are
    zero and the base's own GPU-to-CPU distance is the bound. R1: labels .9994, ARI .9981, maps 1.0000, subspace cosines
    at least .99995. R2 is ill-conditioned in the state placement: labels .415 at `nparts=0` and .794 at 1, and another
    number of states or components on the two routes. Its labels gate next to nothing; its subspace (.9945 to
    .99999) and stage times are used.
  - *Order: planes (Phase 3) before insertion (Phase 2).* On the card the planes take 62 to 70 % of a pass and the
    insertion 17 to 18 % at one part, 69 to 73 against about 10 s of a worker's 85 to 90 s in R2 and 33 against 8.6 s in R1.
  - *Phase 5 is skipped on its own condition:* at `nparts=1` the solve and basis update takes .7 to 3.0 s on the card and 3.6 to
    9.2 s on the CPU, and the paired setup 7.4 against 7.2 s.
  - *Timeline of R2:* the card is busy 15 % of the paired iterations at `nparts=0`, 11 % at 1, and not at all in the
    embedding and the delivery.
  - *The variable solve lap:* the card's solves take .1 to .4 s each; the lap also holds the host's basis update, which is what
    varies in R1 (1.2 to 12 s, the card idle). Which step of it, and why, is open.
  - *Delivery replayed from R1's weights:* 181.8 on the CPU against 164.0 s on the card. The parts take 129 against 53 s, but the
    reconstruction writes the project twice, each time waiting for the disk, beside 28 GB of the parts' raw sums.
  - *The plane cache (`cache_dir`), one run:* embedding 9.6 s, paired iterations 65.5 s, 41.3 s to build it.
  - `gpu_route` fails on the base in one assertion of the suite `network device` (3.20E-02 against 2.E-02), outside this
    plan; the flex suites pass.
- **Phase 1, measured 2026-12-30.** `deliver_state_maps` forwards `mlx`; with `nparts=0` it plans its own lanes at the native
  box, and `yes` stops in the plan, before the fit, on a card that cannot insert there. Every part and the assembly
  reported the GPU in R1; a refused reconstruction falls back under `auto` and stops under `yes`.
  - *The disk decided R1's delivery, not the card.* Each part writes its raw sums of every state, so 16 parts write four times
    what 4 do. Delivery replayed from the same weights, three interleaved runs each, whole program in seconds:

    | Parts | GPU | median | CPU, two runs |
    | --- | --- | --- | --- |
    | 4 | 69.2, 61.9, 74.8 | 69.2 | 189, 194 |
    | 8 | 122.7, 91.3, 100.8 | 100.8 | |
    | 16 | 167.0, 147.8, 119.8 | 147.8 | 178, 221 |

    A planned delivery on the GPU therefore asks for at most 4 lanes (`DELIVERY_NPARTS`); the CPU keeps every lane. The maps
    of 4 and 16 parts differ by 1.4E-07 rms.
  - Before that limit the delivery inside the run took 128 against the base's 184 s in R1 (nine runs of the same code: 114 to 192 s)
    and 67 to 76 against 383 s in R2, which has 4 parts by its 24 cores.
- **Phase 2, measured 2026-12-30, after Phase 3.** Only step 2 is in the code. Seconds a part over the paired passes of R2:

  | Step | Measured | Ruling |
  | --- | --- | --- |
  | 1, wider gather | its submission 6.4 against the base's 5.1 (R1 2.9 against 3.0) | taken out |
  | 2, lists counted, summed and filled on the card | insertion 2.37 against the base's 10.7 | kept: 78 % less |
  | 3, three tiles in flight | insertion 1.33 against step 2's 2.37, three rounds each | left out, confirmed by the maintainer 2026-12-30: one second of a 666 s run for .9 GB more a lane |

- **Phase 3, measured 2026-12-30.** Each worker and the master keep the prepared planes (`flex_plane_store`), in memory within the
  charge and in a file of the run folder beyond it. Medians in seconds, on the Phase 1 build in R1 and against the base in R2, where the
  gains of Phases 1 and 3 are separate laps:

  | Stage | R1 before | R1 after | R2 before | R2 after |
  | --- | --- | --- | --- | --- |
  | plane preparation, a part | 30 to 31 | 6.3 to 6.4 | 66 to 70 | 13.1 to 13.6 |
  | paired iterations | 57.7 | 42.6 | 95.3 | 55.9 |
  | joint fit | 12.0 | 7.1 | 20.5 | 7.4 |
  | contrast embedding | 42.0 | 5.9 | 28.3 | 9.2 |

  - Exit: at one thread `mlx=no` keeps the base's bytes (110 of 110 and 109 of 109 files); each particle is prepared once, and the
    plane files are read and deleted. The master's fold and solve intervals pass their own host charge by up to 1.37 times; the base does
    so too (1.18 in R1, 1.54 in R2's embedding).
  - Science against the base's GPU runs: labels and ARI at least .9998, maps 1.0000 in both recipes.
- **Phase 4, measured 2026-12-30.** The plan charges a master solve once under its safety factor, and its cache what the card has
  left (`solve_charge`). A described 141 GB card admits K = 20 at box 128; one GB short of the solve is refused. Box 128 at K = 10
  ran here in 449.8 s: 4 lanes of 28 threads, the card's peak 40.3 of 47.8 GiB, the solve's 13.0 GB under a bound of 27.7 GB, its cache at
  most 22.5 GB.
  - *Found by that run and corrected:* a worker's held planes (2.7 GB) stood in no record, and a worker took its whole host
    share as room for them, its own demand included. They are now a spare term of the plan: granted what the lanes leave, at the
    cost of no lane, and named in the records of the parts and of the master's embedding.
- **Phase 6, verdict, closed 2026-12-30.** The [report](flex_cuda_report.md) holds it. R1 411 to 222 s, R2 1015 to 666 s (medians of three
  interleaved runs an arm); every gate passes on Blackwell except "host within its charge", which the base misses by more. The code is on master
  (`994339c7c`). Not run: Metal, H200, A100, L40S; the commands are in the report.
- **Deconvolution, follow-on, 2026-12-30.** Section below, tested on `1c171c17a` and as committed (`8f25cc495`): every gate
  passes, `gpu_route` in full. R2 687 to 248 s.

## Deconvolution

Follow-on, approved 2026-12-30. After the phases above the deconvolution was three quarters of R2: 508 of its 666 s, all on the CPU.

- **What a component costs.** Before, each particle and component built the covariance of the observation, R Sigma R' + N, factored it
  and solved for d right-hand sides. Now a particle enters by its information J = R'N^-1R and h = R'N^-1x, which for FLEX are D/a and
  A z/a without an inversion (A the posterior precision, D = A - P its data part, a the noise scale). With Sigma = CC' a component
  needs one factor, of M = I + C'JC; the M step sums in the coordinates of C. The loops work on eight particles at once.
- **The log-likelihood is kept whole.** The terms no component enters (the density of h, and |dh/dx|) are added per particle, because the fit
  ends on a change relative to |ll|: leaving them out would change when.
- **Data that do not measure every direction.** J is kept on the directions it measures (above 1e-12 of its largest eigenvalue), the prior
  decides the others, and the log gives the number of such particles. The old code dropped a particle whose observed covariance had no factor. None of
  the saved embeddings holds one: the smallest eigenvalue ratio is 3E-04 in 200,457 particles.
- **One implementation.** `simple_xd_gmm` takes observations as `xd_points`, from R and N (the atomic species of `simple_nano_species`) or from J and h
  (FLEX); both run the same EM.
- **Agreement**, with bounds set before any run (1e-9 for one E-step, 1e-6 for a fit at fixed K): old and new differ by at most 4E-13 of a standard
  deviation at the same parameters and 1.1E-12 after 25 iterations. On all six embeddings of Phase 0 the K and each of the 200,457 labels are the runs' own.
- **Rejected: inverting Sigma.** The textbook form M = Sigma^-1 + J missed the bound: 1E-08 against an 80-bit reference, because fitted components sit on
  the ridge with condition numbers up to 9E+07. The form used gives 2E-15, the old code 2E-14. A unit test with an oblique ridge fails for the
  rejected form.

**Measured** on the raw latents of a base run of each recipe, one at a time, arms interleaved, 24 threads for R2 and 112 for R1; medians of three in
seconds, spread in brackets. B is the inner step, C the stop rule below on top of it:

| | R2 search | R2 final fit | R2 whole | R1 search | R1 final fit | R1 whole |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| old | 207.3 (1.9) | 278.8 (3.3) | 485.2 (4.0) | 9.1 (.6) | 7.1 (.3) | 16.3 (.4) |
| B | 34.1 (.9) | 39.5 (2.8) | **73.9** (2.0) | 6.2 (.3) | 1.6 (.0) | **7.9** (.2) |
| B and C, not proposed | 12.9 (.2) | 14.4 (.7) | 27.5 (.4) | 4.9 (4.8) | 2.6 (.8) | 7.5 (5.6) |

B takes 85 % off R2's deconvolution and 52 % off R1's, with the same K and every label the run's.

**In the whole program**, `994339c7c`'s code against the new one on `1c171c17a`, `mlx=yes`, four interleaved rounds; medians in seconds with their range
(the third R2 round ran beside another user's build and is kept in):

| | R1 before | R1 now | R2 before | R2 now |
| --- | ---: | ---: | ---: | ---: |
| deconvolution | 14.8 (14.1 to 18.2) | 5.1 (4.7 to 5.5) | 497.3 (494 to 514) | 75.2 (74.4 to 80.0) |
| **whole run** | 239.6 (220 to 263) | 219.4 (206 to 227) | 687.2 (666 to 707) | **248.3** (244 to 342) |

R2 takes 36 % of its former time and, against the base's 1015 s, 24 %. R1's gain is about the deconvolution's own 10 s, within its spread. On the CPU
(`mlx=no`, one run each) R1 takes 377 s and R2 503 s. Labels, ARI and maps against `994339c7c`'s code: 1.0000 in R1; 4 of 200,457 labels, ARI .9999 and maps 1.0000 in R2.

**A GPU port** could now save at most 75 of R2's 248 s and 5 of R1's 219 s. The delivery (70 s) and the paired iterations (48 s) weigh as much in R2.
Not for now (the maintainer, 2026-12-30).

**A team sized by the work, added 2026-12-30.** The search fits 10,000 particles a half, few for 112 threads, which wait at every barrier for a core that
another program holds. With at least 2E+06 units of n K d^3 a thread, and never fewer than four threads, R1's replay takes 5.2 instead of 8.7 s, and 5.9 instead of 18.5 s beside one
busy core; every label is the same and R2's team is unchanged. On `8f25cc495` with it every gate above passes. In the whole program, one run each on a quiet machine, the deconvolution takes 4.6 s in
R1 and 77.2 s in R2, both within or near the ranges above: the gain is in small fits and beside other work. R1's labels are the same, R2's differ in 4, as between two
runs without it.

### When the search over K stops: measured, not proposed

On the same data at K = 20 the routes choose 15, 16, 16 and 8 components, the search ending at its cap on gains of 2E-06 to 1E-03 a
particle. A rule was fixed before any result: a K brings a gain when it beats the last one that did by more than a standard error of the paired
held-out differences, two in a row without one end the search, and the smallest K within one standard error of the best is taken.

It was judged on planted mixtures (10 dimensions, 20,000 points, ten seeds a case). A planted component is found when a fitted mean lies
within half the smallest planted separation:

| Planted | Components | Found, old rule | Found, new rule |
| --- | ---: | ---: | ---: |
| 5 well separated | 50 | 50 | 50 |
| 5 overlapping | 50 | 16 | 16 |
| 3 and a rare one of 2 % | 40 | 37 | 37 |
| the same, overlapping | 40 | 30 | **27** |
| 8 of unequal weight | 80 | 68 | 68 |

The new rule loses three components the old one finds, so it is not proposed and the old rule stays. One Gaussian gives K = 1 and a continuous spread
3 (old: 3 or 4) in five seeds each. For the record, on the embeddings it would choose 7, 7, 8 and 8 at K = 20 (its component labels agree better between `mlx=no`
and `yes`: ARI .587 to .640 and .750 to .873) and 3 instead of 5 at K = 10. States and maps were not made with it.
The start has a limit of its own: it spreads the means along one axis, so for four well separated components on the corners of a
square the old rule chose 10, 9, 5, 5 and 4 over five seeds.
The code now logs the iterations of every fit. At K = 20 one half reaches the limit of 150 for several K from 12 on.
