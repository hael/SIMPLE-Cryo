# One exchange for the parts' sums

Status, 2026-12-25: planned, nothing built. Base: `8045eed41`; `origin/master` is one commit ahead of it (`e6e5bec46`,
stream shutdown, none of the files below). Supersedes: none. Depends on: the resident lanes (validated: yes, on master
since 2026-12-23). Starts after the maintainer's `solve3D` benchmark on the M5, and ends before or after it, never during.

## 1. Why

`solve3D`/`refine3D`, `refine2D` and `flex_pca` do the same thing at the end of every pass: each part writes a header and
a few arrays to a file, and the master checks the header, adds the arrays in part order and deletes the file. Each has a
codec of its own (`write_raw_accum`/`add_raw_accum`, `cavg_sums%write`/`read`, `write_probe_part_fit`/
`fold_probe_part_fit`), its own stale-file guard and its own error texts. On one machine the bytes also pass through the
file system although both processes share the memory.

What it costs today, from the BENCH records of 2026-12-24 and 25 on the M5 (one run each):

| Program | Hand-over | Run |
| --- | --- | --- |
| `solve3D`, bgal, 3 lanes, GPU | 2.0 s writing in each part, 2.1 s reading and 0.6 s adding in the master: 4.7 s | 94 s |
| `solve2D`, 3 lanes, GPU | 0.33 s in the master; a part's writing has no timer | 66 s |
| `flex_pca` | below 1 % of a round's wall time ([Phase 5 record](flex_distributed_gpu.md)) | |

A stand-alone C probe on the M5 measured the routes: three lanes, two halves each, ten threads a lane and thirty in the
master, publish and add in part order, medians of 12. The sums were bit-identical in all three.

| MB per slot | Files | Bytes through a socket | Shared memory | Shared memory, first use |
| ---: | ---: | ---: | ---: | ---: |
| 26 | 25.5 ms | 6.5 ms | 1.5 ms | 20.8 ms |
| 110 | 86.1 ms | 26.1 ms | 4.5 ms | 79.2 ms |
| 720 | 523.7 ms | 170.4 ms | 31.5 ms | 458.6 ms |

The probe's data was packed beforehand, its files used C and not Fortran I/O, and it ran on macOS only. So the reason in
2D and FLEX is one codec in place of three, and the speed is 3D's: at most about 4 s of the bgal run (a hypothesis;
Phase 2 measures it).

## 2. Design

**A pass has slots.** A slot belongs to one part and one item, and holds a header and named arrays. The item is a state
and half in 3D, the class sums in 2D and a fit in FLEX. A lane writes only its own slots. Nobody reads a slot before the
part's `DONE`, which stays the only signal, so there are no locks.

```fortran
! both sides build the same layout from the same numbers
call lay%new('rec3D', nparts, nitems)
call lay%add_array('B', n_complex)            ! length and kind; every slot has the same arrays
! the master, before the parts are sent
call xch%begin_pass(lay, pass)                ! no slot is published now
! a lane
call xch%open_slot(part, item, slot)
call slot%view('B', b)                        ! contiguous rank-1 pointer into the slot
call slot%publish(header)                     ! the header is written last
! the master, or the lane that assembles a state
call xch%read_slot(part, item, slot, header)  ! stops on any mismatch
call xch%sum_in_part_order(item, 'B', total)  ! threads share the array, each element is added in part order
```

Three types, all in the foundation tier under `src/utils/comm`, none of which knows cryo-EM:

- `shared_memory`: memory without a name that two processes can map. It makes, adopts, maps and releases.
- `part_layout`: what a slot holds, its byte size and its digest.
- `part_exchange`: the slots of a pass on one of two carriers, shared memory or files. Callers do not see which.

**The memory.** The pool of lanes owns one object, because it outlives the stages of a run and is the one place that
knows every lane. It is sized for the project's native box, each pass is laid out inside it, and it is released where the
pool rests its lanes. Pages are taken when first written, so a small box uses little and the next box (the bgal run has
eight working boxes) reuses the pages there are. A layout that does not fit gets a new object. macOS allows one
`ftruncate` per object, which this respects. On macOS it is `shm_open` followed at once by `shm_unlink`; on Linux
`memfd_create`, so that `/dev/shm` and its container limits play no part. Neither has a name afterwards: the kernel
frees it when the last process that holds it ends, however it ends.

**Handing it over.** A descriptor can only be passed over a Unix socket. Each lane gets one as its descriptor 5, beside
the JOB and DONE pipes. The pool sends the memory's descriptor once to each lane, before the first JOB that names it,
and again to a lane that was started later. The JOB carries the exchange as text, as it carries the allocation record.
A part without that text uses files, so cluster queues need no new key.

**What each program keeps.** Its layout function, its header and its checks. 2D and FLEX add with `sum_in_part_order`.
3D keeps `add_raw_slice`, which adds into the unpacked half accumulator slice by slice; the slices become the parallel
loop, with the parts in order inside each. The 3D rows are cut at the last nonzero entry today. The slot uses a row
table from the geometry instead: the half ball of radius box + 2 predicts 110.9 and 431.6 MB a slot at boxes 162 and
256, against 110.7 and 431.8 MB in the records.

