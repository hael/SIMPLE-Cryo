# solve3D and refine3D on the card: what is done, what remains

Status page, kept current: a step that lands moves from section 4 to section 1, with its commit. State of 2026-12-24, on
`2fbc0f2fe`. The contracts are in the [MLX backend policy](../../policies/mlx_backend_policy.md), the
[reconstruction policy](../../policies/mlx_reconstruction_policy.md), the
[reprojection policy](../../policies/mlx_reprojection_policy.md) and the
[resources policy](../../policies/resources_policy.md); each row links the note with its measurements.

**In one paragraph.** The port is complete for the default `solve3D` with `mlx=yes`: in every iteration of its eight stages
the particles' pass runs on the card, and so do the solves, the nonuniform filter and the reprojection. No large step of the
default run is left to move over. What remains is host work and files around the card's steps, each worth a few per cent of a
run or less on the M5, the limits of section 5, and the checks still open on CUDA and Linux. The key's default is `mlx=no`.

## 1. Done

| Step | On the card | Note | Commit |
| --- | --- | --- | --- |
| The dense table of `refine=prob` | every reference's score and draw | [polar matching](../completed/mlx_backend_polar_matching.md) | in its present form `3a1a91f19` |
| The reconstruction's PCG solves | the solves and the transforms of the operator's finalize | [reconstruction policy](../../policies/mlx_reconstruction_policy.md) | `b4262ec61` |
| The model's reprojection | padding, transform and polar projection | [reprojection](../completed/mlx_backend_reprojection.md) | `2a8a3a9ba` |
| Compiled kernels kept on disk (CUDA) | a part no longer compiles its kernels in every iteration | [report](../completed/mlx_kernel_disk_cache_report.md) | 2026-12-14 |
| A particle's whole pass | preparation, scores, shift search, continuous view solves, noise residual, insertion | [particle flow](../completed/gpu_particle_flow.md) | `3a1a91f19`, `5a218c85d` |
| The master's step | the model's cube, the nonuniform filter (its label smoothing on the host) | [master flow](../completed/master_gpu_flow.md) | `5c590164d` |
| A state's assembly | kept operators and base pair, the envelope's passes; several states side by side on the lanes; the climb's scores for several states | [whole run's flow](../completed/gpu_whole_run_flow.md) | `86655d64e` |
| Lasting lanes | a lane keeps its process for the whole program; stage-1 starts side by side; a shorter assembly; particles' spectra kept between iterations | [plan](../completed/persistent_lanes_and_starts.md), [report](../completed/persistent_lanes_and_starts_report.md) | `eef3c5a92` to `bc5ba96cf` |
| Several states: a short first search | only the states not far behind are searched further (CPU route too) | [note](../completed/state_probe_cut.md) | `772e370e9` |
| Several states, stages 1 and 2 | the particles' preparation and insertion | [note](../completed/multistate_climb_prep_on_card.md) | `8a0ceaa34` |
| `refine=greedy` with shifts | the whole search: `refine3D_auto`'s registration pass, `solve3D`'s catch-up pass | [note](../completed/greedy_search_on_card.md) | `f29d807ca` |
| `refine3D_auto` with `nparts=0` | the program plans its own layout | [resources policy](../../policies/resources_policy.md) | `d13adb096` |
| The planner on shared memory | the master's card memory is counted once | the same | `2fbc0f2fe` |

`master_gpu_flow` built its label smoothing on the card and put it back: 0.083 s a call against the host's 0.030.

## 2. What it gave on the M5 Ultra

Three lanes of ten threads, `mlx=yes`, seconds for a whole run. The rows are different comparisons, each against its own base, so
they do not multiply.

| Step | Beta-galactosidase | Streptavidin | Three states |
| --- | --- | --- | --- |
| Particle flow, against `mlx=no` | about a half of the time | about a fifth | |
| Master flow | 129.8 to 108.3 | 73.8 to 63.6 | |
| Whole run's flow | 102 to 92 | 64 to 64 | 537 to 388 |
| Lasting lanes | 99.9 to 85.9 (medians of three) | 62.4 to 56.9 (one run against two) | no gain |
| Short first search | not touched | not touched | 428 to 387 (mean of three seeds) |

Also: stage 1 with three starts takes 27 to 47 % of its former time, `refine3D_auto`'s registration pass on TRPV1 9.5 s for
33.9, and stages 1 and 2 of the three-state run 88.5 s for 100.4.

## 3. Where the time is now

One run each of the lasting lanes' final build (`t1_p13_bgal`, `t1_p13_strep` in `~/agent_runs/lasting_lanes/runs`), seconds
summed over the run. The commits since then change neither run's code path.

| | Beta-galactosidase, box to 162 | Streptavidin, box 88 |
| --- | ---: | ---: |
| Whole run | 87.5 | 57.5 |
| Parts' pass, as the master sees it | 37.4 | 36.5 |
| Assembly in the iterations | 26.9 | 13.1 |
| Reprojection model | 9.9 | 3.8 |
| Noise model's commit and sample draw | 0.7 | 1.2 |
| Outside the iterations | 12.3 (final reconstruction 6.5) | 2.7 |

Inside a part's pass (mean of three parts):

| | Beta-galactosidase | Streptavidin |
| --- | ---: | ---: |
| Whole pass | 33.2 | 32.4 |
| of it waiting for the card, in all steps | 9.5 | 12.6 |
| Partial reconstruction | 10.5 | 7.6 |
| Table | 6.3 | 13.4 |
| Reference preparation | 5.9 | 1.8 |
| Particle preparation | 4.3 | 4.6 |
| Pose search, assignment and reading | 5.5 | 4.1 |

*On the Blackwell*, whole `solve3D` runs of the then latest master, reported by the maintainer on 2026-12-24, ten runs a set:

