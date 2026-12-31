# Joint fits and the warp's read: three host changes before the card port

Status, 2026-12-30: planned, not launched. Base: `fea01481d` (the code was read at that commit; a run follows the
head at its launch and records it). Supersedes: none. Settles decisions 12 and 13 of `preprocess_card_port.md`.
Depends on: the batched host code and the work grid (validated: yes, on `origin/master`). Every decision is
ruled; the launch waits for the maintainer's word.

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
  track moving by less than a tenth of a pixel): a patch and frame alone hold too little signal for their shift
  to settle. The model that is kept has 36 unknowns a movie. Fitting those 36 to all rows pools the signal the
  search lacks. It also turns 100 to 220 rounds a movie over the rows still live into a
  few rounds over all rows, each returning a cost, a gradient and a curvature a row: the call the card plan
  already has (`eval`), without a solve of its own on the card.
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
  patches' noise, and all of it on C. Every patch also has its own size of astigmatism. No patch fit ended on
  its bound of rounds on the 25 micrographs: the fits converge; how noisy they are is not known and is the
  first thing Phase 0 measures.

## 2. Contract

What no part changes: the whole-frame alignment, the discrete stage of the patch search, the 18-term
polynomial, the `.mmodel` (layout and version 2), the STAR file, the extractor, the micrograph's own CTF fit
(`srch`, `fit`: `dfx`, `dfy`, `angast`, `phshift`, `ctfres`, `icefrac` of the row), the `ctfdoc`'s layout, the
keyed draws, and that a movie has the same bits for any team. No part adds a key (decision 2): a part that is
kept replaces today's path, and a part that is not kept is taken out of the tree with its tests.

- **A.** After the discrete stage, `fit_patch_poly` on its shifts gives the start. The joint stage then
  repeats, for the whole movie: shift every row by the model, sum the patches' references as today, and solve
  the 36 coefficients against those references with `lm_state`, a round taking `solver_terms` of every row at
  the model's change of its shift and the chain through the basis (time in units of the movie's length, as in
  `fit_patch_poly`). The best iteration is kept. The model is zero at the fixed frame, which is the gauge a
  patch's free offset gives the fit of shifts. What goes: the patches' use of `align_continuous` and the fit
  of the polynomial to its shifts; the whole frame keeps `align_continuous`. The offsets stored in the model
  are the model's values at the patches' centres, so the refits at export and extraction reproduce it.
- **B.** The read returns a frame's own samples at whole positions (an interpolating cubic spline: a
  prefilter of the frame, then 16 taps), with the clamp at the edge kept. The search reads unfiltered frames.
  Where the prefilter is applied (on the spectra before the frames are made again for the dose-weighted sum,
  or in place) is the run's choice by cost. One read, no second routine.
