# A candidate transformer for the pose student's shortlist: not pursued

Not pursued (Hans, 2026-12-25): no transformers for the pose student, and no judgement by transfer between data
sets. A student is trained on the data set it serves
([direction](../planned/polar_student_future_directions.md#what-the-students-are-for)). The plan was written on
2026-12-21 against `263ecdec8`. Nothing of it was implemented in SIMPLE and no particle was measured.

**What it proposed.** Of the 32 mirror pairs with the most student mass, choose eight for the physical alignment
so that the committed pose and the map match what 16 give. Rules without a network came first. A selector with
attention between the candidates came last, and held-out data sets were its primary test.

**What was checked.** Design only.

- An arithmetic check of the gain label: 333,169 candidate additions on pools of one to eight, the indicator equal
  to the change in coverage in every case.
- A gradient check of one attention block on the Mac with mlx-fortran `ef1a105`, float64 on the CPU device:
  `mlx_value_and_grad` agreed with central differences within 1.7e-11 on 299 sampled entries. The program is
  `~/agent_runs/pose_candidate_gradcheck/attn.f90` on the Mac.
- The units of the scores, read in the code: `eulprob_dist_switch` returns −log(corr) for the Euclidean objective,
  and `posterior_temperature` is π·wsqsum/(2·pftsz).

**What is left of it.** The rules without a network were never run: the top pairs by mass, by the score at the
stored shift, by a blend of the two in temperature units, and with greedy angular suppression. They need no
transformer and no second data set. Shortening the alignment within one data set was the subject of
[alignment pruning](student_align_pruning.md) and of the
[shortlist as a 3D neighbourhood](pose_shortlist_neighbourhood.md); both were given up on 2026-12-26, since the
alignment runs on the card.

**The text.** `git show aba3dc8bb:AI_notes/notes/planned/pose_student_candidate_transformer.md`.
