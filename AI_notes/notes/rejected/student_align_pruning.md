# The students' alignment, pruned to the screen's best: not pursued

Rejected (Hans, 2026-12-26): no longer relevant. The plan was written on 2026-11-18 against `a26f57437`, for a run
`align_prune` that was never launched. Nothing of it was implemented or measured.

**What it proposed.** After prediction both students align each particle against every candidate (the class
student over up to 16 classes, the pose student over up to 64 directions and their mirrors), because both call the
polar shift-map search with `nbest` equal to the list's length. The plan was to refine only the screen's best few,
as the classic 2D search does, and to adopt the smallest `nbest` whose class averages and unseen maps were not
inferior at 0.7 of the cost or less.

**Why it is not needed.** The cost it attacked, 0.5 to 5 ms a particle on the host, is gone under `mlx=yes`: the
alignment after prediction runs on the card since `703dfa05c`. Measured on the M5 by the run `students_card`
([report](../completed/students_on_card_report.md)): the pose student's alignment 3.40 to 0.073 ms a particle on
TRPV1 and 2.7 to 0.06 ms on bgal; the class student's 82 to 95 % shorter on three sets. On the host route the cost
is as it was.

**The text.** `git show 703dfa05c:AI_notes/notes/planned/student_align_pruning.md`.
