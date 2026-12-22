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
4. (2026-12-20, Hans; revised 2026-12-21) The loop is judged as one step: the moved steps stay if the loop's own time
   per iteration falls by more than 30 % at the largest box measured (the repository's rule for a second code path),
   and no scaling point's iteration is more than 5 % slower (guessed). The loop is the slowest part's reference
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
  overlaps once and using the slowest part on G3. Keep table fill and SHC outside this subtotal. Require over 30 %
  reduction at S5 and at most 5 % increase in total time per iteration at each S1–S7 point. Report stage breakdowns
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
  changed search semantics. If decision 15 fails, keep the master's assembly and continue with Phase 4 in it. If
  decision 4 fails, withhold the changes it judges and report the failed comparison.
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
| Adjacent testers, existing suite registrations and `scripts/checks/mlx_seam.py` | Tests and enforceable rules | each (the owning phase) |
| `AI_notes/policies/` | MLX backend, reconstruction, reprojection, NU, resources and project ownership contracts | each (the owning phase) |
| `docs/guides/project_workflows.md`, `docs/installation.md` | What a layout's lanes run, where a page describes it | 6 |
| `AI_notes/notes/planned/` | This note and its report | each (the report in 7) |

## Progress

Append one dated entry per phase with machine, revisions, changed paths, commands, exit evidence, log paths,
decisions and remaining issues. Mark a superseded result explicitly. Resume from the last verified exit.
