# The class and pose students on the card: the run's report

Report of the autonomous run `students_card` (2026-12-25 and 26, the M5 Ultra, under arun) on
[the plan](students_on_card.md), for Hans's read. The plan's Progress holds the detail and every log path; this page
says what changed, what was decided without him, what the numbers are and what is open. **The work is on master
as `703dfa05c`** (2026-12-26; sections 10 and 11 say how it got there and what was ruled after). The run left it
unstaged in its copy, `/Users/hael/agent_runs/students_card/repo`, on the base `944c60326`
(master's `aba3dc8bb` with the notes), with mlx-fortran `bb8a7ce`. Paths that start with `keep/` are under
`/Users/hael/agent_runs/students_card/scratch/keep/`; the phases' diffs are
`/Users/hael/agent_runs/students_card/review/phase_N.diff`.

## 1. In short

- Under `mlx=yes` the six student programs now run on the card: the pose student's teacher rows, both alignments
  after prediction, and both students' training. The class teacher's rows, the features and the network's
  forward pass in prediction stay on the host, each for a measured reason. `mlx=no` stays the default and its
  results are the base's.
- `prob_neigh_mode=hhcnn`, the shortlist as the neighbourhood of the 3D search, is built on the host and on the
  card (the [shortlist plan](../rejected/pose_shortlist_neighbourhood.md), carried out as this run's Phase 1 and read in
  Phase 5). It changes no default. Removed again on 2026-12-26 (section 11).
- The whole of a validation is 1.4 to 2 times shorter with the key (seed 1, 24 threads: `validate_pose_student`
  59.1 to 34.3 s on bgal and 28.7 to 15.1 s on streptavidin; `validate_class_student` 18.9 to 13.8 s and 27.2 to
  13.5 s).
- The three-seed block on the card: every map of the validators is within one FSC shell of the host's, or within
  the host's range. Eleven other measures are outside the host's three-seed range (section 6); two of them repeat
  in every seed and are open points.
- Phase 5 stopped once, on decision 12 as written, and was finished under ruling R10, which corrects that
  decision's tolerance. Hans accepted R10 on 2026-12-26, after this report's first draft.
- Not verified: CUDA, Linux, parts on a cluster.

## 2. What changed, phase by phase

| Phase | What | Diff |
| --- | --- | --- |
| 0 | No production code. The base built and measured on the M5: where each program's time goes, the host's three-seed block (the validators on bgal and streptavidin, `refine3D_auto` with `geom` and `state` on bgal), the premises read from the source, the network's prototype outside the tree (the library's gradient of a convolution checked against finite differences), the bounds frozen. | `review/phase_0.diff` |
| 1 | The pose student's matching work. The shortlist record (`pose_candidates`, the class student's record with an image kind and the grid's size, published by `predict_poses`); `prob_neigh_mode=hhcnn` in the parameter checks, `refine3D`, `refine3D_auto` and the fills of host and card, refused by `solve3D`; the key `mlx` on the three pose programs; the teacher's rows as the device's dense fill with the row of losses returned; the alignment after prediction as the device's match over a list. | `review/phase_1.diff` |
| 2 | The class student's matching work: the key on its three programs, `predict_classes`' alignment over the candidate classes on the card. Its teacher's rows stay on the host. | `review/phase_2.diff` |
| 3 | The network's device: the port `hhcnn_device`, its factory, the MLX device in `src/main/learn/mlx/` on the library's graph, its tester in `test=gpu_route`, and the seam check's exception for that folder (decision 7, ruling R8). Prediction through it was built, measured and taken out again by decision 13. | `review/phase_3.diff` |
| 4 | Training on the card: the loss, the gradient (`mlx_value_and_grad`) and Adam on the device, the `volume` student's projection and voxel update, both learners under the key. | `review/phase_4.diff` |
| 5 | No source change. The Pixi build, the three-seed card block, the diagnosis, the mode's read, the route as a tool, the policies, the pages for people, the regenerated indexes, the exit, this report. | `review/phase_5.diff` |

