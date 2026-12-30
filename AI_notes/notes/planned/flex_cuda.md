# flex_pca on a CUDA card: state maps, insertion and plane preparation

Status, 2026-12-29: reviewed and approved by the maintainer, under way. Nothing here has been built or run except where
a measurement is cited. Base: `0b318d32b`. Supersedes: none. Continues the open NVIDIA items of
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
