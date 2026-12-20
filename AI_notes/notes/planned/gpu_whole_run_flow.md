# GPU whole-run flow: one 3D loop on the card, scaled by states and box

Planned 2026-12-20 for one unattended M5 Ultra run. The threading, multi-state and reliability revisions below
supersede the earlier instructions for this run. No phase has run.

Reviewed against SIMPLE `5c590164d`, which includes the [master GPU flow](master_gpu_flow_report.md).
Use master at launch and the mlx-fortran main fetched by the build, as ruled. Record both revisions in Phase 0
and hold them fixed for the comparisons. Recheck the premises below on that pair. The model and NU devices
have run on the M5. Throughput with one submitting thread and the cost of scoring extra references remain open.

| Layout | Invocation and role |
| --- | --- |
| G3 | `nparts=3 ncunits=3 nthr=10 mlx=yes`, distributed reference |
| C3 | G3 with `mlx=no`, CPU quality reference |
| I1, I3 | Omit `nparts` and `ncunits`, use `nthr=30 mlx=yes`. One process with one or three GPU streams in separate prototype builds. The 30 threads include the submitting thread. |
| A0 | `nparts=0 mlx=yes` without `ncunits` or `nthr`, planner test |

The one-process route is `refine3D_inmem_strategy`. A team does a lane's host work. The loop spans the insertion
sums, finalize, PCG, half-map diagnostics, NU filtering, the next model and search references. A scaling point
fixes the data, box and states (section 5).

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

- With `mlx=no` keep the base's one-thread outputs and make no MLX calls. Only a positive `nparts` fixes
  distributed execution and its files. Preserve all externally required outputs on every route.
- Keep one implementation for Metal and CUDA. When residency does not fit, use the existing stepwise route.
  A step that itself cannot fit runs on the host under `auto` and stops under `yes`. Preserve previously feasible jobs.
- Keep the stage's single project owner and its required write points. Workers and background writers have no
  project write access. Follow the [layering policy](../../policies/layering_and_project_ownership_policy.md).
- Only the program's initial thread calls mlx-fortran, including queries and live handle assignment, destruction
  and finalization. It is thread zero at **every** enclosing OpenMP level. Host work passes plain data or slot
  indices. No live handles in tasks, private copies or writer queues. Keep the library guard enabled.
- Keep the master GPU flow's R9 median rule. Record bgal reliability separately under section 6.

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
5. (2026-12-20, revised) Compare G3, I1 and I3 in Phase 2 with the same search implementation. Start with
   interleaved batches on one stream. For I3 the same initial thread switches streams as it submits work for
   three lanes. Only host work may run concurrently on other threads. Each eligible layout must pass the
   lifetime and result tests and stay within 5 % of G3 at **each** S2 and S6 stage (original guessed margin).
   Prefer I1 when both qualify unless I3 improves on I1 beyond the measured noise at either point without a
   regression beyond noise at the other. If only one qualifies take it. If neither qualifies stop the loop
   work and report both results, keeping Phase 1's independent verdict.
