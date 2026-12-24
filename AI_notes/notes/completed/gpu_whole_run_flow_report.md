# GPU whole-run flow: report of the run

On master since 2026-12-22 (`86655d64e`). The text below is the run's own, written before that commit.

The run of [`gpu_whole_run_flow.md`](gpu_whole_run_flow.md): eight phases, 2026-12-20 to 2026-12-22, unattended on the
M5 Ultra (30 cores, 96 GiB, the Apple GPU), from SIMPLE `364446c39` with mlx-fortran `9089786`. Nothing is committed:
the change is the working tree, 70 files, four of them new (this report among them). The plan's Progress holds every
number's detail; this page is what to read first.

**Ruling R9 passes on S1.** On beta-galactosidase the final tree's GPU block (G3, seeds 1 to 10) has its median
corrected FSC 0.143 shell at 89.5 against the CPU-only block's 90; a loss needs more than one shell and p < 0.05
(here p 0.325). **Decision 4, as ruling R13 revised it, holds:** the loop (the slowest part's reference preparation
and partial reconstruction, the assembly and the model) is shorter at every scaling point and no point's iteration is
slower. Its fall at the largest box measured, 364, is 11 %, where the plan first asked for more than 30 %; ruling R13
made that a number to report. Per iteration at the point's largest box and for the whole run, base against final
(G3, seed 1, medians of two interleaved runs an arm):

| Point | Box, states | Loop, base (s) | Loop, final (s) | Change | Whole run, base (s) | Whole run, final (s) | Change |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| S1, beta-galactosidase `solve3D` | 162, 1 | 2.01 | 1.61 | -20 % | 102 | 92 | -10 % |
| S2, streptavidin `solve3D` | 88, 1 | 0.31 | 0.29 | -5 % | 64 | 64 | -1 % |
| S3, beta-galactosidase `refine3D_auto` | 256, 1 | 8.71 | 5.78 | -34 % | 110 | 80 | -27 % |
| S4, FlhB `refine3D_auto` | 288, 1 | 20.96 | 12.62 | -40 % | 280 | 203 | -28 % |
| S5, beta-galactosidase padded | 364, 1 | 28.02 | 24.84 | -11 % | 192 | 175 | -9 % |
| S6, three states `solve3D` | 128, 3 | 2.53 | 1.96 | -22 % | 537 | 388 | -28 % |
| S7, TRPV1 `refine3D_states` | 160, 3 | 3.01 | 2.21 | -27 % | 447 | 443 | -1 % |

On the GPU route the results did not move where the base repeats itself: every per-iteration FSC file of the final
tree equals the base's at S2, S3, S4, S5 and S7, and at S1 through stage 4, where the pose records of three seeds
are identical in every number. With `mlx=no` every output is the base's byte for byte. **Not validated:** nothing
ran on an NVIDIA card (the Blackwell steps below); boxes above 364 (the particle flow's insertion refuses 384 and
432 under `mlx=yes`, so the fit there is arithmetic and tests); a full-box multi-state run (TRPV1's schedule reaches box
160); and the nonuniform filter's device, whose working set is two to three times what its size function says.

**Fitted onto master on 2026-12-22, with one change.** Master's `c02535e9e` measured the master's PCG on CUDA at 91 to
118 bytes a padded voxel and kept the allowance at 128 bytes; Phase 6 had lowered it to 96 from Metal's peaks (73 to
76). The fitted code keeps 128, so the cache needs no clear part of its own. A PCG that the card does not hold solves on
the host under `mlx=yes` too, on a lane as in the master. The numbers of this page are the run's, on its own base; what
was tested after the fit is in the plan's Progress, "Fitted onto master".

## What the run built

G3 stays (three resident lanes of ten threads, `mlx=yes`). One process for a whole iteration was measured and
rejected (Phase 2). What changed is what happens around the parts' search:

- **The states' assemblies run side by side on the lanes** (Phase 3). After the parts' pass each lane assembles
  one state with the master's own routine; the master commits the lanes' records and stays the project's one owner.
  Where the card does not hold every assembly at once the lanes take it in turn (Phase 6).
