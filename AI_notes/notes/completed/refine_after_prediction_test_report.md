# After the pose student's prediction: which refinement? The run's report

Report of the autonomous run `refine_after_pred` (2026-12-26, the M5 Ultra, under arun) on
[the test plan](refine_after_prediction_test.md), for Hans's read. The plan's Progress holds the detail and every
log path; this page gives the verdict, the tables, what was decided without him and what is open. The run changed
no source file and committed nothing: its copy, `/Users/hael/agent_runs/refine_after_pred/repo`, differs from
master `3c64714fd` by the plan's Progress, this report and the notes' index row. mlx-fortran `bb8a7ce`. Paths that
start with `K/` are under `/Users/hael/agent_runs/refine_after_pred/scratch/keep/`; the phases' diffs are
`/Users/hael/agent_runs/refine_after_pred/review/phase_N.diff`.

## 1. In short

- **The verdict by decisions 3 to 5: `state` is the route.** No other arm passes decision 3 (more than 30 % below
  `state`'s wall time) on any set, in the block or in the challenge, so none can pass 3 and 4 on all of them.
- The verdict does not hang on the two bounds. `geom` loses the map on every set, in the block and in the
  challenge, by 2 to 9 shells. `cont` is slower than `state` on TRPV1 (1.7 and 1.6 times) and loses the map there
  by 2 to 6 shells; no bound on speed admits it on the three sets.
- `state` is also the arm that recovers: of the particles whose start lay beyond the local arms' reach it ends
  38 to 71 % within 12 degrees of the reference, `geom` 13 to 19 %, `cont` 14 to 22 %.
- Three things qualify the timing, and Hans should weigh them (sections 8 and 11): with `nparts=0` SIMPLE's layout
  planner refused
  `state` on TRPV1 in the block, and the arm ran there with a layout given by hand; the planner's layouts differ
  by arm and are slower than the earlier hand-set one on bgal; and `cont` with `mlx=yes` was 37 % shorter than
  its host form on bgal, on one run.
- 43 `refine3D_auto` runs were started: 3 single runs and 1 extra in Phase 0; the block's 27, of which 3 were
  refused and made again (30 started); 9 in the challenge. None failed for another reason; none was rerun.
- Not verified: Linux, CUDA, another student architecture than the default (`volume`), more than one start a set.

## 2. The verdict

An arm is `refine3D_auto` from the same predicted project and the teacher's map, `nparts=0`: `state`
(`refine=prob_neigh cont_view=lm prob_neigh_mode=state mlx=yes`), `geom` (the same with `prob_neigh_mode=geom`) and
`cont` (`refine=cont`, on the host). The start of a set is one `validate_pose_student mlx=yes` at seed 1 with the
default `student_arch`; the seeds 1 to 3 vary the refinement. The reference of an unseen particle is its pose in
the full solution it was held out of. Decision 3: an arm is faster when its mean wall time is more than 30 % below
`state`'s. Decision 4: it holds the map when each of its corrected FSC crossings is within one shell of `state`'s
of the same seed, or inside `state`'s range over the seeds; `!` marks a crossing that is neither and coarser, `+`
one that is finer by more than a shell (counted as held). The band of the mean FSC is the set's own, from `state`
at seed 1: bgal the shells 76 to 90 (4.29 to 3.63 Å), streptavidin 31 to 36 (4.43 to 3.81 Å), TRPV1 79 to 87
(3.94 to 3.58 Å). Unseen particles: 1,756, 1,821 and 23,504.

**The block, three seeds** (means over the seeds; shells by seed).

| Set | Arm | Wall (s), mean of the seeds | Ratio to `state` | Faster (decision 3) | Corrected FSC 0.5: Å (shells of the seeds) | 0.143: Å (shells) | Holds the map (decision 4) | Mean FSC in the band | Direction within 6 / 12 deg | Within 12 deg, mirror-aware | In-plane median (deg) | Cone misses ending within 12 deg | Without a cone and beyond 10 deg: ending within 12 deg | Layout (parts x threads, the parts' route; whose) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | `state` | 57.2 | 1.00 | - | 4.29 (76, 76, 76; range 76 to 76) | 3.63 to 3.75 (90, 87, 87; range 87 to 90) | - | 0.282 | 0.904 / 0.920 | 0.924 | 0.33 | 3 of 3 | 0.381 (of 211) | 2 x 15, card; the planner's; parts admitted at once: 1 in 13 lines, 2 in 8 lines |
|  | `geom` | 46.6 | 0.82 | no | 4.80 (68!, 68!, 68!) | 3.84 to 4.03 (83!, 81!, 85!) | no | 0.167 | 0.690 / 0.784 | 0.888 | 0.95 | 3 of 3 | 0.131 (of 211) | 3 x 10, card; the planner's; parts admitted at once: 2 in 11 lines, 3 in 4 lines |
|  | `cont` | 54.7 | 0.96 | no | 4.35 (75, 75, 75) | 3.67 (89, 89, 89) | yes | 0.274 | 0.870 / 0.894 | 0.899 | 0.38 | 3 of 3 | 0.142 (of 211) | 6 x 5, host; the planner's; parts admitted at once: 6 in 15 lines |
| streptavidin | `state` | 12.2 | 1.00 | - | 4.43 (31, 31, 31; range 31 to 31) | 3.61 to 3.81 (36, 38, 37; range 36 to 38) | - | 0.320 | 0.387 / 0.531 | 0.567 | 9.57 | 0 of 0 | 0.411 (of 1197) | 5 x 6, card; the planner's; parts admitted at once: 5 in 21 lines |
|  | `geom` | 9.5 | 0.78 | no | 4.29 to 6.24 (22!, 32, 32) | 3.81 to 3.92 (35, 35!, 36) | no | 0.410 | 0.280 / 0.416 | 0.474 | 20.55 | 0 of 0 | 0.149 (of 1197) | 6 x 5, card; the planner's; parts admitted at once: 6 in 15 lines |
|  | `cont` | 9.1 | 0.75 | no | 4.04 (34+, 34+, 34+) | 3.61 (38, 38, 38) | yes | 0.532 | 0.321 / 0.435 | 0.485 | 18.04 | 0 of 0 | 0.171 (of 1197) | 6 x 5, host; the planner's; parts admitted at once: 6 in 15 lines |
| TRPV1 | `state` | 78.7 | 1.00 | - | 3.94 (79, 79, 79; range 79 to 79) | 3.58 to 3.62 (87, 86, 87; range 86 to 87) | - | 0.306 | 0.838 / 0.894 | 0.912 | 0.59 | 2 of 9 | 0.657 (of 5276) | 2 x 15, card; by hand, both parts at once |
|  | `geom` | 85.7 | 1.09 | no | 4.15 (75!, 75!, 75!) | 3.70 to 3.89 (80!, 84!, 83!) | no | 0.147 | 0.630 / 0.797 | 0.850 | 1.55 | 2 of 9 | 0.187 (of 5276) | 2 x 15, card; the planner's; parts admitted at once: 1 in 5 lines, 2 in 10 lines |
|  | `cont` | 135.5 | 1.72 | no | 4.09 (76!, 76!, 76!) | 3.70 (84!, 84!, 84!) | no | 0.179 | 0.686 / 0.809 | 0.856 | 0.78 | 6 of 9 | 0.189 (of 5276) | 6 x 5, host; the planner's; parts admitted at once: 5 in 9 lines, 6 in 6 lines |

Decision 5: `state` is the route unless one other arm passes 3 and 4 on all three sets and in the challenge. No arm
passes 3 anywhere. `cont` passes 4 on bgal and streptavidin; `geom` nowhere.

**Reading the verdict again under other bounds.** The wall-time ratio to `state` and the distance of each crossing
from `state`'s of the same seed, in shells (negative: coarser):

| Arm | Set | Block: ratio; the 0.5 crossing against `state`'s, shells, by seed; the 0.143 crossing | Challenge: ratio; 0.5; 0.143 |
| --- | --- | --- | --- |
| `geom` | bgal | 0.82; -8, -8, -8; -7, -6, -2 | 0.78; -3; -4 |
| `geom` | streptavidin | 0.78; -9, +1, +1; -1, -3, -1 | 0.80; -6; -3 |
| `geom` | TRPV1 | 1.09; -4, -4, -4; -7, -2, -4 | 1.21; -3; -7 |
| `cont` | bgal | 0.96; -1, -1, -1; -1, +2, +2 | 0.96; +0; -1 |
| `cont` | streptavidin | 0.75; +3, +3, +3; +2, +0, +1 | 0.77; -3; -1 |
| `cont` | TRPV1 | 1.72; -3, -3, -3; -3, -2, -3 | 1.60; -2; -6 |

For `geom` to pass, the one-shell rule would have to become nine shells and the speed bound admit an arm 21 %
slower than `state`. For `cont`, six shells and an arm 72 % slower. With the bounds as proposed the nearest miss
on speed is `cont` on streptavidin (25 % below, on runs of 9 to 12 s where the fixed steps weigh as much as the
search).

## 3. The challenge

A weaker student: trained on a quarter of the sample (250, 1,250 and 3,000 particles), seed 1. Streptavidin's
quarter missed no more than its full sample, so it was halved once more (625) and missed no more either; the run
went on with the eighth (section 6). Unseen particles: 2,506, 6,196 and 32,504. With one seed decision 4 is the
one-shell rule alone. On TRPV1 the unseen particles exceed `nsample`'s 25,000, so every arm updates 25,000 an
iteration and runs 8 iterations where the other runs have 4.

| Set | Arm | Wall (s), mean | Ratio to `state` | Faster (decision 3) | Corrected FSC 0.5: Å (shells) | 0.143: Å (shells) | Holds the map (decision 4) | Mean FSC in the band | Direction within 6 / 12 deg | Within 12 deg, mirror-aware | In-plane median (deg) | Cone misses ending within 12 deg | Without a cone and beyond 10 deg: ending within 12 deg | Layout (parts x threads, the parts' route; whose) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | `state` | 58.8 | 1.00 | - | 4.13 (79) | 3.59 (91) | - | 0.365 | 0.883 / 0.899 | 0.904 | 0.25 | 1 of 1 | 0.390 (of 390) | 2 x 15, card; the planner's; parts admitted at once: 1 in 5 lines, 2 in 2 lines |
|  | `geom` | 45.9 | 0.78 | no | 4.29 (76!) | 3.75 (87!) | no | 0.297 | 0.771 / 0.836 | 0.862 | 0.49 | 0 of 1 | 0.141 (of 390) | 3 x 10, card; the planner's; parts admitted at once: 2 in 4 lines, 3 in 1 lines |
|  | `cont` | 56.2 | 0.96 | no | 4.13 (79) | 3.63 (90) | yes | 0.350 | 0.846 / 0.872 | 0.877 | 0.33 | 1 of 1 | 0.187 (of 390) | 6 x 5, host; the planner's; parts admitted at once: 6 in 5 lines |
| streptavidin | `state` | 14.6 | 1.00 | - | 3.35 (41) | 3.12 (44) | - | 0.863 | 0.773 / 0.808 | 0.821 | 0.61 | 0 of 0 | 0.707 (of 3702) | 5 x 6, card; the planner's; parts admitted at once: 4 in 1 lines, 5 in 6 lines |
|  | `geom` | 11.6 | 0.80 | no | 3.92 (35!) | 3.35 (41!) | no | 0.651 | 0.341 / 0.490 | 0.542 | 12.82 | 0 of 0 | 0.186 (of 3702) | 6 x 5, card; the planner's; parts admitted at once: 6 in 5 lines |
|  | `cont` | 11.3 | 0.77 | no | 3.61 (38!) | 3.19 (43) | no | 0.725 | 0.395 / 0.517 | 0.568 | 9.41 | 0 of 0 | 0.218 (of 3702) | 6 x 5, host; the planner's; parts admitted at once: 6 in 5 lines |
| TRPV1 | `state` | 166.9 | 1.00 | - | 3.84 (81) | 3.38 (92) | - | 0.420 | 0.825 / 0.880 | 0.897 | 0.66 | 4 of 5 | 0.591 (of 7648) | 2 x 15, card; the planner's; parts admitted at once: 1 in 9 lines, 2 in 2 lines |
|  | `geom` | 201.8 | 1.21 | no | 3.99 (78!) | 3.66 (85!) | no | 0.221 | 0.634 / 0.785 | 0.832 | 1.44 | 2 of 5 | 0.181 (of 7648) | 3 x 10, card; the planner's; parts admitted at once: 1 in 3 lines, 2 in 5 lines, 3 in 1 lines |
|  | `cont` | 266.6 | 1.60 | no | 3.94 (79!) | 3.62 (86!) | no | 0.285 | 0.692 / 0.798 | 0.842 | 0.83 | 4 of 5 | 0.179 (of 7648) | 6 x 5, host; the planner's; parts admitted at once: 4 in 4 lines, 5 in 3 lines, 6 in 2 lines |

Nothing changes in the challenge: no arm is faster by decision 3, `geom` loses the map on the three sets, `cont`
holds it on bgal alone.

## 4. The robustness measure

Section 4 of the plan measures, of the particles whose cone holds neither the reference direction nor its mirror,
the share that ends within 12 degrees of the reference. Few particles carry a cone, so that count is 1, 0 and 3
particles in the block's starts (1, 0 and 5 in the challenge's): `predict_poses` gives a cone to a seeded particle
alone, 660 of bgal's 1,756, none of streptavidin's, 336 of TRPV1's 23,504. For a particle without a cone `geom`
takes the bank's directions within `athres_cont` (10 degrees) of the stored one, without the mirror, and `cont`
is bound by the same angle. The tables therefore carry a second class, which is what the measure rests on: the
particles without a cone whose reference direction lies beyond 10 degrees of their start.

| Start | Unseen | With a cone | Cone misses | Without a cone, reference beyond 10 deg | Start's direction within 6 / 12 deg | At the mirror |
| --- | --- | --- | --- | --- | --- | --- |
| bgal, full sample | 1,756 | 660 | 1 | 211 | 0.836 / 0.892 | 9 |
| streptavidin, full | 1,821 | 0 | 0 | 1,197 | 0.182 / 0.413 | 105 |
| TRPV1, full | 23,504 | 336 | 3 | 5,276 | 0.604 / 0.813 | 1,163 |
| bgal, quarter | 2,506 | 344 | 1 | 390 | 0.793 / 0.855 | 14 |
| streptavidin, eighth | 6,196 | 0 | 0 | 3,702 | 0.215 / 0.475 | 376 |
| TRPV1, quarter | 32,504 | 498 | 5 | 7,648 | 0.593 / 0.801 | 1,505 |

Of the second class `state` ends 0.38, 0.41 and 0.66 within 12 degrees of the reference in the block and 0.39,
0.71 and 0.59 in the challenge; `geom` 0.13, 0.15, 0.19 and 0.14, 0.19, 0.18; `cont` 0.14, 0.17, 0.19 and 0.19,
0.22, 0.18. `geom` also leaves particles at the mirror of their direction: 10.4 % of bgal's unseen in the block
against 0.4 % for `state`. On streptavidin and TRPV1 both local arms keep about what the start holds there
(5 to 6 % and 5 %), where `state` ends with 3.6 and 1.8 %.

## 5. Every run

Ruling R3 asks for every run's wall time, both crossings and their shells. Runs `p0_` are Phase 0's single runs,
`p1_` the block, `p2_` the challenge; the name ends in the seed. Files of a run: `K/runs/<run>/` (`run.log`,
`run_info.txt`, `time.txt`, `BENCH/`, the FSC table, `ptcl3D.txt`, `measures.json`). The load is the one-minute
load before and after the run; every run started at 3.0 or less. Layout: parts x threads, where the parts' pose
search ran, and the parts SIMPLE's layout planner admitted at once with the count of its log lines.

| Run | Status | Load before, after | Wall (s) | Iterations; their sum (s) | Corrected FSC 0.5 (Å; shell) | 0.143 (Å; shell) | Mean FSC in the band | Unseen | Within 6 / 12 deg | Left at the mirror | Layout |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `p0_bgal_state_s1` | 0 | 2.83, 6.34 | 64.1 | 5; 42.9 | 4.29; 76 | 3.63; 90 | 0.2931 | 1756 | 0.904 / 0.919 | 7 | 2 x 15, card (planner; admitted 1 (x5), 2 (x2)) |
| `p0_bgal_geom_s1` | 0 | 2.96, 5.47 | 47.1 | 4; 36.2 | 4.80; 68 | 3.93; 83 | 0.1730 | 1756 | 0.696 / 0.780 | 183 | 3 x 10, card (planner; admitted 2 (x4), 3 (x1)) |
| `p0_bgal_cont_s1` | 0 | 2.95, 7.18 | 54.9 | 4; 43.8 | 4.35; 75 | 3.67; 89 | 0.2736 | 1756 | 0.870 / 0.894 | 9 | 6 x 5, host (planner; admitted 6 (x5)) |
| `p0_bgal_cont_mlx_s1` | 0 | 2.89, 3.29 | 34.5 | 4; 24.4 | 4.35; 75 | 3.67; 89 | 0.2748 | 1756 | 0.870 / 0.894 | 9 | 2 x 15, host (planner; admitted 2 (x5)) |
| `p1_bgal_state_s1` | 0 | 2.73, 5.25 | 56.7 | 5; 36.4 | 4.29; 76 | 3.63; 90 | 0.2931 | 1756 | 0.904 / 0.919 | 7 | 2 x 15, card (planner; admitted 1 (x4), 2 (x3)) |
| `p1_bgal_geom_s1` | 0 | 2.90, 5.89 | 46.5 | 4; 36.4 | 4.80; 68 | 3.93; 83 | 0.1730 | 1756 | 0.696 / 0.780 | 183 | 3 x 10, card (planner; admitted 2 (x3), 3 (x2)) |
| `p1_bgal_cont_s1` | 0 | 2.82, 6.94 | 55.1 | 4; 43.9 | 4.35; 75 | 3.67; 89 | 0.2736 | 1756 | 0.870 / 0.894 | 9 | 6 x 5, host (planner; admitted 6 (x5)) |
| `p1_bgal_state_s2` | 0 | 2.99, 6.25 | 57.0 | 5; 37.4 | 4.29; 76 | 3.75; 87 | 0.2747 | 1756 | 0.904 / 0.919 | 9 | 2 x 15, card (planner; admitted 1 (x4), 2 (x3)) |
| `p1_bgal_geom_s2` | 0 | 2.93, 4.87 | 46.9 | 4; 35.9 | 4.80; 68 | 4.03; 81 | 0.1462 | 1756 | 0.689 / 0.781 | 187 | 3 x 10, card (planner; admitted 2 (x4), 3 (x1)) |
| `p1_bgal_cont_s2` | 0 | 2.89, 8.96 | 54.4 | 4; 43.4 | 4.35; 75 | 3.67; 89 | 0.2736 | 1756 | 0.870 / 0.894 | 9 | 6 x 5, host (planner; admitted 6 (x5)) |
| `p1_bgal_state_s3` | 0 | 2.73, 4.01 | 57.9 | 5; 38.2 | 4.29; 76 | 3.75; 87 | 0.2785 | 1756 | 0.905 / 0.921 | 7 | 2 x 15, card (planner; admitted 1 (x5), 2 (x2)) |
| `p1_bgal_geom_s3` | 0 | 2.96, 4.95 | 46.5 | 4; 36.1 | 4.80; 68 | 3.84; 85 | 0.1827 | 1756 | 0.684 / 0.791 | 177 | 3 x 10, card (planner; admitted 2 (x4), 3 (x1)) |
| `p1_bgal_cont_s3` | 0 | 2.89, 8.73 | 54.5 | 4; 43.4 | 4.35; 75 | 3.67; 89 | 0.2736 | 1756 | 0.870 / 0.894 | 9 | 6 x 5, host (planner; admitted 6 (x5)) |
| `p1_strep_state_s1` | 0 | 2.82, 3.39 | 12.8 | 5; 7.1 | 4.43; 31 | 3.81; 36 | 0.3149 | 1821 | 0.382 / 0.530 | 69 | 5 x 6, card (planner; admitted 5 (x7)) |
| `p1_strep_geom_s1` | 0 | 3.00, 3.52 | 9.8 | 4; 8.1 | 6.24; 22 | 3.92; 35 | 0.4064 | 1821 | 0.277 / 0.415 | 111 | 6 x 5, card (planner; admitted 6 (x5)) |
| `p1_strep_cont_s1` | 0 | 2.78, 3.27 | 9.1 | 4; 7.4 | 4.04; 34 | 3.61; 38 | 0.5325 | 1821 | 0.321 / 0.435 | 92 | 6 x 5, host (planner; admitted 6 (x5)) |
| `p1_strep_state_s2` | 0 | 3.00, 3.73 | 11.7 | 5; 6.4 | 4.43; 31 | 3.61; 38 | 0.3308 | 1821 | 0.393 / 0.539 | 59 | 5 x 6, card (planner; admitted 5 (x7)) |
| `p1_strep_geom_s2` | 0 | 2.97, 3.20 | 9.5 | 4; 7.9 | 4.29; 32 | 3.92; 35 | 0.4136 | 1821 | 0.286 / 0.414 | 99 | 6 x 5, card (planner; admitted 6 (x5)) |
| `p1_strep_cont_s2` | 0 | 2.70, 3.30 | 9.1 | 4; 7.3 | 4.04; 34 | 3.61; 38 | 0.5325 | 1821 | 0.321 / 0.435 | 92 | 6 x 5, host (planner; admitted 6 (x5)) |
| `p1_strep_state_s3` | 0 | 2.82, 3.23 | 12.0 | 5; 6.7 | 4.43; 31 | 3.71; 37 | 0.3140 | 1821 | 0.386 / 0.524 | 68 | 5 x 6, card (planner; admitted 5 (x7)) |
| `p1_strep_geom_s3` | 0 | 2.88, 5.60 | 9.4 | 4; 7.7 | 4.29; 32 | 3.81; 36 | 0.4097 | 1821 | 0.278 / 0.420 | 109 | 6 x 5, card (planner; admitted 6 (x5)) |
| `p1_strep_cont_s3` | 0 | 2.96, 3.28 | 9.1 | 4; 7.3 | 4.04; 34 | 3.61; 38 | 0.5325 | 1821 | 0.321 / 0.435 | 92 | 6 x 5, host (planner; admitted 6 (x5)) |
| `p1_trpv1_state_s1` | refused by the layout planner (status 1) | - | 27.91 | - | - | - | - | - | - | - | registration pass 2 x 15; then 1 x 30, no lane admitted |
| `p1_trpv1_state2x15_s1` | 0 | 2.99, 5.61 | 79.5 | 5; 57.3 | 3.94; 79 | 3.58; 87 | 0.3145 | 23504 | 0.838 / 0.894 | 421 | 2 x 15, card (by hand) |
| `p1_trpv1_geom_s1` | 0 | 2.85, 6.75 | 86.4 | 4; 73.4 | 4.15; 75 | 3.89; 80 | 0.1315 | 23504 | 0.631 / 0.797 | 1257 | 2 x 15, card (planner; admitted 1 (x2), 2 (x3)) |
| `p1_trpv1_cont_s1` | 0 | 2.98, 13.51 | 134.9 | 4; 116.2 | 4.09; 76 | 3.70; 84 | 0.1792 | 23504 | 0.686 / 0.809 | 1094 | 6 x 5, host (planner; admitted 5 (x3), 6 (x2)) |
| `p1_trpv1_state_s2` | refused by the layout planner (status 1) | - | 26.12 | - | - | - | - | - | - | - | registration pass 2 x 15; then 1 x 30, no lane admitted |
| `p1_trpv1_state2x15_s2` | 0 | 2.81, 4.22 | 78.1 | 5; 56.4 | 3.94; 79 | 3.62; 86 | 0.3002 | 23504 | 0.838 / 0.894 | 396 | 2 x 15, card (by hand) |
| `p1_trpv1_geom_s2` | 0 | 2.48, 5.01 | 87.3 | 4; 74.4 | 4.15; 75 | 3.70; 84 | 0.1553 | 23504 | 0.630 / 0.797 | 1220 | 2 x 15, card (planner; admitted 1 (x2), 2 (x3)) |
| `p1_trpv1_cont_s2` | 0 | 2.64, 12.16 | 135.3 | 4; 116.6 | 4.09; 76 | 3.70; 84 | 0.1792 | 23504 | 0.686 / 0.809 | 1094 | 6 x 5, host (planner; admitted 5 (x3), 6 (x2)) |
| `p1_trpv1_state_s3` | refused by the layout planner (status 1) | - | 26.31 | - | - | - | - | - | - | - | registration pass 2 x 15; then 1 x 30, no lane admitted |
| `p1_trpv1_state2x15_s3` | 0 | 2.82, 4.36 | 78.6 | 5; 56.6 | 3.94; 79 | 3.58; 87 | 0.3040 | 23504 | 0.837 / 0.894 | 419 | 2 x 15, card (by hand) |
| `p1_trpv1_geom_s3` | 0 | 2.98, 5.76 | 83.5 | 4; 70.7 | 4.15; 75 | 3.75; 83 | 0.1554 | 23504 | 0.629 / 0.798 | 1215 | 2 x 15, card (planner; admitted 1 (x1), 2 (x4)) |
| `p1_trpv1_cont_s3` | 0 | 2.79, 16.00 | 136.4 | 4; 117.9 | 4.09; 76 | 3.70; 84 | 0.1792 | 23504 | 0.686 / 0.809 | 1094 | 6 x 5, host (planner; admitted 5 (x3), 6 (x2)) |
| `p2_bgal_state_s1` | 0 | 2.88, 7.67 | 58.8 | 5; 39.2 | 4.13; 79 | 3.59; 91 | 0.3653 | 2506 | 0.883 / 0.899 | 13 | 2 x 15, card (planner; admitted 1 (x5), 2 (x2)) |
| `p2_bgal_geom_s1` | 0 | 2.88, 5.23 | 45.9 | 4; 35.8 | 4.29; 76 | 3.75; 87 | 0.2972 | 2506 | 0.771 / 0.836 | 67 | 3 x 10, card (planner; admitted 2 (x4), 3 (x1)) |
| `p2_bgal_cont_s1` | 0 | 2.87, 8.94 | 56.2 | 4; 44.4 | 4.13; 79 | 3.63; 90 | 0.3497 | 2506 | 0.846 / 0.872 | 13 | 6 x 5, host (planner; admitted 6 (x5)) |
| `p2_strep_state_s1` | 0 | 2.96, 4.13 | 14.6 | 5; 8.9 | 3.35; 41 | 3.12; 44 | 0.8628 | 6196 | 0.773 / 0.808 | 79 | 5 x 6, card (planner; admitted 4 (x1), 5 (x6)) |
| `p2_strep_geom_s1` | 0 | 2.91, 3.61 | 11.6 | 4; 9.8 | 3.92; 35 | 3.35; 41 | 0.6507 | 6196 | 0.341 / 0.490 | 319 | 6 x 5, card (planner; admitted 6 (x5)) |
| `p2_strep_cont_s1` | 0 | 2.97, 6.74 | 11.3 | 4; 9.2 | 3.61; 38 | 3.19; 43 | 0.7254 | 6196 | 0.395 / 0.517 | 313 | 6 x 5, host (planner; admitted 6 (x5)) |
| `p2_trpv1_state_s1` | 0 | 2.70, 6.87 | 166.9 | 9; 139.4 | 3.84; 81 | 3.38; 92 | 0.4201 | 32504 | 0.825 / 0.880 | 576 | 2 x 15, card (planner; admitted 1 (x9), 2 (x2)) |
| `p2_trpv1_geom_s1` | 0 | 2.97, 6.63 | 201.8 | 8; 186.6 | 3.99; 78 | 3.66; 85 | 0.2211 | 32504 | 0.634 / 0.785 | 1547 | 3 x 10, card (planner; admitted 1 (x3), 2 (x5), 3 (x1)) |
| `p2_trpv1_cont_s1` | 0 | 2.89, 15.00 | 266.6 | 8; 244.7 | 3.94; 79 | 3.62; 86 | 0.2851 | 32504 | 0.692 / 0.798 | 1433 | 6 x 5, host (planner; admitted 4 (x4), 5 (x3), 6 (x2)) |

## 6. What changed, phase by phase

No source file changed in any phase. The tools are under `K/tools/` (`r3d_read.py` reads a run, `run_arm.sh` runs
an arm, `p1_queue.sh` is the queue, `set_summary.py` and `report_tables.py` print the tables).

- **Phase 0** (`review/phase_0.diff`: the plan's Progress). The build of `3c64714fd` in a copy, Release with MLX
  under the Pixi compiler (gfortran 15.3): 0 warnings, the fast gate 15 of 15; a frozen install; the GPU usable
  with custom kernels. The three starts. The cone and the arms read in the source. One run an arm on bgal and the
  one extra run. The cone counts. bgal's band.
- **Phase 1** (`review/phase_1.diff`: Progress). The block: 24 runs ended under `nparts=0`; `state` on TRPV1 was
  refused by the layout planner in the three seeds and run with `nparts=2 nthr=15`. The bands of streptavidin and TRPV1.
- **Phase 2** (`review/phase_2.diff`: Progress). The weaker students, their counts, nine runs, all ended.
- **Phase 3** (`review/phase_3.diff`: this report, the index row, Progress).

## 7. Decisions

**Taken as proposed (ruling R3), for Hans to rule on.** Decisions 3 (the 30 % bound), 4 (one shell or `state`'s
range), 5 (the verdict's rule), 6 (the start), 7 (`nparts=0`, `mlx=yes` for `state` and `geom`, `cont` on the
host), 8 (seeds 1 to 3, a load of 3.0), 9 (the band) and 10 (a quarter of the sample as the challenge).

**Taken by the run, each recorded in the plan's Progress under the phase named.**

1. *The robustness measure in two classes* (Phase 0, reading 1): section 4 above.
2. *The bands of streptavidin and TRPV1 from the block's first `state` run at seed 1* (Phase 0, reading 2; written
   in Phase 1 as those runs ended, before any other run of the set was read), since ruling R8 allowed no run on
   those sets in Phase 0.
3. *One extra run*, `cont` with `mlx=yes` on bgal (Phase 0), which the phase's notes ask for.
4. *No arm timed on TRPV1 in Phase 0*; the block was expected to take 1.5 to 4 hours and took one.
5. *`state` on TRPV1 with a layout by hand* (Phase 1), after SIMPLE's layout planner refused it, as the run's
   notes rule for a refused arm: the layout the planner had chosen and run for that arm's registration pass.
6. *A crossing finer than `state`'s by more than a shell counts as held* (Phase 1): decision 4 asks that a faster
   arm hold the map, not that it equal it. It occurs for `cont` on streptavidin alone.
7. *The weaker students compared by the share of misses*, both classes together, since the unseen particles are
   not the same number; streptavidin halved once more and used at an eighth (Phase 2).

## 8. Deviations from the plan

- *Decision 7 does not hold for `state` on TRPV1 in the block.* With `nparts=0` the run stopped in every seed at
  the first iteration after the registration pass: "no lane fits the headroom of 65.8 GB: a part needs 18.6 GB
  (particle buffer the largest term), the master 23.2 GB" (`simple_refine3D_strategy.f90`, line 2373). At
  `nparts=2 nthr=15` the parts peaked at 9.2 GiB each and the master at 10.4 GiB. So on that set `state`'s two
  parts always ran at once, where the planner admitted `geom`'s one at a time in 5 of its 15 lines. In the challenge
  `state` ran under `nparts=0` on TRPV1 (one part at a time in 9 of 11 lines) and was still the shortest arm.
- *The bands of two sets were frozen in Phase 1*, not Phase 0 (decision 2 of the run, above).
- *The robustness measure has a second class* (decision 1 of the run).
- *Streptavidin's challenge is not a weaker student by the count*: its student seeds no particle at 5,000, 1,250
  or 625 training particles, and its start is not worse with fewer.
- *Free disk* was 280 GB at the start, not the 840 GB the run's notes name; 262 GB at the end.

## 9. Against what was known

The plan's section 1 cites bgal, three seeds, 3 parts of 10 threads set by hand, another student of the same
architecture: `state` 39 to 40 s, FSC 0.5 / 0.143 at 4.29 / 3.75 Å, directions within 6 / 12 degrees 0.90 / 0.92;
`geom` 29 to 30 s, 4.60 to 6.53 / 3.89 to 4.03 Å, 0.66 to 0.75 / 0.75 to 0.82, mirror-aware 0.89, 7 to 14 % left
at the mirror. This run on bgal: `state` 56.7 to 57.9 s, 4.29 / 3.63 to 3.75 Å, 0.904 / 0.919 to 0.921; `geom`
46.5 to 46.9 s, 4.80 / 3.84 to 4.03 Å, 0.684 to 0.696 / 0.780 to 0.791, mirror-aware 0.884 to 0.892, 10 % at the
mirror. The maps and the poses repeat. The wall times do not: under `nparts=0` both arms take 17 s longer than
with the layout by hand, and the difference between them is the same 10 to 11 s, the registration pass that
`state` alone runs. `cont` after a student had not been measured before.

The reading script was checked against `validate_pose_student`'s own reads of the three starts (direction within
6 and 12 degrees, in-plane median) to the digits it prints, and each pose against its symmetry mates.

## 10. Not run, not verified

- Linux and CUDA (the plan leaves them out). Another `student_arch` than the default. A second start a set: the
  seeds vary the refinement, not the student (ruling R6), and `cont` draws nothing, so its three seeds are one
  run timed three times.
- `cont` with `mlx=yes` beyond the one run on bgal.
- The arms at one common layout. Every timing is of the arm as SIMPLE laid it out, but for `state` on TRPV1 in
  the block.
- Why the planner refused `state` on TRPV1 in the block and admitted it in the challenge with more particles: not
  found by the run; found afterwards, section 12. The refused runs' records are kept
  (`K/runs/p1_trpv1_state_s<seed>/`).
- The timings were taken on the maintainer's machine in use: the TRPV1 runs' records show 37 to 51 GiB of its
  memory in use, the runs' own included, and the planner's admissions depend on the room it finds.

## 11. Open for Hans

1. **Decisions 3 to 10**, taken as proposed. The verdict stands under any speed bound and any shell rule up to
   five shells (section 2).
2. **`state` under `nparts=0` on TRPV1.** The default route with the planned layout was refused on the largest
   set, on an estimate of 18.6 GB for its one part and 23.2 GB for the master; run by hand in two parts, each part
   peaked at 9.2 GiB and the master at 10.4 GiB. It is the one case in 43 runs where an arm did not run as asked,
   and it is the route's.
3. **The planner's layouts.** On bgal `state` got 2 parts of 15 threads with one admitted at a time in most
   iterations and took 57 s, against 40 s at 3 parts of 10 threads by hand in the earlier record.
4. **`cont` with `mlx=yes`.** On bgal, one run: 34.5 s against 54.9 s on the host with the same crossings and
   direction shares; the pose solve stays on the host, the reconstruction goes to the card. It would be 46 % below
   `state` there. It does not change the verdict, which `cont` loses on TRPV1's map and time, but decision 7 times
   `cont` in its slower form.
5. **The FSC is not the same measure across the arms.** `geom` and `cont` refine each half of the unseen particles
   against the teacher's half map (other particles); `state` refines against halves reconstructed from the unseen
   particles themselves. On streptavidin `cont` has the finer FSC and fewer directions near the reference. The
   direction shares are read against one reference for every arm.
6. **Few particles carry a cone**, none on streptavidin, so `geom` after this student is mostly a search within
   10 degrees of the stored direction without the mirror, and the plan's cone-miss measure counts next to nothing.
7. **`geom` on TRPV1 is slower than `state`** in both the block and the challenge (an iteration of 16 to 26 s
   against 11 to 19 s), with the card busy for 0.11 of its parts' time against 0.36 to 0.38.

For the push review, as for a commit: no boundary moved and no check was weakened; nothing users see changes; the
decisions the request did not settle are those of section 7.

## 12. After the run: why the layout planner refused `state` on TRPV1 (2026-12-26)

Found in the session that read the run, on the run's frozen install (`3c64714fd`) and its TRPV1 start. No source
file changed.

- **The cause.** The estimator charges a part for the project's particle records, not for the particles it can
  sample: `updated_ptcls` (`src/main/resources/simple_refine3D_demand.f90`) takes `params%nptcls`, which is the
  segment's record count (`get_n_records`, `simple_parameters_phases.f90`). TRPV1's start holds 35,645 records of
  which 23,504 are selected; the other 12,141 have state 0 (the student's 12,000 training particles and 141
  unselected before). A part's particle buffer and spectra were charged for 52 % more particles than it reads.
- **The test.** The same start pruned to its selected particles (`prune_project`: 35,645 to 23,504 records), the
  refused command line unchanged, seed 2: the planner chose 2 parts of 15 threads at a headroom of 66.3 GB, where it
  had chosen 1 of 30 at 65.6 GB with the records, and the run ended normally in 93.7 s. One run.
- **Why the challenge was admitted.** There `update_frac` is on (25,000 of 32,504), so the charge was
  0.769 x 35,645 = 27,416 particles: fewer than the block's 35,645 although more particles were refined.
- **Why it stopped instead of running slower.** With the records counted, two lanes did not fit at the start, so
  the plan fell to one lane of 30 threads holding every particle. A plan gives the master's cache whatever is left
  (its line reads "host 65.6/65.6 GB"), so it has no room to spare, and an admission can only drop lanes. At the
  first iteration one lane no longer fitted, by under 1 GB by my arithmetic from the records, and with one lane
  there was nothing to drop.
- **The message misleads.** "a part needs 18.6 GB ... the master 23.2 GB" against "the headroom of 65.8 GB" are the
  host bytes of a CPU lane and of the master; their sum is 41.8 GB. What failed was the charge with the device's
  bytes on shared memory: a lane's host bytes times 1.1 plus 17.7 GB of device and cache, and the master's device
  steps beyond that. The master's 23.2 GB holds 15.8 GB of its footprint at that moment, of which 5.0 GB is
  resident: the rest is the card's memory of the reprojection model, which the footprint still counts and which is
  gone by the end of the parts' wait (0.2 GB). The headroom is credited the same bytes, so this cancels.
- **Not verified.** Which terms of a lane's charge are too high. In every planned run here the admission took one
  lane of two in most iterations, which is why the planned layouts are slower than those by hand (bgal 57 s against
  40 s; TRPV1 pruned 93.7 s against 78.7 s with both parts at once). By hand at 2 x 15 the run read 9.2 GiB resident
  a part and an allocator peak of 6.8 GB on the card, against a charge near 28.8 GB a lane (host 11.6 GB times 1.1,
  device 16.1 GB of which 7.7 GB is the cache's limit). Whether an unselected record costs a part anything.

## 13. The planner and the particle store after Hans's ruling (2026-12-26)

Ruling: no particle count may stop a run, only selected particles count, the particle store takes what memory
is left beside everything else, and the batch size may be cut if needed. Source change in the checkout, unstaged,
on `3c64714fd`; contract in `AI_notes/policies/resources_policy.md`.

- **What changed.** Every refine3D planning entry takes the selected count (`count_state_gt_zero`). A part's image
  buffer or kept spectra is a spare host term that the plan grants from the room and the part's allocation record
  carries. The buffer and the spectra store fill in part (the first particles of the pass that fit); the batches
  outside are read from the stacks. An admission keeps the lanes and shrinks the stores.
- **TRPV1, the refused command unchanged on the unpruned start, seed 2.** Planned 2x15, ended normally in 91.7 s
  (pruned before the change: 93.7 s; by hand 2x15 now: 76.3 s). In four of five iterations the admission still
  took one lane of two; in the third it kept both with empty stores (0.0 of 3.4 GB a lane).
- **A store filled in part gives the same result.** With a temporary cap of 40 % of the particles (not in the
  tree), two parts by hand on the card: bgal `solve3D` in c1 (198 passes on kept spectra) and TRPV1 `refine3D_auto`
  (10 passes on the image buffer) wrote particle records identical to the uncapped runs (same checksum of
  `print_project_field`), in 79.4 s against 74.4 s and 73.3 s against 76.3 s. One run each.
- **Tests.** `unit_parallel suite=resource_plan` 745 of 745 (new: `test_particle_store`,
  `test_planned_particle_counts`), `suite=particle_memory` 14 of 14 (new: `test_buffer_in_part`), the spectra's fit
  in its suite; with the store planted as a fixed charge three assertions fail ("two million selected particles
  have a plan"). Fast gate 15 of 15, static gate passes, macOS Release with MLX.
- **Still charged per particle.** A lane's charge beside its store grows by 776 bytes a particle of its part in the
  test's case (box 300, crop 160): the sigma2 rows of every record of the plan's range and the reconstruction's
  per-particle arrays. Two million particles on 22 lanes is 1.5 GB a lane; this is the next term to make spare or
  to count on the part's own particles.
- **Not done.** The 2D estimator (`simple_refine2D_demand.f90`) still counts records and charges a fixed buffer.
  `plan_children` counts records. The plan does not cut the batch size (a part already cuts its batch to its
  budget). The admission's drop to one lane of two, the reason planned layouts are slower than by hand, is
  unchanged. Not run: Debug, a build without MLX, Linux, CUDA, `mlx=no` on real data, a stage-1 start that reads
  the selected count from the project (`selected_ptcls`).

## 14. Why a planned run admitted one lane of two, and the fix (2026-12-27)

Asked by Hans after section 13. Source change in the checkout, unstaged, on top of section 13's.

- **Measured at each admission of the planned TRPV1 run** (a temporary printout, removed). Headroom 60 to 69 GB;
  two lanes were charged 50.1 GB and the master 11.7 to 23.7 GB, so two lanes missed by 1 to 10 GB in every
  iteration after the first.
- **Cause 1: a lane's MLX cache limit was charged whole.** 7.7 GB a lane, one more working set, of which the lanes
  used 2.4 to 5.3 GB. Now spare on unified memory for refine3D: the plan keeps a lane with half its cap
  (`RES_CACHE_PLAN_FRAC`), an admission down to the floor of 0.25 GiB.
- **Cause 2: the master's device steps were charged beside the lanes' whole host bytes.** With two lanes admitted
  this left the PCG's cache 0.25 to 0.4 GB and its assembly took 27.6 s against 17.1 s by hand. The survey reads
  the idle lanes at 0.2 to 0.3 GB in all, so a refine3D lane is now charged its store alone meanwhile. Assembly
  18.0 to 19.9 s.
- **Cause 3: the master's footprint counted freed device memory.** 15.8 to 16.3 GB at the first admission of each
  refine3D run, with 4.9 GB resident and no bytes in MLX. What it holds is now capped by its resident set.
- **The lane count.** The plan takes the most lanes that fit, not the most with whole stores (section 13's rule):
  with whole stores preferred, a headroom of 60 GB planned 1x30 and the iterations took 64.7 s.
- **Result, TRPV1, the refused command, seed 2, one run each on a Mac with 26 to 33 GB in use by other programs.**
  Every iteration admits all its lanes (registration 3x10, the rest 2x15). 84.3 s and 87.6 s, against 91.7 s
  before and 76.3 s by hand at 2x15; the iterations take 58.4 s and 60.7 s against 55.2 s by hand. The particle
  records are identical to the by-hand run's (same checksum). bgal `solve3D` in c1 planned: 6x5, all admitted in
  every iteration, 97.0 s and 102.1 s, records identical to the by-hand 2x15 run's, which took 74.4 s.
- **What is left of the gap.** The layouts, not the admission: the start-up and final reconstructions run on six
  lanes of five threads, and bgal's stages run 6x5 where 2x15 by hand is faster (iterations 71.6 s against
  54.5 s). In four of five TRPV1 iterations the stores are empty: the lanes' caches take the room first.
- **Tests.** `unit_parallel suite=resource_plan` 766 of 766 (new: `test_admission_released`); with the old charges
  planted twelve of its assertions fail. Fast gate 15 of 15, static gate passes. The 2D and FLEX plans are
  unchanged (their tests pass untouched). Not run: Debug, no MLX, Linux, CUDA, several states, lanes that assemble.

## 15. One store policy with the 2D store (2026-12-27)

Sections 13 and 14 met the 2D particle store that came from origin the same day (`af76b90e4`): two ways to size one
store. The maintainer agreed one policy, written in `particle_store.md` ("The policy of 2026-12-27") with its checks,
and as the contract in `resources_policy.md` ("The particle store"). For the 3D planner of this report it means:

- the grant of section 13 stays, and the matcher now also leaves what its pass is charged as it stands
  (`ptcl_store_budget`), so a pass that has grown since the plan takes it from its store, not from the node;
- a 3D lane is charged what its process holds at a pass's start (`lane_held_bytes`) and a card part's upload, as a
  2D lane is: 0.32 GB and 1,500 bytes a record, which sections 12 to 14 left out;
- the particle records of the planned TRPV1 and bgal runs are unchanged (`a6b183cc`, `c9e06959`).

Timed on a free M5 afterwards, the planned TRPV1 run takes 80.3 and 80.9 s on two lanes of 15 threads, against 84 to
88 s in section 14. Two other runs took 89.7 and 89.3 s on one lane of 30: the second stage's plan saw 39.7 and 39.9 GB
where the others saw 63.8 to 64.1 GB, because the lanes of the first stage had not yet given their memory back when
the node was surveyed. The grant order was timed in the same block (`particle_store.md`): the cache first stays.
The lanes now answer a run's end and the pool waits for them: six runs of six then planned two lanes.
