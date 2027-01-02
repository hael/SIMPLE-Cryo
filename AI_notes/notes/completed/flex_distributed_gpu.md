# Distributed FLEX PCA on resident GPU lanes

Delivered, 2026-12-24: the work is on master (`81f73b9bc`, `3a4bcd3ee`). The NVIDIA items go on in
[flex_cuda.md](../planned/flex_cuda.md); idle timings of the state delivery were not taken. The text below is the plan's own.

**[Phase 5 qualification](#phase-5-qualification).** Use [four planned lanes at 100k and shared
Metal at 10k](#phase-4-timing-verdict) on this M2 Ultra fixture.
The [corrected CPU scientific baseline](#cpu-correction-before-phase-1-on-m2-ultra)
supersedes the original distributed controls. NVIDIA hardware qualification and idle
[delivery timings](#fixed-weight-state-delivery-at-native-box-180) remain open.

## 1. Why

On the [10,000-particle M2 Ultra run](flex_fit_gpu_report.md#interleaved-timings), the shared GPU fit
took 20.39 s of 45.05 s. Plane preparation, E-step and insertion together took 8.48 s. Several processes
might overlap host list building with device work on larger selections. Each also rebuilds the model and
returns full lattices. Measure whether that trade pays, and separately whether existing distributed CPU
users benefit from putting their fit on the GPU.

## 2. Contract

A **part** is a fixed contiguous slice of the ordered selection. For each fit, including each
mod-4 half, concatenating its slices in ascending part order must reproduce the fit's particle
indices exactly. Gaps in project row numbers are legal. Interleaving parts for load balancing
breaks the ordered fold. Jobs may finish in any order. A **lane** is one reusable local worker process.
A **round** dispatches every part once for one stage and waits for all of them. Fewer lanes can run the
same parts in waves. Splitting particles leaves each part's model and packed lattice sizes unchanged.

- Follow the [resources policy](../../policies/resources_policy.md), [FLEX contract](../../policies/mlx_flex_policy.md),
  [MLX boundary](../../policies/mlx_backend_policy.md) and [project ownership](../../policies/layering_and_project_ownership_policy.md).
  The strategy owns scheduling. The master alone selects rows, settles sigma and halves, publishes models,
  reduces results, infers states and writes the project. Workers read the project and write part artifacts.
- The local pool already persists across jobs (`eef3c5a92`). Reuse `qsys_env%gen_scripts_and_schedule_jobs`,
  its process pool, lane table, allocation record and completion protocol. A fresh FLEX job owns temporary
  fit and MLX objects. Release them before DONE. Never depend on a part returning to the same PID.
- In `simple_flex_probe_fit_engine` keep the same dispatch, part codec, ascending part and fit order,
  global iteration stamp, validity and mixture reductions. Keep the independent mod-4 A/B fits distinct
  from reconstruction even/odd. Preserve the pre-ridge stash, cross-FSC, rotated merge and joint tail.
- With `mlx=no`, run **zero** GPU probes, factories or kernels. Existing CPU commands retain their
  numerical path. Only requested planning and passive records may run. Preserve shared GPU stage fallback,
  the cached embedding bypass and the shared in-memory plane store.

Validated dependencies include local CPU rounds and the [shared Metal fit](flex_fit_gpu_report.md#phase-6-release-verdict)
(`bd9974546`). [Phase 3](#phase-3-on-m2-ultra) covers concurrent Metal workers.
[Blackwell](flex_fit_gpu_report.md#blackwell-handoff) remains unverified. Check [ongoing lane work](persistent_lanes_and_starts.md) and the current pool contract on resumption.

## 3. Decisions and rulings

The maintainer approved decisions 1 and 3. Under a distributed `auto`, route
selection ends before dispatch. A GPU job failure aborts the round.

1. Limit this to a fresh local resident `simple_exec prg=flex_pca mode=single` fit. Omitted `nparts`
   and `nparts=1` stay shared. **Explicit** `nparts=0` requests the node plan,
   including CPU planning. Test key presence before defaults
   erase the distinction. Document this change when it ships. Reject `ncunits` with zero via `check_plan_keys`.
   A plan admitting one lane must exercise a real round. Distinguish that case in `rounds%distributed()`.
2. Positive `nparts>1` retains the given partition and `ncunits` concurrency (subject to existing selection
   limits). Estimates only report on this path. Device setup still enforces the actual concurrent share.
   Preserve explicit `nthr` per part. For an omitted or zero team use the existing even division under
   `ncpus`, respecting `ngpus`. Resolve FLEX's current `qsys_nthr=params%nthr` override so a resolved
   master team cannot leak into every worker. Size per-thread scratch for the team actually used.
3. One worker route per run. Use `parts_mlx_key` once on the master. For planned `auto`, try GPU
   counts down to one before CPU. For explicit layouts use the existing master probe. Dispatch only
   `yes` or `no`. A GPU worker requires both E-step and insertion. Under `auto` the master can still
   use host PCG if its separate solve fails admission. Under `yes` require both roles. Check known
   refusals before accumulation. A refused GPU JOB or runtime error aborts the round, including under
   a parent `auto`. Never retry a partial accumulation or fold an incomplete round.
4. Start with one part per planned lane. Keep those parts and index lists for the run. Re-admit at each
   round against current headroom, at most the initial count. Zero admitted stops with the reason,
   largest term and available bytes. Use no empirical lane cap until a saturation sweep supports one.
5. Keep CPU state delivery fixed for the fit verdict. For planned runs budget the native reconstruction
   separately using the existing reconstruction demand and child layout rules. Forward resolved positive
   counts and the caller's thread intent. Never size a native reconstruction from the cropped fit.

## 4. Not in this plan

No changes to `solve3D` or `refine3D` numerics, tree scheduling, in-place initializers, nonlocal or
script workers, multi-GPU placement, MLX kernels, PCG equations, embedding algorithms or part format.
No new CLI key, worker daemon, interprocess GPU handles, persistent particle cache or second scheduler.
Reject unsupported requests for planned execution or strict distributed acceleration clearly.
Keep existing CPU operation outside scope. No change to the default `mlx=no`.

## 5. Change types and gates

| Phase | Change | Required evidence |
| --- | --- | --- |
| 0 | Measurements only | Repeated base, verified fixtures and frozen comparisons |
| Before 1 | Separate CPU model correction requested after Phase 0 | Preserve original evidence, verify shared identity and freeze corrected scientific controls |
| 1 | Identical, records and size tests | CPU identity, shared regression, measured terms |
| 2 | Identical for existing CPU commands, new layout opt-in | Planner, admission, JOB and CPU round tests |
| 3 | Result-changing on GPU workers | Stage and workflow parity, delivery held fixed, worker speed |
| 4 | Result-changing on GPU master | PCG parity, release and peak tests, end-to-end verdict |
| 5 | Qualification and documentation | Each backend judged separately, routing and user docs agree |

## 6. Acceptance

**Identity and science.** Use [the shared gates](flex_fit_gpu.md#6-acceptance) and
[baseline inputs](flex_pca_vcrnapol_cpu_baseline.md#command-and-inputs).
Use the corrected references below for CPU identity and science. Preserve the original Phase 0
shared CPU comparison too. Freeze performance controls separately before judging speed.

- Use **10k for identity**. At seed 20261221 and one thread per team, compare twice-reproducible `mlx=no` products bytewise
  against base **at the same topology**. Include coordinates, probe and eigenvalue tables, weights,
  targets, maps and FSC files. Exclude paths, timing and BENCH. List any base variation and its cause.
  With fixed parts, team and inputs, changing only lane count or completion order must preserve fold order.
- For changed reductions compare to both a matching distributed CPU run and shared CPU reference.
  Apply the existing independent double-reference stage bounds to worker sums, folded arrays and master
  solves. Keep posterior and contrast gates. Plant a lost half, a repeated part and a stale iteration.
  Each must fail a check. Verify exact selected row coverage, unique writes and no stale artifacts.
- Use **100k for GPU scientific acceptance** with `scripts/tools/flex_truth_score.py`. All corrected
  CPU layouts produced four states. Apply the gates against both the shared and corresponding
  distributed CPU controls in the corrected `frozen.json`. Require separation and coverage of at
  least 0.999, assigned ARI within 0.005 of each control or better, and leading subspace cosine
  at least 0.9993. Freeze a same-layout CPU control before testing a new layout. Keep reporting
  the 10k scores, including unassigned rows, as diagnostics. The state decision there is sensitive
  to numerical changes. Keep the independent kernel and posterior checks at both sizes.
  Report all cosines, overlap-matched labels, state count, unmatched states and map FSC at 0.143.
  A better score with a different count may pass. Deterministic starts give one scientific trial per
  dataset. Timing repeats supply no independent scientific evidence.

**Speed.** Rebuild comparable Release binaries. Use all allowed cores, log actual teams, load, device,
compiler, MLX revision, cache mode, storage and hashes. Interleave at least three repeats per arm
(six on hybrid CPUs, protocol from the [plan guide](../../guides/how2write_agent_plans.md#6-performance-plans)).
Freeze relative noise as the base range divided by its median for each scope. Repeat an inconclusive
block intact. Keep failures. Record medians, ranges, thread-seconds and the slowest lane.

| Comparison | What it isolates |
| --- | --- |
| Shared CPU and shared GPU | Current production alternatives, rerun on this build |
| Fixed parts, CPU workers vs GPU workers, host solve in both | Worker offload including packing, waits, file writes and ordered master read/fold |
| Same GPU parts on one, two, then every feasible concurrent count | Concurrency alone, sweeps at fixed team and at fixed total CPU allowance |
| Worker-only GPU vs complete GPU fit | Master solve contribution, including merge |
| Planned vs shared GPU and best feasible explicit layout | User-visible cost of the chosen layout, including delivery |

Use the larger fixture for the scaling verdict. Require **over 30%** median reduction in the worker
round versus its distributed CPU control (repository rule for a second computation path). Recommend
multiple lanes only if fit wall beats both the one-lane control and shared GPU beyond measured noise,
with no process regression beyond noise at equal delivered work. Report the 10k crossover separately.
If only worker offload wins, say so. Keep shared execution as the recommendation where it wins.
Never add concurrent worker times, nested timings or paired fit totals to obtain wall time.

**Capacity.** Pair every estimate with its measured kind and interval. Follow the resources policy
for per-role safety factors `max(1, 1.05 × worst verified ratio)`. Above 1.5 find the missing term.
Validate on held-out runs. Require measured peaks within charged bounds, each buffer within its limit
and aggregate concurrent use within node headroom and device allowance. Record MLX live peak and cache
separately per process. Sample the node across barriers, including idle lanes. Check unified memory
without double counting and discrete VRAM separately from host RAM. Missing measurements remain open.

## 7. Common rules and stop conditions

Use `scripts/check_tree.sh`, `./recompile.sh --with-tests` and the affected existing suites per
[test policy](../../policies/test_environment_policy.md). Extend existing tests with planted failures.
Keep `flex_dag` and `mlx_seam` enforced. Only the initial thread may touch live MLX handles.
Keep comments self-contained. Add a file row before a necessary in-scope edit. Stop for a conflicting
contract, missing control or change of scope. Never waive identity, scientific, memory or strict route
checks, relax a bound after seeing the candidate, or mistake CPU fallback for GPU evidence.

Use fresh work directories and verify source manifests before and after. Reserve scratch for all parts,
models and delivered maps. Distinguish logical bytes from physical I/O and warm from cold reads.
Keep logs, manifests, commands, build IDs and raw metrics under the run root. Append evidence and
deviations to this note's Progress. Recheck concurrent changes before resuming. No automatic default
change without a representative real-data result and maintainer review.

## 8. Phases

### Phase 0. Establish the crossover experiment before source edits

Save Release and Debug controls, run the fast gate, `test=flex_pca_blobs nthr=4`, `test=gpu_route mlx=yes`
on hardware and the suites below. Verify UI keys, selection and state delivery. Run twice per identity case
on fresh copies of the original 5,000-per-state VCRNAPOL at SNR 0.1, with the shared CPU, shared GPU
and distributed CPU at two and four parts. For timing omit `nthr` only after verifying actual teams.
On this base give distributed parts equal explicit shares of the CPU allowance.

```bash
export SIMPLE_QSYS=local SIMPLE_SEED=20261221
simple_exec prg=flex_pca mode=single projfile="$PWD/vcrnapol.simple" vol1="$PWD/truth_mean.mrc" \
  pgrp=c1 mskdiam=280 neigs=10 n_probe_iters=4 mkdir=yes mlx=no nparts=2 nthr=1
```

Use a second dataset with 50,000 independently simulated particles per state at the same SNR (proposed target).
Generate with SIMPLE `simulate_particles`, import and verify truth, halves and poses. Never repeat a stack.
Keep working box 64 and rank 10 for scaling. Separately test a larger actual crop and rank 20 one at a
time for capacity. Record exact lattice dimensions. Missing labelled data blocks the corresponding verdict.

Check the codec against `write_probe_part_kernels`. For K components and P packed slots the two halves
carry `2 P (4 K(K+1)/2 + 8 K)` bytes per fit per part before headers and statistics. At K=10 and
P=294,320 this predicts 176,592,000 bytes. Four paired rounds plus one joint at that shape imply
1.59 GB written and as much read **per part**, even when lanes run in waves. Verify actual file sizes,
scratch peaks and fold wall. Reorder performance experiments if measured costs warrant it.

**Exit:** Base passes its applicable checks or failures are isolated and recorded. Freeze commands,
reference products, science scores, noise bands and scratch requirements before judging changes.

### Phase 1. Measure both roles and prove the demand

Add `simple_flex_demand` beside `simple_refine3D_demand`. Consume plain sizes from allocation owners.
Keep FLEX independent of qsys and the planner. Count fixed, per-particle and per-thread terms at actual
team and batch sizes. FLEX allocates for `MAXIMGBATCHSZ` (500), even for a short final batch.
`resource_plan%new` assumes `min(part size, team × BATCHTHRSZ)` (50 per thread). Add an optional
batch capacity supplied by FLEX so the estimate, JOB and allocations agree. Preserve existing callers.
Use checked byte arithmetic and the same shape predicates at planning and device setup.
Size each polar bank from its global fit count. Charge mixture factors, thread and fit sums,
returned index scratch and the master’s full warm-up and clustering workspace. The codec
borrows the latent arrays. Count their storage once and their file traffic separately.

| Interval | Charge |
| --- | --- |
| Worker | Project, models, prepared planes, FFT scratch, host packed sums, CPU accumulators where active, tile lists, cache and serialization scratch |
| Worker GPU | Both paired insertion slots via `flex_insert_fit` together with both model banks and shared scratch via `flex_estep_fit`, held residuals and transfers counted once |
| Master during jobs | Live selection, project, model and history, retained host and device memory including runtime and idle pool |
| Master after DONE | Ordered part reader, packed copies, merge and PCG workspace via `flex_solve_fit`, then embedding, state inference and publication peaks |

Use `gpu_share_bytes`, `gpu_runtime_reserve`, `gpu_cache_cap` and largest-buffer tests. No matcher work cap
for resident sums. A negative buffer limit means none (CUDA): the memory share alone bounds the lanes. An unknown device size admits none.
Separate overlapping allocations from successive peaks. Emit `RESOURCES` master and part records
alongside FLEX timings, keyed by stage, iteration, part and PID. Include setup, list building, uploads,
waits, write, barrier, fold and cleanup. Check every size at two shapes against actual storage.

**Exit:** CPU identity holds, all measured terms reconcile and synthetic unified and discrete nodes
pass exact-fit, one-byte-short, unknown limit, overflow and single-buffer tests. Changes to the shared
planner must also pass the refine3D and solve3D resource suites in the
[resources policy](../../policies/resources_policy.md#tests) before the next phase.

### Phase 2. Plan and dispatch CPU rounds first

Follow `apply_plan` and `admit_lanes` in `simple_refine3D_strategy`. Resolve the layout in
`master_plan_partitions` after selection, before finalizing part paths, padding, job descriptors and qenv.
Try `most_lanes` downwards with rebuilt demands, `resource_plan%new` and the actual even split.
Each paired slice needs at least two selected particles in **each** mod-4 half. Verify the existing
global minimum of 100 per half too. Decrease a planned count on invalid slices. Diagnose invalid explicit
slices. Use `admit`, `fill_lanes` and the JOB allocation record. Compare sent and received shares and caps.
The current `admit` tests host headroom. Bound GPU demand at planning over all planned lattices, then
recheck the actual device shapes and limits before each round, including on discrete cards.

**Master team and post-fit time.** At 100k the original shared Metal median was 255.53 s,
including 106.48 s in the fit and 50.02 s in delivery. The remaining 99.03 s includes
70.67 s for reliability and deconvolution. That pair took 168.30 s on the six-thread
four-part master. Even removing its entire worker rounds left about 297 s. Repeat with
the corrected model. At fixed worker teams compare the original master with one using
its full CPU allowance after the barrier. Log actual teams, scratch, retained lane memory,
reliability and deconvolution, other post-fit time, delivery and process wall separately.
Recompute the time outside worker rounds before predicting a gain from GPU workers.

**Exit:** `test=unit_parallel` suites `resource_plan`, `qsys_environment` and `gpu_traffic` pass.
Test omitted, zero and positive counts, explicit teams, caps, local-only restrictions, skewed selection,
one lane and four parts on two lanes. Force reduced and zero admission. Prove PID reuse, exact coverage,
ordered fold under reversed completion, rejection of interleaved shards, CPU identity and
no MLX calls on a CPU-only build. Verify the post-fit team and its memory charge at 100k.

### Phase 3. Run the particle rounds on GPU workers

Extend `flex_gpu_pass` by role. Replace the shared pass's literal one in `open_gpu_route` for workers
with the JOB's admitted GPU count and cache limit. Use `gpu_share_count` for explicit layouts.
Connect `run_worker` and the paired and joint drivers to the existing
E-step and insertion devices only. Load each round's new means, basis and metadata. Keep the current
residual handoff, fetch and add once per fit, write the existing part and return before `iter_finish`.
Keep mean preparation and embedding on CPU. Exercise CPU solve as an isolated development control.

**Exit:** Extend `test=unit_heterogeneity suite=flex_devices` and `test=flex_pca_blobs nthr=4`
to prove roles and numerical bounds. Run strict `test=gpu_route mlx=yes` and inspect each GPU JOB for its route,
zero redundant plane uploads and zero worker solves. Test with `cache_dir` omitted and set on a cropped
run. Verify plane cache adoption and local part paths separately, since the key affects both. Alternate
job shapes and force worker failure. Record the worker speed gate and measured peaks before proceeding.

### Phase 4. Solve on the master and judge the complete fit

Lend only the solver to the distributed master for the paired solves, merge and joint update.
Check its budget before dispatch. Acquire working storage after the ordered fold and free it before
the next worker peak, or charge any retained buffers explicitly. Release the pass before publication.
Test `auto` master refusal with working GPU lanes, strict refusal and a failed worker after launch.

**Exit:** Run section 6 in full, including a Release run with benchmarking **off** and peak sampling
that adds no graph evaluations. The [lazy solve](flex_fit_gpu_report.md#benchmark-off-solve) used more
memory than the timed solve. Verify route, caps, peaks, cleanup and throughput across repeated jobs.
Report the fastest safe layout and the planner's choice even if distribution loses.

### Phase 5. Qualify and document

Run `bash scripts/run_mlx_qualification.sh BACKEND BUILD` for `cpu`, `metal` and `cuda` on their builds,
plus `python3 scripts/mlx_cuda_text.py check --plant` and `run --plant`. Run actual distributed jobs on
Apple silicon and NVIDIA. CPU emulation cannot close either hardware gate. Record unavailable hardware
as open with exact replay commands. Rerun the existing refine3D and solve3D resource regressions.

Separately replay identical published weights through CPU and GPU `run_rec3D` on the native box after
the fit releases its devices. Compare maps, FSC, peaks and process wall against the
[earlier trial](flex_fit_gpu_report.md#vcrnapol-and-state-delivery). Keep forwarding `mlx` out of
production pending a separate verdict under the [reconstruction policy](../../policies/mlx_reconstruction_policy.md).

**Exit:** Record a keep, limit or reject decision per backend with evidence. Update the policies,
user guide and generated references for retained behaviour. List unresolved gates and review items.

### File table

Paths below `src/main/` unless rooted at a named repository directory. Read the existing qsys pool,
private driver, refine3D strategy and demand as templates. Leave those implementations intact.

| Files | Purpose | Phase |
| --- | --- | --- |
| `docs/algorithms/heterogeneity_analysis/flex_pca.md`, generated Fortran indexes | Explain the fitted prior and regenerate the indexes | 0 correction |
| `flex/fit/simple_flex_pca_{fit_driver,fit_types,posterior}.f90`, `flex/fit/simple_flex_probe_fit*.f90` | Correct CPU mixture ownership, per-fit mean scales and round transport, validate returned rows, refresh scientific controls | 0 correction |
| `resources/simple_refine3D_demand.f90` | Export existing assembly and reconstruction part estimators without changing their calculations | 1–2 |
| `resources/simple_resource_demand.f90`, `flex/run/simple_flex_pca_rounds.f90`, `strategies/parallelization/simple_flex_pca_strategy.f90` | Checked term arithmetic and passive records across the round boundary | 1 |
| `flex/fit/simple_flex_lattice_volume.f90`, `flex/fit/simple_flex_pca_{embed,fit_types,polar}.f90`, `flex/states/simple_flex_pca_deconv.f90` | Host workspace sizes at allocation owners | 1 |
| `resources/simple_node.f90`, `flex/fit/simple_flex_pca_polar.f90` | Require custom kernels on the FLEX survey, exercise described buffer limits and share the exact low-frequency grid count | 3 |
| `resources/simple_flex_demand.f90` (new), `resources/simple_resource_{plan,records,plan_tester}.f90`, `src/defs/simple_defs_resources.f90` | Terms, calibration, admission and tests | 1–4 |
| `flex/simple_flex_{bench,insert_device,estep_device,solve_device}.f90`, corresponding testers, `flex/fit/simple_flex_pca_{mstep,planes,plane_cache,coupled_op}.f90` | Sizes beside allocations, timing and bounds | 1–4 |
| `strategies/parallelization/simple_flex_pca_strategy.f90`, `flex/run/simple_flex_pca_{rounds,artifacts,stages,project_gateway}.f90` | Layout, requests, scratch and child resources | 2–4 |
| `commanders/simple/simple_commanders_flex_pca.f90`, `params/simple_parameters_phases.f90`, `ui/simple/simple_ui_heterogeneity.f90` | Key validation and metadata | 2–4 |
| `flex/run/simple_flex_pca_application.f90`, `flex/fit/simple_flex_gpu_pass.f90`, `flex/fit/simple_flex_pca_{fit_driver,pairmerge}.f90`, `flex/fit/simple_flex_probe_fit*.f90` | Role lifetimes, borrowing and ordered reduction | 1–4 |
| `flex/run/simple_flex_pca_application_tester.f90`, `commanders/test/simple_{commanders_test_highlevel_flex,test_flex_device_fixture}.f90` | Round and workflow tests | 1–5 |
| `scripts/checks/{flex_dag,mlx_seam}.py`, `scripts/tools/plot_refine3d_bench.py` if needed | Boundary checks with plants and benchmark summaries | 1–5 |
| `AI_notes/policies/{resources_policy,mlx_flex_policy}.md`, `docs/guides/process_heterogeneous_datasets.md`, generated command reference and Fortran indexes | Measurement guide, CPU planning contract and GPU qualification through the owners | 1, 2, 5 |
| `commanders/simple/simple_commanders_flex_tree.f90`, UI metadata, resources policy, user guide and generated references | Explicit zero is a local, fresh single fit only | 2 |
| `mlx/simple_gpu_{device,budget,traffic_tester}.f90`, `commanders/test/simple_gpu_lifetime_tester.f90`, `pftc/mlx/simple_pftc_{match,view}_device_mlx.f90`, `volume/{simple_rec_device,mlx/simple_rec_device_mlx}.f90`, MLX backend policy | Apply and test the final free margin for all cache users | 3 review |
| `resources/simple_resource_plan.f90`, `flex/run/simple_flex_pca_rounds.f90` | Reserve the larger of successive device peaks at planning and readmission | 4 |
| `AI_notes/policies/mlx_flex_policy.md`, `docs/guides/process_heterogeneous_datasets.md` | Explain the master route, strict requests and CPU fallback | 4 |
| `src/utils/qsys/simple_qsys_env{,_tester}.f90`, `strategies/parallelization/simple_flex_pca_strategy.f90` | Use the scheduler's queue resolution before planning or launching jobs | 4 review |
| `flex/mlx/simple_flex_solve_device_mlx.f90` | Bound the lifetime of the residual replacement transform on long solves | 4 review |
| `ui/simple/simple_ui_heterogeneity.f90` and generated `docs/reference/programs/flex_pca.md` | Correct FLEX help for local planning, worker teams and the fit route | 5 |
| `.github/skills/simple-main-flex/SKILL.md` | Document shared and distributed GPU roles, admission and verification | 5 |
| This note and `AI_notes/notes/README.md` | Progress and status | All |

## Progress

### Phase 0 · M2 Ultra · 2026-12-22 to 23

Unmodified source at `d287dcd8b`. The run root is `build/flex_dist0_d287dcd8b/`. The durable
archive is `gpu_port/distributed_phase0_d287dcd8b/` beside the two dataset directories. Use
`Release/` and `Debug/` there, with their binary manifests, configuration and build logs.
Both use GNU Fortran 15.3, MLX 0.32.5, MLX-C 0.8.0 and mlx-fortran `ef1a1050797b`.
The machine has 16 performance and 8 efficiency cores, 192 GiB unified memory and a
161.3 GiB device allowance. Use the real Metal device. A sandbox-only probe saw zero devices.

**Gates.** Both builds passed all 15 fast suites, the three parallel suites in Phase 2
(384, 74 and 74 assertions), `flex_devices` (27), `lib_heterogeneity` (73),
`gpu_route mlx=yes` (2,621 across 15 groups) and `flex_pca_blobs nthr=4`.
See `Release.tests`, `Debug.tests` and the test directories they name.

**Inputs.** All 12 original checksums passed. For the larger case use the sibling
`50000_each_snr0.1/` of the [original dataset](flex_pca_vcrnapol_cpu_baseline.md#command-and-inputs).
`generate.sh` used SIMPLE `simulate_particles` with seed 20261222, the same volumes and settings
and 100,000 new projections. SIMPLE ended normally. The sandbox denied the timing wrapper's
final clock query, so `import.sh` resumed from the completed stack. `preserve.sh` reimported
beside the original and checked the absolute stack path and every project row against the first
import. `validate.py` verified both populations, all poses, shifts, CTFs, row indices, alternating
halves and distinct image hashes. Keep truth labels outside the one-population project.

**One-thread controls.** `identity.sh` ran two fresh copies per layout via `fit.py` with the
Phase 0 command, seed 20261221 and `nthr=1`. These concurrent runs test identity only.
Every declared product repeated byte for byte within each layout (`identity-reference.json`).
Each run retains its exact command, log, BENCH, hashes, truth scores and comparison with shared CPU.

| 10k layout | Repeated files | States | Assigned | ARI on assigned | Leading cosine vs shared CPU |
| --- | ---: | ---: | ---: | ---: | ---: |
| Shared CPU | 38 | 3 | 8,718 | 0.673492 | 1 |
| Shared Metal | 38 | 3 | 8,718 | 0.673492 | >0.999999999999 |
| Two CPU parts | 47 | 4 | 10,000 | 0.507702 | 0.999642 |
| Four CPU parts | 47 | 4 | 10,000 | 0.507702 | 0.999642 |

All four separate the sources perfectly. Shared CPU and Metal agree on every assignment, including
the 1,282 unassigned rows. Both distributed CPU runs gain coverage and miss the shared CPU ARI
floor by more than 0.16. The first initial basis volume matches. The sigma files and first-round
likelihoods already differ before the state decision. Preserve both comparisons and flag the failed cross-layout
check. No margin was changed. Overlap matching leaves distributed state 2 unmatched. Across matched
full maps no shell falls below 0.143 (`maps-id.log` and `state_fsc.tsv`).

**Blocking difference in the base.** Both layouts request the 16-component latent mixture with
one warm-up iteration. Only shared runs log `MIX initialised` for both halves and then update it.
The control flow predates GPU work (`be67a33a41`).

- In `simple_flex_probe_fit_engine.f90`, `fit_engine_iterate` calls `iter_reduce` only on the
  in-process branch. The distributed master takes `dispatch_round` and folds part statistics.
- In `simple_flex_probe_fit_estep.f90`, `fit_iter_reduce` excludes workers from the only block
  setting `l_mix_active` true. Its distributed initialization and M-step branches cannot run.
  `save_probe_state` in `simple_flex_pca_basis.f90` sends rank, eigenvalues and noise, with no
  mixture parameters. A relaunched worker consequently calls `probe_solve_plain` after warm-up
  where the shared fit calls `probe_solve_mix`. This is distinct from downstream state selection.

The base thus compares different posterior models. The earlier sigma differences prevent attributing
the entire score shift to this one defect. Before a GPU parity verdict, resolve CPU mixture ownership
and propagation with the maintainer. Test that the master updates once after ordered reduction, each
worker consumes the right half and iteration, and mixture use agrees after warm-up. Retain these
base results and remeasure any corrected CPU reference separately. Never mask this with an ARI waiver.

**Part traffic.** At rank 10 and 294,320 slots, worker records confirm 176,592,000 bytes per
fit per part. The file observer tracked each temporary file by inode through rename and deletion.
Two parts wrote 3,181,808,640 bytes across ten files, four wrote 6,361,697,280 across twenty.
The reader consumed those files again. These are logical bytes, including metadata and statistics.
The same two or four lane PIDs served all fit rounds. See `meta.json`, `QSYS_RESIDENT_BENCH.txt`
and `assess.py` for sizes, lane intervals, the slowest worker and the master's separate fold.

**Capacity controls.** Separate 10k runs varied one input at a time. The crop override also changes
the derived low pass. Peaks are measured per process with benchmarking on. No lane count follows
from these shared GPU peaks alone.

| Crop, rank | Low pass (Å) | Slots | Shared Metal peak / solve bound (GB) | Two-part CPU master / largest worker peak (GB) | Fit files written (GB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 96, 10 | 9.6328 | 1,240,596 | 5.70 / 9.49 | 15.18 / 6.72 | 13.40 |
| 64, 20 | 16 | 294,320 | 3.87 / 6.63 | 10.75 / 5.06 | 10.60 |

**Release timing protocol.** `timing.py` ran six blocks per dataset, alternating forward and reverse order, with shared CPU,
two CPU parts, shared Metal and four CPU parts. Each uses 24 cores (24, 12, 24, 6 threads per team),
CPU delivery, local storage, no `cache_dir` and no cache flush. Require at least 90% instantaneous
CPU idle over a three-second sample before each launch. Keep the moving load averages separately.
The fit spans paired setup through embedding. Rounds sum dispatch through ordered fold over four
paired iterations and the joint iteration. Fold is included. Medians below are seconds. Parentheses
give the frozen noise as range divided by median. See `timing-summary.json` for every scope and
`timing-full.json` for individual runs, lane intervals, thread-seconds and scientific measurements.

| Particles | Layout | Fit | Rounds | Fold | CPU delivery | Process |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 10k | Shared CPU | 102.52 (4.8%) | — | — | 10.09 | 124.44 (3.8%) |
| 10k | Two CPU parts | 62.41 (2.6%) | 45.70 (3.0%) | 0.68 | 12.14 | 87.49 (1.6%) |
| 10k | Four CPU parts | 54.76 (0.5%) | 30.49 (1.2%) | 1.32 | 12.27 | 83.68 (0.8%) |
| 10k | Shared Metal | 20.36 (3.2%) | — | — | 9.97 | 42.22 (2.6%) |
| 100k | Shared CPU | 867.01 (3.4%) | — | — | 49.77 | 1015.23 (2.8%) |
| 100k | Two CPU parts | 458.99 (3.7%) | 421.05 (4.0%) | 0.74 | 39.33 | 620.00 (2.7%) |
| 100k | Four CPU parts | 316.22 (0.6%) | 254.44 (0.8%) | 1.46 | 37.51 | 551.61 (0.4%) |
| 100k | Shared Metal | 106.48 (0.4%) | — | — | 50.02 | 255.53 (0.4%) |

**Scaling result.** At 100k, the summed slowest lane intervals were 420.27 s for two parts and
252.94 s for four (medians). The fold stayed below 1% of round wall. Four parts wrote 6.364 GB.
The largest sampled total of top-level run files was 5.20 GB (0.5 s samples, excludes nested files).
Provision scratch for concurrent paired files, input and delivered products beyond that lower bound.
Across the 48 timings all 360 worker fit files were observed. Input checksums passed again afterwards.

The four-part master reported a 24-thread allowance but recorded six threads in `FLEX_PCA`.
Reliability and deconvolution took 168.30 s versus 93.05 s at two parts and 70.67 s on shared
Metal. Even subtracting all 254.44 s of particle rounds from the four-part median leaves about
297 s, above the shared GPU process. Measure the master on its full team in Phase 2, including
its scratch. Keep stage speed and end-to-end comparisons separate. The layouts fit different
posteriors, and at 10k also deliver different numbers of maps.

**Scientific references.** All six 10k repeats per arm reproduced the one-thread scores above.
The shared 10k coverage also falls short of the [older Metal verdict](flex_fit_gpu_report.md#identity-and-scientific-verdict).
The [one-thread comparison](#review-before-phase-2-on-m2-ultra) traces the difference to the
FFTW build. At 100k all runs separated both sources, assigned every particle,
delivered four maps and reached 4.11 Å at half-map FSC 0.143. Against the first shared CPU run,
the full-map comparison uses one-to-one maximum particle overlap, excluding zero-overlap pairs.

| 100k layout | Assigned ARI range | Matched labels | Minimum leading cosine | Minimum matched shell FSC |
| --- | ---: | ---: | ---: | ---: |
| Shared CPU | 0.538571 | 100,000 | 1.000000 | >0.999999 |
| Shared Metal | 0.538462–0.538516 | 99,968 | >0.999999 | 0.999975 |
| Two CPU parts | 0.666757–0.666758 | 64,548–64,552 | 0.999537 | 0.840805 |
| Four CPU parts | 0.549568 | 84,472 | 0.999537 | 0.935357 |

At two parts state 4 on each side shares zero rows with its forced counterpart. Report both as
unmatched. The forced pair crossed 0.143 at shell 7. See `matching.log`, each `state_fsc.tsv`
and the retained negative comparison in `state_fsc_forced.tsv`. No positive-overlap pair crossed.

**Original exit with a base failure.** `frozen.json` fixes first-run CPU references by topology, all
six repeats, margins from section 6, measured CPU A/B cosines and noise before any source change.
Within-layout checks pass. Every distributed 10k CPU timing fails the shared ARI check.
This finding led to the separate CPU correction below. No acceptance criterion was relaxed.

### CPU correction before Phase 1 on M2 Ultra

On 2026-12-23 the maintainer requested a separate correction after the failed Phase 0 comparison.
The original source, thresholds and results above remain the negative control. For the
GPU phases, keep the corrected CPU model and its worker format fixed. No resource,
scheduling, MLX or state-selection change belongs to this correction.

**Model and reduction.** The local reduction sums threads. The distributed master folds
those same sums in part order. Only the common master tail calls `update_mixture`, once
per fit before the basis update. Each A/B fit warms independently, then the next workers
get the four double-precision posterior factors for their own half in a temporary
`flex_pca_probe.txt.prior`. Its header binds stage, iteration, fit count, fit ID, rank and
mixture width. Close before dispatch and remove after the barrier. The joint fit starts
plain. Rank changes trigger a fresh warm-up. The delivered probe tables keep their format.

The transient part codec advances from 13 to 14 for this CPU correction. Deploy matching
master and workers. Check iteration, fit and exact ordered particle indices before folding.
During warm-up, fill the master's existing latent array from every shard, including skipped
rows, so the shared initializer sees the same ordered input and ignores zeros. A stride sample
capped per part would change its seeds with topology. Active rounds send only the sufficient
statistics and row identities alongside the usual packed sums. Responsibilities must sum to
the valid count. Budget four bytes per selected index per iteration and eight per latent
component per selected row on warm-up in addition to the fixed headers and statistics.
Size the polar bank from the whole fit, even on a small shard. At 100k this means 1,250
directions for each half and 2,500 for the joint fit.

**Two distinct corrections.** The master log check in `check_mix.py` failed on the original
distributed run with zero updates. It expects A and B at iterations 1 through 4, then one
new joint initialization. With mixture transport fixed, both 10k topologies still assigned
only 8,421 rows and reached ARI 0.651581. Fit A had overwritten the full-selection mean
scale. Its old default file matches the new A file byte for byte in the one-thread two-part
run. Use independent A and B files and reserve the default for the joint pass. This change
added 316 assignments, removed 19 and moved four between states in each one-thread
comparison. The 10k grid is 1,000 directions in
all cases. The small bootstrap sigma differences remain. Do not require byte identity
across layouts.

**Evidence.** `build/flex_corrected_d287dcd8b/` contains the source patch against
`d287dcd8b`, isolated Release and Debug builds with tests, commands, logs, hashes,
worker observations and scores. The same compiler, MLX stack, input manifests, seed,
crop, rank and command as Phase 0 apply. Trials overlapped and measure science only.
Retire the old distributed timings, traffic totals and noise as controls for future
speed decisions. Remeasure corrected CPU alongside the candidate using section 6.

Both fresh one-thread 10k runs at each CPU layout repeat all 38 products byte for byte.
Shared CPU also matches all 38 original products. Both distributed layouts change as
expected. Each delivers three states with the same 8,718 labels and 1,282 unassigned
rows as shared CPU. At full teams, two and four parts write 3,180,728,856 and
6,359,657,712 logical bytes respectively. Each keeps the same two or four lane PIDs
over the five rounds.

**Scientific baseline.** One Release trial per full-team layout. All separate the two sources
perfectly, with no unmatched states. Each comparison uses the original shared CPU at the same
size. The new shared runs reproduce those decisions exactly. FSC here is the minimum over all
shells of the overlap-matched full maps.

| Particles | Parts × threads | States | Assigned | Assigned ARI | Matching assigned labels | Minimum FSC |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 10k | Shared 24, 2 × 12, 4 × 6 | 3 | 8,718 | 0.673492 | 8,718 | >0.99999996 |
| 100k | Shared 24 | 4 | 100,000 | 0.538571 | 100,000 | >0.99999997 |
| 100k | 2 × 12 | 4 | 100,000 | 0.538613 | 99,960 | 0.99998640 |
| 100k | 4 × 6 | 4 | 100,000 | 0.538560 | 99,963 | 0.99998640 |

Leading merged-basis cosines exceed 0.9999999999 and every principal cosine exceeds
0.99999999. The measured A/B floors are 0.9982 and 0.9993. No matched full-map shell
crossed 0.143. Delivered half-map FSC 0.143 resolutions are 4.16, 4.16 and 4.11 Å
at 10k and 4.11 Å for all four 100k maps. Both 100k layouts used the expected bank sizes
on every worker. Their total fit file traffic written was 3,196,928,856 and 6,375,857,712
bytes respectively. The earlier shared coverage discrepancy at 10k remains outside this
topology correction.

**Validation.** All 12 scientific trials passed the original margins. Both independent build
directories used the Phase 0 build and gate scripts to keep the checkout's tests-off build
intact. Release and Debug each passed all 15 fast suites, the three resource and qsys suites,
strict Metal `gpu_route mlx=yes` (2,621 assertions), `unit_heterogeneity` (316), `flex_devices`
(27), `lib_heterogeneity` (73) and `flex_pca_blobs nthr=4`. The probe suite checks analytically
soluble A/B priors and the global grid on a small shard. In separate two-part trials
`faults.py` replaced half A with B's ID, rewound the iteration and repeated the first particle
block in the second part. All three jobs failed with the intended diagnostic. Both input
manifests and installed binary hashes verified. The docs checker and strict MkDocs build passed.

The durable archive beside the Phase 0 archive is `gpu_port/distributed_corrected_d287dcd8b/`.
Use `frozen.json` for the exact per-layout scores, bounds, principal cosines and overlap tables,
`id-*/products.json` for the fixed-topology identity gate and each `state_fsc.tsv` for map
comparisons. Keep the failed `mixture-only/` trials as evidence.

### Phase 1 demand and passive measurement

The strategy attaches a reporting callback to distributed fit rounds under benchmarking.
`shmem_execute` never calls `start_flex_records`. A benchmarked shared fit sets the
stage name in `size_iteration`, then returns at the unassociated callback check.
The new memory samples are confined to distributed fits. The domain
provides dimensions and storage counts. The planner lives in `simple_flex_demand`.
For Phase 2, supply the same dimensions **before** dispatch and use
`batch_capacity=MAXIMGBATCHSZ` for both roles. Preserve the actual per-role team.
Require a successful demand for each interval and check the largest allocation and
per-process share separately. An unknown device size admits no GPU lane. An unknown buffer limit
leaves the share as the bound (corrected 2026-12-29: refusing it stopped every CUDA card).

- Worker banks use the globally selected direction count. Packed and expanded host
  sums include both halves. The batch holds 500 slots even for a seven-row shard.
  The GPU estimate counts two insertion slots once, adds each resident E-step bank
  with its held residuals and takes the maximum scratch across fits. Host list
  building, uploads and the packed fetch have distinct lifetimes.
- The master keeps both stashes across iterations and retains the paired fit into the
  joint pass. The fold needs one ordered reader. The host solver retains tables and
  FFT pools and uses one active workspace. Device solves run in sequence. Embedding,
  state inference and publication are separate intervals. State delivery uses the
  existing CPU assembly estimate at the requested reconstruction box.
- Use `memreport=yes` and join `BENCH/RESOURCES_BENCH*.txt` to `FLEX_FIT` and
  `FLEX_MSTEP` by PID, part, stage and iteration. The barrier time includes dispatch
  and waiting. Never add it to worker times. The interval at entry may already hold
  more memory than the arrays in use, particularly after PCG. Charge that excess
  once. The idle pool column belongs to the node, outside the master's measured
  process. Account for idle lanes only while they are idle. A previous lifetime peak
  on a reused macOS worker is a floor for comparing that process's later records.
  The Linux path uses a resident-set span. Missing measurements stay missing.

**Calibration.** The run root is `build/flex_dist1_d287dcd8b/`. The first estimates
(`cal64`, `cal96`) missed memory at the transition from solve to setup and embedding,
and missed the native state assembly. The 64-pixel second setup inherited 2.40 GB
against a 0.76 GB estimate. These trials are diagnostic only. After accounting for
those lifetimes, the first one-thread paired trials (`id-p2-1`, `id-p4-1`) gave
worst measured/estimated ratios of 1.1117 for the master and 1.0474 for the worker.
Freeze the factors at 1.17 and 1.10 respectively (1.05 headroom, rounded up to
hundredths). The final code additionally includes support, preparation scratch and
the previous merge stash. Keep this calibration separate from GPU qualification.

**Final Release checks on the M2 Ultra, 2026-12-23.** `Candidate/` is the final Release
build. The isolated builds use the corrected baseline toolchain with tests and MLX enabled.
For the six `final-*` runs use the corrected 10k command and seed, `mlx=no nthr=1 memreport=yes`,
twice each with omitted, two and four parts. All 38 products in each run matched the same
topology's corrected baseline byte for byte (228 comparisons). The distributed runs and
the three held-out runs gave 175 master and 360 worker records. All measured values were
within their charges. The largest measured/estimated ratios were 1.0830 and 1.0512,
respectively. A lifetime peak can repeat across records.

For the held-out checks use `nparts=4 nthr=6`, otherwise the same settings. The first
two columns of peaks are process footprint high-water marks. The simultaneous charge
uses the master plus active workers during dispatch, or the master plus idle lanes elsewhere.
Node headroom is the smallest available reading at sampled boundaries. Values are decimal GB.

| Trial | Master peak | Largest worker peak | Maximum simultaneous charge | Minimum sampled headroom |
| --- | ---: | ---: | ---: | ---: |
| 10k default crop 64 | 2.150 | 1.714 | 9.347 | 68.597 |
| 10k explicit crop 96 | 7.702 | 5.945 | 31.513 | 63.119 |
| 100k default crop 64 | 1.748 | 1.851 | 9.806 | 98.964 |

The two default-crop controls repeated every label at six threads, including unassigned
particles. ARI on assigned rows was 0.673492 on 8,718 of 10k and 0.538560 on all 100k.
Separation was 1. The 100k bank used 1,250 directions in each half and 2,500 jointly.
Multithreaded products varied at the byte level (9/38 and 0/47 matching hashes).
All corresponding principal cosines exceeded 0.99999999997. Keep the one-thread identity
gate. The 96-pixel run is a capacity test with a different resolution cutoff.
Runs overlapped and supply no performance comparison.

**Device checks.** With `mlx=yes nthr=24` and omitted `nparts`, all five rounds
reported GPU for insertion, E-step and solve at both shapes. The two resource tests'
byte bounds agreed exactly with the shared backend for every paired pass and every
solve. The live peak and cache columns refer to the entire shared session. They cannot
qualify an individual distributed worker.

| Crop and packed slots | Paired worker bound | Largest worker buffer | Solve bound | MLX live peak | MLX cache |
| --- | ---: | ---: | ---: | ---: | ---: |
| 64, 294,320 | 1,331,582,768 | 176,592,000 | 2,777,632,128 | 1,676,150,196 | 4,742,854,328 |
| 96, 1,240,596 | 4,459,693,168 | 744,357,600 | 9,494,829,216 | 5,698,225,588 | 14,749,440,552 |

Use `shared-default` for the first row. Specifying `box_crop=64` explicitly
(`shared64`) changes the derived low pass from 16 to 14.449 Å and the packed lattice
to 408,274 slots. Match the resolved band as well as the crop. The 96-pixel pair
uses `box_crop=96` on both routes. Both CPU and GPU score 0.426363 there.

**Verification.** Isolated Release and Debug builds passed all 15 fast suites,
`resource_plan`, `qsys_environment`, `gpu_traffic`, `unit_heterogeneity`, `flex_devices`,
`lib_heterogeneity`, `flex_pca_blobs nthr=4` and `gpu_route mlx=yes` (2,621 assertions
on Metal). Two overflow checks failed before the fix. The FLEX dependency check
rejected a planted import of the demand module from the rounds module. After adding
six checks using the recorded Fourier extents, both rebuilt resource suites passed
480/480. See `Candidate.tests`, `Debug.tests` and `unit-*/test.log` under the run root.
`identity-check.json`, `verification.json`, `scientific-checks.json` and `hardware.json`
record the product comparisons, memory audit, scientific controls and device checks.

**Handoff.** Do not extrapolate a lane count from the shared session. Its freed-buffer
cache exceeded even the solve bound at both sizes. Before opening devices in later
phases apply each allocation's cache limit, subtract retained master device memory from
available room and measure concurrent peaks and idle retention. Phase 2 is CPU planning
and dispatch only. No distributed GPU execution, NVIDIA or Linux results are claimed here.

### Review before Phase 2 on M2 Ultra

**Correction boundary, 2026-12-23.** Local commit `72212a124` contains the CPU correction,
algorithm page and their generated indexes. It requires matching version-14 master and
worker builds. The isolated Release build used the saved correction patch on `d287dcd8b`
plus one guard and its regression. Reading a second active prior into the same worker fit
raised an allocation error before the guard. The worker now discards the old factors
before adopting the next prior, including an inactive one. The rebuilt probe suite passed
127 checks. All 15 fast suites, `unit_heterogeneity` (318), `lib_heterogeneity` (73) and
`flex_pca_blobs nthr=4` passed on that build. All 13 committed files match the isolated
tree. Phase 1 measurements and scheduling work are outside the commit.

**Why the shared CPU control changed.** Run the Phase 0 command with `nthr=1` and
`nparts` omitted on the 10k input, seed 20261221. The Release source snapshots at
`44f92555d^` and `44f92555d` have identical `src/` trees. Both used GNU Fortran 15.3.0
and FFTW 3.3.11. The parent uses the exact conda-forge build from its lock file
(`nompi_h24d2f3d_102`, fast math). The child uses SIMPLE's pinned static archives.

| Snapshot | Two regions of the 5,000-row continuum | States kept | Assigned | Assigned ARI |
| --- | --- | ---: | ---: | ---: |
| `19d7ed36e` | 2,689 and 2,311 | 4 | 10,000 | 0.5064245571 |
| `44f92555d` | 3,718 and 1,282 | 3 | 8,718 | 0.6734915791 |

The bootstrap `sigma2_state.bin` already differs. The first paired A likelihood
(`-2logL/N`) changes from −0.6262073 to −0.6262070. Both runs propose four states.
`prune_underpopulated_states` requires both 2,000 effective particles and 2,000
highest-weight assignments per state here. The 1,282-row region misses both tests.
Those rows have no weight in any kept state and become unassigned. Separation stays 1.
The higher ARI covers fewer rows. Each coordinate table matches its historical reference
byte for byte, respectively the Phase 6 identity and corrected shared CPU run. The
parent matches all 47 reference products and the child all 38. The transition
predates `c02535e9e` and `6654aece7`. This comparison isolates the change
between the two GNU 15 builds. It does not identify the cause of the older GNU 16 result.

**Single-variable check.** Relink the parent's SIMPLE objects twice with the same
pinned double-precision FFTW. For single precision use the pinned Clang 23.1.7
`-O3 -fno-fast-math` build, then the same verified FFTW source, compiler and NEON
configuration with `-O3 -ffast-math`. Only the two single-precision archive paths
and output path differ in the link commands. Fast math reproduces all 47 of the
parent's products byte for byte. Disabling it reproduces all 38 of the child's.
The single-precision FFTW change alone suffices to flip the delivered state count.
Keep the pinned build. Section 6 separates identity at 10k from GPU science at 100k.

**Shared planner regressions.** The Phase 1 build passed the following in both Release
and Debug. `resource_plan` exercises refine3D iteration and multistate sizing and solve3D
child and native-final admission. The other suites cover the allocation owners, stage
rules and real resident processes. These checks do not measure end-to-end throughput.

| `simple_test_exec` test | Assertions per build |
| --- | ---: |
| `unit_parallel` (including 480 in `resource_plan`) | 1,006 |
| `unit_reconstruction` | 3,028 |
| `unit_pftc_align2D3D` | 10,062 |
| `forked_process` | 316 |

Use the complete build directory. An initial copy of `simple_test_exec` without its
adjacent `simple_persistent_worker` failed three qsys assertions. The same executable
passed beside its workers. The final runs used the installed programs with `nthr=4`.
Both combined builds also passed the 15 fast suites, `unit_heterogeneity` (318) and
`lib_heterogeneity` (73).

**Replay.** Under `build/flex_review_d287dcd8b/` see `README.md`, the two `.revision`
files, `history.sh`, `fast-probe.sh`, each `.run/command`, `comparison.json` and
`final-gates.log`. Use the exported tree IDs for the historical builds. The generated
banner can inherit the enclosing checkout. The runs overlapped and provide no timing verdict.
Both historical commands exited successfully. Both relinked controls reached normal
reconstruction and FLEX stops, then macOS denied `/usr/bin/time -l` access to
`kern.clockrate`. Its nonzero status is retained. `verify-controls.py` checked
the independently scored outputs, all 10,000 labels and every product hash in each control.

### Phase 2 on M2 Ultra

**Scope.** Local CPU planning and dispatch on the corrected `72212a124` tree with
Phase 1 sizing. See the [resources contract](../../policies/resources_policy.md) and
[user guide](../../../docs/guides/process_heterogeneous_datasets.md). Distributed
`auto` resolves to CPU. Strict distributed GPU fitting stops before accumulation.
Decision 3 is approved for the GPU work that follows.

**Phase 2 scheduler review (superseded by the [Phase 4 review](#phase-4-review)).** A fixed distributed command needs a positive worker
team on a cluster. Check the caller's queue or `SIMPLE_QSYS` before project
pickup. Check the project's saved queue before constructing the environment,
since persistent cluster workers can start during construction. Verify the
resolved backend before dispatch. Script generation validates teams during
parameter parsing. The tree commander rejects explicit zero before defaults.
The exec router only selects the commander.

With `SIMPLE_QSYS=slurm nparts=4` and no `nthr`, the old build reached
particle selection. The regression in `flex_pca_blobs` requires the missing
team error even without a project. Ten queue checks on disposable projects
passed, including a saved Slurm queue, command overrides, scripts and a
positive explicit team. Ten invalid layouts stopped before dispatch. These
checks exercise preflight only. No scheduler jobs were submitted.

Rebuilt the isolated Phase 1–2 CPU source in Release. The 15 fast tests,
resource plan (499 assertions), queue and GPU traffic (74 each), unit and
library heterogeneity (318 and 73) and FLEX devices (27) passed. For the
400-row one-lane command with four cores and no `nthr`, all five allocations
matched. Against the prior Phase 2 build only four probe summaries differed
(maximum relative change 1.04e-15). With `ncpus=1 nthr=1`, all 29 products
matched byte for byte and the truth scores agreed.

**Layout.** The master retains the caller's worker request separately from its
own capped team. Planning follows validation of the selection and precedes the
sigma bootstrap, job description, scratch paths and round files. The same
`split_nobjs_even` and mod-4 rule drive admission and execution. Keep 100 particles
per global fit half and the global project eo checks. Each actual worker shard
needs two rows per fit half and both project eo labels. A planned count can fall
on skew. A fixed split fails with the offending part number before any worker
starts. The ordered fold still rejects interleaving.

The preflight uses the lattice's count pass without allocating the cubes. The
two recorded lattices (64 and 96) match in expanded points, physical slots and
bytes. Use global polar bank sizes and upper bounds on rank, local rows and
delivered states. Peak worker and master demands cover both paired and joint
fits, paired retention, host postprocessing and native state delivery. The child
splits project rows, which can concentrate a selected subset on one worker.
At every planned round recheck current host room against the same peak demands.
The survey credits this process and the waiting pool. Reserve excess master
memory and conservatively withhold the aggregate pool credit on a reduction,
since individual idle shares are unavailable. This can leave a lane unused.
The JOB keeps its original allocation while fewer workers handle the same lists.

**Checks.** On the old executable omitting `nthr` failed the required-input check.
A first trial also showed `script=yes` wrote a script before entering the
commander. FLEX now permits an omitted team and rejects planned scripts during
parameter validation. Negative trials covered `ncunits`, scripts, nonlocal
queues, cached input, `pcafit`, tree mode, both strict distributed GPU requests,
a short global half and a short explicit shard. All stopped before dispatch.

- A 400-row smoke test used the first rows of the 10k set and rank three.
  `nparts=1` ran shared. At `nparts=0 ncpus=4` without `nthr`, one PID ran
  four paired rounds and one joint round. At `nparts=0 ncpus=10 nthr=0 mlx=auto`
  two five-thread workers did the same. All seven allocation fields matched
  the master on every JOB. `nparts=4 ncunits=2 ncpus=6 nthr=0` used two
  three-thread workers. The original full-table truth scorer refused the subset.
  Rechecking against the first 400 labels covered every requested row.
- On a separate noncontiguous selection the first 100 rows all belonged to
  mod-4 A. Four explicit parts failed at part 1. With a 20-core allowance
  the planner tried four, then ran three six-thread workers. The local plane
  cache was active, all 400 selected rows returned in order and temporary
  parts were removed. A separate plant exchanged alternating four-row blocks
  between two part lists. The real fold stopped with `probe part out of selection order`.
- With MLX disabled, the public, private and resident programs had no MLX
  linkage or undefined MLX symbols. The one-lane trial completed on that
  build and all five allocations matched. The resource suite exercises
  sufficient, reduced, exhausted and recovered headroom, including a retained
  master and waiting pool, without artificial pressure on the workstation.

**10k identity.** Use seed 20261221 and the corrected baseline command with
`mlx=no nthr=1`. For fixed parts also set `ncpus=1` to keep the master at
one thread. Each of the two shared, two two-part and two four-part runs
matched all 38 corrected products byte for byte. Four fixed parts on two
lanes (`ncunits=2`) matched the same 38 files. All seven gave three states,
8,718 assigned particles and ARI 0.6734915790694441. Per-round PID records
show the same worker pool across the five rounds. File completion timestamps
include reverse order. Every run returned the full ordered selection, with
one format-14 file per part per round and no leftover lists, parts or temporary
prior. These overlapping runs establish identity only.

**100k master team check.** One Release pair on M2 Ultra, 24 cores, 192 GiB,
GNU 15.3.0, MLX support built, CPU route, seed 20261221, no cache directory.
Use the corrected 100k project, native 180, crop 64, low pass 16 Å, rank 10,
four paired rounds and one joint round. The control used the verified Phase 1
Release binaries. The planned run used the final Phase 2 Release binaries.
Both used four six-thread workers with CPU delivery. The two processes ran
separately, starting at one-minute loads 3.23 and 2.88. One observation per
arm checks the layout and gets the scale of the tail. It cannot establish
a speed verdict under section 6. Repeat the interleaved controls there before
claiming a GPU gain.

| Seconds unless marked | Fixed `nparts=4 nthr=6` | Planned `nparts=0 nthr=6 ncpus=24` |
| --- | ---: | ---: |
| Master threads | 6 | 24 |
| Whole process | 579.64 | 429.23 |
| Fit from paired setup through joint output | 297.10 | 275.05 |
| Of which waiting for the five distributed rounds | 265.48 | 254.95 |
| Reliability and deconvolution | 175.76 | 71.44 |
| Other post-fit work including embedding | 61.56 | 39.41 |
| Native state delivery | 39.40 | 37.71 |
| Whole process minus the five rounds | 314.16 | 174.27 |
| Paired FFT pools charged, GB before safety | 0.331 | 1.323 |
| Master maximum interval footprint, GB | 1.744 | 2.593 |
| Largest worker lifetime footprint, GB | 1.873 | 1.859 |
| Waiting pool after the joint round, GB | 0.391 | 0.386 |
| Peak files in execution directory, GB | 5.204 | 5.204 |

The 24-thread master saves 104.32 s in reliability and deconvolution alone in
this pair. The fit time includes the worker rounds. The rest of the process
includes setup and publication. The planned bootstrap follows selection and
falls inside the application clock, so compare whole process times externally.
The original 255.53 s shared Metal median leaves only about 81 s for all
five rounds if the rest stays at 174.27 s. That is a target for the next
experiments, not a comparison on the same build.

All 20 JOBs matched the seven sent fields. No GPU was surveyed. The initial
plan charged 17.5 GB against 125.1 GB after the node reserve. Both runs wrote
6,375,857,712 bytes of fit parts. The planned run had 85 matched interval
records, no charge overruns and a peak concurrent charged bound of 9.657 GB
from the actual stages, including idle memory outside the barriers. Maximum
measured-to-estimated ratios before safety were 1.0000 master and 1.0283 worker.
The idle pool peaked at 0.731 GB. Sampled node usage peaked at 77.24 GB,
with at least 130.00 GB of raw headroom at the FLEX boundaries.
Use footprint for the interval checks. Process peak RSS was 5.794 GB on the
planned master and 4.748 GB on the control.

Both runs assigned all 100,000 particles to four states, separation 1 and ARI
0.5385599194933971. The planned labels matched the six-thread control and the
corrected four-part reference exactly, and 99,963 matched the corrected shared
CPU labels, with no unmatched state. Minimum principal cosines against the
corrected distributed and shared references were 0.99999999997 and 0.99999999122.
All four half-map FSC 0.143 resolutions were 4.11 Å.
Across the 360 overlap-matched full-map shells per comparison, minimum FSC was
0.99999994 against the corrected four-part run and 0.99998640 against shared
CPU. Every cosine and shell is in the recorded JSON and TSV files.

**Verification and replay.** See `build/flex_dist2_72212a124/README.md`. The
three isolated builds (Release and Debug with MLX and Release without it)
kept the existing tests-off build intact. On the final binaries all three
passed the 15 fast suites and `unit_parallel` suites `resource_plan` (499),
`qsys_environment` (74) and `gpu_traffic` (74). The earlier combined builds
also passed `unit_heterogeneity` (318), `lib_heterogeneity` (73) and strict
Metal `gpu_route mlx=yes` (2,621). CPU-only Release passed `flex_pca_blobs nthr=4`.
The last edits tightened admission for retained memory, subset delivery and
malformed allocations. The broader workflow and Metal gates preceded those
edits. The 100k planned run and skewed cache run used the final code.
The static gate passed. Linux and NVIDIA remain open.

**Review-before-push:** Explicit zero now plans a fresh local CPU fit. Check
the change to the local master team, omitted worker threads and CPU child
layout, strict distributed GPU refusal, the shard minima and the conservative
charge when reducing concurrency. The single timing pair cannot qualify a
speedup. Require positive worker threads on a cluster or in a script.

## Phase 3 on M2 Ultra

**Approved worker route.** The local development build implements decision 3
for fresh single fits. No default change. For explicit zero, try all admissible
GPU counts before CPU. A fixed layout keeps its partition and concurrency.
The master resolves `auto` once, and `ngpus=0` excludes the GPU. The only GPU
worker command is `yes`. A fresh distributed parent still rejects `mlx=yes`
because its solve requires Phase 4. The child map command uses CPU.

Each resident job opens its own strict pass with two insertion slots and a single
E-step device. The paired and joint drivers reload the current model and prior,
fetch each fit once, write format 14 and return before the solve. The process
survives DONE, the job's fit and session do not. Use the last seven allocation
fields in each planned worker's resource record to match the master's JOB.
`FLEX_FIT_BENCH_PART<n>.txt` records the stage backends and transfers.
The master remains the sole project writer.

**Capacity checks.** Plan the largest host and device intervals independently.
Keep the original device share on readmission even when fewer lanes are active.
Charge the active fit against the smaller of its share and its allocation. For
a fixed layout use the concurrent share and bound the cache after admitting
the actual model. The test suite covers a four-to-two readmission, a one-lane
GPU preference and a single-buffer refusal that restores the CPU search.

Two early trials exposed missing costs. At 400 rows, rank three, the first
master setup measured 1.216 times its estimate on CPU and 1.307 with the GPU
probe. Sample the retained process after queue setup and sigma bootstrap,
before model construction. The same trial on CPU-only Release and Metal Debug
then gave 0.880 and 0.905. Keep the 1.17 master and 1.10 worker factors.

The initial 100k run exceeded the cache reservation in all 20 worker records.
A 1,350,816,768-byte allocation for cache held up to 1,500,702,336 bytes.
In MLX 0.32.5, both Metal and CUDA allocators compare the existing pool size
with the limit before recycling an entire buffer. Lower the threshold by the
largest single E-step or insertion buffer rounded up to 16 KiB before loading
the first model. Record the actual threshold alongside live peak and cache.
Retain the failed run as a negative control.

**Failure checks.** On disposable 400-row copies, removing a shard half failed
the worker, repeating the first list in the second part failed the ordered
reader, and corrupting the prior's iteration failed a reused lane on round two.
None published results or replayed the failed round on CPU. The first two-lane
run also changed completion order without changing the ordered lists.

### Phase 3 controls and science

Use the Phase 2 Release configuration on `72212a124` plus the unstaged Phase 1–3
sources. GNU 15.3.0, FFTW 3.3.11 without fast math, mlx-fortran `ef1a1050797b`,
MLX 0.32.5, one Metal device, 24 cores, 192 GiB unified memory. Build with tests in
isolated directories because the development build excludes tests. The local run
root is `build/flex_dist3_72212a124`. The final Release binaries and hashes are in
`cap/`. Use the Phase 2 inputs and seed 20261221, a fresh project copy per run,
warm local storage and default CPU delivery. Run each size with this command,
changing only `mlx` between timing arms.

```sh
simple_exec prg=flex_pca mode=single projfile=vcrnapol.simple vol1=truth_mean.mrc   pgrp=c1 mskdiam=280 neigs=10 n_probe_iters=4 mkdir=yes nparts=0 ncpus=24   nthr=6 memreport=yes mlx=auto
```

The development identity runs used the one-thread commands above. Shared,
two and four parts each repeated all 38 corrected products twice (228 checks).
Four parts on two concurrent lanes matched those 38 as well. All assigned 8,718
of 10,000, ARI 0.6734915791, separation 1. The GPU worker code was inactive.

For the cropped cache check use `top=400 neigs=3 nparts=4 ncunits=2 nthr=0
ncpus=6 cache_dir=<local scratch>`. Two PIDs wrote 20 part files under the
separate scratch directory. All 20 worker fit records report cached planes.
The master removed both the part files and the plane cache. With the key absent,
parts went in the run directory and every worker reported uncached planes.
Explicit zero with four cores admitted one GPU worker for five real jobs.
With `ngpus=0` or a build without MLX, `auto` ran CPU jobs.

**100k scientific gate.** All 100,000 rows assigned, four states, separation
and coverage 1, ARI 0.5386837375. Each comparison below passes the frozen
bounds. No unmatched states. No matched full-map FSC fell below 0.143 through
Nyquist (4.11 Å). The last column is the smallest FSC over all four pairs and
shells. Full overlap matrices, all singular values and FSC curves are in
`largecap/science.json` and `largecap/*-state_fsc.tsv`.

| CPU reference | Matched labels | Minimum cosine | Minimum FSC |
| --- | ---: | ---: | ---: |
| Corrected shared | 99,938 | 0.99999998324 | 0.99998273 |
| Corrected four parts | 99,955 | 0.99999996058 | 0.99999145 |
| Phase 2 planned four parts | 99,955 | 0.99999996061 | 0.99999145 |

The 20 jobs matched every allocation field and covered every selected row in
order. All four lanes kept the residuals on the GPU, transferred exactly one
packed result per fit, and fetched zero banks, residuals or solve line sums.
The insertion observation upload was zero. List and pose traffic was 92.83 GB,
and fit parts totalled 6,375,857,712 bytes. Over 85 records, the maximum ratios
of measured to estimated footprint were 1.0000 master and 0.9985 worker. Process
peaks were 2.598 and 2.633 GB, respectively. The allocator peak reached
858,012,800 bytes, at most 63.6% of the corresponding live bound. The largest
sampled cache held 1,296,879,388 bytes. Cleanup records show zero cached bytes.
The idle pool reached 5.087 GB. The largest simultaneous interval charge was
19.13 GB, within the 26.6 GB plan against 97.2 GB available. Node usage peaked
at 88.49 GB at sampled boundaries. The plan charged 11.3 GB against a 173.2 GB
device allowance. Device charges are already included on this unified machine.

The large worker rounds including ordered fold took 52.72 s versus 256.41 s
in the earlier Phase 2 CPU control. The GPU-worker process took 233.41 s.
These are diagnostic single runs. The science run overlapped other checks.
Reserve scaling, isolated whole-process comparisons and any recommendation
about the number of lanes for Phase 4.

### Phase 3 worker timing gate

The original six pairs did not check idle time. The first CPU launch overlapped
map comparison. They are superseded by six 10k blocks on the same Phase 3
Release executables, before the scheduler review and common cache change.
Each block ran distributed CPU, distributed Metal and shared Metal, reversing
order on alternate blocks. `top -l 2 -s 3 -n 0 -stats pid,cpu` measured at least
90% idle before every launch (observed 91.85–94.90%). One-minute load averages
ranged from 3.53 to 15.04. Builds and scientific comparisons stayed outside
the timing block. Fixture and executable hashes matched before and after.

Use the 100k command above with the 10k project. The distributed arms used
`nparts=0 ncpus=24 nthr=6` with `mlx=no` or `mlx=auto`, four resident workers
and a 24-thread CPU master. Shared used `ncpus=24 nthr=24 mlx=yes` without
`nparts`. CPU delivery, no plane cache and `memreport=yes` throughout.
Medians and ranges in seconds except where marked. Fit spans paired setup
through embedding. Rounds sum dispatch through ordered fold, five per fit.

| Scope | CPU workers | GPU workers | Shared Metal |
| --- | ---: | ---: | ---: |
| Rounds including fold | 31.293 (31.066–31.569) | 10.194 (10.140–10.314) | — |
| Fit | 47.004 (46.795–47.455) | 25.924 (25.865–26.098) | 20.759 (20.624–20.881) |
| CPU delivery | 9.605 (9.590–9.658) | 9.638 (9.556–9.754) | 10.453 (10.253–10.767) |
| Process | 68.781 (68.543–69.285) | 47.882 (47.624–47.991) | 43.361 (43.042–43.714) |
| Worker thread-seconds | 673.86 (668.52–680.30) | 157.98 (156.24–158.89) | — |
| Slowest worker fit | 5.794 (5.735–5.918) | 1.391 (1.380–1.417) | — |

Worker rounds improved **67.42%**, above the 30% threshold (CPU range/median
1.61%). Process time fell 30.38% against CPU workers (noise 1.08%), but was
10.43% slower than shared Metal (noise 1.55%). Use shared Metal at 10k.
Keep the 100k scaling decision for Phase 4, including a fresh shared control.

All 240 JOB echoes matched. The GPU workers used both required stages, no
worker solve and no redundant observation uploads. All 1,020 distributed
records fit their charges. Worst worker ratios were 1.0353 CPU and 0.9277 GPU.
All shared fit records reported three GPU stages. All 18 truth scores matched
(8,718 assignments, 1,282 unassigned, three states, separation 1 and assigned
ARI 0.6734915791). These repeats measure timing only.

**Before the scheduler and cache review.** Metal Release passed the 15 fast tests, resource plan
(505 assertions), qsys environment and GPU traffic (74 each), unit and library
heterogeneity (323 and 73) and `test=gpu_route mlx=yes` (2,632). The insertion
checks exercise a strict worker pass, including two separate contributions
against the double scatter at boxes 32 and 64 with C1 and D2. The E-step
fixture's worst errors were 7.09e-6 posterior standard deviations and 2.69e-7
relative contrast or less. Debug with MLX and CPU-only Release passed the
resource plan and `flex_devices` (32 assertions). The ten negative layout
commands stopped before dispatch. The planted round failures used the initial
worker implementation. The cache-only adjustment was tested on the final
cropped and 100k runs. Both final `test=flex_pca_blobs nthr=4` runs passed.
The `mlx=yes` test requires six strict worker records under a parent `auto`
and compares against shared CPU. Truth-label agreement, latent correlation
and both state map correlations were 1.000000 at reporting precision. The
default CPU workflow passed separately. The static checks, docs checker,
strict site build, all 18 fixture checksums and executable hashes passed.

### Scheduler and cache review

The CPU changes and [scheduler checks](#phase-2-on-m2-ultra) are in `844b23304`.
The shared session now sets the allocator threshold for FLEX, the matcher,
view refinement and reconstruction. It keeps the largest buffer margin
until close, even when overlapping devices release their reservations in
a different order. A lower MLX limit does not evict existing blocks, so
clear a pool that already exceeds the new reservation. The plan and JOB
still carry the full cache reservation. See the [backend contract](../../policies/mlx_backend_policy.md).

The reviewed Metal Release passed all 15 fast tests, resource plan (505),
queue (74), GPU traffic (78), unit and library heterogeneity (323 and 73),
FLEX devices (32) and strict `gpu_route mlx=yes` (2,693 assertions).
`flex_pca_blobs nthr=4` passed on the CPU snapshot and with `mlx=yes` on
the working tree. The latter checked the GPU stages in every worker round.
Label agreement, latent correlation and both map correlations were 1.00000
at reporting precision. Both trees passed the static checks, documentation
checker and strict site builds.

The 100k command above ran alongside tests, so exclude its time. All 20
worker JOBs matched, including the same allocator thresholds as before the
review. The largest sampled cache was 1,297,059,612 of 1,350,816,768 bytes.
The highest device peak was 858,012,800 bytes. The highest worker host
ratio was 1.0026 against the 1.10 charge. GPU workers kept residuals on
device, fetched packed results once and left the solve on the CPU.

All 100,000 particles were assigned, with four states, separation 1 and ARI
0.5386761145. Three labels changed between states 1 and 4 from the earlier
Metal run. All frozen bounds passed. Matched labels numbered 99,939 against
shared CPU and 99,956 against each distributed CPU reference. No state
was unmatched. Minimum principal cosine was 0.9999999606 and minimum
matched shell FSC was 0.99998271 across all three comparisons. Local
evidence is in `build/flex_review3/largeReview`.

No Linux or NVIDIA result is claimed.

**Review-before-push:** The maintainer approved a separate Phase 3 checkpoint
before the library refactoring. Phase 4 still owns the master GPU solve.
A fresh local distributed `mlx=auto` can now change results through float32
worker reductions. A selected GPU job fails closed. The master still requires
CPU PCG, so distributed `mlx=yes` stops. Check the cache margin across GPU clients
and the first setup footprint accounting. Retain the shared recommendation
pending the larger scaling comparison and the NVIDIA hardware check.

## Phase 4 on M2 Ultra

### Master solve and admission

The distributed master opens a solver-only pass. The paired halves, merge and
joint fit borrow that solver in turn. Check the lattice before dispatch, load
the actual system after the ordered fold, and return its workspace on finish.
At the end of each round and the merge, release the cache and log the cumulative
allocator peak, live bound, largest sampled cache and remaining active and
cached bytes. The pass ends before embedding. State delivery stays on CPU.

On an explicitly planned node, keep the host PCG allowance for fallback. Check
the master against the single-buffer limit and the full device share after
the runtime reserve. Its live storage and cache are successive with the
workers' GPU allocations. On unified memory, charge the greater of those
device peaks alongside the host allocations. Recompute the excess when a
wave shrinks. The original worker share still applies to every JOB.
With `mlx=auto`, try the same worker layout with host PCG before reducing
concurrency. Strict `mlx=yes` requires both roles on the GPU. On an explicit
positive partition, the user's layout remains fixed.

### Initial reservation correction

Keep the failed cached run as a control. At rank three, crop 64 and 294,320
slots, the master reached 731,710,080 live bytes on the second round under
load, above the old 730,945,920-byte estimate. The first round used 471,335,520
bytes. All six releases returned zero live and cached bytes. This was a
transient peak. Process counters alone cannot identify the overlapping buffers.

The old count allowed one padded forward/inverse transform batch. In
`advance`, residual replacement and the preconditioner can construct two
such batches before one line reduction. Also, an evaluated batch can still
be retiring as another starts. The first correction charged a second batch,
including stride copies and complex casts. That raised the rank-three bound to
1,334,925,696 bytes and rank ten to 4,790,898,048 at the same lattice.
That conservative reservation also affected shared solves. The
[Phase 4 review](#phase-4-review) replaces it. All timing and capacity
numbers through the timing verdict describe the earlier build.

### Reproduction

The working tree is based on `81f73b9bc`. Local records are under
`build/flex_dist4_81f73b9bc/`. Use the corrected VCRNAPOL projects, seed
20261221, the original mean, four paired iterations and default CPU delivery.
Each run has a fresh project copy, the exact command, process log, elapsed
time and product hashes. The master and workers use the same installation.
Use `gate/Release` for the revised estimate, `lazy-build/Release` with
`L_BENCH_GLOB` false in an isolated source copy, and `base` for the
pre-change worker-only GPU control.

```sh
SIMPLE_QSYS=local SIMPLE_SEED=20261221 simple_exec prg=flex_pca mode=single \
    projfile=vcrnapol.simple vol1=truth_mean.mrc pgrp=c1 mskdiam=280 \
    neigs=10 n_probe_iters=4 mkdir=yes ncpus=24 nthr=6 nparts=0 mlx=yes memreport=yes
```

The M2 Ultra has 16 performance and eight efficiency cores, 192 GiB unified
memory and one Metal device. These are isolated Release builds with tests,
GNU 15.3.0, FFTW 3.3.11 without fast math, MLX 0.32.5 and mlx-fortran
`bb8a7ce74780`. The local `Release.sha256` manifests identify every
executable. The `simple_exec` hash prefixes are `ef4f522f5425` for the revised
build, `40c9dd145afe` for the lazy build and `4b13605af255` for the control.

### Functional checks and measurements outside the timing block

The first implementation build preserved every one of 38 products in each
of two shared, two two-part and two four-part CPU runs against the corrected
10k reference. One thread per team, 8,718 assigned, 1,282 unassigned,
three states, separation 1 and ARI 0.6734915791. Four parts on two lanes
also matched all 38 products. The scratch monitor initially copied the
particle lists before the last one appeared. Waiting for the partition
announcement before listing files captured all four lists on repetition
(`waves4`). Completion order varied. Fold order and coverage held.

On 400-row copies under `auto`, withholding half a shard stopped the worker,
duplicating a list stopped the ordered reader, and a wrong prior iteration
stopped the second round. No failed run published coordinates. An explicit
`ngpus=0` selected CPU jobs. The ten negative layout checks and ten queue
and saved-input checks passed. The latter exercise preflight without a
scheduler submission.

The revised Metal build passed all 15 fast tests, resource planning (535
assertions), GPU traffic (78), queue environment (74), FLEX devices (32),
unit and library heterogeneity (323 and 73), strict GPU route (2,714)
and `flex_pca_blobs nthr=4 mlx=yes`. The blob test requires a GPU solve
on the master and GPU E-step and insertion on workers in every fit round.
The synthetic nodes include a refused master with a viable GPU worker,
strict refusal at the same memory, discrete memory and one byte below the
two-lane unified limit. Those checks do not qualify CUDA hardware.

The two-batch estimate passed the following separate capacity runs. The cache
column is the largest sampled cache, separate from live bytes. Each master
sample after release showed zero active and cached bytes. Each row covered
20 jobs over five dispatches and six master release points including merge.

| VCRNAPOL case | Lanes | Master live bytes | Master bound | Master cache bytes | Worker live bytes | Worker bound |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 400 cached, rank 3, crop 64 | 2 | 471,335,520 | 1,334,925,696 | 645,727,252 | 127,352,036 | 508,455,984 |
| 10k, rank 20, crop 64 | 4 | 4,206,758,012 | 10,652,311,808 | 7,823,283,068 | 2,314,648,704 | 3,324,977,488 |
| 10k, rank 10, crop 96 | 4 | 5,698,225,356 | 16,289,601,696 | 10,246,294,740 | 3,161,892,160 | 4,459,693,168 |

On the earlier estimate the 10k rank-20 run admitted two lanes under load.
The monitor initially expected four. Checking the actual admission verified
ten jobs, matching allocations and full coverage. The first strict 100k
run (`science100`) overlapped other work. Exclude it from the speed block.
It assigned 100,000 particles to four states with separation 1 and ARI
0.5386761145. The matched labels numbered 99,939 against frozen shared CPU
and 99,956 against both frozen four-part and Phase 2 planned CPU. No unmatched
states. The least principal cosine was 0.9999999606. The minimum full-map
shell FSC across the twelve comparisons was 0.99998272, with no crossing
of 0.143 through Nyquist. See `science100/science.json` and
`science100/*-state_fsc.tsv`.

The separate CPU-only Release passed the 535 planner checks, 32 FLEX device
checks and `flex_pca_blobs nthr=4`. With no MLX, `yes` failed before dispatch
and `auto` completed ten CPU jobs. Both Release configurations used isolated
build trees to preserve the installed development build. The static gate,
documentation checker and strict MkDocs build passed.

### Benchmark-off master

In the isolated build the compile-time benchmark switch was false. The run
created no BENCH directory. At 97.17% idle at launch, the 100k process took
215.01 s with four planned six-thread workers and a 24-thread master. The six
release records found no retained active or cached storage. Master peak was
2,432,616,252 bytes with a 3,157,723,476-byte sampled cache. The live peak
was 45% above the timed 1,676,149,708 bytes and inside the 4,790,898,048-byte
bound. No intermediate evaluations were added to obtain these samples. Both
schedules retained all 100,000 assignments, four states, separation 1 and ARI
0.5386761145 on their first runs. The one uninstrumented run checks memory
and execution. The interleaved block below supplies the speed comparison.

### Timing protocol

Use 24 cores on the same M2 Ultra, warm local storage and no plane cache.
The scratch runner `block4.py` alternates forward and reverse order across
six repetitions. It checks the most recent three-second CPU sample before
every launch and waits for 90% idle. See `block4.log` for waits, launches,
load and completion times. Each layout's first trial supplies a scientific
comparison. Every repeat checks row coverage, truth thresholds at 100k,
process exit, route and resource records. Distributed trials also check the
part headers, ordered lists, worker identities and completion, cleanup and,
where planned, JOB contents. Timings exclude the earlier concurrent checks.

Use the command above for the planned arm. For fixed controls replace
`nparts=0` with `nparts=4 ncunits=L` at the indicated team. The only
worker-only GPU arm uses the base executable and `mlx=auto`. The CPU
controls use `mlx=no`. For shared trials omit both part and lane keys and
use `nthr=24`. Compare one through four lanes at six threads each and again
with 24 threads divided equally. Three lanes take a second wave for the
fourth list. CPU delivery uses the actual child layout on every arm.

All times are seconds. Brackets give the full range around each median.
Fit includes setup through contrast embedding. Rounds sum the nonoverlapping
barriers and ordered folds. Solve includes merge. Neither is added again to
fit. Delivery is the reconstruction child. Worker thread-seconds sum job wall
times times actual team sizes. Slowest is the median of each run's longest
worker job.

### Phase 4 timing verdict

**On this M2 Ultra use the planned four lanes for the 100k fixture. Keep
shared Metal for 10k.** The plan chose the same four six-thread workers as
the fastest explicit layout. Its process median was 1.64% higher, within
the explicit layout's 2.29% spread. At 100k the planned fit beat shared
Metal by 26.44% and the process by 15.70%, beyond the shared spreads of
1.71% and 4.04%. The process comparison includes a different CPU delivery layout.
Distributed CPU reconstruction took 37.05 s versus 51.03 s on the shared
route. That 13.98 s difference accounts for roughly a third of the 40.51 s
process difference. The medians are measured independently. The gain before
delivery was 28.14 s in fit time. No matched-delivery comparison was run.
The fit beat a single 24-thread worker by 35.58% and a
single six-thread worker by 54.08%. With four parts, three lanes have to
run a second wave for the fourth part.

GPU workers with host PCG cut round wall by **80.73%** against distributed
CPU, exceeding the 30% rule. Comparing the two fixed four-lane GPU arms
isolates the master. GPU PCG cut solve and merge time by **32.15%** and
fit time by 4.81%, above the respective 3.41% and 3.11% control spreads.
The 3.02% process difference is inside the 3.90% control spread. Claim no
separate whole-process gain for the master. At 10k the planned fit took
6.18% longer than shared, above the 3.42% shared fit spread. The process
difference of 2.57% was inside the 2.98% shared spread.

Each row has six runs. Except for the last two rows the input is 100k.
Worker counts refer to concurrent processes, all distributed arms have four
parts. The rows with only lane and thread counts use GPU workers and GPU PCG.

| Lanes × threads | Process | Fit | Rounds | Solve | Delivery | Worker thread-s | Slowest job |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Shared CPU | 1014.63 [1007.61–1047.49] | 868.46 [862.19–901.79] | — | — | 48.13 | — | — |
| 4 × 6 CPU | 427.51 [426.09–435.96] | 290.63 [289.47–296.14] | 258.98 [258.07–264.08] | 11.07 [10.97–11.15] | 36.62 | 6008.97 | 52.14 |
| 4 × 6 GPU workers, host PCG | 220.65 [217.22–225.82] | 81.53 [80.63–83.17] | 49.91 [49.37–50.84] | 11.17 [10.92–11.30] | 36.76 | 1077.60 | 9.15 |
| Shared Metal | 257.99 [253.52–263.94] | 106.40 [105.67–107.49] | — | — | 51.03 | — | — |
| 1 × 6 | 359.13 [353.25–365.65] | 170.43 [169.51–170.65] | 142.25 [141.50–142.78] | 7.49 [7.34–7.66] | 89.56 | 791.54 | 6.73 |
| 1 × 24 | 273.68 [272.98–283.42] | 121.49 [120.38–121.91] | 93.46 [92.64–93.60] | 7.54 [7.37–7.63] | 53.60 | 2012.71 | 4.33 |
| 2 × 6 | 260.49 [257.61–264.80] | 107.27 [106.21–108.86] | 79.17 [77.67–79.37] | 7.63 [7.50–7.90] | 52.52 | 869.07 | 7.39 |
| 2 × 12 | 230.27 [227.39–233.85] | 88.37 [87.77–89.82] | 60.20 [59.78–61.03] | 7.62 [7.48–8.00] | 40.71 | 1296.48 | 5.52 |
| 3 × 6 | 259.41 [257.91–263.21] | 106.88 [106.65–107.21] | 78.80 [78.61–79.06] | 7.54 [7.44–7.59] | 52.12 | 908.01 | 8.01 |
| 3 × 8 | 242.46 [241.38–248.26] | 97.17 [96.92–97.79] | 69.18 [68.95–69.52] | 7.52 [7.46–7.79] | 45.44 | 1079.04 | 7.33 |
| 4 × 6 explicit | 213.98 [212.29–217.19] | 77.61 [76.79–78.40] | 49.51 [49.05–49.90] | 7.58 [7.48–7.70] | 36.42 | 1070.04 | 9.07 |
| 4 × 6 planned | 217.48 [213.41–220.73] | 78.26 [77.07–79.44] | 49.86 [49.39–50.61] | 7.75 [7.51–8.00] | 37.05 | 1075.98 | 9.16 |
| Shared Metal, 10k | 41.08 [40.85–42.08] | 20.21 [20.05–20.74] | — | — | 9.10 | — | — |
| 4 × 6 planned, 10k | 42.14 [41.74–42.36] | 21.46 [21.21–21.80] | 9.88 [9.76–10.26] | 7.01 [6.94–7.13] | 8.51 | 155.79 | 1.37 |

### Final capacity and science

All 84 timed runs and the benchmark-off run completed. Across 54 timed
full distributed GPU runs, 1,080 worker jobs and 324 master releases passed
the route and cleanup checks. All 18 input hashes and 28 installed executable
hashes verified again. The frozen control file was unchanged.

The 84 timed runs started at 90.49–98.71% CPU idle, one-minute load
4.44–16.57. Across the distributed timings the largest measured/estimated
host ratios were 1.0000 master and 1.0384 worker. The separate cached
400-row validation reached 1.1447 at first master setup. These held-out
measurements fit the frozen 1.17 and 1.10 charges. The worker allocator
peaked at 858,012,800 live bytes, at most 63.6% of the live estimate. Its
largest sampled cache was 1,298,173,724 bytes.

In the six planned 100k runs the combined interval charge reached 21.56 GB
against a 26.6 GB plan. Summing the maximum worker live and sampled cache
across four lanes gives 8.62 GB against 11.3 GB charged on device. Both the
master and worker estimates include their cache at admission. Device memory
is already in the unified charge. The sampled idle pool reached 5.42 GB,
node usage 81.14 GB, and available headroom was at least 125.02 GB. The
master fetched 199,229,440 solution bytes and 34,242,560 line-sum bytes in
`plan1`. Workers kept residuals on device and wrote 6,375,857,712 bytes
of parts. See `capacity4.log`, `timings4.json` and each run's `checks.json`.

Every 100k timing recovered four states, with separation and coverage 1.
Planned ARI was 0.5386761145–0.5386837375. Both 10k arms assigned 8,718
particles to three states with 1,282 unassigned and ARI 0.6734915791.
The following comparisons use the first planned run with each schedule.
All four states matched. No shell fell below FSC 0.143 through 4.11 Å.
All ten principal cosines, label overlap matrices and the 90 FSC shells
for each state are in `plan1/` and `lazy100/` under `science.json` and
`*-state_fsc.tsv`. The current four-part control is `cpu1`.

| Reference | Matched labels, both | Minimum cosine timed | Minimum cosine lazy | Minimum shell FSC, both |
| --- | ---: | ---: | ---: | ---: |
| Corrected shared CPU | 99,939 | 0.99999998327 | 0.99999998324 | 0.99998272 |
| Corrected four-part CPU | 99,956 | 0.99999996061 | 0.99999996053 | 0.99998988 |
| Current four-part CPU | 99,956 | 0.99999996067 | 0.99999996060 | 0.99998988 |

### Phase 4 review

**Solve memory.** The two-batch bound charged shared and distributed fits for
scratch that was largely unused. The table compares the original measurements
above to both reservations. GB is decimal. Cache is charged separately.

| Rank, crop | Schedule | Live GB | Two batches GB | Used | Revised GB |
| --- | --- | ---: | ---: | ---: | ---: |
| 10, 64 | Benchmark off | 2.43 | 4.79 | 51% | 3.58 |
| 20, 64 | Timed | 4.21 | 10.65 | 40% | 8.55 |
| 10, 96 | Timed | 5.70 | 16.29 | 35% | 12.25 |

Keep one transform batch. When replacement and preconditioning coincide,
evaluate the new residual first. The default period is 25 steps. The other
steps keep their existing evaluation schedule. The 26-step check reached
replacement on CPU and Metal. The relative solution error was below 1e-5.

Calibrate on 400-row VCRNAPOL copies at crop 64 under concurrent load.
With timing off, the cached rank-three solve reached 897,090,052 bytes
against 730,945,920 for a single batch. A 6% allowance failed. Multiplying that ratio
by 1.05 and rounding up to a whole percentage gives a 29% margin. That alone
failed at ranks two (732,430,428 bytes) and four (1,557,725,336). Allowing
two extra components still missed a rank-three repeat (1,162,707,064).
These two-step solves never replace the residual. The counters do not identify the transient buffers.

Use the larger of the 29% margin and a scratch allowance for up to four
components. Rank four required the most extra storage per component. Subtract
the base of 990,706,944 bytes from 105% of its peak and divide by four
components, 128³ padded voxels and four bytes per float. That gives 19.22
extra floats per component per voxel, rounded up to 20. Only the percentage
continues to grow beyond rank four. Keep individual buffer limits
unchanged. These empirical allowances guide admission. The simulated
discrete 24 GB card admits rank twenty with both roles. Its solve alone fits in 8 GiB.

For the 400-row checks at ranks ten and twenty, the 29% term already
dominates. The scratch floor introduced later leaves these charges unchanged.
In table order, concurrent timed repeats reached 2.88, 5.75 and 6.20 GB.
With timing off they reached 3.21, 5.83 and 7.43 GB. See the `checked-*`
logs in the Phase 4 scratch directory. Each trial had six releases with
zero active and cached bytes. These checks measure capacity under load.
The idle timing block above remains the performance evidence.

On the final allowance the cached benchmark-off repeats at ranks
1, 2, 3, 4, 5, 6 and 8 reached 298, 594, 634, 1,327, 1,099, 2,051 and
2,527 MB respectively. All 42 live and cache checks passed, with zero
retained after release. Ranks two and four also passed with timing on.
Use the recorded `bounded-rank*/command` and `timed-rank*/command` files
for replay. Each selects 400 rows, four parts and two resident lanes.

**Queue.** Capture the worker team before defaults and resolve the backend
once the master loads the project. FLEX uses `project_queue` from
`simple_qsys_env`. A nonempty saved queue wins over the parameter, which
defaults to local. Only an empty parameter falls through to `SIMPLE_QSYS`.
This matches dispatch and leaves the launcher's explicit override intact.
Require a positive team for a cluster before queue construction. An ambient
Slurm setting alone cannot veto local planning. Four preflight checks failed
before this fix. All eleven passed on CPU and Metal builds, without submitting
jobs. The two conflicting project and shell cases also run in the blob test.

**Verification.** The review builds passed the 15 fast tests, unit and
library heterogeneity, full strict Metal route (2,718 assertions) and
`flex_pca_blobs nthr=4` on CPU and with `mlx=yes`. After the final small-rank
change, reran the planner (536), queue (76) and solve tests (13 CPU, 26
Metal), and the cached cases above. See `review/` for the build and gate
logs. No CUDA hardware was exercised.

The concurrent strict 100k checks (`review-metal-big`, `proof-metal-big`)
used the initial 6% and revised 29% margins. At rank ten the final scratch
floor leaves the latter charge unchanged. Both ran 20 jobs on four lanes
and returned all six master allocations to zero. The second master reached
2.19 GB live with a 3.39 GB sampled cache, each within 3.58 GB. Both passed
the frozen science gates with 100% coverage, four states, separation 1 and
ARI 0.5386761145 and 0.5386837375. Three labels differed between runs.
Against the three CPU references, at least 99,938 labels matched, the
least principal cosine exceeded 0.99999996 and every full-map shell FSC
exceeded 0.9999827. See `science.json` and `*-state_fsc.tsv` in each run.

**Review-before-push:** Distributed local `auto` can use float32 master PCG.
Decision 3 is approved. A failed GPU job stops the round under `auto`.
Strict `yes` requires both roles. Review queue precedence, successive device
charges on readmission, the revised shared and distributed solve allowance
and the wait on replacement steps that also precondition. The 100k process
gain includes 13.98 s from the CPU delivery layout. The recommendation is
specific to the measured Mac and inputs. See Phase 5 for the delivery trial
and the remaining hardware gate.

## Phase 5 qualification

**Scope.** Release at `81f73b9bc` plus the local FLEX changes, M2 Ultra,
24 cores, 192 GiB unified, 161.3 GiB available to MLX. GNU Fortran 15.3,
mlx-fortran `bb8a7ce74780`, MLX-C 0.8.0 and MLX 0.32.5. Logs, input and
binary hashes, source snapshots, commands and results are under
`build/flex_dist5_81f73b9bc/`. The original Phase 4 review executables
supply the matched reconstruction pair. The only subsequent Fortran change
is the help text for three FLEX keys.

The four shared planner regressions ran against both complete installations
with `nthr=4`. `unit_parallel` passed 1,260 assertions including refine3D
and solve3D sizing, `unit_reconstruction` 3,079, `forked_process` 332 and
`unit_pftc_align2D3D` 9,753 without MLX and 10,107 with Metal.

### CPU

**Keep CPU as the default and the distributed reference.** The MLX-off
Release passed `run_mlx_qualification.sh cpu` including the fast gate
(15/15), reconstruction (3/3, including 6,167 library assertions) and
automatic PCG on CPU (25). The first run lacked Ghostscript on PATH.
Nine fraction dose export and three dose filter plot checks failed.
Kept that report (`simple-mlx-cpu.R220q9`). With Ghostscript 10.04.0
on PATH, the full rerun passed (`simple-mlx-cpu.q32tyP`). No test or
tolerance changed.

### Apple silicon

**Keep Metal for local fits with the Phase 4 crossover guidance.** The
Metal qualification on the review build passed the required GPU route
(2,720 assertions), automatic reconstruction PCG on GPU (93) and polar
matching (1,800). The Release rebuild with the revised help passed the
static and fast gates (15/15), UI (1,058), resource plan (536), GPU
traffic (78) and queue environment (76). The CPU and Metal UI registries
agreed. Regenerated the command reference and checked the strict docs build.

On that rebuild, used the section 8 command with seed 20261221, rank 10,
working box 64, `nparts=0 ncpus=24 nthr=6 memreport=yes` and local
storage. These were correctness runs under load. Use the interleaved
[Phase 4 block](#phase-4-timing-verdict) for fit and process timings.
Both plans ran four resident lanes of six threads. All 20 jobs per input
covered their exact slices, ran E-step and insertion on GPU, and returned
zero active and cached bytes. The five master rounds and merge used GPU
PCG. Each released all active and cached memory. Delivery remained on CPU.

- `auto10` (`mlx=auto`) assigned 8,718 of 10,000 particles to three
  states, leaving 1,282 unassigned. Separation was 1 and ARI 0.673492.
- `strict100` (`mlx=yes`) passed the scientific gate. All 100,000
  particles were assigned to four states with separation 1 and ARI
  0.538684. All four states matched each reference. The table gives
  the lowest of ten principal cosines and 360 unmasked shell FSCs per
  reference. No shell crossed 0.143. See `strict100/science.json` for
  all cosines and overlaps and `*-state_fsc.tsv` for the profiles.

| CPU reference | Matching labels | Minimum cosine | Minimum map FSC |
| --- | ---: | ---: | ---: |
| Corrected shared | 99,938 | 0.9999999833 | 0.99998274 |
| Corrected four parts | 99,955 | 0.9999999606 | 0.99999145 |
| Phase 4 four parts | 99,955 | 0.9999999607 | 0.99999145 |

All 85 resource records per input were within their charged estimates.
The worst 100k worker write reached 1.0005 of its raw estimate before
the 1.10 allowance. In decimal GB, the master live peak was 1.676
against 3.583 allowed on both inputs. Maximum cache samples were 3.102
and 3.017 respectively. Per-worker live peaks were 0.841/1.332 and
0.858/1.351 with separate cache samples of 1.137 and 1.297. Four times
the largest worker live plus cache maxima bounded concurrent device
use at 7.91 and 8.62 GB against plans of 11.2 and 11.3 GB. For host
memory, combining the master with the busiest lane times four at the
barrier or the idle pool elsewhere gave 11.83 and 13.11 GB against
19.68 and 21.53 GB charged over those intervals. These are conservative
combinations of interval readings. Unified memory is counted once.

### Fixed-weight state delivery at native box 180

Used the Phase 4 distributed `short1` and `proof-metal-big` publications
after verifying the fit's six master releases. For each replay, copied the
project, `sigma2_state.bin`, weight manifest and generation 1 weights into
a fresh directory. Checked hashes of these inputs, source maps, FSCs and
stacks, and verified applied mass and hard population per state. For each
size the only requested compute change was `mlx=no` versus `yes`.
Use three states for 10k and four for 100k.

```bash
simple_exec prg=reconstruct3D projfile="$PWD/vcrnapol.simple" mkdir=no oritype=ptcl3D \
  nstates="$states" m_estimator=flex mskdiam=280 pgrp=c1 objfun=euclid \
  nparts=4 ncpus=24 nthr=6 qsys_name=local maxits_rec=2 rtol=0 memreport=yes mlx="$key"
```

This invokes the gateway's `run_rec3D` through the standalone command.
Each arm starts a new process, including launch and shutdown in process
wall. Four resident workers run one part each and the master assembles
with 24 threads. Check each part's insertion route and both halves of
each state's base and ML solve. Each replay directory holds the command and BENCH records.
Exclude the initial smoke test.

**Map and capacity check.** One separate pair per size under load
(`loaded/`, `measure-loaded.log`) verified the recorded routes and
identical inputs. Both 10k arms reconstructed 8,718 assigned rows
(8,935 weighted insertions), both 100k arms 100,000 (107,933 insertions).
CPU reproduced every published voxel. The following comparisons use
the CPU replay as reference and all 90 shells through Nyquist.

| Size | Relative map L2 by state | Minimum unmasked FSC | Max absolute half-FSC change | Resolution at 0.143, both arms (Å) |
| --- | --- | ---: | ---: | --- |
| 10k | 1.36e-5, 1.66e-5, 5.27e-6 | 0.999999955 | 6.91e-6 | 4.16, 4.16, 4.11 |
| 100k | 3.75e-6, 1.13e-5, 3.73e-6, 3.52e-6 | 0.999999992 | 3.46e-6 | 4.11 for all four |

The [earlier shared comparison](flex_fit_gpu_report.md#vcrnapol-and-state-delivery)
used four states at 10k. Its largest fixed-weight relative error was
1.60e-5 and minimum shell FSC 0.999999912. Some state differences here
also exceed the 6e-6 limit used for the separate reconstruction phantom.
That phantom passed. No VCRNAPOL acceptance threshold is inferred from
these observations.

Metal assembly reached 3.982 GB live on both sizes versus 3.514 GB in
the earlier trial, with 4.457 GB cache sampled separately. The largest
worker live/cache measurements were 1.269/1.869 and 1.641/2.082 GB.
Summing four worker readings gives 5.074/7.471 and 6.565/7.866 GB.
The maxima across processes may occur at different times.
Each GPU worker returned zero active and cached bytes before assembly.
The live assembly peak alone exceeds the instrumented fit master's
3.583 GB reservation. Delivery needs its own admission.

**Reproducibility under load.** Six more pairs per size alternated
CPU-first and GPU-first on warm local storage. All 24 processes passed
route, mass, particle count, resolution and peak checks. Per backend, all six
sets of map voxels and half-map FSC curves were byte-identical to the
first capacity pair. Stack, input and executable hashes held. Across
these repeats the largest worker cache sample at 10k rose to 1.993 GB.
The assembly live peak stayed at 3,982,427,576 bytes. Maximum sampled
node use including background work was 71.81 GB.

**These process times are diagnostic only.** The three-second pre-launch
samples were 57.87–89.48% idle, one-minute loads 28.88–40.79. The speed
gate requires at least 90% idle at every launch. Keep this series out
of the Phase 4 results. Times in seconds are medians [range]. Worker
thread-seconds sum job intervals times six. Slowest is the median longest
job. CPU process spreads were 1.93% and 4.05%. See `repeat-maps/`,
`repeats.log`, `repeats-results.log` and `uniqueness.log`.

| Input and route | Process | Assembly | Slowest job | Worker thread-s |
| --- | ---: | ---: | ---: | ---: |
| 10k CPU | 8.33 [8.29–8.45] | 5.25 [5.20–5.27] | 2.91 | 67.97 |
| 10k Metal | 5.92 [5.89–6.73] | 3.83 [3.81–3.86] | 1.87 | 44.03 |
| 100k CPU | 36.12 [35.74–37.20] | 7.34 [7.21–7.40] | 28.16 | 670.12 |
| 100k Metal | 13.77 [13.10–14.10] | 5.40 [5.34–5.57] | 7.67 | 178.69 |

**Open timing gate.** No run in this series qualified. The separate
idle check in `block.log` also stayed below 90%. To repeat the timing
block from this checkout with the saved binaries and publications,
run `bash build/flex_dist5_81f73b9bc/retry_delivery.sh`. It checks the
source patch, binary and fixture hashes, uses fresh directories, waits
for 90% idle before each process and collects the four sets of six
observations. The script passed shell syntax checking. The measured
numbers above come from the separate reproducibility runs.

**Keep CPU delivery in production.** The earlier single shared run
measured 13.490 versus 8.468 s in the child and 45.94 versus 41.38 s
in the entire FLEX process. The new standalone runs isolate reconstruction
at fixed layout. They cannot establish an end-to-end FLEX gain. Before
forwarding `mlx`, qualify the gateway's own memory and fallback behaviour
and numerical limits under the [reconstruction policy](../../policies/mlx_reconstruction_policy.md).

### NVIDIA replay

**Limit CUDA to evaluation pending hardware qualification.** No NVIDIA
device or allocated CUDA node was available. Clang accepted all 44 kernel
texts and the 67 host cases passed, including 11 cases for the eight FLEX
kernels with zero differences. The planted errors were detected. This
leaves NVRTC, hardware numerics, discrete memory, resident jobs and speed
open. Follow the [Blackwell build instructions](../../guides/blackwell_test_handoff.md)
on a single allocated node. Set `DATA` to an absolute path to the corrected
100k fixture with readable stack paths and a local queue. Use fresh copies.

```bash
set -e
ROOT=$PWD
export SIMPLE_PATH="$ROOT/build" SIMPLE_QSYS=local SIMPLE_SEED=20261221
export PATH="$SIMPLE_PATH/bin:$SIMPLE_PATH/scripts:$PATH"
unset MLX_ENABLE_TF32
nvidia-smi
python3 scripts/mlx_cuda_text.py check --plant --clang "$(command -v clang)"
python3 scripts/mlx_cuda_text.py run --plant --cxx "$(command -v clang++)"
bash scripts/run_mlx_qualification.sh cuda "$SIMPLE_PATH"
RUN=$(mktemp -d "$PWD/build/flex-cuda.XXXXXX")
(cd "$RUN" && simple_exec test=flex_pca_blobs nthr=4 mlx=yes)
for key in no yes auto; do
  mkdir "$RUN/$key"
  cp "$DATA/vcrnapol.simple" "$DATA/truth_mean.mrc" "$RUN/$key/"
  (cd "$RUN/$key"
   simple_exec prg=flex_pca mode=single projfile="$PWD/vcrnapol.simple" \
     vol1="$PWD/truth_mean.mrc" pgrp=c1 mskdiam=280 neigs=10 n_probe_iters=4 \
     nparts=0 ncpus=24 nthr=6 mlx="$key" memreport=yes mkdir=yes > run.log 2>&1
   python3 "$ROOT/scripts/tools/flex_truth_score.py" "$DATA/labels.txt" \
     1_flex_pca/flex_pca_coordinates.txt)
done
```

Use the 24-core settings on a node with that allocation. Record the plan
and repeat with the same fixed partitions for CPU and GPU if their plans
differ. Check worker `E-step backend` and `insertion backend` and master
`solve backend` in each `FLEX_FIT` record. Verify allocator and cache
against the job limits, including after release. Repeat with benchmarking
off, especially cached ranks two through four. Apply section 6 to timing,
truth, overlap-matched maps and subspace. A CPU choice under `auto` gives
no GPU evidence.

### Integration with `b410ae525`

Use the shared planner's `charge_master` for the initial layout and each
readmission. It already charges the master only for the excess over the
admitted lanes on unified memory. FLEX includes the solver cache in its
fixed demand. The saved serial peak is for reporting the larger device
peak, including when a wave shrinks. On discrete cards the planner uses
the device memory free at survey. The Phase 5 measurements above predate
these upstream changes. Current builds run tests via `simple_exec test=`.

**Review-before-push:** Read the Phase 4 review above for changes to
`auto`, strict `yes`, queue selection and solve admission. The new help
describes local planning and strict fit roles. Restrict the recommendation
to the measured Mac and fixture sizes. The 100k whole-process difference
includes CPU delivery layout. CUDA hardware and idle delivery timings
remain open. Keep GPU state reconstruction experimental.

### Split transform batches (2027-01-01)

`refine3D_states nstates=3 nparts=0 mlx=yes` on the ribosome (507,970 particles, box 336, 1.464 Å, working
box 150 at lp 10, rank 10) was refused on an RTX PRO 5000 with 47,627 MiB free. The solve's bound was 45.2 GB,
52.9 GB under its safety factor of 1.17, against 48.9 GB. One batch of all ten components was most of it.

`flex_solve_fit` now splits the components over the fewest batches that fit the room and returns the group.
The solver finishes each batch before the next and holds the spectra of all components on both sides of the
coupled product: 24 words a padded voxel for the group, as before, and 2 for every component. The kernel and the
recurrence are unchanged. The ribosome's solve takes five components at a time, bound 32.9 GB.

Measured on that card with a synthetic system (one process, second of two solves, three iterations, 24-word
batches, MLX's allocator peak; the cuFFT workspace is allocated through it):

| Box, rank | Slots | Components a batch | Bound (GB) | Peak (GB) | Solve (s) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 128, 10 | 1,425,944 | 10 | 28.0 | 18.3 | 1.15 |
| 128, 10 | 1,425,944 | 5 | 20.4 | 7.8 | 1.15 |
| 150, 10 | 2,493,594 | 5 | 32.9 | 12.6 | 1.84 |

The two solutions at box 128 agree bit for bit. The system was indefinite beyond three iterations, so it says
nothing of convergence; `FLEX solve device` compares both groups with the dense double reference over two and ten
iterations, and through a residual replacement. The bound was calibrated on Metal and is 1.5 to 2.6 times the
CUDA peak. It is left as it is.
