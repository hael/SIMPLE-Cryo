# One exchange for the parts' sums

**Planned, 2026-12-25; Phases 0 to 6 built, 2026-12-26; Phase 7 open.** Implementation base reviewed at `f1150a9e2`. The three deliverables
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
   and publish atomically, in place of what a stopped attempt at the part left (a queue may run a part again).
   Refuse a second publication of a shared slot. Send success only after every item is published.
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
| M2 Ultra FLEX, four CPU parts | [Fold medians](../completed/flex_distributed_gpu.md#phase-0--m2-ultra--2026-12-22-to-23) were 1.46/254.44 s of rounds at 100k and 1.32/30.49 s at 10k, or 0.26% and 1.58% of process time. | The fold includes arithmetic and excludes worker writes. The [GPU table](../completed/flex_distributed_gpu.md#phase-4-timing-verdict) combines barriers and folds. Measure both sizes and both scratch placements. |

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
   | 3D | bgal solve3D, two states | A and C once, on streptavidin solve3D two states: the base refuses bgal two states on the 16 GB card (R5, Phase 0) | A and C, two pairs |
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
| `src/utils/comm/simple_shared_memory.f90`<br>`src/utils/comm/simple_part_layout.f90`<br>`src/utils/comm/simple_part_exchange.f90`<br>`src/utils/comm/simple_part_exchange_tester.f90` | Foundation: storage, framing, views and their in-process tests | 1, 2 |
| `src/fileio/simple_posix.c`<br>`src/fileio/simple_syslib.f90`<br>`src/defs/simple_defs_qsys.f90` | Foundation: handles, descriptor transfer, launch and frame bounds | 1, 2 |
| `src/utils/qsys/simple_qsys_process_pool.f90`<br>`src/utils/qsys/simple_qsys_resident.f90`<br>`src/utils/qsys/simple_qsys_resident_lane.f90`<br>`src/utils/qsys/simple_qsys_resident_frame.f90`<br>`src/utils/qsys/simple_qsys_resident_tester.f90`<br>`src/utils/qsys/simple_qsys_ctrl.f90`<br>`src/utils/qsys/simple_qsys_ctrl_tester.f90`<br>`src/utils/qsys/simple_qsys_env.f90`<br>`src/utils/qsys/simple_qsys_env_tester.f90` | qsys: lifetime, job metadata and process cases | 1, 6 |
| `src/main/resources/simple_node.f90`<br>`src/main/resources/simple_resource_plan.f90`<br>`src/main/resources/simple_resource_plan_tester.f90`<br>`src/main/resources/simple_resource_demand.f90`<br>`src/main/resources/simple_resource_records.f90` | Resources: admission and accounting | 1, 2, 3, 4, 6 |
| `src/main/resources/simple_refine3D_demand.f90`<br>`src/main/resources/simple_refine2D_demand.f90`<br>`src/main/resources/simple_flex_demand.f90` | Resources: the roles' demands | 1, 2, 3, 4 |
| `src/main/commanders/test/simple_commanders_test_class.f90`<br>`src/main/ui/simple_test/simple_test_ui_class.f90` | Tests: suite tables and help | 1, 2, 3, 4, 6 |
| `src/main/commanders/test/simple_commanders_test_highlevel_msworkflows.f90` | Tests: lane-reset coverage | 2 |
| `src/main/volume/simple_reconstructor.f90`<br>`src/main/volume/simple_reconstructor_tester.f90`<br>`src/defs/simple_refine3D_fnames.f90` | 3D: packed rows, validation and file names | 2 |
| `src/main/volume/simple_rec_lattice.f90` | 3D: the half ball every deposit lies in | 2 |
| `src/main/strategies/parallelization/simple_rec3D_exec.f90`<br>`src/main/strategies/parallelization/simple_rec3D_exec_tester.f90`<br>`src/main/strategies/parallelization/simple_rec3D_master.f90`<br>`src/main/strategies/parallelization/simple_rec3D_master_assembly.f90`<br>`src/main/strategies/parallelization/simple_rec3D_master_halves.f90`<br>`src/main/strategies/parallelization/simple_rec3D_master_tester.f90`<br>`src/main/strategies/parallelization/simple_rec3D_service.f90`<br>`src/main/strategies/parallelization/simple_rec3D_service_tester.f90`<br>`src/main/strategies/parallelization/simple_refine3D_strategy.f90`<br>`src/main/strategies/parallelization/simple_flex_tree_strategy.f90` | 3D: publication, assembly, replay and cleanup | 2, 6 |
| `src/main/strategies/search/simple_strategy3D_matcher.f90`<br>`src/main/strategies/search/simple_strategy3D_matcher_output.f90`<br>`src/main/strategies/search/simple_strategy3D_matcher_setup.f90`<br>`src/main/strategies/search/simple_strategy2D_matcher.f90` | 3D and 2D: worker access, empty parts and timing | 2, 3, 5 |
| `src/main/strategies/search/simple_matcher_refvol_utils.f90` | 3D: the existing model reader's timing only | 5 |
| `src/main/class/simple_cavg_sums.f90`<br>`src/main/class/simple_cavg_sums_tester.f90`<br>`src/main/class/simple_classaverager.f90`<br>`src/main/class/simple_classaverager_restore.f90`<br>`src/defs/simple_defs_fname.f90` | 2D: contribution layout, accumulation and file names | 3 |
| `src/main/strategies/parallelization/simple_refine2D_strategy.f90`<br>`src/main/strategies/parallelization/simple_cavgassemble_strategy.f90`<br>`src/main/strategies/parallelization/simple_make_cavgs_strategy.f90` | 2D: iterative and offline assembly | 3, 6 |
| `src/main/commanders/simple/simple_commanders_rec.f90`<br>`src/main/commanders/simple/simple_commanders_mkcavgs.f90`<br>`src/main/commanders/simple/simple_commanders_refine2D.f90`<br>`src/main/commanders/simple/simple_commanders_refine3D.f90` | 3D and 2D: worker calls or hooks, only where they need the context | 2, 3 |
| `src/main/flex/fit/simple_flex_probe_fit.f90`<br>`src/main/flex/fit/simple_flex_probe_fit_engine.f90`<br>`src/main/flex/fit/simple_flex_probe_fit_update.f90`<br>`src/main/flex/fit/simple_flex_probe_fit_tester.f90`<br>`src/main/flex/fit/simple_flex_pca_fit_types.f90` | FLEX: layout, borrowing, publication, fold and tests | 4, 6 |
| `src/main/flex/run/simple_flex_pca_rounds.f90`<br>`src/main/flex/run/simple_flex_pca_artifacts.f90`<br>`src/main/flex/run/simple_flex_pca_stages.f90` | FLEX: round access, file names and fit selection | 4, 6 |
| `src/main/strategies/parallelization/simple_flex_pca_strategy.f90` | FLEX: partition sizes, admission, launch and cleanup | 4, 6 |
| `src/main/flex/fit/simple_flex_probe_fit_estep.f90`<br>`src/main/flex/fit/simple_flex_pca_fit_driver.f90` | FLEX: comments that named the retired part codec | 6 |
| `AI_notes/policies/importance_sampling_fractional_update_policy.md` | Policy: the class-sum contribution files it described | 6 |
| `docs/guides/project_workflows.md`<br>`docs/algorithms/heterogeneity_analysis/flex_pca.md` | Pages for people: how the parts hand over their sums, the FLEX part files | 6 |
| `AI_notes/policies/layering_and_project_ownership_policy.md`<br>`AI_notes/policies/resources_policy.md`<br>`AI_notes/policies/3D/reconstruct3D_policy.md`<br>`AI_notes/policies/3D/refine3D_policy.md`<br>`AI_notes/policies/2D/solve2D_policy.md`<br>`AI_notes/policies/mlx_flex_policy.md`<br>`AI_notes/policies/test_environment_policy.md` | Policies, as built | 1, 2, 3, 4, 5, 6 |
| `AI_notes/specification/` | Generated map and indexes, by their generators | 6 |
| `AI_notes/notes/planned/part_exchange.md`<br>`AI_notes/notes/planned/part_exchange_report.md`<br>`AI_notes/notes/README.md` | The plan, its report and the index entry | 0, 1, 2, 3, 4, 5, 6 |

## 10. Progress

Record date, base, platform, files, exit evidence, command and log locations, deviations and
remaining work per phase. Keep the outcomes of 2, 3 and 4 distinct.

### Phase 0 — baseline (2026-12-25, dell)

**Outcome.** Done. The base builds in Release and Debug with tests and passes both fast gates; the GPU route works;
every identity case repeats byte for byte on the base under the exclusions declared below; every suite the plan
names passes on the base. One GPU workload fails on the base and is substituted (R5, below). Nothing in the
repository was edited but this plan. Paths below are relative to the run directory ROOT,
`/data2/agent_runs_home/part_exchange` (`~/agent_runs/part_exchange`).

**Files changed.** `AI_notes/notes/planned/part_exchange.md` only: this entry, and the dell cell of section 7's
two-state row (R5).

**Base and machine.**
- Base: the copy's own HEAD `aba3dc8bb` (ruling R2, applied here first: no pin; master is not followed during the
  run). Since the reviewed `f1150a9e2` only notes and `scripts/bench_solve2D.sh` changed; no file under `src/`.
- mlx-fortran: `bb8a7ce74780` (head of main as the first build fetched it), frozen as one copy under
  `scratch/keep/mlxf_src` and given to every configure as `-DSIMPLE_MLXF_SOURCE_DIR`; MLX 0.32.5, mlx-c 0.8.0.
- Toolchain: the checkout's Pixi environment `cuda` (Pixi 0.87.0): gfortran and gcc 15.3.0 (conda-forge), CMake
  4.5.1, CUDA 13.5 (nvcc V13.5.79) and cuDNN 9.26 from the environment; NVIDIA driver 620.70.10.
- Machine: Intel Core Ultra 9 285, 24 cores without hyperthreading (8 performance, 16 efficiency), 62 GB, NVIDIA RTX
  PRO 2000 Blackwell 16 GB (15.5 GiB usable to the planner, own memory, sm_120, PCIe x8). Oracle Linux 8.10, kernel
  4.18. Memory cgroup v1 (user slice, no limit); open files 262144; `/dev/shm` tmpfs 32 GB. Run directory and
  scratch on `/data2` (XFS on LVM, 925 GB free); data read from `/data` and `/data2` (XFS). Load before each
  timed run at most 2 (recorded per run in its `idle.txt` and `run.log`).
- Placement: repository copy `ROOT/repo`; base tree `ROOT/scratch/keep/src_base` (`git archive aba3dc8bb`), its
  `.deps/` seeded from the copy's (OpenBLAS 0.3.34, FFTW 3.3.11, gtk-fortran, the MLX CUDA build).

**Builds and gates.** The copy's `.deps/` and `.pixi/` had come from the Mac (Darwin caches); they were moved to
`scratch/darwin_caches/` and `~/src/SIMPLE/.deps/` was copied in. `SIMPLE_PIXI_ENV=cuda ./compile_clean.sh --jobs 20`
built `repo/build` in 398 s, the MLX CUDA library included; gate 15 of 15. The base trees were configured by
`scratch/keep/tools/build_base.sh`:
`pixi run --manifest-path repo/pixi.toml -e cuda cmake -S keep/src_base -B keep/build_base[_debug] -G "Unix Makefiles"
-DCMAKE_BUILD_TYPE=Release|Debug -DBUILD_TESTS=ON -DUSE_GTK=ON -DNICE=OFF -DUSE_ARCHOPT=ON -DSIMPLE_DEBUG_TRAPS=OFF
-DPython3_EXECUTABLE=$CONDA_PREFIX/bin/python3 -DSIMPLE_MLXF_SOURCE_DIR=keep/mlxf_src`, then `make -j20`, `make install`
and `scripts/run_fast_gate.sh <tree>`. Release: 1085 sources, make 84 s, gate 15 of 15 in 18.5 s. Debug: 1085
sources, make 47 s, gate 15 of 15 in 60 s. Logs `scratch/logs/build_base*.log`. A static check fails when TMPDIR
lies under the `~/agent_runs` symlink (`test_build_scripts.py` compares the resolved path), so every script uses the
physical paths.

**The plan's claims at the base, by routine name.** All routines, constants, tests and file paths the plan names
exist; the new files of the table do not yet. Read against the code:
- Hold: lanes take pipes on descriptors 3 and 4 and nothing uses 5 (`simple_spawn_lane`); `RESIDENT_MAX_FRAME_BYTES`
  (65536) is enforced at send, receive and decode; a JOB is a fixed part and three counted strings (log,
  allocation record, command); `resident_job_allocation` is set by the lane's `serve` for one job; REST is not
  acknowledged; `schedule_resident` and `schedule_dealt` both take `pool%next_pass_id()`; with `pose_cont=yes` the
  discrete job has `volrec=no` and the follow-up writes the partials; FLEX writes one `flex_pca_probe_part<NN>.bin`
  per part and round (temporary file and rename, deleted by the reader) and `probe_part_borrow`/`_restore` move by
  `move_alloc`; the 2D master's one timer is `t_io` ('I/O, sum and blend').
- Moved or differs (section 5.1): a part writes `rec_raw_state<s>_<half>_part<p>.bin` with `write_raw_accum`, which
  packs each slice with `pack_raw_slice` (row lengths, packed complex B, real D; a header of magic, version, state,
  half, part, nparts, nptcls, mass, weight-set id, box, padded box, padding factor, limits, sampling and
  provenance; a zero-contributor part writes the header alone), and the master reads through `add_raw_accum` →
  `read_add_raw_payload` → `add_raw_slice`. `pack_raw_records`/`add_raw_records` serve only the trail store;
  `write_raw_records` is byte-identical to `write_raw_accum`.
- Caveats: `distr_cleanup` → `qenv%kill` rests the pool (`rest_process_pool`); lanes persist while the program's
  argument vector stays the same and are respawned when it changes. `find_empty_states` skips a missing part file
  instead of failing. `commit_carryover` only warns on a missing or incompatible carry; the full-update decision
  is `carryover_needs_full_update`.

**GPU on the base.** `prg=info_machine`: GPU support yes, CUDA backend, 1 device, 15.5 GiB, not shared with the
host. `test=gpu_route mlx=yes`: PASS, 25 sub-suites, 0 failures, 208 s. `test=flex_pca_blobs nthr=4 mlx=yes`: rc 0,
358 PASS, 0 FAIL, FLEX route GPU with the master's GPU rounds, 200 s. Logs `scratch/gpu_checks/base/*/run.log`.

**Timed workloads: layouts on the 16 GB card (`nparts=0 mlx=yes memreport=yes`, SIMPLE_SEED=20261221, alone).**
The planner chooses the layout per stage; the frozen layout of a workload is that sequence, and every arm must
reproduce it (all arms run `nparts=0`; FLEX runs its four parts).

| Workload | Wall | Layout chosen (lanes x team, parts) | nvidia-smi peak |
| --- | ---: | --- | ---: |
| bgal solve3D, one state | 384 s | S1 stage-1 start: 3 jobs on 2 lanes x 12; S2-S3 4x6, 4; S4 3x8, 3; S5 1x24, 1; S6-S7 2x12, 2; S8 1x24, 1; assembly by the master | 11.9 GB |
| bgal solve3D, two states | fails | S1-S2 4x6, 4 (assembly on 2 lanes); S3-S4 1x24, 1; stage 5 (crop 162) refused: "the GPU does not hold 1 part(s) at once: a part is charged 15.7 GB of its memory beside a reserve of 1.1 GB, against 15.4 GB" | 5.7 GB |
| streptavidin solve3D, two states (substitute) | 264 s | S1-S2 4x6, 4, assembly on 2 lanes at once; S3-S5 1x24, 1, assembly on 1 lane | 11.6 GB |
| TRPV1 solve2D, 200 classes | 346 s | 4x6, 4, every iteration; assembly by the master | 7.0 GB |
| FLEX, aligned streptavidin, 4 parts | 21.6 s | 4 lanes x 6, GPU (6821 selected particles, box 128 cropped to 64) | 5.6 GB |
| FLEX, aligned TRPV1, 4 parts | 190 s | 4 lanes x 6, GPU (35504 particles, box 256 cropped to 64) | 5.7 GB |

