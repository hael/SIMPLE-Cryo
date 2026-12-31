# Sizes and samplings in motion correction: the report of the run

Status, 2026-12-30: the unattended run of [the plan](motion_work_grid.md) is complete, all six phases, on the
M5 Ultra. The run committed nothing: its change is the working tree of its copy against `35efe8052`, 37 files
in Phases 0 to 4 and the pages and records of Phase 5. The run stopped twice on its quality rule and went on under
rulings; what those rulings leave to the maintainer is in section 6. This report reads without the plan; the
plan's Progress holds the detail, an entry a phase. Sections 1 to 7 are the run's; section 8 is the refit onto
master `13b81d1c0`, made in session after the run, with which the change was committed at the maintainer's word.

Paths: `R` is `/Users/hael/agent_runs/motion_work_grid`, `K` is `R/scratch/keep`. The driver's diffs are
`R/review/phase_<n>.diff`; the rulings are `R/spec/rulings.md` (R1 to R22).

## 1. What was built

A movie's side now has five sizes, chosen a side at a time by one function (`scaled_frame_sizes`,
`src/utils/math/simple_magic_boxes.f90`): the native size `N`; the padded size `P`, the smallest even product of
2, 3, 5 and 7 at or above `N`; the output size `O`, the even size nearest `P` times `scale_movies`; the work size
`W`, the smallest efficient size at or above `O`; and the micrograph `M`, the even floor of `N * O/P`. The frame
is padded with its mean on the high side inside the transform's buffers, the frames are aligned, shifted and
warped at `W`, the sums are inverted at `O` and trimmed to `M`. The first sample is the origin at every size.

The motion model is file version 2: displacements, positions and the polynomial in native pixels, with the saved
sizes. Version 1 is refused by the reader with one message and is never converted. A displacement or a position
of the model is converted in two places: `movie_stack` on hand-over (work to native, work to micrograph) and the
extractor on load. The solvers and the warp know work pixels; the model, its refit and the STAR writer native
pixels. There is one route: no key for the sizes, no second path.

The extractor has a mode behind `mov_sampling=micrograph|native` (default `micrograph`, `native` only with
`extractfrommov=yes`): particles cut on the native grid in a box of the same extent.

| List | `N` | `P` | `W` | `O` | `M` | `M` on the base |
| --- | --- | --- | --- | --- | --- | --- |
| B | 3710 x 3838 | 3750 x 3840 | 2560 x 2646 | 2552 x 2614 | 2524 x 2612 | 2526 x 2612 |
| R | 11520 x 8184 | 11520 x 8192 | 3600 x 2560 | 3588 x 2552 | 3588 x 2548 | 3588 x 2550 |
| S20, S40 | 4096 x 4096 | 4096 x 4096 | 2352 x 2352 | 2306 x 2306 | 2306 x 2306 | 2306 x 2306 |
| C (not scaled) | 1240 x 1200 | 1250 x 1200 | 1250 x 1200 | 1250 x 1200 | 1240 x 1200 | 1240 x 1200 |

## 2. What changed, phase by phase

| Phase | Diff | Kind | What |
| --- | --- | --- | --- |
| 0 | `R/review/phase_0.diff` | tests and tools | The comparison tool compares motion at common physical places and sums of two sizes on a lattice; the planted movie of the round-trip rule (362 x 238 at scale 0.72, sizes that differ on the two axes at every step) in the testers; the amplitude by shell. The baseline from six seeds, held out on two; the timing floors. No production source. |
| 1 | `phase_1.diff` | the model's file and units | `simple_motion_model.f90`: version 2, native pixels, the saved sizes, version 1 refused. The conversions in `simple_movie_stack.f90` and `simple_particle_extractor.f90`; one coordinate function for the polynomial over the native field; the STAR writer multiplies by nothing. At the base's sizes every other output equals the base's within rounding (1e-6 pixel; eight of ten micrographs the same bytes). |
| 2 | `phase_2.diff` | result-changing where `O` is not efficient | The size function and its tests; the reduction to `W`, the sums cropped to `O`; dose and B-factor weights from physical lengths; the record of a movie's sizes and transforms. Where `W = O` a warped sum takes no transform pair (R16). |
| 3 | `phase_3.diff` | result-changing where `N` is not efficient | `fft_crop_frames` pads inside its buffers; patches over the native field; the sums trimmed to `M`; the extractor pads and crops with the same kernel. S is byte for byte Phase 2's. The comparison tool corrected under R18 and R20. |
| 4 | `phase_4.diff` | a mode behind a key | `mov_sampling`; `centre_on_frames`, the one place of the extractor that makes a box's centre; the rows of native particles; `reextract` with the mode. Without the key extraction and the five lists' products are byte for byte Phase 3's. |
| 5 | `phase_5.diff`, written by the driver when the phase ends | none | The closing gates and blocks; `docs/algorithms/motion_correction.md` and `fractionate_model.md`; this report; the card port's base; the index's row. |

