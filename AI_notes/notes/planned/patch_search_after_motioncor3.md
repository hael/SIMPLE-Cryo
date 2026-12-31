# The patch search after a reading of MotionCor3

Status, 2026-12-31: carried out as the unattended run `patch_search_host` on the M5, launched that day at the
maintainer's word ("Commit and launch"); revised before the launch for the maintainer's review ("Pursue both parts
in the proposed order, but revise the plan before launch"), whose findings and what was done with each are the
second Progress entry. The maintainer asked for a reading of MotionCor3's source against the motion correction
on master (`53b8ff066`) before [the card port](preprocess_card_port.md), ruled that a question of method is
settled by a host run before the card run, which only ports, and took both questions the reading left into one
run ("Both in one run"). The same day he ruled that the fix of the patched CTF fit belongs to this plan ("The
astigmatism fix need to be part of this plan"): it is Part 0, made first. Decisions 1 and 13 are ruled. The
review agrees with decisions 2, 3 and 7 and puts conditions on 4, 5 and 6, which this text takes; decisions 8
to 12 are what the review asked to be specified, as I recommend them. None of 2 to 12 was ruled one by one:
the launch was given with them as recommended, and a later ruling of the maintainer overrides them. Base: the
head of `master` on the day of launch, recorded by the run (no pinned base: the maintainer's standing rule, a
departure from the plan guide). Machine: the M5, where the gallery is
(`/Users/hael/data2/preproc_mlx_project`).

## 1. Why

MotionCor3 1.2.4 was read in session on 2026-12-31 (`/Users/hael/src/MotionCor3` at `dd8b683`: the alignment,
the correction of a frame, the dose weights, the defects, the EER loader, the CTF search, the buffer pool).
Nothing of it was built or run. Against this code:

1. **Its search shares the peak with this code's discrete stage, not the algorithm.** A round shifts the
   frames, sums them, correlates each frame with the sum less that frame under a B-factor, and takes the
   highest sample in the middle 128 x 128 of the map with a parabola an axis (`CAlignStack`,
   `GCorrelateSum2D`, `CPeak2D`): `map_peak` here is the same peak. It ends when no shift moves by 0.1 pixel,
   where this code ends on the track's RMS change under a low-pass limit that moves. There is no continuous
   stage and no fit of a track in time.
2. **A patch is measured on more signal.** The grid is the user's (no default; 5 x 5 by custom). The patches
   are aligned one after another, and a patch's frames are summed in groups of four before they are
   correlated (`-Group 1 4`: one for the whole frames, four for the patches). A round gives every member its
   group's move; at the exit the summed shifts are interpolated linearly from the groups' centres to the
   frames, lose their spikes and are smoothed. Here a patch is 200 Angstrom or 200 work pixels and every
   frame is a measurement: on B, 12 x 13 patches of about 213 x 204 work pixels, a 25th of the electrons of a
   5 x 5 patch over four frames.
3. **No local model is fitted.** A pixel of a frame moves by the mean of that frame's patch shifts under
   `exp(-100 d)`, `d` the distance to the patch's centre over the frame's size; a patch whose shift is longer
   than the local RMS of the others is left out (`GCorrectPatchShift`, `CPatchShifts`). Its re-referencing
   subtracts the next patch's x from a patch's y (`CPatchShifts.cpp`, line 283).
4. **The warp reads the nearest sample**, by truncation; the read on a twice finer frame is switched off in
   the source. A frame is warped, transformed again and dose weighted: two transforms where this code has one.
5. **The dose weights are the same curve** at the same dose (the end of the frame). The voltage's factor is a
   line between 120, 200 and 300 kV; here it is 0.8 at 200 kV, 0.64 at 100 kV and 1 at any other voltage
   (`dose_weight_stack`), so a movie at 120 kV is weighted as one at 300 kV.
6. **Products this code does not have**: sums of the even and of the odd frames, a weight for the motion
   inside a frame (off by default there), and a stretch of the finished sum for anisotropic magnification.
7. **On the card** it transforms one frame a call with no batched plan, and the peaks are on the host.

Where the two differ in refinement this code is ahead (a fitted model with an acceptance test, a bilinear read,
patches in lockstep, batched transforms), and nothing of items 3, 4 and 7 is taken. What the reading puts in
question is the patch search. The instrumented runs of [the joint fits](../rejected/preprocess_joint_fits.md)'
base (five movies a list, the same motion code as `53b8ff066`) give its size:

| | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| patches a movie | 156 | 204 | 128 | 121 | 36 |
| frames | 24 | 54 | 54 | 27 | 50 |
| measured tracks about the fitted model, micrograph pixels RMS an axis | 1.1 | 1.1 | 2.7 | 2.3 | 0.9 |
| frames of patches whose continuous stage ran to its limit of outer iterations | 84 % | 26 % | 96 % | 89 % | 26 % |
| continuous rounds a movie | 120 | 221 | 144 | 120 | 102 |
| trial points a movie, thousands | 60 | 91 | 153 | 61 | 17 |
| a row's components, discrete and continuous | 4,620 and 4,978 | 4,972 and 4,793 | 7,113 and 7,056 | 4,783 and 4,793 | 5,694 and 6,092 |

Nine in ten of the patch search's rounds are continuous ones. The hypothesis: the continuous stage places to a
tenth of a pixel a maximum that noise has moved by a pixel or more, and more signal in the peak's search is
worth more than a finer search of the same peak. Two leads, neither a measurement of the field's error: the
fourth row counts patches that missed the outer convergence test (solves that reach their limit of trials are
counted apart), and in that run the joint fit ended on one model (0.063 pixel RMS apart at most) from either
start, after the same joint optimiser, which says nothing of the two starts under today's fit. Phase 0
measures it on the base: both tracks of one alignment through the production fit.

Part 0 does not come from that reading. The patched CTF fit gave every patch two unknowns, its two defoci, so
a patch of a few tiles fitted an astigmatism of its own and the two stored polynomials drifted apart. Ruled
2026-12-31: "We should not be fitting astigmatism individually for each CTF patch". Measured in session on the
25 movies of the gallery at `53b8ff066`: the polynomials' difference of defoci was off the micrograph's by 3 to
55 nm at some place of every movie. The patches' defoci are among the fields that judge Parts 1 and 2, so the
fix comes first and the base is measured after it.

## 2. Contract

Three parts. Part 0 is made first, and "the base" of every rule below is the head with Part 0. Parts 1 and 2
are each built on the last state that was not taken out. No program, parameter or key is added, and the
`ctfdoc`, the motion model, its file and the STAR file keep their form. The whole-frame search is not touched,
and neither is `fit_patch_poly`.

- **Part 0, one astigmatism for a micrograph's patches.** A patch fits one number, its mean defocus, within 1
  micron of the micrograph's mean and inside the fit's limits. The micrograph's half difference of defoci
  and its angle stand in the patch's phase table and are not fitted. One polynomial is fitted, of the
  patches' mean defocus; the two stored polynomials are that one with the half difference added to and
  taken from the constant term, so every reader of the `ctfdoc` is untouched. The micrograph's own fit, the
  costs, the solver and `fit_rows` are not touched.
- **Part 1, the patch search without its continuous stage.** The patches' tracks are what the discrete stage
  leaves; `fit_patch_poly` fits them as today. The patches' aligner prepares no rows for the continuous stage
  and holds none of its storage (the solvers, their boxes, the continuous band's rows). The whole frames keep
  both stages. The counts of the continuous stage in a movie's record are zero for patches, and the tests
  that hold the patches' continuous stage are rewritten to hold its absence.
- **Part 2, frames in groups.** The discrete loop stays one loop: the start shifts, the frames' rows and
  their shifts, the weighted reference (`sum_refs`), the peak, the low-pass limits, the convergence test and
  the limits of iterations are today's. What changes is what is correlated and what the track is fitted to:
  - A group is consecutive frames, by decision 9. Its **signal** is the plain sum of its members' shifted
    rows (a frame's row is searched without its weight today). Its **contribution** is the sum of its
    members' rows times the weights the reference was summed with. A round correlates the signal with the
    reference less the contribution, normalised by the energies of those two, and adds the peak's move to
    every member's shift. A member of zero weight adds to the signal and nothing to the contribution.
  - A group's **observation** is the mean of its members' shifts. Where a frame's track is replaced by its
    cubic today (at the start of every iteration after the first), the cubic is fitted to the observations:
    a group's terms are the means over its members of 1, t, t squared and t cubed, t counted from the fixed
    frame, and its weight is its count of frames. Every frame takes the cubic's value at its own time, and
    the track is referred to the fixed frame as today. A group of one frame is today's fit, bit for bit.
  - At the exit a grouped track is fitted once more, so that it leaves as a cubic and not in steps.
  - A group is invalid in an iteration as a row is today (its signal or the reference less its contribution
    without energy, or a correlation that is not finite): it does not move, its members' correlation is
    zero, and its patch's fit is off from then on. A patch whose fit is off leaves with every member at its
    group's observation.
  - A member's correlation is its group's. The patches' frame weights are given (the whole frames') and do
    not change during the search.
- **If Part 1 is taken out**, the groups hold in both stages. A solve of the continuous stage then finds one
  move of a group: its objective is the correlation of the group's signal at that move with the reference
  less the group's contribution, the reference frozen during the solve, and the normaliser and the
  derivatives are that objective's. The observation and the fit follow an outer iteration as above.
- **What the fit receives changes.** A grouped track is a cubic, so `gofx` and `gofy` hold what the patches'
  cubics leave about the field's model and no longer the measurements' scatter: the thresholds are the same
  numbers and a weaker test (decision 5). The record therefore gains the observations' RMS about the fitted
  model, in micrograph pixels an axis, beside `gofx` and `gofy`.

## 3. Decisions and rulings

1. **Both parts in one run, Part 1 first.** Ruled 2026-12-31 ("Both in one run"). Part 1 is a constant, and
   its outcome says which search Part 2 is built into.
2. **No key.** A part that stays replaces today's path; one that does not is taken out with its tests. The
   review agrees ("Keep one production path"). Waits for the word.
3. **The whole frames keep their search**, both stages, held by the identity rule. The review agrees. Waits.
4. **Two arms, pairs and fours.** The review agrees once the reference, the track's reconstruction, the
   invalid case and the tails are specified: decisions 8 and 9 and section 2. Waits.
5. **The acceptance thresholds stay** (`gofx` and `gofy` below 4 or 5 micrograph pixels) for the whole run.
   The review: keep them fixed, and validate false acceptance and the delivered motion before a part is
   promoted; that is section 5's planted study and its acceptance report. What the thresholds should become
   is the maintainer's after the report. Waits.
6. **What keeps a part**, in the review's words: Part 1 on demonstrated non-inferiority, Part 2 on a confirmed
   scientific gain or on a measured gain in seconds with sufficient scientific evidence. Section 4 says what
   each of those is here. Waits, with the margins of section 5 (guessed where marked).
7. **The card plan is not edited by the run.** The review agrees. Waits.
8. **The group's measurement is section 2's**: an unweighted signal, the weighted contribution taken out of
   the reference, the observation the members' mean shift, the cubic through the observations with the
   groups' mean powers of time. It is the review's preference; a weighted signal would be another estimator
   and is not tried. Waits.
9. **A size is used only where it leaves 12 full groups** (three times the cubic's terms, the rule for single
   frames today): single frames below 24 frames, pairs from 24, fours from 48 in the four-frame arm. Groups
   run from frame 1 and the last keeps what is left. On the gallery B and S40 take pairs in both arms; R,
   S20 and C tell the arms apart. The review's option. Waits.
10. **The planted movies count time as the exposure's fraction.** The testers' movie has its drift and local
    terms in frames from the fixed frame, some of them quadratic, and finds a frame's coordinates in three
    rounds of a fixed point. At 8, 24 and 54 frames its largest local displacement is 3.7, 16 and 52 native
    pixels and the three rounds are 0.00005, 0.012 and 0.95 pixel from the converged coordinates (the
    review's table, recomputed in session). With time scaled by 8 over the frame count the three lengths
    hold 3.7, 4.4 and 4.7 pixels and the rounds stay within 0.0001. So: the same total motion at every
    length, the 8-frame movie unchanged bit for bit, and a second trajectory with fast early motion (half
    of the motion in the first eighth of the exposure, an exponential approach; guessed). Waits.
11. **A distance between two methods has no better side and is no gate.** The model's fields (`local_px`,
    `local_rms_px`, `export_px`, `export_rms_px`, `total_px`, `total_rms_px`, `raw_patch_px`) and the
    micrograph's (`intg_rms`, `intg_max`, the lattice fields `intg_*`) are reported in both parts, beside the
    largest such distance between two of the base's seeds; `intg_rms` gates neither part. A changed patch
    decision between two methods is a row of the acceptance report, not a failure. On real data the
    judges are the CTF fields and the ring correlation, and a ring band that does not judge is no evidence:
    a part whose case is "no loss" needs band 1 to judge, and is **held** for the maintainer where it does
    not. This takes Part 1's gate on the model's fields out of the first text. Waits.
12. **Part 2's gain is one endpoint, named now and confirmed on fresh seeds** (section 5, "Primary
    endpoint"). A gain at some condition after looking at two arms and three noise levels keeps nothing.
    Waits.

13. **Part 0 is in this run and comes first.** Ruled 2026-12-31 ("The astigmatism fix need to be part of this
    plan"). The change was made and tested in session on `53b8ff066` (the third Progress entry); the run
    applies it, holds it to its own rule and measures the base after it. No key: a patch has no astigmatism
    of its own to switch on. If Part 0 fails its rule it is taken out, the base is the head as it is, and
    the run goes on.

Defaults taken without a question: seeds 1 to 8 for a planted comparison and 101 to 116 as the fresh ones; the
two higher noise levels as "high noise"; the first sixth of the frames as "early"; the fresh seeds judged
alone, never pooled.

Not in this plan: the card (nothing under `src/main/mlx`, no `*_mlx.f90`); the whole-frame search; the
polynomial's terms and its fit (`fit_patch_poly`), the patch grid and the patch size; the thresholds; the warp
and the sums; the CTF fit beyond Part 0 (the micrograph's search and fit, the costs, the solver, the patches'
grid, the `ctfdoc`'s form); the voltage's factor of item 5 (a small change of its own if the maintainer wants
it); the three products of item 6.

## 4. What each part is judged by

Section 5 defines the rules. A gate that fails takes the part out; it never stops the run. Gates of no loss
are held against the **original base**, with margins frozen as numbers in Phase 0, so two parts cannot each
spend the margin; the comparison with the last state is reported, for attribution, and is what Part 2's gain
is measured against.

| Rule | Part 1 | Part 2 |
| --- | --- | --- |
| Identity | gate: the whole frames' drift and weights unchanged; nothing changes with `mcpatch=no`; the first grid's tracks and fit are those Phase 0 saved from the base's discrete stage | gate: the first two; a movie of fewer than 24 frames keeps every product of the last state |
| Thread | gate | gate |
| Truth | gate | gate |
| Planted study, delivered field | gate: "better" or "within the margin" of the base at every condition | the same |
| False acceptances in the planted study | reported; more than the base's holds the part | the same |
| Quality (the CTF fields) | gate | gate |
| Ring correlation | gate in a band that judges | the same |
| Distances, the patch decisions (decision 11) | reported | reported |
| Time | gate: no loss against the base | gate: no loss against the last state |

Part 0 is judged apart, by its own rule of section 5, against the head as it is: it is kept or taken out,
never held. Parts 1 and 2 end in one of three ways.

- **Taken out**: a gate fails, or (Part 2) every gate holds and it shows neither gain. Its code and tests
  go, and its numbers go into the report as a negative result with the mechanism where one is found.
- **Held**: every gate holds (and Part 2 shows a gain), but the evidence for promoting it is not there:
  the part needs band 1 and band 1 does not judge, or the planted study counts more false acceptances than
  the base's. Part 1 needs band 1 always; Part 2 needs it when its gain is the seconds alone. A held part
  stays in the tree, the next phase builds on it, and the report puts it to the maintainer first, with the
  evidence there is. If the maintainer then rejects a held Part 1, Part 2 goes with it.
- **Kept**: every gate holds and nothing holds it. For Part 2 the gain is the primary endpoint "better" at
  seeds 1 to 8 and again at the fresh seeds, or the gain in seconds of the time rule.

## 5. Acceptance

Lists and blocks as in the last three runs: the first five movies of B, R, S20, S40 and C; the scientific block
is the first two of each at `nthr=30`, the timing block all five. S20 and S40 are two fractionations of the
same five movies: reported apart and counted once, as their mean, so a rule counts four lists (B, R, S, C).
Tools: the repository's `scripts/tools/preprocess_compare.py` (`--identity`, `--thread-identity`, `--spread`,
`--within`) and `scripts/tools/preprocess_bench.py quiet`, and the last run's kept tools, lists and plants
under `K0 = /Users/hael/agent_runs/preprocess_joint_fits/scratch/keep`. The kept tools name that run's folders,
a clone that is gone, and that run's rules: Phase 0 copies them into this run's scratch, points them at its own
root and clone, changes them as Phase 0 lists, and shows every verdict to fail its planted fault. The baselines
under `K0/frozen` are of an older base and are not used.

**A paired comparison has three outcomes**, the first that holds. With the differences taken so that above zero
is worse, their mean `m`, its standard error `s` and a margin `d` frozen before the data: "better" when
`m + 2s < 0`; "within the margin" when `m + 2s < d`; else "inconclusive or worse". A planted comparison that is
inconclusive at seeds 1 to 8 is run at the fresh seeds and judged on those alone.

- **Part 0 (hard).** Against the unchanged head, on the scientific block at seed 1 and one thread, from the
  comparison's `--identity` table: `changed_products` names the CTF document and its diagnostic image at
  most, and `mean_um`, `astig_cos_um`, `astig_sin_um`, `phase_rad`, `ctfres`, `ctfcc`, `icefrac`, `drift_px`
  and `weights` differ by zero (the micrograph's fit and everything before it are the head's). In every
  movie's document the two polynomials differ by the micrograph's difference of defoci in the constant
  term and by nothing else, within 0.00001 micron; the unchanged head fails this, which is the check's
  planted fault. Truth: the suite `ctf_fit` of `unit_image` recovers its planted defocus, astigmatism and gradient within
  the bounds asserted today, with the assertion that the patches have the micrograph's astigmatism at
  every place, which fails on the unchanged head. Reported: how far the surface of the patches' mean
  defocus moved (RMS and largest a movie; in session 0.1 to 2.7 nm RMS and 8.1 nm at most) and the seconds
  of the patch refinement. The patches' fields `major_grid_um` and `minor_grid_um` change by design (by
  0.005 to 0.030 micron in session) and judge nothing here; the baseline below is taken after Part 0.
- **Baseline (Phase 0, measured).** The base at seeds 1 to 10 on the scientific block, frozen as their spread
  without a held-out test (the form ruled in the last run). The base's seeds 11 to 16 are run on a list only
  when the quality rule asks for the base's second set of eight there.
- **Identity (hard).** At one thread against the previous state's runs, from the comparison's table:
  `drift_px` and `weights` differ by zero and `drift_idle_px` by zero where the table has it (it is written
  only for movies with idle frames), and the scientific block with `mcpatch=no` has no changed product.
  Part 1: on the grid every movie searches first, the patches' tracks and the fit's coefficients equal the
  ones Phase 0's scratch build saved after the base's discrete stage. Part 2: the planted movies of 8 and
  of 23 frames, which are searched frame by frame, give the same bytes of tracks and model in the last
  state's build and in this one (the gallery has no movie below 24 frames). An item that should be
  identical and is not is explained or the change is restored; it is never rerun until it passes.
- **Thread.** `--thread-identity` between 1 and 30 threads on every list at every phase's exit, read by the
  kept `thread_verdict.py`: every movie keeps its patch decision (a decision that changes with the team
  fails, as before) and `changed_products` names nothing but the thumbnail (a declared failure of the base
  on this build).
- **Truth (hard).** The planted values of the suites `motion alignment`, `motion patches`, `movie stack`,
  `motion iterator` and `particle extractor` are recovered within the bounds asserted today. An assertion
  that the patches' continuous stage runs is rewritten for what a part does; a bound on a recovered value is
  never widened, and a part that cannot meet one is taken out.
- **Planted movies (decision 10).** The testers' fixture gives a movie of any frame count with time scaled
  to the exposure, and the stress trajectory. Held by the run: the 8-frame movie's frames are the same
  bytes from the base's build and from the changed fixture. Held by a test: at every length and trajectory
  a frame's coordinates are within 0.0001 native pixel of the fixed point run to convergence (a movie takes
  the rounds it needs; the 8-frame one keeps its three).
- **Planted study.** The kept harness (`K0/plants/instr.diff`) corrects the planted movie on one grid and
  scores the fitted polynomial; it is rebuilt on the iterator, so that a run is production's (the acceptance
  test, the retry on the halved grid, the fall-back to the whole frames' drift) and the model is read back
  from its file. A run gives, in native pixels RMS over the frames and a 5 x 5 grid to the detector's
  corners: the **fitted** field's error (the polynomial, whatever the decision); the **delivered** field's
  error (drift plus the local model where it was accepted, the drift alone on fall-back), over all frames
  and over the early ones; the decision and the grids searched. A **false acceptance** is an accepted model
  whose delivered error is above the error of the drift alone. Conditions: the two trajectories at 8, 24 and
  54 frames under white noise at three levels, eight seeds each, the states on the same data. The levels
  are calibrated on the unchanged base, a frame count and trajectory at a time, to a quarter, a half and
  nine tenths of the frames in patches at the continuous stage's outer limit, and frozen in Phase 0 with the
  fractions achieved and the base's `gofx` there; a candidate, which may have no such counter, never moves
  them. The base is run twice on every movie, the second time under another draw of its start shifts: the
  deviation of the two draws' paired difference is what an unchanged method shows. Margin of a condition:
  a twentieth of the base's mean delivered error there (guessed; the last run's fraction) or one and a half
  of that deviation (measured), whichever is larger, frozen as a number; so no part is taken out for less
  than the base differs from itself. The base's count of false acceptances is the larger of its two draws'.
  The stress trajectory is a condition of the gate; the early frames' error is reported.
- **Primary endpoint (Part 2 and its arm).** The mean, paired by seed, of the delivered error's relative
  difference from the last state, over the fractionated trajectory, the frame counts at which the arm groups
  frames and the two higher noise levels. A pair in which the candidate fell back counts zero when it is
  below zero; a condition both arms search alike (24 frames) counts once and does not choose between them.
  "Better" at seeds 1 to 8 is a lead; it keeps Part 2 only when it is "better" again at the fresh seeds.
  The arm: the one that is "better" than the other on the endpoint at 54 frames, at both sets of seeds;
  else the one with fewer matched patch-search seconds on R, S and C; else pairs, the smaller change. Both
  arms pass every gate before one is chosen.
- **Quality.** `--within` against the baseline on the scientific block at seed 1. A CTF field outside sends
  both states to seeds 2 to 8 on that list; their means may differ by three of the base's deviations or the
  field's tolerance, whichever is larger, and the base's own two sets of eight (seeds 1 to 8 and 9 to 16)
  are compared by the same rule first (where the base fails against itself the field judges nothing on that
  movie). A defocus field that then differs by more than 0.01 micron stops the run. `ctfres` and `ctfcc`
  fail on the worse side only. The fields of decision 11 are reported with the base's own distance beside
  them.
- **Ring correlation.** As in the last run (`ring_table.py`, `ring_verdict.sh`): the correlation by shell of
  the sums of the even and of the odd frames under the movie's one model, from a scratch build, in two bands
  (1/20 Angstrom to 0.75 of Nyquist, 0.75 to 0.9), on the 20 movies of the timing block, a candidate against
  the base. Margin of a band: twice the largest difference of a list's value between two of the base's seeds
  1 to 4, and 0.001 at least (guessed; the last run's). Movies of independent noise of B's and of C's
  geometry go through the whole correction in each state and give its floor: groups put even and odd frames
  into one shift, and the last run's joint fit raised band 1 on noise from 0.0015 to between 0.0022 and
  0.0030. A band has four results: the measurement failed (a movie, a band, a seed or a noise table is
  missing: mended and run again, never a pass); it does not judge (the two floors differ by more than its
  margin); it judges and holds; it judges and fails. Band 1 is the one section 4 asks for.
- **Acceptance of the patch model (reported).** For the 25 movies at seed 1: the decision, the grids and the
  patches searched in each state. For every movie whose decision or grid changes: `gofx` and `gofy` and the
  observations' RMS in each state, the patch search's seconds, `ctfres`, and that movie's ring correlation
  in both bands. A lower RMS alone clears nothing: a changed decision is read on the image.
- **Time.** Timing block at `nparts=1`, `nthr=4` and `nthr=30`, two runs each under `quiet`. Two metrics,
  each with its own floor a list and thread count: `worker_s - read_s` and the record's `patch search`. A
  floor is the base's two runs' relative difference in that slot (measured, Phase 0), never below 2 %
  (guessed). A loss: `worker_s - read_s` above the reference's by more than its floor on any of the four
  lists at either thread count. Part 2's gain in seconds: `patch search` over the **matched** movies (those
  that searched the same grids in both states) below the last state's by more than its floor at both thread
  counts on three of the four lists, a list counting with three matched movies or more; a loss voids it.
  Reported: production time over all movies beside the matched time (a retry that is avoided saves seconds
  and says nothing of the kernel), and a movie's counts, each by itself: outer iterations of each stage,
  searches (of a frame or of a group), maps inverted, rows shifted, trial points and solves at their limit.
  A hypothesis, not a gate: Part 1 takes the patch search's rounds from 100 to 220 a movie to about 10, and
  Part 2 divides the maps inverted by the group's size while the rows shifted and summed stay.

## 6. Common rules and stop conditions

- No new parameter. No floor, tolerance or bound relaxed. Comments are self-contained. Formatters on the
  touched Fortran files only. No commit, no push: the diff is the hand-over. A file outside the table gets a
  row first, with its reason in Progress.
- A guessed bound never stops the run: it is measured, set and recorded. A margin of section 5 is frozen in
  Phase 0, as a number taken from the base, and not moved after a phase's data are seen.
- Stops: the gallery is absent; an identity rule fails and neither an explanation nor a restore mends it; a
  defocus field moves by more than 0.01 micron over eight seeds; an instrument's verdict cannot be made to
  fail its planted fault in Phase 0.
- No ruling waives the truth rule, the thread rule or the identity rule.

## 7. Phases

- **Phase 0, Part 0, the base and the instruments.** Clone the head; Release with tests on the Pixi compiler,
  without MLX; fast gate, `unit_motion`, `unit_image`; the scientific block at seed 1 and one thread, the
  reference of Part 0's rule.
  *Part 0:* the one change of the tree in this phase, made before anything else is measured: the fit, its
  tester's assertion, the page for people and the policy's paragraph; then Part 0's rule. The base is the
  tree as Part 0 leaves it (or the head, if Part 0 is taken out), built once and never rebuilt.
  *The base's numbers:* the scientific block at seeds 1 to 10 and at one thread, with and without
  `mcpatch=no`; the timing block twice at 4 and at 30 threads with both metrics' floors; from a scratch
  build, the half sums on the timing block at seeds 1 to 4, the ring correlation by band and the noise
  movies' floor; the alignment's counts a movie.
  *The planted movies:* the fixture's change of decision 10 in the scratch tree, with its two checks (the
  8-frame bytes, the converged coordinates); the noise levels calibrated, the base's two draws, the margins.
  The change moves into the tree unaltered, with its test, as Phase 1's first edit.
  *What Part 1 would remove, measured on the base, after the frozen file is written:* a scratch build saves
  a patch's track after the discrete stage beside its final one, from one alignment, and puts each through
  `fit_patch_poly`. On the timing block at seed 1: the two fields' difference (RMS and largest, micrograph
  pixels), both `gofx` and `gofy`, and a patch's track change, apart for patches that met the outer test
  and for those that did not. On the planted movies at every condition: both fields' errors. It predicts
  Part 1 and decides nothing.
  *The instruments' verdicts*, each shown by its exit status to pass what is right and to fail a planted
  fault:

  | Instrument | Changed to | Planted fault |
  | --- | --- | --- |
  | `quality_verdict.py` | this run's rule: the CTF fields judged, decision 11's reported, no exemption of an older run | a CTF field outside goes to the seeds; a defocus shift above 0.01 micron over eight seeds gives the stop's status; an outlying distance and a changed decision are reported and fail nothing |
  | `identity_verdict.py`, `thread_verdict.py` | this run's identity rule; a table without `drift_idle_px` | one product changed; a decision changed between the thread counts |
  | `calibrate.py`, the harness | the frame count and the trajectory in the inputs, in the cache's names and in the frozen table; the iterator's decision; both errors | a field moved by 0.3 pixel is reported as 0.3; without noise the planted field is recovered at every length and trajectory, the error recorded; a model accepted on a field it does not hold counts as a false acceptance |
  | `time_table.py` | both metrics, a named reference state, matched movies | a patch-search gain beside a worker-time loss is a loss |
  | `ring_verdict.sh`, `noise_floor.py` | a named reference state; the four results, each with its status; every expected movie, band and seed required | a missing noise table is a failed measurement, not a pass; equal images; independent noise |

  Exit: Part 0's rule, item by item, and its outcome; the frozen file with every tolerance, margin, floor
  and noise level and its origin; the base's numbers and the two tracks' comparison in Progress; every
  verdict's two statuses.