6. (2026-12-20, Hans) States go through the loop one at a time (the master GPU flow's decision 14). The card keeps each
   state's half maps and references until the search reads them; while the card runs state s+1, the host runs state
   s's host steps (automask, noise level, segmentation, writes). Memory, from the code's own byte formulas: the
   holder 8 bytes a voxel of the box a state (134 MB at 256); the references `nspace × nstates` at about 161 KB a
   reference at box 128, growing with the box's square (16 GB for 2,500 directions and ten states at box 256).
7. (2026-12-20, Hans) Above the fit, the loop keeps on the card what fits, in this order: the search's references, the solve,
   the NU bank, the model's cube. Phase 7 measures the PCG device's real peak at boxes 256 to 432 against the
   128-byte allowance; a measured peak below it corrects the allowance in the same change, with its test.
8. (2026-12-20, Hans) The host keeps the PCG's scalar driver, the atomic prior, automask's threshold and components, the NU
   noise level and segmentation, the solve finish, the display, the writes and digests (the master GPU flow's
   decision 11). It works on copies fetched once a state; writes that no step of the next iteration reads go to a
   writer thread joined at the stage's end, and a failed write stops the run at the join.
9. (2026-12-20, Hans) The NU envelope's voxel passes (growth and edge) join the loop: at box 162 the envelope takes 346 of the
   assembly's 1,482 ms an iteration and grows with the box's cube.
10. (2026-12-20, revised) Investigate classic multi-state `refine=shc` in Phases 0 and 1, independently of
    stream count. Compare dense and tiled scoring on G3. Keep the host's stochastic walk, first improvement,
    tie handling, shift refinement and stage schedule. Require the existing dense score tolerances, the S6
    quality checks and a reduction above 30 % in combined time per iteration of the two SHC stages against
    host SHC on G3 (repository second-path rule). Retain only the faster qualifying implementation. Prefer
    dense in a tie within noise. If neither qualifies, record why and continue with host SHC.
11. (2026-12-20, revised) Use the master flow's R10 single seed 1 screening runs between decisions. Repeat the
    comparisons that select an implementation, the unchanged controls and the reliability runs as specified
    below. Run the final quality block once.
12. (2026-12-20, revised) Track repeated bgal outcomes at fixed seeds 1, 6 and 9 alongside R9. Report the
    lower tail and time to a satisfactory solution. Preserve failures and investigate a divergence before
    attributing it to scheduling. No change to R9 or to scientific convergence criteria.
13. (2026-12-20, Hans) Phase 3 keeps the continuous view solver's reference cube on the card as well as the polar
    model. In `solve3D`'s late stages (`cont_view=lm` by default) every part reads the Cartesian references, builds
    the view calculator and uploads the cube each pass; there a part's reference preparation rose from at most 0.31
    to 0.76–1.01 s on PorF ([Blackwell report](../completed/blackwell_porf_solve3D_bench_report.md), section 4).

Run defaults for review include the equal 30-thread budget, the simpler implementation on a timing tie,
the SHC timing scope, repeat counts and diagnostic threshold in section 6. These are experimental choices for the M5.

## 4. Not in this plan

- The card's kernels and their tuning, the table fill's included: it paces the three-state set and earns its own plan
  once the loop stands. Vendor-specific variants.
- The 2D programs; the stream; SINGLE; layouts across nodes.
- Device memory shared across processes; kernels loaded at the start (each process builds a kernel once, under 1 %
  of a run, and the build is cached on disk).
- Files out of bounds: mlx-fortran; the kernel texts of `src/main/pftc/mlx/`, except a kernel for `shc`'s scores in
  Phase 1 if the dense fill's kernels cannot give them.

## 5. Scaling points, change types and gates

| Point | Set | What it scales |
| --- | --- | --- |
| S1 | beta-galactosidase `solve3D` (`nsample=1500 mskdiam=180`), stages at box 88 to 162 | box, one state |
| S2 | streptavidin `solve3D` (`nsample=5000 mskdiam=85`), box 88 | table fill on the card |
| S3 | beta-galactosidase `refine3D_auto` at box 256 on S1's solved project, 10 iterations | full box |
| S4 | FlhB `refine3D_auto` at box 288, 20,000 particles, 10 iterations | full box, larger |
| S5 | beta-galactosidase padded to box 384 with `prg=scale`, `refine3D_auto`, 5 iterations, timing only | box past 320 |
| S6 | the master GPU flow's three-state set (80,000 particles, box 128, `pgrp=c1 mskdiam=300 nstates=3`), `solve3D` | states, small box |
| S7 | TRPV1 `refine3D_states`, three states, native box 256 (`~/data2/trpv1_c2`), `maxits=5` | states and box |

Use the [master flow's section 5](master_gpu_flow.md) for input preparation, seed checks and layouts.
S1 and S2 use `pgrp=d2 pgrp_start=c1 automsk=nu envfsc=yes memreport=yes`. Use fresh project copies.
Freeze one solved S1 input for S3 and create S5 from the same source. Save the S4 subset, S6 truth and
label mapping, and S7 starting project once. Verify the actual working box, states, iterations and route
from the records. Set `autoscale=no` and `maxits=10` at S3 and S4, `autoscale=no maxits=5` at S5.
At S7, `refine3D_states` owns the frequency schedule and ignores `autoscale`. Compare the same scheduled
stages and label each by its actual working box. If the schedule never reaches 256, report full-box
multi-state timing as unmeasured. Do not change the schedule to force it.

| Phase | Change | Required runs in addition to the common gates |
| --- | --- | --- |
| 0 | Unchanged base, then identical instrumentation | G3 S1–S7, C3 controls, key-off repeats and reliability baseline |
| 1 | SHC scores may round differently | G3 S6 with host, dense and tiled SHC, S1 and S2 controls |
| 2 | Scheduling prototype | G3, I1, I3 at S2 and S6, selected layout at S1 and reliability check |
| 3–6 | Resident arrays, arithmetic and overlap | Selected one-process layout S1, S2, S6 each phase, S7 also in Phase 6 |
| 7 | Resource accounting and fallback | Selected layout S1–S7, fit and refusal cases |
| 8 | Planner | A0 S1, S2, S6 and fixed-part controls |
| 9 | Verification | Final one-process S1–S7 against original G3, G3 and A0 controls, section 6 |

## 6. Acceptance

### Timing and memory

- Use Release on an idle machine (master flow's one-minute load limit of 3). Log load, seed, command,
  route, actual team sizes and stage iteration counts. Keep profiling runs separate. Record full wall time
  and stage wall divided by completed iterations. Compare matching stages with the same workload. Record
  early convergence separately and never substitute missing stages or zero iterations.
- For the speed decisions in Phases 1, 2, 7 and 9 use two interleaved runs per arm, reversing order on the
  second pass. Use medians. For each metric take the absolute difference of the two unchanged runs divided
  by their mean as the noise estimate. If a decision is within that distance of a limit, run one more
  interleaved round and use all three observations per arm. No further retries. Report uncertainty even on
  a pass. These repeat counts are run defaults. Use archived runs only for context.
- Phase 1 divides the sum of the two stage walls by their combined iteration count. Phase 2 applies decision
  5 stage by stage and compares S2 and S6 overall iteration times for the tie break. Decisions 4 and 10
  use percentage reduction in time, relative to the stated baseline. Freeze the baseline and calculations
  before timing candidates.
- For decision 4 measure elapsed time on the critical path for the master, reference preparation and partial
  reconstruction, counting overlaps once and using the slowest part on G3. Keep table fill and SHC outside
  this subtotal. Require over 30 % reduction at S5 and at most 5 % increase in total time per iteration at
  each S1–S7 point. Report stage breakdowns and whole runs beside it. Also report final G3 against base G3
  at S1, S2 and S6 to distinguish the SHC change from residency.
- Record resident, active, cached and peak bytes and each fit decision. Check simultaneous live allocations
  against the process budget, including pending tiles, state holders and host copies. Verify each peak
  against its charge and log each fallback. A missing counter is missing evidence.

### Identity and quality

- Follow the [master flow's section 6](master_gpu_flow.md) for identity payloads, device references, plants
  and R9. Run `simulated_workflow suite=6vxx` and streptavidin `solve3D` with `mlx=no`, one thread per
  process and one BLAS thread, both without `nparts` and at `nparts=2`. Run each twice on the unchanged
  base. Freeze deterministic payloads and non-scientific exclusions before editing. Compare byte for byte
  after each production change. Document internal files removed on the GPU route separately.
- Freeze C3 reference blocks in Phase 0 for S1 seeds 1–10, S2 seeds 1, 1, 2, 3 and S6 seed 1. In Phase 9
  judge the selected one-process route on the same seeds. Apply R9 to S1 only, including its conditional
  extension to 20 distinct seeds on both routes. Report S2's corrected and direct FSC and poor runs.
  Check the actual route for every stage. G3 and A0 seed 1 controls at S1, S2 and S6 cannot replace this block.
- For S6 report each state's corrected FSC, accuracy and adjusted Rand index (ARI) against the same truth.
  Require all three states. Neither label metric may fall more than 0.01 below its base G3 value. Apply
  the same limit against C3 for GPU SHC (original guessed margin). Require corrected FSC 0.143 within one
  shell of base G3 for S3, S4 and each matched state of S6 and S7 (original one-shell margin extended to S6 as a run default).
  Compare at the same box and sampling. The S6 base reached Nyquist, so FSC alone cannot judge the labels.

### Bgal reliability

The earlier final GPU runs at seeds 6 and 9 reached corrected shells 82 and 77. The CPU range was 88–90.
On the earlier base, seed 6 reached 81 once and 90 on repeat. A median test cannot establish the stall rate.

1. In Phase 0 run three fresh G3 and three fresh C3 solves **per seed** at 1 (control), 6 and 9. Repeat
   three times per seed on the selected layout in Phases 2 and 9. Rotate seed order across rounds, verify
   `SIMPLE_SEED` and the stored generator version and preserve every attempt. Count a matching scheduled
   run once toward both blocks. Only the first observation per distinct seed enters R9. Three is a diagnostic
   run budget, too small to estimate a population failure rate.
2. Use corrected FSC 0.143 below shell 88 as a diagnostic flag on S1 (historical CPU minimum). Record
   direct and corrected FSC, iterations, wall, flag count, range and worst shell by seed and route. Report
   total wall of all attempts divided by the number reaching at least 88, including time spent on failures.
   If none succeeds, report zero successes and total elapsed time. Report crashes or missing outputs as
   errors, never as ordinary low shells.
3. Save compact per-iteration records from the first stage for these seeds. Include sampled particle IDs,
   orientation and state assignments, angular changes, reconstruction statistics and FSC. Compare in
   particle order. For each flag compare the first same-seed successful repeat and C3 control where
   available. Locate the earliest differing stage and iteration and the first sustained resolution gap,
   inspecting stages 6–8 in particular. Report unavailable comparisons explicitly. Keep the corresponding
   project and half maps for diagnosis. Do not infer a cause from a different floating-point value alone.
4. Record the diagnosis before advancing. A flag alone is reported under R9. A demonstrated race, lost
   update, incorrect sample, stale buffer, failed numerical check or failed R9 verdict blocks acceptance.
   Fix and retest the affected phase or stop with evidence. Never replace a poor run by a better repeat.

## 7. Rules and stops

- Work only in the run's private copy. No commits, pushes, branch changes or concurrent edits to the same
  owners. Keep experiments in separate scratch copies of the current phase input, including earlier
  uncommitted changes. Transfer only the selected implementation. Keep logs and rejected diffs outside
  the checkout. Record available scratch space and check it before each block. Preserve the reference
  inputs and evidence. Never modify source datasets.
- No new parameter, vendor split, change to mlx-fortran, relaxed assertion or tolerance. Add a file row
  before an incidental fix within scope. A change to the scientific contract or an out-of-scope dependency
  requires a stop. Code comments cite no plan, decision or section.
- Run the static and fast gates, affected unit suites, key-off identity, memory and device checks after
  each applicable change. Exercise Release and Debug, the MLX-off build and the CUDA text checks with
  plants before closing. Show new checks failing on a planted defect or the unfixed case. Do not disable
  a failing guard. Record pre-existing failures separately and diagnose any new failure.
- Stop on missing required inputs or an unmeasurable scaling point after checking the production command,
  a changed dependency contract, failure of decision 5, or a design needing another project owner or
  changed search semantics. If decision 4 fails, withhold the new default and report the failed comparison.
  On a stop write the evidence, precise blocker, last passing phase and resume step. Never mark an
  unbuilt or untested phase complete.

## 8. Phases

### Phase 0. Establish the base and measure the search

Record both revisions, machine, build flags, libraries, load, available space and data paths. Check the
launch tree for competing changes and verify the fetched binding's submitting-thread and stream contracts
(`docs/reference/binding_contract.md`, `mlxf_guard_thread` and `mlxf_stream` in mlx-fortran).
Build Release and Debug, run the gates and keep the unchanged binaries. Validate the commands against the
UI and smoke-test data preparation, the S6 truth reader and diagnostic collection. Time unchanged G3 twice
at S1–S7 and run the key-off repeats. Apply the comparison scripts to unchanged runs first. Freeze the
first seed 1 run as the scientific comparison for each point. Keep timing repeats separate.

Add per-state byte counts and times for each transfer, the per-iteration table in
`scripts/tools/plot_refine3d_bench.py` and any missing diagnostic records. Validate instrumentation against
the unchanged base and use equivalent instrumentation in comparisons. Run the C3 and repeated bgal
blocks in section 6 with diagnostics enabled on this validated base.

At each classic SHC iteration read `frac` written by `assign_ori` for searched particles only.
Record median, 90th percentile, full scans and total references visited versus active
references available, by stage and state. Compare the counts with `nrefs_eval`. Measure scoring, shifts and
host walk separately. Distinguish classic SHC from the existing `prob_neigh` mode named `shc`.

Exit requires the S1–S7 table, frozen inputs and commands, noise estimates, CPU and GPU controls, bgal report,
SHC distributions, identity results, gates and paths to all evidence.

### Phase 1. Test multi-state scoring on the existing G3 layout

Use the same captured S6 particles, active states, reference order and previous scores for both prototypes.
Reuse the matching port and kernels where possible. In the dense version score all active references in a
batch. In the tiled version score successive pieces of each particle's original order and retire the particle
at the first improvement. Freeze tile size from the existing device budget before timing. Record scores
computed versus consumed, transfer bytes, wait and stage times. Run both through the two production SHC
stages and through S6 to the final labels.

Keep `srch_shc` responsible for the host walk. Preserve `prep4srch`, previous-reference placement, the active
state mask, first maximum angle, strict improvement over `prev_corr`, origin best for the shift map,
`nrefs_eval`, stored solutions and final in-plane search. Test ties, inactive states, no improvement,
improvement across a tile boundary and shifts. Identical score rows must give identical visited references,
winner and counts. Compare computed scores with the independent reference under the existing dense bounds.
Plant wrong order and early exit errors. If rounding changes a near tie, record the margins and apply
the end-to-end quality checks.

Exit requires the fixture and plants, G3 times and quality for each candidate, decision 10's verdict,
S1 and S2 controls and identity. Use the selected SHC implementation, including a host verdict, in **all**
Phase 2 arms. Keep the unchanged G3 binary for final comparisons.

### Phase 2. Compare one and three streams with one submitting thread

Prototype in `refine3D_inmem_strategy`. Keep one session, budget, cache limit and process peak interval.
Extend the matcher's asynchronous tile submission and collection. Bound queued work by the combined fit.
Partition host scratch and search order explicitly. The `s3D` singleton indexes by thread, so independent
teams must never reuse the same mutable slot or concurrently reinitialize the singleton.

For I3 save the original default stream, select a stream before constructing its graph, and make producer
completion explicit before a different stream consumes the result. A bare `mlx_synchronize()` waits only
on current defaults. Drain **every** used stream by handle and check status before reuse or release,
including error exits. Restore the original default before releasing handles and closing the session.
Prevent per-lane peak resets and cache clears. All MLX work stays on the initial thread.

Exercise one and three lanes, uneven and empty final batches, a forced small budget, failure after submission
and repeated jobs in one process. Compare each lane's outputs byte for byte against serial execution of
the same batches and order. Test restoration of defaults, active and cached bytes and the next CPU job.
Plant an omitted drain in the test double and a duplicate slot claim before dispatch.
Trace a representative dense iteration at S2 and S6 separately from timing.
Distinguish submission gaps, execution, queueing and readback where measurable. The matcher's
`add_wait` times selected blocking fetches. It cannot measure device utilization by itself.

Exit requires decision 5's stage table and verdict, lifetime and isolation checks, the selected route in the
tree, identity and the S1 reliability check. Do not carry two schedulers into Phase 3.

### Phase 3. Keep references on the card

Feed the model's polar references directly to matching. Under `cont_view` feed the view solver its reference
cube the same way (decision 13): today a pass reads the Cartesian references (`read_cart_refvols_view`), builds
`cftc_view` and `pcont`, and uploads the cube in `polarft_cont_calc%adopt_device` (8 × (lw+1)(2lw+1)² bytes for
each state and half, lw = padf × kmax + 1). List consumers outside the pass before removing any intermediate
file. Preserve required writes at project and stage boundaries.
Exit requires zero reference file reads and zero redundant reference uploads, polar and view, in a resident pass,
agreement of both against the file route, and section 5's runs.

### Phase 4. Keep reconstruction sums on the card

Reduce the teams' insertion sums in a defined order into finalize's input. Preserve even/odd separation.
Exit requires agreement against the reconstruction reference, no intermediate accumulator fetch or part
file on the resident path, intact G3 files and section 5's runs.

### Phase 5. Join the master's steps

Keep both halves' finalized vectors for the solve. Feed FSC, cFAR, mask correction, NU and the model from
the holder. Check each device with the master flow's references and planted failures.
Exit requires a before/after transfer ledger accounting for every remaining host fetch under decision 8,
the device checks and section 5's runs.

### Phase 6. Overlap successive states and move the envelope

Implement decisions 6, 8 and 9. Bound pending writes and keep immutable host copies until completion.
Join before any reader, stage close or error return. Keep the project owner responsible for project writes.
Exit requires S6 and S7 traces showing overlap, correct state and half ownership, checked envelope results,
a planted writer failure propagated at join and section 5's runs.

### Phase 7. Measure the fit at large boxes

Measure the isolated PCG peak and the combined loop peak separately at S3–S5. Test box 432 only after
admission. If refused, record the refusal and measure the largest admitted test box below it. Never bypass
a fit check. Exercise the fallback order with a planted small budget, under both GPU keys.
Exit requires decision 7's charge comparison and tests, S5 decisions in the log, and decision 4's timing
check across S1–S7 before any planner change.

### Phase 8. Select the layout in the planner

At the reviewed base `create_refine3D_strategy` picks distributed execution whenever `nparts` is present.
`apply_plan` runs later inside distributed initialization. Resolve the A0 strategy choice before committing
to that initialization. Reuse the planner's demand and fit calculation. Preserve the stage's single project
owner, the existing child layouts and the caller's key restoration. Use the validated one-process loop on
one card when it fits. Preserve the previous plan otherwise.
Exit requires tests for omitted, zero and positive `nparts`, fit, refusal, `mlx=no` and `auto`, and production
logs proving A0 selects the loop at S1 and S2, S6 follows its fit and G3 stays distributed.

### Phase 9. Verify and report

Run sections 5–7 on the exact final tree. Include `gpu_route` under `mlx=yes` and `auto`, the device lifetime
and resource plan suites, `master_step_reference` fixtures, `lib_polar_matching suite=fill_flow_matrix` and
the multi-state label checks. Compare the final planner and fixed layouts with their controls.
Exit requires `gpu_whole_run_flow_report.md` beside this note with verdicts, revisions, commands, before/after
stage tables, reliability evidence, rejected alternatives, deviations, changed files, log paths and remaining
risks. List native Blackwell validation separately for the maintainer under decision 2. CUDA text checks
alone cannot establish performance or correctness on NVIDIA.

### File table

Paths below are relative to `src/main/` unless they start with a repository-level folder.

| File | Work | Phases |
| --- | --- | --- |
| `scripts/tools/plot_refine3d_bench.py` | Scaling table and diagnostics | 0 |
| `strategies/parallelization/simple_refine3D_strategy.f90` | Records, scheduling, loop, writer and strategy selection | 0, 2, 3, 4, 5, 6, 8 |
| `strategies/parallelization/simple_master_gpu_pass.f90` | Devices and holder | 2, 3, 4, 5, 6, 7 |
| `strategies/parallelization/simple_rec3D_exec.f90` | Records, sums, finalize and overlap | 0, 4, 5, 6 |
| `strategies/search/simple_strategy3D_matcher.f90`, `simple_matcher_refvol_utils.f90`, `simple_matcher_gpu_pass.f90` | Pass routing, batches, references and sums | 0, 1, 2, 3, 4 |
| `strategies/search/simple_strategy3D_shc.f90`, `simple_strategy3D_srch.f90`, `simple_strategy3D_utils.f90`, `simple_strategy3D_alloc.f90` | Coverage, walk and host scratch | 0, 1, 2 |
| `pftc/simple_pftc_device.f90`, `pftc/mlx/simple_pftc_match_device_mlx.f90` | Scores, queue, references and accounting | 0, 1, 2, 3, 7 |
| `pftc/simple_polarft_cont_calc.f90`, `pftc/simple_pftc_view_device.f90`, `pftc/mlx/simple_pftc_view_device_mlx.f90`, `cftc/simple_cartft_calc.f90` | The view solver's reference cube | 3 |
| `pftc/mlx/` kernel texts | SHC scores only if needed | 1 |
| `volume/` | Records, sums, finalize, half maps, holder and peaks. Kernel edits only in Phase 5 | 0, 4, 5, 7 |
| `nu_filt/` | NU from the holder and envelope passes | 5, 6 |
| `mlx/simple_gpu_device.f90`, `mlx/simple_gpu_budget.f90`, `mlx/simple_gpu_traffic.f90` | Accounting, streams and budget | 0, 2, 7 |
| `resources/simple_refine3D_demand.f90`, `resources/simple_resource_plan.f90` | Demand and planning | 7, 8 |
| `commanders/simple/simple_commanders_refine3D.f90`, `solve/simple_solve3D_utils.f90` | Planner dispatch and child contract if needed | 8 |
| `scripts/mlx_cuda_text.py` | New kernels and plants | 1, 5, 6 |
| Adjacent testers, existing suite registrations and `scripts/checks/mlx_seam.py` | Tests and enforceable rules | each (the owning phase) |
| `AI_notes/policies/` | MLX backend, reconstruction, reprojection, NU, resources and project ownership contracts | each (the owning phase) |
| `docs/guides/project_workflows.md`, `docs/installation.md` | A0 behavior | 8 |
| `AI_notes/notes/planned/` | This note and its report | each (the report in 9) |

## Progress

Append one dated entry per phase with machine, revisions, changed paths, commands, exit evidence, log paths,
decisions and remaining issues. Mark a superseded result explicitly. Resume from the last verified exit.