Policies changed with the code, in the phase that changed the contract: `AI_notes/policies/motion_correction_policy.md`
(the sizes, the conversions' table, what the two files hold, the native mode, the limitations) and
`fractionate_model_policy.md`.

## 3. The evidence on the final tree

**Gates** (`K/tools/p5_gates.sh`, `R/scratch/logs/p5_gates.out`, `p5_pixi_build.txt`). Release and Debug build
without a warning; the fast gate is 15 of 15 on each; `scripts/check_tree.sh` passes. `unit_motion` (1119
assertions), `unit_image` (1067), `unit_numerics` (3878) and `unit_stream suite=preprocessing` (65) pass on both
builds, in table order and with `SIMPLE_UNIT_ORDER=reverse`. `test=stream_preproc` validates its five simulated
movies against their truth. The whole tree builds with the maintainer's compiler (the repository's Pixi
environment, gfortran 15.3.0, 1083 Fortran sources, no warning) and passes its fast gate. Of 76 faults planted in
the Fortran tests 75 fail them, and all 11 planted under the programs' checks of Phase 4; the comparison tools'
39 planted faults each fail the tools' tests (Phase 3; the tools did not change after).

**The scientific block at seed 1, base against final** (`K/tools/p5_rules.sh`, `R/scratch/logs/p5_rules.out`,
tables `K/tables/final_*`). A list's verdict is the exit status of `within_verdict.py`, which reads the rows of
`preprocess_compare.py --within` under R13, R14, R19 and R20.

| List | Geometry and landing | `--within` | Verdict under the rulings | Thread rule, 1 against 30 | Against the Phase 3 exit run |
| --- | --- | --- | --- | --- | --- |
| B | 0 | 1 | 0: `intg_mean_edge` of both movies reported (R19) | 0 | the same bytes |
| R | 0 | 1 | 0: `intg_mean_edge` twice and `intg_norm_edge` reported (R19) | 0 | the same bytes |
| S20 | 0 | 1 | 0: `astig_cos_um` of the second movie recorded (R13, R14) | 0 | the same bytes |
| S40 | 0 | 0 | 0 | 0 | the same bytes |
| C | 0 | 0 | 0 | 0 | the same bytes |

The fields, the nearer of a list's two movies to its tolerance as value / tolerance (every field:
`K/tables/final_fields.md`). `wide` marks a tolerance the baseline's seeds made so wide that the field cannot show
a change; the patch decisions are the base's on every movie.

| Field | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| `drift_px` | 0.017 / 0.05 | 0.033 / 0.105 | 0.0003 / 0.052 | 0.0013 / 0.05 | 0.035 / 0.05 |
| `local_px` (wide) | 1.15 / 1.97 | 0.20 / 0.26 | 22.5 / 32.3 | 2.86 / 6.75 | 1.51 / 2.91 |
| `mean_um` | 0.0002 / 0.0024 | 0.0004 / 0.0018 | 0.0013 / 0.0036 | 0.0003 / 0.001 | 0.0007 / 0.0019 |
| `astig_cos_um` | 0.0018 / 0.0034 | 0.0008 / 0.0018 | 0.0047 / 0.0038, outside | 0.0026 / 0.0057 | 0.0036 / 0.0066 |
| `astig_sin_um` | 0.0005 / 0.0024 | 0.0012 / 0.0028 | 0.0075 / 0.0151 | 0.0027 / 0.0054 | 0.0005 / 0.001 |
| `ctfres`, shells | 0.93 / 1 | 0.93 / 1 | 20.5 / 40.9 (wide) | 0.93 / 29.7 (wide) | 15 / 34 (wide) |
| `ctfcc` | 0.0001 / 0.01 | 0.0005 / 0.01 | 0.0012 / 0.01 | 0.0003 / 0.012 | 0.00004 / 0.01 |
| `intg_rms` (equal sizes) | | | 0.71 / 1.43 (wide) | 0.36 / 0.75 (wide) | 0.052 / 0.142 |
| lattice, interior, worst share of a tolerance | 0.57 | 0.44 | | | |
| `intg_mean_edge` | 0.0044 / 0.0010, reported | 0.0043 / 0.0005, reported | | | |