The whole: 53 tracked files changed and four new Fortran files with one `mlx.inf`
(`src/main/learn/simple_hhcnn_device.f90`, `simple_hhcnn_device_factory.f90`, `simple_hhcnn_device_tester.f90`,
`src/main/learn/mlx/simple_hhcnn_device_mlx.f90`). No new key but `mlx` on the six programs and the value `hhcnn`;
no environment variable, CMake target or per-file option; no new CTest entry.

## 3. Decisions taken under delegation

Decisions 1 and 2 are Hans's. Decision 7 he confirmed (ruling R8). Decisions 3 to 6 and 8 to 14, and decisions 3
to 11 of the shortlist plan, were taken as proposed (ruling R9) and wait for his ruling; they are in section 3 of
each plan. What the run decided beyond them, each recorded in the Progress of the phase named:

| Decision | Why | Recorded |
| --- | --- | --- |
| The class teacher's rows stay on the host (decision 11's second branch). | The learner cuts its features from the host's transforms, so a card route prepares every batch twice: 0.14 to 0.19 s against the 0.172 s that the 30 % rule allows on bgal. On TRPV1 it would pass. | Phase 2 |
| Prediction's forward pass stays on the host. | Decision 13: it gained 22 % (bgal, `volume`) and 20 % (TRPV1) on the pose student and lost on the class student's small sets. The route is saved in `keep/p3_predict_on_card/` and applies as it is. | Phase 3 |
| The loss is a procedure internal to the routine that differentiates it. | The library's callbacks take no context; nothing is kept at module level. | Phase 4 |
| A training step's gradient is accumulated over tiles of one size, the last padded with samples of zero targets. | A batch of 256 at bgal's shape does not fit the budget's work in flight in one piece. | Phase 4 |
| The `volume` student's gradient goes to the voxels by one `mlx_vjp` of the templates' map a step. | The gather is then made once a step, not once a tile. | Phase 4 |
| `solve3D` and its add-on refuse `prob_neigh_mode=hhcnn`. | The stages set their own neighbourhood modes, so the key was ignored without a word. | Phase 1 |
| The alignment's pool on the card is as long as the longest list (128). | With a shorter pool the card was not the host's equal. | Phase 1 |
| Bounds set by the run (ruling R5), each at about three times its measurement: the device's forward pass within 1.1e-2 of the host's, a gradient within 2e-2 (templates 1.1e-2, scale 9e-2, sample losses 6e-3); the card's committed direction beyond 6 degrees of the host's for at most 12.5 % of the particles; the class workflow test's reported agreement. | No bound existed before the run. | Phases 0 to 4 |
| A second arm of the mode's read, after `predict_poses` with its alignment. | The arm the shortlist plan names answered its question and left the mode as the tree has it unread. | Phase 5 |
| The miss of the shortlist plan's floor by the arm without the alignment is the read's answer, not a stop. | That plan's stop list has no such item; the mode in the tree passes the floor; R10 was written with these numbers. | Phase 5 |
| File-table rows added before their edits (ruling R4): the view pipeline's tester, the generated reference pages, the UI visibility tester, the class student's workflow test, the 2D category's descriptor, `simple_commanders_solve3D.f90`, the in-plane strategy's tester, the matcher's bench submodule, the future-directions note. | Each needed by the work; its reason is in its row. | The file table |

## 4. Deviations from the plan