**Why not send the bytes through the socket.** It works and gives most of the gain. But the master then has to receive
while the lanes send, and where lanes assemble the states every lane needs a connection to every other. Shared memory
behaves like today's file: written once, readable by whoever needs it.

## 3. Contract

1. Every sum keeps its bytes: ascending part order for each element, whatever the thread count and the carrier.
2. Every check the three codecs make today is still made: geometry, part, state and half, contributor count and mass,
   weight-set identity, provenance, iteration and fit, particle order. A mismatch stops the run.
3. A slot of an earlier pass can never be read: `begin_pass` clears the headers (shared memory) or deletes the files,
   and each header carries its pass and the layout's digest.
4. What outlives a pass stays a file with its present format: trailing chains, frozen sets, `rec_final` sets, carried
   class sums, FLEX's delivered products.
5. Workers never write the project; the layering policy's part-file rule then reads "part files or slots".
6. A dead lane ends the run as today, and a dead master ends its lanes. Neither leaves memory behind.
7. With the file carrier no line of `shared_memory` runs.

## 4. Decisions

From the discussion of 2026-12-25 with the maintainer: one exchange for all three programs (1), and elegance and
readability judged before speed (2). Decision 8 is ruled; 3 to 7 are proposed here, for a veto before Phase 1:

3. Shared memory on one machine, files elsewhere. No bytes over sockets and no third carrier.
4. No new command-line key and no environment variable. One pure function chooses the carrier: shared memory if the
   parts run on resident lanes, more than one pass is expected and the memory fits; files otherwise.
5. A single reconstruction (`reconstruct3D`, the final at the native box, `make_cavgs`) uses files: the first use of
   new memory is about as slow as files, and the final's ten slots were 4.3 GB.
6. The memory is charged. A plan adds it to the demand of both the parts' pass and the assembly
   (parts x states x 2 x slot in 3D). With a given `nparts` the free host memory decides between the carriers; it never
   shrinks or refuses the layout.
7. A stage-1 start that runs whole on one lane is one process, and keeps its files (0.2 s per start).
8. (2026-12-25, ruled by the maintainer) 3D has one path: its parts use the exchange with files too. The file carrier
   then holds a slot in private memory (about 430 MB at box 256) where 3D streams slice by slice today: one in a
   part, two in the master, which reduces both halves at once. Phase 0 measures what that adds to their peaks, and the
   memory is charged. `write_raw_accum` stays only for what outlives a pass (contract 4).

Defaults taken without a question: the names above, descriptor 5, file names `<kind>_part<part>_<item>.bin`.

## 5. Not in this plan

- FLEX's `embedstats` parts: rows for each particle, read twice, not sums. A later user of the same slots.
- Sigma2 records, orientation documents and readout records: small, and some are products.
- Copying from the card's buffer straight into a slot. It would save the host's extra pass over the accumulators, but
  it touches the device code; measure it after Phase 2.
- A shared accumulator that the lanes add into in turn: one copy instead of one per part, but each lane then waits for
  the one before.
- `cls_expansion`, the stream's jobs, and lanes on several machines.

## 6. Phases

**Phase 0, baseline and premises.** Release and Debug builds and the fast gate on the base. Each entry of section 7
twice at one thread, to find what is byte-identical on the base itself. Then six measurements:
(a) every kept row of every 3D part lies within the geometry's row table; (b) what the file carrier's slots add to the
peak memory of a part (one) and of the master (two), reported and not gated;
(c) whether shared pages count in each process's footprint on macOS and resident size on Linux, since the planner and
the `RESOURCES` records read those; (d) a timer for a 2D part's writing; (e) the probe repeated on Linux;
(f) that the unwritten part of a large object takes no memory, on both systems.
*Exit:* a table of deterministic outputs, and (a) to (f) written into Progress. If (a) fails, the row lengths travel in
the slot and the table bounds the capacity. If (f) fails, the object is sized for each stage's box. The rest stands.

**Phase 1, the exchange, no caller.** The three types, the C functions, descriptor 5, the JOB's text and the pool's
hand-over. *Exit:* the tests of section 7 pass on macOS and Linux, each planted fault is caught, and `rg` finds no
caller outside `src/utils`.

**Phase 2, 3D.** The layout and header in `simple_reconstructor`, the worker's publish, the master's and the assembling
lanes' reduction, `find_empty_states` on slot headers, the memory terms. *Exit:* identity (section 7); the hand-over
time of the bgal run falls by at least half (guessed; the probe suggests far more) and the run is not slower beyond the
base's A-A spread; estimated and measured memory agree within the planner's safety factor. If the time does not halve,
stop and report before Phase 3.

**Phase 3, 2D.** Contributions through the exchange; `CAVG_SUMS_CONTRIB` and `cavg_contrib_fname` go, the carried set
stays. *Exit:* identity, and no occurrence of the two names.

**Phase 4, FLEX.** `flex_probe_part` publishes and folds through views, one slot per fit; the unit-number codec goes.
*Exit:* identity, including the refused interleaved parts, and no occurrence of `open_probe_part_write` or its
companions.