R5, applied here first: bgal two-state solve3D on the GPU is the base's failure, recorded and not repaired
(`scratch/logs/gpu0_bgal_solve3D_2states/run.log`); the dell's two-state timed workload is streptavidin solve3D two
states, and bgal two states goes to Phase 7's list. Only stages 1 and 2 of the substitute run more than one part.
A timings of the timed commands (the layout command without `memreport`), two runs each, alone:

| Workload | Layout run (first, `memreport`) | A1 | A2 | Spread | Hand-off proxy, A1 / A2 |
| --- | ---: | ---: | ---: | ---: | --- |
| bgal solve3D, one state | 384.2 s | 337.6 s | 334.1 s | 1.05 % | master raw read + add 3.44 / 3.11 s; slowest part's write 4.10 / 4.07 s |
| streptavidin solve3D, two states | 263.7 s | 266.4 s | 256.6 s | 3.74 % | master 0.25 / 0.23 s (lane assembly not in it); writes 2.52 / 2.35 s |
| TRPV1 solve2D, 200 classes | 346.2 s | 343.7 s | 341.3 s | 0.69 % | 'I/O, sum and blend' 1.92 / 2.02 s |
| FLEX, aligned streptavidin | 21.6 s | 21.7 s | 20.5 s | 5.36 % | fold 0.198 / 0.199 s; slowest part's write 0.055 / 0.048 s |
| FLEX, aligned TRPV1 | 189.8 s | 187.3 s | 189.5 s | 1.15 % | fold 1.36 / 1.38 s; slowest part's write 0.33 / 0.30 s |

Spread is (max − min) / median of A1 and A2; the 1-minute load at their starts was 0.87 to 1.86. Both A runs of
every workload chose the layout run's sequence. The first run of a fresh install also compiles the GPU kernels
into its cache, which is why bgal's layout run is 46 s slower. Logs `scratch/gpu0/<workload>_A<n>/run.log`,
`scratch/logs/gpu_timed0.log`, `scratch/logs/handoff_bench_gpu0_A.txt`.

**Baseline hand-off timers** (the layout runs' BENCH records, summed over the run; `scratch/keep/tools/handoff_bench.py`,
`scratch/logs/handoff_bench_gpu0.txt`): bgal one state, master raw read 2.56 s and raw summation 1.25 s over 88
assemblies, the slowest part's `partial write` summed 4.66 s (all parts 10.64 s), in 384 s; streptavidin two
states, parts' writes 2.38 s (its assemblies ran on lanes); TRPV1 solve2D, 'I/O, sum and blend' 2.04 s over 31
iterations in 346 s; FLEX TRPV1, fold 1.36 s and the slowest part's write 0.31 s summed over 5 rounds in 190 s;
FLEX streptavidin, fold 0.20 s and writes 0.05 s in 21.6 s.

**Identity cases on the base**, each twice at one absolute path (`scratch/id/<case>/run`, then moved), with
`SIMPLE_SEED=20261221`, `nthr=1`, `OMP_NUM_THREADS=1`, `OMP_THREAD_LIMIT=1` (`scratch/keep/tools/idcase.sh`); results
by `scratch/keep/tools/idcmp_phase0_frozen.py`, kept in `scratch/keep/id/<case>/` with both runs. Arms B and C run
at the same path, so no path is rewritten in any comparison:

| Case | Command (with `projfile=` of a fresh copy) | Walls | Files equal |
| --- | --- | ---: | ---: |
| r3d1 | `prg=refine3D pgrp=d2 mskdiam=180 maxits=3 minits=3 nparts=2 nthr=1 mlx=no` on the bgal one-state start | 920, 916 s | 40 of 40 |
| r3d2 | the same with `nstates=2` (a fresh multi-state start: seeded balanced labels, state assembly on 2 lanes) | 1739, 1409 s | 71 of 71 |
| rec3d | `prg=reconstruct3D pgrp=d2 mskdiam=180 nparts=2 nthr=1 mlx=no` on the bgal one-state start (native box) | 79, 86 s | 18 of 18 |
| r2d | `prg=refine2D mskdiam=85 maxits=3 minits=3 nparts=2 nthr=1 mlx=no` on the streptavidin 2D start | 34, 37 s | 28 of 28 |
| mkc | `prg=make_cavgs nparts=2 nthr=1 mlx=no` on the streptavidin 2D start | 4, 4 s | 6 of 6 |
| flexS | `prg=flex_pca mode=single mskdiam=85 nparts=4 nthr=1 mlx=no` on the aligned streptavidin project | 102, 103 s | 110 of 110 |
| blobs | `test=flex_pca_blobs nthr=1 mlx=no` (keeps only `metrics.tsv` on a pass; 182 metrics) | 878, 725 s | 1 of 1 |

The refine3D cases run the start's defaults, `refine=shc objfun=euclid`. Teams: every lane one thread (2 lanes,
FLEX 4); the masters announce 24 shared-memory threads and the PCG `threads_per_half=12`, but `OMP_THREAD_LIMIT=1`
makes every OpenMP team one; FFTW's own threads in the PCG master are not capped by it.
Exclusions, declared here and fixed for every later comparison: the files `BENCH/*`, `*BENCH*.txt`,
`memory_usage_*.csv`, `RESIDENT_*.log` (resident part and dealt-job logs), `EXIT_CODE_JOB_*.job` and `stderrout/*`;
in `*diagnostics.txt` the timers (`*_seconds=` keys and the indented profile blocks under `>>> ... (seconds`
headers); in `*.pdf` Ghostscript's creation and modification dates, the time-based document UUID and `/ID`; in
project files the jobproc segment's `date=` and `time=`. Project files are compared segment by segment through
`print_project_field`. The parts' contributions themselves are deleted by the masters, so Phase 2 to 4 compare the
reducers' inputs through the testers and the lane-reset products.

**Suites on the base** (`scratch/suites/base/<name>.log`), all exit 0: `unit_parallel` 11 groups, 1412
assertions; `unit_ipc` 6, 387; `unit_reconstruction` 32, 3079; `lib_reconstruction suite=fractional_reconstruction`
1, 413; `unit_pftc_align2D3D` 22, 9781; `unit_heterogeneity suite=flex_probe_fit` 1, 127; `lib_heterogeneity` 4, 73;
`solve3D_addon` 52 PASS, 0 FAIL, 192 s; `flex_pca_blobs nthr=4` (CPU) 162 PASS, 0 FAIL, 256 s;
`simulated_workflow suite=6vxx` 49 PASS, 0 FAIL, 1821 s; `forked_process` (foreground) 5 groups, 351 assertions, 33 s,
no process or `/dev/shm` entry left. `multistate_workflows suite=labels_lane_reset dir=scratch/keep/start/lane_reset_pass1`:
37 PASS, 0 FAIL, 2800 s; fresh processes, one lane twice and in both orders, each with its 4 products identical to a
fresh process; lane memory growth 1.0 MiB after the first job against the 4.0 MiB allowance.

**Start projects and fixtures** (`scratch/keep/start/`, made once by the base): `bgal1/1_solve3D/start.simple`, the
one-state bgal solve3D above (3.67 Å at FSC 0.143), start of r3d1, r3d2 and rec3d; `strept2D/1_solve2D/start.simple`,
streptavidin solve2D `ncls=50 mskdiam=85 nparts=0 mlx=yes` (69 s, 4x6 GPU), start of r2d and mkc; `lane_reset_pass1`,
the frozen pass of `labels_lane_reset`: a distributed `refine3D maxits=1 nparts=2 nthr=1` on a copy of the bgal
start whose compenv was set to `qsys_name=slurm` (`update_project`; the queue is read from the project before the
command line), the run folder copied by a stand-in `sbatch` (`scratch/keep/tools/decoys/`) at the first submission
of a `refine3D_part` script. Fixture checksums (`scratch/logs/fixture_md5.txt`): bgal `3_selection/tst.simple`
`ce0d3e7f…`, `DAT/sumstack.mrc` `850f48ad…`; streptavidin `3_selection/tst.simple` `a539924f…`, `7_solve3D/tst.simple`
`4199a129…`, 405 stacks `745c036a…` (md5 of the sorted list); TRPV1 `1_import_particles/trpv1_c2.simple` `62331ec5…`,
`5_solve3D/trpv1_c2.simple` `86700945…`, `flipnew.mrc` `4934259e…`.

**The probe on Linux** (`scratch/keep/tools/probe/xprobe.c`, gcc 15.2 -O2 -fopenmp): a master and three lanes
(fork and exec, a Unix socket pair each), two prepacked float32 halves a lane, lanes 8 threads, master 24 adding
in lane order (each thread owns a range); 12 repeats; files on the run's scratch. Medians in ms (range of the wall);
publish = the slowest lane's write (file: temporary file and rename; shared: its copy into the mapped slot, which
stands for packing into the slot), consume = after the last DONE, the master's read (file) and ordered add. The sums
are identical across carriers and repeats at each size.

| MB per slot | Files wall (pub/cons) | Socket payload | Shared, first use (memfd, `SCM_RIGHTS`, map) | Shared, warm |
| ---: | ---: | ---: | ---: | ---: |
| 26 | 22.6 (22.3-27.4) 13.7/8.7 | 11.1 7.5/3.2 | 13.5 5.6/4.9 | 13.0 5.2/4.8 |
| 110 | 105.8 (97.6-115.7) 57.4/48.3 | 48.8 33.6/15.0 | 46.3 25.4/18.9 | 38.0 18.1/18.7 |
| 432 | 375.2 (374.5-378.8) 208.5/166.3 | 190.8 129.2/60.8 | 165.8 100.3/62.6 | 131.3 70.7/60.3 |

On the dell a warm shared pass is dominated by memory traffic (the lanes' copy into the slots and the master's add),
so first use costs only 0.5 to 34 ms more than a warm pass, and the shared carrier saves 9.6 ms (26 MB) to 244 ms (432 MB) a pass
against files. The M5 table's columns are not defined further in this plan; these include the lanes' copy into
the slot. Memory at 432 MB a slot (`/proc/<pid>/smaps_rollup`, `/proc/meminfo`, the memory cgroup): the master's
accumulators are 864 MB private; the file carrier adds 2592 MB of private read buffers to the master (cgroup rss
+2592 MB) and 2592 MB of page cache; the shared carrier shows 2592 MB `Shared_Dirty` in the master's RSS (PSS 2160 MB)
and 864 MB in each lane's (PSS 1296 MB), while the node's `Shmem` and the cgroup's `shmem` count the 2592 MB once
and its rss not at all. After unmapping and closing, `Shmem` returns to 13.9 MB. A planner that adds RSS over
processes would count shared slots twice (section 4, memory accounting).

**Decisions under delegation.** R2 and R5 as above. R6: lane counts measured by the planner, not set. The two-state
refine3D identity case starts from the one-state bgal start, since the bgal two-state solve3D cannot run on this card.
FLEX runs on its four parts (`nparts=4`, the workloads' definition), not `nparts=0`. Section 7's FLEX truth scores
(separation, adjusted Rand index) do not exist in `flex_pca_blobs`, which gates `truth_label_accuracy` (0.998 on the
base, floor 0.60) and the shuffled-label control; Phase 4 reads those.

**Exit**, item by item:
- Reproducible baseline per application: 3D (r3d1, r3d2, rec3d), 2D (r2d, mkc) and FLEX (flexS, blobs) each repeat
  byte for byte on the base under the exclusions above, which are frozen here.
- Timing spread: two A runs of every timed GPU workload, spreads 0.69 to 5.36 % (table above); the layout each
  chose is frozen for all arms.
- Revision, changes since the reviewed base, compiler, driver, hardware, paths and placement, thread and memory
  limits, fixture checksums and launch lines: "Base and machine", "Builds and gates", the tables and
  `scratch/keep/tools/` (`build_base.sh`, `gpu_case.sh`, `gpu_chain0*.sh`, `gpu_timed0.sh`, `idcase.sh`,
  `id_block.sh`, `suite.sh`, `suites_cpu.sh`, `freeze_lane_reset.sh`, `idcmp_phase0_frozen.py`, `handoff_bench.py`).
- Release and Debug base builds with tests, fast gates 15 of 15 each: kept in `scratch/keep/build_base` and
  `scratch/keep/build_base_debug`, never rebuilt.
- The plan's claims re-read by routine name at the base: one differs (the part files' writer), three carry caveats;
  listed above.
- GPU usable (`info_machine`), `test=gpu_route mlx=yes` and `test=flex_pca_blobs nthr=4 mlx=yes` pass on the base.
- GPU workloads the card completes, and at how many lanes: the layout table. The one it does not (bgal solve3D two
  states) is recorded under R5 and substituted; a missing fixture holds only its own qualification.