- **C.** `fit_patches` keeps its rows (the Gaussian mixtures of tiles), its start (the micrograph's fit) and a
  patch's range. The unknowns are the coefficients of the mean defocus over the field; the half difference of
  the defoci and the angle are the micrograph's (decision 5). A round is `rows_terms` on all patches at the
  surface's values, and `lm_state` moves the coefficients; a trial that takes a patch out of its range is
  refused. What the patches' positions cannot determine (with four patches, most of the ten terms) takes the
  smallest change from the start, as the regression's least-norm solution does today. The `ctfdoc` holds the
  two polynomials as today (the surface plus and minus the half difference) and the surface's values at the
  patches.

## 3. Decisions and rulings

1. (2026-12-30, the maintainer) Scope: A and B in one run ahead of the card port; C added; nothing else from
   Warp's CTF estimation (no thickness, frame groups, fitted envelope or ring score).
2. (2026-12-30, the maintainer: as recommended) **No key.** None of the three gets a key; kept means replaced.
   A second path for one computation needs a measured gain above 30 %, and none is claimed.
3. (2026-12-30, the maintainer: as recommended) **The patch model's acceptance under A.** `gofx` and `gofy`
   become the residual of the discrete stage's shifts about the joint model, an axis, in the micrograph's
   pixels, with today's thresholds (4, and 5 for `first` and `relion`), retry and fall-back. Phase 0 measures
   that residual on the 25 movies beside today's values; a decision that changes on the gallery stops the run.
   Not taken: accepting when the model's mean correlation is above that of no local model, which changes what
   a user reads in `gofx`.
4. (default) The model's stored offsets are its values at the patches' centres.
5. (2026-12-30, the maintainer: as recommended) **One astigmatism in C.** One mean-defocus surface, the
   micrograph's half difference and angle held, 10 unknowns. Not taken: a surface for each defocus, 20
   unknowns, today's freedom.
6. (default) C's rows are today's mixtures at today's patch centres, so that the two fits differ in nothing
   else. Tiles as rows are a later question.
7. (2026-12-30, the maintainer: as recommended) **What B may cost.** The cubic read costs time by
   construction (estimated at 0.05 to 0.3 s a movie at four threads; a hypothesis the timing block tests).
   `worker_s - read_s` may lose at most 5 % at four threads and 3 % at thirty on any list (guessed); beyond
   that B's keep decision is the maintainer's at hand-over, with the numbers, and not a stop.
8. (2026-12-30, the maintainer: as recommended) **Keep rules**, section 6: A is kept when it loses nowhere (it
   is wanted for the port); B when the tester's amplitudes and the gallery's ring correlation hold; C only when
   it is better on the gallery, since nothing but its own gain speaks for it.
9. (default) The M5, unattended, in a clone of the head; no commit; the Linux gate on dell2 and the
   maintainer's own read through the GUI come at hand-over.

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

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0, the base | tests-only (scratch instruments) | every rule of section 6 run on the unchanged code |
| 1, B | result-changing: the warped sums | model identity; truth; amplitude; ring correlation; quality; time |
| 2, A | result-changing: the local model | drift identity; truth; noise study; acceptance; ring correlation; time |
| 3, C | result-changing: the `ctfdoc` | row identity; truth; noise study; half difference; time |
| 4, closing | documents | static gate, fast gate, `unit_motion`, `unit_image`, thread rule |

## 6. Acceptance

Lists and blocks as in the last two runs: the first five movies of B, R, S20, S40 and C; the scientific block
is the first two of each at `nthr=30`, the timing block all five. Tools: `K/tools/run_list.sh`,
`scripts/tools/preprocess_compare.py` (`--identity`, `--thread-identity`, `--spread`, `--within`) and
`scripts/tools/preprocess_bench.py quiet` of the run's own clone. The kept tools (`run_list.sh`, `env.sh`,
`within_verdict.py`) name the last run's folders and a clone that is gone: Phase 0 copies them into the run's
scratch, points them at the run's own root and clone, and runs one list end to end before anything is judged.
The baselines under `K/frozen` are of an older base and are not used.

- **Baseline (Phase 0, measured).** The base at seeds 1 to 8 on the scientific block; `--spread` from seeds 1
  to 6 must hold seeds 7 and 8 under `--within`, else it is made from all eight and said so. Frozen before
  Phase 1.
- **Identity rules (hard).** Against the previous phase's exit runs at one thread, from the comparison's
  table. Phase 1: `changed_products` names neither `.mmodel` nor `.star` on any movie (the model does not see
  the warp). Phase 2: `drift_px` is zero (the whole frame's alignment is not touched); the frame weights are
  reported. Phase 3: `changed_products` names `_ctf.txt` and `_ctf_estimate_diag.jpg` at most, and `mean_um`,
  `astig_cos_um`, `astig_sin_um`, `phase_rad`, `ctfres`, `ctfcc` and `icefrac` differ by zero. An item that
  should be identical and is not is explained or the phase's change is restored; it is never rerun until it
  passes.
- **Thread rule.** `--thread-identity` between 1 and 30 threads on every list at every phase's exit.
- **Truth rule (hard).** The planted values of the suites `motion alignment`, `motion patches`, `movie stack`,
  `motion iterator`, `particle extractor` and `CTF fit` are recovered within the bounds asserted today. No
  bound is widened. `test_amplitude_by_shell` holds B to the cubic spline's transfer for the planted motion,
  a closed form written in the test, in place of the bilinear read's.
- **Quality rule.** `--within` against the baseline on the scientific block, read field by field from its
  table; `same_patch_decision` is judged apart (below). The phases change results by design, so the rule is
  the last run's as it was ruled there, from the start: a field of the CTF outside its tolerance at seed 1
  sends the candidate to seeds 2 to 8 on that list, and the means of the two states over eight seeds may differ
  by three of the base's deviations or the field's tolerance, whichever is larger. Beyond that a defocus field
  (`mean_um`, `astig_cos_um`, `astig_sin_um`, `major_grid_um`, `minor_grid_um`) goes into Progress when the
  means differ by less than 0.01 micron (a quarter wave at 3 Å and 300 kV; literature) and stops the run when
  by more. `ctfres` and `ctfcc` fail on the worse side only. Judged in Phases 1 and 2; Phase 3 moves
  `major_grid_um` and `minor_grid_um` by design and has its own rule. Reported, not judged: `local_px` and the
  frame weights of Phase 2 against Phase 1, and in Phase 1 the micrograph's fields on the lattice (`intg_*`,
  `intg_rms`), since less damping raises the deviation and changes the neighbour correlations by design.
