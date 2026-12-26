# The pose student's shortlist as a neighbourhood of the 3D search (`prob_neigh_mode=hhcnn`)

Status, 2026-12-25: planned, no code written. Decisions 1 and 2 are Hans's; 3 to 11 are proposed and not yet ruled.
Base: `aba3dc8bb`; check it and the premises of section 1 again before starting. Supersedes: none. Depends on: the
view solve on the card (`3a1a91f19`, `5a218c85d`; validated: yes). Background:
[future directions](polar_student_future_directions.md), section 5.

## 1. Why

The pose student gives each unseen particle a shortlist of at most 64 mirror pairs of directions. Today
`predict_poses` aligns the particle over that list itself, with the polar shift map on the host, at 3.2 to 5.0 ms a
particle (measured; `docs/algorithms/pose_student.md`). That alignment is the route's main cost. The 3D search
already scores references and solves views on the card. Read on the base:

- `predict_poses` writes a cone radius, a confidence and a route per particle. The shortlist's members exist only in
  memory (`student_pred%cone`).
- `prob_neigh_mode=geom` under `cont_view=lm` scores nothing. It draws one seed uniformly among the bank's directions
  inside the cone and its mirror, and solves from it.
- `prob_neigh_mode=state` scores every reference of the bank on the card and solves from the best.
- The student's grid and the search's bank are both `build_refspiral` of the point group: with the same `nspace`
  (1,000 by default in both) a direction has the same index in both.

So the mode is `state`'s pass with the rows cut to the shortlist. Nothing new is computed.

## 2. Contract

- **Off state.** With any other `prob_neigh_mode`, and in every program that does not accept the mode, the outputs
  are the base's byte for byte at one thread. The only new lines that run are the value checks.
- **The mode changes membership, nothing else.** A seeded particle's rows are its shortlisted directions and their
  mirror partners. Scores, keyed draws, the shift search, the view solve and the insertion are `state`'s, unchanged.
- **`mlx=no` is the reference.** The host route and the card route of the mode agree as closely as `state`'s do in
  its own tests. A difference beyond that is a defect of the card route.
- **The record is tied to the particles.** It carries the particle-layout digest, the row count, `nspace` and the
  point group. A record that does not match stops the run.
- **`predict_poses` keeps its outputs.** The record is added; the particle's slots and the prediction table do not
  change.

## 3. Decisions and rulings

1. (2026-12-25, Hans) A mode of the 3D neighbourhood search whose neighbourhood is the student's shortlist, with
   `cont_view=lm`, named `prob_neigh_mode=hhcnn`.
2. (2026-12-25, Hans) Plan first; no code until this plan is read.
3. (proposed) *Seeds are scored by the image.* The shortlisted references are scored as `state` scores the bank,
   and the solve starts from the best. The network cannot tell a pair's mirror views apart, and a solve started at
   the wrong one has no way back. The alternative, a draw by the network's mass with the mirror at even odds, is
   not built.
4. (proposed) *The record extends `class_candidates`.* Same file layout and refusals, registered under its own image
   kind, holding direction indices of the grid (both members of each pair, at most 128), `nspace` and the point
   group. No masses: decision 3 does not need them. No second type.
5. (proposed) *One grid.* The search's `nspace` is the record's. It is taken from the record when not given and
   refused when given and different. No mapping between grids.
