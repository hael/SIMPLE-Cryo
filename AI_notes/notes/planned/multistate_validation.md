# Multi-state validation: a standing plan for an agent

Status, 2026-12-31: written at `b4e9eb4c5` from the validation chain of 2026-11-15 and the stopped run
`ms_anneal`, and run once, 2026-12-29 to 31 (section 1, Progress): the criterion is met, with 3 of 3 F05 runs
separated in each arm. Sections 3 and 5 hold drafted decisions and readings that the maintainer has not ruled.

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
  outputs are kept (`metrics.tsv`, the logs, the labels per stage) and the rest deleted. `shc_summary.py` reads
  the block; the truth of a seed offset is in the build's fixture cache (`test_runs/fixture_cache`).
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
- Block A, entry (`nthr=8`): exit 0 in 36 min, 518 rows and none failed. The `shc` route, the de novo one with
  the new stage 5, resolved every state: accuracy and ARI 1.000, map correlations 0.968 to 0.989, median
  rotation error 0.53 degrees. `states` and `consensus` at 1.000 too.
- Block A, nightly (`ncunits=16`): exit 0 in 41 min, 23 of 23 entries passed, `pose_student` and
  `class_student` among them (they failed in 2026-11) and `multistate_assignment`.
- Block B (2026-12-30, 00:20 to 05:42 EST): 41 executions, all exit 0. The repeat of seed offset 0 gave the
  same 82 rows and the same labels at every stage end. In all 20 pairs the arms hold the same labels at the end
  of stages 0 to 4, so each pair differs by stage 5 alone. The test deletes its scratch folder, and the labels
  per stage with it: a side loop copied them out, and is now part of `shc_one.sh`.
  - Every true state resolved: 15 of 20 in each arm, on the same seeds (`b` = 0, `c` = 0; the floor is 6). The
    five others (seeds 2, 3, 5, 12, 17) entered stage 5 at accuracy 0.58 to 0.83, and neither stage 5 resolved
    them.
  - Final accuracy: the default is below the control in no pair (mean +0.016). No run of either arm ended below
    its stage-4 accuracy. The eight pairs that entered stage 5 below 0.99, as seed: stage 4 / default / control:
    0: 0.734 / 0.990 / 0.876; 2: 0.827 / 0.850 / 0.832; 3: 0.595 / 0.639 / 0.637; 5: 0.579 / 0.703 / 0.588;
    9: 0.829 / 0.999 / 0.960; 12: 0.760 / 0.800 / 0.800; 17: 0.801 / 0.817 / 0.804; 18: 0.966 / 0.993 / 0.976.
  - Median rotation error: lower in every pair, 0.33 to 1.36 degrees against 1.38 to 1.77 (mean difference
    0.78).
  - Mean wall time of stage 5 at one thread, sixteen at once: 2,971 s against 3,964 s; stages 1 to 4 together
    2,584 s against 2,546 s.
  - By the reading of section 5 the default loses no state, and on this fixture it completes an unfinished
    separation at least as well as `prob` did. The summary is `keep/shc/summary.txt`.
- Block C (2026-12-30 05:42 to 2026-12-31 02:21 EST): six runs, all exit 0, none stopped by the rule, 2.4 to
  4.1 h each. Separated: 3 of 3 in the default arm and 3 of 3 in the control arm. By the reading of section 5
  the head meets the criterion. Both arms did better than the base of 2026-11-23 (2 of 6); since the control
  arm did too, that is not the new stage 5's doing. Accuracy at each stage end and of the final assignment, the
  recalls of the true states at the end (24,000 / 48,000 / 8,000 particles), stage 5 (iterations, time), the
  final assignment with the reconstruction after it, and the wall time:

  | run | stage 1 | 2 | 3 | 4 | 5 | final | final less stage 4 | recalls | stage 5 | after it | wall |
  | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
  | `dn_F05_lm_1` | 0.840 | 0.840 | 0.925 | 0.935 | 0.938 | 0.9375 | +0.002 | 0.926, 0.973, 0.7575 | 12, 5,998 s | 1,431 s | 14,841 s |
  | `dn_F05_lm_2` | 0.851 | 0.955 | 0.981 | 0.981 | 0.984 | 0.9839 | +0.003 | 1.000, 0.976, 0.984 | 11, 5,581 s | 1,439 s | 11,908 s |
  | `dn_F05_lm_3` | 0.922 | 0.973 | 0.980 | 0.982 | 0.983 | 0.9829 | +0.001 | 1.000, 0.976, 0.972 | 10, 5,819 s | 1,658 s | 13,952 s |
  | `dn_F05_no_1` | 0.946 | 0.973 | 0.984 | 0.986 | 0.988 | 0.9882 | +0.002 | 0.990, 0.985, 0.999 | 8, 3,573 s | 950 s | 8,669 s |
  | `dn_F05_no_2` | 0.750 | 0.798 | 0.899 | 0.898 | 0.919 | 0.9206 | +0.023 | 0.999, 0.893, 0.851 | 10, 5,463 s | 1,535 s | 14,461 s |
  | `dn_F05_no_3` | 0.885 | 0.905 | 0.952 | 0.960 | 0.964 | 0.9644 | +0.005 | 0.963, 0.965, 0.965 | 8, 3,443 s | 1,052 s | 10,395 s |

  - Which stage: `lm_2`, `lm_3` and `no_1` were separated at the end of stage 2 and gained at most 0.03 after
    it; `no_3` at the end of stage 3. `lm_1` found its third state in stage 3 (recall of the 8,000-particle
    state 0.003 at the end of stage 2, 0.735 at the end of stage 3) and passed the bar in stage 4. It ends
    separated with that recall at 0.7575 against the floor of 0.75, a margin of 60 particles. `no_2` was partial
    at the end of stage 4 (accuracy 0.898) and stage 5 under `prob` took it over the bar.
  - Stage 5: the final accuracy less that of stage 4 is +0.001 to +0.003 in the default arm, and +0.002, +0.023
    and +0.005 in the control arm, inside the +0.001 to +0.024 of the seven earlier runs under `prob`. No default
    run ended below its stage-4 accuracy. In `lm_1` the recall of the 8,000-particle state went from 0.7594 at
    the end of stage 4 to 0.7575 while the accuracy rose. No default run entered stage 5 as far from separated
    as `no_2` did, so F05 has not shown the new stage completing a separation of that kind; block B has.
  - Time (`nparts=2 nthr=8`), a lead by decision 7: stage 5 and what follows it took 7,020 to 7,480 s in the
    default arm, against 4,500 s and 4,520 s in two control runs and 7,000 s in the third. An iteration of
    stage 5 took 500 to 582 s against 430 to 546 s. At one thread on the fixture (block B) the default was the
    shorter one. Stages 1 to 4, the same code in both arms, took 4,146 to 7,462 s (stage 4 ran 6 to 15
    iterations), so the total wall times do not compare the arms.
  - The tools: `run_metrics3.py` took a stage's start and end from two log lines that the head no longer writes,
    so the `metrics.txt` of the runs had no row per stage. It now also reads `>>> STAGE n WITH` and the first
    `SOLVE3D ASSIGNMENT COVERAGE` (`keep/tools`, 2026-12-31), the six `metrics.txt` were made again from the
    kept files with the rows per iteration unchanged, and the table above is theirs. `chain.sh` now writes
    block B's summary itself. In `chain.log` the line of an F05 run starts with `lm<i>:` or `no<i>:`.
- The run ended 2026-12-31 02:21 EST after 27 h of dell2. Not shown by it, as section 5 says: the GPU route of
  the new stage, real data, `refine3D_states`.