**Phase 5, the model handed down (measure, then ask).** The master also hands the reprojection model to every lane
through files: 0.86 s of polar and 0.93 s of Cartesian writing in the bgal run, and each lane reads its own copy inside
7.6 s of reference preparation, whose reading share has no timer. Time that share. *Exit:* a number and a
recommendation. No code without a ruling.

**Phase 6, close.** The policies in the file table, skill proposals for approval, the report, this note shrunk to its
record. *Exit:* the static gate, and a report in the order of the plan guide.

## 7. Checks

Phases 2 to 4 are identical changes and Phase 1 is tests only. Nothing here may change a result.

| Check | Where |
| --- | --- |
| Both carriers give the same bytes as a serial sum: 1 to 5 parts, 1, 2 and 4 threads, arrays shorter than the team, an empty part | new suite of `unit_parallel` |
| Refused: wrong layout, pass, part or item; a slot opened but not published; a slot of the pass before; a truncated file | same |
| Two real processes: the descriptor arrives, a lane started later gets it, a killed lane's published slot is still readable, and nothing remains after both end | `qsys_resident`'s process cases |
| No room, or no `memfd_create`: files, with one line in the log | same, with a room of zero |
| 3D sums from slots equal those of `add_raw_accum`, word for word, also with an empty half and a state without particles | `unit_reconstruction` |
| 2D contributions and FLEX parts equal the serial accumulation | the existing testers of both |

The runs, against the base build with a fixed seed, `mlx=no`, `nparts=2`, `nthr=1`: `solve3D` on bgal; the same with
two states, assembled on the lanes; `solve2D`; `flex_pca` on the blobs fixture. Outputs that Phase 0 found
deterministic must match byte for byte. No registered test runs the probabilistic refine3D master over several parts, so
these are run by hand and recorded.

With the GPU: bgal, `nparts=3`, `mlx=yes`, three runs each way in alternation, judged on time and memory. One-build
repeats give the spread. Linux: the fast gate and the two-process cases on dell. NVIDIA is not covered here; the record
says so until the maintainer has run it.

**Stop and ask:** a check would have to be loosened; the bytes differ and the cause is not found; a file outside the
table needs more than a call site changed; memory is left behind after a killed run. No ruling may waive the identity
runs or the two-process cases.

**Common rules:** no new parameter; nothing is committed without the maintainer's word; comments do not cite this note;
formatters on touched files only; the ledger may only fall.

## 8. File table

| File | What | Phases |
| --- | --- | --- |
| `src/utils/comm/simple_shared_memory.f90`, `simple_part_layout.f90`, `simple_part_exchange.f90` (new) | the three types | 1 |
| `src/utils/comm/simple_part_exchange_tester.f90` (new) | their suite | 1 |
| `src/fileio/simple_posix.c`, `simple_syslib.f90` | make, map and release memory; send and receive a descriptor; descriptor 5 in `simple_spawn_lane` | 1 |
| `src/defs/simple_defs_qsys.f90` | descriptor 5, the text's largest length | 1 |
| `src/utils/qsys/simple_qsys_resident{,_lane,_frame,_tester}.f90`, `simple_qsys_ctrl.f90`, `simple_qsys_env.f90` | the pool's memory and its hand-over, the JOB's text, the environment's exchange | 1 |
| `src/main/commanders/test/simple_commanders_test_class.f90` | the suite's row | 1 |
| `src/main/volume/simple_reconstructor{,_tester}.f90` | layout, header, publish and add; the parts' use of the raw file goes | 2 |
| `src/main/strategies/parallelization/simple_rec3D_exec.f90`, `simple_rec3D_master_{assembly,halves}.f90`, `simple_refine3D_strategy.f90`, `simple_rec3D_service{,_tester}.f90` | worker, reduction, lanes' assembly, clean-up of part files | 2 |
| `src/defs/simple_refine3D_fnames.f90`, `simple_flex_tree_strategy.f90` | the raw part name goes | 2 |
| `src/main/resources/simple_{refine3D,refine2D,flex}_demand.f90`, `simple_resource_plan_tester.f90` | the memory term | 2, 3, 4 |
| `src/main/class/simple_cavg_sums{,_tester}.f90`, `simple_classaverager{,_restore}.f90`; `simple_cavgassemble_strategy.f90`, `simple_refine2D_strategy.f90`, `simple_make_cavgs_strategy.f90` | contributions | 3 |
| `src/main/flex/fit/simple_flex_probe_fit{,_engine,_tester}.f90`, `simple_flex_pca_fit_types.f90`, `src/main/flex/run/simple_flex_pca_rounds.f90`, `simple_flex_pca_strategy.f90` | the parts of a fit | 4 |
| `AI_notes/policies/3D/reconstruct3D_policy.md`, `3D/refine3D_policy.md`, `2D/solve2D_policy.md`, `resources_policy.md`, `layering_and_project_ownership_policy.md` | the contract as built | 2 to 6 |

## 9. Progress

(one entry per phase, written when it is done)
