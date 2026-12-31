# The card port of batched preprocessing

Status, 2026-12-30: planned, not ruled, nothing started. Written on `091519a5f`. Base: the head of `master` on
the day of launch, recorded by the run with the commit of mlx-fortran it builds (no pinned base: the
maintainer's standing rule, a departure from the plan guide). Supersedes [the stopped M2 plan](preprocess_on_card.md)
as the plan of step 3a of [the GPU port's order of work](gpu_port_status.md). Depends on
[preprocessing in batches](preprocess_batched.md) (validated: yes on the gallery, by its thread, truth and
quality rules; its x86 block and a downstream run on real data are open). Starts from
[the work grid](motion_work_grid.md), which went first (2026-12-30, the maintainer: "it needs to be dealt with
before we worry too much about mlx and the card") and was carried out by an unattended run the same day
([its report](motion_work_grid_report.md); committed the same day at the maintainer's word); the host's and the
card's measurements of section 1 are redone on that code before a start (Progress, below). Decisions 1, 4, 6, 7 and 9 wait for the maintainer.

## 1. Why

The M2 prototype lost every list to the host (2026-12-28) for three reasons its record names: large arrays went
through the API in the wrong form, full-frame transforms were repeated, and an ordered search made 6,753 to
38,020 waits a list in the motion search and 14,287 to 17,869 in the CTF fit. The host code has since been
rebuilt as fixed-shape batches searched in lockstep: the ordered search is gone, and a movie takes one
full-frame transform a frame at its own size and two at the scaled size. This plan moves that code's arithmetic
onto the card, a chain at a time, and keeps a chain only where it is measured faster.

**What a movie costs on the host now** (measured: block `tb5` of the host run, M5 Ultra, one worker, 30 threads,
seconds over five movies; `/Users/hael/agent_runs/preprocess_batched/scratch/keep/tables/time_tb5.md`):

| Step | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| worker | 9.12 | 38.83 | 10.34 | 8.59 | 3.33 |
| input (read, decode, gain, repair) | 2.93 | 23.57 | 2.01 | 2.89 | 0.19 |
| transform and crop | 0.82 | 5.85 | 1.00 | 0.56 | 0.18 |
| frames to real space | 0.62 | 0.86 | 0.84 | 0.48 | 0.11 |
| sums (plain, dose weights, weighted) | 0.90 | 1.50 | 0.52 | 0.30 | 0.32 |
| whole-frame search | 0.65 | 1.64 | 0.39 | 0.30 | 0.20 |
| patch search | 0.90 | 2.27 | 3.02 | 1.54 | 0.62 |
| CTF fits (micrograph and patches) | 0.75 | 0.85 | 0.73 | 0.83 | 0.64 |
| power spectra | 0.53 | 0.66 | 0.56 | 0.62 | 0.49 |

The profile is flat. The two searches and the CTF fits together hold 25, 12, 40, 31 and 44 % of the worker's
seconds; with the frames' transforms and sums 42, 18, 53, 40 and 57 %. Reading and the reduction hold the rest
and stay with the host (section 4). These shares are ceilings of what the port can take away at 30 threads, not
predictions: each chain's own measurement decides (section 6).

**What the card does at these sizes** (measured 2026-12-30 in this session: M5 Ultra GPU, MLX 0.32.5 through the
mlx-fortran the checkout builds, warm, evaluation and synchronisation inside the clock; program and logs in
`/Users/hael/agent_runs/preprocess_card/probe`):

| Quantity | Host, 30 threads | Card, sizes as they are | Card, a smooth size near |
| --- | --- | --- | --- |
| transform and crop, ms a frame, B 3710 x 3838 | 6.8 | 6.3 (7.1 with the upload) | 0.5 to 0.8 at 3840 x 3840 |
| the same, R 11520 x 8184 | 21.7 | 40 (45) | 36 at 11520 x 8192 |
| the same, S 4096 x 4096 | 3.7 | 0.55 (1.4) | |
| the same, C 1240 x 1200 | 0.74 | 0.064 (0.18) | |
| inverse at the scaled size, ms a frame, B 2526 x 2612 | 5.2 | 5.0 | 0.50 at 2520 x 2592 |
| the same, R 3588 x 2550 | 3.2 | 6.3 | 0.42 at 3600 x 2560 |
| the same, S 2306 x 2306 | 3.1 | 4.5 | 0.40 at 2304 x 2304 |
| the same, C 1240 x 1200 | 0.46 | 0.11 | |
| inverse of a round's 3,744 maps of 120 x 112 | | 4.3 ms | |
| one small call: evaluate and fetch 180 kB | | 0.15 ms | |
| upload | | 72 GB/s (shared memory) | |

On one host thread the inverse takes 54 ms at 2306 x 2306 against 12 ms at 2304 x 2304, 58 against 15 at B's
size and 44 against 22 at R's. What the measurements say:

1. A call costs 0.15 ms on Metal. A movie's patch search is 94 to 231 rounds (host run, report section 6), so
   rounds are affordable as calls, 14 to 35 ms a movie; a call a row (3,744 to 11,016 rows) is not.
2. Sending is free on the M5. It is unmeasured on a card with its own memory, where a movie's scaled spectra are
   0.3 to 2.0 GB and its native frames 0.3 to 20 GB.
3. The card's transforms are no faster than 30 host threads at the gallery's sizes, and slower on R. The size
   meant is the downscaled frame's, which is the micrograph's: `round2even` of the native size times
   `scale_movies`, with large prime factors (2306 = 2 x 1153). At a size with the factors 2, 3, 5 and 7 the
   card is 10 to 15 times faster and one host thread 2 to 4.6 times. The patches are not concerned: their size
   comes from `find_larger_magic_box`, and a round's maps invert in the 4.3 ms above. R's native transform is
   slow on the card at either size; the cause was not looked for.

So the work that is arithmetic on rows moves first: the CTF fits and the two searches. The frame-count
transforms stay with the host in this plan's first run; the host gives them efficient sizes before it starts
(decision 5).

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
- **Who owns what.** The host: reading, decoding, gain, repair, the reduction to the scaled half spectra, every
  keyed draw, the cubic track fit, the frame weights, the tests between iterations, the patch polynomial and its
  acceptance, the `.mmodel`, the files and the micrograph's row. The device: arithmetic on rows that are already
  there.
- **What crosses.** Never a native frame. Rows go up once a stage and batch. A call carries all live rows; none
  carries one row. A round brings back at most a handful of numbers a row (a 3 x 3 peak neighbourhood, a solve's
  result); nothing as large as a row comes back before the stage ends.
- **Arithmetic.** Float32 on the card. A decision between iterations is taken in double on the host. A decision
  inside a whole-solve kernel is taken in float32 with stops at float32 floors, as the view device's is
  (`mlx_backend_policy.md`, section 10). `precision_validation_policy.md` binds every device kernel.
- **Draws.** `mlx=yes` at a seed takes the draws `mlx=no` takes at that seed.
- **Results.** The route's products are inside the quality rule of `mlx=no` (section 6) and recover planted
  values within the bounds the host's suites assert.
- **Memory.** What a movie holds on the card fits the work share of `gpu_budget`; a batch is the smaller of that
  share and the host's batch bound.
- **Records.** `BENCH` carries the route, the budget, the calls, the bytes sent and fetched, the device wait and
  the MLX peak (the reader has the columns: `gpu_calls`, `gpu_wait_s`, `gpu_peak_bytes`). A step's timer stops
  after its device work has been evaluated and synchronised, so that a step's seconds hold its waits.
- **Repeats.** Two runs of `mlx=yes` at one seed give the same bytes, at any thread count.

## 3. Decisions and rulings

Each has a recommendation. "Waits" marks the ones the request did not settle.

1. **The run's scope (waits).** Recommended: Phases 0, 1, 2 and 4. Phase 3 (the frames on the card) is a later
   run, started on Phase 2's numbers. Alternative: all phases in one run, since the work grid is in the host
   code by then.
2. **The boundary.** The host makes the scaled half spectra; the card never transforms a native frame.
   Measured: only S and C gain from the reduction on the M5 (2.6 and 4 times with the upload), B gains nothing
   and R loses, and a card with its own memory pays the upload of 0.3 to 20 GB a movie. A reduction on the card
   for some detectors and vendors would be a second path chosen by size.
3. **The order.** The CTF fits first, then the two searches. The CTF fit sends 6 MB a micrograph, needs no
   frame, is 9 calls, and proves the whole-solve kernel and the float32 validation on the simplest cost. The
   searches reuse both.
4. **The continuous solves (waits for the part that touches the view kernel).** A port has two operations: `eval`
   (one round of all live rows, the host's `lm_state` deciding in double) and `solve` (a solve's whole loop in
   one kernel call, as `pftc_view_device%solve`). `eval` is built first: it is the reference the tests hold
   `solve` against. Production takes the faster one a chain, measured; the layouts measured are `eval` and
   `solve` with a threadgroup of 128, 256 and 1024 threads. The Levenberg-Marquardt step in kernel text gets one
   owner, `simple_gpu_kernel_text.f90`, and the view device's `SOLVE_BODY` takes it from there. Recommended: the
   view kernel moves onto the shared text in Phase 1 if its fixtures then give the same bits on Metal;
   otherwise it stays as it is, the second copy is recorded as a defect, and the run goes on.
5. **The real-space grid (ruled 2026-12-30: first, and elsewhere).** The maintainer: "If a user sets the
   downsampled sampling distance to 1.3 we should land as closely as possible to 1.3. However, nothing prevents
   us to used padding for the calculations to whatever size is the most efficient to use. This is important
   and it needs to be dealt with before we worry too much about mlx and the card". The design is
   [the work grid](motion_work_grid.md): the native frame padded to an efficient size, the frames' real-space
   work on an efficient size, the micrograph on the asked sampling. At its sizes the card inverts a frame of B, R and S in 0.27 to 0.45 ms against 4.5 to
   6.3 ms at today's.
6. **The keep rule (waits).** Section 6, "chain rule": a chain is kept when its seconds at the stream's job
   size (`nparts=1 nthr=4`) fall by more than 30 % on at least three of the five lists and are above the host's
   on no list, at 4 or at 30 threads, by more than the floor. Alternatives: judged at 30 threads only (the
   stopped plan's contract, the hardest point for a card); judged on movies an hour at seven workers of four
   threads. Two chains not kept end the run after its report.
7. **Programs (waits).** `mlx` is added to `preprocess`, `ctf_estimate` and `motion_correct` at Developer
   visibility. One worker is qualified (`nparts=1`). `nparts>1` runs with each part's share of the budget and is
   measured once, not qualified. Nothing passes the key in the stream: that is step 3b, after the card has an
   owner there.
8. **The baseline.** Six seeds of the base at `mlx=no` on the scientific block, as ruled for the host run
   (2026-12-29, Hans: "Six-seed baseline"). It is tested on two held-out seeds before it is frozen; if the
   unchanged base fails it there, the baseline is made from eight seeds and tested on two more, and a second
   failure is a stop.
9. **CUDA and Linux (waits: who runs the Blackwell).** The run is on the M5. The Linux gate of the CPU build is
   run at the hand-over. The Blackwell check (section 8, Phase 4) is the maintainer's to place; by the
   campaign's rule the flow is not closed before it.
10. **mlx-fortran.** May be changed (maintainer, 2026-12-28). None is foreseen for Phases 1 and 2: the calls
    they need exist at `f3f95cd`. A change the run finds necessary is made in a clone of mlx-fortran with that
    repository's tests and handed over as a patch beside SIMPLE's.

Defaults taken without a question: the gallery lists, keys and blocks of the host run; its floors and caps
(they are in `preprocess_compare.py`); `mcconvention=simple`; `ctfpatch=yes`; timings only from runs `quiet`
passes.

## 4. Not in this plan

- The stream (p01), picking, extraction and the extractor's frames.
- Reading, EER decoding, gain, repair and the reduction; reading ahead of the next movie.
- `tseries=yes`, `nframesgrp` and `motion_align_nano`.
- Any default, any new key, any change of the host's method: the work grid is its own change, before this one.
- The transforms of a size or vendor the measurements show the card loses at.
- The x86 block of the host change and its ledger: they are the host plan's.
- The M2 prototype's code. Nothing of it is taken up.
- The shared GPU files have one campaign at a time (`gpu_port_status.md`, rule 5): no other run edits
  `simple_gpu_kernel_text.f90`, `scripts/mlx_cuda_text.py` or the MLX policy while this one runs.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | tests and tools only | every rule run once on the base; the reader's new mode with planted cases |
| 1 | identical at `mlx=no`; a new route at `mlx=yes` | identity rule; precision, truth, repeat and quality rules; chain rule for the CTF fits |
| 2 | the same | the same, for the patch search and the whole-frame search apart |
| 3 | identical at `mlx=no`; route extended | as Phase 1, for the chain "frames to sums" |
| 4 | none | everything above on the final tree; the closing block |

Every phase also passes `scripts/check_tree.sh`, the fast gate, `test=unit_motion`, `test=unit_image`,
`test=gpu_route` and, with a kernel added, `scripts/mlx_cuda_text.py`.

## 6. Acceptance

The lists are the first five movies in bytewise name order of B, R, S (as S20 and S40) and C, with the keys of
`preprocess_on_card.md`, "Gallery and reproducible runs". The *scientific block* is the first two movies of
each list; the *timing block* is all five. The two routes are compared in one build, with the key turned;
only the identity rule compares two builds.

- **Identity rule (off state).** `preprocess_compare.py --identity <base>/2_preprocess <candidate>/2_preprocess`
  returns 0 on the scientific block at `mlx=no`, seed 1, the base built from the launch commit. The device
  columns of the candidate's `BENCH` are blank. Shown to fail once in Phase 0: one pixel changed in a copy of
  an `intg` returns 1.
- **Repeat rule.** `--identity` on two runs of `mlx=yes` at seed 1 returns 0, and `--thread-identity` on its
  runs at 4 and at 30 threads returns 0. Where a difference comes from the order of a reduction the library
  chooses, the kernel takes the reduction over in a fixed order.
- **Quality rule.** `preprocess_compare.py --within baseline.json <mlx=no>/2_preprocess <mlx=yes>/2_preprocess`
  returns 0 on the scientific block at seed 1. The baseline is written by `--spread` from seeds 1 to 6 of the
  base (decision 8) and frozen with its hash in the run's scratch. Floors and caps are the tool's (measured and
  ruled in the host run). A field marked `wide` is listed in the report with its spread.
- **Truth rule.** The device suites recover the planted values of the host's fixtures within the bounds the
  host's suites assert: `unit_image suite=ctf_fit` for the CTF fits, `unit_motion suite=motion_alignment` and
  `suite=motion_patches` for the searches. Same fixtures, same bounds, in `test=gpu_route`.
- **Precision rule.** `precision_validation_policy.md`, section 2, for each kernel. The oracle is the stand-in:
  double, from the same float32 inputs, sharing no intermediate with the device. The decisions judged: the
  evolution's selection of a trial, the acceptance of a trial point (actual over predicted at least 0.25), the
  stops, the argmax of a correlation map, the tests against the box. Errors are in the consumer's units with a
  margin of 10. The stress cases: a spectrum of high signal (a small 1 - cc), defocus at both limits,
  astigmatism at the tolerance, phase at 0 and near pi, a flat row, shifts at the `trs` bound, a band with DC.
  Two plants a kernel fail its suite: a wrong sign in a gradient term and an uncompensated reduction.
- **Chain rule (keep).** A chain's seconds are read from `BENCH` by `preprocess_bench.py` on the timing block,
  two runs an arm, at `nparts=1` with `nthr=4` and with `nthr=30`, the device's waits, transfers and first-call
  kernel build included. The chains are `ctf_estimate: refinement` with `patch refinement`, `patch_search_s`,
  and the two `global` searches. The floor of a list and chain is the largest difference between two runs of
  one arm (measured in Phase 0 for the host, in the phase for the route), and never less than 2 % of the
  host's seconds (guessed). Kept: more than 30 % below the host at `nthr=4` on at least three lists (30 %: the
  repository's rule for a second code path), and above the host by more than the floor on no list at either
  thread count. A chain not kept is taken out of the diff with its tests, except what a kept chain or the view
  device uses; its measurement stays in the report, and the next phase goes on. A timing counts only when
  `preprocess_bench.py quiet` returned 0.
- **Strike rule.** Two chains not kept: the run writes its report and ends. Phase 3 is not started.
- **Reported, not gated.** Worker seconds and the command's wall seconds at 30 and at 4 threads; movies an hour
  at `nparts=1 nthr=30` and at `nparts=7 nthr=4` for both arms (the second if it runs as the code is: decision
  7); calls, bytes, waits and the MLX peak a movie; `test=simulated_workflow suite=6vxx` once with `mlx=yes` and
  once with `mlx=no`, if the entry hands the key to its preprocessing as the code is (a robustness profile: one
  run shows breakage, not improvement).

Numbers and their kind: 30 % (rule); the floors (measured, Phase 0; their 2 % minimum guessed); the tool's
floors and caps (measured and ruled, host run); the margin of 10 and the 0.25 (policy); the threadgroup sizes
128, 256, 1024 (128 is the view device's, the others guessed, to be measured); a bound the run meets that nobody
measured is set at about three times its first measurement and recorded.

## 7. Common rules and stop conditions

- No new parameter. No floor, cap or tolerance relaxed to pass. A test's expected value comes from outside the
  code under test.
- Code comments are self-contained: none names this plan, a decision, a section or another document.
- The run works in a clone, leaves everything unstaged, commits nothing and pushes nothing. Formatters on the
  Fortran files it touched and on no other.
- A file outside the table is edited only after a row for it is added to the table, with the reason.
- Device calls come from the primary thread, outside parallel regions. SIMPLE sets no environment variable.
- The host route is not restructured to suit the device: where the port needs a seam, the host's kernels are
  called through it unchanged.
- Stops: the off-state identity is lost and cannot be restored; a gate cannot run as written; the view device's
  bits change under decision 4 and the shared text cannot be withdrawn cleanly; decision 8's second failure;
  another campaign is found editing the shared GPU files.
- Not stops: a chain that fails the chain rule or the quality rule (it is not kept); an unmeasured bound (set
  by the run); a needed change in mlx-fortran (decision 10).
- Gates no ruling may waive: the identity rule, `scripts/checks/mlx_seam.py`, `scripts/mlx_cuda_text.py`, the
  static gate and the fast gate.

## 8. Phases

- **Phase 0, baseline.** A Release build with MLX and the Pixi compiler, as the checkout's `build/` is
  configured; the commits of SIMPLE and mlx-fortran recorded. Static gate, fast gate, `test=unit_motion`,
  `test=unit_image`, `test=gpu_route`, each twice. One scratch project a list. The baseline: seeds 1 to 6,
  tested on seeds 7 and 8. The timing block twice at 30 and at 4 threads under `quiet`; the chains' seconds and
  floors. `preprocess_bench.py` gets a mode that reads two runs an arm and applies the chain rule, with planted
  cases in `scripts/tests/test_preprocess_bench.py` (a chain 31 % faster passes, 29 % fails, one list slower
  than its floor fails, a run `quiet` refused is refused). The identity rule on base against base, and on the
  changed pixel. The chain rule on two pairs of host runs, which keeps nothing. The probe of section 1 repeated
  and its table renewed.
  Exit: every rule of section 6 that reads products or seconds has run once on unchanged code with its status
  recorded; the baseline and the floors are frozen with their hashes.

- **Phase 1, the CTF fits on the card.** The port `ctf_fit_device`: `load` (the mask's tables and the rows: the
  micrograph's spectrum, then the patches'), `score` (a round's trial vectors of all bins, costs back), `eval`,
  `solve`, `describe`, `kill`. A micrograph is about 9 calls: five rounds of the evolution with the draws on
  the host, the six bins' continuous fits, the patches' load and fits. The tiles, the mean spectrum, the 1D
  grid, the resolution estimate, the polynomial and the document stay on the host; `forctf` still arrives as a
  file. The Levenberg-Marquardt step's kernel text (decision 4). `ctf_estimate_fit` takes the port in `evolve`,
  `fit_rows` and `fit_patches`; the strategies open the route and build the device; `mlx` on `preprocess` and
  `ctf_estimate`.
  Exit: identity rule; precision and truth rules for `score`, `eval` and `solve`; quality rule; the chain rule
  for "CTF fits" (the refinement and the patch refinement), with `eval` and `solve` both measured; the view
  device's suites unchanged.

- **Phase 2, the searches on the card.** The port `motion_align_device`: `load` (a batch's cropped window
  spectra, once; the rows of the discrete and of the continuous stage are taken from them on the card),
  `discrete` (an iteration: rows shifted, references summed, correlation spectra, the maps inverted, the 3 x 3
  neighbourhood of each row's peak back; the parabola stays in double on the host), `eval`, `solve`, `kill`.
  `motion_align_batch` takes the port for the whole frames and for the patches. The windows are still gathered
  and transformed by the host. The start shifts, the track fit, the weights and the tests between iterations
  stay on the host. `mlx` on `motion_correct`.
  Exit: as Phase 1, with the chain rule for "patch search" and for "whole-frame search" apart; the alignment's
  counts in `BENCH` (iterations, rounds, rows on the bound) reported beside the host's.

- **Phase 3, the frames on the card (a later run: decision 1).** On the work grid the host has by then: the
  spectra resident from the reduction on; the shift, the inverses, the dose weights, the window gather and
  transforms, the warp (a custom kernel: mlx-fortran has no interpolation), the sums and their crop to the
  output grid on the card; two micrographs come back. Before it the batched forward transform is checked for
  the isolation of its images on Metal, as `mlx_irfft2` was. Not designed further here.

- **Phase 4, closing.** The final tree through every gate of section 5; the identity and quality rules; the
  timing block for both arms; the reported items. The records: a section for the two devices and their stops
  in `mlx_backend_policy.md`, the route in `motion_correction_policy.md`, row 3a of `gpu_port_status.md`, the
  bench guide, the regenerated maps, proposals for the skills `simple-main-motion` and `simple-main-ctf` (not
  edited without approval), and the report `preprocess_card_port_report.md`. For the hand-over, outside the
  run: the Linux gate of the CPU build, and the Blackwell check (the device suites of `test=gpu_route`, the
  scientific block under the quality rule, the timing block for both arms, the upload rate and the call's
  floor, which section 1 could not measure).
  Exit: the report says for each chain kept or not, with its numbers, and what is unverified.

### File table

| File | What | Phases |
| --- | --- | --- |
| `scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py`, `docs/guides/preprocess_bench.md` | the chain rule's reader and its planted cases | 0 |
| `src/main/ctf/simple_ctf_fit_device.f90`, `src/main/ctf/simple_ctf_fit_device_factory.f90` (new) | port and factory | 1 |
| `src/main/ctf/mlx/simple_ctf_fit_device_mlx.f90` (new) | device | 1 |
| `src/main/ctf/simple_ctf_fit_device_tester.f90`, `src/main/commanders/test/simple_test_ctf_fit_device_fixture.f90` (new) | suites and stand-in | 1 |
| `src/main/ctf/simple_ctf_estimate_fit_tester.f90`, `src/main/commanders/test/simple_test_ctf_fit_fixture.f90` (new) | the planted micrograph, shared with the device suite | 1 |
| `src/main/ctf/simple_ctf_estimate_fit.f90`, `src/main/ctf/simple_ctf_estimate_iter.f90` | take and hand down the port; `BENCH` | 1 |
| `src/main/mlx/mlx/simple_gpu_kernel_text.f90`, `src/main/pftc/mlx/simple_pftc_view_device_mlx.f90` | the shared solver step (decision 4) | 1 |
| `src/main/strategies/parallelization/simple_preprocess_strategy.f90`, `simple_ctf_estimate_strategy.f90`, `simple_motion_correct_strategy.f90` | open the route, build the devices | 1, 2 |
| `src/main/ui/simple/simple_ui_preproc.f90`, `src/main/ui/simple_ui_visibility_tester.f90` | `mlx` on the three programs | 1, 2 |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90` | the suites under `test=gpu_route` | 1, 2 |
| `src/main/motion/simple_motion_align_device.f90`, `src/main/motion/simple_motion_align_device_factory.f90` (new) | port and factory | 2 |
| `src/main/motion/mlx/simple_motion_align_device_mlx.f90` (new) | device | 2 |
| `src/main/motion/simple_motion_align_device_tester.f90`, `src/main/commanders/test/simple_test_motion_align_device_fixture.f90` (new) | suites and stand-in | 2 |
| `src/main/motion/simple_motion_align_batch_tester.f90`, `simple_motion_patched_tester.f90`, `src/main/commanders/test/simple_test_motion_fixture.f90` | the planted movies, shared with the device suite | 2 |
| `src/main/motion/simple_motion_align_batch.f90`, `simple_motion_patched.f90`, `simple_movie_stack.f90`, `simple_motion_correct_iter.f90` | take and hand down the port; `BENCH` | 2 |
| `scripts/mlx_cuda_text.py` | the new kernels' CUDA reading, if it lists kernels by name | 1, 2 |
| `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/motion_correction_policy.md` | the route's contracts | 4 |
| `AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md`, `preprocess_card_port_report.md` (new) | status, index, report | 4 |

No CTest entry is added: the suites join `test=gpu_route`. The class folders' `mlx/` files are found by the rule
`src/CMakeLists.txt` already has.

## Progress

(one entry a phase, written by the run)

- 2026-12-30, the base after the work grid's run (its report, section 7). Section 1's tables are of the code
  before it. A movie of `n` frames now takes `n` forward transforms at the padded size `P` (rows at `P`, of which
  only the columns of the work size `W` are transformed; the frame is padded with its mean on the high side
  inside the buffers), `n` inverses at `W` for the aligned frames and `n` more with dose weighting, one forward
  at `W` a warped sum where `W` differs from the output size `O`, and one inverse at `O` a sum (three a movie;
  one where `W = O`). On the gallery: B `P` 3750 x 3840, `W` 2560 x 2646, `O` 2552 x 2614, micrograph 2524 x
  2612; R 11520 x 8192, 3600 x 2560, 3588 x 2552, 3588 x 2548; S 4096 x 4096, 2352 x 2352, 2306 x 2306; C 1250 x
  1200 at all three, micrograph 1240 x 1200. `P` and `W` are efficient by construction; `O` is not (2306 = 2 x
  1153) and is touched three times a movie. The model and the STAR file are in native pixels (file version 2),
  the patches lie over the native field in work pixels, and the two searches work on rows as before. To measure
  again on this code before a start: the host's seconds a step (the work grid's closing block gives the worker,
  the reduction, the frames' inverse and the sums; the other rows of section 1's table are read again from a
  run's records); the card's forward at `P` with the padding in its buffers, R's above all, which was slow on the
  card at either size; its inverse at `W`; the sums' inverse at `O`.
- 2026-12-30, before any run: the probe of section 1, in session, on the M5. Not a route: transforms, an upload
  and a call's floor through mlx-fortran, a few seconds of the card. A card with its own memory and CUDA were not
  measured.