- **Phase 1, Part 1.** The patches' aligner ends after its discrete stage and holds nothing of the
  continuous one; the record's counts; the tests.
  Exit: Part 1's column of section 4, each rule with its number, and its outcome of the three.
- **Phase 2, Part 2.** The groups in the patch search, in the form section 2 and Part 1's outcome give; both
  arms measured; the record's counts and the observations' RMS. Its tests, with planted values from outside
  the code: a group's reference against a sum made from the non-members alone, under strongly unequal
  weights, a zero weight and a short tail, and unchanged beyond rounding when a member's row is changed;
  the sizes and the groups at 23 and 24, 47 and 48 frames, an odd length, a tail, the group that holds the
  fixed frame; an invalid group; the same bits for any batch size and team; the stress trajectory, with
  the early frames' error; and, through the iterator on movies of 24 frames or more, a sound fit on the
  first grid, a retry, the fall-back and a motion the model does not hold, each with its decision and its
  delivered field.
  Exit: Part 2's column of section 4 for the arm chosen, the other arm's numbers beside it, and its outcome.
- **Phase 3, closing.** The final tree against the original base on every rule of section 4, as one table
  (the cumulative loss or gain); the page for people and the policy for what stays; the text proposed for
  the skills, not applied; the report (`patch_search_after_motioncor3_report.md`) in the guide's order,
  with a held part's question first, Part 0 with its numbers, what the thresholds now test (decision 5),
  what a part changes for the card port's Phase 1, and a commit message.
  Exit: `scripts/check_tree.sh`, the fast gate, `unit_motion`, `unit_image` and the thread rule pass on the
  final tree.

