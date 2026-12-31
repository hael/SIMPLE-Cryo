# Joint fits and the warp's read: three host changes before the card port

Status, 2026-12-31: planned, not launched. Base: `fea01481d` (the code was read at that commit; a run follows the
head at its launch and records it). Supersedes: none. Settles decisions 12 and 13 of `preprocess_card_port.md`.
Depends on: the batched host code and the work grid (validated: yes, on `origin/master`). Every decision
is ruled. Revised on 2026-12-31 for the maintainer's review of the plan: what the joint fits minimise, what
they may move, and how a part is judged changed. The maintainer accepted the revised measures and margins the
same day. The launch waits for the maintainer's word.

Three changes of method on the host, each kept or taken out on its own rule, in one unattended run on the M5:

- **A, the joint motion fit.** The patches' polynomial is fitted to all patches and frames at once.
- **B, the warp's read.** The warped sums read a frame with an interpolating cubic spline, not bilinearly.
- **C, the joint defocus fit.** The defocus polynomial is fitted to all patches' spectra at once.

They come from a reading of Warp's source (`preprocess_card_port.md`, section 10). The maintainer ruled the
scope on 2026-12-30: A and B as "one short run ahead of the card port", then C "for the same reason we consider
it for the motion. Nothing else" of Warp's CTF estimation.

## 1. Why

Measured on the gallery with the head's Release build, `mlx=no`, seed 1, 30 threads, the first five movies of
each list (runs `look_<list>_time_s1_t30` under `K/runs`, `K = /Users/hael/agent_runs/motion_work_grid/scratch/keep`):

| List | Patch grid | Rows (patch x frame), five movies | Discrete maps a row | Continuous trials a row | Continuous rounds | Rows of patches that ended on the bound of iterations |
| --- | --- | --- | --- | --- | --- | --- |
| B | 12 x 13 | 18,720 | 4.8 | 15.9 | 600 | 15,720 (84 %) |
| R | 17 x 12 | 55,080 | 4.0 | 8.3 | 1,104 | 14,580 (26 %) |
| S20 | 11 x 11 | 34,614 | 9.1 | 22.0 | 720 | 32,994 (95 %) |
| S40 | 11 x 11 | 16,335 | 7.2 | 18.8 | 598 | 14,553 (89 %) |
| C | 6 x 6 | 9,000 | 4.4 | 9.2 | 510 | 2,350 (26 %) |

- **A.** A patch is searched alone: every frame of it has its own shift, 48 to 108 unknowns a patch, and the
  18-term polynomial is fitted to the shifts afterwards. On three lists of five, most patches end their
  continuous stage on its bound of iterations and not on its test (the correlation no longer rising and the
  track moving by less than a tenth of a pixel). That suggests, and does not prove, that a patch and frame
  alone hold too little signal for their shift to settle. The model that is kept has 36 unknowns a movie.
  Fitting those 36 to all rows pools the signal the search lacks. It also turns 100 to 220 rounds a movie
  over the rows still live into a few rounds over all rows, each returning a cost, a gradient and a curvature
  a row: the call the card plan already has (`eval`), without a solve of its own on the card.
- **B.** `warp_stack_and_sum` reads bilinearly. Estimated from the 25 models of those runs, along x, through
  the transfer of each interpolator at the fraction of a work pixel every frame is read at (not measured on
  images; `interp_table.py` of the session, to be repeated in Phase 0):

  | Of the Nyquist frequency | 0.5 | 0.75 | 0.9 |
  | --- | --- | --- | --- |
  | Amplitude the sum keeps, bilinear | 0.82 to 0.93 | 0.63 to 0.86 | 0.51 to 0.82 |
  | Amplitude, cubic spline | 0.99 to 1.00 | 0.88 to 0.97 | 0.70 to 0.92 |
  | Signal to noise kept (power), bilinear | 0.99 | 0.88 to 0.96 | 0.70 to 0.92 |
  | Signal to noise (power), cubic spline | 1.00 | 0.98 to 1.00 | 0.84 to 0.96 |

  At 1.3 Å a pixel (B, R and S) 0.75 of Nyquist is 3.5 Å. The frames are damped by different amounts, so the
  loss is not an envelope alone: up to 12 % of the signal to noise in power at 3.5 Å. (The card plan's section
  10 said "at most about 13 % in amplitude at Nyquist"; these figures replace that estimate.)
- **C.** A patch fits its two defoci alone and a 10-term polynomial is regressed on each defocus. The lists
  have 20 (B), 28 (R), 16 (S) and 4 (C) patches for those 10 terms, so the regression passes on most of the
  patches' noise. On C's four patches the ten terms can take any four values: nothing is pooled there by the
  polynomial, and a gain on C can only come from the held astigmatism or the start. Every patch also has its
  own size of astigmatism. No patch fit ended on its bound of rounds on the 25 micrographs: the fits
  converge; how noisy they are is not known and is the first thing Phase 0 measures.

