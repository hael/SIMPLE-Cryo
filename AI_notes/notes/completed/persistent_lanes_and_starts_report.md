# Report: lasting lanes, starts side by side, a shorter assembly, particles that stay

Worked in the maintainer's checkout on the M5 Ultra, 2026-12-22 and 23, from `c0c407653`. Committed phase by phase:
`eef3c5a92` (lanes), `ab110a5cd` and `3022ba5de` (starts), `b2cbc24bb` (assembly), `c263dabbc` (particles), then the fix of
the last one, and the commit that holds this report. The [plan](persistent_lanes_and_starts.md)'s Progress section has each phase's detail and tables.

**In one paragraph.** On the CPU route the results are the base's to the byte in three workflows. On the card, with one state, the
records are the base's through stage 4, as far as the base repeats itself, and `solve3D` is 14 % shorter on
beta-galactosidase (medians of three pairs) and 8 to 10 % on streptavidin (one base run). Stage 1 with three starts takes 27 to 47 % of its former
time. The three-state run on the card is not faster: its passes are shorter in stages 1 and 2 alone, and the probability table's
work, which varies from run to run, decides its length. The verification found a defect in Phase 4 as it was committed: wrong
maps with several states on the card. It is fixed, with a test, and everything below was run again on the fixed code unless
the row says otherwise.

## What changed, by phase

| Phase | What | What a user sees |
| --- | --- | --- |
| 1 | One pool of resident lanes per process. A lane keeps its process id until the program ends; a run's end (REST) empties it. | nothing but the log's lane lines |
| 2 | The `nstarts` starts of stage 1 run side by side, as many as fit, on both routes. The matching score names the start that continues, and a consensus of poses replaces the docking of volumes. | directories `stage1_start<k>`; with `nstarts > 1` other random draws than before |
| 3 | Displays are written beside the iteration's end, the master's passes over volumes run on its whole team, right-hand sides and kernels are started ahead on the card. | nothing |
| 4 | A lane keeps its particles' normalised, cropped spectra between passes and reads only what is new. | more memory in use by a lane between iterations |
| 5 | The fix of Phase 4 for several states on the card. Final checks, policies, thirteen files of the skills, generated indexes, the user guide's passage on lanes. | the guide |

## Evidence against the base

Base is `c0c407653`, candidate the final tree (`frozen/base` and `frozen/p13` under `~/agent_runs/lasting_lanes`; `p12` is the
tree before the fix). No source changed after the candidate was built. Logs are in `runs/p5b` there.

| Check | Result |
| --- | --- |
| Three builds with the fast gate: Release with MLX, Debug with MLX, Release without MLX | pass; the one compiler warning (`simple_ui_visibility_tester.f90`) is in the base's build too |
| Streptavidin `solve3D`, every stage, 400 particles, `nparts=2`, `mlx=no`, one thread | 155 payloads, none differ |
| Three-state `refine3D`, `nparts=2`, `mlx=no`, one thread | 113 payloads, none differ |
| `simulated_workflow suite=6vxx`, `mlx=no`, one thread | 189 files, none differ (the base was run again for it: the maps of its earlier run had been deleted) |
| The fifteen `unit_*` suites | pass |
| `lib_cart_align3D`, `lib_heterogeneity`, `lib_polar_matching`, `lib_single`, `lib_stream` | pass |
| `lib_reconstruction` | fails on this Mac's missing plot tools alone: 12 assertions "default plot retained", as at any commit |
| `cont_refine3D_1jxy` (`refine=cont`, `pose_cont`) | pass |
| Three-state `solve3D`, `mlx=yes`, first two iterations | FSC=0.143 at 21.3 to 22.6 A in every state, as in the base; before the fix 0 to 384 A |
| Card records of bgal and strep, `mlx=yes`, against the base | the same through stage 4 |
| `gpu_route`, `lib_polar_matching`, `master_step_reference` on two fixtures, all `mlx=yes`; `forked_process` | pass |
| The store's new test without the route rule | fails, on the four assertions that ask for the other route's spectra |
| `nparts=0`, bgal and strep, `mlx=yes`, whole runs | end normally; measured memory at most 76 % of a part's estimate and 35 % of the master's |
| Static gate | pass, 2111 findings left in the ledger |

`gpu_route` prints four `ERROR STOP`s and passes. They are its refusal cases: Phase 3's build prints the same four.

## Time

Base and candidate in turn, `mlx=yes` unless said, `nparts=3 ncunits=3 nthr=10`, seconds. The plan asked for three pairs of
each. bgal has them, the three states two, strep and the starts one. The starts and the first strep run are `p12`'s; the fix
does not touch their path.

