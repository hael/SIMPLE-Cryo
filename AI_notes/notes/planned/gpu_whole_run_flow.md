# GPU whole-run flow: G3 with the states assembled in parallel on the card

Planned 2026-12-20 for one unattended M5 Ultra run; redesigned 2026-12-21 after Phase 2 stopped at decision 5.
Phases 0 and 1 ran under the first design and stand (Progress). Phase 2 closes by taking in what makes G3 faster.
Phases 3 to 7 replace the first design's Phases 3 to 9, which did not run.

Base: SIMPLE `364446c39` and mlx-fortran `9089786`, as Phase 0 recorded them. The redesign was checked against the
run's copy after Phase 2, which holds Phase 1's dense `shc` route. Phase 1 measured the cost of scoring extra
references, Phase 2 the throughput of one submitting thread.

| Layout | Invocation and role |
| --- | --- |
| G3 | `nparts=3 ncunits=3 nthr=10 mlx=yes`, the layout this plan builds on |
| C3 | G3 with `mlx=no`, CPU quality reference |
| A0 | `nparts=0 mlx=yes` without `ncunits` or `nthr`, planner control |
| I1, I3 | Phase 2's one-process prototypes with one or three streams, excluded by decision 5 |

On the local queue G3's parts run on resident lanes (`simple_qsys_resident`): processes that live for the stage and
take one part a pass each. After the parts' pass the master assembles the states one after another
(`rec3D_master_exec`) and makes the next model with its devices (`master_gpu_pass`); it holds each state's trailing
chain in memory (`rec_trail_store`). A scaling point fixes the data, box and states (section 5).

## 1. Why

