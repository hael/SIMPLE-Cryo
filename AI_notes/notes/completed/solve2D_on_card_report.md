# solve2D on the card: report of the run

The run `solve2d_card` of 2026-12-24 on the M5 Ultra carried out [the plan](solve2D_on_card.md) in five phases,
unattended, from SIMPLE `949232b38` with mlx-fortran `bb8a7ce`. Nothing is committed: the change is the working
tree's diff, a diff a phase in `~/agent_runs/solve2d_card/review/phase_N.diff`. The plan's Progress has the detail
of every phase; evidence paths below are under `~/agent_runs/solve2d_card/scratch/keep/`.

**The quality rule passed.** On streptavidin (T1), seeds 1 to 10, the card route (G3) on the final tree ends at a
median shell of 23.5 against the host's (C3) 22.0; the one-sided permutation test gives p 0.79 and no loss is
flagged. The planned layout (A0) ends at 25.5. The whole run at seed 1, what `solve2D` runs today
(shared memory at 30 threads on the base, H1) against the final tree on the card (G3: three parts of ten
threads; A0: the planned layout, `nparts=0`), two runs an arm: streptavidin 57.4 s to 13.6 s and 12.9 s; TRPV1
with 200 classes 284.8 s to 57.3 s and 52.3 s, with 300 classes 327.6 s to 65.3 s and 59.7 s; beta-galactosidase
19.9 s to 9.7 s and 9.1 s. The base in the card's layout on the host (C3) takes 53.1, 248.6, 288.3 and 15.8 s.
Decision 11's rule gave **pool**: the device's pool, as in 3D. With `mlx=no` and `nparts` given or left out every
identity case is the base's byte for byte. **Not validated:** CUDA (nothing ran off Metal), Linux (the build without
MLX ran on macOS only), the stream's 2D pool (out of scope: it takes no key), a cluster queue, and a host whose
compiler does not fuse a product that decides a window in the class sums (section 5).

**Refitted onto `0667b3482`** on 2026-12-24 (section 9): the numbers of this report are the run's, on its own base.
**Ruled by the maintainer on 2026-12-24:** the search algorithm stays as it is on both routes, the stochastic
neighbourhood included, since class balance matters more than the resolution line. Why the card route populated fewer
classes than the host was found and mended on 2026-12-25 (section 10): items 2 to 4 below describe the state before.

Four things the maintainer should read before anything else:

1. **Beta-galactosidase (T3) ends on its low branch more often on the card route.** Its last stage's line takes
   two values on every route, about 15 A or about 20 A. Over ten seeds the host is on the low one 3 times, the card
   route 6 times (G3) and 6 times (A0): a median of 17.0 and 17.5 shells against 21.0, p 0.105 and 0.088 by the
   rule's test. Not flagged by the rule's form, and T3 is a reported set, not the gated one; it is a lead with a
   known lever (items 2 and 3).
