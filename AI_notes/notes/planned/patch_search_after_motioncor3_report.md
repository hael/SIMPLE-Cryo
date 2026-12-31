# The patch search after a reading of MotionCor3: report

Report of the unattended run `patch_search_host` on the M5, 2026-12-31, which carried out
[the plan](patch_search_after_motioncor3.md) in four phases from the head `6a1dde64c` (the plan's base
`53b8ff066` plus six notes, no code). Nothing is committed: the change is the working tree against that head.
`ROOT` is `/Users/hael/agent_runs/patch_search_host`, `K` is `ROOT/scratch/keep`; the driver's diffs are
`ROOT/review/phase_N.diff`. The plan's Progress entries hold the detail; this report reads without them.

## For the maintainer first

No part is held, so there is no held part's question. The three outcomes, by the plan's section 4:

| Part | Outcome | By which rule |
| --- | --- | --- |
| 0, one astigmatism for a micrograph's CTF patches | **kept** | its rule holds item by item |
| 1, the patches without their continuous stage | **taken out** | truth fails (a planted track misses its bound in two of four fixtures); the ring correlation fails on list C in both bands |
| 2, frames correlated in groups, pairs and fours, in both stages | **taken out** | the planted study's delivered field fails in both arms on the fresh seeds; the endpoint is not better |

The tree the run leaves is the head with Part 0 and nothing else of code: 4 files of Part 0, this report, the
plan's Progress and the index row. Both removed parts were faster and passed most of their gates; section 9
lists what you may want to overrule, with the numbers. Their code is kept as `K/removed/part1.diff` and
`K/removed/part2.diff`, each of which applies to the tree as it stands.

## 1. What was learned

1. **Part 0 does what was ruled, and costs nothing.** A patch fits its mean defocus alone; the two stored
   polynomials differ by the micrograph's difference of defoci in the constant term and by nothing else
   (0.0000 nm on ten documents, where the head was 2.7 to 34 nm off). The micrograph's own fit and every
   product but the CTF document are the head's bytes. The surface of the mean defocus moved by 0.18 to 2.66 nm
   RMS (6.72 nm at most), and the patch refinement is no slower.
2. **The patches' continuous stage is a third of the patch search's seconds, and the evidence on what it buys
   is split.** Without it the planted study is "better" at 16 of 18 conditions (the delivered error falls by
   0.05 to 0.32 pixel), false acceptances fall from 22 to 16, no movie of 25 changes its decision, and the
   patch search is 28 to 39 % faster. Against it: a planted track of one patch under noise misses the bound
   the tester asserts (by 0.0003 pixel in one fixture, by 0.046 of 0.26 in another), and on list C the half
   sums correlate less in both bands on all five movies (band 1 0.12805 to 0.12542, band 2 0.08914 to
   0.08397; margin 0.001). Two gates fail, so the part is out; the planted movies and the real data of C
   disagree about the sign.
3. **Phase 0's two tracks predicted the planted result of Part 1, not its failures.** From one alignment of
   the base, the field fitted to the discrete tracks was nearer the planted truth than the one fitted to the
   final tracks at all 18 conditions (by 9 to 34 %), and Part 1 then delivered the better field at 16 of 18.
   On the real lists the two fields differ by 0.12 to 0.26 micrograph pixel RMS (0.9 to 2.8 at most): too
   little to say which is right without the half sums, and the half sums of C then said the continuous one.
4. **Correlating frames in groups buys seconds and no accuracy.** In both arms the patch search is 14 to 54 %
   faster on every list and every rule but one holds. The planted study's delivered field is worse than the
   base's: "inconclusive or worse" at all twelve grouped conditions at seeds 1 to 8 and at 10 (pairs) and 9
   (fours) of them at the fresh seeds, by a mean of up to 0.10 native pixel of 0.6 to 0.9. The primary
   endpoint is +7.5 % (pairs) and +7.2 % (fours) at seeds 1 to 8, where a gain would be below zero. The
   hypothesis of the plan's section 1, that more signal in the peak's search is worth more than a finer search
   of the same peak, is not confirmed for the estimator of section 2.
