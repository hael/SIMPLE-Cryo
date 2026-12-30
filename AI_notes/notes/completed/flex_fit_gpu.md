# flex_pca's fit on the GPU: the M-step and the E-step on the card

Delivered, 2026-12-22: Phases 0 to 6 are done and the work is on master (`bd9974546`). The NVIDIA items go on in
[flex_cuda.md](../planned/flex_cuda.md). The status below is the plan's own, as written.

**Phase 6 passed on the M2 Ultra.** The [Release verdict](flex_fit_gpu_report.md#phase-6-release-verdict)
covers identity, accuracy, timing, traffic, memory and qualification on both builds.
The [FLEX MLX policy](../../policies/mlx_flex_policy.md) describes the shared-memory route.
The [Blackwell handoff](flex_fit_gpu_report.md#blackwell-handoff) remains open.

Terms. The *fit* is `flex_pca`'s paired EM (`run_flex_pca_paired`: four iterations of two fits on the mod-4 halves,
the merge, one joint iteration) and the all-N embedding after it. *K* is the rank (10 here); the M-step solves K
coupled volumes with K(K+1)/2 = 55 pair kernels. *Planes* are the native-box particle planes the E-step reads
(`fplane_type`: data, transfer, squared transfer). The *pass* is the object that owns one GPU route for the fit.

## 1. Why

The [original benchmark](flex_pca_vcrnapol_cpu_baseline.md#release-performance-reference)
and [matched Release controls](flex_fit_gpu_report.md#matched-release-controls) put insertion first.
Use the latter for comparisons. The case has 10,000 particles at SNR 0.1, box 180 cropped to 64,
K = 10, mask diameter 280 Å, seed 20261221, no plane cache and state delivery on.

## 2. Contract

- `mlx=no` (the default) makes no MLX call and gives the base's bytes at one thread on the identity case (section 6),
  in every phase. Without MLX built, the factories return "built without MLX" and the fit runs as today.
- The CPU route stays the definition. The GPU route computes the same quantities from the same planes, poses, window,
  band lists, support and update order: no approximation the host does not make (no bank-direction quantization of the
  M-step, no change of the polar former's directions, rings or hybrid shells, `maxits_rec` and `rtol` as given).
- Check each factory at startup and each resident allocation against the iteration's lattice before its
  first batch. A session refusal covers the pass. A stage refusal under `auto` logs the reason and
  selects the host for that stage only. Under `yes` it stops before accumulation. Once work starts,
  a device failure stops the run under either key.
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
   weights, fetched as packed band-list sums), `flex_solve_device` (one per pass, reuses a
   `pcg_workspace` for kernel and right-hand-side finalize, operator, preconditioner, solved through `pcg_iterate`),
   `flex_estep_device` (one per pass: the volumes and banks of the one or two fits resident, a batch's planes uploaded
   once, each particle's statistics against the fit that owns it, the residual planes held for the fits' insertion
   devices through `gpu_array`). Constants in `simple_defs_flex`.
5. Precision boundary: bulk work in float32 on the card. Per-particle statistics (G, b, c, e_mm, myv) return as
   float32 partials, one per ring of the polar part and one per shell of the exact low-k part; the host combines them in
   double, solves the posteriors (plain or mixture), the contrast and the Gamma update in double, as today. The float32 ring
   Grams stay on the device and contribute to the per-particle ring partials. PCG dots return as float32 partials per x-line.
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
   design (a point list times directions; `kernel_for`, `project_cube`), from the fit's padded transforms. The
   [transform comparison](flex_fit_gpu_report.md#model-and-precision) selects a centred separable transform
   of `u / dep` for FLEX. The general projector's full FFT missed the frozen error bounds.
9. Tests: gpu_route sub-suites `flex_insert_device`, `flex_solve_device`, `flex_estep_device`; host orchestration in
   `unit_heterogeneity` compares host product bytes through shared E-step and PCG methods with the same
   scatter inputs. A host tile consumer exercises both insertion slots without MLX. Check its gather
   against the independent double scatter and across team sizes. No new CTest entry.
10. Use one matched workflow seed, `SIMPLE_SEED=20261221`. The deterministic basis gave the same
    partition for all eight CPU seeds. Keep timing repeats separate from the scientific verdict.
11. (2026-12-21, maintainer) Use all available CPUs for shared-memory runs. On this Mac
    `nthr=$(sysctl -n hw.logicalcpu)` gives 24. Record the actual team and launch load. Give the CPU and GPU
    arms the same host resources. Reserve one thread for identity. The earlier eight-thread measurements
    are a sensitivity check. For each port require a reduction of more than 30% in its own Release stage wall
    (AGENTS.md), comparing the medians of three interleaved repeats per arm under section 7's conditions.
12. CUDA: every kernel through `scripts/mlx_cuda_text.py check --plant` and `run --plant` on the M2. A Blackwell run is
    the maintainer's check after the run; the report gives its commands.
13. Afan's CUDA (`6642aaefa^:src/main/flex/cuda/simple_flex_gpu_kernels.cu`, removed 2026-09-30) is a design reference
    only. Its findings carried here: per-particle atomic insertion was atomic-bound (decision 7); device buffers
    pooled (MLX's cache); its polar former kernels (`poles_*`) match today's former. Nothing is copied.
14. (2026-12-21, maintainer) Allow a narrow projector accuracy correction for the two failures on the
    unchanged Metal build. This is the sole exception to section 4's image exclusion. Keep the same GPU
    tests, independent reference and rounding bound.

15. (2026-12-21, maintainer) Proceed with Phase 1 while leaving the concurrent record-triage edits,
    including the unrelated index row in `AI_notes/notes/README.md`, untouched.

16. (2026-12-22, review) Use remaining resident room and the largest buffer for the M-step.
    Both insertions finish before the first solve. Keep the other stage available when one fails
    admission. Keep the stock MLX projector correction pending a portable upstream fix.

17. (Phase 4 review) Keep CPU state delivery in the primary Phase 6 comparison so that
    the reconstruction route and the delivered outputs are controlled. Measure forwarding
    `mlx` in shared-memory state delivery as a separate arm. Check the weighted maps and FSC
    before proposing a production change. Do not forward the key to distributed workers here.

Defaults taken without a question: the module, suite and record names, the run root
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
- *Workflow verdict.* At seed 20261221 compare each GPU result with the [Phase 0 CPU run](flex_fit_gpu_report.md#cpu-profile).
  (a) First-coordinate sign separation may fall by at most 0.001. (b) Coverage may fall by at most
  0.001 and adjusted Rand index on assigned particles by at most 0.005. These absolute margins allow
  ten particles per fraction and about 1% of the CPU ARI. Higher scores pass. (c) The leading principal
  cosine between the merged CPU and GPU bases must reach the CPU A-to-B cosine of 0.9979.
  A different state count passes if these checks hold. Report cosines 2 to 10, state counts, maps,
  overlap-matched state FSC at 0.143 and unmatched states. Keep the one-thread identity and numerical
  bounds unchanged.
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

- **Phase 0, complete.** See the [build and numerical controls](flex_fit_gpu_report.md#phase-0-build-and-numerical-controls)
  for the commands, frozen identity, CPU measurements and projector correction.
- **Phase 1, complete.** See [routing](flex_fit_gpu_report.md#phase-1-routing) and the
  [workspace review](flex_fit_gpu_report.md#pcg-and-the-application-fixture) for the ports and tests.
- **Phase 2, complete.** See [insertion and its numerical controls](flex_fit_gpu_report.md#phase-2-insertion)
  and the [Release verdict](flex_fit_gpu_report.md#phase-2-release-verdict). Keep the same packed output,
  traffic and timing scopes when the solve moves.
- **Phase 3, complete on Metal.** See [the coupled solve](flex_fit_gpu_report.md#phase-3-coupled-solve)
  and [Release comparison](flex_fit_gpu_report.md#phase-3-release-verdict). Preserve the independent
  stage fallback, additive packed fetch and solver timing through the merge.
- **Phase 4, complete.** The [paired phantom](flex_fit_gpu_report.md#paired-phantom) and
  [Release verdict](flex_fit_gpu_report.md#phase-4-release-verdict) cover the hybrid E-step, host posterior,
  resident residual handoff, fallback controls and combined timing through insertion.
- **Phase 5, skipped.** Contrast embedding stayed below decision 6's threshold in the matched runs.
- **Phase 6, complete on Metal.** The [matched comparison](flex_fit_gpu_report.md#interleaved-timings)
  keeps CPU state delivery in both arms. The [qualification checks](flex_fit_gpu_report.md#build-and-test-evidence)
  cover the MLX and CPU-only builds. NVIDIA execution is a separate hardware check.

### File table

The maintainer requested a review correction before the Phase 2 timings. It includes the PCG
workspace constructor, a projector memory and accuracy investigation and a one-sided workflow rule.
The Phase 4 review also covers device constant checks, synchronization and solver test ownership.
Evaluate the projector transform and state delivery in scratch links before changing either route.

| File | What | Phases |
| --- | --- | --- |
| `src/main/flex/mlx/simple_flex_solve_device_mlx_tester.f90` (new), `src/main/flex/simple_flex_bench.f90` | isolate the solve probes and synchronize intermediate products only for an active clock | review |
| `src/main/opt/simple_pcg_solver.f90` | expose construction of the production host workspace | review |
| `src/main/resources/simple_resource_plan_tester.f90`, `src/main/image/simple_projector_device_tester.f90` | verify model reservation boundaries and cube measurements | review |
| `src/main/commanders/test/simple_gpu_lifetime_tester.f90` | exercise projector fallback and admission beside resident PCG vectors after the upstream lifetime tests landed | integration |
| `src/main/image/mlx/simple_projector_device_mlx.f90`, `src/main/image/simple_projector_device.f90`, `AI_notes/policies/mlx_reprojection_policy.md` | restore volume transform accuracy and bound the live allocations | 0, review |
| `src/main/flex/simple_flex_insert_device.f90`, `src/main/flex/simple_flex_insert_device_factory.f90`, `src/main/flex/simple_flex_insert_device_tester.f90`, `src/main/flex/mlx/simple_flex_insert_device_mlx.f90` | new: the accumulation's port, factory, tests and device, resident admission, host tile checks and held residuals | 1, 2, 3, 4 |
| `src/main/flex/simple_flex_solve_device.f90`, `src/main/flex/simple_flex_solve_device_factory.f90`, `src/main/flex/simple_flex_solve_device_tester.f90`, `src/main/flex/mlx/simple_flex_solve_device_mlx.f90` | new: the solve's port, factory, tests and device, shared double DFT fixture | 1, 3, 4 |
| `src/main/flex/simple_flex_estep_device.f90`, `src/main/flex/simple_flex_estep_device_factory.f90`, `src/main/flex/simple_flex_estep_device_tester.f90`, `src/main/flex/mlx/simple_flex_estep_device_mlx.f90` | new: the E-step's port, factory, tests and device | 1, 4, 5 |
| `src/main/flex/mlx/mlx.inf`, `src/main/flex/fit/simple_flex_gpu_pass.f90` | new: the device folder's description; the pass | 1, 2, 3, 4, 5 |
| `src/main/flex/fit/simple_flex_pca_mstep.f90`, `src/main/flex/fit/simple_flex_pca_coupled_op.f90`, `src/main/flex/fit/simple_flex_pca_pairmerge.f90` | the accumulation and solve through the lent devices and residual handoff | 1, 2, 3, 4 |
| `src/main/flex/fit/simple_flex_probe_fit.f90`, `src/main/flex/fit/simple_flex_probe_fit_estep.f90`, `src/main/flex/fit/simple_flex_probe_fit_engine.f90`, `src/main/flex/fit/simple_flex_probe_fit_update.f90`, `src/main/flex/fit/simple_flex_pca_fit_types.f90`, `src/main/flex/fit/simple_flex_pca_fit_driver.f90` | the fits borrow the pass's devices | 1, 2, 3, 4 |
| `src/main/flex/fit/simple_flex_pca_embed.f90` | the embedding through the E-step device | 5 |
| `src/main/flex/fit/simple_flex_pca_coupled_op_tester.f90`, `src/main/flex/run/simple_flex_pca_application_tester.f90`, `src/main/commanders/test/simple_test_flex_device_fixture.f90` (new) | stand-ins and the host-bytes test | 1, 2, 3, 4, 5 |
| `src/main/flex/run/simple_flex_pca_application.f90`, `src/main/flex/run/simple_flex_pca_run_types.f90` | the pass's owner and lifetime, including devices borrowing the pass's counters and paired E-step fixture | 1, 2, 4 |
| `src/defs/simple_defs_flex.f90` | the devices' constants | 1, 2, 3, 4, 5 |
| `src/main/ui/simple/simple_ui_heterogeneity.f90` | `mlx` on `flex_pca` | 1 |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90` | register the unit phantom and its help, then the gpu_route sub-suites | 1, 2, 3, 4, 5 |
| `src/main/mlx/mlx/simple_gpu_kernel_text.f90`, `src/main/mlx/simple_gpu_traffic.f90` | shared kernel spellings, traffic categories (if needed) | 2, 3, 4, 5 |
| `scripts/checks/flex_dag.py`, `scripts/mlx_cuda_text.py`, `scripts/mlx_cuda_shim.cpp` (if needed) | layers; the device folder, dtype tables and cases | 1, 2, 3, 4, 5 |
| `src/main/flex/simple_flex_bench.f90`, `scripts/tools/plot_refine3d_bench.py` | preserve comparable scopes and report device routes and traffic | 1, 2, 3, 4, 5 |
| `scripts/tools/flex_truth_score.py` | new: the truth score | 0 |
| `AI_notes/policies/mlx_flex_policy.md` (new), `AI_notes/policies/README.md`, `.github/skills/simple-main-flex/SKILL.md`, `docs/guides/process_heterogeneous_datasets.md`, `AI_notes/notes/README.md` | the living description, its index, the agents' rules, one sentence for people, the index row | 6 |
| `AI_notes/specification/` (by its generators) | the code map | 6 |
| `AI_notes/notes/planned/flex_fit_gpu_report.md` | base measurements, routing checks and qualification report | each |
| `AI_notes/notes/planned/flex_fit_gpu.md` | Progress | each |

## Progress

The [qualification report](flex_fit_gpu_report.md#phase-6-release-verdict) records the verdict
and [replay instructions](flex_fit_gpu_report.md#replay-and-evidence). The maintainer approved
the FLEX skill update. Keep this note open for [Blackwell](flex_fit_gpu_report.md#blackwell-handoff).
The [GPU delivery trial](flex_fit_gpu_report.md#vcrnapol-and-state-delivery) and
[projector transform comparison](flex_fit_gpu_report.md#projector-transform-comparison)
used scratch links. Neither changes the production route.
