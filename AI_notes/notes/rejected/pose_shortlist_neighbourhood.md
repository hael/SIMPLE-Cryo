# The pose student's shortlist as a neighbourhood of the 3D search (`prob_neigh_mode=hhcnn`): built, read, removed

Removed (Hans, 2026-12-26): `prob_neigh_mode=hhcnn` is taken out again. After prediction the sensible routes are the
view solve with `state` or `geom` and the Cartesian refinement, and `state` searches the whole space; which of the
three it is, is the subject of the [test plan](../completed/refine_after_prediction_test.md). The mode was planned on
2026-12-25 against `aba3dc8bb`, built and read on 2026-12-26 by the run `students_card`
([report](../completed/students_on_card_report.md)), and came into master with `703dfa05c`. The change that follows
that commit takes it out with its record and its tests.

**What it was.** A third mode of `refine=prob_neigh` under `cont_view=lm`: a particle the pose student seeded was
scored on its shortlisted directions and their mirror partners alone (at most 64 pairs), in every other respect as
`state` scores the bank. `predict_poses` saved the shortlists with the project (`pose_candidates`, the class
student's `class_candidates` record under a second image kind, tied to the particles by the layout digest, the row
count, `nspace` and the point group). The student's grid and the search's bank are the same spiral of the point
group, so nothing was mapped. `refine3D` and `refine3D_auto` took the mode; `solve3D` refused it.

**What was measured** (bgal, 1,756 unseen particles of a `volume` student, three seeds, `refine3D_auto` from the
teacher's map, 3 parts of 10 threads, `mlx=yes`, the M5). The band is the shells from 4.29 to 3.75 Å; the floor was
a mean corrected FSC there of 0.3126 (`state`'s 0.3193 less its three seeds' range).

| Neighbourhood | Before it | Wall (s) | Iterations, s each | Corrected FSC 0.5 / 0.143 (Å) | Mean corrected FSC in the band (seeds; mean) | Direction within 6 / 12 deg of the reference | Within 12 deg, mirror-aware |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `geom` | prediction with its alignment (host) | 29 to 30 | 4, 5.5 | 4.60 to 6.53 / 3.89 to 4.03 | 0.182, 0.220, 0.218; 0.207 | 0.66 to 0.75 / 0.75 to 0.82 | 0.89 |
| `state` | prediction with its alignment (host) | 39 to 40 | 5, 5.0 | 4.29 / 3.75 | 0.323, 0.316, 0.319; 0.319 | 0.90 / 0.92 | 0.93 |
| `hhcnn` | prediction alone | 30 to 31 | 4, 5.7 to 5.9 | 4.35 / 3.75 | 0.297, 0.298, 0.308; 0.301 | 0.87 / 0.89 | 0.90 |
| `hhcnn` | prediction with its alignment (card) | 29 to 30 | 4, 5.4 to 5.6 | 4.29 / 3.63 to 3.75 | 0.316, 0.324, 0.324; 0.321 | 0.90 / 0.92 | 0.92 |

- *It did not replace the alignment inside `predict_poses`.* From the prediction alone it fell below the floor, and
  its first pass cost 3.2 to 3.4 ms a particle where that alignment costs 2.7 ms on the host and 0.06 ms on the card.
- *After that alignment it was a sufficient neighbourhood:* `state`'s map in every seed, ten seconds sooner because
  it needs no registration pass over the bank. An iteration cost what `state`'s costs.
- *As a tool it bought no time over a dense pass on the card.* One `hhcnn` pass with the view solve against one dense
  `prob` pass from the same start (`mlx=yes`, 24 threads, seed 1): bgal 5.9 against 5.8 s, FSC 0.143 at 4.35 and
  4.41 Å; TRPV1 (23,504 predicted) 20.4 against 22.6 s, at 4.09 and 4.04 Å, and 5.76 against 4.51 Å at 0.5.
- `geom` left 7 to 14 % of the particles at the mirror of their direction on this set.

One set, one student architecture, three seeds.

**Why it goes.** It saved one pass of ten seconds on one set and nothing as a tool, and it confines a particle to
what the network proposed. `state` costs the same per iteration and can leave a wrong proposal. A mode, a record and
their tests for that gain are a second way to do what the code already does.

**The text and the code.** The plan with its Progress: `git show 703dfa05c:AI_notes/notes/planned/pose_shortlist_neighbourhood.md`.
The code: `git show 703dfa05c` (`simple_eul_prob_tab_neigh.f90`, `simple_class_candidates.f90`,
`adopt_shortlist_grid` in `simple_commanders_refine3D.f90`).