5. **A lead on why, from a scratch probe that judges nothing.** Most of the loss comes with the cubic through
   which a grouped track leaves the continuous stage: without it the mean difference from the base at seeds 1
   to 8 is -0.007 to +0.027 pixel on the linear trajectory and on the stress one at 54 frames (+0.03 to +0.10
   on stress at 24 frames); with it +0.02 to +0.17 everywhere. The refit before every outer iteration, the
   other thing section 2 asks of the grouped continuous stage, keeps every patch from meeting the outer test
   (all patches at the limit on every list) and changes the error less than the exit's cubic does. No form of
   the probe passed the gate at seeds 1 to 8, and section 2 fixes the exit, so nothing was changed for it.
6. **`gofx` and `gofy` measure the tracks' scatter, not the field's error.** Under groups they fell from
   about 0.4 to 0.6 pixel to 0.06 to 0.19 on the planted movies while the delivered error rose. The base's 22
   false acceptances (an accepted model that delivers a worse field than the drift alone) are at conditions
   whose mean `gofx` and `gofy` are 0.3 to 2.1, far below the thresholds of 4 and 5; 21 of them are at 8
   frames. The thresholds caught none of them in the planted study (section 6).
7. **A verdict script must be read by someone who did not write it.** An independent reading of the Phase 0
   scripts found verdicts that passed on a missing list, movie or seed and exceptions that left with a failed
   gate's status; all were mended and shown on planted input (93 checks) before anything was judged.

## 2. What changed, phase by phase

