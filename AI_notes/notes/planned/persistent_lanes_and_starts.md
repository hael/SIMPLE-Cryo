# Lanes that live as long as the run, starts side by side, a shorter assembly

Status, 2026-12-22: planned, not started. Written against `27dd9feba`; the job starts from the tree the first
`split_and_style` run hands over (its Phases 0 to 2, running since 2026-12-22) and records that commit. Work on the
M5 Ultra. Depends on: resident lanes, the particles' flow on the card, the states' assembly on lanes (all on master).

## 1. Why

Measured on the M5 with the final tree of `gpu_whole_run_flow`, three lanes of ten threads, `mlx=yes`, seconds:

| Run | Whole run | Parts' pass | Master's assembly | Reprojection model | Times the lanes were launched |
| --- | ---: | ---: | ---: | ---: | ---: |
| beta-galactosidase `solve3D`, box to 162 (5 runs) | 90 to 97 | 33 to 36 | 35 to 40 | 7 to 8 | 17 |
| streptavidin `solve3D`, box 88 (2 runs) | 62, 65 | 38, 40 | 17 | 3 | 10 |
| three states `solve3D`, box 128 (2 runs) | 383, 394 | 300, 310 | 47, 49 | 14 | 11 |

- *Lanes.* Every stage and every `reconstruct3D` pass owns its pool, so a stage's first pass meets new processes. On
  beta-galactosidase the first pass of the eight stages took 2.9 s more in all than their median passes, and another 6 s
  of the stages lie outside the iterations. These are upper bounds of what lasting lanes save by themselves; they are
  also what phases 2 and 4 stand on.
- *Assembly.* With one state it is the largest step, and every lane waits for it.
- *Starts.* `nstarts` starts run one after the other although each leaves most of the machine idle (section 5).
- *Particles.* Their preparation and insertion already run on the card. What repeats is around them: with one state,
  stages 1 to 4 search one fixed subset, yet every iteration reads the same images, sends them again (117 MB a part)
  and prepares them again: 0.07 s of a part's 0.14 to 0.22 s.

On the Blackwell run of `blackwell_porf_solve3D_bench_report.md` (1011 s) the same four items are larger in seconds.
Nothing is run there in this job.

## 2. Contract

- With `nstarts=1` every output with `mlx=no` at one thread is the base's byte for byte, in every phase.
- With `mlx=yes` the FSC files and pose records equal the base's as far as the base repeats itself.
- With `nstarts>1` each start is a run of today's stage 1. Its random start may differ from today's (decision 4).
- Lanes stay private to one master. The master stays the project's one owner. `script=yes` and cluster queues are
  unchanged.

## 3. Decisions

1. (2026-12-22, Hans) A lane keeps its process from its launch to the end of the program, by default and without a key.
2. (2026-12-22, Hans) As many starts at once as fit, with `mlx=yes` and with `mlx=no`.
3. (2026-12-22, Hans) The job runs on the M5; no Blackwell runs.

Proposed, for Hans to confirm:

4. The starts' random orientations and noise volumes are made by the master, in order, before any start runs. Today
   start 2 draws after start 1 has used the random stream, which cannot be kept when they run at once.
5. A start is one JOB on one lane: a `refine3D` in shared memory in a directory of its own, with its own copy of the
   project. The starts at once are the lanes that fit, and the planner decides how many; the rest follow as lanes come
   free. No second level of masters and no processes besides the lanes.
6. Nothing in this job searches against an older map. Searching while the last map is still being made would overlap
   more, but it changes the algorithm and needs its own test.

Defaults taken without a question: no new key; the starts' directories keep the names `stage1_start<k>`.

## 4. Not in this plan

- `exec_solve3D` beyond `exec_stage1_starts`: its split is the later `split_and_style` run, which starts after this job.
- mlx-fortran, unless a kernel is missing; the probability tables; 2D; the stream.
- The sigma2 commit and the sample draw beside the assembly: 0.5 s of 94 here, 23 s of 1011 on the Blackwell host.
  To be taken up when that host is in use again.

## 5. Starts side by side: the probe

Installed build, no code change: the full `solve3D` command, ended after stage 1. Three starts, wall time in seconds.
Up to three one-thread cases of another run were on the machine.

| Data, route | In turn, three lanes of 10 threads | At once, one process of 10 threads each | At once, three lanes of 3 threads each |
| --- | ---: | ---: | ---: |
| beta-galactosidase, `mlx=yes` | 22.7 | 9.9 | 11.1 |
| beta-galactosidase, `mlx=no` | 25.9 | 13.8 | 15.5 |
| streptavidin, `mlx=yes` | 28.8 | 13.3 | 12.3 |
| streptavidin, `mlx=no` | 35.9 | 22.7 | 30.0 |

One run a cell: enough for the gain of a process a start, 1.6 to 2.3 times, not for the choice between the two
layouts at once on the card, which differ by 12 % or less. A compile ran beside both `mlx=no` cells of the last column.
Phase 2 times the choice again on its own code. Script and logs: `~/agent_runs/starts_probe` (`probe4.sh`, `out4`).

