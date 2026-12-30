# After the pose student's prediction: which refinement? A test plan

Finished, 2026-12-26: the measurement is complete and has its verdict ([report](refine_after_prediction_test_report.md)).
Decisions 3 to 10 were taken as proposed and wait for Hans's read. The status below is the plan's own, as written.

Status, 2026-12-26: launched on the M5 at Hans's word ("Launch it") as the run `refine_after_pred`, on master
`3c64714fd`, and carried out the same day: the four phases are done, and the
[report](refine_after_prediction_test_report.md) has the verdict (`state` is the route by decisions 3 to 5) and
what is open. Decisions 1 and 2 are Hans's; 3 to 10 are taken as proposed and he rules on them at the read. A
measurement only: no source file changes. Depends on: `predict_poses` with its alignment on the card (`703dfa05c`;
validated: yes on the M5, not on Linux or CUDA), the view solve of `refine3D_auto` on the card (validated: yes),
`refine3D_auto refine=cont` (validated: yes on the host; it has no route on the card). Background:
[future directions](../planned/polar_student_future_directions.md), section 5.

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
| `AI_notes/notes/planned/refine_after_prediction_test.md` | Progress | 0, 1, 2, 3 |
| `AI_notes/notes/planned/refine_after_prediction_test_report.md` | the report (new) | 3 |
| `AI_notes/notes/README.md` | the index row | 3 |

## Progress

(one entry per phase, written by the run)

### Phase 0, the base and the starts (2026-12-26): done

Paths below are under the run's root `/Users/hael/agent_runs/refine_after_pred`; `K` is `scratch/keep` there.
Files changed in the repository: this note. No source file, no commit.

**Rulings applied** (the maintainer's, `spec/rulings.md` of the run; first use recorded here).
R1: the M5, one driver alive (`refine_after_pred` alone, checked before the build and before each block of runs),
`uptime` in every log; `~/src/SIMPLE` read only (its `.deps/` and mlx-fortran clone copied). R2: the base is the
copy's HEAD; mlx-fortran is this phase's export. R3: decisions 3 to 10 as proposed; every run's row carries its wall
time, both crossings and their shells. R4: no row added to the file table. R5: the bounds this phase set are listed
under "Readings". R6: one start a set, at seed 1. R7: no MLX or OpenMP variable set; every run starts with
`env -u MLX_ENABLE_TF32 -u MallocNanoZone`. R8: three single runs, and one extra run named as such below.

**The commit and the machine.** SIMPLE `3c64714fd03c7cb43edb3b221b3990b05398999b` (master, the working tree
differing by this note alone). mlx-fortran `bb8a7ce74780bb6b0dd78766b3802def2ecf60ce`, exported from
`~/src/SIMPLE/.deps/mlx/src`; it builds its own MLX 0.32.5 and mlx-c 0.8.0 (Homebrew's `mlx 0.32.4`, `mlx-c 0.8.0`
are not linked). Apple M5 Ultra, 30 cores (10 Super, 20 Performance), 96 GB, macOS 27.2.1. Compiler: the
repository's Pixi environment, conda-forge gfortran 15.3.0-8 and clang 23.1.7 (Homebrew's gfortran 16.2.0 and
cmake 4.5.1 are on the machine and were not used). 280 GB free at the start, 268 GB at the end. Load at the start
2.91.

**The build.** A copy of the tree (`K/src_pixi`), Release with tests and MLX, configured by hand inside the copy's
Pixi environment (`K/tools/p5_pixi_build.sh on`; tree `K/builds/pixi_on`): 0 warnings, the fast gate 15 of 15 with
`check_tree` passing (`K/builds/pixi_on.logs/`). Frozen install `K/frozen/base` (`simple_exec` md5
`4359179f312c7a8ee8c470530bd3155e`); every run names it. `prg=info_machine` reports the GPU "usable: yes, custom
kernels included" (Metal, 77.8 GiB to plan with; `K/runs/info_machine/info_machine.log`). Nothing is rebuilt after
this.

**The sets and the starts.** The prepared projects of the run `students_card` were copied
(`K/sets/prep_<set>/1_solve3D/input.simple`) and open; their stacks stay where the projects name them, read only:
`~/data/bgal/DAT/sumstack.mrc`, `~/data/10335-streptav/Micrographs/stack_*_shiny.mrcs` (405 stacks),
`~/data/trpv1/flipnew.mrc`. A start is `SIMPLE_SEED=1 simple_exec prg=validate_pose_student projfile=<posed>
projfile_ref=<posed> nsample=<n> mskdiam=<d> pgrp=<pg> nthr=24 mlx=yes` (every key is an input of the program,
`simple_ui_solve3D.f90:69-108`; `student_arch` is the default, `volume`). It leaves
`K/runs/start_<set>/1_validate_pose_student/predict/unseen_particles.simple` and
`teacher/recvol_state01{,_even,_odd}.mrc`. The reference of an unseen particle is its record in the posed project.

| Set | Point group, `mskdiam` | Training, unseen | Start's wall (s) | Unseen with a cone | Start's direction within 6 / 12 deg of the reference | At the mirror (within 12 deg of the antipode alone) | In-plane median (deg) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | d2, 180 | 1,000, 1,756 | 30.4 | 660 (37.6 %) | 0.836 / 0.892 | 9 | 1.95 |
| streptavidin | d2, 85 | 5,000, 1,821 | 14.3 | 0 | 0.182 / 0.413 | 105 | 25.41 |
| TRPV1 | c4, 175 | 12,000, 23,504 | 172.3 | 336 (1.4 %) | 0.604 / 0.813 | 1,163 | 2.11 |

The streptavidin student seeds no particle (its confidence threshold came out at 1.0), and its start is far from the
reference for most particles: it is already a hard start. The starts ran at a load of 7.6 to 9.9, just after the
build; they are not timed runs.

**The cone, from the source.** `predict_poses` writes a particle's cone in degrees into its record (`cone`,
`simple_strategy_pose_student.f90:1308`): the student's radius, at least the grid's spacing, for a seeded particle
(lines 1293, 1297), and 0 for one that is not seeded. Under the view solve the `geom` arm takes, for a particle
with a cone, at most `topk` (3 by default) bank directions nearest the stored direction or its mirror and within
the cone of either, and draws one uniformly; for a particle without a cone it takes, as many at most, those within
`athres_cont` (10 degrees) of the stored direction, no mirror, and the nearest one when none is inside
(`simple_eul_prob_tab_neigh.f90:515-532`, `nearest_cone_views` in `simple_eul_prob_tab_utils.f90:2909-2952`,
`cone_view_dist` 2895-2905, `cone_members` 425-461 for the map path). The mirror view is the antipodal direction
(`euler_mirror`, `simple_ori_utils.f90:387`). Distances are minimized over the point group (`sym_dists`).

