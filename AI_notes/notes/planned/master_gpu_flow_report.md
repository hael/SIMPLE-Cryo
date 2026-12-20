# Master GPU flow: report of the run

Run `master_gpu_flow`, 2026-12-19 to 20, on the M5 Ultra, unattended; the plan is
[`master_gpu_flow.md`](master_gpu_flow.md), whose Progress section holds every phase's detail and log paths.

**The route quality rule passed.** On beta-galactosidase the final tree's GPU block (G3, seeds 1 to 10) has its
median corrected FSC 0.143 at shell 89 against 89 for Phase 0's CPU-only block, one-sided permutation p 0.675: no
loss flagged (ruling R9). Two seeds stalled (6 at shell 82, 9 at 77; the CPU-only worst is 88), as Phase 0's base
GPU block stalled on seed 6 (81); reported, not gated. **The master's step** (seconds an iteration, seed 1, median;
Phase 0's eight base runs against the final tree's two): beta-galactosidase 0.727 to 0.535 (-26.5 %; over seeds
1 to 10 -30.4 %), streptavidin 0.293 to 0.207 (-29.3 %). **The whole run**: beta-galactosidase 1.242 to 1.021 s an
iteration (-17.8 %; 129.8 to 108.3 s a run), streptavidin 0.724 to 0.624 (-13.8 %; 73.8 to 63.6 s). **Not
validated:** nothing ran on an NVIDIA card (the Blackwell steps below); Phase 8's steps (the operator's finalize, a
half-map device, the holder flow) were measured and not built; the Potts sweeps on the card were restored to the
host; the native final's `RESOURCES` record still writes -1 for MLX's peak.

## Changes by phase

The driver's diffs are in `/Users/hael/agent_runs/master_gpu_flow/review/phase_N.diff` (files a phase changed, of them
code).

| Phase | Files (code) | What |
| --- | ---: | --- |
| 0, the base | 7 (6) | the double-precision reference of the master's steps, its capturing PCG stand-in and `test=master_step_reference` |
| 1, the failures proven | 2 (1) | controls in the resource plan's tests; the red tests kept as patches until their fixes |
| 2, one session a step | 31 (27) | `gpu_session` (default device and cache limit saved and restored once); six devices stop setting them; owners for every step; `mlx_seam` rule 8; the lifetime suite |
| 3, one fit test | 11 (9) | `rec_device_fit` and `rec_insert_fit` shared by the plan and the devices' setup; the master's GPU step fitted against the device alone; one charge evaluation for plan and admission |
| 4, the M5 qualification | 3 (0) | the reconstruction policy's fit test; the Blackwell steps of the session and the fit tests |
| 5, the master's host | 19 (10) | timers (NU levels and Potts, the envelope, the model's steps, the master's MLX peak); decision 8's fixes (a), (c, g), (f), (h), each exact |
| 6, the pass and the model | 25 (15) | `master_gpu_pass` (one route, session, budget, traffic for the master's devices); the model's padded, transformed, expanded cube built on the card |
| 7, the NU filter | 24 (15) | the NU device: candidates, costs, level loop, Potts weight and composition on the card (one box kernel); the Potts sweeps on the host |
| 8, the half maps and the operator | 2 (0) | measured, not built; the reconstruction policy says what runs where |
| 9, the final block | 3 (0) | this report, Progress, the index row |

## Decisions taken and numbers set (under delegation; each recorded in Progress)

- Ruling R9 replaced the route rule (Phase 1); ruling R10 reduced the measuring (Phases 2 to 9), recorded in section 6.
- Phase 0: the reference's bound 1e-6 kept (measured 5.1e-7); identity exclusions (sigma2's layout digest); the
  speed spreads (bgal wall 8.3 %, master 14.6 %; strep 3.1 %, 9.7 %).
- Phase 3: the planner charges the PCG peak, resident vectors and kept cache (decision 7); two assertions of the old
  PCG rule restated under the new one; under `auto` a master step that cannot fit falls back alone.
- Phase 5: (b) a lean `pftc%new`, (d) the header's statistics and (e) a listing without a shell not done, with reasons.
- Phase 6: the cube bound set at 5.4e-7 (three times the host's 1.8e-7) and corrected under R5 to 1.8e-6 (three
  times the card's 5.87e-7: MLX's float32 transform is about three times FFTW's rounding), both reported; one route
  look for the master's pass (the PCG's form); the projector fitted beside the PCG's resident vectors.
- Phase 7: NU bounds (candidates 9.3e-7, composed 5.4e-7, label share 4.5e-4, one rung) set before their runs;
  costs gathered on the card and the Potts weight summed on the host in double (any team gives the same field).
- Phase 8: the deviation below.

## Restores and deviations

- **Phase 7, the Potts sweeps on the card restored to the host:** the same labels, but 0.083 s a call against the
  host's 0.030 s (too many library calls a colour); the card hands back the level labels, the weight and the costs.
