# GPU whole-run flow: one 3D loop on the card, scaled by states and box

Status, 2026-12-20: planned, every decision ruled by the maintainer on 2026-12-20, for one unattended run on the
M5 Ultra; replaces the uncommitted draft of 2026-12-19 (the host around the card). Base: SIMPLE's master at the
launch with the code of the master GPU flow committed, and the head of mlx-fortran's `main` that SIMPLE's build fetches, both recorded in
Phase 0; no pin (ruled). Depends on: the master GPU flow ([`master_gpu_flow.md`](master_gpu_flow.md); validated:
Phases 0 to 7 built, gated, key-off identical and R9-clean on the M5; in the maintainer's working tree, not in
master); MLX streams used from several host threads at once (validated: no; Phase 1).

Terms. *G3* is `nparts=3 ncunits=3 nthr=10 mlx=yes`, *A0* `nparts=0 mlx=yes`. The *one-process route* is
`refine3D_inmem_strategy`, which `solve3D` uses when no `nparts` is given. A *team* is a group of the process's
threads that does a lane's work. The *loop* is one iteration's 3D work: the insertion's sums, the operator's
finalize, the PCG solves, the half maps' FSC, cFAR and mask correction, the NU filter, the reprojection model and the
search's references. A *scaling point* is a set at a box and a number of states (section 5).

## 1. Why

Per iteration on the master GPU flow's final tree (G3, seed 1, its `p9_final` runs; ms; master = reprojection model
plus assembly, workers = the slowest part):

| Set, stage box, states | Master | Workers | The workers' largest item |
| --- | ---: | ---: | --- |
| beta-galactosidase 88, 1 | 146 | 161 | partial reconstruction, 33 % |
| beta-galactosidase 120, 1 | 315 | 235 | partial reconstruction, 31 % |
| beta-galactosidase 130, 1 (NU on) | 589 | 468 | table fill on the card, 35 % |
| beta-galactosidase 162, 1 (NU, envelope, mask FSC) | 1,691 | 611 | reference preparation (the model's files read and uploaded), 32 % |
| TRPV1 160, 1 | 1,722 | 1,743 | table fill on the card, 31 % |
| FlhB 120, 1 | 1,356 | 1,314 | particle buffer fill, 23 % |
| three-state 100, 3 (`shc`) | 767 | 8,358 | orientation search on the host (no GPU route), 87 % |
| three-state 128, 3 (NU on) | 1,826 | 12,655 | table fill on the card, 80 % (card busy 0.70 to 0.93) |

- *Box.* The master's step grows close to the cube of the box, the workers' close to its square: with the same
  features on, bgal's assembly goes from 106 to 335 ms between box 88 and 162 (finalize 20 to 94, solves 21 to 75,
  FSC 7 to 45); the master's time against the workers' goes from 0.9 to 2.8. `solve3D` stops at box 162 on bgal;
  `refine3D` at the particles' box (256 for bgal and TRPV1, 288 for FlhB) has not been measured. Scaled from box 162
  by the cube, bgal's master would take 6 to 7 s an iteration against the workers' 1.5 s (an estimate; Phase 0
  measures it).