| Phase | Files in the diff | What |
| --- | --- | --- |
| 0 (`review/phase_0.diff`) | 5 | Part 0: `src/main/ctf/simple_ctf_estimate_fit.f90`, its tester, `docs/algorithms/ctf_estimation.md`, `AI_notes/policies/phase_shift_ctf_policy.md`; the plan's Progress. The base measured, the instruments and the verdict scripts shown, the frozen file written (`K/frozen/FROZEN.md`). |
| 1 (`review/phase_1.diff`) | 1 | The plan's Progress. Part 1 was made in 9 files (773 lines of diff), measured and taken out. |
| 2 (`review/phase_2.diff`) | 1 | The plan's Progress. Part 2 was made in 13 files (2222 lines of diff), measured as two arms and taken out. |
| 3 (`review/phase_3.diff`, written by the driver at the phase's end) | 3 | This report, the plan's Progress, the index row in `AI_notes/notes/README.md`. |

No file outside the plan's table was edited, and no row was added to it. The pages
`docs/algorithms/motion_correction.md` and `docs/guides/preprocess_bench.md` and the policy
`motion_correction_policy.md` are not edited: nothing of Parts 1 and 2 stays, and they describe the search that
stays (both stages on all patches, every frame a measurement; `gofx` and `gofy` as the fit's residual).

## 3. The outcomes, rule by rule

**Part 0, against the unchanged head** (tables `K/tables/p0`; statuses as the scripts returned them).

| Item of the rule | Result |
| --- | --- |
| Identity at seed 1 and one thread, five lists, ten movies | `identity_verdict.py part0` status 0: `changed_products` names `_ctf.txt` alone; `mean_um`, `astig_cos_um`, `astig_sin_um`, `phase_rad`, `ctfres`, `ctfcc`, `icefrac`, `drift_px`, `weights` differ by zero |
| The two polynomials differ by the micrograph's difference of defoci in the constant term, within 0.00001 micron | `astig_verdict.py` status 0, 0.0000 nm on ten documents; the head fails it (status 1, 2.7 to 34 nm off), the check's planted fault |
| Truth, suite `ctf_fit` with the new assertion | the head with the assertion alone fails 2 of 27 (status 1); the change passes 27 of 27; `unit_image` 1078 of 1078 |
| Reported | surface of the mean defocus moved 0.18 to 2.66 nm RMS, 6.72 nm at most; `major_grid_um`, `minor_grid_um` moved by up to 0.020 and 0.019 micron, by design; patch refinement 0.014 to 0.107 s a movie against 0.017 to 0.130 (one thread, single runs) |

**Part 1 against the original base, which is also its last state**
(`K/removed/part1_judged/tables_part1/verdicts.txt`).

| Rule | Number, margin | Result |
| --- | --- | --- |
| Identity | `drift_px`, `weights`, `drift_idle_px` zero on ten movies; no changed product with `mcpatch=no`; the first grid's tracks and coefficients are the bytes saved from the base's discrete stage | holds (0, 0, 0) |
| Thread, 1 against 30 | every decision kept, only the thumbnail differs | holds (0) |
| Truth | `unit_motion` 1192 of 1194: the planted track of a patch, discrete stage alone, 0.0636 against a bound of 0.0633 and 0.3069 against 0.2610 | **fails** |
| Planted study, delivered field | "better" at 16 of 18 conditions, "within the margin" at two; the error falls by 0.29 to 0.32 pixel at 8 frames (levels 1, 2), 0.08 to 0.16 at 24, 0.05 to 0.07 at 54 | holds (0) |
| False acceptances | 16 against the base's 22 | reported; not more |
| Quality | B, S20, S40 hold at seed 1; R and C over eight seeds and the base's two sets: two grid fields of one R movie recorded (+0.0013, +0.0017 micron), `ctfres` on C judges nothing | holds (0) |
| Ring correlation | both bands judge (floors 0.00007 to 0.00067 apart); B, R, S within 0.001; C band 1 +0.00263 lower (with two standard errors +0.00397), band 2 +0.00518 | **fails** (1) |
| Patch decisions | none of 25 changed | reported |
| Time | no loss; `worker_s - read_s` -2.4 to -11.9 %, patch search -28 to -39 % on all four lists | holds (0), a gain |

**Part 2 against the original base, which is also its last state** (`K/tables/pairs/verdicts.txt`,
`K/tables/fours/verdicts.txt`; B and S40 have 24 and 27 frames and take pairs in both arms).

| Rule | Pairs | Fours |
| --- | --- | --- |
| Identity: frames; `mcpatch=no`; planted movies of 8 and 23 frames | zero on ten movies; no changed product; the last state's bytes (0, 0, 0) | the same (0, 0, 0) |
| A group of one frame | the base's products on ten movies (0) | the same build |
| Thread | holds (0) | holds (0) |
| Truth | `unit_motion` 1364 of 1364 | 1364 of 1364 |
| Planted study, delivered field, fresh seeds 101 to 116 | **fails** (1): 10 of 12 grouped conditions; mean +0.007 to +0.101 pixel, margins 0.025 to 0.046 | **fails** (1): 9 of 12; +0.005 to +0.101 |
| False acceptances | 22, the base's 22 (0) | 22 (0) |
| Endpoint, 24 and 54 frames, seeds 1 to 8 | +7.5 %, plus two standard errors +13.1 %: not better (4) | +7.2 %, +11.8 %: not better (4) |
| Endpoint, the fresh seeds (reported from the gate's tables; R7 asks for it only after "better") | +5.2 %, +9.7 % | +4.7 %, +9.0 % |
| Endpoint at 54 frames, the other arm as reference | +0.8 % (seeds 1 to 8), +1.0 % (fresh): not better | -0.4 %, -0.8 %: not better |
| Quality | holds (0); recorded: R `major_grid_um` +0.0054, `minor_grid_um` +0.0046; C `astig_cos_um` +0.0040 | holds (0); recorded: R +0.0042, +0.0039; C +0.0032; S20 `astig_sin_um` -0.0022 |
| Ring correlation, band 1 (floors 0.0004 to 0.0007 apart, margin 0.001) | judges and holds; C better, 0.12805 to 0.12916 (0) | judges and holds; C 0.12981 (0) |
| Ring correlation, band 2 | does not judge (C's floors 0.0023 apart) | does not judge (0.0021) |
| Patch decisions | 1 of 25 changed | the same movie |
| Time against the last state | no loss; patch search over matched movies -14 to -37 % (0), a gain | no loss; -23 to -54 % (0), a gain |

By the planted table of the plan's Progress the conditions that fail are all six of 24 frames in both arms
and, at 54 frames, four (pairs) and three (fours) of six; the 8-frame conditions are the base's numbers. Neither
arm is "better" than the other at 54 frames, so the rule would have chosen by the seconds (fours); the choice
is void.

**The final tree against the original base (cumulative).** The final tree's files are the base's but for the
plan, this report and the index row (`diff -rq` against `K/src_base`, `K/logs/p3_tree_against_base.txt`), so
every rule's number is the base's own: the run as a whole neither gains nor loses on the patch search. The
closing block on the final build (`K/tables/final/verdicts.txt`, `K/logs/p3_close.log`):

| Rule | Final tree against the base |
| --- | --- |
| Identity, seed 1, one thread | `drift_px`, `weights`, `drift_idle_px` zero on ten movies (0); no changed product with `mcpatch=no` (0); no changed product at all, at one thread and at 30 (0, 0) |
| Thread, 1 against 30 | every decision kept, only the thumbnail differs (0) |
| Truth | `unit_motion` 1125 of 1125, `unit_image` 1078 of 1078, the base's counts |
| Planted study, false acceptances, ring correlation | the base's own (the same sources; not run again) |
| Quality at seed 1 | holds on all five lists (0); every field is the base's |
| Time | status 6, no loss and no gain: `worker_s - read_s` within its floor in all eight slots (-1.1 to +2.6 %); the patch search -0.5 to +4.3 % (20 quiet runs, one attempt refused and run again) |

## 4. The counts a movie, and what they leave the card port

Means over a list's five movies at seed 1 and 30 threads, from the instruments' records
(`K/tables/base_counts.csv`, `K/tables/counts_part2.csv`). A discrete search inverts one correlation map.

| List (frames, patches) | Discrete maps: base, Part 1, pairs, fours | Continuous trial points: base, Part 1, pairs, fours | Frames of patches at the outer limit: base, groups |
| --- | --- | --- | --- |
| B (24, 156) | 17,952; 17,952; 6,192; 6,192 | 59,588; 0; 33,501; 33,501 | 84 %; 100 % |
| R (54, 204) | 44,399; 44,399; 19,391; 9,836 | 91,158; 0; 77,158; 35,118 | 26 %; 100 % |
| S20 (54, 121) | 62,953; 62,953; 23,744; 8,812 | 152,521; 0; 95,431; 38,908 | 96 %; 100 % |
| S40 (27, 121) | 23,447; 23,447; 8,571; 8,571 | 61,463; 0; 38,802; 38,802 | 89 %; 100 % |
| C (50, 36) | 7,830; 7,830; 2,995; 1,435 | 16,529; 0; 13,425; 5,816 | 26 %; 100 % |

The plan's two hypotheses on the counts: Part 1 takes the patch search's rounds from 100 to 220 a movie to
about 10 (it does: the discrete stage's 9 to 17 rounds are what is left); Part 2 divides the maps inverted by
the group's size (it divides them by more, 2.3 to 2.9 in pairs and 4.5 to 7.1 in fours where a movie takes
fours, since the grouped discrete stage also runs fewer iterations).

For the card port's Phase 1 nothing changes: the patch search it ports is today's. It writes a continuous
solve for the patches (9 in 10 of the rounds, a third of the patch search's seconds on the host) and a
discrete stage that inverts one map a frame of a patch a round, 7,830 to 62,953 maps a movie on the gallery.
The card plan is not edited (decision 7). If the maintainer overrules a removal (section 9), Part 1 would
leave the port no continuous solve for the patches, and Part 2 a half or a quarter of the maps and trials.

## 5. The times

Timing block, 20 quiet runs a state under `preprocess_bench.py quiet` (refused attempts judged nothing and were
run again: base 1, Part 1 2, pairs 3, fours 1). Seconds over a list's five movies, the mean of two runs, with
the difference from the base. Floors are 2 % but R at 4 threads (worker, 2.54 %) and S at 30 threads (worker
2.97 %, patch 4.01 %).

| List | State | worker_s - read_s, 4 threads | 30 threads | patch search, matched, 4 threads | 30 threads |
| --- | --- | --- | --- | --- | --- |
| B | base | 11.895 | 5.235 | 3.658 | 1.135 |
| | Part 1 | 10.764 (-9.5 %) | 5.046 (-3.6 %) | 2.490 (-32 %) | 0.814 (-28 %) |
| | pairs | 10.643 (-10.5 %) | 5.160 (-1.4 %) | 2.304 (-37 %) | 0.878 (-23 %) |
| | fours (pairs at 24 frames) | 10.559 (-11.2 %) | 5.113 (-2.3 %) | 2.280 (-38 %) | 0.864 (-24 %) |
| R | base | 41.642 | 18.213 | 6.961 | 2.292 |
| | Part 1 | 39.281 (-5.7 %) | 17.780 (-2.4 %) | 4.960 (-29 %) | 1.601 (-30 %) |
| | pairs | 39.837 (-4.3 %) | 18.050 (-0.9 %) | 5.614 (-19 %) | 1.981 (-14 %) |
| | fours | 38.553 (-7.4 %) | 17.657 (-3.1 %) | 4.338 (-38 %) | 1.764 (-23 %) |
| S | base | 16.706 | 6.853 | 5.710 (matched with Part 2: 4.508) | 1.709 (1.337) |
| | Part 1 | 14.727 (-11.9 %) | 6.460 (-5.7 %) | 3.502 (-39 %) | 1.165 (-32 %) |
| | pairs | 14.770 (-11.6 %) | 6.434 (-6.1 %) | 3.129 (-31 % of 4.508) | 1.048 (-22 % of 1.337) |
| | fours | 13.861 (-17.0 %) | 6.381 (-6.9 %) | 2.408 (-47 %) | 0.913 (-32 %) |
| C | base | 4.761 | 2.257 | 1.595 | 0.617 |
| | Part 1 | 4.302 (-9.6 %) | 2.042 (-9.5 %) | 1.135 (-29 %) | 0.419 (-32 %) |
| | pairs | 4.228 (-11.2 %) | 2.103 (-6.8 %) | 1.050 (-34 %) | 0.474 (-23 %) |
| | fours | 3.899 (-18.1 %) | 1.992 (-11.7 %) | 0.726 (-54 %) | 0.366 (-41 %) |

Production and matched time are the same but on S under Part 2, where one movie of S20 is accepted without
the retry the base needs: over all movies the patch search of S is 5.710, 3.643 (pairs) and 2.741 (fours) s at
4 threads and 1.709, 1.216 and 1.038 at 30; the matched rows above leave that movie out (4.5 of 5 movies). The
patch search is 13 to 34 % of the judged time on the base. A worker's peak on R is 27.0 to 27.5 GiB in every
state: the patches' rows are not the peak.

## 6. Patch decisions, false acceptances, and what the thresholds test

**Changed decisions or grids, 25 movies at seed 1.** Part 1: none. Part 2: one, in both arms, S20's
`FoilHole_13488668_Data_13474093_44_20231213_181042_EER.eer`, which the base accepts on 11 x 11 after a retry
(157 patches searched) and both arms accept at once (121).

| State | gofx, gofy | Observations' RMS, x, y | ctfres | Ring correlation, band 1, band 2 | Patch search, s |
| --- | --- | --- | --- | --- | --- |
| base | 1.34, 1.08 | not in the base's record | 3.21 | 0.10526, 0.04365 | 0.787 |
| pairs | 1.45, 1.44 | 1.53, 1.54 | 3.22 | 0.10466, 0.04214 | 0.526 |
| fours | 1.41, 1.13 | 1.38, 1.15 | 3.35 | 0.10407, 0.04124 | 0.256 |

The seconds are of the instruments' runs and are not timed. On this movie the groups save a retry and deliver
half sums that correlate a little less.

**False acceptances in the planted study** (an accepted model whose delivered error is above the drift's
alone; seeds 1 to 8, 144 movies a state; `K/tables/report/false_by_condition.txt`): base 22, Part 1 16, pairs
22, fours 22. The base's are at 8 frames but one: linear level 1 one of eight, level 2 four, level 3 eight;
stress level 3 eight; linear, 24 frames, level 3 one. At level 3 of the 8-frame movies every state accepts
every model and delivers a field 2.1 to 2.4 times worse than the drift alone, with `gofx` and `gofy` of 1.6 to
2.1. Part 1 clears six (the five at 8 frames, levels 1 and 2, and the one at 24 frames) by delivering a better
field there (at 8 frames 0.56 and 0.88 pixel against 0.85 and 1.20), not by rejecting a model.

**What the thresholds test now: what they tested before.** No part stays, so `gofx` and `gofy` are the RMS of
all patches' frame by frame tracks about the fitted polynomial, a patch's offset removed, in micrograph
pixels, held below 4 (5 for `first` and `relion`). In the planted study no state's residual came near a
threshold while models that should have been refused were accepted; on the gallery the base's values are 0.9
to 3.3. A smoother track lowers the residual without bettering the field (finding 6). What the thresholds
should become is the maintainer's (decision 5); the planted study, with its false acceptance count and its
delivered error, is the instrument that can judge a proposal.

## 7. Decisions taken under delegation

Each is recorded in the plan's Progress entry of its phase.

- Phase 0. The head held no Part 0, so the patch was applied (R4, R16). The stress trajectory's constant
  (0.1814 of the exposure), the rounds of the fixture's fixed point (3 at 8 frames, 6 otherwise), the harness's
  detector (760 x 724, because the iterator's sums need 512-pixel tiles) and its grids (3 x 3, retry 2 x 2)
  were measured or set and frozen before any candidate (R6). Readings of section 5: the endpoint's unit is a
  seed; "the fractionated trajectory" is the linear one; S is S20 and S40 as their mean in the time and ring
  rules; a band 2 that does not judge beside a band 1 that holds gives the ring rule's status 0.
  `ring_verdict.sh` became `ring_verdict.py`; every script returns 2 for what it cannot read.
- Phase 1. The caller tells the aligner by an optional `continuous` argument. The tester's cases that ran a
  patch through both stages were rewritten for the discrete stage with today's bounds; when two failed, the
  other reading (leave the tester's patch source on both stages) was not taken, since it would have been
  chosen after the failure. Part 1 was taken out (R10).
- Phase 2. The readings R15 leaves to the run: the size by an optional `group` argument and one constant in
  `simple_defs_motion`; the groups' sums formed in place by one kernel after `sum_refs`; `fit_track` on the
  groups' observations through `svd_multifit`; the observations' RMS in the `BENCH` record, not on the
  micrograph's row. "The same bytes of tracks and model" for the planted movies of 8 and 23 frames is read as
  the tracks' files byte for byte and the model's file but for the folder of the movie's stored path. The
  fours arm was measured in full although the pairs arm had already failed, because the exit asks for both.
  The base's seeds 11 to 16 were run on S20 where the quality rule asked for them. A probe was built to find
  the mechanism; it judged nothing. Part 2 was taken out (R10).
- Phase 3. The pages and the policy are not edited (section 2). The closing timing block was run in its full
  form, two runs a slot, because the frozen `time_table.py` judges a slot from two quiet runs. The endpoint on
  the fresh seeds is reported from the tables the gate's fresh run made, without a verdict.

## 8. Deviations from the plan

- **Expected effects that did not occur.** Part 1 was expected to be non-inferior; it is better on planted
  movies and worse on one fixture's track and on C's half sums. Part 2 was expected to gain accuracy from more
  signal a search; it loses some. The plan's worry that groups would raise the noise floor of band 1 (the
  joint fit of the last run did) did not occur: the floors are 0.0008 to 0.0011 against the base's 0.0015.
- **Builds.** Every tree was built in the repository's Pixi environment (gfortran 15.3.0, cmake 4.5.1, no
  MLX, `make -j12`), as the run's notes say, not with Homebrew's compiler.
- **The fixture** takes an optional detector size (Phase 0), which section 5 does not mention; it left the
  tree with the parts.
- **Two calls corrected and recorded.** The first call of the planted tracks' check on the pairs arm asked for
  four files a folder where it holds two and returned 1; the quality rule's last step for the fours arm on S20
  first had no evidence (status 2) until the base's seeds were run. Both calls of each are in the verdicts'
  files.
- **One tool left with a fault.** `acceptance_report.py` reads a key for the observations' RMS that the record
  spells otherwise and prints none; it is under the frozen hashes and was not changed, and the two arms'
  values in section 6 were read from the records.
- **Files outside the table:** none.

## 9. Left open for the maintainer (R13)

**To decide.**

1. *Part 1.* It fails two gates and was taken out as section 4 says. What weighs for it: the planted study
   (16 of 18 better), fewer false acceptances, no changed decision, 28 to 39 % of the patch search. Against:
   the tester's bound on one patch's track (which bound is "asserted today" for both stages and was not
   widened) and 2 % of band 1 and 6 % of band 2 on C. Overruling needs a ruling on the truth rule, which no
   ruling of this run waives. To restore it: `patch -p1 < K/removed/part1.diff`.
2. *Part 2.* It fails one gate in both arms. What weighs for it: 14 to 54 % of the patch search, a retry
   avoided, C's band 1 up by 0.9 and 1.4 %. Against: the delivered field of the planted study and no gain on
   the endpoint. To restore it: `patch -p1 < K/removed/part2.diff` (fours; one constant makes it pairs).
3. *The thresholds on `gofx` and `gofy`* (decision 5): section 6.

**Reported, not gated.** The defocus fields recorded over eight seeds where the base holds its own, all below
the stop's 0.01 micron: Part 1 +0.0013 and +0.0017 (R, grid fields of one movie); pairs +0.0054, +0.0046 (R)
and +0.0040 (C, `astig_cos_um`); fours +0.0042, +0.0039 (R), +0.0032 (C), -0.0022 (S20, `astig_sin_um`). Band
2 of the ring correlation did not judge Part 2 (C's noise floors 0.002 apart). `ctfres` of one C movie judges
nothing: the base's seeds 9 to 16 are 4.4 shells poorer than its 1 to 8.

**Follow-up runs the results suggest, none started.** A grouped search whose tracks leave in steps, or in
the discrete stage alone, is another estimator than section 2's (the probe's lead). A patch search that ends
after the discrete stage only where the planted and real evidence agree would need to explain C first: C and
R are the lists whose patches mostly meet the continuous stage's outer test. The voltage's factor of the dose
weights (section 1, item 5: a movie at 120 kV is weighted as one at 300 kV) is untouched and still open.

## 10. Not run here

Linux and x86 (the bits of a team there, the timing); a build with MLX and anything on the GPU; a run through
the GUI or the stream; the simulated workflows (`test=simulated_workflow`, `test=stream_preproc`) and the CTest
entries beyond the fast gate, `unit_motion` and `unit_image`. Ghostscript and gnuplot are not installed on the
M5, so the shift plots are the `.eps` files as written. Part 0 was built and run on macOS only.

## 11. Text proposed for the skills, not applied

**simple-main-ctf** (from `/Users/hael/agent_runs/ctf_patch_astig/patches/0002-skill-simple-main-ctf.patch`),
three sentences:

- In the rule on `dfmin` and `dfmax`, for "A patch is bounded by its mean and its astigmatism around the
  micrograph's, not by each defocus.": "A patch fits its mean defocus alone, within 1 micron of the
  micrograph's: its astigmatism, angle and phase are the micrograph's, and the `ctfdoc`'s two polynomials
  differ in their constant term only. Never give a patch an astigmatism of its own."
- In "Where to start", for "`fit_patches` (every patch through `fit_rows`)": "`fit_patches` (every patch's
  mean defocus through `fit_rows`, the micrograph's astigmatism in the phase it does not adjust)".
- In "Tests", in the sentence on `suite=ctf_fit`, after "a fitted phase are recovered,": "the patches have
  the micrograph's astigmatism,".

**simple-main-motion**, one rule, since nothing of its text became false:

- "The patch search runs both stages on every frame of every patch. Leaving the continuous stage out and
  correlating frames in groups were each built and measured: both are faster and both lose (a planted track
  and the half sums of one data set; the delivered field of planted movies). Judge a change of the search on
  the delivered field of planted movies through the iterator and on the half sums, never on `gofx` and
  `gofy`: a smoother track lowers them whether or not the field is better."

## 12. What `K` holds, and what may be deleted

| Entry | Holds | After the read |
| --- | --- | --- |
| `frozen/` | the frozen file: baselines, floors, margins, calibrations, hashes | keep with the record |
| `tables/`, `logs/`, `removed/`, `arms/`, `plants/`, `tools/`, `lists/`, `checks/`, `calibration/`, `tracks1_base/`, `tracks1_part1/` | every table, verdict, log, the two removed parts' diffs with what judged them, the instruments' and probes' patches, the scripts | keep with the record (under 100 MB together) |
| `look/base/<list>/`, `look/final/<list>/` | the scientific block's micrographs, thumbnails and shift plots at seed 1 and 30 threads, for the eye | delete after looking |
| `runs/` (2.3 GB) | every run's folder with its logs, `BENCH` records and, at seed 1 on the scientific block, the products | may be deleted; the tables hold the numbers |
| `src_base`, `build_base` (0.9 GB) | the base's tree and install | may be deleted |
| `src_instr`, `build_instr` (0.9 GB), `src_instr1`, `src_instr2`, `src_probe`, `src_p2ref`, `src_p1diag`, `src_p0test`, `src_plrounds`, `src_fixcheck`, `src_head` (0.2 GB each) | the instruments' trees, the probes and the planted faults; each has its patch in `plants/` | may be deleted |
| `phase0_start/` to `phase3_start/`, `k0_tools_orig/`, `plants_input/`, `noise/` | the phase-start texts, the last run's tools as copied, inputs of the verdicts' plants, the noise movies' checksums (the movies are deleted) | may be deleted |

## 13. A commit message

The diff is seven files: the four of Part 0, the plan, the index and this report, which is new and untracked
(the static gate warns until it is added by name).

```
Fit one mean defocus per CTF patch; close the patch search's host run

A patch of the patched CTF fit had two unknowns, its two defoci, so a patch
of a few tiles fitted an astigmatism of its own and the two stored
polynomials drifted apart (2.7 to 34 nm on ten movies). fit_patches now fits
a patch's mean defocus alone, within 1 micron of the micrograph's, with the
micrograph's half difference and angle in the phase it does not adjust, and
fit_polynomial writes the two polynomials from the one fitted surface. The
micrograph's own fit and every product but the ctfdoc are unchanged. The
tester asserts that the patches have the micrograph's astigmatism, which
fails without the change; the page for people and the policy follow.

The run patch_search_host (plan and report under AI_notes/notes/planned)
also built and judged two changes of the patch search of motion correction,
each on gates frozen from the base first, and kept neither: the patches
without their continuous stage, and frames correlated in groups. Their
numbers are in the report; the motion code is untouched.

Built on the M5 in the Pixi environment (gfortran 15.3, no MLX): Release and
Debug, fast gate 15 of 15 each, unit_image 1078 of 1078, unit_motion 1125 of
1125, scripts/check_tree.sh. Not run: Linux, a build with MLX, x86, the
simulated workflows.

Review-before-push: results change for users: the ctfdoc's two patch polynomials now differ in their constant term only, so per-particle defoci taken from them move (0.2 to 2.7 nm RMS on the gallery's mean surface; the patches' astigmatism becomes the micrograph's). The skill simple-main-ctf has three sentences to change, proposed in the report and not applied. Two rejected method changes are recorded in the report for the maintainer to overrule or not.
```
