# Master GPU flow: device lifetime and memory, then the master's step on the card

Delivered, 2026-12-20: the run carried the plan out ([report](master_gpu_flow_report.md)) and its work, reviewed and
merged, is on master (`5c590164d`). Phase 8 (the operator's finalize, the half-map device, the holder flow) was
measured and not built; [`gpu_whole_run_flow.md`](../planned/gpu_whole_run_flow.md) follows. The Blackwell check is
open (`AI_notes/guides/blackwell_test_handoff.md`). The status below is the plan's own, as written.

Status, 2026-12-19: planned, for one unattended run on the M5 Ultra (`master_gpu_flow`), awaiting the maintainer's
review. Replaces the MLX device lifetime and memory plan (`401296b3d`) and the master-flow plan (`982b00562`). Base:
SIMPLE's master at the launch and the head of mlx-fortran's `main` that SIMPLE's build fetches, both recorded in
Phase 0; no pin (ruled). Depends on: the particle flow ([`gpu_particle_flow.md`](gpu_particle_flow.md), in master)
and the fixes of [`review_gpu_distributed_dead_code.md`](../planned/review_gpu_distributed_dead_code.md) (`739a9aabc`).

Terms. The *master's step* is what the distributed `refine3D` master does between two passes of its parts: the
volume assembly (raw sums, each half's PCG operator and solve, FSC and cFAR, the mask-corrected FSC, the ML replay,
the nonuniform (NU) filter, the writes, the display, the reference set's publication) and, at the next iteration's
start, the reprojection model. The *session* (`gpu_session`) owns a GPU step's default device and allocator cache
limit. A *fit test* decides whether an allocation fits a budget. The *holder* (`gpu_array`) keeps an array one device
leaves on the card for another. G3, C3 and A0 are the layouts of section 5.

## 1. Why

Six devices set the default device and three the cache limit, each in its own order, and planning admits work the
devices refuse (Phase 1's first three cases). On the M5 the master's step is 31.7 of 76.4 s of the refine3D stages on
streptavidin and 64.9 of 99.4 s on beta-galactosidase (`739a9aabc`, G3, seed 1, `automsk=nu envfsc=yes`; records and
profile in `~/agent_runs/master_flow_probe`):

| Seconds, `REC_ASSEMBLE` groups | Streptavidin | Beta-galactosidase | Phase |
| --- | ---: | ---: | --- |
| reprojection model | 5.8 | 11.8 | 5, 6 |
| NU: candidates, objective, level loop and Potts sweeps, composition | 6.8 | 8.9 | 7 |
| NU: evidence envelope, noise level, writes | 2.0 | 8.4 | 5 |
| PCG: operator finalize | 2.3 | 6.2 | 5, 8 |
| PCG: base and ML solves (on the card today) | 2.7 | 8.1 | 6 (device made once a step) |
| PCG: solve finish | 1.2 | 2.4 | 5 |
| FSC and cFAR; mask-corrected FSC | 0.7; 0.8 | 1.6; 4.5 | 5, 8 |
| map output, display and its removal, publication, project write | 4.2 | 7.3 | 5 |
| init, solve support, operator setup, raw read and sum, trailing chain | 3.4 | 9.4 | 5 |

## 2. Contract

- `mlx=no` makes no MLX call (probes and clean-up included) and gives the base's bytes at one thread, in every phase.
  `mlx=yes` requires the GPU for supported work; an unsupported step stays on the host. The master decides one route
  for all workers; `auto` falls back only before the commitment; after it a failed worker stops the run, with no
  partial CPU replay.
- At a fixed layout Phases 1 to 5 change no result on either route.
- A step that succeeds or is refused recoverably returns the original default device and cache limit; a second step
  in the same process inherits no setting, handle or charge.
- For identical inputs planning, admission and device setup agree on every known memory limit, and an accepted plan
  passes the device's tests for its declared workload. Runtime checks and their diagnostics stay.
- From Phase 6 the master writes the same files under the same names and formats on the GPU route, their contents the
  CPU route's within section 6's numbers; a file the master writes holds exactly the array the holder keeps. The CPU
  route stays the definition of every step.
- No kernel adds atomically. A reduction over voxels is fixed-order partials combined on the host in double in a fixed
  order, so the GPU route gives the same bits in a second run and at any host team (the Potts beta included).
- Nothing of the master's flow is alive while the parts run: its devices killed, the holder released, the cache
  released and its session closed before the parts are dispatched.
- The seam (`scripts/checks/mlx_seam.py`) holds with Phase 2's rule (only a session's owner sets the device or the
  cache limit) and the backend policy's section 4 exceptions; rule 7 (no library matrix product in a device file)
  stands. Refusals are statuses and SIMPLE's errors, never `error stop`.
- A host fix may make a check cheaper, never weaker. Ports, factories, opaque arrays, the resident particle flow, the
  project owner, the numerical algorithms, the update order and the random draws are kept.
- No new command-line key, environment variable or default; `mlx` keeps its default `no`.

## 3. Decisions and rulings

1. (2026-12-19, maintainer) One run, in this order: Phase 0 the base; Phases 1 to 4 the session and the fit tests;
   Phases 5 to 8 the master's step, host first, then the GPU steps by measured size; Phase 9 the final block and the
   report.
2. (2026-12-19, maintainer) No pin, measured in blocks: control and candidate are built from one tree pair and run
   interleaved, and a number judges only its block. Identity exclusions, masks and the comparators' rules are frozen
   in Phase 0; spreads are measured in each block.
3. (2026-12-19, maintainer) The M5 works and judges; the Blackwell host is the maintainer's check after the run. The
   synthetic discrete-card cases (8 and 96 GiB) run on the M5 as fixture inputs. The report lists the Blackwell steps:
   decisions 4 to 7's tests on CUDA, the kernel cache empty and populated, `nvidia-smi` samples beside the allocator
   records, the 240-pixel native-box case behind the earlier refusal, and PfCRT (`simple_exec prg=solve3D pgrp=c1
   mskdiam=160 nparts=4 nthr=24 mlx=yes nsample=25000 nstarts=3 automsk=nu envfsc=yes`, base and final, seed 1 twice).
4. The session: a `gpu_session` with `new` and an idempotent `kill` in `simple_gpu_device`. One owner per matcher
   pass, standalone particle flow, model projection and PCG solve, and from Phase 6 one per master's step. The probe
   uses the same save and restore; route inspection never leaves a session open. Factories pass the session to the
   devices that change the cache; the numerical ports hold no runtime state; a borrower cannot end the session or
   outlive its owner. No global session, reference counter, finalizer dependency or per-batch open; the thread the MLX
   guard allows. It saves the previous device
   before selecting and the previous cap at the first change (`mlx_set_cache_limit(..., previous=...)`; zero is
   valid), closes after the last borrower has released its arrays and its work has completed, and restores the cap,
   then the device, once. Buffer-release points and the CUDA kernel cache stay. The setter has no recoverable status
   in mlx-fortran `0667bfa`: recoverable failures are tested around it, recovery from a library abort is not claimed.
5. The fit tests: checked 64-bit routines beside the allocation, on plain shapes and budget values, with no MLX call,
   device allocation or workflow import, returning the limiting term, the required and available bytes and the
   effective cache or chunk count. The device's setup and the estimator call the same routine; `gpu_budget` owns the
   share, reserve, work and cache limits. Every array Phases 6 to 8 add has one, tested at two sizes and one byte below,
   at and above each limit.
6. Scheduling stays: one part per initial lane, equal teams, the five-core rule when `nthr` is absent, the search
   order, given layouts. At readmission the route, part IDs, team and part count stay; the limits are recomputed for
   each active count from the original maximum down to one; zero feasible lanes stops before dispatch with the binding
   reason. An explicit part count bypasses planning, its devices run the same setup tests, and no estimate alone
   shrinks or vetoes it.
7. Each allocation is counted once: the master's charge beside the workers on unified memory at start-up and
   readmission; distinct peaks for the sequential projection and PCG; live objects and kept cache until released; on a
   discrete card each master step against its own budget and each worker against its concurrent share; idle resident
   contexts (0.34 GB each on the Blackwell host) in the headroom; nothing the node reading already holds counted again.
   From Phase 6 the master's peak is its largest device's plus the holder's, which lives across the assembly and the
   model.
8. Host first. Phase 5's candidates, each kept only with a measured gain and byte identity: (a) the reference set's
   re-read digests every file serially (`refine3D_provenance%new`, `read_record`, under `iteration_nu_envelope`):
   digest them in parallel, values unchanged (ruled 2026-12-19: the digest stays); (b) the model's `pftc%new` in
   `read_filter_reproject_refvols` allocates a bank, a reference memo and per-thread plans the master never uses;
   (c) the serial zero fills and scaling of `image%new`, `pad_fft` and `expand_cmat`; (d) `wmrcslices` and the header's
   `rmsd` pass; (e) `remove_iteration_displays` listing files through `execute_command_line`; (f) `automask3D`,
   `envmask3D_from_lmask`, `set_edgecc2background`, `cos_edge`; (g) `comp_addr_phys2`, `comp_addr_logi`, `get_fcomp`
   and `is_zero_dp` in scalar loops, callers named by Phase 0's profile; (h) `finish_distributed_half_job` (the
   checks, the closed-form agreement, `report_beyond_band_excess`, the diagnostics writes).
9. The master's pass, in `strategies/parallelization`, is the only construction site of the master's devices. It
   opens the route once through `open_gpu_route` and holds one session, one budget and one traffic record for the
   step, the holder and the devices (PCG, projector, half-map, NU), which borrow the session from their factories. It
   lives from the assembly to the next iteration's model, then kills the devices in reverse order, releases the
   holder, calls `release_gpu_cache` and closes the session last. The projector takes the pass's budget instead of
   `budget%largest_buffer()`.
10. (Ruled 2026-12-19) The GPU steps, each judged before the next: Phase 6, the model's padding, transform at twice
    the box and expanded cube on the card from the volume the host read and filtered, the projection unchanged, the
    polar references written as today; Phase 7, the NU filter's candidates, cross-half objective, level loop
    smoothing and comparisons, Potts beta and sweeps (eight parity colours of the 26-neighbourhood, at most six
    iterations), packing and composition, from the pair the host uploads; Phase 8, the PCG operator's finalize
    (right-hand side packing, deapodization and mask, density finalize and preconditioner, ML prior shell sums) with
    its solution in the holder, a half-map device (direct FSC, cFAR's cones, the mask correction's transforms and shell
    sums), and the NU device and the model fed from the holder.
11. On the host under any key: the raw read and sum; the PCG's scalar driver and window steps; the atomic prior;
    `automask3D` and its threshold, components, growth and edge; the NU noise level and evidence segmentation; the
    solve finish; the display; the writes and digests. The host fetches once a state what these need (the pair's
    average, the final labels) and uploads the noise level, masks and keyed phases.
12. The phase randomization uses the host's keyed draws (`FSC_PHASE_SEED` with `which_iter`, state, family), uploaded.
13. The model takes the holder only when it carries the digest of the reference set the model's guard reads
    (`spherical_fsc_valid`); otherwise, and at a first iteration, after a restart or for a missing state, it reads
    the files, which stay the definition.
14. Several states: one state at a time on the card; the holder keeps each state's halves until the model.
15. Objects, each behind a port and a factory of its owner: the pass (`strategies/parallelization`); the holder,
    existing (`mlx`); the PCG device, extended (`volume`); the half-map device (`volume`); the NU device (`nu_filt`);
    the projector device, extended (`image`).
16. Tests: a stand-in per port; a double-precision reference in test code for each new step, judged stage by stage,
    the host's routine at the same beta for the Potts sweeps. Each planted error turns a test red: the padded volume
    not centred; a Friedel mate not conjugated; a candidate filtered at the next rung; a lower candidate smoothed at its
    own radius; the tent's width off by one; a Potts colour holding two neighbours; a voxel moved finer than it entered
    the sweeps; a label off by one in the composition; the unpadded box's deapodization stencil; the preconditioner
    from the other half; a shell sum over the wrong shell; a shell index off by one in the FSC; the other half's
    transform; the mask not applied before the masked FSC; phases randomized from the wrong onset; the holder's array
    of the other half or the previous iteration.
17. CUDA: every kernel carries its text with the shared prefix (`simple_gpu_kernel_text.f90`), checked by
    `scripts/mlx_cuda_text.py` with the new folders in `DEVICE_GLOBS`; no CUDA vector type names in kernel texts.
18. mlx-fortran: Phases 1 to 4 change nothing in it; if Phases 6 to 8 need a change, the run works on an export of
    `.deps/mlx/src` through `SIMPLE_MLXF_SOURCE_DIR`, follows its gates and delivers a second diff.
19. (Ruling of 2026-12-17) The quality reference is the CPU-only route (`mlx=no`). Resolutions are the corrected FSC
    0.143 of `FINAL FSC CHECK` with the direct one beside it. The maintainer's runs at the head of 2026-12-19 show no
    quality drop on the GPU route.
20. (Ruling of 2026-12-17) No step is kept or skipped by its share: a step is kept if it is faster at equal quality,
    faster meaning a gain above 30 % in its own time.
21. (Ruling of 2026-12-21, maintainer) A master's PCG that the card cannot hold solves on the host under `mlx=yes` as
    under `auto` (`compute_route%no_room` in `plan_rec_fft`), and the plan charges it its host vectors; the parts keep
    the GPU. This replaces Phase 3's refusal under `yes` of a plan whose master's PCG does not fit, which stopped a
    `solve3D` at box 256 on a 16 GB card (the final's PCG charged 18.3 GB against 16.0 GB) before any part ran. A
    model cube that does not fit beside a PCG that does still refuses under `yes`. Measured on the dell's RTX PRO
    2000 Blackwell (beta-galactosidase, 5,513 particles, box 256, `pgrp=d2`, `nparts=0 mlx=yes`): the refine3D
    master's MLX allocator peak was 91 to 118 bytes a padded voxel at padded sides 176 to 324 (0.71 to 0.92 of the
    128-byte allowance, against 0.57 to 0.59 on Metal), so the allowance is not loose on CUDA and stays; the final
    on the host took 26.8 s of a 7 min 52 s run (FSC 0.143 at 3.67 A direct, 3.44 A corrected).

Defaults taken without a question: the names `simple_master_gpu_pass`, `simple_halfmap_device`,
`simple_nu_filter_device` with their factories and `_mlx` devices; constants in the owning `simple_defs_<domain>.f90`;
the fixtures' iterations (one dense, one late a set, recorded in Phase 0).

## 4. Not in this plan

- The parts' preparation, partial reconstruction, residual and memos; handing the model to an in-process matcher.
- The PCG's scalar driver, the solves already on the card, the atomic prior; the NU noise level on the card.
- Moving human-only outputs off the critical path; the stage's start-up reconstruction and the final's part layout.
- The master's thread rule (`simple_master_layout.f90`); scheduler tuning; mixed lanes; CPU/GPU cap precedence;
  forwarding arbitrary child command lines; device memory shared across processes; SINGLE.
- Kernel rewrites of the particle path, library matrix products, TF32 (no `matmul` exemption, no change to
  `MLX_ENABLE_TF32`); a new CTest process.
- Files out of bounds: `src/utils/qsys/` but the three files of the table; `src/main/strategies/search/` and
  `src/main/pftc/mlx/` but in Phases 1 to 4, and `simple_matcher_refvol_utils.f90`.

## 5. Sets, layouts and blocks

- Beta-galactosidase `prg=solve3D pgrp=d2 pgrp_start=c1 nsample=1500 mskdiam=180`, streptavidin the same with
  `nsample=5000 mskdiam=85`, both `automsk=nu envfsc=yes memreport=yes`; the set's `input.simple` from
  `~/data2/agent_runs/nightly_triage/scratch/keep/real/inputs/<set>/` remapped into a fresh directory by
  `~/data/mac_project.sh` (as `~/agent_runs/master_flow_probe/run.sh`). TRPV1 from the same folder; FlhB and the
  three-state project with the particle flow's tools (`~/agent_runs/gpu_particle_flow/scratch/keep/tools/`,
  `run_flhb.sh`, `chain_p0_ms_prep.sh`), with `automsk=nu envfsc=yes` added.