On B and R the micron fields' tolerances hold R20's allowance (1.4 to 1.6 nm on B, 0.3 to 0.8 nm on R). On S and
C the two micrographs have one size, `intg_rms` judges and the lattice's rows are reported.

**Eight seeds a list (R17)** (`K/tables/final_seeds.md`, every value; `final_seeds.csv`). Means of the base and of
the final tree over seeds 1 to 8, with the base's deviation, for the fields of the CTF fit:

| List, movie | `mean_um` | `astig_cos_um` | `astig_sin_um` | `ctfres` | `ctfcc` |
| --- | --- | --- | --- | --- | --- |
| B 1 | 1.07303, 1.07287 (0.00016) | -0.0243, -0.0262 (0.0003) | +0.0134, +0.0132 (0.0003) | 5.16, 5.18 (0.01) | 0.1565, 0.1567 (0.0001) |
| B 2 | 0.96893, 0.96873 (0.00006) | -0.0186, -0.0192 (0.0002) | +0.0074, +0.0081 (0.0001) | 3.63, 3.65 (0.02) | 0.1712, 0.1714 (0.0002) |
| R 1 | 2.03595, 2.03553 (0.00000) | +0.0026, +0.0034 (0.0000) | -0.0185, -0.0186 (0.0000) | 3.43, 3.41 (0.00) | 0.2404, 0.2401 (0.0000) |
| R 2 | 0.87933, 0.87912 (0.00015) | +0.0264, +0.0261 (0.0002) | +0.0298, +0.0290 (0.0004) | 4.68, 4.68 (0.00) | 0.2294, 0.2297 (0.0002) |
| S20 1 | 1.35961, 1.35980 (0.00045) | -0.0035, -0.0025 (0.0007) | -0.0047, -0.0037 (0.0010) | 3.54, 3.63 (0.07) | 0.1647, 0.1647 (0.0009) |
| S20 2 | 0.94206, 0.94145 (0.00072) | +0.0012, +0.0034 (0.0015) | -0.0033, -0.0042 (0.0025) | 2.97, 2.96 (0.12) | 0.1503, 0.1525 (0.0010) |
| S40 1 | 1.35974, 1.35968 (0.00018) | -0.0009, -0.0004 (0.0005) | -0.0014, -0.0001 (0.0008) | 3.59, 3.61 (0.03) | 0.1676, 0.1671 (0.0002) |
| S40 2 | 0.94170, 0.94162 (0.00084) | +0.0029, +0.0035 (0.0011) | -0.0030, -0.0021 (0.0018) | 3.00, 2.99 (0.10) | 0.1497, 0.1520 (0.0032) |
| C 1 | 1.94167, 1.94178 (0.00032) | -0.0328, -0.0316 (0.0011) | +0.0945, +0.0943 (0.0006) | 3.40, 3.38 (0.09) | 0.0961, 0.0962 (0.0002) |
| C 2 | 2.18097, 2.18112 (0.00012) | -0.0331, -0.0329 (0.0003) | +0.0934, +0.0936 (0.0002) | 3.36, 3.37 (0.04) | 0.0942, 0.0942 (0.0001) |

A cell is the base's mean, the final tree's mean and, in parentheses, the base's deviation over its eight seeds.

**The micrograph's own pixel (R22)** (`K/tables/final_pixel.csv`). The asked sampling is the row's and the
header's. The true pixel is the native one times `N/M` on the base and `P/O` on the final tree:

