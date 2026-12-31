# The card port of batched preprocessing

Status, 2026-12-30: planned, not ruled, nothing started. Written on `091519a5f`; read again against `fea01481d`
the same day, after [the work grid](motion_work_grid.md), the patch fit of `6078ed04a` and the CTF fit without
its evolution (`1a9586043`) reached master, and revised: section 9 says what that reading found. Base: the head
of `master` on the day of launch, recorded by the run with the commit of mlx-fortran it builds (no pinned base:
the maintainer's standing rule, a departure from the plan guide). Supersedes
[the stopped M2 plan](preprocess_on_card.md) as the plan of step 3a of
[the GPU port's order of work](gpu_port_status.md). Depends on [preprocessing in batches](preprocess_batched.md)
and on the work grid, both on master (validated on the gallery by their runs' rules; the maintainer ran
`preprocess` through the GUI on 2026-12-30 and found it in order; the x86 blocks are open). Decisions 1, 3, 4,
6, 7, 9 and 11 wait for the maintainer; decision 8 was changed on 2026-12-31 and waits with them. Decisions 12
and 13, from a reading of Warp's source (section 10), were tried on the host first, with a joint fit of the
defocus surface, by the run of [joint fits and the warp's read](../rejected/preprocess_joint_fits.md). It kept
none of the three, and the maintainer closed them on 2026-12-31 ("Drop all three", the warp keeps its bilinear
read; "lets get this one the card instead"): Phases 1 and 2 port the host's method as it is. Questions of
method are no part of this plan: the two that a reading of MotionCor3 left had
[their own plan](patch_search_after_motioncor3.md) and one host run ("Both in one run", 2026-12-31), which
took both changes out by their gates; the maintainer ruled the same day that the continuous patch search
stays. Phase 1 ports the patch search as it is: both stages on every patch, every frame a measurement.
Nothing is started.

## 1. Why

The M2 prototype lost every list to the host (2026-12-28) for three reasons its record names: large arrays went
through the API in the wrong form, full-frame transforms were repeated, and an ordered search made 6,753 to
38,020 waits a list in the motion search and 14,287 to 17,869 in the CTF fit. The host code has since been
rebuilt. The searches are fixed-shape batches in lockstep. A movie of `n` frames takes `n` forward transforms
at the padded size `P`; at the work size `W` `n` inverses, `n` more where dose weights are applied, and a
forward for each of the two warped sums; and three inverses at the output size `O` (one where `W = O`, as on
C). `P` and `W` have no factor above 7. The CTF fit scores a grid and a lattice of starts as two batches and
then runs three continuous fits. This plan moves that code's arithmetic onto the card, a chain at a time, and
keeps a chain only where it is measured faster.

**What a movie costs on the host now.** Measured 2026-12-30 in session: the checkout's Release build with MLX
at `2e9e084e0`, `mlx=no`, M5 Ultra, one worker, seed 1, seconds over the five movies of a list. Not under
`quiet` (the block's own runs followed each other, load average 1 to 10), so Phase 0 repeats it. The runs are
`look_<list>_time_s1_t<threads>` in `/Users/hael/agent_runs/motion_work_grid/scratch/keep/runs`.

At 30 threads:

| Step | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| worker | 8.39 | 40.80 | 9.13 | 8.19 | 2.86 |
| input (read, decode, gain, repair) | 3.35 | 25.98 | 2.53 | 4.12 | 0.35 |
| reduction (pad, transform at `P`, crop) and the plain sum | 0.72 | 6.77 | 1.07 | 0.56 | 0.20 |
| frames shifted and to real space | 0.24 | 0.55 | 0.34 | 0.21 | 0.09 |
| sums (warp; dose weights and the frames again on B, R and C; warp) | 0.84 | 1.58 | 0.64 | 0.35 | 0.24 |
| whole-frame search | 0.58 | 1.66 | 0.64 | 0.40 | 0.33 |
| patch search | 1.14 | 2.28 | 2.37 | 1.04 | 0.62 |
| CTF fits (grid, micrograph, patches) | 0.11 | 0.12 | 0.10 | 0.10 | 0.08 |
| the rest of the CTF step (tiles, resolution, files) | 0.41 | 0.50 | 0.39 | 0.38 | 0.17 |
| display spectra | 0.53 | 0.63 | 0.51 | 0.52 | 0.47 |
| files, thumbnail, plot, release | 0.46 | 0.72 | 0.52 | 0.50 | 0.29 |

At 4 threads, the stream's job size:

| Step | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| worker | 15.90 | 63.88 | 23.81 | 14.38 | 7.54 |
| input | 2.87 | 27.51 | 4.27 | 3.46 | 0.19 |
| reduction and the plain sum | 1.53 | 12.43 | 3.09 | 1.64 | 0.44 |
| frames shifted and to real space | 0.54 | 1.61 | 1.08 | 0.55 | 0.24 |
| sums | 1.80 | 5.02 | 1.76 | 1.08 | 0.62 |
| whole-frame search | 1.80 | 6.18 | 1.88 | 0.95 | 1.11 |
| patch search | 3.71 | 7.05 | 8.21 | 3.26 | 1.68 |
| CTF fits | 0.31 | 0.35 | 0.28 | 0.27 | 0.25 |
| the rest of the CTF step | 0.57 | 0.65 | 0.54 | 0.56 | 0.23 |
| display spectra | 2.33 | 2.39 | 2.19 | 2.17 | 2.59 |
| files, thumbnail, plot, release | 0.45 | 0.66 | 0.47 | 0.43 | 0.18 |

The two searches hold 21, 10, 33, 18 and 33 % of the worker at 30 threads and 35, 21, 42, 29 and 37 % at four.
With the frames' shift, inverses and sums: 33, 15, 44, 24 and 45 % at 30 threads, 49, 31, 54, 41 and 48 % at
four. The reduction holds 6 to 20 % and the CTF fits 0.3 to 3.3 %. Reading, the display spectra and the files
hold the rest and stay with the host (section 4). These shares are ceilings of what the port can take away,
not predictions: each chain's own measurement decides (section 6).

**What the card does at the sizes of this code.** M5 Ultra GPU, MLX 0.32.5 through the mlx-fortran the checkout
builds, warm, evaluation and synchronisation inside the clock; program and logs in
`/Users/hael/agent_runs/preprocess_card/probe`, measured 2026-12-30 before the work grid was written, at the
sizes its rule would choose. A transform does not depend on the host code, so the numbers stand; Phase 0 repeats
them. The host's column is the step's seconds of the tables above over its frames.

| Quantity, ms a frame | Host, 30 threads | Host, 4 threads | Card | Card, with the upload |
| --- | --- | --- | --- | --- |
| reduction, B, 3750 x 3840 to 2560 x 2646 | 6.0 | 12.8 | 0.5 to 1.1 (3840 x 3840 to 2520 x 2592), 0.8 to 1.3 (3750 x 3840, no crop) | 1.5 to 1.8 |
| the same, R, 11520 x 8192 to 3600 x 2560 | 25.1 | 46.0 | 36 to 40 | 40 to 43 |
| the same, S, 4096 x 4096 to 2352 x 2352 | 4.0 to 4.1 | 11.5 to 12.2 | 0.5 to 1.1 (to 2304 x 2304) | 1.3 to 2.0 |
| the same, C, 1250 x 1200 | 0.81 | 1.76 | 0.06 to 0.10 (1240 x 1200), 0.14 to 0.15 (1248 x 1200) | 0.18 to 0.20 |
| inverse at `W`, B, 2560 x 2646 | 1.9 | 4.2 | 0.27 to 0.28 | |
| the same, R, 3600 x 2560 | 1.9 | 5.6 | 0.42 to 0.48 | |
| the same, S, 2352 x 2352 | 1.2 to 1.5 | 3.8 | 0.45 to 0.76 | |
| the same, C, 1250 x 1200 | 0.34 | 0.90 | 0.10 to 0.16 (1240 and 1248 x 1200) | |
| inverse at `O`, S, 2306 x 2306 | | | 4.5 to 4.6 | |

The host's reduction holds the padding and the plain sum; its shift of a frame, apart, is 0.02 to 0.11 ms at 30
threads. The card's forward has two ranges where two forms of it were timed. Not measured on the card: 1250 x
1200, and `O` of B and R (at the nearby 2526 x 2612 and 3588 x 2550 of the earlier code 5.0 and 6.3 ms).

A round's 3,744 correlation maps of 120 x 112 invert in 4.3 ms. One small call (evaluate and fetch 180 kB) is
0.15 ms. The upload runs at 72 GB/s (shared memory). What the measurements say:

1. A call costs 0.15 ms on Metal. A movie's patch search is 111 to 238 rounds, nine in ten of them in the
   continuous stage: as calls 17 to 36 ms a movie, against 0.12 to 0.47 s of the host's search at 30 threads. A
   call a row is not affordable (24,000 to 215,000 trial points a movie).
2. Sending is free on the M5. It is unmeasured on a card with its own memory, where a movie's work spectra are
   0.3 to 2.0 GB and its native frames 0.3 to 20 GB.
3. At `W` the card inverts a frame 1.6 to 7 times faster than 30 host threads and 5 to 16 times faster than
   four. At `P` it transforms B, S and C 4 to 13 times faster than 30 threads, 2 to 4.5 times with the upload;
   R's 94 million pixels are slower on the card than on 30 threads and level with four, and the cause was not
   looked for. `O` is not efficient (2306 = 2 x 1153, 2552 = 8 x 11 x 29), costs the card about 5 ms a
   transform, and is touched three times a movie.
4. The CTF fits cost the host 17 to 23 ms a micrograph at 30 threads and 49 to 70 at four. A card has nothing
   to take there.
5. With the searches alone on the card the host still cuts and transforms the patches' windows and sends them
   a batch at a time: 18 to 31 % of the patch search's seconds.

So the two searches move first and the frames follow them in the same run: with the work spectra resident, the
windows, the shifts, the inverses, the warp and the sums stop crossing. The reduction, the three transforms at
`O` and the CTF fits stay with the host.

## 2. Contract

- **The key.** The existing `mlx`: `no` (default) is the host route with the same bytes as the base at any
  thread count and no MLX call; `yes` stops without a usable card; `auto` takes the card where there is one. No
  new key. The default stays `no` until the maintainer rules on it after real data.
- **One method.** A device kernel has one text for Metal and CUDA, on the shared header of
  `simple_gpu_kernel_text.f90`. No branch on the vendor outside that header, and no tuning for one.
- **The seam** of `mlx_backend_policy.md`: a port in host terms, a factory, the device under the class's `mlx/`
  folder, a stand-in fixture that implements the port in double. The domain modules take a port and never test
  `USE_MLX`. The route is opened once a worker process by the strategy's worker step and handed down; a movie
  opens nothing.
- **Who owns what.** The host: reading, decoding, gain, repair, the reduction to the work frames' half spectra,
  every keyed draw, the cubic track fit, the frame weights, the tests between iterations, the patch polynomial
  (`fit_patch_poly`, with its rejection of shifts) and its acceptance, every conversion between work, native and
  micrograph pixels, the `.mmodel`, the transforms at the output size, the CTF step, the files and the
  micrograph's row. The device: arithmetic on rows and frames that are already there, in work pixels, each axis
  with its own pixel.
- **What crosses.** Never a native frame. With the searches alone on the card, rows go up once a stage and
  batch; with the frames there, the work spectra go up once a movie and nothing else of that size. A call
  carries all live rows; none carries one row. A round brings back at most a handful of numbers a row (a peak,
  its four neighbours and its normaliser, or a solve's result). A movie brings back its sums at the work size;
  its frames come back only where a search stayed with the host (section 6).
- **Arithmetic.** Float32 on the card. A decision between iterations is taken in double on the host. A decision
  inside a whole-solve kernel is taken in float32 with stops at float32 floors, as the view device's is
  (`mlx_backend_policy.md`, section 10). `precision_validation_policy.md` binds every device kernel.
- **Draws.** `mlx=yes` at a seed takes the draws `mlx=no` takes at that seed: the aligner's start shifts and the
  repair's. The CTF fit draws nothing.
- **Results.** The route's products are inside the quality rule of `mlx=no` (section 6) and recover planted
  values within the bounds the host's suites assert.
- **Memory.** What a movie holds on the card fits the work share of `gpu_budget`: its spectra and its frames
  are 0.6 to 4.0 GB together on the gallery. A batch of patches is the smaller of what is left of that share
  and the host's batch bound. A movie that does not fit takes the host route, and the record says so.
- **Records.** `BENCH` carries the route, the budget, the calls, the bytes sent and fetched, the device wait and
  the MLX peak (the reader has the columns: `gpu_calls`, `gpu_wait_s`, `gpu_peak_bytes`). A step's timer stops
  after its device work has been evaluated and synchronised, so that a step's seconds hold its waits.
- **Repeats.** Two runs of `mlx=yes` at one seed give the same bytes, at any thread count.

## 3. Decisions and rulings

Each has a recommendation. "Waits" marks the ones the request did not settle or this revision changed.

1. **The run's scope (waits; recommendation changed).** Recommended: all four phases in one run, the frames
   with the searches. The reasons for a later run are gone: the work grid is in the host code, and the card's
   transforms at its sizes are measured. Alternative: Phases 0, 1 and 3, the frames a later run on Phase 1's
   numbers (the earlier recommendation).
2. **The boundary.** The host makes the work frames' half spectra; the card never transforms a native frame.
   At the padded sizes the reduction would now gain on B, S and C on the M5 and lose on R, and a card with its
   own memory pays the upload of 0.3 to 20 GB a movie: still a second path chosen by size. It is the largest
   arithmetic step left to the host, and is looked at again when R's transform is understood and the
   Blackwell's upload rate is known.
3. **The order (waits; changed).** The two searches, then the frames. The CTF fits are not ported: they cost
   the host 17 to 70 ms a micrograph. The whole-solve kernel and the float32 validation are proved on the shift
   solve instead (two parameters, a 2 x 2 system). The earlier order put the CTF fits first, when they cost
   0.13 to 0.17 s a micrograph.
4. **The continuous solves (waits for the part that touches the view kernel).** A port has two operations: `eval`
   (one round of all live rows, the host's `lm_state` deciding in double) and `solve` (the whole loop of an
   iteration's solves in one kernel call, as `pftc_view_device%solve`). `eval` is built first: it is the
   reference the tests hold `solve` against. Production takes the faster one, measured; the layouts measured are
   `eval` and `solve` with a threadgroup of 128, 256 and 1024 threads. The Levenberg-Marquardt step in kernel
   text gets one owner, `simple_gpu_kernel_text.f90`, and the view device's `SOLVE_BODY` takes it from there.
   Recommended: the view kernel moves onto the shared text in Phase 1 if its fixtures then give the same bits on
   Metal; otherwise it stays as it is, the second copy is recorded as a defect, and the run goes on.
5. **The real-space grid (ruled 2026-12-30, and done).** The maintainer: "If a user sets the downsampled
   sampling distance to 1.3 we should land as closely as possible to 1.3. However, nothing prevents us to used
   padding for the calculations to whatever size is the most efficient to use. This is important and it needs
   to be dealt with before we worry too much about mlx and the card". It is the work grid, on master as
   `be481a33d`.
6. **The keep rule (waits).** Section 6, "chain rule": a chain is kept when its seconds at the stream's job
   size (`nparts=1 nthr=4`) fall by more than 30 % on at least three of the five lists and are above the host's
   on no list, at 4 or at 30 threads, by more than the floor. Recommended: judged on movies 2 to 5 of the block,
   the first movie's seconds reported beside them, since a worker of the stream stays for many movies and a
   kernel is built once a process. Alternatives: all five movies with the first-call build inside; judged at 30
   threads only (the stopped plan's contract, the hardest point for a card); judged on movies an hour at seven
   workers of four threads. If neither search is kept the run ends after its report.
7. **Programs (waits).** `mlx` is added to `preprocess` and `motion_correct` at Developer visibility;
   `ctf_estimate` gets nothing, since none of it is ported. One worker is qualified (`nparts=1`). `nparts>1`
   runs with each part's share of the budget and is measured once, not qualified. Nothing passes the key in the
   stream: that is step 3b, after the card has an owner there.
8. **The baseline (changed 2026-12-31; waits).** Ten seeds of the base at `mlx=no` on the scientific block,
   frozen as their spread, without a held-out test. The earlier text (six seeds, tested on two more, then eight
   and two more, a second failure a stop) stopped the host run of 2026-12-31 on the unchanged base: the spread
   of six seeds failed 3 of 400 rows at the next two seeds and that of eight seeds 1 of 400. A field of the
   route outside the baseline at seed 1 is not a failure yet: both arms go to seeds 2 to 8, the means are
   compared at three of the base's deviations or the field's tolerance, and the base's own two sets of eight
   seeds (1 to 8, 9 to 16) are compared by the same rule first; where the base fails against itself the field
   judges nothing on that movie. The CTF fit draws nothing: its fields vary only through the sums the aligner's
   draws move, and a field without spread is held to the tool's floor.
9. **CUDA and Linux (waits: who runs the Blackwell).** The run is on the M5. The Linux gate of the CPU build is
   run at the hand-over. The Blackwell check (section 8, Phase 3) is the maintainer's to place; by the
   campaign's rule the flow is not closed before it.
10. **mlx-fortran.** May be changed (maintainer, 2026-12-28). The calls Phase 1 needs exist at `f3f95cd`. Phase
    2 needs the batched forward transform, checked for the isolation of its images on Metal as `mlx_irfft2` was,
    and writes the warp as a custom kernel, since mlx-fortran has no interpolation. A change the run finds
    necessary is made in a clone of mlx-fortran with that repository's tests and handed over as a patch beside
    SIMPLE's. R's slow transform is not looked into in this run.
11. **The shared GPU files (waits; new).** Other work is editing them: three commits of 2026-12-30 changed
    `scripts/mlx_cuda_text.py` (`994339c7c`, for `flex_pca`), the MLX policy (`120d96e4b`, `fea01481d`) and
    `src/main/mlx/simple_gpu_device.f90` (`fea01481d`), and rule 5 of `gpu_port_status.md` gives them to one
    campaign at a time. This run needs three of them: the shared kernel text (decision 4),
    `scripts/mlx_cuda_text.py` and, at its closing, the MLX policy. Recommended: the maintainer keeps other work
    off the kernel text until the hand-over; an edit on master to any other shared file is met when the run's
    diff is refitted, and stops nothing.

12. **The warp's reading of a frame (ruled 2026-12-31: bilinear).** Tried on the host first at the
    maintainer's word of 2026-12-30, as part B of [the host run](../rejected/preprocess_joint_fits.md). A
    prefiltered cubic spline gave the sums their amplitude back (0.86 to 0.97 of the power at 0.75 of Nyquist
    against 0.45 to 0.80), no gain in the correlation of the half sums on any list, and 9 to 31 % more seconds
    at four threads. The maintainer: "the warp keeps its bilinear read". Phase 2's kernel is held to the host's
    bilinear loop.
13. **A joint fit of the local model (ruled 2026-12-31: none).** Part A of the same run, from two starts: it
    fits noise in the model's own coefficients and lost the planted study at every noise level. The maintainer:
    "Drop all three". Phase 1 ports the search as it is, with `solve` for the patches.

Defaults taken without a question: the gallery lists, keys and blocks of the host runs; the comparison tool's
floors and caps; `mcconvention=simple`; `ctfpatch=yes`; timings only from runs `quiet` passes.

## 4. Not in this plan

- The stream (p01), picking, extraction and the extractor's frames.
- Reading, EER decoding, gain, repair and the reduction; reading ahead of the next movie.
- The CTF step, the transforms at the output size and the files.
- The display spectra (`motion_correct_mic2spec`, twice a movie: 0.10 s a movie at 30 threads and 0.45 at
  four, where the CTF fit's batched tile spectra of the same micrograph take 0.04). A host change of its own,
  and worth more at four threads than the CTF fits ever were.
- `tseries=yes`, `nframesgrp` and `motion_align_nano`.
- Any default, any new key, any change of the host's method.
- The transforms of a size or vendor the measurements show the card loses at.
- The x86 blocks of the host changes and their ledger: they are the host plans'.
- The M2 prototype's code. Nothing of it is taken up.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | tests and tools only | every rule run once on the base; the reader's new mode with planted cases |
| 1 | identical at `mlx=no`; a new route at `mlx=yes` | identity rule; precision, truth, repeat and quality rules; chain rule for the patch search and the whole-frame search apart |
| 2 | identical at `mlx=no`; route extended | the same, for the chain "frames to sums", and the patch search's chain again |
| 3 | none | everything above on the final tree; the closing block |

Every phase also passes `scripts/check_tree.sh`, the fast gate, `test=unit_motion`, `test=unit_image`,
`test=gpu_route mlx=yes` and, with a kernel added, `scripts/mlx_cuda_text.py`.

## 6. Acceptance

The lists are the first five movies in bytewise name order of B, R, S (as S20 and S40) and C, with the keys of
`preprocess_on_card.md`, "Gallery and reproducible runs" (its working grids are those of the code before the
work grid; the command lines as last run are in
`/Users/hael/agent_runs/motion_work_grid/scratch/keep/tools/run_list.sh`). The *scientific block* is the first
two movies of each list; the *timing block* is all five. The two routes are compared in one build, with the
key turned; only the identity rule compares two builds.

- **Identity rule (off state).** `preprocess_compare.py --identity <base>/2_preprocess <candidate>/2_preprocess`
  returns 0 on the scientific block at `mlx=no`, seed 1, the base built from the launch commit. The device
  columns of the candidate's `BENCH` are blank. Shown to fail once in Phase 0: one pixel changed in a copy of
  an `intg` returns 1.
- **Repeat rule.** `--identity` on two runs of `mlx=yes` at seed 1 returns 0, and `--thread-identity` on its
  runs at 4 and at 30 threads names no product but the thumbnail. On the Pixi build the base's own `_thumb.jpg`
  differs between 16 and 17 threads (FFTW's bits for the display spectrum's box, planned on the team; the host
  run's record), so it is excepted and reported. Where a difference comes from the order of a reduction the
  library chooses, the kernel takes the reduction over in a fixed order.
- **Quality rule.** `preprocess_compare.py --within baseline.json <mlx=no>/2_preprocess <mlx=yes>/2_preprocess`
  returns 0 on the scientific block at seed 1, or the fields it names pass decision 8's rule over eight seeds.
  The baseline is written by `--spread` from seeds 1 to 10 of the base (decision 8) and frozen with its hash in
  the run's scratch. A field's tolerance is the larger of the tool's floor and twice the movie's spread. A
  field marked `wide` is listed in the report with its spread.
- **Truth rule.** The device suites recover the planted values of the host's fixtures within the bounds the
  host's suites assert: `unit_motion suite=motion_alignment` and `suite=motion_patches` for the searches,
  `suite=movie_stack` for the frames. Same fixtures, same bounds, in `test=gpu_route`.
- **Precision rule.** `precision_validation_policy.md`, section 2, for each kernel. The oracle is the stand-in:
  double, from the same float32 inputs, sharing no intermediate with the device. The decisions judged: the
  argmax of a correlation map inside the search window (the first of equal ones), whether a row has energy,
  the test that chooses between a row's Hessian and its bound as curvature, the acceptance of a trial point
  (actual over predicted at least 0.25), the stops, the tests against the box, and the place the warp reads a
  frame at (the displacement is computed apart from the pixel's index, which is exact). Errors are in
  the consumer's units with a margin of 10. The stress cases: a flat row, a frame of zero weight, shifts at the
  `trs` bound, a band with DC, a patch on the padded edge, work pixels that differ between the axes, a
  displacement that reads outside the frame. Two plants a kernel fail its suite: a wrong sign in a gradient
  term and an uncompensated reduction.
- **Chain rule (keep).** A chain's seconds are read from the movies' records in `BENCH` by `preprocess_bench.py`
  on the timing block, two runs an arm, at `nparts=1` with `nthr=4` and with `nthr=30`, the device's waits and
  transfers included. The chains and their record lines: *whole-frame search*, the seven lines `global ...`;
  *patch search*, the line `patch search`; *frames to sums*, the lines `frame shift`, `frames to real space`,
  `sum for the CTF`, `dose weighting` and `weighted sum`. Which movies count is decision 6. The floor of a list
  and chain is the largest difference between two runs of one arm (measured in Phase 0 for the host, in the
  phase for the route), and never less than 2 % of the host's seconds (guessed). Kept: more than 30 % below the
  host at `nthr=4` on at least three lists (30 %: the repository's rule for a second code path), and above the
  host by more than the floor on no list at either thread count. A chain not kept is taken out of the diff with
  its tests, except what a kept chain or the view device uses; its measurement stays in the report, and the
  next phase goes on. The frames' chain is measured with what its kept neighbours need: a fetch of the frames
  where the patch search stayed with the host. A timing counts only when `preprocess_bench.py quiet` returned 0.
- **Strike rule.** Neither search kept: the run writes its report and ends. Phase 2 is not started.
- **Reported, not gated.** Worker seconds and the command's wall seconds at 30 and at 4 threads; movies an hour
  at `nparts=1 nthr=30` and at `nparts=7 nthr=4` for both arms (the second if it runs as the code is: decision
  7); calls, bytes, waits and the MLX peak a movie; `test=simulated_workflow suite=6vxx` once with `mlx=yes` and
  once with `mlx=no`, if the entry hands the key to its preprocessing as the code is (a robustness profile: one
  run shows breakage, not improvement).

Numbers and their kind: 30 % (rule); the floors (measured, Phase 0; their 2 % minimum guessed); the tool's
floors and caps (measured and ruled, host runs); the margin of 10 and the 0.25 (policy and `simple_lm_solver`);
the threadgroup sizes 128, 256, 1024 (128 is the view device's, the others guessed, to be measured); a bound
the run meets that nobody measured is set at about three times its first measurement and recorded.

## 7. Common rules and stop conditions

- No new parameter. No floor, cap or tolerance relaxed to pass. A test's expected value comes from outside the
  code under test.
- Code comments are self-contained: none names this plan, a decision, a section or another document.
- The run works in a clone, leaves everything unstaged, commits nothing and pushes nothing. Formatters on the
  Fortran files it touched and on no other.
- A file outside the table is edited only after a row for it is added to the table, with the reason.
- Device calls come from the primary thread, outside parallel regions. SIMPLE sets no environment variable.
- The host route is not restructured to suit the device: where the port needs a seam, the host's kernels are
  called through it unchanged. No routine but `movie_stack` converts between work, native and micrograph
  pixels, on the card as on the host.
- Stops: the off-state identity is lost and cannot be restored; a gate cannot run as written; the view device's
  bits change under decision 4 and the shared text cannot be withdrawn cleanly.
- Not stops: a chain that fails the chain rule or the quality rule (it is not kept); an unmeasured bound (set
  by the run); a needed change in mlx-fortran (decision 10); an edit on master to a shared GPU file (decision
  11).
- Gates no ruling may waive: the identity rule, `scripts/checks/mlx_seam.py`, `scripts/mlx_cuda_text.py`, the
  static gate and the fast gate.

## 8. Phases

- **Phase 0, baseline.** A Release build with MLX and the Pixi compiler, as the checkout's `build/` is
  configured; the commits of SIMPLE and mlx-fortran recorded. Static gate, fast gate, `test=unit_motion`,
  `test=unit_image`, `test=gpu_route mlx=yes`, each twice. One scratch project a list. The baseline: seeds 1 to
  10 (decision 8). The timing block twice at 30 and at 4 threads under `quiet`; the chains' seconds
  and floors, a movie at a time. `preprocess_bench.py` gets a mode that reads two runs an arm and applies the
  chain rule, with planted cases in `scripts/tests/test_preprocess_bench.py` (a chain 31 % faster passes, 29 %
  fails, one list slower than its floor fails, a run `quiet` refused is refused). The identity rule on base
  against base, and on the changed pixel. The chain rule on two pairs of host runs, which keeps nothing. The
  probe of section 1 repeated at the sizes the base's records give, and its table renewed.
  Exit: every rule of section 6 that reads products or seconds has run once on unchanged code with its status
  recorded; the baseline and the floors are frozen with their hashes.

- **Phase 1, the searches on the card.** The port `motion_align_device` follows `motion_align_batch`: `load` (a
  stage's rows: for the whole frames the band's components of the work spectra, for the patches those of a
  batch's window spectra, once; the bands, the weights and the search window with them), `discrete` (an
  iteration of every patch that is not done: rows shifted on the map's grid, references summed with the
  weights of that moment, the maps' spectra, the maps inverted, of each row the peak inside the window, its
  four neighbours and its normaliser back; the parabola stays in double on the host), `eval` (a round: the
  cost, the gradient, the Hessian and its bound of every live row at its trial point), `solve` (an iteration's
  solves whole: at most 24 trial points a row inside the box), `kill`. `motion_align_batch` takes the port for the whole frames and
  for the patches. The windows are still cut and transformed by the host in this phase. The start shifts, the
  track fit, the weights, the tests between iterations and the best iteration kept stay on the host. `mlx` on
  `preprocess` and `motion_correct`; the strategies open the route and build the device.
  Exit: identity rule; precision and truth rules for `discrete`, `eval` and `solve`; quality rule; the chain
  rule for "patch search" and for "whole-frame search" apart, with `eval` and `solve` both measured; the
  alignment's counts in `BENCH` (iterations, rounds, rows on the bound) beside the host's; the view device's
  suites unchanged.

- **Phase 2, the frames on the card.** The port `movie_frames_device` follows `movie_stack` from the reduction
  on: `load` (the work spectra, once a movie), the weighted sum of the spectra (the plain sum, and the two
  sums of a movie without an accepted patch model), `shift` (every frame by minus its shift), the frames in
  real space (the `n` inverses at `W`, which stay on the card), the dose weights (the host's `gg_dose_weights`,
  applied on the card) and the frames again, `warp_sum` (a custom kernel with the host's reading of a frame,
  bilinear (decision 12), and its clamp at the edge; the polynomial and the weights come from the host; one call a sum), `kill`. The patch
  search then cuts and transforms its windows on the card, from the frames that are there, and the whole-frame
  search takes its rows from the spectra that are there. A sum comes back at the work size, and the host crops
  it and inverts it at `O` as it does now. Before the windows' transforms are trusted, the batched forward
  transform is checked for the isolation of its images on Metal.
  Exit: as Phase 1, with the chain rule for "frames to sums" and for the patch search again; the bytes that
  cross a movie in `BENCH`.

- **Phase 3, closing.** The final tree through every gate of section 5; the identity and quality rules; the
  timing block for both arms; the reported items. The records: a section for the two devices and their stops
  in `mlx_backend_policy.md`, the route in `motion_correction_policy.md`, row 3a of `gpu_port_status.md`, the
  bench guide, the regenerated maps, a proposal for the skill `simple-main-motion` (not edited without
  approval), and the report `preprocess_card_port_report.md`. For the hand-over, outside the
  run: the Linux gate of the CPU build, and the Blackwell check (the device suites of `test=gpu_route`, the
  scientific block under the quality rule, the timing block for both arms, the upload rate and the call's
  floor, which section 1 could not measure).
  Exit: the report says for each chain kept or not, with its numbers, and what is unverified.

### File table

| File | What | Phases |
| --- | --- | --- |
| `scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py`, `docs/guides/preprocess_bench.md` | the chain rule's reader and its planted cases | 0 |
| `src/main/motion/simple_motion_align_device.f90`, `src/main/motion/simple_motion_align_device_factory.f90` (new) | port and factory | 1 |
| `src/main/motion/mlx/simple_motion_align_device_mlx.f90` (new) | device | 1 |
| `src/main/motion/simple_motion_align_device_tester.f90`, `src/main/commanders/test/simple_test_motion_align_device_fixture.f90` (new) | suites and stand-in | 1 |
| `src/main/motion/simple_motion_align_batch_tester.f90`, `simple_motion_patched_tester.f90`, `src/main/commanders/test/simple_test_motion_fixture.f90` | the planted movies, shared with the device suites | 1, 2 |
| `src/main/motion/simple_motion_align_batch.f90`, `simple_motion_patched.f90`, `simple_movie_stack.f90`, `simple_motion_correct_iter.f90` | take and hand down the ports; `BENCH` | 1, 2 |
| `src/main/mlx/mlx/simple_gpu_kernel_text.f90`, `src/main/pftc/mlx/simple_pftc_view_device_mlx.f90` | the shared solver step (decision 4) | 1 |
| `src/main/strategies/parallelization/simple_preprocess_strategy.f90`, `simple_motion_correct_strategy.f90` | open the route, build the devices | 1, 2 |
| `src/main/ui/simple/simple_ui_preproc.f90`, `src/main/ui/simple_ui_visibility_tester.f90` | `mlx` on the two programs | 1 |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90` | the suites under `test=gpu_route` | 1, 2 |
| `src/main/motion/simple_movie_frames_device.f90`, `src/main/motion/simple_movie_frames_device_factory.f90` (new) | port and factory | 2 |
| `src/main/motion/mlx/simple_movie_frames_device_mlx.f90` (new) | device, with the warp's kernel | 2 |
| `src/main/motion/simple_movie_frames_device_tester.f90`, `src/main/commanders/test/simple_test_movie_frames_device_fixture.f90` (new) | suites and stand-in | 2 |
| `src/main/motion/simple_movie_stack_tester.f90` | the planted movie, shared with the device suite | 2 |
| `scripts/mlx_cuda_text.py` | the new kernels' CUDA reading, if it lists kernels by name | 1, 2 |
| `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/motion_correction_policy.md` | the route's contracts | 3 |
| `AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md`, `preprocess_card_port_report.md` (new) | status, index, report | 3 |

No CTest entry is added: the suites join `test=gpu_route`. The class folders' `mlx/` files are found by the rule
`src/CMakeLists.txt` already has.

## 9. The reading against the code of 2026-12-30

Made in session on `fea01481d`, at the maintainer's word ("a careful look over with this new version of the
code"). The plan as it was before is in `7e68d604a`.

What still holds, looked up in the source: every file the table names exists, but the ones marked new; the
tool's four modes and what their exit status means (`--identity` no longer asks for one thread); `quiet`; the
reader's device columns; `test=gpu_route` (it stops without `mlx=yes` or `auto`); the suites of the truth rule;
`scripts/checks/mlx_seam.py` and `scripts/mlx_cuda_text.py`; the view device's `solve` and `SOLVE_BODY` with
128 threads a group; the acceptance ratio 0.25; the policy sections cited; mlx-fortran at `f3f95cd`. The
aligner is as Phase 1 describes it: two stages in lockstep, a discrete one on correlation maps and a continuous
one of solves in rounds inside outer iterations, with the track fit, the weights and the tests between them.

What no longer held, and is corrected above:

1. The CTF fit has no evolution and draws nothing. The phase that ported it described five rounds of an
   evolution, and its precision rule judged the evolution's choice of a trial.
2. The CTF fits cost a seventh of what section 1 gave them, 0.3 to 3.3 % of a worker. Porting them first has
   lost its reason (decision 3).
3. Section 1's tables were of the code before the work grid: other sizes, other counts of transforms, and a
   conclusion (the card's transforms gain nothing) that was true of the scaled sizes of that code only.
4. The frames were left to a later run because the host had no efficient sizes. It has them (decision 1).
5. The keep rule put the first-call kernel build inside chains that are 0.07 to 0.5 s a movie at 30 threads
   and 0.2 to 1.6 s at four (decision 6).
6. The chain rule named the whole-frame search's seconds by a word that is no single line of the record: it is
   seven lines, and the reader has no column for them yet (Phase 0 adds the mode).
7. The plan forbade any other campaign on the shared GPU files and made it a stop. One is editing them now
   (decision 11).
8. The owner's list did not say who converts pixels. On this code only `movie_stack` does, an axis at a time.
9. The stress cases had none of what stopped the work grid's run: a frame of zero weight, the padded edge,
   pixels that differ between the axes.

Found beside the plan: the display spectra cost 0.45 s a movie at four threads, 4 to 34 % of a worker (section
4). The transforms at `O` are the one inefficient size left; a movie has three. Not measured in this reading: anything on the card (the probe's numbers are the morning's), a quiet
machine, CUDA.

## 10. Warp, read for what to take

Read 2026-12-30 in session at the maintainer's word, in `/Users/hael/src/warp` at `5df21a7`: `ProcessShift`,
`ProcessCTF`, `ExportMovie`, the loader, the EER renderer and their kernels. Nothing of it was run.

What Warp does that this code does not:

1. **One fit of the motion model to all patches.** The band's Fourier components of every patch and frame are
   made once and stay on the card. The unknowns are the nodes of two spline grids, a track in time and a
   coarse grid over the field and time; a round sends every patch's shifts and gets a cost and a gradient a
   patch and frame back, and the host's optimiser moves the nodes. The band widens over three or four
   passes. There is no search a patch, no fit afterwards, no rejection of shifts and no acceptance test: a
   weak patch is held by its neighbours through the model. This code searches each patch alone (111 to 238
   rounds a movie), then fits the polynomial, rejects shifts and accepts or drops the model.
2. **The warp reads a frame with a prefiltered cubic spline.** This code reads bilinearly. Estimated from the
   polynomial models of the 25 gallery movies of section 1 (the fraction of a work pixel each frame is read
   at, over a 9 x 9 grid of positions, through the transfer of linear interpolation; not measured on images):
   the warped sums keep 82 to 93 % of their amplitude at half the Nyquist frequency, 63 to 86 % at three
   quarters and 43 to 81 % at Nyquist. Noise is damped with the signal, but each frame by its own amount, so some
   signal to noise goes too: by the same estimate 1 % of its power at half the Nyquist frequency, 4 to 12 % at
   three quarters and 8 to 30 % at nine tenths, of which a cubic spline read would keep all but 0 to 2 % and 4
   to 16 %. The envelope the CTF fit, the dose weights and every B-factor downstream see changes as well.
   Particles taken from the movie (`extractfrommov=yes`) do not pass through the warp. Measured on images by
   [the host run](../rejected/preprocess_joint_fits.md): the amplitude's loss is as estimated, and the half
   sums' correlation did not rise under the spline (decision 12).
3. **EER frames are made on the card from electron positions.** The positions go up, are spread on a grid
   about twice the output size with a compact kernel, and one transform with the kernel divided out gives
   the output. The 4x sub-pixel positions are used without a 16K image. This code renders at 4K on the host
   and loses them (or pays four times the transform at 8K).
4. **Frames go up in their file type.** An 8-bit frame is a quarter of the bytes of its float form; the gain
   and the defects are applied on the card. On the M5 the upload is free; on a card with its own memory it
   bears on decision 2 for detectors such as R's.
5. **The next movie is read while the card works on this one.** Several parts sharing a card give this code
   the same overlap; one worker alone does not have it.
6. **CTF** (read in full on the maintainer's question the same evening: `ProcessCTF`, `CtfFitEngine`,
   `CtfSpectrumFit`, `CtfPowerSpectrum`, the comments of `CtfFit.cu`, `CtfSignal` and `CtfFitDiagnostics`).
   None of it concerns the port, since the CTF fits stay on the host.
   - *Spectra.* From the frames, not from the corrected sum: frames are averaged in groups of about
     3 electrons/Å², aligned by Fourier shifts with the model's track at the centre of the field, and the
     groups' periodograms are added. Patches have a Hann window and overlap by half; a patch's periodogram is
     kept as bins of 24 sectors by the radial shells, each with its mean q², q⁴ and astigmatism terms. This
     code tiles the `forctf` sum, which is aligned locally and added coherently: with an accepted patch model
     the groups would lose ring contrast against it; with a rejected one they would keep rings the local blur
     takes. Not measured.
   - *Model.* The power is a background plus an envelope times ½ − ½ cos 2γ, both cubic splines in frequency
     with a knot every 0.025 Å⁻¹, solved linearly for every trial CTF, with robust weights renewed in up to
     seven passes: the fit weighs a frequency by the rings it finds there. This code removes a box-mean
     background first and correlates with |CTF| over a fixed band (30 to 5 Å by default).
   - *Search.* One radial spectrum pooled over all patches, a grid of defoci (and twelve phases when the phase
     is fitted), the four best distinct starts refined together. This code's search is as thorough (200
     defoci, six bins, a lattice of 1026 astigmatism starts) and uses the same two astigmatism components.
   - *The field.* After a fit shared by all patches, the unknowns are the nodes of a defocus grid over the
     field (about 5 a side per 4000 Å at 30 electrons/Å² or more) with one astigmatism, phase and thickness
     for the micrograph, fitted to all patches' spectra at once. This code fitted two defoci a patch on their
     own, at the micrograph's angle and phase, and regressed a 10-term polynomial on each: the same contrast
     as in item 1, and each patch had its own size of astigmatism. Ruled 2026-12-31 ("We should not be
     fitting astigmatism individually for each CTF patch"): a patch fits its mean defocus alone, and one
     polynomial of the mean carries the micrograph's astigmatism. The change was kept as Part 0 of
     [the host run](patch_search_after_motioncor3.md) that came before this one.
   - *Thickness.* The rings are multiplied by sinc(πλq²t) for a slab of thickness t, which the fit estimates.
     The first zero is at q = 1/√(λt): inside a band that ends at 5 Å only for ice thicker than about 1000 Å
     (200 kV) to 1270 Å (300 kV).
   - *A score for rings.* The fit's correlation against the best correlations at defoci far from it, as a
     robust z-score: a micrograph without rings scores like its decoys. This code's `ctfres` covers most of it.

What this code does that Warp does not: efficient transform sizes (Warp bins to any even size), analytic
gradients and curvature in double where it decides (Warp differences the cost in float32), a reference that
leaves the row out, and draws that are keyed.

## Progress

(one entry a phase, written by the run)

- 2026-12-30, the reading against `fea01481d` (section 9). The timing block of section 1: five movies a list at
  30 and at 4 threads, the checkout's build at `2e9e084e0`, `mlx=no`, seed 1, every run status 0, all patch
  models accepted, 180 to 1,020 patches searched a list. Rounds a list of five movies, discrete and continuous:
  B 50 and 600, R 85 and 1,104, S20 60 and 720, S40 50 and 598, C 43 and 510. The discrete stage holds half to
  two thirds of the whole-frame search at 30 threads and three fifths to four fifths at four.
- 2026-12-30, the base after the work grid's run (its report, section 7). On the gallery: B `P` 3750 x 3840,
  `W` 2560 x 2646, `O` 2552 x 2614, micrograph 2524 x 2612; R 11520 x 8192, 3600 x 2560, 3588 x 2552, 3588 x
  2548; S 4096 x 4096, 2352 x 2352, 2306 x 2306; C 1250 x 1200 at all three, micrograph 1240 x 1200. The frame
  is padded with its mean on the high side inside the transform's buffers, and of its rows at `P` only the
  columns of `W` are transformed. The model and the STAR file are in native pixels (file version 2), the patches
  lie over the native field in work pixels, and the two searches work on rows as before.
- 2026-12-30, before any run: the probe of section 1, in session, on the M5. Not a route: transforms, an upload
  and a call's floor through mlx-fortran, a few seconds of the card. A card with its own memory and CUDA were not
  measured.
- 2026-12-31, the host run of decisions 12 and 13 ([its record](../rejected/preprocess_joint_fits.md)), stopped
  by the maintainer in its fourth phase with nothing kept. For this plan: the search and the bilinear read are
  ported as they are; decision 8 and the quality, repeat and stop rules were rewritten for what stopped that
  run (a held-out test of a seed spread; the thumbnail between 16 and 17 threads). The base's seconds under
  `quiet` at `d20a54a3e`, five movies, a worker without reading: at four threads B 12.0, R 42.2, S20 20.9, S40
  12.7, C 4.8; at thirty 5.3, 18.2, 8.1, 5.2, 2.2. Timed runs were refused while macOS's `mediaanalysisd` held
  more than a core. Left on the M5 in `~/agent_runs/preprocess_joint_fits/scratch/keep`: the run tools as last
  used, the verdict scripts with their planted cases (paired comparison, quality over seeds, thread), and the
  ten-seed baseline of that base.