Phase 0 on the base (G3, seed 1, run 1, seconds an iteration at the point's largest box; Progress):

| Point | box, states | iteration | master's step | slowest part's reference preparation and partial reconstruction | table fill |
| --- | --- | ---: | ---: | ---: | ---: |
| S1 | 162, 1 | 2.33 | 1.67 | 0.33 | 0.12 |
| S3 | 256, 1 | 9.26 | 7.48 | 1.17 | 0.20 |
| S4 | 288, 1 | 26.4 | 18.0 | 4.37 | 1.56 |
| S5 | 364, 1 | 32.1 | 21.8 | 7.77 | 1.33 |
| S6 | 128, 3 | 13.3 | 1.84 | 0.72 | 8.85 |
| S7 | 160, 3 | 7.45 | 2.06 | 0.96 | 1.83 |

- *Box.* At one state the master's step is most of an iteration and grows with the box's cube. At box 364 it is
  assembly 15.5 s (NU 6.3, of it the envelope 4.0; solves, FSC and maps 7.6) and model 7.0 (its projection 5.5). Its
  recorded crossings take 2.6 of those 21.8 s; the rest is host work between them. The gain at large boxes comes from
  moving that work onto the card, not from removing copies.
- *States.* The master assembles the states one after another, each at about the single-state cost, while the parts
  run three at once. Phase 2 showed that the card serves three processes' queues about a third faster than one
  process's (S6, dense: 6.6 s a part beside the two others, 8.7 s alone) and that one process is 10 to 42 % slower
  than G3 at 12 of 13 S2 and S6 stages. So the parts stay as they are, and the states' assemblies run in parallel on
  the card, each in a lane of its own.
- *Memory.* The PCG on the card needs 128 bytes a voxel of the twice padded box (`REC_FFT_PEAK_BYTES`), 1 KB a
  voxel of the particles' box: 2.1 GB a state at box 128, 17 GB at 256, 49 GB at 364. Three states at box 256 need
  51 GB at once; the M5's 77.8 GiB holds that, a 32 GB card does not. The states that share the card at once are
  those that fit (decision 7).

## 2. Contract

- With `mlx=no` keep the base's one-thread outputs and make no MLX calls. Only a positive `nparts` fixes
  distributed execution and its files. Preserve all externally required outputs on every route.
- Keep one implementation for Metal and CUDA. When residency does not fit, use the existing stepwise route.
  A step that itself cannot fit runs on the host under `auto` and stops under `yes`. Preserve previously feasible jobs.
- Keep the stage's single project owner, the master, and its required write points. Lanes, whether they run a part
  or a state's assembly, and background writers have no project write access. Follow the
  [layering policy](../../policies/layering_and_project_ownership_policy.md).
- Only the program's initial thread calls mlx-fortran, including queries and live handle assignment, destruction
  and finalization. It is thread zero at **every** enclosing OpenMP level. Host work passes plain data or slot
  indices. No live handles in tasks, private copies or writer queues. Keep the library guard enabled.
- Keep the master GPU flow's R9 median rule. Record bgal reliability separately under section 6.

## 3. Decisions and rulings

1. (2026-12-20, Hans) The plan "carefully considers scaling in terms of (1) number of states (2) size of the
   molecule", and "getting one continuous flow on the GPU" is the goal even where single steps gain little.
2. (2026-12-19, Hans) "We will not optimize Nvidia vs. M5 separately." Tuned on the M5; Blackwell is the
   maintainer's check after the run.
3. (2026-12-19, Hans) The model reaches the search on the card inside one process. Withdrawn 2026-12-21 by
   decision 14: the parts read the model from files.
4. (2026-12-20, Hans; revised 2026-12-21; revised again 2026-12-21 by ruling R13, Hans: "Put them back") The loop
   is judged as one step: the moved steps stay because they make the loop faster at every single-state point (S1 to
   S5) and no scaling point is slower beyond its noise. The loop's fall at the largest box measured is reported
   against the 30 % of the repository's rule for a second code path, and is no longer a condition: it was 13.3 % at
   box 364 (Progress, Phase 6), and that withholds nothing. The loop is the slowest part's reference
   preparation and partial reconstruction plus the assembly and model: the master's at one state, the slowest
   lane's at several. A step is not judged alone; the state split is judged by decision 15.
5. (2026-12-20, revised) One process (I1 or I3) replaces G3 if it is within 5 % of G3 at each S2 and S6 stage.
   Failed 2026-12-21: 10 to 42 % slower at 12 of 13 stages (Progress, Phase 2). G3 stays (decision 14).
6. (2026-12-20, Hans) States go through the loop one at a time, the host's steps of state s beside the card's
   work on state s+1. Replaced 2026-12-21 by decision 15; it holds inside a lane that assembles more than one state.
7. (2026-12-20, Hans; revised 2026-12-21) Above the fit, a state's assembly keeps on the card what fits, in this
   order: the solve, the NU bank, the model's cube. When the states' assemblies do not fit on the card together,
   they take it in turn before any step moves to the stepwise route. Phase 6 measures the PCG device's real peak at
   boxes 256 to 432 against the 128-byte allowance; a measured peak below it corrects the allowance in the same
   change, with its test.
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
    dense in a tie within noise. If neither qualifies, record why and continue with host SHC. Delivered
    2026-12-21: dense (Progress, Phase 1).
11. (2026-12-20, revised) Use the master flow's R10 single seed 1 screening runs between decisions. Repeat the
    comparisons that select an implementation, the unchanged controls and the reliability runs as specified
    below. Run the final quality block once.
12. (2026-12-20, revised) Track repeated bgal outcomes at fixed seeds 1, 6 and 9 alongside R9. Report the
    lower tail and time to a satisfactory solution. Preserve failures and investigate a divergence before
    attributing it to scheduling. No change to R9 or to scientific convergence criteria.
13. (2026-12-20, Hans) The continuous view solver's reference cube stays on the card. Withdrawn 2026-12-21 with the
    first design's Phase 3 (decision 14); section 4.
14. (2026-12-21, Hans: "We can also give up on the whole shared-memory idea of the assembly and distribute it from
    the start") G3 stays. The one-process route and the shared-memory assembly are given up, and so are the first
    design's Phases 3, 4 and 8: the parts read the model from files and write their sums to files as today, and
    `nparts=0`'s planner keeps its choice of layout. Phase 2 takes in only what makes G3 faster.
15. (2026-12-21, Hans: "Split by state"; "Running each state in parallel on the card makes the most sense") After
    the parts' pass each state's assembly and model run in a resident lane, all states at once on the card: the
    state's sums from every part's file, finalize, the solves, half maps, FSC, cFAR, mask correction, NU and the
    state's model. State s goes to lane ((s − 1) mod nlanes) + 1 every iteration, so the lane keeps the state's
    trailing chain and devices between iterations as the master does today. With more states than lanes a lane
    takes its states one after another (decision 6). The split stays if the loop at S6 and S7 falls beyond noise
    and no point is more than 5 % slower.
16. (2026-12-21) The master stays the project's one owner. A lane that assembles a state reads the part files and the
    project, writes the state's files and a record of what it made (populations, resolution, FSC, file names), and
    the master reads the records and writes the project once per iteration, as it does with the parts. Every file
    the master or the next pass reads is complete before the lane reports DONE. The parts' sums are added in the
    order the master adds them today, so under `mlx=no` the split is byte-identical to the master's assembly.

Defaults taken without a question:

- A single-state run, and a run whose parts are not on resident lanes (a cluster queue, `script=yes`), assemble in
  the master as today: one routine, called by the master or by a lane. A lane's team is a third of the master's
  cores in G3 (10 of 30), and a single state has nothing to run beside it.
- A lane assembles with the part's team (`nthr`); the master waits while the lanes assemble.
- The states are dealt to the lanes in turn and the dealing is fixed for the stage.

Run defaults for review include the equal 30-thread budget, the simpler implementation on a timing tie,
the SHC timing scope, repeat counts and diagnostic threshold in section 6. These are experimental choices for the M5.

## 4. Not in this plan

- The card's kernels and their tuning, the table fill's included: it paces the three-state set and earns its own plan
  once the loop stands. Vendor-specific variants.
- The 2D programs; the stream; SINGLE; layouts across nodes.
- Device memory shared across processes; kernels loaded at the start (each process builds a kernel once, under 1 %
  of a run, and the build is cached on disk).
- One process for a whole iteration (Phase 2's I1 and I3), and the search's references kept on the card across
  iterations, the view solver's cube included (the first design's Phases 3 and 4, decision 13): the parts read the
  model from files.
- One state's halves split across lanes. Each half's finalize and solve are independent and the FSC joins them; a
  follow-up if the single-state assembly stays the limit.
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

Use the [master flow's section 5](../completed/master_gpu_flow.md) for input preparation, seed checks and layouts.
S1 and S2 use `pgrp=d2 pgrp_start=c1 automsk=nu envfsc=yes memreport=yes`. Use fresh project copies.
Phase 0 froze one solved S1 input for S3 and created S5 from the same source; it ran S5 at box 364 because the base
refuses 384 under `mlx=yes`, and S7 at boxes 88 and 160 because its schedule never reaches 256 (Progress). Verify
the actual working box, states, iterations and route from the records. Set `autoscale=no` and `maxits=10` at S3 and
S4, `autoscale=no maxits=5` at S5. At S7, `refine3D_states` owns the frequency schedule and ignores `autoscale`.
Compare the same scheduled stages and label each by its actual working box. Do not change the schedule to force it.

| Phase | Change | Required runs in addition to the common gates |
| --- | --- | --- |
| 0 | Unchanged base, then identical instrumentation (done) | G3 S1–S7, C3 controls, key-off repeats and reliability baseline |
| 1 | SHC scores may round differently (done) | G3 S6 with host, dense and tiled SHC, S1 and S2 controls |
| 2 | Rows submitted ahead (scheduling) and the dense draw on the team (identical: the draw is keyed) | G3 S2 and S6 against Phase 1's end, key-off identity |
| 3 | The states' assemblies in lanes: identical | Multi-state key-off identity against the master's assembly, G3 S6 and S7, S1 and S2 controls |
| 4 | A state's chain on the card: rounding changes | G3 S1, S3, S5 and S6 |
| 5 | The envelope on the card and the host's writes beside it: rounding changes in the envelope | G3 S1, S5, S6 and S7 |
| 6 | Resource accounting, admission and fallback | G3 S1–S7, fit and refusal cases, A0 S1, S2 and S6 |
| 7 | Verification | Final G3 S1–S7 against base G3, C3 and A0 controls, section 6 |

## 6. Acceptance

### Timing and memory

- Use Release on an idle machine (master flow's one-minute load limit of 3). Log load, seed, command,
  route, actual team sizes and stage iteration counts. Keep profiling runs separate. Record full wall time
  and stage wall divided by completed iterations. Compare matching stages with the same workload. Record
  early convergence separately and never substitute missing stages or zero iterations.
- For the speed decisions in Phases 1 to 7 use two interleaved runs per arm, reversing order on the
  second pass. Use medians. For each metric take the absolute difference of the two unchanged runs divided
  by their mean as the noise estimate. If a decision is within that distance of a limit, run one more
  interleaved round and use all three observations per arm. No further retries. Report uncertainty even on
  a pass. These repeat counts are run defaults. Use archived runs only for context.
- Phase 1 divides the sum of the two stage walls by their combined iteration count. Decisions 4, 10 and 15 use
  percentage reduction in time, relative to the stated baseline. Freeze the baseline and calculations before timing
  candidates.
- For decisions 4 and 15 measure elapsed time on the critical path for the assembly and model (the master's, or the
  slowest lane's from the first JOB to the last DONE), reference preparation and partial reconstruction, counting
  overlaps once and using the slowest part on G3. Keep table fill and SHC outside this subtotal. Report the
  reduction at S5 against 30 % and require that no S1–S7 point's total time per iteration is slower beyond its noise
  (ruling R13; before it: over 30 % at S5 and at most 5 % slower at each point). Report stage breakdowns
  and whole runs beside it. Also report final G3 against base G3 at S1, S2 and S6 to separate the SHC change from
  the assembly's.
- Record resident, active, cached and peak bytes and each fit decision. Check simultaneous live allocations
  against the process budget and the card, including the lanes that assemble at once, state holders and host
  copies. Verify each peak against its charge and log each fallback. A missing counter is missing evidence.

### Identity and quality

- Follow the [master flow's section 6](../completed/master_gpu_flow.md) for identity payloads, device references, plants
  and R9. Run `simulated_workflow suite=6vxx` and streptavidin `solve3D` with `mlx=no`, one thread per
  process and one BLAS thread, both without `nparts` and at `nparts=2`. Phase 0 ran each twice on the unchanged
  base and froze the payloads and exclusions. Compare byte for byte after each production change. From Phase 3 add a
  multi-state case at `nparts=2` on resident lanes, so that the states' lanes run. Document internal files removed
  on the GPU route separately.
- Phase 0 froze C3 reference blocks for S1 seeds 1–10, S2 seeds 1, 1, 2, 3 and S6 seed 1. In Phase 7 judge the
  final G3 on the same seeds. Apply R9 to S1 only, including its conditional extension to 20 distinct seeds on
  both routes. Report S2's corrected and direct FSC and poor runs. Check the actual route for every stage. Seed 1
  controls at S1, S2 and S6 cannot replace this block.
- For S6 report each state's corrected FSC, accuracy and adjusted Rand index (ARI) against the same truth.
  Require all three states. Neither label metric may fall more than 0.01 below its base G3 value. Apply
  the same limit against C3 for GPU SHC (original guessed margin). Require corrected FSC 0.143 within one
  shell of base G3 for S3, S4 and each matched state of S6 and S7 (original one-shell margin extended to S6 as a run default).
  Compare at the same box and sampling. The S6 base reached Nyquist, so FSC alone cannot judge the labels.
  Report the lower tail of S6's labels (Phase 1 had one dense run at 0.8387 / 0.6392).

### Bgal reliability

The earlier final GPU runs at seeds 6 and 9 reached corrected shells 82 and 77. The CPU range was 88–90.
On the earlier base, seed 6 reached 81 once and 90 on repeat. A median test cannot establish the stall rate.
Phase 0 found one flag in three at seed 6 on each route (GPU 83, CPU-only 85) and none at seeds 1 and 9.

1. Phase 0 ran three fresh G3 and three fresh C3 solves **per seed** at 1 (control), 6 and 9. Repeat three times
   per seed on the final tree in Phase 7. Rotate seed order across rounds, verify `SIMPLE_SEED` and the stored
   generator version and preserve every attempt. Count a matching scheduled run once toward both blocks. Only the
   first observation per distinct seed enters R9. Three is a diagnostic run budget, too small to estimate a
   population failure rate.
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
  a changed dependency contract, a design needing another project owner or a lane that writes the project, or
  changed search semantics. If decision 15 fails, keep the master's assembly and continue with Phase 4 in it. Decision
  4's comparison is reported and withholds nothing (ruling R13).
  On a stop write the evidence, precise blocker, last passing phase and resume step. Never mark an
  unbuilt or untested phase complete.

## 8. Phases

### Phase 0. Establish the base and measure the search

Done 2026-12-20 (Progress).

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

Done 2026-12-21: dense (Progress).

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
S1 and S2 controls and identity. Keep the unchanged G3 binary for final comparisons.

### Phase 2. Compare one process with G3, then take in what makes G3 faster

The comparison ran on 2026-12-21 and stopped at decision 5 (Progress). On resume, close the phase. Of the prototype
(`scratch/keep/src_p2`), take into the tree what is faster beyond noise on G3: the `shc` rows submitted three tiles
ahead on one stream, and the dense table's per-row draw on the team with the commit in particle order. Time each on
G3 at S2 and S6 against Phase 1's end. Leave the streams, the scan's environment knobs and the master's pass in the
shared-memory strategy.

Exit requires the G3 timings and their verdicts, the fast gate, the device result tests, key-off identity, and
`rg` showing none of the left parts in the tree.

### Phase 3. Assemble the states in parallel lanes

First record in Progress which steps of `rec3D_master_exec` and of the model read or write across states (empty
states, populations, the NU matching low-pass handoff, displays, the trailing chain's end) and which project fields
the master's step writes. A step that needs all states at once stays in the master, after the lanes return.

Make one state's assembly and model a strategy routine on the caller's `(params, build)` with a `run_<x>(cline)`
entry, cut from `rec3D_master_exec` and the model's code in `simple_refine3D_strategy.f90`. The master calls it at one
state and off resident lanes; a lane runs it for its states (decisions 15 and 16). Send the lanes their states as
JOB frames after the parts' pass (`schedule_resident`) with existing keys: no new parameter. A lane holds its
states' trailing chains and devices between iterations and writes the chains at the stage's end, as the master's
store does. A lane's failure fails the iteration as a part's does.

Exit requires: the multi-state key-off case byte-identical to the master's assembly in every scientific payload,
and the identity suites; under `mlx=yes`, S6 and S7 records equal to the master's assembly within the route's own
repeat spread; a planted wrong dealing of states and a lane killed during its assembly both caught; decision 15's
timing at S6 and S7; S1 and S2 unchanged against Phase 2's end.

### Phase 4. Keep a state's chain on the card

Wherever a state is assembled (a lane, or the master at one state), keep both halves' finalized vectors on the card
for the solve, and feed FSC, cFAR, mask correction, NU and the model from the holder. The host gets what it must
decide or write (decision 8). Check each device with the master flow's references and planted failures.
Exit requires a before/after transfer ledger accounting for every remaining host fetch under decision 8, the device
checks and section 5's runs.

### Phase 5. Move the envelope and the host's writes beside the card

Implement decisions 8 and 9 inside a state's assembly: the NU envelope's voxel passes on the card; the host's steps
on copies fetched once; writes that no step of the next iteration reads to a bounded writer thread. Keep immutable
host copies until completion. Join before any reader, before a lane reports DONE for a file the master reads, at the
stage's close and on every error return. Keep the project owner responsible for project writes.
Exit requires S1 and S5 traces with the envelope on the card and its results checked against the host's, S6 and S7
traces showing the states' lanes at once with correct state and half ownership, a planted writer failure propagated
at the join, and section 5's runs.

### Phase 6. Measure the fit at large boxes and with the states at once

Measure the isolated PCG peak and a state's whole assembly peak at S3–S5, and the card's peak with the states' lanes
at once at S6 and S7. Test box 432 only after admission. If refused, record the refusal and measure the largest
admitted test box below it. Add a state's assembly to a lane's demand, so that `nparts=0` and the lanes' admission
count it; when the states do not fit at once they take the card in turn (decision 7). Never bypass a fit check.
Exercise the fallback order with a planted small budget, under both GPU keys.
Exit requires decision 7's charge comparison and tests, S5 decisions in the log, A0 logs at S1, S2 and S6 showing
the plan with the assembly counted, and decision 4's timing check across S1–S7.

### Phase 7. Verify and report

Run sections 5–7 on the exact final tree. Include `gpu_route` under `mlx=yes` and `auto`, the device lifetime
and resource plan suites, `master_step_reference` fixtures, `lib_polar_matching suite=fill_flow_matrix` and
the multi-state label checks. Compare the final G3 and A0 with their controls.
Exit requires `gpu_whole_run_flow_report.md` beside this note with verdicts, revisions, commands, before/after
stage tables, reliability evidence, rejected alternatives (Phase 2's I1 and I3 among them), deviations, changed
files, log paths and remaining risks. List native Blackwell validation separately for the maintainer under
decision 2. CUDA text checks alone cannot establish performance or correctness on NVIDIA.

### File table

Paths below are relative to `src/main/` unless they start with a repository-level folder.

| File | Work | Phases |
| --- | --- | --- |
| `scripts/tools/plot_refine3d_bench.py` | Scaling table and diagnostics, the lanes' assembly records | 0, 3, 5 |
| `strategies/parallelization/simple_refine3D_strategy.f90` | Records, scheduling, the states' lanes, the model and the writer | 0, 2, 3, 4, 5, 6 |
| `strategies/parallelization/simple_master_gpu_pass.f90` | Devices and holder | 2, 3, 4, 5, 6 |
| `strategies/parallelization/simple_rec3D_exec.f90` | Records, a state's assembly, finalize | 0, 3, 4, 5 |
| `strategies/search/simple_strategy3D_matcher.f90`, `simple_matcher_refvol_utils.f90`, `simple_matcher_gpu_pass.f90` | Pass routing and batches | 0, 1, 2 |
| `strategies/search/simple_strategy3D_shc.f90`, `simple_strategy3D_srch.f90`, `simple_strategy3D_utils.f90`, `simple_strategy3D_alloc.f90` | Coverage, walk and host scratch | 0, 1, 2 |
| `strategies/search/probabilistic/simple_eul_prob_tab.f90` | The dense table's per-row draw on the team | 2 |
| `pftc/simple_pftc_device.f90`, `pftc/mlx/simple_pftc_match_device_mlx.f90` | Scores, queue and accounting | 0, 1, 2, 6 |
| `pftc/mlx/` kernel texts | SHC scores only if needed | 1 |
| `volume/` | Records, a state's assembly, finalize, half maps, holder and peaks. Kernel edits only in Phase 4 | 0, 3, 4, 6 |
| `nu_filt/` | NU from the holder and envelope passes | 4, 5 |
| `mlx/simple_gpu_device.f90`, `mlx/simple_gpu_budget.f90`, `mlx/simple_gpu_traffic.f90` | Accounting, streams and budget | 0, 2, 6 |
| `resources/simple_refine3D_demand.f90`, `resources/simple_resource_plan.f90` | A lane's demand with its states' assembly | 6 |
| `src/utils/qsys/simple_qsys_env.f90`, `src/utils/qsys/simple_qsys_ctrl.f90`, `src/utils/qsys/simple_qsys_resident.f90` | Sending the lanes their states | 3 |
| `commanders/simple/simple_commanders_refine3D.f90`, `solve/simple_solve3D_utils.f90` | A state's assembly on a lane; child contract if needed | 3 |
| `ui/`, `exec/` | A private program for a state's assembly, if the worker's cannot take it | 3 |
| `scripts/mlx_cuda_text.py` | New kernels and plants | 1, 4, 5 |
| `nu_filt/mlx/simple_nu_filter_device_mlx.f90`, `image/mlx/simple_projector_device_mlx.f90` | The seconds of the filter's and the projector's crossings on the pass's record (added in Phase 0, ruling R4) | 0 |
| `strategies/search/simple_strategy3D_greedy.f90`, `pftc/simple_polarft_match.f90` | The scans of the classic climb's greedy particles read the batch's rows; a tile's terms without keyed variates need no scope (added in Phase 1, ruling R4) | 1 |
| `strategies/search/simple_strategy3D_inplane_tester.f90`, `pftc/simple_polarft_mlx_tester.f90`, `commanders/test/simple_test_pftc_match_fixture.f90` | The tester of the search (the climb on a batch's rows, the rows through the pass); the dense rows' bound it holds them to, exported; the port's host stand-in on a table of some of the calculator's states (added in Phase 1, ruling R4) | 1 |
| `strategies/search/simple_matcher_refvol_utils.f90` | The reader of the model's header exported: a lane takes the iteration's band from it for its state's assembly (added in Phase 3, ruling R4) | 3 |
| `commanders/test/simple_commanders_test_class.f90` | The suite table's row of the tester of a state's assembly record (added in Phase 3, ruling R4) | 3 |
| `src/defs/simple_refine3D_fnames.f90`, `src/defs/simple_defs_qsys.f90` | The name of the record a lane leaves for an assembled state, beside the other refine3D file names; the log of a state's JOB beside the parts' (added in Phase 3, ruling R4) | 3 |
| `image/simple_image_msk.f90`, `image/simple_image_bin.f90`, `image/simple_image_msk_tester.f90` | The envelope's field, its kept components and its passes (holes, growth, edge) as separate steps of the mask, and the edge's weights from one owner, so that the filter's device can take the passes (added in Phase 5, ruling R4) | 5 |
| `volume/simple_nu_state_filter.f90`, `volume/simple_nu_state_filter_tester.f90`, `volume/simple_reconstructor_tester.f90` | The envelope's passes handed to the filter's device, and their test beside the PCG device's (added in Phase 5, ruling R4) | 5 |
| `src/fileio/simple_imgfile.f90`, `image/simple_image.f90`, `image/simple_image_io.f90` | A volume's MRC file opened with the voxels' transfer and the header's statistics left to the caller, which the writer's thread does (added in Phase 5, ruling R4) | 5 |
| `volume/simple_volume_writer.f90`, `volume/simple_volume_writer_tester.f90`, `volume/simple_vol_pproc_policy.f90`, `strategies/parallelization/simple_postprocess_strategy.f90` | The writer of volumes beside the assembly's work and its tester; the display's volume handed to it (added in Phase 5, ruling R4) | 5 |
| `commanders/test/simple_commanders_test_class.f90`, `ui/simple_test/simple_test_ui_class.f90` | The suite table's row of the writer's tester (added in Phase 5, ruling R4) | 5 |
| `src/utils/qsys/simple_qsys_ctrl.f90`, `src/utils/qsys/simple_qsys_env.f90`, `src/utils/qsys/simple_qsys_resident_tester.f90`, `src/utils/qsys/simple_qsys_ctrl_tester.f90`, `src/defs/simple_defs_qsys.f90` | The dealt jobs' lanes taking their turn: at most a given number at once, each job still on its own lane; a dealt job's log named for its kind (added in Phase 6, ruling R4) | 6 |
| `src/defs/simple_defs_volume.f90`, `resources/simple_resource_records.f90`, `commanders/test/simple_gpu_lifetime_tester.f90`, `strategies/parallelization/simple_rec3D_service_tester.f90` | The PCG device's allowance per padded voxel, corrected from the measured peaks (decision 7), with the cache test that pins its bytes; the record of a state's assembly on a lane, in a file a state; the pass's test of a planted small share under both GPU keys (added in Phase 6, ruling R4) | 6 |
| `image/simple_projector_device.f90` | The cubes alive at once in a model cube's build, corrected from the measured peak that the master's record of an iteration the lanes assembled shows (added in Phase 6, ruling R4) | 6 |
| Adjacent testers, existing suite registrations and `scripts/checks/mlx_seam.py` | Tests and enforceable rules | each (the owning phase) |
| `AI_notes/policies/` | MLX backend, reconstruction, reprojection, NU, resources and project ownership contracts | each (the owning phase) |
| `docs/guides/project_workflows.md`, `docs/installation.md` | What a layout's lanes run, where a page describes it | 6 |
| `AI_notes/notes/planned/` | This note and its report | each (the report in 7) |
| `AI_notes/notes/README.md` | The index row of this note: its report and where the run stands (added in Phase 7, ruling R4) | 7 |

## Progress

Append one dated entry per phase with machine, revisions, changed paths, commands, exit evidence, log paths,
decisions and remaining issues. Mark a superseded result explicitly. Resume from the last verified exit.

### Phase 0, the base and the measured search (2026-12-20, M5 Ultra, run `gpu_whole_run_flow`)

**In short.** The base builds, passes its gates but the known plot checks of `lib_reconstruction`, and equals itself
on the three key-off identity cases; the instrumented tree equals the base on all three. The loop this plan moves is
most of an iteration at every single-state point: 86 % at beta-galactosidase's box 162, 93 % at box 256, 84 % at
FlhB's box 288 and 92 % at box 364, where the master's step alone is 21 s of a 31 s iteration. At three states it is
19 % (S6, where the card's table fill is 8.9 of 13.3 s) and 41 % (S7). Ruling R9 flags no loss on the base (GPU median
90 against 90). Beta-galactosidase stalls at seed 6 on both routes, once in three runs each (GPU 83, CPU-only 85),
and both routes lag at that seed from stage 3; same-seed repeats are identical in every recorded number through
stage 4 on both routes and first differ at the map symmetrization that follows it. Classic `shc` visits 31 % of the
available references in its first stage and 77 % in its second, where two climbs in three find no improvement;
scoring is 80 to 90 % of the walk and the shift searches take nothing there. Two premises changed the points: box
384 is refused under `mlx=yes` by the insertion's work share (S5 is box 364), and `refine3D_states` does not reach
box 256 on TRPV1 (S7 runs at 88 and 160).

**Base and machine.** SIMPLE `364446c39` (the copy's HEAD, tree clean at launch: no launch differences; the plan
was reviewed against `5c590164d`). mlx-fortran `908978606b553eaf6f211c47214a99641f7f9bed` (export of
`~/src/SIMPLE/.deps/mlx/src`, clean, in `scratch/keep/src_mlxf`; every MLX build names it). Homebrew `mlx 0.32.4`,
`mlx-c 0.8.0`; GNU Fortran 16.2.0, Apple clang 21.0.0, CMake 4.5.1; macOS 27.2.1; Apple M5 Ultra, 30 cores (10 Super,
20 Performance), 96 GiB. `info_machine` of the base: GPU usable, custom kernels included, largest buffer 58.3 GiB,
recommended working set 77.8 GiB, memory shared with the host. Flags `-DCMAKE_BUILD_TYPE=Release|Debug -DBUILD_TESTS=ON
-DNICE=OFF -DUSE_ARCHOPT=ON -DFORTLS=OFF [-DUSE_MLX=OFF | -DSIMPLE_MLXF_SOURCE_DIR=<keep/src_mlxf>]`, `make -j24`.
Free disk 92 GB at the start (the hook's floor is 40 GB: about 50 GB of room; every run is cleaned when its row is
written). All paths below are under `/Users/hael/agent_runs/gpu_whole_run_flow/scratch/keep`.

**Rulings applied (first use).** R1: `host_probe` printed `drivers=gpu_whole_run_flow` alone before the first build
and before every run (`tools/r1_check.sh` in each runner); `~/src/SIMPLE` and its build trees were not used. R2: no
pin, the base is the copy's HEAD. R3: every comparison ran frozen installs built from the one mlx-fortran copy
(`frozen/base_gpu`, `base_dbg`, `base_cpu`; `frozen/p0_inst`, `p0_inst2` the instrumented tree; each with
`commits.txt`). R4: one file-table row added (below). R5: no script or code of the repository sets an MLX or OpenMP
variable; every run started with `env -u MLX_ENABLE_TF32 -u MallocNanoZone` (the identity runs alone set
`OMP_NUM_THREADS=1`, `OPENBLAS_NUM_THREADS=1` and `VECLIB_MAXIMUM_THREADS=1`, in the run's own script). R9: applied to
S1 below. R10: the first look was one seed 1 run a judged set and layout; quality runs started without waiting for a
quiet machine, one at a time.

**Premises re-read on this base, where they differ** (`premises_phase0.md` has every item with its source lines).
- Section 1's crossings all hold as written. The fit differs: `rec_device_fit` tests the 128-byte peak plus the
  resident vectors (about 136 bytes a padded voxel) against the device less 4 GiB, so the M5 fits the PCG to about
  box 417, not 430, and box 432 is refused.
- A second limit the plan does not name binds first: the insertion device's lattice (`rec_insert_fit`, about 80
  bytes a voxel of the particles' box) must fit a part's *work share*, which `gpu_budget` caps at 4 GiB whatever the
  layout. At box 384 the lattice needs 4.51 GB: under `mlx=yes` the run stops in its start-up reconstruction (S5
  below). Boxes up to about 377 fit.
- Decision 6's holder is not in the code (`master_gpu_pass` holds the PCG's, the projector's and the filter's
  devices only); 8 bytes a voxel a state is arithmetic. The search references' bytes are
  `pftc_match_resident_bytes` = 16 r (pftsz nk + ne + 9 nk + eh), r = nspace × nstates rounded up to 32.
- Decision 13's names hold. The cube's size has no size function (inline in the view device's `check_refs`), and
  `gpu_part_device` charges nothing for it. `solve3D` turns `cont_view=lm` on from stage 6; a multi-state `solve3D`
  ends at stage 5, so S6 does not exercise the view cube; `refine3D_states` defaults `cont_view=lm`, so S7 does,
  with three states.
- The file table's files all exist. Owners the later phases touch that it lacks:
  `strategies/search/simple_matcher_gpu_ptcls.f90` (the accumulator fetch, Phase 4) and
  `pftc/simple_polarft_match.f90` (the reference upload, Phase 3). The asynchronous tile submission and `add_wait`
  live in the match device (`pftc/mlx/simple_pftc_match_device_mlx.f90`) and `gpu_traffic`, not in the matcher.
- `refine3D_inmem_strategy` has no pass: it opens three sessions an iteration (`open_model_projector`, the
  matcher's pass, the PCG's own session) and writes and re-reads the model files and the raw accumulators. Phase 2's
  "one session, budget" needs an owner there.
- mlx-fortran (read in source): the guard `mlxf_guard_thread` stops any call whose OpenMP ancestry is not thread 0
  at every level, live-handle assignment, kill and finalization included; it exists with `USE_OPENMP` (on), with no
  switch. Streams: `mlx_new_stream`, `mlx_default_stream`, `mlx_set_default_stream`, `mlx_synchronize(stream)`; a
  bare `mlx_synchronize()` waits on the current defaults only; an operation's stream is fixed when its node is
  built; `mlx_reset_peak_memory` and `mlx_clear_cache` take no stream. One thread switching among three streams
  needs no library change. Not documented: per-stream error state, consuming on one GPU stream what another
  produced, whether streams on one device overlap. SIMPLE uses no stream today.
- `frac` is written by `assign_ori` in `simple_strategy3D_utils.f90`. In `refine=shc` a particle searched by the
  greedy strategy (a first search, a particle on the shift disk, or one in `GREEDY_FREQ`) counts every reference of
  every state, so its `frac` can exceed 100 while a state is empty. Multi-state searches make no first shift search
  (`l_sh_first` needs one state).

**Decisions taken and deviations.**
1. *S5 is box 364, not 384.* The base's production command at box 384 (`refine3D_auto ... nparts=3 ncunits=3
   nthr=10 mlx=yes`) stops: "the insertion's device refused an accumulation: the insertion (a part's reconstruction)
   needs 4513324032 bytes of lattice against a work share of 4294967296" (`runs/p0_s5_box384_refusal/`). Taken as the
   plan's own rule for a refusal (Phase 7: record it and measure the largest admitted box below): the largest of
   SIMPLE's own box sizes the route admits, 364 (`simple_magic_boxes`: ..., 352, 364, 384). The stack is the
   particles' padded in real space with `prg=scale stk= smpd=1.275 clip=364`; the project is `import_particles` with
   the solved S1 records and `prg=selection` with its states, so the same 2,756 particles are active as in S3. Its
   final mask-corrected FSC is not meaningful (the zero frame meets the final's mask: shell 22); its iterations'
   direct FSC is 3.84 to 3.97 Å. Timing only, as the plan has it. Decision 4's "largest box measured" is 364.
2. *S7's start map was regenerated.* `~/data2/trpv1_c2/5_solve3D/trpv1_c2.simple` names `recvol_state01.mrc` and
   `fsc_state01.bin`, which are not on this machine, and `refine3D_states`' flex_pca start stops without the
   consensus map. The stack path alone was remapped and the map made from the project's own poses (`reconstruct3D
   pgrp=c2 mskdiam=175`, 3.99 Å, 35,504 particles; `inputs/s7_rec`). `refine3D_states` runs three iterations at box
   88 and three at 160 (`lpstart=10`, `lpstop=6` by default): the schedule does not reach 256, so full-box
   multi-state timing is unmeasured, as section 5 provides. Most of its 445 s wall is flex_pca's state
   initialization and the finals, outside the loop.
3. *S3 and S5 run the 2,756 particles `solve3D` left active* (it leaves the particles it did not search at state 0),
   not 5,513.
4. *A ten-seed G3 block of S1 was run on the base as well* (seeds 2 to 10 once beside the reliability seeds): ruling
   R9's point 4 needs the base's own verdict.
5. *Diagnostics are switched by the existing key `print_states=yes`*, which now also writes the iteration's pose
   record (`poses_iter<NNN>.bin`). No new key. Every run of the C3, ten-seed and reliability blocks has it.
6. *Where the per-state split is recorded.* The assembly's crossings are recorded by state and step. The model's and
   the parts' are recorded as totals with the number of states: their bytes are the same for every state by
   construction (one cube and one bank a state and half; one lattice a state and half).
7. *The per-call scoring time inside the SHC walk is an instrument* (`src_shc.patch`, install `frozen/p0_shc`), not
   in the diff; the diff holds the counts and the climbs' seconds by step.
8. *The quality blocks ran on the instrumented tree* (`p0_inst2`), as section 8 says; the timed G3 pairs on the
   unchanged base. `p0_inst` (the timed chain's instrumented arm) and `p0_inst2` differ by where the projector books
   its seconds and by comments (`m5/p0_inst2/NOTE.txt`).
9. *Not regenerated:* the generated indexes under `AI_notes/specification/` (outside this phase's files); the
   maintainer's merge regenerates them.

**Files changed** (14; records, their tests and documents; no computed value changes).
`src/main/mlx/simple_gpu_traffic.f90` (+ tester): `total_sent`, `total_fetched`, `since` (the difference of two
readings), `absorb`. `strategies/parallelization/simple_rec3D_exec.f90`: the assembly marks the devices' record at
each step of a state (`mark_transfers`: base and ml finalize, base and ml solve, NU filter, rest) and
`REC_ASSEMBLE_BENCH` writes each state's steps beside the totals. `strategies/parallelization/
simple_refine3D_strategy.f90`: the model's traffic, `refine3D startit` and `box_crop`, the `shc` coverage by state
(`collect_shc_coverage`), timings to the millisecond, and under `print_states=yes` the pose record.
`strategies/search/simple_strategy3D_alloc.f90`, `simple_strategy3D_shc.f90`, `simple_strategy3D_matcher.f90`: the
climbs' counts and seconds per thread and the part's `match3D shc` lines, part timings to the millisecond.
`volume/mlx/simple_rec_insert_device_mlx.f90`, `nu_filt/mlx/simple_nu_filter_device_mlx.f90`,
`image/mlx/simple_projector_device_mlx.f90`: their seconds on the pass's record (the last two files by a row added
to the file table under R4: without them the filter's and the model's crossings had bytes and no time).
`scripts/tools/plot_refine3d_bench.py`: `bench_scaling.csv` (the per-iteration table with the loop),
`bench_transfers.csv`, `bench_shc.csv` and their report tables. `AI_notes/policies/3D/refine3D_policy.md` (section
11.1 and 11.2) and `mlx_backend_policy.md` (section 3) describe them. This note.

**Exit items.**

- *The S1 to S7 table* (base `364446c39`, G3, seed 1, two runs each started at a one-minute load of at most 3;
  values are run 1, run 2; per-iteration values are means over the iterations at the point's largest working box,
  whose count is in brackets; loop = model + assembly + the slowest part's reference preparation and partial
  reconstruction; noise = |r1 - r2| / mean; `m5/table_base.tsv`, by stage `m5/stages_timing.tsv`):

  | Point | box, states | its | wall s | iteration s | loop s | master s | ref prep s | partial rec s | table fill s | search s | noise %: wall, iteration, loop |
  | --- | --- | ---: | --- | --- | --- | --- | --- | --- | --- | --- | --- |
  | S1 | 162, 1 | 106 (11), 105 (11) | 107.7, 104.7 | 2.33, 2.30 | 1.99, 1.97 | 1.67, 1.66 | 0.195, 0.195 | 0.132, 0.122 | 0.115, 0.114 | 0.046, 0.049 | 2.8, 1.2, 1.1 |
  | S2 | 88, 1 | 104 (104), 104 (104) | 65.2, 64.2 | 0.60, 0.59 | 0.31, 0.31 | 0.21, 0.21 | 0.023, 0.023 | 0.075, 0.073 | 0.137, 0.127 | 0.018, 0.017 | 1.7, 1.9, 0.3 |
  | S3 | 256, 1 | 10 (10), 10 (10) | 108.6, 107.8 | 9.26, 9.21 | 8.64, 8.58 | 7.48, 7.43 | 0.697, 0.704 | 0.468, 0.445 | 0.204, 0.210 | 0.089, 0.083 | 0.7, 0.6, 0.7 |
  | S4 | 288, 1 | 10 (10), 10 (10) | 296.8, 290.8 | 26.42, 25.83 | 22.32, 21.80 | 17.96, 17.95 | 1.097, 1.023 | 3.273, 2.855 | 1.555, 1.543 | 0.194, 0.183 | 2.1, 2.2, 2.4 |
  | S5 | 364, 1 | 5 (5), 5 (5) | 200.0, 185.9 | 32.08, 29.35 | 29.53, 26.86 | 21.83, 20.43 | 2.342, 2.106 | 5.424, 4.328 | 1.326, 1.406 | 0.162, 0.136 | 7.3, 8.9, 9.4 |
  | S6 | 128, 3 | 85 (13), 85 (13) | 585.8, 556.5 | 13.29, 11.28 | 2.56, 2.56 | 1.84, 1.85 | 0.312, 0.310 | 0.408, 0.409 | 8.851, 6.850 | 0.370, 0.364 | 5.1, 16.3, 0.1 |
  | S7 | 160, 3 | 6 (3), 6 (3) | 444.8, 447.1 | 7.45, 7.42 | 3.02, 3.01 | 2.06, 2.09 | 0.530, 0.527 | 0.430, 0.400 | 1.827, 1.837 | 0.183, 0.183 | 0.5, 0.4, 0.2 |

  Working box, states and route are read from each run's records: every part record is on the GPU route but the
  `shc` passes of S6 (the classic search has no GPU form: 38 to 40 iterations on the host), S3 and S4 run ten
  iterations at the particles' box, S5 five at 364, S6 85 iterations to stage 5 (box 128), S7 three at box 88 and
  three at 160. Final corrected FSC 0.143 shells: S1 90, 90; S2 51, 49; S3 93, 93; S4 61, 61; S6 Nyquist in all
  three states; S7 75, 74, 47 in both runs. S6 labels against the package's truth: accuracy 0.858 and 0.849, ARI
  0.676 and 0.659, three of three states. By stage on S1 (seconds an iteration, run 1: iteration / loop): box 88
  0.38 / 0.21, 100 0.40 / 0.24, 108 0.53 / 0.33, 120 0.59 / 0.41, 130 1.12 / 0.75, 140 1.20 / 0.94, 150 1.95 / 1.61,
  162 2.33 / 1.99. On S6: `shc` box 88 3.17 / 1.11, `shc` box 100 9.20 / 1.21, `prob` 108 3.52 / 1.32, 120 5.98 /
  1.61, 128 13.29 / 2.56. What the master's step is made of at the large boxes (medians, seconds an iteration): box
  256: assembly 6.9 (NU filter 2.95, of it the envelope 1.97; the solves with FSC and maps 2.5; display 1.0), model
  0.6; box 364: assembly 15.5 (NU 6.3, envelope 4.0; solves, FSC and maps 7.6), model 7.0 (its projection 5.5).
- *What crosses per iteration at the largest box* (MB, base records; the master's assembly sent / fetched, the three
  parts together sent / fetched, of which accumulators fetched; the assembly's device wait and copy seconds): S1 box
  162: 1,546 / 359, 1,801 / 1,259 (1,232), 0.14 and 0.06 s; S3 box 256: 6,090 / 1,409, 2,619 / 4,898 (4,851), 0.46
  and 0.24 s; S4 box 288: 8,478 / 2,064, 7,903 / 7,205 (6,904), 0.72 and 0.41 s; S5 box 364: 17,107 / 3,780, 5,250 /
  13,984 (13,928), 1.55 and 1.03 s; S6 box 128, three states: 1,650 / 552, 6,788 / 4,289 (1,826; references sent
  3,638), 0.15 and 0.06 s; S7 box 160, three states: 2,778 / 763, 10,064 / 4,595 (3,561). By state and step
  (instrumented S6, box 128, medians, the same for each state): base finalize 203 sent / 84 fetched, base solve 202
  / 19, ml solve 84 / 17, NU filter 55 to 71 / 63 to 67 (0.064 s); the model 51 sent / 1,210 fetched for the three
  states. The recorded crossings' wait and copies are 12 % of the master's step at box 364 (2.6 of 21.8 s): most of
  the step is host work between them.
- *Frozen inputs and commands* (`inputs/`, `tools/run_pt.sh <install> <point> <layout> <seed> <repeat>`; every run
  from a fresh copy, `SIMPLE_SEED=<seed>`, `env -u MLX_ENABLE_TF32 -u MallocNanoZone`): S1 and S2 `simple_exec
  prg=solve3D projfile=input.simple nsample=1500 mskdiam=180` (S2: `nsample=5000 mskdiam=85`) `pgrp=d2 pgrp_start=c1
  automsk=nu envfsc=yes memreport=yes`; S3 `prg=refine3D_auto pgrp=d2 mskdiam=180 autoscale=no maxits=10
  memreport=yes` on `inputs/s3` (the solved S1 project of the first G3 seed 1 run, `inputs/s1_solved`); S4 the same
  with `pgrp=c1 mskdiam=150` on `inputs/s4` (the first 20,000 particles of a FlhB `solve3D`, `runs/p0_flhb_solve`:
  314.9 s, shell 70); S5 the same with `pgrp=d2 mskdiam=180 maxits=5` on `inputs/s5`; S6 `prg=solve3D pgrp=c1
  mskdiam=300 nstates=3 print_states=yes memreport=yes` on `inputs/s6/P2_05`, labels by `inputs/s6/acc3.py` against
  `labels_f05.txt`; S7 `prg=refine3D_states pgrp=c2 mskdiam=175 nstates=3 maxits=5 memreport=yes` on `inputs/s7`.
  Layouts: G3 `nparts=3 ncunits=3 nthr=10 mlx=yes`, C3 the same with `mlx=no`.
- *Noise estimates* (the table's last column; whole-run wall 0.5 to 7.3 %; per iteration at the largest box 0.4 to
  2.2 % but S5 8.9 % and S6 16.3 %, whose last stage's table fill on the shared card moved from 8.9 to 6.9 s; the
  loop 0.1 to 2.4 %, S5 9.4 %). The two `shc` stages of S6 together: 6.19 and 6.17 s an iteration (247.4 and 246.7 s
  over 40 iterations), noise 0.3 %: decision 10's baseline. Decision 4's baseline is the loop column and the
  iteration column of the table. S6's labels at one seed on one tree spread more than the plan's 0.01 margin: five
  G3 runs of the base's science (two unchanged, two instrumented, one with the instrument) give accuracy 0.844 to
  0.875 and ARI 0.649 to 0.707.
- *The instrumentation against the unchanged base.* Identity: below. Timing, interleaved at S1, S2 and S6 (base,
  instrumented, instrumented, base; the instrumented arm with `print_states=yes`): stage by stage the instrumented
  iterations are inside the base pair's spread at S1 and S2 (S1 box 162: 2.357, 2.325 against 2.329, 2.302 s) and
  in S6's `prob` stages; S6's first `shc` stage is 3.24 and 3.30 s against 3.17 and 3.16 (+3 %: the owner's pass
  over the field for the coverage and the pose record, and the parts' host partial reconstruction at 0.39 against
  0.37 s), its second equal (9.16, 9.22 against 9.20, 9.17). Later phases compare candidates with the instrumented
  base (`frozen/p0_inst2`), so the records' cost is in both arms; the unchanged binary stays in `frozen/base_gpu`.
- *CPU and GPU controls* (instrumented tree `p0_inst2`, `print_states=yes`; `m5/table_inst.tsv`). S1, corrected
  FSC 0.143 shell by seed 1 to 10: G3 89 90 90 93 90 88 89 90 90 90, C3 90 90 90 89 93 85 90 93 89 90. *Ruling R9 on
  the base: no loss flagged* (medians 90 and 90, one-sided permutation p 0.93; GPU minus CPU by seed -1 0 0 +4 -3 +3
  -1 -3 +1 0; no GPU seed outside the CPU range; worst 88 against 85, ranges 5 and 8; `m5/r9_base.txt`). The rule on
  planted tables: every GPU seed four shells lower is flagged (p 0.029), three shells lower is not (p 0.085), which
  is the rule's reach on ten seeds of this spread (`plants/r9_plant.txt`). S2: G3 seed 1 51, 49 (base) and 49, 49
  (instrumented); C3 seeds 1, 1, 2, 3: 50, 49, 44, 48 (direct 47, 45, 43, 45); no poor run (direct FSC 0.5 below
  shell 38) on either route. S6 C3 seed 1: 6.00 A in all three states, accuracy 0.853, ARI 0.668, three of three
  (5,802 s beside other jobs: not a timing). The first look on the unchanged base (C3 seed 1): S1 199.6 s, shell
  89; S2 344.8 s, shell 49.
- *The bgal report* (seeds 1, 6 and 9, three fresh runs a seed and route, seed order rotated over the rounds,
  `SIMPLE_SEED` and the route checked in every pass's record; flag = corrected FSC 0.143 below shell 88;
  `tools/rel_table.py`):

  | Route | Seed 1 | Seed 6 | Seed 9 | Flags | Worst | Wall of the nine, s | Per satisfactory run, s |
  | --- | --- | --- | --- | ---: | ---: | ---: | ---: |
  | G3 | 89 90 90 (direct 87 87 88) | 88 90 **83** (86 87 77) | 90 89 90 (87 87 87) | 1 | 83 | 994 | 124 |
  | C3 | 90 89 89 (87 87 87) | **85** 89 89 (80 87 87) | 89 90 89 (87 87 87) | 1 | 85 | 2,005 | 251 |

  Iterations 95 to 118; no crash and no missing output. Diagnosis (`runs/p0_rel_diag/`: `stages_s1_s6_s9.txt`,
  `summary_pairs.txt` and a file a compared pair; `tools/rel_diag.py`, `rel_stages.py`, `poses.py`):
  1. *Where same-seed repeats first differ.* On both routes two runs of one seed are identical in every recorded
     number of every sampled particle (direction and in-plane indices, angles, shifts, score, angular change,
     scanned fraction: sixteen 4-byte numbers a particle and iteration) and in every iteration's FSC through all of
     stages 1 to 4, on G3 with three parts of ten threads too. The first difference is the map symmetrization that
     follows stage 4's last iteration (`symmetrize_map`, c1 to d2): the stage reconstruction after it reads, for G3
     seed 6 runs 1 and 3, cFAR 0.170 and 12.09 / 8.16 A against cFAR 0.217 and 11.66 / 7.77 A; stage 5 starts from
     another low-pass limit, and in its first iteration most particles get another direction. On C3 two of the four
     compared pairs stay identical to the end of the run (seed 6 runs 2 and 3, seed 9 runs 1 and 3); on G3 none of
     four. Same-seed repeats draw the same sample in every iteration.
  2. *Seed 6 lags on both routes from stage 3*, before any repeat differs: stage 3 leaves by its plateau exit after
     8 or 9 iterations at FSC 0.5 = 19 to 20 A (seed 1: 12 or 13 iterations, 14.8 A), stage 5 ends at 7.6 to 7.8 A
     (6.4), stage 6 at 7.8 to 8.8 A (6.4 to 6.5). Stages 7 and 8 recover it or not: G3 run 1 by 25 iterations of
     stage 8 (4.29 A), run 2 by 17, C3 runs 2 and 3 in stage 7 (12 iterations, 4.41 A).
  3. *The two flags.* G3 seed 6 run 3 (shell 83): against the same seed's first successful run the first sustained
     gap (FSC 0.5 more than two shells apart for three iterations) is at iteration 82, in stage 6; its stage 8 ended
     after 11 iterations with FSC 0.5 at 7.59 A. C3 seed 6 run 1 (shell 85): against run 2 the gap opens at
     iteration 93, in stage 7 (8 iterations to 7.59 A against 12 to 4.41 A); its stage 8 ran 14 iterations to
     5.10 A. A G3 and a C3 run of one seed differ in 0.2 % of the sampled particles' directions from iteration 1
     (the routes round differently) and follow the same stage pattern.
  4. *Verdict.* No race, lost update, wrong sample, stale buffer or failed numerical check was shown; every run's
     records pass (seed, parts, one record a pass and part, route, memory). The stall is not the GPU route's: the
     CPU-only route shows it at the same seed and rate. Reported under R9, which is not flagged. The cause of seed
     6's slow stages 3 to 6 is not established. Not kept: the two flagged runs' final half maps (the chain's
     clean-up removed them before the flags were read; their projects, final maps, FSC files, pose records and
     BENCH records are kept; `tools/post_pt.sh` now keeps a flagged run's half maps).
- *The SHC distributions* (classic `refine=shc`, S6's first two stages; the `prob_neigh` mode named `shc` is another
  path, a table fill with a keyed walk, and does not run in these sets). From the instrumented records of three runs
  (G3 twice, C3; `bench_shc.csv` in each run's `bench_summary`): 30,000 particles are searched an iteration; 10 %
  are greedy scans (first searches, particles on the shift disk and the greedy share), which count every reference.

  | Stage (references) | State | Median % scanned | 90th percentile | Climbs without improvement | Visited of available |
  | --- | --- | --- | --- | --- | --- |
  | 1 (500 directions x 3) | 1, 2, 3 | 4.1-4.4, 2.8-3.0, 0.7-0.9 | 100 (90 once) | 16-19 % | 30-32 % |
  | 2 (1,000 directions x 3) | 1, 2, 3 | 100, 100, 67-100 | 100 | 66-67 % | 77-78 % |

  Full scans (a particle at 100 %): 25 % of the searches in stage 1, 69 % in stage 2. Over both stages 61 % of
  the available references are visited: a dense score computes 1.6 times what the walk reads, 1.3 times in stage
  2, which holds 88 % of the two stages' walk time. The references visited by the particles' `frac` equal the
  parts' own counts (the climbs' `nrefs_eval` plus the greedy scans times all references) in both stages of every
  run (e.g. 281.8 M and 1,320.7 M). Time, thread-seconds summed over the three parts (G3 run 1): stage 1 search
  697, of it the climbs' walk 434; stage 2 search 3,876, walk 3,291; the first shift search 0 (a multi-state
  search makes none) and the last in-plane and shift search 0.1. With the instrument that times every scoring call
  (`src_shc.patch`, `frozen/p0_shc`, one quiet run): scoring is 462 of 512 thread-seconds of the walk in stage 1 (90
  %) and 3,596 of 4,482 in stage 2 (80 %), the rest the walk's bookkeeping; the call timers themselves inflate the
  walk by a third, so the host scores a reference in about 2.3 (stage 1) to 2.9 microseconds (stage 2) without
  them. The two stages take 247 of the base run's 586 s.
- *Identity* (`mlx=no`, one thread a process and one BLAS thread; `runs/p0_identity/`). Each case twice on the base
  and once on the instrumented tree: `simulated_workflow suite=6vxx` 189 files (`test=identity`; the sigma2 layout
  digest excluded), streptavidin `solve3D` without `nparts` 139 payloads, at `nparts=2 nthr=1 ncpus=1` 144 payloads
  (every MRC's data, FSC and `RESOLUTION` files, `sigma2_state.bin` outside its layout digest, the project's
  `ptcl3D`, `cls3D` and `out` records without the run's path; paths, identifiers, timings and diagnostics are no
  payloads): the base IDENTICAL to itself and the instrumented tree IDENTICAL to the base in all three. A byte
  flipped in a final half map: NOT_IDENTICAL in the 6vxx and the streptavidin comparison, IDENTICAL again once
  restored. The references later phases compare against stay where they ran (`base_gpu_6vxx_a`, pruned to its 189
  compared files, `base_gpu_strep_shm_a`, `base_gpu_strep_np2_a`).
- *Gates* (the final tree; `runs/p0_gates/summary.txt`, the qualifications' step tables in `qual_reports/`).
  `check_tree`; the fast gate 15 of 15 on Release with MLX, Debug with MLX and Release without MLX, no compiler
  warning; `mlx_seam`; `unit_parallel`, `unit_reconstruction`, `unit_pftc_align2D3D`, `forked_process`,
  `lib_polar_matching suite=fill_flow_matrix`, `gpu_route mlx=yes|auto suite=polar_matching_device` on Release with
  and without MLX; `run_mlx_qualification.sh metal` on Release and Debug (every step: the CUDA texts through
  clang's front end and on the host with their plants, `gpu_route mlx=yes` whole, the PCG phantom under `auto`,
  `lib_polar_matching`): pass. `lib_reconstruction` fails on both Release builds with 12 checks `fraction cFAR:
  default plot retained` (dose filter3D 3, fraction dose export 9), and `run_mlx_qualification.sh cpu` exits 8 on
  that step alone: the frozen base fails the same 12 of 5,969 (`runs/p0_gates_base/`), a failure of the base on
  this machine. New checks shown to fail: the traffic record's step test on a planted `since` (2 of 72 checks,
  `plants/traffic_since`, `src_plant_since.patch`); the record checker `tools/ptrow.py` on a deleted part record, a
  record turned to the CPU route, another seed and a changed step's bytes (`plants/records_plants.txt`).
- *A pre-existing miss the records show.* At box 364 (S5) every part's MLX peak less its resident bytes is 5.46 GB
  against a work share of 4.29 GB (peak 7.82 GB, resident 2.35 GB): the memory rule fails on the base there, and
  holds in every record of the other points.

**Evidence** (under `scratch/keep`): `m5/<install>/<point>_<layout>/s<seed>/r<repeat>/` (logs, `run_info.txt` with
the command and the load, BENCH records, `bench_summary/`, FSC and RESOLUTION files, final maps with checksums, the
packed pose records of the instrumented runs); `m5/chainlogs/` (`p0_first`, `p0_timing`, `p0_quality_a`, `p0_s6_c3`,
`p0_rel`: each run's start, load and wall); `m5/table_base.tsv`, `table_inst.tsv`, `stages_timing.tsv`,
`s1_s7_table.md`, `r9_base.txt`; `runs/p0_identity`, `p0_gates`, `p0_gates_base`, `p0_rel_diag`,
`p0_s5_box384_refusal`, `p0_info`; `plants/`; `premises_phase0.md`; `tools/`; `frozen/` (`base_gpu`, `base_dbg`,
`base_cpu`, `p0_inst`, `p0_inst2`, `p0_shc`); `src_base`, `src_mlxf`, `src_shc` with `src_shc.patch`,
`src_plant_since.patch`; `phase0_start/`. The run's journal is `state/journal_phase_0.md`.

**Remaining issues for the next phases.**
- Decision 4's "largest box measured" is 364; the plan's memory figures for boxes above about 377 need the
  insertion's work share as well as the PCG's fit (Phase 7).
- At box 364 the model's projection takes 5.5 s an iteration and the NU envelope 4.0 s; with the solves they, not
  the crossings' own seconds, are what the loop holds there.
- S6's 0.01 label margin is inside one seed's run-to-run spread (accuracy 0.031, ARI 0.058 over five runs).
- Same-seed repeats diverge at the map symmetrization on both routes: a reliability comparison of a later tree
  compares distributions, not runs, from stage 5 on; through stage 4 the pose records must still agree number for
  number with a run of the same route and seed where the change claims identical results on that route.
- S5's maps are not a quality measure (zero-padded frame); S7 measures boxes 88 and 160 only.

### Phase 1, multi-state `shc` scored on the card (2026-12-20 and 21, M5 Ultra, run `gpu_whole_run_flow`)

**In short.** Decision 10's verdict is **dense**. Scoring every reference of a batch on the matching device and
walking on the host takes 2.53 s an iteration over S6's two `shc` stages on G3 against the host's 6.22 s: 59.3 %
less, the limit being 30 %. Scoring only the pieces of each particle's order that its climb reaches (tiled) also
qualifies, at 2.94 s (52.8 % less), and is 14 % slower than dense: its sums go pair by pair and its rounds wait on
the card, which costs more than the scores it saves. The card's scores are the host's to rounding (2.7e9 pairs of
real S6 batches: least loss within 4.2e-6 nats, the bound being 4e-4), and 1,081,477 of 1,081,496 climbs visit
the same references and stop at the same one; the 19 others part at ties of 1.5e-7 or less. Labels and FSC of S6
pass on the medians of three runs an arm; one dense run of the three is more than 0.01 below the host's median
(reported below). The dense route is in the working tree: the walk, its order, its stop rule, its counts and the
shift search after it are the host's code, reading a row where they scored. With the key off the three identity
cases equal the base byte for byte and a one-thread multi-state `shc` workflow equals the base's line for line; S1
and S2 on G3 equal the base's runs number for number through stage 4. The gates stand as in Phase 0.

**Rulings applied (first use in this phase).** R11 (new on 2026-12-20): its condition does not hold. The key-off
identity payloads of this base against the master flow's Phase 0 payloads (`runs/p1_r11/`): `6vxx_a` identical (189
files); streptavidin `solve3D` at `nparts=2`, one thread, `mlx=no`: 134 of 141 payloads differ from iteration 1 on
(26 commits lie between the bases, among them `acde69db7`, "Restore class balancing by default for single-state
solve3D": the CPU-only route's science changed). So R11.3 applies: the C3 blocks are this run's own, which Phase 0
already ran on this base (S1 seeds 1 to 10 with its repeat, S2 seeds 1, 1, 2, 3, S6 seed 1) with its G3 block; no
reference comes from the master flow. R4: two file-table rows added, five files (below). R10: the smokes, the instrument, the
third label round and the runs of the final tree started without waiting for a quiet machine; the comparison that
selects (two interleaved rounds an arm) waited for a load of at most 3 before every run. R1, R3, R5 as in Phase 0.

**What was built.** All under `scratch/keep`; nothing of the prototypes is in the diff.
- *Dense prototype* (`src_p1`, `src_p1_dense.patch`, install `frozen/p1_dense`). No new kernel and no change to the
  device: the matching device's pass of rows alone (the one the neighbourhood table's `shc` mode without shifts uses)
  is loaded with the references of the states that exist; a batch's tiles are matched with every particle's
  temperature at 1e15 and a variate of zero (the production form uses the smallest positive one), at which the
  kernel's draw is the first rotation of the least loss. A row is exp(-least loss), the host's score.
- *Instrument* (`src_p1i.patch` against the dense copy, install `frozen/p1_inst`): every batch's host rows
  (`gen_objfun_vals`, all active references) beside the card's, and every climb replayed on the host's rows in the
  same order.
- *Tiled prototype* (`src_p1t`, `src_p1_tiled.patch`, `src_p1t_vs_dense.patch`, install `frozen/p1_tiled`). The
  device's row kernels are block products, 32 particles by 32 references; a piece of a particle's own order is
  another reference set for every particle, so pieces need sums pair by pair: a kernel `PSUMS` (a thread a bin,
  particle and column; Metal only, as a prototype), the draws' kernel unchanged at the piece's width, the device's
  `set_piece`, the source's `piece`. A batch's particles are held on the card once; every particle's walk order
  and scan-or-climb choice are drawn before the rounds; a round scores each unfinished particle's next references
  of its own order (the previous reference first), and a climbing particle is finished at its first improvement.
  The walk then runs in `srch_shc` on the scored rows; a read of an unscored row is counted and was 0 in every
  record. Piece size, fixed before any timing: the active references divided by 8, rounded up to 64 (192 and 384).
  The device budget does not bind it (a tile of whole rows fits), so the size is a choice, not a consequence.

**Exit items.**

- *The card's scores against the host's, on S6's own batches* (instrument, `p1/p1_inst/S6_G3/s1/rcmp`,
  `shc_iters.txt`): the two `shc` stages, three parts, 2.70e9 pairs. Least loss: largest difference 4.2e-6 nats,
  root mean square 1.7e-7 (existing dense bounds: least loss 4e-4, rows' rms 6e-4). The first rotation of the best
  score differs in 0.030 % of the pairs. Climbs: 1,081,496, of which 1,081,477 visit the same references and stop at
  the same one; 19 part (0.0018 %), each where the host's margin between the reference and the previous score is at
  most 1.5e-7 (mean 4.5e-8; scores about 0.44, so one or two float32 steps; a climb's typical closest approach to
  the previous score is 2.6e-3). 144 identical climbs take another rotation of their reference (a tie over
  rotations). Rounding changes near ties only; the end-to-end checks below apply.

- *G3 times of each candidate* (S6, seed 1, two interleaved rounds: host, dense, tiled, then tiled, dense, host;
  every run waited for a one-minute load of at most 3; `m5/chainlogs/p1_shc_arms.log`, runs `p1t/<arm>/S6_G3/s1/`,
  table `p1t/arms_table.txt`; `tools/p1_arms.py`). The measure, fixed before the candidates were timed: the walls of
  the two `shc` stages over their iterations.

  | Arm | Combined, s an iteration (r1, r2) | Median | Against host | Stage 1 (500 x 3), stage 2 (1,000 x 3) | A part's search, s |
  | --- | --- | --- | --- | --- | --- |
  | host (`frozen/p0_inst2`) | 6.240, 6.198 | 6.219 | noise 0.68 % | 3.21, 9.23 | 1.29, 7.11 |
  | dense (`frozen/p1_dense`) | 2.525, 2.537 | 2.531 | 59.3 % less | 2.33, 2.74 | 0.39, 0.65 |
  | tiled (`frozen/p1_tiled`) | 2.948, 2.928 | 2.938 | 52.8 % less | 2.59, 3.29 | 0.64, 1.23 |

  Dense r1 converged its second stage in 19 iterations (39 in all); every other run made 20 and 20. Dense is 13.9 %
  faster than tiled, twenty times the noise: no tie.

- *Scores computed against scores read, transfers, wait* (`p1t/scores_table.txt`, `tools/p1_scores.py`; sums over
  the three parts and a stage's passes, means a part and pass; r1 of each arm, r2 within 2 %).

  | Arm, stage | Scores computed | Read by the searches | Scoring wall, s | Device wait, s | Sent, MB | Fetched, MB | MLX peak, MB |
  | --- | --- | --- | --- | --- | --- | --- | --- |
  | host, 1 | (host) | 284 million | | | | | |
  | host, 2 | (host) | 1,421 million | | | | | |
  | dense, 1 | 900 million | 275 million (31 %) | 0.178 | 0.116 | 264 | 194 | 151 |
  | dense, 2 | 1,710 million | 1,321 million (77 %) | 0.284 | 0.197 | 471 | 389 | 390 |
  | tiled, 1 | 364 million | 289 million (79 %) | 0.370 | 0.129 | 253 | 96 | 68 |
  | tiled, 2 | 1,490 million | 1,420 million (95 %) | 0.729 | 0.355 | 557 | 344 | 178 |

  Tiled computes 40 % and 87 % of dense's scores and takes two and two and a half times dense's scoring wall for
  them (164 rounds a pass over about 20 batches). The scores a climb does not reach are cheap on the card: dense
  scores 100 million pairs a second and part, the host 4 million.

- *Quality of each candidate* (S6 seed 1; accuracy / ARI of the final labels against the package's truth; corrected
  FSC 0.143 shells by state; a third interleaved round was run for the labels, see the decision below).

  | Arm | r1 | r2 | r3 | Median | FSC shells (r1; r2; r3) |
  | --- | --- | --- | --- | --- | --- |
  | host | 0.8534 / 0.6712 | 0.8634 / 0.6875 | 0.8660 / 0.6902 | 0.8634 / 0.6875 | 64,64,64; 64,64,64; 64,64,64 |
  | dense | 0.8694 / 0.6980 | 0.8387 / 0.6392 | 0.8704 / 0.7001 | 0.8694 / 0.6980 | 64,64,63; 64,64,64; 64,64,64 |
  | tiled | 0.8652 / 0.6910 | 0.8601 / 0.6796 | 0.8617 / 0.6837 | 0.8617 / 0.6837 | 64,64,63; 64,64,64; 64,64,64 |

  Limits (the host's median less 0.01): 0.8534 / 0.6775; against C3 (Phase 0: 0.8534 / 0.6680): 0.8434 / 0.6580.
  Both candidates pass on their medians, and every state is within one shell of the base's 64. Every run has three
  populated states matched one to one with the three true ones. The scorer's stricter count (a true state is
  recovered when its recall is at least 0.75) turns on the third state's recall, which sits at that threshold on
  every route: host 0.772, 0.753, 0.756 (3 of 3 in each; Phase 0's base runs 0.759 and 0.739, so 3 and 2); dense
  0.778, 0.756, 0.772 (3 of 3 in each); tiled 0.731, 0.737, 0.750 (2 of 3 in each). Read strictly, dense passes it
  in its three runs and tiled in none: the verdict is the same on either reading.
  **One dense run, r2, is 0.0247 / 0.0483 below the host's median and below every host run of this run** (eight G3
  runs: 0.8441 to 0.8752). The other runs on the card's dense scores are 0.8496 (smoke), 0.8617 (instrument),
  0.8694, 0.8704 and, on the final tree, 0.8684. A single run of the host spans 0.031 at this seed (Phase 0); the
  instrument shows no mechanism for a loss (19 climbs in a million differ, at ties). It is reported, not explained
  away: a block of seeds on the final tree in Phase 9 will show whether the lower tail moved.

- *Decision 10's verdict.* Both implementations keep the host's walk, first improvement, tie handling, shift
  refinement and stage schedule, hold the dense score tolerances, pass the S6 checks and cut the combined time by
  more than 30 %. The faster is dense, by more than the noise; it is also the simpler (no kernel, no device
  change). **Dense is retained; tiled is not.** Phase 2's arms all use it.

- *The fixture and the plants.* Tests in `simple_strategy3D_inplane_tester.f90` (suite `refine3D in-plane state` of
  `unit_pftc_align2D3D`, in the fast gate; 162 checks, 1.7 s Release, 11 s Debug):
  `test_shc_walk_on_rows` (synthetic rows, three states of which the second is empty, 16 orders a case:
  improvements, ties with the previous score, no improvement, an empty state holding the highest scores; the
  expectation is made from the rows and the order alone: the visited set, the counts, the reference, its rotation
  and score); `test_shc_rows_equal_host` (the host's climb on its own scores against the climb on rows holding
  those scores, same order, shift search on, with and without the polar shift map: order, visited references,
  scores, rotations, counts and the written pose, state, shift and score bit for bit);
  `test_search_rows_from_device` (a batch's rows through the pass: 137 particles, so two tiles a half, in an order
  that is not the tiles', one of three states empty, the third and then the second; from the port's host stand-in
  in every build and from the GPU where one is usable: every row against the host's score and the host's score at
  the row's rotation against its best under `LOWS_MAX_NATS`, the dense rows' existing bound, and the device against
  the stand-in, the independent reference: 1.7e-7 nats, no other rotation). In both walk tests the particle's row
  is the seventieth of its batch, past a tile of 64, in a batch that is not the pass's first, among rows that would
  end a climb at once. Plants, each on a copy of the final tree, each failing the suite
  (`plants/p1/summary.txt`, patches and logs beside it): the walk in index order (wrong order: 32 of 64 climbs
  visit other references); `>=` in the stop rule (early exit at a tie: all 16 tie climbs); a batch's rows delivered
  in tile order (rows to the wrong particles); the argmin temperature removed (a drawn rotation, not the best); a
  row written at its table place (the empty state's references get rows); the batch's first row read for every
  particle (all 64 climbs wrong). Restored: passes, no file differs.

- *The selected implementation in the working tree.* For a pass with `refine=shc`, `nstates > 1`, `objfun=euclid`,
  particles (`ptcl3D`), on the GPU route: `matcher_gpu_pass%load_rows` loads the references of the states that
  exist once the search knows them; `score_rows` scores a batch before its search loop, from the primary thread, and
  fills `s3D%row_corrs`, `s3D%row_inpls`; `strategy3D_srch%has_row`, `row_best` give a search its row; `prep4srch`
  takes the previous reference's score from the row; `srch_shc` and `srch_greedy` read rows where they scored. No
  key: the route is the `mlx` key's, and a refused load falls back to the host under `auto` and stops under `yes`.
  The particles are prepared and inserted on the host as before; nothing is fetched but the rows. The part's record
  gains `match3D shc scores from the GPU`, `shc scores the search read`, `shc GPU scoring wall (s)`.

- *S6 on the final tree* (`frozen/p1_fin`, G3 seed 1, beside the identity runs, not quiet; `p1f/p1_fin/S6_G3/s1/r1`):
  accuracy 0.8684, ARI 0.6951 (above the host's median); corrected FSC shell 64 in the three states; the third
  state's recall 0.748 (the scorer's count 2 of 3, as one of the base's Phase 0 runs); `shc` stages 2.48 and 2.94 s
  an iteration; the record checks pass (seed, parts, one record a pass and part, every part on the GPU route, the
  MLX peak less the resident bytes within the work share: 390 MB against 4 GiB).

- *S1 and S2 controls* (final tree, G3 seed 1, against the base's G3 seed 1 runs; `tools/res_same.sh`). S1: wall
  111.8 s (base 107.7, 104.7; this run shared the machine with the identity runs), final direct FSC 0.5 / 0.143 at
  shells 75 / 87 and corrected 0.143 at 90, the base's numbers; its first 67 per-iteration RESOLUTION files are
  byte-identical to the base's, the first that differs is iteration 68, which is exactly how the base's two runs
  differ from each other (stage 4's end, Phase 0). S2: wall 67.8 s (base 65.2, 64.2), shells 41 / 45 and 50 (base
  41 / 47 and 51, 49); 71 files identical, first differing iteration 72, as base against base. Neither runs a classic `shc` (their first stages are `prob_neigh` over one
  state): the control shows the single-state paths untouched.

- *Identity* (key off, `mlx=no`, one thread, the final tree's install `frozen/p1_fin` against
  `runs/p0_identity/base_gpu_*_a`): `simulated_workflow suite=6vxx` 189 files identical (`cmp_p1_6vxx`);
  streptavidin `solve3D` in shared memory 139 payloads identical (`cmp_p1_strep_shm`) and at `nparts=2` 144
  payloads identical (`cmp_p1_strep_np2`). These three are single-state and never run the classic climb, whose
  host branch this phase restructured, so a fourth case was added: `multistate_workflows suite=shc nthr=1 mlx=no` (a three-state `solve3D`, two classic
  `shc` stages, 130 iterations) on the base's install and on the final one. The lines of the two logs that hold
  computed numbers (each iteration's statistics, scores, state populations, resolutions; 1,203 lines,
  `tools/msshc_lines.sh`) are identical and so are the test's 33 metrics (`runs/p1_msshc_id_cmp/`): with the key
  off the classic searches compute what they computed.

- *Gates on the final tree* (`runs/p1_gates/summary.txt`; the summary is line for line Phase 0's): `check_tree`
  and `mlx_seam` pass; the fast gate passes 15 of 15 on Release with MLX, Debug with MLX and Release without MLX
  (7.9 s against the base's 7.3 s; the suite with the new tests 1.8 s Release, 11.7 s Debug); `unit_parallel`,
  `unit_reconstruction`, `unit_pftc_align2D3D`, `forked_process`, `lib_polar_matching suite=fill_flow_matrix` and
  `gpu_route` (polar matching device, `yes` and `auto`) pass on both Release builds; the Metal qualification passes
  on Release and Debug (the CUDA texts through clang's front end and on the host with their plants, `gpu_route
  mlx=yes` whole, the PCG phantom under `auto`, `lib_polar_matching`). `lib_reconstruction` fails the same 12 plot
  checks of 5,969 as the base on both Release builds, and the CPU qualification exits 8 on that step alone, as in
  Phase 0. `multistate_workflows suite=shc nthr=8` on the final build: with `mlx=yes` 23 passes on the rows route,
  accuracy and ARI 1.0 against the planted states; with `mlx=no` it passes on the host (`runs/p1_msshc_fin_*`). No
  kernel text changed, so no CUDA text was added.

- *The unchanged G3 binary* is kept: `frozen/base_gpu` (and `frozen/p0_inst2`, the phase's start).

**Decisions taken and deviations.**
1. *The label rule is judged on medians.* The plan requires that neither label metric fall more than 0.01 below its
   base G3 value; Phase 0 found one seed's runs to span 0.031. Written in the journal before the last host run was
   read: each arm's median against the median of the chain's host runs (and against C3), the noise of a metric
   being the two host runs' difference; an arm within that noise of the limit gets section 6's one more interleaved
   round, three observations an arm, and no further retry. After two rounds dense's medians (0.8541 / 0.6686) were
   0.0057 above and 0.0008 below the limits, within the noise (0.0100, 0.0163): the third round was run for all
   three arms. No run was replaced; every run is in the table.
2. *The third round was a quality round*: it ran beside builds and a test, so its times (host 6.504, dense 2.532,
   tiled 3.385 s) are not in the speed medians. The speed decision is twenty noises from a tie and forty from its
   limit.
3. *Tiled needed a kernel.* The plan asks to reuse the matching port and kernels where possible; pieces of each
   particle's own order cannot be had from block products (section 4 allows a kernel for `shc`'s scores). The
   prototype's kernel is Metal only and has no CUDA text check: it is not retained.
4. *The route is for particle passes over several states only*, as decision 10 scopes it. One state's `shc`
   searches a shift first and scores at it (under the polar shift map it scores at the stored shift too: a
   candidate for the same rows, not taken here). `oritype=cls3D` stays on the host: not measured.
5. *The host branch is left textually as it was* where it could be (the origin-best note, the clamp of the previous
   score): the rows' branch is beside it, so the key-off path computes what it computed.
6. *The port's host stand-in was wrong for a table that skips a state* (it read the calculator's references by
   their place in the table). No production path and no earlier test used it so; the new delivery test does, and
   the stand-in now finds each place's reference (`simple_test_pftc_match_fixture.f90`).
7. *The tester's `!@descr:` line is unchanged*: a changed one makes the build regenerate
   `AI_notes/specification/code_base_map.md`, outside this phase's files.
8. *An independent review* (a subagent reading the staged diff) found no correctness bug; its points and what was
   done with each are in `state/journal_phase_1.md` (00:50).
9. *A gate launched from a shell with `&` is not the gate.* My first pass of the gates ran as a shell background
   job, where `forked_process` fails 3 of 203 checks: such a job ignores the interrupt the dispatcher's test sends.
   The unchanged base install fails the same three under that launch (`runs/p1_forked_base`) and the final build
   passes 203 of 203 otherwise; the pass was stopped, set aside (`runs/p1_gates_shell_bg`) and rerun whole.
10. *Runs of mine stopped and discarded, not results replaced:* the identity, control and gate runs started on the
    tree as it stood before the review's last edits were stopped when the tree changed and started again on the
    final one (`p1f_prefinal/` keeps the S6, S1 and S2 of the tree before those edits: 0.8565 / 0.6735, shells
    64;64;64; S1 75/87/90; S2 41/45/49).

**Files changed in this phase** (13; `engine/fence.py check 1` passes).
- `src/main/strategies/search/simple_matcher_gpu_pass.f90`: `l_rows`, `load_rows`, `score_rows`, the batch source
  `rows_batch` (the dense fill's `flow_batch` with terms that draw nothing), the counters.
- `src/main/strategies/search/simple_strategy3D_matcher.f90`: the pass's condition, the two calls, the record lines.
- `src/main/strategies/search/simple_strategy3D_alloc.f90`: `s3D%row_corrs`, `row_inpls`, `row_first`, `row_n`.
- `src/main/strategies/search/simple_strategy3D_srch.f90`: `has_row`, `row_best`, `note_origin_score`; `prep4srch`.
- `src/main/strategies/search/simple_strategy3D_shc.f90`, `simple_strategy3D_greedy.f90` (row added, R4): the walk
  and the scan read rows.
- `src/main/pftc/simple_polarft_match.f90` (row added, R4): `match_terms` asks for the calculator's scope only when
  it draws variates.
- `src/main/strategies/search/simple_strategy3D_inplane_tester.f90`, `src/main/pftc/simple_polarft_mlx_tester.f90`,
  `src/main/commanders/test/simple_test_pftc_match_fixture.f90` (row added, R4; the fence does not read the first
  two as adjacent testers): the three tests and an optional `nspace` of the one-particle fixture; `LOWS_MAX_NATS`
  exported; the stand-in's table.
- `AI_notes/policies/3D/refine3D_policy.md`, `AI_notes/policies/mlx_backend_policy.md`: the route's contract, its
  tests and bound, the record lines. This note.

**Evidence** (under `scratch/keep`): `p1t/` (the nine runs of the comparison, `arms_table.txt`,
`scores_table.txt`), `m5/chainlogs/p1_shc_arms.log`, `p1_shc_round3.log`, `p1_final_c.log`; `p1/` (smokes, the
instrument's run with `shc_iters.txt`); `p1f/p1_fin/` (the final tree's S6, S1, S2), `p1f_prefinal/`;
`runs/p1_r11/`, `runs/p1_unit/`, `runs/p1_gates/` (and `p1_gates_shell_bg/`, `p1_forked_base/`,
`p1_forked_fg_mlx/`), `runs/p1_msshc_yes/`, `p1_msshc_fin_yes/`, `p1_msshc_fin_no/`, `p1_msshc_id_base/`,
`p1_msshc_id_fin/`, `p1_msshc_id_cmp/`, `runs/p0_identity/cmp_p1_6vxx`, `cmp_p1_strep_shm`, `cmp_p1_strep_np2`;
`plants/p1/` (earlier passes in `p1_staged/`, `p1_before_last_edit/`, `p1_before_place_test/`); sources `src_p1`
(dense prototype), `src_p1t` (tiled), `src_p1prod` (equal to the working tree's `src`), patches
`src_p1_dense.patch`, `src_p1i.patch`, `src_p1_tiled.patch`, `src_p1t_vs_dense.patch`, `src_p1prod.patch` (the
staged form the review read); installs `frozen/p1_dense`, `p1_tiled`, `p1_inst`, `p1_fin` (the production code
every identity, control and final run used) and `p1_end` (the tree at the phase's end, with the later tester edits:
its `simple_private_exec` is byte for byte `p1_fin`'s); builds
`builds/wt_rel_mlx`, `wt_dbg_mlx`, `wt_rel_cpu`; tools `p1_arms.py`, `p1_scores.py`, `shc_iters.py`,
`res_same.sh`, `msshc_lines.sh`, `unit.sh`; `phase1_start/`. The journal is `state/journal_phase_1.md`.

**Remaining issues for the next phases.**
- The dense run at 0.8387 / 0.6392: Phase 9's S6 block should report the labels' lower tail on the final tree
  beside the host's.
- The rows' host bytes are not in a part's demand: 8 bytes a reference and batch particle in the search's state
  and 12 in the batch's buffers (30 MB a part at S6's second stage; 20,000 references by 500 particles would be
  200 MB). Phase 7 owns the demand.
- After the walk the shift search scores on the host and is compared with the stored device score of its
  reference; they agree to 2e-7 nats in the tests and 4e-6 on S6. S6's `shc` stages search no shift, so the
  mixture is tested (bit for bit on identical rows, with and without the shift map) but not measured on real data.
- With the card scoring, a part's search is 0.39 and 0.65 s of an iteration of 2.33 and 2.74 s: the master's
  steps and the parts' preparation and reconstruction now hold the `shc` stages, which is what Phases 2 to 6 address.
- The skills of the search folder (`simple-main-strategies-search`, `simple-refine3d`, `simple-main-pftc`) do not
  yet name the rows route; proposed for the maintainer: one line each, after the read.

### Phase 2, one or three streams with one submitting thread: stopped at decision 5 (2026-12-21, M5 Ultra, run `gpu_whole_run_flow`)

**In short.** Neither one-process layout qualifies. Against G3 on the same build, the one-process layout with one
stream (I1) is 6 to 25 % slower at every S2 stage and 19 to 42 % slower at every S6 stage; with three streams (I3)
it is 6 to 26 % and 16 to 38 % slower. Decision 5's margin is 5 % at
each stage, so by its last sentence the loop work stops here and Phase 1's verdict (dense `shc` scoring, in the
tree) stands on its own. Nothing of Phase 2 is in the working tree: both layouts are scratch copies with their
patches. The phase is **not complete**; Phases 3 to 9 were not started.

**What the maintainer has to decide** (the resume step). Phases 3 to 6 are written for a selected one-process
layout, and there is none. The choices the measurements leave: (a) keep G3 and redirect the loop work to what one
process already owns in G3, the master's step from assembly to the next model (Phases 5 and 6 without Phases 3 and
4); (b) accept a one-process layout at a wider margin for what Phases 3 and 4 would then remove (reference files,
uploads and accumulator fetches, which a one-process layout alone can drop), knowing it starts 6 to 42 % behind at
these two points and is close only where the master's step dominates (S1, the route as it is in the tree, one
run each: 117.5 s against 111.8); (c) pay for
what the gap needs, listed below, first. The last passing phase is Phase 1.

**Why the plan's lanes were read as they were (a decision of this run).** The plan pictures lanes as independent
teams running different batches at once. The pass cannot do that in a prototype: the calculator holds one batch's
particles, the table one batch's rows, and the particle buffer, the read session and `s3D` are one a process (the
strategies' rule: one pass at a time per process). A lane was therefore taken as a third of the pass's batch (at 30
threads a pass already batches three times a part's 500 particles): the lanes' host work on the team, and the
initial thread alone submitting the lanes' tiles, interleaved on one stream (I1) or in turn on three streams (I3).
That keeps decision 5's question (one submitting thread, one or three streams, judged against G3) and the
contract's thread rule.

**What was built** (all under `scratch/keep`; `src_p2` is a copy of the working tree, `src_p2_I1.patch` and
`src_p2_I3.patch` differ in one constant; installs `frozen/p2_I1`, `frozen/p2_I3`).
- *The match device's queue.* The tiles' rows are submitted three tiles ahead of the one collected (a ring of
  tiles; the rows alive are bounded by the device's work share: the held batch, four tiles' rows and terms, the
  chunks in flight), where the tree submits one ahead. For I3 each tile's graph (its rows, then its chunks) is built
  with one of three streams as the default, in turn; a batch held on the card is evaluated before the streams read
  it; at the end every stream is drained by its handle with its status checked, the first default is put back and
  the handles are released. All of it on the initial thread.
- *One pass for the master's devices in shared memory.* `refine3D_inmem_strategy` holds the `master_gpu_pass` the
  distributed master has, for its assembly and model. Until now shared memory made a session of its own for each
  and ran the nonuniform filter on the host (0.185 s against the device's 0.061 s at S2's late stages).
- *The dense table's assignment on the team.* The per-row mode, validity and keyed draw run in parallel and are
  committed in particle order, so the readouts add up as before.
- Both builds pass the fast gate (15 of 15), `lib_polar_matching suite=fill_flow_matrix` (the fill on the device
  against the stand-in, at one thread and a team) and `gpu_route mlx=yes suite=polar_matching_device`; I3 also
  passes `gpu_route mlx=yes` whole (`runs/p2_res_p2_I1`, `runs/p2_res_p2_I3`). Record checks pass on every run
  below (seed, parts, routes, the MLX peak within the work share).

**The scans that fixed the prototypes** (one run a setting, not quiet; `p2scan/`). In the dense fill neither the
depth (1, 3, 6 tiles ahead) nor the streams (1 or 3) moved a pass's device match beyond run-to-run noise at S2
(0.56 to 0.65 s). In the `shc` rows three tiles ahead cut the scoring wall of a pass from 0.50 to 0.33 s (stage 1)
and 0.84 to 0.47 s (stage 2); three streams added nothing (0.32, 0.47) and six ahead only memory (MLX peak 390 MB at
one ahead, 649 MB at three, 1,038 MB at six). So the depth was frozen at three for both layouts.

**Decision 5's stage table** (seed 1; two interleaved rounds: at S2 then S6 G3, I1, I3, then at S6 then S2 I3, I1,
G3; every run waited for a one-minute load of at most 3, loads 1.7 to 2.9 at the starts;
`m5/chainlogs/p2_layouts.log`, runs `p2t/`, table `p2t/layouts_table.txt`, `tools/p2_layouts.py`). G3 is the I1 build
run with `nparts=3 ncunits=3 nthr=10`: the same search implementation in the three arms. Time an iteration: a
stage's wall over its iterations; medians of two; the noise is the two G3 runs' difference over their mean.

| Point, stage (mode, references, box) | G3, s | G3 noise | I1, s | I1 / G3 | I3, s | I3 / G3 |
| --- | --- | --- | --- | --- | --- | --- |
| S2, 1 (`prob_neigh`, 500, 88) | 0.441 | 9.1 % | 0.466 | 1.06 | 0.469 | 1.06 |
| S2, 2 (`prob_neigh`, 1,000, 88) | 0.416 | 0.7 % | 0.508 | 1.22 | 0.506 | 1.22 |
| S2, 3 (`prob`, 1,000, 88) | 0.550 | 0.5 % | 0.653 | 1.19 | 0.655 | 1.19 |
| S2, 4 (`prob`, 1,000, 88) | 0.482 | 0.4 % | 0.603 | 1.25 | 0.605 | 1.26 |
| S2, 5 (`prob`, 2,500, 88) | 1.104 | 0.9 % | 1.309 | 1.19 | 1.281 | 1.16 |
| S2, 6 (`prob_neigh`, 1,000, 88) | 0.678 | 0.3 % | 0.764 | 1.13 | 0.782 | 1.15 |
| S2, 7 (`prob_neigh`, 1,000, 88) | 0.819 | 0.4 % | 0.901 | 1.10 | 0.899 | 1.10 |
| S2, 8 (`prob_neigh`, 1,000, 88) | 0.813 | 0.5 % | 0.901 | 1.11 | 0.905 | 1.11 |
| S6, 1 (`shc`, 500 x 3, 88) | 2.331 | 0.2 % | 3.306 | 1.42 | 3.227 | 1.38 |
| S6, 2 (`shc`, 1,000 x 3, 100) | 2.724 | 0.6 % | 3.803 | 1.40 | 3.639 | 1.34 |
| S6, 3 (`prob`, 1,000 x 3, 108) | 3.462 | 0.3 % | 4.134 | 1.19 | 4.021 | 1.16 |
| S6, 4 (`prob`, 1,000 x 3, 120) | 5.595 | 0.9 % | 7.212 | 1.29 | 7.396 | 1.32 |
| S6, 5 (`prob`, 2,500 x 3, 128) | 10.377 | 4.1 % | 13.334 | 1.29 | 13.630 | 1.31 |

Whole runs: S2 G3 66.1 and 63.6 s, I1 73.6 and 70.5, I3 74.3 and 73.5; S6 G3 408.6 and 382.6 s, I1 524.8 and 500.4,
I3 497.3 and 506.2. S6's one-iteration final stage is not judged (G3 21.6 s, I1 26.6, I3 26.7). Stage iteration
counts were equal across arms but at S2's stages 5 to 8 and S6's stages 2 and 5, where a run converged one to three
iterations earlier or later; the times are per iteration. Only S2's first stage lies within the noise of the limit;
the other twelve are 10 to 42 % over, so the section's one more round could not change the verdict and was not
run. Quality of the same runs, for the record: S6 labels (accuracy / ARI) G3 0.8678 / 0.6958 and 0.8690 / 0.6981,
I1 0.8623 / 0.6846 and 0.8499 / 0.6590, I3 0.8539 / 0.6518 and 0.8552 / 0.6733, corrected FSC at shell 64 in every
state but one at 63 (G3, second run); S2 corrected FSC 0.143 at shell 49 in every run but one at 48 (I3, second).

**Verdict (decision 5).** Neither layout stays within 5 % of G3 at each S2 and S6 stage, so the preference between
them does not arise. For the record: I3 is 2 to 4 % faster than I1 in S6's first three stages, beyond the noise
there, and 2 to 3 % slower in its last two, inside the spread of its own two runs (6 and 20 %); at S2 the two are
within 3 % of each other at every stage. The loop work stops; Phase 1's verdict stands.

**Where one process loses** (quiet runs; a G3 part against the one process, medians of a pass's steps over a
stage; `p2t/gap_table.txt`, `tools/p2_gap.py`). In G3 every step of a pass runs three times at once, a third of
the particles each; in one process of 30 threads each of these runs once.

| Step of a pass, s | S2 stage 2: part, one process | S2 stage 5 | S6 stage 2 (`shc`) | S6 stage 3 | S6 stage 5 |
| --- | --- | --- | --- | --- | --- |
| whole pass | 0.224, 0.349 | 0.848, 1.075 | 1.723, 2.905 | 2.215, 3.021 | 8.308, 11.056 |
| the fill's device match (rows' scoring in `shc`) | 0.053, 0.061 | 0.589, 0.638 | 0.293, 0.485 | 1.243, 1.491 | 6.582, 8.720 |
| particle buffer fill and reads | 0.018, 0.040 | 0.018, 0.053 | 0.200, 0.567 | 0.153, 0.389 | 0.155, 0.493 |
| particle preparation | 0.049, 0.090 | 0.055, 0.093 | 0.520, 0.653 | 0.251, 0.334 | 0.415, 0.413 |
| partial reconstruction (its reads apart) | 0.065, 0.092 | 0.081, 0.115 | 0.321, 0.668 | 0.275, 0.424 | 0.420, 0.577 |

- *The card serves three processes better than one.* At S6's stage 5 a part's device match takes 6.58 s while the
  other two parts run theirs; the one process needs 8.72 s for the same 30,000 particles (291 against 220
  microseconds a particle), and its submitting thread waits on the device for 7.3 of them: it is not the host that
  holds the queue. Three streams, more tiles ahead, or both, did not change it. Within one process the library
  executes the work of one submitting thread less densely than the card can take from three processes; nothing on
  SIMPLE's side of the binding moved that, and a change to mlx-fortran is outside the plan (a stop of its own).
- *Every serial stretch is three times as long.* Reads and the buffer fill (one reader), the per-batch device
  loops of preparation and insertion (one batch at a time, each waiting on its own results), and the partial
  reconstruction on the host in the `shc` stages (60 batches of 500 on 30 threads against three times 20 on 10:
  29 thread-seconds against 13.5) run once where three processes overlap them. Each would need what the match
  device's rows got here, device by device and step by step, and the first item would still stand.
- *Before the prototypes* the route as it is in the tree was 10 to 37 % behind (first look, one run, not quiet;
  `p2/p1_end`): S2 0.493 0.527 0.699 0.647 1.499 0.883 1.007 1.003 s; S6 3.396 4.001 4.608 7.874 15.995 s.

**By-products the maintainer may want whatever is decided** (in `src_p2_I1.patch`; none is in the tree).
- Rows submitted three tiles ahead help G3 too: G3 on the prototype build runs S6's dense stages at 3.46, 5.60 and
  10.4 s an iteration against 3.47 to 3.56, 5.57 to 5.96 and 11.3 to 12.5 s for Phase 1's quiet G3 runs, and the
  whole S6 run in 383 to 409 s against 378 to 418 s (these compare different chains: context, not a judgement).
- The master's pass in shared memory puts the nonuniform filter of a one-process run on the card: S2's late
  stages went from 0.88 to 1.50 s an iteration to 0.78 to 1.32 s in the first prototype run.
- The dense assignment on the team: S6's stage 5 in one process from 16.0 to 14.6 s an iteration with the two above.

**Not built, and why.** The lane lifetime and isolation tests with their plants (an omitted drain, a duplicate slot
claim), the forced small budget and failure-after-submission cases, the byte-for-byte comparison of lanes against
serial execution, the selected route in the tree, its key-off identity and the S1 reliability check: decision 5
excludes both layouts on time before any of them could matter, and under a stop nothing moves into the tree. The
prototypes' own checks are those listed under "What was built".

**Rulings applied.** R1 (the driver's probe alone before every build and run), R3 (the three arms are frozen
installs from the one mlx-fortran copy; G3 and I1 are one install), R5, R10 (the first look, the scans and the
prototype runs started without waiting; the comparison that decides waited for a quiet machine before every run).

**Files changed in this phase:** this note alone (`engine/fence.py check 2`). The working tree's sources are as
Phase 1 left them; `scripts/check_tree.sh` passes.

**Evidence** (under `scratch/keep`): `p2t/` (the twelve runs of the comparison, `layouts_table.txt`,
`gap_table.txt`), `m5/chainlogs/p2_layouts.log`, `p2_first_look.log`, `p2_v2_d3s1.log`; `p2/p1_end/` (first look:
the route as it is, at S2, S6, S1, and G3 at S2); `p2scan/` (the depth and stream scans at S2 and on S6's `shc`
stages, the second prototype's runs); `runs/p2_res_p2_I1`, `runs/p2_res_p2_I3`; source `src_p2` (now the I3 form),
patches `src_p2_I1.patch`, `src_p2_I3.patch`; installs `frozen/p2_I1`, `frozen/p2_I3`, the phase's start
`frozen/p2_start` (= `p1_end`); tools `p2_layouts.py`, `p2_gap.py`, `p2_scan.py`, `p2_shc_scan.sh`,
`part_times.py`; `phase2_start/`. The journal is `state/journal_phase_2.md`.

### Phase 2, closed: neither prototype part is faster on G3, nothing taken in (2026-12-21, M5 Ultra, run `gpu_whole_run_flow`)

**In short.** Ruling R12 was applied here for the first time: the plan was read whole again in its redesigned form
(decisions 14 to 16, Phases 2 to 7) and Phase 2 was closed as its new text says. The two parts of the prototype
that could help G3 were each built alone in production form on the working tree and timed on G3 at S2 and S6
against Phase 1's end. Neither is faster beyond noise, so **neither moved into the tree**: the working tree's
sources are Phase 1's end, byte for byte. The streams, the scan's environment knobs and the master's pass in the
shared-memory strategy were left as the plan says. The phase is **complete**.

**The two arms** (sources `src_p2a`, `src_p2b`, each the working tree with one file changed; patches
`src_p2a.patch` of 96 lines and `src_p2b.patch` of 183; installs `frozen/p2a`, `frozen/p2b`; the base is
`frozen/p1_end`; one mlx-fortran copy, `908978606`; both arms pass the fast gate, 15 of 15).
- *Rows ahead* (`pftc/mlx/simple_pftc_match_device_mlx.f90`): the tiles' rows are submitted up to three tiles ahead
  of the one collected, on the one stream, in a ring of four tiles. The rows beyond the two the load counts are
  taken only while they fit the work share beside the chunks in flight, so the demand and every refusal are as
  before. No stream, no knob, no constant changed.
- *The draw on the team* (`strategies/search/probabilistic/simple_eul_prob_tab.f90`, `assign_rows`): a row's mode,
  validity, temperature and keyed draw run on the team with a buffer a thread; the commit, the counters and the
  readouts follow in particle order. The team-against-one-thread check drafted for it (`p2_apply/test_b.py`) was
  not applied, since the part was not taken: whoever takes the patch takes the check with it.

**The rule, written in the journal before the runs.** A part is taken if its arm is faster than the base beyond the
base's noise in the time an iteration summed over the stages it acts in (rows ahead: every stage of two iterations
or more; the draw: the dense `prob` stages), at S2 or at S6, and not slower beyond noise at the other. The noise is
the difference of the base's first two runs over their mean (section 6).

**The timings** (seed 1; G3 `nparts=3 ncunits=3 nthr=10 mlx=yes`; three interleaved rounds: base, rows ahead, draw
at S2 then S6; then draw, rows ahead, base at S6 then S2; then rows ahead, base, draw at S2 and draw, base, rows
ahead at S6; every run waited for a one-minute load of at most 3, loads 2.45 to 3.00 at the starts;
`m5/chainlogs/p2_parts.log`, `p2_parts3.log`, runs `p2g/`, tables `p2g/parts_table.txt` (two rounds) and
`p2g/parts_table3.txt`, `tools/p2_parts.py`). The third round is section 6's one more round: after two, both S6
measures and the draw's S2 measure lay within the base's noise of the limit. No run was replaced or left out.
Time an iteration, medians of three; a difference is against the base's median.

| Point, stage (mode, references, box) | base, s | base noise | rows ahead, s | against base | draw on the team, s | against base |
| --- | --- | --- | --- | --- | --- | --- |
| S2, 1 (`prob_neigh`, 500, 88) | 0.421 | 4.2 % | 0.421 | +0.0 % | 0.426 | +1.2 % |
| S2, 2 (`prob_neigh`, 1,000, 88) | 0.417 | 3.8 % | 0.416 | -0.2 % | 0.418 | +0.2 % |
| S2, 3 (`prob`, 1,000, 88) | 0.558 | 0.0 % | 0.552 | -1.1 % | 0.547 | -2.0 % |
| S2, 4 (`prob`, 1,000, 88) | 0.498 | 1.6 % | 0.491 | -1.4 % | 0.485 | -2.6 % |
| S2, 5 (`prob`, 2,500, 88) | 1.131 | 5.2 % | 1.118 | -1.1 % | 1.105 | -2.3 % |
| S2, 6 (`prob_neigh`, 1,000, 88) | 0.652 | 2.0 % | 0.654 | +0.3 % | 0.644 | -1.2 % |
| S2, 7 (`prob_neigh`, 1,000, 88) | 0.818 | 1.5 % | 0.818 | +0.0 % | 0.814 | -0.5 % |
| S2, 8 (`prob_neigh`, 1,000, 88) | 0.798 | 0.5 % | 0.808 | +1.3 % | 0.805 | +0.9 % |
| S6, 1 (`shc`, 500 x 3, 88) | 2.314 | 0.9 % | 2.309 | -0.2 % | 2.326 | +0.5 % |
| S6, 2 (`shc`, 1,000 x 3, 100) | 2.735 | 1.5 % | 2.737 | +0.1 % | 2.697 | -1.4 % |
| S6, 3 (`prob`, 1,000 x 3, 108) | 3.534 | 1.2 % | 3.522 | -0.3 % | 3.453 | -2.3 % |
| S6, 4 (`prob`, 1,000 x 3, 120) | 5.664 | 14.9 % | 5.873 | +3.7 % | 6.490 | +14.6 % |
| S6, 5 (`prob`, 2,500 x 3, 128) | 12.665 | 21.0 % | 11.987 | -5.4 % | 13.487 | +6.5 % |
| S6, 6 (`prob`, 2,500 x 3, 128), one iteration, not judged | 27.775 | 27.6 % | 21.463 | -22.7 % | 30.330 | +9.2 % |

| Measure, s an iteration (the three runs; median) | base | base noise | rows ahead | against base | draw on the team | against base |
| --- | --- | --- | --- | --- | --- | --- |
| S2, every stage | 0.594 0.595 0.598; 0.595 | 0.1 % | 0.612 0.594 0.597; 0.597 | +0.4 % | 0.597 0.595 0.598; 0.597 | +0.3 % |
| S2, the dense `prob` stages | 0.670 0.690 0.684; 0.684 | 3.0 % | 0.691 0.683 0.685; 0.685 | +0.1 % | 0.678 0.681 0.673; 0.678 | -0.9 % |
| S6, every stage | 4.798 4.303 4.693; 4.693 | 10.9 % | 5.048 4.800 4.549; 4.800 | +2.3 % | 5.094 4.981 4.364; 4.981 | +6.1 % |
| S6, the dense `prob` stages | 6.868 5.915 6.925; 6.868 | 14.9 % | 7.294 6.340 6.555; 6.555 | -4.6 % | 7.441 7.226 6.548; 7.226 | +5.2 % |
| S6, the `shc` stages | 2.520 2.530 2.518; 2.520 | 0.4 % | 2.514 3.016 2.493; 2.514 | -0.2 % | 2.512 2.512 2.507; 2.512 | -0.3 % |

Whole runs, s: S2 base 65.0, 63.8, 66.6; rows ahead 67.9, 66.1, 65.3; draw 67.0, 66.3, 66.4. S6 base 446.9, 397.9,
406.6; rows ahead 464.7, 430.6, 395.5; draw 473.6, 464.1, 364.8.

**Verdicts.**
- *Rows ahead: left out.* Its measure is every stage: +0.4 % at S2 (noise 0.1 %) and +2.3 % at S6 (noise 10.9 %).
  In the `shc` stages, where it cut the rows' scoring wall 35 to 44 % in one process, it is -0.2 % on G3 (noise
  0.4 %): with three processes the card already has three queues, and a deeper queue in each adds nothing. This
  replaces the earlier entry's by-product line that rows ahead "help G3 too", which compared different chains.
- *The draw on the team: left out.* Its measure is the dense stages: -0.9 % at S2 (noise 3.0 %) and +5.2 % at S6
  (noise 14.9 %), neither beyond noise. The uncertainty, for the maintainer: in the dense stages that no outside
  load reached it is 2.0 to 2.6 % below the base (S2 stages 3 to 5, S6 stage 3; at S2's stages 3 and 4 and S6's
  stage 3 each of its three runs is below each of the base's), which is the size one would expect of a serial
  draw of a few hundredths of a second a batch. The rule's measure sums the stages, and S6's stages 4 to 6 decide
  it there. The rule was fixed before the runs and was not changed after them; the patch is kept.
- *Load from outside.* S6's stages 4 to 6 carry 15 to 28 % of base noise. The whole of it is the parts' table fill
  on the card, and by the clock it is a hump over rounds one and two whatever the arm (stage 5's fill, s: base
  8.18, rows ahead 8.99, draw 10.13, then draw 9.39, rows ahead 6.38, base 5.73); the order put the draw on the
  hump twice. A media-analysis daemon of the system (about 1.9 cores at 07:25, gone at 08:27) ran in that time.
  Round three ran after it (the draw's S6 run then 364.8 s), but the base's third run was slow there again
  (12.7 s at stage 5), so the late stages stay noisy and no verdict rests on a single one of them.

**Quality of the same runs, reported, not judged** (timing runs, one seed). S2 corrected FSC 0.143 at shell 49 or
51 in every run (base 49, 51, 51; rows ahead 51, 49, 49; draw 49, 49, 49). S6 corrected FSC at shell 64 in every
state of every run; labels (accuracy / ARI): base 0.8780 / 0.7124, 0.8659 / 0.6916, 0.7902 / 0.5626; rows ahead
0.8834 / 0.7228, 0.8538 / 0.6688, 0.8490 / 0.6565; draw 0.8631 / 0.6871, 0.8863 / 0.7164, 0.8457 / 0.6510. The
base's third run recovered two of the three states at accuracy 0.790, the lowest of this run's S6 runs on the
route Phase 1 delivered: one seed's runs do not repeat at more than one thread (Phase 0 found a span of 0.031,
this is 0.088), and Phase 7's block is where the route's labels are judged. Record checks pass on all eighteen
runs (`p2g/record_checks.txt`: every pass on the GPU route, seed 1, the MLX peak less the resident bytes at most
0.93 of the work share in every arm, the rows-ahead arm included).

**Exit.**
- *G3 timings and verdicts:* above.
- *The tree is Phase 1's end.* `git diff HEAD -- src cmake production scripts CMakeLists.txt` is byte for byte the
  diff frozen with `frozen/p1_end` (2,302 lines), and the Release tree's `simple_private_exec` has the checksum
  `71a4aad4...` of `frozen/p1_fin` and `frozen/p1_end`.
- *Key-off identity:* holds without a rerun, because no production source changed: Phase 1's identity ran on this
  binary (`simulated_workflow suite=6vxx` 189 files, streptavidin `solve3D` shared memory 139 payloads and
  `nparts=2` 144 payloads, the one-thread multi-state `shc` case, all identical to the base).
- *The fast gate:* Release with MLX, Debug with MLX and Release without MLX, each brought up to date (nothing to
  compile) and each 15 of 15 (`runs/p2_exit/`); `scripts/check_tree.sh` passes (21 checks).
- *The device result tests* on the Release tree with MLX: `gpu_route mlx=yes suite=polar_matching_device` 74 of 74
  checks, `gpu_route mlx=yes` whole 2,415 of 2,415 in 12 groups, `lib_polar_matching suite=fill_flow_matrix` 167
  of 167, `unit_pftc_align2D3D` 10,041 of 10,041 in 20 groups.
- *None of the left parts in the tree:* `rg -n "mlx_stream|mlx_new_stream|mlx_set_default_stream|
  mlx_default_stream|P2_DMAX|P2_SMAX|P2_DEPTH|P2_STREAMS|p2_depth|p2_streams|use_stream|prime_held|NROWS_MAX|
  submit_next|materialize_reprojection_model_pass" src scripts cmake production CMakeLists.txt` prints nothing
  (exit 1); `refine3D_inmem_strategy` has no `gpu_pass` component; the only `get_environment_variable` under
  `src/main/pftc`, `src/main/strategies` and `src/main/mlx` are the base's two SLURM reads in
  `simple_flex_tree_strategy.f90`.

**Decisions taken in this session.**
1. *Each part as an arm of its own, in production form.* The prototype's patch holds the parts together with the
   streams and knobs; a part is judged alone only if it is built alone, and what would move into the tree is then
   the code that was timed.
2. *Rows ahead bounded by the work share, the demand unchanged.* The load counts two tiles' rows as before; the
   third and fourth are submitted only where they fit beside the chunks in flight, so a job that was feasible stays
   feasible and the resource plan's charge is untouched.
3. *The third round for all three arms.* Rows ahead's S2 verdict after two rounds rested on a noise estimate of
   0.1 %, which the stages' own 0.0 to 5.2 % do not support; the round cost half an hour.
4. *No identity rerun.* See Exit: the proof is the byte-identical source diff and the binary's checksum.

**For the maintainer.**
- The draw on the team is a clean 183-line change worth about 2 % of a dense iteration where the card is quiet;
  it did not meet the rule. Taking it needs its team test (drafted) and the key-off identity runs.
- With both parts out, nothing of the one-process prototypes remains to carry: Phases 3 to 7 start from Phase 1's
  tree.

**Rulings applied.** R12 (first application: recorded here), R1 (the driver's probe alone before every build, run
and test), R3 (three frozen installs from one mlx-fortran copy, interleaved), R5, R10 (the comparison that selects
followed section 6; nothing else was measured).

**Files changed in this phase:** this note alone (`engine/fence.py check 2`).

**Evidence** (under `scratch/keep`): `p2g/` (the eighteen runs, `parts_table.txt`, `parts_table3.txt`,
`record_checks.txt`), `m5/chainlogs/p2_parts.log`, `p2_parts3.log`; sources `src_p2a`, `src_p2b`, patches
`src_p2a.patch`, `src_p2b.patch`, installs `frozen/p2a`, `frozen/p2b`; `p2_apply/test_b.py`; `runs/p2_exit/`
(the three fast gates and the device tests, `summary.txt`); tools `p2_parts.py`, `p2_exit.sh`. The journal is
`state/journal_phase_2.md`.

### Phase 3, the states assembled on their lanes (2026-12-21, M5 Ultra, run `gpu_whole_run_flow`)

**In short.** In a run of several states on the local queue's resident lanes the states are now assembled side by
side, each on a lane, by the master's own routine; the master keeps the project, commits the lanes' records and
makes the model. Decision 15's verdict: **the split stays**. The loop falls 19.3 % at S6 and 28.6 % at S7 against
the master's assembly (noise 1.1 % and 4.9 %), the iteration is 0.5 % and 12.3 % shorter, and S1 and S2, where the
master assembles as before, are unchanged. With `mlx=no` and one thread in every process the lanes' assembly gives
the master's files byte for byte in the multi-state case (with the nonuniform filter and the trailing chain), and
the three standard identity suites are identical to the base. A planted wrong dealing of states and a lane killed
during its assembly both stop the run with the lane, the job and its log. One part of decision 15 was not built: a
state's model stays in the master, because its band is decided from every state's FSC at the start of the next
iteration (first item of "Decisions taken", and "For the maintainer"). The phase is **complete**.

**What crosses states in the master's step** (recorded first, as the phase asks; read in `rec3D_master_exec`, the
strategy's `distr_execute_iteration` and the model's `read_filter_reproject_refvols`).
- *The assembly, before its loop over the states:* which states are empty (`find_empty_states`: the raw headers of
  every state and part; a state without particles is dropped only while another has some); the trailing rule's
  populations N(s), n(s) and realized fractions for every state (the particle field); the state weight set under
  `m_estimator=flex`; the frozen contexts of `solve3D_addon`; whether any particle was updated.
- *Inside one state:* nothing of another state. It reads the field (state, half, `updatecnt`, `sampled`), the
  project for the provenance stamps (the reference set's and the chain's), `params%vols(state)` for the support,
  `params%kfromto(2)` for one log diagnostic, the command line (`bfac`, `mirr`, and the in-process handshakes
  `trail_seed`, `frozen_*`, `final_halfmaps`, `sphere_fsc`), and the state's chain in the run's store.
- *After the loop:* the check that some state was written or carried; `res`, `res05` and `cfar` set on every
  particle by its state, and the field written to the project file; the raw files no reduction deleted; the
  matching low-pass limits handed out; `params%vols`, `vol<s>` on the command line.
- *After the assembly, in the strategy:* the one matching low-pass of the project, which is the finest of the
  populated states' limits (`filter_rec_nonuniform_maps`: the field's `lp`, `lp_est`); the populations; the FSC and
  volume entries of the `out` segment and its write; the FSC plots; the references adopted for the next iteration;
  the resolution fields refreshed from the FSC files; convergence; the matching low-pass refresh; the sigma2
  commit; the field's last write.
- *The model:* the state of best resolution and its low-pass estimate (`pick_lp_est_state`,
  `estimate_lp_from_refs`); one band for all states from every state's FSC (`set_bp_range3D`), decided at the start
  of the next iteration, after convergence and the low-pass refresh; one calculator and one file pair with one
  header for all states' sections, which every part reads whole (the Cartesian references likewise); the centring
  shift mapped into the field (one state only); the noise regularization's draws from the process's stream. Per
  state inside it: read, filter by the state's FSC, blend, project.
- *Project fields the master's step writes:* `res`, `res05`, `cfar` (assembly), `lp`, `lp_est` (the handoff and the
  refresh), the `out` segment's FSC and volume entries, then the particle field at the iteration's end.

**What was built** (all in the working tree).
- *One routine, called by the master or by a lane.* `rec3D_master_exec` takes the states to assemble (`states`), a
  team (`nthr`) and returns what it made of each state (`rec_state_outcome`: written or carried, the halves'
  particles, `res`, `res05`, `cfar`, the matching low-pass) instead of committing it. The commit is
  `commit_rec_states`, which the master's own assembly ends with as before and which the master calls on its
  lanes' records. `final_raw_file` moved to module level for it.
- *The lane's entry.* `run_refine3D_state_assembly(cline)` (the strategy module): the dealt state from the command
  line, the master's parameters otherwise, the whole project read from the file, the band from the iteration's
  model header, a pass of its own on the card (`master_gpu_pass%open(key, nshare)`, shared by the lanes that
  assemble at once), the one routine for its state on the lane's team, its bench record
  (`REC_ASSEMBLE_BENCH_PARTs.txt`), then the state's record (`rec_assembled_stateNN.txt`, each real with its bits)
  and its declaration. `run_refine3D_lane_close(cline)` writes the chains the lane holds at the stage's end.
- *What a lane holds between JOBs:* its trail store and the states of its first assembly, as module state of the
  strategy module (`lane_hold`): a lane process has no object that outlives a JOB.
- *The master.* `lanes_assemble` (when), `assemble_refine3D_on_lanes` (the merged field written, one job
  description a state with `state=<s>` and the master's own `mlx` key, the dealt schedule, the records read, the
  commit without a write, the one matching low-pass), `close_assembly_lanes` in `distr_finalize_run`. The master's
  pass expects no PCG where the lanes assemble.
- *The schedule.* `qsys_ctrl%schedule_dealt` (job j on lane `dealt_lane(j)` and on no other, a lane's jobs in
  their order, every lane at once, a bench record like a pass of parts), `qsys_env%schedule_dealt_jobs`,
  `runs_resident`, `dealt_lanes`.
- *The JOB.* The worker's program with existing keys: `prg=refine3D` with `state=<s>` and no `part` is a state's
  assembly, with neither the stage's end for the lane; `exec_refine3D_distr_worker` routes both on a resident
  lane only, and stops as before elsewhere. No new key, program, CMake target or environment variable.

**Decisions taken in this session** (the plan's fixed decisions stand; where the code made one impossible as
written, the smallest reading that keeps its purpose).
1. *The model stays in the master.* Decision 15 puts a state's model on its lane after the parts' pass. The model
   of the next iteration cannot be made there: its band is the master's all-states step of the next iteration
   (`set_bp_range3D` over every state's FSC, after convergence, the low-pass refresh and the annealing), and its
   sections are one file pair for all states that every part reads whole. A second round of JOBs an iteration would
   pay a JOB's fixed cost (0.04 s at box 88, measured here, to 0.5 s with the worker's whole toolbox) for a
   per-state part of 0.04 to 0.13 s (S6: the model is 0.07 to 0.33 s an iteration, of it the one file's write up
   to 0.15 s). The phase's own text keeps such a step in the master ("A step that needs all states at once stays
   in the master"). What a per-state model would need is listed under "For the maintainer".
2. *A lane's JOB is the worker's own program with existing keys* (`state` without `part`; neither for the stage's
   end), routed by the worker's commander: the file table's first choice, and no new program or key.
3. *When the lanes assemble* (`lanes_assemble`): resident lanes, a layout of the command line, several states and
   no `state=`, and none of the assembly's in-process handshakes on the master's command line. A planned layout
   (`nparts=0`) keeps the master's assembly until Phase 6 counts a state's assembly in a lane's demand: three
   assemblies at once take three times the host memory of one, and admission does not know it yet. The first
   iteration of a stage that seeds its chain (`trail_seed`) is the master's, since the handshake cannot ride in a
   job description; it writes the chain to files (trailing is off in that iteration), which the lanes' stores
   pick up, so no chain ever has two holders. A guard stops a master that would assemble a trailing iteration
   after its lanes did.
4. *The field is written before the lanes are sent, not after the assembly.* The lanes read the project file
   (decision 16), so the merged field must be in it; the write the assembly made at its end moves there, and the
   count of field writes an iteration is unchanged. `res`, `res05`, `cfar` and the matching low-pass reach the file
   with the iteration's last write. The final project is the same, byte for byte (identity below).
5. *A lane's hold is module state* of the strategy module. A wrong dealing is caught by the lane: a state it did
   not have at its first assembly stops it.
6. *The lanes' assembly uses the master's `mlx` key*, not the parts' (`yes` or `no`): under `auto` a step
   without room on the card runs on the host, as in the master. Each lane's pass has the share of the lanes that
   assemble at once.
7. *The multi-state identity case* is the labels route of `multistate_workflows` (three states, `refine=prob`,
   3,000 simulated particles) run by hand as `refine3D nparts=2 ncunits=2 nthr=1 ncpus=1 mlx=no` on the local
   queue: two lanes, so lane 1 assembles states 1 and 3 one after the other. Three variants: plain; with
   `trail_rec=yes update_frac=0.5` (the lanes hold the chains and write them at the stage's end); with the
   nonuniform filter added.

**Decision 15's timing** (arms: `frozen/p1_end`, the master's assembly at Phase 2's end, and `frozen/p3_a`, the
states on their lanes; one mlx-fortran copy, `908978606`; G3 `nparts=3 ncunits=3 nthr=10 mlx=yes`, seed 1; two
interleaved rounds: S6 master, lanes; S7 master, lanes; then S7 lanes, master; S6 lanes, master; every run waited
for a one-minute load of at most 3, loads 2.45 to 2.98 at the starts; `m5/chainlogs/p3_lanes.log`, runs `p3g/`,
table `p3g/lanes_table.txt`, `tools/p3_lanes.py`). The rule was written in the journal before the runs: per run
and point, the loop's time an iteration over the stages of two iterations or more (stage values weighted by their
iterations; the loop is the model, the assembly and the slowest part's reference preparation and partial
reconstruction; in the lanes' arm the assembly is the master's wall from the field's write to the last record
committed), medians of two, the noise the two master runs' difference over their mean; the split stays if the loop
falls beyond the noise at S6 and at S7 and no point's iteration is more than 5 % slower.

| Measure, s an iteration (the two runs; median) | master's assembly | noise | states on their lanes | change |
| --- | --- | --- | --- | --- |
| S6, the loop | 1.517 1.534; 1.526 | 1.1 % | 1.234 1.227; 1.231 | -19.3 % |
| S6, the master's step (model and assembly) | 1.043 1.056; 1.049 | 1.2 % | 0.754 0.747; 0.751 | -28.5 % |
| S6, the iteration | 4.641 4.684; 4.662 | 0.9 % | 4.570 4.704; 4.637 | -0.5 % |
| S7, the loop | 2.394 2.281; 2.338 | 4.9 % | 1.672 1.665; 1.669 | -28.6 % |
| S7, the master's step | 1.726 1.666; 1.696 | 3.6 % | 1.027 1.007; 1.017 | -40.0 % |
| S7, the iteration | 5.310 5.200; 5.255 | 2.1 % | 4.651 4.564; 4.607 | -12.3 % |
| S1, the iteration (control, one run an arm) | 0.850 | | 0.815 | -4.0 % |
| S2, the iteration (control, one run an arm) | 0.605 | | 0.598 | -1.3 % |

By stage (medians of two; iterations of the two master runs; of the two lanes runs):

| Point, stage (mode, references, box) | its | master's step: master, s | lanes, s | change | loop: master, s | lanes, s | iteration: master, s | lanes, s | change |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| S6, 1 (`shc`, 500 x 3, 88) | 20,20; 20,20 | 0.728 | 0.569 | -21.9 % | 1.164 | 1.009 | 2.314 | 2.171 | -6.2 % |
| S6, 2 (`shc`, 1,000 x 3, 100) | 20,19; 19,20 | 0.790 | 0.577 | -26.9 % | 1.257 | 1.044 | 2.742 | 2.524 | -8.0 % |
| S6, 3 (`prob`, 1,000 x 3, 108) | 17,17; 17,17 | 0.972 | 0.683 | -29.6 % | 1.329 | 1.028 | 3.504 | 3.211 | -8.4 % |
| S6, 4 (`prob`, 1,000 x 3, 120) | 15,15; 15,15 | 1.140 | 0.823 | -27.9 % | 1.607 | 1.291 | 6.037 | 5.890 | -2.4 % |
| S6, 5 (`prob`, 2,500 x 3, 128) | 12,12; 12,12 | 2.003 | 1.343 | -33.0 % | 2.740 | 2.114 | 11.616 | 12.636 | +8.8 % |
| S6, 6 (`prob`, 2,500 x 3, 128), one iteration, not judged | 1,1; 1,1 | 0.560 | 0.553 | -1.2 % | 0.952 | 0.952 | 23.825 | 25.263 | +6.0 % |
| S7, 1 (`prob_neigh`, 1,000 x 3, 88) | 3,3; 3,3 | 0.899 | 0.520 | -42.2 % | 1.209 | 0.842 | 3.296 | 2.974 | -9.7 % |
| S7, 2 (`prob_neigh`, 1,000 x 3, 160) | 2,2; 2,2 | 2.891 | 1.763 | -39.0 % | 4.029 | 2.909 | 8.195 | 7.056 | -13.9 % |
| S7, 3 (`prob_neigh`, 1,000 x 3, 160), one iteration, not judged | 1,1; 1,1 | 0.471 | 0.438 | -6.9 % | 1.044 | 1.008 | 6.118 | 6.056 | -1.0 % |

Whole runs, s: S6 master 429.3, 428.2, lanes 418.0, 438.8; S7 master 447.2, 442.0, lanes 440.6, 440.8 (six
refinement iterations in a run of seven and a half minutes); S1 104.6 against 96.8; S2 64.3 against 66.5.

**Verdict (decision 15): the split stays.** The loop falls 19.3 % at S6 (seventeen times the noise) and 28.6 % at
S7 (six times); no point's iteration is slower by the rule's measure (S6 -0.5 %, S7 -12.3 %, S1 -4.0 %, S2
-1.3 %); no measure lies within the noise of its limit, so no third round was run.
- *What the gain is made of.* At S6's box 128 the three states' assembly was 1.43 s in the master on 30 threads
  (0.48 s a state); on the lanes one state takes 0.71 s on 10 threads beside the two others, and the three are
  done in 0.74 s. A state is half as fast on a lane, three run at once, and the master's step keeps what is not
  a state's: the model (0.07 to 0.33 s) and about 0.25 s of field write, records, plots, convergence and `out`.
  A JOB's fixed cost on a lane is 0.04 s at box 88 (the project read and the parameters, not the worker's
  toolbox).
- *S6's stage 5 is 8.8 % slower per iteration in the lanes' runs, and it is workload, not the card.* The parts'
  table fill there follows the size of the refined set, which is a search budget of the run's own trajectory
  (`fill refined refs per particle` medians: 100 and 98 in the master runs, 114 and 136 in the lanes runs). On the
  unchanged base that number spreads from 72 to 126 between runs of one seed (Phase 2's three `p1_end` runs: fills
  6.1 to 9.0 s), and the card's time for it is the same in every run of every arm: 6.9 to 8.6 s a million refined
  references (lanes 6.9 to 7.2). This corrects Phase 2's entry, which read S6's late-stage spread as load from
  outside alone. Two lanes runs both on the high side is not evidence of a shift; Phase 7's block is where it
  would show.

**Quality of the same runs.** S7 corrected FSC 0.143 shells 75, 74, 47 in all four runs. S6 corrected FSC at shell
64 in every state of every run; labels (accuracy / ARI): master 0.8564 / 0.6728, 0.8531 / 0.6669 (three of three
states); lanes 0.8042 / 0.5735 (two of three), 0.8636 / 0.6864 (three of three). The low run is inside the
spread of one seed on the master's assembly (Phase 2: 0.790 to 0.886 over nine runs, two of them at two of three
states), which is the route's own repeat spread the exit asks for; the labels are judged in Phase 7's block. S1
corrected shells 90 and 89, S2 49 and 49 (the master assembles there in both arms). Record checks pass on the S1,
S2 and S6 runs (`p3g/record_checks.txt`).

**Identity** (key off: `mlx=no`, every process one thread).
- *The multi-state case against the master's assembly* (`tools/p3_ms_hand.sh`, compared by
  `tools/identity_ms.sh`: every map after its header, the FSC files, the trailing chain's files, `sigma2_state.bin`
  outside its layout digest, the label files, the diagnostics without their timings and team sizes, the provenance
  records and the project's `ptcl3D` and `out` records without the run directory; base `frozen/p1_end`, new
  `frozen/p3_a`; `runs/p3_ms/cmp_id*`):
  - with the nonuniform filter and the trailing chain, `ncpus=1` (the plan's configuration: the master's team is
    one thread too), four iterations: 113 payloads, **identical**;
  - plain, four iterations: 86 payloads, identical; with `trail_rec=yes update_frac=0.5`, five iterations: 105
    payloads, identical. These two ran without `ncpus=1`, so the base's master assembled on 30 threads and the lane
    on one, and they are identical even so.
  - *One comparison failed first and is explained, not rerun away.* The nonuniform case without `ncpus=1` differed
    in 68 of 113 payloads. The cause was found before any rerun: the nonuniform filter's results depend on the
    team, and my command had left the base's master on 30 threads. Shown on the base alone: `p1_end` with
    `ncpus=1` against `p1_end` without differs in 68 of 113 payloads too (`cmp_idC_base_vs_idD_base`). At one
    thread in every process, which is what the plan's identity asks, the case is identical (the first item).
  - The comparison tool was completed after the first look at the plain case to drop what Phase 0's exclusions
    drop: timings and team sizes inside `*_diagnostics.txt`, the run directory inside `*.provenance`. The maps,
    FSC, chain, sigma2 and label files and the project records were byte-identical at that first look.
- *The standard suites on the final production code* (`frozen/p3_a`; the Release tree's `simple_private_exec` has
  its checksum `abcf42e1...` after every later rebuild): `simulated_workflow suite=6vxx` 189 files identical to the
  base (`cmp_p3_6vxx`); streptavidin `solve3D` at `nparts=2` 144 payloads identical (`cmp_p3_strep_np2`);
  streptavidin `solve3D` in shared memory 139 payloads, identical (`cmp_p3_strep_shm`). No single-state run
  assembles on the lanes: these hold the master's own path, which now ends in `commit_rec_states`.
- *Not covered by a run:* a state that empties (dropped, its maps carried) on the lanes' route. The lane runs the
  master's own code for it and reads the same raw headers; no identity case has such a state.

**Tests added, each shown to fail on a plant** (plants in a scratch copy of the tree, `plants/p3/plant.py`,
`plants/p3/plants.log`; none entered the repository).
- `unit_parallel`, suite `qsys control`, `test_dealt_lane` (fast gate): the dealing rule. Plant (job j dealt to
  the lane after its own): 2 of 88 checks fail.
- `test=forked_process`, `case_dealt_jobs` and `case_dealt_lane_killed` (fixture lanes under a supervisor): three
  dealt jobs on two lanes, twice: each job on its lane in both rounds, lane 1's second job waiting for its own
  lane while lane 2 is free, a lane's jobs in order; a lane killed inside a dealt job fails the round with the
  lane and the kind of job. 235 of 235 (203 before). Under the same plant six checks of `case_dealt_jobs` fail.
  (That run then went down with its runner: my new case killed pid 0, its own process group, when no lane had
  entered its job. The kill is guarded now; the older `case_lane_killed_sibling_held` has the same unguarded line
  and was left as it is.)
- `unit_reconstruction`, suite `state assembly record` (new tester `simple_rec3D_exec_tester.f90`, fast gate): the
  record's round trip to the bit for two sets of values and the record gone once read; in child processes, a
  record of the iteration before, of a later iteration and a missing record stop the reader, its own record is
  read. 16 of 16. Plants: the reader taking a real from its printed decimals fails 1 of 16; the reader not
  checking the iteration fails 2 of 16.
- *A planted wrong dealing of states* (the master sends, from the second lanes' iteration on, each lane the next
  lane's state; the labels case on three lanes; `runs/p3_ms/plant_dealing`): every lane stops with "state s was
  dealt to another lane before: this lane does not hold what its assembly left", and the master ends with
  "RESIDENT PASS 4 OF STATE ASSEMBLY FAILED: lane 2 (pid 40069) ended while running part 2 (... log
  RESIDENT_DEALT_2.log)", status 1, no process left.
- *A lane killed during its assembly* (a planted 20 s wait inside the second assembly of state 2, the lane killed
  with signal 9 three seconds into it; `runs/p3_ms/plant_kill`): the master ends within a second with "RESIDENT
  PASS 4 OF STATE ASSEMBLY FAILED: lane 2 (pid 40326) ended while running part 2 (...)", status 1; its other lanes
  are stopped and reaped; the iteration is not committed.
- Workflows on the final build: `test=multistate_workflows suite=assignment nthr=4` (the registered entry) passes
  in 97.7 s; `suite=labels_public nparts=3 nthr=4 mlx=no maxits=3` passes with the states on three lanes; the
  labels case on G3 with `mlx=yes`, the trailing chain and the nonuniform filter runs its four iterations with
  assemblies of 0.31 to 0.58 s and the chains written by the lanes' close.

**Gates on the final tree.** Release with MLX, Debug with MLX and Release without MLX: built (no warning), fast
gate 15 of 15 each (`builds/*.logs/p3_*`); `scripts/check_tree.sh` passes (21 checks; it notes the new tester as
a source file that is not tracked yet). Release with MLX (`runs/p3_exit/summary.txt`): `gpu_route mlx=yes suite=
device_lifetime` 173 of 173 (the master's pass, whose `open` changed), `gpu_route mlx=yes` 2,415 of 2,415 and
`mlx=auto` the same, `unit_parallel` 808 of 808, `unit_reconstruction` 2,992 of 2,992 in 29 groups,
`lib_polar_matching suite=fill_flow_matrix` 167 of 167; Debug: `unit_parallel` 808 of 808, the record suite 16 of
16. No CUDA text changed in this phase. One fast gate run on the Release tree failed outside this phase's code
(`unit_core`, `syslib`, "stat: stored access time", 1 of 146: the check reads a file's access time twice, and
something read the file between while the identity runs and builds kept the machine busy); the suite passed three
times in a row afterwards and the whole gate again on the three trees. The failed log is kept
(`builds/wt_rel_mlx.logs/p3_fast_gate_atime_failure.log`).

**Exit items.**
- *The multi-state key-off case byte-identical to the master's assembly in every scientific payload, and the
  identity suites:* Identity, above.
- *Under `mlx=yes`, S6 and S7 records equal to the master's assembly within the route's own repeat spread:*
  Quality, above (S7 the same shells in all four runs; S6 shell 64 everywhere, labels inside the spread of one
  seed on the master's assembly).
- *A planted wrong dealing of states and a lane killed during its assembly both caught:* Tests, above.
- *Decision 15's timing at S6 and S7:* the split stays.
- *S1 and S2 unchanged against Phase 2's end:* the master assembles there as before (no lanes' assembly in either
  run's log); iteration -4.0 % and -1.3 %, corrected shells 90 against 89 and 49 against 49, one run an arm.

**For the maintainer.**
- *The model is not on the lanes* (decision 1 above). What a per-state model on its lane would need: the band
  before the lane makes it (a second round of JOBs after the master's all-states steps, or sections on the full
  band cut by the master), a file a state (the parts read one pair for all states today), and the cases whose
  filter depends on the next iteration's `lp` or on the process's random stream kept in the master. Its ceiling
  at these sizes is the per-state part of the model, 0.04 to 0.13 s of an iteration at S6. Phase 4 feeds the
  model from the state's holder "wherever a state is assembled": with the model in the master that is the
  single-state route only, unless the model moves; this is the first thing Phase 4 has to settle.
- *The nonuniform filter's results depend on the team* (found by the identity case, on the base). So the lanes'
  assembly differs from the master's in rounding at several threads, where a lane's team is 10 and the master's
  30; at one thread they are identical.
- *The master's assembly runs on every core at `nthr=1`* unless `ncpus=1` is given (`rec3D_master_nthr`): an
  identity run by hand without it compares teams, not code.
- *A state's assembly on a lane is half as fast as in the master* (0.71 against 0.48 s at box 128): ten threads
  instead of thirty, and three states on the card at once. The gain is the three at once; with more lanes than
  states nothing more is gained, with more states than lanes a lane takes its states in turn.
- *Planned layouts (`nparts=0`) keep the master's assembly* until Phase 6 counts a state's assembly in a lane's
  demand; A0 is therefore unchanged by this phase.
- *The first iteration of a stage that seeds its chain is still the master's* (the handshake is in-process).
  Carrying it to the lanes needs a file or a key; neither was added.
- *The generated code map* (`AI_notes/specification`) does not know the new tester module; the two commands of
  `AI_notes/README.md` regenerate it. Not run here: the map is outside the phase's files.
- Skills that describe the master's assembly as the only one (`simple-refine3d`,
  `simple-main-strategies-parallelization`, `simple-main-volume`) do not name the lanes' route; proposed: one
  paragraph each from the policy's "The states on their lanes", after the read.

**Rulings applied.** R1 (the driver's probe alone before every build, test and run), R3 (two frozen installs from
one mlx-fortran copy, interleaved), R4 (rows added to the file table before their files were edited:
`src/defs/simple_refine3D_fnames.f90` and `simple_defs_qsys.f90` for the record's and the dealt job's names;
`strategies/search/simple_matcher_refvol_utils.f90` for the exported header reader;
`commanders/test/simple_commanders_test_class.f90` for the new tester's suite row; `ui/` was in the table), R5,
R10 (smokes and identity runs started without waiting; the comparison that selects followed section 6).

**Files changed in this phase** (19; `engine/fence.py check 3`): `src/main/strategies/parallelization/`
`simple_rec3D_exec.f90`, `simple_refine3D_strategy.f90`, `simple_master_gpu_pass.f90`, new
`simple_rec3D_exec_tester.f90`; `src/utils/qsys/` `simple_qsys_ctrl.f90`, `simple_qsys_env.f90`,
`simple_qsys_ctrl_tester.f90`, `simple_qsys_resident_tester.f90`; `src/main/commanders/simple/`
`simple_commanders_refine3D.f90`; `src/main/commanders/test/simple_commanders_test_class.f90`;
`src/main/ui/simple_test/simple_test_ui_class.f90`; `src/main/strategies/search/simple_matcher_refvol_utils.f90`;
`src/defs/simple_refine3D_fnames.f90`, `simple_defs_qsys.f90`; `scripts/tools/plot_refine3d_bench.py`;
`AI_notes/policies/3D/refine3D_policy.md` (sections 4, 9 "The states on their lanes", 11.1),
`mlx_backend_policy.md` (the pass of a lane), `layering_and_project_ownership_policy.md` (sections 5 and 8); this
note.

**Evidence** (under `scratch/keep`): `p3g/` (the twelve runs, `lanes_table.txt`, `record_checks.txt`),
`m5/chainlogs/p3_lanes.log`; `runs/p3_ms/` (the prepared start, the identity pairs `idA` to `idD` with their
comparisons `cmp_id*`, the smokes, `assign`, `plant_dealing`, `plant_kill`); `runs/p0_identity/p3_a_*` and
`cmp_p3_*`; `runs/p3_exit/`, `runs/p3_forked/`, `runs/p3_unit_rec/`; `plants/p3/` (`plant.py`, `run_plants.sh`,
`run_plants2.sh`, `plants.log`); installs `frozen/p3_a` (the final production code) and `frozen/p3_start`
(= `p1_end`); `phase3_start/`; tools `p3_build.sh`, `p3_ms.sh`, `p3_ms_hand.sh`, `identity_ms.sh`, `p3_lanes.py`.
The journal is `state/journal_phase_3.md`.

### Phase 4, a state's operators and base pair kept on the card (2026-12-21, M5 Ultra, run `gpu_whole_run_flow`)

**In short.** Wherever a state is assembled, both halves' finalized operators now stay on the PCG device from their
finalize to their last solve, a cold start is made on the card, and the base pair stays on the card for the
nonuniform filter's device, which takes it after checking it against the host's copy. A state's assembly sends 32 %
less and fetches 51 % less at box 364 (17.1 to 11.7 GB, 3.8 to 1.9 GB; about the same shares at boxes 256 and 162),
and every remaining fetch is accounted under decision 8. The kept route changes no rounding: its solutions and the
filter's labels and costs equal the stepwise route's to the bit in the device tests, the final FSC shells are the
same in every pair of runs, and the key-off identity suites and the multi-state case are byte-identical. Seven
planted defects are each caught. In time the change is small: no point's iteration moves beyond its noise (S1 -0.9
%, S3 -0.9 %, S6 -0.5 %, S5 -4.7 % inside a 17 % spread of its controls), and the assembly's own record at box 364
falls 3.7 %. **Not built**: FSC, cFAR and the mask correction on the card, and the model fed from the card; they
stay on the host's copies and the written maps, with the numbers and reasons under "Not built" and "For the
maintainer". The phase is **complete** with that deviation.

**What was built** (one routine, `rec3D_master_exec`: the master at one state and a lane at several run the same
code).
- *Both halves' operators stay on the PCG device from their finalize to their last solve.* The device has two slots
  (`REC_HELD_SLOTS`, even and odd). A half's finalize leaves in its slot the right-hand side before its support,
  already times the inverse envelope (`fold_rhs_held`), the calibrated kernel (`finalize_kernel_held`), the
  preconditioner and the solve's envelope (`hold_weights`); nothing of them comes back, and the host no longer holds
  a kept right-hand side or kernel (the reconstructor's host routines that would read one stop). Every solve of the
  half (on the sphere, on its support, the regularized twin's diagnostic) loads from the slot (`load_held`): the
  host sends the soft window, from which the device makes the support, the prior of a coupled solve and a warm
  start. Before, every solve uploaded the right-hand side, the kernel, the envelope, the preconditioner, the mask
  and the start again.
- *A cold start is made on the card* instead of uploading a volume of zeros.
- *The preconditioner is sent again only when the host rebuilt it* (the prior attached, the ridges folded: a
  generation count on the reconstructor), and the ML diagnostic's two kernel sums come back as line sums
  (`held_kernel_sums`, 8 MB a state at box 364) instead of the host keeping the kernel.
- *The base pair stays on the card for the nonuniform filter* (the plan's holder, 8 bytes a voxel a state). At the
  finish of an iteration's base solve the device keeps the map as the host ships it, the window times the solution
  (`finish_kept`), in the existing array holder (`gpu_array`), which the assembly owns. The filter's device takes
  the pair from the holders instead of an upload (`kept_even`, `kept_odd` of `bank`) after three checks: the holder
  is this library's, of the pair's box, and equal to the host's copy to the bit on the line through the box's
  centre, fetched for it (n floats a map). A holder that fails one stops the run. The assembly releases the pair
  after the filter.
- *A slot is named by a token* it gets with its right-hand side; a kept step or a load under another token stops
  the run ("the slot keeps another operator than the caller's").
- *The fit* (decision 7; a job that fitted before still fits): the device keeps only when the kept bytes
  (`rec_device_held_bytes`: at box 364 4.45 GB, at box 256 1.55 GB) fit in the budget's room beside the solve's
  peak and, under the nonuniform filter, beside its bank (`allow_rec_hold`; the master's pass asks through
  `hold_rec_operators`). They are on the budget while they live and are released with the assembly, before the
  model's projector is fitted. Without the room, and under the atomicity prior (its fits and re-solves read the
  host's arrays), the assembly takes the stepwise route as before and says so in the log. In this phase's runs
  every assembly kept its operators (S1 112 assemblies, S3 12, S5 7; S6 on its lanes).
- *No kernel text changed*: the kept steps are the device's existing graphs with their results left on the card,
  so `scripts/mlx_cuda_text.py` has nothing new to check.

**The transfer ledger, before and after** (a state's assembly at the point's largest box, medians over its
iterations, MB; `tools/p4_ledger.py` on the assembly's records; before = Phase 3's end `frozen/p3_a`, after =
`frozen/p4_c`; the bytes are counts, the same in every run of a build).

| Step | S5, box 364: sent | fetched | S3, box 256: sent | fetched | S1, box 162: sent | fetched |
| --- | --- | --- | --- | --- | --- | --- |
| base finalize | 4,643 → 6,576 | 1,933 → 0 | 1,617 → 2,290 | 673 → 0 | 411 → 582 | 171 → 0 |
| base solve (four solves) | 9,277 → 772 | 799 → 799 | 3,230 → 268 | 282 → 282 | 820 → 68 | 73 → 73 |
| regularized finalize | 0 → 1,548 | 0 → 8 | 0 → 539 | 0 → 4 | 0 → 137 | 0 → 2 |
| regularized solve | 1,933 → 1,933 | 386 → 386 | 673 → 673 | 134 → 134 | 171 → 171 | 34 → 34 |
| nonuniform filter | 1,254 → 869 | 661 → 661 | 571 → 436 | 319 → 319 | 145 → 111 | 81 → 81 |
| a state | 17,107 → 11,697 (−32 %) | 3,780 → 1,855 (−51 %) | 6,090 → 4,207 (−31 %) | 1,409 → 740 (−47 %) | 1,546 → 1,068 (−31 %) | 359 → 190 (−47 %) |

The base finalize now sends the preconditioner and the envelope it used to send at the first solve; the
regularized finalize sends the preconditioner again after the prior is attached.

*Every remaining fetch, under decision 8* (box 364, 1,855 MB a state):
- 799 MB, the four base solutions (193 MB each) with the scalar driver's line sums: the pair on the sphere, from
  which the host computes the FSC, cFAR and the mask correction and makes the average it writes
  (`*_sphere_avg`) and displays; the pair on the support, which it validates and writes (the `_unfil` pair, and
  the shipped pair when no regularized pair is made).
- 386 MB, the regularized pair's closed form (a volume a half), which the host windows, validates and writes.
- 8 MB, the kernel sums' line partials of both halves, for the prior's diagnostic the host writes.
- 661 MB from the filter: the label field (193 MB) and the costs on the support, on which the host decides the
  noise level's consequences, the segmentation and the Potts labels; the composed pair (386 MB), which it writes;
  the two lines of the kept pair's check (3 kB).
One of them decision 8 does not itself require: one of the two halves on the sphere would not have to come back
if the FSC, cFAR and the mask correction were computed on the card and only the average returned (193 MB of
1,855). It comes back because those three are the host's (next item).

*What is still sent* (box 364, 11,697 MB): the two packed half lattices 3,095 and kernels 1,548 (the sums the
parts wrote, reduced by the host); the preconditioner 1,548 and again 1,548 after the prior; the regularized
twin's Fourier factor 1,548 and start 386; four windows 772; the filter's tapered pair, support, shells and the
regularized pair 869; envelopes 386.

**Not built, with the numbers** (the phase's text: "feed FSC, cFAR, mask correction, NU and the model from the
holder"; decided unattended, reasons in the journal of 2026-12-21).
- *FSC, cFAR and the mask correction stay the host's, on the copies fetched once.* On the card they need a new
  device (two to six transforms of the pair, shell sums, the cone sums over the directions, the phase
  randomization beyond a shell with the host's random stream) with its own references. Their host cost at box 364
  is inside the 0.46 s the base-solve group keeps beyond its four solves, and no fetch but the one half named above
  would go, since the host writes and displays what they are computed from. Their results decide the band and
  convergence, so a rounding change there is not a small one to verify. Left for the maintainer's decision.
- *The model is not fed from the holder.* The model is the master's and is made at the start of the next
  iteration from the written maps (Phase 3: its band is decided from every state's FSC there). At one state its
  read and filter is 0.2 s of a 29 s iteration at box 364 and its upload 386 MB; the projection itself (3.7 to
  4.8 s) is the kernel's and not this phase's.
- *The filter's tapered pair and the regularized pair are still uploaded* (the taper is the host's edge profile;
  the regularized pair's last step is the host's window). *The preconditioner and the twin's factor are made by
  the host* from the density's shell passes and sent (4.6 GB of the 11.7 GB a state at box 364): the largest part
  of what is still sent, and the place to look next if the assembly's transfers matter.

**Tests and plants.**
- *Kept against loaded* (`test_rec_device_held`, in the reconstructor's tester, run by `gpu_route mlx=yes
  suite=pcg_reconstruction`): two operators in the device's two slots, each solved kept and loaded: the base solve
  (cold start), the solve on another support (the mask from the window) and the regularized solve (a
  preconditioner rebuilt by the host, a warm start) give the same solution **to the bit**; the prior's statistics
  equal, the kernel sums within 1e-5. Equal at its first run.
- *The kept pair to the filter* (`test_kept_pair_bank`, same suite): the bank from the pair the PCG device left
  gives the uploaded pair's labels, gap and costs to the bit and sends 8 n³ bytes less; the halves swapped, one
  half alone and a pair of another box are refused; a device not allowed to keep leaves no map.
- The suite: 87 of 87 (59 before the phase); the phantom's maps through the kept route are 1.8494e-6 from the CPU's
  (bound 6e-6), the number before the phase.
- *Plants* (`plants/p4/plant.py`, a scratch copy of the tree, Release with MLX, each compiled from clean objects;
  `plants/p4/plants.log`), every one caught by the suite: the first slot's kernel whatever the slot (11 checks
  fail); the kept kernel without its scale (18); a rebuilt preconditioner not sent again (8); every kept load
  started cold (8); the support taken as the whole box (16); the kept map without its window (4: the filter's
  check refuses it); the filter's check removed (1: the swapped halves are taken). The other slot's kernel at a
  load stops in the library on an empty array. Clean before and after: 87 of 87. The plants' first chain was void
  from its third plant on (a file restored with its old time was not compiled again, so the plant before stayed in
  the object); the runner now touches the plantable files, and the log keeps both.
- *The master flow's references* (`master_step_reference`, its four fixtures read in place, `suite=all` and
  `suite=plants`): pass on all four (24, 39, 24, 39 passes; the plants 15 each).
- *Suites on the final trees* (`runs/p4_checks/summary.txt`): Release with MLX `gpu_route mlx=yes` 2,443 of 2,443
  and `mlx=auto` 2,443 of 2,443; `unit_reconstruction` 2,992; `unit_parallel` 808; `fill_flow_matrix` 167. Debug
  with MLX: `pcg_reconstruction` 87, `device_lifetime` 173, `nu_filter_device` 11. Release without MLX:
  `gpu_route mlx=auto suite=pcg_reconstruction` 25, `unit_reconstruction` 2,992.
- *Gates*: the three trees built without a warning, fast gate 15 of 15 each; `scripts/check_tree.sh` passes
  (`mlx_seam` among its checks); the fence: 14 files, each on the table.

**Runs** (section 5, row 4: G3 seed 1 at S1, S3, S5 and S6, one run an arm, each started at a one-minute load of
at most 3; control `frozen/p3_a`, candidate `frozen/p4_c`, interleaved in one block; per iteration at the point's
largest box, seconds).

| Point (box) | Run | Iteration | Loop | Model and assembly | Assembly's record | FSC shells, direct 0.5 / 0.143; corrected |
| --- | --- | --- | --- | --- | --- | --- |
| S1 (162) | control | 2.305 | 1.973 | 1.655 | 1.459 | 75 / 87; 90 |
| S1 (162) | candidate | 2.285 | 1.952 | 1.632 | 1.435 | 75 / 87; 90 |
| S3 (256) | control, two runs | 9.240, 9.333 | 8.623, 8.720 | 7.437, 7.466 | 6.823, 6.852 | 76 / 87; 93 |
| S3 (256) | candidate | 9.206 | 8.589 | 7.393 | 6.771 | 76 / 87; 93 |
| S5 (364) | control, three runs | 32.408, 28.620, 33.967 | 29.458, 26.153, 31.327 | 21.531, 19.300, 22.016 | 15.691, 15.477, 15.651 | 50 / 67; 22 |
| S5 (364) | candidate, two runs | 29.829, 31.941 | 27.391, 29.029 | 20.068, 21.545 | 14.786, 15.346 | 50 / 67; 22 |
| S6 (128, three states on lanes) | control | 14.130 | 2.010 | 1.292 | | corrected 64, 64, 64 |
| S6 (128, three states on lanes) | candidate | 14.066 | 1.971 | 1.250 | | corrected 64, 64, 64 |

- S1: iteration −0.9 %, loop −1.1 %. S3: the candidate is 0.9 % below the controls' median, the two controls 1.0 %
  apart: unchanged. S6: iteration −0.5 %, loop −1.9 % (one run an arm); labels against the truth (accuracy / ARI)
  0.8542 / 0.6696 control, 0.8731 / 0.7038 candidate, inside the route's spread of one seed (0.790 to 0.886 over
  Phase 2's nine runs).
- S5: three control runs (the phase start's, and one each side of the candidates) and two candidate runs, after the
  one extra round section 6's rule gives when a measure is within the noise of a limit (fixed in the journal before
  it ran). The controls' iterations are 32.4, 28.6 and 34.0 s, 17 % apart: the parts' reconstruction (4.7 to 7.0 s)
  and the model's projection (2.2 to 4.9 s) vary between runs of one build. The candidates' are 29.8 and 31.9 s: 4.7
  % below the controls' median and inside their spread. The assembly's own record repeats better: 15.69, 15.48 and
  15.65 s control, 14.79 and 15.35 s candidate (-3.7 % at the medians, the candidates 3.7 % apart).
- The final resolution is the same shell in every pair of runs, direct and corrected, at S1, S3 and S5, and the
  corrected shell 64 in every state at S6. The kept route changes no rounding against the stepwise route: the
  crop times the inverse envelope, the support and the kernel's scale are the same single-precision products on
  the card as on the host, and the device tests find its solutions and the filter's labels and costs equal to the
  bit. (Section 5's row expected rounding changes; none arises.)
- No point's iteration is slower beyond its noise, and none is faster beyond it: the assembly's own record at box
  364 falls by the size of its candidates' spread.

**Key-off identity on the final production code** (`mlx=no`, one thread in every process).
- `simulated_workflow suite=6vxx`: 189 files identical to the base (`cmp_p4_6vxx`).
- Streptavidin `solve3D` at `nparts=2`: 144 payloads identical (`cmp_p4_strep_np2`); in shared memory: 139
  payloads identical (`cmp_p4_strep_shm`).
- The multi-state case (three states, `refine=prob`, `nparts=2` on two lanes, the nonuniform filter and the
  trailing chain, `ncpus=1`) against Phase 3's reference: 113 payloads identical (`runs/p3_ms/cmp_ms_p4c`).
The CPU route's code changed in this phase only by guards and by arguments that are absent there; these four say
its results did not.

**Decisions taken** (unattended; each with its reason above or in the journal).
1. The plan's holder is the state's base pair as shipped, and it feeds the nonuniform filter only. FSC, cFAR, the
   mask correction and the model were not moved (the "Not built" items).
2. The device takes the soft window instead of the hard mask at a kept load and makes the mask itself, so that the
   map it keeps is the host's (window times solution) by one multiplication each side: equal to the bit, which the
   filter's check then tests in every run.
3. The filter's check compares one line through the centre with the host's copy rather than trusting the order of
   calls: a pair on another window, the other half or a changed map differs there, and it costs n floats.
4. The operators are not kept under the atomicity prior, and the pair is not kept for a final's maps or where no
   pass lends the filter's device.
5. The port's defaults keep nothing and report token 0 (a port may not import the error module, the seam's rule
   5); the reconstructor stops on a device that says it keeps and returns no token.
6. The kept bytes are held on the budget by the assembly; they are **not yet in the resource plan's demand**
   (Phase 6 adds a state's assembly to a lane's demand and measures the peak: the kept 4.45 GB at box 364 belong
   in that count).

**Rulings applied.** R1 (only this run's driver alive at every build, test and run; `uptime` in every run's log); R3
(control and candidate frozen installs from one mlx-fortran copy, interleaved); R4 (no file beyond the table's rows
was needed: `volume/` and `nu_filt/` cover ten of the twelve source files, and the two strategy files and the
policies have their own rows); R5 (every run starts with `env -u MLX_ENABLE_TF32 -u MallocNanoZone`; no variable set
in code); R10 (one seed 1 run an arm).

**For the maintainer.**
- Decision 4 is judged in Phase 6. What this phase adds to it at the largest box is small: the loop at S5 is 29.5 s
  at the controls' median and 28.2 s at the candidates', with the controls 17 % apart; the assembly's own record,
  which repeats within 1.4 %, falls from 15.65 to 15.07 s. If decision 4 fails there, the kept operators are one of
  the changes it judges; they stand on their own as a transfer reduction (a third of what a state sends, half of
  what it fetches) with results equal to the bit against the stepwise route in the device tests and the same FSC
  shells in the runs.
- The half-map device (FSC, cFAR and mask correction on the card) and a model fed from the card are not built;
  the numbers above say what each could save.
- Proposed, not applied (skills are edited on your word): `simple-main-volume` (the kept operators: slots,
  tokens, `l_dev_op`, which host routines stop; the kept pair and who releases it) and `simple-main-nu-filt` (the
  bank's `kept_even`, `kept_odd` and its three checks).
- The generated code map does not know the new procedures (outside the phase's files).

**Files changed in this phase** (15 with this note, `engine/fence.py check 4`):
`src/main/volume/simple_rec_device.f90`, `simple_rec_device_factory.f90`, `simple_reconstructor.f90`,
`simple_reconstructor_tester.f90`, `simple_nu_state_filter.f90`, `mlx/simple_rec_device_mlx.f90`;
`src/main/nu_filt/simple_nu_filter.f90`, `simple_nu_filter_bank.f90`, `simple_nu_filter_device.f90`,
`mlx/simple_nu_filter_device_mlx.f90`; `src/main/strategies/parallelization/simple_rec3D_exec.f90`,
`simple_master_gpu_pass.f90`; `AI_notes/policies/mlx_reconstruction_policy.md`, `mlx_backend_policy.md`. Nothing is
committed or staged.

**Evidence** (under `~/agent_runs/gpu_whole_run_flow/scratch/keep`): `frozen/p4_c` (the final Release install; `p4_a`, `p4_b` the two
steps, their binaries removed), `p4g/` (the runs and `ledger_*.txt`), `m5/chainlogs/p4_*.log`, `runs/p4_checks/`,
`runs/p4_pcg2/`, `plants/p4/`, `runs/p3_ms/cmp_ms_p4c`, `runs/p0_identity/cmp_p4_*`, `tools/p4_ledger.py`,
`phase4_start/` (the phase-start texts); the journal `~/agent_runs/gpu_whole_run_flow/state/journal_phase_4.md`.

**Revisions and commands.** SIMPLE `364446c39` with the run's uncommitted work and mlx-fortran `9089786`
(`src_mlxf`) in both arms; candidate `frozen/p4_c` (md5 of `simple_private_exec` `000f64a4...`), control
`frozen/p3_a` (`abcf42e1...`). The timed runs: `PT_DIR=p4g tools/chain_pt.sh <name> quiet "<install> <point> G3 1
<rep>" ...` (chains `p4_before`, `p4_after`, `p4_s5_round2`); the suites: `tools/p4_checks.sh`; the plants:
`plants/p4/run_plants.sh <plant>...`; identity: `tools/p0_identity.sh p4_c a` with `tools/identity_6vxx.sh` and
`tools/identity_strep.sh`, and `tools/p3_ms_hand.sh <install> <name> 2 1 no 4 trail_rec=yes update_frac=0.5
filt_mode=nonuniform ncpus=1` with `tools/identity_ms.sh`; builds: `tools/p3_build.sh <tree> gate`.

### Phase 5, the envelope's passes on the card and the writer (2026-12-21, M5 Ultra, run `gpu_whole_run_flow`)

**In short.** The three passes that turn a binary field into an envelope (the holes filled, the growth, the cosine
edge) now run on the nonuniform filter's device wherever the filter runs: for the filter's own two envelopes, for
the density support of the PCG solve and for the display's fit. They were serial host code and, at box 364, 3.9 s of
a 14.8 s assembly; the device does them in 0.2 s and its envelope is the host's to the bit (unit tests, and every
envelope of real S1 and S5 runs compared voxel by voxel: 66 envelopes, none differing). A state's map writes and its
display's volume go to a writer: the main thread opens and closes each file, a thread a volume computes the header's
statistics and transfers the voxels, and the files are `image%write`'s byte for byte. A state's assembly falls from
14.7 to 12.2-12.8 s at box 364, from 6.77 to 3.84 s at box 256 and from 1.43 to 1.09 s at box 162; the iteration
falls 15 % at S1 and 32 % at S3, is inside its run-to-run spread at S5, and is unchanged at S6 and S7, which make no
envelope. The final FSC shells are the same in every pair of runs. The key-off identity suites and the multi-state
case are byte-identical on the final code; the multi-state case first FAILED on the version before the last (a
one-bit change of the rms deviation in MRC headers, from a helper of mine), was diagnosed and fixed. Ten planted
defects in the new code and five in the two new kernel texts are each caught; a planted writer failure stops a
lane's run and the master's at the join with the file's name. The phase is **complete**; two things for the
maintainer: at box 364 the writer's threads slow the filter's bank beside them, which eats most of the writer's gain
there, and the writer is joined at the end of each assembly, not of the stage.

**What the time was** (instrument, a scratch copy with the steps of `automask3D` and of the evidence envelope timed
in the log, `src_p5i.patch`, never in the diff; G3, a call). The record's timer "growth & edge" was mostly something
else: filling the evidence envelope's holes, a second serial flood fill over the background. Growth and edge also
ran inside every density automask, and a state's assembly made two of those (the solve's support and the filter's
density envelope), a third for the display's fit where the display fits its B factor.

| Box | automask3D: low-pass | binarize | growth | edge | evidence envelope: components | holes | growth | edge |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 364 | 0.088 | 0.426 | 0.409 | 0.292 | 0.127 | 2.09 | 0.149 | 0.216 |
| 162 | 0.009 | 0.041 | 0.033 | 0.051 | 0.015 | 0.123 | 0.012 | 0.016 |

All of it serial host code: 3.9 s of a 14.8 s assembly at box 364, 0.32 of 1.44 s at box 162.

**What was built.**
- *The envelope's passes on the filter's device* (decision 9). The three passes that turn a binary field into an
  envelope are whole-number logic and one table: the holes filled (everything the box's corner cannot reach
  through background by steps to any of the 26 neighbours joins the field), a growth by a ball (a voxel within r of
  the field), an outward cosine edge (the weight of the squared distance to the field). The device does them
  (`soften` of the port `simple_nu_filter_device.f90`): the corner's reach in rounds of three line passes (kernel
  `simple_nu_flood`: a thread a line, the reach carried forward and backward through background) and one step to
  the 26 neighbours, until a round adds nothing; growth and edge as two squared distance transforms truncated at
  their widths (kernel `simple_nu_near`: a voxel's least of the value plus the squared offset over a window, one
  pass an axis); the edge's weight from the host's table. Its envelope is the host's **to the bit**. A reach not
  settled after 64 rounds comes back as a status and the host does the passes (never seen in a run; a labyrinth in
  the tests). The host keeps the low-pass, the Otsu threshold, the connected components and their size rule
  (decision 8).
- *Where the passes are used*, through one helper (`soften_envelope`, `volume/simple_nu_state_filter.f90`): the
  filter's density envelope and evidence envelope (`prepare_nu_reference_envelope`), the density support of the
  PCG solve (`build_rec_density_support`), and the fit envelope of a state's display (`write_state_display`),
  whenever the nonuniform filter runs and the master's pass lends its device. Each call sends and fetches one
  volume.
- *On the host*, with unchanged results: `image_msk` now has the field (`automask3D_field`), the kept components
  (`components_from_lmask`) and the passes (`soften`) as separate steps, `automask3D` calling the first and the
  last; the edge's weights have one owner (`cos_edge_weights`); `envmask3D_from_lmask`, left without a caller, is
  deleted.
- *The writer* (decision 8). `volume_writer` (`volume/simple_volume_writer.f90`): the caller's thread opens the
  file and, at the join, sets the header's statistics and closes it; a thread a volume computes the statistics and
  runs the one transfer statement on the open unit, from a copy of the volume taken at the hand-over. The file is
  `image%write`'s byte for byte. At most 8 volumes are pending; a further one, or a second of the same name, first
  waits. A failed transfer stops the run at the join with the file's name. The assembly hands it the density
  support's file, the `_unfil` pair, the shipped pair, the merged map, the average on the sphere and the display's
  volume; it joins before the reference-set record digests the state's maps and at the routine's end, which is
  before a lane writes its state's record and reports DONE. The writer has no access to the project.
- *Why the opens stay on the main thread.* The gfortran runtime's opens, closes and lookups of files by name are
  not safe beside one another on two threads (the repository already guards that with named criticals around its
  raw-file opens). So a writer thread never opens, closes or inquires: it runs one transfer on a unit the main
  thread opened and will close.
- *Why the statistics are in the thread.* The first writer moved only the transfer and hid nothing: "map output"
  stayed 0.98 s at box 364 and the join waited 3 ms. A write's time is its header's statistics (the mean, the rms
  deviation with a real power, the extrema: four serial passes), not its transfer. They moved into the thread,
  which calls the copy's own `image%rmsd` and takes the extrema; the caller sets them in the header at the join
  (`open_volume_write`, `imgfile%begin_mrc_volume`, `end_mrc_volume`).

**What it gives** (a state's assembly from its record, medians over the iterations at the point's largest box,
seconds; one run each but for the repeats shown; Phase 4's end `frozen/p4_c`, the passes `p5_a`, the final `p5_c`).

| Box (point) | Step | Phase 4's end | the passes on the card | and the writer (final) |
| --- | --- | --- | --- | --- |
| 364 (S5) | the assembly | 14.77, 15.64, 14.67 | 12.53, 12.51 | 12.83, 12.16 (the version before: 11.37, 11.67) |
| | the solve's support | 1.28 | 0.73 | 0.73 |
| | the filter's envelope: automask | 1.25 | 0.66 | 0.67 |
| | the filter's envelope: components, holes, growth and edge | 2.59 | 0.23 | 0.24 |
| | map output, support write, display | 0.99, 0.16, 0.24 | 0.98, 0.16, 0.24 | 0.13, 0.013, 0.09 |
| | the filter's bank (beside the writer's threads) | 0.61 | 0.66, 0.69 | 1.22, 0.84 (the version before: 0.68, 0.79) |
| 256 (S3) | the assembly | 6.77 | | 3.84 |
| | the solve's support; the filter's envelope; the display | 0.78; 1.98; 1.00 | | 0.24; 0.45; 0.40 |
| | map output | 0.35 | | 0.034 |
| 162 (S1) | the assembly | 1.44, 1.43 | 1.15, 1.15 | 1.10, 1.08 |
| | the solve's support; the filter's envelope | 0.13; 0.34 | 0.063; 0.13 | 0.063; 0.13 |
| | map output | 0.088 | 0.088 | 0.011 |

- The device's three calls an assembly take 0.16 to 0.20 s together at box 364, where the host's passes took 3.9 s.
  What stays of the two envelopes there is the host's: the low-pass and Otsu threshold with the largest component
  (0.5 s an automask) and the evidence's components (0.13 s).
- The join before the reference-set record waits 3 ms or less at every box: the volumes handed over are whole long
  before the filter ends.
- *The writer's net gain shrinks at the largest box.* Its threads (statistics and transfer of up to six volumes of
  193 MB) run while the filter's bank goes up, and at box 364 the bank is then slower: 0.61 to 0.69 s without the
  writer, 0.68 to 1.22 s (mean 0.88) with it, in four runs. The assembly there is 12.5 s without the writer and
  11.4 to 12.8 s (mean 12.0) with it. At boxes 256 and 162 the bank is unchanged and the gain is the writes' own
  (4.20 to 3.84 s, 1.15 to 1.09 s).
- A state's transfers (box 364): sent 12,276 MB, fetched 2,434 MB: 579 MB more each way than at Phase 4's end, the
  three binary fields up and the three envelopes back (the host tapers the cutoffs with one and writes it,
  installs one as the solve's window, fits the display's B factor in one: decision 8).
- On the lanes (S6, box 128; S7, box 160) no envelope is made (`automsk=no`) and the assembly is as long as before
  (0.653 against 0.641 s; 1.067 against 1.082 s); the writer takes their maps (map output 0.041 to 0.007 s; 0.076
  to 0.011 s).

**Runs** (section 5, row 5: G3 seed 1 at S1, S5, S6 and S7; control `frozen/p4_c`, candidate `frozen/p5_c`,
interleaved in one block, every run started at a one-minute load of at most 3; per iteration at the point's largest
box, seconds).

| Point (box) | Run | Iteration | Loop | Model and assembly | FSC shells, direct 0.5 / 0.143; corrected |
| --- | --- | --- | --- | --- | --- |
| S1 (162) | control | 2.284 | 1.948 | 1.636 | 75 / 87; 90 |
| S1 (162) | candidate, two runs | 1.954, 1.934 | 1.617, 1.598 | 1.291, 1.285 | 75 / 87 and 75 / 88; 90 |
| S3 (256), not required | control (Phase 4's block) | 9.206 | 8.589 | 7.393 | 76 / 87; 93 |
| S3 (256), not required | candidate | 6.249 | 5.630 | 4.497 | 76 / 87; 93 |
| S5 (364) | control | 28.396 | 25.757 | 18.893 | 50 / 67; 22 |
| S5 (364) | candidate, two runs | 29.761, 26.931 | 27.334, 24.410 | 18.078, 16.896 | 50 / 67; 22 |
| S6 (128, three states on lanes) | control | 12.644 | 1.938 | 1.229 | corrected 64, 64, 64 |
| S6 (128, three states on lanes) | candidate | 14.471 | 1.927 | 1.206 | corrected 64, 64, 64 |
| S7 (160, three states on lanes) | control | 6.586 | 2.157 | 1.245 | corrected 75, 74, 47 |
| S7 (160, three states on lanes) | candidate | 6.624 | 2.189 | 1.257 | corrected 75, 74, 47 |

- S1: iteration -14.9 %, loop -17.5 %, model and assembly -21.3 % (candidate medians). S3: iteration -32.1 %,
  loop -34.5 %, model and assembly -39.2 %.
- S5: iteration -0.2 %, loop +0.4 %, model and assembly -7.4 % at the candidates' median, on one control. S5's
  iteration differs by 12 to 17 % between runs of one build (Phase 4: the parts' reconstruction, here 4.6 to 6.7 s,
  and the model's projection), so one control decides nothing about it; the runs of the version before the last
  (the same code but for how the writer's thread gets its statistics) gave 24.2 and 26.7 s. What repeats is the
  assembly's own record: 14.7 to 15.6 s before, 12.2 to 12.8 s after (11.4 to 11.7 in the version before).
- S6: iteration +14.5 % (the search's time, which this phase does not touch and which differs between runs of one
  seed by this much: Phase 3; the version before the last gave 10.5 s), loop -0.6 %, model and assembly -1.9 %;
  labels against the truth (accuracy / ARI) 0.8576 / 0.6759 control, 0.8759 / 0.7094 candidate. S7: iteration
  +0.6 %, loop +1.5 %, model and assembly +1.0 % (Phase 3's noise at S7 was 4.9 %). Neither set makes an envelope;
  both use the writer.
- The final resolution is the same corrected shell in every pair, in every state.
- The timed block ran twice for the candidate: once on the version before the last (`frozen/p5_c`), which then
  failed the multi-state identity case (below), and once on the final install. Both are reported; the table is
  the final install's.

**The exit's traces.**
- *S1 and S5 with the envelope on the card, its results checked against the host's.* A check instrument (a scratch
  copy: after each device envelope the mask's own passes on a copy of the field and the count of differing voxels in
  the log; `src_p5c_check.patch`, runs `p5g/p5c`): S5, 15 envelopes at box 364 (10 density with growth 6 and edge 6,
  5 evidence with the holes filled, growth 1, edge 5): 0 voxels differing in every one. S1, 51 envelopes at boxes
  150 and 162: 0 differing in every one. In the production runs no envelope fell back to the host (no "the passes
  run on the host" line in any run), and the device's own line gives its time (`NU FILTER DEVICE ... envelope passes
  .163 s` an iteration at box 364).
- *S6 and S7 with the states' lanes at once and correct state and half ownership* (`tools/p5_lanes_trace.py` on the
  final install's runs; `p5g/lanes_trace_S6.txt`, `_S7.txt`). S6: 84 state-assembly passes; S7: 5. In every pass
  every state is on the lane the rule gives (state s on lane ((s - 1) mod 3) + 1) and all three lanes are inside
  their assembly at once (every lane entered before any returned; a pass takes 0.31 s where its lanes' assemblies
  add up to 0.90 s at S6, 0.27 against 0.82 s at S7). Every state's record file holds only that state's records,
  each made on a lane with both halves solved, and each lane's log names its own state's even and odd halves only.
  The writer runs inside each lane's assembly and is joined before the lane writes its record. The strict check of
  ownership is the multi-state key-off identity case below: with a state's or a half's file in the wrong hands its
  bytes would differ.
- *A planted writer failure propagated at the join* (`frozen/p5_plant_transfer`: every transfer of the writer's
  thread fails). On the lanes (the multi-state case, `nparts=2`, `mlx=no`; `runs/p3_ms/plant_writer_lanes`): the
  lane stops at its first join with `**ERROR(volume_writer): I/O error 5002 when writing to:
  recvol_state01_even_unfil.mrc` and `a volume's write beside the assembly failed`, and the master ends with
  `RESIDENT PASS 2 OF STATE ASSEMBLY FAILED: lane 1 (pid ...) ended while running part 1 (... log
  .../RESIDENT_DEALT_1.log)`, status 1, no process left. In the master (S1, G3, `mlx=yes`;
  `p5g/p5_plant_transfer/S1_G3`): the same two lines at the first assembly, status 1, no process left.

**Tests and plants.**
- *The device's passes against the host's* (`test_device_envelope_passes`, `gpu_route suite=nu_filter_device`, 32
  checks): on a field with a closed cavity (filled), a cavity open by a channel and one open only through voxels
  that touch at corners (neither filled), a speck and a slab against a face: with the holes filled, without, and
  with the corner in the field: 0 voxels differing from `image_msk%soften` in each; a comb of four corridors
  settles; a labyrinth comes back unsettled and the device serves the next call; a field that is no cube and weights
  of another edge are refused; planted inside the test, a field a voxel off differs. The device was equal to the
  host at its first run; one assertion failed then and was the test's own wrong expectation of the host's field.
- *The helper* (`test_soften_envelope`, `gpu_route suite=pcg_reconstruction`, 93 checks): `soften_envelope` with the
  device against the mask's own: the soft field, the binary field and the grown field equal to the bit; the
  labyrinth softened by the host.
- *The writer* (`unit_reconstruction suite=volume_writer`, 11 checks, a new sub-suite of an existing entry: the
  process budget is unchanged): the bytes against `image%write`'s, also with the volume changed before the join; the
  bound of 8; one name twice; a failed transfer's status at the joiner.
- *Plants* (`plants/p5/plant.py`, a scratch copy, Release with MLX, each compiled from clean objects;
  `plants/p5/plants.log`), each caught: the window's least without the squared offset (4 checks fail); the line's
  reach carried forward only (2); no step to the 26 neighbours (2); the weight one squared distance too far (4); the
  growth one layer short (4); an unsettled reach taken as settled (1); the grown field taken as the soft field's
  positive voxels (2); the joiner told zero whatever the transfer's status (1); the header without the thread's
  statistics (3); the thread given another volume (3). Clean before and after: 32, 93 and 11. One plant was not
  caught at first: without the line's backward pass the reach still settled on the test fields, in more rounds, so
  the result was the same; the comb of corridors was added, which cannot settle within the device's 64 rounds
  without it.
- *CUDA texts* (`scripts/mlx_cuda_text.py`; `runs/p5_cuda`): `check` 34 kernels and `run` 52 unit cases (6 new),
  both with `--plant`: as expected. The two new texts with planted errors in a scratch copy
  (`plants/p5/cuda_plants.sh`): an undeclared name in each, the window not clipped, the line's guard off by one, the
  backward pass a voxel long: the checker fails on each of the five.
- *Suites on the final trees* (`runs/p5_checks/summary.txt`): Release with MLX `gpu_route mlx=yes` 2,470 of 2,470
  and `mlx=auto` 2,470; `unit_reconstruction` 3,003; `unit_image` 978; `unit_parallel` 808; `fill_flow_matrix` 167;
  `master_step_reference` `suite=all` and `suite=plants` on the master flow's four fixtures pass. Debug with MLX:
  `pcg_reconstruction` 93, `device_lifetime` 173, `nu_filter_device` 32, `unit_reconstruction` 3,003, `unit_image`
  978. Release without MLX: `gpu_route mlx=auto suite=pcg_reconstruction` 25, `unit_reconstruction` 3,003,
  `unit_image` 978.
- *Gates*: the three trees built without a warning, fast gate 15 of 15 each; `scripts/check_tree.sh` passes (it
  first failed on `submodule_linkage`: the writer's tester called a private module procedure, which is now bound to
  the type); the fence: 23 files, each on the table.

**Key-off identity on the final production code** (`mlx=no`, one thread in every process).
- `simulated_workflow suite=6vxx`: 189 files identical to the base (`cmp_p5_6vxx`).
- Streptavidin `solve3D` at `nparts=2`: 144 payloads identical (`cmp_p5_strep_np2`); in shared memory: 139 payloads
  identical (`cmp_p5_strep_shm`).
- The multi-state case (three states, `refine=prob`, `nparts=2` on two lanes, the nonuniform filter and the trailing
  chain, `ncpus=1`) against Phase 3's reference: 113 payloads identical (`runs/p3_ms/cmp_ms_p5d`).
- *The failure on the way.* On the version before the last (`frozen/p5_c`) the multi-state case gave 2 of 113
  payloads differing (two reference-set records) and four MRC files with the same voxels and a header differing in
  one byte: the rms deviation, one unit in the last place. Two of the four were written by plain `image%write`. The
  cause was a helper I had made the one owner of the mean and rms deviation, with `image%rmsd` calling it: the same
  expression in another routine is compiled to a sum that rounds differently. The writer's unit test could not see
  it, because both its sides used the helper. `rmsd` is restored to its text, the helper is gone, and the writer's
  thread calls `rmsd` of an image copy: the same code on the same data. The case is identical again. The timed block
  and the suites were run again on the final install.

**Decisions taken** (unattended; reasons above or in the journal).
1. *The passes include the hole filling.* Decision 9 names growth and edge; decision 8 leaves "automask's threshold
   and components" to the host. The hole filling is a reach through voxels, not a choice of components, and it was
   four fifths of the timer the decision quotes: it went to the card with the two others. The components and their
   size rule stayed.
2. *The solve's support and the display's fit envelope use the passes too*, only when the filter runs (its device
   is then made anyway). Without the nonuniform filter nothing changes.
3. *The writer's scope.* The reference-set record digests nearly every map of a state at the assembly's end, so
   "writes that no step of the next iteration reads" are, strictly, the display's volume and small texts. The maps
   are handed to the writer as well and joined before that record: they are written beside the filter's work. The
   filter's own outputs are not handed over (the record digests them at once), nor the atomicity prior's products.
4. *The writer lives inside one assembly call* and is joined at its end, not at the stage's: a writer that
   outlived the call would need an owner in the strategy and joins before the next iteration's deletions; the one
   write pending past a state's record is the display's volume, and it is whole before the lane reports DONE.
5. *The writer runs on every route*, `mlx=no` included: its files are `image%write`'s to the byte and the key-off
   identity holds with it.
6. *A thread a volume, not a queue*: the existing pthread wrapper, no new C code, no condition variables; the
   bound is the number of slots.

**Rulings applied.** R1 (only this run's driver alive at every build, test and run; `uptime` in every run's log); R3
(control and candidate frozen installs from one mlx-fortran copy, interleaved); R4 (rows added to the file table
before the edits, each with its reason: `image/simple_image_msk.f90`, `simple_image_bin.f90` and the mask's tester
for the envelope's steps; `volume/simple_nu_state_filter.f90`, its tester and `simple_reconstructor_tester.f90` for
the passes' helper and its test; `src/fileio/simple_imgfile.f90`, `image/simple_image.f90`, `simple_image_io.f90`
for the volume's deferred write; `volume/simple_volume_writer.f90`, its tester, `simple_vol_pproc_policy.f90` and
`strategies/parallelization/simple_postprocess_strategy.f90` for the writer and the display;
`commanders/test/simple_commanders_test_class.f90` and `ui/simple_test/simple_test_ui_class.f90` for the suite's
row); R5 (every run starts with `env -u MLX_ENABLE_TF32 -u MallocNanoZone`; no variable set in code); R10 (one seed
1 run an arm, the candidate's S1 and S5 twice).

**For the maintainer.**
- *The writer beside the filter's bank at box 364.* The bank is 0.61 to 0.69 s without the writer and 0.68 to 1.22 s
  with it (four runs): up to six threads pass over 193 MB each while the bank's volumes go up, on a machine whose
  card shares the host's memory. The writer still gains on average there (12.5 to 12.0 s) and clearly at boxes 256
  and 162, but the spread at 364 is as large as the gain. A writer that takes its volumes one after another would
  need a queue with its own synchronization; the join already waits only 3 ms. Not built.
- *The writer's scope and its joins* (decisions 3 and 4 above): the maps are joined before the reference-set record,
  the display's volume at the assembly's end, not at the stage's.
- *Decision 4* is judged in Phase 6 against the base. Against this phase's own start the loop at S5 is 25.8 s before
  and 25.9 s (candidates' median, on one control) after, inside S5's spread; the assembly's record there falls by 2
  to 3 s. At S3 the loop falls 34 % and at S1 17 %.
- *What is still the host's in the envelopes*: the low-pass, the Otsu threshold and the largest component of an
  automask (0.5 s at box 364, twice an assembly) and the evidence's components (0.13 s): decision 8 keeps the
  threshold and the components on the host. The connected components are a serial flood fill like the one the holes
  needed.
- *The envelope's passes run on the card only when the nonuniform filter runs* (its device is made then). Under
  `automsk=density` without the filter the solve's support is the host's as before.
- Proposed, not applied (skills are edited on your word): `simple-main-nu-filt` (the port's `soften`, the two
  kernels, the unsettled status, `soften_envelope`), `simple-main-image` (`image_msk`'s field, components and
  passes; `cos_edge_weights`; `open_volume_write`), `simple-main-volume` (the writer: what it takes, the joins, why
  opens stay on the main thread), `simple-main-strategies-parallelization` (the assembly joins before
  `publish_reference_set` and at its end).
- The generated code map does not know the new module and procedures (outside the phase's files).

**Files changed in this phase** (23, `engine/fence.py check 5`): new: `src/main/volume/simple_volume_writer.f90`,
`simple_volume_writer_tester.f90`; changed: `src/main/nu_filt/simple_nu_filter_device.f90`,
`mlx/simple_nu_filter_device_mlx.f90`, `simple_nu_filter_tester.f90`; `src/main/image/simple_image_msk.f90`,
`simple_image_bin.f90`, `simple_image.f90`, `simple_image_io.f90`; `src/fileio/simple_imgfile.f90`;
`src/main/volume/simple_nu_state_filter.f90`, `simple_vol_pproc_policy.f90`, `simple_reconstructor_tester.f90`;
`src/main/strategies/parallelization/simple_rec3D_exec.f90`, `simple_postprocess_strategy.f90`;
`src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90`;
`scripts/mlx_cuda_text.py`, `scripts/tools/plot_refine3d_bench.py`;
`AI_notes/policies/NU/nonuniform_filtering_policy.md`, `3D/refine3D_policy.md`, `mlx_backend_policy.md`; and this
note. Nothing is committed or staged.

**Evidence** (under `~/agent_runs/gpu_whole_run_flow/scratch/keep`): `frozen/p5_d` (the final Release install; `p5_a`, `p5_b`, `p5_c` the
steps, their binaries removed; `p5_plant_transfer` the production plant), `p5g/` (the runs, `rows_final.tsv`,
`rows.tsv` of the version before, `lanes_trace_S6.txt`, `lanes_trace_S7.txt`, the instruments' runs `p5i` and
`p5c`), `m5/chainlogs/p5*.log`, `runs/p5_checks/`, `runs/p5_cuda/`, `runs/p5_verify.log` and `p5_verify2.log`,
`plants/p5/` (the plant tool, both logs, the CUDA plants), `runs/p3_ms/cmp_ms_p5c` (the failed comparison) and
`cmp_ms_p5d`, `runs/p3_ms/plant_writer_lanes`, `runs/p0_identity/cmp_p5_*`, `src_p5i.patch` and
`src_p5c_check.patch` (the instruments), `tools/p5_lanes_trace.py`, `phase5_start/` (the phase-start texts); the
journal `~/agent_runs/gpu_whole_run_flow/state/journal_phase_5.md`. Revisions: SIMPLE `364446c39` with the run's uncommitted work and
mlx-fortran `9089786` in both arms; candidate `frozen/p5_d` (md5 of `simple_private_exec` `9f57b785...`), control
`frozen/p4_c` (`000f64a4...`). Commands: `PT_DIR=p5g tools/chain_pt.sh <name> quiet "<install> <point> G3 1 <rep>"
...` (chains `p5_block`, `p5_final`); the suites `tools/p5_checks.sh`; the plants `plants/p5/run_plants.sh <suites>
<plant>...`; identity `tools/p0_identity.sh p5_d a`, `tools/identity_6vxx.sh`, `tools/identity_strep.sh`,
`tools/p3_ms_hand.sh` with `tools/identity_ms.sh`.

### Phase 6, the fit at large boxes and with the states at once (2026-12-21 and 22, M5 Ultra, run `gpu_whole_run_flow`)

**In short.** Decision 4's check failed at S5 as the plan stood (the loop 13.3 % shorter at box 364, more than 30 %
asked), Phases 4 and 5 were withheld from the tree, and ruling R13 put them back: they stay. On that tree the phase
measured the card's memory against its charges and made the states' lanes fit it. The PCG device's allowance fell
from 128 to 96 bytes a padded voxel, with the operators Phases 4 and 5 keep now charged beside it and thirteen
measured peaks pinned in a test; the cache's cap was kept where it was, since a larger cache was measured slower. A
state's assembly is in a lane's demand, so a planned layout (`nparts=0`) assembles its states on the lanes too; and
where the card does not hold every state's assembly at once the lanes take it in turn, residency before breadth,
with the fallback order shown on planted budgets under both GPU keys. Box 432 is refused by the insertion's work
share on both layouts; the largest admitted box stays 364. The new records exposed an older miss, the model cube's
size function (six live cubes counted, 9.2 measured), which is corrected. Every scaling point runs as at Phase 5's
end. Three exit builds, their gates and suites pass; eleven plants are caught; the key-off identity holds.

**Decision 4's timing check, the withholding and ruling R13.** The check was run first, before any edit of the
phase, by the rule fixed in the journal beforehand: base `frozen/base_gpu` (Phase 0's base) against `frozen/p5_d`
(Phase 5's end), G3, seed 1, S1 to S7, two runs an arm interleaved with the order reversed in the second pass, every
run started at a one-minute load of at most 3; per iteration over the iterations at the point's largest box; the
noise is |a - b| / mean of the base's two runs. 28 runs, all exit 0 (`p6g/`, `p6g/decision4.txt`).

| Point | Box | Loop, base (s) | Loop, Phase 5's end (s) | Change (noise) | Iteration | Whole run, base, candidate (s) |
| --- | --- | --- | --- | --- | --- | --- |
| S1 | 162 | 1.988, 1.987 | 1.598, 1.595 | -19.7 % (0.1 %) | -16.7 % | 104, 98; 97, 89 |
| S2 | 88 | 0.302, 0.305 | 0.291, 0.294 | -3.6 % (1.0 %) | -2.0 % | 63, 64; 64, 64 |
| S3 | 256 | 8.606, 8.616 | 5.683, 5.648 | -34.2 % (0.1 %) | -31.8 % | 108, 108; 78, 78 |
| S4 | 288 | 21.072, 20.072 | 12.229, 12.504 | -39.9 % (4.9 %) | -31.6 % | 282, 271; 198, 200 |
| S5 | 364 | 29.438, 28.474 | 24.975, 25.247 | -13.3 % (3.3 %) | -11.7 % | 200, 194; 177, 177 |
| S6 | 128, lanes | 2.529, 2.551, 3.410 | 1.963, 1.935, 1.968 | -23.0 % (0.9 %) | -3.4 % (9.9 %) | 550, 541, 630; 410, 427, 398 |
| S7 | 160, lanes | 2.980, 3.033 | 2.160, 2.237 | -26.9 % (1.8 %) | -10.4 % | 449, 444; 439, 438 |

The corrected shells are the same in both arms at every point (S1 89 and 90 in each; S2 49 against 49 and 51; S3
93; S4 61; S6 64 for every state but one base run's 63; S7 75, 74, 47); S6's labels (accuracy / ARI) are 0.8667 /
0.6924, 0.8486 / 0.6554, 0.8489 / 0.6591 on the base and 0.8854 / 0.7278, 0.8610 / 0.6827, 0.8549 / 0.6698 at
Phase 5's end.

- *The verdict under the plan as it stood.* Decision 4 failed: the loop at S5, the largest box measured, fell
  13.3 %, where more than 30 % was asked, at five times the noise from the limit. Section 7 then said "withhold the
  changes it judges": the 30 files Phases 4 and 5 had changed were set back to their text at Phase 3's end in the
  working tree (2026-12-21 23:20), with the phases kept outside the checkout as a patch
  (`withheld/phase4_5.patch`) and as `frozen/p5_d`.
- *Ruling R13* (2026-12-21 23:35, Hans: "Put them back"): Phases 4 and 5 stay; the moved steps stay because they
  make the loop faster at every single-state point and no point is slower beyond its noise; the fall of more than
  30 % at the largest box is reported, no longer a condition. Applied before any other edit: the 30 files copied
  back from `withheld/b`, every one equal to it, every file the tree changes against HEAD equal to the driver's
  snapshot of the phase's start, and the rebuilt Release binaries (`simple_private_exec` `9f57b785...`,
  `simple_exec` `ce76c7ef...`, `simple_test_exec` `23367c56...`) equal to `frozen/p5_d`'s byte for byte, so Phase
  5's identity and suite results stand. The two edits of Phase 6 made on Phase 3's end (the dealt schedule's cap)
  were moved onto the restored text. Decision 4's text (section 3), section 6's sentence on the check and section
  7's stop were revised as the ruling says, and the file table's row for the withheld files was taken out. The
  table above stands as measured.
- *The extra S6 round* (R13.3, the round the rule asked for because S6's iteration, +4.1 % after two runs, was
  within its noise of 9.9 % of the 5 % limit): with three observations an arm the iteration's medians are 13.189 s
  on the base and 12.738 s at Phase 5's end, 3.4 % faster. No point's iteration is slower; no step to name.
- *Why S5 falls short of 30 %.* At box 364 the loop is 25 s of which the model's projection and the NU filter's
  search, neither moved by Phases 4 and 5, are about half (Phase 5's entry); the moved steps fell as at the smaller
  boxes.

**What Phase 6 measured.** The library's allocator peak of a pass (`>>> PCG ALLOCATOR PEAK`, the pass's tally at the
assembly's end; `REC_ASSEMBLE` "GPU peak memory" for a lane), bytes, and per voxel of the twice padded box:

| Box | Master's assembly, base (no kept operators) | Master's assembly, Phase 5's end (kept operators) | A lane's assembly of one state |
| --- | --- | --- | --- |
| 88 | 412,582,612 (75.7) | 456,655,576 (83.8) | 456,655,576 (83.8); with the NU filter up to 532,351,624 (97.6) |
| 96 | | | 617,023,800 (87.2); stepwise 538,577,208 (76.1) |
| 128 | | | with the NU filter 1,576,012,424 (93.9) |
| 160, 162 | 2,562,917,668 (75.4) | 2,836,301,096 (83.4) | with the NU filter 2,732,442,904 (83.4) |
| 256 | 9,826,207,752 (73.2) | 10,903,095,308 (81.2) | |
| 288 | 13,986,351,368 (73.2) | 15,519,156,492 (81.2) | |
| 364 | 28,222,966,632 (73.2) | 31,316,003,692 (81.2) | |

- *The isolated PCG and the whole assembly peak at the same bytes* in the master's pass at every box of S1 to S5:
  the start-up reconstruction (the PCG alone, no filter: `iter=0`) and every iteration's assembly log the same
  number, to the byte, in every run. The solve is the assembly's peak there; the filter's bank and the model's cube
  stay below it.
- *Where the nonuniform filter runs, its level loop can be the pass's peak, and it takes about three times what its
  size function says.* A lane's pass peaks above the solve at box 88 (97.6 bytes a padded voxel in S7) and box 128
  (93.9 in S6), not at box 160. An instrument that logs the library's memory around the filter's steps
  (`src_p6j.patch`, never in the diff) shows why: beside what the solve leaves on the card (88 bytes a voxel of the
  unpadded box), the filter's bank takes 279 to 288 bytes a voxel and its level loop 444 (box 160, S7), 504 to 653
  (boxes 162 down to 130, S1) and 609 (box 96, the hand case), where `nu_filter_device_bytes` counts 200. At the
  larger boxes that is below the solve's own peak (668 a voxel) and hidden; at the smaller ones, where the mask
  fills more of the box, it is the peak. The solve's allowance holds it everywhere measured, since the filter runs
  in the room the solve needed; the filter's own size function is not corrected here.
- *The charge before this phase* was 128 bytes a padded voxel for the peak plus 8 for the resident vectors (136),
  and nothing for the operators Phase 4 keeps (11.5). *Now* the peak allowance is 96 (`REC_FFT_PEAK_BYTES`), with
  the resident vectors and the kept operators charged beside it (115.5): the solve alone is 0.70 to 0.73 of its
  charge with or without kept operators, a lane with the filter at most 0.844 (box 88). 80 bytes was tried first
  and left that lane 2 % of margin. A share now holds a solve with kept operators to box 440 alone, to box 343 with
  two lanes at once and to box 294 with three (456, 355 and 304 without the operators).
- *The cache.* A lower allowance leaves the cache more room, and the library fills it: at box 364 the cap rose from
  26.7 to 39.1 GB and the master's step from 16.85 to 20.65 s (loop 25.0 to 29.1 s; 70 GB live and cached on a node
  with 77 GB of headroom). The cache's room is therefore its own number, the share less the resident vectors and
  128 bytes a padded voxel (`REC_CACHE_CLEAR_BYTES`), so every cap is what it was and only the admission moved:
  the PCG now fits alone to box 456 (440 with kept operators) instead of 417.
- *The card with the states' lanes at once* (the three lanes' MLX peaks and caches of one iteration added up, from
  the lanes' new records; each lane's share is 23.5 GB): S6 at box 128, 4.38 GB live and 8.11 GB cached, 12.5 GB
  together (2.9 GB at box 88); S7 at box 160, 8.20 GB live and 14.11 GB cached, 22.3 GB together (4.2 GB at box 88).
  A lane's own peak is 0.72 to 0.84 of its charge, and its peak and cache together 0.57 to 0.87 of its device
  estimate.
- *The model's cube was charged too little, and the new records show it.* The master's record of an iteration the
  lanes assembled charges the model alone, and the model's measured peak is 1.45 to 1.47 times
  `projector_volume_bytes` at every box (box 88: 481,368,096 against 331,215,472; box 160: 2,836,146,444 against
  1,927,097,200). The excess grows with the box's cube: 9.2 to 9.3 complex cubes are alive at the build's peak
  where the function counted six (the single-state master's model at box 364, 32.31 GB, is 9.2 cubes too). The
  count is now ten (`CUBES_LIVE`), with the six measurements pinned in `test_model_cube_fit`. It changes admission
  only, and no measured run: wherever the solve fits, the cube fits.
- *In the single-state master's pass the model is built while the assembly's devices are still alive* (the PCG's
  resident vectors, the filter's arrays), and at the small boxes that sum is the iteration's largest peak: 105 to
  107 bytes a padded voxel at boxes 88, 150 and 162 (S1, S2), 0.91 to 0.925 of the PCG's charge; 82 to 84 at boxes
  256 to 364. The pass holds the PCG's resident vectors in its budget when it fits the cube, not the filter's
  arrays.
- *Box 432* is refused on both layouts, by the insertion's work share, not by the PCG: G3 (`refine3D_auto ...
  nparts=3 ncunits=3 nthr=10 mlx=yes`) stops in its start-up reconstruction, "the insertion's device refused an
  accumulation: the insertion (a part's reconstruction) needs 6387600384 bytes of lattice against a work share of
  4294967296"; A0 (`refine3D ... nparts=0 nthr=10 mlx=yes`) is refused by the plan before any part, "mlx=yes: a
  part's insertion at the full band of its box 432 needs 6.4 GB of the GPU against a work share of 4.3 GB at 1
  lane(s)". The PCG itself would fit there now (104 bytes x 864^3 = 67.1 GB against the 79.2 GB the device has
  alone). The largest admitted test box below stays 364, S5, which the table holds. The PCG alone at 432 through a
  shared-memory `mlx=auto` run was not attempted: about 52 GB live beside the host's halves on a node with 77 GB of
  headroom, on the maintainer's machine.

**What was built.**
- *The card in turn* (decision 7). At the model step the master's pass answers how many lanes may assemble at once
  (`master_gpu_pass%assemble_at_once`, the rule `rec_device_sharers` in `simple_rec_device_factory.f90`): the most
  whose share of the device holds a state's solve with its operators kept beside the filter's bank; where no count
  keeps the operators, the most whose share holds the solve; every lane on the host route and where the solve fits
  no share (each lane's pass then decides alone: the host under `auto`, a stop under `yes`). The dealt schedule
  runs that many lanes at a time and passes the turn on (`qsys_ctrl%schedule_dealt(..., at_once, ...)`), every state
  still on its own lane; the JOB carries the count as `ncunits`, so a lane's pass takes the device over that count.
  No fit check is bypassed: the rule is made of the devices' own predicates (`rec_device_fit`, the new
  `rec_device_hold_fit` that `allow_rec_hold` takes too, `gpu_share_bytes` that the budget takes too), and each
  lane's pass still tests its own devices.
- *A state's assembly in a lane's demand.* `refine3D_state_demand` (one state's accumulators, halves and solutions,
  the trailing chains of the states the lane keeps, the PCG's device terms and the filter's bank); the plan charges
  a lane the larger of its part and that assembly (`resource_plan%new/admit/charges` with the assembly and the count
  at once; on shared memory the device part up to the lane's share among that count), and admission counts the
  same. `lanes_assemble` no longer refuses a planned layout. The master stays charged its own assembly: under a
  plan, as without one, an iteration whose command line carries a handshake of the assembly (`trail_seed` in a
  stage's first iteration) is the master's. The plan's line ends with who assembles.
- *What Phases 4 and 5 hold is charged* (R13.4): `PCG kept operators` (`rec_device_held_bytes`) in every assembly's
  device demand.
- *Records.* A lane writes a `RESOURCES` record of its state's assembly (`BENCH/RESOURCES_STATE_BENCH_PART<s>.txt`:
  the demand beside the assembly's interval peak and the pass's MLX peak and cache); the master's record of an
  iteration the lanes assembled charges no assembly. A dealt job's log is named for its kind
  (`RESIDENT_DEALT_state_assembly_<s>.log`), so the stage's last JOB on a lane no longer overwrites the lane's
  device decisions of the last assembly.

**The fallback order with a planted budget, under both keys** (the three-state hand case of Phase 3, box 96, three
lanes of ten threads, three iterations, `trail_rec=yes filt_mode=nonuniform`; an instrument build whose passes take
their device size from a file, `src_p6i.patch`, never in the diff; `runs/p6_plant/summary_fallback_order.txt`). At
box 96 the solve needs 736,395,264 bytes of a share and 818,380,800 with kept operators. The outcomes are the same
under `mlx=yes` and `mlx=auto` but for the last row:

| Planted device (bytes) | Lanes at once | In a lane |
| --- | --- | --- |
| none (83.5 GB) | 3 | solve on the GPU, operators kept, filter on the GPU |
| 15,340,044,288 (three shares that keep the operators) | 3 | the same |
| 15,340,044,285 (a byte short in each) | 2, the third after them | the same; the master logs ">>> STATE ASSEMBLY the GPU holds 2 of 3 lanes' assemblies at once: the lanes take it in turn" |
| 6,000,000,000 | 1 | the same |
| 5,113,348,095 (alone, a byte short of the kept operators) | 1 | solve on the GPU, "no room to keep the operators on the GPU: each solve loads its own", filter on the GPU |
| 5,031,362,559 (the solve a byte short alone) | `yes`: the run stops in the lanes' passes, "mlx=yes and the GPU route cannot be built: padded reconstruction exceeds the GPU memory budget: the master step (PCG) needs .74 GB against a share of .00 GB"; `auto`: 3 | `auto`: "PCG COMPUTE ROUTE CPU (mlx=auto: ...)", the assembly on the host |

The master's model stays on the GPU in every row (its cube needs less than a solve). The model's cube and the
filter's bank cannot be refused while the solve fits: both are smaller than the solve's allowance at every box, so
the order "the solve, the NU bank, the model's cube" has one rung that the sizes can reach, the kept operators.

**The S5 decisions in the log** (final build, G3, box 364; `p6r/p6_e/S5_G3`): `>>> MASTER GPU PASS GPU (mlx=yes)`;
`>>> PCG COMPUTE ROUTE GPU (mlx=yes)`; `>>> PCG GPU padded FFT side=728 cache bytes=26722311680` (the cap as before
the phase, to the byte); the PCG's line "each half's operator stays on the GPU from its finalize to its last
solve"; `>>> NU FILTER COMPUTE ROUTE GPU (the master's pass)`; `>>> REPROJECTION COMPUTE ROUTE GPU (mlx=yes)`;
`>>> PCG ALLOCATOR PEAK iter=... box=364 allocator_peak_bytes=31316003692`; `>>> MASTER GPU PASS CLOSED  MLX active
bytes 0, cached bytes 0`. No step falls back at box 364: the solve with kept operators needs 44.6 GB of the 79.2 GB
the master has alone.

**The planned layout with the assembly counted** (A0: `nparts=0 mlx=yes`, final build, one run a point, untimed and
beside this phase's other jobs, so the headroom the plan saw varies; `p6r/p6_e/S*_A0`).

- S6 (three states): 474 s, corrected shells 64, 64, 64, labels 0.8605 / 0.6809. The first plan line is
  `>>> RESOURCES 1: 6x5 GPU, parts 6, admitted 6, host 28.4/79.3 GB, device 20.7/83.5 GB, assembly on 3 lane(s) at
  once`: six lanes of five threads, the three states on three of them at once. 72 of the run's 84 assemblies ran
  as `3 jobs (state assembly) on 3 lanes, at most 3 at once`; in the last stage, where the plan has two lanes (a
  part is charged 40.5 GB there), 12 ran as `3 jobs (state assembly) on 2 lanes, at most 2 at once`, two states on
  one lane one after the other. Admission lowered the lanes in 18 iterations (five or four of six, one of two).
- S1 (one state): 110 s, corrected shell 89; `>>> RESOURCES 1: 6x5 GPU, parts 6, admitted 6, host 16.8/78.5 GB,
  device 10.6/83.5 GB, assembly by the master`; four lanes of seven threads in the last stages.
- S2 (one state): 66 s, corrected shell 50; `>>> RESOURCES 1: 6x5 GPU, parts 6, admitted 6, host 15.8/77.4 GB,
  device 11.4/83.5 GB, assembly by the master`.

The same three runs on the screening's build, without other jobs beside them, took 382, 112 and 69 s (shells 64 for
every state, 90, 49; labels 0.8634 / 0.6853). No A0 control of the base exists yet (Phase 7 compares).

**The screening on the phase's code** (R10: one G3 seed 1 run a point, each started at a one-minute load of at most
3; `frozen/p6_d`, which differs from the final `frozen/p6_e` by the cube's count alone, an admission that no measured
box reaches; per iteration at the point's largest box, seconds; Phase 5's end from decision 4's block).

| Point | Box | Loop, Phase 5's end | Loop, Phase 6 | Iteration, Phase 5's end | Iteration, Phase 6 | Whole run, Phase 5's end, Phase 6 (s) | Corrected shells |
| --- | --- | --- | --- | --- | --- | --- | --- |
| S1 | 162 | 1.598, 1.595 | 1.597 | 1.943, 1.926 | 1.936 | 97, 89; 93 | 90 |
| S2 | 88 | 0.291, 0.294 | 0.289 | 0.575, 0.578 | 0.566 | 64, 64; 62 | 49 |
| S3 | 256 | 5.683, 5.648 | 5.679 | 6.317, 6.274 | 6.300 | 78, 78; 78 | 93 |
| S4 | 288 | 12.229, 12.504 | 12.398 | 16.545, 16.832 | 16.648 | 198, 200; 198 | 61 |
| S5 | 364 | 24.975, 25.247 | 24.433 | 27.625, 27.863 | 26.992 | 177, 177; 176 | 22 |
| S6 | 128, lanes | 1.963, 1.935, 1.968 | 2.007 | 12.738, 13.432, 11.818 | 11.410 | 410, 427, 398; 391 | 64, 64, 63 |
| S7 | 160, lanes | 2.160, 2.237 | 2.134 | 6.661, 6.654 | 6.565 | 439, 438; 434 | 75, 74, 47 |

Every point is where Phase 5 left it; S6's loop, 2.007 s, is 2 % above the highest of Phase 5's three runs, with
the iteration and the whole run the fastest of the four. S6's labels are 0.8650 / 0.6904 (accuracy / ARI; the base
0.8486 to 0.8667 / 0.6554 to 0.6924). Against the base the loop is 19.6, 4.8, 34.0, 39.7, 15.6, 21.0 and 29.0 %
shorter at S1 to S7. The first screening, on the build whose cache took the room the lower allowance left, was 198 s
at S5 and was stopped there; that is how the cache's rule was found.

**Tests and plants.**
- *New tests.* `unit_parallel suite=resource_plan`: `test_pcg_measured_peaks` (the allowance against thirteen
  measured peaks), `test_sharers` (the count at once on planted devices, to the byte either side of each rung),
  `test_state_demand`, `test_lane_assembly_charge` (the charge and admission, to the byte), `test_planned_states`,
  the measured model peaks in `test_model_cube_fit`, the cache's room in `test_pcg_fit_agreement`;
  `forked_process`: `case_dealt_in_turn` (two lanes, one at a time: an idle lane waits for the turn, no two jobs
  overlap, each job on its own lane in both rounds); `gpu_route suite=device_lifetime`:
  `test_master_pass_small_share` under `mlx=yes` and `mlx=auto` (a planted small share on the real card: the solve
  stays, the operators are not kept, the filter's device and the projector are made beside it, the library's peak
  stays within the share; the count the pass answers keeps the operators and one more does not);
  `gpu_route suite=pcg_reconstruction`: `test_rec_cache` at the new sizes.
- *On the final tree* (`runs/p6_checks/`): Release with MLX, Debug with MLX and Release without MLX each build
  without a warning and pass the fast gate (15 of 15). Release with MLX: `resource_plan` 376 assertions,
  `unit_parallel` 869, `forked_process` 255, `unit_reconstruction` 3,003, `device_lifetime` 205 under each key,
  `gpu_route` 2,502 under each key. Debug with MLX: `resource_plan` 376, `unit_parallel` 869, `forked_process` 255,
  `device_lifetime` 205 under each key, `pcg_reconstruction` 93. Release without MLX: `resource_plan` 376,
  `unit_parallel` 869, `forked_process` 255, `unit_reconstruction` 3,003, `gpu_route mlx=auto` 25 (it skips).
  `lib_polar_matching suite=fill_flow_matrix` (167) and `master_step_reference` on the master GPU flow's four
  fixtures, `suite=all` and `suite=plants`, pass on the final Release tree. `scripts/check_tree.sh` passes (21
  checks); the formatter was run on every touched Fortran file.
- *Plants* (eleven, each in a scratch copy with its own build, the copy restored and rebuilt after;
  `plants/p6/summary.txt`). The schedule's cap ignored: `forked_process` fails 5 assertions and the planted run shows
  three lanes at once for two. The allowance at 80: `resource_plan` fails 8, `pcg_reconstruction` 3. The count at
  once without the kept operators: `resource_plan` 3, `device_lifetime` 2, and the planted run's lanes keep no
  operators. The hold's predicate without what stands beside it: `resource_plan` 1. A lane charged its part alone:
  `resource_plan` 2. The kept operators uncharged: 2. A lane's demand at every state: 3. Six live cubes: 12. The
  cache taking the room: `resource_plan` 3, `pcg_reconstruction` 1. Two plants only the planted run catches, since
  no tester runs a master step: the lane not told its share (its operators are not kept: the lanes divide the
  device by three while two run) and the turn not taken (three lanes at once for two).

**Key-off identity on the final production code** (`mlx=no`, one thread in every process; `frozen/p6_e`).
- The multi-state case (three states, `nparts=2` on resident lanes, trailing chains and the nonuniform filter, so
  that the states' lanes run): 113 payloads against Phase 3's reference, 0 differing: identical.
- `simulated_workflow suite=6vxx`: 189 files the same as the base's, 0 differing: identical.
- The streptavidin `solve3D` at `nparts=2`: 144 payloads, 0 differing: identical. In shared memory: 139 payloads, 0
  differing: identical.

**Decisions taken** (unattended; reasons above or in the journal).
1. *The allowance is 96 bytes a padded voxel, not the 81 to 84 the solve alone shows.* A pass with the nonuniform
   filter peaks at up to 97.6 bytes (all of it, resident vectors and kept operators included) at box 88, in the
   filter's level loop, which runs in the solve's room; 96 beside the 19.5 of the resident vectors and kept
   operators leaves every assembly's measured peak at least 15 % below its charge. The test holds the lanes' three
   measurements within nine tenths of their charge, so a later change that eats the margin fails it.
2. *The cache's cap did not move with the allowance* (`REC_CACHE_CLEAR_BYTES` = 128): the screening showed the
   larger cache slower at box 364. The old allowance survives as the part of a share the freed buffers never take.
3. *The turn is by lanes, not by a queue of states.* A state stays on its lane (decision 15's dealing, the lane's
   trailing chain); the scheduler only limits how many lanes run a dealt job at a time, and a lane's share of the
   card is the device over that count, told to the lane through the existing key `ncunits` of its JOB. No new key.
4. *Residency before breadth.* When all the lanes at once would lose the kept operators, fewer lanes at once keep
   them (decision 7: "they take it in turn before any step moves to the stepwise route"); only where no count
   keeps them do as many lanes as hold the solve run at once without them.
5. *Under `mlx=yes` a lane whose solve fits no share stops in its own pass* (the device's fit check and message),
   and under `auto` every lane assembles on the host at once: the master's count never replaces a lane's fit check.
6. *Under a plan the master stays charged its own assembly beside the lanes'*: a stage's first iteration can carry a
   handshake (`trail_seed`) that leaves the assembly to the master, and the plan is made once for the stage. The
   charge is conservative on a small node by the master's assembly; no iteration is charged less than it takes.
7. *Box 432 was not forced.* The route refuses it at the insertion's work share (4 GiB whatever the layout); the
   work share is the particle flow's number, outside this phase, and the PCG's own limit moved to box 456.
8. *The record of a state's assembly has a family of its own* (`RESOURCES_STATE`, a file a state), since the
   parts' files are numbered by part and a state's lane is not a part's.

**Rulings applied.** R13 (above: Phases 4 and 5 put back first, the binaries checked against `frozen/p5_d`,
decision 4 revised in the plan, the extra S6 round finished, the kept operators counted). R1 (only this run's
driver alive at every build, test and run; `uptime` in every run's log). R3 (decision 4's arms are frozen installs
of one mlx-fortran copy, interleaved). R4 (file-table rows added for the dealt schedule's cap in `src/utils/qsys`,
for `src/defs/simple_defs_volume.f90`, `resources/simple_resource_records.f90`,
`commanders/test/simple_gpu_lifetime_tester.f90` and `strategies/parallelization/simple_rec3D_service_tester.f90`).
R5 (every run starts with `env -u MLX_ENABLE_TF32 -u MallocNanoZone`; nothing sets an MLX or OpenMP variable).
R10 (one G3 seed 1 screening run a point on the final build; the A0 runs untimed).

**For the maintainer.**
- *The nonuniform filter's device takes two to three times its size function* (`nu_filter_device_bytes`: 200 bytes
  a voxel of the box; measured 279 to 288 for the bank and 444 to 653 for the level loop, boxes 96 to 162). Nothing
  overflows today, because the filter's fit is made in the room the solve's allowance left and that allowance (768
  bytes a voxel of the box) is larger; but the function, the fit `nu_filter_device_fit` and the hold's "beside" all
  use the smaller number. Either the level loop frees what it no longer needs or the function counts what is
  alive; it is the filter's owner's change, with its own measurement at more masks and boxes.
- *The pass does not hold the filter's arrays in its budget* when it fits the model's cube after an assembly (it
  holds the PCG's resident vectors): at boxes 88 to 162 the single-state master's largest peak is the model built
  beside them, 0.91 to 0.925 of the PCG's charge.
- *`refine3D_auto` does not take `nparts=0`*: it stops in its sigma2 bootstrap ("active particle sigma spectrum was
  not covered; exec_calc_pspec_assemble"), on the base too. Only `refine3D` and `solve3D` plan.
- *A0 at S6 ends with few lanes*: the last stage's plan is two lanes of fifteen threads with one admitted, because
  a part is charged 40.5 GB against a measured footprint of 18.6 to 20.5 GB. The part's estimator is as it was;
  its safety at three states is worth a look before A0 is compared with G3 in Phase 7.
- *The insertion's work share* (4 GiB) is what stops boxes above about 377 under `mlx=yes`, and at box 364 a
  part's MLX peak less its resident bytes still exceeds it (Phase 0's miss; unchanged here).
- *Proposed for the skills* (not edited: a skill is edited when the maintainer asks): `simple-main-resources`
  (the lanes' assembly in the plan, `RESOURCES_STATE`, the cache's clear part), `simple-main-volume`
  (`rec_device_hold_fit`, `rec_device_sharers`, the measured-peaks test), `simple-main-strategies-parallelization`
  (the card in turn, `RESIDENT_DEALT_<kind>_<job>.log`).

**Files changed in this phase** (24, `engine/fence.py check 6`): `src/defs/simple_defs_volume.f90`,
`src/defs/simple_defs_qsys.f90`; `src/main/volume/simple_rec_device.f90`, `simple_rec_device_factory.f90`;
`src/main/image/simple_projector_device.f90`; `src/main/mlx/simple_gpu_budget.f90`;
`src/main/resources/simple_refine3D_demand.f90`, `simple_resource_plan.f90`, `simple_resource_records.f90`,
`simple_resource_plan_tester.f90`; `src/main/strategies/parallelization/simple_master_gpu_pass.f90`,
`simple_refine3D_strategy.f90`, `simple_rec3D_service_tester.f90`;
`src/main/commanders/test/simple_gpu_lifetime_tester.f90`; `src/utils/qsys/simple_qsys_ctrl.f90`,
`simple_qsys_env.f90`, `simple_qsys_resident_tester.f90`; `AI_notes/policies/3D/refine3D_policy.md`,
`mlx_backend_policy.md`, `mlx_reconstruction_policy.md`, `mlx_reprojection_policy.md`, `resources_policy.md`;
`docs/guides/project_workflows.md`; this note. The 30 files of Phases 4 and 5 are back at their text at Phase 5's
end (the two files of `src/main/volume/simple_volume_writer*.f90` included); of them this phase then changed
`simple_master_gpu_pass.f90`, `simple_rec_device.f90`, `simple_rec_device_factory.f90` and three policies. Nothing is
committed or staged.

**Evidence** (under `~/agent_runs/gpu_whole_run_flow/scratch/keep`): the journal `state/journal_phase_6.md`;
decision 4's block `p6g/` (28 runs and the two extra S6 runs, `decision4.txt`, `tools/p6_d4.py`); the withholding
`withheld/` (`files.txt`, `a/`, `b/`, `phase4_5.patch`) and `tools/p6_withhold.sh`; the final install
`frozen/p6_e` (md5 of `simple_private_exec` `5896c81d...`) and the screening's `frozen/p6_d` (`8ff302f1...`),
mlx-fortran `9089786`; the screening, the A0 runs and the final G3 smokes `p6r/` (chains `p6d_scr`, `p6e_final` in
`m5/chainlogs/`); the planted runs `runs/p6_plant/`, `plants/p6/fallback_order.txt`, the instrument's patch
`src_p6i.patch`; the filter's memory instrument `src_p6j.patch` and its runs `p6r/p6j/`, `runs/p3_ms/p6_nu_instr/`;
box 432 `runs/p6_box432/`; the suites `runs/p6_checks/` (`tools/p6_checks.sh`,
`tools/p6_checks2.sh`, `tools/p6_refs.sh`); the plants `plants/p6/` (`plant.py`, `run_plants.sh`, `summary.txt`);
the memory tables `tools/p6_mem.py <run>`; identity `runs/p6_identity_p6_e.txt` (`tools/p6_identity.sh`), the
comparisons in `runs/p0_identity/cmp_p6_e_*` and `runs/p3_ms/cmp_ms_p6_e`. Commands: `PT_DIR=p6r
tools/chain_pt.sh <name> quiet|go "<install> <point> <G3|A0> 1 <rep>" ...`; `tools/p6_plant_run.sh <name> <device
bytes|none> <yes|auto>`; `tools/p3_build.sh <tree> gate`.

### Phase 7, verification and the report (2026-12-22, M5 Ultra, run `gpu_whole_run_flow`)

**In short.** The final tree is Phase 6's end, byte for byte (`frozen/final`, md5 of `simple_private_exec`
`5896c81d...`): this phase changed no source. Ruling R9 passes on S1: the final G3 block's median is 89.5 against C3's
90, no loss flagged. Decision 4, as ruling R13 revised it, holds: the loop is shorter at every scaling point (S1 19.9
%, S2 5.2 %, S3 33.7 %, S4 39.8 %, S5 11.3 %, S6 22.5 %, S7 26.6 %) and no point's iteration is slower; whole runs
take 10.0, 1.4, 27.5, 27.8, 8.6, 27.7 and 0.9 % less. On the GPU route the final tree's results are the base's
wherever the base repeats itself: every per-iteration FSC file is identical at S2, S3, S4, S5 and S7, and at S1
through stage 4, where the pose records of seeds 1, 6 and 9 are identical in every recorded number too.
Beta-galactosidase stalls at seed 6 as on the base (shells 83 and 87 in two of three runs; the base 83 in one, and
88). The planned layout (A0) is 8, 5 and 37 % faster in whole-run time at S1, S2 and S6. The gates, suites, plants'
checks and the key-off identity hold on the three final trees. The report is `gpu_whole_run_flow_report.md` beside
this note.

**The final comparison** (section 6; base `frozen/base_gpu`, Phase 0's unchanged base, against `frozen/final`; G3,
seed 1, two runs an arm interleaved with the order reversed in the second pass, every run started at a one-minute
load of at most 3; per iteration at the point's largest box; noise = |a - b| / mean of the base's two runs; the rule
was written in the journal before the first run; 28 runs, all exit 0, 03:31 to 05:50; `p7/final_g3_table.txt`).

| Point | Box | Loop, base (s) | Loop, final (s) | Change (noise) | Iteration, base (s) | Iteration, final (s) | Change (noise) | Whole run, base; final (s) | Change |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| S1 | 162 | 1.997, 2.026 | 1.626, 1.595 | -19.9 % (1.4 %) | 2.331, 2.407 | 1.968, 1.928 | -17.8 % (3.2 %) | 105, 98; 94, 90 | -10.0 % |
| S2 | 88 | 0.309, 0.303 | 0.287, 0.293 | -5.2 % (2.0 %) | 0.594, 0.590 | 0.567, 0.583 | -2.9 % (0.7 %) | 65, 64; 62, 65 | -1.4 % |
| S3 | 256 | 8.805, 8.621 | 5.875, 5.683 | -33.7 % (2.1 %) | 9.449, 9.240 | 6.526, 6.306 | -31.3 % (2.2 %) | 111, 108; 81, 78 | -27.5 % |
| S4 | 288 | 21.574, 20.353 | 12.600, 12.645 | -39.8 % (5.8 %) | 25.513, 24.099 | 17.059, 16.924 | -31.5 % (5.7 %) | 288, 273; 204, 202 | -27.8 % |
| S5 | 364 | 27.086, 28.950 | 24.752, 24.934 | -11.3 % (6.7 %) | 29.548, 31.544 | 27.336, 27.534 | -10.2 % (6.5 %) | 187, 197; 175, 176 | -8.6 % |
| S6 | 128, three states | 2.506, 2.548 | 1.980, 1.938 | -22.5 % (1.7 %) | 10.376, 13.530 | 11.297, 11.276 | -5.6 % (26.4 %) | 518, 556; 394, 383 | -27.7 % |
| S7 | 160, three states | 3.037, 2.993 | 2.216, 2.211 | -26.6 % (1.5 %) | 7.443, 7.410 | 6.633, 6.618 | -10.8 % (0.4 %) | 449, 445; 444, 443 | -0.9 % |

- *Decision 4 (revised): holds.* The loop is shorter at every single-state point and at both three-state points; no
  point's iteration is slower; no measure is within its noise of its limit, so no further round. The loop's fall at
  the largest box measured (364) is 11.3 %, against the 30 % of the repository's rule for a second code path: reported,
  not a condition (ruling R13).
- *By stage* (means of the two runs an arm, seconds an iteration: iteration / loop / master's step; `p7/
  stage_tables.txt`). S1: box 88 0.34 / 0.21 / 0.14 -> 0.34 / 0.20 / 0.14; box 100 0.39 / 0.25 / 0.18 -> 0.38 / 0.24
  / 0.17; box 108 0.52 / 0.32 / 0.24 -> 0.51 / 0.32 / 0.24; box 120 0.58 / 0.41 / 0.31 -> 0.61 / 0.41 / 0.31; box 130
  1.10 / 0.73 / 0.58 -> 1.08 / 0.69 / 0.55; box 140 1.20 / 0.94 / 0.71 -> 1.15 / 0.89 / 0.67; box 150 1.95 / 1.63 /
  1.34 -> 1.67 / 1.35 / 1.06; box 162 2.37 / 2.01 / 1.66 -> 1.95 / 1.61 / 1.29. The gain is in the stages where the
  nonuniform filter runs (from box 150). S6: `shc` box 88 3.17 / 1.11 / 0.72 -> 2.17 / 1.00 / 0.57; `shc` box 100
  9.17 / 1.22 / 0.77 -> 2.52 / 1.03 / 0.57; `prob` box 108 3.49 / 1.33 / 0.98 -> 3.22 / 1.03 / 0.67; box 120 5.60 /
  1.60 / 1.14 -> 5.57 / 1.27 / 0.80; box 128 11.95 / 2.53 / 1.81 -> 10.34 / 2.05 / 1.29. The two `shc` stages take
  12.3 s an iteration on the base and 4.7 s on the final tree (the card's scores, Phase 1); from stage 3 the gain is
  the states' lanes. S7 at box 88: 3.27 / 1.19 / 0.87 -> 2.89 / 0.80 / 0.49. S1, S2 and S6 against the base separate
  the two changes as section 6 asks: S1 and S2 have no `shc` stage and one state (the assembly's change alone:
  -19.9 % and -5.2 % of the loop); S6 has both (-27.7 % of the whole run, of which the `shc` stages are 247 of the
  base's 537 s and 94 of the final tree's 388 s).
- *Quality from the same runs.* Corrected FSC 0.143 shells, base; final: S1 89, 90; 89, 89. S2 49, 49; 49, 49. S3
  93; 93. S4 61; 61. S5 22; 22 (not meaningful: the padded frame meets the mask, Phase 0). S6 64 in every state of
  all four runs. S7 75, 74, 47 in all four. All within one shell. S6 labels (accuracy / ARI against the package's
  truth): base 0.8796 / 0.7190 and 0.8341 / 0.6294, final 0.8738 / 0.6969 and 0.8584 / 0.6767; medians 0.8569 /
  0.6742 -> 0.8661 / 0.6868; three populated, one-to-one matched states in every run (the third state's recall is
  0.76 to 0.80). Against C3 (Phase 0, seed 1: 0.8534 / 0.6680) both final runs are higher.
- *The GPU route's results did not move* (`tools/res_same.sh` on the per-iteration `RESOLUTION` files, base run 1
  against final run 1). S2: all 104 iterations identical (base run 1 against base run 2 differs from iteration
  72). S3: 10 of 10. S4: 10 of 10. S5: 5 of 5. S7: 5 of 5 in each of the three states, the lanes' assembly against
  the master's. S1: 67 of 106, the first difference at iteration 68, exactly as base against base and final against
  final: the map symmetrization after stage 4, where same-seed repeats part on both trees and both routes (Phase 0).

**The planner control** (A0, `nparts=0 mlx=yes`; base against final at S1, S2 and S6, two runs an arm interleaved
and reversed, each started at a load of at most 3; 12 runs, all exit 0, 05:52 to 06:51; `p7/final_a0_table.txt`).

| Point | Loop, base (s) | Loop, final (s) | Change | Iteration, base (s) | Iteration, final (s) | Change | Whole run, base; final (s) | Change | Corrected shells |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| S1 | 2.057, 2.150 | 1.684, 1.726 | -18.9 % | 2.385, 2.880 | 2.016, 2.397 | -16.2 % | 111, 112; 105, 100 | -7.8 % | 90; 90 |
| S2 | 0.309, 0.321 | 0.297, 0.295 | -6.0 % | 0.594, 0.606 | 0.582, 0.577 | -3.4 % | 65, 66; 62, 62 | -5.0 % | 49; 49, 50 |
| S6 | 2.541, 2.555 | 2.222, 2.222 | -12.8 % | 14.991, 14.858 | 12.677, 13.721 | -11.6 % | 618, 601; 355, 414 | -36.9 % | 64 in every state |

The plans are the same lanes on both trees (six of five threads, five of six, four of seven as the stages grow) but
in S6's last stage, which the base runs on one lane of thirty threads and the final tree on two of fifteen with
`assembly on 2 lane(s) at once`; at S6 the final tree's line ends `assembly on 3 lane(s) at once`, at S1 and S2
`assembly by the master`. S6's labels under A0: base 0.8597 / 0.6797 and 0.8576 / 0.6772, final 0.8319 / 0.6257 and
0.8603 / 0.6788. A0 against G3 on the final tree: S1 105, 100 against 94, 90 s; S2 62, 62 against 62, 65; S6 355, 414
against 394, 383.

**The labels' lower tail at S6** (seed 1, every run of this phase): base 0.8796 / 0.7190, 0.8341 / 0.6294 (G3), 0.8597
/ 0.6797, 0.8576 / 0.6772 (A0); final 0.8738 / 0.6969, 0.8584 / 0.6767 (G3), 0.8319 / 0.6257, 0.8603 / 0.6788 (A0).
Lowest: base 0.8341 / 0.6294, final 0.8319 / 0.6257; medians of four: base 0.8587 / 0.6784, final 0.8594 / 0.6777. One
seed's runs span 0.04 to 0.05 in accuracy and 0.07 to 0.09 in ARI on both trees (Phase 0 measured 0.031 and 0.058 over
five runs; Phases 1 to 3 saw 0.790 to 0.886): the plan's 0.01 margin can be judged on medians only, as Phase 1
decided, and on medians the final tree is not below the base.

**Ruling R9 on S1** (`tools/r9_pt.py`; the final G3 block's seeds 1 to 10, the first run of each, against Phase 0's
C3 block, the corrected FSC 0.143 shell; `p7/quality.txt`). GPU: 89 92 90 93 89 83 89 90 89 90, median 89.5, worst
83, range 10. C3: 90 90 90 89 93 85 90 93 89 90, median 90, worst 85, range 8. The medians differ by 0.5 shells
where the rule asks for more than one; one-sided permutation p 0.325 over 184,756 splits: **no loss flagged**; the
conditional extension to twenty seeds is not triggered. Reported, not gated: GPU minus C3 by seed -1 +2 0 +4 -4 -2
-1 -3 0 0; one GPU seed outside the C3 range (seed 6, 83 against a C3 minimum of 85); direct FSC 0.143 shells 87 in
nine GPU runs and 76 at seed 6, C3 87 but 88 and 80. The base's own GPU block (Phase 0): median 90, worst 88.

**Streptavidin (S2), reported.** Final G3, seeds 1, 1, 2, 3: corrected 49, 49, 49, 50; direct FSC 0.143 47, 46, 45,
48; direct FSC 0.5 41 in all four. C3 (Phase 0): 50, 49, 44, 48; 47, 45, 43, 45; 40, 40, 38, 41. No poor run (direct
FSC 0.5 below shell 38) on either route. Every stage of every run is on the GPU route in its records.

**Bgal reliability on the final tree** (G3; seeds 1, 6 and 9, three fresh runs a seed in three rounds with the seed
order rotated: 1 6 9, 6 9 1, 9 1 6; `print_states=yes`; `SIMPLE_SEED` and the route checked in every pass's record;
flag = corrected FSC 0.143 below shell 88; `tools/rel_table.py`).

| Tree, route | Seed 1 | Seed 6 | Seed 9 | Flags | Worst | Wall of the nine, s | Per satisfactory run, s |
| --- | --- | --- | --- | ---: | ---: | ---: | ---: |
| final, G3 | 90 90 89 (direct 87 87 87) | **83** 90 **87** (76 87 86) | 89 90 90 (87 87 87) | 2 | 83 | 922 | 132 |
| base, G3 (Phase 0) | 89 90 90 | 88 90 **83** | 90 89 90 | 1 | 83 | 994 | 124 |
| base, C3 (Phase 0) | 90 89 89 | **85** 89 89 | 89 90 89 | 1 | 85 | 2,005 | 251 |

Iterations 97 to 122; no crash and no missing output; the two timing runs at seed 1 gave 89 and 89. Diagnosis
(`runs/p7_rel_diag/`):
1. *Through stage 4 the final tree is the base, number for number.* The pose records of the final tree and of the
   base's G3 run of the same seed are identical in every recorded number of every sampled particle (direction and
   in-plane indices, angles, shifts, score, angular change, scanned fraction) in all 64 iterations of stages 1 to 4
   at seed 6 (each of the three final runs), all 68 at seed 1 and all 71 at seed 9, with the same sample in every
   iteration. They first differ in stage 5's first iteration, where two runs of one tree first differ as well
   (final seed 6 run 1 against run 2: 64 identical, then 21 % of the directions the same): after the map
   symmetrization, as Phase 0 found on both routes.
2. *Seed 6 lags from stage 3, as on the base and on C3.* Stage 3 leaves after 9 iterations at FSC 0.5 = 20.4 A (the
   other seeds 14.8 to 15.5 A), stage 5 ends at 7.8 A, stage 6 at 8.4 to 8.6 A. Stage 8 then recovers it or not:
   run 2 in 25 iterations to 4.29 A (shell 90), run 3 in 25 iterations to 4.35 A (shell 87, one below the flag),
   run 1's stage 8 ended after 9 iterations at 6.94 A (shell 83). The base's three: 25 iterations (shell 88), 17
   (90), 11 at 7.59 A (83); C3's flagged run 14 iterations at 5.10 A (85).
3. *The flags' first sustained gap* (FSC 0.5 more than two shells apart for three iterations): run 1 against run 2
   at iteration 90 (stage 7); run 3 against run 2 at 96 (stage 8); run 1 against the base's run 1 at 91 (stage 7);
   run 1 against C3's seed 6 run 2 at 90 (stage 7), with other directions from iteration 1 (the routes round
   differently, 0.2 % of the directions, as in Phase 0).
4. *Verdict.* No race, lost update, wrong sample, stale buffer or failed numerical check is shown; every run's
   records pass. The stall is seed 6's on both trees and both routes; two flags of three against one of three (and
   a run exactly at the flag shell) is not a rate at three runs a seed. Reported under R9, which is not flagged.
   The flagged runs' projects, final and half maps, FSC files and pose records are kept (`p7/final/S1_G3/s6/r1`,
   `r3`).

**Gates, suites and identity on the final trees** (`runs/p7_gates/`, `runs/p7_checks/`; not timed).
- `scripts/check_tree.sh` and `mlx_seam` pass. The working tree's three builds (Release with MLX, Debug with MLX,
  Release without MLX; no compiler warning) pass the fast gate, 15 of 15 each. Release with MLX: `unit_parallel` 869
  assertions (its `suite=resource_plan` 376), `forked_process` 255, `unit_reconstruction` 3,003, `unit_pftc_align2D3D`
  10,041, `gpu_route` whole 2,502 under `mlx=yes` and under `mlx=auto` (`suite=device_lifetime` 205 under each),
  `lib_polar_matching suite=fill_flow_matrix` 167, the master GPU flow's four `master_step_reference` fixtures with
  `suite=all` and `suite=plants`. Debug with MLX: `resource_plan` 376, `unit_parallel` 869, `forked_process` 255,
  `device_lifetime` 205 under each key, `pcg_reconstruction` 93. Release without MLX: `resource_plan` 376,
  `unit_parallel` 869, `forked_process` 255, `unit_reconstruction` 3,003, `gpu_route mlx=auto
  suite=pcg_reconstruction` 25. `scripts/run_mlx_qualification.sh metal` passes on Release and on Debug (the CUDA
  texts through clang's front end and on the host with their plants, `gpu_route mlx=yes` whole, the PCG phantom
  under `auto`, `lib_polar_matching`). `multistate_workflows suite=shc` passes under `mlx=yes` and under `mlx=no`
  (three states found, accuracy and ARI 1.0 against the planted states). The summary of section 7's gates equals
  Phase 0's summary of the base line for line (`runs/p7_gates/summary.txt` against `runs/p0_gates/summary.txt`):
  the one failure is the base's own, 12 checks `fraction cFAR: default plot retained` of `lib_reconstruction`'s
  5,969 on both Release builds, which is also why `run_mlx_qualification.sh cpu` exits 8 on that step alone.
- The key-off identity (`mlx=no`, one thread
  a process) on the final install, run at Phase 6's end on the same bytes (`runs/p6_identity_p6_e.txt`):
  `simulated_workflow suite=6vxx` 189 files, streptavidin `solve3D` in shared memory 139 payloads and at `nparts=2`
  144, the three-state case on two lanes 113: all identical to the base.

**Records and memory.** All 58 runs of this phase end with status 0. Their record checks pass (the path's seed in
every pass of parts, every part once a pass with a done time, one record a pass and part, the GPU route in every
part's record) in every run but S5's known flag, on the base and the final tree alike: at box 364 a part's MLX peak
less its resident bytes is above its work share (Phase 0's miss; the particle flow's, outside this plan's steps).
The memory against its charges was measured in Phase 6 on these bytes (the PCG's peak 0.70 to 0.73 of its charge, a
lane's 0.72 to 0.84; the three lanes' peaks and caches together 12.5 GB at S6 and 22.3 GB at S7).

**Decisions taken in this phase.**
1. *No source change.* The final tree is Phase 6's end; the phase verifies it. The dense rows' host bytes in a
   part's demand, which Phase 1 left to the resource phase and Phase 6 did not take, stay out (30 MB of a part
   charged 12 to 40 GB): adding them here would have changed the verified binary.
2. *The key-off identity is Phase 6's.* It ran on `frozen/p6_e` three hours before this phase and the working
   tree's build is that install byte for byte; it was not run a third time (ruling R10).
3. *R11 is not used*: its condition failed in Phase 1, so the C3 references are this run's own Phase 0 blocks.
4. *The seed-1 observation of R9's block is the first timing run* (no `print_states`, which changes no result); the
   reliability rounds at seed 1 are runs 3 to 5. Every attempt is in the tables.
5. *The label rule is read on medians* (Phase 1's decision), with the lower tail reported.
6. *The quality block ran alone on the machine* (not beside the gates), so that the reliability walls can be read
   against Phase 0's.
7. *A tool of the run was corrected*: `tools/ptrow.py` counted the lanes' dealt passes, whose bench record has no
   seed line, as a seed mismatch; it now checks the parts' passes. No run's verdict depended on it.

**Rulings applied.** R1 (only this run's driver alive before every run and test; `uptime` in every log), R3 (base
and final are frozen installs of one mlx-fortran copy, `9089786`, interleaved), R5, R9 (above), R10 (identity not
repeated on the same bytes; the quality runs one at a time without waiting), R13 (decision 4's revised verdict).

**For the maintainer.** The report holds this list in full; the first three are the ones to read.
- The nonuniform filter's device takes two to three times its size function, and the pass does not hold its arrays
  when it fits the model's cube (Phase 6).
- The dense rows' host bytes are not in a part's demand (decision 1 above).
- The lanes' dealt passes write no seed line in `QSYS_RESIDENT_BENCH` (the seed is sent with the JOB).
- `refine3D_auto` refuses `nparts=0`, on the base too; A0 at S6 ends on two lanes because a part is charged twice
  its footprint.
- Nothing ran on an NVIDIA card (decision 2): the report lists the Blackwell steps.

**Files changed in this phase** (3, `engine/fence.py check 7`): this note (this entry, a file-table row, and four
path placeholders left in the Evidence of Phases 4 and 5 written out), `AI_notes/notes/planned/
gpu_whole_run_flow_report.md` (new) and this note's row in `AI_notes/notes/README.md` (row added to the file table
first, ruling R4). Nothing is committed or staged.

**Evidence** (under `~/agent_runs/gpu_whole_run_flow/scratch/keep`): the journal `state/journal_phase_7.md`; the
runs `p7/<install>/<point>_<layout>/s<seed>/r<repeat>/` (logs, `run_info.txt` with the command and the load, BENCH
records, `bench_summary/`, FSC and RESOLUTION files, checksums of the final maps, the packed pose records), the
chains' logs `m5/chainlogs/p7_timing.log`, `p7_a0.log`, `p7_quality.log`; the tables `p7/final_g3_table.txt`,
`final_a0_table.txt`, `stage_tables.txt`, `quality.txt`, `table_q.tsv`, `table_all.tsv`; the diagnosis
`runs/p7_rel_diag/`; the gates `runs/p7_gates/` (`summary.txt`, a log a gate), `runs/p7_checks/`; the identity
`runs/p6_identity_p6_e.txt` with its comparisons; the installs `frozen/base_gpu` and `frozen/final` (= `p6_e`);
the base's machine check `runs/p7_info/base_info.log`. Commands: `PT_DIR=p7 tools/chain_pt.sh <name> quiet|go
"<install> <point> <G3|A0> <seed> <repeat> [print_states=yes]" ...`; tables `tools/p7_final.py [reps] [A0]`,
`tools/p7_quality.sh`, `tools/res_same.sh <run> <run>`, `tools/rel_diag.py <run> <run>`; gates
`tools/p7_gates.sh`.

### Fitted onto master (2026-12-22, M5 Ultra, by hand after the run)

The run's code is fitted onto master `0f6c68ce6` in a separate copy. Two things differ from the run's final tree:

- *The PCG device's allowance stays at 128 bytes a padded voxel* (Phase 6 had 96): master's `c02535e9e` measured 91 to
  118 bytes on CUDA. `REC_CACHE_CLEAR_BYTES` is gone, since the cache's room follows from the allowance again. The
  kept operators are charged beside it as Phase 6 left them.
- *A PCG that the card does not hold solves on the host under `mlx=yes` too* (master's rule), on a lane as in the
  master; only a model cube that does not fit beside a fitting PCG refuses the plan.

Built with Pixi's gfortran 15.3 and mlx-fortran `6e1ed6b`: Release and Debug with MLX and Release without, the fast gate
15 of 15 on each. Release: `gpu_route` under `mlx=yes` and `mlx=auto` (2,515 checks each), `unit_parallel`,
`unit_reconstruction`, `unit_image`, `unit_pftc_align2D3D`, `forked_process`, `fill_flow_matrix`,
`multistate_workflows suite=shc` and the four `master_step_reference` fixtures pass; the device suites pass in Debug,
the CUDA texts pass clang's front end and the host shim. With `mlx=no` the three-state case equals master's in all 113
payloads and `simulated_workflow suite=6vxx` in all 189 files.

Open after the fit:

- The `mlx=no` comparisons of streptavidin were still running at the hand-over. No timing was repeated.
- `solve3D` on the three-state set with `nparts=0` stopped at its final assignment while other tests held memory: a
  part was charged 39.2 GB beside the master's 10.1 GB, against 49.2 GB of headroom. The run's own tree finished it
  with 82 GB. The 128-byte allowance makes the master's charge larger than the run's; not repeated on a free machine.
- Nothing ran on Linux or on an NVIDIA card.