| List | Asked, A | Base: pixel on x, y | Final: pixel on x, y | Final less asked, parts in 10,000 | Movie 1, mean defocus: predicted, measured, nm | Movie 1, `astig_cos`: predicted, measured | Movie 2, mean; `astig_cos` |
| --- | --- | --- | --- | --- | --- | --- | --- |
| B | 1.3 | 1.299822, 1.300394 | 1.300451, 1.300076 | +3.5, +0.6 | -0.26, -0.15 | -1.56, -1.90 | -0.23, -0.20; -1.41, -0.63 |
| R | 1.3 | 1.300334, 1.299812 | 1.300334, 1.300063 | +2.6, +0.5 | -0.39, -0.42 | +0.79, +0.77 | -0.17, -0.21; +0.34, -0.36 |
| S20 | 1.3 | 1.300205, 1.300205 | 1.300205, 1.300205 | +1.6, +1.6 | 0.00, +0.18 | 0.00, +1.08 | 0.00, -0.61; 0.00, +2.24 |
| S40 | 1.3 | 1.300205, 1.300205 | 1.300205, 1.300205 | +1.6, +1.6 | 0.00, -0.06 | 0.00, +0.50 | 0.00, -0.08; 0.00, +0.64 |
| C | 1.5 | 1.500000, 1.500000 | 1.500000, 1.500000 | +0.0, +0.0 | 0.00, +0.11 | 0.00, +1.22 | 0.00, +0.14; 0.00, +0.27 |

Measured is the change of the eight-seed means, final less base.