### File table

The first column names the files, the last the phases that may edit them. The middle column holds no file
name. A tester beside a listed source is covered with it.

| File | What | Phases |
| --- | --- | --- |
| `src/main/ctf/simple_ctf_estimate_fit.f90` | Part 0: what a patch fits and the two polynomials; its tester's assertion | 0 |
| `docs/algorithms/ctf_estimation.md` | Part 0, for people | 0 |
| `AI_notes/policies/phase_shift_ctf_policy.md` | Part 0's contract | 0 |
| `src/main/motion/simple_motion_align_batch.f90`, `simple_motion_align_batch_kernels.f90` | the stages a caller asks for, the groups' signals, contributions and fit, the counts, their tests | 1, 2 |
| `src/main/motion/simple_motion_patched.f90` | what the patch search asks of the aligner, the observations' RMS; its tests | 1, 2 |
| `src/main/motion/simple_movie_stack.f90` | the hand-over to the patch search, if it changes; its tests | 1, 2 |
| `src/main/motion/simple_motion_correct_iter.f90` | the record's lines; the iterator's grouped cases in its tests | 1, 2 |
| `src/main/commanders/test/simple_test_motion_fixture.f90` | the planted movie at any frame count and its stress trajectory, shared by the testers | 1, 2 |
| `src/defs/simple_defs_motion.f90` | a constant the motion modules export, if a part needs one | 1, 2 |
| `scripts/tools/preprocess_bench.py`, `scripts/tools/preprocess_compare.py`, `scripts/tests/test_preprocess_bench.py` | the record's count lines | 1, 2 |
| `docs/guides/preprocess_bench.md` | the record's lines, with their reader | 1, 2, 3 |
| `docs/algorithms/motion_correction.md` | what stays, for people | 3 |
| `AI_notes/policies/motion_correction_policy.md` | the contract of what stays | 3 |
| `AI_notes/notes/planned/patch_search_after_motioncor3.md`, `patch_search_after_motioncor3_report.md` | Progress and the report | 0, 1, 2, 3 |
| `AI_notes/notes/README.md` | the index | 3 |