**Cone misses, counted from the starts' records** (`K/tools/r3d_read.py cone`, results `K/dumps/cone_<set>.json`).

| Set | With a cone | Cone misses (reference outside the cone and its mirror) | Reference in the mirror half alone | Without a cone | Of those, reference beyond 10 deg | Both classes |
| --- | --- | --- | --- | --- | --- | --- |
| bgal | 660 | 1 | 0 | 1,096 | 211 | 212 of 1,756 |
| streptavidin | 0 | 0 | 0 | 1,821 | 1,197 | 1,197 of 1,821 |
| TRPV1 | 336 | 3 | 5 | 23,168 | 5,276 | 5,279 of 23,504 |

**The arms' command lines**, checked against `exec_refine3D_auto` and the UI (`simple_commanders_refine3D.f90:52-94`,
`simple_ui_refine3D.f90:175-264`): `SIMPLE_SEED=<s> simple_exec prg=refine3D_auto projfile=start.simple
vol1=<start>/teacher/recvol_state01.mrc mskdiam=<d> pgrp=<pg> nparts=0` plus, for `state`,
`refine=prob_neigh cont_view=lm prob_neigh_mode=state mlx=yes`; for `geom`, the same with `prob_neigh_mode=geom`;
for `cont`, `refine=cont`. `start.simple` is the run's own copy of the predicted project. No `nthr`. What the code
then does (`exec_refine3D_workflow`, lines 401-603): `state` with a `vol1` reconstructs its references from the
particles at their predicted poses (the map is handed to that reconstruction, where the source reads it for the
density support; not traced further) and runs one registration pass (`refine=greedy` over the bank of 1,000
directions) before its iterations; `geom` and `cont` refine against the map's halves at the full box. Every arm
updates every particle in every iteration (the unseen counts are below `nsample`'s 25,000); on bgal each ran 4
iterations, `state` 5 with its registration pass.

**One run an arm on bgal, seed 1** (`K/runs/p0_bgal_<arm>_s1`: `run.log`, `run_info.txt`, `time.txt`, `BENCH/`,
the FSC table, `ptcl3D.txt`, `measures.json`; the table `K/runs/p0_bgal_table.md`; in turn from the frozen install,
each after the one-minute load fell to 3.0 or less, nothing else of the run beside them). All ended normally.

| Arm | Load before, after | Wall (s) | Iterations; s each (mean); their sum (s) | Layout SIMPLE chose (parts x threads; parts admitted at once, with the count of the plan's log lines) | The parts' route; the reconstruction's | Corrected FSC 0.5 (Å; shell) | 0.143 (Å; shell) | Mean corrected FSC in the band | Direction within 6 / 12 deg | Within 12 deg, mirror-aware | Left at the mirror | In-plane median (deg; of those within 12 deg) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `state` | 2.83, 6.34 | 64.1 | 1 `greedy` + 4; 8.59; 42.9 | 2 x 15; 1 (5 lines), 2 (2) | card; card | 4.29; 76 | 3.63; 90 | 0.2931 | 0.904 / 0.919 | 0.923 | 7 | 0.33; 0.29 |
| `geom` | 2.96, 5.47 | 47.1 | 4; 9.05; 36.2 | 3 x 10; 2 (4), 3 (1) | card; card | 4.80; 68 | 3.93; 83 | 0.1730 | 0.697 / 0.780 | 0.884 | 183 | 0.93; 0.54 |
| `cont` (host, the block's form) | 2.95, 7.18 | 54.9 | 4; 10.96; 43.8 | 6 x 5; 6 (5) | host; host | 4.35; 75 | 3.67; 89 | 0.2736 | 0.870 / 0.894 | 0.899 | 9 | 0.38; 0.32 |
| `cont` with `mlx=yes` (the extra run) | 2.89, 3.29 | 34.5 | 4; 6.10; 24.4 | 2 x 15; 2 (5) | host; card | 4.35; 75 | 3.67; 89 | 0.2748 | 0.870 / 0.894 | 0.899 | 9 | 0.39; 0.32 |

The robustness measure on these runs: of the 1 cone miss, each arm ends within 12 degrees of the reference (one
particle shows nothing); of the 211 particles without a cone whose reference lies beyond 10 degrees, `state` ends
80 within 12 degrees of it, `geom` 27, `cont` 30 (either form). Largest resident size of a process of the run
(`time -l`): 8.5, 8.0, 12.1 and 7.9 GiB. The card was busy for 0.20 of `state`'s and 0.06 of `geom`'s parts' time
(the mean of the parts' `GPU device busy fraction`).

**`refine=cont` and `mlx=yes`.** The key is accepted. The pose solve stays on the host in every part
(`match3D compute route: CPU (mlx=yes: this pass has no GPU route)`), and so does the reprojection model
("a Cartesian pass's model has no GPU form"); the reconstruction (the PCG assembly, the child reconstructions) goes
to the card, and the plan lays out 2 parts of 15 threads in place of 6 of 5. On bgal the direction shares are the
same to four digits and the map has the same crossings (the band's mean 0.2748 against 0.2736), in 34.5 s against
54.9 s: the assembly of an iteration takes 3.7 s on the card against 7.4 s on the host, and the parts 2.1 s against
3.1 s. The block uses the host form, as
decision 7 says. **For Hans:** on this one run the form with `mlx=yes` is 46 % below `state`'s wall time, the host
form 14 %; decision 3's bound of 30 % lies between them, so the verdict on `cont` may turn on decision 7. A repeat
of the `cont` arm with `mlx=yes` would be 12 runs; the run does not make them (ruling R8).

**The bands.** bgal: the shells 76 to 90, 4.2947 to 3.6267 Å, 15 shells, from `p0_bgal_state_s1`; frozen in
`K/bands.txt`. Streptavidin and TRPV1: see the second reading below.

**Readings and bounds set by the run.**

1. *The robustness measure.* As section 4 words it, the measure rests on 1, 0 and 3 particles, because few
   particles carry a cone (38 %, none and 1.4 %). For a particle without a cone `geom`'s neighbourhood is 10
   degrees about the stored direction, and `cont`'s bound is the same angle. The tables therefore give two classes,
   never added silently: the cone misses as worded, and the particles without a cone whose reference direction
   lies beyond `athres_cont` (10 degrees). The second class is what carries the measure.
2. *The bands of streptavidin and TRPV1.* Decision 9 takes a band from `state` at seed 1, and R8 allows no run on
   those sets in this phase. Their band is the same rule applied to the block's first run of the set
   (`state`, seed 1, which the queue runs first), written into `K/bands.txt` when that run ends and before any
   other run of the set is read.
3. *One extra run* (R8's diagnosis of a finding): `cont` with `mlx=yes` on bgal, which the phase's notes ask for.
4. *No arm was timed on TRPV1.* The length of the block is told well enough from bgal: an iteration there is 1 s of
   model, 3 to 4 s of parts and 4 to 7 s of assembly, and TRPV1 has 13.4 times the particles at the same box
   (256). Expected: bgal and streptavidin about a minute a run, TRPV1 3 to 8 minutes a run, a wait of 1 to 3
   minutes for the load before each; **the block of 27 runs 1.5 to 4 hours.**
5. *The layout is not the same for the arms, and not the earlier one.* With `nparts=0` SIMPLE gave `state` 2
   parts of 15 threads and admitted one at a time in most iterations, `geom` 3 of 10 with two at a time, `cont`
   6 of 5 on the host. With 3 parts of 10 threads set by hand the earlier record has `state` at 39 to 40 s and
   `geom` at 29 to 30 s on this set; here they took 64.1 and 47.1 s. Decision 7 stands; the layouts and the
   admitted parts are in every run's row.

**The reading script.** `K/tools/r3d_read.py` (extended from the earlier run's): the wall time (`time.txt`), the
log's `Execution time`, the iterations by mode and their seconds (`REFINE3D_STRATEGY_BENCH.txt`), the layout and
the routes (the log's `RESOURCES` and `COMPUTE ROUTE` lines, the parts' records), both crossings with their shells
and the band's mean (`rec_final_state01_fsc.tsv`), and against the reference dump the direction shares, the
mirror-aware share, the in-plane median and the two classes of the robustness measure; it folds any `c<n>` and
`d<n>`. Checked: each pose against itself and its symmetry mates (500 poses, d2 and c4, no failure), and against the
validator's own reads of the starts (committed direction within 6 and 12 degrees, in-plane median within 6
degrees): bgal 0.8360, 0.8924, 1.56 against the script's 0.83599, 0.89237, 1.5642; streptavidin 0.1823, 0.4130,
3.78 against 0.18232, 0.41296, 3.7799; TRPV1 0.6042, 0.8134, 1.66 against 0.60424, 0.81339, 1.6579.

**Exit.** The commit and the machine: recorded above. Three starts on disk: `K/runs/start_{bgal,strep,trpv1}`, each
ended with status 0. Three runs on bgal ended normally with every measure of section 4 read: the table above.
The cone-miss counts: the table above. The bands: bgal's frozen, the other two by reading 2. Bulky outputs of the
four runs were deleted after their rows were written; their logs and records stay. No job of the run is left
running.

### Phase 1, the block (2026-12-26): done

Paths are under the run's root `/Users/hael/agent_runs/refine_after_pred`; `K` is `scratch/keep` there. Files
changed in the repository: this note. The block is one queue (`K/tools/p1_queue.sh`, log
`scratch/logs/p1_queue.log`): the sets bgal, streptavidin, TRPV1; within a set the seeds 1, 2, 3; within a seed the
arms `state`, `geom`, `cont` in turn from the frozen install `K/frozen/base`, each started when the one-minute load
had fallen to 3.0 or less, with nothing else of the run beside it. A run is `K/runs/p1_<set>_<arm>_s<seed>`
(`run.log`, `run_info.txt`, `time.txt`, `BENCH/`, the FSC table, `ptcl3D.txt`, `measures.json`), with a `.done` and
a `.wait` file beside it; its maps and projects are deleted once its records are dumped. The command lines, the
start of each set, the reference and the two classes of the robustness measure are those of Phase 0's entry. A set's
tables: `K/runs/p1_<set>_table.md` (the reading script's) and `K/runs/p1_<set>_summary.md` (below). In the second
table of a set a shell marked `!` is more than one shell coarser than `state`'s of the same seed and outside
`state`'s range over the seeds; decision 3 and decision 4 are read as written.

**bgal** (d2, 1,756 unseen particles; 16:00 to 16:18; band: the shells 76 to 90, frozen in Phase 0).

| Arm, seed | Load before, after | Wall (s) | Iterations; s each (mean) | Parts x threads; the parts' route | The plan in the log (count of lines) | Corrected FSC 0.5 (Å; shell) | 0.143 (Å; shell) | Mean corrected FSC in the band | Direction within 6 / 12 deg | Within 12 deg, mirror-aware | Left at the mirror | In-plane median (deg; of those within 12 deg) | Cone misses ending within 12 deg | Without a cone and beyond 10 deg: ending within 12 deg |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `state`, 1 | 2.73, 5.25 | 56.7 | 1 `greedy` + 4; 7.29 | 2 x 15; GPU (mlx=yes) | 2x15 GPU parts 2 admitted 1 (x4); 2x15 GPU parts 2 admitted 2 (x3) | 4.29; 76 | 3.63; 90 | 0.2931 | 0.904 / 0.919 | 0.923 | 7 | 0.33; 0.29 | 1 of 1 | 80 of 211 (0.379) |
| `state`, 2 | 2.99, 6.25 | 57.0 | 1 `greedy` + 4; 7.48 | 2 x 15; GPU (mlx=yes) | 2x15 GPU parts 2 admitted 1 (x4); 2x15 GPU parts 2 admitted 2 (x3) | 4.29; 76 | 3.75; 87 | 0.2747 | 0.904 / 0.919 | 0.924 | 9 | 0.34; 0.29 | 1 of 1 | 81 of 211 (0.384) |
| `state`, 3 | 2.73, 4.01 | 57.9 | 1 `greedy` + 4; 7.64 | 2 x 15; GPU (mlx=yes) | 2x15 GPU parts 2 admitted 1 (x5); 2x15 GPU parts 2 admitted 2 (x2) | 4.29; 76 | 3.75; 87 | 0.2785 | 0.905 / 0.921 | 0.925 | 7 | 0.33; 0.29 | 1 of 1 | 80 of 211 (0.379) |
| `geom`, 1 | 2.90, 5.89 | 46.5 | 4; 9.10 | 3 x 10; GPU (mlx=yes) | 3x10 GPU parts 3 admitted 2 (x3); 3x10 GPU parts 3 admitted 3 (x2) | 4.80; 68 | 3.93; 83 | 0.1730 | 0.696 / 0.780 | 0.884 | 183 | 0.93; 0.54 | 1 of 1 | 27 of 211 (0.128) |
| `geom`, 2 | 2.93, 4.87 | 46.9 | 4; 8.99 | 3 x 10; GPU (mlx=yes) | 3x10 GPU parts 3 admitted 2 (x4); 3x10 GPU parts 3 admitted 3 (x1) | 4.80; 68 | 4.03; 81 | 0.1462 | 0.689 / 0.781 | 0.888 | 187 | 0.95; 0.56 | 1 of 1 | 26 of 211 (0.123) |
| `geom`, 3 | 2.96, 4.95 | 46.5 | 4; 9.03 | 3 x 10; GPU (mlx=yes) | 3x10 GPU parts 3 admitted 2 (x4); 3x10 GPU parts 3 admitted 3 (x1) | 4.80; 68 | 3.84; 85 | 0.1827 | 0.684 / 0.791 | 0.892 | 177 | 0.97; 0.58 | 1 of 1 | 30 of 211 (0.142) |
| `cont`, 1 | 2.82, 6.94 | 55.1 | 4; 10.98 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 6 (x5) | 4.35; 75 | 3.67; 89 | 0.2736 | 0.870 / 0.894 | 0.899 | 9 | 0.38; 0.32 | 1 of 1 | 30 of 211 (0.142) |
| `cont`, 2 | 2.89, 8.96 | 54.4 | 4; 10.86 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 6 (x5) | 4.35; 75 | 3.67; 89 | 0.2736 | 0.870 / 0.894 | 0.899 | 9 | 0.38; 0.32 | 1 of 1 | 30 of 211 (0.142) |
| `cont`, 3 | 2.89, 8.73 | 54.5 | 4; 10.86 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 6 (x5) | 4.35; 75 | 3.67; 89 | 0.2736 | 0.870 / 0.894 | 0.899 | 9 | 0.38; 0.32 | 1 of 1 | 30 of 211 (0.142) |

| Arm | Runs ended | Wall (s), seeds | Mean | Ratio to `state`'s mean | Decision 3: faster (more than 30 % below) | Shells of the 0.5 crossing, seeds | Of the 0.143 crossing | Decision 4: holds the map | Mean FSC in the band, seeds | Within 12 deg, seeds | Without a cone and beyond 10 deg, share ending within 12 deg, seeds | In-plane median, seeds |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `state` | 3 of 3 | 56.7, 57.0, 57.9 | 57.2 | 1.000 | - | 76, 76, 76 (range 76 to 76) | 90, 87, 87 (range 87 to 90) | - | 0.2931, 0.2747, 0.2785 | 0.919, 0.919, 0.921 | 0.379, 0.384, 0.379 | 0.33, 0.34, 0.33 |
| `geom` | 3 of 3 | 46.5, 46.9, 46.5 | 46.6 | 0.815 | no | 68!, 68!, 68! | 83!, 81!, 85! | no | 0.1730, 0.1462, 0.1827 | 0.780, 0.781, 0.791 | 0.128, 0.123, 0.142 | 0.93, 0.95, 0.97 |
| `cont` | 3 of 3 | 55.1, 54.4, 54.5 | 54.7 | 0.956 | no | 75, 75, 75 | 89, 89, 89 | yes | 0.2736, 0.2736, 0.2736 | 0.894, 0.894, 0.894 | 0.142, 0.142, 0.142 | 0.38, 0.38, 0.38 |

On bgal `cont`'s three runs are the same run: the Cartesian solve draws nothing, so the seed changes nothing in it
(the wall times differ by 0.7 s). `state` at seed 1 repeats Phase 0's run to every digit read, in 56.7 s against
64.1 s there (one part admitted at a time in four of the layout plan's seven lines here, in five there).

**Streptavidin** (d2, 1,821 unseen particles, none with a cone; 16:18 to 16:29). The band, from `p1_strep_state_s1`
as it ended and before any other run of the set was read: the shells 31 to 36, 4.4263 to 3.8116 Å, 6 shells
(`K/bands.txt`).

| Arm, seed | Load before, after | Wall (s) | Iterations; s each (mean) | Parts x threads; the parts' route | The plan in the log (count of lines) | Corrected FSC 0.5 (Å; shell) | 0.143 (Å; shell) | Mean corrected FSC in the band | Direction within 6 / 12 deg | Within 12 deg, mirror-aware | Left at the mirror | In-plane median (deg; of those within 12 deg) | Cone misses ending within 12 deg | Without a cone and beyond 10 deg: ending within 12 deg |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `state`, 1 | 2.82, 3.39 | 12.8 | 1 `greedy` + 4; 1.41 | 5 x 6; GPU (mlx=yes) | 5x6 GPU parts 5 admitted 5 (x7) | 4.43; 31 | 3.81; 36 | 0.3149 | 0.382 / 0.530 | 0.568 | 69 | 9.72; 2.62 | 0 of 0 | 492 of 1197 (0.411) |
| `state`, 2 | 3.00, 3.73 | 11.7 | 1 `greedy` + 4; 1.28 | 5 x 6; GPU (mlx=yes) | 5x6 GPU parts 5 admitted 5 (x7) | 4.43; 31 | 3.61; 38 | 0.3308 | 0.393 / 0.539 | 0.572 | 59 | 9.15; 2.72 | 0 of 0 | 501 of 1197 (0.419) |
| `state`, 3 | 2.82, 3.23 | 12.0 | 1 `greedy` + 4; 1.34 | 5 x 6; GPU (mlx=yes) | 5x6 GPU parts 5 admitted 5 (x7) | 4.43; 31 | 3.71; 37 | 0.3140 | 0.386 / 0.524 | 0.562 | 68 | 9.84; 2.75 | 0 of 0 | 484 of 1197 (0.404) |
| `geom`, 1 | 3.00, 3.52 | 9.8 | 4; 2.03 | 6 x 5; GPU (mlx=yes) | 6x5 GPU parts 6 admitted 6 (x5) | 6.24; 22 | 3.92; 35 | 0.4064 | 0.277 / 0.415 | 0.476 | 111 | 21.17; 3.55 | 0 of 0 | 185 of 1197 (0.155) |
| `geom`, 2 | 2.97, 3.20 | 9.5 | 4; 1.97 | 6 x 5; GPU (mlx=yes) | 6x5 GPU parts 6 admitted 6 (x5) | 4.29; 32 | 3.92; 35 | 0.4136 | 0.286 / 0.414 | 0.468 | 99 | 20.16; 3.22 | 0 of 0 | 179 of 1197 (0.150) |
| `geom`, 3 | 2.88, 5.60 | 9.4 | 4; 1.93 | 6 x 5; GPU (mlx=yes) | 6x5 GPU parts 6 admitted 6 (x5) | 4.29; 32 | 3.81; 36 | 0.4097 | 0.278 / 0.420 | 0.479 | 109 | 20.30; 3.46 | 0 of 0 | 171 of 1197 (0.143) |
| `cont`, 1 | 2.78, 3.27 | 9.1 | 4; 1.84 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 6 (x5) | 4.04; 34 | 3.61; 38 | 0.5325 | 0.321 / 0.435 | 0.485 | 92 | 18.04; 1.76 | 0 of 0 | 205 of 1197 (0.171) |
| `cont`, 2 | 2.70, 3.30 | 9.1 | 4; 1.83 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 6 (x5) | 4.04; 34 | 3.61; 38 | 0.5325 | 0.321 / 0.435 | 0.485 | 92 | 18.04; 1.76 | 0 of 0 | 205 of 1197 (0.171) |
| `cont`, 3 | 2.96, 3.28 | 9.1 | 4; 1.84 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 6 (x5) | 4.04; 34 | 3.61; 38 | 0.5325 | 0.321 / 0.435 | 0.485 | 92 | 18.04; 1.76 | 0 of 0 | 205 of 1197 (0.171) |

| Arm | Runs ended | Wall (s), seeds | Mean | Ratio to `state`'s mean | Decision 3: faster (more than 30 % below) | Shells of the 0.5 crossing, seeds | Of the 0.143 crossing | Decision 4: holds the map | Mean FSC in the band, seeds | Within 12 deg, seeds | Without a cone and beyond 10 deg, share ending within 12 deg, seeds | In-plane median, seeds |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `state` | 3 of 3 | 12.8, 11.7, 12.0 | 12.2 | 1.000 | - | 31, 31, 31 (range 31 to 31) | 36, 38, 37 (range 36 to 38) | - | 0.3149, 0.3308, 0.3140 | 0.530, 0.539, 0.524 | 0.411, 0.419, 0.404 | 9.72, 9.15, 9.84 |
| `geom` | 3 of 3 | 9.8, 9.5, 9.4 | 9.5 | 0.782 | no | 22!, 32, 32 | 35, 35!, 36 | no | 0.4064, 0.4136, 0.4097 | 0.415, 0.414, 0.420 | 0.155, 0.150, 0.143 | 21.17, 20.16, 20.30 |
| `cont` | 3 of 3 | 9.1, 9.1, 9.1 | 9.1 | 0.748 | no | 34+, 34+, 34+ | 38, 38, 38 | yes | 0.5325, 0.5325, 0.5325 | 0.435, 0.435, 0.435 | 0.171, 0.171, 0.171 | 18.04, 18.04, 18.04 |

A `+` marks a crossing more than one shell finer than `state`'s; it is counted as held. The runs of this set last
9 to 13 s, of which the iterations are 7 to 8 s: the fixed steps weigh as much as the search. `cont` ends with the
finer map by the FSC (0.5 at shell 34 against 31) and with fewer directions near the reference (0.435 within 12
degrees against 0.52 to 0.54). The two are not the same measure of the poses across the arms: `geom` and `cont`
refine each half of the unseen particles against the teacher's half map, made from 5,000 other particles, where
`state` refines against halves reconstructed from the 1,821 unseen particles themselves. The direction shares are
read against one reference for every arm.

**TRPV1** (c4, 23,504 unseen particles, 336 with a cone; 16:29 to 17:00).

*`state` was refused with `nparts=0`, in the three seeds* (`K/runs/p1_trpv1_state_s<seed>/run.log`, status 1 after
26 to 28 s). The children and the registration pass ran (its plan: 2 parts of 15 threads on the card); the
iterations' own plan then chose 1 part of 30 threads, and the admission of its first iteration stopped the run. The
log's last lines, seed 1 (seeds 2 and 3 the same with 65.7 and 65.6 GB):

    >>> RESOURCES        1x30 GPU, parts 1, admitted 1, host 52.8/52.8 GB, device 17.7/83.5 GB, assembly by the master
    >>> ITERATION      2
    >>> SHIFT PRIOR      median 24.68 px, 90th pct 24.68; disk search for 23504 of 23504 (23499 not yet centred)
    ERROR! no lane fits the headroom of 65.8 GB: a part needs 18.6 GB (particle buffer the largest term), the
    master 23.2 GB; simple_refine3D_strategy.f90; line:  2373

The cause is the layout plan's estimate, not the machine: three of three, with 37 to 38 GiB of the node's memory in use
as in the runs that were admitted. As the run's notes rule for a refused arm, `state` was then given by hand the
layout SIMPLE's plan had chosen and run for it on this set, `nparts=2 nthr=15` (its registration pass's; also
what the layout plan gave `geom` here), the other keys unchanged: `K/runs/p1_trpv1_state2x15_s<seed>`
(`K/tools/p1_trpv1_state.sh`, log `scratch/logs/p1_trpv1_state.log`), run after the set's `geom` and `cont` runs,
each after the load fell to 3.0 or less. They ended normally; the parts peaked at 9.2 GiB resident each and the
master at 10.4 GiB, the node's memory in use at 51 GiB. Two things follow for the reading of this set: `state`'s
two parts always ran at once, where the layout plan admitted `geom`'s one at a time in one or two of its five lines; and
decision 7 (`nparts=0` for every arm) does not hold for `state` here. The band, from `p1_trpv1_state2x15_s1` as it
ended and before any other run of the set was read: the shells 79 to 87, 3.9392 to 3.5769 Å, 9 shells.

| Arm, seed | Load before, after | Wall (s) | Iterations; s each (mean) | Parts x threads; the parts' route | The plan in the log (count of lines) | Corrected FSC 0.5 (Å; shell) | 0.143 (Å; shell) | Mean corrected FSC in the band | Direction within 6 / 12 deg | Within 12 deg, mirror-aware | Left at the mirror | In-plane median (deg; of those within 12 deg) | Cone misses ending within 12 deg | Without a cone and beyond 10 deg: ending within 12 deg |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `state`, 1 | 2.99, 5.61 | 79.5 | 1 `greedy` + 4; 11.47 | 2 x 15; GPU (mlx=yes) | ? | 3.94; 79 | 3.58; 87 | 0.3145 | 0.838 / 0.894 | 0.912 | 421 | 0.59; 0.49 | 1 of 3 | 3462 of 5276 (0.656) |
| `state`, 2 | 2.81, 4.22 | 78.1 | 1 `greedy` + 4; 11.28 | 2 x 15; GPU (mlx=yes) | ? | 3.94; 79 | 3.62; 86 | 0.3002 | 0.838 / 0.894 | 0.911 | 396 | 0.60; 0.49 | 1 of 3 | 3463 of 5276 (0.656) |
| `state`, 3 | 2.82, 4.36 | 78.6 | 1 `greedy` + 4; 11.33 | 2 x 15; GPU (mlx=yes) | ? | 3.94; 79 | 3.58; 87 | 0.3040 | 0.837 / 0.894 | 0.912 | 419 | 0.60; 0.49 | 0 of 3 | 3479 of 5276 (0.659) |
| `geom`, 1 | 2.85, 6.75 | 86.4 | 4; 18.36 | 2 x 15; GPU (mlx=yes) | 2x15 GPU parts 2 admitted 1 (x2); 2x15 GPU parts 2 admitted 2 (x3) | 4.15; 75 | 3.89; 80 | 0.1315 | 0.631 / 0.797 | 0.850 | 1257 | 1.54; 0.94 | 2 of 3 | 988 of 5276 (0.187) |
| `geom`, 2 | 2.48, 5.01 | 87.3 | 4; 18.59 | 2 x 15; GPU (mlx=yes) | 2x15 GPU parts 2 admitted 1 (x2); 2x15 GPU parts 2 admitted 2 (x3) | 4.15; 75 | 3.70; 84 | 0.1553 | 0.630 / 0.797 | 0.849 | 1220 | 1.55; 0.95 | 0 of 3 | 982 of 5276 (0.186) |
| `geom`, 3 | 2.98, 5.76 | 83.5 | 4; 17.66 | 2 x 15; GPU (mlx=yes) | 2x15 GPU parts 2 admitted 1 (x1); 2x15 GPU parts 2 admitted 2 (x4) | 4.15; 75 | 3.75; 83 | 0.1554 | 0.629 / 0.798 | 0.850 | 1215 | 1.55; 0.98 | 0 of 3 | 986 of 5276 (0.187) |
| `cont`, 1 | 2.98, 13.51 | 134.9 | 4; 29.06 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 5 (x3); 6x5 CPU parts 6 admitted 6 (x2) | 4.09; 76 | 3.70; 84 | 0.1792 | 0.686 / 0.809 | 0.856 | 1094 | 0.78; 0.50 | 2 of 3 | 997 of 5276 (0.189) |
| `cont`, 2 | 2.64, 12.16 | 135.3 | 4; 29.15 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 5 (x3); 6x5 CPU parts 6 admitted 6 (x2) | 4.09; 76 | 3.70; 84 | 0.1792 | 0.686 / 0.809 | 0.856 | 1094 | 0.78; 0.50 | 2 of 3 | 997 of 5276 (0.189) |
| `cont`, 3 | 2.79, 16.00 | 136.4 | 4; 29.47 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 5 (x3); 6x5 CPU parts 6 admitted 6 (x2) | 4.09; 76 | 3.70; 84 | 0.1792 | 0.686 / 0.809 | 0.856 | 1094 | 0.78; 0.50 | 2 of 3 | 997 of 5276 (0.189) |

| Arm | Runs ended | Wall (s), seeds | Mean | Ratio to `state`'s mean | Decision 3: faster (more than 30 % below) | Shells of the 0.5 crossing, seeds | Of the 0.143 crossing | Decision 4: holds the map | Mean FSC in the band, seeds | Within 12 deg, seeds | Without a cone and beyond 10 deg, share ending within 12 deg, seeds | In-plane median, seeds |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `state` | 3 of 3 | 79.5, 78.1, 78.6 | 78.7 | 1.000 | - | 79, 79, 79 (range 79 to 79) | 87, 86, 87 (range 86 to 87) | - | 0.3145, 0.3002, 0.3040 | 0.894, 0.894, 0.894 | 0.656, 0.656, 0.659 | 0.59, 0.60, 0.60 |
| `geom` | 3 of 3 | 86.4, 87.3, 83.5 | 85.7 | 1.089 | no | 75!, 75!, 75! | 80!, 84!, 83! | no | 0.1315, 0.1553, 0.1554 | 0.797, 0.797, 0.798 | 0.187, 0.186, 0.187 | 1.54, 1.55, 1.55 |
| `cont` | 3 of 3 | 134.9, 135.3, 136.4 | 135.5 | 1.721 | no | 76!, 76!, 76! | 84!, 84!, 84! | no | 0.1792, 0.1792, 0.1792 | 0.809, 0.809, 0.809 | 0.189, 0.189, 0.189 | 0.78, 0.78, 0.78 |

On TRPV1 an iteration of `state` took 11 s, of `geom` 16 to 20 s and of `cont` 27 to 32 s; the card was busy for
0.38 of `state`'s parts' time and 0.11 of `geom`'s.

**The block in one table** (three-seed means; decisions 3 and 4 as written, per set).

| Set | `state` wall (s) | `geom` wall (s); ratio; faster; holds the map | `cont` wall (s); ratio; faster; holds the map | Direction within 12 deg: `state`, `geom`, `cont` | Without a cone and beyond 10 deg, ending within 12 deg: `state`, `geom`, `cont` |
| --- | --- | --- | --- | --- | --- |
| bgal | 57.2 | 46.6; 0.815; no; no | 54.7; 0.956; no; yes | 0.920, 0.784, 0.894 | 0.381, 0.131, 0.142 |
| streptavidin | 12.2 | 9.5; 0.782; no; no | 9.1; 0.748; no; yes | 0.531, 0.416, 0.435 | 0.411, 0.149, 0.171 |
| TRPV1 (`state` at 2 x 15 by hand) | 78.7 | 85.7; 1.089; no; no | 135.5; 1.721; no; no | 0.894, 0.797, 0.809 | 0.657, 0.187, 0.189 |

No arm is more than 30 % below `state`'s wall time on any set; the nearest is `cont` on streptavidin, 25 % below.
`geom` loses the map on the three sets. `cont` holds it on bgal and streptavidin and loses it on TRPV1. Particles
left at the mirror of their direction (within 12 degrees of the antipode alone), as shares of the unseen, for
`state`, `geom` and `cont`: bgal 0.4, 10.4 and 0.5 %; streptavidin 3.6, 5.8 and 5.1 %; TRPV1 1.8, 5.2 and 4.7 %
(the starts hold 0.5, 5.8 and 4.9 %). Of the particles whose start was beyond the local arms' reach, `state` ends
2.4 to 3.5 times as many within 12 degrees of the reference as either local arm. The verdict by decision 5 is
Phase 3's, after the challenge.

**Runs.** 27 runs of the block: 24 ended normally under `nparts=0`; 3 (`state` on TRPV1) were refused by SIMPLE's
layout plan and made again with the layout by hand, as above, and ended normally. 30 runs were started in all; none
failed for another reason, none was rerun. Every run started at a one-minute load of 3.0 or less (waits of 0 to
140 s); the loads after the runs are the runs' own, and nothing in them shows other work on the machine. The block
took one hour (expected 1.5 to 4). 267 GB free at the end.

**Exit.** 27 runs, each ended or recorded as refused with its reason: above. One table per set: above, and
`K/runs/p1_{bgal,strep,trpv1}_summary.md`. The bands of streptavidin and TRPV1 are frozen in `K/bands.txt`. No job
of the run is left running.

### Phase 2, the challenge (2026-12-26): done

Paths are under the run's root `/Users/hael/agent_runs/refine_after_pred`; `K` is `scratch/keep` there. Files
changed in the repository: this note. The frozen install, the command lines, the reference, the bands and the
reading are those of Phases 0 and 1; seed 1 alone (decision 10).

**The weaker students.** `validate_pose_student` as in Phase 0 at a quarter of decision 6's sample, seed 1
(`K/tools/p2_starts.sh`, `scratch/logs/p2_starts.log`; runs `K/runs/start2_<set>`, all status 0). Fewer training
particles leave more unseen ones. Counted before any arm ran (`K/dumps/cone_start2_<set>.json`), beside the full
sample's start of Phase 0; "both classes" is the cone misses plus the particles without a cone whose reference
lies beyond 10 degrees, as in Phase 0.

| Set | Student | Training, unseen | With a cone | Cone misses | Without a cone, reference beyond 10 deg | Both classes (share of the unseen) | Start's direction within 6 / 12 deg | At the mirror |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | full | 1,000, 1,756 | 660 | 1 | 211 | 212 (0.121) | 0.836 / 0.892 | 9 |
| bgal | quarter | 250, 2,506 | 344 | 1 | 390 | 391 (0.156) | 0.793 / 0.855 | 14 |
| streptavidin | full | 5,000, 1,821 | 0 | 0 | 1,197 | 1,197 (0.657) | 0.182 / 0.413 | 105 |
| streptavidin | quarter | 1,250, 5,571 | 0 | 0 | 3,381 | 3,381 (0.607) | 0.209 / 0.465 | 352 |
| streptavidin | eighth (used) | 625, 6,196 | 0 | 0 | 3,702 | 3,702 (0.597) | 0.215 / 0.475 | 376 |
| TRPV1 | full | 12,000, 23,504 | 336 | 3 | 5,276 | 5,279 (0.225) | 0.604 / 0.813 | 1,163 |
| TRPV1 | quarter | 3,000, 32,504 | 498 | 5 | 7,648 | 7,653 (0.235) | 0.593 / 0.801 | 1,505 |

The misses are compared as shares, since the unseen particles are not the same number. On bgal and TRPV1 the quarter
misses more. On streptavidin it misses no more than the full sample, so the sample was halved once more, as the
run's notes rule (`K/runs/start3_strep`, 625 training particles, `scratch/logs/p2_start3_strep.log`); the eighth
misses no more either (0.597 against 0.657). That is said here and the run goes on with the eighth: on
streptavidin the student seeds no particle at any of the three sizes, and its start does not get worse with fewer
training particles; the set's challenge is the hard start it has at every size, not a weaker student. The guess of
decision 10 (a quarter gives more cones that miss) holds on bgal, barely on TRPV1 and not on streptavidin.

**The nine runs** (one queue, `K/tools/p1_queue.sh p2 start2 1` with streptavidin's start `start3_strep`; log
`scratch/logs/p2_queue.log`; 17:05 to 17:32; runs `K/runs/p2_<set>_<arm>_s1`; tables `K/runs/p2_<set>_table.md` and
`p2_<set>_summary.md`). Each started at a one-minute load of 3.0 or less (waits of 40 to 100 s), in the order
`state`, `geom`, `cont` within a set. All nine ended normally under `nparts=0`, `state` on TRPV1 too: the layout
plan gave it 2 parts of 15 threads and admitted one at a time in nine of its eleven lines. The bands are the sets'
own of Phases 0 and 1.

| Set | Arm | Load before, after | Wall (s) | Iterations; s each (mean) | Parts x threads; the parts' route | The plan in the log (count of lines) | Corrected FSC 0.5 (Å; shell) | 0.143 (Å; shell) | Mean corrected FSC in the band | Direction within 6 / 12 deg | Within 12 deg, mirror-aware | Left at the mirror | In-plane median (deg; of those within 12 deg) | Cone misses ending within 12 deg | Without a cone and beyond 10 deg: ending within 12 deg |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | `state` | 2.88, 7.67 | 58.8 | 1 `greedy` + 4; 7.84 | 2 x 15; GPU (mlx=yes) | 2x15 GPU parts 2 admitted 1 (x5); 2x15 GPU parts 2 admitted 2 (x2) | 4.13; 79 | 3.59; 91 | 0.3653 | 0.883 / 0.899 | 0.904 | 13 | 0.25; 0.21 | 1 of 1 | 152 of 390 (0.390) |
| bgal | `geom` | 2.88, 5.23 | 45.9 | 4; 8.96 | 3 x 10; GPU (mlx=yes) | 3x10 GPU parts 3 admitted 2 (x4); 3x10 GPU parts 3 admitted 3 (x1) | 4.29; 76 | 3.75; 87 | 0.2972 | 0.771 / 0.836 | 0.862 | 67 | 0.49; 0.36 | 0 of 1 | 55 of 390 (0.141) |
| bgal | `cont` | 2.87, 8.94 | 56.2 | 4; 11.11 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 6 (x5) | 4.13; 79 | 3.63; 90 | 0.3497 | 0.846 / 0.872 | 0.877 | 13 | 0.33; 0.27 | 1 of 1 | 73 of 390 (0.187) |
| streptavidin | `state` | 2.96, 4.13 | 14.6 | 1 `greedy` + 4; 1.78 | 5 x 6; GPU (mlx=yes) | 5x6 GPU parts 5 admitted 4 (x1); 5x6 GPU parts 5 admitted 5 (x6) | 3.35; 41 | 3.12; 44 | 0.8628 | 0.773 / 0.808 | 0.821 | 79 | 0.61; 0.42 | 0 of 0 | 2617 of 3702 (0.707) |
| streptavidin | `geom` | 2.91, 3.61 | 11.6 | 4; 2.46 | 6 x 5; GPU (mlx=yes) | 6x5 GPU parts 6 admitted 6 (x5) | 3.92; 35 | 3.35; 41 | 0.6507 | 0.341 / 0.490 | 0.542 | 319 | 12.82; 2.54 | 0 of 0 | 689 of 3702 (0.186) |
| streptavidin | `cont` | 2.97, 6.74 | 11.3 | 4; 2.30 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 6 (x5) | 3.61; 38 | 3.19; 43 | 0.7254 | 0.395 / 0.517 | 0.568 | 313 | 9.41; 1.11 | 0 of 0 | 807 of 3702 (0.218) |
| TRPV1 | `state` | 2.70, 6.87 | 166.9 | 1 `greedy` + 8; 15.49 | 2 x 15; GPU (mlx=yes) | 2x15 GPU parts 2 admitted 1 (x9); 2x15 GPU parts 2 admitted 2 (x2) | 3.84; 81 | 3.38; 92 | 0.4201 | 0.825 / 0.880 | 0.897 | 576 | 0.66; 0.52 | 4 of 5 | 4519 of 7648 (0.591) |
| TRPV1 | `geom` | 2.97, 6.63 | 201.8 | 8; 23.32 | 3 x 10; GPU (mlx=yes) | 3x10 GPU parts 3 admitted 1 (x3); 3x10 GPU parts 3 admitted 2 (x5); 3x10 GPU parts 3 admitted 3 (x1) | 3.99; 78 | 3.66; 85 | 0.2211 | 0.634 / 0.785 | 0.832 | 1547 | 1.44; 0.81 | 2 of 5 | 1388 of 7648 (0.181) |
| TRPV1 | `cont` | 2.89, 15.00 | 266.6 | 8; 30.58 | 6 x 5; CPU (mlx=no) | 6x5 CPU parts 6 admitted 4 (x4); 6x5 CPU parts 6 admitted 5 (x3); 6x5 CPU parts 6 admitted 6 (x2) | 3.94; 79 | 3.62; 86 | 0.2851 | 0.692 / 0.798 | 0.842 | 1433 | 0.83; 0.52 | 4 of 5 | 1372 of 7648 (0.179) |

On TRPV1 the 32,504 unseen particles exceed `nsample`'s 25,000, so `refine3D_auto` updates 25,000 of them an
iteration (a fraction of 0.769, with the trailing reconstruction) and runs 8 iterations in every arm, 9 with
`state`'s registration pass; on the other two sets every particle is updated in each of 4 iterations as before.

| Set | Arm | Wall (s) | Ratio to `state` | Decision 3: faster (more than 30 % below) | Shell of the 0.5 crossing | Of the 0.143 crossing | Decision 4: holds the map (within one shell of `state`'s) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | `state` | 58.8 | 1.000 | - | 79 | 91 | - |
| bgal | `geom` | 45.9 | 0.781 | no | 76! | 87! | no |
| bgal | `cont` | 56.2 | 0.956 | no | 79 | 90 | yes |
| streptavidin | `state` | 14.6 | 1.000 | - | 41 | 44 | - |
| streptavidin | `geom` | 11.6 | 0.797 | no | 35! | 41! | no |
| streptavidin | `cont` | 11.3 | 0.775 | no | 38! | 43 | no |
| TRPV1 | `state` | 166.9 | 1.000 | - | 81 | 92 | - |
| TRPV1 | `geom` | 201.8 | 1.210 | no | 78! | 85! | no |
| TRPV1 | `cont` | 266.6 | 1.597 | no | 79! | 86! | no |

With one seed, `state`'s range over the seeds is its one value, so decision 4 is the one-shell rule alone; `!`
marks a crossing more than one shell coarser than `state`'s.

No arm is more than 30 % below `state`'s wall time in the challenge either: `geom` is 22 % and 20 % below on bgal
and streptavidin and 21 % above on TRPV1; `cont` is 4 % and 23 % below and 60 % above. `geom` loses the map on the
three sets. `cont` holds it on bgal and loses it on streptavidin (the 0.5 crossing three shells coarser) and on
TRPV1. Of the particles beyond the local arms' reach `state` ends 39, 71 and 59 % within 12 degrees of the
reference, `geom` 14, 19 and 18 %, `cont` 19, 22 and 18 %. Particles left at the mirror, as shares of the unseen,
for `state`, `geom` and `cont`: bgal 0.5, 2.7 and 0.5 %; streptavidin 1.3, 5.1 and 5.1 %; TRPV1 1.8, 4.8 and 4.4 %.
On streptavidin `state` ends 0.808 of the directions within 12 degrees where it ended 0.52 to 0.54 in the block:
there it reconstructed its references from 1,821 unseen particles, here from 6,196.

**Runs.** 4 starts (three quarters and streptavidin's eighth) and 9 runs; none failed, none was refused, none was
rerun. With Phase 0's 3 single runs and its one extra, and the block's 27 with the 3 made again at a layout by
hand, the run has started 43 `refine3D_auto` runs. The loads after the runs are the runs' own. 262 GB free at the
end.

**Exit.** 9 runs and their table: above. The cone-miss counts of the weaker student: the first table of this
entry. No job of the run is left running.

### Phase 3, the report (2026-12-26): done

Files changed in the repository: `AI_notes/notes/completed/refine_after_prediction_test_report.md` (new), the row of
this work in `AI_notes/notes/README.md`, and this note (its status line and this entry). No run was made in this
phase.

- *The report.* The verdict by decisions 3 to 5 (`state` is the route: no other arm passes decision 3 on any set),
  the block's table with a row a set and arm, the numbers that let a reader move the 30 % bound or the one-shell
  rule, the challenge's table, the robustness measure, every run with its wall time, crossings and shells (ruling
  R3), the phases and their diffs, the decisions taken as proposed and those the run took, the deviations, what
  was known before, what was not run, and what is open for Hans. Its tables are printed from the runs'
  `measures.json` by `K/tools/report_tables.py` and `K/tools/report_bounds.py` (`K` is
  `/Users/hael/agent_runs/refine_after_pred/scratch/keep`; outputs `K/runs/report_tables.md`,
  `K/runs/report_bounds.md`).
- *The index.* The row now names the run, the verdict and the open points, and links the report.

**Exit.** The report: written. `scripts/check_tree.sh` passes on the working tree
(`/Users/hael/agent_runs/refine_after_pred/scratch/logs/p3_check_tree.log`). `git status` shows this note, the
report and the notes' index, and nothing else. No job of the run is left running; nothing was committed.