- *States.* The master's step grows linearly, one state at a time at about the single-state cost (1,398 ms of
  assembly for three states at box 128 against 471 for one at 130). The workers grow with `nspace × nstates`: at
  three states the card's table fill paces the run, and the first two stages of a multi-state `solve3D` run `shc` on
  the host (213 of the three-state run's 548 s).
- *Memory.* The master's PCG on the card needs 128 bytes a voxel of the twice padded box (`REC_FFT_PEAK_BYTES`), so
  1 KB a voxel of the particles' box: 4.4 GB at 162, 17 GB at 256, 34 GB at 320, 66 GB at 400. The M5's 77.8 GiB
  fit it to about box 430, a 32 GB card to about 315; above, the fit test sends the master to the host.
- *Crossings.* Each step on the card is entered and left. A worker fetches its accumulators (411 MB a part an
  iteration at bgal's box 162) and writes them to a part file; the master reads and sums them, uploads them for the
  finalize, fetches its result, uploads it again for the solve, fetches the solution, computes the half maps' FSC on
  the host, uploads the pair to the NU device, fetches its result, writes the reference set, reads it back for the
  model and writes the polar references; each worker reads and uploads them (184 MB a part an iteration). Each of
  these grows with the box's cube or square and with the states.

The particle side showed what joining does: moved one at a time the steps gained little; joined on the card they made
whole `solve3D` runs 1.5 to 3.6 times faster (`gpu_particle_flow`). The master GPU flow moved steps one at a time,
and its last step (Phase 8) had a ceiling of 3 to 4 s of bgal's 108 s. This plan joins the loop on the card, so that
nothing leaves it within an iteration except what the host must decide or write, and judges the loop as a whole at
each scaling point.

## 2. Contract

- `mlx=no` gives the base's bytes at one thread on every route; a file that is no longer written is the only added
  exclusion. `mlx=no` makes no MLX call.
- An explicit `nparts` keeps the distributed route and its files.
- One code path for Metal and CUDA: no branch on the vendor outside the backend files.
- Where the loop does not fit the card, each step falls back as the fit tests decide today (the step on the host
  under `auto`, a stop under `yes`): no run that runs today fails.
- `mlx=yes` is judged by R9 of the master GPU flow against the CPU-only route.
- One project owner: the process that runs the stage; nothing else writes the project.

## 3. Decisions and rulings

1. (2026-12-20, Hans) The plan "carefully considers scaling in terms of (1) number of states (2) size of the
   molecule", and "getting one continuous flow on the GPU" is the goal even where single steps gain little.
2. (2026-12-19, Hans) "We will not optimize Nvidia vs. M5 separately." Tuned on the M5; Blackwell is the
   maintainer's check after the run.
3. (2026-12-19, Hans: "Handing the model straight to the card sounds interesting") The model reaches the search on
   the card inside one process, not through device memory shared between processes (that needs MLX changes).
4. (2026-12-20, Hans) The loop is judged as one step: the moved steps stay if the loop's own time per iteration (the master's
   step, the workers' reference preparation and partial reconstruction) falls by more than 30 % at the largest box
   measured (the repository's rule for a second code path), and no scaling point's iteration is more than 5 % slower
   (guessed). A step is not judged alone.
5. (2026-12-20, Hans) The lanes become teams of one process, each on its own MLX stream, sharing the card's model and sums.
   Phase 1 measures it first: three teams of ten on three streams against G3's three processes, on streptavidin and
   the three-state set (where the table fill paces). The loop is taken if each refine3D stage's iteration is no more
   than 5 % (guessed) slower than G3's; otherwise the run stops with the numbers, and the choice between one stream
   with the teams' batches interleaved and process lanes with files is the maintainer's.
6. (2026-12-20, Hans) States go through the loop one at a time (the master GPU flow's decision 14). The card keeps each
   state's half maps and references until the search reads them; while the card runs state s+1, the host runs state
   s's host steps (automask, noise level, segmentation, writes). Memory, from the code's own byte formulas: the
   holder 8 bytes a voxel of the box a state (134 MB at 256); the references `nspace × nstates` at about 161 KB a
   reference at box 128, growing with the box's square (16 GB for 2,500 directions and ten states at box 256).
7. (2026-12-20, Hans) Above the fit, the loop keeps on the card what fits, in this order: the search's references, the solve,
   the NU bank, the model's cube. Phase 6 measures the PCG device's real peak at boxes 256 to 432 against the
   128-byte allowance; a measured peak below it corrects the allowance in the same change, with its test.
8. (2026-12-20, Hans) The host keeps the PCG's scalar driver, the atomic prior, automask's threshold and components, the NU
   noise level and segmentation, the solve finish, the display, the writes and digests (the master GPU flow's
   decision 11). It works on copies fetched once a state; writes that no step of the next iteration reads go to a
   writer thread joined at the stage's end, and a failed write stops the run at the join.
9. (2026-12-20, Hans) The NU envelope's voxel passes (growth and edge) join the loop: at box 162 the envelope takes 346 of the
   assembly's 1,482 ms an iteration and grows with the box's cube.
10. (2026-12-20, Hans) The `shc` search gets a GPU route in this plan: it is the largest item that grows with the
    states (213 of 548 s at three states, all on the host). The card fills the scores `shc` would visit (each
    reference's best in-plane score for the particle, a team's batch at a time); the host walks them in `shc`'s own
    stochastic order with its own exit rule and stores what `shc` stores. The order, the exit rule and the stages are
    unchanged; the scores differ from the host's by rounding only. Accepted by the three-state labels (accuracy and
    ARI no more than 0.01 below the CPU route's) and the corrected FSC, with the scores within the dense fill's
    tolerances on a fixture.
11. (2026-12-20, Hans) Measuring as R10 of the master GPU flow: one seed 1 run a scaling point a phase; the final block once,
    on the final tree.

Defaults taken without a question: the note's name; three teams of ten for the one-process route on the M5 (G3's
layout); the 5 % bounds.

## 4. Not in this plan

- The card's kernels and their tuning, the table fill's included: it paces the three-state set and earns its own plan
  once the loop stands. Vendor-specific variants.
- The 2D programs; the stream; SINGLE; layouts across nodes.
- Device memory shared across processes; kernels loaded at the start (each process builds a kernel once, under 1 %
  of a run, and the build is cached on disk).
- Files out of bounds: mlx-fortran; the kernel texts of `src/main/pftc/mlx/`, except a kernel for `shc`'s scores in
  Phase 7 if the dense fill's kernels cannot give them.

## 5. Scaling points, change types and gates

| Point | Set | What it scales |
| --- | --- | --- |
| S1 | beta-galactosidase `solve3D` (`nsample=1500 mskdiam=180`), stages at box 88 to 162 | box, one state |
| S2 | streptavidin `solve3D` (`nsample=5000 mskdiam=85`), box 88 | table fill on the card |
| S3 | beta-galactosidase `refine3D_auto` at box 256 on S1's solved project, 10 iterations | full box |
| S4 | FlhB `refine3D_auto` at box 288, 20,000 particles, 10 iterations | full box, larger |
| S5 | beta-galactosidase padded to box 384 with `prg=scale`, `refine3D_auto`, 5 iterations, timing only | box past 320 |
| S6 | the master GPU flow's three-state set (80,000 particles, box 128, `pgrp=c1 mskdiam=300 nstates=3`), `solve3D` | states, small box |
| S7 | TRPV1 `refine3D_states`, three states at box 256 (`~/data2/trpv1_c2`), 5 iterations | states and box |

S1, S2 and S6 at seed 1 in every phase; S3, S4, S5 and S7 in Phases 0, 6 and 9. S1 and S2 use `pgrp=d2
pgrp_start=c1 automsk=nu envfsc=yes memreport=yes`, as in the master GPU flow's section 5.

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | tests-only and identical (timers) | identity; static and fast gates |
| 1 | measurement and a prototype on an export | decision 5's rule |
| 2 to 6 | identical with `mlx=no`; within the master GPU flow's tolerances with `mlx=yes` | identity; tests and plants; seed 1 at every point |
| 7 | identical with `mlx=no`; scores within the dense fill's tolerances with `mlx=yes` | identity; fixture; S6 labels |
| 8 | layout-changing | planner tests |
| 9 | none | the final block, every gate, the CUDA texts |

## 6. Acceptance

- *Identity:* the master GPU flow's section 6 (one part, one thread, a fixed seed; `simulated_workflow suite=6vxx` and
  a streptavidin `solve3D`), without `nparts` and at `nparts=2`; files the change stops writing named in Progress.
- *Quality:* R9 on beta-galactosidase (seeds 1 to 10) and streptavidin (1, 1, 2, 3) against the CPU-only block; S6
  by its labels (accuracy and ARI no more than 0.01 below the base's, guessed; with `shc` on the card, no more than
  0.01 below the CPU route's, decision 10); S3, S4 and S7 by the corrected FSC within one shell of the base's run at
  the same point.
- *Speed:* decision 4 at every point, per iteration from the records; every phase ends with section 1's table
  extended to every point.
- *Memory:* every allocation echo matches its decision; every measured peak within its charge; at S5 the fit's choice
  for each step and its fallback in the log.

## 7. Rules and stops

- No new parameter. No tolerance, floor or assertion relaxed unless a ruling says so. A fix outside the file table
  gets a row first. Code comments cite no plan, decision or section.
- Stops: decision 5's rule fails; a step cannot stay on the card without a second owner of the project; the `shc`
  route would need another order, exit rule or stage design; a scaling point cannot run on the base; a decision the
  code contradicts.
- Gates no ruling waives: the static and fast gates, the touched areas' unit suites, key-off identity, the memory
  checks, the CUDA texts with their plants, a new test shown red before its fix.

## 8. Phases

- **Phase 0, the base at every point.** Build Release and Debug, gates, commits and machine recorded. Add the
  crossings to the records (bytes and time of each fetch and upload of the master's step, per state) and the
  per-iteration table to `scripts/tools/plot_refine3d_bench.py`. Every scaling point once.
  Exit: section 1's table for S1 to S7 in Progress, with the crossings; identity of the timers; gates green.
- **Phase 1, one process, three streams.** A prototype on a `git archive` export: the matcher's three teams on three
  MLX streams in `refine3D_inmem_strategy`, at S2 and S6, against G3.
  Exit: decision 5's verdict with its numbers in Progress; on a pass, the change in the tree with its tests (three
  concurrent streams give each team the bytes it gives on one stream).
- **Phase 2, the model to the search on the card.** The model's polar references stay on the card for the teams'
  table fill; no reference file read within a pass (a file is still written where a reader outside the pass needs it,
  listed with `rg`). Exit: the reference read and upload gone from the records; identity; one run a point.
- **Phase 3, the sums on the card.** The teams' insertions sum on the card into the finalize's input; no part or raw
  file within a pass. Exit: no accumulator fetch in the records; identity; one run a point.
- **Phase 4, the master's chain on the card.** The finalize for both halves with its vectors kept for the solve; the
  half maps' FSC, cFAR and mask correction from the holder; the NU device and the model fed from the holder (the
  master GPU flow's decision 13). Exit: the crossings of section 1 reduced to decision 8's fetches; identity;
  references and plants for each device; one run a point.
- **Phase 5, states through the loop.** Decision 6's overlap, decision 8's writer thread, decision 9's envelope.
  Exit: at S6 and S7 the host steps of one state overlap the card's of the next (records); a planted write failure
  stops a test run at the join; identity.
- **Phase 6, the box past the fit.** Decision 7: the measured peaks at S3 to S5 and at 432 on a test volume, the
  allowance, the order of fallbacks; a planted small budget shows each fallback.
  Exit: peaks against charges in Progress; the fallback tests green; S5 runs with the log's choices.
- **Phase 7, `shc` on the card** (decision 10). The match device fills each team's batch of `shc` scores (no shifts
  where the stage has none); the host's walk replaces `gen_objfun_vals` in `strategy3D_shc` on the GPU route; the
  pass's route says GPU where it said "this pass has no GPU route". Exit: a fixture test (the walk on the card's
  scores and on the host's choose the same references where the scores agree; the scores within tolerance), shown red
  on a planted wrong order; identity with `mlx=no`; S6's labels by decision 10; the stages' time at S6 in Progress.
- **Phase 8, the planner.** `nparts=0` plans the one-process loop on a node with one card when it fits; an explicit
  `nparts` is never overridden. Exit: planner tests (fits, does not fit, explicit `nparts`); A0 takes it at S1 and S2.
- **Phase 9, final block and report.** Section 6 on the final tree at every point, `refine3D_states` and
  `refine3D_auto`, every gate, the CUDA texts. Exit: `gpu_whole_run_flow_report.md` beside this note, with the
  scaling table before and after.

### File table

| File | What | Phases |
| --- | --- | --- |
| `scripts/tools/plot_refine3d_bench.py` | the scaling table | 0 |
| `src/main/strategies/parallelization/simple_refine3D_strategy.f90` | teams and streams; the loop's order; writer thread | 0, 1, 2, 3, 5 |
| `src/main/strategies/parallelization/simple_master_gpu_pass.f90` | the loop's devices and holder | 2 to 6 |
| `src/main/strategies/parallelization/simple_rec3D_exec.f90` | sums on the card; host steps; overlap | 0, 3, 4, 5 |
| `src/main/strategies/search/simple_strategy3D_matcher.f90`, `simple_matcher_refvol_utils.f90`, `simple_matcher_gpu_pass.f90` | references and sums in the process; the `shc` pass's route | 1, 2, 3, 7 |
| `src/main/strategies/search/simple_strategy3D_shc.f90`, `simple_strategy3D_srch.f90` | the walk on the card's scores | 7 |
| `src/main/pftc/simple_pftc_device.f90`, `src/main/pftc/mlx/simple_pftc_match_device_mlx.f90` | references from the holder; `shc`'s scores | 2, 7 |
| `src/main/pftc/mlx/` kernel texts | a kernel for `shc`'s scores, if needed | 7 |
| `src/main/volume/` (its `mlx/` kernel texts in Phase 4 only) | sums, finalize, half maps, holder, peaks | 3, 4, 6 |
| `src/main/nu_filt/` | NU from the holder; the envelope's passes | 4, 5 |
| `src/main/mlx/simple_gpu_device.f90`, `src/main/mlx/simple_gpu_budget.f90` | streams; the loop's budget | 1, 6 |
| `src/main/resources/simple_refine3D_demand.f90`, `simple_resource_plan.f90` | the loop's demand and plan | 6, 8 |
| `scripts/mlx_cuda_text.py` | the new kernels' CUDA texts | 4, 7 |
| the testers beside each file above, and their suites' registration | tests | the file's phases |
| `AI_notes/policies/mlx_backend_policy.md`, `mlx_reconstruction_policy.md`, `layering_and_project_ownership_policy.md` | what runs where; the one-process owner | the phase that changes it |
| `docs/guides/project_workflows.md`, `docs/installation.md` (their `nparts=0` paragraphs) | the one-process loop | 8 |
| this note, `gpu_whole_run_flow_report.md` | Progress, the report | all, 9 |

## Progress

(one entry per phase, written by the run)