## Progress

(one entry a phase, written by the run)

- 2026-12-31, in session: written against `53b8ff066` after reading `motion_align_batch` (`align_batches`,
  both stages, `map_peak`, `fit_track`) and the last run's records and journal. Checked on that code: the
  whole frames and the patches each make their own aligner (`movie_stack%align`, `motion_patched`), so a stage
  can be left out for one of them; a track's cubic is fitted only from 12 frames on; the planted movie of the
  testers has 8 frames. Checked on disk: the tools section 5 names exist under `K0/tools` and in `scripts/tools`.
- 2026-12-31, in session: revised for the maintainer's review of the same day. Every finding was checked in
  the source or recomputed, and every one holds. (1) The two leads of section 1 do not measure the field:
  the count is `COUNT_C_BOUND`, of the outer test, and solves at their limit are `COUNT_C_SOLVES_BOUND`;
  Phase 0 now measures both tracks of one alignment through the production fit. (2) The reference is summed
  with the frames' weights and the kernel takes a row out as its weight times the row
  (`row_corr_spectrum`), which no sum of rows under unequal weights satisfies: section 2 names the signal
  and the contribution apart, and Phase 2 tests the reference against the non-members' sum. (3) "Fitted as
  today" left the track undefined: the cubic is fitted at the start of an iteration, never after the last
  move, and a common move keeps the members' start draws apart; section 2 now defines the observation, the
  fit and the exit, decision 9 the sizes and the tail. (4) The fixture's table was recomputed and agrees to
  the digit; decision 10. (5) The kept harness fits one grid and never reaches the iterator's retry and
  fall-back, and the iterator's fixtures have six frames: the study is rebuilt on the iterator and scores
  the delivered field and false acceptances. (6) One endpoint with fresh seeds, gates against the original
  base, two floors, matched movies, counts apart, "held" where band 1 does not judge or false acceptances
  rise. (7) Read in the kept
  tools: the quality rule's exemptions are that run's and only CTF fields reach its eight-seed rule; the
  calibration's cache has no frame count; the time table has one metric; `ring_verdict.sh` returns 0 when
  `noise_floor.py` fails, since no band is then marked as judging. Phase 0's table. My own addition: a
  grouped track is a cubic, so the thresholds test less than they did (section 2, decision 5). Where I
  went beyond the review: decision 11 takes the model's fields out of Part 1's gates; section 4 adds the
  outcome "held"; the planted margin has a measured floor, the base against another draw of itself.