A pixel that changes by `e` along an axis changes the defocus fitted along it by `-2 e D`. The prediction holds
where a fit is stable between seeds (R's first movie: 0.003 nm between the base's seeds, and the shift is the
pixel's to 0.03 nm); elsewhere the fit's own spread is as large as the prediction.

**The closing timing block** (`K/tools/p5_time_block.sh`, `R/scratch/logs/p5_time_block.out`; the time rule's
verdict by `K/tools/time_table_r15.py`, `R/scratch/logs/p5_time_rule.out`; the table by
`K/tools/p5_time_closing.py`, `K/tables/time_closing.csv`). Five movies a list at `nparts=1`, seed 1, each run
under `preprocess_bench.py quiet`, in the order base, final, final, base. Seconds are means of two runs.

A cell is the base's mean of this block to the final tree's; for the peak memory, the larger of the two runs.

| List, threads | `worker_s` | `worker_s - read_s` | `crop_s` | `inverse_s` | `combined_sums_s` | `inverse_s + combined_sums_s` | Peak memory, GiB |
| --- | --- | --- | --- | --- | --- | --- | --- |
| B, 4 | 27.93 to 20.92 | 24.88 to 18.26 | 4.55 to 1.89 | 3.10 to 0.76 | 4.04 to 2.11 | 7.13 to 2.87 | 5.5 to 5.5 |
| B, 30 | 9.33 to 8.74 | 6.65 to 5.66 | 0.85 to 0.57 | 0.63 to 0.20 | 0.92 to 0.68 | 1.54 to 0.88 | 5.4 to 5.6 |
| R, 4 | 84.59 to 76.92 | 61.98 to 57.09 | 20.12 to 18.02 | 4.29 to 2.51 | 7.01 to 5.98 | 11.30 to 8.49 | 28.4 to 28.7 |
| R, 30 | 37.64 to 37.06 | 17.89 to 17.24 | 5.56 to 5.14 | 0.87 to 0.58 | 1.47 to 1.49 | 2.34 to 2.07 | 28.9 to 28.9 |
| S20, 4 | 34.96 to 30.80 | 33.64 to 29.18 | 4.55 to 3.87 | 4.90 to 1.54 | 1.48 to 1.81 | 6.38 to 3.36 | 11.7 to 14.0 |
| S20, 30 | 9.96 to 9.61 | 9.68 to 9.33 | 0.98 to 0.94 | 0.81 to 0.31 | 0.48 to 0.58 | 1.29 to 0.90 | 12.8 to 15.3 |
| S40, 4 | 19.62 to 18.76 | 19.38 to 17.25 | 2.39 to 2.08 | 2.40 to 0.73 | 0.75 to 1.05 | 3.15 to 1.77 | 6.8 to 7.4 |
| S40, 30 | 6.68 to 6.40 | 6.44 to 6.16 | 0.52 to 0.51 | 0.47 to 0.22 | 0.25 to 0.35 | 0.72 to 0.57 | 7.2 to 7.7 |
| C, 4 | 10.25 to 10.18 | 10.07 to 10.03 | 0.62 to 0.50 | 0.50 to 0.32 | 0.94 to 0.76 | 1.45 to 1.07 | 2.1 to 2.1 |
| C, 30 | 3.33 to 3.36 | 3.24 to 3.27 | 0.18 to 0.22 | 0.11 to 0.08 | 0.32 to 0.28 | 0.44 to 0.36 | 2.1 to 2.2 |

The time rule, judged as in every phase against the base's frozen runs of Phase 0 and their floors, returns 0:
every asked line is met. `inverse_s` gains at four threads on B, R, S20 and S40 (to 25, 59, 31 and 30 % of the
base's seconds); `crop_s` gains at four threads on B and R (to 42 and 90 %); `worker_s - read_s` loses on no
list at either count (gains on B, R, S20 and S40, C within its floor); `inverse_s + combined_sums_s` gains
wherever `W` differs from `O`, and `combined_sums_s` gains on C. Reported, not asked: `combined_sums_s` alone
rises on S20 and S40, the price of the sums' transform pair (R15); `crop_s` on C rises by 0.04 s at 30 threads
(0.18 to 0.22), where 1240 columns became 1250, and gains at four; the peak memory rises by 2.3 to 2.5 GiB on S20
and by 0.5 to 0.6 on S40 (section 6, item 9). The base's runs of this block are near its runs of Phase 0 but not
all within the floors (`K/tables/time_closing.md` has every run): 11 of 60 slot-quantities differ by more, most
of them on S20 at 30 threads, which is 4 % faster now (`worker_s - read_s` 10.1 to 9.7). Read against this block's
own base with the frozen floors, the 24 asked lines hold as well; the verdict is the tool's, against the frozen runs. Of
41 attempts one was refused by `quiet` and repeated (C at four threads); loads at the slots' ends were 1.6 to 6.5.

**The artifacts to look at** are in `K/read/<list>/<base|final>/`: for the two movies of the scientific block the
micrograph, the thumbnail and the CTF diagnostic of each build, with `index.txt` saying which is which and what
sizes each has.

## 4. Decisions taken under delegation

Each is recorded in the plan's Progress under its phase; the first words are the place.

- Phase 0, the comparison. Motion is compared at common physical places in nominal pixels; sums of two sizes on a
  lattice of 8 nominal pixels with an edge of 4 cells; lattice floors 0.0005, 0.006 and 0.013 with caps (guessed,
  R8). The baseline was frozen from six seeds and held out on two without a rebuild.
- Phase 0, the fixture: 362 x 238 at scale 0.72; three guessed bounds set by measurement (R8).
- Phase 1: the model's `smpd` is the micrograph's nominal sampling; the model no longer makes patch geometry; a
  row added to the file table for a fixture and a tester whose calls of the model's constructor changed.
- Phase 2: `O` is `round2even(P * scale)`; a `scale_movies` of 0.99 or more is no scaling; the extractor stays on
  the output grid; verdicts of the time rule on the means of two runs.
- Phase 3: the padding's mean is taken from the rows' zero frequencies and added in the column pass; the column
  buffer is a cache line longer than the column (R's crop was slower without it); the gradient case of the
  padding rule stands at twice the scene's deviation, not ten times; R19 is applied in the run's verdict script,
  not in the tool.
- Phase 4: a native stack's row and header hold the native sampling and box, and a particle's corner stays on the
  micrograph's grid as `c_O - B_N/2`; `reextract` with the mode reads the previous particles' pixel from the rows;
  the refusal of `osmpd` with movie frames moved to the command-line check; no `extractfrommov` input was added to
  `extract`'s UI.
- Phase 5: the generated indexes under `AI_notes/specification/` are not regenerated here (section 7).

## 5. Deviations from the plan, and why

- **Two stops, both on the quality rule (R10).** Phase 2 stopped on S20: `astig_cos_um` of the second movie,
  0.00472 um against a tolerance of 0.00376 um. The maintainer ruled (R13): recorded, not a stop. Over eight
  seeds the two builds' means differ by 1.5 of the base's deviations (R14). Phase 3 stopped on B, R and C; the
  reviewer's rulings R18 to R22 followed, each correcting a rule or the tool where it judged the padded build
  against a base it cannot equal: a frame of zero weight no longer judges the drift (R18, C); the edge of a
  padded frame is reported against a base that wraps (R19, B and R); the defocus tolerance is widened by what the
  micrograph's pixel predicts (R20, R). No source changed under them.
- **The time rule was restated (R15).** As the plan wrote it `combined_sums_s` loses on S20, S40 and C: the
  design gives a warped sum a forward transform at `W` and an inverse at `O`. It is judged with the frames'
  inverses where `W` differs from `O`, and `worker_s` without the reading of the files.
- **No transform pair where `W = O` (R16).** The plan's section 3 gave every warped sum the pair. C was expected
  to return to the base's bytes in Phase 2 and did not: its B-factor weights divide once by a length where the
  base divides twice (one rounding; the drift moves by 2e-6 pixel).
- **The centred trim's plant** could not be made before Phase 3, which trims; it fails there.
- **The phase note's letter on the padding** (the tail filled with the mean in a pre-pass) was not built: the
  pre-pass made R's crop slower than the base's.
- **The amplitude check** keeps Phase 0's unpadded sizes; the trim after the pair has no spectral check.
- **Phase 4.** `simple_fractionate_model_strategy.f90`, a row of the phase, is not changed. Two stops I added
  beyond the plan (in `reextract` without the mode and in `fractionate_model`, on stacks whose sampling is not
  their micrograph's) were withdrawn after the review: they also refused imported binned particles. R has no
  picks in this run and was not extracted.
- **Section 5 of the plan leaves `tseries` out**, yet SINGLE's time-series windows go through the same kernel and
  are padded where their size is not efficient. Not tested here.

## 6. Left open for the maintainer

1. **The rulings R14 to R22 are the reviewer's**, R13 the maintainer's. Each may be overruled; the verdicts
   before them are kept in the plan as they were found.
2. **S20's astigmatism.** The shift of about 2 nm in `astig_cos_um` of S20's second movie is real, appears with
   the work grid (Phase 2) and its cause is not known; it was not searched for (R13).
3. **Result-changing steps (R12).** The work grid moves results where `O` is not efficient and the padding where
   `N` is not; sections 3's tables put base and final side by side. The micrograph of B and R is two pixels
   smaller on one side, and its pixel is another by up to 5e-4. Picks made on the base's micrograph of B are up to
   1.2 pixels elsewhere at the far edge.
4. **Native particles outside the mode.** `reextract` without the key and `fractionate_model` read a shift of
   native particles as micrograph pixels and keep the native sampling in the stack's row; nothing stops them.
5. **Two conventions for a corner in the rows.** `reextract osmpd` writes it on its scaled grid, the native mode
   and the STAR import on the micrograph's. `reextract` with the mode and `remove_duplicate_particles` cannot tell
   them apart. A mark on the stack's row or one convention would cure it: a decision on the project's rows.
6. **No test in the tree runs `extract` or `reextract`.** The strategies' side of the mode is held by the run's
   scripts (`K/tools/p4_programs.sh`, `p4_native_check.py`) and their plants.
7. **One recorded gap in the tests:** no test holds the stack's hand-over of the movie pixel to its aligners
   (the plant `p2_movie_pixel_unit` passes).
8. **C's last bits.** Writing the B-factor weights' frequency as the base does would restore C's bytes in
   Phase 2's sense and move the last bits of the scaled lists.
9. **Memory.** The resident peak is 2.3 to 2.5 GB higher on S20 and no leak: at the retry on a halved grid the
   patches are 400 pixels wide where the base's are 384, and their row arrays no longer fit the pages the first
   search freed; the live arrays differ by 0.3 GB. The native mode holds a movie's padded frames, about 20 GB for
   R.

## 7. Not made here; the skills; the card port

**Not made in this run.** The Linux gate (the trees here are macOS, Homebrew gfortran 16.2 and Pixi's 15.3); a
build with MLX (every tree is `-DUSE_MLX=OFF`, R11); the timing on x86 (R11), with the thread rule there: the
run's notes warn that on Linux x86 `exp` comes from two libraries in a vectorised loop, and the weights are made a
row at a time for that reason; real data downstream of preprocessing (picking, 2D and 3D on particles of the padded
micrographs, and on native particles); R in the native mode; SINGLE's time series. Ghostscript and gnuplot are
not installed on this machine: the plot of the patch shifts and two `lib_reconstruction` suites did not run, on
the base either. The generated code map and indexes (`AI_notes/specification/code_base_map.md`,
`test_inventory.md`, `fortran-indexes/`) are not regenerated: they are outside the plan's table and their diff
would bury the change; run `scripts/generate_codeoverview.pl` and `scripts/tools/gen_fortran_indexes.pl` after
the merge.

**Text for the skills** (skills are not edited by a run).

`simple-main-motion`, in place of the rule that begins "Motion runs on the scaled grid":

> A side of a movie has five sizes, made by `scaled_frame_sizes` (`simple_magic_boxes`) a side at a time: native
> `N`, padded `P` (the smallest even product of 2, 3, 5 and 7 at or above `N`; padded on the high side with the
> frame's mean inside `fft_crop_frames`), output `O` (the even size nearest `P * scale_movies`), work `W` (the
> smallest efficient size at or above `O`) and micrograph `M` (the even floor of `N * O/P`). The frames are
> aligned, shifted and warped at `W`; the sums are inverted at `O` and trimmed to `M`. The first sample is the
> origin at every size: a position is `1 + (x - 1) * ratio`, a displacement times the ratio, each axis with its
> own. The solvers and the warp know work pixels; `movie_stack` converts on hand-over (`P/W` to the model, `O/W`
> to the row, the acceptance test and `bid`); the `.mmodel` (file version 2) and the STAR file hold native pixels
> and the polynomial runs over the native field; the extractor converts on load by `O/P`. No other routine
> converts. The row's `smpd` is the asked sampling; the micrograph's pixel is the native one times `P/O`. Weights
> (dose, B-factor) take the field's two lengths in Angstrom, never a size times one sampling.

In place of "below 4 scaled pixels": "below 4 pixels of the micrograph". In place of the sentence on
`FILE_VERSION`: "Version 1 holds scaled-grid pixels and is refused with a message that tells the user to repeat
motion correction; it is never converted." To the extractor's rule add:

> `centre_on_frames` is the one place that makes a box's centre: `corner + box/2` on the micrograph's grid, both
> zero-based, times the frames' pixels in a micrograph pixel; plus one for the polynomial. With
> `mov_sampling=native` (only with `extractfrommov=yes`) the frames stay at `P`, the centre is scaled by `P/O` an
> axis, its whole part places the window and the rest goes into the sub-pixel shift; the box is the even size
> nearest `box / scale` by the nominal ratio. A native stack's row holds the native sampling and box; `xpos`,
> `ypos` stay on the micrograph's grid as the centre less half the stack's box. Only `reextract` with the mode
> reads native particles rightly.

`simple-main-image`, the stack kernels: `fft_crop_frames(frames, padded, cstack)` pads to `padded` and crops to
the size of `cstack`; `crop_spectra` crops half spectra bit for bit as the reduction does; `dose_weight_stack`
and the two image kernels take `lengths`; `warp_stack_and_sum` takes the native field's extent in work pixels.
`simple-modern-fortran`'s `library_owners.md`: `find_larger_efficient_size` and `scaled_frame_sizes` in
`src/utils/math/simple_magic_boxes.f90` own efficient sizes; `find_larger_magic_box` stays the patches' and the
boxes'.

**For the card port** ([its plan](preprocess_card_port.md) has the same lines in its Progress). A movie of `n`
frames now takes, on the host:

| Size | Calls a movie | On the gallery |
| --- | --- | --- |
| `P` | `n` forward transforms of rows, of which only the columns of `W` are transformed | B 3750 x 3840, R 11520 x 8192, S 4096 x 4096, C 1250 x 1200 |
| `W` | `n` inverses (the frames, once aligned); `n` more with dose weighting; one forward a warped sum where `W` differs from `O` | B 2560 x 2646, R 3600 x 2560, S 2352 x 2352, C 1250 x 1200 |
| `O` | one inverse a sum: the plain sum, and the two warped sums where `W` differs from `O` | B 2552 x 2614, R 3588 x 2552, S 2306 x 2306, C 1250 x 1200 |

Five movies of B make 120, 250 and 15 transforms at the three sizes; R 270, 550 and 15; S20 270, 280 and 15; C
250, 500 and 5. `W` and `P` are efficient by construction; `O` is not (2306 = 2 x 1153) and is touched three
times a movie. To measure again on this code before a start: the card's forward at `P` with the mean padding in
its buffers (R's native transform was slow on the card at either size); the inverse at `W`; the sums' inverse at
`O`; and the host's seconds a step. Section 3 gives the worker, the reduction, the frames' inverse and the sums on
this code; the other rows of the card port's section 1 (input, the two searches, the CTF fits, the power spectra)
are read again from a run's records.

## 8. The refit onto master `13b81d1c0` (2026-12-30, in session, after the run)

The run's tree was cut from `35efe8052`. Ten commits reached master before the change was applied, one of them in
the same code: `6078ed04a` replaced the fit of the patch polynomial (a free offset a patch, shifts beyond four
robust sigma left out, one routine `fit_patch_poly` for the warp, the export and the model's refit). The change
was merged onto `13b81d1c0` file by file. Seven files were merged by hand: `simple_motion_model.f90`,
`simple_motion_patched.f90` and its tester, `preprocess_compare.py` and the tools' test, the policy and the page
for people. Sections 1 to 7 describe the run's own tree, and their numbers were measured with the earlier fit.

**Decided in the merge.** `6078ed04a` judges an outlier by the length of its residual in the fit's own pixels,
with a floor of 0.01 pixel. On this code the fit of the correction is in work pixels and the refit of the saved
model in native pixels, and the two axes of a padded movie have ratios of their own (B: 1.4648 and 1.4513). A
shift near the limit would then be kept by one fit and left out by the other, and the stored polynomial would
not be the refit of the stored offsets, which `preprocess_compare.py` requires to 0.001 pixel. `fit_patch_poly`
therefore takes the size of its caller's pixel in movie pixels (`movie_per_pixel`) and judges the length there:
`1/movie_pixel` from `motion_patched`, one from the model. On square unit pixels the arithmetic is that of
`6078ed04a`. `unit_motion suite=motion_patches` holds it: the fit of shifts stretched 4 by 0.25 is the fit of the
shifts themselves to 1e-12, with errors that only a judgement in the stretched pixels leaves out. With the
factor taken out of the routine, 2 of the suite's 16 checks fail.

**Run on the merged tree.** On the M5, Pixi's gfortran 15.3, Release with MLX and with tests, nothing timed: no
warning; the fast gate 15 of 15; `unit_motion` 1125 checks, `unit_image`, `unit_numerics`,
`unit_stream suite=preprocessing` 65 and `test=stream_preproc` pass; `scripts/check_tree.sh` passes; the tools'
test 33 of 33. On Linux (dell2, gfortran 15.2, Release without MLX, a build from nothing): the linker's warnings
only, and the fast gate 15 of 15. Two movies of each gallery list at seed 1 and 30 threads (`K/runs/refit_*`), read
against this report's final runs: every model is read, so the stored polynomial is the independent refit of its
offsets on the padded lists too; every patch model is accepted; the second movie of S20 and of S40 no longer
retries on a halved grid (121 patches searched where the final runs searched 157), which is what `6078ed04a`
says of S20. Where the grid is the same the local fields differ from the final runs' by 0.09 to 0.48 pixel RMS.
That is the new fit on this code; it was not compared with master's own runs.

**The skills.** The text of section 7 is in `simple-main-motion`, `simple-main-image` with its reference and the
owners' list, at the maintainer's word, with one rule more, for `fit_patch_poly`.

**Not done.** The scientific and the timing blocks were not repeated on the merged tree, and the quality rule's
baselines were made with the earlier fit. The generated indexes are still to be regenerated.