## 2. Contract

What no part changes: the whole-frame alignment, the discrete stage of the patch search, the 18-term
polynomial, the `.mmodel` (layout and version 2), the STAR file, the extractor, the micrograph's own CTF fit
(`srch`, `fit`: `dfx`, `dfy`, `angast`, `phshift`, `ctfres`, `icefrac` of the row), the `ctfdoc`'s layout, the
keyed draws, and that a movie has the same bits for any team. No part adds a key (decision 2): a part that is
kept replaces today's path, and a part that is not kept is taken out of the tree with its tests.

### A, the joint motion fit

The displacement of frame `t` in patch `p` is `d_pt = J_pt c`: `c` the model's 36 coefficients, `J_pt` the
2 x 36 matrix of `fit_patch_poly`'s basis at the patch's centre, about the fixed frame.

- **Start.** Every batch of patches finishes its discrete stage first. `fit_patch_poly` on all its shifts
  then gives `c`; in the other arm of decision 10 today's whole search does.
- **Outer iteration.** Every row is shifted by `J_pt c`; the patches' references less the row, and the
  normalisers, are built as today, with the frames' weights in the references as today.
- **Inner solve.** One `lm_state` for the movie, with references, normalisers and weights frozen. A trial
  evaluates `solver_terms` of every row at `J_pt (c_trial - c_outer)`, and
  `F = sum f_pt`, `g = sum J_pt' g_pt`, `C = sum J_pt' C_pt J_pt`.
  Every row has the same weight (decision 11). The sums are made in double, in the rows' order, over all
  batches, before the solver decides anything: one coefficient vector and one solve a movie, whatever the
  batches and the team. The references are not built again inside a solve, so the gradient is the frozen
  cost's own.
- **After a solve.** The references are built again and the mean correlation of all rows with them is the
  movie's score. The best iteration under that score is kept.
- **What may move.** `c` moves only in the directions the patch grid determines, those `fit_patch_poly` keeps
  for its own fit (decision 12).
- **Working set.** The continuous band's rows of all patches are held from the end of the discrete stage, so
  no window is cut and no transform made in a trial. Estimated at a tenth of a batch's arrays (8 bytes a
  component, a few thousand components a row; a hypothesis Phase 0 tests by printing it); the bytes go into
  the record, and the peak memory before and after is reported. R's movies are at least two batches today
  (221 continuous rounds a movie, above the 144 one batch can count); the other lists may be one.
- **What goes**, where decision 10 allows it: the patches' use of `align_continuous` and the fit of the
  polynomial to its shifts. The whole frame keeps `align_continuous`.
- **Stored offsets (decision 4).** The model's values at the patches' centres, in single precision. The
  extractor and the export do not read the coefficients: they fit the stored offsets again
  (`refit_polynomial`), so the offsets are part of the result. Their meaning changes from measured to fitted
  shifts, without a change of layout, and with it the meaning of `bid` (the RMS of the offsets, then of the
  fitted field) and of the comparison tool's `raw_patch_px` and export residual, which stop being evidence of
  the fit's quality.
- **Acceptance (decision 3).** `r_pt = d_pt(discrete) - J_pt c - b_p`, with `b_p` the patch's free offset as
  `fit_patch_poly` takes it: the mean of the difference over the patch's kept frames, the frames kept by that
  routine's rejection with the coefficients held at `c`. `gofx` and `gofy` are the RMS of `r` on an axis over
  all frames and patches, in the micrograph's pixels.

### B, the warp's read

An interpolating cubic spline. A frame's samples become spline coefficients by the recursive prefilter in
real space with mirrored borders, and a read takes 16 taps with the same mirror; a position outside the frame
is clamped to its border as today. A read at a whole position returns the frame's sample there, at the
borders and corners too. No prefilter on the spectra: it would be periodic, and the read is not (decision 13).

A set of real frames is prefiltered once, after its last reader of samples: the plain frames after the patch
search, and the frames made again from the dose-weighted spectra. Where no dose weights are asked the second
sum reads the first set as it is. The stack records which of the two its frames hold, and a reader of the
wrong kind stops. One read, no second routine.

### C, the joint defocus fit

`fit_patches` keeps its rows (the Gaussian mixtures of tiles), a patch's range and the micrograph's fit.