- **A state's chain stays on the card** (Phases 4 and 5): both halves' finalized operators from their finalize to
  their last solve, the base pair for the nonuniform filter, the envelope's passes on the filter's device; the maps
  are written by a thread a volume beside the filter's work.
- **Classic multi-state `shc` reads the card's scores** (Phase 1): 2.5 s an iteration over S6's two `shc` stages
  against 6.2 s.
- **The memory is charged as measured** (Phase 6): the kept operators beside the PCG device's allowance (96 bytes a
  padded voxel in the run, 128 again after the fit), a state's assembly in a lane's demand, so that `nparts=0` plans
  and admits it.

## Changes by phase

The driver's diffs are in `/Users/hael/agent_runs/gpu_whole_run_flow/review/phase_N.diff` (a phase's own change) and
`full_after_N.diff` (the tree after it). Files a phase changed, of them code (`src/`, `scripts/`).

| Phase | Files (code) | What |
| --- | ---: | --- |
| 0, the base and the measured search | 14 (11) | records only: the devices' traffic by state and step, the loop's table, the `shc` walk's counts, the pose record under `print_states=yes`; no computed value changes |
| 1, multi-state `shc` on the card | 13 (10) | the dense rows route: every reference of a batch scored on the matching device, the host's walk reading a row where it scored (decision 10: dense) |
| 2, one process against G3 | 1 (0) | nothing taken in: decision 5 failed, ruling R12 redesigned the plan, and neither prototype part is faster on G3 |
| 3, the states on their lanes | 19 (15) | `rec3D_master_exec` takes the states to assemble and returns what it made; a lane's JOB for one state; the dealt schedule; the state's record |
| 4, a state's chain on the card | 15 (12) | the kept operators (two slots, a token a slot) and the kept base pair |
| 5, the envelope and the writes | 23 (19) | the envelope's passes on the filter's device, two kernels; `volume_writer` |
| 6, the fit and the states at once | 24 (17) | the allowance from the measured peaks, the kept operators charged, the cache's own room; a lane's demand with its state's assembly; the card in turn; the model cube's live count |
| 7, verification | 3 (0) | this report, the plan's Progress and the notes' index row |

## Decisions taken under delegation (each recorded in the plan's Progress, under the phase named)

- *Rulings.* R12 (the redesign around G3 with the states split, after Phase 2's stop) and R13 ("Put them back":
  Phases 4 and 5 stay, decision 4 revised) changed the plan; both are recorded where they were first applied (Phase
  2 closed, Phase 6). R11's condition did not hold (the streptavidin key-off payloads differ from the master
  flow's), so the CPU-only references are this run's own (Phase 1).