- **Ring correlation (Phases 1 and 2; measured tolerance).** A scratch build writes, beside `forctf`, the
  unweighted sums of the even and of the odd frames under the movie's one model. A scratch tool gives their
  correlation by shell, averaged over 512-pixel tiles at half stride, and its mean from 1/20 Å to 0.9 of
  Nyquist. It is first shown to give 1 on a pair of equal images and nothing beyond three standard errors of
  zero on independent noise. A list's value is the mean over its five movies of the timing block. The
  tolerance of a list is twice the largest difference of its value between two of the base's seeds 1 to 4, and
  0.001 at least (guessed; the run replaces it by a measured figure before the phase's runs if it has one). A
  phase loses on a list when its value is below the previous phase's by more than the tolerance. B is expected
  to gain above 0.75 of Nyquist (section 1); the shells at 0.5, 0.75 and 0.9 of Nyquist are reported.
- **The fit's own cost (Phases 2 and 3; a control).** A joint fit minimises a cost the base's model can be
  put into. On every movie of the timing block the joint model's mean correlation of the rows with their
  references is not below that of the base's polynomial under the same routine, and the mean correlation of the
  patches' spectra under C's surface is not below that under the base's two polynomials. A fit that stays at
  its start fails this, whatever the rules below say of it.
- **Noise study (Phases 2 and 3).** In the run's scratch, on the testers' planted
  fixtures with white noise added at three levels, eight seeds a level, both fits on the same data. The levels
  are calibrated on the base: for A, those at which a quarter, a half and nine tenths of the rows belong to
  patches that end on the bound, the gallery's range; for C, those at which the base's half difference (below)
  is the gallery's smallest, median and largest (two draws of the noise standing for the two half sums). The
  error is the root mean square, over the patches' centres (and the frames for A), of the recovered field less
  the planted one. A part loses at a level when its mean paired difference from the base is above zero by two
  standard errors; it is called better only when below by two.
- **Half difference (Phase 3; the rule C is kept by).** On the timing block's 25 movies, the `ctfdoc` fitted
  from the even-frame sum and from the odd-frame sum of one movie: the root mean square, over the comparison
  tool's 5 x 5 grid, of the difference of the two mean-defocus surfaces (the mean of the two polynomials of a
  `_ctf.txt`), in microns. A list's value is the median of its five. C gains on a list when its value is below
  the base's. A surface with fewer free terms, or one that does not move, would pass this by itself: both fits
  keep the same ten terms, the control above must hold, and the noise study's planted gradient must be
  recovered as closely as today's.
- **Acceptance of the patch model (Phase 2).** Under decision 3: `same_patch_decision` holds on all 25 movies
  at seed 1, and the count of patches searched is the base's (it shows one movie of S20 retried on a 6 x 6
  grid). A difference stops the run. The gallery has no movie that falls back, so the iterator's tester
  plants one: local motion the model cannot hold is refused, and motion it holds is accepted.
