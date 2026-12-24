# Distributed FLEX PCA on resident GPU lanes

**Phase 3 worker gates passed on Metal.** See [GPU worker checks](#phase-3-on-m2-ultra).
Next is Phase 4, the master solve and full fit verdict.
The [corrected CPU scientific baseline](#cpu-correction-before-phase-1-on-m2-ultra)
supersedes the original distributed controls. The complete distributed route remains unqualified.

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
[baseline inputs](../completed/flex_pca_vcrnapol_cpu_baseline.md#command-and-inputs).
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
for resident sums. A negative limit means unknown. Never infer additional safe lanes from an unknown size.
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
`50000_each_snr0.1/` of the [original dataset](../completed/flex_pca_vcrnapol_cpu_baseline.md#command-and-inputs).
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
per-process share separately. Unknown limits cannot justify additional GPU lanes.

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

**Scheduler review.** A fixed distributed command needs a positive worker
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
