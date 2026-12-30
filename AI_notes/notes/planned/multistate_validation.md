# Multi-state validation: a standing plan for an agent

Status, 2026-12-29: written at `b4e9eb4c5` from the validation chain of 2026-11-15 and the stopped run
`ms_anneal`, and under way for the first time (section 1, Progress). Sections 3 and 5 hold drafted decisions and
readings that the maintainer has not ruled.

A plan that is run again whenever a change touches how `solve3D` or `refine3D_states` separates several states:
the stage schedule, the state draw, the search of a multi-state stage, the sampling units. An agent runs it from
the maintainer's Mac over ssh on dell2: it builds an export of the code, starts the blocks one after the other,
reads each result, and reports. There is no workflow program; the scripts in the run folder are tools, not part
of SIMPLE. One execution of the plan is a *run*.

Before a run, section 1 is filled in. The standing body (sections 2 to 7) changes only by a ruling. A run writes
its Progress at the end of this file and, when the next one starts, shrinks to one line of "Previous runs".

## 1. This run

| item | value |
| --- | --- |
| Question | does the head still separate the three states of F05 de novo, now that stage 5 of a multi-state particle `solve3D` and its final assignment search the state neighbourhood with one continuous view solve per state (`c6ec4a2ee`, 2026-12-29) in place of `prob` on 2,500 directions; and does that stage complete an unfinished separation as `prob` did |
| Code | the head of `origin/master` at launch, `b4e9eb4c5`, as a `git archive` export; recorded, not pinned |
| Machine | dell2, CPU only. The GPU route of the new stage, the reason for the change, is not run here |
| Arms | `lm`: the defaults. `no`: `cont_view=no`, which keeps `prob` in stage 5 (the stage 5 of every earlier run) |
| Blocks | A (build, gates), B (paired fixture, 20 seed offsets an arm), C (F05 de novo: three runs of `lm`, then three of `no`) |
| Budget | about 50 h of dell2 if both arms of block C run to the end: A 2 h, B a few hours (not priced before), C 6 to 7.5 h a run in November. A file `STOP` in the run root ends the chain before its next job |

## 2. The benchmark and the fixture

**F05**, the judge (ruling 12 of the [recovery plan](../completed/multistate_ab_initio_recovery.md), 2026-11-08).
80,000 simulated particles of three ribosome assemblies, box 128 at 3 Å per pixel, SNR 0.05: 24,000 of state 1,
48,000 of state 2 and 8,000 of state 3, the largest assembly. On dell2, read only, in
`~/agent_runs/ms_abinitio/scratch/keep/F05`: `P2_05/` (the 2D solution every de novo run copies; `P2_05.simple`),
`labels_f05.txt` (the true labels), `PT05/` (the project with the true poses), `truthcheck/` (the maps of the
truth). A de novo run is

```
simple_exec prg=solve3D pgrp=c1 mskdiam=300 nstates=3 nparts=2 nthr=8 print_states=yes projfile=P2_05.simple
```

from inside a fresh copy of `P2_05`, with `SIMPLE_SEED` unset. `print_states=yes` writes `states_stage<n>.txt` at
each stage end and `states_iter<nnn>.txt` at each iteration. A run's result is its last `states_iter` file, the
final assignment, scored against the true labels by `acc3.py <file> --truth labels_f05.txt --tsv` (accuracy under
the best matching of states, adjusted Rand index, recall per true state, populations, verdict).

**The fixture**, `simple_exec test=multistate_workflows`: 3,000 simulated particles of three compositional states
of beta-galactosidase at SNR 1. Without `suite=` it runs five routes (`labels`, `cavgs`, `shc`, `states`,
`consensus`) with their gates; `suite=shc` is the de novo multi-state `solve3D`. `cont_view=` given to the test
reaches `solve3D` in the `shc` route and `refine3D_states` in `states` and `consensus`; `seed_offset=` moves the
fixture's and the workflow's seeds. The entry is not registered in the nightly, which runs `suite=assignment` only.

## 3. Standing decisions

Standing, from the earlier runs:

1. *Separated*: accuracy at least 0.90 and every true state's recall at least 0.75. *Partial*: accuracy at least
   0.75, or exactly two states recovered. *Failed*: otherwise. These are `acc3.py`'s defaults.
2. The criterion: at least two of three F05 de novo runs separated.
3. The stopping rule: a run whose labels at the end of stage 4 score below 0.60 is stopped and counts as failed
   (the lowest stage-4 accuracy of a run that ended partial or better is 0.765).
4. One heavy job at a time on dell2: a de novo run at `nparts=2 nthr=8`, the nightly at `ncunits=16`.

Drafted on 2026-12-29 with this plan; they hold once the maintainer commits it:

5. A run that follows one change carries a control arm on the same commit when a key switches the change off. The
   arms differ in that key alone. The earlier bases are no control: between two validations lie hundreds of commits.
6. The fixture is run as pairs (block B): one thread, the same seed offset in both arms. Where the key acts from
   a stage on, the arms compute the same earlier stages, and the difference at the end is that stage's alone. The
   block checks this before it reads anything else, by comparing the arms' labels at the end of the last stage
   the key leaves alone. Pairs whose labels differ there are read as two unpaired profiles.
7. Three runs an arm on F05 cannot measure a modest difference between arms: a difference there is a lead. The
   count against the criterion is the finding.
8. The run changes no code. A defect it meets is described with its evidence; a repair is a patch against the
   base for the maintainer, made in a second copy of the export.

## 4. Blocks

Every script sets `SIMPLE_PATH` to the run's build, removes every other SIMPLE build from `PATH`, sets
`SIMPLE_QSYS=local` and unsets `SIMPLE_SEED` (`keep/scripts/env_head.sh`).