- **Time rule.** Timing block at `nparts=1`, `nthr=4` and `nthr=30`, two runs each under `quiet`. Floors: the
  largest difference between the base's two runs of a slot (measured, Phase 0), never below 2 % (guessed).
  Phase 1 under decision 7. Phase 2: `worker_s - read_s` does not lose; `patch search`, its rounds and its
  trials are reported (expected: 10 to 15 rounds of all rows in place of 100 to 220 of the live ones, and
  about today's trials a row; a hypothesis). Phase 3: `worker_s - read_s` does not lose; `patch refinement`
  and the fit's rounds are reported.
- **Keep rules (decision 8).** B: truth, the model's identity, no list lost on the ring correlation, time
  under decision 7. A: truth, the control, no level lost in the noise study, no list lost on the ring
  correlation, the acceptance rule, no loss of time. C: truth, the control, no level lost, and a gain on the
  half difference on at least four of the five lists (guessed). A part that fails its rule is taken out, its code and tests with it, and
  its numbers go into the report as a negative result with the mechanism where one is found.
- **Reported, not gated.** The micrographs, thumbnails and shift plots of the scientific block at the last
  phase's exit, kept under the run's scratch for the maintainer's eye; `ctfres` and `ctfcc` per movie and
  phase; peak memory; the patches' residual about the regressed polynomial on the base (C's motive).

## 7. Common rules and stop conditions

- No new parameter. No floor, tolerance or assertion relaxed. Comments are self-contained: none cites this
  plan, a decision, a section or another document. Formatters on the touched Fortran files only.
- No commit, no push: the diff is the hand-over. A file outside the table gets a row first, with its reason in
  Progress. A guessed bound never stops the run: it is measured, set and recorded.
- A part that fails its keep rule is not a stop: it is taken out and the run goes on. The later phases are
  then judged against the last kept state.
- Stops: the gallery is absent; the baseline fails its held-out test after the rebuild from eight seeds; an
  identity rule fails and neither an explanation nor a restore mends it; a defocus field moves by more than
  0.01 micron over eight seeds; the acceptance rule of Phase 2 fails; the ring-correlation tool fails its two
  plants.
- No ruling waives the truth rule, the thread rule or the identity rules.
- Another session was editing `docs/algorithms/motion_correction.md`, `docs/algorithms/ctf_estimation.md` and
  `src/main/ui/simple/simple_ui_preproc.f90` in the maintainer's checkout on 2026-12-30, and a change to
  `src/main/image/simple_image_filt.f90` waits in a worktree. The run starts from the head as pushed and names
  in its report every file it shares with work that landed meanwhile.

## 8. Phases

- **Phase 0, the base.** Clone the head; Release with tests on the Pixi compiler; fast gate, `unit_motion`,
  `unit_image`. Base runs: the scientific block at seeds 1 to 8 and at one thread, the timing block twice at 4
  and at 30 threads. The baseline. The scratch build with the half sums and the two prints (the discrete
  stage's residual about its polynomial, a patch's defocus less the regressed polynomial); the ring tool and
  its plants; the estimate of section 1 repeated on these runs' models and held against the sums' measured
  power by shell with and without the warp (`mcpatch=no`); the command lines of the half difference checked
  (`ctf_estimate` on imported half sums), and the same fit called from a scratch tester if they cannot be
  made. The scratch build on the timing block at seeds 1 to 4, for the ring correlation's tolerance. Every
  rule of section 6 on the unchanged code, with its tolerance frozen.
  Exit: the frozen file with every tolerance and its origin; the base's ring correlation, half difference and
  acceptance residuals in Progress; the two noise studies calibrated.
- **Phase 1, B.** The cubic read in `warp_stack_and_sum`, its prefilter, the tester's references from the
  closed form, a test that a model of zeros returns the frames' weighted sum.
  Exit: B's keep rule, each item with its number; or B taken out and the reason.
- **Phase 2, A.** The joint stage in `motion_align_batch`, driven by `motion_patched`; the record's counts for
  it; the patches' continuous stage and the fit of its shifts removed for patches; the acceptance of decision
  3. Tests: the chain's gradient and curvature against differences of the cost in double; a planted field
  recovered from a start that is off; the stored offsets refitted about another frame give the model back; a
  planted movie the model cannot hold is refused; the bits the same for any team.
  Exit: A's keep rule; on every movie of the gallery the record's `patch continuous trials` is 0 and the joint
  stage's counts are there; or A taken out and the reason.