## 6. Gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 1, 3, 4 | identical | identity set, card records, suites, fast gate |
| 2 | `nstarts=1` identical; `nstarts>1` new draws | as above; each start against the same start run alone |
| 5 | verification | three builds, all suites, time block |

Identity set, `mlx=no`, one thread, fixed seed: `simulated_workflow suite=6vxx`, streptavidin `solve3D` with `nparts=2`,
the three-state `refine3D` with `nparts=2`. Time block: beta-galactosidase, streptavidin and three-state `solve3D`, base
and candidate in turn, three pairs, and the first two with `nstarts=3` under `mlx=yes` and `mlx=no`. A step stays if it is
faster on a run it is meant for and slower on none beyond the base's own spread. One that is not is taken out and
recorded with its numbers.

Stops: a difference that cannot be explained; a decision the code makes impossible; memory that does not hold on the M5
in the layout `nparts=0` plans. No ruling may waive the identity set. Comments in the code cite no plan.

## 7. Phases

- **Phase 0, the base.** Three builds and the gate on the split tree; the identity set and the time block once; the
  assembly's record by step at boxes 88, 162, 256 and 288, with card and host time apart for each step.
  Exit: the records exist, and the assembly's steps are ranked by time for Phase 3.
- **Phase 1, lasting lanes.** The pool belongs to the process: a `qsys_env` borrows it and gives it back, and the end of
  the program stops it (`start_resident_pool`, `distr_cleanup`). A JOB carries its thread count and its directory. A
  layout with fewer lanes leaves the others idle; one with more launches only the missing ones. An idle lane holds no
  card memory and counts in the plan with its measured host memory. At a run's end each lane is told to drop what it
  holds for that run (`lane_hold`, buffers, references), and a JOB of another run finding any of it stops.
  Exit: a `solve3D` with `nparts=3`, and one with `nparts=0` that changes layout, show one process id a lane from first
  to last JOB; a tester runs two runs of different states, box and threads on one pool; killing the master ends the
  lanes, as now.
- **Phase 2, starts at once.** `exec_stage1_starts` prepares the starts' directories, hands one start to each free lane
  and collects them; scoring, blending and the report stay as they are. The planner says how many run at once, from cores,
  memory and the card. A failed start stops the run with its log's name.
  Exit: each of three starts equals the same start run alone, byte for byte with `mlx=no` at one thread; five starts on
  three lanes finish; no project but the master's is changed.
- **Phase 3, the assembly.** In Phase 0's order. On beta-galactosidase the 41 s are: nonuniform filter 8.2, operator
  finalize 5.5, base solve 5.3, operator setup 1.9, final measurement 1.9, regularized solve 1.8, and about 15 s in some
  fifteen steps of 0.2 to 1.6 s each, most of them host work between two uses of the card. Those come first: work whose
  result the next iteration does not read (display, its removal, map output, cleanup) goes beside the next pass; FSC, mask
  correction and the model take their half maps on the card. Then finalize and the filter. The parts' sums go through
  files, 2.3 s to write and 2 s to read and add; handing them over in shared memory is tried last.
  Exit: every step above 2 % of the assembly has been shortened or has its reason in Progress.
- **Phase 4, particles that stay.** A part goes to the lane that had it. The lane keeps the images it read, and on the
  card the unshifted observations, under a key of particle list, box, crop and stack files; another key reads anew. Where
  the subset changes (stage 5 on), the master draws the next sample into a copy after the merge, and the lanes read ahead
  while it assembles. The first Phase 4 step is to show that shift and mask are the only inputs of the preparation that
  change between iterations of a stage; if not, only the images are kept. The buffer helps `mlx=no` as well.
  Exit: in stages 1 to 4 the parts report no image read or sent after a stage's first iteration; a planted change of the
  list, the crop or a stack is caught.
- **Phase 5, verification.** Everything of section 6 on the final tree; `resources_policy.md`, `refine3D_policy.md`,
  `solve3D_policy.md` and `mlx_backend_policy.md` say what the code does; the report beside this note, with what is not
  validated (CUDA, Linux unless seen) and a commit message.

| File | What | Phases |
| --- | --- | --- |
| `src/utils/qsys/` | the pool's owner, JOB frames, lanes, testers | 1 2 4 |
| `production/simple_private_exec_driver.f90` | a JOB's directory and threads, dropping a run's state | 1 2 |
| `src/main/strategies/parallelization/` | the refine3D strategy, the PCG master, the master's GPU pass | 1 2 3 4 |
| `src/main/strategies/search/` | the matcher, the particles' flow | 4 |
| `src/main/builder/simple_matcher_ptcl_io.f90` | the buffer kept between passes | 4 |
| `src/main/solve/`, `src/main/commanders/simple/simple_commanders_solve3D.f90` | the starts | 2 |
| `src/main/resources/` | idle lanes, starts at once, kept particles in the plan | 1 2 4 |
| `src/main/volume/`, `src/main/image/`, `src/main/mlx/` | the assembly's steps, the kept observations | 3 4 |
| `AI_notes/` | policies, this note, its report, the index | 5 |

## Progress

(one entry per phase)