- Layouts: G3 `nparts=3 ncunits=3 nthr=10 mlx=yes`; C3 the same with `mlx=no`; A0 `nparts=0 mlx=yes` without `nthr`
  or `ncunits`. Other controls: `nparts=2 ncunits=1`; `mlx=auto`; the three-state `refine3D` pass of
  `test=multistate_workflows suite=labels_prepare`; a standalone `reconstruct3D` from its saved input; a CPU job after
  a GPU job in the same process.
- Seeds through `SIMPLE_SEED`; each run's seed and generator version checked in its project afterwards
  (`adopt_run_seed` reads a stored seed only under `continue=yes`). A quiet machine: one-minute load at most 3 before a
  run, `uptime` in every log; qualification-script thread limits stay out of production runs.
- Blocks. Phase 0: G3 and C3 on beta-galactosidase at seeds 1 to 10 with seed 1 twice, on streptavidin at 1, 1, 2, 3,
  on TRPV1, FlhB and the three-state project at seed 1; A0 at seeds 1 to 10 on both judged sets; six warm G3 base/base
  pairs a set at seed 1. Phases 2 and 3: the identity controls, the seed 1 G3 pair on both sets, six interleaved G3
  base/candidate pairs a set; Phase 3 adds A0 at seeds 1 to 10 on both sets if its plans change a layout. Phases 6 to
  8: G3 as Phase 0 against the tree before the phase. Phase 0's C3 block serves every phase; Phase 9 repeats C3 at
  seed 1 on both judged sets.
- The A6000 report's exact input (53,050 particles in 233 stacks, box 224 at 1.3 Å, `pgrp=d2 mskdiam=195`) runs as a
  separate route block only if it is on the M5; otherwise it is recorded as unavailable.
- Disk (132 GB free on 2026-12-19): a run keeps its logs, `BENCH` records, FSC files and final maps with checksums,
  under `<run>/m5/<build>/<case>/<seed>/<repeat>/`; the rest goes once its numbers are taken. Free space is checked
  before each block; a block that would not fit first deletes the run's own earlier volumes.

## 6. Acceptance

- *Identity (Phases 1 to 5, fixed layout):* one part, `nthr=1 ncpus=1`, one OpenMP and BLAS thread, the same seed;
  the deterministic half-map payloads, state and update rows, sigma2 and FSC data byte for byte against the same
  backend's base, paths, identifiers, timings and resource diagnostics excluded; `simulated_workflow suite=6vxx` and a
  distributed streptavidin `solve3D` at `nparts=2 nthr=1 mlx=no`; each case run twice on the base first, only what
  the base repeats gated.