- FLEX on both aligned projects (`nparts=4`), streptavidin twice for identity with `mlx=no nthr=1`.
- The probe repeated on Linux, with shared-page and file-buffer accounting (table and paragraph above).
- Nothing edited but the plan (`git status`: the plan and the maintainer's `AI_notes/notes/README.md` change only).

**For Phase 7.** bgal solve3D two states on the GPU (the dell's card refuses it at stage 5).

### Phase 1 — common layer (2026-12-25, dell)

**Interface, written before the bodies.** Three foundation types in `src/utils/comm`, which import neither qsys nor
any scientific type:
- `shared_memory` (`simple_shared_memory`): one mapping and, when shared, its descriptor. `new(nbytes)` makes a
  shared object sized once and maps it (Linux `memfd_create`; macOS an exclusive `shm_open` unlinked at once);
  `new_private(nbytes)` an anonymous private mapping, the buffer of a slot on files; `send(sock, key)` passes the
  descriptor through a Unix socket with its key and size; `receive(sock, key, timeout_ms)` takes the descriptor of
  that key, maps it at the size it was sent with and closes it (any other descriptor that arrives is closed);
  `ptr(offset)`, `view(offset, n)`, `bytes()`, `kill()`. (Written first with an `nbytes` argument to `receive`; the
  lane checks the size against the JOB's identity when it adopts the exchange, so `receive` takes none.)
- `part_layout` (`simple_part_layout`): the fields of one slot. `new(family)`, `add(id, kind, capacity)` with kinds
  `PX_I4`, `PX_I8`, `PX_R4`, `PX_R8`, `PX_C4`, `PX_CH`, every field at a 64-byte offset, sizes in checked 64-bit
  arithmetic; `slot_bytes()`, -1 on overflow; `kill()`. Its identity is the field table itself (family, ids, kinds,
  capacities, offsets): every slot header holds it and every reader and writer compares it exactly.
- `part_exchange` and `part_slot` (`simple_part_exchange`): one producing pass, one contribution. The master calls
  `begin_pass(layouts(nitems,nparts), fnames(nitems,nparts), backing)` (no backing: files), `seal()` and
  `finish_pass()`; `exchange_bytes(layouts)` sizes the backing. A writer calls `create_slot(part, item, layout,
  fname, slot)`, a reader `open_slot(part, item, layout, fname, slot)`. A `part_slot` gives typed rank-1 views
  `i4`, `i8`, `r4`, `r8`, `c4`, `ch(id)` (a writer's at capacity, a reader's at the published length),
  `set_len(id, n)`, `publish()` and `kill()`. Every call takes an optional `ok`; without it a failure stops the
  program with its reason (`why()`).

qsys: `qsys_resident%exchange_backing(nbytes)` is the pool's backing of exactly `nbytes`, kept or replaced while no
lane runs, null where no shared object can be made, retired at `rest`, `kill` and `forget`.
`qsys_resident%dispatch(..., exchange)` sends a shared exchange's descriptor on the lane's socket (descriptor 5,
keyed by pass and part) before the JOB, which carries the exchange's identity (run, generation, bytes) as a fourth
counted string. `qsys_ctrl%schedule_resident` and `schedule_dealt`, `qsys_env%gen_scripts_and_schedule_jobs` and
`schedule_dealt_jobs` take the optional `exchange`; `qsys_env%exchange_backing(nbytes)` is null without lanes. The
lane maps the backing for the one JOB and unmaps it after; `resident_job_exchange()` points at the job's exchange,
a file exchange for a JOB without one and outside lanes. Resources: `exchange_in_memory(nbytes, room, l_resident,
l_repeated)`, `resource_plan%exchange_room()`, and the node's footprint without the pool's backing.

A master (one item per state and half and part; the master adds the parts in order):
```fortran
backing => null()
nbytes  =  exchange_bytes(lay)
if( exchange_in_memory(nbytes, plan%exchange_room(), qenv%runs_resident(), l_repeated) ) &
    &backing => qenv%exchange_backing(nbytes)
call exch%begin_pass(lay, fnames, backing)
call qenv%gen_scripts_and_schedule_jobs(job_descr, exchange=exch)
call exch%seal()
do ipart = 1, nparts
    call exch%open_slot(ipart, item, lay(item,ipart), fnames(item,ipart), slot)
    call add_contribution(slot%i4(F_LENS), slot%c4(F_B), slot%r4(F_D))
    call slot%kill()
enddo
call exch%finish_pass()
```
A worker, inside its existing publication routine:
```fortran
exch => resident_job_exchange()
call exch%create_slot(part, item, lay, fname, slot)
b => slot%c4(F_B)
! ... pack into b, d and lens ...
call slot%set_len(F_B, n)
call slot%set_len(F_D, n)
call slot%publish()
```
Left out of section 4, since the contract does not need it: a lane holds the backing for one JOB only, so there is
no delivery tracking per lane incarnation, no acknowledged release at REST and no release on surplus lanes (the
probe's per-job arm below prices this at 1 to 4 % of a warm pass); the JOB carries no role, since the code that
runs decides whether it publishes or reads; the layout digest is the exact field table.

**Outcome.** Done. The common layer is in place and reachable from testers only: no program selects an exchange
yet, and the seven identity cases of Phase 0 repeat byte for byte on this tree. Paths below are relative to ROOT,
`/data2/agent_runs_home/part_exchange`.

**Files changed.** New: `src/utils/comm/simple_shared_memory.f90` (199 lines), `simple_part_layout.f90` (206),
`simple_part_exchange.f90` (908), `simple_part_exchange_tester.f90` (531). Changed: `src/fileio/simple_posix.c`,
`src/fileio/simple_syslib.f90`, `src/defs/simple_defs_qsys.f90`, `src/utils/qsys/simple_qsys_resident.f90`,
`simple_qsys_resident_lane.f90`, `simple_qsys_resident_frame.f90`, `simple_qsys_resident_tester.f90`,
`simple_qsys_ctrl.f90`, `simple_qsys_env.f90`, `simple_qsys_process_pool.f90`, `src/main/resources/simple_node.f90`,
`simple_resource_plan.f90`, `simple_resource_plan_tester.f90`, `src/main/commanders/test/simple_commanders_test_class.f90`,
`src/main/ui/simple_test/simple_test_ui_class.f90`, and this plan. All are rows of the file table for Phase 1.

**What was built.**
- The record. A slot is a 64-byte header (magic, format version, status, family, part, item, field count, run,
  generation, payload capacity, used bytes), a field table of 32 bytes a field (id, kind, capacity, published
  length, offset) and the payload, every field at a multiple of 64 bytes; values are fixed-width and native, never a
  derived type's memory. A shared backing starts with a directory (magic, version, parts, items, run, generation,
  bytes, then each slot's offset and size). A file holds the same header and table, then only each field's
  published elements, so its exact size follows from its header. Run and generation are zero in a file.
- The transaction. `begin_pass` on a backing writes the directory with generation 0, every slot's empty header and
  table, then the generation; on files it deletes every expected name and its `.tmp`. A writer checks the slot it is
  given (empty, live generation, its own field table), fills it and publishes by the status, written last, refused
  when the slot is no longer empty or its generation was retired; on files it writes `<name>.tmp` and renames it,
  refused when the name exists. `seal` checks every slot (published, this run and generation, its table, lengths
  within capacity, used bytes adding up; on files the exact size). A reader sees published lengths only.
  `finish_pass` retires the generation in the directory or deletes the files and temporaries.
- Delivery. Each lane has a third descriptor, 5, the end of a Unix datagram socket pair whose master end the pool
  keeps. A JOB of a shared exchange carries its identity (`px <run> <generation> <bytes>`) as a fourth counted
  string; `dispatch` first sends the backing's descriptor keyed by (pass, part); the lane receives it within
  `RESIDENT_EXCH_WAIT_MS` (10 s), closing any descriptor of another key, maps it, checks its size and the
  directory's run and generation, runs the part and unmaps before DONE. A JOB it cannot adopt is answered
  `RESIDENT_JOB_NO_EXCHANGE` without running; the scheduler fails the pass on it.
- The pool owns the backing: `exchange_backing(nbytes)` keeps one of exactly that size or replaces it while no lane
  runs, returns null when none can be made (the pass then runs on files, `qsys_env` logging the reason once);
  `rest`, `kill` and `forget` (a forked child) unmap and close it.
- Resources. `exchange_in_memory(nbytes, room, l_resident, l_repeated)` is the one predicate: shared memory only for
  resident lanes, a repeated operation and a backing the room holds. `resource_plan%exchange_room()` is the headroom
  less the master's and the admitted lanes' charged estimates; `hold_exchange(nbytes)` charges a backing against the
  lanes' spare shares, never their charged estimates or their number, and `describe` names it. The node's survey
  leaves the pool's backing out of the process's footprint, so that the headroom does not add the mapped backing
  back as reusable (it subtracts the whole backing, a conservative bound where not every page is touched).

**Tests.** In-process (`unit_parallel suite=part_exchange`, 191 checks, in a directory whose name holds a blank):
layouts (aligned offsets, exact sizes, identity by the table, a repeated field, an unknown kind, a negative or
overflowing capacity, overflowing sums and products); 1 to 5 parts on both carriers with the writers finishing in
reverse order, part 2 publishing an empty contribution and every part short lengths, the master's ordered sums byte
for byte equal on both carriers, at 1, 2 and 4 threads and to the sums made directly; the writer's second mapping
of a shared backing through a socket pair as a lane receives it. Planted faults, each refused or detected: a stale
temporary, a missing contribution, a duplicate publication, a length beyond capacity, another layout, another item,
a truncated file, another format version, a field at another offset, an unpublished slot, another run's identity,
an unmapped backing, a published slot opened again, a late writer of the previous generation, a writer of a retired
generation, a directory row moved onto another slot, a publication to a directory that does not exist (refused, no
temporary left); and two masters in turn on one backing, the first's late `finish_pass` leaving the second's
generation live. `qsys_resident` adds the JOB's exchange field and its bound.
`resource_plan` adds `test_exchange_room` (exact fit shared, one byte more on files, no lanes or no repetition on
files, holds within the room only, off the lanes' shares, every lane kept). `forked_process` adds seven process
cases on real fixture lanes: six parts on two lanes on shared memory, warm on three lanes (one late), on files on
one lane (two surplus), a pass whose backing cannot be made (files for the whole pass, the old backing given up), a
larger backing made anew and read back by dealt jobs on the lanes through their JOBs' exchange (the path of an
assembly on lanes), a pass without exchange, then REST (the master holds the backing until REST and none
after; no lane holds a mapping after any JOB; a shared pass leaves no contribution file, a file pass six until
`finish_pass`); a lane killed before and one killed after publishing (the pass fails naming the part, nothing
sealed, nothing left); the master killed while both lanes hold their mapping (both end); wrong descriptors (one of
another key, closed, then a wait of 10 s and NO_EXCHANGE without running the part; an object of another size; the
right one; a JOB without exchange; the lane's descriptors unchanged); a forked child that inherits the mapping and
drops it on `forget` while the parent keeps its own; three generated scripts on the local queue in a directory whose
name holds a blank, each running this program as a part writer on files with today's kind of name, sealed and read
by the master. The direct part call is the in-process test; the resident job on files is the file passes above.

**Evidence** (logs under `scratch/logs/` and `scratch/suites/`):

| Tree | `unit_parallel` | `unit_ipc` | `forked_process` (foreground) | Fast gate |
| --- | --- | --- | --- | --- |
| base (Phase 0) | 11 groups, 1412 | 6, 387 | 5, 351 (resident lanes 260) | 15 of 15 |
| `repo/build`, Release | 12 groups, 1622 | 6, 387 | 5, 409 (resident lanes 318), 45 s | 15 of 15, `check_tree` passed |
| `repo/build_debug`, Debug | 12, 1622 | 6, 387 | 5, 409, 46 s | 15 of 15, `check_tree` passed |
| macOS branch on Linux, Release | 12, 1622 | 6, 387 | 5, 409, 45 s | not run (variant) |

Every count is of assertions, every run passed (`scratch/logs/p1_final2_*.log`, `p1dbg3_*.log`, `shm_open3_*.log`,
`p1_recompile_release3.log`, `p1_build_debug3.log`). After each process test no process of the run was left and
`/dev/shm` held no entry. The Debug run's only runtime notes are array temporaries in
`simple_test_profile_stats.f90`, unchanged code.

Planted faults in the code (scratch copies under `scratch/keep/variants/<name>/` with `<name>.patch` and the edit
script beside; never in the diff), each shown to fail the assertion that guards it:

| Copy | What it disables | Assertions that fail |
| --- | --- | --- |
| `mut_exchange` | overflowing sum; stale temporary deletion; duplicate publication on files; capacity of a length; part and item; exact file size; format version; field table; another run's identity; a reader of an unpublished slot; publication over another writer or a retired generation | 13: each of those by name ("a sum and a product that overflow are refused", ..., "a late writer of the previous generation publishes nothing"); the late writer's publication then takes the next writer's slot and the suite stops |
| `mut_retire` | the live-generation term of a publication alone | 1: "a writer of a retired generation publishes nothing" |
| `mut_more` | `finish_pass`'s check that the generation is its own; the exchange of dealt jobs | 3: "the second master's writers publish after the first master's finish", "and its set seals", "and dealt jobs on the lanes read every part's slot back from it" |
| `mut_lanes` | the key of a received descriptor; the lane's unmapping after its JOB; the backing's retirement at REST and at the pool's end and in a forked child; the JOB's exchange bound; the exact fit of the room; the room of `hold_exchange` | `qsys_resident` 1, `resource_plan` 4, `forked_process` 14 (lanes holding 1 to 3 mappings after their JOBs, a stale descriptor accepted, REST and the child's `forget` keeping the backing) |

The first `mut_lanes` run showed the REST check vacuous: the pass whose backing cannot be made had given the backing
up already. The scenario now runs that pass before a larger shared pass, checks the master's mapping before REST and
its absence after, and the second `mut_lanes` run fails it.

The macOS branch on Linux (`scratch/keep/variants/shm_open`: the Linux guard of the exchange's C code made false,
`rt` linked; the binary imports `shm_open` and `shm_unlink` and no `memfd_create`): `unit_parallel` 1622, `unit_ipc`
387 and `forked_process` 409 assertions pass, the objects created and unlinked at once
(no entry left in `/dev/shm`).

Identity on this tree (`scratch/keep/tools/id_once.sh`, the frozen comparator against `scratch/keep/id/<case>/A1`):
all seven cases are byte for byte the base's on the final tree: r3d1 40 files, r3d2 71, rec3d 18, r2d 28, mkc 6,
flexS 110, blobs 1 (`scratch/logs/id_P1b.log`, reports `scratch/id/<case>/cmp_A1_P1b.txt`; an earlier run before the
review's fixes gave the same, `id_P1.log`).

**Lines that differ by platform** (for the M5): in `simple_posix.c`, `SIMPLE_HAVE_MEMFD` (Linux) selects
`memfd_create` in `simple_shm_create`, else an exclusive `shm_open` of `/spx.<pid>.<n>`
(at most 23 characters, within macOS's 31), `shm_unlink` at once and `FD_CLOEXEC` by `fcntl`; one `ftruncate` on
both; `simple_socketpair_cloexec` takes `SOCK_CLOEXEC`, else `fcntl` on both ends; `simple_recv_fd` takes
`MSG_CMSG_CLOEXEC`, else `fcntl` on the received descriptor. A received object may be larger than announced (macOS
rounds a shared object to pages); it is mapped at the announced size. `MSG_NOSIGNAL` is used on both, as the existing
`simple_send` does. In the testers the counts of mappings and descriptors read `/proc` (Linux); elsewhere
`exchange_mappings` reports -1 and the checks expect it (`mapped`), and `open_fds` compares -1 with -1, so those
checks say nothing on macOS. No path is unsupported in code; macOS itself is Phase 7's.

**Decisions and deviations.**
- Section 4, delivery and storage: a lane maps the backing for one JOB and unmaps it before DONE, and every JOB of a
  shared exchange carries its own descriptor. So there is no tracking of delivery by lane incarnation, no
  acknowledged release at REST, no release on surplus lanes, and a replaced lane is like a late one. The probe's
  per-job arm prices it (`scratch/logs/probe1_*.log`, load at most 1.84): a warm pass with lanes that keep their
  mappings 13.6, 38.6 and 131.3 ms at 26, 110 and 432 MB a slot, with mappings per job 14.5, 40.0 and 136.5 ms
  (files 20.6, 105.0 and 388.5 ms).
- Decision 4: the predicate needs the caller's `l_resident` and `l_repeated`; its room comes from the plan
  (`exchange_room`). Under a given `nparts` there is no plan; Phase 2 takes the room from the node's allowance.
- Section 4, record: no layout digest; each header holds the whole field table, compared exactly by writers and
  readers. No role in the JOB: the code that runs publishes or reads. No `get_generation`: nothing reads it.
- Checked 64-bit arithmetic of the layout (`px_sum`, `px_product`, `px_align`) fails with -1 instead of saturating
  like `byte_sum` and `byte_product`, which live in `resources` (tier 5) where a foundation module cannot import
  them. `int2str_8` is private to `simple_part_exchange`: `simple_string_utils` has no 64-bit conversion (the
  testers keep copies too); the report proposes one owner.
- The constant is `PX_ALIGNMENT`: Fortran does not tell it from the function `px_align`.
- "Recheck timings and memory with BENCH disabled": `L_BENCH_GLOB` is a compile-time `.true.`, so there is no run
  without BENCH; the exchange writes no bench record in this phase.
- A mutant showed the REST check vacuous (the pass whose backing cannot be made had already given the backing up);
  the scenario now holds a backing at REST and checks it before and after.
- An independent reading of the diff (a review agent) led to these fixes: an object at least as large as announced is
  accepted; no unit whose `open` failed is closed; a failed rename is refused and its temporary deleted;
  `finish_pass` retires only its own run's generation (one pass at a time per pool otherwise holds: finish before the
  next pass and before REST); `begin_pass` keeps nothing of a pass whose backing it refuses; an empty datagram is
  malformed (a datagram socket reports no sender that is gone, so a lane whose master died waits out its 10 s
  unless its watchdog ends it first); getters read by `.and.` and `.or.` are pure; `seal` passes copies, not
  components beside their object; procedure headers within three lines; the guard `SIMPLE_SHM_OPEN`, which nothing
  set, is gone (the scratch copy rewrites the Linux guard). Kept by design and named here: a file carries no pass
  identity (decision 10); on shared memory a stray writer's header is caught, its payload is not (every lane is
  stopped on any failure); the JOB's exchange lives in module variables of the lane, as its allocation record does;
  `part_slot` and `part_exchange` have no `new` (a slot is made by `create_slot` or `open_slot`, an exchange by
  `begin_pass` or `adopt`); `qsys_env%gen_scripts_and_schedule_jobs(exchange=)`, `schedule_dealt_jobs(exchange=)` and
  `exchange_backing` get their first caller in Phase 2.

**Left for Phases 2 to 4.** The callers; the demand terms of a writer's and a reader's private slot on files
(`simple_refine3D_demand.f90`, `simple_refine2D_demand.f90`, `simple_flex_demand.f90`); the room under a given
`nparts`; a bench record of pack, publish, seal and read times.

### Phase 2 — 3D sums (2026-12-25, dell)

**Outcome.** Done. Every transient 3D contribution of a part goes through the exchange: shared memory for the
distributed refine3D iterations on resident lanes, files elsewhere (single reconstructions, the refine3D of one
process, script queues). Both carriers give the base's bytes on every identity case; on the GPU the shared carrier
cuts the exposed hand-off of bgal solve3D by 44 % and keeps the run within noise, the file carrier is at the edge of
noise (R7 finding below). A defect of the file carrier found by the first timed runs (pointer-array I/O) was fixed and
the timings retaken. Paths below are relative to ROOT, `/data2/agent_runs_home/part_exchange`.

**File-table rows (R3).** `src/utils/comm/simple_part_exchange.f90` and its tester take phase 2: a reader that only
needs a part's published lengths (whether a state has contributors, `find_empty_states`) opens the slot without its
payload, so that the file carrier does not read every part file twice, and the two halves' readers share the slots'
file lock (below). `src/main/volume/simple_rec_lattice.f90` takes a row (phase 2): the half ball that bounds a part's
rows is a statement about the lattice's deposits (its padding, its window), so the lattice owns it, where the
reconstructor, the layout and the tester reach it. `src/fileio/simple_posix.c` and `simple_syslib.f90` take phase 2:
the shared pages resident in a process (Linux `RssShmem`), so that the master's held bytes and the node's footprint
leave out what the process maps of the parts' backing, no more and no less.

**Files changed.** `src/main/volume/simple_reconstructor.f90` (the part's layout, publication and reduction; checks
shared with the raw codec), `simple_reconstructor_tester.f90`, `simple_rec_lattice.f90` (`deposit_row_len`);
`src/main/strategies/parallelization/simple_rec3D_exec.f90` (the worker publishes through its JOB's exchange;
`begin_rec_parts` and `rec_parts_bytes` replace `remove_rec_raw_files`; `commit_rec_states` no longer deletes the
parts' files), `simple_rec3D_master.f90`, `simple_rec3D_master_assembly.f90`, `simple_rec3D_master_halves.f90` (the
PCG master reads the pass it is given, else its JOB's), `simple_rec3D_service.f90`, `simple_rec3D_service_tester.f90`,
`simple_refine3D_strategy.f90` (the pass of each iteration); `src/main/resources/simple_refine3D_demand.f90`,
`simple_resource_plan.f90`, `simple_resource_plan_tester.f90`, `simple_node.f90`; `src/utils/comm/simple_part_exchange.f90`
and its tester; `src/fileio/simple_posix.c`, `simple_syslib.f90` (`simple_shmem_resident_bytes`);
`src/defs/simple_refine3D_fnames.f90` (a comment); `src/main/commanders/test/simple_commanders_test_highlevel_msworkflows.f90`
(the lane-reset check of both halves); this plan.

**What was built.**
- The record of a part (`rec_part_layout(box)`, beside the accumulators' owner): one slot per state and half of every
  part, item `rec_part_item(state, half)`; fields: identity and geometry (state, half, part, parts, contributors, box,
  padded box, padding factor, the lattice's limits), applied mass (double), the weight set's generation and digest,
  sampling, provenance (256 characters), the row lengths of every m-slice, and B (single complex) and D (single real)
  packed row after row, each row cut after its last entry where B or D is not zero, as the raw codec cuts it. Capacity
  of B and D: the sum over rows of `deposit_row_len`, 437.5 MB a slot at box 256 (1.75 GB for two parts of one state),
  where the full stored half lattice is 808 MB.
- The bound. `rec_lattice%deposit_row_len(k, m)`: rows h = 0 to `lims3(1,2)` (the mate) inside the half ball of radius
  `padf*Rnat + ceiling(sqrt(3)*(iwinsz + 1/2))`, box + 3 at even boxes (odd boxes are refused by the reconstructor). A
  plane's sample lies at most `padf*Rnat` from the origin, a tap within `iwinsz + 1/2` of it along each axis, the
  period box's wrap and the lattice's operators never lengthen an index, and the mate row stands for h = ±box.
- The writer (`publish_raw_part`, in place of `write_raw_accum` in the worker): counts every slice's rows in parallel,
  checks each against the bound (a row beyond it stops the program), copies the slices in parallel into the slot's
  views (`count_raw_rows`, `copy_raw_rows`, shared with `pack_raw_records`), sets the lengths and publishes. A part
  without contributors publishes its identity and no row. The worker takes its exchange from `resident_job_exchange()`:
  the JOB's shared memory, else files under today's names.
- The reader (`add_raw_part`, in place of `add_raw_accum` in `reduce_distributed_half_job`): checks the identity,
  partition, box, lattice, sampling and provenance as `add_raw_accum` does (`check_raw_part`, now shared by both), the
  row lengths against the bound and their sum against B and D, then adds slice by slice with `add_raw_slice`, the
  parts in ascending order: the same additions as before, word for word. The two halves still reduce concurrently,
  each its parts in order; `find_empty_states` asks `rec_part_contributes` (lengths only).
- The pass. The strategy that dispatches the producers owns it: `begin_rec_parts` (before dispatch; on files it
  deletes the names and temporaries, as `remove_rec_raw_files` did), `seal` after the producing schedule (the
  continuous follow-up where `pose_cont=yes`, never the discrete pass then), the PCG master or the lanes' dealt
  assemblies read it, `finish_pass` after the assembly and `commit_rec_states`. The distributed refine3D iteration
  chooses the carrier after the admission (`begin_iteration_parts`); the shared-memory refine3D, `reconstruct3D` and
  every single reconstruction (decision 5) run a files pass. One line a pass logs the choice:
  `PART EXCHANGE shared memory|files: <GB> GB of contributions, room <GB> GB, resident lanes yes|no, repeated yes|no`.
- Resources. Demand terms: a part's `raw contribution slot` (one private slot), an assembly's `raw contribution
  slots` (two, the halves read at once); charged on both carriers. `refine3D_exchange_room`: the plan's room under
  `nparts=0`; under a given `nparts` the room of a plan of that layout (its lanes, `nthr` each) on the headroom now.
  `hold_exchange` holds one backing instead of the one held (not in addition), so that a backing kept across
  iterations is charged once; `lane_host_bytes` gives up its share of it. `host_bytes_held` and the node's footprint
  leave out the backing's pages resident in the process (Linux `RssShmem`, at most the backing).

**Decisions and deviations.**
- Packing bound (section 5.1): the half ball, not the full stored half lattice; proved in the tester (below) and by a
  planted fault one entry short, which fails every case (scratch/logs/mut_mut_p2_bound_recon.log: 100 to 145 rows
  beyond it at each small box), so the bound is reached, not loose. The radius is the lattice's own expression; at the
  current constants it is the plan's box + 3.
- Decision 4: repeated = the run's iteration budget above one (`maxits > 1`), its last iteration included.
- Decision 9 (and the review below): a backing the pool holds at the pass's size from an earlier pass of the run stays
  the carrier, whatever the room says now; the room decides only a new backing. Between runs REST retires it.
- Section 5.1, "add both halves in one loop over (half, slice)": not done. The reduction keeps its structure (two
  sections, each half's parts in order), the same on both carriers. Its summation was 1.25 s of a 384 s bgal solve3D
  on the base (Phase 0), so a whole team saves at most that; it would hold every part's slot open at once, which on
  files means every part's private copy. Recorded for Phase 5/6.
- Section 5.1, "Validate before `find_empty_states` counts contributors": `find_empty_states` opens each slot for its
  lengths (the table is checked, a file's size exactly); a part with contributors publishes every row length, one
  without none, and `add_raw_part` holds that equivalence.
- The parts' files are deleted once, by `finish_pass` after the last reader, no longer as each is read (the lanes of a
  multi-state assembly could delete each other's files while `find_empty_states` probed them, which the base
  tolerated by skipping missing files).
- The bench: `rec_assemble raw files read` and `raw bytes read` count files only (none on shared memory); a part's
  `partial write` is its pack and publication.
- Not covered: the script-queue route of the 3D family (no queue on the dell; Phase 1's generated scripts on files
  stand for it); restart (`continue=yes`) reads chains through the raw codec, which this phase does not change.

**A defect the first timed runs found.** The first B run of bgal solve3D took 450 s against A's 342 s: the master's
raw read 59.9 s (A 2.6 s), the slowest part's writes 52.4 s (A 4.3 s); C pays the same in its file passes (the
stage-1 starts and the final). gfortran moves a pointer array in unformatted stream I/O element by element (about 7 ns
an element, whatever its kind: 400 MB of bytes in 2.4 s), an explicit-shape array as one block (0.076 s to write, 0.057
s to read; `scratch/tmp/iobench*.f90`). The exchange now reads and writes a slot's header and fields through two
routines with explicit-shape byte arrays (`write_bytes`, `read_bytes`). On rec3d the master's raw read is 0.35 s (base
0.23 s, before the fix 7.8 s) and a part's write 0.47 s (base 0.43 s, before 5.9 s), and its outputs are the base's
(18 of 18 files). The runs of that chain are kept in `scratch/gpu2_slow_files/`; the timed results below are all of
the fixed tree. The reader also checks rows as the raw codec does (each between 0 and the lattice's row, their sum
B's and D's length) instead of recomputing the half ball for every row, which the writer still guards.

**Independent review** (an agent reading the diff): three planner defects, fixed: the lanes' shares were filled before
the exchange was held (admission, then the carrier, then `fill_planned_lanes`); from the second iteration the master's
held bytes counted the backing's touched pages (they are left out now; subtracting the backing's whole size, the first
fix, under-charged a master whose lanes assemble, so the resident pages are read); a fall back to files would have
kept the backing mapped (the reuse rule). Also fixed: both halves could set the exchange's failure at once (`inspect`
returns its reason, `fail` writes under a lock); a lengths-only file slot mapped the whole capacity (now its table);
testers with impure functions as operands of `.and.`. Kept and named: `rec_part_layout` is rebuilt at each open (a
lattice and a loop over the rows, about a millisecond); the strings a slot's open builds inside the halves' sections
(the reduction there already did file I/O and names).

**Tests.**
- `unit_reconstruction` (`suite=batch_accumulation`), `test_part_half_ball`: at box 162 the plane point (68,44) turned
  onto the body diagonal deposits at (95,95,95), 164.5 from the origin, the last entry of its row, inside the half
  ball; random and diagonal directions (40 random, the 8 body diagonals through the rim) at boxes 8, 10, 12, 14 and 16
  under c1 and d2 leave every row inside it, and the slot's capacities are its rows; the Nyquist mate fills row (0,0)
  to its last entry. Controls in the test: radius 164 cuts the box-162 row; the ball without the mate cuts the mate's
  rows. `test_part_slots`: a part's contribution through the exchange on files and on a shared backing reduces to the
  words that `write_raw_accum`'s artifact reduces to under `add_raw_accum`, with its count, mass and weight set; the
  other half, without contributors, publishes no row, counts as none and adds nothing; no file is left.
  35 new assertions (752 against the base's 717 in that sub-suite).
- `unit_parallel`: `resource_plan` holds one backing instead of the one held (charged once, given back by holding
  none); `part_exchange`, `test_shared_resident`: a shared object's touched pages are the process's resident shared
  memory and go with it (Linux), counted to seven eighths: the kernel counts a thread's pages up to 64 late (a 4 MB
  probe read 3908 kB; R6, measured and set).
- `multistate_workflows suite=labels_lane_reset`: each part's products hold both halves of every state (8 new checks).
- Planted faults (scratch copies `scratch/keep/variants/mut_p2_*/` with their patches and the edit scripts in
  `scratch/keep/variants/edits/`; never in the diff), each shown to fail what guards it
  (logs `scratch/logs/mut_mut_p2_*`, `mut_p2_odd_labels_lane_reset.log`):

| Copy | Planted | Fails |
| --- | --- | --- |
| `mut_p2_bound` | the half ball one entry short of every row | 12 half-ball assertions (100 to 145 rows beyond it at each small box, 1 at box 162), then the writer's guard "a raw PCG row lies beyond the half ball of the deposits" |
| `mut_p2_contrib` | every part contributes; a held exchange added, not replaced | "and only the half with particles contributes" (files, shared); "is charged once", "none held gives the lanes their shares back" |
| `mut_p2_ident` | a part publishes under the other half | the reader stops: "raw PCG accumulator identity mismatch" |
| `mut_p2_dlen` | one D entry fewer than B | "a raw PCG part's B and D differ in length" |
| `mut_p2_row` | a row one entry beyond the ball | "a raw PCG part's row lengths are corrupt" |
| `mut_p2_words` | a part added at half weight; a files pass keeping its files | "reduces to the artifact's words" (files, shared), "and leaves no file" |
| `mut_p2_shmem` | resident shared pages never reported | both `test_shared_resident` assertions |
| `mut_p2_odd` | a part publishes no odd half | `labels_lane_reset`: 6 `both_halves` and 6 `products` checks (stopped after the first scenarios) |


**Identity** (`mlx=no nthr=1`, `OMP_NUM_THREADS=1`, `OMP_THREAD_LIMIT=1`, `SIMPLE_SEED=20261221`, each case at its fixed path,
compared by Phase 0's frozen comparator and exclusions; reports `scratch/id/<case>/cmp_*.txt`, logs `scratch/logs/id_P2*.log`):

| Case | What it covers | B (forced to files) | C (as it selects) |
| --- | --- | --- | --- |
| r3d1 | refine3D 3 iterations, one state, assembly by the master | 40/40 = A1 | 40/40 = A1, shared memory each iteration |
| r3d2 | two states, assembly on two lanes | 71/71 = A1 | 71/71 = A1, shared memory each iteration |
| rec3d | reconstruct3D on two parts (single, files by decision 5) | 18/18 = A1 | 18/18 = A1 |
| r3dw | refine3D 2 iterations, 4 parts on 2 lanes (fixed parts in waves) | ran | 38/38 = B, shared memory |
| r3dc | `pose_cont=yes`: the continuous follow-up publishes | | 40/40 = A1 (base run here) |
| r3dt | `trail_rec=yes update_frac=0.5`: the trailing blend, chain halves, manifest and provenance | | 44/44 = A1 (base run here) |
| rec3di | reconstruct3D in one process (a files pass) | | 18/18 = A1 (base run here) |
| r3di | the shared-memory refine3D in one process (a files pass) | | 34/34 = A1 (base run here) |

A1 of r3d1, r3d2 and rec3d is Phase 0's (repeated twice there); the base runs of the last four were made in this
phase once, on the same command, and are kept in `scratch/keep/id/<case>/A1`. B is `scratch/keep/variants/armB` (the
run's tree, the carrier choice forced to files by one line, `armB.patch`); C is `repo/build`. The table's C column
ran on the tree after the review's fixes; the final tree (after the resident shared pages and the file I/O fix below)
repeats r3d1 on C (40/40 = A1, shared memory), rec3d on C (18/18 = A1, files) and r3d2 on B (71/71 = A1, files). No part
file or temporary is left in any run.
Zero contribution files on shared passes: r3d1 under `strace -f -e trace=%file` (every process): 96 calls on the
parts' names, all of the starting reconstruct3D (single, on files: 4 temporaries written and renamed by the lanes,
read and deleted by the master); after it, during the three refine3D iterations, none (`scratch/id/r3d1/P2Cf.strace`,
`scratch/keep/tools/strace_parts.py`). Before the fix of `commit_rec_states` the same trace showed 24 probes of absent
names on the shared passes (`P2C.strace`).


**Memory at box 256 against the planner's charge (decision 8)** — the RESOURCES records of the identity runs (the
largest interval peak of each role over the run, the kernel's high-water mark of the resident set between the record's
marks, beside that record's charged estimate; `scratch/keep/tools/resources_peaks.py`). The slot terms are the new
demand terms (a part's private slot 0.439 GB, an assembly's two 0.877 GB), charged on both carriers:

| Run | Role | A (base) measured / charged | B (files) | C (shared memory) |
| --- | --- | --- | --- | --- |
| r3d1, one state | part | 3.824 / 6.359 GB | 3.837 / 6.855 | 3.835 / 6.853 |
| r3d1 | master (two halves read at once) | 4.816 / 8.109 | 4.817 / 8.986 | 6.553 / 8.969 |
| r3d2, two states | part | 6.369 / 9.139 | 6.363 / 9.609 | 6.362 / 9.613 |
| r3d2 | state assembly on a lane (two lanes at once) | 4.800 / 5.739 | 4.774 / 6.607 | 6.508 / 6.614 |
| r3d2 | master (its lanes assemble) | 4.455 / 3.822 | 4.457 / 3.824 | 4.460 / 3.450 |

- On files the private slots do not raise any role's peak: a part peaks in its matching (the slot comes after, beside
  its accumulators), the master and a lane in the finalized halves (the slots come before, at the reduction).
- On shared memory the master that reads the backing, and a lane that assembles from it, carry the pages they read in
  their resident set (1.75 GB for r3d1, the state's 0.88 GB for an r3d2 lane), which the node holds once and the
  planner charges as the backing; within its charged estimate in every case.
- The master whose lanes assemble is above its charge on the base already (1.165); that is the base's master demand
  in lanes mode, not this change, and goes to the report. Its 3.450 in C came from the first form of the review's fix,
  which subtracted the backing's size from the master's held bytes though such a master touches only the slots'
  headers; the final tree subtracts only the backing's pages resident in the process (`RssShmem`, at most the
  backing), which gives back the base's charge.


**GPU and timings on the dell (section 7).** `test=gpu_route mlx=yes` on the final tree: 18 groups, 3228 assertions,
all pass, as on the base (`scratch/gpu2/gpu_route_C/run.log`). The timed workloads ran with `nparts=0 mlx=yes`,
`SIMPLE_SEED=20261221`, each alone (one-minute load at most 2 and no other process on the card at its start; loads at
start 1.03 to 2.00), the kernel caches of B and C seeded from the base's so that no arm pays a first compile; logs
`scratch/gpu2/<run>/run.log`, `scratch/logs/gpu_timed2.log`, summaries `scratch/logs/timed2_summary_*.txt`
(`scratch/keep/tools/timed_summary.py`, `stage_walls.py`). Every run chose the layouts of Phase 0. C's log names its
carrier once a pass: shared memory for every refine3D iteration (72 to 74 a run, 0.08 to 0.31 GB at the stages'
crops); the stage-1 starts (one process) and the finals (single reconstructions) ran on files.

bgal solve3D, one state, three blocks (A B C, B C A, C A B):

| Arm | Walls (s) | Median | Stages s1–s4, s7 (equal iterations in all nine runs) | Master read + sum | Slowest part's writes |
| --- | --- | ---: | --- | --- | --- |
| A | 334.8, 335.4, 332.8 | 334.8 | 175.6 (174.1–175.6) | 1.82–1.95 + 1.20–1.21 s | 4.04–4.12 s |
| B | 358.4*, 336.4, 351.2* | 351.2 | 177.4 (175.0–178.3) | 2.41–2.51 + 1.46–1.52 s | 3.32–3.53 s |
| C | 346.6*, 331.8, 333.9 | 333.9 | 174.7 (174.1–175.2) | 0.68–0.71 + 1.48–1.50 s | 1.72–1.82 s |

\* more iterations than A's 8, 5 and 9 in stages 5, 6 and 8: B1 8/7/11, B3 9/5/11, C1 7/5/12; the stage walls per
iteration are those of A, so the totals differ by work, not by carrier. All nine end at 3.47 A (corrected FSC 0.143).
Noise, frozen from A as (max − min) / median: 0.78 % on the walls, 0.85 % on the equal-work stages.
- C, a lead from three runs: within noise and ahead (median wall −0.3 %, equal work −0.5 %, C2 and C3 with A's
  iterations −0.9 % and −0.3 %). The exposed hand-off (master read and sum plus the slowest part's writes) is 4.0 s
  against A's 7.2 s (−44 %): the parts' writes −57 %, the master's read −64 %; its summation is 0.3 s longer, from the
  slots in memory rather than the codec's cache-sized slices.
- B (the forced file arm): at the edge of noise. Equal work +1.0 % against 0.85 %; B2, the one B run with A's
  iterations, +0.5 %. Its hand-off is 7.5 s against 7.2 s: the master reads each part's whole slot into fresh private
  memory and sums from it (+0.85 s over the run), where the codec streamed slice by slice through small buffers; the
  parts write 0.6 s less. R7 finding and proposal: a file slot read in bounded bands of m-slices, added and reused,
  would give this back on files (single reconstructions, script queues, a node without room) and lower the reader's
  private peak; not done here, recorded for the maintainer.

Streptavidin solve3D, two states (the dell's substitute for bgal two states, R5; A and C once): A 257.1 s, C 260.7 s
(+1.4 %; Phase 0's A spread 3.74 %); stages 1 to 4 with equal iterations 164.6 s and 163.6 s; C ran 12 iterations in
stage 5 against A's 11 (+5.5 s there). Hand-off: master 0.23 s against 0.28 s (its lanes assemble), slowest part's
writes 2.36 s against 0.87 s. The minor state's final varies on the base itself (5.72 to 6.86 A over four base runs);
C's is 6.86 A. On this card the parts copy their sums from the device before publishing; this says nothing about the
M5.


**Exit**, item by item:
- The packing bound proved in a tester before the carriers: the half ball of radius box + 3 (the plan's regression case
  at box 162, a sweep of directions at small boxes, the Nyquist mate), with the truncation and a mate left out planted
  in the test and a bound one short planted in a copy.
- The file carrier first: arm B equals A byte for byte (r3d1, r3d2, rec3d; on the final tree r3d2 71/71 and rec3d 18/18 on files); then shared memory: arm C
  equals A (r3d1, r3d2, rec3d, and the cases of continuous follow-up, trailing blend, one process; on the final tree r3d1 40/40).
- Peak memory of a part, the two-half master and two assembling lanes at box 256, one and two states, beside the
  planner's charge: the table above; within the charge except the base's own master in lanes mode.
- Suites the plan names, on `repo/build`: `unit_reconstruction` 3114 assertions (base 3079), `lib_reconstruction
  suite=fractional_reconstruction` 413 (= base: hard and weighted contributions, the trailing weight identity, an empty
  state carried, the finals), `solve3D_addon` 52 PASS 0 FAIL (= base), `multistate_workflows suite=labels_lane_reset`
  45 PASS 0 FAIL (base 37, and both halves of every product list); Phase 1's on the final tree: `unit_parallel` 1630,
  `unit_ipc` 387, `forked_process` 409 (foreground, 45 s, no process or `/dev/shm` entry left). Logs
  `scratch/suites/{p2s1,p2f,p2g}/`.
- Identity runs of the row (bgal refine3D three iterations at one and two states, native reconstruct3D): above.
- Automatic selection: `nparts=0` (every C timed run, shared memory on its refine3D passes), fixed parts in waves
  (r3dw, shared memory, = B), the planner's suite (`resource_plan`); the script-queue route of the 3D family is
  untested here (no queue on the dell; Phase 1's generated scripts on files stand for it).
- Unchanged single-process behaviour against its own baseline: r3di and rec3di.
- Storage criterion: C opens, writes, renames, reads and deletes no contribution file on its shared passes (strace).
- GPU: `test=gpu_route mlx=yes` passes; the timed workloads of section 7 above, the device peaks within the card
  (nvidia-smi 10.6 to 12.4 GB on bgal, 3.6 to 4.4 GB on streptavidin).
- Release and Debug builds with their fast gates on the final tree: `recompile.sh --with-tests` 15 of 15 and
  `check_tree` passed on both (`scratch/logs/p2_recompile_io.log`, `p2_build_debug_io.log`).
- Planted faults detected: the table above.

**Left for later phases and the report.** The policies (`reconstruct3D_policy.md`, `refine3D_policy.md`,
`resources_policy.md`) as built, in Phase 6. The bounded-slice file reader (above). The base's master demand in lanes
mode, below its measured peak before this change. A RESOURCES record's measured peak counts the shared pages the
process read (the node holds them once). On macOS the resident shared pages are not read (`RssShmem` is Linux's): the
held bytes and the footprint there subtract nothing, which Phase 7 checks against `phys_footprint`. `rec_part_layout`
is rebuilt at each slot's open (a lattice and a pass over the rows; C's master read, which includes it, is 0.7 s
over a bgal run).

### Phase 3 — 2D class sums (2026-12-25, dell)

**Outcome.** Done. A worker's class sums go through the exchange: shared memory for the distributed refine2D iterations
on resident lanes of a run that repeats the pass, files elsewhere (one-iteration runs such as the stream pool's rounds,
offline `make_cavgs`). Both carriers give the base's bytes on every identity case, including fractional, forced-full,
restoration-off, empty-part and changed-part-count runs and a whole solve2D. On the GPU (TRPV1 solve2D, 200 classes)
the shared carrier halves the master's hand-off and both carriers keep the run within noise. Paths below are relative
to ROOT, `/data2/agent_runs_home/part_exchange`.

**File-table rows (R3).** None added. `simple_commanders_mkcavgs.f90` (the hook, row "worker calls or hooks") and
`simple_resource_plan_tester.f90` (the 2D slot terms) are rows of this phase.

**Files changed.** `src/main/class/simple_cavg_sums.f90` (the contribution's layout, the pass, publication and
reduction; four bindings deleted), `simple_cavg_sums_tester.f90`, `simple_classaverager.f90` and
`simple_classaverager_restore.f90` (the worker publishes through its JOB's exchange, the master adds the pass it is
given; the bench split); `src/main/strategies/parallelization/simple_refine2D_strategy.f90` (the pass of each
iteration), `simple_cavgassemble_strategy.f90` (the assembly reads the pass it is given), `simple_make_cavgs_strategy.f90`
(a files pass around the parts and the hook); `src/main/strategies/search/simple_strategy2D_matcher.f90` (publication and
its timers); `src/main/commanders/simple/simple_commanders_mkcavgs.f90` (the hook carries the pass);
`src/main/resources/simple_refine2D_demand.f90` (slot terms, `refine2D_exchange_room`), `simple_resource_plan_tester.f90`;
this plan. 573 lines added, 224 removed in the ten source files.

**What was built.**
- The record (`cavg_contrib_layout(ncls, box_crop)`, beside the sums' owner): one slot per part, item 1, family 2;
  fields: part, classes, box and carry-over mode (four integers), sampling, centering offsets (2,ncls), even/odd
  populations (2,ncls), numerators (single complex) and CTF² sums (single real) of shape (fdim(box), box, ncls, 2) as
  the averager holds them. A slot of 500 classes at box 128 is 99.8 MB (the identity runs), of 200 classes at box 120
  35.1 MB (TRPV1).
- The writer (`cavg_sums%publish`, in place of `write` in `cavger_write_contribution`): the matcher and the make_cavgs
  worker call the same `cavger_write_contribution(l_frac, exch)`, the exchange `resident_job_exchange()` (the JOB's
  shared memory, else files under today's names `cavg_contrib_part<n>.bin`). Every array goes in through a pointer
  remapped to its shape, no temporary. A part without particles publishes its zero sums, as before.
- The reader (`cavg_sums%add_contributions`, in place of the read, `matches`, `accumulate` loop in
  `cavger_assemble_sums_from_parts`): per part in ascending order it checks every field's length, the part, classes,
  box and sampling (as `matches` did), takes the mode and offsets of part 1, stops where a part's mode differs, reports
  offsets beyond 1e-3 pixel (one warning, part 1's applied), and adds numerators, CTF² sums and populations into the
  zeroed total: the same additions as `accumulate`, word for word. `cavg_state.bin` and its codec are unchanged.
- The pass. Whoever dispatches the producers owns it: `begin_contributions` before dispatch (on files it deletes the
  names and temporaries, as the iteration's cleanup did), `exchange=` to the schedule, `seal` after it, the assembly reads
  it, `finish_pass` after (on files it deletes the files, as the reduction did). refine2D: only with
  `restore_cavgs=yes`; the carrier is chosen after the admission as in 3D (`begin_iteration_cavgs`), with the same
  log line. make_cavgs: always files (decision 5); its pass reaches `cavgassemble` through the hook, which now calls
  `run_cavgassemble` directly instead of the commander (a commander cannot carry the pass).
  `cavgassemble_exec(..., exchange)`; without one (the standalone private program) it reads files by name.
- Resources. `class-sum contribution slot` for a part (its private slot on files, its slot in the backing on shared
  memory) and the master (one slot read at a time), with restoration only; `refine2D_exchange_room` as in 3D (under a
  given `nparts` its lanes charged the GPU route's host terms, which hold the CPU route's). `admit_lanes` split into
  admission and `fill_planned_lanes`, so that the lanes' shares follow the held exchange.
- Timers. `CAVGASSEMBLE_SUMS`: 'I/O, sum and blend' split into 'parts read and sum' and 'carry-over blend', with the
  carrier in its context. `REFINE2D_BENCH_PART<n>`: 'class sums from the GPU' (the fetch, inside 'class averaging'),
  'class-sum conversion' and 'class-sum publication' (new; the base did not time its write).
- Deleted (compiler probe, `scripts/probe_entity_users.py`, two runs, backups `scratch/probe_p3`): `cavg_sums%accumulate`,
  `get_offsets`, `get_l_frac`, `get_part` had no user outside the module and its tester after the change (run 2, the
  tester accepted, built clean); deleted with the tester's contribution file round trip, the pad test now sums through
  `set_sums`.

**Decisions and deviations.**
- Decision 4: repeated = `maxits > 1`. The stream pool runs `refine2D` one iteration a round: files.
- Decision 9: a backing the pool holds at the pass's size stays the carrier (solve2D's stages reuse it: 30 passes of
  the s2d case on one backing).
- Section 5.2, "carry the file context through the offline assembly hook": done by the hook's interface (`cline, nthr,
  exch`); the hook no longer goes through `commander_cavgassemble`, which stays as the private program `cavgassemble`.
  That program, run alone, reads the files without a pass and so leaves them (the base deleted them); the next files
  pass deletes them before dispatch. No workflow runs it any more.
- A file publication refuses an existing name (the exchange's rule since Phase 1), where the codec replaced it; every
  master deletes the names before dispatch. A late writer of a killed round is not detected on files (decision 10).
- The worker holds the averager's sums, the converted contribution and the slot at the end of its pass: one copy of the
  sums more than the base (0.10 GB at 500 classes of box 128), measured and charged (below). Publishing from the
  averager's arrays would remove the conversion copy but needs a second entry beside the object's `publish`: a
  proposal, not done.
- Section 5.2, "keep the warning above 1.e-3": one warning per assembly, where the base warned once per differing part.
- Crop change: solve2D keeps one cropped box on both data sets here (strept2D 128/88, TRPV1 256/120); the 2D crop
  change is the stream pool's upsample (`cavger_pad_carried_sums`, the unchanged codec), covered by the pad test and the
  stream tests. A continuation at another `box_crop` was tried and refused by the base itself ("Incompatible cavgs
  dimensions", its references at the old box), so it is not an identity case; a pass whose layout changes between runs
  is r2dp (0.20 GB, then 0.30 GB).

**Independent review** (an agent reading the Phase 3 diff, `scratch/keep/p3_review.diff`): no correctness defect; the
two behaviour changes above (the standalone `cavgassemble` leaves files; a file publication refuses an existing name),
both kept and recorded.

**Tests.**
- `unit_reconstruction suite=class_average_carry_over` 67 assertions (base 38): `test_contribution_exchange`, four parts
  (the second empty) on files and on a shared backing, published in reverse order through the exchange a JOB names
  (`adopt`): added in part order they equal the parts' sums word for word, populations summed, part 1's offsets and
  mode; offsets within 1e-3 not reported, beyond it reported; no file left (42 assertions). `test_owner_blend_split`
  reduces through the exchange on files. The contribution file round trip (6) went with the deleted bindings.
- `unit_parallel suite=resource_plan`: the slot term of a 300-class, box-120 part lies between the hand-counted sums
  and fields and a few kB above (52.7 MB + 4.8 kB), the master's equals it, neither has one without restoration.
- Planted faults (copy `scratch/keep/variants/mut_p3/`, `mut_p3.patch`, edit `variants/edits/mut_p3.py`; one build, the
  fault chosen by `px_fault.txt` in the run's directory; logs `scratch/logs/mut_p3_*.log`):

| Planted | Where | Fails |
| --- | --- | --- |
| parts added last to first | owner | "the sums in part order, word for word" and "part 1's offsets", files and shared (8) |
| populations not added | owner | "the populations summed" (4) |
| the last part's offsets kept | owner | "part 1's offsets" (4) |
| a disagreement never reported | owner | "offsets beyond the agreement reported, within it not" (2) |
| part 2 publishes as part 3 | worker, r2d | the owner stops: "class-sum contribution of part 2 does not match the run geometry" |
| part 2's box 2 larger | worker, r2d | the same |
| part 2's sampling 1 % larger | worker, r2d | the same |
| part 2's populations empty | worker, r2d | "class-sum contribution of part 2 is incomplete" |
| part 2's mode flipped | worker, r2d | "workers disagree on the class carry-over mode" |
| part 2's offsets 0.01 px off | worker, r2d | three warnings (one per iteration), the run completes, 28 of 28 files = A1 (part 1's offsets applied) |

The owner's faults first ran clean because a suite runs in its own directory `SIMPLE_TEST_<suite>_<date>`; the switch is
placed there too (`mutants_p3_owner.sh`).

**Identity** (`mlx=no nthr=1`, one OpenMP thread, `SIMPLE_SEED=20261221`, each case at its fixed path, the frozen
comparator and exclusions; reports `scratch/id/<case>/cmp_*.txt`, logs `scratch/logs/id_P3*.log`; B is
`scratch/keep/variants/armB3` (the run's tree, both carrier choices forced to files, `armB3.patch`), C is `repo/build`):

| Case | What it covers | B (files) | C (as it selects) |
| --- | --- | --- | --- |
| r2d | refine2D, 3 iterations, 2 parts | 28/28 = A1 | 28/28 = A1, shared memory each iteration |
| mkc | make_cavgs, 2 parts (files by decision 5) | 6/6 = A1 | 6/6 = A1 |
| r2df | `update_frac=0.5`: carried sums blended | 28/28 | 28/28, shared |
| r2dn | `restore_cavgs=no`, one iteration (the sieve's use): no pass | 11/11 | 11/11 |
| r2de | 8 parts, 7 particles sampled each iteration: parts without particles | 23/23 | 23/23, shared |
| r2dp | 2 iterations on 2 parts, then iterations 3 to 5 on 3 parts from the carried set | 38/38 | 38/38, shared |
| r2dg | the carried set removed before the continuation: a forced full update | 33/33 | 33/33, shared |
| s2d | solve2D `ncls=20`, 2 parts, six stages | 164/165 | 164/165, shared on all 30 passes |

A1 of r2d and mkc is Phase 0's; the others' A1 was made here once, by the base on the same command
(`scratch/id/<case>/A1`). s2d's one other file is `metadata.json`, which differs from A1 only in its timestamps, pid and
creation time (`scratch/id/s2d/metadata_A1_P3{B,C}.diff`); no Phase 0 case wrote it, so the frozen exclusions do not
name it. No contribution file or temporary is left in any run.
Zero contribution files on shared passes: r2d under `strace -f -e trace=%file`: C made no call on a contribution name
of 6890 traced; B 144 (6 renames and 6 deletions for 2 parts in 3 iterations, the rest the deletions' probes before
dispatch and after the assembly) (`scratch/id/r2d/P3{C,B}s.strace`).

**Memory against the planner's charge** — the parts' RESOURCES records (the largest interval peak beside that record's
charged estimate; `scratch/keep/tools/resources_peaks.py`). The slot term is the new demand term, charged on both
carriers; the 2D master writes no RESOURCES record:

| Run | Role | A (base) measured / charged | B (files) | C (shared memory) | Slot term |
| --- | --- | --- | --- | --- | --- |
| TRPV1 solve2D, GPU, 4 parts | part | 1.825 / 2.038 GB | 1.817 / 2.061 | 1.828 / 2.013 | 0.035 GB |
| r2d, CPU, 2 parts, 500 classes at box 128 | part | 0.836 / 0.604 | 0.936 / 0.713 | 0.935 / 0.721 | 0.100 GB |

- At TRPV1's size every part is within its charge on all arms (ratio 0.88 to 0.91).
- On r2d the base's part already peaks 38 % above its charge (`matcher context and class sums` and the batch
  under-count this CPU pass of 500 classes; not this phase's). The slot adds 0.10 GB to the peak on both carriers (the
  worker's peak is at its publication: the averager's sums, the converted contribution and the slot) and the same to the
  charge, so the gap does not grow (0.232 GB in A, 0.223 in B, 0.214 in C).

**Suites** (on `repo/build`, logs `scratch/suites/P3C/`): `unit_reconstruction` 3143 assertions (Phase 2's 3114, 42 new, 13
gone with the contribution file round trip and the owner test's file reads), `unit_pftc_align2D3D` 9781 (= base), `unit_parallel` 1634 (4 new), `unit_ipc` 387,
`simulated_workflow suite=6vxx` 49 PASS 0 FAIL in 1587 s (base 49, 1821 s); the stream tests that reach the 2D
assembly once: `stream_chains` PASS in 616 s (its pool ran 25 one-iteration rounds through files passes, "repeated no"),
`mini_stream suite=6vxx` PASS, `particle_sieving_2_mini` PASS (restoration off); `forked_process` in the foreground 5
groups, 409 assertions, 45 s, no process or `/dev/shm` entry left. Release and Debug builds with their fast gates on the
final tree: `recompile.sh --with-tests` 15 of 15 and `check_tree` passed on both (`scratch/logs/p3_recompile3.log`,
`p3_build_debug.log`).

**GPU and timed workloads** (alone, `scratch/keep/tools/gpu_timed3.sh`, log `scratch/logs/gpu_timed3.log`, runs
`scratch/gpu3/`). `test=gpu_route mlx=yes` on C passes (230 s). TRPV1 solve2D `ncls=200 mskdiam=175 nparts=0 mlx=yes`,
Phase 0's command, in the order A1 B1 C1 C2 A2, the one-minute load at each start 0.93 to 1.95; every run chose the
same layout (4 lanes x 6, GPU, 4 parts, every iteration; 30 refine2D passes and the final class averages):

| Arm | Walls | Median | Against A | Master: read and sum + carry blend | Slowest part's publication | Exchange |
| --- | --- | --- | --- | --- | --- | --- |
| A (base) | 345.2, 338.7 s | 342.0 s | noise 1.90 % | 'I/O, sum and blend' 2.24 / 2.14 s | not timed by the base | |
| B (files) | 341.5 s | | −0.1 % | 1.21 + 0.41 s | 0.44 s | 30 passes on files, 0.14 GB each |
| C (shared memory) | 340.7, 340.9 s | 340.8 s | −0.3 % | 0.53 + 0.55 / 0.53 + 0.50 s | 0.35 / 0.35 s | 30 passes in shared memory |

- Hand-off timers summed over a run (`scratch/keep/tools/handoff_bench.py`, `scratch/logs/handoff_bench_gpu3.txt`): the
  master's assembly ('CAVGASSEMBLE_SUMS' total, restoration included) 3.01 / 3.08 s in A, 2.49 s in B, 1.86 / 1.83 s
  in C. The exposed hand-off proxy (the slowest part's publication per iteration and the master's read and sum) is
  0.88 s in C and 1.65 s in B; A's write was not timed and its 2.19 s median includes the blend and the deletions.
  The parts' conversion (0.30 s, slowest part) and fetch from the GPU (0.62 s) are the same on every arm.
- Phase 0's A runs of the same command: 343.7 and 341.3 s. No timing is worse than the base's (R7 not applied).
- nvidia-smi peaks 7.0 to 7.1 GB on every arm.
- Exit items: planted faults detected (the table above), bytes match (identity), memory gate and storage criteria
  (above), GPU `test=gpu_route mlx=yes`, the timed workloads (this table).

**Left for later phases and the report.** The policies (`solve2D_policy.md`, `resources_policy.md`) as built, in
Phase 6. The base's 2D part demand below its measured peak (ratio 1.38 on r2d before this change). The conversion copy
at the worker (above). The standalone `cavgassemble` program, which no workflow runs.

### Phase 4 — FLEX parts (2026-12-25, dell)

**Outcome.** Done. A FLEX worker's part of each E-step round goes through the exchange: shared memory for the rounds of
a fit that repeats them (the paired probe iterations) on resident lanes, files elsewhere (the one-iteration joint fit,
script queues, a cached embedding has no round). Both carriers give the base's bytes on every identity case, including
`flex_pca_blobs`, whose truth scores are therefore the base's. On the GPU the master's fold takes a third to a half of
its time and both FLEX workloads stay within the base's noise. Paths below are relative to ROOT,
`/data2/agent_runs_home/part_exchange`.

**File-table rows (R3).** None added.

**Files changed.** `src/main/flex/fit/simple_flex_pca_fit_types.f90` (the part's slot: `add_probe_fit_fields`, and on
`flex_probe_part` the fields, publication and fold of a fit; the old reader's size term deleted),
`simple_flex_probe_fit.f90` and `simple_flex_probe_fit_engine.f90` (the round lays out, folds and ends its pass; the
worker publishes; the file codec deleted), `simple_flex_probe_fit_tester.f90`; `src/main/flex/run/simple_flex_pca_rounds.f90`
(the round's exchange, the parts' slice ends and rows, the layouts of a round);
`src/main/strategies/parallelization/simple_flex_pca_strategy.f90` (the pass of each round, the room of a given
layout, the worker's JOB exchange); `src/main/resources/simple_flex_demand.f90` (slot terms, the given layout's lanes),
`simple_resource_plan_tester.f90`; this plan. 682 lines added, 458 removed in the eight source files.

**What was built.**
- The record (`add_probe_fit_fields`, beside `flex_probe_part`, family 4): one slot per part, item 1, holding its one
  or two fits in fit order, fit f's fields at 16(f−1) plus: the identity (iteration, fit, rank K, valid rows, rows R,
  mixture size M, the shapes of the packed kernels and right-hand sides), the rows' particle ids, Gamma (K, double),
  the likelihood (double), with a mixture its four statistics (M, K·M, K·K·M, K·K, double), with warm-up the rows'
  latents (R·K, double), the even and odd packed kernels (pairs·P, single) and right-hand sides (K·P, single complex).
  A part is one file, published by one rename, as before (decision 10).
- The writer (`publish_probe_part`, in place of the codec's write in `publish_worker_part`): the worker borrows its
  fits' sums (`probe_part_borrow`, as before), lays out its slot at its own rows, copies every array in through a pointer
  remapped to its shape and publishes through `rounds%exch`, its JOB's exchange (`resident_job_exchange()`: shared memory
  where its master chose it, else files under today's names `flex_pca_probe_part<NN>.bin`, in the node-local part
  directory where `cache_dir` puts it).
- The reader (`fold_probe_parts` with `flex_probe_part%add_fit`, one routine for the paired and the single fits, in
  place of `paired_reduce_parts`, `reduce_probe_parts` and the codec): per part in ascending order, one part's slot open
  at a time, per fit in fit order it checks the identity (iteration and fit, rank, mixture size, kernel shapes), the
  rows against the next rows of the fit's order and every field's length, then adds the valid count, Gamma, likelihood,
  mixture statistics and the packed sums (the same two OpenMP workshares) and copies the warm-up rows into place; every
  fit's rows complete at the end. The same additions as before, word for word. A missing, extra or misshapen optional
  block (mixture, warm-up) is a layout the exchange refuses.
- The round. `dispatch_round` borrows the master's fits into parts, lays out every part's slot at that part's rows of
  each fit (`probe_part_layouts`; a part's rows of a fit are the fit's ascending particles up to its slice's last,
  `rounds%part_rows`), runs the round with the layouts (`run_stage`), folds, ends the pass (`finish_pass`: on files the
  files go) and restores the fits. The strategy's `master_run_stage` admits the lanes (planned layouts), chooses the
  carrier (`begin_round_parts`, the rule of 3D and 2D: resident lanes, a repeated fit `maxits > 1`, the room; or the
  backing the pool holds at the size), begins the pass, schedules with `exchange=` and seals. Embedding rounds pass no
  layouts and publish nothing through it. The master's pass object is the strategy's (allocated at initialisation,
  killed at cleanup); a worker's is its JOB's.
- Resources. A worker's `write` interval charges its part's slot (a private one on files) and the planner now
  considers that interval; the master's `fold` interval charges one part's slot (the fit's rows, so a bound) instead of
  the codec's read buffers. A given `nparts` layout on resident lanes takes its room from a plan of the given lanes
  (`plan_flex(..., nlanes=)`, on the survey without the GPU probe, its lanes sized on the host's route); a planned layout
  from its plan after the admission, which is split from `fill_round_lanes` as in 3D and 2D.
- Timers. A worker's `write worker part` is split into `pack worker part` and `publish worker part`; the master's
  `dispatch and wait` (the seal inside it) and `reduce worker parts` (validation and fold) as before; the joint round has
  its own records (`stage : joint`).

**Decisions and deviations.**
- Section 5.3, "publish one item per fit per part": one item per part holding its fits, so that a part stays one file
  published by one rename (section 4, decision 10); the slot is the exchange's unit of publication.
- Decision 4: repeated = the round's fit budget above one iteration. The paired probe iterations (4 by default) are
  repeated; the joint fit's single iteration is not, and runs on files (a fresh mapping would cost about a file pass).
- Decision 6: a given layout's room from a plan of its lanes. The resources skill says a given `nparts` lets the plan
  decide nothing; this decision reads it, as 3D's and 2D's do (proposed for the skill in the report, R9).
- The ascending selection the fold always relied on (the parts' rows concatenated equal the fit's ascending rows) is
  now checked when the slices are made, only when fitting: slices in particle-id order.
- A selected single fit (`pcafit`) has no production route (only testers set it); the production single fit is the
  joint pass, which every run makes. A changing rank was not met on these data (`neigs=20` keeps 20); the layout is
  rebuilt every round from the fits' current shapes.

**Independent review** (an agent reading `scratch/keep/p4_review.diff`): no defect in the fold or the publication.
Fixed from it: the ascending check (above), the family number (3 was 3D's), the given layout's survey (it had probed
the GPU). Recorded: a backing the pool holds from an earlier pass is reused whatever the room, and a planned layout
then holds it in `hold_exchange`, which stops the run where a later admission of more lanes left less room than the
backing; the same in 3D and 2D, so it goes to Phase 6 (proposal: account a held backing in the admission). The slot is
charged on both carriers (conservative, as in 3D and 2D).

**Tests.**
- `unit_heterogeneity suite=flex_probe_fit` 133 assertions (base 127): `test_probe_part_exchange`, a paired round of
  two parts, published in reverse order through the exchange a JOB names (`adopt`), fit A with a mixture and warm-up
  rows and fit B without, on files and on a shared backing: folded in part order the master's sums are the parts' sums
  word for word, the warm-up rows in place, valid counts and likelihoods added, every row covered, no part left (7
  assertions; the codec's round trip, 1, went with the codec).
- `unit_parallel suite=resource_plan` 684 (Phase 3's 682): at both recorded crops, a worker's `write` interval charges
  its part's slot of both fits and the master's `fold` one part's slot at the global rows, each equal to the slot
  counted by hand (header and table of 26 fields, each field rounded up to 64 bytes); the latter replaces the
  reader-buffer assertion.
- Planted faults (copy `scratch/keep/variants/mut_p4/`, `mut_p4.patch`, edit `variants/edits/mut_p4.py`; the fault
  chosen by `px_fault.txt`; logs `scratch/logs/mut_p4_*.log`):

| Planted | Where | Fails |
| --- | --- | --- |
| warm-up rows not copied | master | "the paired sums in part order, word for word", files and shared (2) |
| mixture statistics not added | master | the same (2) |
| likelihood not added | master | the same (2) |
| part 2's fits name each other | worker, flexS | the master stops: "wrong probe iteration or fit" |
| part 2's rows reversed | worker, flexS | "probe part out of selection order" |
| part 2's rows one short | worker, flexS | "probe part rows incomplete" |
| part 2's kernel shape one larger | worker, flexS | "probe part kernel shape mismatch (part from another lattice, band or rank)" |
| part 2's even kernels one short | worker, flexS | "probe part sums incomplete" |
| part 2's fits in each other's fields | worker, flexS | the worker's slot is refused on shared memory ("field 2 is not of the layout"), the round fails |

**Identity** (`mlx=no nthr=1`, one OpenMP thread, `SIMPLE_SEED=20261221`, each case at its fixed path, the frozen
comparator and exclusions; reports `scratch/id/<case>/cmp_*.txt`, logs `scratch/logs/id_P4*.log`; B is
`scratch/keep/variants/armB4` (the run's final tree, the three carrier choices forced to files, `armB4.patch`), C is
`repo/build`; all on the aligned streptavidin project, four parts, but blobs):

| Case | What it covers | B (files) | C (as it selects) |
| --- | --- | --- | --- |
| flexS | paired probe fit (4 rounds, mixture warm-up then active), merge, joint fit (1 round), unequal shards | 110/110 = A1 | 110/110 = A1; paired rounds in shared memory (0.14 GB), joint round on files |
| blobs | `test=flex_pca_blobs nthr=1 mlx=no`: its metrics with the truth scores | 1/1 | 1/1 |
| flexK | `cache_dir=`: the plane cache and, on files, the parts in node-local scratch | 110/110 | 110/110; nothing left in the cache |
| flexE | `infile=`: a cached embedding, no fit round | 31/31 | 31/31 |
| flexR | `neigs=20` (passes of 0.46 GB) | 170/170 | 170/170 |
| flexW | fixed parts in waves: four parts on two lanes (`ncunits=2`) | 110/110 | 110/110, shared memory |
| flexP | `nparts=0`, the plan's teams (4 lanes x 6, CPU) | | the plan holds the 0.1 GB exchange on the paired rounds; 104 of 110 files = A1, the other 6 (probe states, coordinates, embedding) differ in the last digits, as two runs of the base differ from each other in the same six (multi-threaded); labels and eigenvalue tables = A1 |

A1 of flexS and blobs is Phase 0's; the others' A1 was made here once, by the base on the same command
(`scratch/keep/id/<case>/A1`). B ran before the review's fixes; the final B repeats flexS (110/110 = A1).
Zero part files on shared rounds: flexS under `strace -f -e trace=%file`: C 96 calls on probe part names, all of the
joint round (one files round of four parts: 4 renames, 4 deletions), B 480 (five such rounds)
(`scratch/id/flexS/P4{C,B}s.strace`).

**Memory against the planner's charge** — FLEX's RESOURCES records by role and interval (the largest interval peak
beside that record's charge, `scratch/keep/tools/flex_peaks.py`); the slot term is new and charged on both carriers:

| Run | Role, interval | A measured / charged | B | C | Slot term |
| --- | --- | --- | --- | --- | --- |
| flexS (CPU, 4 parts) | worker, write | 0.839 / 0.922 GB | 0.875 / 0.966 | 0.876 / 0.960 | 0.035 GB |
| flexS | master, fold | 2.488 / 3.104 | 2.506 / 3.110 | 2.652 / 3.281 | |
| FLEX streptavidin (GPU) | worker, write | 1.377 / 1.700 | 1.425 / 1.741 | 1.425 / 1.724 | 0.035 |
| FLEX TRPV1 (GPU) | worker, E-step (`worker`) | 2.358 / 1.853 | | 2.305 / 1.801 | |
| FLEX TRPV1 | worker, write | 2.114 / 1.853 | | 2.306 / 2.071 | 0.245 |
| FLEX TRPV1 | master, fold | 3.093 / 3.765 | | 4.071 / 4.950 | |

- A worker's publication peak grows by its slot on both carriers, and so does its charge.
- On shared memory the master's fold maps the parts' slots (0.98 GB at TRPV1), which its RSS counts; its charge holds it.
- The base's GPU worker at TRPV1 already peaks 27 % above its E-step charge (not this phase's); every other role is
  within its charge on every arm.

**Suites** (on `repo/build`'s final tree, logs `scratch/suites/P4Cf/`): `unit_heterogeneity` 329, `lib_heterogeneity`
73 (= base), `unit_parallel` 1636, `unit_ipc` 387, `flex_pca_blobs nthr=4` (CPU) 182 PASS 0 FAIL in 177 s (= base 182;
truth label accuracy 0.998 shared and distributed, as the base), `forked_process` in the foreground 5 groups, 409
assertions, 45 s, no process or `/dev/shm` entry left. Release and Debug builds with their fast gates on the final tree:
`recompile.sh --with-tests` 15 of 15 and `check_tree` passed on both (`scratch/logs/p4_recompile2.log`,
`p4_build_debug.log`).

**GPU and timed workloads** (alone, `scratch/keep/tools/gpu_timed4.sh` and `gpu_timed4b.sh`, logs
`scratch/logs/gpu_timed4*.log`, runs `scratch/gpu4/`). `test=gpu_route mlx=yes` on C passes (231 s);
`test=flex_pca_blobs nthr=4 mlx=yes` on C: 184 PASS (= base), truth label accuracy 0.998 shared and distributed, the
base's routes (GPU workers and master solves). The timed commands are Phase 0's (`prg=flex_pca mode=single nparts=4
mlx=yes`), the one-minute load at each start 1.45 to 1.95; every run kept the layout (4 lanes x 6, GPU):

| Workload | Arm | Walls | Master fold | Slowest part's write (pack + publish) | Exchange |
| --- | --- | --- | --- | --- | --- |
| FLEX streptavidin | A | 20.95, 20.98 s (Phase 0 21.7, 20.5; noise 5.36 %) | 0.209 / 0.204 s | 0.045 / 0.046 s | |
| | B | 21.10 s (+0.6 %) | 0.198 | 0.076 | 4 rounds on files, 0.14 GB each; joint on files |
| | C | 21.08, 20.27 s (median −1.4 %) | 0.099 / 0.088 | 0.068 / 0.071 | 4 rounds in shared memory; joint on files |
| FLEX TRPV1 | A | 189.14, 189.49 s (Phase 0 187.3, 189.5; noise 1.15 %) | 1.566 / 1.411 | 0.338 / 0.325 | |
| | C | 192.24, 188.16 s (median +0.5 %) | 0.543 / 0.523 | 0.472 / 0.483 | 4 rounds in shared memory (0.98 GB); joint on files |

- The exposed hand-off proxy (the slowest part's write per round and the master's fold) falls by 35 % on
  streptavidin (A 0.25, C 0.16 s) and 44 % on TRPV1 (A 1.82, C 1.02 s); the worker's packing into its slot costs more
  than the codec's write from its arrays (one more copy), the master's fold of mapped slots much less.
- TRPV1's first C run was 1.6 % slower than A (R7, diagnosed): its fit was faster (paired iterations 38.1 against
  38.9 s, fold 0.54 against 1.57 s, the fit's total 46.2 against 46.5 s), the excess lay in phases the exchange does
  not touch (readouts +0.7 s, deconvolution +0.7 s, state map delivery +1.6 s; `FLEX_PCA_BENCH`). A second pair, C2
  then A2, was added and is reported with the first: C2 188.16 s, A2 189.49 s.
- Outputs on the GPU: streptavidin's A1, A2, B1 and C2 are byte for byte the same (eigenvalues, labels, weights,
  contrast, FSC); C1 differs only in responsibilities and eigenvalues at about 3e-8, every label the same. TRPV1 on the
  GPU is not reproducible on the base (A1 and A2 differ): all four runs assign all 35,504 particles alike, the merged
  eigenvalues of A2, C1 and C2 are equal and A1's 2.4e-7 off. The basis volumes of the timed runs were removed with
  their bulky outputs, so basis cosines were not computed on the GPU (on the CPU the volumes are the base's bytes).
- nvidia-smi peaks 3.7 to 4.9 GB (streptavidin), 5.6 to 5.9 GB (TRPV1).
- Exit items: planted faults detected (the table above), bytes match (identity), memory gate and storage criteria
  (above), GPU `test=gpu_route mlx=yes` and `test=flex_pca_blobs nthr=4 mlx=yes`, the timed workloads (this table).

**Left for later phases and the report.** The policy (`mlx_flex_policy.md`, `resources_policy.md`) as built, in
Phase 6. The held-backing stop (above), in Phase 6 for all three families. The resources skill's rule on a given
`nparts` (report).

### Phase 5 — 3D model reads (2026-12-25 to 26, dell)

**Outcome.** Done, measurement only. On the dell's local storage the 3D reference model costs a bgal solve3D run
about 3.8 s of 333 s (1.1 %): the master's writes 2.4 s, the parts' exposed reads 1.4 s, the latter memory-speed
copies out of the page cache. No transport change is recommended for local storage (below). Paths below are
relative to ROOT, `/data2/agent_runs_home/part_exchange`.

**Files changed.** This plan only. The repository's timers were not extended: the master's model writes are in its
bench records already, and the parts' reads were timed in an instrumented scratch copy (`scratch/keep/variants/model_t/`,
its patch `model_t.patch` and edit `model_timers.py` kept beside it, the trees removed), never in the diff. The file-table
rows of this phase (`simple_strategy3D_matcher*.f90`, `simple_matcher_refvol_utils.f90`) were not needed.

**What is read and written.** At every refine3D iteration of a distributed run the master writes the reprojection
model, the polar references of both halves (`refine3D_reproj_model_fname`), and, where a pass needs them, the
prepared Cartesian reference volumes of both halves (`refine3D_cart_refvols_fname`); every part reads them at the
start of its pass: the polar model in `read_reprojection_model` (`read_ref_pfts` of each half), the Cartesian
volumes in `read_cart_refvols_view` (continuous view refinement) or `read_cart_refvols` (Cartesian passes,
`rt_cart_refs`). Those reads lie inside the matcher's "reference preparation" interval, which also holds the polar
calculator's allocation, the sigma2 setup and the GPU pass's start-up.

**Method.**
- The master's writes: its `REFINE3D_STRATEGY_BENCH` records ('refine3D model polar write', 'refine3D model
  Cartesian write'), summed over the run (`scratch/keep/tools/model_io_bench.py`).
- The parts' reads: the copy times the polar read (both halves, the diagnostic halves where read) and the Cartesian
  view read, and records the files' bytes, one line a pass in `MODEL_READ_PART<p>.txt`; the slowest part of each pass
  is the exposed read (the parts start together and read before they search), summed over the run.
- Workloads, alone on the machine as section 7 requires (`scratch/keep/tools/gpu_timed5.sh`, runs `scratch/gpu5/`):
  bgal solve3D one state on the GPU (Phase 0's timed command, `nparts=0 mlx=yes`), and r3d1's command (refine3D, three
  iterations, two parts, one thread, CPU). Local storage, the page cache as the run leaves it (the master has just
  written the files; caches are not flushed).

**Measurements** (logs `scratch/logs/gpu_timed5*.log`; summaries by `model_io_bench.py`; the base's own records of the
writes and the reference preparation agree: Phase 2's A1 1.54 s polar, 0.76 s Cartesian, 9.09 s preparation):

| Run | Wall | Master: polar write | Master: Cartesian write | Parts: reference preparation (slowest a pass, summed) | Parts: polar read (slowest, summed; all parts) | Parts: Cartesian read statements (slowest, summed) |
| --- | --- | --- | --- | --- | --- | --- |
| bgal solve3D, GPU, M1 | 332.9 s | 1.56 s | 0.77 s | 9.03 s | 1.26 s; 2.35 s | not timed in M1 |
| bgal solve3D, GPU, M2 | 332.8 s | 1.61 s | 0.81 s | 9.49 s | 1.32 s; 2.52 s | 0.11 s |
| r3d1, CPU, 2 parts, 3 iterations | 652.3 s | 0.55 s | 0 | 4.09 s | 0.56 s; 0.98 s | (no Cartesian references) |

- Bytes, bgal: 72 distributed passes (iterations 21 to 92; the stage-1 starts run whole on lanes and read nothing
  from files), 1 to 4 parts a pass; the polar model of both halves is 21 to 287 MB (the stage's band and box), written
  once a pass (6.69 GB a run) and read by every part (12.2 GB a run, at a median 4.9 GB/s); the Cartesian volumes of
  both halves, 22 to 34 MB, are read in the 25 part passes of the continuous view refinement (0.69 GB read, 0.50 GB
  written for those passes).
  r3d1: 0.77 GB of polar model a part a pass (4.65 GB read in all).
- Exposed: the master writes before it dispatches, so its writes (2.4 s a bgal run) lie on the run's path; the parts
  read at the start of their pass, side by side, so the slowest part's read is exposed (1.3 s polar, 0.11 s
  Cartesian a run). The reads are 15 % of the dell's reference preparation interval (9.0 to 9.5 s; the M5's 7.6 s).
- The continuous view's Cartesian call is 3.5 to 3.8 s a run (slowest part, summed), but its read statements are
  0.11 s of it: the rest is the per-pass padding and transform of every reference volume and the view calculator's set-up,
  compute and not I/O.
- No refine3D pass of these runs is Cartesian (`l_cart_refine`): `rt_cart_refs` is 0 throughout.

**Recommendation.**
- Local storage (this machine): no model transport. A shared copy of the model would remove at most the parts'
  page-cache reads, which are memory copies already (each part still copies the references into its own calculator
  and the device): less than the 1.3 s of exposed polar reads in a 333 s run (0.4 %), and nothing of the master's
  2.4 s of writes.
- Loaded shared storage (the motivating case, decision 12's named system): the model's 6.7 GB written and 12.2 GB read a
  bgal run would then be exposed. Measure there first. If it is exposed, put the model files on node-local scratch, as
  FLEX's parts already go under `cache_dir`: no new transport, the same files and readers. Only where no local scratch
  exists would a read-only item that the master publishes into the pass's shared backing pay; the exchange's slots
  run from the parts to the master today, and that item would be the first in the other direction.
- Separately: the parts repeat the padding and transform of the Cartesian references every pass (3.5 to 3.8 s a
  run). Writing them transformed would trade that for files several times larger (the in-memory references of a part
  are 177 MB against 22 to 34 MB on disk): not recommended without its own measurement.

**Builds.** The sources are those of Phase 4's end (this phase changed only this plan and the index line): Release and
Debug with their fast gates again, `recompile.sh --with-tests` 15 of 15 and `check_tree` passed on both
(`scratch/logs/p5_recompile.log`, `p5_build_debug.log`).

**Exit.** Bytes, exposed times and a separate recommendation: above. No model transport was built or changed.

### Phase 6 — integration and close (2026-12-26, dell)

**Outcome.** Done. The three families take their carrier through one routine; the pool's reuse across the three
families is checked in a process test; the policies, two pages for people, the test help and the Fortran indexes
describe the exchange as built; the report is [part_exchange_report.md](part_exchange_report.md). Paths below are
relative to ROOT, `/data2/agent_runs_home/part_exchange`.

**File-table rows (R3).** Phase 6 was added to six rows before their files were edited: qsys (the families case in
`simple_qsys_resident_tester.f90`), resources (`choose_exchange_carrier`), the 3D, 2D and FLEX strategies (their
carrier calls), the FLEX fit and run rows (comments that named the retired codec; the prior file's version constant;
the artifacts' header), the tests row (the help of `forked_process`). New rows: `simple_flex_probe_fit_estep.f90` and
`simple_flex_pca_fit_driver.f90` (comments that named the retired codec), the importance-sampling policy (it described
the class-sum contribution files), `docs/guides/project_workflows.md` and
`docs/algorithms/heterogeneity_analysis/flex_pca.md` (the hand-over for users; the FLEX part files' format sentence).

**Files changed.** `src/main/resources/simple_resource_plan.f90` (`choose_exchange_carrier`);
`simple_refine3D_strategy.f90`, `simple_refine2D_strategy.f90`, `simple_flex_pca_strategy.f90` (one call each, their
copies and imports gone); `src/utils/qsys/simple_qsys_resident_tester.f90` (`case_px_families`); FLEX comments in
`simple_flex_probe_fit_estep.f90`, `simple_flex_pca_fit_driver.f90`, `simple_flex_probe_fit_update.f90`,
`simple_flex_probe_fit_engine.f90`, `simple_flex_pca_artifacts.f90`; `PROBE_PRIOR_VERSION` in `simple_flex_probe_fit.f90`
and its engine; the help of `forked_process` (`simple_test_ui_class.f90`); the policies (resources, layering,
reconstruct3D, refine3D, solve2D, importance sampling, FLEX, test environment); the two pages above; the Fortran
indexes (`scripts/tools/gen_fortran_indexes.pl --root src --out AI_notes/specification/fortran-indexes`; the code map,
`scripts/generate_codeoverview.pl` from `scripts/`, is ignored by git); the report; the notes index line.

**What was done.**
- One carrier choice. The eleven lines that chose the carrier, held it in the plan and logged it were copied in
  `begin_iteration_parts`, `begin_iteration_cavgs` and `begin_round_parts`; they are `choose_exchange_carrier(qenv,
  nbytes, room, l_repeated, backing, plan)` beside `exchange_in_memory`. Where a planned admission leaves no room for
  a backing the pool holds, the pass takes files (it stopped the run before: the finding of Phase 4's review); the
  pool keeps the backing until REST or a pass that holds it. Found while doing it and recorded in the report, not
  changed: a held backing's resident pages are outside the survey's headroom, so holding it again needs room twice.
- The pool alternating the families. `case_px_families` (forked_process, resident lanes) runs passes of families 3, 2,
  4, 3 and 2 at 4096, 6144, 2048, 4096 and 4096 elements a slot on one pool with two lanes; each pass shared, sealed,
  the sums right, no file, no lane mapping after its JOBs, the master's one mapping, the backing at exactly the pass's
  bytes (`exchange_bytes`); after REST no mapping and no lane. 16 assertions.
- Retired names. A sweep of the living files (`rg` outside the notes and the generated indexes) for the routines and
  constants Phases 2 to 4 deleted found comments in five FLEX files, the docs page's "format 14" sentence and
  `PROBE_PART_VERSION`, which after the codec's deletion versioned only the prior-round file (the base used it for
  both); renamed `PROBE_PRIOR_VERSION`, value unchanged, the compiler proving every user. The skills that still name
  the old paths are listed in the report (R9).

**Tests and evidence** (logs under `scratch/logs/` and `scratch/suites/P6*`).
- Planted fault: `mut_p6_reuse` (`scratch/keep/variants/mut_p6_reuse/`, patch and edit kept, the tree removed): the
  pool reuses any shared backing, whatever its size. `forked_process` fails 17 of the resident lanes' 334 checks: the
  families case 10 (the master stops; every pass and its backing's size; REST), the carriers case 7
  (`scratch/suites/P6M/forked_process.log`).
- Builds: Release `recompile.sh --with-tests` on the final tree, `check_tree` passed, fast gate 15 of 15
  (`p6_recompile4.log`); Debug the same (`p6_build_debug2.log`).
- Release, final tree: `forked_process` (foreground) 5 groups, 425 assertions (409 before: the families case 16),
  nothing left; `unit_parallel` 12 groups, 1636; `unit_ipc` 6, 387; `unit_reconstruction` 32, 3143;
  `lib_reconstruction suite=fractional_reconstruction` 1, 413; `unit_heterogeneity` 6, 329; `lib_heterogeneity` 4, 73;
  `unit_pftc_align2D3D` 22, 9781; `solve3D_addon` 52 PASS, 0 FAIL; `flex_pca_blobs nthr=4` 182 PASS (truth label
  accuracy 0.998 shared and distributed); `stream_chains` PASS (50 one-iteration refine2D passes on files, "repeated
  no"); `gpu_route mlx=yes` 18 groups, 3228; `flex_pca_blobs nthr=4 mlx=yes` 184 PASS (0.998); `simulated_workflow suite=6vxx` 49 PASS, 0 FAIL;
  `multistate_workflows suite=labels_lane_reset` 45 PASS, 0 FAIL (both halves of every product; lane growth 1.0 MiB).
- Debug: `forked_process` 5 groups, 425 (foreground, nothing left), `unit_parallel` 1636, `unit_ipc` 387.
- Identity (`scratch/keep/tools/id_once.sh`, Phase 0's frozen comparator): on the Phase 6 tree before the constant
  rename, the help text and a comment, all seven cases equal A1 (r3d1 40, r3d2 71, rec3d 18, r2d 28, mkc 6, flexS
  110, blobs 1; r3d1, r3d2 and r2d on shared memory every iteration, flexS four paired rounds shared and the joint
  round on files); on the final build rec3d, r2d, mkc, flexS and blobs again equal A1. No part file left.
- `scripts/check_tree.sh`, the docs site check (`check_docs_site.py`: 0 problems) and the formatter's `--check` on
  every touched Fortran file pass.

**Exit**, item by item:
- `./recompile.sh --with-tests`, the affected suites, the high-level cases and `scripts/check_tree.sh` on the integrated
  tree, Release and Debug: above, all pass.
- The pool's reuse rechecked by alternating the three families in a process test: `case_px_families`, shown to fail on
  a planted size-blind reuse.
- The owning policies, the test help and the generated indexes updated through their generators: above.
- Skill changes proposed, not made (R9): the report's section 9.
- One report with the three outcomes, the decisions, deviations, commands, comparisons, measured peaks, pending
  platforms and remaining risks, ending with Phase 7's hand-over (commands in order, fixtures, what each must show):
  [part_exchange_report.md](part_exchange_report.md), with `check_tree`, `git status --porcelain` and `git diff --stat`
  against the base in its section 12.
- No job of the run left running; the variant trees and the identity runs' directories removed, their patches and
  comparison reports kept.

### Review and hand-over (2026-12-26, the maintainer's tree on the M5)

**Outcome.** The run's diff is committed on top of `1debb7cd8`. Its base was `aba3dc8bb`; the three later
commits touch four of its source files and merged without a conflict. The review found no fault that changes a result.
Three corrections:
- *A requeued part.* `publish` on files refused an existing name, so a part a queue runs again stopped the run on the
  item its first attempt had finished. It replaces the file, as the codecs did.
- *The room.* `exchange_room` stayed on the headroom of the plan's start and grew when an admission dropped lanes. Every
  admission now records the room it leaves; a pass on files releases the pool's backing (`release_exchange`).
- *macOS.* The master's held bytes included the backing, which the headroom then paid for twice. `mincore` reports its
  pages. On both platforms the survey now counts the backing as reusable and `hold_exchange` charges it once.

**Checks.** The new assertions on the first two fail on a build without them. M5, Release, Pixi: gate 15 of 15;
`unit_parallel` 1645, `unit_ipc` 387, `forked_process` 407, `unit_project` 3520, `unit_reconstruction` 3143,
`unit_pftc_align2D3D` 9795, `unit_heterogeneity` 329, `gpu_route` 3229, `flex_pca_blobs nthr=4 mlx=yes`, all pass. dell,
Release, Pixi `cuda`: gate 15 of 15; the same suites but the polar one and the FLEX entry, `unit_parallel` 1656 and
`forked_process` 428, all pass.

**Runs on the M5** (`nparts=0 mlx=yes`, seed 1): streptavidin solve2D, 30 passes, all shared. bgal solve3D, 1500
particles a state, 110 to 114 s in three runs (the last on the final code) against 104 and 106 s on `1debb7cd8`; the final direct FSC is 0.143 at
3.75 A in the runs compared. Most of the difference is in stage 8, where the runs with the exchange took more iterations
at about the same time each (2.1 to 2.6 s). These are single runs, one of them beside a compilation, and no timing verdict.

**Seen on `1debb7cd8` too.** The planner gives bgal's last stages as many lanes as just fit the headroom, and the next
admissions often drop one (3 of 4 lanes in 7 of the 10 plan lines of stage 8 in one run), which costs a second wave.

**Not done.** Identity against the base on this tree, Debug builds of it, script queues, and Phase 7's timing.

### Follow-up review and parent comparison on macOS (2026-12-26)

The review of `999586704` found the following issues. The regression cases use the existing suites.

- At 87 GB, four admitted lanes of eleven, a 4 GB master and a 1.4 GB exchange were assigned
  87,218,181,812 bytes in total. Recompute charges and divide only the remaining room among the
  admitted lanes. The corrected shares are 20.4 GB each. Recompute unified device shares as well.
- A second state assembly started while the first still held the only admitted turn. Limit jobs in
  flight while retaining the original state owners through lane close. Test both admission and the
  explicit concurrency limit across successive rounds on the same two workers.
- A writer left open across two masters could publish into the second master's generation one.
  Check both run and generation against the directory and slot before committing lengths and status.
  Writers must still drain before the next pass reuses the payload.
- Both carriers accepted an apparently empty half with 20 contributors and no rows. Before carrying
  forward a state, check its identity and contributor count against the lengths. On files the scan
  reads only through the identity field and still checks the full file size.
- The intermittent invalid free in `test_layout` followed the temporary array of layouts with
  allocatable components. Named copies keep their ownership explicit. The original crash did not
  reproduce reliably. The revised `part_exchange` suite passed 100 consecutive runs of 200 checks.
  The descriptor and child fixtures now stop after a failed backing assertion. With shared
  memory deliberately denied, both reported the failure, the script case still ran and the
  suite exited 1. The unguarded fixtures had exited on SIGSEGV.

**Verification.** The stale writer, over-allocation, malformed contribution on each carrier and
overlapping jobs were reproduced on the unpatched build. The final Release build and install
passed `check_tree` and the 15 fast tests. The normal `forked_process` run passed all 407
assertions and `lib_reconstruction suite=fractional_reconstruction` passed all 413.
The Metal run of `gpu_route mlx=yes` passed all 3232 assertions.

**Numerical identity.** The patched tree and an isolated build of its direct parent `1debb7cd8`
used the same Pixi Release toolchain, separate fresh copies of each input at the same path,
`SIMPLE_SEED=20261221`, `nthr=1 mlx=no`, `OMP_NUM_THREADS=1` and `OMP_THREAD_LIMIT=1`.
Refinements used three iterations and two parts unless stated. The 120-particle start had box 48
and mask diameter 64. The 500-particle start had box 112 and mask diameter 180. The local
β-galactosidase stack had 5513 particles, box 256 and mask diameter 180. Refinement of this stack
used crop 64, with `pgrp=d2 nspace=128 lp=12` in 3D and 90 classes in 2D.

| Case | Matching outputs |
| --- | ---: |
| β-galactosidase, refine3D one and two states, native reconstruct3D, refine2D | 40 + 71 + 18 + 28 |
| 120 particles, refine3D, pose_cont, half update, four parts on two lanes, automatic plan with two CPUs | 40 + 42 + 40 + 40 + 40 |
| 120 particles, trailing half update and two further iterations from the saved chains | 77 |
| Two states, 120 particles with refine=cont and 500 with fresh labels at crop 48 and nspace=128 | 71 + 71 |
| 120 particles, reconstruct3D, make_cavgs, refine2D with ten classes | 18 + 6 + 28 |
| Ten classes, half update and two further iterations on three parts | 51 |
| 500 particles, four-part FLEX PCA, crop 48 on files and crop 32 with neigs=2 on shared paired rounds | 128 + 75 |

All 884 outputs matched across 18 cases. The comparison excluded benchmark and process logs and
completion markers outside the output directories. Of the compared files, 764 matched byte for
byte, including 337 MRC and 89 binary files. The only differences were timer fields and profile
blocks in 100 diagnostics and job timestamps in 20 projects. The comparison kept all other project
bytes, including the particle and class records. Logs recorded 47 shared passes, including all
four paired rounds of the smaller FLEX case. The joint round ran on files. No contribution files
remained. The 120-particle fresh two-state search emptied state two before a previous map existed
on both builds. That failed setup is excluded from the counts. The larger fresh searches completed
all three iterations on both builds.

Both builds also passed `test=flex_pca_blobs nthr=1`. The complete 182-row `metrics.tsv`
files matched byte for byte. This separate CPU test used an OpenMP thread limit of four.
The comparisons cover macOS Release. Linux, Debug and GPU numerical identity remain unverified here.

**Final admission review.** The node survey credits the aggregate footprint of waiting workers.
A reduced wave can leave some of those workers idle with their spectra and chains. The pre-fix
probe gave a four-lane wave 1.4 GB of room out of 87 GB even when an idle worker retained 1 GB
of that allowance. Both the exchange and lane-share assertions failed. Move FLEX's conservative
rule into `resource_plan%admit` for all three workflows. Withhold the aggregate credit once on
reduction, using the same survey that measured headroom. With 1 GB withheld, 0.4 GB remains.
This can admit fewer workers than an exact per-worker measurement. The full layout keeps its
credit. The refusal message uses the headroom tested for one lane.

The resource suite passed 716 assertions and the forked process suite passed 407. Four
`nparts=0` CPU comparisons against `1debb7cd8` covered refine2D (28 outputs), one-state
refine3D (40, repeated from the table), two-state refine3D (71) and FLEX PCA (75). Of
214 outputs, 185 matched byte for byte. Only timing in 25 diagnostics and timestamps in
four projects differed. The two-state run assembled on two lanes. Reduced admission was
exercised in the suites with controlled headroom and a held worker.

### Two halves opening their files at once (2026-12-26)

**Found.** A planned bgal solve3D on the M5 with the build of `999586704` stopped in a stage-1 start, iteration 16:
`part 1, item 1: rec_raw_state01_even_part1.bi is missing`, with the whole `.bin` on disk. `f9984f42b` left the code
at fault as it was. gfortran 15.3 keeps the length of a returned deferred-length string in static memory (`slen.*` in
the objects), so two threads at one call swap lengths, and the odd half's name is one character shorter. Two places:
`reduce_distributed_half_job` built the name without the lock it had before the exchange, and `inspect` converted it
before taking the slots' lock (the strings that Phase 2's review had kept and named). A third fault has the same
readers: a payload read outside the lock while the other half opens or closes a unit crashed libgfortran, beside
GCC's PR118935. Only passes on files are open to it, single-process runs among them; it stops a run.

**Fixed.** The name is built under `rec_raw_file_access` again. The callers of `inspect` hold `px_slot_files` for the
whole of it: name, lookup, open, read, close. The halves' reads now follow each other, their sums still run together.
Both halves opened, best of 25, before and after: 1.4 and 2.3 ms at 18 MB a half, 5.0 and 8.1 ms at 60 MB, 8.6 and
14.9 ms at 108 MB.

**Checks.** `test_readers_at_once` (`unit_parallel`, part exchange, 0.7 s in the fast gate) opens eight slots on eight
threads. It failed or crashed in 13 of 15 runs on the code of `f9984f42b`, in 1 of 15 with the reads locked and the
name not, in none of 15 with the fix. The name in `reduce_distributed_half_job` has no test of its own: a loop over
the name's function on two threads gave about 40 wrong names in a million, none in 4 million under a lock. M5, Release,
Pixi: gate 15 of 15; `unit_parallel` 1665, `unit_ipc` 387, `forked_process` 407, `unit_reconstruction` 3149,
`unit_heterogeneity` 329, `lib_reconstruction suite=fractional_reconstruction` 413, `gpu_route mlx=yes` 3232, all pass.
bgal solve3D completed twice planned and once with `nparts=1`, the direct FSC 0.143 at 3.75 A as before. Other programs
ran beside them, so their times say nothing.

**The raw artifacts' reader.** `add_raw_accum` and `add_raw_accum_weighted` (`simple_reconstructor`) read outside
`rec_raw_file_access`, as before the exchange; two halves meet there when a chain on disk is carried whole. Two
threads reading one small artifact each, 1.2 million opens a run: the old reader crashed in libgfortran in 3 of 4 runs
after 2 to 5 s, the locked one in none of 4 full runs. The lock now covers the header, each slice's reads and the
log line about a smaller crop; the sums stay outside it. `test_raw_readers_at_once` (`unit_reconstruction`) checks the
counts and sums of two readers in about half a second; at twice its length it caught the old reader in 3 of 12 runs,
so the long run is the proof, not the suite. On `a49e735ec`: gate 15 of 15, `unit_reconstruction` 3151, `unit_project`
3527, the other suites above but `unit_ipc` with the same counts, all pass; planned bgal solve3D completed at 3.75 A and
read chains from disk at its stage boundaries, one half after the other. No real run took the carried pass on two threads.

**Not done.** Linux, Debug, byte identity.
