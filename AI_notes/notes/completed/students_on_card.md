# The class and pose students on the card

Delivered, 2026-12-26: Phases 0 to 5 are done and the work is on master (`703dfa05c`). Linux and CUDA are open (with Maz),
and so are Hans's rulings on the decisions taken as proposed (report, section 9). The status below is the plan's own.

Status, 2026-12-26: Phases 0 to 5 done (Progress; the [report](students_on_card_report.md) is what Hans reads first)
and on master as `703dfa05c` (2026-12-26). `prob_neigh_mode=hhcnn` was removed afterwards by Hans's ruling of the same
day ([record](../rejected/pose_shortlist_neighbourhood.md)); the text below is as the run wrote it. Phase 3 built the
network's device and its forward pass; prediction on the card missed decision 13 and left the tree. Phase 4 trains both students
on the card under `mlx`. Phase 5 stopped on decision 12 as written and was finished under ruling R10, which corrects
its tolerance (accepted by Hans on 2026-12-26): every map of the three-seed block is within, eleven other measures are
outside the host's range and reported. Decisions 1 and 2 are Hans's; 3 to 14 are proposed, and the run takes them
unless `rulings.md` says otherwise. Decision 7 changed a check in Phase 3; Hans confirmed it on 2026-12-25 (ruling R8
of the run, applied in Phase 3's Progress). Drafted on `aba3dc8bb` with mlx-fortran `bb8a7ce`; nothing is pinned, the
base is the copy's head at launch. One run on the M5 under arun (`students_card`), Phases 0 to 5. The plan follows
`AI_notes/guides/how2write_agent_plans.md` and the [porting guide](../../guides/how2port_to_gpu.md).

## 1. Why

The direction for the students is Hans's of 2026-12-25
([note](../planned/polar_student_future_directions.md#what-the-students-are-for)): robust training within one data set, as fast as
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
   `prob_neigh_mode=hhcnn` of the [shortlist plan](../rejected/pose_shortlist_neighbourhood.md).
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
5. **The pose student's alignment after prediction is the search.** The [shortlist plan](../rejected/pose_shortlist_neighbourhood.md)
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
    *Corrected by ruling R10 of the run (2026-12-26, by the plan's author after Phase 5's stop; Hans rules on it at the
    read):* a range of three seeds is no tolerance where it is zero or a few thousandths. A resolution measure of the
    validators (FSC or FRC at a threshold) is within when the card's mean is not worse than the host's by more than one
    FSC shell of the set at that resolution, or the host's range where that is larger, and only that stops the run;
    every other measure is reported with the host's range, and one outside it is a finding with its diagnosis. Applied
    in Phase 5's Progress.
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
| `project/simple_class_candidates.f90`, `project/simple_class_candidates_tester.f90` | The pose shortlist's record and its tester (the tester named by the shortlist plan's table; row widened by the run, ruling R4) | 1 |
| `learn/simple_pose_student_tester.f90` | The test that the student's grid is the search's bank at equal `nspace` (the shortlist plan's Phase 0; row added by the run, ruling R4) | 0 |
| `params/simple_parameters.f90`, `params/simple_parameters_phases.f90`, `commanders/simple/simple_commanders_refine3D.f90`, `ui/simple/simple_ui_refine3D.f90`, `strategies/parallelization/simple_refine3D_strategy.f90`, `strategies/search/simple_strategy3D_matcher_setup.f90` | The value of the neighbourhood mode and what it requires | 1 |
| `strategies/search/probabilistic/simple_eul_prob_tab_neigh.f90`, `strategies/search/probabilistic/simple_eul_prob_tab.f90`, `strategies/search/probabilistic/simple_eul_prob_tab_fill.f90`, `strategies/search/probabilistic/simple_eul_prob_fill_flow.f90`, `strategies/search/probabilistic/simple_eul_prob_tab_tester.f90` | The shortlist as membership; a row of losses and a best pose out of the device fill | 1 |
| `pftc/simple_polarft_cont_calc_tester.f90` | The shortlist mode on the view pipeline's fixture: the seeds confined to the shortlist, the stop on a stale record (the only tester that runs the neighbourhood table's fill with calculators; row added by the run, ruling R4) | 1 |
| `docs/reference/programs/refine3D.md`, `docs/reference/programs/refine3D_auto.md`, `docs/reference/programs/validate_pose_student.md` | Generated by `scripts/command_reference.py` from the descriptors; the fast gate's `command_reference` holds them in step with the programs, so they follow the descriptor in the same phase (row added by the run, ruling R4) | 1 |
| `ui/simple_ui_visibility_tester.f90` | The descriptor test's list of `refine3D_auto`'s neighbourhood choices, which decision 9 of the shortlist plan extends by `hhcnn` (row added by the run, ruling R4) | 1 |
| `commanders/test/simple_commanders_test_highlevel_class_student.f90` | The class student's workflow test, the card arm of its prediction; in Phase 4 the validation under the entry's key, so that the student trains on the card (the table's row of test files names the pose student's alone; row added by the run, ruling R4) | 2, 4 |
| `ui/simple/simple_ui_refine2D.f90`, `docs/reference/programs/validate_class_student.md` | The key on `validate_class_student`, whose descriptor is in the 2D category's module, and its generated reference page (row added by the run, ruling R4) | 2 |
| `commanders/simple/simple_commanders_solve3D.f90` | The mode refused at the start of `solve3D` and of the add-on (decision 9 of the shortlist plan): the stages set their own neighbourhood modes, so the key alone was ignored without a word (row added by the run, ruling R4) | 1 |
| `strategies/search/simple_strategy3D_inplane_tester.f90` | The pose search over a list a particle on the stand-in and on the card: planted poses, no pose outside its list; in Phase 2 the references as the classes of a 2D pose search (the tester of `matcher_gpu_pass`'s pose search; row added by the run, ruling R4) | 1, 2 |
| `strategies/search/simple_strategy3D_matcher_bench.f90` | Where the pass's memory record branches on the neighbourhood mode, as the setup does (row added by the run, ruling R4) | 1 |
| `strategies/search/probabilistic/simple_eul_prob_tab2D.f90` | The class list's best pose and the teacher's marginal | 2 |
| `strategies/search/simple_matcher_gpu_pass.f90`, `pftc/simple_pftc_device.f90`, `pftc/simple_polarft_match.f90`, `pftc/mlx/simple_pftc_match_device_mlx.f90`, `pftc/simple_polarft_mlx_tester.f90` | The pass opened by a student program; a kernel only if needed | 1, 2 |
| `mlx/simple_gpu_budget.f90`, `mlx/simple_gpu_traffic.f90`, `resources/simple_resource_demand.f90` | The device's holds and crossings, a student role's demand | 1, 2, 3, 4 |
| `commanders/test/simple_commanders_test_class.f90`, `commanders/test/simple_commanders_test_highlevel_pose.f90`, `commanders/test/simple_test_registry.f90`, `ui/simple_test/simple_test_ui_class.f90`, `ui/simple_test/simple_test_ui_highlevel.f90` | The suites' new cases and the entries' card arm | 1, 2, 3, 4, 5 |
| `scripts/mlx_cuda_text.py` | The new kernels' cases and plants, the new device folder | 1, 2, 3, 4 |
| `scripts/checks/mlx_seam.py` | Rule 7's exception for the network's device folder (confirmed, ruling R8) | 3, 4 |
| `src/CMakeLists.txt` | Only if the new device folder is not found by the existing rule | 3 |
| `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/test_environment_policy.md`, `docs/algorithms/pose_student.md`, `docs/algorithms/class_student.md`, `docs/reference/programs/`, `AI_notes/specification/fortran-indexes/` | Contracts, the pages for people, the generated reference and indexes | 5 |
| `AI_notes/notes/planned/polar_student_future_directions.md` | The verdict of the shortlist mode's read in its section 5, which the shortlist plan's Phase 3 asks for and its own file table assigns (row added by the run, ruling R4) | 5 |
| `AI_notes/notes/planned/students_on_card.md`, `AI_notes/notes/planned/students_on_card_report.md`, `AI_notes/notes/planned/pose_shortlist_neighbourhood.md`, `AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md` | Progress, the report, the shortlist plan's progress, the status row and the index | 0, 1, 2, 3, 4, 5 |

## Progress

Written by the run, one entry a phase.

### Phase 0, the base and where the time goes (2026-12-25 and 26, done)

Paths that start with `keep/` are under `/Users/hael/agent_runs/students_card/scratch/keep/`, `logs/` under
`/Users/hael/agent_runs/students_card/scratch/logs/`. Source lines are the base's, under `src/main/`. Every real-data
run has `uptime`'s load in its `run_info.txt`; the timed ones waited for a one-minute load of at most 3.

**Base and machine.** The base is the copy's head `944c60326` (master's `aba3dc8bb` with the notes), no launch
difference. mlx-fortran `bb8a7ce`, exported to `keep/src_mlxf`; SIMPLE links the library's own MLX 0.32.5 and mlx-c
0.8.0 (Homebrew's mlx 0.32.4 and mlx-c 0.8.0 are installed and not used). GNU Fortran 16.2.0, Apple clang 21.0.0,
CMake 4.5.1. Apple M5 Ultra, 30 cores, 96 GiB. `simple_exec prg=info_machine` of the base: GPU usable, custom kernels
included, `matrix products: reduced precision` (`logs/p0_info_machine.log`). No other run's driver was alive. The base
has one executable: `simple_test_exec test=` in this plan reads `simple_exec test=`.

**Rulings applied here for the first time.** R1 (the M5, no other driver, `uptime` with every real-data run), R2 (the
base is the snapshot, mlx-fortran this phase's export, master not followed), R4 (one row added to the file table: the
pose student's tester, below), R5 (the bounds below are the run's, about three times their measurement), R6 (one
seed-1 table a step, one three-seed block), R7 (no MLX or OpenMP variable; every run starts with
`env -u MLX_ENABLE_TF32 -u MallocNanoZone`), R8 (decision 7 is not confirmed: neither the check nor the policy was
edited, the prototype is outside the tree), R9 (decisions 3 to 6 and 8 to 14 taken as proposed).

**Builds and gates.** The base (`keep/src_base`, a `git archive` of the head) built three ways, each with its fast
gate, 15 of 15 passed: Release with MLX, Debug with MLX, Release without MLX (`keep/builds/base_*.logs/`). The working
tree at this phase's end (one tester changed, below), built from a copy (`keep/src_work`: `.deps` is not ignored by
git, so nothing is built inside the repository): the same three, 15 of 15 each (`logs/p0_work_builds.log`). On its
Release build with MLX: `unit_numerics` 2,742 assertions, `unit_project` 3,520, `unit_pftc_align2D3D` 9,781,
`gpu_route mlx=yes` 3,228, `lib_polar_matching` 1,899, `test=pose_student` and `test=class_student` passed
(`keep/runs/tests/p0exit_*.log`). `simple_check.py mlx_seam`, `mlx_cuda_text.py check` (49 kernels), the declaration
formatter's check on the touched file and `scripts/check_tree.sh` passed (`logs/p0_check_*.log`; the ledger's 2,064
findings are the base's count). One compiler warning in the Release builds, the base's own
(`simple_ui_visibility_tester.f90:152`).

**The identity gate as written cannot run on this base; the reading taken.** `simple_exec test=identity
target=pose_student` (and `class_student`, `cont_refine3D_1jxy`) stops with "the registry declares no outputs"
(`commanders/test/simple_commanders_test_highlevel_suite.f90:223`; the three registry rows have no outputs), and the
three tests delete their run directory when they pass. The test policy says such entries are compared by hand at one
thread on two builds. Reading taken, smallest that keeps the gate: an instrument copy of the source
(`keep/src_inst` = base + `keep/src_inst.patch`: the three tests keep their run directory, the registry rows declare
their outputs, the comparer takes more patterns; no production line) built beside the base; a later phase applies
the same patch to a copy of its working tree. `keep/tools/id_cmp.sh` then runs (1) the instrument's `test=identity`
on the kept run directories, (2) every file byte by byte with a list of the files that hold timings or paths
(`keep/tools/id_allow.txt`), (3) the model headers, row headers and reports with the run's path replaced and the
timing fields removed. The lists were made from the base's own pair and are frozen. Base against base, one thread,
each entry run twice (`keep/runs/p0_identity_verdicts.txt`):

| Entry | `test=identity` same / differing | Files, raw same, allowed (timings, paths), findings | Result files without timing fields | Verdict | One-thread wall |
| --- | --- | --- | --- | --- | --- |
| `pose_student` | 147 / 0 | 283, 166, 97, 0 | 6 compared, 0 differing | identical | 147 s |
| `class_student` | 139 / 0 | 227, 169, 48, 0 | 4 compared, 0 differing | identical | 62 s |
| `cont_refine3D_1jxy` | 281 / 0 | 558, 360, 174, 0 | none | identical | 643 s |

Planted fault: one bit flipped in a weights file of the second class run gives 138 / 1 and "not identical"; the bit
was put back. The first runs are kept as the base's reference (`keep/runs/id_inst_base_<entry>_a`).

**The sets.** The Mac's inputs hold a 2D solution and no 3D pose (`ptcl3D` Euler angles all zero, no map). A 3D
solution of each was made on the base with the command of the phase notes (seed 1, `mlx=yes`, 3 parts of 10 threads;
`keep/runs/prep_<set>/1_solve3D/input.simple`), and is what the validators take as `projfile` and `projfile_ref`:

| Set | Particles | Selected, all with a 3D pose | Classes selected | Point group, `mskdiam` | Box, sampling | `solve3D` wall | Corrected FSC 0.143 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | 5,513 | 2,756 | 50 | D2, 180 | 256, 1.275 A | 88 s | 3.63 A |
| strep | 11,402 | 6,821 | 9 | D2, 85 | 128, 1.072 A | 63 s | 2.80 A |
| trpv1 | 35,645 | 35,504 | 88 | C4, 175 | 256, 1.2156 A | 171 s (`nsample=5000`, my choice) | 3.46 A |

With `projfile_ref` a validation reconstructs its teacher map from the training particles at the supplied poses and
reads the unseen particles' reference poses; the split is the class-balanced sample, the same at every seed, so a
seed moves the network and the keyed draws only. Training samples, my choices where none was given:
`validate_pose_student nsample=1000` on bgal (1,756 unseen), 5,000 on strep (1,821 unseen, batches of 256), 12,000 on
trpv1 (23,504 unseen); `validate_class_student` `nsample=1400 ncls=50` on bgal, `3400 ncls=30` on strep, `10000
ncls=100` on trpv1.

**Where the time goes on the M5** (the host, the base, seed 1; `keep/runs/p0_tables_steps.md` has every run at 10 and
at 24 threads, `keep/runs/p0_tables_t24.md` the three students). 24 threads is faster than 10 on every step (bgal,
volume student: learn 47.7 to 37.4 s, prediction 0.90 to 0.43 ms a particle, alignment 5.26 to 2.67): **the host arm
of every later comparison is `nthr=24`.** This table replaces section 1's:

| Step | Host cost at 24 threads | Share of its program's wall |
| --- | --- | --- |
| Pose teacher's rows (the table fill) | 0.38 ms a particle on bgal, 0.21 on strep, 0.48 on trpv1 | 1.0, 4.9 and 2.7 % of `learn_pose_student` with the volume student; 5.8 and 4.6 % with hhcnn (bgal, strep); 2.5 and 5.8 % with radial |
| Class teacher's rows | 0.18, 0.042 and 0.33 ms a particle | 6.2 to 9.5 % of `learn_class_student` on bgal, 3.6 to 7.9 % on strep (four runs each: the training's length moves it), 10.2 % on trpv1 |
| Pose training, a step of 256 (strep) | hhcnn 13.9, 29.8 and 86.6 ms at width 16, 32 and 64; radial 16.9, 30.2 and 76.9; volume 33.6, 46.8 and 94.2 (trpv1, volume: 86.8 and 146.3) | the designs' trainings 45 to 92 % of `learn_pose_student`; with the templates' start, the held-out passes and the choice of the design 80 to 97 % |
| Class training, a step | 7.7 ms (strep, batch 191), 16.1 (bgal, batch 78), 47.3 (trpv1, batch 256), held-out passes included | 74 to 91 % |
| Pose prediction | 0.44 ms a particle on bgal (0.59 with hhcnn), 0.10 on strep, 0.09 on trpv1 | 12.0, 4.1 and 2.5 % of `predict_poses` |
| Class prediction | 0.064, 0.011 and 0.062 ms a particle | 10, 4 and 10 % of prediction and alignment |
| Pose alignment after prediction | 2.7 ms a particle on bgal (5.6 with hhcnn, 3.8 with radial), 2.0 on strep, 3.4 on trpv1 | 73, 89 and 92 % |
| Class alignment after prediction | 0.57, 0.25 and 0.54 ms a particle | 90, 96 and 90 % |
| Continuous refinement after it | `refine3D_auto prob_neigh_mode=geom` from the unseen particles, `mlx=yes`, 3 parts of 10 threads: 5.5 s an iteration of 1,756 particles | |

A pose step is the gradients and the reduction with Adam over the optimiser's steps; with the volume student the
reduction holds the feature volume's update (on bgal 42 of a step's 52 ms at width 16). Whole programs on bgal, strep
and trpv1: `learn_pose_student` (volume) 37.4, 21.7 and 214 s; `predict_poses` 6.4, 4.1 and 87 s;
`learn_class_student` 3.1, 4.0 and 33 s (1.8 to 4.0 s over the block's runs on bgal and strep). Decision 13's 5 % rule on these numbers: no step is under 5 % of its
program on every set and student (the pose rows are, for the volume student alone), so every step is started; the
training and the two alignments are where the time is.

**The three-seed host block** (seeds 1 to 3, `nthr=24`, bgal and strep; `keep/runs/blk_*`, every measure in
`keep/runs/p0_ranges.md`). Mean and, in brackets, range; these ranges are frozen for decision 12:

| Set | Student | Held-out rows seeded | Held-out seeds recovered | Unseen: cone holds the reference direction | Aligned direction within 6 deg | Within 12 deg | Aligned direction error, median (deg) | Unseen map against the teacher's, FSC 0.143 (A) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | hhcnn | 0.227 (0.150) | 1.000 (0.000) | 0.854 (0.009) | 0.836 (0.002) | 0.892 (0.005) | 2.49 (0.02) | 4.18 (0.00) |
| bgal | radial | 0.260 (0.030) | 1.000 (0.000) | 0.860 (0.021) | 0.828 (0.007) | 0.885 (0.007) | 2.50 (0.03) | 4.28 (0.23) |
| bgal | volume | 0.547 (0.230) | 1.000 (0.000) | 0.869 (0.008) | 0.836 (0.003) | 0.893 (0.002) | 2.49 (0.00) | 4.20 (0.06) |
| strep | hhcnn | 0.000 (0.000) | 0.000 (0.000) | 0.621 (0.035) | 0.162 (0.004) | 0.397 (0.009) | 15.43 (0.16) | 4.99 (1.95) |
| strep | radial | 0.000 (0.000) | 0.000 (0.000) | 0.625 (0.028) | 0.169 (0.004) | 0.413 (0.003) | 14.95 (0.12) | 6.34 (0.29) |
| strep | volume | 0.000 (0.000) | 0.000 (0.000) | 0.657 (0.021) | 0.166 (0.001) | 0.404 (0.004) | 15.21 (0.49) | 5.13 (2.24) |

| Set | Particles given a shortlist (%) | Shortlists holding the reference's class (%) | Aligned class = the reference's (%) | Class averages against the teacher's, FRC 0.5 (A) |
| --- | --- | --- | --- | --- |
| bgal | 59.4 (21.9) | 93.9 (3.5) | 57.1 (6.4) | 17.72 (5.04) |
| strep | 6.3 (3.5) | 98.1 (3.5) | 23.5 (7.5) | 12.41 (0.82) |

To read with them: the pose validator's measures are the same at 10 and at 24 threads; the class validator's are not
(its solve2D teacher moves with the team). On strep at 15 A the pose student seeds nobody on the host and its
aligned direction is within 6 degrees for one particle in six: the card is judged against that, not against a
working student. A range of zero (held-out seeds recovered, the strep seeding) makes decision 12 an equality there;
that is the rule as written and it is Hans's to change.

**The shortlist plan's Phase 0** is in that plan's Progress: `refine3D_auto` with `state` ends at a corrected FSC
0.143 of 3.75 A on all three seeds (mean FSC in the band 0.319, range 0.007), with `geom` at 3.89 to 4.03 A (0.207);
the band is frozen at 4.29 to 3.75 A. The grid test is `test_grid_is_search_bank` in
`learn/simple_pose_student_tester.f90`, the one source file this phase changed: at c1, c4 and d2 and at 100 and
1,000 directions the student's grid holds the Euler triplet and the mirror partner of the search's bank at every
index, and a bank of another size does not. With one grid direction moved by half a degree in a copy
(`keep/src_plant_grid.patch`) the suite fails 6 of its 213 checks (`keep/runs/tests/p0_plant_grid_pose_student.log`).
Its row was added to the file table first (ruling R4): the shortlist plan asks for the test in its Phase 0, and a
tester is no production code.

**The premises, read on the base.**
- *The pose teacher's rows.* `learn_pose_student_exec` makes a dense table with the default fill, the host's blocks
  (`strategies/parallelization/simple_strategy_pose_student.f90:229-232`,
  `strategies/search/probabilistic/simple_eul_prob_tab_fill.f90:20-27`), fills a batch (`fill_tab_range`, `:270`),
  reads each row (`get_posterior_row`, `:279`) and builds the row's features from the host's particle transform
  (`:284`). The device fill already hands the host a whole row: every reference's drawn loss and rotation
  (`batch_take_rows`, `simple_eul_prob_fill_flow.f90:220-233`), written to the table's row with the refined pairs
  (`simple_eul_prob_fill.f90:1166-1196`). Nothing new has to leave the device. What the learner needs is the pass
  (`matcher_gpu_pass%new`, `load_match`), and two things differ: the refined entries are the device's own search,
  and a pass that holds its particles on the device refuses host readers of their transforms, which the features
  are, so the learner hands host terms (`batch_gather`, `:195-206`) or takes its features before the hold.
- *The class teacher's marginal.* It sums every active class's whole in-plane row at the seed shift, or at the
  refined shift where the class was refined (`finish_marginal2D`, `simple_eul_prob_tab2D.f90:1492-1511`). The 2D
  device fill refuses it (`load_match`, `:855-858`; `set_inpl_marginal`, `:1417`). The device's `inplane_rows`
  (port `pftc/simple_pftc_device.f90:214-229`, call `pftc/simple_polarft_match.f90:390-419`) returns that same
  loss at every one of the `2 pftsz` rotations for any list of (held particle, loaded class, shift) pairs, within
  2e-6 of the host's row by its test. So it returns what the marginal sums; what is missing is a caller that asks
  for every class of a row at its own shift (today one committed class a particle), with the quadrature left on
  the host.
- *A list per particle.* It reaches the device as `norow`, turned into a negative variate
  (`simple_eul_prob_fill_flow.f90:201-205`); the device reads the variate's sign only where it draws
  (`pftc/mlx/simple_pftc_match_device_mlx.f90:345-346`), and the sums run over every loaded reference (`:1421-1423`).
  A list saves the screen and the fits, not the rows.
- *Parts.* Only `predict_poses` and `predict_classes` run in parts (`student_predict_parts`,
  `simple_strategy_student_common.f90:297-334`): a part gets the master's command line with `fromp`, `top`, `part`,
  `nparts` and `outfile`, writes its table and its records, never the project. The learners run in one process;
  the validators are controllers. None of the six declares or reads `mlx`.
- *The alignments' references* are the calculator's memoised ones, by index: the cone's directions and their
  mirrors, or the candidate classes (`simple_pose_student_align.f90:65-79`, `simple_class_student_align.f90:53-62`),
  scored by `gen_objfun_vals` and the classic shift map.
- *The thread.* The matching calls stop unless made by the initial thread (`match_on_primary_thread`,
  `pftc/simple_polarft_match.f90:50-57`), as the library does.

**The network's prototype** (`keep/src_proto0` = base + `keep/src_proto0.patch`; the device program in its `proto/`,
built against the same mlx-fortran in `keep/builds/proto_card`; results in `keep/runs/proto/`). The host side dumps,
from a real training's first batch, the weights, the batch and the host's logits, losses and gradient sums; the
device side is the network as the library's graph (`mlx_conv2d` with the angle wrapped by hand, `matmul`,
`mlx_einsum`, the feature volume's sections by `mlx_take`, `mlx_value_and_grad`) with Adam in the graph.
- *`mlx_conv2d` differentiates through the binding.* Against central differences in double on a 3 by 3 case:
  1.3e-6 on the library's CPU device. On the GPU the input's gradient is right (5e-7) and **the kernels' gradient is
  off by 3.8e-3**, which becomes 1.0e-6 with `MLX_ENABLE_TF32=0` (run once as a diagnosis, never as a result): under
  the run's rule of no MLX variable the library's products on this GPU are at reduced precision.