2. **Decision 9's experiment has a clear answer.** Without the stochastic neighbourhood under `mlx=yes` (a patch
   outside the tree) the card route populates as many classes as the host or more (T1 81 to 92 of 100 against 64
   to 74 with it and the host's 82 to 89; T2 197 to 200 of 200 against 136 to 144 and 170 to 174), T1's final line
   is 7.5 shells higher in the median over ten seeds, T3 is back at the host's median and its three low seeds of
   ten, at the same wall. On T2 the final line is 0 to 4 shells lower. No default was changed.
3. **Decision 11's other form removes T3's low branch** (1 low seed of 10 with every class screened by the shift
   search) but is 10 % and 24 % slower on T1 and T2 on the final tree and leaves the fewest classes populated. The
   rule chose pool on speed alone, as written.
4. **The card route leaves fewer classes populated** than the host on every set and layout (Phase 1's
   observation, unchanged since): item 2 says the neighbourhood, with stage 1 taking a class's best rotation
   (decision 12), is where it comes from.

## 1. What changed, by phase

| Phase | Diff | What |
| --- | --- | --- |
| 0, the base | `review/phase_0.diff` | The plan's Progress alone: builds, gates, premises read again, the base's profile and its C3 seed block |
| 1, the search on the card | `review/phase_1.diff` | `mlx` on `solve2D`, `refine2D`, `solve2D_chunks`; `matcher_gpu_pass` in `refine2D_exec`; both 2D tables' fill and stage 1's class scores on the polar matching device, the classes as the directions of one state; the sparse table's neighbourhood through the port's mark for an unscored pair; the 2D routes in the fills bench; tests |
| 2, the particle stays on the card | `review/phase_2.diff` | The class-sum device (`class/simple_cavg_sum_device*.f90`, `class/mlx/`), three kernels; the in-plane rows of the matching device; a 2D pass holds its particles on the GPU (raw image up once; preparation, residual, in-plane rows, class sums there; the sums fetched once and handed to the class averager); the three-tap window's fit shared with the insertion device; tests |
| 3, parts and the planner | `review/phase_3.diff` | `resources/simple_refine2D_demand.f90`; `nparts=0` in `refine2D`'s master and in `solve2D` (`nthr` optional); a planned part reads its allocation; `solve2D_chunks` shares the GPU among its chunks; tests |
| 4, verification and the report | `review/phase_4.diff` | Documents only: the policies and the users' pages brought in line, the Fortran indexes regenerated by their script, this report |

The 3D route's behaviour is unchanged: its suites' counts are the base's plus the new assertions. The files it
shares with 2D (the pass object, the particle flow, the matching device and its port, the traffic record) gained
2D entries, the preparation device is used as it was, and the insertion device lost its private copy of the
window's fit to a shared module.

## 2. Decisions taken under delegation

Each is recorded in the plan's Progress under its phase; the rulings applied are listed in the plan's section 3.

| Decision | Why | Phase |
| --- | --- | --- |
| The sparse table (`prob_neigh`) keeps its neighbourhood on the card through the port's mark for an unscored pair: an excluded class gets no row | Section 2 says every active class is scored and that no rule changes its meaning with the route; a pool over excluded classes would spend the fits on them | 1 |
| Decision 11: **pool** | *All* was slower beyond noise on three of four points (5, 10, 14 %) | 1 |
| Decision 12 kept: stage 1 takes a class's best rotation from the row | Stage 1 ends at the host's shell or one above on every point | 1 |
| The one-pass gate's bound: 0.35 nats a particle (ruling R5) | Three times the 0.116 measured on T1's first centring pass, frozen before T2 | 1 |
| The class sums' bound against the host's from the same poses: 6e-6 and 2e-6 (R5) | Three times T1's first `prob` pass, frozen before any other pass | 2 |
| The gather kernel computes a sample's turned coordinate with a fused product (`K_FMA`) | The host's compiled accumulation fuses it; a sample on a half-integer otherwise takes a window one point over (T3 failed the bound at 3.7e-5 until then; the bound was not moved) | 2 |
| No stand-in for the class-sum device | Its port has no host form, as the insertion's has none | 2 |
| A held particle's fallback score comes from the device; the keyed pick has one owner | The review found a score of 0 written where the host scores a picked class | 2 |
| The planner's 3D rule without a cap; the card route keeps the host's batch of fifty a thread | Measured: six lanes of five are the fastest layout; a larger batch is slower | 3 |
| `solve2D`'s children (sigma2 bootstrap, class averages) take one layout on the host; every stage plans itself | They have no step on the card; the review found them planned on it for nothing | 3 |
| `solve2D_chunks`: as many chunks at once as have a share of the device that holds one, `ncunits` on a chunk's line; chunks of several parts in turn; `mlx=yes` stops and `mlx=auto` takes the host where none fits | Decision 10 and the memory rule; a part cannot be told of another chunk's parts | 3 |
| T3 diagnosed with ten seeds a route and two experiment arms outside the tree | Section 6's early-stage rule | 4 |
| Decision 9's experiment run on T3 too and on ten seeds of T1 | Three seeds could not judge the difference it showed | 4 |
| Rows added to the file table under ruling R4, each named in its phase's Progress | The work needed the files | 1 to 4 |

## 3. Deviations from the plan, and restores

- **No keep rule failed and no step was restored.** No floor, tolerance or assertion of an existing test moved.
- **The chunks' smoke ran on streptavidin's project, not TRPV1's** (phase note of Phase 3): TRPV1's and
  beta-galactosidase's inputs are single stacks and `solve2D_chunks` splits by stack.
- **Layout A0 did not exist on the base** (`solve2D nparts=0` stopped twice): Phase 0 recorded it, Phase 3 built it.
- **The terminal greedy pass** carries the key's `shift_sigma`, not zero as section 2 says; it does not run on the
  four points, and with a fractional update it runs on the host under `mlx=yes`, as section 2 intends.
- **Phase 2 changed nothing in the preparation device**: the 3D device prepared the 2D particle as it was.
- **Phase 3 built nothing for the lanes**: they start once a run on the base already.
- **The one-pass gate in nats** was measured in Phase 1 with a prototype's dump of the rows; Phases 2 to 4 compare
  one pass by the project's scores and against Phase 1's card pass (the same class for 99.8 to 100 % of
  particles), since the fill has not changed.
- **A file table row was extended after its files were edited**, once (Phase 2, the 2D strategy files).
- **The brief's free disk** (840 GB) was 59 GB at launch; build trees and run outputs were cut as the run went.
- **Experiments beyond the plan's**, all outside the tree: decision 9's on T3 and on T1's seeds 4 to 10; decision
  11's other form again on the final tree; the planned layout as an arm of the seed block.

## 4. Evidence against the baseline

**Identity** (`mlx=no`, one thread, against the base's first run; every phase, last on the final tree,
`runs/p4_identity.txt`): `simulated_workflow suite=6vxx` 189 files the same; T1 in shared memory and over two
parts through stage 3, and over two parts through stage 4: no payload differs.

**Devices** (`test=gpu_route`, `lib_polar_matching`, `unit_pftc_align2D3D`): the 2D tables' fill on the device
against the stand-in and the host; the in-plane rows against the host's row (2.4e-7); the class sums against the
spreading in double precision (6.3e-6, 1.8e-6, within the insertion's bounds) and against `cavger_update_sums`
from the same records (3e-7 to 5e-7); each with planted errors that fail. On real passes the card's sums are the
host's from the same poses to 1.4e-6 to 1.7e-6 and 3e-7 to 8e-7 (bound 6e-6 and 2e-6) on streptavidin, TRPV1 and
beta-galactosidase, cropped and not.

**One pass against the host** (the same start): the card's mean committed loss is above the host's by at most
0.116 nats (T1's first centring pass) and below it elsewhere (bound 0.35); the same class for 36, 28, 72 and 87 %
of particles on T1 stages 2 and 3, T2 and T3. The planned layout, the same layout by hand and three parts commit
the same class for every particle of a keyed pass.

**The seed block** (final tree `frozen/p3` against the base's C3 of Phase 0; `runs/p4_quality_table.tsv`,
`p4_block_summary.txt`, `p4_t3_table.tsv`). Final shells, the median, the stages' medians, populated classes.

| Set, seeds | Arm | Final shells | Median | Stage medians | Populated classes |
| --- | --- | --- | ---: | --- | --- |
| T1, 1 to 10 | C3 (base) | 23 19 24 21 21 31 26 27 20 20 | 22.0 | 7 9 16.5 19 20 22 | 82 to 89 |
| | G3 | 28 28 21 22 23 22 24 27 27 22 | 23.5 | 7 10 18.5 20 22 23.5 | 64 to 74 |
| | A0 | 29 29 29 28 28 21 21 23 20 23 | 25.5 | 7 10 18.5 20 23.5 25.5 | 65 to 73 |
| T2, 1 to 3 | C3 (base) | 38 38 37 | 38 | 14 21 35 36 38 38 | 170 to 174 |
| | G3 | 38 38 37 | 38 | 14 23 35 37 38 38 | 136 to 144 |
| | A0 | 38 37 38 | 38 | 14 22 35 36 38 38 | 141 to 149 |
| T3, 1 to 10 | C3 (base) | 17 22 21 21 21 21 18 22 22 17 | 21.0 | 12 17.5 17 21 21 21 | 43 to 47 |
| | G3 | 16 22 16 16 17 22 17 22 21 16 | 17.0 | 12 16.5 17 21.5 21 17 | 40 to 46 |
| | A0 | 21 16 22 16 21 16 16 19 22 16 | 17.5 | 12 17 16.5 17 21 17.5 | 39 to 47 |

The rule (T1): G3 against C3, the median 1.5 shells higher, p 0.789; A0 3.5 shells higher, p 0.884: no loss
flagged. Early stages: no stage of T1 or T2 is more than two shells below C3's median. T3 was run on seeds 4 to
10 for the diagnosis its seeds 1 and 3 asked for (item 1 above; C3's seeds 4 to 10 are Phase 1's).

**The experiments** (the final tree with `src_proto4.patch`, G3; `runs/p4_exp_rows.tsv`). Nothing of them is in
the tree.

| Set, seeds | Arm | Final shells | Median | Stage medians | Populated classes | Wall, median (s) |
| --- | --- | --- | ---: | --- | --- | ---: |
| T1, 1 to 10 | no stochastic neighbourhood | 25 33 34 21 21 34 33 34 21 29 | 31.0 | 7 10 16.5 18.5 20.5 31 | 81 to 92 | 13.3 |
| T1, 1 to 3 | every class screened | 34 33 24 | 33 | 7 10 19 20 25 33 | 60 to 61 | 14.7 |
| T2, 1 to 3 | no stochastic neighbourhood | 38 34 35 | 35 | 15 25 33 35 35 35 | 197 to 200 | 57.4 |
| T2, 1 to 3 | every class screened | 38 38 37 | 38 | 14 21 36 36 38 38 | 115 to 126 | 70.5 |
| T3, 1 to 10 | no stochastic neighbourhood | 24 22 16 16 21 16 23 21 22 24 | 21.5 | 13 22 21 22 22 21.5 | 48 to 50 | 9.6 |
| T3, 1 to 10 | every class screened | 24 22 22 22 22 23 17 23 21 24 | 22.0 | 12 22 21 21 22.5 22 | 36 to 41 | 9.8 |

The tree's G3 walls on the same seeds: 13.3, 56.9 and 9.7 s. Without the neighbourhood the classes hold fewer
particles each on T3 (a median of 25 to 39 against 55 to 71) and more on T1 and T2 (21 to 25 against 13 to 19; 65
to 68 against 36 to 46), since nearly every class is populated.

**Speed** (seed 1, the base's C3 and H1 against the final tree's G3 and A0, in turn, twice, every run after a load
of at most 3; `runs/p4_speed_rows.tsv`, `p4s_*.steps.txt`). Seconds; the matcher's steps are summed over the run,
the mean of the two runs.

| Point | Arm | Whole run (s), two runs | Stages 1 to 6 (s), run 1 | Matcher pass | Table fill | Class sums | Preparation | Reading | Classic search | Assignment | sigma2 bootstrap | Final class averages |
| --- | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| T1 | base C3 | 53.2, 53.0 | 2.6 16.7 9.1 6.4 6.1 11.6 | 46.5 | 32.7 | 7.7 | 3.4 | 0.3 | 0.5 | 0.1 | 0.1 | 0.5 |
| T1 | base H1 | 57.5, 57.3 | 3.0 17.0 9.5 6.8 6.6 13.4 | 51.0 | 33.2 | 8.1 | 3.8 | 0.7 | 0.5 | 0.4 | 0.1 | 0.8 |
| T1 | final G3 | 13.8, 13.4 | 2.2 2.2 2.1 2.0 2.0 2.4 | 6.9 | 1.6 | 0.4 | 1.5 | 0.3 | 0.4 | 0.0 | 0.2 | 0.5 |
| T1 | final A0 | 12.9, 12.8 | 1.8 2.1 2.0 2.0 2.0 2.3 | 6.1 | 1.6 | 0.3 | 1.5 | 0.3 | 0.5 | 0.0 | 0.2 | 0.4 |
| T2 | base C3 | 248.6, 248.6 | 15.9 57.2 40.2 31.2 29.7 67.4 | 229.3 | 143.6 | 36.5 | 29.3 | 9.0 | 5.3 | 1.5 | 1.8 | 4.5 |
| T2 | base H1 | 285.3, 284.3 | 20.7 63.5 46.9 37.5 35.9 74.0 | 267.3 | 148.8 | 37.2 | 32.4 | 30.2 | 7.0 | 4.0 | 1.3 | 5.0 |
| T2 | final G3 | 57.1, 57.5 | 7.8 7.9 8.4 8.5 8.5 9.2 | 38.2 | 7.1 | 1.2 | 11.3 | 9.4 | 2.1 | 1.1 | 1.7 | 4.5 |
| T2 | final A0 | 52.2, 52.3 | 6.3 7.3 7.5 7.5 7.5 9.1 | 32.0 | 7.7 | 1.2 | 9.1 | 5.1 | 2.3 | 0.6 | 2.2 | 4.4 |
| T3 | base C3 | 15.9, 15.7 | 1.8 3.1 2.3 2.3 2.3 3.0 | 11.9 | 3.8 | 2.5 | 2.5 | 0.9 | 0.3 | 0.0 | 0.2 | 0.5 |
| T3 | base H1 | 19.8, 19.9 | 2.4 3.8 3.0 3.0 3.0 3.6 | 16.4 | 3.9 | 2.7 | 2.6 | 2.7 | 0.3 | 0.0 | 0.2 | 0.6 |
| T3 | final G3 | 9.6, 9.8 | 1.4 1.4 1.4 1.4 1.4 1.5 | 5.8 | 0.6 | 0.2 | 1.5 | 1.0 | 0.1 | 0.0 | 0.2 | 0.5 |
| T3 | final A0 | 9.0, 9.1 | 1.3 1.3 1.3 1.3 1.3 1.4 | 5.0 | 0.7 | 0.2 | 1.4 | 0.6 | 0.1 | 0.0 | 0.3 | 0.5 |
| T4 | base C3 | 286.9, 289.6 | 18.4 61.4 53.5 39.6 34.5 72.5 | 264.3 | 175.3 | 36.5 | 29.2 | 9.0 | 6.8 | 2.4 | 1.7 | 4.7 |
| T4 | base H1 | 327.0, 328.1 | 23.5 67.8 60.5 45.7 40.7 81.8 | 305.7 | 182.2 | 37.1 | 32.2 | 30.5 | 8.5 | 6.4 | 1.3 | 5.2 |
| T4 | final G3 | 65.4, 65.2 | 9.0 9.0 9.7 9.8 9.8 10.9 | 41.3 | 8.1 | 1.2 | 11.5 | 9.4 | 2.2 | 1.8 | 1.8 | 4.7 |
| T4 | final A0 | 59.7, 59.6 | 7.4 8.4 8.8 8.6 8.6 10.4 | 33.9 | 8.2 | 1.3 | 8.9 | 5.1 | 2.3 | 1.0 | 2.2 | 4.7 |

- Against what `solve2D` runs today (H1) the whole run is 4.2 and 4.5 times faster on streptavidin (G3 and A0),
  5.0 and 5.5 times on TRPV1 at both class counts, 2.0 and 2.2 times on beta-galactosidase; against the same layout
  on the host (C3) 3.9 to 4.8 times, and 1.6 and 1.7 times on beta-galactosidase.
- The steps by their own timers, C3 to G3: the table fill 32.7 to 1.6 s, 143.6 to 7.1 s, 3.8 to 0.6 s and 175.3 to
  8.1 s; the class sums 7.7 to 0.4 s, 36.5 to 1.2 s, 2.5 to 0.2 s and 36.5 to 1.2 s; the preparation 3.4 to 1.5 s,
  29.3 to 11.3 s, 2.5 to 1.5 s and 29.2 to 11.5 s. Each second code path gains well above 30 % on every point (the
  least is the preparation on beta-galactosidase, 40 %).
- What is left of the matcher on TRPV1 (G3, 38 s): the preparation 11.3 s, the reading 9.4 s, the fill
  7.1 s, the searches and the assignment 3.2 s, the sums 1.2 s. The planned layout's six parts read and prepare in
  5.1 and 9.1 s. Outside the matcher the final class averages take 4.5 s and the sigma2 bootstrap 1.7 to 2.2 s.
- The two runs of an arm differ by at most 0.4 s on the final tree and 2.7 s on the base (T4's C3).

**Memory:** every GPU record of every run of the run is within the rule; MLX's peak less the resident bytes is at
most 0.264 of the work share (a one-process run of TRPV1), 0.195 in the seed block, 0.182 at T4 on the planned
layout, 0.190 with two chunks at once. No particle transform is fetched in any record since Phase 2.

**Class averages for the eye** (seed 1; the ranked stack `cavgs_iter030_ranked.mrc`, its JPEG and checksums in
each run's `1_solve2D/`): the host's `runs/p0_T1b_C3_s1`, `p0_T2_C3_s1`, `p0_T3_C3_s1`; the card's
`runs/p4_T1_G3_s1`, `p4_T2_G3_s1`, `p4_T3_G3_s1`; the planned layout's `runs/p4_T<n>_A0_s1`; the chunks'
`runs/x3_chunks_c2_{no,yes}/1_solve2D_chunks/chunk_<n>/final/`.

**Gates on the final tree** (`runs/p4_gates.txt`): every gate once more, all passing: identity with `mlx=no`
(`runs/p4_identity.txt`); the fast gate, 15 of 15, on Release with MLX, Debug with MLX and Release without MLX; the
3D suites at the base's counts plus the new assertions (`unit_pftc_align2D3D` 10,136, `unit_reconstruction` 3,079,
`gpu_route` 2,830, `lib_polar_matching` 1,879; without MLX 9,782, 3,079, 1,768, 1,190); the device suites and a
planned `solve2D` under the Debug build's runtime checks; one pass on three arms; the class sums against the
host's (the instrument ported to the final tree); the CUDA texts of 49 kernels and 72 unit cases with their plants;
the 2D plan's seven planted errors, each failing; `scripts/check_tree.sh`.

## 5. What is left open for the maintainer

- **The stochastic neighbourhood under `mlx=yes`** (decision 9) and **the search's form** (decision 11): the
  numbers of the four items above and of section 4. Both changes are a few lines: `src_proto4.patch` shows where.
- **A rounding tie decides a window in the class sums.** The host's compiled accumulation fuses `k*m21` into the
  sum of the turned coordinate, and the kernel follows it (`K_FMA`). A build whose compiler does not fuse takes the
  other window for samples within rounding of a half-integer (24 of 200 rotations on a ring of 60 shells have
  one). Making the host's line explicit would settle it on every host and would change no result here.
- **The queue's refusal of `nparts=0` off the local backend is never reached**, in 2D as in 3D: `apply_plan` has
  replaced `nparts` before `qsys_env` tests it.
- **The host estimate of a 2D part is not checked against a measured peak** (macOS without `memreport`), and no
  node here was small enough for memory or the card to limit the lanes: both are held by described nodes in the
  tester alone. The planner's wiring (`apply_plan`, the children's layout, the chunks' sharing, the part's read
  of its allocation) is held by real runs, not by a suite.
- **Under a plan the sigma2 bootstrap runs in the master at a lane's team**, as in 3D (2.2 s against 1.8 s on T2).
- **The `ml_reg` weights of the class sums' hand-over** are held by the real-data comparison, not by a suite.
- **Programs that start `solve2D` with a command line of their own** (the stream's initial analysis, the
  class-average state assignment, the class student, validation) run it with `mlx=no` until they pass the key on
  (section 4 of the plan).
- **The house ledger** can be lowered (`scripts/house/check.py --lower`); it is not among the run's files.

## 6. Steps for the Blackwell host

1. Build with MLX as the [qualification guide](../../guides/blackwell_test_handoff.md) says and run
   `bash scripts/run_mlx_qualification.sh cuda build`. Its `test=gpu_route mlx=yes` now holds the suites `class sum
   device` and `class sums against the host` and the in-plane rows' cases of `polar matching device`; its
   `cuda-texts` steps hold the five new kernels' cases and their plants.
2. `simple_exec test=lib_polar_matching mlx=yes` (the suites `2D table on the device matrix` and `class sum
   device matrix`), `test=unit_pftc_align2D3D mlx=yes` (`2D table on the device`) and `test=unit_parallel
   suite=resource_plan` (the 2D plan on described nodes, a card of its own memory among them).
3. **The tie.** `class sums against the host` runs boxes of 32 and 48 pixels, where no sample is on a tie. On a
   set with a ring of 60 shells or more, compare one pass's sums on both routes from the same poses: the
   instrument is `src_proto2.patch` (`S2C_BOTH=1` makes a card pass sum on the host too and dump both; the
   comparison is `tools/sums_cmp.py`). The bound is 6e-6 and 2e-6. Differences at single points in pairs three
   apart mean the host does not fuse.
4. Real data, the host against the card in one layout, then the planned one: `solve2D ... nparts=3 ncunits=3
   nthr=10 mlx=no`, the same with `mlx=yes`, and `nparts=0 mlx=yes`, at several seeds. Read every stage's `STAGE n
   FRC=0.5` line and the populated classes; in `BENCH/REFINE2D_BENCH_PART<n>.txt` every pass with a card form says
   `match2D compute route : GPU`, `particles and class sums on the GPU : T` and `GPU bytes fetched, particle
   transforms: 0`, and `GPU peak memory` less `GPU resident` stays within `GPU work share`. On a card of its own
   memory the reserve is 1 GiB a part; the plan's line (`>>> RESOURCES`) names the lanes it chose.
5. `solve2D_chunks ... nchunks_in_parallel=2 mlx=yes` on a project of several stacks: `ncunits=2` on each chunk's
   command line, both chunks' passes on the GPU, each budget `over 2 part(s)`.
6. The first run on an empty kernel cache compiles every kernel once; the second writes none (the guide's
   `kernel-cache` steps).
7. `bash scripts/run_mlx_qualification.sh cpu build-cpu` for the build without MLX on Linux, and one `mlx=no`
   identity pair against the commit before this change.

## 7. Proposed skill edits, not applied

- `simple-main-resources`: name `simple_refine2D_demand.f90` and its entries (`refine2D_part_demand`,
  `plan_refine2D`, `admit_refine2D`, `adopt_refine2D_layout`, `chunks_side_by_side`) under "Where things are"; say
  in the opening that `refine2D`, `solve2D` and the chunks of `solve2D_chunks` have their estimator; add the 2D
  sizes, plan and chunks to the suite's line.
- `simple-solve2d`: add the MLX policy (sections 1 and 11) to what is read first; say that `nparts=0` plans
  (`apply_plan`, `admit_lanes`); add the rule that under `mlx=yes` a pass with a card form is whole there
  (`open_gpu_pass`, `l_card`: residuals, in-plane rows and class sums on the device, `cavger_update_sums` and
  `calc_sigma2` not called) and that no pass pairs one route's preparation with the other's sums; name the suites
  `2D table on the device`, `class sum device`, `class sums against the host`.
- `simple-main-class`: name the class sums' port (`simple_cavg_sum_device.f90`, its sizes and `cavg_sum_fit`, the
  factory, `mlx/`); the online order on a pass of the device (`cavger_device_setup` after `cavger_init_online`,
  `cavger_device_poses` a batch, `cavger_take_device_sums` once); the three suites.
- `simple-main-strategies-search`: the 2D steps of `matcher_gpu_pass` (`load_match2D`, `load_rows2D`,
  `score_rows2D`, `score_inpl_rows2D`, `score_start_poses2D`, `open_class_sums`) and the sums' calls on a card pass.
- `simple-main-strategies-probabilistic`: the 2D tables' fill on the device (`eul_prob_tab2D%load_match`,
  `fill_tab_match_range`) and that the in-plane insertion then reads `s2D%inpl_rows`.
- `simple-main-pftc`: `match_inplane_rows` and `pftc_inpl_rows_bytes`.
- `simple-main-strategies-parallelization`: `apply_plan` and `admit_lanes` in the refine2D master's order.
- `simple-modern-fortran`, vectorisation: a lattice index taken by `nint` of a compiled sum of products depends
  on whether the compiler fuses them.

## 8. A commit message

The commit adds by name the new files, which are untracked: `src/main/class/simple_cavg_sum_device.f90`,
`simple_cavg_sum_device_factory.f90`, `simple_cavg_sum_device_tester.f90`, `simple_classaverager_device_tester.f90`,
`src/main/class/mlx/mlx.inf`, `src/main/class/mlx/simple_cavg_sum_device_mlx.f90`,
`src/main/mlx/mlx/simple_gpu_kb_window.f90`, `src/main/resources/simple_refine2D_demand.f90` and this report.

```
Run solve2D on the GPU and plan its parts

mlx is a key of solve2D, refine2D and solve2D_chunks. Under mlx=yes a 2D
pass whose search has a GPU form (the prob and prob_neigh tables with
shifts, a snhc_smpl stage without) scores every active class on the polar
matching device and keeps its particles there: the raw image goes up once,
and its preparation, sigma2 residual, in-plane rows and class sums are made
on the device. A new class-sum device gathers both halves of every class
with the host's three-tap window; the sums come down once a pass and the
class averager writes the part's contribution as before. A pass is whole on
one route.

nparts=0 plans the layout of refine2D and solve2D from a 2D part's demand
(simple_refine2D_demand); nthr is optional on solve2D. solve2D_chunks runs
no more chunks at once on the GPU than have a share of it that holds one.

With mlx=no and nparts given or left out every output is unchanged. On the
M5 Ultra solve2D takes 57 s on streptavidin, 285 s and 328 s on TRPV1 at 200 and 300 classes and 20 s on
beta-galactosidase in shared memory before; 13, 52, 60 and 9 s with nparts=0
mlx=yes after.

Review-before-push: the card route changes results (judged by rule, not by
identity) and leaves fewer classes populated than the host; the report
solve2D_on_card_report.md has the seed block, the two experiments on the
stochastic neighbourhood and on the search's form, and what was not
validated (CUDA, Linux, a host that does not fuse the class sums' tie).
```

## 9. The refit onto master

Done by hand after the run, on 2026-12-24, in `~/agent_runs/solve2d_refit`: the run's change merged onto
`0667b3482` (three-way, base `949232b38`). Eighteen files had changed on both sides; the conflicts were in the pass
object, the particles' flow, the test interface's suite lists and three policies.

- **Master's memory rule.** A planned 2D part takes its share from its allocation record and the 2D plan divides
  what is free on the card, both through the code it shares with 3D. One statement was added: the MLX cache limit
  falls when the class sums open, as it does in 3D when observations are kept (`gpu_ptcl_flow%open_sums`).
- **The fast gate compiles no kernel.** The run's fast suites use the stand-in alone; nothing had to move.
- **One executable.** Names of the removed executables in the changed policy lines and in section 6 follow master.

Checked on the M5 on the merged tree: the fast gate, 15 of 15, with and without MLX; `gpu_route` 3,228 with
`mlx=yes` (master 3,111, the run's 117 more), `unit_pftc_align2D3D` 9,780, `lib_polar_matching` 1,898,
`unit_reconstruction` 3,079, `resource_plan` 658, none failed; the class-sum, matching, preparation and insertion
suites and the plan in Debug; the CUDA texts of 49 kernels and 72 cases. `solve2D mlx=no` is master's byte for byte in three
layouts (no payload of 69, 69 and 89 differs), and all 189 files of `simulated_workflow suite=6vxx` are the same. On the card at seed 1, `nparts=0`: streptavidin 15.7 s,
TRPV1 56.8 s, beta-galactosidase 11.2 s, with another job of two threads beside them; populated classes 68, 150 and 45;
no breach of the memory rule. Two chunks at once ran on the card (25 s). `solve3D mlx=yes` on streptavidin reports
master's resolutions. **Not run on this tree:** CUDA, Linux, the ten-seed quality block.

## 10. Why the card populated fewer classes, and the mend

Found on 2026-12-25 in a separate copy (`~/agent_runs/solve2d_gap`; `diagnostic_switches.patch` has the switches).

**The cause.** In the sparse stages (3 to 5) the host searches the shifts of a window particle's best K classes as
ranked by the drawn loss at the stored shift. The card screened the particle's whole pool on the shift lattice and
fitted the K best *after* the screen. The K refined losses were then lower against the unrefined ones, the posterior
sharper (5.2 against 6.8 effective classes a particle at iteration 12, streptavidin, seed 1), and the small classes
drained from stage 3 on. The two routes agree through stage 1 and nearly through stage 2, whose dense table screens the
pool on both. Each route was given the other's rule, streptavidin, populated classes of 100:

| Route | Its own rule | The other's rule |
| --- | --- | --- |
| Host (C3) | 86, 87, 91 (seeds 1 to 3) | 82, 77 (seeds 1, 2) |
| Card (G3) | 70, 77, 78 (seeds 1 to 3) | 87, 83, 86 (seeds 1 to 3) |

Stage 1's best rotation (decision 12), given to the host, costs one or two classes (85, 85): not the cause.

**The mend.** `load_matcher` takes `window_pool`, the count of a window particle's best references that are screened in
place of its pool; the sparse 2D table gives the count it fits. No kernel changed, 3D and the dense table do not use it.

| Set, seeds, G3 | Populated classes: before, mended, host | Final shells, median: before, mended, host | Wall (s): before, mended |
| --- | --- | --- | --- |
| T1, 1 to 10 | 64 to 74, 81 to 92, 82 to 89 | 23.5, 26, 22 | 13.3, 13.4 |
| T2, 1 to 3 | 136 to 144, 161 to 166, 170 to 174 | 38, 38, 38 | 56.9, 57.4 |
| T3, 1 to 5 | 40 to 46 (over seeds 1 to 10), 43 to 47, 44 to 46 | 16, 21, 21 | 9.7, 9.7 |

**What is left.** TRPV1 stays some 8 classes of 200 under the host. The card's shift search also ends at lower losses
than the host's at the same classes, and stage 1 differs as above; which of the two it is was not traced.

**Tests.** `test_match_standin`, sparse: no class a window particle's shifts are searched at on the host is missing on the
device; without the mend it fails in the fast gate and in the matrix. The matrix's check that the device finds the
planted class no less often than the host allows the sparse fill two particles of 48 (18 against 19), since the device no longer looks
at more classes than the host.

Run with the mend on the M5: the fast gate, `gpu_route` (3,228 assertions) and `lib_polar_matching` (1,899), both with
`mlx=yes`, none failed. The host's code for `mlx=no` is not touched, and its identity was not run again. CUDA and Linux
were not run.