- **Unknowns.** The ten coefficients of the mean defocus, as `c = c0 + V z`: `c0` the start (the micrograph's
  flat surface, or in the other arm of decision 10 the surface regressed on the patches' own fits) and `V`
  the directions the patch centres determine, from the singular values of the ten terms at the centres above
  a stated tolerance. Only `z` is solved for, so the change of the surface has no part the patches cannot
  see. The solver's diagonal damping alone would not give that. Rank by the review's exact calculation, to
  be asserted in the tester: 4 on 2 x 2 and on 1 x 4 patches, 8 on 3 x 3, 10 from 4 x 4.
- **A patch's point.** Its mean from the surface, and the micrograph's half difference along the micrograph's
  angle (decision 5), given to `rows_terms` as a held coordinate and not differentiated. Today a fit of one
  coordinate would set it to zero.
- **Cost.** The sum of the patches' costs as today's; the astigmatism's penalty is then a constant. Every
  comparison between methods uses the raw correlation, never the penalised cost.
- **Solve.** `lm_state` on `z`, a round being `rows_terms` on all patches; a trial that takes a patch out of
  its range is refused.
- **Document.** The two polynomials as today (the surface plus and minus the half difference) and the
  surface's values at the patches.

## 3. Decisions and rulings

1. (2026-12-30, the maintainer) Scope: A and B in one run ahead of the card port; C added; nothing else from
   Warp's CTF estimation (no thickness, frame groups, fitted envelope or ring score).
2. (2026-12-30, the maintainer: as recommended) **No key.** None of the three gets a key; kept means replaced.
   A second path for one computation needs a measured gain above 30 %, and none is claimed.
3. (2026-12-30, the maintainer: as recommended; defined 2026-12-31 after the review) **The patch model's
   acceptance under A.** `gofx` and `gofy` become the residual of the discrete stage's shifts about the joint
   model, a patch's free offset taken out as section 2 defines it, an axis, in the micrograph's pixels, with
   today's thresholds (4, and 5 for `first` and `relion`), retry and fall-back. Phase 0 measures a proxy, the
   discrete shifts about the polynomial regressed on them, beside today's values. Not taken: accepting when
   the model's mean correlation is above that of no local model, which changes what a user reads in `gofx`.
4. (default) The model's stored offsets are its values at the patches' centres. The extractor refits them, so
   the alternative, storing the measured shifts, would give the extractor another model than the micrograph.
5. (2026-12-30, the maintainer: as recommended) **One astigmatism in C.** One mean-defocus surface, the
   micrograph's half difference and angle held, 10 unknowns. Not taken: a surface for each defocus, 20
   unknowns, today's freedom. The held astigmatism and the direct fit of the surface are two sources of
   regularisation: an arm with the patches fitted alone at the held half difference tells them apart
   (section 6, reported).
6. (default) C's rows are today's mixtures at today's patch centres, so that the two fits differ in nothing
   else. Tiles as rows are a later question.
7. (2026-12-30, the maintainer: as recommended) **What B may cost.** The cubic read costs time by
   construction (estimated at 0.05 to 0.3 s a movie at four threads; a hypothesis the timing block tests).
   `worker_s - read_s` may lose at most 5 % at four threads and 3 % at thirty on any list (guessed); beyond
   that B's keep decision is the maintainer's at hand-over, with the numbers, and not a stop.
8. (2026-12-30, the maintainer: as recommended; its measures revised after the review and accepted by the
   maintainer on 2026-12-31, with the four margins of section 6) **Keep rules.** As ruled: A is kept when it
   loses nowhere (it is wanted for the port); B when the tester's amplitudes and the gallery's ring
   correlation hold; C only when it is better on the gallery, since nothing but its own gain speaks for it.
   Revised: the table of section 5 says by which measures. The fit's own cost on the data it fitted judges
   no part (today's patch fits have more freedom and win it by fitting noise); a loss is a deterioration
   beyond a margin stated before the data; C's gain is counted over movies and has a least size, not as four
   lists of five.
9. (default) The M5, unattended, in a clone of the head; no commit; the Linux gate on dell2 and the
   maintainer's own read through the GUI come at hand-over.
10. (2026-12-31, the maintainer: "I just want the run to evaluate whether it is useful since the patch-based
    implementation is already in-place. I am not married to the idea, but if it gives gains I want them.")
    **What the joint fits start from.** The run builds each joint stage on top of today's patch fits first,
    where nothing is removed and the start is today's model, then from the cheap start (the discrete stage's
    polynomial; the micrograph's flat surface), and compares the two ends (section 6). The patches' start is
    kept where it is better in a judged measure and worse in none; the cheap start otherwise, and the patches'
    continuous fits then go. Either way the report says what the kept start costs: with the patches' start
    the solve of a row stays in the card port and the host's search grows by the joint rounds (reported, and
    not held against A); for C about 10 ms a micrograph. What to expect, as a hypothesis: in a direction the
    data hold weakly the end stays near its start, so a start regressed on noisy patches keeps their noise
    there; in a direction the data hold well, and within one basin, the start changes the rounds and not the
    end.
11. (default, 2026-12-31) Rows enter A's cost with equal weights: the cost is the sum of the rows'
    normalised correlations, as a patch's score is today. A row with little signal has a flat cost and moves
    the solve little by itself. The frames' weights keep their one role, in the references. The report gives
    the rows' curvature by frame so that another weighting can be judged later.
12. (default, 2026-12-31) Both joint fits move only in the directions their patch grid determines (section 2).
13. (default, 2026-12-31) B's spline has mirrored borders and a prefilter in real space, once a set of
    frames. Not taken: the prefilter on the spectra with the dose weights, which costs nothing and is
    periodic.

Defaults taken without a question: the note's and the run's name `preprocess_joint_fits`; the phases' order
B, A, C (the half sums that judge A are sharper with B's read; C reads the `forctf` sum that A and B change);
the joint stages' bounds of iterations and rounds, set by the run from its counts and recorded.

## 4. Not in this plan

- The card: nothing under `src/main/mlx` or any `*_mlx.f90`. The card plan is revised after this run's report.
- The whole-frame alignment, the discrete stage, the polynomial's terms, the patch grid, the tiles, the
  micrograph's CTF search, `ctfres`, the dose weights, the extractor, the display spectra.
- Warp's other ideas: EER from electron positions, uploads in the file's type, reading ahead, frame groups for
  the CTF spectra, the fitted envelope, thickness, the ring score.
- A new program, a new parameter, a new CTest entry.
- A new calibration of `scripts/memory_estimator.py`: it is fitted to measured runs. The report says by how
  much A's held rows raise a worker's peak, and whether the estimator needs its runs made again.

## 5. What each part is judged by

This table is the authority; section 6 defines the rules it names. "Gate": the part is taken out when the
rule fails. An outcome in quotes is one of the three of a paired comparison (section 6).

| Rule | B, the warp's read | A, the joint motion fit | C, the joint defocus fit |
| --- | --- | --- | --- |
| Identity | gate: the model's products unchanged | gate: drift, idle drift and frame weights unchanged | gate: the micrograph's fit unchanged, in the document and the project's row |
| Thread | gate | gate | gate |
| Truth | gate, with the amplitude by shell | gate | gate |
| Edges and prefilter | gate | | |
| Optimiser | | gate | gate |
| Batches | | gate | |
| Stored offsets | | gate | |
| Acceptance of the patch model | | a difference stops the run | |
| Quality | gate | gate | |
| Planted study | | gate: "within the margin" or "better" at every level | gate: the same, at the centres and to the corners |
| Ring correlation | gate: "within the margin" or "better" in both bands on every list | gate: the same | reported |
| Held-out spectra | | | gate: "within the margin" or "better" |
| Half difference | | | the gain: "better", and by a tenth at least |
| Time | decision 7 | no loss with the cheap start; reported with the patches' start | gate: no loss |
| Kept when | every gate holds | every gate holds | every gate holds and the gain is there (or "better" on the held-out spectra) |
| The two starts (decision 10) | | the patches' start where "better" in the planted study or a ring band and worse in none | the same, by the planted study, the held-out spectra or the half difference |

A part that is not kept is taken out, its code and tests with it, and its numbers go into the report as a
negative result with the mechanism where one is found. That is not a stop: the later phases are judged against
the last kept state.

## 6. Acceptance

Lists and blocks as in the last two runs: the first five movies of B, R, S20, S40 and C; the scientific block
is the first two of each at `nthr=30`, the timing block all five. Tools: `K/tools/run_list.sh`,
`scripts/tools/preprocess_compare.py` (`--identity`, `--thread-identity`, `--spread`, `--within`) and
`scripts/tools/preprocess_bench.py quiet` of the run's own clone. The kept tools (`run_list.sh`, `env.sh`,
`within_verdict.py`) name the last run's folders and a clone that is gone: Phase 0 copies them into the run's
scratch, points them at the run's own root and clone, and runs one list end to end before anything is judged.
The baselines under `K/frozen` are of an older base and are not used.

**A paired comparison has three outcomes.** With the differences taken so that above zero is worse, their
mean `m`, its standard error `s` and a margin `d` stated before the data: "better" when `m + 2s < 0`; "within
the margin" when `m + 2s < d`; else "inconclusive or worse". A noisy experiment therefore cannot pass by
being noisy. An inconclusive planted comparison is run once more at sixteen further seeds, all of them
counted; no seed is replaced. Every comparison is reported per movie and per list. The unit of the gallery is
the movie: S20 and S40 are two fractionations of the same five movies, reported apart and counted once, as
their mean (20 movies: five each of B, R, S and C).

- **Baseline (Phase 0, measured).** The base at seeds 1 to 8 on the scientific block; `--spread` from seeds 1
  to 6 must hold seeds 7 and 8 under `--within`. If it does not, it is made from all eight and must hold
  seeds 9 and 10. Frozen before Phase 1.
- **Identity (hard).** Against the previous phase's exit runs at one thread, from the comparison's table.
  Phase 1: `changed_products` names neither `.mmodel` nor `.star` on any movie (the model does not see the
  warp). Phase 2: `drift_px`, `drift_idle_px` and `weights` differ by zero (the whole frame's alignment gives
  all three and is not touched). Phase 3: `changed_products` names `_ctf.txt` and `_ctf_estimate_diag.jpg` at
  most; `mean_um`, `astig_cos_um`, `astig_sin_um`, `phase_rad`, `ctfres`, `ctfcc` and `icefrac` differ by
  zero; and the micrographs' rows of the two projects (`print_project_field`) hold the same `dfx`, `dfy`,
  `angast`, `phshift`, `ctf_estimatecc`, `ctfres`, `icefrac` and `astig`. An item that should be identical and
  is not is explained or the phase's change is restored; it is never rerun until it passes.
- **Thread.** `--thread-identity` between 1 and 30 threads on every list at every phase's exit.
- **Truth (hard).** The planted values of the suites `motion alignment`, `motion patches`, `movie stack`,
  `motion iterator`, `particle extractor` and `CTF fit` are recovered within the bounds asserted today. No
  bound is widened. `test_amplitude_by_shell` holds B to the cubic spline's transfer for the planted motion,
  a closed form written in the test, in place of the bilinear read's. That test says how the read transfers
  amplitude; whether the power it keeps is signal is the ring correlation's question.
- **Edges and prefilter (B; tests).** A read at whole positions returns the samples in the interior, on the
  four borders, at the corners and next to the padded margin. A gradient at one border and an impulse at the
  opposite one show no coupling between them. Both paths of the sums (with and without dose weights), with
  unequal frame weights, give what one prefilter a set gives; frames read as the wrong kind stop.
- **Optimiser (A and C; tests).** Whether the solve works is asked of the solve, not of a comparison with
  today's model. The gradient against central differences of the frozen cost. The exact curvature against
  differences where `solver_terms` (or the CTF terms away from the kinks of the absolute sine) returns it,
  and its substitute against an independent construction, symmetric and positive semidefinite, where it does
  not. The assembled matrix against the rows' own contributions. A start displaced by a known amount comes
  back to the planted model and lowers its cost. With 2 x 2, 3 x 3, one patch along an axis and a full
  rectangular grid: the rank, and no change outside the determined directions. The record counts the solves
  that end on a bound.
- **Batches (A; test).** `test_batch_sizes` extended: the joint coefficients, the displacements, the residual
  and the acceptance are the same bits with one patch a batch, an uneven last batch and all patches in one.
- **Stored offsets (A; test).** From joint coefficients: the offsets stored in single precision, written and
  read, fitted again about another frame, evaluated over the detector and used to extract at several
  positions give the model's field within a stated bound, on a full grid and on one with a single patch
  along an axis. `bid` is reported before and after A on the gallery.
- **Acceptance of the patch model (A).** `same_patch_decision` holds on all 25 movies at seed 1, and the
  count of patches searched is the base's (it shows one movie of S20 retried on a 6 x 6 grid). A difference
  stops the run. The gallery has no movie that falls back, so the iterator's tester plants one: local motion
  the model cannot hold is refused, and motion it holds is accepted.
- **Quality (Phases 1 and 2).** `--within` against the baseline on the scientific block, read field by field.
  The phases change results by design, so the last run's rule as ruled there holds from the start: a field of
  the CTF outside its tolerance at seed 1 sends the candidate to seeds 2 to 8 on that list, and the means of
  the two states over eight seeds may differ by three of the base's deviations or the field's tolerance,
  whichever is larger. Beyond that a defocus field (`mean_um`, `astig_cos_um`, `astig_sin_um`,
  `major_grid_um`, `minor_grid_um`) goes into Progress when the means differ by less than 0.01 micron and
  stops the run when by more (0.01 micron is 0.69 rad of the CTF's phase at 3 Å and 300 kV, a ninth of a
  turn; the bound is a choice). `ctfres` and `ctfcc` fail on the worse side only. Reported, not judged:
  `local_px` of Phase 2 against Phase 1, and in Phase 1 the micrograph's fields on the lattice (`intg_*`,
  `intg_rms`), since less damping raises the deviation and changes the neighbour correlations by design.
- **Planted study (A and C).** In the run's scratch, on the testers' planted fixtures with white noise at
  three levels, eight seeds a level, the methods on the same data. Levels, calibrated on the base: for A,
  those at which a quarter, a half and nine tenths of the rows belong to patches that end on the bound, the
  gallery's range; for C, those at which two draws of the noise give the base the gallery's smallest, median
  and largest half difference. Error: the RMS of the recovered field less the planted one. For A over the
  frames and a grid of the detector that reaches its corners, through the stored offsets and their refit, as
  the extractor has it. For C at the patch centres, and apart on a grid that reaches the four corners through
  `pix2polyvals`, where particles are. Margin: a twentieth of the base's mean error at the level (guessed;
  accepted 2026-12-31).
