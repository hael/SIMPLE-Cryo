# After the pose student's prediction: which refinement? A test plan

Status, 2026-12-26: planned, not launched; Hans's word starts it. Decisions 1 and 2 are Hans's, 3 to 10 are proposed.
Written on master `703dfa05c`; nothing is pinned, the base is master's head at launch and the report names it. A
measurement only: no source file changes. Depends on: `predict_poses` with its alignment on the card (`703dfa05c`;
validated: yes on the M5, not on Linux or CUDA), the view solve of `refine3D_auto` on the card (validated: yes),
`refine3D_auto refine=cont` (validated: yes on the host; it has no route on the card). Background:
[future directions](polar_student_future_directions.md), section 5.

## 1. Why

A pose student extends a solution to particles it has not seen: `predict_poses` gives each a pose and a cone, and a
refinement finishes it. Three routes are sensible for that refinement, all of `refine3D_auto`:

| Arm | Keys | What it searches |
| --- | --- | --- |
| `state` | `refine=prob_neigh cont_view=lm prob_neigh_mode=state` (the defaults) | Ranks the whole bank of directions by the image, draws the view solve's seed among the best. The prediction is a start, not a limit. |
| `geom` | `refine=prob_neigh cont_view=lm prob_neigh_mode=geom` | Scores nothing: the seed is drawn among the bank's directions inside the student's cone and its mirror. |
| `cont` | `refine=cont` | The Cartesian continuous solve from the stored pose, within `athres_cont`. No grid. |

`state` is the only one that can leave a wrong prediction. If it is roughly as fast as the others it is the route
(decision 2). What is known: on bgal, three seeds, `state` took 39 to 40 s and `geom` 29 to 30 s, an iteration 5.0
against 5.5 s, and `geom` left 7 to 14 % of the particles at the mirror of their direction and lost the map
(FSC 0.143 at 3.89 to 4.03 Å against 3.75 Å; [record](../rejected/pose_shortlist_neighbourhood.md)). `cont` after a
student has not been measured. One set decides nothing.

## 2. Contract

- The three arms start from the same files: the same predicted project, the same map, the same seed.
- The run changes no source file, adds no key and relaxes no test. Its tools live in its scratch folder.
- A number is reported with its set, seed, layout and commit. A run that did not end is reported as that.

## 3. Decisions

1. (Hans, 2026-12-26) The three arms above are the candidates. `prob_neigh_mode=hhcnn` is removed and is no arm.
2. (Hans, 2026-12-26) If `state` is roughly as fast as the others, it is the route, for robustness.
3. (proposed) *Roughly as fast.* Another arm counts as faster only when its wall time is more than 30 % below
   `state`'s on a set, on the three-seed means. Origin: the house rule for a second path, not a measurement.
4. (proposed) *A faster arm must hold the map.* Its corrected FSC crosses 0.143 and 0.5 within one shell of
   `state`'s in every seed, or inside `state`'s three-seed range. Origin: ruling R10 of the run `students_card`.
5. (proposed) *The verdict.* `state` is the route unless one other arm passes 3 and 4 on all three sets and in the
   challenge of Phase 2. Then the report puts that arm's numbers to Hans. The run decides nothing in the code.
6. (proposed) *The start.* `predict_poses mlx=yes` with its own alignment, from a student of the default
   `student_arch` trained on the sample the validators use (`nsample` 1,000 on bgal, 5,000 on streptavidin, 12,000 on
   TRPV1), and the teacher's map with its halves on disk.
7. (proposed) *The layout.* `nparts=0` for every arm, so each runs as SIMPLE lays it out; `mlx=yes` for `state` and
   `geom`. `cont` runs on the host, and Phase 0 records what `mlx=yes` does to it. The chosen layouts are reported.
8. (proposed) *Seeds and load.* `SIMPLE_SEED` 1, 2 and 3. Within a seed the arms run in turn on one build, each
   after a minute at a load of 3.0 or less.
9. (proposed) *The band* for the mean FSC is each set's own: the shells from `state`'s 0.5 crossing to its 0.143
   crossing at seed 1, frozen after Phase 0.
10. (proposed) *The challenge* is a weaker student: trained on a quarter of the sample of decision 6 (guessed; the
    aim is more cones that miss). Seed 1 only.

## 4. Measures

Per run: the wall time, the iterations and the seconds per iteration; the corrected FSC at 0.5 and 0.143 and its
mean over the band; against the reference poses of the unseen particles (the full solution they were held out of),
the share of directions within 6 and 12 degrees, within 12 degrees mirror-aware, and the in-plane median.

The measure of robustness: of the particles whose cone holds neither the reference direction nor its mirror, the
share that ends within 12 degrees of the reference. Phase 0 counts those particles per set before any arm runs.

## 5. Not in this plan

Any change to the code or its defaults. Removing `geom` or `refine=cont`, whatever the verdict. The class student.
The stream. `refine3D_states` and `solve3D`. Linux and CUDA: the M5 first; a repeat on an NVIDIA card is Hans's call.

## 6. Phases

Every phase is tests-only: no identity gate, no build but the head's.

**Phase 0, the base and the starts.** Build the head (Release, MLX, the Pixi compiler) and run the fast gate. Make
the three starts and their predicted projects. Check the three arms' command lines against the UI and run each once
on bgal at seed 1. Count the cone misses per set. Freeze the bands.
*Exit:* the commit and the machine recorded; three starts on disk; three runs on bgal ended normally with every
measure of section 4 read from them; the cone-miss counts; the bands.

**Phase 1, the block.** Three sets, three arms, three seeds.
*Exit:* 27 runs, each ended or recorded as refused or failed with its reason; one table per set.

**Phase 2, the challenge.** The weaker student of decision 10 on the three sets, three arms, seed 1.
*Exit:* 9 runs and their table, with the cone-miss counts of the weaker student.

**Phase 3, the report.** `refine_after_prediction_test_report.md`: the verdict by decisions 3 to 5, the tables,
the decisions taken as proposed, what was not run.
*Exit:* the report; `scripts/check_tree.sh` passes; `git status` shows this note, the report and the notes' index.

## 7. Rules and stops

An unattended run commits nothing. A bound of this plan that turns out mis-set (the load, the sample of decision
10) is corrected by the run and reported, not a stop. Stop when: a data set is not on the machine; the head does
not build or fails its gate; an arm is refused on every set. An arm that loses the map, or one run that fails, is a
result.

## 8. Files

| Path | Purpose | Phases |
| --- | --- | --- |
| `AI_notes/notes/planned/refine_after_prediction_test.md` | Progress | 0 to 3 |
| `AI_notes/notes/planned/refine_after_prediction_test_report.md` | the report (new) | 3 |
| `AI_notes/notes/README.md` | the index row | 3 |

## Progress

(one entry per phase, written by the run)