| | Mean (s) | Standard deviation (s) | Last iteration, mean | Before (s) |
| --- | ---: | ---: | ---: | --- |
| PorF | 656 | 34 | 113.7 | 962 to 1108, four single runs of 2026-12-20 and 22 ([report](../completed/blackwell_porf_solve3D_bench_report.md)) |
| Streptavidin | 304 | 13 | 100.3 | 573, one run of 2026-12-14 with `nsample=5000` ([report](../completed/mlx_kernel_disk_cache_report.md)) |
| EMBB | 598 | 8 | 103.3 | no record |

PorF is 32 % below the fastest of the earlier runs and 37 % below their mean. Fewer iterations do not explain it: with the
two extra starts of stage 1 taken off, the earlier runs end at about 111 to 123. The maintainer judged the quality of
all thirty runs equal to the CPU route's, if anything slightly better. The commit, the command lines and the resolutions are not
recorded here, so the comparisons of time assume the same settings, for streptavidin above all.
Where the time goes on that card has not been measured since the lasting lanes. Before them the parts took 482 s and the
assembly 257 s of PorF's 962 s.

## 4. What remains for speed

"At most" is what the step takes now, not what a change would save. In the order I would take them:

| | Step | At most, bgal / strep (s) | What is known |
| --- | --- | --- | --- |
| 1 | A part's sums on their way to the master: inserted and fetched, written to a file, read and added | 3.7 / 4.1 inserting, 4.0 / 1.0 writing, about 2 / under 1 reading | The inserting's timer holds the card's insertion, the fetch and the host's adding together, so split it first. For the files, shared memory is not tried and needs a clean-up when a process dies. Several threads writing one file was slower. |
| 2 | The model handed to the parts through files | 3.3 / about 1 writing, and part of 5.9 / 1.8 reading | Not tried. In the late stages the reading includes the volumes of the view solves. |
| 3 | Between stages, outside the iterations | 5.8 / under 2.7, without the final reconstruction | Not broken down. |
| 4 | The operator's finalize for both halves on the card, kept there until the solve | 4.4 / 1.5 | Its ceiling was put at about 40 % of the step; not built. |
| 5 | The noise model's commit and the sample draw beside the assembly | 0.7 / 1.2 | Small here; 23 s of a 1011 s PorF run on the Blackwell. |
| 6 | Half maps (FSC, cFAR, mask correction) and the solution kept on the card | 1.8 / 0.7 for FSC and cFAR | Bound by transfers, so no gain expected on the M5. A discrete card may differ. |

- *Several states.* The search over shift and rotation was 71 to 73 % of the table's time in stages 4 and 5 before the short
  first search. How much it is now has not been measured.
- *`refine3D_states`.* The view solves' own compute limits it on three lanes ([particle flow
  report](../completed/gpu_particle_flow_report.md), section 6).
- *The Blackwell.* Measure again before choosing: items 1, 2, 4 and 6 are transfers or files and cost more there.

**Still on the CPU under `mlx=yes`, outside the default run:** `refine=shc` with one state; `shc` and `snhc` with shifts;
`objfun=cc`; `shift_sigma=0`; other classic searches; the Cartesian poses of `refine=cont`, where a mixed route was 32 %
slower on the M2 ([note](continuous_pose_gpu.md)). None is worth a port before a workflow needs it.
The [MLX backend policy](../../policies/mlx_backend_policy.md), section 1, has the full list.

**2D** has its own route since 2026-12-25: [solve2D on the card](../completed/solve2D_on_card.md).

## 5. Limits and open faults

- *Large boxes.* The insertion refuses boxes above about 377 (384 and 432 were tried): its lattice is larger than the 4 GiB
  a match may use. Such a run needs `mlx=no`; `mlx=auto` is meant to fall back, not tried at that size.
- *Parts after a registration pass.* On TRPV1 the survey then counts about 20 GB more in use, so `nparts=0` runs the main
  refinement on one part where three fit: 148 s against 127 s with the layout given. The cause is not known.
- *The nonuniform filter's memory* is counted at 200 bytes a voxel and measured at 279 to 653. Nothing has overflowed: it
  runs in the room the solve leaves.
- *Planned layouts with several states* were seen to start more parts than later iterations admit.
- *A failed part* stops the run; nothing is retried
  ([review](../completed/review_gpu_distributed_dead_code.md)).
- *FlhB* ended one to three FSC shells below the CPU route in the particle flow's block. Beta-galactosidase at seed 6 stalls
  on both routes. Neither is explained.

## 6. Not validated

- *CUDA.* The maintainer's thirty runs of 2026-12-24 (section 3) completed, with the CPU route's quality by their
  judgement. Open: several states, `refine3D_auto`'s registration pass, and the acceptance steps of the
  [Blackwell guide](../../guides/blackwell_test_handoff.md).
- *Linux.* The test suites of the same commits: no result is recorded.
- *Memory on CUDA.* The planner's charges come mostly from Metal's peaks.

## 7. Measured and rejected: do not repeat without a new reason

| Idea | Result |
| --- | --- |
| One process for a whole iteration, one or three streams | 6 to 42 % slower than three lanes |
| CPU and GPU lanes in one run | no layout faster than three GPU lanes; parts cannot be balanced ([note](../rejected/mixed_cpu_gpu_parts.md)) |
| RELION's, CryoLike's and cryojax's practices one at a time | each under its bar ([note](../rejected/relion_gpu_practices.md)) |
| Scoring only the references a climb reaches | slower than scoring them all |
| A larger MLX cache at box 364, on shared memory | the master's step 3.8 s slower |
| A deeper queue for the table's search | no gain |
| Choosing the state from the first scoring alone | 0.2 to 8 % of the particles would lose their state |