- **A, build and gates.** `git archive <commit>` into `keep/src_head`, with a copy of the built dependencies
  (`.deps`, from the last export on the machine). Release with tests, `-DNICE=OFF -DUSE_ARCHOPT=ON -DFORTLS=OFF`,
  installed into the tree; the fast gate (`build_head.sh`). Then a de novo run is started and stopped once stage 1
  iterates: F05's project is of 2026-11 and the head must still read it. Then `simple_exec
  test=multistate_workflows nthr=8` in `entry/`, and `simple_exec test=nightly ncunits=16 dir=<root>/nightly`.
  A failure here is recorded and classified against the previous run's, and the run goes on.
- **B, the paired fixture.** `simple_exec test=multistate_workflows suite=shc nthr=1 seed_offset=<k> [key]` for
  `k` = 0 to 19 in both arms, each execution in its own directory, sixteen at a time (`shc_one.sh`), and seed
  offset 0 of the default arm twice, as the check that one thread repeats itself. Of each execution the text
  outputs are kept (`metrics.tsv`, the logs, the labels per stage) and the rest deleted.
- **C, F05 de novo.** Three runs an arm, the default arm first, each with its watchers (`dn_f05_one.sh`: the
  stopping rule, the statistics files, the project at each stage end), then `dn_analyze.sh` (accuracy per stage
  and per iteration in `metrics.txt`). The labels, the log, the metrics, the stage projects and the final maps
  are kept in `keep/runs/<run>/` with one line in `keep/runs/summary.tsv`, and the run directory is deleted.

## 5. Readings

Written on 2026-12-29 at 23:10 EST, before any result of the first run was read.

- **Block C against the criterion.** Two or three of the default arm's runs separated: the head meets it. One or
  none: it does not, as the base of 2026-11-23 did not (2 of 6).
- **Block C, which stage.** The accuracy at each stage end says where a run was decided. In the six runs of
  `ms_anneal` stage 3 decided: no run gained more than 0.03 after it. In the run of `86babf8` stages 4 and 5 still
  raised 0.852 to 0.939. A run that ends partial from stage-4 labels that already were partial is not charged to
  stage 5, unless stage 5 lowered its accuracy.
- **Block C, stage 5.** Its effect on a run is the accuracy of the final assignment less that of the stage-4
  labels. Under `prob` it was +0.001 to +0.024 in seven runs (the six of `ms_anneal`, one of `86babf8`). A default
  run that ends below its stage-4 accuracy is a lead against the new stage; the arms' gains side by side are
  reported, and at three runs an arm they are a lead (decision 7).
- **Block B.** Per pair with equal stage-4 labels: whether each arm resolves every true state (the route's own
  row), and the differences in accuracy, adjusted Rand index and median rotation error. With `b` pairs resolved
  by the control alone and `c` by the default alone, the default loses states if a one-sided exact sign test on
  `b` against `c` gives p ≤ 0.05 (5 against 0, 7 against 1); `b` above `c` without it is a lead. The count of
  the default arm is reported beside the route's floor of 6 of 20, which was set at eight threads.
- **What the run does not show.** The GPU route, real data, `refine3D_states` (not in this plan, below).

## 6. Not in this plan

- `refine3D_states` on F05 from the true poses: the plan of the run `rs_cont_view`
  ([record](../completed/refine3D_states_cont_view_validation.md)) has the recipe. A run that follows a change of
  `refine3D_states` adds it as a block.
- The SNR 0.01 set in `/data2/multistate_bench` (a stress case since ruling 12), real data, the GPU route.
- Locating a regression between two validations.

## 7. On dell2

- `~/src/SIMPLE` there is the maintainer's checkout and is not used. A run lives in
  `~/agent_runs/ms_validate_<commit>`: `keep/` (`src_head`, `build_head`, `scripts`, `tools`, `runs`, `shc`),
  `logs/`, `entry/`, `nightly/`. A new run copies the last run's `keep/scripts` and `keep/tools` and repoints
  their root.
- `python3` is 3.14 without numpy: the tools run with `python3 -I`. `/tmp` is in RAM; `TMPDIR` is `~/tmp`.
- Both drives are QLC: bulky outputs are deleted as soon as their numbers are kept.

## Previous runs

- 2026-11-11 to 13, `1c12bb4eb` (run `ms_abinitio2`): 4 of 5 F05 runs separated (0.996, 0.969, 0.969, 0.969;
  one partial at 0.863). It set the criterion.
- 2026-11-15, `86babf8` and `4282d58a3` (`~/agent_runs/ms_validate_*`): the entry passed at both; the nightly
  failed `pose_student` at both and `class_student` at the first; one F05 run each, separated at 0.939 and at
  0.927 (the second stopped by the maintainer at iteration 81, the chains stopped by him before their other runs).
- 2026-11-20 to 23, `7a679f424` (run `ms_anneal`, [record](../completed/multistate_sigma2_anneal_validation.md)):
  `sigma2_anneal=yes` against `no`. The fixture's `shc` route 16 of 20 in both arms, `consensus` 11 and 14 of 20.
  F05: 1 of 3 separated in each arm, decided in stage 3. The criterion was not met and the run stopped there;
  its questions were not ruled.

## Progress

Run of 2026-12-29, dell2, `~/agent_runs/ms_validate_b4e9eb4`, base `b4e9eb4c5`, chain started 23:03 EST
(`logs/chain.log`).

- Block A, build: gfortran 15.2.0, 123 s, linker warnings only; the fast gate 15 of 15. The head reads the
  project of 2026-11 and iterates stage 1 at about 9 s an iteration (30,000 of 80,000 particles sampled).