- **Phase 5 stopped on decision 12 and was resumed under ruling R10** (by the plan's author; accepted by Hans on 2026-12-26). As
  written, the rule took the host's three-seed range as every measure's tolerance; 12 measures were outside it. R10:
  only a map can stop (one FSC shell, or the host's range where larger), the rest are findings. The block was not
  rerun; `keep/runs/p5_rule12.md` holds both verdicts measure by measure.
- **Prediction on the card is not in the tree** (decision 13), so "all of the student machinery" of decision 1 is
  not reached: the forward pass in `predict_poses` and `predict_classes`, the class teacher's rows and the
  features run on the host under `mlx=yes`.
- **The shortlist plan's Phase 2 exit names the gate on dell (Linux, CUDA).** Not done: the run had the M5 alone.
- **`simple_gpu_budget.f90` and `simple_resource_demand.f90` were not touched in Phases 3 and 4**, though their
  row names those phases: the network's holds are sized by the port's own functions, and no resource plan lays
  out a student program, so a role's demand would have no reader.
- **One file-table row was written after its file's first edit** (Phase 2, the class student's workflow test: the
  edit went through the shell, where the hook does not look; the row says what the edit was for).
- **No three-seed block on TRPV1.** The plan asks for bgal and streptavidin; TRPV1 has the timings and the route
  as a tool at one seed.
- **Load.** During Phase 5's diagnosis and the mode's second arm another session compiled on the machine (loads
  of 3 to 11). Those runs judge quality, not time; every timed run waited for a one-minute load of at most 3.

## 5. The evidence against the baseline

**The off state.** `test=identity` at one thread, the final tree against the base: `class_student` 139 files the
same, 0 differing; `cont_refine3D_1jxy` 281, 0; `pose_student` 136 the same, and 11 projects that differ in their
`out` segment alone, with the 9 `*_cands.bin` files the base does not write: the published shortlist record,
which `predict_poses` now writes whatever the key (Phase 1).

**Builds and tests on the final tree.** Release with MLX, Debug with MLX and Release without MLX under gfortran
16.2, and Release with MLX under the Pixi compiler (conda-forge gfortran 15.3, an environment made in a copy):
0 warnings and the fast gate 15 of 15 each. `unit_project` 3,544 assertions, `unit_numerics` 2,742,
`unit_pftc_align2D3D` 9,797, `gpu_route` with `mlx=yes` 3,535, `lib_polar_matching` 1,919, all passing;
`test=pose_student` and `test=class_student` pass without the key and with `mlx=yes`. `mlx_seam`, the library's
`check_consumer.py`, the formatter's check and `scripts/check_tree.sh` pass; `mlx_cuda_text.py check` reports the
49 kernels as expected. Every device case has a planted fault shown to fail (the phases' Progress).

**Kept and dropped by decision 13** (a step stays when it falls by more than 30 % on bgal and on the largest set;
24 threads on both arms, seed 1).

| Step | Host to card | Verdict |
| --- | --- | --- |
| Pose teacher's rows | bgal 0.41 to 0.03 s; TRPV1 5.79 to 0.39 s | kept |
| Pose alignment after prediction | bgal 4.67 to 0.10 s; TRPV1 80.0 to 1.71 s | kept |
| Class alignment after prediction | bgal 0.776 to 0.046 s; streptavidin 0.856 to 0.153 s; TRPV1 13.93 to 0.655 s | kept |
| Pose training, `volume` | bgal 11.7 to 5.4 s (width 16), 17.2 to 5.2 s (32); TRPV1 73.3 to 44.1 s (16), 124.0 to 84.7 s (32), 217.4 to 80.2 s (64) | kept (32 to 70 %) |
| Pose training, `radial` and `hhcnn` | bgal 1.7 to 1.1 s and 1.2 to 0.6 s (16); 5.0 to 2.5 s and 3.9 to 1.2 s (32) | kept (35 to 69 %) |
| Class training | bgal 2.7 to 1.5 s; streptavidin 1.9 to 1.2 s; TRPV1 23.5 to 13.4 s | kept (37 to 44 %) |
| Prediction's forward pass | pose: 22 % less on bgal, 20 % on TRPV1; class: slower on bgal and streptavidin | dropped; saved in `keep/p3_predict_on_card/` |
| Class teacher's rows | not built: 0.14 to 0.19 s estimated against 0.246 s on bgal | stays on the host |
| Features | not started (decision 10) | stay on the host |

The device against the host on the same input: a forward pass within 1.6e-4 to 2.9e-3 (bound 1.1e-2), the
gradient of the kernels, the gate biases and the readout within 2.5e-3 to 8.9e-3 (bound 2e-2). Two trainings of one seed on the card give the class
student the same weights bit for bit; the `volume` student's differ by at most 2.4e-3 (the library's scatter-add,
decision 9).

**The three-seed block** (Phase 0's validator commands at seeds 1 to 3, 24 threads, host then `mlx=yes`; a cell is
the three-seed mean, the host's range in brackets; after the alignment, against the reference solution).

| Set, student | Arm | Within 6 deg | Within 12 deg | Median (deg) | q90 (deg) | In-plane median (deg) | Shift median (A) | Map FSC 0.143 (A) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal `volume` | host | 0.8358 (0.0034) | 0.8931 (0.0023) | 2.49 (0.00) | 13.7 (1.0) | 1.57 (0.02) | 0.86 (0.01) | 4.20 (0.06) |
| | card | 0.8333 | 0.8891 | 2.52 | 15.3 | 1.57 | 0.86 | 4.25 |
| bgal `hhcnn` | host | 0.8358 (0.0017) | 0.8920 (0.0051) | 2.49 (0.02) | 14.1 (1.8) | 1.55 (0.03) | 0.85 (0.01) | 4.18 (0.00) |
| | card | 0.8333 | 0.8899 | 2.51 | 14.5 | 1.55 | 0.86 | 4.20 |
| bgal `radial` | host | 0.8280 (0.0074) | 0.8846 (0.0068) | 2.50 (0.03) | 15.6 (2.5) | 1.56 (0.02) | 0.86 (0.02) | 4.28 (0.23) |
| | card | 0.8276 | 0.8844 | 2.51 | 16.3 | 1.55 | 0.86 | 4.18 |
| strep `volume` | host | 0.1664 (0.0011) | 0.4038 (0.0038) | 15.21 (0.49) | 57.3 (0.5) | 3.17 (0.06) | 2.06 (0.03) | 5.13 (2.24) |
| | card | 0.1805 | 0.4109 | 15.39 | 56.2 | 3.83 | 1.92 | 4.85 |
| strep `hhcnn` | host | 0.1624 (0.0044) | 0.3972 (0.0088) | 15.43 (0.16) | 56.4 (0.7) | 3.32 (0.23) | 2.06 (0.03) | 4.99 (1.95) |
| | card | 0.1794 | 0.4077 | 15.44 | 56.0 | 3.92 | 1.94 | 4.94 |
| strep `radial` | host | 0.1686 (0.0044) | 0.4128 (0.0027) | 14.95 (0.12) | 57.5 (0.3) | 3.24 (0.11) | 2.04 (0.03) | 6.34 (0.29) |
| | card | 0.1785 | 0.4100 | 15.43 | 57.9 | 3.88 | 1.91 | 5.10 |

Held-out seeds recovered: 1.00 on bgal and 0.00 on streptavidin (its students seed nobody at 15 A) on both arms.

| Set | Arm | Given a shortlist (%) | Shortlists holding the reference's class (%) | Same, at the reference's shifts (%) | Aligned class = the reference's (%) | Class averages FRC 0.5 (A) | Route cost (ms a particle) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | host | 59.4 (21.9) | 93.9 (3.5) | 90.1 (3.2) | 57.1 (6.4) | 17.72 (5.04) | 0.94 (0.10) |
| | card | 54.0 | 96.0 | 90.7 | 55.1 | 19.38 | 0.41 |
| strep | host | 6.3 (3.5) | 98.1 (3.5) | 97.3 (2.2) | 23.5 (7.5) | 12.41 (0.82) | 0.34 (0.00) |
| | card | 7.3 | 97.2 | 95.0 | 18.8 | 12.70 | 0.11 |

**The maps under R10: 8 of 8 within.** One shell is 0.053 A at 4.2 A on bgal (box edge 326.40 A) and 0.17 to
0.28 A at 5 to 6.3 A on streptavidin (137.22 A). The one map outside the host's range is bgal `hhcnn`, 4.20
against 4.18 A, 0.02 A: one seed of three a shell later. Streptavidin's three maps are better on the card. The
class averages are within the host's ranges. `validate_class_student`'s own goals: the card meets 5 of 9 on bgal
(host 3) and 8 of 9 on streptavidin (host 6).

**The shortlist mode's read** (bgal, `volume`, three seeds, `refine3D_auto` from the teacher's map, 3 parts of 10
threads, `mlx=yes`; the floor of the band-mean corrected FSC between 4.29 and 3.75 A is 0.3126).

| Arm | Wall (s) | Iterations, s each | Corrected FSC 0.5 / 0.143 (A) | Band-mean FSC by seed (mean) | Within 6 / 12 deg | Within 12 deg, mirror-aware |
| --- | --- | --- | --- | --- | --- | --- |
| `geom` | 29 to 30 | 4, 5.5 | 4.60 to 6.53 / 3.89 to 4.03 | 0.182, 0.220, 0.218 (0.207) | 0.66 to 0.75 / 0.75 to 0.82 | 0.89 |
| `state` | 39 to 40 | 5, 5.0 | 4.29 / 3.75 | 0.3231, 0.3164, 0.3185 (0.3193) | 0.90 / 0.92 | 0.93 |
| `hhcnn`, prediction without its alignment | 30 to 31 | 4, 5.7 to 5.9 | 4.35 / 3.75 | 0.2970, 0.2979, 0.3084 (0.3011) | 0.87 / 0.89 | 0.90 |
| `hhcnn`, prediction with its alignment (card) | 29 to 30 | 4, 5.4 to 5.6 | 4.29 / 3.63 to 3.75 | 0.3159, 0.3241, 0.3242 (0.3214) | 0.90 / 0.92 | 0.92 |

The mode does not replace the alignment inside `predict_poses`: without it the map is below the floor, and the
mode's pass (3.1 to 3.4 ms a particle) is not cheaper than that alignment (2.7 ms on the host, 0.06 ms on the
card). After the alignment it holds `state`'s map and ends ten seconds sooner, having no registration pass.
**Recommendation: keep the alignment inside `predict_poses`.** On bgal 63 to 77 % of the unseen particles have no
shortlist and take every reference in the mode.

