# flex_pca's fit on the GPU: the M-step and the E-step on the card

The GPU port is planned for one run on the M2 Ultra (interactive or `arun` with `HOST=local`), pending review.
As of 2026-12-21 the FLEX CPU reports have been validated on macOS. The Release measurements set the order
of work. Phase 0 remains open and no GPU fit has been qualified. At launch record SIMPLE's master and the
mlx-fortran main revision fetched by the build. Follow the [MLX backend policy](../../policies/mlx_backend_policy.md)
and the [reconstruction policy](../../policies/mlx_reconstruction_policy.md) for the existing device conventions.

Terms. The *fit* is `flex_pca`'s paired EM (`run_flex_pca_paired`: four iterations of two fits on the mod-4 halves,
the merge, one joint iteration) and the all-N embedding after it. *K* is the rank (10 here); the M-step solves K
coupled volumes with K(K+1)/2 = 55 pair kernels. *Planes* are the native-box particle planes the E-step reads
(`fplane_type`: data, transfer, squared transfer). The *pass* is the object that owns one GPU route for the fit.

## 1. Why

The [VCRNAPOL Release baseline](../completed/flex_pca_vcrnapol_cpu_baseline.md#release-performance-reference)
measures `flex_pca mode=single mlx=no` on 10,000 particles with known poses, SNR 0.1, box 180 cropped to 64,
K = 10, mask diameter 280 Å and seed 20261221. Each column gives median seconds from three complete runs
with no plane cache and with state maps. The scopes overlap. The Debug run (348.71 s) is the numerical reference.

| Release wall time on M2 Ultra | All 24 CPUs | Eight threads |
| --- | ---: | ---: |
| Full command | 157.45 | 116.89 |
| Fit from paired setup through contrast embedding | 135.65 | 84.90 |
| Four paired iterations and one joint iteration | 129.03 | 75.09 |
| Insertion and local folds | **110.74** | **48.52** |
| ↳ Gram accumulation | 56.46 | 27.03 |
| ↳ Right-hand-side accumulation | 54.14 | 21.33 |
| Coupled solves including finalization and the merge solve | 6.35 | 10.03 |
| Orientations, polar banks, projection and latent solve | 2.74 | 4.87 |
| Load and prepare planes | 4.68 | 7.76 |
| Contrast embedding | 1.65 | 3.02 |
| State map delivery | 10.11 | 16.30 |

Insertion and folds dominate at both settings (70.3% and 41.5% of the command). Both accumulations
took longer on all cores while solves, plane preparation and delivery got faster. The blocks ran under
different loads. The host synchronizes by plane and colour and serializes the wrapping rim. Measure
those costs before attributing the difference to synchronization. The two blocks establish priorities
without establishing an optimal team size or a speedup. The fit recurs at each node of `mode=tree`.

## 2. Contract

- `mlx=no` (the default) makes no MLX call and gives the base's bytes at one thread on the identity case (section 6),
  in every phase. Without MLX built, the factories return "built without MLX" and the fit runs as today.
- The CPU route stays the definition. The GPU route computes the same quantities from the same planes, poses, window,
  band lists, support and update order: no approximation the host does not make (no bank-direction quantization of the
  M-step, no change of the polar former's directions, rings or hybrid shells, `maxits_rec` and `rtol` as given).
- Route semantics as the MLX backend policy's key table: `auto` takes the host on a refusal at startup and logs it;
  `yes` stops with the reason; after a device is loaded a failure stops the run under either key.
- One pass owns the route, session, budget and traffic of the fit; devices borrow its session through their factories
  and never set the default device or the cache limit. The pass is closed (devices killed, cache released, session
  closed) before `publish` delivers the state maps. The gateway calls `run_rec3D` with a separate command.
  Record the reconstruction route independently of the fit.
- No kernel adds atomically. Device sums are fixed-order: a second run, a different batch size and any host team give
  the same device bytes. Reductions the host needs (PCG dots, per-particle statistics) return as float32 partials and
  are combined on the host in double, in a fixed order.
- Device code follows the seam (`scripts/checks/mlx_seam.py`): no library matrix product (rule 7); per-voxel K x K
  products and the bank products are custom kernels.
- The packed sums `kpk_e/kpk_o/rpk_e/rpk_o` exist on the host after every iteration's reduce, as today: the merge
  stash, the cross-fit FSC and the distributed codec read them.
- No new parameter, environment variable or default. Phase 1 exposes the existing key `mlx` in the `flex_pca` UI.

## 3. Decisions and rulings

1. (2026-12-21, maintainer) The target is the fit's M-step and E-step on the card, in shared memory, on the M2 Ultra
   with `/Users/elmlundho/Processing/flex/simulated_vcrnapol/5000_each_snr0.1`. Forwarding `mlx` to the tree's refine3D
   stages is left for later ("trivial").
2. (2026-12-21, maintainer) Shared memory first: the distributed flex rounds and resident lanes are not touched.
3. One pass, `flex_gpu_pass` in `fit/` (layer 1, so the fit driver at layer 2 can borrow it), owned by the application,
   opened by `obtain_embedding` before `run_flex_pca_paired` and closed after `embed_all`. It opens the route once with
   `open_gpu_route(params%mlx, .true., 1, ...)`, logs `>>> FLEX COMPUTE ROUTE ` with `route%describe()`, holds the
   devices and lends them to the fits and the merge.
4. Three ports beside a new device folder `src/main/flex/mlx/`, each with a factory and an MLX implementation:
   `flex_insert_device` (one per fit: its two halves of pair kernels and right-hand sides from a batch's planes and
   weights, fetched as packed band-list sums), `flex_solve_device` (one per pass, reused sequentially: extends
   `pcg_workspace`; kernel and right-hand-side finalize, operator, preconditioner, solved through `pcg_iterate`),
   `flex_estep_device` (one per pass: the volumes and banks of the one or two fits resident, a batch's planes uploaded
   once, each particle's statistics against the fit that owns it, the residual planes held for the fits' insertion
   devices through `gpu_array`). Constants in `simple_defs_flex`.
5. Precision boundary: bulk work in float32 on the card. Per-particle statistics (G, b, c, e_mm, myv) return as
   float32 partials, one per ring of the polar part and one per shell of the exact low-k part; the host combines them in
   double, solves the posteriors (plain or mixture), the contrast and the Gamma update in double, as today. The ring
   Grams return as float32 partials per ring and direction. PCG dots return as float32 partials per x-line.
6. Port both M-step accumulations first, then the full coupled solve, then the E-step with its handoff to
   insertion. Recheck the ranking in Phase 0. Record any reversal for review before changing the order.
   After Phase 4, run Phase 5 only if the median share of `FLEX_PCA`'s `contrast embedding` in full Release
   command wall reaches 10% with the same map delivery. Exclude the subsequent cache, readouts, UMAP and
   state inference from the numerator. The current all-core CPU share is 1.05%. Record the new share either way.
7. Insertion as a gather: a thread owns an output slot and sums the samples whose three-tap window reaches it (the
   insertion device's design, `rec_insert_device_mlx`), on the PCG lattice's geometry (`rec_lattice`: padding 2,
   three-tap KB, each plane's disc capped as the host caps it, symmetry operators applied per plane as the host does).
   Output is the packed band list as `fold_accum` and `fold_rhs` leave it (the period box's wrap included, `npk`
   slots), so the host fold disappears on the GPU route. A slot loads its running sum once a batch, adds its samples
   in particle, operator and sample order and stores it, so the batch size does not change the bytes. The model gather
   stays the transpose of these sums.
8. The bank: a gather of the K+1 volumes at the polar points under each bank direction, by the projector's kernel
   design (a point list times directions; `kernel_for`, `project_cube`), from the fit's padded transforms. Whether the
   projector device itself can be reused (its cube against `flex_lattice_volume`'s `u / dep` transform) is measured in
   Phase 4 and decided by the measurement.
9. Tests: gpu_route sub-suites `flex_insert_device`, `flex_solve_device`, `flex_estep_device`; host orchestration in
   `unit_heterogeneity` through stand-ins (each port implemented in test code by the host's own arithmetic), so a build
   without MLX runs the route's plumbing and gives the host's bytes. No new CTest entry.
10. Workflow verdict over eight seeds, `SIMPLE_SEED` 20261221 to 20261228, CPU and GPU paired by seed (section 6).
11. (2026-12-21, maintainer) Use all available CPUs for shared-memory runs. On this Mac
    `nthr=$(sysctl -n hw.logicalcpu)` gives 24. Record the actual team and launch load. Give the CPU and GPU
    arms the same host resources. Reserve one thread for identity. The eight-thread measurements in section 1
    are a sensitivity check. For each port require a reduction of more than 30% in its own Release stage wall
    (AGENTS.md), comparing the medians of three interleaved repeats per arm under section 7's conditions.
12. CUDA: every kernel through `scripts/mlx_cuda_text.py check --plant` and `run --plant` on the M2. A Blackwell run is
    the maintainer's check after the run; the report gives its commands.
13. Afan's CUDA (`6642aaefa^:src/main/flex/cuda/simple_flex_gpu_kernels.cu`, removed 2026-09-30) is a design reference
    only. Its findings carried here: per-particle atomic insertion was atomic-bound (decision 7); device buffers
    pooled (MLX's cache); its polar former kernels (`poles_*`) match today's former. Nothing is copied.

Defaults taken without a question: the module, suite and record names, eight seeds, the run root
`/Users/elmlundho/Processing/flex/simulated_vcrnapol/gpu_port/`; the 10 % embedding threshold.

## 4. Not in this plan

`mode=tree` and `simple_flex_tree_strategy.f90` (Afan's); the distributed flex rounds and their part codec; the plane
cache and preparation (`planes_batch_load` stays on the host); state inference (deconvolution, GMM, k-means, UMAP); the
state maps and forwarding `mlx` to their reconstruction (observe the actual route); `cls_expansion` and `trajectory_denoise`; the
resource planner's terms for flex; `src/main/volume/`, `src/main/image/` and `src/main/pftc/` sources (read for their
design, not edited); any change of the fit's numerics or defaults.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | measurement | builds, gates, profile, thresholds frozen |
| 1 | identical (`mlx=no`), tests-only (stand-ins) | identity; stand-in bytes equal host bytes; without-MLX build |
| 2, 3, 4, 5 | result-changing under `mlx=yes`, identical under `mlx=no` | stage tests with plants; identity; one seed pair; speed |
| 6 | verdict and documentation | section 6 in full; CUDA texts; qualification scripts |

## 6. Acceptance

- *Identity (every phase):* `nthr=1`, `mlx=no`, seed 20261221, the identity case's declared outputs byte for byte
  against the base: `flex_pca_coordinates.txt`, the eigenvalue and probe tables, the state weight files and targets,
  `recvol_state*.mrc` and the `fsc_state*.bin` files; timings, paths and `BENCH/` excluded. Each run twice on the base
  in Phase 0; only what the base repeats is gated.
- *Stage tolerances (measured, frozen in the phase that adds the stage, before the device is judged):* each device
  output against an independent double-precision reference on the stage's fixture, at most twice the host float32's
  error against the same reference (relative L2): the packed sums (Phase 2), the finalized kernels and right-hand
  sides, one operator apply against the exact Gram of the `flex_coupled_operator` fixture and the solution after
  `maxits_rec` iterations (Phase 3), the per-particle statistics and the bank (Phase 4), the embedding statistics
  (Phase 5). Every stage test also runs one planted error that must fail.
- *Decisions in consumer units (guessed, corrected by the run if the host float32 itself fails them, both numbers
  reported):* posterior means from device statistics within 0.1 posterior standard deviations of those from the double
  reference for at least 99.9 % of fixture particles; contrasts within 1e-3 relative.
- *Workflow verdict (Phase 6, pre-registered; Phases 2 to 5 run seed 20261221 only, as a lead):* per seed the GPU run
  against the CPU run of the same seed, the CPU's eight-seed profile from Phase 0 as the spread:
  (a) the share of particles whose first coordinate's sign separates the two sources is at least the CPU profile's
  minimum in every GPU run; (b) the GPU median of the ARI on assigned particles and of the coverage lies inside the
  CPU's range, and no GPU seed is more than one CPU range below the CPU minimum; (c) the leading principal cosine
  between the GPU's and the CPU's merged bases of a seed is at least that seed's CPU fit A to fit B cosine (the
  log's `MERGE principal-angle cos(A,B)`). Reported, not gated: cosines 2 to 10, delivered state counts, per-state FSC
  0.143 against the matched CPU state, the maps.
- *Speed.* Apply decision 11 to matching inputs and outputs, including packing, transfers and waits exactly
  once. Report CPU repeat spread, per-stage wall, the full fit from paired setup through contrast embedding,
  and process wall with the same delivered maps. Use `FLEX_PCA`, `FLEX_FIT` and `FLEX_MSTEP` from each run.
  Group by process, stage and iteration, then by fit for the M-step. Count the paired loop once. Keep nested
  times and thread-seconds separate from wall time. Report any change of reconstruction route separately.
- *Memory:* the traffic record's peak within the pass's budget and within the ports' size functions' estimate; exact
  fit, one byte short and the largest fixture shape tested for each port.
- *Records:* the route line, the traffic record (calls, bytes sent and fetched by category, waits) and, on the GPU
  route, zero planes sent for insertion after Phase 4 (the residuals are held).

## 7. Common rules and stop conditions

- No new parameter; no tolerance relaxed unless a ruling says so; fix as you go, with a file table row before the edit.
- Code comments are self-contained: none cites this plan, a decision, a section or any other document.
- MLX calls and live handle assignment only on the initial thread (the binding contract); OpenMP workers get host data.
- Use fresh directories under the run root, preserving all baseline archives. Use absolute `projfile` and `vol1`
  with `mkdir=yes`. Keep runs outside `5000_each_snr0.1/` and verify its `SHA256SUMS` before Phase 0 and after
  every block. Keep each log, `BENCH/`, coordinate table and state FSC files. Retain volumes until the identity
  and map comparisons are complete. Log `uptime` before each timed run and require one-minute load at most 3.
  Run no other GPU job during a timed block.
- Stops: a stage tolerance that would have to move; a file outside the table; a device that needs a library matrix
  product or an atomic add; the FLEX timing records absent at the base; a dataset checksum that fails; no usable GPU on
  the M2; another session's edits in a file of the table since the last phase (`git status` at every phase start); a
  failed workflow verdict, which is a diagnosis (the earliest stage where the GPU and CPU fixtures differ), never
  relaxed.
- Gates no ruling may waive: the identity at `mlx=no`; the build without MLX with the fast gate; every stage test with
  its plant; `scripts/check_tree.sh` (seam, `flex_dag`, test registry); `test=gpu_route mlx=yes` on the M2;
  `mlx_cuda_text.py check --plant` and `run --plant`.

## 8. Phases

- **Phase 0, the base.** Verify the dataset, record both revisions, compiler, flags and runtime libraries.
  Build Release and Debug with MLX (tests on) and Release without MLX, each in its own prefix. Run the fast
  gate on all three, `unit_heterogeneity`, `lib_heterogeneity`, `test=gpu_route mlx=yes` on the MLX build and
  `simple_exec prg=info_machine`. Use the pristine one-population project, mean and the section 1 settings.

  ```bash
  export SIMPLE_QSYS=local SIMPLE_SEED=20261221
  team=$(sysctl -n hw.logicalcpu)
  /usr/bin/time -l simple_exec prg=flex_pca mode=single projfile="$data/vcrnapol.simple" \
    vol1="$data/truth_mean.mrc" pgrp=c1 mskdiam=280 nthr="$team" mlx=no mkdir=yes
  ```

  Set `data` to decision 1's absolute dataset directory. Capture stdout and stderr per run. Run twice with
  `nthr=1` for identity, three times on all CPUs at seed 20261221 for the speed control, and once on all CPUs
  at each of the eight seeds for the profile. Separately probe `mlx=yes` at seed 20261221 on the MLX build.
  Record the actual fit and reconstruction routes. Add `scripts/tools/flex_truth_score.py` using the standard
  library to match coordinate rows by particle index to `labels.txt`, allow sign and label permutations and
  score separation, assigned ARI and coverage. Cross-check against the archived `summarize.py`.
  Run `python3 scripts/tools/plot_refine3d_bench.py <run-dir>`. Use `BENCH/bench_summary/bench_records.csv`
  and the [report scopes](../completed/flex_pca_vcrnapol_cpu_baseline.md#reading-the-reports) to repeat the
  section 1 table. Keep the other application stages and solver breakdown in the report.

  Exit requires the three builds and gates with base failures named, the repeatable identity outputs listed,
  the measured order confirmed or reviewed, and the CPU ranges and per-seed A-to-B cosines frozen in Progress.
  Apply section 6's verdict rules to the seed 20261221 repeats against that profile.
- **Phase 1, the seam.** The pass (decision 3), the three ports with their size functions and factories (the MLX branch
  returns "not implemented" until its phase), the device folder with `mlx.inf`, `flex_dag` rows, the `mlx` input on
  `flex_pca`'s UI, the route line. Replace the fixed CPU label in `FLEX_FIT` with the actual backend by
  stage, recording fallback reasons. Keep the existing report scopes across routes. Where a device is lent,
  route `mstep_accumulate_batch`, `mstep_reduce_local` and `fit_estep_pass` through the ports. Give
  `flex_coupled_op%solve` an optional `flex_solve_device`, including for the merge's joint solve.
  Stand-ins in `commanders/test/` implement the ports with the host's arithmetic. A
  `unit_heterogeneity` test runs the application tester's phantom with them and asserts the host's bytes.
  Exit: identity; the stand-in test passes and fails on a planted stand-in error; the build without MLX and its fast
  gate; `check_tree.sh`; `mlx=yes` refuses with "not implemented" and `auto` logs it and takes the host.
- **Phase 2, the M-step accumulation.** `flex_insert_device_mlx` (decision 7): both halves of one fit from a batch's
  host planes, poses, symmetry operators, `E[z z']` and `E[z]`, fetched once per iteration into the host's packed sums.
  The double reference scatters in the tester with its own window evaluation. Fixtures: boxes 32 and 64, groups c1 and
  d2, two batch sizes (identical device bytes), planes reaching the wrap rim. Plants: one symmetry operator dropped, the
  Friedel conjugate dropped, halves swapped.

  Compare the same input planes through host-visible packed sums. Count `FLEX_FIT`'s `insertion` once per
  iteration plus each fit's `Gram fold` and `RHS fold` in `FLEX_MSTEP`. Include all 55 Gram channels and
  10 complex right-hand sides. At 294,320 packed slots the two halves of one fit use 348,141,000 bytes of
  expanded accumulators and 176,592,000 packed bytes. Fetching once per system gives 1,589,328,000 logical
  output bytes across nine systems (four pairs and one joint). Reconcile this with traffic counters separately
  from the merge, inputs, scratch, peak allocation and physical bus traffic.

  Exit: the stage test and plants; the `flex_coupled_operator` adjoint identity with the device's sums; identity; the
  route on VCRNAPOL seed 20261221 completes with rules (a) and (c) met and its ARI and coverage inside the CPU range
  (a lead); the accumulation's speed rule.
- **Phase 3, the M-step solve.** `flex_solve_device_mlx`: the pair kernels' finalize (inverse transform on the padded
  lattice, deposition envelope, forward transform, packed per voxel), the right-hand sides' finalize, the operator
  (support, band limit, padding, per-voxel K x K product, Tikhonov and shell ridge), the preconditioner (its floors and
  per-slot inverses computed on the host and uploaded, unless Phase 0 shows them costly; unmeasured components and
  slots off the band list stay out of the Krylov space, as on the host), the vectors resident, the
  recurrence `pcg_iterate` shared with the host. The merge's joint solve uses it. Plants: a transposed pair index, the
  support omitted, the ridge dropped.

  Time packed inputs through returned solutions including the merge solve. Match the archived `stages.py`
  scope `solver incl merge`, keeping merge statistics rotation separate. Compare iterations and residuals.
  On all cores Gram finalization took 2.30 s and applying the preconditioner 1.25 s. Setup took 0.43 s and
  the coupled multiply 0.31 s. Measure transforms, finalization and preconditioning alongside the multiply.

  Exit: as Phase 2, with the operator against the exact Gram and the solution after two and after ten iterations.
- **Phase 4, the E-step.** `flex_estep_device_mlx`: per iteration the fit's mean and basis transforms and the bank
  (decision 8) with its ring Grams; per batch the planes uploaded once and held, the polar sampling of the data plane,
  the bank products, the mean projection on the banded disc, the exact low-k statistics, partials per decision 5; the
  host's posterior; then the residual on the card from the host's contrasts and the held planes handed to the fits'
  insertion devices without a fetch. The double reference recomputes the statistics with its own gathers, on the
  application tester's phantom (both fits of the paired engine). Plants: the in-plane angle's sign, a ring's weight
  dropped, the hybrid boundary shell counted twice.
  Compare `orientations and polar banks` plus `projection and latent solve`, including the host posterior.
  Keep the read and plane preparation separate. Measure device wall at synchronization points. The existing
  polar, exact and posterior thread-seconds cannot measure it. Charge each plane upload once and time the
  combined E-step through insertion to detect work shifted between stages.
  Exit requires Phase 2's gates, the consumer-unit rules and zero residual-plane reuploads for insertion.
- **Phase 5, the embedding (decision 6's condition).** The embedding's Cartesian former (`project_fplanes_mean_basis`
  and `cov_herm_inner`) on the E-step device, the contrast grid and split-half solves on the host.
  Exit: as Phase 2, or the skip recorded with the measurement.
- **Phase 6, the verdict and the hand-over.** The eight-seed GPU block against Phase 0's CPU profile; the speed block
  (three interleaved repeats per arm on all available CPUs); `mlx_cuda_text.py list`, `check --plant`, `run --plant`;
  `scripts/run_mlx_qualification.sh metal` and `cpu` on their builds. Write `AI_notes/policies/mlx_flex_policy.md` (at
  most 150 lines: route, pass, ports, precision boundary, tests), its index row, the flex skill's rules, one sentence in
  the people's guide, the report.
  Exit: section 6 in full; the report with the Blackwell commands listed as open.

### File table

| File | What | Phases |
| --- | --- | --- |
| `src/main/flex/simple_flex_insert_device.f90`, `src/main/flex/simple_flex_insert_device_factory.f90`, `src/main/flex/simple_flex_insert_device_tester.f90`, `src/main/flex/mlx/simple_flex_insert_device_mlx.f90` | new: the accumulation's port, factory, tests and device | 1, 2 |
| `src/main/flex/simple_flex_solve_device.f90`, `src/main/flex/simple_flex_solve_device_factory.f90`, `src/main/flex/simple_flex_solve_device_tester.f90`, `src/main/flex/mlx/simple_flex_solve_device_mlx.f90` | new: the solve's port, factory, tests and device | 1, 3 |
| `src/main/flex/simple_flex_estep_device.f90`, `src/main/flex/simple_flex_estep_device_factory.f90`, `src/main/flex/simple_flex_estep_device_tester.f90`, `src/main/flex/mlx/simple_flex_estep_device_mlx.f90` | new: the E-step's port, factory, tests and device | 1, 4, 5 |
| `src/main/flex/mlx/mlx.inf`, `src/main/flex/fit/simple_flex_gpu_pass.f90` | new: the device folder's description; the pass | 1, 2, 3, 4, 5 |
| `src/main/flex/fit/simple_flex_pca_mstep.f90`, `src/main/flex/fit/simple_flex_pca_coupled_op.f90`, `src/main/flex/fit/simple_flex_pca_pairmerge.f90` | the accumulation and solve through the lent devices | 1, 2, 3 |
| `src/main/flex/fit/simple_flex_probe_fit.f90`, `src/main/flex/fit/simple_flex_probe_fit_estep.f90`, `src/main/flex/fit/simple_flex_probe_fit_engine.f90`, `src/main/flex/fit/simple_flex_probe_fit_update.f90`, `src/main/flex/fit/simple_flex_pca_fit_types.f90`, `src/main/flex/fit/simple_flex_pca_fit_driver.f90` | the fits borrow the pass's devices | 1, 2, 3, 4 |
| `src/main/flex/fit/simple_flex_pca_embed.f90` | the embedding through the E-step device | 5 |
| `src/main/flex/fit/simple_flex_pca_coupled_op_tester.f90`, `src/main/flex/run/simple_flex_pca_application_tester.f90`, `src/main/commanders/test/simple_test_flex_device_fixture.f90` (new) | stand-ins and the host-bytes test | 1, 2, 3, 4, 5 |
| `src/main/flex/run/simple_flex_pca_application.f90`, `src/main/flex/run/simple_flex_pca_run_types.f90` | the pass's owner and lifetime | 1 |
| `src/defs/simple_defs_flex.f90` | the devices' constants | 1, 2, 3, 4, 5 |
| `src/main/ui/simple/simple_ui_heterogeneity.f90` | `mlx` on `flex_pca` | 1 |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90` | the gpu_route sub-suites and their help | 2, 3, 4, 5 |
| `src/main/mlx/mlx/simple_gpu_kernel_text.f90`, `src/main/mlx/simple_gpu_traffic.f90` | shared kernel spellings, traffic categories (if needed) | 2, 3, 4, 5 |
| `scripts/checks/flex_dag.py`, `scripts/mlx_cuda_text.py`, `scripts/mlx_cuda_shim.cpp` (if needed) | layers; the device folder, dtype tables and cases | 1, 2, 3, 4, 5 |
| `src/main/flex/simple_flex_bench.f90`, `scripts/tools/plot_refine3d_bench.py` | preserve comparable scopes and report device routes and traffic | 1, 2, 3, 4, 5 |
| `scripts/tools/flex_truth_score.py` | new: the truth score | 0 |
| `AI_notes/policies/mlx_flex_policy.md` (new), `AI_notes/policies/README.md`, `.github/skills/simple-main-flex/SKILL.md`, `docs/guides/process_heterogeneous_datasets.md`, `AI_notes/notes/README.md` | the living description, its index, the agents' rules, one sentence for people, the index row | 6 |
| `AI_notes/specification/` (by its generators) | the code map | 6 |
| `AI_notes/notes/planned/flex_fit_gpu_report.md` | new: the report | 6 |
| `AI_notes/notes/planned/flex_fit_gpu.md` | Progress | each |

## What the code check changed (at `3fbaad2c6` and the working tree of 2026-12-21)

- The UI lacks an `mlx` input. The command accepted `mlx=no`. In `simple_flex_pca_project_gateway`,
  `deliver_state_maps` constructs a new command without forwarding `mlx`. The observed `PCG COMPUTE ROUTE CPU
  (mlx=no)` describes that child alone. Read its route, `REC3D` and `REC_ASSEMBLE` records independently.
- A port is recognised by the seam only directly under `src/main/flex/` beside the device folder, and `flex_dag` maps
  every module under `src/main/flex/` (devices included) to a layer; hence decision 4's paths and decision 3's layer.
- The host M-step already uses the PCG lattice's geometry (padding 2, three-tap KB), the insertion device's; it
  scatters with OpenMP colouring into a band-list accumulator and folds to packed slots (`npk` = 294,320 here).
- The flex solve calls `pcg_solve` with a host operator; `pcg_iterate` with a `pcg_workspace` is the same recurrence
  (`simple_pcg_solver`), which `rec_device` implements on the card.
- The planned whole-run flow (`gpu_whole_run_flow.md`, M5) may edit `src/main/mlx/`. Check those paths
  at each phase start under section 7.

## Progress

**2026-12-21, CPU prerequisites.** The Release baseline used `3fbaad2c6` plus the archived instrumentation,
GNU Fortran 16.2.0, `-O3 -mtune=native`, MLX built in, mlx-fortran `90897860`, mlx-c 0.8.0 and `mlx=no`.
The fast suites, library checks, one-thread phantom comparison and distributed fixture passed on macOS.
All ten Release runs reproduced the Debug labels. First-coordinate sign separated 100% of particles,
coverage was 87.18% (1,282 unassigned) and assigned ARI was 0.673492. Full runs retained the three
half-map FSC resolutions (4.16, 4.16 and 4.11 Å). The first A-to-B cosine was 0.9982 in all three all-core
runs and absolute soft-weight changes from Debug were below 0.000096.

**Phase 0 remains open.** The all-core one-minute loads were 10.33, 7.59 and 12.06, all above section 7's
limit of 3. Only one seed was measured. Repeat under the specified load, finish the build matrix, run the
VCRNAPOL identity pair and route probe, and freeze the eight-seed profile before judging a device.