- *Measured tolerances (frozen by the phase that adds the step, at about three times the value measured on Phase 0's
  fixtures against the host's float32):* the cube, the NU costs and smoothed costs, the composed maps, the right-hand
  side and preconditioner (relative rms); the direct and corrected FSC per shell; the share of sphere voxels whose NU
  label differs from the host's after the Potts sweeps, with no voxel more than one rung away (guessed), the host's
  own one-thread/team share beside it; the bank from the holder against the bank from the same assembly's files.
  *Kept from the policies:* the PCG phantom 6e-6; the projected bank 5.8e-5 with ties at most 0.5 %.
- *Route quality (Phases 0, 4, 6 to 9):* G3 against Phase 0's C3, paired by seed, the repeat of seed 1 for noise
  only: the GPU's median and worst corrected FSC 0.143 each within one shell of the CPU's, its range at most one shell
  wider; GPU minus CPU shells by seed, the count of poorer GPU seeds and the count outside the CPU-only range (the
  backend policy's section 6 check) reported. Judged on beta-galactosidase and streptavidin; TRPV1, FlhB and the
  three-state project reported (Phase 9 judges all four `solve3D` sets).
  *Replaced by ruling R9 (2026-12-19, first applied in Phase 1 to Phase 0's blocks):* judged on beta-galactosidase
  alone, the GPU block's distinct seeds against Phase 0's C3 block on the corrected FSC 0.143 shell; a loss is flagged
  only when the GPU median is more than one shell below the CPU-only median and a one-sided exact permutation test of
  the median difference over the pooled runs gives p < 0.05 (the repeat of seed 1 is noise, not pooled). A first flag
  adds seeds 11 to 20 to both routes and judges again; only a flag on twenty seeds goes to the route-gap
  investigation and its stop. The worst seed, the range, GPU minus CPU by seed, the seeds outside the CPU range and the
  direct FSC are reported, never gated; streptavidin, TRPV1, FlhB and the three-state project are reported (for
  streptavidin also the poor runs, direct FSC 0.5 below shell 38). Ruling R10 (less measuring, the same checks)
  replaces the blocks of sections 5 and 8 where they differ (`spec/rulings.md`).
- *Layout (Phase 3, where a layout changed):* at A0 the median and the worst direct FSC 0.143 shell each no more than
  one shell poorer than Phase 0's A0 block; paired differences and the count below direct FSC 0.5 shell 38 on
  streptavidin reported.
- *Speed:* Phases 2 and 3 need no gain; a median paired slowdown beyond the block's base/base spread is investigated
  and reported. Phase 5 keeps each fix with its measured gain. Phases 6 to 8 keep a moved step above a 30 % gain in its
  own time (the median over the judged runs), no set's whole run more than 2 % slower (guessed), Phase 8's flow
  through the holder judged as one step.
- *Records,* every G3 or A0 run: `RESOURCES_BENCH`, `QSYS_RESIDENT_BENCH` (JOB and DONE rows), `REFINE3D_BENCH_PART*`,
  `REC_ASSEMBLE_BENCH`, matched by run, stage, iteration and part; exactly one completion per expected part; every
  allocation echo matches its decision (share, batch, team, admitted count, cache cap); the chosen route of each step;
  no unintended round trips on the resident path; every peak within its charge (`allocator_peak - resident_top <=
  work_share` for matching); repeated DONE active and cached bytes within the base's range; a `-1` leaves its gate
  unverified. From Phase 6 the master's MLX peak less the holder within its share, and MLX's active memory zero before
  the parts are dispatched.
- *Guessed, so set by the run and never a stop:* the 2 %, the one rung, Phase 0's 1e-6 for the reference. One that
  blocks a gain the records show is corrected, the block rerun, both numbers reported.
- *Reported, not gated:* the final maps and FSC curves of every block with their paths; `refine3D_auto` on
  streptavidin and A0 on both judged sets in Phase 9; the master's step per set and group before and after each phase.
- *A route gap* (a judged set outside the route rule): find the earliest stage where samples, poses, losses or half
  maps diverge on the seed, replay that pass from one common input in a scratch build (`run_gpu_match`,
  `compare_match_records` against the double-precision stand-in, then the CPU search by best loss), keep the failing
  input, keep diagnostic runs out of timing.

## 7. Rules and stops

- Never reseed, hide a fallback or rerun until green. A gate that fails on the base is recorded in Phase 0 and judged
  against the base afterwards. A candidate that fails its rule is restored, recorded with its mechanism, and the run
  goes on. The file table
  guides: registry rows, help strings, `.inf` files and documents a change needs are allowed, the row added first.
- The run works on its launch snapshot; a master that moved is merged at the read. Every phase ends on a tree that
  builds, passes its gates and could be committed. Code comments cite no document, plan, decision or phase.
  Declarations are formatted with `scripts/house/align_fortran_decls.py`. The policies change in the phase that changes
  what they describe. No new dependency, test process, optimization flag or import exception.
- If Phase 2 or 3 cannot reach its exit, Phases 6 to 8 do not run; Phases 5 and 9 still do.
- Stop only for: key-off identity lost and not restorable; a gate that cannot pass on a restored tree; streptavidin or
  beta-galactosidase outside the route rule with the cause not found; a previous device or cache limit that cannot be
  restored; a pass that needs a different algorithm or a looser existing tolerance, reserve or safety factor; a seam
  exception beyond the backend policy's section 4; a change needed in MLX or mlx-c; the sets, the tools or the M5's GPU
  absent; another run editing this plan's files. A host fix that would weaken a guard is recorded, not applied.
- No ruling waives: `scripts/check_tree.sh` and the fast gate; `mlx_seam` with its plants;
  `scripts/run_mlx_qualification.sh metal` (Release and Debug with MLX) and `cpu` (Release without); `test=gpu_route`
  under `mlx=yes` and `mlx=auto` with `suite=polar_matching_device`; `unit_parallel`, `unit_reconstruction`,
  `unit_pftc_align2D3D`, `forked_process`; `lib_reconstruction` (its two plot suites fail on the M5 at any commit) and
  `lib_polar_matching suite=fill_flow_matrix` (the weight bound `extras_weight_tol`); section 6's identity; the memory
  checks; the planted errors; the CUDA texts of every phase's kernels.

## 8. Phases

- **Phase 0, the base.** Build Release with and without MLX and Debug with MLX, each into its own prefix
  (`BUILD_TESTS=ON`); run section 7's gates and record base failures. Record the commits, compiler and flags, OS, CPU
  mix, recommended working set, largest buffer, load and free space. Re-read every premise of this plan at the base.
  Test the comparators on the base against itself and with a changed byte, a missing worker record, a forced CPU
  route, a mismatched seed and a planted two-shell loss. Run section 5's Phase 0 blocks and the other controls. Split
  the master's step per set and group as section 1's table; profile the master (`sample`, as
  `~/agent_runs/master_flow_probe/prof.sh`) over one dense and one late assembly and model on each judged set, naming
  decision 8(g)'s callers. Save per set one dense and one late iteration's inputs to the operator's finalize, the FSC,
  the correction, NU and the model, with today's outputs; write decision 16's reference and judge it on them.
  Exit: the base equals itself on the identity cases; every comparator rejects its plant; the blocks complete with
  spreads; the route rule's verdict on the base; every decision 8 candidate measured; the reference within 1e-6 of the
  host's float32 (guessed); every input found or recorded absent.
- **Phase 1, the failures proven.** Extend `unit_parallel` and `gpu_route` in place, runnable with MLX compiled out
  where inputs are synthetic, with `node%new_described`, the real sizing routines and independent expected limits:

  | Case | Expected |
  | --- | --- |
  | `test_planned_children`: 112 cores, 256 GB host, 2 GB held, 150,000 particles, box 240, 8 GiB discrete card, `mlx=yes` | the base grants two lanes; PCG needs 13.18 GiB against 7 GiB: refuse before workers start, even at one lane |
  | the same, box and crop 384, full band, 96 GiB card | the base grants nine lanes; reject 4,513,324,032 lattice bytes against 4,294,967,296; a narrower band that fits passes |
  | `test_admission`, unified: 20 GB master device work beside 4 GB host and 22.5 GB a lane, headroom 60 GB | the base admits two (69.0/92.8 GB); admit one (46.5/60.0 GB); recovery to the ceiling; refusal below one lane |
  | one byte below, at and above the live, single-buffer and work limits; zero PCG cache; unknown limits; overflow; a batch across a chunk boundary | one predicate and reason in planner and setup; exact fit allowed; unknown explicit; overflow refused before wrapping |
  | lifetime: a CPU default and a distinct cache limit; overlapping view, match, preparation and insertion devices released in production and reverse order | the GPU selected through the last operation; device and cap restored after close and a second close |

  At the 112-core, 47.8 GiB fixture keep a positive 240-pixel case beside the two negative ones (the base chose 14
  lanes of eight threads). Inject a recoverable refusal after selection, after the first cap change, on partial
  construction and on load, each followed by a second job in the same process. Show sensitivity to an early device
  restore and a lost cache restore by isolated mutations where the base does not expose them.
  Exit: the three disagreements and the lifetime failures red on the base, the controls green; each test diff kept
  apart to land with its fix.
- **Phase 2, one session a GPU step.** Decision 4, with `open_gpu_route` the route and budget owner:

  | Owner | Lifetime |
  | --- | --- |
  | `matcher_gpu_pass`, `simple_strategy3D_matcher` | open before the first factory; close after the last use of held observations, partial reconstruction or not; particles dropped before the budget |
  | `gpu_ptcl_flow` | borrows the matcher's session; `new_alone` owns one; partial creation and failed loads unwound |
  | both callers of `open_model_projector` | hold the session beside traffic through `close_model_projector`; release after each model |
  | `rec3D_exec` | device and PCG cap kept through the sequential half solves; released after a failed start-up trial |
  | `run_resident_job` | one release before DONE; this job's use told apart from the process's `l_looked` history |

  Move the default-device and cache-limit writes out of the six devices; give the tests' and benchmarks' direct
  factory clients an owner; extend `mlx_seam` to reject a stray mutation or cache clear outside the owner, a plant a
  rule. No wait per particle, batch or tile.
  Exit: Phase 1's lifetime tests and the seam plants pass; identity; section 6's speed check.
- **Phase 3, one fit test from planning to setup.** Decisions 5 to 7. `simple_refine3D_demand` assembles plain
  requirements from the ports; `gpu_budget` derives each candidate's limits; setup reuses the checks on fixed layouts:
  PCG from `plan_rec_fft`'s arithmetic (padded live peak, largest buffer, resident vectors, cache clipped to the room
  left; exact fit allows zero cache; the FFT trial stays); projection and view (expanded volume, bank, largest buffer,
  tile bounds, references beside the matcher); preparation and matching (`chunk_bytes` and held-batch rounding beside
  `ptcl_prep_held_bytes`, `pftc_match_flight_bytes`, the three-to-one chunk reduction); insertion
  (`rec_insert_lattice_bytes` at the needed radius against `work_bytes()`, the full-band bound when only the box is
  known). The survey's largest buffer and kernel capability enter the allowance. Under `yes` an impossible plan is
  refused before dispatch, and adding workers never admits a master that cannot fit; under `auto` feasible GPU counts
  first, then CPU demands with the host PCG vectors; a master step that falls back alone fits its host budget. One
  evaluation serves `resource_plan%new` and `%admit`; admission reuses the device facts, refreshes host headroom and
  recomputes the shares; `describe`, `allocation`, `fill_lanes`, the JOB and the part's echo show one snapshot; a
  refusal prints role, phase, requested and available bytes for the route used. The child plan's limits reach the
  worker budget through the allocation record; the master's and the final's actual routes are recorded.
  Exit: Phase 1's tests pass; each old rule reintroduced fails its check; admission full, reduced, full, none with
  fixed part IDs; no rejected JOB sent; a synthetic node changes its admitted count without reusing start-up
  headroom; every changed layout explained in bytes and within the layout rule.
- **Phase 4, the M5 qualification of Phases 1 to 3.** The base, the tree after Phase 2 and the tree after Phase 3,
  installed side by side, through section 7's gates, the other controls of section 5 (startup and steady-state
  records, the native final to completion, a CPU job after a GPU job) and the route rule; the policies (MLX backend,
  reprojection, reconstruction, resources) describe the session and the fit tests. As a diagnostic outside the speed
  rule, replay one dense iteration at A0 and at a neighbouring part count and record concurrency, teams, pool widths,
  chunks and peaks.
  Exit: every M5 cell measured or recorded; the Blackwell cells listed open.
- **Phase 5, the master's host.** Write the timers the profile needed into `REC_ASSEMBLE` and `REFINE3D_STRATEGY`:
  `nu_rt_opt_levels` and `nu_rt_opt_potts`, the envelope (`automask3D`, segmentation, growth and edge, write), the
  model (read, filter, pad and transform, expand, project, polar and Cartesian writes), the operator's finalize, the
  solve finish, the digests; the master's MLX peak and cache in `RESOURCES` where Phase 3 left `-1`. Then decision 8's
  fixes, each judged alone.
  Exit: identity; each fix kept with its gain or restored; the timers in the records; the master's step per set before
  and after.
- **Phase 6, the pass and the model.** Decision 9's pass with the PCG device made once a step; the projector builds
  the padded, transformed, expanded cube on the card. The master's demand gains the cube and the pass.
  Exit: the tests and plants red, then green; key-off identity; the memory checks; the route and speed rules; the MLX
  backend and reprojection policies describe the pass and the cube.
- **Phase 7, the NU filter.** The NU device, Potts sweeps included, fed with the pair the host uploads; the Potts
  sweeps judged as their own step against `nu_rt_opt_potts`. The master's demand gains its terms.
  Exit: as Phase 6, with the label agreement; the NU policy describes the GPU route.
- **Phase 8, the half maps, the operator and the flow.** The PCG finalize with its solution in the holder; the
  half-map device; the NU device and the model fed from the holder under decision 13. The demand gains the holder and
  the half-map device.
  Exit: as Phase 6, with the model through the holder against the file path; the MLX reconstruction policy describes
  the pass, the operator on the card and the holder.
- **Phase 9, the final block and the report.** The base's and the final GPU trees on the four `solve3D` sets at
  section 5's seeds plus seeds 4 and 5 of streptavidin; C3 at seed 1 on the judged sets; `refine3D_states` and
  `refine3D_auto` on both trees; A0 on the judged sets; every gate once more; the CUDA texts. The report,
  `master_gpu_flow_report.md`, in the guide's order, with the Blackwell steps of decision 3 and skill edits proposed,
  not applied.
  Exit: the report; the master's step per set before and after each phase; this note's Progress complete.

### File table

| File | What | Phases |
| --- | --- | --- |
| `src/main/mlx/simple_gpu_device.f90`, `src/main/mlx/simple_gpu_open.f90`, `src/main/mlx/simple_gpu_budget.f90`, `src/main/mlx/simple_gpu_traffic.f90` | the session, probe, route entry, share and cache limits; the master's traffic and budget | 1, 2, 3, 6, 7, 8 |
| `src/main/mlx/mlx/simple_gpu_kernel_text.f90` | the kernels' shared prefix (if needed) | 6, 7, 8 |
| `src/main/strategies/search/simple_matcher_gpu_pass.f90`, `src/main/strategies/search/simple_matcher_gpu_ptcls.f90`, `src/main/strategies/search/simple_strategy3D_matcher.f90` | the pass's and the standalone flow's ownership, clean-up, reporting | 2, 3 |
| `src/main/strategies/search/simple_matcher_refvol_utils.f90` | the model's steps on either route; its timers | 5, 6, 8 |
| `src/main/strategies/parallelization/simple_refine3D_strategy.f90`, `src/main/strategies/parallelization/simple_rec3D_exec.f90`, `src/main/strategies/parallelization/simple_rec3D_service.f90` | projection and PCG lifetime, readmission, routes; the assembly's steps and timers; the pass's lifetime | 2, 3, 5, 6, 7, 8 |
| `src/main/strategies/parallelization/simple_master_gpu_pass.f90` | new: the master's pass | 6, 7, 8 |
| `src/main/strategies/parallelization/simple_postprocess_strategy.f90`, `src/main/volume/simple_vol_pproc_policy.f90` | the display's host path (if needed) | 5 |
| `src/main/image/simple_projector_device.f90`, `src/main/image/simple_projector_device_factory.f90`, `src/main/image/simple_projector_device_tester.f90`, `src/main/image/mlx/simple_projector_device_mlx.f90` | the projector's session and fit; the cube on the card | 1, 2, 3, 6, 8 |
| `src/main/image/simple_ptcl_prep_device.f90`, `src/main/image/simple_ptcl_prep_device_factory.f90`, `src/main/image/simple_ptcl_prep_device_tester.f90`, `src/main/image/mlx/simple_ptcl_prep_device_mlx.f90` | the preparation's session and fit | 1, 2, 3 |
| `src/main/pftc/simple_pftc_device.f90`, `src/main/pftc/simple_pftc_device_factory.f90`, `src/main/pftc/mlx/simple_pftc_match_device_mlx.f90`, `src/main/pftc/simple_pftc_view_device.f90`, `src/main/pftc/simple_pftc_view_device_factory.f90`, `src/main/pftc/mlx/simple_pftc_view_device_mlx.f90` | the matching's and the view's session and fit | 1, 2, 3 |
| `src/main/pftc/simple_polarft_calc.f90`, `src/main/pftc/simple_polarft_match.f90` | match geometry and sizes (if needed) | 3 |
| `src/main/pftc/simple_polarft_mlx_tester.f90`, `src/main/pftc/simple_polarft_cont_calc_tester.f90`, `src/main/commanders/test/simple_polar_matching_bench.f90` | direct factory clients | 1, 2, 3 |
| `src/main/pftc/simple_polarft_core.f90` | the master's calculator for the model; the bank from a volume the device pads and expands | 5, 6 |
| `src/main/pftc/simple_polarft_calc.f90` (its interface), `src/main/pftc/simple_projector_pft_batch.f90` | the batch projection from a real volume on the card (added in Phase 6) | 6 |
| `src/main/volume/simple_rec_insert_device.f90`, `src/main/volume/simple_rec_insert_device_factory.f90`, `src/main/volume/simple_rec_insert_device_tester.f90`, `src/main/volume/mlx/simple_rec_insert_device_mlx.f90` | the insertion's session and fit | 1, 2, 3 |
| `src/main/volume/simple_rec_device.f90`, `src/main/volume/simple_rec_device_factory.f90`, `src/main/volume/mlx/simple_rec_device_mlx.f90`, `src/main/strategies/parallelization/simple_rec3D_service_tester.f90` | the PCG's session and fit; the operator's finalize; the solution in the holder | 1, 2, 3, 6, 8 |
| `src/main/volume/simple_reconstructor.f90`, `src/main/volume/simple_rec_lattice.f90` | the operator's finalize on either route; its timers | 5, 8 |
| `src/main/volume/simple_halfmap_device.f90`, `src/main/volume/simple_halfmap_device_factory.f90`, `src/main/volume/simple_halfmap_device_tester.f90`, `src/main/volume/mlx/simple_halfmap_device_mlx.f90` | new: the half-map port, factory, tests and device | 8 |
| `src/main/volume/simple_halfmap_diagnostics.f90`, `src/utils/filter/simple_fsc.f90` | the FSC and the correction on either route | 5, 8 |
| `src/main/volume/simple_final_halfmaps.f90`, `src/main/strategies/search/probabilistic/simple_eul_prob_fill_flow.f90`, `src/main/strategies/search/probabilistic/simple_eul_prob_fill_tester.f90`, `src/main/commanders/test/simple_test_pftc_match_fixture.f90`, `src/main/commanders/test/simple_test_pftc_ref_fixture.f90` | final crossings, dense inputs, reference comparisons; diagnosis only | 0, 4 |
| `src/main/volume/simple_refine3D_provenance.f90`, `src/fileio/simple_file_digest.f90` | the reference set's digests | 5 |
| `src/fileio/simple_imgfile.f90`, `src/main/image/simple_image_io.f90`, `src/main/image/simple_image_calc.f90` | the MRC writes and their statistics | 5 |
| `src/fileio/simple_syslib.f90` | the directory listing without a shell (if needed) | 5 |
| `src/main/image/simple_image_msk.f90`, `src/main/image/simple_image_bin.f90` | the masks, the envelope's growth and edge | 5 |
| `src/main/image/simple_image_tester.f90` | the expanded cube against its addressing at a team (added in Phase 5) | 5 |
| `src/main/image/simple_image_core.f90`, `src/main/image/simple_image_fft.f90`, `src/main/image/simple_projector.f90`, `src/main/image/simple_ftiter.f90` | the padded path's serial passes; the addressing in loops | 5 |
| `src/main/volume/simple_nu_state_filter.f90`, `src/main/nu_filt/`, `src/utils/filter/simple_tent_smooth.f90` | the NU filter on either route, its timers and host fixes; the NU port, factory, tests and device | 5, 7, 8 |
| `src/main/mlx/simple_gpu_array_device.f90`, `src/main/mlx/mlx/simple_gpu_array_mlx.f90` | the holder, extended only if a volume needs it | 8 |
| `src/main/resources/simple_node.f90`, `src/main/resources/simple_resource_demand.f90`, `src/main/resources/simple_refine3D_demand.f90`, `src/main/resources/simple_resource_plan.f90`, `src/main/resources/simple_resource_records.f90`, `src/main/resources/simple_resource_plan_tester.f90` | survey, fit, charges, admission, records; the master's device terms and MLX peak | 1, 2, 3, 5, 6, 7, 8 |
| `src/main/solve/simple_solve3D_utils.f90`, `src/main/refine3D/simple_final_rec.f90`, `src/utils/qsys/simple_allocation_record.f90` | the child plan's limits and the final's record (if needed) | 3 |
| `production/simple_private_exec_driver.f90`, `src/utils/qsys/simple_qsys_ctrl.f90`, `src/utils/qsys/simple_qsys_resident_tester.f90` | the resident release, its evidence, the JOB echo (if needed) | 1, 2, 3 |
| `src/main/mlx/simple_compute_route_tester.f90`, `src/main/mlx/simple_gpu_traffic_tester.f90` | the session's life cycle, the synthetic cases | 1, 2, 3 |
| `src/defs/simple_defs_volume.f90` and the owning defs module of a new constant (if needed) | the constants | 2, 3, 5, 6, 7, 8 |
| `src/main/commanders/test/`, `src/main/ui/simple_test/` | references, stand-ins, suite rows, the fixtures' replay | 0, 1, 2, 3, 5, 6, 7, 8, 9 |
| `src/main/exec/simple_test_exec_highlevel.f90` | the route of the fixtures' replay (`test=master_step_reference`, added in Phase 0) | 0, 6, 7, 8 |
| `scripts/checks/mlx_seam.py`, `src/CMakeLists.txt` (if needed) | the session's rule and its plants; the new device folders | 2, 6, 7, 8 |
| `scripts/mlx_cuda_text.py`, `scripts/mlx_cuda_shim.cpp`, `scripts/run_mlx_qualification.sh` | the new folders and kernels' cases | 2, 6, 7, 8, 9 |
| `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/mlx_reconstruction_policy.md`, `AI_notes/policies/mlx_reprojection_policy.md`, `AI_notes/policies/NU/nonuniform_filtering_policy.md`, `AI_notes/policies/resources_policy.md` | each in the phase that changes what it describes | 2, 3, 4, 5, 6, 7, 8 |
| `AI_notes/specification/` (by its generators), `AI_notes/guides/blackwell_test_handoff.md`, `AI_notes/notes/README.md` | the map, the Blackwell steps, the index row | 2, 3, 4, 5, 6, 7, 8, 9 |
| `AI_notes/notes/completed/master_gpu_flow_report.md` | new: the report | 9 |
| `AI_notes/notes/completed/master_gpu_flow.md` | Progress | each |

## Progress

(one entry per phase, written by the run)

### Phase 0, the base (2026-12-19, M5 Ultra, run `master_gpu_flow`)

**In short.** The base builds, passes its gates (the known plot suites of `lib_reconstruction` aside) and equals
itself on both identity cases. On the base the route rule fails on beta-galactosidase by one GPU seed (seed 6 stalls
at 4.03 Å; its repeat reaches 3.63 Å) and passes on streptavidin; it is recorded as the base's failure, and later
phases are judged against it (section 7). Every comparator rejects its plant. The double-precision reference of the
master's steps agrees with the host's float32 within 5.1e-7 on four saved iterations, and its six planted errors are
caught. The master's step is 76.0 of 121.3 s of the refine3D stages on beta-galactosidase and 29.9 of 72.2 s on
streptavidin (G3, seed 1, medians of eight runs).

**Base and machine.** SIMPLE `9f3325407` (the copy's HEAD; its tree was clean, so no launch differences); mlx-fortran
`0667bfa163606b5e8db33a1e18e18ca22e55aac4` (export of `~/src/SIMPLE/.deps/mlx/src` in `scratch/keep/src_mlxf`, every
MLX build names it); Homebrew `mlx 0.32.4`, `mlx-c 0.8.0`; GNU Fortran 16.2.0, CMake 4.5.1; macOS 27.2.1 (26B131);
Apple M5 Ultra, 30 cores (10 Super, 20 Performance), 96 GiB. `info_machine` (base): GPU usable with custom kernels,
largest buffer 58.3 GiB, recommended working set 77.8 GiB, device memory shared with the host. Free disk at the start
132 GB. Flags: `-DCMAKE_BUILD_TYPE=Release|Debug -DBUILD_TESTS=ON -DNICE=OFF -DUSE_ARCHOPT=ON -DFORTLS=OFF`, `-j24`.
Rulings applied: R1 (`host_probe` printed `drivers=master_gpu_flow` alone; the maintainer's checkout untouched), R2
(no pin), R3 (frozen installs from one mlx-fortran copy: `scratch/keep/frozen/base_gpu`, an identical copy `base_gpu_b`
for the warm pairs, `base_cpu`), R5 (the numbers below set by the run), R7 (every run under
`env -u MLX_ENABLE_TF32 -u MallocNanoZone`; the identity runs alone set `OMP_NUM_THREADS=1`, in the run's scripts).
Outside load: `mediaanalysisd` took one to two cores during most of the blocks (`load_watch.log` of each block).

**Files changed** (test code and this plan only; no production code): new
`src/main/commanders/test/simple_test_master_ref_fixture.f90` (the double-precision reference),
`src/main/commanders/test/simple_test_rec_capture_fixture.f90` (a stand-in of the PCG device port that keeps what the
host hands a solve: right-hand side, kernel, ML prior, preconditioner, masks),
`src/main/commanders/test/simple_commanders_test_highlevel_masterref.f90` (`test=master_step_reference dir=<fixture>
[suite=cube|fsc|finalize|nu|plants]`, no CTest entry); the entry's type and interface in
`simple_commanders_test_highlevel.f90`, its UI in `src/main/ui/simple_test/simple_test_ui_highlevel.f90`, its route in
`src/main/exec/simple_test_exec_highlevel.f90` (a file-table row added first, ruling R4: the router of a new test
program). The tests' fixtures are data, outside the tree: `scratch/keep/fixtures/{bgal,strep}_it{60,95}` (564 MB).

**Exit items.**

- *Builds and gates.* Base `base_rel_mlx`, `base_dbg_mlx`, `base_rel_cpu`: fast gate 15 of 15 each;
  `check_tree`, `mlx_seam` (with its plants), `unit_parallel`, `unit_reconstruction`, `unit_pftc_align2D3D`,
  `forked_process`, `lib_polar_matching suite=fill_flow_matrix`, `gpu_route mlx=yes|auto suite=polar_matching_device`:
  pass on Release with and without MLX. `lib_reconstruction` fails on both with the known plot suites alone (12 checks
  `fraction cFAR: default plot retained` in `dose filter3D` and `fraction dose export`): the base failure.
  `run_mlx_qualification.sh metal` passes on Release and Debug; `cpu` exits 8, its one failing step being
  `lib_reconstruction` (the same plot suites; `rec3D_solve`, `rec3D_frac_update` pass). The qualification needs the
  commit compiled in: the base trees were reconfigured from a source with `.git` copied in (logs
  `runs/p0_gates/summary*.txt`, `qual3_*.log`). Working tree at the exit: `check_tree` passes; Release MLX, Debug MLX
  and Release without MLX build without warnings, fast gate 15 of 15 each (`runs/p0_final/summary.txt`).
- *The base equals itself.* `simulated_workflow suite=6vxx` at one thread twice: 189 files identical
  (`test=identity`). Distributed streptavidin `solve3D nparts=2 nthr=1 ncpus=1 mlx=no` seed 1 twice (one thread
  needs `ncpus=1`: without it the master took 30 threads): 141 payloads identical (every MRC's data, the FSC and
  `RESOLUTION` files, `sigma2_state.bin` outside its layout digest, the project's `ptcl3D`, `cls3D` and `out` records
  without the run's path); the files that differ hold paths, run identifiers, timestamps and timings alone
  (`input.simple`, `metadata.json`, provenance, diagnostics, manifest). `runs/p0_identity/`.
- *Every comparator rejects its plant.* A byte flipped in a final half map: 6vxx `NOT_IDENTICAL` (one file), the
  streptavidin comparison `NOT_IDENTICAL` (one payload), both identical again once restored. The record checker
  (`tools/runrow.py`: the seed each pass records, one completion a part, one record a part and pass, the route, the
  memory rule): `ok` on the base, and `recs`, `route`, `seed` on a deleted worker record, a record turned to the CPU
  route and a seed other than the run's (`plants/records_plants.txt`). The route rule (`tools/route_rule.py`) with
  every GPU seed set two shells below its CPU seed: `FAILED` on both sets.
- *Blocks with spreads.* All in `scratch/keep/m5/<build>/<set>_<layout>/s<seed>/r<rep>` with logs, BENCH records,
  FSC files, the final map and its checksum; table `m5/table.tsv`, every run's records `ok` (the memory rule never
  unverified):

  | Set, layout | Runs | Wall median (range), s | Master's step median (range), s | Corrected 0.143 shell by seed 1..10 |
  | --- | ---: | --- | --- | --- |
  | bgal G3 | 10 + s1 repeat | 135.6 (111.0-164.7) | 79.6 (62.1-101.7) | 90 91 90 90 89 81 90 88 88 90; repeat 91 |
  | bgal C3 | 10 + s1 repeat | 234.6 (213.4-305.4) | 85.9 (74.0-120.3) | 89 89 89 90 90 89 90 88 90 89; repeat 88 |
  | strep G3 | 3 + s1 repeat | 71.6 (70.4-75.3) | 28.8 (28.5-30.4) | 49 50 49; repeat 50 |
  | strep C3 | 3 + s1 repeat | 374.6 (361.8-398.9) | 34.0 (32.8-36.0) | 45 49 49; repeat 49 |
  | bgal A0 | 10 | 135.9 (123.1-152.5) | 78.1 (69.5-90.3) | direct 0.143: median 87, worst 74 (s9) |
  | strep A0 | 10 | 74.1 (68.8-80.5) | 30.4 (27.4-33.1) | direct 0.143: median 46, worst 45; direct 0.5 below shell 38: 0 |

  Warm base/base pairs (G3 seed 1, six a set, `base_gpu` against `base_gpu_b`, a warm-up run first): the totals move
  with the iteration count (bgal 99 to 106, strep 97 to 106 iterations at one seed), so the spread is given per
  iteration as well. bgal: wall median +1.3 % (spread 17.4 %), per iteration +0.3 % (8.3 %); master's step +2.2 %
  (23.8 %), per iteration +1.2 % (14.6 %). strep: wall +1.8 % (11.6 %), per iteration -0.2 % (3.1 %); master's step
  +2.0 % (17.7 %), per iteration 0.0 % (9.7 %). By group the widest spreads are the mask-corrected FSC (43 %, 79 %)
  and the NU envelope and writes (34 %, 56 %).
  Reported sets, seed 1: TRPV1 G3 248.6 s, C3 912.1 s, both shell 86 (3.62 Å); FlhB G3 288.1 s, C3 1212.5 s, both
  shell 70 (3.38 Å); streptavidin `nparts=2 ncunits=1` 98.5 s, shell 48 (2.86 Å); `mlx=auto` 78.9 s, shell 50 (2.74
  Å). The three-state project G3: 549.7 s, 6.00 Å all three states (the run's Nyquist), accuracy 0.869, ARI 0.696, three
  of three states; C3: 5762.8 s (beside it the run's working-tree builds and reference checks ran, so its wall
  is not a timing), 6.00 Å all three states, accuracy 0.859, ARI 0.677, three of three. Controls: a standalone `reconstruct3D` from
  streptavidin's final project at three parts, GPU 1.56 s (three part records with a flow of their own, MLX's peak
  less the resident bytes at most 0.186 of the work share) and CPU 2.42 s; `multistate_workflows
  suite=labels_prepare`, then `labels_public nparts=3 ncunits=3 mlx=yes`: passes against the planted states.
- *The route rule's verdict on the base:* **beta-galactosidase FAILS, streptavidin passes.** bgal: GPU median 90
  against 89 (within), worst 81 against 88 and range 10 against 2 (outside); GPU minus CPU by seed +1 +2 +1 0 -1 -8 0 0
  -2 +1, three poorer seeds, one below the CPU range. The failure is seed 6 alone: its GPU run follows the CPU run of
  the same seed through stage 6, then stays at 7 to 8 Å (FSC 0.5) through stages 7 and 8 while the CPU run reaches
  4.2 Å; the repeat of seed 6 on the GPU route (a diagnostic, reported, not judged) ends at shell 90 (3.63 Å), so the
  stall is a chance of the run, not of the seed. A0 seed 9 ended likewise poorer (corrected 4.29 Å, direct FSC 0.5 at
  shell 42). Two stalls in 21 GPU runs of beta-galactosidase, none in 11 CPU runs. The cause is not established;
  recorded as the base's failure under section 7, and later phases' G3 blocks are judged against this base block.
  strep: GPU median 49 against 49, worst 49 against 45, range 1 against 4; by seed +4 +1 0. `m5/route_rule_base.txt`.
- *Every decision 8 candidate measured.* The master's step by group (seconds a run, G3 seed 1, medians of eight
  runs; `m5/master_step_base.txt`):

  | Group | bgal | strep |
  | --- | ---: | ---: |
  | reprojection model | 13.4 | 5.4 |
  | NU: candidates, objective, optimisation, composition | 10.6 | 5.9 |
  | NU: envelope, noise level, writes (the rest of the NU step) | 10.1 | 1.9 |
  | PCG: operator finalize | 6.3 | 2.1 |
  | PCG: base, prior and ML solves | 8.1 | 2.6 |
  | PCG: solve finish | 2.2 | 1.0 |
  | FSC and cFAR; mask-corrected FSC | 1.4; 5.6 | 0.6; 0.8 |
  | map output, display and its removal, publication, project write | 7.2 | 3.9 |
  | init, solve support, operator setup, raw read and sum, trailing chain | 11.0 | 3.4 |
  | the rest of the strategy's assembly | 0.3 | 2.3 |
  | master's step / refine3D stages / wall | 76.0 / 121.3 / 129.8 | 29.9 / 72.2 / 73.8 |

  The candidates by the master's profile (macOS `sample` of the `simple_exec` master in 10 s windows over a whole G3
  seed 1 run, main thread, under `rec3D_master_exec` and `materialize_reprojection_model_master`; dense = the windows
  of the `prob` iterations, late = the last stage; share of those samples, bgal dense/late, strep dense/late):
  (a) the reference set's re-read, `read_record` 1.1/19.1, 0.0/8.9 (its `file_digest` 1.2/20.9, 0.1/9.5);
  (b) the model's `polarft_calc%new` 1.5/0.5, 1.2/0.5; (c) `image%new` 7.9/9.8, 4.7/5.4, `pad_fft` 9.5/5.9, 5.6/2.8,
  `expand_cmat` 7.0/4.9, 3.8/2.2; (d) `wmrcSlices` 10.4/14.7, 4.6/6.5 and `rmsd` 6.2/8.6, 3.1/4.1 (all of
  `image%write` 17.3/23.9, 8.2/11.6); (e) `remove_iteration_displays` 2.2/0.7, 2.8/1.7; (f) late only (the stages with
  `automsk=nu`): `automask3D` 32.6, 21.3, `envmask3D_from_lmask` 12.8, 7.8, `set_edgecc2background` 12.1, 5.1,
  `cos_edge` 14.7, 10.5; (g) `comp_addr_phys2` 1.9/1.5, 1.2/0.7 (callers: `expand_cmat` above 80 %, then
  `conical_fsc`, `report_beyond_band_excess`, `bp`, `phase_rand`, `fsc`), `comp_addr_logi` 0.2/0.4, 0.1/0.3
  (`ml_shrink_factor`, `final_bfac_fit`, `apply_filter_*`), `get_fcomp` 0.7/0.6, 0.4/0.1 (`expand_cmat` alone),
  `is_zero_dp` 0.1 (through `csq_dp`), `csq_dp` 1.2/1.1, 0.6/0.5 (`conical_fsc`, `fsc`); (h)
  `finish_distributed_half_job` 8.3/5.0, 6.4/2.9. `runs/p0_prof/`. The premises re-read on this base and where they
  differ from the plan are listed below.
- *The reference within 1e-6 of the host's float32.* Fixtures: one dense (iteration 60, `refine=prob`) and one late
  (iteration 95, the last stage) iteration a set, saved by an instrumented copy of the base
  (`scratch/keep/src_fix`, patch `src_fix.patch`: the master's files before and after the assembly, the operator's
  finalize input written as a one-part raw file, the spherical pair the iteration's FSC is measured on) and assembled
  by `tools/mkfix.py`. The dense iterations run no NU filter and no mask correction (`automsk=nu` acts from stage
  7): their NU and corrected-FSC steps are judged on the late fixtures alone. The host's arrays the solve hides (the
  right-hand side, kernel, preconditioner, ML prior) are read through the capturing stand-in of the PCG device port;
  the NU candidates through `nu_filter_vols` with every support voxel forced to one label. Largest values over the
  four fixtures (`runs/p0_final/`, the same on the build without MLX): cube 1.80e-7; direct FSC 3.2e-8 a shell, conical
  FSC 5.1e-7 (voxel counts equal), cFAR 1.7e-8, unmasked, masked, randomized and corrected FSC 3.2e-8, 3.0e-8, 3.4e-8,
  1.0e-7, the same onset; right-hand side 2.2e-7, data scale 3.8e-8, kernel 4.96e-7, preconditioner 3.8e-8, ML prior
  5.6e-8, ML preconditioner 4.6e-8; NU noise level 7.0e-8, candidates 3.1e-7, unaries 4.7e-7, smoothed unaries
  4.3e-7, composed maps 1.8e-7; NU labels differing from the host's 1.5e-4 of the support, at most two rungs (near
  ties of the level loop, reported). Planted errors, each turning its row red (`suite=plants`): the padded volume one
  voxel off centre; a shell index off by one in the FSC; phases randomized from the shell before the onset; the
  preconditioner's floors from the shell before; the tent one wider; a label off by one in the composition.
  On the recaptured fixtures the cFAR row first failed (2.1e-5): the reference had taken SIMPLE's `PI`, which is
  single precision, for the cone directions; with `DPI` it agrees, and the conical curves with their voxel counts
  are now what is judged, cFAR (a threshold measure: a curve value within rounding of 0.143 moves a whole shell's
  term) reported beside them.
- *Every input found or recorded absent.* Found: streptavidin, beta-galactosidase and TRPV1 inputs, FlhB's project,
  the three-state project. Absent: the A6000 report's exact input (53,050 particles in 233 stacks) is not on this
  machine: its block is not run.

**Premises re-read on this base, where they differ from the plan.**
- Six devices set the default device and three the cache limit, as written; all six set the device first;
  `rec_device_mlx` alone saves and restores the previous cache limit (cap, then device), the matching and view devices
  restore only the device and leave their budget's cap behind. `projector_device_mlx%kill` clears MLX's cache
  process-wide, and `open_model_projector` kills its budget right after making the device (only `largest_buffer()`
  reaches it).
- `open_gpu_route` owns nothing: a stateless routine filling the caller's route, budget and traffic, with no MLX
  setter call. `rec3D_exec` does not exist: `rec3D_worker_exec` (its own flow, `new_alone`, the single caller) and
  `rec3D_master_exec` (budget with `nshare=1`, never `release_gpu_cache`). `refine3D_exec` never calls
  `gpu_pass%kill`, so the particle devices are freed without their kill; `matcher_gpu_pass%kill` frees the budget
  before `drop_particles` reads it. `run_resident_job` releases the cache once before DONE, gated only by the
  process-wide `l_looked`: this job's use is not told apart today (Phase 2's target).