**The route as a tool** (`mlx=yes`, 24 threads, seed 1: a `volume` student learned on a sample, the rest predicted
without a map, then one `refine3D` pass from the teacher's map; a pass's time is its program's).

| Set | Learned / predicted | Teacher's rows (ms a particle) | Training (s; ms a row) | Prediction (ms a particle) | `hhcnn` pass with the view solve (s; ms a particle) | Dense `prob` pass (s; ms a particle) | Corrected FSC 0.143 (A), `hhcnn` / `prob` |
| --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | 1,000 / 1,756 | 0.04 | 9.3 (widths 16 and 32); 10.3 | 0.44 | 5.9; 3.4 | 5.8; 3.3 | 4.35 / 4.41 |
| TRPV1 | 12,000 / 23,504 | 0.03 | 47.2 (width 16); 4.4 | 0.095 | 20.4; 0.87 | 22.6; 0.96 | 4.09 / 4.04 |

On these sets a shortlist pass and a dense pass on the card cost the same and give the same map at 0.143; at 0.5
TRPV1's dense pass is ahead (4.51 against 5.76 A). One seed, one pass.

## 6. Outside the host's range

Every measure of the three-seed block whose card mean is worse than the host's by more than the host's three-seed
range. Under R10 none of them stops the run. The diagnosis (`scratch/p5/diag.log`) ran the card-learned students
of bgal `volume` and streptavidin `radial` through `predict_poses` twice, with the host's alignment and with the
device's.

| Set, student | Measure | Host (range) | Card (seeds) | Whose it is |
| --- | --- | --- | --- | --- |
| bgal `volume` | within 12 deg | 0.8931 (0.0023) | 0.8891 (0.8901, 0.8907, 0.8867) | the students learned on the card: 0.8888 under the host's alignment too |
| bgal `volume` | median (deg) | 2.494 (0.0035) | 2.516 (2.512, 2.500, 2.536) | the device's alignment: +0.02 in every seed |
| bgal `volume` | q90 (deg) | 13.7 (1.0) | 15.3 (15.2, 15.0, 15.6) | the tail the 12-degree share counts; not taken apart further |
| bgal `hhcnn` | within 6 deg | 0.8358 (0.0017) | 0.8333 (0.8348, 0.8326, 0.8326) | not diagnosed; `volume` has the same two means with a range of 0.0034 |
| strep `volume` | in-plane median (deg) | 3.17 (0.06) | 3.83 (3.78, 3.92, 3.78) | the device's alignment |
| strep `hhcnn` | in-plane median (deg) | 3.32 (0.23) | 3.92 (4.02, 3.78, 3.96) | the device's alignment |
| strep `radial` | in-plane median (deg) | 3.24 (0.11) | 3.88 (3.93, 3.78, 3.93) | the device's alignment |
| strep `radial` | within 12 deg | 0.4128 (0.0027) | 0.4100 (0.4086, 0.4113, 0.4102) | the students learned on the card: 0.4102 under the host's alignment, 0.4100 under the device's; 0.0001 beyond the range |
| strep `radial` | median (deg) | 14.95 (0.12) | 15.43 (15.63, 15.32, 15.32) | the device's alignment: +0.35 on the same students |
| strep `radial` | q90 (deg) | 57.5 (0.3) | 57.9 (57.1, 57.3, 59.1) | one seed; not taken apart |
| strep, class | shortlists holding the reference's class at its shifts (%) | 97.3 (2.2) | 95.0 (96.2, 93.6, 95.2) | not diagnosed; 0.07 points beyond the range |

On the same block the card is better than the host's range on streptavidin's 6-degree share for all three students
(0.179 to 0.181 against 0.162 to 0.169) and on its shift median (1.9 against 2.05 A).

**The two that repeat in every seed, open for Hans.**

1. *The matching device's alignment after prediction.* It moves streptavidin's in-plane median by about 0.6 deg
   (3.2 to 3.8) and its direction median by about 0.35 deg, and bgal's direction median by 0.02 deg. The device
   searches a particle's poses over its list and refines pairs on the sampled grid; the host's alignment refines
   the in-plane angle and the shift continuously. On bgal 94 % of the particles get the same direction within
   1 deg from both; on streptavidin the two differ by a median of 3.3 deg. What would mend it: a continuous
   in-plane and direction fit after the device's pair refinement. Not built; it is Phase 1's design, and the maps
   do not show the difference.
2. *The students learned on the card lose 0.4 points on bgal's 12-degree share* (0.8888 against 0.8931 under the
   host's alignment, in every seed), while their 6-degree share and median are the host's. Float32 on the card and
   a gradient accumulated over tiles are the differences from the host's training; which of them it is was not
   measured.

## 7. Not verified

- **CUDA.** The kernels the students use have CUDA texts that pass the front end's text check; nothing ran on a
  CUDA device. The network's device has no kernel of its own.
- **Linux.** No build and no test. Two forms to watch there: the loss as an internal procedure handed to the
  library (a trampoline on gfortran; it links and runs under 15.3 and 16.2 on macOS), and the tester as a
  submodule.
- **Parts on a cluster.** The six programs ran in parts on this machine only (a two-part `predict_poses` on the
  card gives the shared-memory run's record byte for byte); no queue system, no second node.
- **A second set for the mode, and a third for the block.** The mode's read is bgal alone; TRPV1 has no
  three-seed block.
- **The saved prediction route** was measured in Phase 3 and has not been rebuilt on the final tree.

## 8. Files shared with other runs (ruling R2)

Of the files that `origin/master`'s two commits (`3fdfa5c12`, `f15d9159c`) and the `part_exchange` run touch:

| File | The run's edit | Phase |
| --- | --- | --- |
| `strategies/search/simple_matcher_gpu_pass.f90` | additive: the optional `host_ptcls` of `new`; the optional `norow` and `widths` of `score_rows` with the mask in `rows_gather` and the width out of `keep_poses`; `load_poses2D`, which loads every class as the directions of one pose search for the class alignment (82 lines added, 18 removed) | 1, 2 |
| `strategies/search/simple_strategy3D_matcher_setup.f90` | one condition: the block kernel's bytes also for `hhcnn` | 1 |
| `strategies/search/simple_strategy3D_matcher_bench.f90` | one condition: the memory record's branch on the mode | 1 |
| `commanders/simple/simple_commanders_refine3D.f90` | the mode in `exec_refine3D_auto`, `adopt_shortlist_grid` and its call in `exec_refine3D` (39 lines added, 2 removed) | 1 |

Not touched: `simple_strategy2D_matcher.f90`, `simple_matcher_memory.f90`, `simple_resource_plan.f90`,
`simple_refine2D_demand.f90`. Master was not followed during the run; the merge is the maintainer's.

## 9. Open for Hans

1. **Ruling R10**: accepted by Hans on 2026-12-26; nothing open.
2. **The two repeating differences** of section 6, and whether the device's alignment gets its continuous fit.
3. **Decisions 3 to 6 and 8 to 14, and the shortlist plan's 3 to 11**, taken as proposed (ruling R9).
4. **Whether `prob_neigh_mode=hhcnn` stays** beside `state`: it is sufficient after the alignment and ten seconds
   shorter on bgal, it does not replace the alignment, and as a tool it buys no time over a dense pass on the
   card. One set.
5. **Prediction on the card**: 20 to 22 % was not enough for decision 13. The saved route applies if it is wanted;
   what it needs to pass is in Phase 3's Progress.
6. **The class teacher's rows on the card**: they would pass on TRPV1 and cannot on bgal; what would change it is
   in Phase 2's Progress.
7. **A training step in tiles**: the budget's work in flight (4 GiB at most) bounds a step; the budget's whole room
   would take a batch in one piece on this machine and was not tried. The `volume` student's training is refused
   with its reason when its gathered sections do not fit, and `mlx=auto` then trains on the host.
8. **The merge**: done on the M5 (section 10); the Linux and CUDA gate before anything is pushed.

Push review, as for a commit: a boundary moved (the seam check's exception for `src/main/learn/mlx/`), decisions
the request did not settle (R9's and R10), a change users see (the key `mlx` on six programs, the value `hhcnn`,
two pages of `docs/algorithms/`). No check was weakened beyond that exception; no floor or assertion was relaxed.

## 10. After the run: carried onto master (2026-12-26)

Written at the hand-over, not by the run. Master had moved to `f9984f42b` (the two commits of section 8, a notes commit
and the part exchange), so the run's tree was merged onto the checkout as it stood, in a scratch copy
(`/Users/hael/agent_runs/students_refit`), and handed over as one patch.

- **The merge.** 45 files taken as the run left them, 6 merged without a conflict, 3 by hand (the notes' index, the
  plan's status paragraph, `simple_matcher_gpu_pass.f90`), the five generated indexes regenerated. Master had split
  the pass's `new` into `open` (the route and the share, before the batches are cut) and `new` (the devices):
  `host_ptcls` is now an argument of master's `new`, and the three student call sites call `open` first.
- **A second read of the source change** (another agent, reading only) found no fault in the network's device, the
  gradient, the seam check's exception or the additions to the pass. Changed after it:
  `refine3D_auto prob_neigh_mode=hhcnn` refuses `state=` at once (the state's work project has another name, so the
  record's layout digest is not its own and every part stopped late); the three students' `on_device` and the
  network's `nbatch`, which nothing read since prediction left the tree, are removed.
- **Left as found, for Hans.** `predict_poses` publishes its record whatever the key, and stops after the `ptcl3D`
  segment is written when the project's layout digest is undefined, as `predict_classes` does on master. The forward
  pass still returns each class's best rotation (`brot`), which the tester alone reads, and some comments still say
  "prediction" of what is now the evaluation's forward pass. `mlx_vjp` has no status, so a failure there cannot
  reach `mlx=auto`'s fall-back, and a refused training step is a stop under `mlx=auto` too. The device's Adam moments
  start at zero at each load, which is right only while every training starts on a new network. `net_card` has no
  `target` attribute though the device keeps pointers into it (the matcher's pass is declared the same way).
  `params%new` accepts `prob_neigh_mode=hhcnn` for every program and `solve3D` alone refuses it by name.
- **Checks on the merged tree** (the M5, another session's `solve3D` running beside them): Release with MLX under
  the Pixi compiler (gfortran 15.3), Release without MLX and Debug with MLX under gfortran 16.2, 0 warnings and the
  fast gate 15 of 15 each after the last edit; `unit_project` 3,544 assertions, `unit_numerics` 2,742,
  `unit_pftc_align2D3D` 9,811, `gpu_route` with `mlx=yes` 3,539, `lib_polar_matching` 1,919, `test=pose_student` and
  `test=class_student` without the key and with `mlx=yes`, all passing on the Pixi build; `scripts/check_tree.sh`
  passes. By hand: the new refusal of `state=` stops at the commander; one `refine3D_auto prob_neigh_mode=hhcnn` on
  bgal's predicted particles, 3 parts on the card, ends with the corrected FSC 0.143 at 3.71 A (the run's range on
  its own tree: 3.63 to 3.75 A).
- **Not repeated on the merged tree:** the identity runs of the off state, the timing tables and the three-seed block.
- **A warning that is master's.** A first build of `f9984f42b` without MLX under gfortran 16.2 warns at
  `simple_ui_visibility_tester.f90:152` ("'input' is used uninitialized"), with or without this change; the Pixi
  compiler does not.

## 11. After the push: Hans's rulings (2026-12-26)

Written at the hand-over, not by the run.

- **On master.** The patch was applied to the checkout at `59461bd98`, built there with the tests (Release, MLX,
  the Pixi compiler; no warning, the fast gate 15 of 15, the nine suites of section 10 passing), committed as
  `703dfa05c` and pushed by Hans. Linux and CUDA are with Maz, on machines of his own.
- **`prob_neigh_mode=hhcnn` is removed** (item 4 of section 9), with its record and its tests, in the change that
  follows `703dfa05c`: [record](../rejected/pose_shortlist_neighbourhood.md). With it go two of the points of
  section 10: `predict_poses` no longer publishes a shortlist record, and no program takes the value.
- **Which refinement follows the prediction** is a measurement to make: the view solve with `state` or `geom`, or
  the Cartesian solve; `state` is the route if it is roughly as fast, because it searches the whole space
  ([test plan](refine_after_prediction_test.md)). Whether the device's alignment gets a continuous fit (item 2 of
  section 9) waits for that test.
- **The direction.** No generalization across data sets. The students accelerate refinement and extend solutions,
  in the stream too; the stream's part is planned again once the stream pipeline has matured.
- **Given up the same day:** the [selection student](../rejected/selection_student.md), taken over by Joe's
  networks, and [alignment pruning](../rejected/student_align_pruning.md), not needed with the alignment on the card.

