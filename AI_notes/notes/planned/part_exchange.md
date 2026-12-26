# One exchange for the parts' sums

**Planned, 2026-12-25.** Implementation base reviewed at `f1150a9e2`. Nothing built. The three deliverables
are **solve3D/refine3D, solve2D/refine2D and FLEX PCA**. Phases 0 to 6 are one unattended run on the
dell (Linux, CUDA), independent of the maintainer's M5 solve3D benchmark. Phase 7 is the M5's part
(macOS, Metal) and follows that benchmark. Phases 2, 3 and 4 each depend on Phase 1 alone and have
their own acceptance records. Finish all three before closing this plan.

## 1. Why

Parts of a repeated local job currently publish short-lived sums on the filesystem. A busy shared
filesystem can hold up the last writer and every reader, even when the processes share a machine.
The M5 recorded 4.7 s of writing, reading and addition in a 94 s solve3D run and 0.33 s in the
solve2D master in 66 s. Four FLEX workers wrote 6.36 GB over five fit rounds on the M2 Ultra.
The goal in **each** workflow is zero filesystem traffic for eligible contributions, predictable
completion under storage load and unchanged science. [Section 7](#7-measurement-and-acceptance)
separates the existing measurements from estimates.

## 2. Contract

- One layout per domain operation, one publication protocol and one numerical reducer per operation.
  Files and shared memory expose the same typed records. A worker writes only its own contributions.
  The master alone owns project updates, even when a lane assembles a state.
- For fixed inputs and partitioning, each output element receives parts in ascending part order.
  Keep all kinds, normalization points and checks. Threads may own disjoint output elements.
  Completion order, waves, the carrier and the number of reduction threads must leave the same bytes.
- The expected set is fixed before launch. A published empty contribution is distinct from an absent
  one. No incomplete set reaches a blend, solve, state decision or durable publication. A failed pass
  cannot be retried on another carrier or another device.
- Preserve the current formats and lifetimes of 3D trailing chains, frozen sets and final snapshots,
  2D carried sums, FLEX models and delivered products. Continuing a run needs no exchange state.
- A job without an exchange inherits no previous request or view. In-process paths that already keep
  sums in memory stay there. A file pass makes no shared allocation, mapping or descriptor transfer.
  Script queues retain their completion rules. Existing resident JOB/DONE semantics remain authoritative.
- Keep [layering and project ownership](../../policies/layering_and_project_ownership_policy.md),
  [resource admission](../../policies/resources_policy.md) and the [test process budget](../../policies/test_environment_policy.md).

## 3. Decisions and scope

Decisions 1, 2 and 8 retain the original rulings, and 10 to 12 are the maintainer's of the review on
2026-12-25. The maintainer confirmed all three applications on 2026-12-25. The remaining choices are
implementation defaults proposed here. Record any changes by number. The original baseline `8045eed41`
is `a23fc034d` since the rebase.

1. One exchange serves all three applications. No timing result in one cancels another.
2. Judge readability before speed. Keep the call sites at the existing publish and reduce boundaries.
3. Use shared memory for eligible resident jobs on one node and files elsewhere. The Unix socket
   passes descriptors only. Sending the arrays before DONE could block a sender waiting for the
   master to drain the socket. Another lane can also need the same input in a later job.
4. No user key or environment switch. Select once per producing pass, after admission, by one
   resource-layer predicate. Require a resident queue, a repeated operation and enough host room.
   Determine repetition from the enclosing iteration or fit budget, including its last iteration.
   Do not probe disk speed at runtime.
5. Single reconstructions, native finals and offline `make_cavgs` use the file carrier. Include
   those producers and consumers in the migration. A fresh mapping costs nearly a file pass on the M5.
6. Keep the existing partition, lane count, thread budget and device route when choosing a carrier.
   Prefer files when optional shared storage would displace a lane. Account for both carriers,
   including fixed `nparts`, planned `nparts=0` and readmission in waves.
7. A whole stage-1 start on a lane keeps its one-process behaviour. A resident process alone
   does not imply an exchange.
8. **Ruled, 2026-12-25.** All transient 3D parts go through the exchange, including files. A file
   writer holds one private slot and a concurrent half pair holds two. Measure and charge that peak.
   Keep the raw artifact codec for longer-lived sets and as a test reference. If full slots break a
   supported layout, bring the measured case and a bounded-slice proposal back before changing this ruling.
9. Reuse storage within one queue environment at the working shape. Retire it at REST.
   `distr_cleanup` calls `qenv%kill` between refine3D runs. Lane PIDs persist across stages
   (`eef3c5a92`), but a fresh stage pays first use again. Keep no uncharged native-box reservation.
10. **Ruled, 2026-12-25.** The file carrier keeps today's names, scratch roots and guards. The master
    deletes the expected files before dispatch and a part publishes by temporary file and rename.
    No script token, generation directory or standalone file mode. Run and generation identity exist
    only for shared memory, in the resident JOB. A late writer of a killed earlier run in the same
    directory is not detected on files, as today.
11. **Ruled, 2026-12-25.** Publication status is an ordinary header field, written last. Nothing reads
    a slot before its part's DONE, so there is no atomic word and no synchronization in the C binding.
12. **Ruled, 2026-12-25.** All validation of this plan on the M5 (builds, suites, identity and timing)
    takes at most 8 machine hours, with 6 as the target. Section 7 has the budget and the order in
    which cases are dropped. Loaded-storage measurements are outside it and wait for a named system.
13. **Split, 2026-12-25, at the maintainer's request.** The dell carries the code of every platform, the
    suites, the CPU identity runs, the CUDA route and a first timing. It has 24 cores, 62 GB and an
    RTX PRO 2000 Blackwell with 16 GB. The M5 carries the macOS build, the process cases on macOS,
    the Metal route and the timing verdict. Work passes to the M5 as one diff after Phase 6.
14. **Ruled, 2026-12-25.** The FLEX runs take any project of aligned particles. On the dell these are
    the finished solve3D projects of TRPV1 (35,645 particles, C2) and streptavidin (11,402, D2). They
    have no known truth, so A, B and C are compared with each other. Truth scoring stays with
    `flex_pca_blobs`, whose heterogeneity is planted.

**Outside this change.** Multi-node memory transport, direct GPU writes into slots, a shared writable
accumulator, changes to numerical kernels, stream scheduling, `cls_expansion`, orientation documents,
sigma2 and probabilistic readouts. FLEX particle lists, basis/prior inputs and twice-read `embedstats`
stay on their current paths. Measure the 3D model download in Phase 5 only.

## 4. Common design

### Ownership and interface

| Owner | Interface and lifetime |
| --- | --- |
| Domain | One layout builder beside each allocation owner, used for sizing and access. Return typed fields by stable field ID. Own scientific validation, empty semantics and reduction. |
| Strategy | Own the logical exchange from before the producing dispatch through the final reader. Pass it to in-process assembly. Give qsys a bounded job description and role. |
| Resources | Choose carrier and charge bytes from the layout. Keep allocation records and GPU shares independent of exchange metadata. |
| qsys | The resident pool owns the backing object. A queue borrows it. The worker sees only its current job's exchange, scoped like `resident_job_allocation`. A file part needs no context: it writes today's names. |
| Foundation, `src/utils/comm` | `shared_memory` owns a mapping and descriptor. `part_layout` computes sizes, offsets and layout identity. `part_exchange` owns slot access, validation, publication and retirement. These modules import neither qsys nor scientific types. |

The intended call sequence, with argument names illustrative, is

```fortran
! The strategy builds the layout, admits the pass and keeps its identity.
call exchange%begin_pass(layout, generation, storage)
call qenv%gen_scripts_and_schedule_jobs(job_descr, exchange=exchange)
call exchange%seal()
call assemble(params, build, exchange)
call exchange%finish_pass()

! Inside the worker's existing publication routine.
call exchange%open_slot(part, item, slot)
call pack_contribution(slot)
call slot%publish()
```

The reader opens a validated slot, obtains typed contiguous views, applies the domain operation and
releases the views before closing the slot. Use named integer constants for fields and kind-specific
bindings. No strings or dispatch in element loops. Require explicit `new` and idempotent `kill` on
resource owners. Never copy an owning handle or retain a pointer into a closed or reused slot.
The queue lends access at the strategy boundary. FLEX methods see only their rounds interface.

### Record and transaction

1. The master creates a unique run identity independent of the scientific RNG and a strictly increasing
   generation for each producing pass. Keep backing-object identity, contribution generation and
   scheduler pass ID distinct. Key each slot by family, run, generation, part and item. Include format
   version, number of parts, item count, layout digest, capacity, used bytes and publication status.
   A file's header has no run or generation (decision 10). It keeps the identity its codec checks today.
2. Build the layout in canonical part, item and field order. Allow different capacities per item and
   actual lengths up to capacity. Include field ID, kind, rank, extents and aligned offsets in the
   layout identity. Digest the declared capacities and field shapes. Record actual variable
   lengths separately so a worker can reproduce the identity before packing. Use checked 64-bit arithmetic before every sum, product, alignment and conversion.
   Explicitly encode fixed-width values. Never serialize a Fortran derived type's in-memory representation.
   Check bounds, overlap, kind, shape and exact file size before associating a pointer or allocating from
   an input length. A digest supplements those checks.
3. Clear publication state on reuse. Each writer fills only its assigned slots, records valid lengths
   and publishes last, by an ordinary header field (decision 11). For files, close a sibling temporary
   and publish atomically. Refuse duplicate publication. Send success only after every item is published.
4. Seal after the scheduler accepts all expected successes, or after the in-process producer returns.
   Check the entire expected header set, including skipped states and both fits, before consumption.
   Reject missing, duplicate, wrong-generation, wrong-layout or malformed data. Never sum padding.
   A failure during payload read discards partial reductions and aborts before their output is committed.
5. Keep the sealed generation readable through all dependent jobs. Release each file after its last
   reader and remove unconsumed items and temporaries on close. Wait for every reader before clearing
   or replacing backing storage. On failure stop writers and readers before cleanup. A restarted run
   never accepts an abandoned generation of shared memory. For files the master deletes the expected
   names before dispatch, as today. Log family, generation, part, item and reason on failure.

### Delivery and fallback

- **Resident lanes.** Extend the counted JOB fields separately from the allocation and command.
  Carry the role, family, run, generation, backing ID, size and layout identity. Keep
  `RESIDENT_MAX_FRAME_BYTES` enforced. Store a variable slot directory in the mapping and validate it
  against the expected schema. A producing lane can take several parts in waves. An assembling lane
  may have produced none. Both obtain the same backing before first access.
- **Descriptor transfer.** Use a private Unix socket pair per capable lane, descriptor 5 beside pipes
  3 and 4. In `simple_spawn_lane` duplicate sources clear of all targets first. Set close-on-exec on
  every retained descriptor. Use `SCM_RIGHTS` with the backing ID and length, exactly one descriptor
  and bounded send/receive. Reject truncation, wrong sizes and stale transfers. Close every received
  descriptor on error. Track delivery by lane incarnation and backing ID, including new and replaced
  lanes. A JOB requiring a new mapping must adopt it before running its command.
- **Storage.** Linux uses `memfd_create`, macOS exclusive `shm_open` with immediate unlink. Size a new
  object once, then map it shared. Grow by replacing an idle object. Release old mappings on all
  holders including surplus lanes. REST has no acknowledgement today. For a pool with outstanding
  mappings, acknowledge release by backing ID with a bounded wait before reclaiming the allowance.
  Keep this control reply separate from job completion. Leave ordinary REST unchanged.
  Cover STOP, pool termination, child `forget`, failed spawn and parent watchdog exit.
- **File jobs.** The same logical header and domain payload travel through files, for script queues
  and resident lanes alike (decision 10). Keep today's name builders, scratch roots and working
  directories. Use one file per 3D half or 2D contribution. In FLEX keep one file per part holding
  its one or two fits, published in a single rename. The master deletes the expected files before
  dispatch. Both sides build the layout from their own parameters, and the reader checks the header's
  layout identity. Write only valid payload bytes and use checked file offsets independent of mapping
  padding. A malformed file always fails. Never search another name when an expected file is missing.
- **Failure boundary.** Unsupported operations, insufficient room or failed setup before any producer
  starts select files for the entire generation with one logged reason. After dispatch a descriptor
  mismatch, failed mapping, lost active lane or failed job aborts the pass. No partial replay. A header
  published by a lane killed before successful DONE never makes the set eligible.

### Memory accounting

Choose capacity using the domain layout. Sum all parts and items even when concurrency drops. Charge
shared backing once at node level during production and reduction, including retained capacity between
passes. Charge private file buffers per live writer or reader, temporary copies, directory and scratch
at their actual peaks. Include retained spectra, chains, GPU cache on unified memory, cgroup limits
and planner safety factors. Do not add mapped pages back repeatedly as reclaimable idle lane RSS.
Measure the accounting on each OS. If ownership is uncertain, use a conservative allowance.
Report estimated, allocated and used bytes, peaks and their measurement kind in `RESOURCES`.

## 5. Application contracts

### 5.1 solve3D, refine3D and reconstruction

Follow the [reconstruction](../../policies/3D/reconstruct3D_policy.md) and
[refinement](../../policies/3D/refine3D_policy.md) policies.

- In `run_iteration_parts` open the exchange only for the job producing partial reconstructions.
  With `pose_cont=yes`, the discrete job has `volrec=no` and the follow-up produces the sums.
  Skip requests that emit no partials. Cover both `finish_empty` and `finish` in the matcher,
  `inmem_execute_iteration`, and `rec3D_service` in-process and queued calls.
- One item per state and half per part. Publish valid zero-contributor headers without payload.
  Preserve geometry, limits, padding, sampling, state, half, provenance, contributor count, applied
  mass in double precision and weight-set generation and layout identity. Keep hard labels, weight
  sets and in-process weight tables. Validate before `find_empty_states` counts contributors.
- Use the existing row lengths and packed complex B and real D. Share the count, copy and add
  operations of `pack_raw_records` and `add_raw_records` with the slot views. Bound capacity by the
  complete stored half lattice, including its Nyquist mate, or a **proved** tighter bound. The safe
  starting bound is `(lims3(1,2)+1) × size(k) × size(m)` entries plus the row lengths and header.
  The candidate to prove is the half ball of radius box + 3. At the current constants every deposit
  lies within `OSMPL_PAD_FAC × box/2 + √3 × KBWINSZ` = box + 2.6 of the origin. It reserves 437 MB
  a slot at box 256, where the full half lattice reserves 808 MB.
  Pack only used entries to files. Validate each row and the final prefix sum before adding.
- **Regression case from review.** At box 162 rotate (68,44) onto the positive body diagonal.
  Its squared plane radius is 6560, inside 81². Padding gives 93.5236 along each axis. The separable
  window includes (95,95,95) with positive density at radius 164.545. The draft's radius 164
  would cut that row at 94. Plant this truncation and a wrapped Nyquist error.
- Pass the sealed producer identity through `assemble_distr_iteration` to `rec3D_master_exec` or
  `assemble_refine3D_on_lanes`. Both `schedule_resident` and `schedule_dealt` allocate new scheduler
  IDs. The assembler reads all parts of its state using the producer's identity. Preserve the
  ordered half reduction, existing file-unit serialization and combined thread budget. Reuse
  `add_raw_slice`. From slots, add both halves in one loop over (half, slice), the parts in order
  inside each slice, so that the whole team adds without a nested team. Keep trailing blend, final
  replay, state records and project commit in their existing owners. Retire only after state jobs
  and `commit_rec_states` finish.
- At the observed 431.8 MB per packed slot, three parts at box 256 represent 2.59 GB per state,
  10.36 GB for four. Full half-lattice capacity is larger. Price reserved capacity separately from
  packed file bytes and measure one writer, the two-half master and simultaneous state assemblers.

### 5.2 solve2D, refine2D and class-average assembly

Follow the [solve2D policy](../../policies/2D/solve2D_policy.md).

- In the distributed iteration keep `carryover_needs_full_update`, sample selection and sigma2 setup
  in place. For `restore_cavgs=yes` prepare one item per part before scheduling. With restoration off
  publish and consume nothing. Route the matcher and offline `make_cavgs` through the same
  `cavger_write_contribution`. Pass the sealed set through `run_distributed_cavg_assembly` and
  `cavgassemble_exec`. Carry the file context through the offline assembly hook too.
- The `cavg_sums` owner defines the contribution schema. Include part, class count, crop box, sampling,
  Fourier shape, effective fractional flag, real offsets and integer populations each shaped
  `(2,ncls)`, complex single numerators and real CTF² sums each shaped
  `(fdim(box_crop),box_crop,ncls,2)`. Size both halves, metadata and alignment. A part with no
  sampled rows publishes zero sums and counts with the actual reference offsets.
- Merge alignment documents and readouts as today. In `cavger_assemble_sums_from_parts` validate
  geometry and fractional agreement, take offsets from part 1 and preserve the warning for differences
  above `1.e-3`. Sum the two half populations and arrays once in part order. Apply centering and
  `commit_carryover` once, then restore, write FRCs and update the project in the current order.
  Keep the carried `cavg_state.bin` codec and atomic replacement. Missing or incompatible carry
  forces a full update. Missing current contributions fail. Retain the in-process restoration path.
- Split the current combined I/O, sum and blend timer. Record worker conversion and publish separately,
  including any GPU fetch. Preserve the existing file name helper for standalone callers. Remove only
  superseded contribution serialization after proving its users. Leave state serialization intact.

### 5.3 FLEX PCA

Follow the [FLEX fit policy](../../policies/mlx_flex_policy.md).

- `master_plan_partitions` retains contiguous particle lists. Derive row counts per part and fit
  from these exact ranges using `flex_half_counts` and `flex_pca_half_of`. Preserve the split checks
  in `flex_partition_valid`. Project even/odd and the mod-4 fit split serve different purposes.
- In `dispatch_round` describe the current fit shapes after iteration setup. Give the layout to
  `flex_pca_rounds`. Its strategy implementation `master_run_stage` admits and dispatches the round.
  Cover `PCA_STAGE_PROBE` with paired A/B or a single selected fit, and `PCA_STAGE_FULLSET` with one
  joint fit. `PCA_STAGE_EMBED` and cached embedding do not request this exchange. Preserve local
  `cache_dir` placement for files through the artifact catalog.
- Publish one item per fit per part. Validate stage, iteration, fit ID, fit count, rank K, band shape,
  pair count, mixture count M, selected row count R and valid count. Store ordered integer particle
  IDs, double gamma(K) and log likelihood, and both halves' real packed kernels and complex RHS.
  For P packed positions their bytes per fit are `2 P (4 K(K+1)/2 + 8 K)` at the current kinds.
  Include optional double mixture arrays of shapes (M), (K,M), (K,K,M), (K,K) and warm rows (R,K)
  precisely when borrowed. Rebuild the layout when rank, mixture, warm-up or fit count changes.
- Preserve `probe_part_borrow` and `probe_part_restore` ownership. Never transfer a mapped pointer
  into an owning allocatable. Validate each list against its exact expected ordered slice and require
  complete coverage per fit. Use the same fold for paired and single paths, in part then fit order.
  Add sufficient statistics and kernels in their current kinds. Copy warm rows into their exact
  ranges. Reject interleaving, gaps, unexpected optional blocks and wrong ranks before the M-step.
  Release views before solving. Preserve worker device release before DONE and master device admission.
- Keep the probe-state inputs and embedding readers separate. Time the worker's fetch, pack and write
  separately from the master's wait, validation and fold. Record the joint round separately from A/B.

## 6. Implementation and validation

| Phase | Where | Change type | Depends on | Exit evidence |
| --- | --- | --- | --- | --- |
| 0 | dell | Measurement | None | Frozen A/A record for each application |
| 1 | dell | Common infrastructure, identical behaviour | 0 | Both carriers, real processes, failures, admission, unchanged unrelated jobs |
| 2 | dell | Identical 3D outputs | 1 | 3D matrix and measurements |
| 3 | dell | Identical 2D outputs | 1 | 2D matrix and measurements |
| 4 | dell | Identical FLEX outputs | 1 | FLEX matrix and measurements |
| 5 | dell | Measurement only | 2 | Timed 3D model reads and recommendation |
| 6 | dell | Integration and documentation | 2, 3, 4, 5 | Combined tree, three validation records and the M5 hand-over |
| 7 | M5 | Acceptance on macOS and Metal | 6, the maintainer's read and his benchmark | Process cases, Metal route, one identity run per family and the timing verdict |

**Phase 0 — baseline.** Record the exact revision, changes since the reviewed base, compiler,
hardware, filesystem paths and placement, thread and memory limits, fixture checksums and launch lines.
Keep Release and Debug builds with tests and fast-gate results. Run each production case below twice
with `SIMPLE_SEED=20261221`, `mlx=no nparts=2 nthr=1` on fresh identical copies. Record actual
master and lane teams. Freeze the deterministic output list and any exclusions. Use section 7 for
timings. Repeat the prepacked probe on Linux. Measure shared page accounting and file buffer peaks
with representative allocations. Never change an expected answer to match a new build. Establish which
GPU workloads of section 7 the unchanged tree completes on the 16 GB card and at how many lanes.
FLEX runs on aligned projects already there (decision 14).
A workload that the unchanged tree cannot run on CUDA is recorded and left to Phase 7, not repaired here.
**Exit:** each application has a reproducible baseline and timing spread. A missing fixture holds
only its own qualification. Keep independent implementation work moving.

**Phase 1 — common layer.** Add the foundation objects, transport, pool lifecycle and planner terms.
Exercise both carriers through injected capacity and capability in tests. No production switch.
Add `part exchange` to `unit_parallel` and its suite help. Extend `qsys_resident`, `resource_plan`
and the existing `forked_process` process cases. Verify the file carrier through a generated script,
a resident job and a direct part call, all with today's names. Test a working directory containing spaces.

- Test 1–5 parts, fewer lanes than parts, reversed finishes, zero payload, short arrays and 1/2/4
  reduction threads. Plant overflow, bad alignment, overlap, missing or duplicate publication, wrong
  version, pass, item, field, truncated input, stale temporary and, on shared memory, a late
  previous-generation writer.
- Exercise exact fit, one byte short, no shared facility, idle footprint, resize, late and surplus
  lanes, replacement, unrelated JOB after use, REST and child inheritance. Kill a worker before
  publication and between publish and DONE. Kill the master. Inject missing and wrong descriptors.
  Require bounded failure and no surviving mappings, handles or children. Verify fallback produces
  a complete file set and never mixes carriers. Recheck timings and memory with BENCH disabled.

**Exit:** `simple_exec test=unit_parallel`, `test=unit_ipc` and `test=forked_process` pass on Linux,
including the planted faults. They pass there a second time in a scratch copy that takes the macOS
branch of `simple_posix.c` (`shm_open`, unlink, one `ftruncate`), which Linux also supports. macOS
itself is Phase 7's. An unrelated job retains its command, result and completion behaviour. Record
unsupported platform paths and list every place where the code differs by platform.

**Phases 2, 3 and 4 — integrate each owner from section 5.** For each row exercise the existing
file baseline, the new file carrier and resident memory at identical partitioning. Use a test-only
injected allowance or a recorded scratch-build override for the forced file arm. Verify automatic
selection separately, including `nparts=0`, fixed parts in waves and a script queue. Verify it in the
planner's suite and by one `nparts=0` run per family. Use a script queue where one is available.
Otherwise Phase 1's generated script stands for it and the route is listed as untested. Confirm the
unchanged single-process behaviour against its own baseline. Give each row a separate result.
Cover the additional cases in the unit and library suites wherever a suite reaches them. Add a
production run only where none does, within the budget of section 7.

| Phase | Existing `simple_exec test=` entries and production runs | Additional cases and required comparisons |
| --- | --- | --- |
| 2 | `unit_reconstruction`, `lib_reconstruction suite=fractional_reconstruction`, `solve3D_addon`, `multistate_workflows suite=labels_lane_reset dir=<frozen-pass>`. Identity runs: bgal refine3D for three iterations at one and at two states, and native reconstruct3D. Timed: bgal solve3D. | Master and lane assembly, empty half/state, continuous follow-up, hard and weighted contributions, trailing blend and restart. Compare B, D, counts, masses, chains, manifest, FSC, half maps, maps and project rows. Require both halves in the lane-reset product list. |
| 3 | `unit_reconstruction suite=class_average_carry_over`, `unit_pftc_align2D3D`, `simulated_workflow suite=6vxx`. Identity runs: streptavidin refine2D for three iterations and make_cavgs. Timed: TRPV1 solve2D at 200 classes. | Empty sample, crop change, restore off, fractional and forced full updates, continuation with changed part count, bad geometry, mode and offsets. Compare contributions, populations, offsets, carried bytes, FRCs, class stacks and particle/class rows. Verify the warning and part 1 offsets on disagreement. |
| 4 | `unit_heterogeneity suite=flex_probe_fit`, `lib_heterogeneity`, `flex_pca_blobs nthr=4`. Identity runs: `flex_pca_blobs` and the aligned streptavidin project. Timed: the aligned streptavidin and TRPV1 projects with four parts. | Paired, selected single and joint fits, unequal shard lengths, changing rank, mixture warm-up on/off, local scratch and cached embedding. Plant swapped fits, reordered or missing rows and bad kernel shapes. Compare IDs, counts, likelihood, gamma, mixture buffers, warm rows, packed arrays, bases, assignments and state maps. |

**Exit for each row:** planted faults are detected, deterministic output bytes match, the memory
gate and [storage criteria](#7-measurement-and-acceptance) pass, and the application has a result
for each tested route. On GPU run `test=gpu_route mlx=yes` and the timed workloads of section 7, including
`test=flex_pca_blobs nthr=4 mlx=yes`. Check the actual device records. Compare identical frozen
inputs to the reducers byte for byte. For variable GPU trajectories retain the existing scientific
gates. For FLEX compare basis cosines, coverage, assignments and overlap-matched state maps between
A and C, and separation and adjusted Rand index against the truth of `flex_pca_blobs`. On the dell
this is the CUDA route. List untested Metal, cluster or real-data cases without claiming parity.

**Phase 5 — model reads.** The M5 bgal record has 0.86 s of polar and 0.93 s of Cartesian model
writes. Reuse `rt_cart_refs` and time the polar read within `read_reprojection_model`. Isolate
reads inside the reference preparation interval, 7.6 s on the M5, on the dell's local storage.
**Exit:** report bytes, exposed times and a separate recommendation. No model transport change.

**Phase 6 — close.** Run `./recompile.sh --with-tests`, affected suites, high-level cases and
`scripts/check_tree.sh` on the integrated tree. Recheck shared pool reuse by alternating the three
families in a process test. Update the owning policies, test help and generated indexes through their
generators. Propose any skill changes for approval. **Exit:** one report with the three outcomes,
decisions, deviations, commands, comparisons, measured peaks, pending platforms and remaining risks.
It ends with Phase 7's hand-over: the commands in order, their fixtures and what each must show.

**Phase 7 — the M5.** Runs in a session on the Mac, on the reviewed diff, within decision 12's budget.
Build Release and Debug with tests and run the fast gates. Run `test=unit_parallel`, `test=unit_ipc` and
`test=forked_process` with the planted faults, `test=gpu_route mlx=yes` and
`test=flex_pca_blobs nthr=4 mlx=yes`. Compare A and C byte for byte in one `mlx=no nparts=2 nthr=1`
run per family, the 3D one at two states. Then take section 7's M5 timings. A defect found here is fixed
with its test and the affected dell exit is repeated. **Exit:** the three deliverables have their verdicts
on both platforms. Move the note only then.

## 7. Measurement and acceptance

### Evidence before implementation

| Case | What was measured | What remains to measure |
| --- | --- | --- |
| M5 bgal, 3 GPU lanes, one run | 2.0 s writing per part, 2.1 s read and 0.6 s add in a 94 s run. Count parallel writers once in this approximation. | Exclude one-offs and overlap. If half to all of 4.7 s is exposed and that portion halves, the saving is 1.18–2.35 s. Eliminating all 4.1 s of nominal I/O saves 4.4% at unchanged addition cost. |
| M5 solve2D, 3 GPU lanes, one run | The 0.33 s master interval is 0.5% of 66 s and includes addition, blend and cleanup. | Time conversion, writes, barrier and reads separately. Worker time is unknown. |
| M2 Ultra FLEX, four CPU parts | [Fold medians](flex_distributed_gpu.md#phase-0--m2-ultra--2026-12-22-to-23) were 1.46/254.44 s of rounds at 100k and 1.32/30.49 s at 10k, or 0.26% and 1.58% of process time. | The fold includes arithmetic and excludes worker writes. The [GPU table](flex_distributed_gpu.md#phase-4-timing-verdict) combines barriers and folds. Measure both sizes and both scratch placements. |

M5 stand-alone C probe, prepacked data, three lanes, two halves each, ten threads per lane and
thirty in the master. Medians of 12, identical sums. These timings exclude production packing.

| MB per slot | Files | Socket payload | Shared, warm | Shared, first use |
| ---: | ---: | ---: | ---: | ---: |
| 26 | 25.5 ms | 6.5 ms | 1.5 ms | 20.8 ms |
| 110 | 86.1 ms | 26.1 ms | 4.5 ms | 79.2 ms |
| 720 | 523.7 ms | 170.4 ms | 31.5 ms | 458.6 ms |

### Protocol for every application

1. Compare A (unchanged files), B (exchange files) and C (resident memory). Keep the same queue,
   seed, part count, routes, cores, device, class count, rank, data and iteration budget. Record
   actual work. If convergence changes the number of passes, report full runs and compare equal
   work separately. B against A prices the refactoring. C against B isolates storage.
2. This plan measures idle local storage only. A representative busy shared filesystem with **all
   workers on one node** and an isolated throttled scratch volume are measured later, on a system the
   maintainer names (decision 12). For those keep inputs and durable outputs placed identically within
   each block, record effective throughput and metadata latency, use existing load on shared systems,
   confine induced contention to a private fixture and do not flush system caches.
3. Timed runs are on the GPU. The M5 uses three lanes unless the control says otherwise. The dell uses
   the lanes Phase 0 found its card to hold, the same for A, B and C. Rotate the order within a block.

   | Family | Workload | dell, Phases 2 to 4 | M5, Phase 7 |
   | --- | --- | --- | --- |
   | 3D | bgal solve3D, one state | A, B and C in three blocks | A, B and C in four blocks |
   | 3D | bgal solve3D, two states | A and C once | A and C, two pairs |
   | 2D | TRPV1 solve2D, 200 classes | A and C, two pairs, and B once | A and C, three pairs |
   | FLEX | Aligned streptavidin project, four parts | A and C, two pairs, and B once | A and C, three pairs |
   | FLEX | Aligned TRPV1 project, four parts | A and C once | A and C once |

   The dell's card has its own memory, so its times include the copy to the host before publication and
   say nothing about the M5. Its verdict is about CUDA and the file route on Linux.

   Freeze noise for each metric as (maximum minus minimum) / median of that workload's A runs. With
   three or four A runs a verdict is a lead, and is reported as one. Record first and subsequent uses,
   median and range, slowest iteration, pack, publish, barrier, read, add, cleanup, wall and node peak.
   Keep overlapping worker times out of the wall sum. Track logical payload bytes and file operations
   separately from physical storage traffic. Inspect actual paths to catch stray temporary files.
   For the exposed handoff, time the last-finishing producer's publication in each wave plus
   the non-overlapping consumer validation and reduction wall intervals. Count simultaneous half
   jobs once and exclude unrelated merge, solve, restoration and carry work. Report this proxy
   beside dispatch-to-release wall time and whole-run time. Never add it to either.

   **Budget (decision 12).** Phase 7 takes at most 8 machine hours, with 6 as the target. Guessed before
   any measurement: builds and suites 1 h, identity runs 1 h, timed runs 1.5 h. Time every case once
   before repeating any. If the sum exceeds 8 hours, drop in this order: the TRPV1 FLEX pair, the
   two-state pairs, the fourth 3D block. Never drop an identity run, a planted fault or a two-process
   case. Shorten an identity run to fewer iterations instead. The dell's timed runs have no such
   limit, but a workload whose single run exceeds two hours there is timed once per arm.
4. **Required per family.** C creates, opens, reads, writes, renames and deletes zero contribution
   files on eligible passes. Include stale-file cleanup in this check. Verify expected slot coverage
   and bytes. Fixed input science and lifecycle checks pass on B and C. No previously supported
   layout is lost. Measured peaks stay within the owning planner's safety allowance.
5. **Performance verdict per family.** On idle storage B and C must stay within baseline wall-time
   noise or improve. On loaded storage require C to improve median exposed handoff over A beyond
   its frozen spread and avoid a whole-run regression beyond noise. Report whole-run improvement
   separately. Halving the handoff is a target. If the baseline is below timer resolution, improve
   instrumentation or extend the repeated workload. If no representative loaded system is available,
   leave that verdict open. A synthetic slowdown supplies a sensitivity result only.

## 8. Working rules and stop conditions

Use the existing import tiers, error handling, size helpers, formatters and test processes. No numerical
fork, new public parameter, relaxed assertion or extra CTest process. Prove retirements with the compiler.
Keep experiments in scratch, cap disk use by retaining summaries and one replayable case per failure.
No commit without the maintainer's request. Record any new file-table row before editing outside it.

Stop the affected integration on unexplained byte differences, lost coverage, protocol ambiguity,
a hang, a leak, a memory refusal on a previously viable layout or a required weakening of a gate.
Resolve common-layer defects before using that layer elsewhere. Continue independent work on the
other families. Identity, failure injection and two-process checks are mandatory. A performance miss
requires diagnosis and a recorded decision for that family before rollout. In the dell run it is
diagnosed, recorded for the maintainer and does not stop the phases that follow.

## 9. File table

Every path is written out from the root, because the run's edit check reads this table.

| Files | Responsibility | Phase |
| --- | --- | --- |
| `src/utils/comm/simple_shared_memory.f90`<br>`src/utils/comm/simple_part_layout.f90`<br>`src/utils/comm/simple_part_exchange.f90`<br>`src/utils/comm/simple_part_exchange_tester.f90` | Foundation: storage, framing, views and their in-process tests | 1 |
| `src/fileio/simple_posix.c`<br>`src/fileio/simple_syslib.f90`<br>`src/defs/simple_defs_qsys.f90` | Foundation: handles, descriptor transfer, launch and frame bounds | 1 |
| `src/utils/qsys/simple_qsys_process_pool.f90`<br>`src/utils/qsys/simple_qsys_resident.f90`<br>`src/utils/qsys/simple_qsys_resident_lane.f90`<br>`src/utils/qsys/simple_qsys_resident_frame.f90`<br>`src/utils/qsys/simple_qsys_resident_tester.f90`<br>`src/utils/qsys/simple_qsys_ctrl.f90`<br>`src/utils/qsys/simple_qsys_ctrl_tester.f90`<br>`src/utils/qsys/simple_qsys_env.f90`<br>`src/utils/qsys/simple_qsys_env_tester.f90` | qsys: lifetime, job metadata and process cases | 1 |
| `src/main/resources/simple_node.f90`<br>`src/main/resources/simple_resource_plan.f90`<br>`src/main/resources/simple_resource_plan_tester.f90`<br>`src/main/resources/simple_resource_demand.f90`<br>`src/main/resources/simple_resource_records.f90` | Resources: admission and accounting | 1, 2, 3, 4 |
| `src/main/resources/simple_refine3D_demand.f90`<br>`src/main/resources/simple_refine2D_demand.f90`<br>`src/main/resources/simple_flex_demand.f90` | Resources: the roles' demands | 1, 2, 3, 4 |
| `src/main/commanders/test/simple_commanders_test_class.f90`<br>`src/main/ui/simple_test/simple_test_ui_class.f90` | Tests: suite tables and help | 1, 2, 3, 4 |
| `src/main/commanders/test/simple_commanders_test_highlevel_msworkflows.f90` | Tests: lane-reset coverage | 2 |
| `src/main/volume/simple_reconstructor.f90`<br>`src/main/volume/simple_reconstructor_tester.f90`<br>`src/defs/simple_refine3D_fnames.f90` | 3D: packed rows, validation and file names | 2 |
| `src/main/strategies/parallelization/simple_rec3D_exec.f90`<br>`src/main/strategies/parallelization/simple_rec3D_exec_tester.f90`<br>`src/main/strategies/parallelization/simple_rec3D_master.f90`<br>`src/main/strategies/parallelization/simple_rec3D_master_assembly.f90`<br>`src/main/strategies/parallelization/simple_rec3D_master_halves.f90`<br>`src/main/strategies/parallelization/simple_rec3D_master_tester.f90`<br>`src/main/strategies/parallelization/simple_rec3D_service.f90`<br>`src/main/strategies/parallelization/simple_rec3D_service_tester.f90`<br>`src/main/strategies/parallelization/simple_refine3D_strategy.f90`<br>`src/main/strategies/parallelization/simple_flex_tree_strategy.f90` | 3D: publication, assembly, replay and cleanup | 2 |
| `src/main/strategies/search/simple_strategy3D_matcher.f90`<br>`src/main/strategies/search/simple_strategy3D_matcher_output.f90`<br>`src/main/strategies/search/simple_strategy3D_matcher_setup.f90`<br>`src/main/strategies/search/simple_strategy2D_matcher.f90` | 3D and 2D: worker access, empty parts and timing | 2, 3, 5 |
| `src/main/strategies/search/simple_matcher_refvol_utils.f90` | 3D: the existing model reader's timing only | 5 |
| `src/main/class/simple_cavg_sums.f90`<br>`src/main/class/simple_cavg_sums_tester.f90`<br>`src/main/class/simple_classaverager.f90`<br>`src/main/class/simple_classaverager_restore.f90`<br>`src/defs/simple_defs_fname.f90` | 2D: contribution layout, accumulation and file names | 3 |
| `src/main/strategies/parallelization/simple_refine2D_strategy.f90`<br>`src/main/strategies/parallelization/simple_cavgassemble_strategy.f90`<br>`src/main/strategies/parallelization/simple_make_cavgs_strategy.f90` | 2D: iterative and offline assembly | 3 |
| `src/main/commanders/simple/simple_commanders_rec.f90`<br>`src/main/commanders/simple/simple_commanders_mkcavgs.f90`<br>`src/main/commanders/simple/simple_commanders_refine2D.f90`<br>`src/main/commanders/simple/simple_commanders_refine3D.f90` | 3D and 2D: worker calls or hooks, only where they need the context | 2, 3 |
| `src/main/flex/fit/simple_flex_probe_fit.f90`<br>`src/main/flex/fit/simple_flex_probe_fit_engine.f90`<br>`src/main/flex/fit/simple_flex_probe_fit_update.f90`<br>`src/main/flex/fit/simple_flex_probe_fit_tester.f90`<br>`src/main/flex/fit/simple_flex_pca_fit_types.f90` | FLEX: layout, borrowing, publication, fold and tests | 4 |
| `src/main/flex/run/simple_flex_pca_rounds.f90`<br>`src/main/flex/run/simple_flex_pca_artifacts.f90`<br>`src/main/flex/run/simple_flex_pca_stages.f90` | FLEX: round access, file names and fit selection | 4 |
| `src/main/strategies/parallelization/simple_flex_pca_strategy.f90` | FLEX: partition sizes, admission, launch and cleanup | 4 |
| `AI_notes/policies/layering_and_project_ownership_policy.md`<br>`AI_notes/policies/resources_policy.md`<br>`AI_notes/policies/3D/reconstruct3D_policy.md`<br>`AI_notes/policies/3D/refine3D_policy.md`<br>`AI_notes/policies/2D/solve2D_policy.md`<br>`AI_notes/policies/mlx_flex_policy.md`<br>`AI_notes/policies/test_environment_policy.md` | Policies, as built | 1, 2, 3, 4, 5, 6 |
| `AI_notes/specification/` | Generated map and indexes, by their generators | 6 |
| `AI_notes/notes/planned/part_exchange.md`<br>`AI_notes/notes/planned/part_exchange_report.md`<br>`AI_notes/notes/README.md` | The plan, its report and the index entry | 0, 1, 2, 3, 4, 5, 6 |

## 10. Progress

No phase has run. Record date, base, platform, files, exit evidence, command and log
locations, deviations and remaining work per phase. Keep the outcomes of 2, 3 and 4 distinct.