- `plan_rec_fft` tests the peak against the whole share before holding the resident vectors and clips the cache at
  `share - peak` (resident ignored); planning (`add_assembly`) charges the peak plus the unclipped `2*peak` cache and no
  resident vectors; no FFT trial in `plan_rec_fft` itself. The `largest_buffer` guards differ (`> 0` there, `>= 0` in
  the projector and view devices). `chunk_bytes` is private to the preparation device (`nb = work/(4*3*one)`, at
  most 64); planning uses `ptcl_prep_held_bytes` at one particle without the device's rounding to whole chunks.
  `rec_insert_lattice_bytes` is as written. `refine3D_master_demand` counts no projector device term and no PCG
  resident vectors; `resource_plan%new` adds the master's device bytes to the host charge on unified memory only and
  never subtracts them from a lane's device share; `admit` drops them altogether. The master's `RESOURCES` record
  writes `MLX allocator peak (bytes)` and `MLX cache (bytes)` as `-1` (`write_master_resources`), as does the native
  final's record.
- Decision 8: (a) a parallel `files_digest` exists and serves the write side only; the envelope file is digested
  twice. (b) the model's `pftc%new` holds one particle, not a bank; its unused cost is the reference memo, per-thread
  buffers and measured FFTW planning with wisdom I/O (the plans are shared, not per thread). (f) the relabel loop of
  `envmask3D_from_lmask` is already OpenMP. (g) every listed loop is already OpenMP; the cost is the call across a
  submodule boundary and strided loop orders; the finalize computes its addresses inline. The NU timers
  `nu_rt_opt_levels` and `nu_rt_opt_potts` are collected but written nowhere.