| Run | Base | Candidate |
| --- | ---: | ---: |
| bgal, whole | 92.9, 99.9, 107.6 | 87.5, 85.9, 79.4 |
| bgal, stages 1 to 4 | 34.0, 34.0, 33.4 | 27.7, 27.4, 29.0 |
| strep, whole | 62.4 | 56.3, 57.5 |
| bgal, stage 1 with three starts | 30.3 | 8.2 |
| the same, `mlx=no` | 30.1 | 11.6 |
| strep, stage 1 with three starts | 38.4 | 12.3 |
| the same, `mlx=no` | 46.2 | 21.8 |
| three states, whole | 354.6, 388.4 | 419.3, 392.3 |

Final FSC=0.143, corrected: bgal 3.63 to 3.71 A in both builds, strep 2.74 to 2.80 A, three states 6.00 A. On bgal the direct
FSC=0.5 reads 6.40 A in one run of each build and 4.5 to 4.7 A in the others: the curve has a dip at shell 52 that at times
touches 0.5.

**The three states.** Their wall time is no gain, and by these four runs it may be a loss. The parts' passes say where it goes
(milliseconds a pass, mean of three parts):

| Stage, box | Passes, base | Passes, candidate | Outside the table, base | Candidate | Table a refined reference, base | Candidate |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| 1, 88 | 20, 20 | 20, 20 | 1377, 1377 | 1311, 1318 | | |
| 2, 100 | 19, 20 | 20, 20 | 1728, 1723 | 1621, 1626 | | |
| 3, 108 | 17, 17 | 17, 17 | 1145, 1153 | 1120, 1141 | 20.5, 20.8 | 21.5, 22.0 |
| 4, 120 | 9, 15 | 15, 15 | 1483, 1530 | 1505, 1506 | 74, 85 | 70, 72 |
| 5, 128 | 13, 13 | 13, 13 | 2587, 2627 | 2693, 2628 | 95, 99 | 84, 95 |

For the same work the candidate is not slower, but for the table at box 108 (about 5 %, one second a run). It had more work:
45 and 47 refined references a particle in stage 4 against 39 and 31, 75 and 110 in stage 5 against 73 and 69. How many the
table refines depends on how the states have separated, and no two of these runs take the same path, the base's own included:
the `shc` stages draw by thread. The code that decides it was not changed. That the difference is chance is likely but not
shown: it would take more runs than two of each.

Phase 4 alone, its build against Phase 3's in turn, two rounds, `mlx=yes`, three lanes, part 1, seconds over the run:

| | Reading and preparation | Whole pass | Execution time |
| --- | ---: | ---: | ---: |
| bgal, before | 9.1, 8.9 | 37.0, 34.6 | 94.1, 85.1 |
| bgal, after | 5.8, 5.7 | 33.0, 32.6 | 86.9, 85.7 |
| strep, before | 7.0, 6.8 | 35.4, 33.3 | 61.9, 57.9 |
| strep, after | 5.6, 4.9 | 34.7, 30.9 | 61.9, 55.0 |

Its gain is clear in the steps it touches. In the time of a whole run it is within the spread.

## Not validated

- CUDA and Linux: nothing was built or run there. New code that Linux compiles and the Mac does not is the reading of another
  process's memory (Phase 1).
- A cluster queue. There the starts run in turn, by the same code as one start.
- PorF, whose failed start gave `nstarts` its reason. The rule was judged on ten TRPV1 seeds.
- How often a noise region changes, and so how much a lane keeps, on other data.
- Whether several states on the card draw more table work than the base by more than chance (above).
- A shared-memory `refine3D` with `pose_cont=yes` at a cropped box, which keeps its raw images by a guard of its own.

## For the merge with `origin/master`

Done in `8bad7e45c`, 2026-12-23: the E-step kept 12 and the spectra became 13.

`origin/master` has five commits this branch lacks (FLEX on the GPU). Four files changed on both sides:
`simple_gpu_traffic.f90`, `simple_resource_plan_tester.f90`, `simple_commanders_test_class.f90` and
`simple_test_ui_class.f90`. In `simple_gpu_traffic.f90` both sides gave the number 12 to a new kind of fetch,
`GPU_FETCHED_ESTEP` there and `GPU_FETCHED_SPECTRA` here. One of them has to become 13, with `NFETCHED = 13` and both names in
the list. A merge that keeps both lines as they are counts the two as one kind.

## Left open

- The parts' sums handed over in shared memory: not tried. The most it can touch on bgal is 2.5 to 4.6 s of a lane's writing
  and 3 s of the master's reading, and it needs memory that is cleaned up when a process dies.