- **Ring correlation (B and A).** A scratch build writes, beside `forctf`, the unweighted sums of the even
  and of the odd frames under the movie's one model. A scratch tool gives their correlation by shell,
  averaged over 512-pixel tiles at half stride, and its mean in two bands judged apart: from 1/20 Å to 0.75
  of Nyquist, and from 0.75 to 0.9 of Nyquist, so that a loss at high frequency cannot hide behind a gain
  below it. Pairs: the 20 movies of the timing block. Margin of a band: twice the largest difference of a
  list's value between two of the base's seeds 1 to 4, and 0.001 at least (guessed; accepted 2026-12-31).
  The two sums share a model fitted to all frames, so they are not independent, and methods with different
  freedom align noise differently. The floor is therefore measured: movies of independent noise of B's and
  of C's geometry pass through the whole procedure under each method (`mcpatch_thres=no`, so that the patch
  model is taken), and their ring correlation by band is each method's floor. Where two methods' floors
  differ by more than the band's margin, that band does not judge between them, and the report says so.
- **Held-out spectra (C).** Whether a model predicts spectra it did not fit. A scratch tester of the fit
  takes a movie's two half sums: each method is fitted on the even sum, with the same micrograph's fit and
  patch spectra, and its surface is scored on the odd sum's patch spectra by the raw correlation, without a
  refit; then the halves are swapped. Arms: today's fit; C from each start; and, reported only, the patches
  fitted alone at the held half difference (decision 5). The correlation on the half a model was fitted to is
  reported beside it. Pairs: the 20 movies. Margin: a fiftieth of the base's mean held-out correlation
  (guessed; accepted 2026-12-31).
