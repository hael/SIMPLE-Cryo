# The class and pose students on the card

Status, 2026-12-25: the run is under way, no code in master. Decisions 1, 2 and 7 are Hans's; the others are proposed,
and the run takes them unless `rulings.md` says otherwise. Decision 7 changes a check (section 3). Drafted on `aba3dc8bb`
with mlx-fortran `bb8a7ce`; nothing is pinned, the base is the copy's head at launch. One run on the M5 under arun
(`students_card`), Phases 0 to 5. The plan follows `AI_notes/guides/how2write_agent_plans.md` and the
[porting guide](../../guides/how2port_to_gpu.md).

## 1. Why

The direction for the students is Hans's of 2026-12-25
([note](polar_student_future_directions.md#what-the-students-are-for)): robust training within one data set, as fast as
MLX allows, a fast and accurate continuous refinement after the inference, and use as an acceleration tool that removes
the need for exhaustive polar matching and extends orientation assignment from a small sampled set to all particles.
Today nothing of the students runs on the card: `src/main/learn/` and the two student strategies name no device.

Where the time goes on the host. The numbers are from the 24-core Linux workstation and from eight threads on bgal, not
from the M5; Phase 0 measures them again and they decide nothing before that.

| Step | Host cost | On the card today |
| --- | --- | --- |
| Teacher rows (dense losses of a training particle) | 2.2 to 4.0 ms a particle; 56 s of 369 s for 24,000 rows | The dense table's device fill exists; the learners keep the host fill |
| Training | a step of 256 rows 192, 454 and 1,212 ms at width 16, 32 and 64 (24 threads) | nothing |
| Prediction | 0.08 to 0.39 ms a particle | nothing |
| Alignment after prediction | pose 3.2 to 5.0 ms a particle, class 0.36 to 1.2 ms | nothing; the matching device takes a list per particle as a mask, and the class candidates already feed the card's sparse 2D table |
| Continuous refinement after it | the view solve of `cont_view=lm` | on the card, never run after a student |

## 2. Contract

1. **Off state.** Without `mlx`, or with `mlx=no`, the six student programs, `refine3D`, `refine3D_auto` and `refine2D`
   give at one thread the bytes of the base. A build without MLX compiles and passes its fast gate.
2. **The host code is the reference.** The host network (forward pass, hand-written gradient, Adam) is not changed. It
   is the `mlx=no` route and the source of the expected values of every device test.
3. **One model, the same files.** The weights file, the rows file, the prediction table and `class_candidates` keep
   their formats. A network trained on the card is read by the host and the reverse. A student is trained on the data
   set it serves.
4. **One route for Metal and CUDA.** No environment variable, no key but `mlx` on the six programs and the value
   `prob_neigh_mode=hhcnn` of the [shortlist plan](pose_shortlist_neighbourhood.md).
5. **Refusal.** Under `mlx=yes` a device that is refused stops the program with the reason; under `mlx=auto` it is
   logged and the host does the step (the MLX policy's rule).
6. **What is judged on the card is quality, not bits.** The card's sums are float32 in another order. A trained student
   is judged by its held-out measures against the host's spread over seeds.

## 3. Decisions and rulings

1. (Hans, 2026-12-25) All of the student machinery goes onto the card, in one autonomous run on the M5.
2. (Hans, 2026-12-25) Within one data set: no transformer, no network that generalizes across data sets.

Proposed:

3. **The key.** `mlx=no|yes|auto` on `learn_pose_student`, `predict_poses`, `validate_pose_student`,
   `learn_class_student`, `predict_classes` and `validate_class_student`; default `no`; a controller hands its value to
   the programs it starts. The programs stay at their present visibility.
4. **Matching work reuses the matching device.** No second scoring kernel. A teacher's row is the device's dense fill
   with the row of losses returned; an alignment over a list is the device's match with the list as its mask and the
   best pose kept instead of a drawn one.
5. **The pose student's alignment after prediction is the search.** The [shortlist plan](pose_shortlist_neighbourhood.md)
   is carried out here as Phase 1, its contract and its decisions 3 to 11 taken as proposed there. `predict_poses` with
   `vol1` and `mlx=yes` aligns over the shortlist on the card by the same pass.
6. **The network is a device behind a port**: `hhcnn_device` in `src/main/learn/`, its factory beside it, its
   implementation in `src/main/learn/mlx/`. It holds the weights and Adam's moments on the card, takes a batch of
   features and returns the logits (prediction) or takes the targets too, makes one step and returns the batch's losses
   (training). The host draws the batches, the shift augmentation and the held-out split with its keyed generators, so
   that host and card see the same rows in the same order.
7. **The device computes the network with the library's graph: its convolutions, matrix products and
   `mlx_value_and_grad`.** This needs an exception to rule 7 of `scripts/simple_check.py mlx_seam` for the folder
   `src/main/learn/mlx/` alone. The rule keeps matching scores full float32 on a GPU with matrix units; a network's
   training does not need that, and its result is judged by decision 12. **Confirmed by Hans on 2026-12-25 (ruling R8):**
   the run edits the check in Phase 3 and the policy's sentence in Phase 5. If Phase 0 finds the gradient through the
   binding wrong or a change needed in mlx-fortran, the device is written with kernels of its own, forward and
   backward, transcribed from the host's routines, and the check stays as it is.
8. **Float32 on the card, sums in double on the host.** The device returns one loss a row; the host adds them.
9. **Repeatability.** The card's training is not promised to repeat bit for bit from run to run (the library's
   scatter-add does not). Phase 0 measures how far two runs of one seed differ, and the quality rule is what holds.
10. **Features stay on the host** (`simple_polar_feats.f90`) and are uploaded by the batch. They move to the card only
    if they are what is left (decision 13).
11. **The class teacher's rows** need in-plane marginals, which the 2D device fill refuses. They go onto the card
    through the device's in-plane rows if those return what the marginal sums; otherwise they stay on the host and the
    report says so.
12. **Quality rule.** Three seeds on the host in Phase 0 give each measure's range (`validate_*`'s own measures: for
    the pose student the held-out inclusion and the angular error after alignment, for the class student the agreement
    of the aligned class). A card arm passes when its three-seed mean is not worse than the host's mean by more than
    the host's range. The validators' own goals hold besides.
13. **Keep rule.** A ported step stays in the tree when the step's wall time on the M5 falls by more than 30 % against
    the host at the same thread count, on bgal and on the largest set at hand. A step that misses leaves the tree; its
    prototype and numbers are kept and reported. A step is not started when what is left of it on the host is under
    5 % of its program's wall time on every set.
14. **Memory.** The device's holds are sized by functions the planner shares, tested at the exact fit and one byte
    short. A student program run in parts hands every part the master's resolved `yes` or `no`.

No default changes: `mlx=no` stays the default of the six programs, and `prob_neigh_mode` keeps its default.

## 4. Not in this plan

- Transformers, an encoder across data sets, the nine-dataset evaluation.
- A change of the network's architecture, its hyperparameters or its training recipe.
- The student inside solve3D's stages, the stream, `solve2D` at scale, the selection student, the class-average CNN.
- CUDA and Linux runs: the kernels' CUDA texts are checked here, the Blackwell is Hans's after the read.
- Any change in mlx-fortran: a needed one is a stop.

## 5. Change types and gates

| Kind | Where | Gate |
| --- | --- | --- |
| Identical | every path with `mlx=no` | `simple_test_exec test=identity` at one thread on `pose_student`, `class_student` and `cont_refine3D_1jxy`, each run twice on the base first |
| Device against host, same input | a forward pass, a loss, a gradient, a row, an alignment | a tester case with the host's value as the expectation, its bound frozen at about three times Phase 0's measurement, and one planted fault shown to fail |
| Result-changing | training and predicting with `mlx=yes`, the mode `hhcnn` | decision 12 and the shortlist plan's section 6 |

At every phase's exit: Release with MLX, Debug with MLX and Release without MLX, each with its fast gate;
`unit_numerics`, `unit_project`, `unit_pftc_align2D3D`, `gpu_route`, `lib_polar_matching`, `test=pose_student` and
`test=class_student`; `scripts/simple_check.py mlx_seam`, `scripts/mlx_cuda_text.py check`, the library's
`check_consumer.py`, the declaration formatter on every touched file and `scripts/check_tree.sh`.

## 6. Acceptance

| What | Rule | Origin |
| --- | --- | --- |
| Off state | byte identity on the three entries above | measured: each twice on the base |
| Forward pass on the card | logits against the host's on one batch, every `student_arch` and the class student | bound set by Phase 0 |
| Gradient on the card | every weight group against the host's backward pass on one batch | bound set by Phase 0 |
| Weights across routes | a file written by one route predicts on the other within the forward bound | set by Phase 3 |
| Teacher rows | the device's row against the host's on the same particles | the matching device's existing bound |
| Alignment on the card | planted pose recovered; on real particles the agreement with the host's alignment | bound set by Phases 1 and 2 |
| Quality | decision 12, three seeds on bgal and streptavidin | measured in Phase 0 |
| Speed | decision 13, for each step | the 30 % is the repository's rule |
| Memory | the device's peak within its charge, exact fit and one byte short | measured |
| The route as a tool | learn, predict, one `hhcnn` pass and the view solve against a dense `prob` pass on the card: seconds a particle and the corrected FSC | reported, not gated |

The maps and class averages are reported with their paths and not judged here.

## 7. Common rules and stop conditions

- The repository's rules hold. Nothing is committed. `~/src/SIMPLE` and its build trees are read only.
- The validation reference is `mlx=no`, never an earlier card result. Every card number is quoted beside its host arm
  of the same block, both commits recorded.
- Measure lightly: one seed-1 smoke a step and phase; the three-seed block twice, in Phase 0 (host) and Phase 5 (card).
- A bound that was not measured before the run is set by the run and recorded with its evidence; it is never a stop.
- A comparison is never rerun until it passes. A prototype never enters the diff.
- Stop when: the off state cannot be made identical; a gate cannot pass after a diagnosis; quality misses decision 12
  after a diagnosis; a change is needed in mlx-fortran or outside SIMPLE; `info_machine` does not report the GPU usable
  with custom kernels; the labelled data of Phase 0 are absent.
- Known and left: the two `lib_reconstruction` plot assertions on a Mac without plot tools; the fill-flow extras bound
  in Debug. Recorded, not judged.
- The `part_exchange` run on dell edits `simple_resource_plan.f90`, the matchers and `simple_commanders_refine3D.f90`
  from the same base. Keep edits there to the smallest; list every file both runs touched in the report.

## 8. Phases

**Phase 0, the base and where the time goes.** No edit of production code.
- Builds and gates of the base; the identity entries twice; the machine, the compilers, mlx-fortran's commit.
- The sets: bgal (5,513 particles, D2), streptavidin and TRPV1 from the Mac's inputs. Record each set's particles and
  whether its project holds what the validators need (3D poses, classes, a map with halves); make what is missing with
  the programs. If no set can be prepared, stop.
- Per program and set with `mlx=no`: the step table (rows, features, training by step and epoch, prediction,
  alignment), then three seeds of `validate_pose_student` and `validate_class_student` on bgal and streptavidin.
- The shortlist plan's Phase 0: `refine3D_auto` with `geom` and with `state`, three seeds on bgal, `mlx=yes`; the
  test that the student's grid and the search's bank agree at equal `nspace`.
- Premises, re-read on this base: what the dense device fill returns and whether a row of losses can leave it; what
  the in-plane rows return against the class marginal; how the six programs run in parts; which thread calls MLX.
- The network's prototype outside the tree, in the library's form: forward, loss and gradient against the host's on
  one batch for the four networks; the time of a step of 256 at width 16, 32 and 64 against the host's; two runs of
  one seed; whether `mlx_conv2d` differentiates through the binding.
- Exit: the tables, the bounds and ranges frozen, the premises' answers, the prototype's verdict on decision 7.

**Phase 1, the pose student's matching work.** The shortlist record and `prob_neigh_mode=hhcnn` on the host and on the
card (the shortlist plan's Phases 1 and 2); `learn_pose_student`'s rows from the device fill; `predict_poses`'
alignment on the card.
- Exit: the gates; the mode's identity when off; rows and alignment against the host; seed-1 smoke of the mode on bgal
  against `state`; decision 13 for rows and alignment.

**Phase 2, the class student's matching work.** `predict_classes`' alignment on the card over its candidates;
`learn_class_student`'s rows by decision 11.
- Exit: as Phase 1 for the class student, on bgal and streptavidin; `class_candidates` unchanged for `refine2D`.

**Phase 3, the network on the card: prediction.** The port, the factory, the device; the forward pass for `hhcnn`,
`radial`, `volume` and the class student; the key on the two predicting programs; the demand.
- Exit: the forward acceptance; weights read across routes; prediction's time by decision 13.

**Phase 4, training on the card.** The loss, the gradient and Adam on the device; the volume student's projection and
its update; the key on the learners and validators.
- Exit: the gradient acceptance; seed-1 smoke of both validators with `mlx=yes`; a step's and a training's time by
  decision 13 at every width the set allows.

**Phase 5, verification and the report.** The three-seed card block on the final tree; the route as a tool; the three
builds and every gate once more; the CUDA texts; the docs and policies; `students_on_card_report.md` beside this plan
with every table, what was kept and dropped by decision 13, what is unverified (CUDA, Linux, parts on a cluster), and
the files shared with `part_exchange`.

### File table

Paths are relative to `src/main/` unless they start with a repository-level folder. The table guides: a file the work
needs beyond its rows gets a row first, with its reason in Progress.

| File | Work | Phases |
| --- | --- | --- |
| `learn/simple_hhcnn_device.f90`, `learn/simple_hhcnn_device_factory.f90`, `learn/simple_hhcnn_device_tester.f90`, `learn/mlx/simple_hhcnn_device_mlx.f90`, `learn/mlx/mlx.inf` | The network's port, factory, device and tester, new | 3, 4 |
| `learn/simple_hhcnn.f90`, `learn/simple_polar_student.f90`, `learn/simple_pose_student.f90`, `learn/simple_class_student.f90`, `learn/simple_feature_volume.f90`, `learn/simple_polar_feats.f90` | Handing a batch, the weights and the volume to the device; no change of the host's arithmetic | 3, 4 |
| `strategies/parallelization/simple_strategy_pose_student.f90`, `strategies/parallelization/simple_strategy_class_student.f90`, `strategies/parallelization/simple_strategy_student_common.f90`, `strategies/parallelization/simple_pose_student_align.f90`, `strategies/parallelization/simple_class_student_align.f90` | The route of each step, the record, rows and alignment through the pass | 1, 2, 3, 4 |
| `commanders/simple/simple_commanders_pose_student.f90`, `commanders/simple/simple_commanders_class_student.f90`, `ui/simple_private_prgs.f90`, `ui/simple/simple_ui_solve3D.f90` | The key on the six programs | 1, 2, 3, 4 |
| `project/simple_class_candidates.f90` | The pose shortlist's record | 1 |
| `params/simple_parameters.f90`, `params/simple_parameters_phases.f90`, `commanders/simple/simple_commanders_refine3D.f90`, `ui/simple/simple_ui_refine3D.f90`, `strategies/parallelization/simple_refine3D_strategy.f90`, `strategies/search/simple_strategy3D_matcher_setup.f90` | The value of the neighbourhood mode and what it requires | 1 |
| `strategies/search/probabilistic/simple_eul_prob_tab_neigh.f90`, `strategies/search/probabilistic/simple_eul_prob_tab.f90`, `strategies/search/probabilistic/simple_eul_prob_tab_fill.f90`, `strategies/search/probabilistic/simple_eul_prob_fill_flow.f90`, `strategies/search/probabilistic/simple_eul_prob_tab_tester.f90` | The shortlist as membership; a row of losses and a best pose out of the device fill | 1 |
| `strategies/search/probabilistic/simple_eul_prob_tab2D.f90` | The class list's best pose and the teacher's marginal | 2 |
| `strategies/search/simple_matcher_gpu_pass.f90`, `pftc/simple_pftc_device.f90`, `pftc/simple_polarft_match.f90`, `pftc/mlx/simple_pftc_match_device_mlx.f90`, `pftc/simple_polarft_mlx_tester.f90` | The pass opened by a student program; a kernel only if needed | 1, 2 |
| `mlx/simple_gpu_budget.f90`, `mlx/simple_gpu_traffic.f90`, `resources/simple_resource_demand.f90` | The device's holds and crossings, a student role's demand | 1, 2, 3, 4 |
| `commanders/test/simple_commanders_test_class.f90`, `commanders/test/simple_commanders_test_highlevel_pose.f90`, `commanders/test/simple_test_registry.f90`, `ui/simple_test/simple_test_ui_class.f90`, `ui/simple_test/simple_test_ui_highlevel.f90` | The suites' new cases and the entries' card arm | 1, 2, 3, 4, 5 |
| `scripts/mlx_cuda_text.py` | The new kernels' cases and plants, the new device folder | 1, 2, 3, 4 |
| `scripts/checks/mlx_seam.py` | Rule 7's exception for the network's device folder (confirmed, ruling R8) | 3, 4 |
| `src/CMakeLists.txt` | Only if the new device folder is not found by the existing rule | 3 |
| `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/test_environment_policy.md`, `docs/algorithms/pose_student.md`, `docs/algorithms/class_student.md`, `docs/reference/programs/`, `AI_notes/specification/fortran-indexes/` | Contracts, the pages for people, the generated reference and indexes | 5 |
| `AI_notes/notes/planned/students_on_card.md`, `AI_notes/notes/planned/students_on_card_report.md`, `AI_notes/notes/planned/pose_shortlist_neighbourhood.md`, `AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md` | Progress, the report, the shortlist plan's progress, the status row and the index | 0, 1, 2, 3, 4, 5 |

## Progress

Written by the run, one entry a phase.