6. (proposed) *A particle without a shortlist* (the student's dense route, or not predicted) takes every reference,
   as in `state`.
7. (proposed) *A missing or stale record stops the run* when the mode is asked for. The 2D table falls back in
   silence; a mode named on the command line must not.
8. (proposed) *The shortlist holds in every iteration*, not only the first. The view solve moves a pose off its
   seed, so the list does not confine the result to the grid.
9. (proposed) *Programs.* `refine3D` and `refine3D_auto` accept the mode. `solve3D`, `refine3D_states` and the
   add-on keep refusing it.
10. (proposed) *In `refine3D_auto` the mode starts as `geom` does*: from the map the project or `vol1` names, with
    its halves on disk. The unseen particles are aligned to the solution they extend.
11. (proposed) *The mode is Developer-level* until read on real data: its help text says so.

Defaults taken without a question: the name `hhcnn` as given, although `student_arch` has a value of the same name
and the mode serves all three architectures (`student` would avoid the clash); the image kind `pose_candidates`.

## 4. Not in this plan

- Removing the alignment inside `predict_poses`. Phase 3 says whether it should go; that is a change of its own.
- The class student and the 2D search, which already have this route.
- Training, the architectures, the shortlist's length and its calibration.
- The student inside `solve3D` (future directions, section 8).
- A default: nothing here becomes one.
- No new command-line key. The mode is a value of an existing key.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | measurement, no source change | the reads below, written to Progress |
| 1 | identical for every program's results; one file added by `predict_poses` | static gate, fast gate, `unit_project`, `test=pose_student` unchanged |
| 2 | result-changing only under the new mode | identity at one thread on two builds for the other modes; `unit_project`, `unit_pftc_align2D3D`, `lib_polar_matching`; `test=pose_student` with the new case |
| 3 | measurement | the acceptance of section 6 |

## 6. Acceptance

Frozen before Phase 3 runs. Tags: measured, guessed.

- **Identity** (Phase 2): `test=identity` on `cont_refine3D_1jxy` and `pose_student`, base build against candidate
  build, one thread, without the new case. No exclusions.
- **Quality** (Phase 3): the mode's mean FSC, over the shells between the `state` arm's 0.5 and 0.143 crossings, is
  not below `state`'s by more than the range of `state`'s own three seeds (measured in Phase 0). The band is frozen
  from Phase 0's first run.
- **Speed** (Phase 3): the first pass over the unseen particles costs at least 30 % less per particle than the
  alignment inside `predict_poses` at the same layout (the rule for a second code path; the 3.2 to 5.0 ms is measured
  on the host, the mode's time is not measured).
- **Reported, not gated:** the fraction of unseen particles within 12 degrees of the reference pose, mirror-aware,
  for each arm; the share of particles on the dense route; time per iteration.
- **What the data can show.** bgal has 5,513 particles in D2. Three seeds there separated a difference of 0.005
  in mean FSC (future directions, section 4). A second set is needed before anything is called general.

## 7. Common rules and stop conditions

No new parameter; no floor or tolerance relaxed; a file outside the table gets a row before its edit. Code comments
are self-contained. The static gate before every hand-over; Fortran formatted with the repository's formatter. Build
with the tests on the Pixi compiler before a commit is proposed. Nothing is committed without Hans's word.

Stop and report when: a direction's index differs between the student's grid and the bank at equal `nspace`; the
card's fill cannot take a membership rule without changing `state`'s or `geom`'s results; the mode needs a key or a
slot in the particle record; decision 3's scores do not separate mirror views on real data.

No ruling waives the identity of the other modes or the `mlx=no` comparison.

## 8. Phases

- **Phase 0, baseline.** Build the base with tests; fast gate; `test=pose_student` twice. On bgal, and on a second
  set if one on the Mac has a refined project: `validate_pose_student`, then `refine3D_auto` from the unseen half
  with `prob_neigh_mode=geom` and with `state`, three seeds each, `mlx=yes`. Read the FSC, the time and the
  agreement. Check the premise of decision 5 by comparing the two grids' directions in a unit test.
  Exit: the reads in Progress, the band frozen, the grid test passing.
- **Phase 1, the record.** `class_candidates` takes the image kind and the grid's size; `predict_poses` publishes
  the shortlist, its parts write range files and the master merges them.
  Exit: round trip and each refusal (digest, row count, `nspace`, point group) in the record's tester, each shown to
  fail on a planted fault; `test=pose_student` results unchanged; the record of a two-part run equals the
  shared-memory one byte for byte.
- **Phase 2, the mode.** The value in the parameter checks, the two commanders and the descriptor; the membership
  rule in the host fill and the card fill; the seeds of the view solve from the scored members. A case in
  `test=pose_student`; a case in the table's tester for the membership, the dense-route particle and the stop on a
  stale record. The generated reference pages; one paragraph in `docs/algorithms/pose_student.md`.
  Exit: section 5's gates; `mlx=no` against `mlx=yes` on the new case within `state`'s bound; the gate on dell
  (Linux, CUDA).
- **Phase 3, the read.** The third arm beside Phase 0's two, same seeds and layout, with `predict_poses` run without
  its own alignment. Section 6 decides. Write the verdict into future directions, section 5, and the row of the GPU
  status page.
  Exit: the table of three arms in Progress, and a recommendation on the alignment inside `predict_poses`.

### File table

| File | What | Phases |
| --- | --- | --- |
| `src/main/project/simple_class_candidates.f90`, its tester | the record's image kind, grid size, refusals | 1 |
| `src/main/strategies/parallelization/simple_strategy_pose_student.f90` | publishing the shortlist | 1 |
| `src/main/params/simple_parameters_phases.f90`, `simple_parameters.f90` | the value, `nspace` from the record | 2 |
| `src/main/commanders/simple/simple_commanders_refine3D.f90` | the value and the start in `refine3D_auto` | 2 |
| `src/main/ui/simple/simple_ui_refine3D.f90` | the choice and its help | 2 |
| `src/main/strategies/search/probabilistic/simple_eul_prob_tab_neigh.f90`, `simple_eul_prob_tab_tester.f90` | the membership rule on both routes, the seeds | 2 |
| `src/main/strategies/search/simple_strategy3D_matcher_setup.f90`, `src/main/strategies/parallelization/simple_refine3D_strategy.f90` | where they branch on the mode, if needed | 2 |
| `src/main/commanders/test/simple_commanders_test_highlevel_pose.f90` | the workflow test's cases | 1, 2 |
| `docs/algorithms/pose_student.md`, `docs/reference/programs/` (generated) | the page and the reference | 2 |
| `AI_notes/notes/planned/polar_student_future_directions.md`, `gpu_port_status.md` | the verdict | 3 |

## Progress

(one entry per phase, written by the run)