- *The four networks agree with the host* (17 dumps: hhcnn, radial and volume at widths 16, 32 and 64, the class
  student; `accuracy_tables.md`). Worst error over the host's largest value:

| Where | Logits | Sample losses | Kernels | Gate biases | Readout map | Templates | Feature volume | Scale |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| The library's CPU device (full float32) | 5.8e-7 | 6.1e-7 | 6.2e-5 | 5.1e-5 | 6.0e-5 | 4.6e-7 (class), 1.1e-2 (pose) | 6.1e-4 | 1.4e-5 (pose), 5.3e-3 (class) |
| The GPU, the run's environment | 3.6e-3 | 2.0e-3 | 8.1e-3, one dump 4.7e-2 | 9.9e-3, one dump 6.5e-2 | 6.5e-3, one dump 5.6e-2 | 3.6e-3 (class), 1.3e-2 to 0.91 (pose) | 7.6e-3 | 1.0e-1 |

  The pose students' readout takes each class's best rotation, and its gradient follows that rotation. On the GPU
  the scores are off by 2e-3 to 4e-3 of the largest, and the best rotation differs from the host's for 0.4 to 3.5 %
  of a batch's class and sample pairs; in the dump where those pairs carry 5.3 % of the targets' mass the gradients
  are off by 5 to 6 % and the templates' by 0.9. At full float32 at most 7 pairs of 128,000 differ. The class
  student's scale gradient is a sum that cancels, hence its 5e-3.
- *A step's time* (strep, batch 256, the graph evaluated once a step, load 2.8; the host at 24 threads):

| Student | Width | Host (ms) | Card (ms) | The step's time falls by |
| --- | --- | --- | --- | --- |
| hhcnn | 16, 32, 64 | 13.9, 29.8, 86.6 | 5.9, 9.1, 17.8 | 57, 69, 79 % |
| radial | 16, 32, 64 | 16.9, 30.2, 76.9 | 9.3, 14.7, 27.2 | 45, 51, 65 % |
| volume | 16, 32, 64 | 33.6, 46.8, 94.2 | 12.6, 18.1, 30.5 | 62, 61, 68 % |
| class (strep, batch 191; bgal, batch 78) | 16 | 7.7; 16.1 (held-out passes included) | 3.4; 6.9 | 55; 57 % |

  Building the graph is 0.2 ms of a step, so `mlx_compile` on the loss changes nothing (5.92 against 5.93 ms). The
  card's peak is 0.7 to 3.2 GiB. The batch was already on the card: the host's assembly and the upload are not in
  these numbers.