- **Half difference (C; the gain).** The `ctfdoc` fitted from the even sum and from the odd sum of one movie:
  the RMS, over the comparison tool's 5 x 5 grid, of the difference of the two mean-defocus surfaces (the
  mean of the two polynomials), in microns. Pairs: the 20 movies, as C's value over the base's less one. The
  gain is there when the outcome is "better" and the mean is a tenth or more below zero (guessed; accepted
  2026-12-31). A surface that does not move would pass this by itself: the held-out spectra and the planted
  study are what stand against that.
- **The two starts (decision 10).** Each joint fit from both starts, in the planted study and on the
  gallery's measures of its part. Also reported: whether the two ends are one model on every movie (`local_px`
  for A, `major_grid_um` and `minor_grid_um` for C, within the baseline's tolerances), and the rounds from
  each start.
- **Time.** Timing block at `nparts=1`, `nthr=4` and `nthr=30`, two runs each under `quiet`. Floors: the
  largest difference between the base's two runs of a slot (measured, Phase 0), never below 2 % (guessed).
  Judged on `worker_s - read_s`. Reported: for A the `patch search`, its rounds, its trials and the windows
  and transforms it makes (expected: 10 to 15 rounds of all rows in place of 100 to 220 of the live ones, and
  about today's trials a row; a hypothesis); for C the `patch refinement` and the fit's rounds.
- **Reported, not gated.** The micrographs, thumbnails and shift plots of the scientific block at the last
  phase's exit, kept under the run's scratch for the maintainer's eye; `ctfres` and `ctfcc` per movie and
  phase; peak memory and the bytes of the rows A holds; the patches' residual about the regressed polynomial
  on the base (C's motive); the fits' own cost on the data they fitted.

## 7. Common rules and stop conditions

- No new parameter. No floor, tolerance or assertion relaxed. Comments are self-contained: none cites this
  plan, a decision, a section or another document. Formatters on the touched Fortran files only.
- No commit, no push: the diff is the hand-over. A file outside the table gets a row first, with its reason in
  Progress. A guessed bound never stops the run: it is measured, set and recorded. A margin of section 6 is
  frozen in Phase 0 and not moved after a phase's data are seen.
- Stops: the gallery is absent; the baseline fails on seeds 9 and 10 after the rebuild from eight seeds; an
  identity rule fails and neither an explanation nor a restore mends it; a defocus field moves by more than
  0.01 micron over eight seeds; the acceptance rule of Phase 2 fails; an instrument fails its plant in
  Phase 0.
- No ruling waives the truth rule, the thread rule or the identity rules.
- The two chapters `docs/algorithms/motion_correction.md` and `docs/algorithms/ctf_estimation.md` were rewritten
  after this plan's reading (`1f825fefc`), and the display spectra's box mean is made by running sums
  (`9f7778733`): the run starts from the head as pushed, takes its own timings in Phase 0, and Phase 4 edits
  the chapters as they then stand.

## 8. Phases

- **Phase 0, the base and the instruments.** Clone the head; Release with tests on the Pixi compiler; fast
  gate, `unit_motion`, `unit_image`. Two things are kept apart here. *The base's numbers:* the scientific
  block at seeds 1 to 8 (9 and 10 if needed) and at one thread, the timing block twice at 4 and at 30
  threads, the baseline; from a scratch build, the half sums on the timing block at seeds 1 to 4, the ring
  correlation by band, the noise movies' floor, the half difference, the proxy of decision 3, a patch's
  defocus less the regressed polynomial, the components and bytes of a row; the estimate of section 1
  repeated on these runs' models and held against the sums' power by shell with and without the warp
  (`mcpatch=no`). *The instruments' checks*, each shown to pass what is right and to fail a planted fault:
  the comparison tool on the base against itself and against a run with one product changed; the ring tool
  on a pair of equal images (1) and on independent noise (nothing beyond three standard errors of zero); the
  held-out scorer on a planted pair, where a surface displaced by a known defocus scores below the fitted
  one; the planted study's harness, which recovers its field without noise. No rule that asks a candidate
  to improve is run here.
  Exit: the frozen file with every tolerance and margin and its origin; the base's numbers in Progress; every
  instrument's two results; the two planted studies calibrated.
- **Phase 1, B.** The cubic read in `warp_stack_and_sum`, the prefilter and the stack's record of what its
  frames hold, the tester's references from the closed form, the tests of the edges and of the two paths.
  Exit: B's column of section 5, each rule with its number; or B taken out and the reason.
- **Phase 2, A.** The movie-wide joint stage in `motion_align_batch`, driven by `motion_patched`, first after
  today's whole patch search and then from the discrete stage's polynomial (decision 10); the rows held for
  it and their bytes in the record; the record's counts; the acceptance of decision 3; the
  patches' continuous stage and the fit of its shifts removed for patches where the comparison of the two
  starts allows it.
  Exit: A's column of section 5 and the comparison of the two starts, each rule with its number; the joint
  stage's counts in every movie's record, and `patch continuous trials` at 0 there if the patches'
  continuous stage went; or A taken out and the reason.
- **Phase 3, C.** The joint fit in `fit_patches`, the held coordinate in `rows_terms`, first from the surface
  regressed on today's patch fits and then from the micrograph's fit (decision 10); the record's counts.
  Exit: C's column of section 5 and the comparison of the two starts, each rule with its number; or C taken
  out and the reason.
- **Phase 4, closing.** The pages for people and the policy for what was kept, with the new meaning of the
  stored offsets and of `bid` if A was; the text proposed for the two skills, not applied; the card plan's
  decisions 12 and 13 closed with what this run found; the report (`preprocess_joint_fits_report.md`) in the
  guide's order with a commit message.
  Exit: `scripts/check_tree.sh`, the fast gate, `unit_motion`, `unit_image` and the thread rule pass on the
  final tree.

### File table

The first column names the files, the last the phases that may edit them. The middle column holds no file
name. A tester beside a listed source is covered with it.

| File | What | Phases |
| --- | --- | --- |
| `src/main/image/simple_image_geom.f90`, `simple_image.f90` | the read of the warp and its prefilter | 1 |
| `src/main/motion/simple_movie_stack.f90` | when the frames are prefiltered and what they hold; the hand-over of the joint model; the tests | 1, 2 |
| `src/main/commanders/test/simple_test_motion_fixture.f90` | planted movies the testers share, if a new case needs one | 1, 2 |
| `src/main/motion/simple_motion_align_batch.f90`, `simple_motion_align_batch_kernels.f90` | the movie-wide joint stage, the rows it holds, its counts, its tests | 2 |
| `src/main/motion/simple_motion_patched.f90` | its call of the warp; the start, the model taken from the aligner, the stored offsets, the residual | 1, 2 |
| `src/defs/simple_defs_motion.f90` | a constant the motion modules export, if a part needs one | 1, 2 |
| `src/main/motion/simple_motion_correct_utils.f90` | the basis, the determined directions and the offset rule shared with the joint stage | 2 |
| `src/main/motion/simple_motion_model_tester.f90`, `src/main/preprocess/simple_particle_extractor_tester.f90` | tests only: the stored offsets through the refit and the extraction | 2 |
| `src/main/motion/simple_motion_correct_iter.f90` | the acceptance's statistic, the record's lines | 2 |
| `src/main/ctf/simple_ctf_estimate_fit.f90` | the joint fit of the surface, the held coordinate, its counts, its tests | 3 |
| `src/main/ctf/simple_ctf_estimate_cost.f90` | a kernel's terms, if needed | 3 |
| `src/main/ctf/simple_ctf_estimate_iter.f90` | the record's lines, if needed | 3 |
| `scripts/tools/preprocess_bench.py`, `scripts/tools/preprocess_compare.py`, `scripts/tests/test_preprocess_bench.py` | the record's new count lines; what the raw offsets and the export residual mean after A | 2, 3 |
| `docs/guides/preprocess_bench.md` | the record's new lines, with their reader | 2, 3, 4 |
| `docs/algorithms/motion_correction.md`, `docs/algorithms/ctf_estimation.md` | what was kept, for people | 4 |
| `AI_notes/policies/motion_correction_policy.md` | the contract of what was kept | 4 |
| `AI_notes/notes/planned/preprocess_joint_fits.md`, `preprocess_joint_fits_report.md` | Progress and the report | 0, 1, 2, 3, 4 |
| `AI_notes/notes/planned/preprocess_card_port.md`, `AI_notes/notes/README.md` | the card plan's two decisions, the index | 4 |

## Progress

- 2026-12-30, in session: written against `fea01481d` after reading `motion_align_batch` (both stages and
  `solver_terms`), `motion_patched`, `fit_patch_poly`, `movie_stack`'s `align_patches` and warped sums,
  `warp_stack_and_sum`, the acceptance in `motion_correct_iter`, the extractor's read of the model,
  `ctf_estimate_fit` (`fit_patches`, `fit_rows`, `rows_terms`, `fit_polynomial`), `simple_lm_solver`, the
  record lines of both families, `test_amplitude_by_shell`, and the tools named in section 6. What the check
  changed: the patch grids are 36 to 204 patches, not 25, so a joint round over all rows costs about what
  today's rounds cost together and no gain of host time is claimed; the comparison tool's verdict helper
  points at a removed clone; the old baselines are of an older base. Nothing was built or run for this plan
  beyond the estimate of section 1 and the reading of the records.
- 2026-12-30, in session: the maintainer ruled decisions 2, 3, 5, 7 and 8 as recommended, with "no launch".
  No run spec is written yet.
- 2026-12-31, in session: the plan is on `origin/master` since `1a6c3b60e`. The maintainer asked whether the
  joint fits should be initialised with the patches; decision 10 added. Checked for it: the discrete stage's
  peak is sub-pixel (`map_peak`), and every patch's defocus fit starts from the micrograph's fit
  (`fit_patches`).
- 2026-12-31, in session: the maintainer's review of the plan (against `a4d7b0a28`) taken in full, and
  decision 10 ruled. Every claim of the review about the code was read in the source and holds. One was an
  error of this note: the entry of 2026-12-30 said that the extractor reads the model's coefficients; it fits
  the stored offsets again (`prepare_motion` calls `refit_polynomial`), so the offsets are part of the result.
  What changed here:
  - C is no longer judged by its correlation on the spectra it fitted, which today's freer patch fits win by
    fitting noise; it is judged on spectra it did not fit, on planted fields to the corners, and its gain on
    the half difference over movies with a least size.
  - A's cost is written out: references frozen inside a solve, one solve a movie over all batches (R's
    movies are at least two today), equal weights a row, the rows of the continuous band held.
  - Both joint fits move only in the directions their patches determine; the solver's damping does not give
    that by itself.
  - The acceptance's residual takes a patch's free offset out; the stored offsets, `bid` and the comparison
    tool's residuals change meaning under A and are tested through the extractor's refit.
  - B's spline has mirrored borders and one prefilter a set of frames, with tests at the edges.
  - The ring correlation is judged in two bands, with a floor measured on movies of noise; a comparison has
    three outcomes with a margin stated before the data; one table says what each part is judged by; Phase 0
    keeps the instruments' checks apart from the base's numbers; the baseline's second test is seeds 9 and
    10; the identities cover the idle drift, the frame weights and the project's row; 0.01 micron is 0.69
    rad at 3 Å and 300 kV, not a quarter wave.
  Not taken from the review: nothing.
- 2026-12-31, in session: the maintainer accepted the revised measures of decision 8 and the four margins
  ("Accept, draft the spec"), and asked for the run's spec with nothing started. The spec is drafted outside
  the tree (the run tool's folder for the run `preprocess_joint_fits`); the file table was rewritten in the
  form the run's file check reads, with the warp's caller in Phase 1, the motion constants and the guide
  beside its reader added, and the check lists every phase's files as meant. Not launched.
