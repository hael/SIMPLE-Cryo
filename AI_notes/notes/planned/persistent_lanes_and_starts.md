# Lanes that live as long as the run, starts side by side, a shorter assembly

Status, 2026-12-23: all five phases done on the M5, see the [report](persistent_lanes_and_starts_report.md); CUDA and Linux
are open. Written against `27dd9feba`; the base is `c0c407653`, the
tree with the PCG master, the matcher and the refine3D iteration split into steps. Work on the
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

4. (2026-12-22, Hans confirmed 4 to 6) The starts' random orientations and noise volumes are made by
   the master, in order, before any start runs. Today start 2 draws after start 1 has used the random stream, which cannot be kept when they run at once.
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
| 1, 3, 4 | identical | the three-state `refine3D`, card records, touched suites, fast gate |
| 2 | `nstarts=1` identical; `nstarts>1` new draws | as above; each start against the same start run alone |
| 5 | verification | three builds, all suites, identity set, time block |

Identity set, `mlx=no`, one thread, fixed seed: `simulated_workflow suite=6vxx`, streptavidin `solve3D` with `nparts=2`,
the three-state `refine3D` with `nparts=2`. Time block: beta-galactosidase, streptavidin and three-state `solve3D`, base
and candidate in turn, three pairs, and the first two with `nstarts=3` under `mlx=yes` and `mlx=no`. Both are run whole
once, on the final tree; a phase runs its quick case, and one timed run where it claims a gain. A step stays if it is
faster on a run it is meant for and slower on none beyond the base's own spread. One that is not is taken out and
recorded with its numbers.

Stops: a difference that cannot be explained; a decision the code makes impossible; memory that does not hold on the M5
in the layout `nparts=0` plans. No ruling may waive the identity set. Comments in the code cite no plan.

## 7. Phases

- **Phase 0, the base.** A Release build of the base with its install frozen; the quick case and one run of each data
  set; the assembly's record by step at boxes 88, 162, 256 and 288, with card and host time apart for each step.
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
- **Phase 4, particles that stay.** Settled 2026-12-23, after reading both chains. The first plan (raw images in the
  lane, unshifted observations on the card, a sample drawn ahead) is replaced by one store both routes share.
  - What changes between iterations of a stage: the shift, the mask's radius and, per particle, the noise region (the box's
    while the particle is on the disk). Up to the cropped, unshifted spectrum nothing else enters. So the lane keeps that
    spectrum per particle, in host memory: the search shifts it, the reconstruction's observation is its inverse transform.
  - Key: per particle its stack, its place in it, the stack file's size, time and inode, and the noise region; for the store
    the two boxes, the two masks and the route that made it. What differs is made again from the raw image, alone.
  - It replaces the record buffer (`mlx=no`) and the raw buffer (card) of a cropped pass: the same memory or less, with as
    many slots as the pass has particles. A pass at the particles' box keeps its raw buffer for the pass, as before.
  - No card memory stays between passes, so the master's steps meet the card as before. The lane drops the store at REST;
    a pass that cannot use it drops it; a process that is no lane releases it at the pass's end.
  - Part k runs on lane k where the lanes are as many as the parts, which every planned layout has; with more parts than
    lanes a lane's parts replace each other's spectra. No other dealing is needed.
  - Not built: the sample drawn ahead of the assembly. From stage 5 on the particles two samples share are kept.
  Exit: within a stage only the particles new to the sample or with another noise region are read or sent; a planted
  change of the list, the crop, a mask or a stack is caught.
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

### Phase 0, 2026-12-22: the base, without the assembly's record

Base `c0c407653`, Release with MLX, fast gate passed, install frozen. The three-state case and one card run of each data
set exist. The assembly's record by step at the four boxes is not made yet; it comes before Phase 3, which alone needs it.

### Phase 1, 2026-12-22: lasting lanes, done on the M5

- One pool per process (`simple_qsys_process_pool.f90`), borrowed by every `qsys_env`; `set_layout` starts only the
  missing lanes and leaves those too many idle; the ends of the five programs stop it, a forked stream stage forgets it.
  A JOB runs in its log's directory. A new frame, REST, tells the lanes that a run is over.
- `lane_hold` is released at the end of every run whose lanes assembled states; before, a run without trailing kept it,
  which only the end of the lane's process hid.
- The survey counts what the waiting lanes hold as free for the next parts. It was charged twice before, within a stage too.
- A lane of the layout that dies still fails the run. One the layout leaves idle is replaced when it is needed.