- **Phase 8, not built (a deviation from decision 10, for the maintainer to confirm or reverse):** an instrumented
  run showed the finalize's transforms already on the card (1.6 and 2.4 s a run with their transfers); its host parts
  about 1.2 s plus 1.4 s for the ML halves; moving all of it has a ceiling of about 40 %, the base half alone about
  26 % (below decision 20's 30 %); the half maps' transforms are bound by transfers against the host's 1.75 ms
  transform. Open, with the numbers, in Progress.
- Phase 6: the cube's bound corrected (above). Phase 7: the first timed block stopped at the envelope's evidence
  segmentation, which needs the raw costs; fixed and rerun. Phases 6 and 7: the library's consumer check refused two
  forms (temporaries in a constructor, allocatable arrays of handles); fixed, the candidates retimed or rechecked.
- `refine3D_auto` on the final tree's solved streptavidin project ran one iteration and its final (2.80 Å) in 11 s;
  reported, not investigated.

## Evidence by block

- **Identity** (key off, one thread, against Phase 0's base): 6vxx 189 files and streptavidin 141 payloads
  IDENTICAL after Phases 2, 5, 6, 7 and on the final tree.
- **Route rule** (final tree, `scratch/keep/runs/p9/r9.txt`): above; streptavidin median 50 against 49, no poor run.
- **The master's step by group** (beta-galactosidase, seconds an iteration, Phase 0 to final, seed 1): model 0.127
  to 0.074 (-42 %), NU core 0.101 to 0.048 (-53 %), NU rest 0.096 to 0.084, operator finalize 0.060 to 0.058, solves
  0.077 to 0.073, solve finish 0.021 to 0.012 (-43 %), FSC and cFAR 0.014 to 0.010, mask correction 0.053 to 0.015
  (-72 %), output 0.069 to 0.068, init and read 0.104 to 0.089. Streptavidin: model -43 %, NU core -76 %, mask
  correction -66 %.
- **Reported sets, seed 1, final tree (Phase 0's base beside):** TRPV1 187.4 s, shell 86 (248.6 s, 86); FlhB 266.3 s,
  shell 69 (288.1 s, 70); the three-state project 563.9 s, 6.00 Å all states, accuracy 0.868, ARI 0.695, three of
  three (549.7 s, accuracy 0.869, ARI 0.696); A0 beta-galactosidase 115.2 s, shell 90 (128.4 s, 89), streptavidin
  65.5 s, shell 50 (68.8 s, 50); `refine3D_states` 6.00 Å; `refine3D_auto` 2.80 Å.
- **Memory:** every part's matching and reconstruction record within its share in every timed block; MLX's active and
  cached bytes 0 at every close of the master's pass.
- **Gates** (final tree, `scratch/keep/runs/p9`): `check_tree`, the fast gate on Release and Debug with MLX and Release without
  (no compiler warnings), `gpu_route mlx=yes|auto`, `unit_parallel`, `unit_reconstruction`, `unit_pftc_align2D3D`,
  `forked_process`, `lib_polar_matching suite=fill_flow_matrix`, `mlx_seam` with its plants, the CUDA texts (32
  kernels through clang's front end, their plants caught, 41 unit cases against the Metal reading) pass; the Metal
  qualification passes on Release and Debug; the CPU qualification and `lib_reconstruction` fail on the same 12 plot
  checks as the base.

## The Blackwell steps (decision 3)

In `AI_notes/guides/blackwell_test_handoff.md` ("The session and the fit tests on CUDA"): the CUDA qualification
with `device_lifetime` on an empty and a populated kernel cache; `unit_parallel suite=resource_plan`; `nvidia-smi`
samples beside the `RESOURCES` charge and the parts' MLX peaks; the 240-pixel native-box job refused there before;
PfCRT (`simple_exec prg=solve3D pgrp=c1 mskdiam=160 nparts=4 nthr=24 mlx=yes nsample=25000 nstarts=3 automsk=nu
envfsc=yes`) on the base and final builds, seed 1 twice. Since then also: the model's cube on the card
(`test=gpu_route suite=projector_device`, `master_step_reference suite=cube` on the four fixtures, whose bound was set
from the M5's transform), the NU device (`master_step_reference suite=nu|plants` on the late fixtures; the box
kernel's CUDA text has run only through clang's front end and the host shim), and whether Phase 8's holder flow pays
on a discrete card, where every crossing is a PCIe transfer.

## Review after the merge onto master (2026-12-20)

The run's change was carried onto `996868fcb` by a three-way merge (54 of 69 files byte for byte the run's, the
rest the run's lines on master's timer kinds and test frame) and reviewed read-only; no blocker was found. What the
review found was then fixed in the working tree:

- *Bug.* On the pass's route the assembly read a traffic record nothing wrote, so `PCG ALLOCATOR PEAK` and the
  assembly's bench record said -1. The assembly now reads the pass (`memory_now`) at its end; a distributed
  beta-galactosidase run prints the bytes on all 114 lines, and the step's route line is the route's own again.
- *Lent devices.* The projector and the filter's device were handed out as pointers into components of an object
  without the target attribute; they are now lent and taken back by `move_alloc`, like the PCG's.
- *One route from the first model.* The model tells the pass the PCG's device is coming (`expect_rec_device`): a PCG
  without room decides the route before the first model, the first iteration's cube is fitted beside the resident
  vectors as every later one is, a fallback gives the session back at once, and a remade PCG device is held once.
- *Shared memory.* `open_model_projector` fits the cube's working set where it selects the route; a failure after
  the route is taken stops the run under either GPU key, as the reprojection policy rules.
- *NU device.* A kernel call the library refuses now comes back as the port's status (it was read past); the
  device returns the mean cost gap and the host owns the Potts factor; the device's label count is held to the
  ladder's length by a test.
- *Planner.* `master_gpu_fit` passes an unknown device as the setup does, takes the cube's room from the budget
  and releases the budget on every path.
- *Process state.* The release flag follows a count of open sessions, so a release under a nested session does not
  make the next one skip the library; the pass is an allocatable component; the model's timings are an argument,
  not module state. Under `mlx=no` the master's log is master's again: the pass writes no line of its own, and the
  model and the assembly log their route with its reason (`REPROJECTION COMPUTE ROUTE CPU (mlx=no)`, which the run's
  pass had dropped on the host route).
- *Tests.* `gpu_route` has the sub-suite `NU filter device` (the split phantom on the device against the
  reference, two plants); its measuring routine is the one `master_step_reference` judges the fixtures by
  (`simple_test_nu_ref_fixture`; the four fixtures' values are unchanged to the last digit). The cube is held to a
  rounding bound, not to a multiple of what the device measured: 1.33e-6 to 1.49e-6 against 5.0e-7 to 5.9e-7. The
  lifetime suite covers the lend and return, the expected PCG, the route without room and the nested release; the
  expanded cube's test forces a team of four. Three planted errors (the release flag, the expected PCG ignored, the
  Potts weight a hundredfold) turned the new checks red.

Left as it is, with the reason: the matcher's pass keeps its session after a device is refused (a view device may
still be adopted, and the session must outlive it); the plan's two rows for the cube and the bank beyond the PCG's
peak are zero at every realistic box and stay as the account of it; no fallback inside a model after the route is
taken (the policy's rule).

Run on the M5 (Release, MLX): the static gate; the fast gate (15 entries); `gpu_route` under `mlx=yes` and `auto`
(12 suites, 2387 assertions); `unit_image`, `unit_reconstruction`, `unit_parallel`, `unit_pftc_align2D3D`;
`master_step_reference` (`nu`, `cube`, `plants`) on the four fixtures; beta-galactosidase solve3D at seed 1,
distributed on the GPU, in shared memory on the GPU and distributed with `mlx=no`: each ends at shell 87 (direct)
and 90 (corrected, 3.63 A), as the run's blocks did. Not run: anything on NVIDIA or Linux.

## Proposed skill edits

Applied on the maintainer's word (2026-12-20):

- `simple-main-nu-filt`: the device route (the port, the device's branches in `setup_nu_dmats`,
  `optimize_nu_cutoff_finds`, `nu_filter_vols`), that the envelope's evidence segmentation reads the raw costs, and
  the device's registered suite.
- `simple-main-strategies-parallelization`: `master_gpu_pass` as the master's one owner of its devices, from the
  assembly to the next model, with its lend and return and the lifetime suite.
- `simple-main-volume` / `simple-main-image`: `rec_device_fit`, `rec_insert_fit` and `projector_volume_fit` beside
  their sizes, called by the device's setup and the plan alike; the projector's `project_volume`; the devices' suites.
- `simple-modern-fortran`: in an array constructor of `mlx_array` handles only named handles, and no allocatable
  handle component (the forms the library's consumer check refuses; the fast gate runs it on the device files).

## Commit message (SIMPLE; mlx-fortran unchanged)

```
Give the refine3D master's GPU step one session, one fit test and its own pass

One gpu_session owns a GPU step's default device and cache limit and restores
both once; the plan and the devices' setup share the PCG and insertion fit tests.
The distributed master's devices live in one pass from the assembly to the next
model: the model's padded cube and the NU filter's bank, levels and composition
are built on the card. Host fixes of the master's step (parallel reference-set
digests, the expanded cube's addressing, the masks' passes, the solved map's
check) are exact. The master's step is 26 to 30 % faster on beta-galactosidase
and streptavidin; key-off results are unchanged.
```