- *Two runs of one start* (20 steps on one batch): hhcnn, radial and the class network are the same bits; the volume
  network differs by up to 1e-3 of its largest weight (the adjoint of its gather), as decision 9 expected.

**Verdict on decision 7.** The library's form works: the gradient through the binding is right, no change is needed
in mlx-fortran, the lifetime checker finds nothing in the prototype, and a step is 1.8 to 4.9 times faster than the
host at 24 threads. Neither of the plan's two reasons to fall back (a wrong gradient, a needed library change) was
found. Its price is the one the decision named, now measured: without an MLX variable the forward pass on this GPU
is within 4e-3 of the host's largest logit, not 6e-7, and a gradient test against the host must allow for the best
rotations that differ. The decision stays Hans's (ruling R8, not confirmed): as the ruling stands, Phase 3 builds
the device with kernels of its own, and these numbers are what the library's form would have cost and gained.

**Bounds frozen** (about three times the measurement, relative to the host's largest value of the group on the
batch; a device is judged by the row of its form):

| What | A device with kernels of its own (full float32) | The library's form on a GPU with matrix units |
| --- | --- | --- |
| Logits (the forward acceptance, the weights across routes) | 1.8e-6 | 1.1e-2 |
| A sample's loss | 1.8e-6 | 6e-3 |
| Kernels, gate biases, readout map | 1.9e-4 | 2e-2 for the class student; for the pose students reported with the share of the targets' mass on the pairs with another best rotation, not judged (14 of 15 dumps within 1e-2, one at 6.5e-2) |
| Class student's templates | 1.4e-6 | 1.1e-2 |
| Pose students' templates | 3.3e-2, with the count of pairs whose best rotation differs | reported, not judged |
| Feature volume | 1.8e-3 | reported, not judged (measured 3.3e-3 to 7.6e-3) |
| Scale | 4.2e-5 (pose), 1.6e-2 (class) | 9e-2 for the class student (measured 2.9e-2); reported for the pose students (up to 1.0e-1) |

The left column comes from the library's own float32 arithmetic of the same graph, not from a device with kernels
of its own, which does not exist yet: Phase 3 measures its device once before these judge it, and may tighten them.

