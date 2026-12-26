# The pose student's shortlist as a neighbourhood of the 3D search (`prob_neigh_mode=hhcnn`)

Status, 2026-12-26: Phases 0 to 3 carried out by the run `students_card` (Progress), uncommitted in its tree. The read:
the mode is a sufficient neighbourhood after `predict_poses`' own alignment and does not replace that alignment.
Decisions 1 and 2 are Hans's; 3 to 11 are proposed, taken by the run as proposed (its ruling R9) and not yet ruled.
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

### Phase 0, baseline (2026-12-25 and 26, done; inside Phase 0 of the run `students_card`)

Carried out by the run of [the students on the card](students_on_card.md), whose Progress holds the base, the
machine, the builds and the sets. Paths that start with `keep/` are under
`/Users/hael/agent_runs/students_card/scratch/keep/`. Base `944c60326` (master's `aba3dc8bb` with the notes),
mlx-fortran `bb8a7ce`, the M5 Ultra.

**The base.** Built with tests three ways (Release and Debug with MLX, Release without), fast gate 15 of 15 each.
`test=pose_student` passed three times: twice at one thread on the base's code (the identity pair of the other
plan's Progress, 147 s each, the same bytes over 147 declared files) and once at eight threads on the tree with the
grid test.

**The premises of section 1, read again.** They hold. `predict_poses` keeps its shortlist in memory only. `geom`
under `cont_view=lm` scores nothing, `state` scores every reference on the card. The grids: see the test below.
One thing the section does not say: a list per particle reaches the matching device as a mask on the draw
(`simple_eul_prob_fill_flow.f90:201-205`, `pftc/mlx/simple_pftc_match_device_mlx.f90:345-346`), and the device's
row sums still run over every loaded reference (`:1421-1423`). The mode saves the screen and the fits of the
references outside the shortlist, not their rows.

**The grid test** (decision 5's premise). `test_grid_is_search_bank` in
`src/main/learn/simple_pose_student_tester.f90` (suite `pose student` of `unit_numerics`): at c1, c4 and d2, at 100
and at 1,000 directions, the student's grid holds the Euler triplet, bit for bit, and the mirror partner of a
direction space made as the builder makes the search's bank (`build_refspiral` of the point group) at every index;
a bank two directions larger differs at most indices. The test builds its bank as `builder%build_eulspace` does and
does not call the builder: a change there alone would not fail it. It passes on the three builds; with one grid direction moved
by half a degree in a copy of the tree it fails 6 of the suite's 213 checks
(`keep/runs/tests/p0_plant_grid_pose_student.log`). It is the one source change of the phase: section 5's row
"no source change" and this phase's "in a unit test" disagree, and the test was taken.

**The two arms on bgal.** `validate_pose_student projfile_ref=` (1,000 training particles, 1,756 unseen, the volume
student, the host, 24 threads) at seeds 1 to 3, then from each validation's `predict/unseen_particles.simple`:
`simple_exec prg=refine3D_auto projfile=<copy> prob_neigh_mode=<geom|state> vol1=<the validation's teacher map>
mskdiam=180 pgrp=d2 nparts=3 nthr=10 mlx=yes`. Without `vol1` the `geom` start is refused ("reference ordered
particle lineage differs from the source project": the project's map is the training half's); with it both modes
start from the teacher's map and its halves, which is decision 10. `state` then runs its registration pass
(exhaustive, at the 0.143 band) before its iterations. Each run after a one-minute load of at most 3
(`keep/runs/r3d_bgal_<mode>_s<seed>`, table `keep/runs/p0_r3d_arms.md`):

| Arm | Seed | Wall (s) | Iterations, s each | Corrected FSC 0.5 / 0.143 (A) | Mean corrected FSC in the band | Direction within 6 / 12 deg of the reference | Within 12 deg, mirror-aware |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `geom` | 1 | 30.1 | 4, 5.6 | 6.53 / 4.03 | 0.182 | 0.660 / 0.751 | 0.887 |
| `geom` | 2 | 29.4 | 4, 5.5 | 4.60 / 3.89 | 0.220 | 0.746 / 0.818 | 0.890 |
| `geom` | 3 | 29.5 | 4, 5.5 | 4.60 / 3.89 | 0.218 | 0.729 / 0.815 | 0.895 |
| `state` | 1 | 39.8 | 5, 5.1 | 4.29 / 3.75 | 0.323 | 0.902 / 0.923 | 0.928 |
| `state` | 2 | 39.6 | 5, 5.0 | 4.29 / 3.75 | 0.316 | 0.904 / 0.925 | 0.929 |
| `state` | 3 | 39.4 | 5, 5.0 | 4.29 / 3.75 | 0.319 | 0.903 / 0.923 | 0.928 |

The reference poses are the full `solve3D` solution's of the same particles (`keep/runs/prep_bgal`); a direction
is folded over D2, and "mirror-aware" also folds the mirror partner. `geom` leaves 7 to 14 % of the particles at
the mirror of their reference direction (0.75 to 0.82 against 0.89 mirror-aware), which is what decision 3 expects
of a solve started at the wrong member of a pair.

**Frozen for Phase 3's read** (section 6). The band: the shells from 4.29 to 3.75 A, the 0.5 and 0.143 crossings of
the corrected FSC of `state`'s first run. `state`'s mean FSC there: 0.3193, range 0.0067 over its three seeds: the mode
passes when its mean is not below 0.3126. The alignment inside `predict_poses`, which the speed rule compares with:
2.7 ms a particle with the volume student on bgal at 24 threads (5.6 with hhcnn, 3.8 with radial), 2.0 on
streptavidin, 3.4 on TRPV1; an iteration of `state` or `geom` is 5.0 to 5.6 s for the 1,756 particles at 3 parts of 10
threads, 2.8 to 3.2 ms a particle and iteration.

**A second set.** Streptavidin and TRPV1 hold a 3D solution too (`keep/runs/prep_strep`, `prep_trpv1`); the two arms
were run on bgal only, as the phase is written. On streptavidin the pose student seeds nobody at 15 A (the other
plan's Progress), so a second set for this mode is TRPV1.

**Exit.** The reads: above. The band: frozen. The grid test: passing, and failing on its planted fault.

### Phases 1 and 2, the record and the mode (2026-12-26, done; inside Phase 1 of the run `students_card`)

Decisions 3 to 11 were taken as proposed (ruling R9 of the run). The run's own entry
([the students on the card](students_on_card.md), Phase 1) holds the gates, the identity of the off state, the
builds and what the card's alignment inside `predict_poses` became. Paths that start with `keep/` are under
`/Users/hael/agent_runs/students_card/scratch/keep/`.

**The record** (Phase 1; decision 4). `class_candidates` has a second kind, chosen by an optional point group in
`publish`, `write_part`, `publish_parts` and `new`: image kind `pose_candidates`, magics `POSCAND1` and `POSCANDP`,
the header's class count is `nspace`, and eight characters of point group follow the header. Refusals: the layout
digest, the row count, `nspace` and the point group give `CANDS_STALE`. `grid_of` reads the registered record's
`nspace` and point group from the header alone. The class kind's bytes are unchanged (`class_student` identical
to the base).

- *Reading of decision 4.* It asks for "the same file layout" and for both members of each pair, at most 128. The
  class layout counts a row's candidates in one signed byte, which holds 127. The pose kind keeps the arrays' types:
  a row counts its mirror pairs (at most 64) and `cands` holds two entries a pair, the cone's direction then its
  mirror partner, in descending mass. `get_cands` returns the entries, `get_cap` their largest number.
- `predict_poses` publishes `<fname base>_cands.bin` from each prediction's cone (`ncone` pairs and the route), with
  or without `vol1`; its parts write range files and the master merges and deletes them. The particle's slots and
  the prediction table are unchanged.
- The digest holds the project's name: a copy of the predicted project under another name is refused as stale, as
  the class candidates are. (The run's own tool renamed its copies and met this; `tools/run_from.sh` keeps the name.)

**The mode** (Phase 2).

- *Parameters* (`simple_parameters_phases.f90`). `hhcnn` is a value of `prob_neigh_mode`; in `refine3D` and
  `refine3D_auto` it requires `refine=prob_neigh` and `cont_view=lm` (decision 1 names the view solve; the reading
  taken is that the mode exists only under it). Another program that inherits the key ignores it, as it ignores
  `cont_view`. `refine3D_states` refuses any given `prob_neigh_mode` as before. `solve3D` did not: its stages set
  their own modes, so the key alone ran a plain `solve3D` to its end (found by hand). `exec_solve3D`, which is the
  add-on's route too, now stops on the mode at its start (decision 9).
- *Commanders* (`simple_commanders_refine3D.f90`). `adopt_shortlist_grid`, before the parameters are made: `nspace`
  is set from the record when the command line gives none and refused when it gives another (decision 5); a given
  `pgrp` that differs is refused; a project without a readable record stops there, before any part starts
  (decision 7). In `refine3D_auto` the mode is local, as `geom` is (decision 10).
- *The table* (`simple_eul_prob_tab_neigh.f90`). `new_neigh_pipeline` opens the record for the table's particles,
  grid and point group and stops unless it opens. Membership is one rule on both routes: a seeded particle (route
  1 with pairs) is scored on its shortlisted directions in every active state, any other particle on every
  reference (decision 6). On the card the rule is the mask the cone mode already hands the matching device; on the
  host a representative outside the shortlist is no peak, and the previous direction's cell enters the pool only
  as a member. Everything else is `state`'s code: the draws, the refinement, the seeds of the view solve among the
  refined candidates, the assignment.
- *Reading: the centring at a run's first iteration.* `state` restarts the centring unless `keep_centring=yes`;
  `geom` always keeps it. The mode follows `state` ("membership, nothing else"), so the first pass of a
  `refine3D_auto` run searches every particle's shifts over the disk whether or not `predict_poses` aligned it.
- *Descriptors.* The choice and its help in `refine3D` and `refine3D_auto`, marked developer level (decision 11);
  the three generated reference pages follow. The paragraph in `docs/algorithms/pose_student.md` is the run's
  Phase 5, where its file table has the pages for people.

**One pass first** (the run's note: the same particles through `state` and `hhcnn` on the host and on the card,
before any whole run). bgal, the 1,756 unseen particles of a validation at seed 1 (798 seeded, 14 pairs a seeded
particle on average, at most 27), one `refine3D` iteration with `cont_view=lm` against the teacher's map, 24
threads, seed 1 (`tools/p1_onepass.sh`; runs `keep/runs/p1_pass1_*`, tables `keep/runs/p1_pass1_cmp.md`,
`p1_pass1_shortlist.txt`):

| | Host | Card |
| --- | --- | --- |
| Particles without a shortlist (958): `hhcnn` pose the same as `state`'s, as printed | 958 | 958 |
| Seeded particles (798): the same as `state`'s | 793 | 792 |
| Seeded particles farther than the view solve's reach (18.2 deg) from their shortlist: `state` / `hhcnn` | 1 / 0 | 1 / 0 |
| Within 12 deg of the reference, all particles: `state` / `hhcnn` | 0.9112 / 0.9106 | 0.9146 / 0.9134 |

Host against card, the direction within one degree: `state` 0.9937 of the seeded and 0.8695 of the others, `hhcnn`
0.9925 and 0.8695. The two routes of the mode agree as `state`'s do, which is the contract. The rows where the mode
differs from `state` are those where a seed of `state` lay outside the shortlist.

**Tests, each with a planted fault shown to fail** (plants in the build copy, logs `scratch/p1_plant_*.log` of the
run).

- The record's tester (`simple_class_candidates_tester.f90`, `unit_project suite=class_candidates`, 35 checks): the
  pose kind beside the class kind in one project, the pairs read back with both members, the grid from the header,
  the parts' merge byte for byte, and each refusal. Digest check removed: 3 fail. Row count: 1. `nspace`: 3. Point
  group: 1.
- `test=pose_student`: the record of the two-part master equals the shared-memory record byte for byte
  (`master_shortlists_as_shared_memory`); `check_shortlist_search`, one `refine3D` iteration with `state` and one
  with `hhcnn` under the view solve from the predicted records: a row without a shortlist is searched as `state`
  searches it, bit for bit; every seeded row ends within the view solve's reach (two tilts of two grid spacings)
  of a shortlisted direction. On the fixture 77 of 1,000 rows are seeded. Passes at eight threads with and without
  `mlx=yes`.
- The table's membership on the production pipeline: `test_view_shortlist` in
  `pftc/simple_polarft_cont_calc_tester.f90` (`unit_pftc_align2D3D suite=continuous_in-plane`), three states: every
  view seed of a seeded particle is in its shortlist where `state` seeds it at the planted direction outside it;
  a dense-route and an unpredicted particle are seeded as in `state`; the table stops on a record of another point
  group and opens on its own (forked children). Peaks not masked: 2 fail. The previous direction always pooled: 2
  fail. The stop removed: 1 fails. The plan names the table's tester for this case; that tester runs no fill with
  calculators, this one does, so the case is here (a row in the run's file table). It runs the host route; the
  card's mask is covered at the device (the existing `norow` cases), by the one pass above and by
  `test=pose_student mlx=yes`.
- Not built: reporting the scored share in the particle's `frac` slot as an exact observable. The 3D convergence
  reads `frac`, so it would change when a run stops.

**Seed-1 smoke of the mode against `state`** (the run's exit item; section 6's read on three seeds is Phase 3 of
this plan). bgal, `refine3D_auto` from the predicted unseen particles with the published record,
`vol1=<the teacher's map> mskdiam=180 pgrp=d2 nparts=3 nthr=10 mlx=yes`, the layout of Phase 0's arms, both from one
frozen install in turn (`keep/runs/p1_r3d_bgal_<mode>_s1`, table `keep/runs/p1_r3d_arms.md`; the band is Phase 0's):

| Arm | Wall (s) | Iterations, s each | Corrected FSC 0.5 / 0.143 (A) | Mean corrected FSC in the band | Direction within 6 / 12 deg of the reference | Within 12 deg, mirror-aware |
| --- | --- | --- | --- | --- | --- | --- |
| `state` | 39.6 | 5, 5.1 | 4.29 / 3.75 | 0.3231 | 0.902 / 0.923 | 0.928 |
| `hhcnn` | 28.6 | 4, 5.3 | 4.29 / 3.71 | 0.3264 | 0.904 / 0.919 | 0.921 |

The mode's mean FSC in the band is above `state`'s at this seed (the rule of section 6 asks for 0.3126 or more).
It is shorter because it starts as `geom` does, without `state`'s registration pass, not because an iteration is
cheaper: an iteration costs what `state`'s costs here. The record stays registered through a distributed run's
iterations. These particles were aligned by `predict_poses` first; the arm without that alignment, the speed rule
of section 6 and the three seeds are Phase 3.

**Exit of Phase 1.** Round trip and each refusal in the record's tester, each failing on its plant: above.
`test=pose_student` results unchanged: the identity run differs from the base's only by the published files and
their entry in the projects' `out` segment (the run's entry). The two-part record equals the shared-memory one byte
for byte: the test's check, and on bgal a two-part card run against the shared-memory card run.
**Exit of Phase 2.** Section 5's gates: the run's entry (identity of `cont_refine3D_1jxy` and of `pose_student`
without the new case, the suites). `mlx=no` against `mlx=yes` on the new case: both pass; on bgal the two routes of
the mode agree as `state`'s do. **Not done: the gate on dell (Linux, CUDA).** The run is the M5's; no kernel was
added or changed, and the CUDA texts check as before, but nothing of the mode has run on Linux.

### Phase 3, the read (2026-12-26, done; inside Phase 5 of the run `students_card`)

Paths as above: `keep/` is `/Users/hael/agent_runs/students_card/scratch/keep/`. The install is the run's frozen
`keep/frozen/p4_e` (the final tree's sources); every run waited for a one-minute load of at most 3 and has its load
in its `run_info.txt`. The layout, the seeds, the teacher's map as `vol1` and the band are Phase 0's.

**The arms.** Two arms of the mode were run, because the first answered the plan's question and left the mode as
the tree has it unread:

- *`hhcnn`, prediction alone* (the arm this phase names): the validations of Phase 0 stopped before prediction,
  `predict_poses` run on the unseen particles without a map, so that it predicts, publishes the record and aligns
  nothing, then `refine3D_auto prob_neigh_mode=hhcnn` (`keep/runs/c5m_{start,pred,r3d}_bgal_s<seed>`, log
  `scratch/p5/queue.log`).
- *`hhcnn`, after the alignment*: `refine3D_auto prob_neigh_mode=hhcnn` from the unseen particles of the run's
  three-seed validations under `mlx=yes`, which `predict_poses` aligned on the card first
  (`keep/runs/c5n_r3d_bgal_s<seed>`, log `scratch/p5/mode2.log`). This is Phase 1's seed-1 smoke on three seeds.

| Arm | Seed | Wall (s) | Iterations, s each | Corrected FSC 0.5 / 0.143 (A) | Mean corrected FSC in the band | Direction within 6 / 12 deg of the reference | Within 12 deg, mirror-aware | Median error (deg) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `geom` (Phase 0) | 1, 2, 3 | 30.1, 29.4, 29.5 | 4, 5.5 to 5.6 | 6.53 / 4.03, 4.60 / 3.89, 4.60 / 3.89 | 0.182, 0.220, 0.218 | 0.660 to 0.746 / 0.751 to 0.818 | 0.887 to 0.895 | |
| `state` (Phase 0) | 1, 2, 3 | 39.8, 39.6, 39.4 | 5, 5.0 to 5.1 | 4.29 / 3.75 | 0.3231, 0.3164, 0.3185 | 0.902 to 0.904 / 0.923 to 0.925 | 0.928 to 0.929 | 0.40 to 0.42 |
| `hhcnn`, prediction alone | 1 | 30.1 | 4, 5.66 | 4.35 / 3.75 | 0.2970 | 0.8707 / 0.8958 | 0.9032 | 0.44 |
| | 2 | 30.8 | 4, 5.76 | 4.35 / 3.75 | 0.2979 | 0.8719 / 0.8929 | 0.9003 | 0.42 |
| | 3 | 31.3 | 4, 5.93 | 4.35 / 3.75 | 0.3084 | 0.8719 / 0.8924 | 0.8992 | 0.43 |
| `hhcnn`, after the alignment | 1 | 29.9 | 4, 5.57 | 4.29 / 3.63 | 0.3159 | 0.8981 / 0.9129 | 0.9151 | 0.39 |
| | 2 | 28.9 | 4, 5.37 | 4.29 / 3.71 | 0.3241 | 0.9066 / 0.9186 | 0.9226 | 0.39 |
| | 3 | 29.7 | 4, 5.48 | 4.29 / 3.75 | 0.3242 | 0.8992 / 0.9163 | 0.9186 | 0.40 |

Read by `keep/tools/r3d_read.py` (the band from `r3d_bgal_state_s1`), as in Phases 0 and 1.

**Section 6 decides.**

- *Quality.* The floor is 0.3126 (`state`'s 0.3193 less its range 0.0067). Prediction alone: mean 0.3011, every
  seed below the floor: **missed**. After the alignment: mean 0.3214, every seed above: **passed**.
- *Speed.* The mode's first pass over the 1,756 unseen particles takes 5.4 to 5.9 s at 3 parts of 10 threads, 3.1
  to 3.4 ms a particle. The alignment inside `predict_poses` takes 2.7 ms a particle on the host at 24 threads
  (Phase 0) and 0.06 ms on the card (the run's Phase 1): the pass is not 30 % cheaper than either: **missed**.
- *Reported, not gated.* Within 12 degrees, mirror-aware: the table. The share of particles on the dense route
  (no shortlist: the cone over the cap or the bound, or the confidence under the threshold; decision 6 gives them
  every reference): 0.63, 0.77 and 0.63 of the unseen particles at seeds 1 to 3
  (`predict/pose_student_pred.txt`, column `route`), so on bgal two thirds of the mode's pass is a dense pass. An
  iteration: the table; it costs what `state`'s and `geom`'s cost.
- *The route as a tool* (the run's Phase 5; `mlx=yes`, 24 threads, seed 1, a student learned on a sample and the
  rest predicted, then one pass): bgal, one `hhcnn` pass with the view solve 5.9 s against a dense `prob` pass 5.8 s,
  corrected FSC 0.5 / 0.143 at 7.59 / 4.35 against 7.77 / 4.41 A; TRPV1 (23,504 predicted), 20.4 against 22.6 s, at
  5.76 / 4.09 against 4.51 / 4.04 A (`keep/runs/c5t_*`).

**Verdict and recommendation.** Keep the alignment inside `predict_poses`. The mode does not replace it: without
it the map falls below the floor, and the mode's pass costs more than the alignment it was to move, which under
`mlx` is no longer a cost worth moving (0.10 s for bgal's unseen particles). After the alignment the mode is a
sufficient neighbourhood: it holds `state`'s map and agreement and ends ten seconds earlier, having no
registration pass over the bank. `geom` is not sufficient. The mode stays as built, a value of `prob_neigh_mode`
that changes no default; whether it is worth keeping beside `state` is Hans's (a second set, TRPV1, was not read
on three seeds). The quality miss of the first arm is this read's answer and not one of section 7's stops.
The verdict is in [future directions](polar_student_future_directions.md), section 5, and in the students' row of
the [GPU status page](gpu_port_status.md).

**Not done.** The gate on dell (Linux, CUDA) of Phase 2's exit: the run has the M5 alone; the CUDA texts of the
kernels the mode uses pass `scripts/mlx_cuda_text.py check`. The Pixi compiler of section 7: the run's tree builds
under conda-forge gfortran 15.3 with tests and MLX, 0 warnings, fast gate 15 of 15 (the run's Phase 5).

**Exit.** The table of three arms: above. The recommendation on the alignment inside `predict_poses`: keep it.