- Phase 0: S5 is box 364 (384 is refused by the insertion's work share); S7's start map regenerated, its schedule
  reaches boxes 88 and 160 only; S3 and S5 run the 2,756 particles `solve3D` left active; diagnostics ride on
  `print_states=yes`.
- Phase 1: dense, not tiled (59 % against 53 % less `shc` time; tiled needs a kernel of its own); the label rule
  judged on medians of three; the route is for particle passes over several states only.
- Phase 2: each prototype part judged alone in production form; a third round for all arms; no identity rerun
  where the source is byte for byte the earlier phase's.
- Phase 3: the model stays in the master (its band needs every state's FSC, its sections are one file pair); a
  lane's JOB is the worker's program with existing keys; the merged field is written before the lanes are sent;
  the first iteration of a stage that seeds its trailing chain is the master's.
- Phase 4: the operators are kept only where they fit beside the solve and the filter's bank; FSC, cFAR, the mask
  correction and the model's feed were not moved to the card (below).
- Phase 5: the hole filling went to the card with growth and edge; the maps go to the writer and are joined before
  the reference-set record; the writer is joined at each assembly's end; opens and closes stay on the main thread.
- Phase 6: decision 4's rule fixed before its runs, the withholding applied and undone as R13 ruled; the allowance
  96 and not 80 bytes; the cache's cap left where it was; the turn by lanes with the share told through `ncunits`;
  residency before breadth; under a plan the master stays charged its own assembly; box 432 not forced.
- Phase 7: no source change; the key-off identity is Phase 6's (the same bytes, three hours earlier); the label
  rule read on medians with the lower tail reported.

## Restores, deviations and rejected alternatives

- **One process for a whole iteration is rejected** (Phase 2, decision 5; ruling R12 followed). I1 (one stream) is
  6 to 25 % slower than G3 at every streptavidin stage and 19 to 42 % at every three-state stage; I3 (three streams)
  6 to 26 % and 16 to 38 %. The card serves three processes' queues about a third faster than one process's. Both
  prototypes and their two parts (rows submitted ahead; the dense draw on the team, about 2 % where the card is
  quiet, below its rule) are patches outside the tree (`scratch/keep/src_p2_I1.patch`, `src_p2_I3.patch`,
  `src_p2a.patch`, `src_p2b.patch`). **Tiled `shc` scoring** (Phase 1) likewise (`src_p1_tiled.patch`).
- **Decision 4 failed as written and was revised** (Phase 6, ruling R13): the loop at box 364 fell 13 %, not more
  than 30 %. Phases 4 and 5 were withheld from the tree and put back, byte for byte.
- **Phase 4 built less than its text.** The kept operators and the kept pair are in; FSC, cFAR, the mask correction
  and the model's feed stay on the host's copies: they would need a new half-map device for at most 0.46 s of a 29 s
  iteration, and the model is the master's.
- **The model is not on the lanes** (Phase 3; decision 15 names it): it stays the master's step.
- **S5 is box 364 and S7 runs at boxes 88 and 160** (Phase 0). Box 432 is refused by the insertion's work share on
  both layouts (Phase 6).
- **A failed identity on the way, fixed** (Phase 5): two MRC headers' rms deviation one unit in the last place, from
  a helper put under `image%rmsd`; `rmsd` was restored to its text.
- **A regression on the way, fixed** (Phase 6): the corrected allowance let the MLX cache grow from 27 to 39 GB at
  box 364 and the master's step slowed by 3.8 s; the cache's cap was put back where it was.
- **Two size functions were found too small by the new records**: the model cube's (six live cubes counted, 9.2
  measured; corrected to ten, with the measurements in a test) and the nonuniform filter's device (not corrected).
- **Left out**: the dense rows' host bytes in a part's demand (8 bytes a reference and batch particle in the
  search's state and 12 in the batch's buffers: 30 MB a part at S6, 200 MB at 20,000 references by 500 particles).
  Phase 1 left it to the resource phase and Phase 6 did not take it; the verification phase did not change the
  verified binary for it.
- **Not regenerated by the run**: the indexes under `AI_notes/specification/` (outside every phase's files); the fit
  onto master regenerated them.

## Evidence by block

All paths are under `/Users/hael/agent_runs/gpu_whole_run_flow/scratch/keep`; the installs are `frozen/base_gpu`
(the unchanged base) and `frozen/final` (the working tree's build, md5 of `simple_private_exec` `5896c81d...`).

- **The final comparison** (Phase 7; 28 runs, G3, seed 1, base and final interleaved, each started at a one-minute
  load of at most 3; `p7/final_g3_table.txt`). The table above with its noise: the loop's change is 2.6 (S2) to 18
  times the base's noise, and 1.7 times at S5; the iteration's change at S6 (-5.6 %) is inside that
  point's noise (26 %: the last stage's table fill on the shared card), its whole run is not (518, 556 against 394,
  383 s). Corrected FSC shells, base; final: S1 89, 90; 89, 89. S2 49; 49. S3 93; 93. S4 61; 61. S6 64 in every
  state of every run. S7 75, 74, 47 in every run. By stage at S1 the gain is where the nonuniform filter runs (box
  150: loop 1.63 to 1.35 s; box 162: 2.01 to 1.61 s; boxes 88 to 140 within 5 %); at S6 the two `shc` stages go from
  3.17 and 9.17 s an iteration to 2.17 and 2.52 s, and the later stages' loop falls 19 to 23 % (the lanes).
- **The same results on the GPU route** (`tools/res_same.sh`, `tools/poses.py`): per-iteration `RESOLUTION` files
  identical, base against final, in 104 of 104 iterations at S2, 10 of 10 at S3 and S4, 5 of 5 at S5 and in each of
  S7's three states, 67 of 106 at S1 (to the end of stage 4, as base against base). The pose records of seeds 1, 6
  and 9 at S1: identical in every recorded number through 68, 64 and 71 iterations.
- **Ruling R9** (`p7/quality.txt`): GPU 89 92 90 93 89 83 89 90 89 90 against C3 90 90 90 89 93 85 90 93 89 90;
  medians 89.5 and 90, worst 83 and 85, ranges 10 and 8; no loss flagged; one GPU seed (6) outside the C3 range.
- **Bgal reliability** (three runs a seed at seeds 1, 6 and 9 on the final tree, seed order rotated): 90 90 89; 83 90
  87; 89 90 90. Two flags (below shell 88), both at seed 6, against one on the base's G3 (88 90 83) and one on its C3
  (85 89 89); 132 s of wall per satisfactory run against the base's 124 on G3 and 251 on C3. Diagnosis: through
  stage 4 the final tree's records are the base's number for number; seed 6 lags from stage 3 on both trees and both
  routes and its last stage recovers it or not; no race, lost update, wrong sample or stale buffer is shown
  (`runs/p7_rel_diag/`).
- **Streptavidin**: final G3 seeds 1, 1, 2, 3 at corrected shells 49, 49, 49, 50 (direct FSC 0.5: 41 in all); C3 50,
  49, 44, 48; no poor run on either route.
- **The three-state labels** (accuracy / ARI at S6, seed 1): final G3 0.8738 / 0.6969 and 0.8584 / 0.6767; base G3
  0.8796 / 0.7190 and 0.8341 / 0.6294; C3 0.8534 / 0.6680. Over the eight runs of the phase (G3 and A0) the lowest
  is 0.8319 / 0.6257 on the final tree and 0.8341 / 0.6294 on the base, the medians 0.8594 / 0.6777 and 0.8587 /
  0.6784. One seed's runs span 0.04 to 0.05 in accuracy on both trees, so the plan's 0.01 margin is read on medians.
- **The planner control** (A0, base against final, two interleaved runs an arm; `p7/final_a0_table.txt`): whole
  runs 111, 112 against 105, 100 s at S1; 65, 66 against 62, 62 at S2; 618, 601 against 355, 414 at S6, where the
  plan's line ends `assembly on 3 lane(s) at once`.
- **Key-off identity** (`mlx=no`, one thread a process; `runs/p6_identity_p6_e.txt`): `simulated_workflow
  suite=6vxx` 189 files, streptavidin `solve3D` in shared memory 139 payloads and at `nparts=2` 144, the three-state
  case on two lanes 113: all identical to the base, on the final install. It held at the end of every phase that
  changed production code.
- **Gates** (`runs/p7_gates/`, `runs/p7_checks/`). `scripts/check_tree.sh` and `mlx_seam` pass. The working tree's
  three builds (Release with MLX, Debug with MLX, Release without MLX; no compiler warning) pass the fast gate, 15 of
  15 each. Release with MLX: `unit_parallel` 869 assertions (its `suite=resource_plan` 376), `forked_process` 255,
  `unit_reconstruction` 3,003, `unit_pftc_align2D3D` 10,041, `gpu_route` whole 2,502 under `mlx=yes` and under
  `mlx=auto` (`suite=device_lifetime` 205 under each), `lib_polar_matching suite=fill_flow_matrix` 167, the master GPU
  flow's four `master_step_reference` fixtures with `suite=all` and `suite=plants`. Debug with MLX: `resource_plan`
  376, `unit_parallel` 869, `forked_process` 255, `device_lifetime` 205 under each key, `pcg_reconstruction` 93.
  Release without MLX: `resource_plan` 376, `unit_parallel` 869, `forked_process` 255, `unit_reconstruction` 3,003,
  `gpu_route mlx=auto suite=pcg_reconstruction` 25. `scripts/run_mlx_qualification.sh metal` passes on Release and on
  Debug (the CUDA texts through clang's front end and on the host with their plants, `gpu_route mlx=yes` whole, the
  PCG phantom under `auto`, `lib_polar_matching`). `multistate_workflows suite=shc` passes under `mlx=yes` and under
  `mlx=no` (three states found, accuracy and ARI 1.0 against the planted states). The summary of section 7's gates
  equals Phase 0's summary of the base line for line (`runs/p7_gates/summary.txt` against
  `runs/p0_gates/summary.txt`): the one failure is the base's own, 12 checks `fraction cFAR: default plot retained` of
  `lib_reconstruction`'s 5,969 on both Release builds, which is also why `run_mlx_qualification.sh cpu` exits 8 on
  that step alone.
- **Memory** (Phase 6, on these bytes): the PCG's measured peak is 0.70 to 0.73 of its charge at boxes 88 to 364, a
  lane's 0.72 to 0.84; three lanes at once hold 12.5 GB (S6) and 22.3 GB (S7) of the card with their caches. The
  fallback order ran on planted device sizes under `mlx=yes` and `mlx=auto`: three lanes at once, two, one, one
  without kept operators, then a stop (`yes`) or the host (`auto`).
- **Plants.** Every new check was shown to fail on a planted defect: Phase 1 six, Phase 3 the dealing and a killed
  lane, Phase 4 seven, Phase 5 ten and five kernel-text errors, Phase 6 eleven.
- **Commands.** `tools/run_pt.sh <install> <point> <G3|C3|A0> <seed> <repeat> [keys]` (the scaling points' commands
  are in Phase 0's entry), chained by `tools/chain_pt.sh`; the tables `tools/p7_final.py`, `tools/p7_quality.sh`;
  the gates `tools/p7_gates.sh`; the journals `state/journal_phase_N.md`.

## Left open for the maintainer

- **The nonuniform filter's device** takes 279 to 288 bytes a voxel for its bank and 444 to 653 for its level loop
  where `nu_filter_device_bytes` counts 200 (boxes 96 to 162). Nothing overflows: the filter runs in the room the
  solve's allowance (768 bytes a voxel) left. The function, its fit and the kept operators' "beside" use the smaller
  number; the filter's owner should count or free.
- **The master's pass does not hold the filter's arrays** in its budget when it fits the model's cube; at boxes 88
  to 162 the model built beside them is the single-state master's largest peak (0.91 to 0.925 of the PCG's charge).
- **Beta-galactosidase at seed 6** stalls on both trees and both routes; its cause (slow stages 3 to 6) is not
  established, and three runs a seed give no rate.
- **The dense rows' host bytes** are not in a part's demand (above).
- **A part is charged about twice its footprint** at three states, so `nparts=0` ends S6 on two lanes; and
  **`refine3D_auto` refuses `nparts=0`** (its sigma2 bootstrap stops), on the base too.
- **Box 364 parts**: a part's MLX peak less its resident bytes exceeds its work share (5.5 against 4.3 GB), on the
  base too; the insertion's work share is also what refuses boxes above about 377.
- **The lanes' dealt passes write no seed line** in `QSYS_RESIDENT_BENCH` (the seed is sent with the JOB).
- **Two turn-taking defects are caught only by a real planted run** (the lane not told its share; the turn not
  taken): no tester runs a master step.
- **The writer gains little at box 364** (its threads slow the filter's bank beside them) and takes a thread a
  volume, not a queue.
- **The model is not on the lanes**, and the first iteration of a stage that seeds its trailing chain is the
  master's.

## The Blackwell steps (decision 2; nothing below ran on an NVIDIA card)

The CUDA texts of the two new kernels (`simple_nu_near`, `simple_nu_flood`) passed clang's front end and the host
shim with their plants; that shows neither speed nor correctness on NVIDIA. On the Blackwell node, base build
against final build:

1. `scripts/run_mlx_qualification.sh cuda <build>` on both, then `simple_test_exec test=gpu_route mlx=yes` whole on
   the final build: the new checks are there (`pcg_reconstruction`: kept against loaded operators equal to the bit;
   `nu_filter_device`: the envelope's passes against the host's to the bit; `polar_matching_device`: the dense rows
   under their bound; `device_lifetime`: a planted small share, on a card that keeps 1 GiB a process, not 4). Then
   `unit_parallel suite=resource_plan` and the four `master_step_reference` fixtures, `suite=all` and `plants`.
2. Memory against the charges, which were measured on Metal only: `>>> PCG ALLOCATOR PEAK` and the lanes'
   `RESOURCES_STATE` records beside `nvidia-smi`, at the largest boxes the card admits. The allowance, the model's
   ten live cubes and the filter's working set are MLX allocator figures of this machine.
3. The cache. A larger one was slower on memory shared with the host; on a card with its own memory that may not
   hold. Time one large-box assembly both ways.
4. The states in turn, without a plant: three states at box 256 need three shares of 20.9 GB with kept operators,
   which a 32 GB card does not have. A three-state `refine3D` there should log `>>> STATE ASSEMBLY the GPU holds 1
   of 3 lanes' assemblies at once` (or 2), keep the operators and finish.
5. Time: the loop per iteration and the whole run, base against final, on the node's own sets (PfCRT `solve3D` as
   in the master flow's hand-off, and a multi-state set). On a discrete card every crossing is a PCIe transfer, so
   the kept operators (a third less sent, half less fetched a state) may count for more than here.
6. The dense `shc` route: `multistate_workflows suite=shc mlx=yes`, and a three-state `solve3D` for the labels.
7. Linux alone: the writer's suite and the multi-state key-off identity case (the rule that the writer's threads
   never open or close a file was tested with this machine's gfortran runtime only).

## Proposed skill edits (not applied: a skill is edited on the maintainer's word)

- `simple-main-strategies-search`, `simple-refine3d`, `simple-main-pftc`: one line each for the dense rows route of
  multi-state `shc`.
- `simple-refine3d`, `simple-main-strategies-parallelization`, `simple-main-volume`: a paragraph each from the
  refine3D policy's "The states on their lanes" (who assembles, the dealing, the card in turn, the lane's JOB and
  its log `RESIDENT_DEALT_<kind>_<job>.log`).
- `simple-main-volume`: the kept operators (slots, tokens, which host routines stop), the kept pair and who
  releases it; `rec_device_hold_fit`, `rec_device_sharers`, the measured-peaks test; the writer (what it takes, the
  joins, why opens stay on the main thread).
- `simple-main-nu-filt`: the bank's kept pair and its checks; the port's `soften`, the two kernels, the unsettled
  status.
- `simple-main-image`: `image_msk`'s field, components and passes; `cos_edge_weights`; `open_volume_write`.
- `simple-main-resources`: a lane's charge with its state's assembly, `RESOURCES_STATE`, the kept operators' term.

## Commit message (SIMPLE; mlx-fortran unchanged)

```
Assemble a multi-state refine3D's states on the lanes and keep a state's chain on the card

On the local queue's resident lanes a run of several states assembles each
state on a lane after the parts' pass (rec3D_master_exec takes the states
and returns what it made; the master commits the lanes' records and stays
the project's one owner). The card holds as many assemblies at once as keep
a state's operators and the lanes take it in turn beyond that; a planned
layout (nparts=0) charges a lane the larger of its part and a state's
assembly.

Wherever a state is assembled, both halves' finalized operators stay on the
PCG device from their finalize to their last solve and the base pair is
left on the card for the nonuniform filter; the envelope's passes (holes,
growth, edge) run on the filter's device; the maps are written by a thread
a volume beside the filter's work. Classic multi-state shc reads its scores
from rows the matching device computed for the whole batch.

The kept operators are charged beside the PCG device's allowance, which is
held to measured peaks by a test and stays at 128 bytes a padded voxel for
CUDA; the model cube's working set counts ten live cubes. With mlx=no every output is the
base's byte for byte (simulated_workflow 6vxx, streptavidin solve3D in
shared memory and at nparts=2, a three-state refine3D on two lanes).

Review-before-push: the lanes' assembly is a new route of a refine3D
iteration (one project owner: the refine3D policy's "The states on their
lanes"); the nonuniform filter's device takes two to three times its size
function; nothing ran on an NVIDIA card.
```