**Decisions of the run in this phase.** The identity reading above. The grid test in the tree. `vol1=` on
`refine3D_auto` (the shortlist plan's Progress). The validators' sample sizes. The host arm at 24 threads. One slip
of mine, corrected: the first volume dumps carried a wrong symmetry count in their header; the count was recovered
from each file's exact size (`keep/tools/dump_fix_nsym.py`) and the instrument corrected.

**Kept for the later phases** under `keep/`: `src_base`, `src_mlxf`, `src_inst` and `src_proto0` with their patches;
the frozen installs `frozen/base`, `frozen/inst_base`, `frozen/work_p0`, `frozen/proto0`; `runs/prep_<set>` (the
posed projects); `runs/id_inst_base_*_a` (the identity references); `runs/blk_*`, `runs/st_*`, `runs/r3d_*` (logs,
records and reports); `dumps/`; `tools/`.

**Exit.** The tables: above and in `keep/runs/p0_tables_*.md`. The bounds and ranges: frozen above. The premises:
answered above. The prototype's verdict on decision 7: above. The three builds, their gates, the suites and the
checks of section 5: passed on the working tree. Files changed in the repository: this plan (the file table's row,
this entry), the shortlist plan (its Progress), `AI_notes/notes/README.md` (the two rows' status) and
`src/main/learn/simple_pose_student_tester.f90`.

### Phase 1, the pose student's matching work (2026-12-26, done)

Paths that start with `keep/` are under `/Users/hael/agent_runs/students_card/scratch/keep/`; the journal is
`/Users/hael/agent_runs/students_card/state/journal_phase_1.md`. The shortlist plan's Phases 1 and 2 are told in
its own Progress (`git show 703dfa05c:AI_notes/notes/planned/pose_shortlist_neighbourhood.md`); this entry holds what is this plan's: the rulings, the
key, the teacher's rows, the alignment, decision 13 and the gates.

**Rulings.** `rulings.md` changed between Phase 0 and Phase 1: R8 now reads that Hans confirmed decision 7
(2026-12-25: the network device on the library's graph; the `mlx_seam` exception for `src/main/learn/mlx/` alone
in Phase 3 and not before, the policy's sentence in Phase 5). Phase 0's entry says "not confirmed", as R8 then read.
Nothing of it is applied in this phase: neither the check nor the policy was touched. R9 (decisions 3 to 6, 8 to 14
and the shortlist plan's 3 to 11 taken as proposed) is what this phase built on.

**What was built** (decisions 3, 4, 5).

- *The key.* `mlx` is an optional key of the private entries of `learn_pose_student` and `predict_poses` and an input
  of `validate_pose_student`, which hands it to the learning and the prediction it starts, not to the dense pass of
  its reference (the reference stays the host's, section 7). With `mlx=no` or without the key no pass is opened and
  no line is logged: the code that runs is the base's.
- *The teacher's rows* (`learn_pose_student_exec`). Under the key the learner opens a `matcher_gpu_pass` for the
  dense table's match and loads it once the iteration's model is set, as `refine3D`'s pipeline does; the fill, the
  audit and `get_posterior_row` are unchanged. The pass takes a new optional argument, `host_ptcls`: the card
  holds no particle, because the features are cut from the host's transforms, and the device takes the host's
  terms (`match_terms`). The replay of frozen rows (`infile=`) and the validation reference's mode pass stay on
  the host.
- *The alignment after prediction* (`predict_poses_exec`, with `vol1`). Under the key a batch is aligned by the
  pass's search of poses, the one `refine=greedy` uses on the card: `score_rows` takes a list a particle as a mask
  (`norow`: every direction outside the cone and its mirrors draws nothing) and returns the kept pair's shift
  width (`widths`), so that the centring state recorded after the alignment is the host's kind. The commander sets
  `npeaks_inpl` to twice `KMAX_STUDENT` on this route (see the diagnosis below). A distributed master hands its
  parts the resolved key (`parts_mlx_key`). Without centring or shifts the search has no form on the card and the
  host aligns.
- No kernel was added and no device file changed: `scripts/mlx_cuda_text.py` and the device folders are as they
  were. No hold is new: the matching device charges the pass's budget as in `refine3D`, so decision 14's size
  functions and a student role's demand have nothing to size before the network device (Phase 3).

**The teacher's rows against the host's** (one learn run's training particles, before the learner used them; the
note for this phase). `tools/p1_rows_align.sh` runs `learn_pose_student` with `mlx=no` and `mlx=yes` in turn from
one frozen install on the training set of a validation stopped before its prediction (`keep/runs/p1_start_bgal`,
`p1_start_trpv1`); `tools/p1_rows_cmp2.py` reads the two rows files row by row.

| Set (rows) | Entries a row outside 2e-6 relative: median, q90, max of 1,000 | Mode's loss on the card: lower / higher / equal | Worse / better by a nat | Modes: same pair, a neighbour (7 deg), beyond 12 deg | Total variation of the two posteriors below 0.05 |
| --- | --- | --- | --- | --- | --- |
| bgal (1,000) | 1, 3, 34 | 606 / 181 / 213 | 41 / 303 | 767, 997, 1 | 624 rows |
| TRPV1 (12,000) | 7, 11, 32 | 7,591 / 680 / 3,729 | 65 / 1,994 | 9,289, 11,563, 317 | 4,864 rows |

Read: an entry no shift search touched is the host's within float32 (the fill testers' `CLOSE_TOL`, 2e-6, which
is "the matching device's existing bound" of section 6). The entries that differ are the pairs a shift search
refined: the device's fill refines other pairs than the host's block fill and by lattice fits, and finds the lower
loss far more often than the higher. The fill testers bound those pairs only by counts (no more particles worse by
a nat than better), and the rows keep that: 41 against 303 and 65 against 1,994. At the rows' temperature (median
935 on bgal) a difference of a few thousandths of a loss moves most of a row's mass, so the two posteriors differ in
about four rows in ten, nearly always between one direction and a neighbour. **This is the device's fill as
`refine3D` already runs it, not a new difference, but it is the teacher: whether a student trained on the card's
rows is as good is decision 12's question, read on three seeds in Phase 5.** Seed 1 here: the learner's audit
passes on both routes (no row off the physical temperature), the held-out rows seeded 0.70 on the host and 0.57
on the card, inside the host's own three seeds (0.47 to 0.70). The rows file written from the card is read by a
host learner: the card's rows repeat byte for byte from run to run (`cmp` of two runs), the file's format is
unchanged, and `p1_rows_cmp2.py` reads both with one reader.

**The alignment against the host's** (the same unseen particles, model and map; `tools/p1_pred_cmp.py`).

| Set (particles) | Pool | Direction within 1 / 6 deg of the host's | Within 6 / 12 deg of the reference: host | card |
| --- | --- | --- | --- | --- |
| bgal (1,756) | 10 (the parameter's default) | 0.792 / 0.888 | 0.8377 / 0.8941 | 0.8172 / 0.8730 |
| bgal | 32 | 0.875 / 0.928 | | 0.8280 / 0.8901 |
| bgal | 128 (kept) | 0.930 / 0.970 | | 0.8371 / 0.8969 |
| TRPV1 (23,504) | 128 | 0.874 / 0.959 | 0.6020 / 0.8113 | 0.6036 / 0.8134 |

The first comparison failed decision 12's sense: two points below the host, whose three seeds span 0.0034. The
diagnosis: the card's search refines the shifts of the `npeaks_inpl` references of least loss at the stored shift,
the host's alignment searches the disk for every member of the list, and an unseen particle's stored shift is its
2D shift. With the pool as long as the longest list (128) the card is the host's equal on both sets; that is the
setting the commander now makes. The prediction's columns are the same on both routes for every particle; a
distributed card run over two parts gives the shared-memory card run's poses for every particle and its record
byte for byte (`keep/runs/p1_predict_parts_yes`). Bound frozen for the later phases (ruling R5, about three times
the larger measurement): the card's committed direction beyond 6 degrees of the host's for at most 12.5 % of the
particles (measured 3.0 % on bgal, 4.1 % on TRPV1).

**Decision 13** (host arm and card arm from the frozen install `keep/frozen/p1_c`, in turn, 24 threads, seed 1,
each after a one-minute load of at most 3.0; `scratch/p1_queue1.log`, runs `keep/runs/p1_ra2_*` and `p1_ra2t_*`):

| Step | Set | Host | Card | Change | Program's wall, host to card |
| --- | --- | --- | --- | --- | --- |
| Rows fill | bgal, 1,000 rows | 0.41 s | 0.03 s | -93 % | 37.9 to 30.5 s |
| Rows fill | TRPV1, 12,000 rows | 5.79 s | 0.39 s | -93 % | 85.9 to 80.6 s |
| Alignment | bgal, 1,756 particles | 4.67 s (2.66 ms a particle) | 0.10 s (0.057 ms) | -98 % | 6.5 to 1.8 s |
| Alignment | TRPV1, 23,504 particles | 80.0 s (3.40 ms) | 1.71 s (0.073 ms) | -98 % | 87.3 to 8.7 s |

Both steps stay. The learner's wall is training (the difference of its two walls on bgal is the designs tried,
not the fill); the fill was 1 to 6 % of it in Phase 0 and is what decision 13 judges.

**Tests added and their planted faults** (each plant in the build copy `keep/src_work`, never in the tree; logs
`scratch/p1_plant_*.log`).

- `strategies/search/simple_strategy3D_inplane_tester.f90`, `check_poses` (the pass's pose search on planted
  particles, stand-in and card): over lists no pose lies outside its particle's list, a list with the planted
  reference finds it, one without gives another, a pose is scored as the host scores it, a refined pose comes with
  its width. `gpu_route suite=search_device mlx=yes` 57 of 57. Mask not applied: 4 fail. Width not returned: 4 fail.
- `test=pose_student`: `check_card_alignment` under the entry's `mlx` key (the card's prediction records are the
  host's; the agreement of the committed directions is reported: 0.904 within 6 degrees on a fixture whose dense
  search is within 6 degrees of the truth for 4 % of the rows, so no floor is taken there). The planted pose is
  recovered in the tester above, where the pose is determined.
- The record's and the mode's tests are in the shortlist plan's Progress.

**Identity of the off state** (section 5). The instrument of Phase 0, applied to the working tree
(`tools/p1_inst.sh`, `keep/src_inst_p1.patch`: Phase 0's patch and the workflow test's new stage skipped, the plan's
"without the new case"). The first comparison was invalid and is recorded: every project and candidates file
differed, because the test fixture's stack lies in the install's fixture cache and its path, and the layout digest
made of it, name the install. The candidate was run again from the base instrument's own path
(`tools/p1_id_c.sh`; the base's frozen install moved aside and back, its md5 checked). One thread, against the
base's runs of Phase 0, three times with the same result: on the tree before the last edits (`keep/runs/idcmp_p1c_<entry>`),
on the tree of the first exit (`idcmp_p1d_<entry>`) and on the final tree (`idcmp_p1e_<entry>`, the numbers below):

| Entry | Declared files the same / differing | Verdict |
| --- | --- | --- |
| `class_student` | 139 / 0 | identical |
| `cont_refine3D_1jxy` | 281 / 0 | identical |
| `pose_student` | 136 / 11 | the 11 are projects whose `out` segment holds one more entry, `imgkind=pose_candidates`; their `stk`, `ptcl2D`, `ptcl3D`, `cls2D` and `cls3D` records are the same (`projects_by_segment.txt`). Nine files exist only in the candidate: the published `*_cands.bin` and the parts' range files of the test's parts stage. Two header lines differ in `project_mtime=`, a time stamp. |

That is the shortlist plan's "identical for every program's results; one file added by `predict_poses`".
`refine3D` with `state` and `geom` under the view solve (`cont_refine3D_1jxy`) gives the base's bytes: the mode is
off when not asked for.

**Gates at exit** (section 5), on the tree of this entry.

- Three builds from the build copy, each with its fast gate: Release with MLX 15 of 15, Debug with MLX 15 of 15,
  Release without MLX 15 of 15 (`keep/builds/work_p0_<kind>.logs/re_fast_gate.log`). The first two gate runs of the
  phase failed and were fixed, not rerun: the generated command reference was out of step with the descriptors
  (three pages regenerated by `scripts/command_reference.py`), and `ui/simple_ui_visibility_tester.f90` pins
  `refine3D_auto`'s list of neighbourhood choices, which decision 9 of the shortlist plan extends (expected value
  now `|state|geom|hhcnn`: the plan changes what the assertion pins; nothing was relaxed). One build warning, the
  base's own (`simple_ui_visibility_tester.f90:152`, in the base's build log too).
- Suites on the frozen install `keep/frozen/p1_e` (`keep/runs/tests/p1y_*.log`): `unit_numerics` 2,742 assertions,
  `unit_project` 3,544 (24 more than the base: the record's), `unit_pftc_align2D3D` 9,793 (12 more: the mode's and
  the list search's), `gpu_route` with `mlx=yes` 3,240 (12 more), `lib_polar_matching` 1,911 (12 more), all
  passing; `test=pose_student` and `test=class_student` at eight threads pass, and `test=pose_student mlx=yes`
  passes (`keep/runs/tests_p1/p1_pose_card_e.log`). The exit was run twice: once on the tree before `solve3D`'s
  refusal (install `p1_d`, logs `p1x_*`, the same counts), then whole on the final tree.
- `scripts/simple_check.py mlx_seam` exit 0; `scripts/mlx_cuda_text.py check` 49 kernels as expected; the library's
  `check_consumer.py` inside the MLX gates; `align_fortran_decls.py --check` on the touched files exit 0;
  `scripts/check_tree.sh` passed (21 checks, the ledger's 2,064 findings, the base's count).

**By hand, with no test behind them** (`keep/runs/p1_chk_*`, the frozen install of the first exit): `refine3D` with
the mode stops on `nspace=500` against the record's 1,000, on a project without a record, on another `pgrp` and
without `cont_view=lm`; `predict_poses mlx=auto` takes the card and writes the table of `mlx=yes`, byte for byte,
at another thread count. One check found a fault: `solve3D prob_neigh_mode=hhcnn` ran to its end as a plain
`solve3D`, because its stages set their own neighbourhood modes and the key alone is read nowhere. Decision 9 of
the shortlist plan says `solve3D` and the add-on refuse the mode, so `exec_solve3D` (the add-on's route too) now
stops on it at its start (`keep/runs/p1_chk_solve3D_e`). **Not run: a device refused under `mlx=yes` or `mlx=auto` in
a student program** (the pass's own handling, as in `refine3D`); Linux and CUDA.

**Rows added to the file table** (ruling R4), each for the reason in its row: the candidates' tester; the matcher's
bench submodule (the same branch on the mode as the setup); `pftc/simple_polarft_cont_calc_tester.f90` and
`strategies/search/simple_strategy3D_inplane_tester.f90` (the two testers that run the neighbourhood fill and the
pass's pose search with calculators); `ui/simple_ui_visibility_tester.f90`; `simple_commanders_solve3D.f90` (the
refusal above); the three generated reference pages.
The rest of `docs/` and the policies stay Phase 5's.

**Files other runs touch** (ruling R2, section 7). Of the files `origin/master`'s two commits changed:
`simple_matcher_gpu_pass.f90` (three additive edits: the optional `host_ptcls` of `new`; the optional `norow` and
`widths` of `score_rows` with the mask in `rows_gather` and the width out of `keep_poses`) and
`simple_strategy3D_matcher_setup.f90` (one condition: the block kernel's bytes also for `hhcnn`). Of the files
`part_exchange` edits: `simple_commanders_refine3D.f90` (the mode in `exec_refine3D_auto`, `adopt_shortlist_grid`
and its call in `exec_refine3D`) and the matcher's setup and bench submodules. `simple_resource_plan.f90` was not
touched.

**Kept for the later phases.** Frozen installs `keep/frozen/p1_c` (the blocks) and `p1_e` (the final tree's exit),
`inst_p1` (the identity instrument); starts `keep/runs/p1_start_bgal`, `p1_start_trpv1` (validations stopped before
their prediction: training set, teacher map, model, unseen particles) and `p1_val_bgal_volume_s1` (a whole
validation with the published record); tools `tools/p1_*.sh`, `p1_*.py`, `run_from.sh` (a project copy keeps its
name: the record's digest holds it), `wb.sh`, `t1.sh`.

**Exit.** The gates: above. The mode's identity when off: above. Rows and alignment against the host: above, with
the rows' finding for decision 12. Seed-1 smoke of the mode on bgal against `state`: in the shortlist plan's
Progress (band-mean FSC 0.326 against 0.323). Decision 13 for rows and alignment: both kept.

### Phase 2, the class student's matching work (2026-12-26, done)

Paths that start with `keep/` are under `/Users/hael/agent_runs/students_card/scratch/keep/`; the journal is
`/Users/hael/agent_runs/students_card/state/journal_phase_2.md`. `rulings.md` was read again at the start: unchanged
since Phase 1.

**What was built: `predict_classes`' alignment on the card** (decisions 3, 4).

- `mlx` is an optional key of the private entries of `learn_class_student` and `predict_classes` and an input of
  `validate_class_student` (developer level; its descriptor is in `ui/simple/simple_ui_refine2D.f90`). The validator
  hands it to the training's `learn_class_student` and to both `predict_classes` it starts, not to the dense pass of
  its reference nor to the reference's class averages. Its teacher's `solve2D` takes the entry's whole command line,
  as before, so with `mlx=yes` the teacher is the card's too. Without the key no pass is opened and no line logged.
- `predict_classes_exec` with `refs`: under the key a batch is aligned by the matching device's search of poses, the
  route Phase 1 gave `predict_poses`: `matcher_gpu_pass%load_poses2D` loads every class as the directions of one
  state with the shift lattices, `score_rows` takes the candidates as its mask and returns each particle's best
  pose and the kept pair's shift width. The pass holds no particle (`host_ptcls`): the features are cut from the
  host's transforms. The commander sets `npeaks_inpl` to `KMAX_CLASS` on this route, so that every candidate is
  searched over the shifts as the host's alignment searches it. A distributed master hands its parts the resolved
  key. Without centring or shifts the search has no form on the card and the host aligns.
- In the pass (a file `origin/master` also changed, ruling R2): `load_poses2D`, and one component, `pose_ncap`, the
  refined pairs a particle, set where a pose search is loaded and read by `score_rows` (it was derived there from
  `nspace`, which a 2D program does not have). No kernel and no device file changed.

**The alignment against the host's** (the same unseen particles, model and class averages; `tools/p2_align.sh`,
`tools/p2_pred_cmp.py`; runs `keep/runs/p2_al1*`, frozen install `keep/frozen/p2_a`, 24 threads, seed 1, each run after
a one-minute load of at most 3.0, host arm then card arm). No validation leaves its unseen particles as they were
before the prediction, so a start is the predicted project of a Phase 0 validation with every shift set back to zero
by `prg=zero_project_shifts` (`tools/p2_start.sh`; the class, angle and route slots a prediction left are no input
of a prediction, and the host arm reproduces the validation's own agreement with the reference, 57.7 % on bgal).

| Set (unseen particles, classes) | Alignment, host | card | Change | The same class as the host's | Committed class = the reference's: host | card |
| --- | --- | --- | --- | --- | --- | --- |
| bgal (1,356; 50) | 0.776 s (0.572 ms a particle) | 0.046 s (0.034 ms) | -94 % | 0.954 | 0.577 | 0.562 |
| streptavidin (3,421; 30) | 0.856 s (0.250 ms) | 0.153 s (0.045 ms) | -82 % | 0.394 | 0.265 | 0.213 |
| TRPV1 (25,504; 100) | 13.93 s (0.546 ms) | 0.655 s (0.026 ms) | -95 % | 0.865 | 0.676 | 0.617 |

The prediction's columns (the candidates, the confidence, the route) are the same on both routes for every
particle. Where the class is the same the shift is the host's within one pixel for 94 % (bgal, TRPV1). **The card
commits the reference's class less often than the host does: 1.5, 5.2 and 5.9 points.** What was done about it:

- The pool is already every candidate (16), the setting that closed the gap for the pose student.
- An experiment in the build copy (the plain disk for every pair instead of the lattice about one centre) changed
  no digit of the three tables: rejected.
- An instrument in the build copy (`keep/p2_instrument_scores.patch`, runs `keep/runs/p2_ins_<set>`,
  `keep/runs/p2_ins_scores.txt`): after the card's alignment of a batch the host's alignment of the same particles,
  and the card's pose scored by the host's own objective. Mean difference of ln score, card minus host: -1.9e-5
  on bgal, -4.4e-3 on streptavidin, -2.0e-4 on TRPV1. Where the two pick another class the card's pose scores
  lower in about 63 % and higher in 37 % (bgal 38 against 25, streptavidin 1,307 / 765, TRPV1 2,226 / 1,220);
  where they pick the same class the card's refined pose scores higher more often (480 / 238, 540 / 507,
  8,067 / 4,960). Read: the two alignments are equally good by the objective; the classes they disagree on are
  near ties between like class averages, and the measure "class = the reference's" favours the host, whose shift
  map is the reference's own.
- On the workflow test's fixture (ten unlike classes, planted shifts) the card commits the host's class for 99.9 %
  of the particles and its shift within one pixel for 99.9 %.

Whether the difference matters is decision 12's three-seed read in Phase 5. Seed 1 of the whole validation with
`mlx=yes` (`keep/runs/p2_val_class_{bgal,strep}_yes_s1`; the teacher is the card's, so every measure is against that
run's own reference) beside Phase 0's host seed 1:

| Set | Shortlisted (%) | Shortlists holding the reference's class (%) | Aligned class = the reference's (%) | Host's three seeds: mean, range, the rule's floor | Class averages FRC 0.5, student / reference (A) | Route cost (ms a particle) / full search |
| --- | --- | --- | --- | --- | --- | --- |
| bgal, card | 53.2 | 95.8 | 52.7 | 57.1, 6.4, 50.7 | 14.78 / 20.07 | 0.388 / 1.003 |
| bgal, host | 61.1 | 93.5 | 57.7 | | 19.40 / 19.16 | 0.920 / 1.000 |
| streptavidin, card | 10.7 | 95.6 | 20.1 | 23.5, 7.5, 16.0 | 13.53 / 13.48 | 0.124 / 0.325 |
| streptavidin, host | 7.2 | 99.6 | 26.5 | | 12.06 / 12.84 | 0.341 / 0.335 |

Both sets are above the rule's floor at this seed and below the host's mean. On streptavidin the route now costs
less than the full search, which the host's did not. Bound frozen for the later phases (ruling R5, about three
times the measurement, on the fixture where the classes are unlike): the card commits the host's class for at
least 99.7 % of the workflow test's particles; the test reports the number and does not judge it.

**Decision 13, the alignment:** kept. The step's wall time falls by 94 % on bgal, 82 % on streptavidin and 95 % on
TRPV1, the largest set; `predict_classes` as a program 1.4 to 0.6 s, 1.3 to 0.5 s and 20.5 to 6.8 s.

**The class teacher's rows stay on the host** (decision 11's second branch; no code).

- Decision 11 sends them through the device's in-plane rows "if those return what the marginal sums". They do
  (Phase 0), but only for particles held on the card, prepared there by the particle flow. The learner cuts its
  features from the host's transforms (decision 10), and a calculator whose particles are held refuses the host's
  readers of them: the features, and the teacher's audit of the first batch, which scores on the host. A card route
  therefore prepares every batch twice and loses the audit.
- The bound, measured before writing it: one `refine2D refine=prob` pass at the learner's keys on the learner's own
  training set of bgal (1,400 particles, 50 classes), host then card, 24 threads
  (`keep/runs/p2_lb_bgal_{no,yes}/1_refine2D/BENCH/REFINE2D_BENCH_PART1.txt`): on the host the particles' reading
  0.05 s, their preparation 0.15 s, the table's fill 0.22 s (0.246 s with the marginal in the learner, Phase 0); on
  the card the preparation 0.12 s and the fill 0.02 s. A card route's rows step is the second preparation (0.12 s,
  0.17 s with its read) and the fill, before the in-plane rows of 70,000 pairs and their quadrature: 0.14 to 0.19 s
  against the 0.172 s that decision 13's 30 % allows there. It cannot pass on bgal, and the rule asks for bgal and
  the largest set. On TRPV1 it would pass (fill 3.3 s on the host).
- What would change it, for Hans: holding the host's own transforms on the card by an upload (a new call of the
  particle flow and a calculator state "held and on the host"), or a kernel that returns the in-plane marginal from
  the host's terms. Either is device work for a step of 0.25 s on bgal and 3.3 s on TRPV1, 6 to 10 % of a program
  whose training is 74 to 91 %. Not built (ruling R6); the training is Phase 4.

**`class_candidates` unchanged for `refine2D`** (the phase's note; `tools/p2_refine2d.sh`, `scratch/p2_refine2d.log`,
runs `keep/runs/p2_r2d_*`). One `refine2D refine=prob_neigh` pass on bgal from the project that registers the class
student's candidates (829 of 1,356 particles seeded) and from one that registers none, with the base's install and
with the tree's: with `mlx=no` at one thread and with `mlx=yes` at 24 threads the particle records are the same
and the class averages the same bytes, in all four cases. On the card that is more than the device's bound asks.

**Tests added and their planted faults.**

- `strategies/search/simple_strategy3D_inplane_tester.f90`, `check_poses`: the fixture's references loaded as the
  classes of a 2D pose search: every particle finds its planted reference, a pose is scored as the host scores it,
  a shift is refined (stand-in and card; `gpu_route suite=search_device mlx=yes` 65 of 65). Planted in the build
  copy (`tools/p2_plant_poses2d.sh`): the classes loaded as a pass of rows alone: the suite stops, the device
  refusing a batch "without a lattice in a pass that refines pairs" (`scratch/p2_plant_poses2d.log`). A first
  plant, the pair capacity set to zero, changed nothing, because a batch keeps one pair at least; it is recorded
  as too weak (`scratch/p2_plant_poses2d_weak.log`).
- `test=class_student`: under the entry's `mlx` key a fourth prediction (`parts_check/card`) with its alignment on
  the card: the candidates file is the host run's, byte for byte (a check); the share of particles with the
  host's class and with its shift within one pixel are reported.

**Identity of the off state** (the instrument and the path of Phase 1; `keep/runs/idcmp_p2f_<entry>`, one thread,
against the base's runs of Phase 0): `class_student` 139 declared files the same, 0 differing: identical;
`cont_refine3D_1jxy` 281 / 0: identical; `pose_student` as at the end of Phase 1: 136 the same and the 11 projects
whose `out` segment registers the pose candidates (no other segment differs), with the nine `*_cands.bin` files
only in the candidate. This phase adds nothing to the off state: the class student's programs give the base's bytes
without the key.

**Gates at exit**, on the tree of this entry (`scratch/p2_exit.log`).

- Three builds from the build copy, each with its fast gate: Release with MLX, Debug with MLX and Release without
  MLX, 15 of 15 each, no warning (`keep/builds/work_p0_<kind>.logs/re_fast_gate.log`). The first run of the exit
  failed its gates on `mlx_seam`, rule 6: a logical of the class student's test was named `l_mlx`, a name ending in
  `_mlx` in a host file. Renamed (`l_card_arm`), and the exit run whole again (`scratch/p2_exit_run1.log` is the
  failed one).
- Suites on the frozen install `keep/frozen/p2_e` (`keep/runs/tests/p2x_*.log`): `unit_numerics` 2,742 assertions,
  `unit_project` 3,544, `unit_pftc_align2D3D` 9,797 (4 more than Phase 1: the 2D pose search on the stand-in),
  `gpu_route` with `mlx=yes` 3,248 (8 more), `lib_polar_matching` 1,919 (8 more), all passing; `test=pose_student`
  and `test=class_student` at eight threads pass, without the key and with `mlx=yes`
  (`keep/runs/tests_p2/p2_{pose,class}_card_e.log`).
- `scripts/simple_check.py mlx_seam` exit 0; `scripts/mlx_cuda_text.py check` 49 kernels as expected; the library's
  `check_consumer.py` inside the MLX gates; `align_fortran_decls.py --check` on the touched files exit 0;
  `scripts/check_tree.sh` passed (21 checks, the ledger's 2,064 findings).

**Rows added to the file table** (ruling R4): `ui/simple/simple_ui_refine2D.f90` and the generated page
`docs/reference/programs/validate_class_student.md` (the validator's key); the class student's workflow test, which
the table's row of test files does not name (the row was written after the first edit of that file: the edit went
through the shell, where the hook does not look; the row says what the edit was for); the pose search's tester gets
this phase beside Phase 1.

**Files other runs touch** (ruling R2): `simple_matcher_gpu_pass.f90` (above). Nothing else of that list, and
nothing of `part_exchange`'s, in this phase.

**Kept for the later phases.** Frozen installs `keep/frozen/p2_a` (the alignment's blocks), `p2_e` (the exit); starts
`keep/runs/p2_start_{bgal,strep,trpv1}` (unseen particles at zero shift, with `start.txt` naming the model, the class
averages and the training set of the Phase 0 validation each comes from, and the reference's dump); tools
`tools/p2_*.sh`, `p2_pred_cmp.py`.

**Exit.** "As Phase 1 for the class student, on bgal and streptavidin": the gates and the identity above; the
alignment against the host on bgal, streptavidin and TRPV1; the seed-1 smoke on bgal and streptavidin; decision 13
for the alignment (kept) and for the rows (not ported: the measured bound). `class_candidates` unchanged for
`refine2D`: above.

### Phase 3, the network on the card: prediction (2026-12-26, done; prediction itself left the tree by decision 13)

**Ruling R8 applied for the first time.** Hans confirmed decision 7, so the network device is built on the library's
graph. `scripts/checks/mlx_seam.py` has its exception to rule 7 for `src/main/learn/mlx/` alone (`PRODUCT_CLASSES`),
with the reason in the rule's own text; the only-list stays required there. The check's clean tree now holds a
network device that imports `mlx_conv2d`, `mlx_einsum` and `matmul`, and two plants were added (no only-list inside
the folder; a convolution in another class's device). Shown on the real tree (`scratch/p3/seam_r8_evidence.txt`):
0 violations as it is; with the exception emptied the device file is reported under rule 7; `mlx_einsum` planted in
`src/main/flex/mlx/` is reported; `mlx_tensordot` planted inside `src/main/learn/mlx/` is not; the self test passes.
The policy's sentence waits for Phase 5, as the ruling says. The prototype of Phase 0 stayed outside the tree.

**What was built and stays.**
- The port `src/main/learn/simple_hhcnn_device.f90`: the network's shape as a record of plain numbers (a port may
  import no host module, so the block count `HHCNN_NBLK` lives there and `CNN_NBLK` takes it; the readout's sizes
  and the two constants of the gate and of the normaliser travel in the record), the weights as the host holds
  them, the abstract `hhcnn_device` (`load`, `forward`, `kill`), and decision 14's size functions:
  `hhcnn_weight_bytes`, `hhcnn_forward_bytes`, `hhcnn_largest_bytes`, `hhcnn_forward_tile` (the most samples whose
  charge fits the room and whose largest array fits the largest buffer) and `hhcnn_even_tile`.
- The factory `simple_hhcnn_device_factory.f90` and the device `src/main/learn/mlx/simple_hhcnn_device_mlx.f90`
  (with `mlx.inf`; found by the existing CMake rule, `src/CMakeLists.txt` untouched). The forward pass for `hhcnn`,
  `radial`, `volume` and the class student is Phase 0's graph: `mlx_conv2d` with the half ring wrapped by hand under
  its conjugate sign, the first block's normalisation, the gate, the mean over ring pairs; for the three-plane
  students the first readout channel computed on the card. The readout differs from the prototype in two places,
  both found by an instrument in the build copy: the spectral products are one batched `matmul` an order (rows the
  samples' real then imaginary spectra, columns the templates' real then imaginary parts) where the prototype's
  `mlx_einsum('nbms,nbmc->mcs')` keeps an index on both sides, and the scores of the map and of its reflection are
  one product with the rotation basis, read by one `maxloc` pass and `mlx_take_along_dim`. Every architecture takes
  the host's projected templates (`rd%tmpl`); the feature volume itself goes to the card with training (Phase 4).
  The device returns the logits and each class's best rotation, signed where the reflection scored, the map's on
  ties as on the host. A batch is cut into tiles of one size; the weights are held on the budget, every upload,
  fetch, wait and call is on the traffic record (three new kinds: network weights, feature batches, network
  logits), and the device refuses, with its reason, without a session, on a shape it does not compute, when the
  weights or one sample's forward pass do not fit.
- In `simple_hhcnn.f90`: the hand-over (`adopt_device`, `device_shape`, `drop_device`, `on_device`,
  `predict_batch`, all private: the device's tester drives them, Phase 4 opens what training needs), and the
  device dropped at every change of the weights (`train_batch`, `init_templates`, `read_weights`,
  `copy_weights_from`, `kill`). No line of the host's arithmetic changed.
- The tester `simple_hhcnn_device_tester.f90`, sub-suite `network device` of `test=gpu_route` (named in the
  test's `suite=` help), 136 assertions. It is a submodule of `simple_hhcnn`, as the host's tester is, because it
  reads the host's scores and sets gate biases. **A decision the phase note did not settle:** the fixtures of
  `simple_hhcnn_tester.f90` (`random_input`, `random_templates`, the `T_` shape) are private to that sibling
  submodule; a sibling cannot call them, a submodule of the tester's submodule would (it links with gfortran 16,
  but that is the house's submodule-linkage trap for older compilers), and binding them to the type would put test
  fixtures into production. The device tester therefore builds the same networks by the same recipe (the host
  tester's shape 12/8/5/2 and its radial shape 12/16/4, templates by `init_templates` on random class tensors),
  for batches and every architecture.

**Acceptance: the forward pass.** One batch of seven samples, the device's logits against the host's
`forward_sample`, relative to the batch's largest logit, bound 1.1e-2 (frozen in Phase 0); the first run of the
comparison passed, on the first and on the final form of the readout alike:

| Network | Shape (half ring, rings, classes, width) | Logits | Rotations equal to the host's |
| --- | --- | --- | --- |
| `hhcnn`, the host tester's network | 12, 8, 5, 2 | 1.8e-3 | 35 of 35 |
| `hhcnn`, rings filling the readout's bands | 16, 70, 7, 3 | 1.6e-3 | 49 of 49 |
| `radial` | 12, 16, 4, 2 | 2.9e-3 | 28 of 28 |
| `volume` | 16, 40, 6, 3 | 2.5e-3 | 42 of 42 |
| class student (log-sum-exp, no mirrors) | 16, 70, 7, 3 | 1.6e-4 | 49 of 49 |
| `hhcnn`, log-sum-exp with mirrors | 12, 8, 5, 2 | 9.2e-4 | 35 of 35 |

A rotation is judged by the host's score at the device's choice against the host's best, so equal scores may differ
in place; the gate biases have both signs and the test asserts that the gate shuts somewhere and, with mirrors, that
some classes are scored by the reflection and some by the map. Four assertions of the tester's first run failed and
were corrected as faults of the tester, none a comparison with the host: the count of weights sent expected the
`volume` student's voxels, which the device never gets; the negative control asked for ten times the bound between
two samples where the class student's differ by five (now: above the bound and ten times the measured error); two
compared tiles with the whole batch at 1e-4 where the first readout's products differed with the batch's size by
3.9e-4 (now every tile size against the host within the forward bound; with the final readout tiles and the whole
batch agree to the last bit).
- **Planted faults, one a layer kind** (`tools/p3_plants.sh`, the build copy only, on the first and again on the
  final device, `scratch/p3/plants.log` and `plants_final.log`): the plain cyclic wrap along the angle without
  the conjugate sign fails the suite on the `hhcnn` networks (the `radial` and `volume` networks have no taps
  along the angle and pass, as they must); the pooling pairing ring j with ring j + nkout fails every
  architecture; the maximum readout without the reflection fails.
- **Weights across routes.** A file written by `write_weights` and read by another network that predicts on the
  device: 1.4e-3 (the pose student's network) and 3.6e-4 (the class student's), within the forward bound, which
  the phase keeps as this row's bound. The other direction (a file the card's training wrote) has nothing to read
  before Phase 4.
- **Memory.** `hhcnn_forward_tile` at the exact fit and one byte short, for the room and for the largest buffer,
  and one sample's charge of the tiny network pinned to a count made by hand (57,944 bytes); on the device: a
  room of three samples exactly gives tiles of three, one byte short tiles of two, one byte short of one sample a
  refusal; a budget whose share is the weights plus one sample exactly takes the network with tiles of one, one
  byte short the device refuses and the host keeps the network; a batch whose last tile is filled up is the
  host's. The library's peak over a network's load and a tile of 48 samples (half ring 64, 48 rings, 200 classes,
  width 8): 177.6 MB of 281.2 MB charged (0.63). On the real sets, with the alignment's device in the same
  session: peaks 1.1 to 2.4 GB against tile charges of 1.7 to 3.9 GB.

**Prediction's time by decision 13: the step misses and left the tree.** The route was built whole (a holder of the
network's route in `simple_strategy_student_common.f90` that borrowed the alignment pass's session, budget and
traffic or opened its own; `predict_poses_exec` and `predict_classes_exec` with the features on the team, the
batch through the device, the readouts on the team; the students' wrappers; a student role's demand written as a
RESOURCES record; the two workflow tests passing with `mlx=yes`) and measured in two blocks from frozen installs
(`keep/frozen/p3_a`, `p3_b`; `tools/p3_predict.sh`, `p3_net_cmp.py`; host arm then card arm, 24 threads, one-minute
load at most 3 before each run; `scratch/p3/cmp_p3a.txt`, `cmp_p3b.txt`). Second block, the final form:

| Program, set, student | Particles | Forward step, host (thread-s over 24) | Forward step, card (wall) | Fall | The program's prediction, host to card |
| --- | --- | --- | --- | --- | --- |
| `predict_poses`, bgal, `volume` (width 32) | 1,756 | 0.263 s | 0.204 s | 22 % | 0.758 to 0.758 s |
| `predict_poses`, TRPV1, `volume` (width 16) | 23,504 | 1.650 s | 1.320 s | 20 % | 2.193 to 1.905 s (13 %) |
| `predict_poses`, bgal, `hhcnn` (width 32) | 1,756 | 0.355 s | 0.140 s | 61 % | 1.037 to 0.890 s |
| `predict_poses`, bgal, `radial` (width 32) | 1,756 | 0.261 s | 0.188 s | 28 % | 0.765 to 0.749 s |
| `predict_classes`, bgal | 1,356 | | | | 0.086 to 0.092 s (slower) |
| `predict_classes`, streptavidin | 3,421 | | | | 0.038 to 0.065 s (slower) |
| `predict_classes`, TRPV1 | 25,504 | | | | 1.571 to 0.901 s (43 %) |

The `hhcnn` and `radial` rows use Phase 0's seed-1 models on the saved start's particles and map. The first block
(the prototype's readout, tiles of 166 to 267) gave 25, 16, 51 and 23 % for the four pose rows and the same class
rows within 0.01 s. The program's prediction holds the shift check, which stays on the host's network in both arms
(it reads the readout map, which the device does not return): 11.5 to 16.7 thread-seconds on bgal, about 6 on TRPV1.
Decision 13 asks for more than 30 % on bgal and on the largest set: the pose student's default architecture misses
on both, the class student on bgal. What the instrument and three experiments on the build copy say
(`tools/p3_instr.sh`, `p3_exp.sh`, `scratch/p3/exp/exp.log`): the host's forward pass is a BLAS product on 24
cores; the card's blocks are bound by the elementwise passes of the gate and of the pooling over arrays of 150 to
190 MB a tile, not by the convolution (the first block takes 2.7 ms of a tile of 164 though its product is about 1 % of the three blocks' arithmetic); the pose readout is the
scores of 500 classes at 448 rotations and two sides a particle, half of TRPV1's forward pass; and a process pays
the first use of every buffer size (15 + 14 + 7 ms for the blocks of a tile of 164), in part again at each batch
after the alignment used the card. Tiles within the budget's own 1 GiB gave 0.166 s on bgal and 1.39 s on TRPV1,
smaller tiles and blocks evaluated one by one were slower. None reaches 30 % on TRPV1.
- The prediction of the card's network against the host's, measured before the route left (second block): the
  mode equal for 98.4 to 99.5 % of the pose students' particles and 99.6 to 99.9 % of the class students', the
  mode's mass within 1.1e-2 at most (means 4e-4 to 1.8e-3), the class students' candidate sets equal for 97.4 to
  99.3 %.
- **What left, and where it is kept.** `keep/p3_predict_on_card/`: the tree's files as they stood, the whole
  tree's patch, the two blocks' tables and the experiments. The three student modules, the three strategy files
  and the two workflow tests are back at the phase's start (checked: their diff against the base is the start
  patch's), with Phase 2's checks; so under `mlx=yes` the two predicting programs align on the card and predict
  with the host's network, as after Phase 2. The demand went with the route: no production pass holds a network
  device before Phase 4, and `resources/simple_resource_demand.f90` was not touched (the role's demand was built on
  its `demand` type as it is). "Prediction in parts" is as Phases 1 and 2 left it: the master hands every part the
  resolved key, and a part has no network device to open.
- **For Hans.** The device and its forward pass stay because Phase 4 trains on them, where the prototype measured
  a step 1.8 to 4.9 times faster; until then the device has its tester and no production caller. If prediction is
  wanted on the card after all, the saved route applies as it is; what it needs to pass is fewer elementwise
  passes over the blocks' arrays (kernels of the house's own, which decision 7 chose against) or a readout that
  does not hold every rotation's score.

**Files changed in this phase** (beside the notes): new `src/main/learn/simple_hhcnn_device.f90`,
`simple_hhcnn_device_factory.f90`, `simple_hhcnn_device_tester.f90`, `src/main/learn/mlx/simple_hhcnn_device_mlx.f90`,
`src/main/learn/mlx/mlx.inf`; changed `src/main/learn/simple_hhcnn.f90`, `src/main/mlx/simple_gpu_traffic.f90`,
`src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90`,
`scripts/checks/mlx_seam.py`, `scripts/mlx_cuda_text.py` (the device folder in `DEVICE_GLOBS`; the device has no
custom kernel, so no kernel case). No row was added to the file table. **Files other runs touch** (ruling R2):
none in this phase.

**Kept for the later phases.** Frozen installs `keep/frozen/p3_a`, `p3_b` (the two blocks, with the route), `p3_e`
(the exit, without it); `keep/p3_predict_on_card/`; tools `tools/p3_*.sh`, `p3_net_cmp.py`; runs
`keep/runs/p3a_*`, `p3b_*` (logs, tables, BENCH records).

**Checks at the phase's exit** (the tree without the prediction route; `tools/p3_exit.sh`, `scratch/p3/exit.log`).
- Builds: Release with MLX, Debug with MLX and Release without MLX, each 0 warnings and its fast gate 15 of 15
  (`keep/builds/work_p0_*.logs/`); the exit install is `keep/frozen/p3_e`.
- Suites on `p3_e` (`keep/runs/tests/p3x_*.log`): `unit_numerics` 2,742 assertions, `unit_project` 3,544,
  `unit_pftc_align2D3D` 9,797, `gpu_route` with `mlx=yes` 3,384 (136 more than Phase 2: the network device),
  `lib_polar_matching` 1,919, all passing; `test=pose_student` and `test=class_student` at eight threads pass,
  without the key and with `mlx=yes` (`keep/runs/tests_p3/p3_{pose,class}_card_e.log`).
- Identity of the off state at one thread against the base (`keep/runs/idcmp_p3g_*`): `class_student` 139 same, 0
  differing; `cont_refine3D_1jxy` 281 same, 0 differing; `pose_student` 136 same and, as since Phase 1, 11
  projects that differ in the `out` segment alone (the pose candidates' entry) with the 9 `*_cands.bin` files the
  base does not write: no other segment differs.
- `scripts/simple_check.py mlx_seam` exit 0; `scripts/mlx_cuda_text.py check` 49 kernels as expected; the library's
  `check_consumer.py` 0 findings on the device file; `align_fortran_decls.py --check` exit 0 on the eight touched
  Fortran files; `scripts/check_tree.sh` passed.

**Exit.** "The forward acceptance": the table above, every `student_arch` and the class student within the bound,
with the planted faults. "Weights read across routes": a host-written file predicts on the device within the
forward bound; the other direction waits for a file the card's training writes. "Prediction's time by decision
13": measured in two blocks, missed, and the route taken out of the tree with its numbers and its files kept.

### Phase 4, training on the card (2026-12-26, done)

**What was built.**
- The port (`simple_hhcnn_device.f90`) gained `step` (one optimiser step on a batch: each sample's loss and the
  logits before the step come back, the host adds the losses in double, decision 8), `gradient` (the batch's
  gradient of every weight group, what `step` feeds the optimiser: the acceptance reads it) and `fetch` (the
  weights back). The weights record carries, for a network whose templates are the sections of a feature volume,
  the voxels and every ray's taps; the shape record carries the optimiser's three constants. Decision 14's
  functions gained `hhcnn_train_bytes` (a training tile's charge: three forward passes' arrays, four times the
  weights for the gradients, the step and both moments, and the gathered sections of a volume) and
  `hhcnn_train_tile`.
- The device (`learn/mlx/simple_hhcnn_device_mlx.f90`) holds the nine weight arrays and Adam's moments on the
  card. A batch's loss (the cross-entropy against the soft targets and, for the class student, the rotation
  targets' against each class's posterior over its rotations) is differentiated by `mlx_value_and_grad`; the step
  is Adam in the graph with the host's rules (the gradient's mean, a symmetric kernel's two angle offsets tied,
  decoupled decay on the kernels and the readout's map alone). The host passes the two bias corrections, which it
  computes in double from its step count.
- **Three decisions the plan left to the code.** (1) The library's callbacks take no context, so the loss is a
  procedure internal to the routine that differentiates: it sees the device and the batch by host association,
  and the function made of it is created, applied and released inside that call; nothing is kept at module level.
  SIMPLE already passes internal procedures (`choose_student_design`'s trial). (2) A step at real shapes does not
  fit the budget's work in flight in one piece (a batch of 256 at bgal's shape is charged 20 GB; the tester
  measures a step's peak at 0.58 to 0.76 of the charge, so the charge is not the slack), so a step's gradient is
  accumulated over tiles the budget admits, all of one size, the last filled up with samples of zero targets,
  which add nothing. (3) Each tile is differentiated with respect to the weights and, in the templates' place, to
  the templates' matrix as the readout multiplies it; after the tiles one `mlx_vjp` of the templates' map takes
  that gradient to the templates or, for the `volume` student, to the voxels: the host's `template_grads` then
  `volume_gradient`, and the volume's gather is made once a step, not once a tile. The volume's sections on the
  card are the prototype's form (`mlx_take` of the voxels at every ray's taps, which `feature_volume%taps` now
  hands over from the same `stencil` the host projects with).
- Host: `hhcnn%train_batch` and `eval_batch` run on the device while one is adopted (`train_batch_card`,
  `eval_batch_card`: the held-out pass is the device's forward pass with the host's posterior and loss);
  `pull_weights` brings the weights back (a volume's templates projected again by the host); a network whose
  device holds newer weights refuses to be written or copied from. `polar_student%train` pulls before it copies
  the best epoch and is otherwise unchanged: the host still draws the permutation, the batches and the shift
  augmentation with its keyed generators, so host and card see the same rows in the same order (decision 6). The
  softmax of a sample's logits is one routine for the host's readout and the device's held-out pass
  (`logits_posterior`); the identity gate below holds with it.
- The key: `student_net_card` in `simple_strategy_student_common.f90` opens the network's route and session in
  `learn_pose_student` and `learn_class_student` (the teacher's matching pass is closed by then) and makes one
  device a training; a student adopts it before `train` and leaves it when it takes the best epoch's weights
  back. Under `mlx=yes` a refusal stops with its reason, under `auto` it is logged and the host trains. The
  validators already hand the key to their learners (Phases 1 and 2). A fourth traffic kind, the weights fetched.
- A trap for the record: an absent optional assumed-shape array handed on to an optional `contiguous` dummy
  crashes (gfortran packs it); the calls are made with or without the rotation targets.

**Acceptance: the gradient.** `test=gpu_route suite=network_device`, now 287 assertions
(`keep/runs/tests_p4/p4_netdev_6.log`; the first complete run of the comparison passed). One batch of seven
samples, the device's gradient against the host's `backward_sample`, `template_grads` and `volume_gradient`,
relative to the host's largest value of the group; bounds frozen in Phase 0 for the library's form:

| Network | Sample losses (6e-3) | Kernels, gate biases, readout map (2e-2) | Templates (1.1e-2) | Scale (9e-2) |
| --- | --- | --- | --- | --- |
| class student with rotation targets | 2.2e-4 | 3.6e-3 | 2.2e-3 | 2.6e-3 |
| class student | 1.0e-4 | 8.9e-3 | 2.6e-3 | 4.5e-3 |
| `hhcnn` (16, 70, 7, 3) | 2.3e-4 | 6.7e-3 | 3.0e-3 | 3.1e-3 |
| `hhcnn`, the host tester's network | 5.1e-4 | 2.5e-3 | 1.5e-3 | 1.2e-3 |
| `radial` | 4.7e-4 | 5.5e-3 | 4.0e-3 | 4.3e-3 |
| `volume` | 7.4e-5 | 4.1e-3 | voxels 3.0e-3 (reported) | 4.4e-3 |

Phase 0 left the pose students' groups "reported, not judged" because a best rotation that differs from the host's
moves the gradient; on these networks every best rotation is the host's, so the tester judges them by the class
student's bounds when the rotations agree and reports otherwise.
- **One step from the same weights on the same batch** (the host's `train_batch` on a second network of the same
  recipe): a first Adam step moves a weight by the rate against its gradient's sign, so the test takes the weights
  whose host gradient is at least 5 % of their group's largest (their sign is safe within the gradient's bound) and
  asks the device's step to equal the host's to 1 % of the rate: 730 to 12,238 such weights a network, none
  differs. The step's mean loss and mode agreement are the host's.
- **The volume student's update against `update_volume` on one step**: 11,916 voxels of a clear gradient, none
  stepped unlike the host's; the templates the host projects from the device's stepped volume are within 1.8e-3
  of those of the host's own step.
- **Tiles and memory**: the room of a step on three samples exactly gives tiles of three, one byte short tiles of
  two, and the gradient summed over tiles (the last filled up) is the whole batch's (1e-4 to 7e-4). The library's
  peak over a step of 48 samples: 0.74 of the charge (flat templates), 0.58 (a volume).
- **Planted faults** (`tools/p4_plants.sh`, the build copy only, `scratch/p4/plants.log`): the symmetric
  kernels' offsets not tied; the rotation targets left out of the loss; the second moment without the square: each
  fails the suite.
- The workflow tests under the entry's key now train on the card: `test=pose_student mlx=yes` hands the key to
  its learner (teacher rows and training; the new check `card_training_ran_on_the_card` reads the learner's bench
  record) and `test=class_student mlx=yes` to its validator (teacher, training, alignments); both pass with every
  earlier gate unchanged.

**One epoch, a training, two trainings of one seed** (frozen install `keep/frozen/p4_a`; `tools/p4_learn.sh`,
`p4_learn_cmp.py`, table `scratch/p4/cmp_p4a.txt`; 24 threads, one-minute load at most 3 before each run, host arm
then card arm). The pose learner replays the rows of an earlier host run (`infile=`), so both arms train on the same
rows and the program is the training; the class learner makes its rows on the host in both arms.
- One epoch: the first epoch's mean train loss on the card is the host's within 1e-4 to 2e-3 relative in all
  twelve designs (bgal volume width 16: 5.94999 host, 5.94271 card).
- A training: in ten of twelve designs the same best epoch and a best held-out loss within 1e-3 (TRPV1 width 16:
  best epoch 16 of 19 on both, 3.46615 host, 3.46642 card). Two designs stop elsewhere: bgal volume width 32 (host
  best epoch 12 of 15, held-out loss 2.672, 70 of 100 held-out seeds recovered; card best epoch 8 of 11, 2.753,
  43) and TRPV1 width 32 (five more epochs on the card, held-out loss 5.343 host, 5.334 card). One seed on 100
  held-out rows judges nothing: decision 12's three seeds are Phase 5's.
- Two trainings of one seed on the card (`tools/p4_wdiff.py`): the class student's weights files are the same
  bits; the pose `volume` student's differ in 387,407 of 453,602 words by at most 2.4e-3, with the same best
  epochs and recovery and held-out losses 2.81733 and 2.81798 (width 16), 2.75297 and 2.75356 (width 32): the
  volume's adjoint gather, as decision 9 expected.

**A step's and a training's time by decision 13: kept at every width.** Same block. A step is the bench record's
gradients plus reduction and step over the steps made.

| Learner, set, student | Rows, batch | Width | A step, host to card (ms) | Training, host to card (s) | Training falls by |
| --- | --- | --- | --- | --- | --- |
| pose, bgal, `volume` | 900, 56 | 16 | 52.3 to 23.0 | 11.7 to 5.4 | 54 % |
| | | 32 | 66.2 to 26.3 | 17.2 to 5.2 | 70 % (15 against 11 epochs; an epoch 59 %) |
| pose, bgal, `radial` | 900, 56 | 16 | 11.7 to 7.2 | 1.7 to 1.1 | 35 % |
| | | 32 | 25.5 to 12.6 | 5.0 to 2.5 | 50 % |
| pose, bgal, `hhcnn` | 900, 56 | 16 | 12.8 to 6.6 | 1.2 to 0.6 | 50 % |
| | | 32 | 36.5 to 10.5 | 3.9 to 1.2 | 69 % |
| pose, TRPV1, `volume` | 10,800, 256 | 16 | 86.9 to 51.3 | 73.3 to 44.1 | 40 % |
| | | 32 | 146.4 to 78.7 | 124.0 to 84.7 | 32 % (19 against 24 epochs; an epoch 46 %) |
| | | 64 | 349.2 to 138.1 | 217.4 to 80.2 | 63 % |
| class, bgal | 1,260 | 16 | | 2.7 to 1.5 | 44 % |
| class, streptavidin | 3,065 | 16 | | 1.9 to 1.2 | 37 % |
| class, TRPV1 | 9,000 | 16 | | 23.5 to 13.4 | 43 % |

Width 64 is tried only from 10,000 training rows: TRPV1's pose training set (10,800 rows) is the largest set at
hand that reaches that count, and the only one; bgal's 900 rows allow widths 16 and 32. The class learner trained
width 16 alone on these sets, as on the host. The `hhcnn` and `radial` rows replay their own Phase 0 seed-1 rows.

**Seed-1 smoke of both validators with `mlx=yes`** (`keep/runs/p4a_val_*_yes_s1`; beside Phase 0's host seed 1):

| Validator, set | Measure | Host | Card |
| --- | --- | --- | --- |
| pose, bgal | aligned direction within 6 degrees; the cone holds the reference; program (s) | 0.8377; 0.8719; 59.1 | 0.8354; 0.8696; 34.3 |
| pose, streptavidin | the same | 0.1669; 0.6475; 28.7 | 0.1829; 0.6551; 15.1 |
| class, bgal | shortlists holding the reference's class; aligned class the reference's; class averages' FRC 0.5 (A); program (s) | 93.5 %; 57.7 %; 19.40; 18.9 | 95.9 %; 52.6 %; 14.78; 13.8 |
| class, streptavidin | the same | 99.6 %; 26.5 %; 12.06; 27.2 | 97.9 %; 19.3 %; 11.78; 13.5 |

Under the key the class validation's teacher `solve2D` runs on the card too, so its class averages and its
reference are not the host run's, and the aligned class agrees with the reference less often, as Phase 2 found for
the alignment's near ties. These are one seed each; decision 12 judges three in Phase 5.

**Checks at the phase's exit** (`tools/p4_exit.sh`, `scratch/p4/exit.log`).
- Builds: Release with MLX, Debug with MLX and Release without MLX, each 0 warnings and its fast gate 15 of 15;
  the exit install is `keep/frozen/p4_e`.
- Suites on `p4_e` (`keep/runs/tests/p4x_*.log`): `unit_numerics` 2,742 assertions, `unit_project` 3,544,
  `unit_pftc_align2D3D` 9,797, `gpu_route` with `mlx=yes` 3,535 (151 more than Phase 3: the training),
  `lib_polar_matching` 1,919, all passing; `test=pose_student` and `test=class_student` at eight threads pass,
  without the key and with `mlx=yes` (`keep/runs/tests_p4/p4_{pose,class}_card_e.log`).
- Identity of the off state at one thread against the base (`keep/runs/idcmp_p4h_*`): `class_student` 139 same, 0
  differing; `cont_refine3D_1jxy` 281 same, 0 differing; `pose_student` 136 same and, as since Phase 1, the 11
  projects that differ in the `out` segment alone with the 9 `*_cands.bin` files the base does not write.
- `scripts/simple_check.py mlx_seam` exit 0; `scripts/mlx_cuda_text.py check` 49 kernels as expected (the device
  has no custom kernel); the library's `check_consumer.py` 0 findings on the device file;
  `align_fortran_decls.py --check` exit 0 on the fourteen touched Fortran files; `scripts/check_tree.sh` passed.

**Files changed in this phase** (beside the notes): `src/main/learn/simple_hhcnn_device.f90`,
`src/main/learn/mlx/simple_hhcnn_device_mlx.f90`, `src/main/learn/simple_hhcnn_device_tester.f90`,
`src/main/learn/simple_hhcnn.f90`, `simple_feature_volume.f90`, `simple_polar_student.f90`,
`simple_pose_student.f90`, `simple_class_student.f90`, `src/main/mlx/simple_gpu_traffic.f90`,
`src/main/strategies/parallelization/simple_strategy_student_common.f90`, `simple_strategy_pose_student.f90`,
`simple_strategy_class_student.f90`, and the two workflow tests
`src/main/commanders/test/simple_commanders_test_highlevel_pose.f90` and `..._class_student.f90` (its file-table
row now names this phase). `mlx/simple_gpu_budget.f90` and `resources/simple_resource_demand.f90` were not
touched: the network's holds are sized by the port's functions, and no plan lays out a student program, so no
role's demand has a reader yet. **Files other runs touch** (ruling R2): none in this phase.

**For Hans.** (1) A step's working set is bounded by the budget's work in flight (4 GiB at most), so a batch of 256
is differentiated in tiles of about fifty at bgal's shape; the budget's whole room would take the batch in one
piece on this machine and was not tried. (2) The `volume` student's taps on the card are 27 a symmetry operator,
ray and class: its training is refused, with the reason, when the gathered sections do not fit the work share
(a high point group with many classes), and `mlx=auto` then trains on the host. (3) The optimiser's moments live
on the card alone while a network trains there; the host's are not brought back, which nothing reads after a
training. (4) `learn_class_student` writes no bench record, so only the pose learner's record counts its trainings
on the card.

**Kept for Phase 5.** Frozen installs `keep/frozen/p4_a` (the blocks) and `p4_e` (the exit, the same sources);
runs `keep/runs/p4a_*` (logs, models, BENCH records, the validators' reports); tools `tools/p4_*.sh`,
`p4_learn_cmp.py`, `p4_wdiff.py`.

**Exit.** "The gradient acceptance": the table above with its planted faults, the step and the volume's update.
"Seed-1 smoke of both validators with `mlx=yes`": above, on bgal and streptavidin. "A step's and a training's time
by decision 13 at every width the set allows": above; every design passes 30 % on bgal and on TRPV1, so training
on the card stays.

### Phase 5, verification and the report (2026-12-26, done; stopped once on decision 12 and resumed under ruling R10)

Paths as in the earlier entries; `p5/` is `/Users/hael/agent_runs/students_card/scratch/p5/`. No source file under
`src/` or `scripts/` changed in this phase: the blocks ran from `keep/frozen/p4_e`, whose sources are the final
tree's, and the exit from `keep/frozen/p5_e`, frozen again from the tree. The report is
[students_on_card_report.md](students_on_card_report.md).

**The Pixi compiler.** A Pixi environment was made in a copy of the tree (`keep/src_pixi`, `pixi install --frozen`
from the repository's lock, its cache under the run's scratch; `~/src/SIMPLE` not touched): conda-forge gfortran
15.3.0 and clang 23.1.7. Release with the tests and MLX, configured by hand inside the environment
(`keep/tools/p5_pixi_build.sh`): 0 warnings, fast gate 15 of 15 (`keep/builds/pixi_on.logs/`). On that build
`test=gpu_route suite=network_device mlx=yes`: 287 of 287 (`keep/runs/tests_p5/p5_pixi_netdev.log`), so the loss
as an internal procedure handed to the library and the tester's submodule link and run under 15.3 on macOS. The
full tree was built, not single files.

**The three-seed card block** (ruling R6; `p5/queue.log`, runs `keep/runs/c5_*`, 24 runs, all exit 0, each after a
one-minute load of at most 3). Phase 0's validator commands at seeds 1 to 3 with `mlx=yes` and 24 threads, against
Phase 0's host block (`keep/runs/p0_ranges.md`); the card's measures by seed are in `keep/runs/p5_ranges.md`. A
cell is the three-seed mean; the host's range of three seeds is in brackets. The measures are after the alignment
(the committed pose of an unseen particle against the reference solution's).

| Set, student | Arm | Within 6 deg | Within 12 deg | Median (deg) | q90 (deg) | In-plane median (deg) | Shift median (A) | Map FSC 0.143 (A) | Held-out seeds recovered |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal `volume` | host (range) | 0.8358 (0.0034) | 0.8931 (0.0023) | 2.49 (0.00) | 13.7 (1.0) | 1.57 (0.02) | 0.86 (0.01) | 4.20 (0.06) | 1.00 (0.00) |
| | card | 0.8333 | 0.8891 | 2.52 | 15.3 | 1.57 | 0.86 | 4.25 | 1.00 |
| bgal `hhcnn` | host (range) | 0.8358 (0.0017) | 0.8920 (0.0051) | 2.49 (0.02) | 14.1 (1.8) | 1.55 (0.03) | 0.85 (0.01) | 4.18 (0.00) | 1.00 (0.00) |
| | card | 0.8333 | 0.8899 | 2.51 | 14.5 | 1.55 | 0.86 | 4.20 | 1.00 |
| bgal `radial` | host (range) | 0.8280 (0.0074) | 0.8846 (0.0068) | 2.50 (0.03) | 15.6 (2.5) | 1.56 (0.02) | 0.86 (0.02) | 4.28 (0.23) | 1.00 (0.00) |
| | card | 0.8276 | 0.8844 | 2.51 | 16.3 | 1.55 | 0.86 | 4.18 | 1.00 |
| strep `volume` | host (range) | 0.1664 (0.0011) | 0.4038 (0.0038) | 15.21 (0.49) | 57.3 (0.5) | 3.17 (0.06) | 2.06 (0.03) | 5.13 (2.24) | 0.00 (0.00) |
| | card | 0.1805 | 0.4109 | 15.39 | 56.2 | 3.83 | 1.92 | 4.85 | 0.00 |
| strep `hhcnn` | host (range) | 0.1624 (0.0044) | 0.3972 (0.0088) | 15.43 (0.16) | 56.4 (0.7) | 3.32 (0.23) | 2.06 (0.03) | 4.99 (1.95) | 0.00 (0.00) |
| | card | 0.1794 | 0.4077 | 15.44 | 56.0 | 3.92 | 1.94 | 4.94 | 0.00 |
| strep `radial` | host (range) | 0.1686 (0.0044) | 0.4128 (0.0027) | 14.95 (0.12) | 57.5 (0.3) | 3.24 (0.11) | 2.04 (0.03) | 6.34 (0.29) | 0.00 (0.00) |
| | card | 0.1785 | 0.4100 | 15.43 | 57.9 | 3.88 | 1.91 | 5.10 | 0.00 |

| Set | Arm | Given a shortlist (%) | Shortlists holding the reference's class (%) | Same, at the reference's shifts (%) | Aligned class = the reference's (%) | Class averages FRC 0.5 (A) | Route cost (ms a particle) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | host (range) | 59.4 (21.9) | 93.9 (3.5) | 90.1 (3.2) | 57.1 (6.4) | 17.72 (5.04) | 0.94 (0.10) |
| | card | 54.0 | 96.0 | 90.7 | 55.1 | 19.38 | 0.41 |
| strep | host (range) | 6.3 (3.5) | 98.1 (3.5) | 97.3 (2.2) | 23.5 (7.5) | 12.41 (0.82) | 0.34 (0.00) |
| | card | 7.3 | 97.2 | 95.0 | 18.8 | 12.70 | 0.11 |

The validators' own goals (decision 12's last sentence; `validate_class_student` alone prints goals): over the
three seeds the card meets 5 of 9 on bgal where the host meets 3, and 8 of 9 on streptavidin where the host meets
6; one goal is met on the host and not on the card, the shortlists at the reference's shifts on streptavidin at
seed 2 (93.6 % against a goal of 95).

The alignment after prediction in these runs: 0.06 to 0.08 ms a particle on bgal against the host's 3.0 to 5.3,
0.033 against 2.0 on streptavidin. Streptavidin's students seed nobody at 15 A on the host or on the card (Phase 0).

**Decision 12, as written and as corrected** (`keep/runs/p5_rule12.md`: both verdicts, measure by measure;
`keep/tools/p5_rule12.py`, `p5_rule12_r10.py`).

- *As written* (the card's mean not worse than the host's by more than the host's three-seed range): 12 measures
  outside, among them the median direction error and the in-plane median, the measures the decision names. The
  diagnosis below followed, and the phase **stopped** there (section 7), with the block, the diagnosis, the mode's
  read and the route as a tool measured and the exit not run.
- *Ruling R10, applied here for the first time* (2026-12-26): the tolerance as written measured the seeds' luck (a
  range of 0.0035 deg on a median, of 0.00 A on an FSC crossing). Corrected: a resolution measure of the
  validators is within when the card's mean is not worse than the host's by more than one FSC shell of the set
  at that resolution, or the host's range where that is larger, and only that can stop; every other measure
  outside the host's range is a finding with its diagnosis. The block was not rerun. One shell, from the box edge
  the validators' FSC files give (326.40 A on bgal, 137.22 A on streptavidin): 0.053 A at 4.2 A on bgal, 0.17 to
  0.28 A at 5 to 6.3 A on streptavidin, about 1 A at the class averages' 12 to 18 A.
- *The maps under R10: 8 of 8 within.* The six unseen maps against the teacher's and the two class-average rows.
  The only one outside the host's range is bgal `hhcnn`, 4.20 against 4.18 A (range 0.00): 0.02 A against a shell
  of 0.053 A, one seed of three a shell later. Streptavidin's three maps are better on the card (4.85, 4.94 and
  5.10 against 5.13, 4.99 and 6.34 A).
- *Findings under R10: 11 measures outside the host's range*, listed with their diagnosis in the report's section
  "Outside the host's range": bgal `volume` within 12 degrees (0.8891 against 0.8931), its median (2.516 against
  2.494 deg) and q90 (15.3 against 13.7 deg); bgal `hhcnn` within 6 degrees (0.8333 against 0.8358, range
  0.0017); streptavidin's in-plane median for all three students (3.83, 3.92, 3.88 against 3.17, 3.32, 3.24 deg);
  streptavidin `radial` within 12 degrees (0.4100 against 0.4128), its median (15.43 against 14.95 deg) and q90
  (57.9 against 57.5 deg); the class student's shortlists holding the reference's class at its shifts on
  streptavidin (95.0 against 97.3 %, range 2.2). On streptavidin the card is better within 6 degrees for all
  three students (0.179 to 0.181 against 0.162 to 0.169) and on the shift median (1.9 against 2.05 A).

**The diagnosis** (`p5/diag.log`, runs `keep/runs/c5d_*`; `keep/tools/p5_diag.sh`, `p1_pred_cmp.py`). Which step
under the key makes the difference: the students learned on the card, or the alignment on the matching device.
The block's card-learned students, `predict_poses` twice on the same model and particles, with the host's
alignment and with the device's, each against the reference poses. These runs judge quality, not time; another
session compiled on the machine meanwhile (loads of 3 to 11, in the runs' `.wait` files).

| Set, student | Seed | Host's alignment: within 6 / 12 deg, median | Device's alignment: within 6 / 12 deg, median |
| --- | --- | --- | --- |
| bgal `volume` | 1 | 0.8354 / 0.8901, 2.49 | 0.8354 / 0.8918, 2.51 |
| | 2 | 0.8343 / 0.8895, 2.49 | 0.8354 / 0.8907, 2.51 |
| | 3 | 0.8331 / 0.8867, 2.52 | 0.8309 / 0.8855, 2.54 |
| strep `radial` | 1 | 0.1675 / 0.4097, 15.21 | 0.1796 / 0.4086, 15.63 |
| | 2 | 0.1719 / 0.4102, 14.93 | 0.1779 / 0.4113, 15.32 |
| | 3 | 0.1658 / 0.4108, 15.09 | 0.1779 / 0.4102, 15.32 |

- *The students learned on the card, under the host's alignment*, are the host block's within its ranges on the
  6-degree share (bgal 0.8343 against 0.8358; streptavidin 0.1684 against 0.1686) and close on the median (bgal
  2.50 against 2.49; streptavidin 15.08 against 14.95, range 0.12). On bgal their 12-degree share is 0.4 points
  lower (0.8888 against 0.8931, range 0.0023), in every seed: the tail, which is also where the q90 moves. Streptavidin
  `radial`'s 12-degree share is theirs too (0.4102 under the host's alignment, 0.4100 under the device's, against
  the host block's 0.4128, range 0.0027).
- *The matching device's alignment* (in the tree since Phase 1) moves the error's distribution on the same
  students: the median by +0.02 deg on bgal and by about +0.35 deg on streptavidin in every seed, where it also
  puts one point more within 6 degrees; on streptavidin the committed direction differs between the two
  alignments by a median of 3.3 deg, on bgal 94 % of the particles get the same direction within 1 deg. The
  in-plane median on streptavidin (+0.6 deg for all three students) is the same alignment's.
- *Why.* The device searches a particle's poses over its list and refines pairs on the sampled grid; the host's
  alignment refines the in-plane angle and the shift continuously. That is Phase 1's design, not a fault the
  phase's files could mend, and R10 asks for no source change. What would mend it: a continuous in-plane and
  direction fit after the device's pair refinement. Not built.
- *Not diagnosed separately:* bgal `hhcnn`'s 6-degree share and the class student's shortlists at the reference's
  shifts on streptavidin (0.07 points beyond the host's range); only bgal `volume` and streptavidin `radial` were
  taken apart.

**The shortlist mode's read** (the shortlist plan's Phase 3; its Progress has the table by seed). bgal, the
`volume` student, three seeds, `refine3D_auto` from the teacher's map, 3 parts of 10 threads, `mlx=yes`. The floor
of the mode's mean corrected FSC in the band 4.29 to 3.75 A is 0.3126.

| Arm | Wall (s) | Iterations, s each | Corrected FSC 0.5 / 0.143 (A) | Band-mean FSC by seed (mean) | Within 6 / 12 deg | Within 12 deg, mirror-aware |
| --- | --- | --- | --- | --- | --- | --- |
| `geom` (Phase 0) | 29 to 30 | 4, 5.5 | 4.60 to 6.53 / 3.89 to 4.03 | 0.182, 0.220, 0.218 (0.207) | 0.66 to 0.75 / 0.75 to 0.82 | 0.89 |
| `state` (Phase 0) | 39 to 40 | 5, 5.0 | 4.29 / 3.75 | 0.3231, 0.3164, 0.3185 (0.3193) | 0.90 / 0.92 | 0.93 |
| `hhcnn` after a prediction without its alignment | 30 to 31 | 4, 5.7 to 5.9 | 4.35 / 3.75 | 0.2970, 0.2979, 0.3084 (0.3011) | 0.87 / 0.89 | 0.90 |
| `hhcnn` after a prediction with its alignment (card) | 29 to 30 | 4, 5.4 to 5.6 | 4.29 / 3.63 to 3.75 | 0.3159, 0.3241, 0.3242 (0.3214) | 0.90 / 0.92 | 0.92 |

The mode as the tree has it, after `predict_poses` with its alignment, passes the floor in every seed. The arm
the shortlist plan asked for, without that alignment, is below it, and its pass (3.1 to 3.4 ms a particle) is not
cheaper than the alignment (2.7 ms on the host, 0.06 ms on the card). That is the read's answer, keep the
alignment inside `predict_poses`, and not a stop: the shortlist plan's stop list has no such item, and R10's
"floor for the mode's read stands" is met by the mode that is in the tree. 63 to 77 % of bgal's unseen particles
have no shortlist (the student's dense route) and take every reference in the mode.

**The route as a tool** (`p5/queue.log`, runs `keep/runs/c5t_*`; `mlx=yes`, 24 threads, seed 1; loads 2.6 to 3.0).
A `volume` student learned on a sample (the validator, stopped before its prediction), the rest predicted by
`predict_poses` without a map, then from the predicted particles and the teacher's map one pass of
`refine3D refine=prob_neigh cont_view=lm prob_neigh_mode=hhcnn objfun=euclid maxits=1` and one of `refine=prob`.

| Set | Learned / predicted | Teacher's rows (s; ms a particle) | Training (s; ms a row) | Prediction (s; ms a particle) | `hhcnn` pass with the view solve (s; ms a particle) | Dense `prob` pass (s; ms a particle) | Corrected FSC 0.5 / 0.143 (A), `hhcnn` | Same, `prob` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | 1,000 / 1,756 | 0.04; 0.04 | 3.1 (width 16) + 6.2 (width 32); 10.3 (900 rows) | 0.77; 0.44 | 5.9; 3.4 | 5.8; 3.3 | 7.59 / 4.35 | 7.77 / 4.41 |
| TRPV1 | 12,000 (10,800 rows) / 23,504 | 0.35; 0.03 | 47.2 (width 16); 4.4 | 2.22; 0.095 | 20.4; 0.87 | 22.6; 0.96 | 5.76 / 4.09 | 4.51 / 4.04 |

A pass's time is the program's whole execution. One pass from the teacher's map, one seed, one run a cell: on
these two sets the shortlist pass and the dense pass on the card cost the same, and the maps are the same at
0.143; at 0.5 TRPV1's dense pass is ahead (4.51 against 5.76 A).

**The docs, the policies, the generated pages.**
- `AI_notes/policies/mlx_backend_policy.md`: ruling R8's sentence on the library's products (section 3: the
  students' network is the one device built on them, with its tester's bounds), the students under the key
  (section 3), the seam's exception as the check has it (section 4), the test row of `test=gpu_route`'s suite
  `network device` (section 6). `test_environment_policy.md`: the suite's name in the `platform` row.
- `docs/algorithms/pose_student.md` and `class_student.md`: a section "On the GPU" each, for a user: what the
  key moves, what stays on the host, what it gains, and for the pose student the shortlist mode.
- `docs/reference/programs/`: `scripts/command_reference.py --registry <build>/production/simple_ui.json`: 169
  programs, 0 files changed, `--check` exit 0 (the pages followed their descriptors in Phases 1 and 2).
  `AI_notes/specification/fortran-indexes/`: `perl scripts/tools/gen_fortran_indexes.pl --root src --out
  AI_notes/specification/fortran-indexes`.
- The shortlist plan's Phase 3 Progress and status; the verdict in
  [future directions](../planned/polar_student_future_directions.md), section 5 (its file-table row added first, ruling R4);
  the students' row of the [GPU status page](../planned/gpu_port_status.md); the two rows of `AI_notes/notes/README.md`.

**The exit on the final tree** (`p5/exit.log`; `keep/tools/p5_exit.sh`; R1's probe printed `students_card` alone
before it).
- Builds from the tree's copy: Release with MLX, Debug with MLX and Release without MLX, each 0 warnings and its
  fast gate 15 of 15 (gfortran 16.2); the exit install is `keep/frozen/p5_e`. With the Pixi build above that is
  four builds of the final sources.
- Suites on `p5_e` (`keep/runs/tests/p5x_*.log`): `unit_project` 3,544 assertions, `unit_numerics` 2,742,
  `unit_pftc_align2D3D` 9,797, `gpu_route` with `mlx=yes` 3,535, `lib_polar_matching` 1,919, all passing;
  `test=pose_student` and `test=class_student` at eight threads pass, without the key and with `mlx=yes`
  (`keep/runs/tests_p5/p5_{pose,class}_card_e.log`).
- Identity of the off state at one thread against the base (`keep/runs/idcmp_p5i_*`): `class_student` 139 same, 0
  differing; `cont_refine3D_1jxy` 281 same, 0 differing; `pose_student` 136 same and, as since Phase 1, the 11
  projects that differ in the `out` segment alone (no other segment: `projects_by_segment.txt`) with the 9
  `*_cands.bin` files the base does not write; the list of findings is Phase 4's line for line.
- `scripts/mlx_cuda_text.py check`: 49 kernels, all as expected (the front end's text check; nothing ran on a
  CUDA device). `scripts/simple_check.py mlx_seam` exit 0; the library's `check_consumer.py` 0 findings on the
  network's device file; `align_fortran_decls.py --check` exit 0 on the run's 36 touched Fortran files;
  `scripts/check_tree.sh` passed on the tree as handed over.

**Files changed in this phase:** the two policies, the two pages for people, the regenerated indexes, and the
notes (`students_on_card.md`, `students_on_card_report.md` new, `pose_shortlist_neighbourhood.md`,
`polar_student_future_directions.md`, `gpu_port_status.md`, `README.md`). **Files other runs touch** (ruling R2):
none in this phase; the run's whole list is in the report.

**Not verified.** CUDA and Linux (the kernels' CUDA texts pass the text check; no device run, no Linux build);
the six programs in parts on a cluster (parts ran on this machine only); the quality block on a third set
(TRPV1 has timings and the route as a tool, no three-seed block).

**Exit.** "The three-seed card block on the final tree": above, with decision 12 as written (missed, the stop)
and as corrected by R10 (every map within; 11 findings). "The route as a tool": above. "The three builds and every
gate once more; the CUDA texts": above. "The docs and policies": above. "The report": `students_on_card_report.md`
beside this plan.
