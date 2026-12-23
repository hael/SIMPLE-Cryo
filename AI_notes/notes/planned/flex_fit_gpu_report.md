# FLEX fit GPU qualification on VCRNAPOL

**[Phase 6 passed on Metal](#phase-6-release-verdict).** On 10,000 particles
the median fit fell from 101.46 to 20.39 s (4.98×). The complete command
including CPU state delivery fell from 126.66 to 45.05 s (2.81×). All 10,000
labels matched. [Blackwell execution](#blackwell-handoff) remains open.

The [plan](flex_fit_gpu.md) defines the comparisons. All runs below use the M2 Ultra
with 24 logical CPUs, 192 GiB of unified memory and a reported GPU allowance of 161.3 GiB.
The archive is `phase0_0e5d81669/` under the plan's run root. Keep the separate
[development baseline](../completed/flex_pca_vcrnapol_cpu_baseline.md) for historical comparisons.

## Phase 0 build and numerical controls

The base is SIMPLE `0e5d81669e29503d4968cf0126b3c1576dd4a0a4` with mlx-fortran
`1b3278ff5d395a0bc96747a8e6f3f0b4f5e827a3`, mlx-c 0.8.0 and MLX 0.32.4 on Metal.
The Pixi build uses GNU Fortran 15.3.0, OpenMP and FFTW. Release uses `-O3 -mtune=generic`.
The Release executable used for every base trial has SHA-256
`86142866c69437384e966bec7d73ec9b10d25d6f239627e45ab2aefc83637db2`.
The archive holds the executable, CMake cache, compilation commands, linked libraries, build logs
and commands. The base trial script verifies the pristine project and mean copies after each run.
All 12 entries in the dataset manifest passed before the first run.

| Base build | Fast suites | Unit heterogeneity assertions | Library heterogeneity assertions |
| --- | ---: | ---: | ---: |
| Release with MLX | 15/15 | 277/277 | 73/73 |
| Debug with MLX | 15/15 | 277/277 | 73/73 |
| Release without MLX | 15/15 | 277/277 | 73/73 |

### Projector prerequisite

On the base revision, both Release and Debug runs of `simple_test_exec test=gpu_route mlx=yes`
failed the same two small-volume projector checks (2,413/2,415). The 176-pixel transforms had relative RMS
1.606e-6 against 1.334e-6. Changing only how the volume was centred reproduced the failure.
The retained implementation transforms the full real volume to a complex spectrum, expands the
wrapped indices, then projects onto Hermitian symmetry by averaging each value with the conjugate
of its opposite. This leaves the exact real-input DFT invariant. The review below supersedes the initial memory calculation. The reference, fixtures and numerical
tolerance are unchanged.

| Cube | Base relative RMS | Corrected relative RMS | Bound |
| --- | ---: | ---: | ---: |
| Small | 1.606e-6 | 1.293e-6 | 1.334e-6 |
| Small mirrored | 1.606e-6 | 1.293e-6 | 1.334e-6 |
| Large | 1.413e-6 | 1.296e-6 | 1.491e-6 |

The corrected Release and Debug builds each passed all 133 focused projector assertions,
the full Metal suite (2,415 assertions) and the fast gate. The corrected Release build
also passed both heterogeneity suites. `test=simulate_particles`
validated 100 reprojections and 200 CTF-affected particles. On the Mac, the CUDA text checks
with `--plant` passed for 32 kernels and 46 unit cases. These checks exercise the CUDA front end
and host emulation. NVIDIA hardware remains unverified.

### Identity, truth scoring and route probe

The two one-thread runs used seed 20261221 and `mlx=no`. Both read fresh copies of the
one-population project. All 47 files matched byte for byte. The SHA-256 list in
`identity.sha.log` covers coordinates, three eigenvalue tables, four probe tables,
state targets, both weight tables and four binary weights, 28 state volumes and four FSC files.
Run `python3 identity.py <candidate-trial>` from the archive to compare another trial.
The identity runs overlapped and provide no speed measurements.

Run the scorer from the repository root with the dataset and trial directories set in the shell.

```bash
python3 scripts/tools/flex_truth_score.py "$data/labels.txt" "$trial/1_flex_pca/flex_pca_coordinates.txt"
```

The scorer matches one-based particle indices, chooses the better first-coordinate sign and
uses the existing assignment metrics for a label-permutation invariant ARI on assigned rows.
It reproduced the archived all-core scores on all three trials (8,718 assigned, ARI 0.67349158,
100% sign separation). Checks included flipped signs, reordered rows, permuted and unassigned labels,
a crossed partition with ARI −0.5, and malformed, duplicate, missing and out-of-range rows.

The base route probe accepted `mlx=yes`. The five fit records reported CPU and the separate
reconstruction logged `PCG COMPUTE ROUTE CPU (mlx=no)`. Both the probe and the new 24-thread
CPU run at seed 20261221 delivered four states. This differs from the three states in the earlier
GNU 16.2.0 archive. The build and revision changed together. Use the matched controls below.

## CPU profile

All eight runs at seeds 20261221 through 20261228 used 24 threads. Each matched all
10,000 truth rows, separated the two sources by sign and assigned every particle.
The ARI was 0.5064245570504056 in every run. The contingency table explains why perfect
separation can coexist with the lower ARI. Splitting a source costs agreement on pairs
of particles even when every predicted state is pure.

| Truth | State 1 | State 2 | State 3 | State 4 |
| --- | ---: | ---: | ---: | ---: |
| Source 1 | 0 | 0 | 2,689 | 2,311 |
| Source 2 | 2,856 | 2,144 | 0 | 0 |
| Half-map resolution at FSC 0.143 (Å) | 4.11 | 4.16 | 4.16 | 4.16 |

The logged A-to-B cosines were 0.9979, 0.9766, 0.9687, 0.9627, 0.9400, 0.9259,
0.9201, 0.9073, 0.8831 and 0.8502 at each seed. The fit initializes the basis
deterministically in `simple_flex_pca_basis`. The eight seed settings establish
observed repeatability here. They do not demonstrate eight independent initializations.
All eight hard-label vectors agree particle by particle. Relative to seed 20261221,
the largest absolute difference across the ten printed coordinates was 0.007674.
Only the one-thread outputs are subject to byte identity.

## Matched Release controls

Each timed command used seed 20261221, `mode=single`, `mlx=no`, all 24 CPUs and the
same state-map delivery as the profile. Each trial has a replay command in `command.txt`.
The one-minute loads at launch were 2.93, 2.90 and 2.76. The three runs reproduced
the profile's separation, ARI, coverage, particle labels and four half-map resolutions.
All 12 dataset checksums passed after each block, including the last timed run.

For each repeat, `profile.py` reads the ten merged basis volumes and compares them to
the profile run with the same seed. It computes thin QR factorizations in double precision
and the singular values of the cross-product of the two orthonormal bases. All ten cosines
were within 7e-12 of one in every repeat. Each leading cosine cleared 0.9979. The CPU
repeats pass all three workflow criteria. No GPU fit enters this comparison.

### Wall seconds

Each command produced one `FLEX_PCA`, five `FLEX_FIT` and ten `FLEX_MSTEP` records.
The [baseline scopes](../completed/flex_pca_vcrnapol_cpu_baseline.md#reading-the-reports)
count each paired iteration once and both fits' individual M-step records. Rows overlap.
Totals are formed per trial before taking medians. The first row uses process wall time.

| Scope | full1 | full2 | full3 | Median |
| --- | ---: | ---: | ---: | ---: |
| Full command | 127.99 | 126.50 | 128.28 | **127.99** |
| Paired setup through contrast embedding | 102.41 | 102.11 | 103.78 | **102.41** |
| Four paired iterations and one joint iteration | 96.43 | 96.20 | 97.77 | 96.43 |
| Insertion and local folds | 80.55 | 80.70 | 81.69 | **80.70** |
| ↳ Gram accumulation | 41.53 | 41.62 | 41.94 | 41.62 |
| ↳ Right-hand-side accumulation | 38.71 | 38.79 | 39.44 | 38.79 |
| Coupled solves including finalization and merge solve | 5.82 | 5.73 | 5.87 | 5.82 |
| Orientations, banks, projection and latent solve | 2.18 | 2.19 | 2.18 | 2.18 |
| Load and prepare planes | 3.61 | 3.55 | 3.64 | 3.61 |
| Contrast embedding | 1.46 | 1.41 | 1.45 | 1.45 |
| State map delivery | 13.20 | 12.77 | 12.95 | 12.95 |

The median of the three insertion shares was 63.68% of command wall and 78.72% of
fit wall. Keep both accumulations first, then the solve, then the E-step. Embedding
accounted for 1.13% of command wall. Recheck the 10% criterion after Phase 4.
Interleaved CPU and GPU repeats are still required for any speed claim.

### Application and solver detail

These are independent medians in seconds. The application timer covered 127.266 s.
Each run read 15,909,177,600 stack bytes. Peak process RSS ranged from 5.92 to 6.05 GB.

| Application stage | Wall | Solver stage including merge | Wall |
| --- | ---: | --- | ---: |
| Support | 0.000003 | Allocate halves | 0.000021 |
| Selection and partitioning | 0.001520 | Finalize Gram kernels | 2.240943 |
| Sigma | 0.003781 | Allocate and finalize right-hand sides | 0.218179 |
| Plane cache and settings | 0.000030 | Floor and preconditioner setup | 0.415711 |
| Mean | 0.558287 | PCG recurrence | 0.048048 |
| Paired setup | 2.880439 | PCG dot reduction | 0.575120 |
| Paired iterations | 78.920644 | PCG precondition | 1.058329 |
| Paired output | 0.000478 | Forward FFT and window | 0.486256 |
| Pair merge and weighting | 1.568272 | Coupled multiply | 0.306703 |
| Joint fit and output | 17.665274 | Inverse FFT and window | 0.369912 |
| Contrast embedding | 1.453793 | Shell ridge | 0.082536 |
| Raw cache and readouts | 2.934560 | Return solution | 0.020327 |
| Reliability and deconvolution | 4.015383 | Solver diagnostics | 0.000794 |
| Deconvolved readouts | 2.937752 | Clear ridge | 0.000001 |
| Placement and pruning | 0.381145 | | |
| Tables and project | 0.103000 | | |
| State map delivery | 12.954777 | | |
| Manifest | 0.000122 | | |
| Release | 0.001675 | | |

The solver excludes rotating and merging statistics (0.587 s),
window and packed storage (0.199 s), accumulator setup (0.184 s), accumulation and
folds. The Gram and right-hand-side folds took 0.085 and 0.035 s. Plane reads and
preparation nested in the fit took 0.920 and 2.631 s. The bank, ring, exact low-frequency
part and solve with residual took 4.58, 14.34, 30.20 and 0.31 **thread-seconds**.

### Reproducing the comparison

Run these in the archive on the measurement Mac with the SIMPLE checkout available.
The archived `stages.py` reads the same benchmark records used by the plotter.
Per-trial `BENCH/bench_summary/bench_records.csv` files retain the individual records.

```bash
python3 identity.py
python3 profile.py
python3 stages.py full1 full2 full3
python3 repeats.py
```

The saved results are `identity.sha.log`, `verdict.json` and `stages.tsv`. A second analysis
reproduced all three byte for byte. The archive includes the projector diff, binary hashes
and test logs under `projector/`. All 2,515 files in its top-level `SHA256SUMS` verified.

## Phase 1 routing

The archive is `phase1_0e5d81669/` beside the base. The Release build includes the
uncommitted Phase 1 work and the corrected projector. The final MLX-enabled executable has
SHA-256 `aa8f6dcb78866f409f40a669e8104ccba5527e5177b57fcdcd3549d31849b7ee`.
The runs used fresh project and mean copies under the same settings as Phase 0.
The route checks overlapped builds and other tests. Exclude their timings from speed comparisons.

### Host-backed device test at Phase 1

Run `simple_test_exec test=unit_heterogeneity suite=flex_devices` in either build.
The deterministic application phantom uses one thread, 200 particles (100 per fit),
a working box of 32, two components, two paired iterations, one joint iteration and
two PCG iterations. It skips state reconstruction. The first arm runs the host.
The second lends host-backed devices to the same application. The E-step and insertion
call the existing host arithmetic through borrowed views. The solve uses the existing
coupled operator, dot reduction and preconditioner with test-owned vectors in `pcg_iterate`.
The review below replaces that first test workspace with the production implementation.

All 25 checks passed in both Release builds. Six check sizing and invalid shapes.
Six check dispatch and lifetime, including three projection batches, three and two
fetches from the respective insertion slots, 11 solves and four releases. The remaining
13 compare bytes of the four probe tables, three eigenvalue tables, both merged and both
joint eigenvolumes, the embedding cache and the coordinates. The MLX-enabled run took
2.99 s and the CPU-only run 3.18 s on this host, above the preferred sub-second unit
test duration. Both fast gates passed within the suite budget.

An isolated copy of the CPU-only fixture multiplied the eleventh solution by 0.5 on
return from the workspace. Four comparisons failed, covering both joint eigenvolumes,
the embedding and the coordinates. The test exited with status 1. The source tree and
installed executables contain no plant.

### Phase 1 route and regression checks

| Build and key | Observed behaviour |
| --- | --- |
| Release with MLX, `mlx=no` | CPU route, zero fit library calls |
| Release with MLX, `mlx=yes` | Stops at startup with `FLEX M-step insertion not implemented` |
| Release with MLX, `mlx=auto` | One recorded GPU look, CPU route with the same reason |
| Release without MLX, `mlx=yes` | Existing parameter validation stops the run before the fit |
| Release without MLX, `mlx=auto` | CPU route with `built without MLX`, zero fit library calls |
| Release without MLX, `mlx=invalid` | Existing parameter validation rejects the key |

Both 24-thread `auto` runs reproduced the four-state contingency table, ARI and sign
separation. Each yielded five `FLEX_FIT` records, ten `FLEX_MSTEP` records and one
`FLEX_PCA` record. The plotter shows the fit route and all three CPU backends for
both paired and joint passes. Reconstruction reported `CPU (mlx=no)` independently.

| Build | Fast suites | Heterogeneity unit | Heterogeneity library | UI unit |
| --- | ---: | ---: | ---: | ---: |
| Release with MLX | 15/15 | 302/302 | 73/73 | 1,037/1,037 |
| Release without MLX | 15/15 | 302/302 | 73/73 | 1,037/1,037 |
| Debug with MLX | 15/15 | 302/302 | | |

Debug took 62.40 s under concurrent all-core jobs and 51.91 s after they finished.
The Release Metal suite passed 2,415/2,415. CUDA text checks with plants passed
32 kernels and 46 host cases. Phase 1 adds no kernel and claims no GPU speedup.
The CPU-only `simple_test_exec test=flex_pca_blobs nthr=4` passed the shared and
two-worker workflow, state refinements, sweeps and class-average checks. It reported
0.998000 truth-label agreement and 0.976199 latent correlation across the two modes.

Both one-thread trials matched all 47 frozen files byte for byte, including the final
Release build (`final_identity.sha.log`). All five completed trials agreed with the
Phase 0 particle labels individually. All 12 source checksums passed before the runs
and after each block. The archive contains the replay commands, original logs,
`routes.py`, `routes.log`, `qualification/` and the verified 945-file checksum manifest.

## Review before Phase 2 timings

### Projector diagnosis and reservation

The [earlier measurements](../completed/master_gpu_flow_report.md) came from an M5 Ultra.
The M2 Ultra reproduces the error in the original real-to-half transform at both 176 and 324.
The isolating experiment used the archived Phase 0 executable, the same MLX 0.32.4 dynamic library
and the same inputs. Only the colocated Metal library changed. For the two local rebuilds,
`fft_compare.sh` rebuilt only `fft.air`, then linked the other existing objects unchanged.
The logs record the loaded library path. No installed dependency changed.

| Metal library on M2 Ultra | 176 relative RMS | 324 relative RMS | Passed |
| --- | ---: | ---: | ---: |
| SIMPLE build | 1.606e-6 | 1.413e-6 | 131/133 |
| Homebrew 0.32.4 | 1.606e-6 | 1.413e-6 | 131/133 |
| Recompiled unchanged with Xcode | 1.606e-6 | 1.413e-6 | 131/133 |
| Same rebuild with precise twiddles | 5.821e-7 | 4.935e-7 | 133/133 |

The excess error on this M2 comes from the fast trigonometric functions used for the FFT twiddle
factors. Changing only `metal::fast::cos` and `sin` to `metal::precise` in `get_twiddle` in
`mlx/backend/metal/kernels/fft/radix.h` recovers the earlier accuracy with the original half FFT.
Both local rebuilds used `-fno-fast-math`. The source explicitly asks for fast trigonometry.
The unchanged rebuild and Homebrew comparison rule out the need for a change to Xcode selection
to reproduce the problem. This does not establish a regression between MLX releases or isolate
the hardware and driver differences between the two Macs. SIMPLE cannot select that precision
through the FFT interface. Its production correction works with stock MLX.

The initial rewrite of the allowance was algebraically identical to the half-transform formula.
It omitted the padded real input and the cast to complex64 that MLX performs in `mlx/fft.cpp`.
A first correction that counted the named arrays alone still failed both peak checks. Metal
queues temporaries with the transform. For native side n, padded side m and expanded side c,
reserve `4n³ + 72m³ + 8(cm² + c²m + 7c³) + 8c` bytes for a model. That includes

- the input, real pad and three real rolls (`fftshift` calls `roll` in MLX)
- seven complex boxes for the input cast, two intermediate axis transforms, two stride-one
  copies, full spectrum and normalization (`nd_fft_op` and `fft_op` in `backend/metal/fft.cpp`)
- both partial gathers, two int32 selectors and seven expanded complex cubes for the gather,
  flip, conjugate, sum, half-scaled result, real and imaginary parts together and their stack.

This charges the listed arrays without reuse. It covers the observed active peaks below.
Backend-specific scratch for other transform sizes remains a measurement risk. The largest
single buffers remain 47,437,928 and 284,890,312 bytes. Restoring the old formula failed
six boundary checks. The production test now also checks the measured peak before projection.

### Model build cost

The Release comparison alternated three launches per arm on the same fixtures. Each launch
built the cube once for the reference check, warmed up a full model and timed five further
calls of `vol2ref_pfts_device`. Times are medians of the three within-launch medians in ms.
The cube time is included in the model time. These timings cover one model build including
the projection bank. A full refine3D iteration also includes matching and reconstruction.

| Padded side | Directions | Half FFT cube | Full FFT cube | Half FFT model | Full FFT model | Model change |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 176 | 500 | 2.38 | 2.82 | 3.23 | 3.54 | +9.4% |
| 324 | 5,000 | 12.27 | 16.40 | 35.52 | 40.10 | +12.9% |

| Padded side | Half FFT peak bytes | Full FFT peak bytes | Revised reservation bytes |
| ---: | ---: | ---: | ---: |
| 176 | 481,368,096 | 632,442,788 | 818,301,440 |
| 324 | 2,943,068,556 | 3,754,301,980 | 5,016,978,560 |

The comparison used the original transform despite its known small-box accuracy failure.
The timing logs also show the failed intermediate reservation check. Increasing the host
reservation changed admission only. The FFT and projection code timed here is unchanged.

### PCG and the application fixture

The solver exposes `pcg_make_host_workspace` while keeping the concrete workspace private.
The port owns a polymorphic workspace. The stand-in requests the production one from the
coupled operator, so both paths call the same nine workspace methods and `pcg_iterate`.
The extra host system type is gone. The M-step clears both borrowed pointers in its own kill.
The current port estimate covers the insertion kernel. Size functions for proposed layouts
wait for the corresponding allocations. A host `fplane_type` currently holds two complex
arrays and a real squared transfer, 20 bytes per sample with both optional inputs present.

The paired merge needs the previous frame and each fit needs 100 particles. The driver rejected
one paired iteration and a 100-particle input. The revised fixture keeps 200 particles, two paired
iterations and one joint iteration, with one PCG iteration and working box 28. All 19 dispatch,
lifetime and file checks passed. The isolated Release run took 2.46 s. Halving the eleventh solution alone failed four byte comparisons.
Uniformly scaling every solve can cancel downstream, so keep the plant on the last solution.

### Workflow criterion

The eight identical hard partitions in the CPU profile measure repeatability on this data.
Use one paired seed for scientific qualification. The three alternating runs per arm measure
timing variability. The first Metal lead passed the original exact thresholds before the
criterion changed. For later runs use the one-sided margins in [section 6](flex_fit_gpu.md#6-acceptance).
These are engineering tolerances for this fixed phantom. They allow ten particles out of 10,000
for each fraction and about one percent of the reference ARI. They are not confidence intervals.

## Phase 2 insertion

The [Phase 1 routing results](flex_fit_gpu_report.md#phase-1-routing) describe the pre-device stand-ins.
With a usable GPU the pass now opens only the two insertion devices. Both solves, the E-step and the embedding
still run on the host. State delivery still makes a separate CPU reconstruction. The default remains `mlx=no`.

The coupled operator prepares ordered lists of samples reaching each packed slot and half. It applies the
host symmetry operations, disc limits, Friedel rule, transfer and three-tap window. Inverting the one-to-one
fold puts the wrap in the list, so the device never allocates the 348,141,000 expanded bytes per fit.
Disjoint pose ranges count taps, then fill their own intervals in particle, operator, h and k order.
One GPU thread owns a channel of a slot. It starts from the previous tile's sum and uses the same order
regardless of the tile boundaries. Each fit fetches both halves together once per iteration.

For timings, use `FLEX_FIT` insertion and both `FLEX_MSTEP` folds. On the mixed route the Gram entries
include the RHS. Accumulation includes host preparation, uploads, the kernel and its wait. Fold includes
the packed fetch and unpack. The paired work bound charges two running buffers per fit and an input tile
per fit. The cap of 524,288 samples per tile keeps sample indices exact in float32. At 500 particles
and 294,320 slots the worst case of all 27 taps retained gives 954,646,784 bytes across the pair.
The memory test covers an exact fit and a one-byte shortfall for both work and the largest buffer.

**Numerics.** The no-MLX Release build measured the four relative L2 errors against a double scatter
with an independent Bessel series before the first Metal comparison. The test freezes those references
and uses twice the smaller of the frozen and local host error per output. Reproduce with
`simple_test_exec test=gpu_route suite=flex_insert_device mlx=yes`. The columns below give the
range over even and odd Gram and complex RHS arrays. Box 32 exercises all 55 pairs and 10 complex
channels. Box 64 uses rank three at the wrap rim.

| Box | Group | CPU relative L2 | Metal relative L2 |
| --- | --- | --- | --- |
| 32 | c1 | 6.451e-7 to 7.394e-7 | 6.451e-7 to 7.392e-7 |
| 32 | d2 | 4.648e-7 to 7.304e-7 | 4.648e-7 to 7.301e-7 |
| 64 | c1 | 1.214e-6 to 1.477e-6 | 1.214e-6 to 1.477e-6 |
| 64 | d2 | 1.074e-6 to 1.502e-6 | 1.074e-6 to 1.502e-6 |

The tests reject a missing d2 operator, omitted Friedel conjugation and swapped halves. Repeats and
batches of two and seven agree byte for byte. The device adjoint relative errors were 1.178e-7
and 4.474e-7 for boxes 32 and 64. The CUDA front end accepted 33 kernels. All 47 host cases
and the planted failures behaved as expected. Hardware execution on NVIDIA remains open.

**VCRNAPOL lead.** The archive is `phase2_0e5d81669/` beside the earlier controls. At seed 20261221
all 10,000 labels matched the Phase 0 CPU run. Sign separation and coverage were 1 and ARI was
0.5064245570504056. The leading cosine was 0.9999999999999 against the CPU threshold of 0.9979.
The smallest of the ten cosines was 0.9999999999913. Unmasked FSC of each matched pair of full
maps remained above 0.99999999 through Nyquist. The lead ran during builds and carries no speed claim.

### Phase 2 Release verdict

**Pass on the M2 Ultra.** The insertion stage used 93.84% less wall time, above the required
30% reduction. Three pairs ran CPU then Metal at seed 20261221. Both arms used all 24 logical
CPUs and delivered four state maps at matching resolutions. The one-minute launch loads
were 2.81, 2.99 and 3.00 for CPU and 2.88, 2.99 and 2.85 for Metal. No other GPU tests ran
during this block. Times are seconds. Each median uses the three values in its own arm.

| Scope | CPU runs | Metal insertion runs | CPU median | Mixed median | Speedup |
| --- | --- | --- | ---: | ---: | ---: |
| Insertion and folds | 79.323, 77.905, 79.387 | 4.885, 4.941, 4.883 | 79.323 | 4.885 | 16.24× |
| Solve including merge | 5.714, 5.672, 5.802 | 5.685, 5.716, 5.760 | 5.714 | 5.716 | 1.00× |
| E-step and bank | 2.169, 2.171, 2.225 | 2.207, 2.217, 2.262 | 2.171 | 2.217 | 0.98× |
| Contrast embedding | 1.438, 1.440, 1.509 | 1.413, 1.661, 1.527 | 1.440 | 1.527 | 0.94× |
| Fit through embedding | 100.615, 99.001, 101.201 | 26.398, 26.669, 26.896 | 100.615 | 26.669 | 3.77× |
| State map delivery | 12.826, 12.822, 13.493 | 13.038, 13.346, 13.555 | 12.826 | 13.346 | 0.96× |
| Whole process | 125.32, 123.48, 126.59 | 50.97, 51.94, 52.37 | 125.32 | 51.94 | 2.41× |

The fit includes paired setup, paired iterations and output, merge and weighting, joint fit
and output and contrast embedding. The first four rows are nested. Use the process time for
end-to-end comparisons. Phase 3 targets the 5.716 s solve including the merge.

All six runs agreed with all 10,000 reference labels. Each produced four states, no unmatched
state, complete sign separation and coverage, and adjusted Rand index 0.5064245570504056.
The smallest leading cosine across Metal runs was 0.9999999999998966. The minima for ranks
2 through 10 were 0.9999999999990095, 0.9999999999980207, 0.9999999999977306,
0.9999999999975586, 0.9999999999967677, 0.9999999999964836, 0.9999999999957812,
0.9999999999948140 and 0.9999999999912268. The four half-map resolutions at FSC 0.143
were 4.11, 4.16, 4.16 and 4.16 Å on both arms. Full maps matched by greatest assignment
overlap against the Phase 0 CPU reference never crossed 0.143. The lowest unmasked FSC
over the twelve comparisons through Nyquist was 0.999999990145811.

### Traffic and memory

The timed CPU runs made zero fit library calls. Each Metal run reported 1,430 calls including
the initial device check, 1,429 during the pass. The median device wait was 0.5944 s and the
median copy time was 0.1520 s. Both are already included in the timings. All three runs
reported these logical byte counts on unified memory.

| Category | Bytes per run |
| --- | ---: |
| Pose geometry, tap lists, offsets and dimensions sent | 9,280,950,400 |
| Observation samples sent | 1,277,600,000 |
| Variates sent | 30,000,000 |
| Packed accumulators fetched, 9 × 176,592,000 | 1,589,328,000 |

The peak active allocation was 582,877,200 bytes against a maximum paired estimate of
843,962,496 and a work budget of 4,294,967,296. The allocator separately reported 924,074,020
cached bytes. The active comparison excludes that cache. Traffic counts measure logical array
sizes. In Phase 4 the residual samples should stay on the device. The pose lists dominate the
remaining upload volume.

### Regression checks and replay

The reviewed Release executable has SHA-256
`9699ed8670379e5243a3d25dcfe26dba95d2200de025f7708e2a9b8ec177af27`.
At one thread and `mlx=no`, all 47 frozen files matched byte for byte. The untimed
`auto_reviewed` run selected GPU insertion and reproduced all reference labels. Every run
kept the state-map PCG on the CPU. The 12 source checksums passed after identity, after
the automatic route check and after each timed pair.

Release with and without MLX and Debug with MLX each passed 15 fast suites, 2,718 numerics
assertions and 296 unit and 73 library heterogeneity assertions. Release passed 2,468 Metal
assertions including the new projector peak checks. The focused insertion suite passed 50
checks in Debug on Metal and 12 in the CPU-only build. The Release `rec3D_solve` and
`flex_pca_blobs nthr=4` tests passed, including the shared and distributed truth comparison.
The first `lib_reconstruction` run missed 12 plots without Ghostscript. The rerun with
isolated Ghostscript 10.04.0 and gnuplot 6.0.5 passed all 5,969 assertions.

In `phase2_0e5d81669/`, `reviewed_trials.sh` records the six invocations of `trial.sh`
and checks the binary before every launch. Each directory holds its command, log, benchmark
records and outputs. Use a fresh run root for another block. The archived `cpu.tsv` and
`gpu.tsv` use the Phase 0 `stages.py` scopes. Run `python3 reviewed_summary.py` there to
reproduce the comparison from those tables, the six score files and the three shell FSC
tables. The `qualification/` directory holds the regression logs and projector experiments.

## Phase 3 coupled solve

The pass lends one solver to the even and odd systems, the rotated merge and the joint fit.
The host still builds the band list and the floored inverse for each measured slot. The device
expands the packed pair kernels in batches of at most K, transforms them to real space, divides
by the deposition envelope and transforms back. It prepares the RHS once per solve. The
`simple_flex_couple` kernel applies the symmetric pair table to each voxel, using the packed
inverse for preconditioning and zero contribution from an unmeasured slot in that inverse.
The operator applies support, native band projection, padded convolution, Tikhonov and the
optional shell ridge. PCG starts at zero. Its vectors stay on the device. Each dot returns
float32 x-line sums for a fixed-order double reduction in the shared host recurrence.
Only the final solution comes back as a volume.

### Admission and insertion review

`flex_gpu_pass%new` opens the session once and tries the insertion and solve factories independently.
A missing insertion slot releases the insertion group. A missing solver leaves both slots available.
At each iteration the actual packed slot count, working box and entry rank determine which devices
the fit borrows. The last fit A lattice also defines the merge. A refusal under `auto` lasts for
that stage and lattice. `yes` stops before the first batch. The benchmark reports the session
route separately from the actual backends, including a mixed pair.

Use `room_bytes()` after runtime and other resident reservations, with a separate single-buffer
check. A negative limit means unknown. The Phase 2 work cap was a matcher batch limit. The
insertion estimate now reserves the maximum tile and both ping-pong sums for each of two slots.
Both fetches precede the first solve, so the two stage estimates need no overlap allowance.
The solve estimate includes the packed inputs, resident bank and second copy during concatenation,
native fields, padded transform batches and scratch. On the rank-10, box-64 lattice the bounds are
954,646,784 bytes for insertion and 2,777,632,128 for solve. The largest solve buffer is
234,291,200 bytes. Exact and one-byte-short cases cover each limit. An 8 GiB test share admits
insertion above 4 GiB at box 128, rank 10 and 3,000,000 slots while rejecting the solve.
Tests also cover the reverse, neither stage fitting, readmission and a missing solver.

Both the Metal device and the host stand-in now consume only `flex_insert_tile`. Fetch adds
to existing even and odd Gram and complex RHS sums. The no-MLX suite now tests the lists,
symmetry, conjugation, halves, adjoint, nonzero initial sums and byte stability across teams
and batches (54 checks). Switching from scatter to gather in only one application arm changed
all 13 files. The accumulation orders differ. Keep the original 13 byte checks with identical
scatter inputs for the production host PCG and E-step. A third arm uses ordered tiles through
both slots and the joint fit. All 27 checks passed in the focused Release run (3.5 s). The
independent double scatter remains the oracle for both tile consumers.

Pose ranges use the available team, limited by the number of poses and a cursor scratch
allowance of one slot table or one column, whichever is larger. Workers count contiguous
blocks of slots, scan the block totals serially and prefix the ranges in parallel inside each
block. The resulting sample order and the upload layout are unchanged.

Restoring the overwrite in a scratch CPU binary failed precisely the four nonzero-seed
checks. Two scratch Release binaries exercised the full command. One gave the lattice
one byte of room. The other made just the solver factory return an error. Both
`mlx=yes` probes stopped with the stage and reason before accumulation. The one-byte
case reported a need for 954,646,784 bytes.

### Solver accuracy

The CPU-only Release controls were measured before judging the device. The small fixture
uses two channels, native side 8, padded side 16, a separable double DFT and a conjugate-direction
reference. The independent nonuniform Gram comparison uses side 32 and 200 samples. Each
relative L2 error must be within twice the better of the frozen and current CPU errors.

| Quantity | CPU float32 | Metal float32 |
| --- | ---: | ---: |
| Pair kernels | 2.065931e-7 | 2.592753e-7 |
| RHS | 1.683179e-7 | 1.916854e-7 |
| Operator | 1.704866e-7 | 1.636254e-7 |
| Preconditioner | 1.705399e-7 | 2.260168e-7 |
| Two iterations | 3.368503e-7 | 2.555407e-7 |
| Ten iterations | 4.130482e-7 | 4.370978e-7 |
| Nonuniform Gram | 1.098764e-2 | 1.098740e-2 |

Transforming the retained band directly missed the operator and preconditioner limits at
4.156328e-7 and 5.878729e-7. Full complex native transforms also missed. Subtracting the
inverse transform of the rejected shells implements the same projection while avoiding repeated
round trips of the retained signal. The Gram comparison removes regularization from both
sides. The small fixture checks regularization separately. A transpose of a symmetric table
is identical, so the index plant exchanges two distinct packed labels. Omitting support and
dropping the ridge are the other two detected faults. Repeating the ten-step solve reproduces
its bytes. A host fetch can finish before Metal retires the command. The lifetime check reads
zero active bytes at synchronized pass release, after the device drops its handles.

### MLX dependency decision

Keep the full-transform projector correction for this change. SIMPLE requests the pinned
Metal build from `mlx-fortran` through `MLXF_OWN_MLX` in `cmake/MLXF.cmake`. It also accepts
an existing `MLXC_ROOT`. A local shader edit would make accuracy depend on the dependency
installation and would affect unrelated FFT users. The [measured model cost](#model-build-cost)
remains. Retest the original half transform and replace the reservation together with
it when supported installations include an accurate twiddle implementation.

**Upstream issue draft, local only by maintainer request.** On M2 Ultra with MLX 0.32.4, a padded float32 real 3D
FFT at sides 176 and 324 gives relative RMS errors of 1.606e-6 and 1.413e-6 in SIMPLE's
expanded projector cube against its CPU reference. In `mlx/backend/metal/kernels/fft/radix.h`,
switching only the sine and cosine calls in `get_twiddle` from `metal::fast` to `metal::precise`
reduces those errors to 5.821e-7 and 4.935e-7. Both shaders used `-fno-fast-math`.
The [controlled rebuild](#projector-diagnosis-and-reservation) includes a stock rebuild and
a second distribution. Please evaluate precise twiddles on other Apple GPU generations and
measure FFT throughput alongside error.

### Phase 3 validation

The reviewed Release executable in `phase3_0e5d81669/` has SHA-256
`031ddd11d76e52482732aa560d2c7dfe374a975e521f6e4b4840842b8730bbec`. At one thread
`reviewed_identity` matched 47 of 47 frozen files with `mlx=no`. The untimed `gpu_yes` run
reproduced all 10,000 CPU labels. With one byte available, `small_auto` completed all nine
fit iterations on the CPU, reported no device transfers and kept full coverage, separation 1
and ARI 0.5064245570504056.

The Release builds with and without MLX and Debug with MLX passed all 15 fast suites,
2,718 numerics checks, 304 unit heterogeneity checks and 73 library heterogeneity checks
each. The focused Debug Metal tests passed 54 insertion and 19 solve checks. CPU-only
Release passed 54 and 9 respectively, plus `flex_pca_blobs nthr=4` including distributed
execution. The isolated Release `gpu_route mlx=yes` passed 2,491 assertions and
`rec3D_solve` passed. During overlapping GPU tests one earlier Release run reported
98,963,208 bytes on the small uploaded projector bank and failed the one-cube live
memory check. The isolated repeat reported 51,515,144 bytes there with the same
executable and limit. The excess is within 11 kB of one additional cube. The peak counter is process-local. Concurrency describes the
test conditions only. Another process cannot contribute its own buffers to this count.
The lifetime of the apparent extra cube remains unconfirmed. Neither the projector nor its limit changed in Phase 3.

`python3 scripts/mlx_cuda_text.py check --plant` checked 34 kernels and
`python3 scripts/mlx_cuda_text.py run --plant` exercised 49 host cases including the
coupled product and its packed inverse mode. Both passed with the expected planted
failures. NVIDIA hardware remains open. On Blackwell build Release with MLX and tests,
run `simple_test_exec test=gpu_route mlx=yes` and repeat the paired workflow with
the same frozen inputs, checking the reported CUDA route, bytes, peak and scores.

### Phase 3 Release verdict

**Pass on Metal.** The solver including the merge took 2.069 s against 5.689 s, a 63.63%
reduction. Three interleaved pairs used 24 threads, seed 20261221, the same 10,000 particles,
`mlx=auto` and GPU insertion on both arms. The CPU-solve control links the same Release
objects with the isolated solver factory refusal described above. It logged that refusal
and retained GPU insertion in all five fit records per run. The unmodified candidate used
GPU insertion and solve throughout. E-step, embedding and state reconstruction stayed on CPU.
The one-minute launch loads were 2.92, 2.99 and 2.68 for CPU solve and 2.64, 2.99 and 2.74
for Metal solve. No other GPU tests ran during this block.

| Wall seconds | CPU solve runs | Metal solve runs | CPU median | Metal median |
| --- | --- | --- | ---: | ---: |
| Insertion and folds | 4.210, 4.146, 4.143 | 4.039, 4.018, 4.061 | 4.146 | 4.039 |
| E-step and bank | 2.190, 2.180, 2.186 | 2.188, 2.192, 2.187 | 2.186 | 2.188 |
| Solve including merge | 5.715, 5.684, 5.689 | 2.069, 2.066, 2.081 | 5.689 | 2.069 |
| Contrast embedding | 1.520, 1.422, 1.422 | 1.411, 1.413, 1.411 | 1.422 | 1.411 |
| Paired setup through embedding | 25.852, 25.389, 25.441 | 21.709, 21.795, 21.841 | 25.441 | 21.795 |
| State delivery | 12.949, 12.644, 13.058 | 13.023, 13.121, 13.157 | 12.949 | 13.121 |
| Full process | 50.750, 49.630, 49.960 | 46.670, 46.520, 46.480 | 49.960 | 46.520 |

The full fit improved 14.33% and the process improved 6.89%. The revised insertion
with CPU solve measured 4.146 s compared with 4.885 s in Phase 2. This 15% difference
is across blocks. The paired comparison above isolates only the solver. The large pose
upload remains a target for the E-step handoff.

The Phase 0 `stages.py` scope includes preparation, transfers, waits and solution return.
It excludes rotation of the merge statistics (0.597 and 0.544 s). Individual component
medians in seconds are diagnostic and need not sum to the median wall.

| Component | CPU solve | Metal solve |
| --- | ---: | ---: |
| Gram finalization | 2.184 | 0.142 host + 0.717 device transforms |
| RHS | 0.221 | 0.086 |
| Floors and inverse setup | 0.408 | 0.414 |
| Preconditioner | 1.054 | 0.098 forward + 0.092 multiply + 0.083 inverse |
| Operator forward, product, inverse | 0.485, 0.293, 0.370 | 0.093, 0.112, 0.094 |
| Dot reductions | 0.535 | 0.058 |

The CPU additionally reported 0.086 s for shell ridge. The device inverse and window
time includes ridge. Each run took two PCG iterations in each of 19 solves. Relative
residuals spanned 0.06141 to 0.1897116 on CPU and 0.06141 to 0.1897115 on Metal.
The maximum absolute change in the recorded values was 2.1e-7. Both merge values
were 0.06141 at log precision.

All six runs matched all 10,000 labels and all four states against the Phase 0 CPU
reference, with coverage and separation 1, ARI 0.5064245570504056 and no unmatched
states. The four half-map resolutions at FSC 0.143 were 4.11, 4.16, 4.16 and 4.16 Å.
The lowest unmasked shell FSC between matched full maps and the reference was
0.9999999973 through Nyquist. The minimum principal cosines by rank across Metal runs were
0.999999999999774, 0.999999999997181, 0.999999999996387, 0.999999999996133,
0.999999999995432, 0.999999999994841, 0.999999999993807, 0.999999999993622,
0.999999999991082 and 0.999999999983790.

Each Metal run counted 2,375 calls including the initial probe. Uploads in bytes were
9,280,950,400 for pose lists, 1,277,600,000 for planes, 30,000,000 for channel weights
and 3,038,973,592 for solver inputs. Fetches were 1,589,328,000 packed, 199,229,440
solution and 34,242,560 dot-partial bytes. Median wait and copy times were 1.950 and
0.243 s across the pass. Peak active bytes were 582,877,200 for insertion with CPU solve
and 1,676,149,708 with Metal solve, below both stage bounds and the reported room of
168,878,112,768. Cache bytes reached 4,322,838,884 separately. Active bytes ended at zero.

For replay see `phase3_0e5d81669/`. The scratch link recipe is `admission_control.py`
(run from the repository with the script in `build/flex0/`). The two injected sources are
beside their executables. Use a fresh root for `speed3.sh` and `run3.sh`. Each run records
its command, binary hash, log, BENCH records and outputs. The 12 frozen input checksums
passed after each pair. Run `python3 summary3.py` in the archive for the comparison from the
two stage tables, six scores and three map FSC tables. The `qualification/` folder contains
the build and test evidence and reviewed sources. Earlier probes and failed experiments
are diagnostic only.

## Phase 4 E-step and insertion handoff

### Model and precision

The pass admits both model banks and the batch workspace alongside the previously
admitted insertion slots. It checks the largest buffer and the exact float32 range
of the dense sample addresses before loading either model. The test exercises the
paired rank-ten shape, exact room, one byte short, the individual buffer limit and
sample overflow. It also runs without MLX. An E-step refusal under `auto` leaves the
other stages available. Under `yes` a refusal is fatal.

Each model has one padded half spectrum for its mean and K basis volumes. The device
gathers the polar bank, forms its ring Grams once, and uses the same gather for the
exact low shells and the remaining mean disc. The host supplies the original
directions, in-plane angles, band and shell spans. It packs the complex data and
transfer and real squared transfer (20 bytes per sample) over the required extent
including the extra interpolation tap. The initial whole-plane probe sent
16,471,000,000 bytes. The cropped probe sent 1,128,000,000.

Each ring or exact shell contributes a float32 partial for each entry of the
augmented Gram and data vector. The ring Grams stay on the device. Double reductions,
contrast, plain or mixture posterior, likelihood and Gamma bookkeeping remain in
the host fit. With GPU insertion the contrast returns to the held observations.
The residual kernel produces the transfer-weighted RHS and real CTF weight. Tile
indices select the sample and its Friedel conjugation. Both owners release their
residuals after insertion and their models after the last batch. With host insertion
the host projects the mean for subtraction from its original planes.

The existing projector's full spectrum and Friedel averaging did not meet this
fixture's tolerance. With the same FLEX gather at padded side 56, stock MLX's real
FFT gave relative errors of 1.54e-6 for owner A's bank and 1.31e-6 for mean power.
A full FFT averaged with its Friedel mate gave 1.15e-6 and 1.36e-6. With a centred
input and the phase accounted for in the gather, switching only to the private
precise-twiddle library reduced those errors from 1.55e-6 and 1.18e-6 to 4.42e-7
and 1.84e-7. The latter still exceeds the 1.44e-7 limit. See the
[projector investigation](#mlx-dependency-decision).

FLEX therefore uses a separable transform of the native nonzero interval of
`u / dep`. Phases include centring and normalization and are rounded once from
double. Four float32 partial sums per output reduce accumulation error. Each axis
expands to its padded size, retaining only the nonnegative first-axis frequencies.
This costs O(K n⁴) work for side n. Recheck its timing for larger boxes. No shared
projector or MLX installation change accompanied this choice.

### Paired phantom

The reference uses the application phantom's first paired batch, 100 particles
per owner, a full double DFT, independent Bessel weights and gathers from the
original planes. The CPU-only Release measurements preceded the Metal comparisons.
The test takes twice the smaller of the frozen CPU error (rounded up) and the
current host error for each result.

| Relative L2 | CPU A | Metal A | CPU B | Metal B |
| --- | ---: | ---: | ---: | ---: |
| Bank | 3.302e-7 | 3.563e-7 | 3.309e-7 | 3.596e-7 |
| G | 1.379e-7 | 1.309e-7 | 1.379e-7 | 1.309e-7 |
| b | 8.648e-8 | 1.086e-7 | 8.373e-8 | 9.822e-8 |
| c | 1.336e-7 | 1.581e-7 | 1.409e-7 | 1.792e-7 |
| Mean power | 7.178e-8 | 8.001e-8 | 7.753e-8 | 8.582e-8 |
| Mean product | 3.790e-8 | 4.828e-8 | 4.054e-8 | 4.606e-8 |

Reversing the in-plane angle, omitting one ring and counting the boundary shell
twice produced relative changes of at least 9.63e-4, 4.09e-3 and 3.95e-3 respectively.
All exceed twice the largest measured CPU error. All 200 particles passed both
consumer checks. Maximum posterior differences in posterior standard deviations
were 4.46e-6 on CPU and 7.12e-6 on Metal. Maximum relative contrast differences
were 1.81e-7 and 3.03e-7. Limits remain 0.1 and 0.001.

### Phase 4 controls and gates

The one-thread Release `mlx=no` identity reproduced all 47 files. CPU-only Release,
Metal Release and Metal Debug each passed the 15 fast tests and `unit_numerics`
(2,718 assertions), `unit_heterogeneity` (304) and `lib_heterogeneity` (73). The
CPU-only E-step suite passed 15 checks. The [review rerun](#phase-4-review)
covers the final CPU shared/distributed `flex_pca_blobs nthr=4` gate.
Metal Release passed all 2,508 `gpu_route mlx=yes` assertions and `rec3D_solve`.
Debug passed 17 E-step, 54 insertion and 19 solve checks. Both CUDA text commands
with `--plant` passed (40 kernels and 57 host cases). Blackwell execution remains open.

Two scratch links substitute one factory refusal apiece. The E-step refusal
with `mlx=yes` stopped before the first paired batch. The insertion refusal under
`auto` kept GPU solve and E-step for all five records. Its host residual path
gave separation and coverage 1, ARI 0.5064245570504056 and a leading principal
cosine of 0.9999999999993. Its sampled E-step peaks for paired and joint work
were 349,945,060 and 222,224,044 bytes against estimates of 376,935,984 and
235,715,128. The E-step refusal under `auto` supplies the timed control below.

### Phase 4 Release verdict

**Pass on Metal.** The E-step including the bank fell from 2.233 to 0.781 s
(2.86×, 65.02% less wall time). Through insertion it fell 23.95%. The paired setup
through embedding improved 8.48% and the full process improved 3.91%.

Three interleaved pairs used 24 threads, the frozen 10,000 particles, seed 20261221
and `mlx=auto`. The control used the same Release objects with only the E-step
factory refused. Each arm retained GPU insertion and solve in all five fit records.
Map reconstruction logged CPU (`mlx=no`) on both arms. One-minute launch loads were
2.92, 2.95 and 2.91 for the CPU E-step and 2.79, 2.98 and 2.99 for Metal. No other
GPU tests ran during timing. All 12 input checksums passed after each pair.

| Wall seconds | CPU E-step runs | Metal E-step runs | CPU median | Metal median |
| --- | --- | --- | ---: | ---: |
| Plane load and preparation | 3.661, 3.587, 3.605 | 3.635, 3.642, 3.598 | 3.605 | 3.635 |
| Orientations and polar banks | 0.239, 0.237, 0.238 | 0.180, 0.175, 0.174 | 0.238 | 0.175 |
| Projection and latent solve | 2.011, 1.994, 1.995 | 0.601, 0.616, 0.594 | 1.995 | 0.601 |
| E-step and bank | 2.250, 2.231, 2.233 | 0.781, 0.790, 0.768 | 2.233 | 0.781 |
| Insertion and folds | 4.209, 4.116, 4.065 | 4.069, 4.036, 4.009 | 4.116 | 4.036 |
| E-step, bank and insertion | 6.459, 6.346, 6.299 | 4.850, 4.826, 4.777 | 6.346 | 4.826 |
| Solve including merge | 2.251, 2.109, 2.125 | 2.209, 2.169, 2.164 | 2.125 | 2.169 |
| Contrast embedding | 1.479, 1.476, 1.505 | 1.539, 1.561, 1.503 | 1.479 | 1.539 |
| Paired setup through embedding | 22.714, 22.378, 22.358 | 20.717, 20.481, 20.417 | 22.378 | 20.481 |
| State delivery | 13.394, 13.328, 13.083 | 13.945, 13.402, 13.325 | 13.328 | 13.402 |
| Full process | 48.320, 47.560, 47.490 | 46.460, 45.700, 45.630 | 47.560 | 45.700 |

Within projection and latent solve, synchronized median times were 0.215 s for
Cartesian gathering, 0.069 s for polar sampling, 0.094 s for products, 0.034 s
for the host posterior and 0.064 s for residual formation. The enclosing timers
include packing and transfers. Each run took two iterations in each of 19 PCG solves.
The largest change in reported relative residual across pairs was 3.8e-6.

All six runs matched the 10,000 labels, with separation and coverage 1 and ARI
0.5064245570504056. All four states matched by overlap. Half-map resolutions at
FSC 0.143 were 4.11, 4.16, 4.16 and 4.16 Å. The lowest unmasked shell FSC between
the matched Metal and Phase 0 CPU full maps was 0.9999998626 through Nyquist.
The minimum principal cosines by rank across Metal runs were 0.999999999999309,
0.999999999985318, 0.999999999974345, 0.999999999971311, 0.999999999965495,
0.999999999935599, 0.999999999928428, 0.999999999892776, 0.999999999867072 and
0.999999994545873.

Each Metal run logged 5,637 calls including the probe. Median device wait and
copy times for the pass were 2.537 and 0.303 s. Uploads in bytes were 1,023,948
reference terms, 1,128,000,000 particle terms, 32,212,240 variates, 3,152,219,800
volumes and 9,280,950,400 pose lists. Downloads were 354,200,000 E-step statistics,
1,589,328,000 packed sums, 199,229,440 solution volumes and 34,242,560 line sums.
**Zero** projected banks or residuals returned to the host and **zero** observation
planes were uploaded for insertion. Pose lists remain the largest transfer.

Sampled peaks during the E-step including live insertion buffers were 840,973,440
bytes paired and 550,395,464 joint against bounds of 1,331,582,768 and 1,190,361,912.
The pass peaked at 1,676,150,196 bytes against 2,777,632,128 estimated and
168,878,112,768 available. Active memory ended at zero. Cache was 4,742,854,328 bytes.

**Phase 5 skipped.** The median of the three per-run contrast embedding shares of
full process wall was 3.31%, below the 10% threshold. Embedding remains on CPU.

The replay archive is `phase4_0e5d81669/`. The qualification folder holds sources,
build caches, tests, diagnostic logs and scratch link scripts. Run the latter
from the repository with the scripts in `build/flex0/`. The injected factory
sources are beside their binaries. Use a fresh root for `run4.sh` and `speed4.sh`.
Each run includes the exact command, executable hash, log, BENCH and delivered files.
`summary4.py` reads both timing tables, six scores and three matched FSC tables.
Only `cpu1` through `cpu3` and `gpu1` through `gpu3` are timed observations.

### Phase 4 review

The archived Phase 4 measurements above predate these changes. No source or
binary in that archive was replaced.

- The E-step now checks its three-tap specialization against `KBWINSZ`,
  `KB_BETA_KB15_A2`, `OSMPL_PAD_FAC` and `TINY` before admitting the device. The
  host window uses the same rounded polynomial as the projector. FLEX evaluates
  a normalized Bessel series. Keep both rounding paths until a shared evaluator
  passes both fixtures. Four scratch factory checks independently changed the
  width, beta, padding and zero threshold. All four refused the incompatible
  shape or arithmetic. Removing the guard failed the refusal check.
- `flex_solve_system` no longer carries the diagnostic input or four output
  pointers. A tester submodule samples the device workspace after load. The
  production operation and preconditioner still own the arithmetic. The caller
  attaches a lap only while the benchmark is running. Without it the RHS, joined
  Gram and the forward, coupled and inverse operations stay lazy. Individual
  Gram slabs still finish before the next slab to preserve the scratch bound.
  PCG still fetches the line reductions needed to decide the next step.
- The projector synchronizes before resetting the process peak and before
  uploading a subsequent cube. Synchronizing only at destruction cannot correct
  a high-water mark. This guards against delayed release of command buffers.
  The existing one-cube assertion and its allowance are unchanged.
- For Phase 6 keep CPU state reconstruction in the primary fit comparison.
  State delivery took 13.402 s of 45.700 s, so a separate measurement forwarding
  `mlx` to the shared-memory weighted reconstruction is warranted. Compare the
  state maps as well as the labels. A state-delivery change cannot be credited
  to fit acceleration.

Both Release builds linked with tests. On the final CPU-only executable
(`simple_test_exec` SHA-256 `3504aaec4185bdbbccce7bec1419e53802491d568efd610dfbeba1f371a2d3cc`),
`test=flex_pca_blobs nthr=4` passed in 232.4 s. The executable hash was unchanged
afterwards. CPU `unit_numerics`, `unit_heterogeneity`, `lib_heterogeneity` and the three
FLEX device sub-suites passed. The MLX-enabled `gpu_route mlx=auto` passed 1,748
assertions on the fallback route. CUDA text checks passed for 40 kernels and 57
host cases with the expected planted failures. All 47 one-thread `mlx=no` outputs
matched the frozen reference and the 12 input checksums passed. The command
completed normally. The timing wrapper could not read the sandbox's clock rate,
so the binary and output hashes were checked separately. No timing claim relies
on this identity run.

### Metal checks after Phase 4 review

On 2026-12-22 the M2 Ultra ran the reviewed MLX Release binaries built at 09:16
on `0e5d81669` plus the unstaged changes. The source tree contained no newer source
files. The working directory for these checks was `build/flex0/review4/`.

**Strict route passed.** `simple_test_exec test=gpu_route mlx=yes` passed all
2,508 assertions in 15 groups. The solve fixture had no active lap. Its peak was
25,903,188 bytes against 31,441,168 allowed. Both owners printed device E-step
errors matching the [paired phantom](#paired-phantom), confirming that the compiled
constants passed the device guard. The exact beta guard was unchanged. If its
rounding becomes compiler-sensitive, compare the kernel coefficient β²/4 with
a documented float32 tolerance and repeat the incompatible-constant plants.

All 136 projector checks passed. The small, mirrored and two-state uploads peaked
at 51,515,144, 49,493,912 and 51,515,144 bytes respectively. The earlier excess
did not recur. This run does not establish a cause for that intermittent observation.

#### Projector transform comparison

Two scratch links used the same projector fixture. One retained the production
full FFT and Friedel averaging. The other used the FLEX four-accumulator transform
kernel with the projector's wrapped coordinates and normalization, directly
building the expanded cube. Three interleaved pairs started at one-minute loads
2.68 to 3.00. All six processes passed 22 checks each. For each size and arm,
take the median of five warm calls per process and then the median across the
three processes. The cube peak is the process-local high-water mark after the
initial standalone cube build. Model time includes the bank projection.

| Padded side | Transform | Cube ms | Model ms | Cube peak bytes | Relative RMS |
| ---: | --- | ---: | ---: | ---: | ---: |
| 176 | Full FFT and averaging | 3.072 | 3.813 | 632,442,788 | 1.293e-6 |
| 176 | FLEX DFT | 6.448 | 7.265 | 84,738,172 | 1.807e-7 |
| 324 | Full FFT and averaging | 16.506 | 40.437 | 3,754,301,980 | 1.296e-6 |
| 324 | FLEX DFT | 70.372 | 94.639 | 512,163,964 | 2.248e-7 |

Keep the current projector. The DFT improves accuracy and cuts cube peak by
about 86%, but model time increases 1.91× at 176 and 2.34× at 324. The DFT
peaks sampled across repeated model builds were 88,805,096 and 553,435,228 bytes.

#### Benchmark-off solve

The checkout sets `L_BENCH_GLOB` true at compile time. An isolated Release link
used the review build's flags and objects, recompiling the 25 production units
that read the switch with each executable use set to false. The scratch solve
device rejected any attached lap, reset MLX's peak counter before each solve
and sampled it after solution retrieval and workspace release. The probe added
no graph evaluation or synchronization. The run emitted no FLEX benchmark files.

At rank 10 and box 64, all 19 solves fit the 2,777,632,128-byte bound from
`flex_solve_fit`. Six peaked at 2,330,001,900 bytes and thirteen at
2,432,616,256 bytes, leaving at least 345,015,872 bytes. Use the lazy peak for
capacity checks. The benchmarked schedule's intermediate evaluations reduce
live memory. Keep measuring both schedules when changing the solve graph.

#### VCRNAPOL and state delivery

One shared-memory process per arm ran `flex_pca mode=single mlx=yes` with 24
threads, seed 20261221, 10,000 particles, working box 64 and native box 180.
The 12 input hashes passed before and after the trials. The one-minute loads
at launch were 2.51, 2.77 and 2.86 in table order. These observations do not
replace the interleaved Phase 6 speed block.

| Arm | State delivery | Delivery s | Process s | MLX peak during fit or solve (bytes) |
| --- | --- | ---: | ---: | ---: |
| Benchmark off, scratch | CPU | untimed | 47.12 | 2,432,616,256 (solve) |
| Review build | CPU | 13.490 | 45.94 | 1,676,150,196 (fit) |
| Forward `mlx`, scratch | Metal | 8.468 | 41.38 | 1,676,150,196 (fit) |

The lazy solves reached a peak 45% above the instrumented fit peak. The clocks
cover different schedules. One run each cannot establish a wall-time regression.
The delivery link passed `params%mlx` to `reconstruct3D` only for one part.
The reconstruction record confirms GPU insertion and the run log confirms GPU
PCG. The assembly peak reached 3,513,779,636 bytes, outside the fit scope.
Delivery took 37.2% less time and the process took 9.9% less in this pair.

All three arms matched all 10,000 Phase 0 labels and the four states in order.
Separation and coverage were 1, ARI was 0.5064245570504056 and the lowest
basis cosine exceeded 0.99999999454. Half-map FSC at 0.143 gave 4.11, 4.16,
4.16 and 4.16 Å. The minimum unmasked shell FSC through Nyquist against the
Phase 0 maps was 0.999999835. The independent fits' weights differed in states
1 and 2. Compared with the review build, the maximum absolute weight changes
were 1.31e-5 with clocks off and 4.04e-4 with GPU delivery. The largest relative
RMS differences in the full maps were 1.06e-5 and 5.11e-5 respectively.

**Fixed-weight replay.** Two fresh copies of the control project, sigma and
generation 1 partition weights ran the review build's `reconstruct3D` with
`m_estimator=flex objfun=euclid maxits_rec=2 rtol=0` and `mlx=no` or `yes`.
Both verified the same input hashes. The CPU reproduced every control map voxel.
Against that replay the four Metal maps had relative RMS errors of 5.24e-6,
1.60e-5, 5.32e-6 and 8.33e-6. Their minimum shell FSC was 0.999999912 and all
four half-map resolutions at 0.143 were unchanged.

**Phase 6 comparison design.** Hold delivery on CPU in both primary arms.
Qualify GPU delivery separately with interleaved repeats and its own memory
and fallback checks before changing the gateway. Keep the benchmark-off solve
peak beside the benchmark results. NVIDIA hardware qualification remains open.

Local evidence in `build/flex0/review4/` includes `metalcheck/gpu_route.log`,
`projector-summary.log`, `off/run.log`, `review-summary.log`, `fixed_check.log`,
per-arm commands, hashes, bench records where enabled, and FSC tables.
`evidence/` holds scratch sources and link scripts. `executables.sha` identifies
the binaries. Verify the local archive with `shasum -c SHA256SUMS` there.

## Phase 6 Release verdict

### What was compared

The M2 Ultra ran the unchanged Phase 4 review builds on 2026-12-22.
The MLX Release `simple_exec` SHA-256 was
`2ef35ffafd51cde03f8161c22ab9e3ad4dc3cd3abdc4ef5d12d8c8b30d7fd727`.
Both timing arms used this binary, one shared-memory process, the same
10,000 VCRNAPOL particles and mean, rank 10, box 180 cropped to 64, no
plane cache, and CPU delivery of the four state maps. Each run began with
fresh copies in its own directory. The only compute key that changed was
`mlx`. The CPU-only build was a separate qualification control.

```bash
export SIMPLE_SEED=20261221 SIMPLE_QSYS=local
/usr/bin/time -l simple_exec prg=flex_pca mode=single \
  projfile="$PWD/vcrnapol.simple" vol1="$PWD/truth_mean.mrc" \
  pgrp=c1 mskdiam=280 nthr=24 mlx="$key" mkdir=yes
```

### Identity and scientific verdict

The one-thread `mlx=no` run reproduced all 47 declared Phase 0 outputs byte
for byte. The first wrapper mistakenly expected missing benchmark files after
normal termination. We corrected the wrapper and rechecked the completed
outputs, executable, copied inputs and original manifest independently.

A separate `mlx=yes` run (`gpu-verdict`, launch load 2.83) took 44.55 s.
It passed against the frozen Phase 0 seed. First-coordinate separation and
coverage were both 1 (minimum 0.999). Assigned-particle ARI was 0.5064245570504056
(minimum 0.5014245570504056). The two input populations split into four states
as on the CPU. All 10,000 labels matched by overlap, with no unmatched states.
Each simulated population occupies two recovered states.

| Basis rank | Principal cosine | Basis rank | Principal cosine |
| ---: | ---: | ---: | ---: |
| 1 | 0.999999999999315 | 6 | 0.999999999935935 |
| 2 | 0.999999999985442 | 7 | 0.999999999928028 |
| 3 | 0.999999999974616 | 8 | 0.999999999893094 |
| 4 | 0.999999999971256 | 9 | 0.999999999865600 |
| 5 | 0.999999999965433 | 10 | 0.999999994547682 |

The leading cosine cleared 0.9979. The resolution column below uses each
state's two half maps. The last column compares full maps across routes by
unmasked shell FSC from shell 1 through Nyquist.

| Phase 0 → GPU state | Input population | Particles | FSC 0.143 (Å) | Minimum full-map FSC |
| --- | ---: | ---: | ---: | ---: |
| 1 → 1 | 2 | 2,856 | 4.11 | 0.999999923 |
| 2 → 2 | 2 | 2,144 | 4.16 | 0.999999867 |
| 3 → 3 | 1 | 2,689 | 4.16 | 1.000000000 |
| 4 → 4 | 1 | 2,311 | 4.16 | 1.000000000 |

### Interleaved timings

Three CPU/Metal pairs ran in that order with one-minute loads
2.97/2.73, 2.92/2.83 and 2.82/2.90. All six repeated the verdict's
labels, scores and half-map resolutions. Every GPU repeat's minimum
cross-route shell FSC exceeded 0.99999989. The separate verdict and
single-thread identity runs are excluded from timing.

| Wall time (s) | CPU median [range] | Metal median [range] | Reduction |
| --- | ---: | ---: | ---: |
| Plane load and preparation | 3.574 [3.441–3.575] | 3.581 [3.537–3.621] | −0.20% |
| E-step including bank | 2.132 [2.103–2.137] | 0.841 [0.830–0.861] | 60.54% |
| Insertion including folds | 80.111 [79.404–82.509] | 4.056 [4.040–4.077] | 94.94% |
| Coupled solve including merge | 5.761 [5.674–5.778] | 2.164 [2.138–2.165] | 62.44% |
| Contrast embedding | 1.404 [1.396–1.447] | 1.484 [1.462–1.498] | −5.66% |
| **Fit through embedding** | **101.457 [100.296–103.997]** | **20.387 [20.365–20.542]** | **79.91%** |
| CPU state delivery | 13.203 [13.132–13.292] | 12.993 [12.838–13.112] | 1.59% |
| **Whole process** | **126.66 [125.09–128.82]** | **45.05 [44.98–45.41]** | **64.43%** |

All three accelerated stages exceeded the required 30% reduction. The largest
saving came from insertion (76.05 s). The median contrast embedding share
on Metal was 3.29%, below the 10% threshold for Phase 5. CPU delivery accounts
for about 29% of process time. Its small timing difference carries no GPU credit.

These scopes overlap. For each process, `FLEX_PCA` counts paired setup,
paired iterations, paired output, merge and weighting, joint fit and output,
and contrast embedding once. Each of the four paired iterations has one
`FLEX_FIT` record for both fits and two `FLEX_MSTEP` records. The joint
iteration has one of each. The merge adds a tenth M-step record. All 19
solves ran two iterations. Insertion includes host lists, transfers and both
folds. Solve uses M-step wall after subtracting storage, accumulation,
folds and statistics rotation. The bank and posterior share the E-step.
Nested waits, copy times and thread-seconds never add to elapsed totals.
The external process clock includes startup and state delivery.

### Route, traffic and peak

The route was `CPU (mlx=no)` with zero MLX calls or `GPU (mlx=yes)` with
all three backends on the GPU in all five fit records. The delivery log
always reported `PCG COMPUTE ROUTE CPU (mlx=no)`. Per timed Metal process
there were 5,637 MLX calls including the initial probe, 5,636 in the pass.
Median wait and copy times were 2.5774 and 0.3109 s. Byte counts were
identical across timing repeats.

| Sent | Bytes | Fetched | Bytes |
| --- | ---: | --- | ---: |
| Reference terms | 1,023,948 | Packed accumulators | 1,589,328,000 |
| Particle terms | 1,128,000,000 | Solutions | 199,229,440 |
| Variates | 32,212,240 | Solve line sums | 34,242,560 |
| Volumes | 3,152,219,800 | E-step statistics | 354,200,000 |
| Poses and insertion lists | 9,280,950,400 | Projected banks | 0 |
| Insertion observation planes | 0 | Residuals | 0 |

All four GPU runs had the same peak readings in bytes. Available resident
room was 168,878,112,768. The paired E-step with insertion peaked at
840,973,440 against 1,331,582,768 and the joint one at 550,395,464 against
1,190,361,912. The insertion reservation alone was 954,646,784.
The instrumented fit peak of 1,676,150,196 stayed under the largest stage
bound of 2,777,632,128. The [benchmark-off solve](#benchmark-off-solve)
needed 2,432,616,256 bytes, leaving 12.4% of that bound. Use the latter
schedule when checking capacity. The exact-room, one-byte-short and individual
buffer tests cover all three ports. See [admission](#admission-and-insertion-review)
and the [E-step handoff](#phase-4-e-step-and-insertion-handoff) for shape limits.

### Build and test evidence

- `bash scripts/run_mlx_qualification.sh metal build/flex0/candidate` passed.
  The strict route passed 2,508 assertions in 15 groups, PCG under `auto`
  used the GPU (59 assertions) and polar matching passed 1,769 assertions.
  The insertion, solve and E-step suites passed 54, 19 and 17 checks.
  The independent references and planted faults held at the frozen bounds.
  The worst posterior displacement was 7.12e-6 standard deviations, with
  zero failures at 0.1. The maximum relative contrast error was 3.03e-7
  against 1e-3. The solver fixture peaked at 25,903,188 of 31,441,168 bytes.
- `bash scripts/run_mlx_qualification.sh cpu build/flex0/cpu` passed with
  `USE_MLX=OFF`. All 15 fast suites, the three reconstruction tests and the
  25 PCG fallback assertions passed. The first invocation lacked Ghostscript,
  causing 12 PNG assertions to fail. With local Ghostscript 10.04.0 and
  gnuplot on PATH, the unchanged library reconstruction test passed all
  5,969 assertions. No tolerances or tests changed.
- `python3 -I scripts/mlx_cuda_text.py list` enumerated 40 kernels.
  Both builds ran `check --plant` and `run --plant` successfully for
  40 kernel texts and 57 host cases, including the expected faults.

### Replay and evidence

`phase6_0e5d81669/` under the run root holds the executable, wrapper and
command lines, per-run logs, records, scores, full maps, FSC tables and
`SHA256SUMS`. All 1,526 archived files passed checksum verification.
All 12 source checksums passed before the block, after each
run and at the end. `qualification/` contains build caches, source snapshots
including untracked modules, both CPU attempts, the Metal logs and Phase 0
analysis routines. Run `python3 summary6.py` in the archive to recompute the
tables from the score and timing files. The wrapper paths are local to the
M2 Ultra. Use a fresh run root for another block.

For a checkout-only review, `build/flex0/phase6/review/` contains the command
lines, logs, BENCH records, timing tables, scores and FSC tables.
From that directory `python3 ../summary6.py` reproduced `../summary6.log`
byte for byte. The full maps remain in the run archive.

### Integration with the upstream GPU lifetime checks

After the rebase onto `eef3c5a92`, the M2 Ultra build used MLX 0.32.5.
The Phase 6 timings above remain measurements on 0.32.4. The upstream
small-share test chose the largest padded solve that fit and assumed the
projector would fit alongside its resident vectors. The full FFT required
530,313,152 bytes with 487,116,743 available. The required route stopped.

Keep the original solve, operator-retention boundary and filter checks.
For the same box, find the largest number of sharers allowed by
`projector_volume_fit` after reserving the PCG vectors. Test fallback on
the smaller share under `auto` and successful projection device admission
on the fitting share under both keys. The lifetime suite passed all 225
checks on this Mac. No production memory limit changed.

### Blackwell handoff

**Hardware execution is open.** Use a Release installation built on the NVIDIA
host with `USE_MLX=ON` and `BUILD_TESTS=ON`. From the checkout set `build` to
its absolute build directory, `data` to the portable VCRNAPOL input directory
and `runs` to a fresh directory outside it. Verify that project stack paths
resolve on that host. Record the GPU, driver, MLX version and build options.

```bash
set -euo pipefail
repo=$PWD
export SIMPLE_PATH=$(sed -n 's/^CMAKE_INSTALL_PREFIX:PATH=//p' "$build/CMakeCache.txt")
export PATH="$build/production:$SIMPLE_PATH/bin:$SIMPLE_PATH/scripts:$PATH"
export SIMPLE_QSYS=local SIMPLE_SEED=20261221
unset MLX_ENABLE_TF32
bash scripts/run_mlx_qualification.sh cuda "$build"
(cd "$data" && sha256sum -c SHA256SUMS)
mkdir "$runs"
team=$(nproc)
for key in no yes; do
  (
    mkdir "$runs/$key"
    cd "$runs/$key"
    cp "$data"/{vcrnapol.simple,truth_mean.mrc} .
    uptime > run.log
    /usr/bin/time -p simple_exec prg=flex_pca mode=single \
      projfile="$PWD/vcrnapol.simple" vol1="$PWD/truth_mean.mrc" \
      pgrp=c1 mskdiam=280 nthr="$team" mlx="$key" mkdir=yes >>run.log 2>&1
    python3 "$repo/scripts/tools/flex_truth_score.py" "$data/labels.txt" \
      1_flex_pca/flex_pca_coordinates.txt > truth.json
    python3 "$repo/scripts/tools/plot_refine3d_bench.py" 1_flex_pca > report.log
  )
done
(cd "$data" && sha256sum -c SHA256SUMS)
```

Check the CUDA backend and all three actual fit backends, then inspect the
delivery route, traffic, memory and scientific criteria above. The truth tool
scores labels. Compare merged bases and overlap-matched maps separately.
The Mac archive uses Accelerate for QR and SVD. Use equivalent double LAPACK
on Linux or score the returned files on the Mac. For a speed verdict repeat
three interleaved pairs in fresh directories and record load and team size.

Review-before-push: Review the advanced `flex_pca` MLX key (default `no`), independent
stage admission, the FLEX transform's large-box cost, the E-step's specialized
window, padding and zero threshold, held residual addressing,
public host workspace constructor, one-sided workflow margins and stock-MLX
projector correction. The latter increases GPU model build time and memory.
The reviewed Metal route passed. Check the higher lazy solve peak when sizing
the device. GPU state delivery remains experimental. NVIDIA execution remains open.
