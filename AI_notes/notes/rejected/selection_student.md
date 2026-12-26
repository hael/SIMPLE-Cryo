# The selection student: not pursued

Rejected (Hans, 2026-12-26): particle selection by a network has been taken over by Joe's neural networks. The plan
was written on 2026-11-15 against `a4881e6c4` and waited for approval. Nothing of it was implemented and no particle
was measured.

**What it proposed.** The class student's network trained across several data sets to predict whether a particle
ends up in a selected class: `psel`, the posterior mass on a bank of selected class averages, with a loss on the
mass of the target's group and a frame common to every data set (the same band and half ring, each set whitened by
its own spectrum). Labels and control came from solve2D with `model_cavgs_rejection` at two seeds. The verdict was
pre-registered: on a data set it had not seen, does `psel` predict the class-average machinery's verdict nearly as
well as that machinery reproduces its own verdict from another seed?

**What is left of it.** The two costs it named for a rule on class averages stand: the rule is capped by the purity
of the classes, and it needs a 2D run first. Its Phase 0, the reproducibility of `model_cavgs_rejection` as a
per-particle label between two seeds, was never run.

**The text.** `git show 703dfa05c:AI_notes/notes/planned/selection_student.md`.