**Frozen numbers (origin, runs that set them).**
- The reference's bound against the host's float32: 1e-6 (guessed by the plan), kept: the largest measurement is
  5.1e-7 (`runs/p0_final/`). It is a relative rms for volumes and arrays, the largest absolute difference for curves,
  the relative difference for scalars.
- The measured host-against-reference values that Phases 6 to 8 freeze their tolerances from (at about three times):
  cube 1.8e-7; NU costs 4.7e-7 and smoothed costs 4.3e-7; composed maps 1.8e-7; right-hand side 2.2e-7 and
  preconditioner 3.8e-8 (with the ML prior 4.6e-8); direct FSC 3.2e-8 and corrected FSC 1.0e-7 a shell; NU label
  disagreement 1.5e-4 of the support (the host against the reference; the one-rung rule of section 6 stays guessed).
- Identity exclusions (fixed with the comparators): 6vxx by `test=identity` (sigma2's layout digest, bytes 121 to
  128, as `identity_6vxx.sh` reads it); streptavidin by `tools/identity_strep.sh` (the payloads above; paths, run
  identifiers, timestamps, timings and resource diagnostics excluded).
- Route rule reading: "within one shell" is one-sided (a GPU better by more than a shell does not fail; the two-sided
  result is printed beside); only repeat 1 of a seed counts, a repeat is reported.
- Speed spreads of the base/base block (per iteration, the measure later phases compare): bgal wall 8.3 %, master's
  step 14.6 %; strep wall 3.1 %, master's step 9.7 %. The 2 % whole-run bound of Phases 6 to 8 stays as guessed; it
  is below this block's spread, so a later block judges it by the paired median, not a single pair.

**Deviations and decisions taken.**
- The three-state `solve3D` refuses `automsk=nu envfsc=yes`: it ends at stage 5, and the program drops `automsk=nu`
  (active from stage 7) and then stops on `envfsc=yes`. Its runs take neither key, as the particle-flow run did.
- The identity streptavidin case runs with `ncpus=1` (without it the master took 30 threads).
- The two MLX base trees raced on one `.deps/mlx` at their first configure (`Unknown extension ".f"`); they were
  rebuilt one at a time, and every later configure of an MLX tree waited for the other.
- The profile runs of the first block sampled `/usr/bin/time` instead of `simple_exec`; they were repeated with the
  sampler on the child (`prof2`). The fixture snapshots were lost twice to the run's own clean-up (a `find` that
  reached the snapshot folder; a script that removed it after a failed assembly) and captured a third time inside the
  block chain; the fixtures are now copies. The first bgal G3 run's chain status reads 2 because the run's script was
  edited while it ran; the solve itself ended normally and its records are complete.
- "A CPU job after a GPU job in the same process": no base path runs one inside a G3 run (every lane job is
  `mlx=yes`); it is left to Phase 1's second job in one process and Phase 4's controls.
- The section 1 table's split differs from the plan's own numbers (31.7 of 76.4 s and 64.9 of 99.4 s at `739a9aabc`):
  this base's step is 29.9 of 72.2 s and 76.0 of 121.3 s; beta-galactosidase now runs about 105 iterations.

### Phase 1, the failures proven (2026-12-19, M5 Ultra)

**In short.** The three planning disagreements and the device lifetime failures are proven red on the base by tests
kept apart from the tree as patches, each to land with its fix; the controls are green in the tree. Ruling R9 now
judges route quality: on Phase 0's blocks it flags no loss (this supersedes Phase 0's verdict under the one-shell rule).

**Reading taken.** A red test inside `unit_parallel` (a fast-gate entry) would break every later gate, and a phase
ends on a tree that passes them; "kept apart to land with its fix" is read as: the red tests are patches beside the
run (`scratch/keep/phase1_patches/`), proven red on a copy of the tree (`scratch/keep/src_p1red`, build
`builds/p1red_rel_mlx`), and the tree takes the green controls. The two library-state accessors the lifetime test
needs (`gpu_library_state`, `set_gpu_library_state` in `simple_gpu_device`, the one host module that speaks to the
library) go with that patch: they have no caller in the tree before Phase 2's session.

**Files changed in the tree:** `src/main/resources/simple_resource_plan_tester.f90` (controls); this plan (section 6
records R9 and R10; Progress).

