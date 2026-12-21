# FLEX PCA development baseline on VCRNAPOL

Use the [Release measurements](#release-performance-reference) for CPU performance and
the preserved Debug run for the numerical behaviour of `simple_exec prg=flex_pca mode=single`.
The [MLX backend policy](../../policies/mlx_backend_policy.md) defines the route semantics.
Keep the captured runs intact and record comparisons in the note for the change under test.

## Command and inputs

Run from the `simulated_vcrnapol/5000_each_snr0.1` dataset root. Set `SIMPLE_PATH` to the installed build.
Use the original one-population `vcrnapol.simple` with known poses, CTFs and alternating halves. The project
under `ground_truth/` has the answers and the one under `1_flex_pca/` has the inferred labels.

```bash
export PATH="$SIMPLE_PATH/bin:$SIMPLE_PATH/scripts:$PATH"
export SIMPLE_QSYS=local SIMPLE_SEED=20261221
set -C
/usr/bin/time -l simple_exec prg=flex_pca mode=single projfile=vcrnapol.simple \
  vol1=truth_mean.mrc pgrp=c1 mskdiam=280 nthr=8 mlx=no mkdir=yes > flex_pca_cpu.log 2>&1
```

The original log already exists. For a repeat use a new log name and keep `mkdir=yes` so SIMPLE creates a
new run directory. The timing wrapper is macOS-specific. On Linux use `/usr/bin/time -v` and convert the
reported peak RSS from KiB to bytes. The project records the stack's absolute path. If relocating it, verify
the stack checksum and [update the copy's path](../../../docs/guides/relocating_project_data.md).

The simulator made 5,000 particles each from EMD-51275 and EMD-51273, in that order of labels, shuffled
in `stack_0.1.mrcs`. The box is 180 at 2.055 Å/pixel, SNR 0.1. `truth_mean.mrc` is the voxelwise mean of
the two input volumes. `labels.txt` is for scoring only. The dataset README records the simulation.

## Build and evidence

The executable reported `cc8a4341` (commit `cc8a4341bdcbab8b40a89e1a01817c75ba06312f`).
Apple M2 Ultra, 24 CPU cores, 192 GiB, macOS 26.7.3 arm64, GNU Fortran 16.2.0, Debug
(`-O0 -g -fbacktrace -fcheck=bounds,do,mem`), OpenMP, `USE_MLX=ON` with `mlx=no`. The log confirms CPU
reconstruction. No `nparts` was supplied. Both reconstruction and FLEX ended normally.

In the dataset root, `cpu_baseline_cc8a4341/` holds the original command with local paths, a copy of
the installed executable, its build and linked library inventory, the log and the SHA-256 manifest.
The executable still depends on the local shared libraries. Verify the archive and original data in place
with `shasum -a 256 -c cpu_baseline_cc8a4341/SHA256SUMS`. All 154 entries passed at capture.

| Artifact | SHA-256 |
| --- | --- |
| `cpu_baseline_cc8a4341/SHA256SUMS` | `86bf2248584f6110f79ea65972e5c5ba26f0c466aba33543875bab09126281de` |
| `stack_0.1.mrcs` | `d5f1c1187a1306af610efb527b6f8a33114717c2a53d8fa67fe27ba8bb938978` |
| `vcrnapol.simple` | `76dfab6a07a2d67d1e8006e98c712fac69de4f8a94683ab92005279dae0d846e` |
| `truth_mean.mrc` | `861d2277ed387dedba8ad57fbcd9d2b6abb1a0a050433efc9b2f7c4a4a70ea09` |

## What to compare

Check `1_flex_pca/flex_pca_manifest.txt` against the candidate. The defaults gave 10 components, four
paired iterations followed by one joint iteration, a 64-pixel working box, 16 Å low-pass, whitening,
`state_axis=0`, a ceiling of four states and `min_neff=2000`. State reconstruction used soft weights at
the native box. A changed fit size, cache setting, number of maps or omitted reconstruction changes the work.

Wall time was **348.71 s**, maximum RSS **4,840,357,888 bytes**. The four paired iterations took
43.1, 43.5, 43.5 and 43.6 s and the joint iteration 36.0 s. The five E-step insertion times totalled
104.8 s (30.1% of wall). They are included in the iterations. See `1_flex_pca/CPU_baseline.md` for the
breakdown. For GPU comparisons also report transfers, waits and device memory separately from host RSS.

Match `flex_pca_coordinates.txt` by one-based particle index to `labels.txt`. Compare the embedding and
the delivered labels separately, allowing component sign and state permutation. Check the project's
`ptcl3D` labels, weights, registered maps and half-map FSCs. The first coordinate separated all 10,000
particles by sign. The delivered hard labels split one source and left part of the other unassigned.

| Truth | FLEX 1 | FLEX 2 | FLEX 3 | Unassigned |
| --- | ---: | ---: | ---: | ---: |
| EMD-51275 | 2,576 | 2,424 | 0 | 0 |
| EMD-51273 | 0 | 0 | 3,718 | 1,282 |

The fourth group fell below the effective population floor. Coverage was 87.18% and the adjusted Rand
index on assigned rows was 0.6735. State half-map FSC 0.143 reached 4.16, 4.16 and 4.11 Å. These are
observations of the CPU method, including its limitations. Set tolerances for the change under test
using the [precision policy](../../policies/precision_validation_policy.md).

## Release performance reference

Use paired builds on the same host for speedups. The Debug run above remains the numerical reference.
Both series use the same inputs, seed, mask diameter and M2 Ultra. The additional eight-thread arm adds only `rec_states=no`.
That arm still fits, embeds, deconvolves, assigns states and publishes the project. To compare fitting
alone, use the five `FLEX_FIT` wall totals.

### All available cores

The primary shared-memory reference uses all 24 logical CPUs on this M2 Ultra. Run the
same command with `nthr=24` and absolute paths to the fresh project and mean copies.
The three full runs took **157.34, 163.10 and 157.45 s**. Median process wall was **157.45 s**,
application wall 156.83 s and peak RSS 5.27 GiB. Each trial used seed 20261221.
The one-minute loads at launch were 10.33, 7.59 and 12.06. All exceed the proposed
qualification ceiling of 3. These measurements describe development runs under the recorded
conditions. Any formal speed comparison needs paired CPU and GPU runs under matched load.

The table compares median wall seconds from three complete runs per column. Indented
operations are portions of their parent. The solve includes the merge, which falls outside
the five iterations. State map delivery follows the fit.

| Scope | All cores | Eight threads |
| --- | ---: | ---: |
| Process | 157.45 | 116.89 |
| Fit from paired setup through contrast embedding | 135.65 | 84.90 |
| Five iteration walls | 129.03 | 75.09 |
| Insertion and local folds | **110.74** | **48.52** |
| ↳ Gram accumulation | 56.46 | 27.03 |
| ↳ Right-hand-side accumulation | 54.14 | 21.33 |
| Coupled solves including finalization and merge solve | 6.35 | 10.03 |
| ↳ Finalize Gram kernels | 2.30 | 3.48 |
| ↳ Floor and preconditioner setup | 0.43 | 0.65 |
| ↳ Apply preconditioner | 1.25 | 2.20 |
| ↳ Coupled multiply | 0.31 | 0.56 |
| Orientations, banks, projection and latent solve | 2.74 | 4.87 |
| Load and prepare planes | 4.68 | 7.76 |
| Contrast embedding | 1.65 | 3.02 |
| State map delivery | 10.11 | 16.30 |

Insertion and folds used 70.3% of command wall on all cores and 41.5% at eight threads.
Loading and preparing planes, solving and map delivery were faster on all cores. Both
accumulations took longer. The host loops synchronize per plane and colour and serialize
the wrapping rim. Test the cost of that synchronization before attributing the difference
to it. The thread settings were measured in separate blocks under different loads.

All three full projects preserved the Debug labels, sign separation, coverage, assigned
ARI and reported FSC values. All absolute soft-weight differences were below 0.000096.
The first merge principal cosine was 0.9982 in all three logs. One seed measures repeatability
at fixed input. It cannot estimate variation over seeds.

The all-core archive is `simulated_vcrnapol/gpu_port/cpu_release_3fbaad2c_all/`.
The final worker-label build, `run_all.sh`, commands, logs, input copies, results, score and
stage scripts, `trials.csv`, `stages.tsv` and plots are there. To repeat, put `run_all.sh`
and the candidate installation's `bin/simple_exec` in a new sibling directory, export
`SIMPLE_PATH` and run `bash run_all.sh` there. The script selects the logical CPU count
on macOS and checks the candidate executable. The recorded build used the same GNU
Fortran and MLX versions as the eight-thread controls, with the worker reporting fix.

| All-core evidence | SHA-256 |
| --- | --- |
| Executable | `2c53c3ad34da2c036bd45b750bd141beb44d2c04a65b23e1bb7cf483863bf470` |
| Manifest (480 entries verified) | `59b00eaf579a31fb6b4ee8cfb2414b3761c9e4778cf7a31e3dbd335b475ff9f2` |

### Implications for the FLEX GPU proposal

Both CPU settings support the order in decision 6 of the [fit port proposal](../planned/flex_fit_gpu.md).
Use all available CPUs for both arms of a shared-memory speed comparison under decision 11.
Keep the one-thread identity test separate. These are single-seed development measurements.
They do not close the proposal's Phase 0 or establish a GPU speedup.

1. **Accumulate both sets of sums first.** At rank 10 the 55 Gram channels and 10 complex
   right-hand sides cost comparable time. A Gram-only benchmark would miss much of the work.
   Time the batch from the same input planes to host-visible packed sums, including any uploads,
   waits, packing and fetches. The CPU comparator is `insertion` plus `Gram fold` and `RHS fold`.
   The two halves of one fit hold 348,141,000 accumulator bytes and 176,592,000 packed bytes.
   Four pairs and one joint fit imply 1,589,328,000 logical bytes of packed results across nine
   systems if fetched once each. Check this against the traffic report. This estimate excludes
   inputs, the merge and temporary storage. It says nothing about physical bus traffic.
2. **Measure the whole solve, including the merge.** In `stages.py`, `solver incl merge`
   sums the active M-step intervals after removing window and packed storage, accumulator setup,
   both accumulations, their local folds and the merge's statistics rotation. It includes
   finalization, PCG and returning the solution. Prioritize kernel finalization, preconditioning
   and transforms over the K by K multiply in isolation. Compare the packed-input-to-solution
   path with transfers included, keeping the CPU iteration count and checks on residuals.
3. **Keep planes resident across the E-step and insertion.** The E-step estimate adds
   `orientations and polar banks` to `projection and latent solve`. It includes host work
   such as the posterior. Polar, exact low-frequency and posterior detail is in thread-seconds.
   Separating those as device wall times needs device measurements at real synchronization
   points. Charge each upload once. After the E-step moves, verify zero residual-plane
   reuploads for insertion and measure the combined pass to catch costs shifted between stages.
4. **Reassess embedding after Phase 4.** Measure `contrast embedding` against command wall
   with the same map-delivery settings for the 10% decision. Exclude the subsequent cache,
   plots and state inference from the numerator. The current CPU fraction is small.

The fit wall in the table spans paired setup through the contrast embedding. It includes
the per-half mean scaling and merge but excludes the earlier global mean, downstream readouts,
deconvolution and delivery. The fit's route and the delivered maps' route need separate
evidence. The project gateway constructs a new reconstruction command without forwarding
`mlx`. A CPU route observed with `mlx=no` cannot establish what `mlx=yes` will do there.

Keep the remaining acceptance work explicit. A single seed cannot set the eight-seed
ARI, coverage and principal-angle limits. The benchmark changes were checked for identical
phantom embeddings and weights with the OpenMP thread limit set to one. The proposal's
twice-repeated, one-thread VCRNAPOL identity set, build matrix, device fixtures, paired
CPU/GPU timings and GPU traffic and memory tests are separate qualification work.

### Reproduce the eight-thread controls

Build Release with OpenMP and tests on. The measurement used GNU Fortran 16.2.0,
`-O3 -mtune=native`, `USE_MLX=ON`, mlx-fortran `90897860` and mlx-c 0.8.0. The execution path was
CPU throughout. The separate build directory kept the Debug installation intact.

The archived binary includes unstaged instrumentation on top of
`3fbaad2c6ebdb7df54555175f49b0738a68daee6`. The log's commit ID alone cannot identify this build.
The archive saves the tracked source changes in `changes.diff`, the new module in
`simple_flex_bench.f90`, the executable, flags, dynamic dependencies and exact command for every run.
A subsequent reporting correction identifies joint iterations from the worker's stage stamp. It applies
only to distributed workers. None ran in this series.

From the dataset root, choose a new sibling directory of `cpu_release_3fbaad2c`. Copy
`run_vcrnapol.sh` from that archive and `$SIMPLE_PATH/bin/simple_exec` from the build under test
into it. Run `bash run_vcrnapol.sh` there with `SIMPLE_PATH` exported. The script checks the
executable against the installation and refuses existing trial directories. Each trial copies the
pristine input project and mean. All trials read the same stack at its original path.

The sequence is `first`, then `full1`, `nomaps1`, `full2`, `nomaps2`, `full3`, `nomaps3`.
Each invocation starts a new process with no FLEX plane cache. The first launch is separate from
the three measured pairs. The OS file cache was not flushed. Record command wall time and peak
resident set from `/usr/bin/time -l`. Report the median and observed range within each arm.
Use the individual trials to compare phases. Medians of separate phases need not add to the median
of their sum.

### Reading the reports

Run `python3 scripts/tools/plot_refine3d_bench.py <trial>/1_flex_pca`. The existing parser reads
the three FLEX families, writes `bench_records.csv` and `bench_report.txt` and produces
`bench_flex.csv` and `bench_flex.svg` in `BENCH/bench_summary/`.

- `FLEX_PCA` spans entry to the application through session release. Compare its total to process
  wall for the time outside the application, including launch and project setup. State map delivery
  includes the existing `REC3D` and `REC_ASSEMBLE` measurements.
- `FLEX_FIT` records one pass per process and iteration. Use stage and iteration together. Paired
  iteration 1 and joint iteration 1 are different passes. The two paired fits share a read and
  projection loop. Per-fit thread-seconds and the nested read and preparation times are diagnostics.
  The plane-store counts are cumulative while that store is enabled. Stack bytes describe process
  requests and reads, including prefetch, without measuring physical disk traffic.
- `FLEX_MSTEP` records active intervals of each coupled system, including the merge. The paired
  fits are numbered 1 and 2. Accumulation and fold times cover both halves, and solver diagnostics
  give the iterations and residuals separately. The operator's transform phases include windowing
  and data movement. The coupled multiply has its own clock. Insertion in `FLEX_FIT` already
  contains setup, Gram and right-hand-side accumulation. Adding these records to the parent
  would count work twice.
- On a distributed run each worker appends to its own partition files. The master includes
  dispatch and waiting, followed by reduction. Compare the slowest and mean worker with this wait.
  A sum of worker times measures aggregate work. Peak RSS is the high-water mark of that process.
- Each record gives seconds, percent of its own total and phase counts. Adjacent clock readings
  divide the measured intervals. The small residual is timing overhead and rounding. Coverage
  near 100% checks the arithmetic within a scope, without measuring time outside it.

### Eight-thread controls

The first full launch took 125.86 s. The next six trials alternate the two arms.
All numbers in the table are seconds except RSS.

| Arm | Run 1 | Run 2 | Run 3 | Median | Median application | Median peak RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Full | 117.17 | 116.89 | 115.51 | **116.89** | 116.18 | 4.64 GiB |
| `rec_states=no` | 104.97 | 98.57 | 107.71 | **104.97** | 104.28 | 4.63 GiB |

The five passes took a median 75.09 s with maps and 79.39 s without. For the cost of the maps,
use the 16.30 s measured directly inside the full runs. Subtracting the two process medians
would give 11.92 s and would mix the differences in fitting time into the cost of reconstruction.

The upper-level report gives 61.58 s for paired iterations, 1.72 s for the merge and weighting,
13.44 s for the joint fit with output and 3.02 s for contrast embedding. The raw cache and
readouts cost 3.13 s, reliability and deconvolution 6.98 s, deconvolved readouts 2.95 s and
placement and pruning 0.40 s. The full per-trial breakdown is in `stages.tsv`.

All seven eight-thread projects had exactly the Debug assignment table above, including unassigned labels.
The score against truth was 100% by first-coordinate sign, 87.18% coverage and 0.673492
adjusted Rand index on assigned particles. Every full trial matched all three reported FSC
resolutions. The largest absolute change in a soft weight from Debug was 0.000070.
The check read each project's `ptcl3D` and `out` segments and compared the labels to the
coordinate table and weight maxima. Every expected registered artifact existed. The other arm
registered weights and an embedding without maps or FSCs. The 16 FLEX records in each trial
reconciled to their own wall times within the precision printed.

The archive `cpu_release_3fbaad2c/` under the input dataset contains `trials.csv`, `stages.tsv`,
`summarize.py` (the dataset-specific checks), `stages.py`, the measured sources and binary,
the seven trial directories and the checksum manifest. All 936 entries verified. Run
`shasum -a 256 -c SHA256SUMS` in the archive. The original dataset and the 154 entries of the
Debug manifest also verified after the trials.

| Eight-thread evidence | SHA-256 |
| --- | --- |
| Executable | `597ee924bdb5d3ef7c0d173cb346f46a10f304c93d8806961708fc1a1115efb1` |
| Manifest | `c84010d58f555f13d2d319c1171bc83ac5ced3156c17655a6b28393b73ff802d` |

### Verification of the instrumentation

On macOS the separate Release build passed the 15 fast suites, including
`unit_heterogeneity`. The sandbox denied the IPC listener on the first attempt.
The local rerun with TCP access passed. `lib_heterogeneity` passed all 73 assertions.
The two-state phantom on the original and instrumented Release builds with
`OMP_THREAD_LIMIT=1` produced byte-identical raw embeddings and weight tables at both
box sizes. The application test checks the count and structure of benchmark records
without imposing timing limits.

The final worker-label build passed the fast gate again and `flex_pca_blobs nthr=4`
in 228.31 s. In the distributed fixture the parser recovered 26 FLEX records including
three master passes and three for each of two workers. Each pass had 2,000 valid
particles on the master and 1,000 on each worker. Worker records contained accumulation,
master records contained the solve, and each maximum worker time fit inside the
corresponding dispatch and wait. A replay of the Debug reconstruction-only reports
through the old and extended plotters gave identical output files.
