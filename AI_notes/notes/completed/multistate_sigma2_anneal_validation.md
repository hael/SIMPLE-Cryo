# Multi-state workflows under scoring-noise annealing: record of the run `ms_anneal`

2026-11-20 to 23, dell2, unattended (`arun`), base `7a679f424`. Stopped in its Phase 2 by its own rule and never
ruled. Closed 2026-12-29: its open questions are carried by the standing
[multi-state validation plan](../planned/multistate_validation.md). The plan's text is in git
(`git show b4e9eb4c5:AI_notes/notes/planned/multistate_sigma2_anneal_validation.md`). The run's Progress was never
in the repository: this record holds its measurements, and the full text is on dell2 in
`~/agent_runs/ms_anneal/repo/doc/implementation_notes/planned/multistate_sigma2_anneal_validation.md`.

## The question

`sigma2_anneal=yes` became the default of `solve3D`, `refine3D_auto` and `refine3D_states` in `5709265cb`
(2026-11-20). Every multi-state control before it had scored against measured noise. The run compared the default
(arm Y) with `sigma2_anneal=no` (arm N) on one commit, one key apart.

## What was measured

**The small fixture** (`multistate_workflows`, 3,000 particles at SNR 1, 20 seed offsets an arm at eight threads):

| route | Y: every state resolved | N | median accuracy Y / N |
| --- | --- | --- | --- |
| `shc` (de novo `solve3D`) | 16/20 | 16/20 | 0.9998 / 0.9985 |
| `states` (`refine3D_states` from the true poses) | 20/20 | 20/20 | 1.0000 / 1.0000 |
| `consensus` (single-state `solve3D`, then `refine3D_states`) | 11/20 | 14/20 | 0.9963 / 0.9342 |

The `consensus` route had resolved every state in 40 of 40 runs in October. On this base it lost a state in 9 and
6 of 20 runs: the first iteration of the `refine3D_states` march nearly emptied the middle state in both arms, and
the run then refilled it or drained it. Annealed runs that resolved were more accurate.

**F05** (80,000 particles, three states of 24,000, 48,000 and 8,000 at SNR 0.05; `solve3D pgrp=c1 mskdiam=300
nstates=3 nparts=2 nthr=8` from the 2D solution, no seed; the final assignment scored against the true labels):

| run | arm | verdict | accuracy | recall of states 1 / 2 / 3 | accuracy at the stage ends 1 to 5 | wall |
| --- | --- | --- | --- | --- | --- | --- |
| `dn_F05_Y_1` | Y | partial | 0.876 | 0.837 / 0.941 / 0.605 | 0.692, 0.775, 0.864, 0.869, 0.876 | 7 h 22 min |
| `dn_F05_N_1` | N | partial | 0.785 | 0.509 / 0.952 / 0.605 | 0.722, 0.742, 0.782, 0.783, 0.785 | 6 h 35 min |
| `dn_F05_Y_2` | Y | separated | 0.992 | 0.999 / 0.988 / 1.000 | 0.699, 0.800, 0.988, 0.991, 0.992 | 7 h 04 min |
| `dn_F05_N_2` | N | partial | 0.895 | 0.887 / 0.952 / 0.582 | 0.753, 0.766, 0.888, 0.891, 0.895 | 7 h 20 min |
| `dn_F05_Y_3` | Y | partial | 0.893 | 0.956 / 0.889 / 0.735 | 0.808, 0.743, 0.878, 0.881, 0.892 | 7 h 12 min |
| `dn_F05_N_3` | N | separated | 0.913 | 0.989 / 0.897 / 0.785 | 0.725, 0.794, 0.884, 0.890, 0.912 | 7 h 17 min |

- One run in three separated in each arm. The standing criterion is two of three. The earlier bases, all
  unannealed, had separated 4 of 5 runs (`1c12bb4eb`, 2026-11-11 to 13) and 1 of 1 (`4282d58a3`, 2026-11-15).
- The arms did not differ: the same count, median accuracy 0.893 and 0.895, the same failure.
- The failure: the least populated state (state 3, 8,000 particles, the largest assembly) is not gathered on its
  own. It ends shared with part of state 2 or mixed with both others. Stage 3, the first `prob` stage, decides: the
  separated runs of the earlier bases stood at 0.91 or more at its end, here only `dn_F05_Y_2` did (0.988), and
  the others gained at most 0.03 after it.
- Stage 5 (`prob` on 2,500 directions) and the final assignment together added 0.001 to 0.024 of accuracy to the
  stage-4 labels in the six runs.
- The annealing weights of every iteration of the three annealed runs were the schedule's (white ceiling to the
  smoothed bootstrap over stages 1 and 2, on to measured noise over stage 3, measured noise in stages 4 and 5).
- The entry at eight threads failed in the `consensus` route only (accuracy 0.700, one estimated state empty);
  the nightly passed 21 of 22 with the same failure.

## What it decided, and what it left

- Annealing is not what costs the states: no change of the default for `nstates > 1`, no candidate tried.
- The run stopped on its third reading (both arms at most 1 of 3: the base no longer meets the criterion) and
  asked the maintainer two things. Neither was answered:
  1. Whether to locate the change among the 23 commits between `4282d58a3` and the base that touch solve3D's
     path (the sticky subset `8363af240`, the equal class quotas `11f832a8e`, the removal of the 3D in-plane
     posterior insertion `fd9af0add`, `nsample_ramp` given up `6668fb842`, the low-pass fix `a4881e6c4`). Not
     done. One of the five has been looked at since, on another 2D start: under equal class quotas a minority
     state without a 2D class of its own was drained
     ([sampling defaults](../planned/solve3D_balance_none_default.md)). Whether the head meets the criterion is
     what the standing plan's run of 2026-12-29 measures.
  2. Whether to run its Phase 3, `refine3D_states` on F05 from the true poses. The run `rs_cont_view`
     (2026-12-13, [report](refine3D_states_cont_view_validation_report.md)) ran that under the default and
     separated at 1.000 in both of its arms.
- The loss of a state in the `consensus` route is not followed up here.
- Its test change (`sigma2_anneal=` passed on by `multistate_workflows` and by `test=profile`) was not applied to
  master. It is `~/agent_runs/ms_anneal/review/phase_1.diff` on dell2, against `7a679f424`.

## Evidence on dell2

`~/agent_runs/ms_anneal`: `RUN_STATUS.md`, `state/journal_phase_{0,1,2}.md`, `scratch/keep/runs/summary.tsv` and a
folder per F05 run (labels per stage and iteration, log, metrics, stage projects, maps, docking, annealing table),
`scratch/keep/phase1/` (the six profiles), `scratch/keep/{scripts,tools}` (3.1 GB in all).