- 2026-12-31, in session: Part 0 added at the maintainer's word. The change was made in a scratch clone of
  `53b8ff066` (Pixi gfortran 15.3, Release, no MLX) and is kept as a patch of four files (the fit, its
  tester, the page for people, the policy) at
  `/Users/hael/agent_runs/ctf_patch_astig/patches/0001-patch-fits-mean-defocus.patch`, with the tools that
  measured it beside it; the same patch is in the checkout's `.codex/review/ctf_patch_astig`. There:
  `fit_patches` has one unknown a patch and adds the micrograph's half difference to the phase table
  (`chi0 + astig*basis(:,2)` from `ctf_phase_basis` at the micrograph's angle); `fit_polynomial` fits the
  patches' mean and writes the two polynomials from it. The new assertion failed on the base (the patches'
  astigmatism 9.0 and 7.7 nm off the micrograph's in the two planted cases) and passes with the change;
  `unit_image` 1078 of 1078, `unit_motion` 1125 of 1125, fast gate 15 of 15. On the gallery (25 movies, seed
  1, 30 threads) only the CTF document changed, the micrograph's fit was identical on every movie, the
  polynomials' difference of defoci was off the micrograph's by 3 to 55 nm before and by 0 after, the
  surface of the mean defocus moved by 0.1 to 2.7 nm RMS (8.1 nm at most), and the patch refinement took
  4.0 to 12.8 ms a micrograph against 4.6 to 14.4 (single runs). Not run in session: Linux, a build with
  MLX, Debug, the simulated workflows. The skill simple-main-ctf has three sentences to change; a run does
  not edit skills, so they go into the report (`0002-skill-simple-main-ctf.patch` beside the first).