**The patches** (`scratch/keep/phase1_patches/`, README beside them; both apply cleanly to the tree):
- `p1_red_fit.patch`, four tests of `unit_parallel suite=resource_plan`, for Phase 3; on the base 9 of 256 checks fail,
  exactly theirs (`runs/p1_red/resource_plan/test.log`):
  - `test_children_pcg_card`: `solve3D`'s children at box 240, 150,000 particles, 112 cores, 256 GB, 2 GB held, an
    8 GiB card, `mlx=yes`. The PCG needs 13.18 GiB (`rec_device_peak_bytes(480)` = 14,155,776,000) against the 7 GiB of
    one lane's share: expected no plan. The base plans 2 lanes of 56 threads.
  - `test_children_insert_band`: box and crop 384, full band, a 96 GiB card: the insertion's lattice is 4,513,324,032
    bytes against the work share's cap of 4,294,967,296: expected no plan. The base plans 9 lanes of 12.
  - `test_admission_master_device`: unified memory, the master 4 GB on the host and 20 GB of device work, lanes of
    22.5 GB: expected 60 GB admits one (46.5 GB), 46.5 GB exactly admits one and a byte less none. The base admits two
    and one (it drops the master's device bytes at admission).
  - `test_pcg_fit_agreement`: one predicate for planner and setup at a padded box of 320: a share of the peak and the
    resident vectors fits with zero cache, a byte less does not, a byte more keeps one byte of cache; the planner
    charges that much. The base's setup accepts a byte below (it tests the peak alone), keeps the resident's size as
    cache, and the planner charges 12,582 MB (peak and twice the peak of cache) against the 4,457 MB needed.
- `p1_red_lifetime.patch`, `gpu_route suite=device_lifetime` (new `simple_gpu_lifetime_tester.f90`), for Phase 2:
  each job starts on the CPU default with a cache limit of its own; the view, match, preparation and insertion
  devices are made in production order and killed in production order, in reverse order, and twice, then a second
  job; each device and the PCG device alone. On the base 34 of 91 checks fail (`runs/p1_red/lifetime/test.log`):
  killing the view device first makes the CPU the default while the other three live; production order ends on the
  GPU (each later device saved the GPU as its previous default); the view and match devices never restore the cache
  limit (alone and in a pass); a second job inherits both. Green on the base: the reverse order's default device, the
  preparation, insertion and PCG devices alone.
- Injected refusals and sensitivity (`p1_mutations_on_red.patch`, isolated mutations of the red copy in
  `scratch/keep/src_p1mut`, never in the tree; `runs/p1_mut/lifetime/test.log`): a refusal after the GPU is selected
  (preparation device) leaves the GPU the default, red; a refusal after the first cache-limit change (match device)
  loses the limit, red; a refusal on partial construction (insertion device) restores both, green; each followed by a
  second job, which inherits the faults of the first. The PCG device restores both on the base; with its cache
  restore removed the test turns red, which shows the sensitivity the base does not expose itself (an early device
  restore the base exposes through the view device). Not injected: a refusal on load (the match device's load needs
  a full pass setup); Phase 2 adds it with the session.

**Controls green in the tree** (`unit_parallel suite=resource_plan`, 249 of 249, `runs/p1_tree/`; also on the build
without MLX): the positive 240-pixel case on the 47.8 GiB card (the base's 14 lanes of 8 threads, kept as it is);
the full band's 4,513,324,032 bytes at 384 above the 4 GiB work cap; admission with the master's 20 GB of device work
recovering every lane of the start and refusing below one part; the PCG's setup refusing nothing on unknown device
memory and largest buffer, and refusing a padded box whose working set overflows the byte counter before it wraps.

**R9 on Phase 0** (`tools/r9_rule.py`, `m5/r9_base.txt`): beta-galactosidase GPU median 90 against the CPU's 89,
permutation p 1.0 (184,756 splits): no loss flagged; reported: GPU worst 81, range 10 against 88 and 2, two GPU
seeds outside the CPU range (6 at 81, the stall; 2 at 91), direct FSC 0.143 87 on every seed but 6 (76).
Streptavidin (reported): medians 49 and 49, no poor run on either route. Later phases are judged against Phase 0's
C3 block by R9.

**Exit.** The three disagreements (children on a small card, the insertion's band, admission beside the master's
device work) and the lifetime failures are red on the base; the controls are green; the test diffs are apart.
Gates on the tree (`runs/p1_exit/summary.txt`): `check_tree` passes (after a comment reworded), Release MLX, Debug MLX
and Release without MLX build without warnings and pass the fast gate, `gpu_route mlx=yes` 2,165 of 2,165; the red
copy passes `check_tree` with its tests in place (its new suite is in the test UI's list).

### Phase 2, one session a GPU step (2026-12-19, M5 Ultra)

**In short.** One `gpu_session` a GPU step now owns the library's default device and cache limit; no device sets,
restores or clears either. Phase 1's lifetime test, landed with this fix, passes (108 of 108), injected refusals leave
the state as found, the seam rejects a stray change of the state (rule 8, three plants), both identity cases are
byte-identical to Phase 0's base, and every gate passes as on the base.

**The session** (`src/main/mlx/simple_gpu_device.f90`, the one host module that speaks to the library): `new`
saves the default device and selects the GPU (refused without a look at the node or without MLX), `set_cache_limit`
saves the limit in effect at the first change, `kill` synchronizes, puts the limit back, then the device, once (a
second kill does nothing). The library-state accessors of Phase 1's patch (`gpu_library_state`,
`set_gpu_library_state`) land here for the lifetime test. `release_gpu_cache` now acts only when a session opened
since the last release, so a CPU job after a GPU job on a resident lane gives nothing back and reports -1 (the job's
use told apart from the process's look). `release_gpu_buffers` is the projector's release point (its kill used to
clear the cache itself).

**Devices and factories.** The matching, view and PCG devices borrow the session through their factories
(`make_pftc_match_device`, `make_pftc_view_device`, `make_rec_device` take it first) and change the cache limit only
through it; the preparation, insertion and projector devices set nothing. Every device refuses to be made when no
session holds the GPU (`no GPU session holds the GPU`). Their saved previous device and cap are gone.

**Owners** (decision 4's table): the matcher's pass (`matcher_gpu_pass`) opens its session before its first device
and closes it in the new `release`, which `refine3D_exec` calls after the calculators' devices are killed and the
insertion is done or skipped; the pass's `kill` (now called at the routine's end) drops the particles before the
budget, and kills route and traffic. The particles' flow borrows the pass's session; `new_alone` opens its own and
closes it last. Both callers of `open_model_projector` hold a session beside the traffic through
`close_model_projector`. The PCG master (`rec3D_master_exec`) holds its session through the sequential half solves,
closes it at once when its device is refused at the start-up trial, and at its teardown after the device.
`run_resident_job` keeps its one release before DONE (now told apart, above). The tests' and benchmark's direct
factory clients each own a session (`simple_polarft_mlx_tester`, `simple_polarft_cont_calc_tester`,
`simple_projector_device_tester`, `simple_ptcl_prep_device_tester`, `simple_rec_insert_device_tester`,
`simple_rec3D_service_tester`, `simple_polar_matching_bench`); where a calculator adopts the device, the session lives
where the budget and traffic do and ends after the calculator. Decision 4 as written: "open_gpu_route the route and
budget owner" is read as the route's entry (it fills the caller's objects and owns nothing), the owners above hold the
session.

**Seam.** `scripts/checks/mlx_seam.py` rule 8: `mlx_set_default_device`, `mlx_set_cache_limit` and
`mlx_clear_cache` appear only in the look; three plants (a device file setting the cache limit, selecting the default
device, clearing the cache) are caught; the tree holds.

**Files changed:** `src/main/mlx/simple_gpu_device.f90`; the six devices in `image/mlx/`, `pftc/mlx/`, `volume/mlx/`;
the factories `pftc/simple_pftc_device_factory.f90`, `pftc/simple_pftc_view_device_factory.f90`,
`volume/simple_rec_device_factory.f90`; the owners `strategies/search/simple_matcher_gpu_pass.f90`,
`simple_matcher_gpu_ptcls.f90`, `simple_strategy3D_matcher.f90`, `strategies/parallelization/simple_refine3D_strategy.f90`,
`simple_rec3D_exec.f90`, `production/simple_private_exec_driver.f90` (comment); the testers and bench above; Phase 1's
lifetime test `src/main/commanders/test/simple_gpu_lifetime_tester.f90` with its suite row
(`simple_commanders_test_class.f90`) and UI help (`src/main/ui/simple_test/simple_test_ui_class.f90`), adapted so each
job's owner opens and kills the session (its assertions unchanged: the GPU the default through the last device, the
default and the limit back after the close and after a second close, a second job the same) and extended by a device
made without a session; `scripts/checks/mlx_seam.py`; the policies `mlx_backend_policy.md` (the route's entry, the
session, rule 8, known limits), `mlx_reconstruction_policy.md`, `mlx_reprojection_policy.md`.

**Exit items.**
- *Phase 1's lifetime tests pass:* `gpu_route mlx=yes suite=device_lifetime` 108 of 108 (`runs/p2/lifetime`). On
  mutation copies (`scratch/keep/src_p2mut_{a,b}`, patches beside them): the session's GPU selection refused, and the
  match device refused after its first cache-limit change: no state check fails (the only failures are the forced
  refusals) (`runs/p2/mut_{a,b}`). A refusal on load is covered by the same session close (the device's load changes
  the cap only through the session); not injected.
- *The seam plants pass:* `mlx_seam` exit 0 with its 3 new plants.
- *Identity:* frozen `p2_cand` against Phase 0's base: `simulated_workflow suite=6vxx` 189 files IDENTICAL;
  distributed streptavidin (`nparts=2 nthr=1 ncpus=1 mlx=no`) 141 payloads IDENTICAL (`runs/p2/identity/`).
- *Speed* (ruling R10.1, one G3 seed 1 run per set against Phase 0's eight; load 2.96 at each start, `mediaanalysisd`
  outside): beta-galactosidase 137.6 s, 107 iterations, 1.286 s an iteration against the base's median 1.242 (range
  1.157 to 1.292), +3.5 %, within the base/base spread (8.3 %); the master's step +5.6 % an iteration (spread 14.6 %);
  streptavidin 69.7 s, 98 iterations, -1.8 % an iteration, the master's step -5.1 %. Reported, not investigated.
  Corrected 0.143: 3.63 Å and 2.74 Å.
- *Gates* (`runs/p2/checks/`, `runs/p2/exit/`): `check_tree` passes; Release MLX, Debug MLX and Release without MLX
  build without warnings (after two unused locals were removed) and pass the fast gate; `gpu_route mlx=yes` and
  `mlx=auto` 2,273 of 2,273 each; `unit_parallel`, `unit_reconstruction`, `unit_pftc_align2D3D` (9,997),
  `forked_process`, `lib_polar_matching suite=fill_flow_matrix` pass; `run_mlx_qualification.sh metal` passes on
  Release and Debug, `cpu` exits 8 on `lib_reconstruction`'s known plot suites alone, as on the base.
- A first check run crashed (SIGBUS) in the continuous view suites: a tester's helper made the view device inside a
  session of its own that ended with the helper while the calculator kept the device; the helper now borrows the
  caller's session, which ends after the calculator.

### Phase 3, one fit test from planning to setup (2026-12-19, M5 Ultra)

**In short.** Where a device tests a size at its setup, the plan now calls the same predicate on the same numbers:
the PCG's (`rec_device_fit`) and the insertion's (`rec_insert_fit`). The master's GPU step is checked against the
device it has alone (under `yes` an impossible plan is refused before any part starts, under `auto` the master
falls back alone), each lane count's insertion against its work share, and the plan's charges are one evaluation
for the start and every admission. Phase 1's four fit tests land and pass; each old rule, put back, fails them;
no planned layout on the M5 changed.

**Changes.**
- `src/main/volume/simple_rec_device.f90` (the port): `rec_device_fit(padded, share, largest, status, need, room)`
  with `REC_FIT_OK/COUNTER/BUFFER/SHARE`: the padded peak and the resident vectors within the share, one complex
  padded volume within the largest buffer (a limit below zero is unknown), the byte counter's overflow refused before
  it wraps, the room left for the cache (zero at an exact fit). `simple_rec_device_factory.f90`: `plan_rec_fft` is
  this predicate, holds the resident vectors and clips the cache to the room; a refusal names the bytes.
- `src/main/volume/simple_rec_insert_device.f90`: `rec_insert_fit(r, work, l_fits, need)`, the lattice at the radius
  within the work share; `mlx/simple_rec_insert_device_mlx.f90` takes it at setup (its refusal names the bytes).
- `src/main/resources/simple_node.f90`: the allowance's `largest_buffer_bytes` (the survey's, -1 where unknown).
- `src/main/resources/simple_refine3D_demand.f90`: the master's PCG charge gains its resident vectors (peak,
  resident vectors, the cache it may keep until released); `plan_allowed` checks the master's PCG on the device
  alone (`master_gpu_fit`: the device less the runtime's reserve, the allowance's largest buffer; the native final
  at the particles' box for the children, the assembly at the cropped box for refine3D) and each lane count's
  insertion at the full band of the part's box in its work share (`lanes_insert_fit`). Under `yes` either failing
  refuses the plan with role, phase, requested and available bytes; under `auto` a master that does not fit is
  charged its host PCG vectors (its step falls back alone at run time, as `plan_rec_fft` does), lanes whose
  insertion fits at no count take the CPU.
- `src/main/resources/simple_resource_plan.f90`: `charges`, one evaluation of a lane's and the master's charged
  bytes for `new` and `admit` (the master's device steps on shared memory in both; `admit` dropped them).
- Tests: Phase 1's `p1_red_fit.patch` landed in `simple_resource_plan_tester.f90`, with one assertion corrected:
  Phase 1 had the planner charging the PCG its peak and resident vectors alone, which contradicts decision 7 (kept
  cache counted until released); it now asserts peak, resident vectors and the cache (`rec_device_cache_bytes`),
  still red on the base (no resident vectors there). New `test_admission_sequence`: on the M5 with the master's
  20 GB of device work, admissions against 1000, 60, 1000 and 10 GB admit 3, 1, 3, 0, the parts and lanes stay,
  the lane table admits as the plan and the log line says so (each admission against the headroom it is handed,
  never the start's). `simple_rec3D_service_tester.f90`: two assertions of the old PCG rule (the resident vectors
  ignored) restated in the new one, the same cases (24 GiB: the cache is the share less the peak and the resident
  vectors; an exact fit at the reserve plus the need keeps zero cache; 20 GiB, the peak alone, now falls back under
  `auto`).
- `AI_notes/policies/resources_policy.md`: the master's PCG charge and "One fit test from the plan to the device".

**Not done, recorded.** The plan's Phase 3 also names: the preparation's chunk and held-batch rounding beside
`ptcl_prep_held_bytes` and `pftc_match_flight_bytes` in the planner (the planner still charges a held particle
without the device's rounding to whole chunks), the projector's and view's fit (the projector's cube, 8 bytes a
voxel at the twice padded box, is below the PCG's 128, so the master's device peak stays the PCG's), the kernel
capability in the allowance, one snapshot echoed by the JOB and the part, the child plan's limits beyond the cache
cap in the allocation record, and the master's and final's routes in their records (left for Phase 5, which writes
the master's MLX peak where the records hold -1). Ruling R10 ends a phase when its code and checks are done; these
are left open rather than half done.

**Exit items.**
- *Phase 1's tests pass:* `unit_parallel suite=resource_plan` 284 of 284 (`runs/p3/resource_plan`): the children on
  an 8 GiB card are refused (the final's PCG needs 15.0 GB against the 7.5 GB it has alone); at box 384 the plan is
  refused (4,513,324,032 bytes of insertion against a 4 GiB work share); 60 GB admits one lane beside the master's
  20 GB of device work, 46.5 GB exactly one, a byte less none; the PCG fits its need exactly with zero cache, a byte
  less not, a byte more with one byte of cache, and the planner charges need and cache. The 47.8 GiB positive case
  keeps the base's 14 lanes of 8.
- *Each old rule reintroduced fails its check:* a copy with the phase-start planner, plan and PCG setup
  (`scratch/keep/src_p3mut`, `p3_old_rules.patch`) fails 9 checks, every one of the four fit tests
  (`runs/p3/old_rules`).
- *Admission full, reduced, full, none with fixed part IDs; no rejected JOB:* `test_admission_sequence` (the parts
  and lanes fixed, the lane table's admitted count the plan's, which bounds the JOBs the controller sends).
- *A synthetic node changes its admitted count without reusing start-up headroom:* the same test, each admission
  against the headroom handed to it.
- *Every changed layout explained in bytes:* none changed. A0 seed 1 (ruling R10.1): beta-galactosidase children
  2 lanes of 15 and stages 6 of 5, streptavidin 6 of 5 both, as Phase 0's A0 seed 1; the master's host charge rose by
  its resident vectors (beta-galactosidase's children 66.4 to 67.4 GB against 71.1 GB of headroom). Corrected FSC
  0.143: 3.63 Å and 2.74 Å.
- *Speed* (R10.1, one G3 seed 1 run per set, load 2.69 to 2.93 at the starts): beta-galactosidase 139.6 s, 107
  iterations, 1.305 s an iteration against Phase 0's median 1.242 (+5.1 %, within the base/base spread of 8.3 %);
  streptavidin 73.3 s, 101 iterations, +0.2 %. Reported.
- *Gates* (`runs/p3/checks`, `runs/p3/exit`): `check_tree` (after two comments reworded), the fast gate on Release
  MLX, Debug MLX and Release without MLX (no warnings), `gpu_route mlx=yes|auto`, `unit_parallel`,
  `unit_reconstruction`, `unit_pftc_align2D3D`, `forked_process`, `lib_polar_matching suite=fill_flow_matrix` pass;
  the Metal qualification passes on Release and Debug; the CPU qualification and `lib_reconstruction` fail on the
  known plot suites alone, as on the base.

### Phase 4, the M5 qualification of Phases 1 to 3 (2026-12-19, M5 Ultra)

Under ruling R10.2 (first applied here): no side-by-side qualification of the three trees and no replay of a dense
iteration; the phase runs the route rule on the tree after Phase 3, checks its records and section 5's controls,
brings the policies up to the session and the fit tests, and lists the Blackwell cells open. The code is Phase 3's
exit unchanged; the install it was judged on is the frozen `p3_final` (`scratch/keep/frozen/p3_final`), beside
`base_gpu` and `p2_final`.

**Files changed.** `AI_notes/policies/mlx_reconstruction_policy.md`: the PCG's fit test (`rec_device_fit`: one
padded volume within the largest buffer, the peak and the resident vectors within the share, an overflowing size
refused, an unknown limit refusing nothing), the setup's fall-back with the bytes, the cap clipped to the room the
test leaves, and the plan's answer under `yes` and `auto`. Phase 3 changed this and had left the policy behind; the
backend, reprojection and resources policies already described the session and the fit tests (Phases 2 and 3).
`AI_notes/guides/blackwell_test_handoff.md`: a section of the Blackwell steps for the session and the fit tests.
This entry.

**Route rule (R9), after-3 tree against Phase 0's C3 block** (beta-galactosidase seeds 2 to 10 run here, seed 1 from
Phase 3's run of the same install; streptavidin 2 and 3 here, 1 from Phase 3; quality runs, each after the load fell
to 3; `scratch/keep/runs/p4/route/chain.log`, rows `runs/p4/rows.tsv`, verdict `runs/p4/r9.txt`):
- Beta-galactosidase: GPU median 90, CPU-only 89; permutation p 1.0: no loss flagged. Reported: GPU worst 81 (seed 9,
  4.03 Å, the stall Phase 0's base GPU block showed on seed 6), range 12 against the CPU's 2; GPU minus CPU by seed
  +1, 0, +1, 0, +3, -2, 0, +2, -9, +1; three GPU seeds outside the CPU range (one above, two below); direct 0.143
  shells 87 on seven seeds, 88, 85, 76. The base's own GPU block: median 90, worst 81, range 10.
- Streptavidin (reported): GPU median 50 against 49, p 1.0; by seed +5, 0, +1; no poor run on either route.

**Records** of the after-3 runs (the thirteen route runs and Phase 3's two A0 runs): every part's BENCH record on
the GPU route, MLX's peak less the resident bytes within the tile or work share in every matching and every
reconstruction record (0 breaches; `gpu_records.py`, `rec_records.py`); in `QSYS_RESIDENT_BENCH` every pass has
exactly one DONE a part (115, 116, 98 and 103 passes on the four seed 1 runs), MLX's active bytes 0 at every DONE and
cached 0; every run's native final completes to its `FINAL FSC CHECK`.

**Controls of section 5** on `p3_final` (`runs/p4/controls/summary.txt`; outputs deleted, logs kept): the standalone
`reconstruct3D` from streptavidin's final project on the GPU route (padded side 256, 4 GiB cache) and the CPU route,
`multistate_workflows suite=labels_prepare` and `labels_public` at three parts under `mlx=yes`, all exit 0 with every
metric at its floor, as on the base. A CPU job after a GPU job in one process has no production path (a run's parts
all take its route); the lifetime suite stands for it: after every job's session the default device is the CPU and
the cache limit the one the job found (`device_lifetime`, 108 assertions, Phase 2).

**Master's step and whole run** (reported, R10.2; G3, repeat 1, median over the seeds): beta-galactosidase wall
135.6 s base, 123.6 s after 3, master's step 79.6 and 71.0 s (0.760 and 0.709 s an iteration); streptavidin wall
71.6 and 73.2 s, step 28.8 and 29.5 s. The after-3 block ran under R10.6's quality rule, not interleaved with a
control: no speed is claimed from it.

**Blackwell cells open** (decision 3; steps in `AI_notes/guides/blackwell_test_handoff.md`): the CUDA qualification
with `device_lifetime` on an empty and a populated kernel cache; `unit_parallel suite=resource_plan` on that host;
`nvidia-smi` samples beside the RESOURCES charge and the parts' MLX peaks, the idle resident contexts in the
headroom; the 240-pixel native-box job the plan refused there before; PfCRT on the base and final builds, seed 1
twice each. None has run.

**Exit items.**
- *Every M5 cell measured or recorded:* the route rule, records and controls above; the side-by-side qualification
  and the replay are not run (R10.2); the gates are Phase 3's on this code (`runs/p3/checks`, `runs/p3/exit`), and at
  this exit `check_tree` (`runs/p4/check_tree.log`) and the fast gate of the Release builds with and without MLX
  (`runs/p4/exit/summary.txt`).
- *The Blackwell cells listed open:* above, and in the handoff guide.

### Phase 5, the master's host (2026-12-19, M5 Ultra)

Under ruling R10.3 (first applied here): the timers first, then decision 8's fixes together, judged by their own
timers over three G3 seed 1 runs a set against Phase 0's eight; a fix stays unless its timer shows it slower.
Phase-start install: the frozen `p3_final` (Phase 4 changed documents only); candidate `scratch/keep/frozen/p5_cand`.

**Files changed.** `src/main/volume/simple_nu_state_filter.f90`, `src/main/strategies/parallelization/
simple_rec3D_exec.f90`, `src/main/strategies/parallelization/simple_refine3D_strategy.f90`,
`src/main/strategies/search/simple_matcher_refvol_utils.f90`, `src/main/volume/simple_refine3D_provenance.f90`,
`src/main/volume/simple_reconstructor.f90`, `src/main/image/simple_image_bin.f90`, `src/main/image/simple_projector.f90`,
`src/main/image/simple_image_core.f90`, `src/main/image/simple_image_tester.f90` (row added first, ruling R4: the
expanded cube's check), the resources, reprojection and NU policies, `AI_notes/specification/fortran-indexes/` (by
its generator), this note.

**Timers.** `REC_ASSEMBLE` gains split lines for the NU level loop and Potts sweeps (`nu_rt_opt_levels`,
`nu_rt_opt_potts`, collected before but written nowhere), the envelope's automask, evidence segmentation, growth and
edge, and write, and the reference set's read and digests in the mask correction. `REFINE3D_STRATEGY` gains the
model's split: setup, read and filter, pad and transform, expand, project, polar write, Cartesian write. The
operator's finalize and the solve finish already had theirs. The master's `RESOURCES` record now holds the
iteration's MLX peak (the larger of the model's and the assembly's, as each device resets the peak when made) and
the assembly's cache where Phase 3 left -1; the native final keeps -1 (its assembly runs behind a commander; its own
`REC_ASSEMBLE` record holds the peak). A beta-galactosidase run sums to: levels 3.97 s, Potts 1.07 s, envelope
automask 2.15 s, segmentation 0.23 s, growth and edge 2.54 s, write 0.24 s, reference set read 0.29 s; model pad and
transform 3.03 s, project 1.82 s, polar write 1.09 s, read and filter 0.96 s, Cartesian write 0.89 s, expand
0.32 s, setup 0.36 s.

**Fixes (decision 8), each exact by construction and kept.**
- (a) `read_record` checks names and sizes first, then digests the files before the first failure together through
  the existing `files_digest`; the first failure in the record's order still names the message. The record keeps
  each verified digest, and `iteration_nu_envelope` takes the envelope's from it (`contains_file(..., digest)`)
  instead of digesting the file a third time. The value written stays the file's digest. (Ruled: the digest stays.)
- (c, g) `expand_cmat` takes its physical addresses from per-dimension tables built with the image's own
  `comp_addr_phys` and conjugates the Friedel mates inline, without the cube's zero fill (every element is written);
  `image%new` fills a volume's buffer with the transform's team outside a parallel region.
- (f) `size_ccs` counts every label in one pass (it was one pass a label); `copy_bimg` copies the image once
  (twice before); `cos_edge` tabulates its weight for each integer squared distance with the same expression.
- (h) `validate_solved_map` tests finiteness and the peak in one parallel pass (a disjunction and a maximum).
- Not done: (b) a lean `pftc%new` would change the FFTW planning and the wisdom file's I/O and the mirror's plans;
  (d) the header's mean and rms are single-precision serial sums that are bytes of every MRC, so no other order is
  exact; (e) listing without a shell needs a new C helper beside `simple_posix.c` for a share of at most 2.8 % of the
  master's samples. Recorded, not applied.

**Exit items.**
- *Identity:* `simulated_workflow suite=6vxx` 189 files IDENTICAL, the distributed streptavidin case 141 payloads
  IDENTICAL, both against Phase 0's base (`runs/p5/identity/summary.txt`). The new parallel paths run at a team in
  `unit_image`'s `test_expanded_cube_addressing` (two boxes, every element against the per-element addressing path,
  bit for bit), the existing mask and binary image suites, and the PCG suites.
- *Each fix kept with its gain* (seconds an iteration, median of three against Phase 0's eight; load 2.2 to 3.0 at
  the starts, `runs/p5/timed/chain.log`, `runs/p5/rows.tsv`): beta-galactosidase / streptavidin, mask correction
  (a, and f's automask there) -74.7 % / -64.7 %; model (c, g) -26.4 % / -14.8 %; NU envelope and the rest of the NU step (f) -18.9 % /
  -16.8 %; init, support and read (f's automask) -18.6 % / -13.4 %; solve finish (h) -42.9 % / -15.9 %. None slower.
- *The timers in the records:* above.
- *The master's step per set before and after:* beta-galactosidase 0.727 to 0.577 s an iteration (-20.7 %), whole
  run 1.242 to 1.093 s an iteration (-12.0 %); streptavidin 0.293 to 0.263 (-10.2 %), whole run -3.6 %. Corrected FSC
  0.143 on the three runs: shell 90 (3.63 Å) and 50 (2.74 Å), each.
- *Gates* (`runs/p5/gates`, `runs/p5/exit`): `check_tree`, the fast gate on Release and Debug with MLX and Release
  without (no compiler warnings), `gpu_route mlx=yes|auto`, `unit_parallel`, `unit_reconstruction`,
  `unit_pftc_align2D3D`, `forked_process`, `lib_polar_matching suite=fill_flow_matrix`, `unit_image`,
  `unit_project`, `unit_core` pass; the Metal qualification passes on Release and Debug; the CPU qualification and
  `lib_reconstruction` fail on the same 12 plot checks as the base.
- *Deviation:* the expanded cube's check first used an odd box, which the image's transform refuses; it uses boxes
  24 and 40. The check is an equivalence check: it passes on the old and the new `expand_cmat` alike.

### Phase 6, the pass and the model (2026-12-19, M5 Ultra)

**Numbers set before the first run they judge (ruling R5).** The cube built on the card against the
double-precision reference (`ref_pad_cube`), relative rms: 5.4e-7, three times the host's 1.8e-7 measured in Phase 0
on the fixtures. The bank projected from the card's cube against the host's bank and the double-precision window
sum: the projector policy's 5.8e-5 with ties at most 0.5 %, kept. The model's own time: above 30 % below Phase 0's
median of eight (decision 20, ruling R10.4).

**Correction of the cube's bound (ruling R5).** The 5.4e-7 proved mis-set: it assumed the card's float32 transform
as accurate as FFTW's. On the four fixtures the host's cube is 1.63e-7, 1.67e-7, 1.66e-7 and 1.80e-7 from the
reference and the card's 5.87e-7, 5.85e-7, 5.46e-7 and 5.03e-7 (`scratch/keep/runs/p6/cube_*/metrics.tsv`); on the
unit test's noise volume 1.67e-7 and 5.82e-7 at box 88, 1.89e-7 and 4.96e-7 at box 162. The bound blocked a gain the
records show (the model's own time -47.3 % and -43.0 % against Phase 0, below), while the bank from the card's cube
stays within 2.8e-6 of the projector policy's 5.8e-5. It is set to 1.8e-6, three times the card's largest
measurement; both numbers are reported, and the two plants (the volume one voxel off centre, the mates unconjugated)
must still exceed it.

**Files changed.** New: `src/main/strategies/parallelization/simple_master_gpu_pass.f90`. Changed:
`src/main/image/simple_projector_device.f90` (two port procedures, the cube's size and fit), its MLX device, its
tester; `src/main/pftc/simple_projector_pft_batch.f90`, `simple_polarft_calc.f90`, `simple_polarft_core.f90`
(rows added first, ruling R4: the batch projection from a real volume); `src/main/strategies/search/
simple_matcher_refvol_utils.f90`; `simple_refine3D_strategy.f90`, `simple_rec3D_exec.f90`;
`src/main/mlx/simple_gpu_device.f90` (`gpu_memory_now`); `src/main/resources/simple_refine3D_demand.f90` and its
tester; `simple_gpu_lifetime_tester.f90`, `simple_commanders_test_highlevel_masterref.f90`; the MLX backend,
reprojection, reconstruction and resources policies; the specification's indexes (by their generator).

**The cube on the card** (decision 10's Phase 6 step). The projector's port gains `project_volume` (the bank from a
real volume) and `expanded_cube` (the cube fetched, for the tests). The device embeds the volume centred in the twice
padded box and shifts its centre to the origin (`mlx_pad`, `mlx_fftshift`), transforms it with the forward norm, and
gathers the cube from the half spectrum: along the second and third axes by the physical index of k and of -k,
then along the first by a table that takes a wrapped h at or above zero from the spectrum and a negative one from
the conjugated mates. Library operations only: no kernel text was added, so no CUDA text is new (decision 17 has no
case here). The host reads, filters and transforms back as before; `read_filter_reproject_refvols` hands the real
volume to the device through `vol2ref_pfts_device` and `fproject_polar_batch_device`, which shares its geometry with
the host path (`batch_geometry`). The host path is the definition and runs under `mlx=no`.

**The pass** (decision 9). `master_gpu_pass` opens the route once (one look, `nshare=1`), one session, budget and
traffic. The assembly borrows its PCG device (`lend_rec_device`, made once a step, returned after the state loop;
`rec3D_master_exec` keeps making its own when no pass is given, for every other caller); the next model asks it for
the projector, fitted to the share less the PCG's resident vectors, and closes it: projector, then PCG device
killed, the library's cache given back, the session closed last, before the parts are dispatched. Reading of the
decision where the code needs one: the route is looked at once for the PCG's form (no custom kernels); a projector
refused under `auto` sends the model to the host without moving the PCG's route, and under `yes` stops. MLX's peak
is noted before the projector resets it, so the pass's traffic carries the step's peak into the master's
`RESOURCES` record. The master's demand adds the cube beyond the PCG's peak (`add_model_cube`) and its plan fits
the cube beside the PCG (`master_gpu_fit`, refine3D only).

**Exit items.**
- *Tests and plants red, then green:* `gpu_route mlx=yes` 2,330 of 2,330 (`scratch/keep/runs/p6/checks1`):
  `test_gpu_volume` at boxes 88 and 162 (the card's cube against the double-precision reference and the host's,
  the bank from it against the host loop's: at most 2.8e-6 of the bound away from ties), with the two plants (the
  reference one voxel off centre, the mates left unconjugated) required above the bound in every run; the device
  lifetime suite 134 (the pass twice: lent, returned, lent again, projector beside, the GPU the default while open,
  the CPU default and the job's cap back after the close and a second close, a peak reported). The cube's fit
  `test_model_cube_fit` (`unit_parallel`, 299 resource plan checks): closed-form bytes at both boxes, one byte below,
  at and above the room and the largest buffer, unknown limits, a side beyond the counter. On the four Phase 0
  fixtures `master_step_reference suite=cube` judges the card's cube (5.03e-7 to 5.87e-7 against 1.8e-6) and
  `suite=plants` catches the planted centre on it. Red first: the bound of 5.4e-7 failed three fixtures and the
  unit test until corrected (above); the fast gate's library check refused two of the cube's temporaries until they
  were named.
- *Key-off identity:* 6vxx 189 files and streptavidin 141 payloads IDENTICAL to Phase 0's base at one thread,
  `mlx=no` (`runs/p6/identity/summary.txt`); under `mlx=no` the pass looks at nothing and calls no MLX routine.
- *Memory checks:* every part's matching and reconstruction record within its share in the six timed runs (0
  breaches); MLX's active and cached bytes 0 at every one of 108 closes of the pass in a streptavidin run (logged
  `>>> MASTER GPU PASS CLOSED`), so nothing of the master's is alive when the parts start.
- *Route and speed* (R10.4; three G3 seed 1 runs a set of the candidate `frozen/p6_cand`, load 2.0 to 3.0 at the
  starts, `runs/p6/timed/chain.log`, `runs/p6/rows.tsv`; seconds an iteration, medians): the model's own time
  beta-galactosidase 0.1273 to 0.0671 (-47.3 % against Phase 0; -28.4 % against Phase 5), streptavidin 0.0528 to
  0.0301 (-43.0 %; -33.1 %): above the 30 % rule. The master's step -22.5 % and -15.1 % against Phase 0, the whole
  run -15.4 % and -8.7 %. Quality: corrected FSC 0.143 shells 90, 90, 90 and 50, 51, 50, medians 90 and 50 against
  Phase 0's GPU medians 90 and 49: within one shell, so no seeds 2 to 10 (R10.4). The candidate differed from the
  final tree only in two named temporaries and one log line.
- *Policies:* the MLX backend policy describes the pass, the reprojection policy the cube on the card, the
  resources policy the cube's fit and charge, the reconstruction policy the pass's PCG device.
- *Gates* (`runs/p6/gates`, `runs/p6/exit`): `check_tree`, the fast gate on Release and Debug with MLX and Release
  without (no compiler warnings), `gpu_route mlx=yes|auto`, `unit_parallel`, `unit_reconstruction`,
  `unit_pftc_align2D3D`, `forked_process`, `lib_polar_matching suite=fill_flow_matrix`, `mlx_seam` pass; the Metal
  qualification on Release and Debug; the CPU qualification and `lib_reconstruction` fail on the same 12 plot
  checks as the base.

### Phase 7, the NU filter (2026-12-19, M5 Ultra)

**Numbers set before the first run they judge (ruling R5)**, each about three times Phase 0's host-against-reference
measurement on the late fixtures: the device's candidates 9.3e-7 (3.1e-7), composed halves 5.4e-7 (1.8e-7), relative
rms on the support; the share of support voxels whose device label differs from the double-precision reference's
4.5e-4 (1.5e-4), and no voxel more than one rung away (guessed, section 6). The host's own label share against the
reference is reported beside. The moved step's own time (the NU core: filtering, objective, optimisation,
composition) above 30 % below Phase 0's (decision 20, ruling R10.4); the Potts sweeps judged as their own step
against `nu_rt_opt_potts` of Phase 6's runs.

**Files changed.** New: `src/main/nu_filt/simple_nu_filter_device.f90` (the port: bank, levels, compose; the bank's
bytes and fit test; `NU_DEVICE_LABELS`), `simple_nu_filter_device_factory.f90`, `src/main/nu_filt/mlx/
simple_nu_filter_device_mlx.f90` and its `mlx.inf`. Changed: `simple_nu_filter.f90`, `_bank.f90`, `_apply.f90` (the
device branches), `src/main/volume/simple_nu_state_filter.f90`, `simple_rec3D_exec.f90`,
`simple_master_gpu_pass.f90`, `simple_refine3D_demand.f90` and its tester, `simple_gpu_lifetime_tester.f90`,
`simple_commanders_test_highlevel_masterref.f90`, `scripts/mlx_cuda_text.py`; the NU, MLX backend and resources
policies; the specification's map and indexes (by their generators).

**What runs on the card** (decision 10's Phase 7 step). The host keeps the rungs, Butterworth tables, support,
auxiliary admission, Potts coordinates, noise level and edge taper (decision 11), and uploads the raw and tapered
pair. The device makes each rung's pair as `irfftn(W(sh) rfftn(pair))` with the host's shell weights (the radial
filter commutes with the host's octant swaps), the cross-half cost in float32, the tent smoothing with one kernel (a
box mean along an axis, a direct windowed sum with clamped ends, its text Metal's and CUDA's), the level loop, the
Potts weight and the composition from the candidates it keeps. The Potts weight's sum is gathered over the support
and added on the host in double in mask order, so it is the same at any host team. The device hands back the level
labels and the own and raw costs (the envelope's evidence segmentation reads the raw ones) at the support's voxels.

**Restored: the Potts sweeps on the card.** Written with the library's array operations (each colour's voxels by
flat indices into a padded label field, the pair costs exact small integers), they gave the same labels but took
0.083 s a call on beta-galactosidase's late fixture against the host's 0.030 s (one wait a sweep instead of one a
colour moved it from 0.087 s): too many library calls a colour. They run on the host on the device's costs and weight
(section 7: a candidate that fails its rule is restored, with its mechanism).

**Exit items.**
- *Tests and plants red, then green; the label agreement:* on the late fixtures (`master_step_reference suite=nu`,
  `scratch/keep/runs/p7/recheck`) the device's candidates 6.8e-7 and 5.5e-7 (bound 9.3e-7), composed halves 3.2e-7
  and 3.9e-7 (bound 5.4e-7), its labels equal to the double-precision reference's on both (share 0, rung step 0;
  the host's own share against the reference 1.5e-4 and 1.5e-4, its largest step 1 and 2); `suite=plants` catches a
  composition label off by one and a Potts colour holding two neighbours on the device. Not planted on the device:
  a candidate filtered at the next rung, a lower candidate smoothed at its own radius, the tent's width off by one
  (the costs stay on the card; the labels they decide are judged), a voxel moved finer than it entered the sweeps
  (the sweeps are the host's). The bank's fit `test_nu_bank_fit` (`unit_parallel`, 315 resource plan checks): closed
  form at boxes 88 and 162, a byte below, at and above the room and the buffer, unknown limits, the counter; the
  pass's lifetime with the filter's device beside the PCG's and the projector (device lifetime 136). The box kernel's
  CUDA text passes clang's front end and gives the Metal reading's outputs on three cases (one an axis); a planted
  undeclared name fails it (`scratch/keep/p7_cuda_plant.patch`). Red first: the first timed block stopped in every
  run at the envelope's evidence segmentation, which needs the raw costs (`runs/p7/timed_crashed`); the device now
  hands them back. The fast gate's library check refused allocatable arrays of handles in the device until they
  were fixed arrays of the bank's largest label count.
- *Key-off identity:* 6vxx 189 files and streptavidin 141 payloads IDENTICAL to Phase 0 at one thread, `mlx=no`
  (`runs/p7/identity/summary.txt`).
- *Memory checks:* every part's records within their shares in the six timed runs (0 breaches); MLX's active and
  cached bytes 0 at all 111 closes of the pass in the final tree's streptavidin run, the filter's device made in 31
  assemblies there.
- *Route and speed* (R10.4; three G3 seed 1 runs a set of `frozen/p7_cand`, each started at load 3 or below, loads
  3.9 to 5.5 at their ends, `runs/p7/timed/chain.log`, `runs/p7/rows.tsv`; seconds an iteration, medians): the NU
  core (filtering, objective, optimisation, composition) beta-galactosidase 0.1006 to 0.0512 (-49.1 % against Phase
  0; -42.4 % against Phase 6), streptavidin 0.0580 to 0.0139 (-76.0 %; -73.4 %): above the 30 % rule. The host's
  sweeps 0.032 and 0.013 s a call, as Phase 6's 0.030 and 0.014. The master's step -21.6 % and -29.6 % against Phase
  0; on beta-galactosidase the rest of the NU step (+16.8 %) and the model (+11 %) were slower than Phase 6's, which
  the moved step does not touch; reported, not explained. Quality: corrected FSC 0.143 shells 89, 90, 90 and 51, 51,
  51, medians 90 and 51 against Phase 0's GPU medians 90 and 49: within one shell, no seeds 2 to 10. The candidate
  differed from the final tree only in where the device holds its handles (fixed arrays), not in arithmetic.
- *The NU policy describes the GPU route;* the backend and resources policies the filter's device in the pass, its
  fit and charge.
- *Gates* (`runs/p7/gates`, `runs/p7/exit`, `runs/p7/recheck`, `runs/p7/fast_gate_fix.log`): `check_tree`, the fast
  gate on Release and Debug with MLX (after the handle fix) and Release without (no compiler warnings), `gpu_route
  mlx=yes|auto`, `unit_parallel`, `unit_reconstruction`, `unit_pftc_align2D3D`, `forked_process`, `lib_polar_matching
  suite=fill_flow_matrix`, `mlx_seam`, the CUDA texts; the Metal qualification on Release and Debug; the CPU
  qualification and `lib_reconstruction` fail on the same 12 plot checks as the base.

### Phase 8, the half maps, the operator and the flow (2026-12-19, M5 Ultra)

**Not built: a deviation from decision 10, taken under decision 20 and ruling R8, for the maintainer to confirm or
reverse.** Before writing the half-map device, the operator's finalize on the card and the holder flow, the run
measured where Phase 8's steps spend their time. It used an instrumented copy (`scratch/keep/src_p8inst`, patch
`scratch/keep/p8inst.patch`; never in the diff) with per-call timers on the PCG device's uploads, transforms and
fetches, the host's 3D transforms, the cones and the finalize's host parts, and ran one beta-galactosidase G3 seed 1
run (`scratch/keep/m5/p8_inst`, load 2.1 at its start). The groups Phase 8 targets were, after Phase 7 (seconds a
run, median of three): operator finalize 6.61, FSC and cFAR 1.06, mask-corrected FSC 1.95, of a 62.2 s master step.

- *The finalize is mostly on the card already.* Of a run's 224 base-half finalizes: the right-hand side's transform on
  the card 1.57 s (upload 0.59, transform 0.80, fetch 0.17), the kernel's deposition correction on the card 2.42 s
  (upload 0.50, transform pair 1.40, fetch 0.52); on the host the packing 0.18 s, deapodization, copy and mask 0.11 s,
  the density's shell passes and packs 0.77 s, the calibration 0.13 s; the regularized (ML) halves' finalize, all on
  the host, about 1.4 s; the solve's `load` re-uploads the right-hand side and kernel (0.71 s of the solves group).
  Moving every host part, base and ML halves, and keeping the vectors on the card until the solve leaves at least the
  two transforms and the accumulators' uploads: a ceiling of about 40 % of the finalize. Moving the base half alone:
  about 26 %, below decision 20's 30 %.
- *The half maps and the holder are bound by transfers.* The host transforms a volume in 1.75 ms on average (1,299 3D
  transforms, 2.28 s a run); the cones of the cFAR take 0.77 s of the FSC group. A half-map device that uploads its
  pair and fetches spectra or products costs about as much as the host's transforms; fed from a holder it saves
  the uploads only. The mask-corrected FSC (about 78 ms a call, of which about 18 ms transforms, the rest the
  envelope's read, the record and the copies) could lose at most about a quarter. The solution must come back to the
  host after each solve anyway (the writes, `validate_solved_map`, the diagnostics and the display stay on the host,
  decision 11), and the model reads its references from files (decision 13 keeps them the definition).

The only route whose ceiling clears 30 % is a rewrite of the reconstructor's finalize for both halves on the card,
with its own references and plants, whose realistic gain (25 to 35 %) sits at the rule's edge; the run did not start
it. Open for the maintainer, with these numbers: the finalize on the card for both halves with the vectors kept for
the solve; a half-map device and the holder flow, which a discrete card (where every crossing is a PCIe transfer)
favours more than the M5's unified memory does.

**Files changed.** `AI_notes/policies/mlx_reconstruction_policy.md` (what of the finalize runs on the card, what does
not, and why), this note. No code: the tree is Phase 7's, its builds and gates stand (Phase 7's Progress).

**Exit items.**
- *Every Phase 8 cell measured or recorded:* the measurements above; nothing built, so no test, plant, identity or
  speed run of a Phase 8 step exists.
- *The MLX reconstruction policy describes the pass, the operator's finalize on the card (its two device steps) and
  that no holder is used.*
- *Gates:* `check_tree` on this tree (`scratch/keep/runs/p8/check_tree.log`); the code and its builds are Phase 7's.

### Phase 9, the final block and the report (2026-12-20, M5 Ultra)

Under ruling R10.5 (first applied here): the final tree only, Phase 0's blocks as the base; no C3 rerun. The final
tree is the working tree, Phase 7's code (Phase 8 changed documents only), frozen as `scratch/keep/frozen/p9_final`
(its `simple_exec` the same bytes as `p7_final`). Block in `scratch/keep/runs/p9` (`block.log`, `chain/chain.log`,
`rows.tsv`, `r9.txt`); each run started at load 3 or below (2.2 to 2.6), loads up to 9 at some ends.

**Files changed.** `AI_notes/notes/completed/master_gpu_flow_report.md` (new: the report), `AI_notes/notes/README.md`
(the index row), this note.

**Exit items.**
- *The route rule (R9) on beta-galactosidase:* GPU seeds 1 to 10 median shell 89 against the CPU-only block's 89,
  permutation p 0.675: no loss flagged. Reported: GPU worst 77 (seed 9), range 13; by seed 0, +1, +1, 0, -1, -7, 0,
  +1, -13, 0; two seeds outside the CPU range (6 at 82, 9 at 77, stalls as the base's seed 6); the repeat of seed 1
  shell 90. Streptavidin (1, 1, 2, 3): median 50 against 49, no poor run.
- *The master's step and whole run before and after* (seconds an iteration, seed 1 medians, Phase 0's eight against the
  final's two): beta-galactosidase master's step 0.727 to 0.535 (-26.5 %; seeds 1 to 10 -30.4 %), whole run 1.242 to
  1.021 (-17.8 %); streptavidin 0.293 to 0.207 (-29.3 %), whole run 0.724 to 0.624 (-13.8 %). By group in the report.
- *Reported sets, seed 1:* TRPV1 187.4 s, shell 86 (base 248.6 s, 86); FlhB 266.3 s, shell 69 (288.1 s, 70); the
  three-state project (without `automsk=nu envfsc=yes`, as Phase 0) 563.9 s, 6.00 Å, accuracy 0.868, ARI 0.695 (549.7
  s, 0.869, 0.696); A0 beta-galactosidase 115.2 s, shell 90 (128.4 s, 89), streptavidin 65.5 s, shell 50 (68.8 s,
  50). `refine3D_states` on the final three-state project 6.00 Å; `refine3D_auto` on the final streptavidin project
  2.80 Å (one iteration and its final in 11 s: reported, not investigated).
- *Every gate once more* (`runs/p9/gates`, `runs/p9/exit`, `runs/p9/static.txt`): as the report's gate line; identity
  6vxx 189 files and streptavidin 141 payloads IDENTICAL to Phase 0 (`runs/p9/identity/summary.txt`).
- *The CUDA texts:* 32 kernels pass clang's front end, the planted kernels fail as they must, 41 unit cases give the
  Metal reading's outputs.
- *The report:* `master_gpu_flow_report.md`, in the guide's order.