| Check | Result |
| --- | --- |
| Three-state `refine3D`, `mlx=no`, one thread | 113 payloads, none differ |
| strep `solve3D`, every stage, 400 particles, two parts, `mlx=no`, one thread | 155 payloads, none differ |
| Card records, bgal and strep, three lanes | same through stage 4; after it one build does not repeat itself either |
| Process ids a lane, bgal and strep | 1 and 1; the base had 17 and 10 |
| `nparts=0`, strep | six lanes, then five, then six: six process ids in all; 4 iterations below the five planned lanes, base 10 |
| Master killed in a running `solve3D` | its six lanes gone within 0.5 s |
| `forked_process`, `unit_parallel`, `unit_stream`, fast gate | pass |
| Planted: a pool that restarts at a change of layout | the new case fails on the process ids |

Wall time of `solve3D`, one run each: bgal 97.2 s to 94.9 s, strep 63.7 s to 58.7 s, strep with `nparts=0` 63 s to 60 s.
A lane's resident set at the start of a part reaches 4.4 GB late in bgal, against 3.0 GB in the base.

Not verified: Linux (the reading of another process's memory there is new code, not yet compiled) and CUDA.

### Phase 2, 2026-12-22: starts side by side, done on the M5

- A start is a whole shared-memory `refine3D`, one job on one lane, in its own directory (`simple_refine3D_starts.f90`;
  private program `refine3D_start`). The directories and what the run takes back are `simple_solve3D_starts.f90`'s.
- The master draws every start's orientations and volumes before any runs. With `nstarts > 1` starts 2 and on therefore
  differ from the base's, as section 6 allows.
- The planner's count: `plan_refine3D_starts`. Three starts on the M5 take three lanes of 10 threads, on both routes.
- Found on the way: a lane whose last job's directory had been removed reported an error at its next job, which then
  ran. A lane now changes to a job's directory without asking for its current one.

| Check | Result |
| --- | --- |
| Three starts on three lanes against the same three in turn, `mlx=no`, one thread | every map, curve, sigma2 file and project record the same; only paths and timings differ |
| `nstarts=1`, strep `solve3D`, every stage, `mlx=no`, one thread, against the base | 155 payloads, none differ (build before the lane's directory fix) |
| Five starts on three lanes | finish |
| A lane killed inside a start | the run stops with the lane, the start and its log's path; no lane left |
| `nparts=0`; two starts where the cores hold one | three at once; in turn |
| Whole `solve3D`, bgal, three starts, `mlx=yes` | ends normally on one set of lanes, 100.6 s |
| `forked_process`, `unit_parallel`, `unit_reconstruction`, `unit_core`, `unit_ui`, fast gate | pass |

Stage 1 with three starts, `nparts=3 ncunits=3 nthr=10`, wall time in seconds, every run made:

| Data, route | In turn (Phase 1's build) | Side by side | Of which the starts |
| --- | ---: | ---: | ---: |
| beta-galactosidase, `mlx=yes` | 28.7 | 18.9, 20.3, 29.7 | 10 |
| beta-galactosidase, `mlx=no` | 33.3, 37.7 | 22.9, 24.5, 32.8 | 13 |
| streptavidin, `mlx=yes` | 35.0 | 24.4 | 13 |
| streptavidin, `mlx=no` | 49.3 | 31.4 | 23 |

The rest of stage 1 is the docking of the starts, 8 to 20 s for three and about 40 s for five on a busy machine. It is
now up to half of the stage or more, and its spread is the spread of the table. The docks run one after another at about
0.6 s each, no faster on 30 threads than on 10, and the average docks again the pairs that the scoring docked.

Not verified: Linux, CUDA, a cluster queue. `script=yes` only writes the job script, as before.

### Phase 2, second part, 2026-12-22: a consensus of the starts' poses instead of docking

Hans: "We do not need to use volumetric docking. We can use the code we have in place for generating a consensus
solution", then "Yes, build it". The rule is in `solve3D_policy.md`; the code is `find_consensus` in
`simple_solve3D_starts.f90` on `common_frame` and `weighted_consensus` in `simple_ptcl_consensus.f90`. The fit of the
program `ptcl_consensus` itself refuses stage-1 poses: it needs half of the rows to agree, and under `pgrp_start=c1` the
rows of a D2 particle scatter over its mates.

The first version chose the reference by the starts' agreement, as the docking did, and lost a TRPV1 run the docking had
won. The ten TRPV1 seeds of three starts each were then judged against a finished 4.1 A solution (share of a start's
particles within 20 degrees of it, C2; chance 0.4 %):

- 7 of the 30 starts are right (22 to 26 %), one is partly right (9.5 %), one barely (5.6 %), the rest are at chance.
- The mean matching score over the shared particles is higher in every right start (0.4318 to 0.4336) than in any other
  (at most 0.4309). In the five seeds with a right start it is the highest of the three each time.
- Agreement cannot do this. In seed 2 the two wrong starts agree with each other on 8 % of the particles beyond
  chance, more than either does with the right one; in seeds 1 and 10 one start is right and agrees
  with no other on more than 1 %.
- The starts of bgal and strep are all right, and their scores are equal within the noise.

So the score names the reference, and the others count as far as they agree with it.

Whole runs, three starts, `mlx=yes`, final FSC=0.5 / 0.143 in A, docking against consensus:

| Data, seed | Docking | Consensus | Stage 1, s |
|---|---|---|---|
| TRPV1 1 | 6.62 / 4.15 | 6.62 / 4.09 | 43 -> 31 |
| TRPV1 2 | 7.98 / 6.77 | 6.62 / 4.15 | 42 -> 31 |
| TRPV1 3 | 6.62 / 4.09 | 6.62 / 4.15 | 49 -> 30 |
| TRPV1 5 | 6.62 / 4.15 | 6.62 / 4.09 | 41 -> 30 |
| TRPV1 10 | 6.62 / 4.15 | 6.48 / 4.09 | 40 -> 30 |
| bgal 1 | 4.73 / 3.93 | 4.73 / 3.89 | 27 -> 11 |
| bgal 2 | 4.73 / 3.89 | 4.66 / 4.03 | 21 -> 11 |
| strep 1 | 3.61 / 3.12 | 3.52 / 3.12 | 26 -> 14 |

Each run had half of the cores and another run beside it, so the times are of a shared machine. Under the docking, bgal
seed 1 gave 4.60 / 3.89 in one run and 4.73 / 3.93 in another of the same command: differences of a shell or two are
noise. TRPV1 seed 4 has no right start and ends at 6.9 to 7.2 A under the docking and under the first consensus; it was
not repeated with the final rule, and neither was strep seed 2 (3.61 / 3.12 under both).

On the CPU route (`mlx=no`, bgal seed 1, ten threads a part) stage 1 with three starts takes 13 s, the reference is the
same start and the pairs agree as on the card. That run was ended after stage 1.

Checks: `solve3d_stage_1_starts` plants five starts (one wrong, four right for 40 to 70 % of the particles, own frames,
hands and origins) in C1, C2 and D2, and two wrong starts that agree with each other. `nstarts=1` (strep, every stage,
`mlx=no`, one thread) against the base: 155 payloads, none differ.

Not verified: PorF, whose failed start gave the feature its reason; its logs show stage-1 scores of 0.422 to 0.434 that
did not separate the runs, but over different samples of a run, not over the same particles. The data is not on this Mac.

### Phase 3, 2026-12-23: the assembly, done on the M5

- Displays are written beside the end of the iteration: the strategy owns the volume writer (`map_writer`) and joins it in
  `distr_finalize_iteration`. The nonuniform filter's maps go through the same writer. Old displays are removed without a
  shell (`del_files_matching`).
- Host passes over whole volumes run on the master's team: window, envelope and support of the operator, density scaling,
  the packing and adding of the trailing chain's records, volume copies, `mask3D_soft`, the 3D `cendist`. Sums whose order
  matters (`rmsd`, `mean`) stay serial.
- A half's right-hand side and kernel are started on the card and waited for by the next step (`start`, `settle` in
  `simple_rec_device_mlx.f90`). The device's trial transform is not waited for at a size the pass has opened before.
- The label smoothing takes its pair costs from a table and visits a voxel's neighbours once for all candidates.

The assembly's seconds over a whole `solve3D`, `mlx=yes`, `nparts=3 ncunits=3 nthr=10`, one run each on a quiet machine:

| Step | bgal before | bgal now | strep before | strep now |
| --- | ---: | ---: | ---: | ---: |
| total | 44.1 | 31.2 | 14.2 | 11.1 |
| nonuniform filter | 8.5 | 5.3 | 1.7 | 1.3 |
| operator finalize | 6.6 | 4.2 | 2.0 | 1.5 |
| base solve | 4.6 | 4.1 | 1.4 | 1.3 |
| raw read and summation | 2.6 | 3.1 | 0.6 | 0.6 |
| operator setup | 2.5 | 0.8 | 0.8 | 0.5 |
| map write wait | 0.9 | 2.2 | 0.5 | 0.7 |
| regularized solve | 2.2 | 1.6 | 0.5 | 0.4 |
| start-up of the device (init) | 2.0 | 0.6 | 0.8 | 0.3 |
| trailing chain | 1.8 | 0.5 | 0.5 | 0.4 |
| cleanup and display removal | 2.4 | 0.0 | 1.0 | 0.0 |

"Before" is Phase 2's build. An earlier run of an unchanged assembly gave 41.8 and 13.9, so the spread is about 5 %. The
sum of the stages' wall times went from 92.3 s to 81.4 s on bgal and from 59.5 s to 57.7 s on strep; two builds on the way
gave 84.1 and 75.9, 57.5 and 60.2. On strep that is within the noise.

What is left above 2 %, and why it was left:

- The solves, and the filter's candidates and levels, are mostly the card's own work.
- The map write wait grew because the work it ran beside got shorter. The reference set's record digests those maps, so it
  needs them whole. Moving the record to the iteration's end gains nothing: only about 10 ms of host work follow.
- `fsc and cfar` is mostly the cone FSC, which already visits only the rows a cone reaches, in parallel.
- The final's measurement runs once a run. The reference set's record was not split into its parts.
- Raw read: reading and writing a part's file by several threads at offsets was built, was identical, and was taken out. The
  parts' writes on strep went from 2.8 s to 5.2 s, on bgal they stayed within their spread (7.5 to 13.8 s, summed over
  three parts), and reading and adding gained 0.3 to 0.8 s on bgal alone.

Handing the parts' sums over in shared memory was not tried. On bgal it could touch 2.5 to 4.6 s of a lane's writing and
3 s of the master's reading in a run of about 80 s, and it can save only a part of them; it needs memory that is cleaned up when a process dies.

| Check | Result |
| --- | --- |
| strep `solve3D`, every stage, 400 particles, two parts, `mlx=no`, one thread, against the base | 155 payloads, none differ |
| `unit_core`, `unit_image`, `unit_reconstruction`, `unit_cart_align3D`, `unit_heterogeneity`, `unit_numerics`, `unit_parallel`, fast gate | pass |
| `lib_reconstruction` | fails on this Mac's missing plot tools alone (12 assertions "default plot retained") |
| `master_step_reference`, `mlx=yes`, strep it60, bgal it95; the filter alone, bgal and strep it95; `gpu_route suite=device_lifetime` | pass |
| Final FSC=0.5 / 0.143, bgal and strep, `mlx=yes` | 4.66 / 4.03 A (before 4.73 / 4.03) and 3.61 / 3.12 A (the same) |

Not verified: Linux, CUDA, several states on the card, and the assembly's record at box 288.

### Phase 4, 2026-12-23: particles that stay on their lane, done on the M5

- `ptcl_spectra` (`src/main/builder/simple_ptcl_spectra.f90`) keeps each particle's normalised, cropped, unshifted
  spectrum in the lane's host memory. A polar pass at a cropped box fills what is missing before its batches; the batches
  and the reconstruction read no image (`fill_pass_spectra`, `take_records`). The record buffer is gone.
- The crop's routines in `simple_image_fft.f90` share their steps (`norm_noise_fft`, `clip_shift`), so an image and its kept
  spectrum go through the same code. On the card the preparation has two halves, `crop` and `prepare_spectra`.
- REST has the lane drop the store. A part is charged it on both routes, and an assembly on a lane is too.
- Shared memory with `pose_cont=yes` holds Cartesian references beside the polar search and keeps its raw images.
- The store has slots to spare, four square roots of the particles. With a sixteenth, a sample of 509 after one of 470 on
  beta-galactosidase lost every spectrum.

What a part took from an earlier pass, of the particles it prepared (three parts, part 1):

| Stages | bgal | strep |
| --- | ---: | ---: |
| 1, 2 (one fixed sample) | 95 % | 95 % |
| 3, 4 (one fixed sample, noise regions still changing) | 82 %, 93 % | 90 % |
| 5 to the last (a new sample each iteration) | 37 to 41 % | 60 % |

With small samples of a large set (the identity case, 200 of its particles a part) stage 5 on shares none: the draw takes
the least updated particles first.

Milliseconds a pass, mean of three parts, `mlx=yes`, one run each, Phase 3's build against the first build of this phase:

| Pass | fill | preparation | whole pass |
| --- | ---: | ---: | ---: |
| bgal, stage 1 | 31 to 6 | 43 to 30 | 165 to 121 |
| bgal, stage 2 | 30 to 2 | 46 to 35 | 179 to 143 |
| bgal, stages 3 and 4 | 30 to 8 | 51 to 41 | 225 to 205 |
| bgal, stage 5 | 30 to 23 | 48 to 40 | 438 to 456 |
| bgal, stages 6 to 8 | 29 to 23 | 58 to 48 | 493 to 496 |
| strep, stage 1 | 17 to 3 | 51 to 46 | 224 to 196 |
| strep, stage 2 | 17 to 2 | 48 to 44 | 225 to 203 |
| strep, stages 3 and 4 | 17 to 5 | 43 to 39 | 316 to 301 |
| strep, stage 5 on | 17 to 12 | 49 to 45 | 499 to 473 |

The whole runs went from 88.8 to 86.1 s and from 59.0 to 57.2 s, which is within the spread of a run. From stage 5 on the
fill and the preparation are still cheaper; what the whole pass does there is within the spread of its other steps.

| Check | Result |
| --- | --- |
| strep `solve3D`, every stage, 400 particles, two parts, `mlx=no`, one thread, against the base | 155 payloads, none differ |
| Card records against Phase 3's build, bgal and strep | the same through stage 4, as far as that build repeats itself |
| `lib_polar_matching suite=particle_preparation_matrix`, `mlx=yes` | pass; from the kept spectra and from the images bit for bit the same, all transfer-function flags, several chunks |
| `unit_parallel suite=particle_spectra` | pass; a changed list, place, stack, noise region, crop, mask or route is made again, and nothing else |
| `unit_core`, `unit_image`, `unit_reconstruction`, `unit_cart_align3D`, `unit_heterogeneity`, `unit_numerics`, `unit_parallel`, `gpu_route`, fast gate | pass |
| `lib_reconstruction` | fails on this Mac's missing plot tools alone (the 12 assertions as before) |

Not verified: Linux, CUDA, several states on the card, and how often a noise region changes on other data. Alternating
runs of the two builds belong to Phase 5's time block.

This phase as committed (`c263dabbc`) had a defect, found in Phase 5: see there.

### Phase 5, 2026-12-23: verification

**A defect of Phase 4, found by the three-state run and fixed.** In a classic `shc` pass over several states with `mlx=yes`
the host prepares the particles and the card inserts them. The insertion took the pass's kept spectra without asking who
had made them; the host's have another phase origin than the card's. After the first iteration the three states of the
`P2_05` set stood at 192, 0 and 192 A at FSC=0.143, against 21 to 23 A in the base and in Phase 3's build. The last stage
runs at the full box, where nothing is kept, and brought the run back to 6 A, so its end did not show it: it was seen
because the run took 399 s against 355. Single-state runs on the card prepare and insert on the card and were right, and so
was the CPU route.

Now the store serves only the route that made its spectra (`serves`), `get_planes` refuses the host's as `get` refuses the
card's, and an `shc` pass on the card reads its images again for the insertion, as the base did. `test_route_that_asks`
holds the rule. First iterations of the same command, FSC=0.143 of the three states in A:

| Build | Iteration 1 | Iteration 2 |
| --- | --- | --- |
| base | 21.3, 22.6, 21.3 | 21.3, 22.6, 21.3 |
| Phase 3 | 22.6, 22.6, 21.3 | 21.3, 21.3, 22.6 |
| Phase 4 as committed | 0, 192, 384 | 0, 384, 384 |
| fixed | 21.3, 22.6, 22.6 | 21.3, 21.3, 22.6 |

What let it through: Phase 4 listed several states on the card as not verified and was committed all the same. A phase that
changes who prepares or who inserts runs one case of each pairing of the two before its commit.

**The gates.** Three builds, every suite, the identity set and the time block, on the fixed code; the tables are in the
report. The identity set is the base's to the byte in all three cases. bgal is 14 % shorter over three pairs. With several
states on the card the run is not shorter: outside the table its passes are shorter in stages 1 and 2 and equal after, and
the table had more work in both runs than in the base's two. The time block has fewer pairs than section 6 asks, but for bgal.