- **Phase 3, C.** The joint fit in `fit_patches`; the record's counts. Tests: the surface's gradient against
  differences; a planted gradient recovered; with four patches the fit ends and its coefficients have no part
  the patches cannot determine; the bits the same for any team.
  Exit: C's keep rule; or C taken out and the reason.
- **Phase 4, closing.** The pages for people and the policy for what was kept; the text proposed for the two
  skills, not applied; the card plan's decisions 12 and 13 closed with what this run found; the report
  (`preprocess_joint_fits_report.md`) in the guide's order with a commit message.
  Exit: `scripts/check_tree.sh`, the fast gate, `unit_motion`, `unit_image` and the thread rule pass on the
  final tree.

### File table

| File | What | Phases |
| --- | --- | --- |
| `src/main/image/simple_image_geom.f90`, `simple_image.f90` | the read of `warp_stack_and_sum` and its prefilter | 1 |
| `src/main/motion/simple_movie_stack.f90`, `simple_movie_stack_tester.f90` | where the frames are prefiltered; the hand-over of the joint model; the tests | 1, 2 |
| `src/main/motion/simple_motion_align_batch.f90`, `simple_motion_align_batch_kernels.f90`, `simple_motion_align_batch_tester.f90` | the joint stage, its counts, its tests | 2 |
| `src/main/motion/simple_motion_patched.f90`, `simple_motion_patched_tester.f90` | the start, the model taken from the aligner, the stored offsets, the residual | 2 |
| `src/main/motion/simple_motion_correct_utils.f90` | the basis shared with the joint stage, if needed | 2 |
| `src/main/motion/simple_motion_correct_iter.f90`, `simple_motion_correct_iter_tester.f90` | the acceptance's statistic, the record's lines | 2 |
| `src/main/ctf/simple_ctf_estimate_fit.f90`, `simple_ctf_estimate_fit_tester.f90` | the joint fit of the surface, its counts, its tests | 3 |
| `src/main/ctf/simple_ctf_estimate_cost.f90`, `simple_ctf_estimate_cost_tester.f90` | a kernel's terms, if needed | 3 |
| `src/main/ctf/simple_ctf_estimate_iter.f90` | the record's lines, if needed | 3 |
| `scripts/tools/preprocess_bench.py`, `scripts/tools/preprocess_compare.py`, `scripts/tests/test_preprocess_bench.py` | the record's new count lines | 2, 3 |
| `docs/algorithms/motion_correction.md`, `docs/algorithms/ctf_estimation.md`, `docs/guides/preprocess_bench.md` | what was kept, for people | 4 |
| `AI_notes/policies/motion_correction_policy.md` | the contract of what was kept | 4 |
| `AI_notes/notes/planned/preprocess_joint_fits.md`, `preprocess_joint_fits_report.md`, `preprocess_card_port.md`, `AI_notes/notes/README.md` | Progress, the report, the card plan's two decisions, the index | 0 to 4 |

## Progress

- 2026-12-30, in session: written against `fea01481d` after reading `motion_align_batch` (both stages and
  `solver_terms`), `motion_patched`, `fit_patch_poly`, `movie_stack`'s `align_patches` and warped sums,
  `warp_stack_and_sum`, the acceptance in `motion_correct_iter`, the extractor's read of the model,
  `ctf_estimate_fit` (`fit_patches`, `fit_rows`, `rows_terms`, `fit_polynomial`), `simple_lm_solver`, the
  record lines of both families, `test_amplitude_by_shell`, and the tools named in section 6. What the check
  changed: the patch grids are 36 to 204 patches, not 25, so a joint round over all rows costs about what
  today's rounds cost together and no gain of host time is claimed; the comparison tool's verdict helper
  points at a removed clone; the old baselines are of an older base; the extractor reads the model's
  coefficients, not the stored offsets. Nothing was built or run for this plan beyond the estimate of
  section 1 and the reading of the records.
- 2026-12-30, in session: the maintainer ruled decisions 2, 3, 5, 7 and 8 as recommended, with "no launch".
  No run spec is written yet.
