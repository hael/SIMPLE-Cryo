# The patch search after a reading of MotionCor3

Status, 2026-12-31: carried out by the unattended run `patch_search_host` on the M5 that day, all four phases
done (the results are in Progress below; the report written at the close was deleted the same day). Part 0 is
kept; Parts 1 and 2 were taken out by their gates. The maintainer ruled on the result the same day ("I want to
keep the continuous patch search and I want the one astigmatism fix"): the patch search stays as it is, both
stages on every patch, and Part 0 goes in. Open: the maintainer's read of Part 0 in his checkout (the Linux
gate passes), a build with MLX, and closing this note. The run was launched at the maintainer's word ("Commit
and launch"); revised before the launch for the maintainer's review ("Pursue both parts in the proposed order,
but revise the plan before launch"), whose findings and what was done with each are the second Progress entry.
The maintainer asked for a reading of MotionCor3's source against the motion correction on master
(`53b8ff066`) before [the card port](preprocess_card_port.md), ruled that a question of method is settled by a
host run before the card run, which only ports, and took both questions the reading left into one run ("Both
in one run"). The same day he ruled that the fix of the patched CTF fit belongs to this plan ("The astigmatism
fix need to be part of this plan"): it is Part 0, made first. Decisions 1 and 13 are ruled. The review agrees
with decisions 2, 3 and 7 and puts conditions on 4, 5 and 6, which this text takes; decisions 8 to 12 are what
the review asked to be specified, as I recommend them. None of 2 to 12 was ruled one by one: the launch was
given with them as recommended, and a later ruling of the maintainer overrides them. Base: the head of
`master` on the day of launch, recorded by the run (no pinned base: the maintainer's standing rule, a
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
- 2026-12-31, Phase 0 of the run `patch_search_host` (unattended, the M5): Part 0 is **kept**, the base is
  measured, the instruments and verdicts are shown, the frozen file is written. `ROOT` is
  `/Users/hael/agent_runs/patch_search_host` and `K` is `ROOT/scratch/keep`. Files changed in the repository:
  the four of Part 0 (`src/main/ctf/simple_ctf_estimate_fit.f90`, its tester,
  `docs/algorithms/ctf_estimation.md`, `AI_notes/policies/phase_shift_ctf_policy.md`) and this plan.
  - *The base (R4, no pin).* The head at the launch is `6a1dde64c`; from `53b8ff066`, which the plan was
    written against, it differs in six notes under `AI_notes/notes` and in no code. Every tree is built in
    the repository's Pixi environment (gfortran 15.3.0, conda-forge gcc 15.3.0-8; cmake 4.5.1) without MLX:
    `cmake -S <src> -B <tree> -DCMAKE_BUILD_TYPE=<Release|Debug> -G 'Unix Makefiles' -DBUILD_TESTS=ON
    -DUSE_GTK=ON -DUSE_MLX=OFF -DPython3_EXECUTABLE:FILEPATH=$CONDA_PREFIX/bin/python3
    -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON -DCMAKE_Fortran_FLAGS=-nodefaultrpaths -DCMAKE_INSTALL_PREFIX=<tree>`
    (Debug with `-DSIMPLE_DEBUG_TRAPS=OFF`), `make -j12`, install, `scripts/run_fast_gate.sh`
    (`K/tools/pixi_build.sh`). The machine's load was 5.3 at the start, from other jobs. The repository with
    Part 0: Release (`repo/build`) and Debug (`repo/build_debug`), no warning, fast gate 15 of 15 each;
    `scripts/check_tree.sh` passed. The base is a copy of that tree, `K/src_base`, built once into
    `K/build_base` (Release, no warning, fast gate 15 of 15; its first gate stopped on the copy alone, which
    lacked `.claude/settings.json` for the static gate, and passed once the folder was copied). On it
    `unit_motion` 1125 of 1125 and `unit_image` 1078 of 1078 (`K/logs/p0_units`). The suites cost, in seconds:
    `motion alignment` 0.50, `motion patches` 0.34, `movie stack` 1.15, `motion iterator` 0.55, `particle
    extractor` 0.46. Peak memory of a list's worker in the timing block: R 27.1 GiB, S20 10.5, S40 7.6, B 5.5,
    C 2.6.
  - *Part 0, kept (R16; the rule of section 5).* The patch applied cleanly with `patch -p1` and the formatter
    changed nothing; the head did not hold it (R4). Truth: the head with the tester's new assertion alone
    (`K/src_p0test`, `K/plants/p0test.diff`) fails `unit_image suite=ctf_fit`, 2 of 27, status 1; with the
    change the suite passes 27 of 27 and `unit_image` 1078 of 1078, status 0. Identity, the scientific block at
    seed 1 and one thread against the head's on the five lists: `identity_verdict.py part0` status 0 on ten
    movies; `changed_products` names `_ctf.txt` alone, and `mean_um`, `astig_cos_um`, `astig_sin_um`,
    `phase_rad`, `ctfres`, `ctfcc`, `icefrac`, `drift_px` and `weights` are zero. The two tools were shown
    first: the comparison and the verdict on the head against itself give 0, against a copy with one pixel of
    a micrograph changed 1 (`_intg.mrc` named), against a copy with a `dfx` moved 1 (the fields named). The
    documents: `astig_verdict.py` (the session's `astig_report.py` with an exit status: the polynomials'
    difference is the micrograph's within 0.00001 micron at every grid point and coefficient by coefficient)
    gives 1 on the head against itself on every list, where the two polynomials are 2.7 to 34 nm off, and 0
    on the change, 0.0000 nm on all ten documents. Reported: the surface of the mean defocus moved by 0.18 to
    2.66 nm RMS and 6.72 nm at most; `major_grid_um` and `minor_grid_um` moved by up to 0.020 and 0.019
    micron; the patch refinement took 0.014 to 0.107 s a movie against 0.017 to 0.130 (one thread, single
    runs, one outlier of 0.468 on the head). Tables `K/tables/p0`, runs `K/runs/{head,part0}_<list>_sci_s1_t1`.
  - *Re-read against the head, by routine name: nothing moved.* `new` (one type; `fitshifts` from
    `3*POLYDIM` = 12 frames), `alloc_batch` (rows of the larger band; `lm` and its boxes for every row),
    `align_batches` (`gather_windows`, `fill_rows`, `start_shifts`, `align_discrete`, `fill_rows` again,
    `align_continuous`), `sum_refs` (the weights saved in `wref`), `map_spectrum` and `row_corr_spectrum`
    (the reference less `fw` times the row; valid by two energies), `align_discrete` (3 to 10 iterations,
    `fit_track` at the start of an iteration after the first, an invalid row switches the fit off, the end
    on a change below half a pixel, two low-pass limits), `align_continuous` (`COUNT_C_BOUND`,
    `COUNT_C_SOLVES_BOUND`), `fit_track`, `map_peak`; `det_shifts` makes the patches' aligner with the whole
    frames' weights and `fit_about` hands over to `fit_patch_poly`; the thresholds 4 and 5, the retry and
    the fall-back in `iterate`; the iterator's tester has six frames; `planted_movie` is 362 x 238 with 8
    frames and three rounds.
  - *The base's numbers.* (1) Thread rule (R12 confirmed): seed 1, one thread against 30, the five lists:
    `thread_verdict.py` status 0 on ten movies; the comparison's own status is 1 on R, S20, S40 and C for
    `_thumb.jpg` alone and 0 on B. (2) Baseline: seeds 1 to 10 at 30 threads, `K/frozen/baseline_<list>.json`;
    every movie has one decision, accepted on its first grid (12 x 13, 17 x 12, 11 x 11, 11 x 11, 6 x 6); the
    largest distance between two seeds is 0.00002 to 0.0005 micron on `mean_um`, 0.0003 to 0.010 on
    `major_grid_um`, 0.15 to 4.4 pixels on `local_px` and 0.03 to 0.45 on `intg_rms`. (3) Seed 1 at one
    thread with `mcpatch=no`: `K/runs/base_nopatch_<list>_sci_s1_t1`. (4) The timing block, 20 quiet runs
    (one attempt, S40 at 30 threads, was refused with 2.25 cores in use outside, judged nothing and was run
    again): seconds over a list of five movies, the two runs, for `worker_s - read_s` and for `patch search`:

    | Slot | worker, 4 threads | patch, 4 threads | worker, 30 threads | patch, 30 threads |
    | --- | --- | --- | --- | --- |
    | B | 11.884, 11.906 | 3.652, 3.664 | 5.273, 5.197 | 1.142, 1.127 |
    | R | 42.170, 41.113 (floor 0.0254) | 7.007, 6.915 | 18.234, 18.192 | 2.287, 2.298 |
    | S (S20 and S40 as their mean) | 16.813, 16.600 | 5.729, 5.690 | 6.954, 6.751 (floor 0.0297) | 1.744, 1.675 (floor 0.0401) |
    | C | 4.746, 4.775 | 1.594, 1.596 | 2.245, 2.269 | 0.611, 0.622 |

    A floor is relative to the reference's mean and is 0.02 where none is given. The patch search is 13 to 34
    per cent of the judged time (R the least). By step: `K/tables/time_base.csv`. (5) From the instruments' tree, the timing
    block at seeds 1 to 4 and 30 threads: the half sums add up to the sum for the CTF on all 100 movies
    (largest difference 7e-7 of the image's scale); the ring correlation a list, band 1 and band 2 at seed 1:
    B 0.0647 and 0.0149, R 0.1202 and 0.0252, S 0.0778 and 0.0288, C 0.1280 and 0.0891; its largest
    difference between two seeds is 0.00003 to 0.00055, so every margin is the minimum 0.001 but S20's band
    2, 0.001107. The noise movies (five of B's geometry, five of C's; the patch model taken on all ten): band
    1 +0.00147 (standard error 0.00046) and +0.00146 (0.00141), band 2 +0.00001 (0.00049) and +0.00129
    (0.00091). The alignment's counts a movie, seed 1 (`K/tables/base_counts.csv`):

    | List | Frames | Patches | Discrete trials | Continuous rounds | Continuous trials | Solves on their limit | Frames of patches at the outer limit | Patch search, s |
    | --- | --- | --- | --- | --- | --- | --- | --- | --- |
    | B | 24 | 12 x 13 | 17,950 | 120 | 59,590 | 101 | 84 % | 0.25 |
    | R | 54 | 17 x 12 | 44,400 | 221 | 91,160 | 110 | 26 % | 0.50 |
    | S20 | 54 | 11 x 11 (one movie retried on 6 x 6) | 62,950 | 144 | 152,500 | 234 | 96 % | 0.52 |
    | S40 | 27 | 11 x 11 | 23,450 | 120 | 61,460 | 84 | 89 % | 0.23 |
    | C | 50 | 6 x 6 | 7,830 | 102 | 16,530 | 30 | 26 % | 0.14 |
  - *The instruments* (`K/src_instr`, its patch `K/plants/instr.diff`, built into `K/build_instr`; checks in
    `K/logs/p0_instr/checks.txt` and `harness_checks.txt`, every line with its status and the status wanted,
    none bad). The motion parts of the last run's patch applied cleanly; its CTF parts were left out. The
    tree gives the base's six products at one thread on all ten movies of the scientific block (status 0).
    Half sums: status 0 on every movie; the even sum twice and the even sum times 1.001 give 1. Ring tool:
    equal images give 1.0 (status 0), independent noise stays within three standard errors (0); noise asked
    to be equal and noise with a twentieth of the other image give 1. The aligner keeps a patch's shifts as
    `align_discrete` leaves them, whether its continuous stage met the outer test, and the count of track
    fits; `motion_patched` fits the discrete tracks with `fit_patch_poly` on the same grid; a movie's
    `_instr.txt` and `_tracks1.txt` hold them.
  - *The planted movies (decision 10), in the instruments' tree until Phase 1 moves them.*
    `planted_movie%new(nframes, stress, ldim)`: time is the frame's place from the fixed frame times 8 over
    the frame count; the stress trajectory is `w(s) = (1 - exp(-s/0.1814))/(1 - exp(-1/0.1814))` over the
    exposure `s`, so that `w(1/8)` is 0.49998, applied to the same span of time; the fixed frame is the
    central one. Relative to it the stress movie's first frame lies 7.4 units of time back, so its largest
    local displacement is 9.9 native pixels against 4.7 for the linear one. Rounds of the fixed point: three
    for the linear movie of 8 frames, six for any other, which leaves 3e-7 pixel at most. Two checks: the
    8-frame movie written by the round-trip test has the same bytes from the base's fixture and from the
    changed one (`cmp` status 0, `K/checks/fixture8`); `test_planted_trajectories` in the suite `movie
    stack` holds a sample's point within 0.0001 pixel of fifty rounds at 8, 23, 24, 47, 48 and 54 frames on
    both trajectories (`unit_motion` 1178 of 1178 on the tree), and fails, status 1, on a tree with two
    rounds (`K/src_plrounds`).
  - *A sentence of section 5 the code makes impossible as written, and its smallest reading.* "Rebuilt on
    the iterator" cannot use the fixture's 362 x 238 detector: `iterate` tiles its sums in 512-pixel boxes
    (`motion_correct_mic2spec`) and a smaller sum gives no tile and a division by zero. The fixture
    therefore takes an optional detector size for the same scene, field and scale, and the harness uses
    760 x 724 (sums of 546 x 520). Its first grid is 3 x 3, the testers' own, and the retry 2 x 2. Phase 2's
    cases through the iterator need the same.
  - *The harness* (`harness_planted_motion` in the iterator's tester of the instruments' tree,
    `K/tools/harness.sh`): a run writes the planted movie under noise that is one unit pattern a seed times
    the level, corrects it with `motion_correct_iter%iterate` and reads the `.mmodel` back; the decision is
    the file's. Errors are native pixels RMS over the frames and a 5 x 5 grid to the corners; early is
    frames 1 to `max(1, frames/6)`. The fitted field is the model's tracks fitted again about the fixed
    frame; the warp's own polynomial gives the same error to six digits (the table's last column). Checks:
    the planted field against itself 0 and moved by 0.3 pixel 0.30000; without noise the field is recovered
    at every length and trajectory, accepted on the first grid, with errors of 0.033, 0.034 and 0.035 pixel
    at 8, 24 and 54 frames on the linear trajectory and 0.18, 0.28 and 0.37 on the stress one, which a cubic
    does not hold (the drift alone leaves 1.04 to 1.39); track fits 0, 18 and 18; with `mcpatch_thres=no`
    at noise 80 all eight movies are accepted with a delivered error above the drift's and all eight count
    as false acceptances, and with the threshold seven fall back and count nothing while the eighth is
    accepted and counts; a second draw is the
    same movie under another file name, same bytes, other tracks. A rerun of a table gives the same digits
    (144 rows of the study against the calibration's).
  - *The calibration, the two draws, the margins* (`K/frozen/planted.json`, `calibration_*.json`). Every
    level reached its target fraction of frames in patches at the outer limit within 0.014. The base's
    delivered error, the drift's alone, the deviation of the two draws' paired difference and the margin, in
    native pixels; the last column counts the base's false acceptances of eight (the same in both draws; 22
    in all, the base's count):

    | Trajectory | Frames | Level | Noise | Reached | Base gofx, gofy | Delivered | Drift alone | Draws' deviation | Margin | False |
    | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
    | linear | 8 | 1 | 11.86103 | 0.250 | 0.27, 0.32 | 0.8542 | 1.1136 | 0.0083 | 0.0427 | 1 |
    | linear | 8 | 2 | 14.60741 | 0.486 | 0.40, 0.45 | 1.2034 | 1.1867 | 0.0540 | 0.0810 | 4 |
    | linear | 8 | 3 | 27.39957 | 0.903 | 1.91, 1.59 | 4.6001 | 1.9867 | 1.2528 | 1.8792 | 8 |
    | linear | 24 | 1 | 16.39225 | 0.236 | 0.37, 0.42 | 0.6282 | 1.1275 | 0.0006 | 0.0314 | 0 |
    | linear | 24 | 2 | 17.61524 | 0.486 | 0.43, 0.48 | 0.7136 | 1.1462 | 0.0079 | 0.0357 | 0 |
    | linear | 24 | 3 | 20.75457 | 0.903 | 0.57, 0.61 | 0.9147 | 1.2101 | 0.0064 | 0.0457 | 1 |
    | linear | 54 | 1 | 19.84822 | 0.264 | 0.39, 0.43 | 0.5054 | 1.1478 | 0.0009 | 0.0253 | 0 |
    | linear | 54 | 2 | 20.93270 | 0.514 | 0.44, 0.47 | 0.5510 | 1.1604 | 0.0022 | 0.0276 | 0 |
    | linear | 54 | 3 | 23.22648 | 0.903 | 0.52, 0.56 | 0.6471 | 1.1917 | 0.0010 | 0.0324 | 0 |
    | stress | 8 | 1 | 12.98369 | 0.250 | 0.33, 0.38 | 1.0364 | 1.4524 | 0.0113 | 0.0518 | 0 |
    | stress | 8 | 2 | 14.25716 | 0.500 | 0.39, 0.44 | 1.1857 | 1.4751 | 0.0436 | 0.0655 | 0 |
    | stress | 8 | 3 | 28.77502 | 0.903 | 2.09, 1.90 | 5.6749 | 2.3898 | 1.8584 | 2.7876 | 8 |
    | stress | 24 | 1 | 15.99921 | 0.250 | 0.36, 0.40 | 0.5850 | 1.3148 | 0.0029 | 0.0292 | 0 |
    | stress | 24 | 2 | 17.34888 | 0.486 | 0.42, 0.46 | 0.6575 | 1.3307 | 0.0230 | 0.0344 | 0 |
    | stress | 24 | 3 | 20.99242 | 0.903 | 0.59, 0.62 | 0.9073 | 1.3938 | 0.0210 | 0.0454 | 0 |
    | stress | 54 | 1 | 19.84822 | 0.250 | 0.40, 0.44 | 0.5562 | 1.3022 | 0.0008 | 0.0278 | 0 |
    | stress | 54 | 2 | 20.57795 | 0.500 | 0.43, 0.48 | 0.5880 | 1.3124 | 0.0030 | 0.0294 | 0 |
    | stress | 54 | 3 | 23.12744 | 0.903 | 0.52, 0.57 | 0.7157 | 1.3561 | 0.0064 | 0.0358 | 0 |

    A margin is a twentieth of the delivered error but at five conditions, where one and a half of the draws'
    deviation is larger. At level 3 of the 8-frame movies the base accepts every model and delivers a field
    2.3 times worse than the drift alone, and its two draws differ by more than a pixel: the margin there is
    what the base differs from itself by, and the condition can show little.
  - *The verdict scripts* (`K/tools`, standard library, each run by `verdict_plants.py <part>` on what is
    right and on planted input, 93 checks, no status other than the one the rule asks for;
    `K/tables/plants/<part>.txt`). Statuses, the right input first:
    `paired_verdict.py` better 0, within 3, worse 4, S20 and S40 as their mean 3 where four units apart
    would give 4, S20 alone 2. `identity_verdict.py` (`part0`, `frames`, `nopatch`, `files`, each with the
    count of movies or files it must see): the base against itself 0; another seed, a drift on idle frames,
    a changed `.star`, a track's last digit, a missing or an empty file 1; a missing list 2.
    `thread_verdict.py`: the base 0; a changed decision or a second changed product 1; a missing list 2.
    `quality_verdict.py`: the base's seed 2 against its seed 1 gives 0; a CTF field outside 11; beyond over
    eight seeds 12; a defocus mean moved by 0.02 micron with the base holding its own 30, and so a grid
    field whose point beyond its limit moved by 0.012 while the point of largest excess moved by 0.009;
    `ctfres` poorer 1; an outlying `local_px`, `intg_rms` and a changed decision 0 and printed; a field
    without a baseline 2. `time_table.py rule`: the base against itself 6 (no loss, no gain); the patch
    search halved 0; halved beside a worker time 30 per cent up 1, the gain voided; halved on two lists, at
    one thread count or on unmatched movies 6; a lost movie, a time that is no number or a slot with one run
    2. `ring_verdict.py` (in place of `ring_verdict.sh`): equal tables 0; a noise table or a movie's table
    removed, a band or a floor that is no number 2; band 1's floors apart by more than the margin 5; band 1
    lower on one list 1; band 2's floors apart beside a holding band 1 gives 0 and says so.
    `planted_verdict.py`: `gate` the base against itself 0, one condition worse by twice its margin 11 and,
    on the fresh seeds too, 1; `false` the base 0, every model accepted above the drift's error 7;
    `endpoint` the base against itself 4, a gain made only of fall-backs 4, a fifth lower with the model
    accepted 0; tables that pool the two sets of seeds, lack a seed or a condition 2. `astig_verdict.py`
    as above. An independent reading of the scripts against section 5 (a second agent, read only) found
    exceptions that left with the status of a failed gate, verdicts that passed on a missing list, movie or
    seed, the quality rule's stop held to one grid point, and frozen files that could be written twice; all
    were mended before the scripts judged anything, and every script now returns 2 for what it cannot read.
  - *Readings of section 5 that are judgement calls, recorded.* The endpoint's unit is a seed, its value the
    mean over the conditions of the relative difference (a seed's noise is one pattern at every level and
    length, so conditions are no independent units); "the fractionated trajectory" is the linear one; a
    fall-back is a movie whose model was not accepted in the end. A false acceptance is an accepted model
    whose delivered error over all frames is above the drift's. In the time rule S is S20 and S40 as their
    mean, run by run, for the values, the floors and the count of matched movies; a loss is judged on the mean
    of two runs; the base's relative floor of a slot holds for any reference state and for the matched
    movies; status 6 passes Part 1's gate. In the ring rule a band's lists (B, R, S, C) are four paired
    comparisons of five movies; a band judges when both geometries' floors are within their own list's
    margin; a band 2 that does not judge beside a band 1 that holds gives status 0. The quality rule prints
    `drift_px` and `weights` when they are outside and leaves them to the identity rule (R11). The planted
    study's levels, margins and counts hold for the detector, the grid and the seeds named above.
  - *The frozen file*, `K/frozen/FROZEN.md` with `baseline_<list>.json`, `time_floors.json`,
    `ring_margins.json`, `noise_floor_base.json`, `noise_movies.sha256`, `calibration_*.json`,
    `planted.json`, `rules.json` and `hashes.sha256` (the verdict scripts, the tools and the base tree's two
    readers; `freeze.py check` status 0). The files are written once: their writers refuse a second time.
    The fresh seeds are 101 to 116. The noise movies (7.8 GB) are deleted and made again by
    `noise_make.sh`, which holds them to the frozen checksums.
  - *What Part 1 would remove, measured on the base after the frozen file was written; it decides nothing.*
    From one alignment, both tracks through `fit_patch_poly` on the first grid, the timing block at seed 1
    and 30 threads, means over a list's five movies, micrograph pixels:

    | List | Two fields' difference, RMS and largest | gofx, gofy final | gofx, gofy discrete | Patches that met the outer test: track change | Patches at the limit: track change |
    | --- | --- | --- | --- | --- | --- |
    | B | 0.116, 0.944 | 1.103, 1.071 | 1.073, 1.045 | 125: 0.661 | 655: 1.110 |
    | R | 0.157, 1.738 | 1.084, 1.100 | 1.056, 1.055 | 750: 0.491 | 270: 0.714 |
    | S20 | 0.258, 2.303 | 3.238, 3.314 | 3.180, 3.225 | 22: 0.329 | 583: 1.903 |
    | S40 | 0.234, 2.848 | 2.286, 2.353 | 2.252, 2.330 | 66: 0.662 | 539: 1.466 |
    | C | 0.223, 1.583 | 0.937, 0.944 | 0.895, 0.878 | 133: 0.538 | 47: 0.752 |

    On the planted movies the field fitted to the discrete tracks is nearer the truth than the one fitted to
    the final tracks at all 18 conditions: by 9 to 12 per cent at 54 frames, 14 to 23 at 24 frames and 10 to
    34 at 8 frames over all frames, and by more over the early ones (for example linear, 24 frames, level 2:
    0.556 against 0.714 pixel, early 0.701 against 1.043). The discrete tracks also leave the smaller `gofx`
    and `gofy` (`K/tables/two_tracks_base.csv` and `two_tracks_base_planted.csv`). The discrete tracks and
    their coefficients on the first grid, at seed 1 and one thread, are `K/tracks1_base/<list>/` (ten
    files), which Part 1's identity rule compares with.
  - *Rulings applied.* R4 (the head is the base; it held no Part 0); R6 (the stress constant, the rounds, the
    detector, the scan of noise levels and the 2 % were measured or set and recorded, and frozen before any
    candidate); R7 (the base's blocks as listed, each once); R11 and R12 (the verdicts above); R13 (the
    instruments mended in this phase); R16 (Part 0 first; its skill text is not applied and goes into the
    report). No row was added to the file table (R5).
  - *Exit.* Part 0's rule item by item and its outcome: above, kept. The frozen file with every tolerance,
    margin, floor and noise level and its origin: `K/frozen`. The base's numbers and the two tracks'
    comparison: above. Every verdict's two statuses: above and `K/tables/plants`. Release and Debug with
    their fast gates and `scripts/check_tree.sh` on the tree as this phase leaves it: passed.
- 2026-12-31, Phase 1 of the run `patch_search_host`: Part 1 was made, measured on every rule of its column
  and **taken out**: it fails two gates, truth and the ring correlation. The tree is the base again (Part 0
  only); this phase changes no file but this plan. `K` is `ROOT/scratch/keep` as before.
  - *What was made.* The aligner's `new` took an optional `continuous` after `fitshifts` (absent: both stages;
    the patches' caller, `motion_patched%det_shifts`, passed `continuous=.false.`, and the whole frames'
    caller in `movie_stack` was not edited). `set_bands` then made no continuous band, `alloc_batch` sized the
    rows by the discrete band and made neither `lm` nor the boxes, `align_batches` ended a batch after
    `align_discrete`. Three counts were added to the record (`discrete maps inverted`, `discrete rows
    shifted`, `continuous rows shifted`), with the reader, its test (which failed against the phase-start
    reader) and the guide. The fixture's change of Phase 0 and its coordinates' test had moved into the tree
    first. The whole diff is `K/removed/part1.diff` (nine files, 773 lines); the tables, logs and verdicts that
    judged it are `K/removed/part1_judged/`; the instruments' tree of that state is `K/src_instr1` with
    `K/plants/instr1.diff`.
  - *Truth: fails.* The cases of the aligner's tester that ran a patch (frames in real space) through both
    stages were rewritten for the discrete stage alone, as the phase's notes name them, with today's bounds.
    `unit_motion` then gives 1192 of 1194: `test_planted_tracks`, the patch source, misses its bound in two of
    four fixtures. Largest error of the track in pixels, discrete stage alone, both stages on the same patch,
    and the bound (`K/src_p1diag` with a print; `K/logs/p1_units`):

    | Fixture | Discrete alone | Both stages | Bound | |
    | --- | --- | --- | --- | --- |
    | 160 x 94, noise 0.5 | 0.0539 | 0.0628 | 0.0828 | holds |
    | 94 x 160, noise 0.5 | 0.0636 | 0.0433 | 0.0633 | fails by 0.0003 |
    | 96 x 96, noise 0.5 | 0.0645 | 0.0614 | 0.0815 | holds |
    | 96 x 96, noise 3 | 0.3069 | 0.2410 | 0.2610 | fails by 0.046 |

    The discrete stage ran its least count of rounds, three, in every case. Every other suite passed with its
    bounds as they are (`motion patches` with its planted field, `movie stack` with the round trip, `motion
    iterator`, `particle extractor`). The other reading, to leave the tester's patch source on both stages,
    which no production caller would then use, was not taken: it would have been chosen after the failure.
  - *Ring correlation: fails.* Both bands judge (the two states' noise floors are 0.00007 to 0.00067 apart,
    margin 0.001). B, R and S are within their margins; on C the half sums correlate less without the
    continuous stage: band 1 0.12805 against 0.12542 (the paired difference +0.00263, with twice its standard
    error +0.00397, margin 0.001), band 2 0.08914 against 0.08397 (+0.00518), lower on all five movies in
    both bands, on one of them by little. `ring_verdict.py part1 --ref base` status 1. A lead on the mechanism, not a measurement of
    it: C and R are the lists whose patches' continuous stage mostly met its outer test in Phase 0's counts
    (74 % of the frames), and R shows the next largest difference in band 1 (+0.00026, inside its margin); on
    B and S, where 84 to 96 % of the frames were in patches at the limit, nothing moves.
  - *The rules that hold.* Identity at one thread: `drift_px`, `weights` and `drift_idle_px` at zero on ten
    movies (status 0); no changed product with `mcpatch=no` (0); the first grid's tracks and their fit's
    coefficients are the bytes Phase 0 saved from the base's discrete stage on all ten movies (0). Thread: 0.
    Planted study against the base's draw a, seeds 1 to 8: "better" at 16 of the 18 conditions and "within the
    margin" at the two level-3 conditions of 8 frames (status 0); the delivered error falls by 0.29 to 0.32
    pixel at 8 frames (levels 1 and 2), 0.08 to 0.16 at 24 frames and 0.05 to 0.07 at 54 frames, on both
    trajectories. False acceptances 16 against the base's 22 (0). Quality: B, S20 and S40 hold at seed 1; R and
    C were sent to seeds 2 to 8 and then to the base's own two sets (R7, R11): on R two grid fields of one
    movie are **recorded**, `major_grid_um` +0.0013 and `minor_grid_um` +0.0017 micron over eight seeds where
    the base holds its own (0.0002), below the stop's 0.01; on C `ctfres` of one movie judges nothing, the
    base's seeds 9 to 16 being 4.4 shells poorer than its 1 to 8 (Part 1: 4.75); status 0 on every list.
    Acceptance report: none of the 25 movies changes its decision, grid or patches searched. Time, the timing
    block twice at each thread count (20 quiet runs; two attempts were refused and run again): no loss, and a
    gain on all four lists at both thread counts (status 0):

    | List | worker_s - read_s, 4 threads | 30 threads | patch search, 4 threads | 30 threads |
    | --- | --- | --- | --- | --- |
    | B | 11.895 to 10.764 (-9.5 %) | 5.235 to 5.046 (-3.6 %) | 3.658 to 2.490 (-32 %) | 1.135 to 0.814 (-28 %) |
    | R | 41.642 to 39.281 (-5.7 %) | 18.213 to 17.780 (-2.4 %) | 6.961 to 4.960 (-29 %) | 2.292 to 1.601 (-30 %) |
    | S | 16.706 to 14.727 (-11.9 %) | 6.853 to 6.460 (-5.7 %) | 5.710 to 3.502 (-39 %) | 1.709 to 1.165 (-32 %) |
    | C | 4.761 to 4.302 (-9.6 %) | 2.257 to 2.042 (-9.5 %) | 1.595 to 1.135 (-29 %) | 0.617 to 0.419 (-32 %) |

    The patches' continuous counts were zero and the discrete ones the base's (for B a movie: 748 iterations,
    17,952 searches, maps inverted and rows shifted). The stage that holds nine in ten of the rounds is a
    third of the patch search's seconds. Memory: a worker's peak did not move (R 27.1 GiB in both states): the
    patches' rows are not the peak.
  - *Outcome and what follows (section 4, R10).* A gate fails, twice: Part 1 is taken out. The phase-start
    texts of every file of the phase but this plan were restored, the fixture's change with them (it is in
    `K/removed/part1.diff` and in `K/src_instr`; Phase 2 brings it back with the tests that need it). Release
    and Debug were built, no warning, fast gate 15 of 15 each; `scripts/check_tree.sh` passed; the restored
    tree's scientific block at seed 1 and one thread has no changed product against the base's on ten movies
    (`identity_verdict.py nopatch`, status 0; `K/tables/restored`). Phase 2 builds the groups into both stages
    of the base's search. What the maintainer may want to weigh at the read (R13): Part 1 is better on the
    planted study and faster, changes no decision, and is taken out on a planted track of one patch under
    high noise and on a loss of 2 % (band 1) and 6 % (band 2) of the ring correlation on one list of four.
  - *Rulings applied here for the first time.* R7 (a candidate's blocks, each once; its seeds 2 to 8 and the
    base's seeds 11 to 16 only where the quality rule asked: lists R and C); R10 (the removal); R11 (the
    eight-seed rule point by point, the base held to itself); R13 (the recorded defocus fields go to the
    read). No row was added to the file table.
  - *Exit.* Part 1's column of section 4, each rule with its number, and its outcome: above, taken out.
    `K/tables/part1/verdicts.txt` has every rule's status as its script returned it.
- 2026-12-31, Phase 2 of the run `patch_search_host`: Part 2 was made in both stages of the base's search (Part
  1 is out), measured as two arms on every rule of its column and **taken out**: both arms fail one gate, the
  planted study's delivered field, and neither is "better" on the primary endpoint. The gain in seconds is
  there. The tree is the base again (Part 0 only); this phase changes no file but this plan.
  - *What was made* (`K/removed/part2.diff`: 13 files, 2222 lines, the fours state; the arms apart are
    `K/removed/part2_judged/pairs.diff` and `fours.diff`, which differ in one constant). The readings R15 leaves
    to the run:
    - *The size.* The aligner's `new` took an optional `group` after `fitshifts`; the patches' caller passed
      the constant `MOTION_PATCH_GROUP` of `simple_defs_motion` (2 in the pairs arm, 4 in the fours arm) and
      the whole frames' caller none. `new` halves the size until the movie holds 12 full groups (decision 9);
      groups run from frame 1 and the last keeps what is left.
    - *Where the sums are formed.* After `sum_refs`, a kernel `group_rows` writes a group's signal over the
      shifted row of its first member and the reference less the group's contribution over that of its second,
      the contribution summed from the members' rows times their weights (never a weight times the signal).
      The rows are made again by `shift_rows` at the next iteration. The kernels of the search then take
      (weight 0, that reference, that signal) for a group and (the frame's weight, the reference, the row) for
      a frame, so a group of one frame runs the base's instructions.
    - *The fit.* `fit_track` became type-bound: a group's observation is its members' mean shift, its terms
      the means of 1, t, t squared and t cubed over its frames, its weight its count; the solve is
      `svd_multifit` of `simple_linalg`, the owner of the weighted least squares. A grouped track leaves each
      stage through one more fit (the continuous stage: the cubic of what its best iteration observed); a
      patch whose fit is off leaves with every member at its group's observation.
    - *The continuous stage.* A solve finds one move of a group from the group's signal and the frozen
      reference less its contribution; the track is refitted before every outer iteration after the first.
    - *The record.* `patch group size`, `patch groups`, `patch discrete maps inverted` and `patch observations
      RMS, x` and `, y` (micrograph pixels, the groups' mean shifts about the fitted model, a patch's mean
      removed) in the `BENCH` record, with the reader's columns, its test (which failed against the
      phase-start reader) and the guide. The RMS went into the record and not onto the micrograph's row:
      `gofx` and `gofy` are keys of the row, and no file that owns the row's keys is in the table.
    - *The tests*, as section 7 lists them: in the aligner's tester the group's reference against a sum of
      the non-members alone (unequal weights, a zero weight, a short tail, a member's row changed), the sizes
      and groups at 23, 24, 47, 48 and an odd length with the fixed frame's group, the fit of a planted cubic
      from observations, an invalid group, and the same bits for any batch size and team; in the patches'
      tester the stress trajectory with the early frames' error; in the iterator's tester, on movies of 24
      frames, a sound fit on the first grid, a retry, the fall-back and the stress movie, each with its
      decision and delivered field. The bounds of these two testers' new cases are the errors of the search
      frame by frame on the same movies (a scratch tree at group size 1, `K/src_p2ref`, the largest of three
      draws) plus 0.02 pixel; the aligner's cases compare with sums and cubics made in the test.
      Cost: `motion alignment` 0.5 to 0.8 s, `motion patches` +0.4 s, `motion iterator` +3.1 s.
    - The fixture's change of decision 10 and its test came back first, from Part 1's diff, and went out again
      with the part.
  - *A group of one frame is today's search, bit for bit.* With the constant at 1 the tree gave the base's
    products at one thread on the scientific block: no changed product on ten movies (`identity_verdict.py
    nopatch`, status 0; `K/logs/p2_bits.log`).
  - *The column, both arms* (`K/tables/pairs/verdicts.txt`, `K/tables/fours/verdicts.txt`: every rule's status
    as its script returned it; B and S40 have 24 and 27 frames and take pairs in both arms).

    | Rule | Pairs | Fours |
    | --- | --- | --- |
    | Identity: `drift_px`, `weights`, `drift_idle_px` at one thread, ten movies | holds (0) | holds (0) |
    | Identity: no changed product with `mcpatch=no` | holds (0) | holds (0) |
    | Identity: planted movies of 8 and 23 frames, two trajectories | the last state's bytes (0) | the same (0) |
    | Thread, 1 against 30 | holds (0) | holds (0) |
    | Truth: `unit_motion` | 1364 of 1364 | 1364 of 1364 |
    | Planted study, delivered field, 18 conditions | **fails** (1): 10 of 12 grouped conditions | **fails** (1): 9 of 12 |
    | False acceptances | 22, the base's 22 (0) | 22 (0) |
    | Primary endpoint, 24 and 54 frames, seeds 1 to 8 | +7.5 %, plus two standard errors +13.1 %: not better (4) | +7.2 %, +11.8 %: not better (4) |
    | Quality | holds; three fields recorded | holds; four fields recorded |
    | Ring correlation | band 1 judges and holds; band 2 does not judge (0) | the same (0) |
    | Patch decisions, 25 movies | 1 changed | 1 changed |
    | Time against the last state | no loss, gain on B, R, S, C (0) | no loss, gain on B, R, S, C (0) |

  - *Planted study: fails.* The six conditions of 8 frames are the base's numbers (difference 0.0000). All
    twelve at 24 and 54 frames were "inconclusive or worse" at seeds 1 to 8 (status 11), so the base and each
    arm ran the fresh seeds 101 to 116 on the same data (R7), judged alone (status 1 for both arms). Delivered
    error in native pixels, the arm less the base, paired by seed: the mean at seeds 1 to 8; at the fresh
    seeds the mean and the mean plus twice its standard error, which the margin judges.

    | Trajectory | Frames | Level | Base | Margin | Pairs, seeds 1 to 8 | Pairs, fresh | | Fours, seeds 1 to 8 | Fours, fresh | |
    | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
    | linear | 24 | 1 | 0.628 | 0.0314 | +0.0613 | +0.0065, +0.0473 | fails | +0.0613 | +0.0065, +0.0473 | fails |
    | linear | 24 | 2 | 0.714 | 0.0357 | +0.0447 | +0.0316, +0.0859 | fails | +0.0447 | +0.0316, +0.0859 | fails |
    | linear | 24 | 3 | 0.915 | 0.0457 | +0.1128 | +0.0921, +0.1711 | fails | +0.1128 | +0.0921, +0.1711 | fails |
    | linear | 54 | 1 | 0.505 | 0.0253 | +0.0178 | -0.0049, +0.0111 | within | +0.0153 | -0.0047, +0.0091 | within |
    | linear | 54 | 2 | 0.551 | 0.0276 | +0.0217 | +0.0020, +0.0208 | within | +0.0181 | -0.0035, +0.0135 | within |
    | linear | 54 | 3 | 0.647 | 0.0324 | +0.0310 | +0.0241, +0.0527 | fails | +0.0318 | +0.0139, +0.0380 | fails |
    | stress | 24 | 1 | 0.585 | 0.0292 | +0.0604 | +0.0109, +0.0458 | fails | +0.0604 | +0.0109, +0.0458 | fails |
    | stress | 24 | 2 | 0.658 | 0.0344 | +0.0716 | +0.0420, +0.0831 | fails | +0.0716 | +0.0420, +0.0831 | fails |
    | stress | 24 | 3 | 0.907 | 0.0454 | +0.1322 | +0.1007, +0.1591 | fails | +0.1322 | +0.1007, +0.1591 | fails |
    | stress | 54 | 1 | 0.556 | 0.0278 | +0.0195 | +0.0257, +0.0545 | fails | +0.0288 | +0.0054, +0.0324 | fails |
    | stress | 54 | 2 | 0.588 | 0.0294 | +0.0209 | +0.0269, +0.0571 | fails | +0.0326 | +0.0030, +0.0276 | within |
    | stress | 54 | 3 | 0.716 | 0.0358 | +0.0325 | +0.0536, +0.0996 | fails | +0.0368 | +0.0115, +0.0468 | fails |

    No condition is "better". The loss is largest where the movie holds the fewest groups (24 frames, 12
    pairs: a mean of up to 10 hundredths of a pixel at the fresh seeds, of 0.6 to 0.9) and at the highest
    noise. The
    arms against each other on the endpoint at 54 frames, seeds 1 to 8: fours against pairs -0.4 % (plus two
    standard errors +3.4 %), pairs against fours +0.8 %: neither is "better", so the fresh seeds were not run
    for it and the rule would have chosen by the seconds (fours). The choice is void: neither arm passes its
    gates.
  - *A lead on the mechanism, no verdict* (`K/src_probe`, `K/plants/probe.diff`, `K/tables/probe/summary.txt`):
    the pairs arm's instruments' tree with a switch for the two things the grouped continuous stage adds to a
    frame's, on the planted data at seeds 1 to 8; with the switch off it gives the pairs arm's tables exactly.
    Without the cubic at the continuous stage's exit (the track leaves as the base's does, the last fit plus
    the groups' moves) the mean difference from the base is -0.007 to +0.027 pixel on the linear trajectory
    at both lengths and on the stress trajectory at 54 frames, and +0.03 to +0.10 on the stress trajectory at
    24 frames; with it, +0.02 to +0.17 at every condition. The refit before an outer iteration changes less,
    and where it does, mostly for the better. So most of the loss comes with the exit's cubic. Why it costs
    was not measured; a candidate: a patch's twelve to twenty-seven observations pass through a plain
    least-squares cubic before `fit_patch_poly`, which leaves out a shift by its residual, sees them. No form
    of the probe passed the gate at seeds 1 to 8 (status 11 each), and section 2 fixes the exit ("it leaves
    as a cubic and not in steps"): nothing was changed for it. A second observation, from the counts: under
    groups every
    patch runs the continuous stage to its outer limit on every list (for R a movie 2,916 of 11,016 frames
    of patches at the limit on the base, all 11,016 in both arms). The refit before an outer iteration does
    it: on the planted movies of the linear trajectory the fraction at the limit is 1.00 with the refit and
    0.27 (24 frames) and 0.17 (54 frames) without it, where the base has 0.54 and 0.56. The outer test asks
    a track to move by less than 0.1 pixel, and a refit moves it by more.
  - *The rules that hold.* Identity and thread: the table. The planted movies of 8 and 23 frames: the tracks'
    files are the same bytes in the base's instruments' build and in each arm's, and the model's files are
    the same bytes but for the folder of the movie's stored path, which a harness run draws
    (`K/tools/model_bytes.py`, shown to fail one flipped bit). The first call of the tracks' check on the pairs
    arm asked for four files a folder where it holds two and returned 1; it was called again with the right
    count (0), and both calls are in the verdicts' file. Quality (R11): B and S40 hold at seed 1 in both arms;
    R and C in both arms and S20 in the fours arm were sent to seeds 2 to 8 and then to the base's own two
    sets, for which the base's seeds 11 to 16 were run on S20 (the first call there had no evidence, status
    2). **Recorded**, the base holding its own and all below the stop's 0.01 micron: on R `major_grid_um`
    +0.0054 and `minor_grid_um` +0.0046 (pairs), +0.0042 and +0.0039 (fours) on one movie; on C `astig_cos_um`
    +0.0040 (pairs), +0.0032 (fours) on one movie, where `ctfres` judges nothing (the base fails against
    itself); on S20 `astig_sin_um` -0.0022 (fours). Ring correlation at seed 1, 20 movies: the noise floors of
    band 1 are 0.0004 to 0.0007 from the base's (B's geometry 0.00147 on the base, 0.00080 in both arms; C's
    0.00146, 0.00101, 0.00110), so band 1 judges, and holds: B, R and S within their margins, C "better"
    (0.12805 on the base, 0.12916 pairs, 0.12981 fours). Band 2 does not judge: on C's geometry the floors
    are 0.0023 (pairs) and 0.0021 (fours) apart, margin 0.001; its values on C are 0.08914, 0.09177, 0.09239.
    Acceptance report: one of 25 movies changes in both arms, S20's `FoilHole_13488668`, which the base
    accepted on 11 x 11 after a retry (157 patches searched) and both arms accept at once (121): `gofx`,
    `gofy` 1.34, 1.08 on the base, 1.45, 1.44 (pairs; the observations' RMS 1.53, 1.54), 1.41, 1.13 (fours;
    1.38, 1.15); `ctfres` 3.21, 3.22, 3.35; band 1 0.10526, 0.10466, 0.10407. The report's script prints no
    RMS (it reads a key the record spells otherwise and is under the frozen hashes): the two arms' are read
    from the instruments' records of that movie.
  - *Time* (`K/logs/p2_pairs_time.log`, `p2_fours_time.log`: 20 quiet runs each; three attempts of pairs and
    one of fours were refused and run again; `K/tables/pairs/time_rule.txt`, `K/tables/fours/time_rule.txt`).
    Seconds over a list's five movies, base, pairs, fours, with the difference from the base; the patch
    search over the matched movies (S: 4.5 of 5, the retry that is avoided left out; over all movies S is
    5.710, 3.643, 2.741 and 1.709, 1.216, 1.038).

    | List | worker_s - read_s, 4 threads | 30 threads | patch search, 4 threads | 30 threads |
    | --- | --- | --- | --- | --- |
    | B | 11.895, 10.643 (-10.5 %), 10.559 (-11.2 %) | 5.235, 5.160 (-1.4 %), 5.113 (-2.3 %) | 3.658, 2.304 (-37 %), 2.280 (-38 %) | 1.135, 0.878 (-23 %), 0.864 (-24 %) |
    | R | 41.642, 39.837 (-4.3 %), 38.553 (-7.4 %) | 18.213, 18.050 (-0.9 %), 17.657 (-3.1 %) | 6.961, 5.614 (-19 %), 4.338 (-38 %) | 2.292, 1.981 (-14 %), 1.764 (-23 %) |
    | S | 16.706, 14.770 (-11.6 %), 13.861 (-17.0 %) | 6.853, 6.434 (-6.1 %), 6.381 (-6.9 %) | 4.508, 3.129 (-31 %), 2.408 (-47 %) | 1.337, 1.048 (-22 %), 0.913 (-32 %) |
    | C | 4.761, 4.228 (-11.2 %), 3.899 (-18.1 %) | 2.257, 2.103 (-6.8 %), 1.992 (-11.7 %) | 1.595, 1.050 (-34 %), 0.726 (-54 %) | 0.617, 0.474 (-23 %), 0.366 (-41 %) |

    No loss in either arm, and the gain of the time rule on all four lists at both thread counts. The counts
    a movie (`K/tables/counts_part2.csv`, from the instruments' records at seed 1): the discrete stage's maps
    inverted (on the base its searches, a map each) fall by more than the group's size, since the stage also
    runs fewer iterations (B 17,952 to 6,192; R 44,399 to 19,391 and 9,836; S20 62,953 to 23,744 and 8,812; C
    7,830 to 2,995 and 1,435); the continuous stage's trial points by less (B 59,588 to 33,501; R 91,158 to
    77,158 and 35,118; S20 152,521 to 95,431 and 38,908; C 16,529 to 13,425 and 5,816), every patch running
    its five outer iterations. A
    worker's peak on R: 27.0 GiB on the base, 27.2 and 27.5 in the arms.
  - *Outcome and what follows (section 4, R10).* A gate fails in both arms, and "both arms pass every gate
    before one is chosen": Part 2 is taken out. By which measure: the delivered field of the planted study,
    whose mean is up to 10 hundredths of a pixel above the base's at the fresh seeds on the conditions that
    fail; the endpoint confirms that grouping buys no accuracy here (+7 % at seeds 1 to 8). The phase-start
    texts of every file of the phase but this plan were restored (none differs), Release and Debug were built
    without a warning, fast gate 15 of 15 each, `scripts/check_tree.sh` passed, `unit_motion` gives the base's
    1125 of 1125, and the restored tree's scientific block at seed 1 and one thread has no changed product
    against the base's on ten movies (`identity_verdict.py nopatch`, status 0; `K/tables/restored2`,
    `K/logs/p2_remove.log`). The tables, logs, patches and verdicts that judged the part are
    `K/removed/part2_judged/`. Phase 3 closes on the base: neither part stays. What the maintainer may want to
    weigh at the read (R13): the groups take 14 to 54 % off the patch search on every list, change one patch
    decision of 25 (a retry avoided), raise the ring correlation on C, move three or four defocus fields by
    0.002 to 0.005 micron, and are taken out on a loss in the planted study that the probe traces mostly to
    the cubic at the exit; a search in groups whose tracks leave in steps is another estimator than section
    2's and was not a candidate here.
  - *Rulings applied here for the first time.* R15 (the estimator as section 2 and decision 9 give it; the
    run's own choices are the readings above). R7, R10, R11 and R13 as in Phase 1 (the fresh seeds for a gate's
    inconclusive conditions, here for the first time; the base's seeds 11 to 16 on S20). No row was added to
    the file table.
  - *Exit.* Part 2's column of section 4 for both arms, each rule with its number, and its outcome: above,
    taken out; no arm is chosen.
- 2026-12-31, Phase 3 of the run `patch_search_host`: the close. No part is held: Part 0 is kept, Parts 1 and 2
  are taken out, and the final tree is the base. Files changed in this phase: the report
  (`patch_search_after_motioncor3_report.md`, new), `AI_notes/notes/README.md` (this plan's row) and this plan.
  - *The final tree is the base.* Its files are the base's (`K/src_base`) but for this plan, the report and the
    index row (`diff -rq`, `K/logs/p3_tree_against_base.txt`). The cumulative table of section 4 is therefore
    the base against itself, shown by the closing block on the final build (`K/tools/p3_close.sh`,
    `K/logs/p3_close.log`, `K/tables/final/verdicts.txt`, every status as its script returned it): identity at
    seed 1 and one thread, `drift_px`, `weights` and `drift_idle_px` at zero on ten movies (0) and no changed
    product with `mcpatch=no` (0); no changed product at all against the base's at one thread (0) and at 30
    threads (0); the thread rule, 1 against 30 on the five lists (0); quality at seed 1 on the five lists (0
    each). The planted study, the false acceptances and the ring correlation are the base's own and were not
    run again. `K/removed/part1.diff` and `K/removed/part2.diff` each apply to this tree (`patch --dry-run`,
    status 0).
  - *The closing timing block.* The phase's notes ask for the block once at each thread count; the frozen
    `time_table.py` judges a slot from two quiet runs, so the block was run in its full form (20 quiet runs,
    one attempt refused and run again; `K/logs/p3_final_time.log`). `time_table.py rule final --ref base`:
    status 6, no loss and no gain. `worker_s - read_s` is within its floor in all eight slots (-1.1 to
    +2.6 % of the base's); the patch search is -0.5 to +4.3 % (B at 30 threads +4.3 %, above its floor of 2 %
    on a tree of the same sources: what the machine shows of itself on the smallest slot, 1.1 s).
  - *The suites and the builds.* `unit_motion` 1125 of 1125 and `unit_image` 1078 of 1078 on the final build
    (`K/logs/p3_units`), the base's counts. Release and Debug built again at the exit, no warning, fast gate 15
    of 15 each (`repo/build.logs`, `repo/build_debug.logs`); `scripts/check_tree.sh` passed
    (`K/logs/p3_check_tree_exit.log`).
  - *For the eye.* `K/look/base/<list>/` and `K/look/final/<list>/`: the scientific block's micrographs,
    thumbnails and shift plots at seed 1 and 30 threads (the same bytes in both; gnuplot and Ghostscript are
    not installed, so the plots are the `.eps` files as written).
  - *The pages and the policy are not edited.* Nothing of Parts 1 and 2 stays, and
    `docs/algorithms/motion_correction.md` and `AI_notes/policies/motion_correction_policy.md` describe the
    search that stays: both stages on all patches of all frames, every frame a measurement, `gofx` and `gofy`
    the fit's residual in the micrograph's pixels. `docs/guides/preprocess_bench.md` is the base's text: the
    record's lines of both parts left with them. Part 0's page and policy were made in Phase 0.
  - *The report* is beside this plan, in the guide's order: what was learned; what changed by phase; each
    part's column of section 4 with its numbers, the two arms side by side and the final tree against the
    base; the counts a movie and what they leave the card port; the times; the changed patch decision, the
    false acceptances and what the thresholds test; the decisions taken under delegation; the deviations;
    what is open for the maintainer (R13); what was not run; the text proposed for the skills simple-main-ctf
    and simple-main-motion, not applied; what `K` holds; a commit message. It adds two tables to the record:
    the false acceptances by condition and state (`K/tables/report/false_by_condition.txt`) and the endpoint on
    the fresh seeds from the tables the gate's fresh run made (`K/tables/report/endpoint_*.txt`: pairs +5.2 %,
    fours +4.7 %, reported without a verdict, since R7 asks for the fresh seeds on the endpoint only after
    "better").
  - *Exit.* `scripts/check_tree.sh`, the fast gate, `unit_motion`, `unit_image` and the thread rule pass on
    the final tree: above. No job is left running.
- 2026-12-31, in session, after the run: the maintainer ruled on the report's first question ("I want to keep
  the continuous patch search and I want the one astigmatism fix. Bring it over to my checkout"). Part 1 stays
  out; Part 2 stays out by its gate. Part 0's four files were applied to his checkout from the run's diff,
  unstaged, on a head eight commits past the run's base; none of them had changed in between, and they are
  the bytes the run tested. The Linux gate of that tree on dell2 (gfortran 15.2, Release, no MLX) passes: fast
  gate 15 of 15, `unit_image` 1088 of 1088 with the fit's suite 27 of 27, no warning from the compiler. The
  skills took the text of the report's section 11 at his word ("Apply the skills"): three sentences in
  simple-main-ctf, and one rule in simple-main-motion, shortened to the rule and its trap (the patch search
  keeps both stages; `gofx` and `gofy` do not judge a change of the search).

