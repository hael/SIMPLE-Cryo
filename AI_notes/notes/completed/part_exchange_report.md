# Part exchange: report of the dell run (Phases 0 to 6)

**For the maintainer**, before reading the diff and before Phase 7 on the M5. The plan is
[part_exchange.md](part_exchange.md); its Progress section holds each phase's full record, which this report
summarizes and points into. Run 2026-12-25 to 26 on the dell, unattended, base `aba3dc8bb` (the copy's HEAD, R2).
Paths below are relative to ROOT, `/data2/agent_runs_home/part_exchange` (`~/agent_runs/part_exchange`); the
driver's per-phase diffs are `ROOT/review/phase_<N>.diff`.

## 1. The design as built

One exchange (`src/utils/comm/simple_part_exchange.f90`) carries the sums of the parts of one producing pass to the
master that reads them: shared memory where the parts run on the process's resident lanes and the pass repeats,
files elsewhere. Both carriers hold the same record and the reader cannot tell them apart.

- **Foundation** (`src/utils/comm`, no import of qsys or of a scientific type). `shared_memory`: one mapping and its
  descriptor (Linux `memfd_create`, macOS an exclusive `shm_open` unlinked at once), passed over a Unix socket.
  `part_layout`: the fields of one slot (id, kind, capacity), every field at a 64-byte offset, sizes in checked
  64-bit arithmetic; the field table is the layout's identity, held in every slot's header and compared exactly.
  `part_exchange` and `part_slot`: one pass of `nitems x nparts` slots; typed rank-1 views (`i4 i8 r4 r8 c4 ch`),
  published lengths, publication by a status written last (decision 11), on files a temporary renamed to today's
  name (decision 10).
- **Delivery** (qsys). Each lane has a third descriptor, 5, a Unix datagram socket to the pool. A JOB of a shared
  pass carries `px <run> <generation> <bytes>` as a fourth counted string, and its descriptor goes first, keyed by
  (pass, part). The lane maps the backing for that one JOB and unmaps it before DONE (`resident_job_exchange()`
  names it; outside lanes and for a JOB without one it is a files exchange). The pool owns one backing
  (`exchange_backing(nbytes)`: kept at the same size, replaced while no lane runs, null where none can be made) and
  retires it at REST, `kill` and a forked child's `forget`.
- **Resources.** `choose_exchange_carrier` (`simple_resource_plan`) takes the carrier once a pass, after the
  admission: shared memory for resident lanes, a repeated pass (`maxits > 1`) and bytes within the room (the
  headroom less the master's and the admitted lanes' charges), or a backing the pool already holds at that size;
  files otherwise. A planned layout holds the backing once for the node (`hold_exchange`, taken from the lanes'
  spare shares, never from their charges or their number); where an admission leaves no room for a backing an
  earlier pass made, the pass takes files. One line a pass: `PART EXCHANGE shared memory|files: <GB> GB of
  contributions, room <GB> GB, resident lanes yes|no, repeated yes|no`. Each role's demand holds its slots on both
  carriers; the survey leaves the pool's resident backing out of the process's footprint.
- **Owners.** The layout and the reduction stay beside the sums: `rec_part_layout`, `publish_raw_part` and
  `add_raw_part` (reconstructor), `cavg_contrib_layout`, `cavg_sums%publish` and `%add_contributions`,
  `add_probe_fit_fields`, `flex_probe_part%publish_fit` and `%add_fit`. The strategy that dispatches the producers
  owns the pass.

The final call sequence, the same in the three families:

```fortran
! master: the strategy, once a pass, after the admission
call choose_exchange_carrier(qenv, exchange_bytes(layouts), room, maxits > 1, backing, plan)
call exch%begin_pass(layouts, fnames, backing)          ! backing null: files; the names deleted first
call qenv%gen_scripts_and_schedule_jobs(job_descr, ..., exchange=exch)
call exch%seal()                                         ! every slot published, its table, lengths, file sizes
call reduce(..., exch)                                   ! PCG master, cavgassemble_exec, fold_probe_parts
call exch%finish_pass()                                  ! generation retired; on files the files deleted
! a worker, inside its existing publication routine
exch => resident_job_exchange()
call exch%create_slot(part, item, layout, fname, slot)
! ... pack into slot%c4(F_B), slot%r4(F_D), ...; slot%set_len(...)
call slot%publish()
! the reader, parts in ascending order
call exch%open_slot(part, item, layout, fname, slot)
! ... add the views ...
call slot%kill()
```

The three entries are `begin_iteration_parts` (refine3D), `begin_iteration_cavgs` (refine2D, with restoration) and
`begin_round_parts` (FLEX). Single reconstructions, native finals, the shared-memory refine3D, `reconstruct3D` and
offline `make_cavgs` run a files pass (decision 5); the state assembly on lanes reads the pass through its dealt
JOBs (`schedule_dealt_jobs(..., exchange=)`).

## 2. The three outcomes

| Family | Outcome on the dell | Exposed hand-off, C against A | Whole run, C against A |
| --- | --- | --- | --- |
| 3D: solve3D, refine3D, reconstruction | Done. Every transient part goes through the exchange; B and C equal A byte for byte on every case | −44 % (bgal solve3D, 7.2 to 4.0 s) | −0.3 % median, within noise 0.78 % |
| 2D: solve2D, refine2D, class averages | Done, the same | −47 % against B (1.65 to 0.88 s; A's write was not timed) | −0.3 %, within noise 1.90 % |
| FLEX PCA | Done, the same on the CPU; on the GPU within the base's own run-to-run differences | −35 % (streptavidin), −44 % (TRPV1) | −1.4 % and +0.5 %, within noise 5.36 % and 1.15 % |

The dell's verdict is about the CUDA route and local idle storage, where the hand-off is 0.6 to 2 % of a run: the
exchange removes most of it without a regression. The loaded-storage verdict (the plan's section 7, item 5) is open:
no named system (decision 12). The macOS and Metal verdicts are Phase 7's.

## 3. What changed, phase by phase

| Phase | Diff | What |
| --- | --- | --- |
| 0 | `review/phase_0.diff` | Measurement only: base builds and gates, identity A/A for seven cases, timings and layouts of the GPU workloads, the probe on Linux. Plan only. |
| 1 | `review/phase_1.diff` | The foundation (four new files, 1944 lines with the tester), the C bindings (`simple_posix.c`), delivery in qsys (descriptor 5, the JOB field, the pool's backing), resources (`exchange_in_memory`, `exchange_room`, `hold_exchange`, the footprint), tests: `part_exchange` in `unit_parallel`, seven process cases in `forked_process`. No caller. |
| 2 | `review/phase_2.diff` | 3D: the part's slot and its packing bound (`deposit_row_len`), publication and reduction, the iteration's pass in refine3D, the files pass of single reconstructions, slot demand terms, the room under a given `nparts`, resident shared pages (`RssShmem`). The file I/O of a slot through explicit-shape arrays (a defect the first timed run found). |
| 3 | `review/phase_3.diff` | 2D: the contribution's slot, publication and reduction, the iteration's pass in refine2D, the files pass of `make_cavgs` through its assembly hook, slot terms; four bindings deleted. |
| 4 | `review/phase_4.diff` | FLEX: one slot per part holding its fits, publication and one fold for paired and single fits, the round's pass, slot terms, the room of a given layout; the part codec deleted. |
| 5 | `review/phase_5.diff` | Measurement only: the 3D model reads (plan only). |
| 6 | the working tree against `review/full_after_5.diff` | One carrier choice for the three families (`choose_exchange_carrier`, in place of three copies, and files in place of a hard stop, below); the families alternating on one pool in a process test; stale comments and one constant name; policies, docs pages, test help and indexes; this report. |

Phase 6 in detail: the three strategies' eleven-line copies of the carrier choice became one call each; the review
of Phase 4 had found that a backing the pool kept from an earlier pass was reused whatever the room, and that
`hold_exchange` then stopped the run where a later admission of more lanes left less room than the backing: such a
pass now takes files (the stop never fired in a run). `case_px_families` in `simple_qsys_resident_tester.f90` runs
passes of families 3, 2, 4, 3 and 2 at 4096, 6144, 2048, 4096 and 4096 elements on one pool and checks each pass
shared, sealed, summed, without a file or a lane's mapping, the backing at exactly that pass's size, and nothing
mapped after REST. `PROBE_PART_VERSION` versioned only the FLEX prior-round file once the part codec was gone (the
base used it for both); it is `PROBE_PRIOR_VERSION` now, its value unchanged.

## 4. Section 4 of the plan: what was left out, and why

- **Delivery tracking per lane incarnation, acknowledged release at REST, release on surplus lanes.** A lane maps
  the backing for one JOB and unmaps it before DONE, so no lane holds a mapping between JOBs and there is nothing to
  track or release. The probe priced it: 1 to 4 % of a warm pass (13.6 against 14.5 ms at 26 MB a slot, 131 against
  137 ms at 432 MB).
- **A role in the JOB.** The code that runs publishes or reads.
- **A layout digest.** Each header holds the whole field table, compared exactly; a digest would add nothing.
- **Bounded-slice reading on files.** A file slot is read whole into a private copy. On bgal this costs B +0.85 s
  over a run against the codec's streaming (R7 proposal, Phase 2): read a file slot in bands of m-slices, added and
  reused. Not built.
- **Both halves in one loop over (half, slice)** (section 5.1). The reduction keeps its two concurrent halves; its
  summation is 1.25 s of a 384 s bgal run, and the loop would hold every part's slot open at once.
- **One item per fit per part** (section 5.3). One item per part holding its fits, so that a FLEX part stays one file
  published by one rename (decision 10).
- **Recheck with BENCH disabled.** `L_BENCH_GLOB` is a compile-time `.true.`; there is no such build.

## 5. Identity: A, B and C

A is the base (`scratch/keep/build_base`), B the run's tree with the carrier forced to files by one line (arms
`armB`, `armB3`, `armB4`, patches in `scratch/keep/variants/`), C the run's tree as it selects. One thread
(`nthr=1`, `OMP_NUM_THREADS=1`, `OMP_THREAD_LIMIT=1`), `SIMPLE_SEED=20261221`, each case at its fixed path, Phase 0's
frozen comparator and exclusions (`scratch/keep/tools/idcmp_phase0_frozen.py`); counts are files equal to A1.

| Family | Case | What it covers | B | C | C carrier |
| --- | --- | --- | --- | --- | --- |
| 3D | r3d1 | refine3D 3 iterations, 2 parts, assembly by the master | 40/40 | 40/40 | shared |
| 3D | r3d2 | the same at two states, state assembly on 2 lanes | 71/71 | 71/71 | shared |
| 3D | rec3d | reconstruct3D, 2 parts | 18/18 | 18/18 | files (decision 5) |
| 3D | r3dw | 4 parts on 2 lanes in waves | ran | 38/38 = B | shared |
| 3D | r3dc, r3dt | `pose_cont=yes`; trailing blend `update_frac=0.5` | | 40/40, 44/44 | shared |
| 3D | rec3di, r3di | reconstruct3D and refine3D in one process | | 18/18, 34/34 | files |
| 2D | r2d | refine2D 3 iterations, 2 parts | 28/28 | 28/28 | shared |
| 2D | mkc | make_cavgs, 2 parts | 6/6 | 6/6 | files (decision 5) |
| 2D | r2df, r2dn, r2de | fractional update; restoration off; 8 parts, empty ones | 28, 11, 23 | the same | shared, none, shared |
| 2D | r2dp, r2dg | continuation on 3 parts; carried set removed | 38, 33 | the same | shared |
| 2D | s2d | solve2D, six stages | 164/165 | 164/165 | shared, 30 passes on one backing |
| FLEX | flexS | paired probe fit, merge, joint fit, 4 parts | 110/110 | 110/110 | shared (paired), files (joint) |
| FLEX | blobs | `test=flex_pca_blobs nthr=1`, truth scores | 1/1 | 1/1 | |
| FLEX | flexK, flexE, flexR, flexW | `cache_dir`; cached embedding; `neigs=20`; 4 parts on 2 lanes | 110, 31, 170, 110 | the same | shared where rounds repeat |
| FLEX | flexP | `nparts=0`, 4 lanes x 6 | | 104/110; the other 6 differ in the last digits as two base runs do | shared |

s2d's other file is `metadata.json` (timestamps and pid only). On the Phase 6 tree (`repo/build`) the seven Phase 0 cases are again A1's bytes: r3d1 40, r3d2 71,
rec3d 18, r2d 28, mkc 6, flexS 110, blobs 1 (before the constant rename, the help text and a comment); rec3d, r2d,
mkc, flexS and blobs once more on the final build, the same.
No part file or temporary is left by any run. Zero contribution files on shared passes, by `strace -f -e
trace=%file`: r3d1 C none during the refine3D iterations (96 calls, all of the starting reconstruct3D on files); r2d
C none of 6890 calls (B 144); flexS C 96 calls, all of the joint round on files (B 480).

## 6. Timings and peaks

Timed on the GPU, each run alone (one-minute load at most 2, the card idle), `nparts=0 mlx=yes`, Phase 0's layouts in
every run. Noise is (max − min) / median of the A runs. Exposed hand-off: the slowest part's publication per pass
plus the master's read and reduction.

| Workload | A | B | C | Hand-off A / B / C |
| --- | --- | --- | --- | --- |
| bgal solve3D, one state, three blocks | 334.8 s median (noise 0.78 %) | 351.2 s (more iterations in two runs; equal work +1.0 %) | 333.9 s (−0.3 %; equal work −0.5 %) | 7.2 / 7.5 / 4.0 s |
| streptavidin solve3D, two states (R5 substitute) | 257.1 s | | 260.7 s (+1.4 %, one more iteration; noise 3.74 %) | master 0.28 / – / 0.23 s (lanes assemble) |
| TRPV1 solve2D, 200 classes | 342.0 s (1.90 %) | 341.5 s | 340.8 s (−0.3 %) | – / 1.65 / 0.88 s |
| FLEX streptavidin, 4 parts | 20.97 s (5.36 %) | 21.10 s | 20.68 s (−1.4 %) | 0.25 / 0.27 / 0.16 s |
| FLEX TRPV1, 4 parts | 189.3 s (1.15 %) | | 190.2 s (+0.5 %) | 1.82 / – / 1.02 s |

- B on bgal is at the edge of noise (equal work +1.0 % against 0.85 %): the reader's whole private copy (section 4).
- TRPV1 FLEX's first C run was 1.6 % slower, outside the fit (readouts, deconvolution, map delivery; its fit was
  faster); a second pair was added and both are in the median (R7, diagnosed in Phase 4).
- Phase 5: the 3D model costs a bgal run 3.8 s of 333 s on local storage (master writes 2.4 s, parts' exposed reads
  1.4 s, page-cache copies); no transport recommended for local storage. On loaded storage measure first, then put the
  model on node-local scratch before any shared transport.

Measured peaks against the planner's charges (the `RESOURCES` records' largest interval peak beside that record's
charged estimate; `scratch/keep/tools/resources_peaks.py`, `flex_peaks.py`). The slot terms are new and charged on both
carriers.

| Run | Role | A measured / charged (GB) | B | C | Slot term |
| --- | --- | --- | --- | --- | --- |
| r3d1, box 256 | part | 3.82 / 6.36 | 3.84 / 6.86 | 3.84 / 6.85 | 0.44 |
| r3d1 | master, two halves at once | 4.82 / 8.11 | 4.82 / 8.99 | 6.55 / 8.97 | 0.88 |
| r3d2 | part | 6.37 / 9.14 | 6.36 / 9.61 | 6.36 / 9.61 | 0.44 |
| r3d2 | state assembly on a lane | 4.80 / 5.74 | 4.77 / 6.61 | 6.51 / 6.61 | 0.88 |
| r3d2 | master, lanes assemble | **4.46 / 3.82** | 4.46 / 3.82 | 4.46 / 3.45 * | |
| TRPV1 solve2D, GPU | part | 1.83 / 2.04 | 1.82 / 2.06 | 1.83 / 2.01 | 0.035 |
| r2d, CPU, 500 classes at box 128 | part | **0.84 / 0.60** | 0.94 / 0.71 | 0.94 / 0.72 | 0.10 |
| flexS, CPU | worker, write; master, fold | 0.84 / 0.92; 2.49 / 3.10 | 0.88 / 0.97; 2.51 / 3.11 | 0.88 / 0.96; 2.65 / 3.28 | 0.035 |
| FLEX TRPV1, GPU | worker, E-step | **2.36 / 1.85** | | 2.31 / 1.80 | |
| FLEX TRPV1 | worker, write; master, fold | 2.11 / 1.85; 3.09 / 3.77 | | 2.31 / 2.07; 4.07 / 4.95 | 0.245 |

Bold: above the charge on the base already, not this change (section 10). * the first form of a review fix; the final
tree subtracts only the backing's resident pages and gives the base's charge back. On shared memory the master and an
assembling lane carry the pages they read in their resident set; the node holds them once and the plan charges them
as the backing. nvidia-smi peaks: bgal 10.6 to 12.4 GB, solve2D 7.0 to 7.1 GB, FLEX 3.7 to 5.9 GB.

## 7. Decisions under delegation, and deviations by decision number

Rulings R1 to R9 (`spec/rulings.md`) were applied where they arose and recorded in the Progress entry of that phase.
R1 and R4 held as written, no stop condition of R8 was met, and under R9 the skills are proposals (section 9).

| Decision | What was taken | Recorded |
| --- | --- | --- |
| R2 | No pin: base `aba3dc8bb`; mlx-fortran `bb8a7ce74780` frozen as one copy for every arm | Phase 0 |
| R5 | bgal solve3D at two states fails on the 16 GB card on the base (stage 5 refused); streptavidin two states substitutes; bgal two states goes to Phase 7 | Phase 0 |
| R6 | Lane counts as the planner chose; the resident-pages check counts seven eighths (the kernel reports up to 64 pages late) | Phases 0, 2 |
| R7 | bgal B at the edge of noise: the bounded-slice proposal (section 4); TRPV1 FLEX C1 slower: diagnosed, a second pair | Phases 2, 4 |
| R3 | Rows added before editing: `simple_rec_lattice.f90`, the exchange in Phase 2, `posix`/`syslib` in Phase 2, the FLEX comment files, two docs pages, the importance-sampling policy, Phase 6 on six existing rows | Phases 2, 6 |
| 3 | A descriptor per JOB and a mapping per JOB instead of tracked delivery (section 4) | Phase 1 |
| 4 | Repeated is `maxits > 1`, its last iteration included. The stream pool's one-iteration refine2D rounds and FLEX's one-round joint fit run on files | Phases 2, 3, 4 |
| 5 | As ruled. The standalone private program `cavgassemble`, which no workflow runs any more, reads the files by name and leaves them (the base deleted them); the next files pass deletes them | Phase 3 |
| 6 | Under a given `nparts` the room is that of a plan of the given lanes (3D, 2D; FLEX on the survey without the GPU probe). The resources skill says a given `nparts` lets the plan decide nothing (section 9) | Phases 2, 3, 4 |
| 8 | Full slots charged on both carriers; no supported layout broke (every timed and identity layout ran) | Phase 2 |
| 9 | A backing the pool holds at the pass's size stays the carrier whatever the room; where a planned admission leaves no room for it, files (Phase 6, in place of a stop), and the backing is released (review, 2026-12-26) | Phases 2, 6 |
| 10 | A file publication refused an existing name; since the review of 2026-12-26 it replaces it, as the codecs did. Every master deletes the names before dispatch. 3D part files are deleted once, at `finish_pass`, no longer as each is read (lanes assembling states could delete each other's files) | Phases 2, 3 |
| 14 | FLEX on the aligned streptavidin and TRPV1 projects, four parts; truth only from `flex_pca_blobs`, which gates `truth_label_accuracy` (0.998 on every arm); separation and adjusted Rand index do not exist in it | Phases 0, 4 |

Other deviations: the 2D offset warning is one per assembly (the base warned once per differing part); a FLEX part's
rows are now checked against the fit's ascending order when the slices are made (the fold always relied on it); the
2D worker holds one more copy of the sums at publication (0.10 GB at 500 classes of box 128), measured and charged.

## 8. Lines that differ by platform

- `src/fileio/simple_posix.c`: `SIMPLE_HAVE_MEMFD` (Linux) selects `memfd_create` in `simple_shm_create`, else an
  exclusive `shm_open` of `/spx.<pid>.<n>` (at most 23 characters, within macOS's 31), `shm_unlink` at once and
  `FD_CLOEXEC` by `fcntl`; one `ftruncate` on both. `simple_socketpair_cloexec`: `SOCK_CLOEXEC`, else `fcntl` on both
  ends. `simple_recv_fd`: `MSG_CMSG_CLOEXEC`, else `fcntl`. A received object may be larger than announced (macOS
  rounds to pages) and is mapped at the announced size.
- `simple_shmem_resident_bytes(base, nbytes)`: `RssShmem` from `/proc/self/status` on Linux; on macOS the object's pages
  in memory by `mincore`, those the process has not read included.
- Testers count mappings and descriptors through `/proc` (Linux); elsewhere `exchange_mappings` reports -1 and
  `open_fds` compares -1 with -1, so those checks say nothing on macOS.
- The macOS branch was built and run on Linux (Phase 1, `scratch/keep/variants/shm_open`: `unit_parallel`,
  `unit_ipc`, `forked_process` pass, no `/dev/shm` entry left). macOS itself is untested.

## 9. Proposed skill changes (R9: proposed, not made)

1. `simple-main-resources`, Rules: "With `nparts` given the plan decides nothing" no longer holds for the exchange:
   add "except the exchange's room, which a plan of the given lanes on the headroom now gives
   (`refine3D_exchange_room`, `refine2D_exchange_room`, FLEX's plan of the given lanes); `choose_exchange_carrier`
   takes the carrier once a pass".
2. `simple-main-volume/references/lifecycles.md` (lines 20, 24, 57) and `SKILL.md` line 43: a worker publishes with
   `publish_raw_part` into the pass's exchange, the master adds with `add_raw_part`; the row of
   `rec_raw_stateNN_{even,odd}_partPP.bin` names the file of a slot on files; `write_raw_accum`/`add_raw_accum` serve
   the chains and the native final.
3. `simple-refine3d/references/refine3d-code-map.md` line 153 and `simple-frac-update-trailing/references/frac-update-contract.md`
   lines 63 and 82: the parts' raw accumulators go through the iteration's pass (`begin_iteration_parts`, sealed after
   the schedule, finished after the commit); the reduction is `add_raw_part`.
4. `simple-main-class/SKILL.md` line 10 and `simple-solve2d/SKILL.md` line 56: a worker's contribution is a slot of
   the pass's exchange (`cavg_contrib_layout`; `cavg_contrib_fname` names it on files).
5. `simple-main-flex/SKILL.md` line 87: a worker publishes its part (one slot holding its fits) into the round's
   exchange; the master folds with `fold_probe_parts`.
6. `simple-main-strategies/SKILL.md` line 35 and `simple-main-project/SKILL.md` lines 12 and 41: workers' partial
   sums go through the pass's exchange, not part files.
7. `simple-utils/SKILL.md`, the `comm/` row: add shared memory, slot layouts and the parts' exchange
   (`simple_shared_memory`, `simple_part_layout`, `simple_part_exchange`).
8. `simple-modern-fortran/references/library_owners.md`: a 64-bit integer to string owner in `simple_string_utils`;
   `int2str_8` is private to `simple_part_exchange` and the testers keep copies.
9. `simple-main-strategies-parallelization`: the distributed master's pass (begin after the admission, seal after the
   schedule, finish after the reduction) as one line beside the iteration.

## 10. Open, unverified and risks

- **Unverified here:** macOS and Metal (Phase 7); the script-queue route of every family (no queue on the dell; Phase
  1's generated scripts on files stand for it); loaded or shared storage; bgal two states on the GPU (R5); FLEX basis
  cosines on the GPU (the timed runs' volumes were removed; on the CPU the volumes are the base's bytes); a selected
  single FLEX fit (`pcafit`, testers only); a changing FLEX rank (not met on these data).
- **The base's under-charges, not this change:** the 3D master whose lanes assemble (1.17 of its charge), the 2D CPU
  part at 500 classes (1.38), the TRPV1 GPU FLEX worker's E-step (1.27).
- **Behaviour changes to know:** the standalone `cavgassemble` leaves the files (section 7, decision 5); a file
  publication replaces an existing name, as the codecs did (it refused until the review of 2026-12-26, which stopped a
  part that a queue runs again); a late writer of a killed earlier run is not detected on files (decision 10,
  as before); on shared memory a stray writer's header is caught, its payload is not (every lane stops on any
  failure); a lane whose master died waits out its 10 s descriptor wait unless its watchdog ends it first.
- **The room did not follow the admissions** (corrected at the review on the Mac, 2026-12-26). `exchange_room` stayed on
  the headroom of the plan's start, so an admission of fewer lanes enlarged it; and a backing a pass did not use
  stayed until REST. The run had described this as a held backing counted twice, which could occur only on macOS,
  where the master's held bytes included the backing. As fixed: every admission takes the room from the headroom it
  saw, the survey counts the backing as reusable and the master's held bytes leave it out on both platforms (`mincore`
  on macOS), and a pass on files releases it.
- **Residual cost on files:** the reader's whole private slot (bgal B +0.85 s a run, +1.0 % equal work); the
  bounded-slice reader would give it back.
- **Measurement caveats:** a `RESOURCES` peak counts the shared pages a process read, which the node holds once;
  `rec_part_layout` is rebuilt at every slot's open (a lattice and a pass over the rows, about a millisecond).

## 11. Phase 7 on the M5: commands in order

Phase 7 runs on the reviewed diff, within decision 12's eight hours. **Fixtures the Mac needs:** a base tree at
`aba3dc8bb` built as the candidate is (arm A); the candidate tree (arm C); the planted-fault patches of Phases 1 and
6 (`ROOT/scratch/keep/variants/{mut_exchange,mut_retire,mut_more,mut_lanes,mut_p6_reuse}/*.patch`, each with its edit
script in `variants/edits/`), copied from the dell; the identity tools `idcase.sh`, `id_once.sh` and
`idcmp_phase0_frozen.py` (`ROOT/scratch/keep/tools/`, their paths edited for the Mac); bgal `3_selection/tst.simple`
(md5 `ce0d3e7f…` on the dell) and its stacks, streptavidin `3_selection/tst.simple` (`a539924f…`) and
`7_solve3D/tst.simple` (`4199a129…`), TRPV1 `1_import_particles/trpv1_c2.simple` (`62331ec5…`) and
`5_solve3D/trpv1_c2.simple` (`86700945…`); the full sums in `ROOT/scratch/logs/fixture_md5.txt`. Run each identity
case at one fixed path, A and C at the same path, with `SIMPLE_SEED=20261221 OMP_NUM_THREADS=1 OMP_THREAD_LIMIT=1`.

| # | Command | Must show |
| --- | --- | --- |
| 1 | `./compile_clean.sh` (Release, tests on), then `./compile_debug.sh`; `scripts/check_tree.sh` | Both build; fast gates 15 of 15; `check_tree` passed |
| 2 | `simple_exec test=unit_parallel`, `test=unit_ipc` (Release and Debug) | All pass; `part_exchange` sub-suite present (the dell: 12 groups, 1636 assertions; `unit_ipc` 387) |
| 3 | `simple_exec test=forked_process`, in the foreground, Release and Debug | All pass (the dell: 5 groups, 425 assertions); no process of the run left afterwards. The shared objects are unlinked at creation, so nothing is left to list; the testers' mapping and descriptor counts say nothing on macOS (section 8) |
| 4 | Each of the five patches applied to a copy of the candidate and built, then the suites of its row | Each fails the assertions its row in the plan's Phase 1 table names, `mut_p6_reuse` the families and carriers cases of `forked_process` (the plan's Phase 6 entry); none passes |
| 5 | `simple_exec test=gpu_route mlx=yes` | Pass (Metal) |
| 6 | `simple_exec test=flex_pca_blobs nthr=4 mlx=yes` | Pass; `truth_label_accuracy` at least the base's on the Mac |
| 7 | Start projects with the base: bgal `prg=solve3D pgrp=d2 mskdiam=180 nparts=0` (one state), streptavidin `prg=solve2D ncls=50 mskdiam=85 nparts=0` | The starts of the identity cases (dell: `scratch/keep/start/`) |
| 8 | Identity, A then C: r3d2 `prg=refine3D pgrp=d2 mskdiam=180 nstates=2 maxits=3 minits=3 nparts=2 nthr=1 mlx=no` on the bgal start; r2d `prg=refine2D mskdiam=85 maxits=3 minits=3 nparts=2 nthr=1 mlx=no` on the streptavidin 2D start; flexS `prg=flex_pca mode=single mskdiam=85 nparts=4 nthr=1 mlx=no` on streptavidin `7_solve3D/tst.simple` | C equals A file for file under the frozen exclusions; C's log has `PART EXCHANGE shared memory` on every refine pass and the paired FLEX rounds; no part file is left |
| 9 | The macOS accounting: one C run of r3d1 (r3d2's command without `nstates`) with `memreport=yes` | The master's `RESOURCES` peak beside its charge, and `phys_footprint` beside it: the master's held bytes leave the backing out (section 8), so the peak may exceed the charge by the pages it read |
| 10 | Timed, section 7 of the plan, alone, A and C: bgal solve3D one state (four blocks), bgal two states (two pairs; the dell's card could not), TRPV1 solve2D `ncls=200 mskdiam=175` (three pairs), FLEX streptavidin and TRPV1 `mode=single nparts=4` (three pairs, one) | Whole runs within noise or better; the exposed hand-off from `scratch/keep/tools/handoff_bench.py` (the 2D split timers and FLEX pack + publish are in it) |

Drop order if the budget runs short: the TRPV1 FLEX pair, the two-state pairs, the fourth 3D block. Never drop an
identity run, a planted fault or a process case.

## 12. Exit evidence on the integrated tree

On the final tree (the plan's Phase 6 entry has every count): Release and Debug `recompile.sh --with-tests`,
`check_tree` passed and fast gates 15 of 15 on both; `forked_process` 425, `unit_parallel` 1636 and `unit_ipc` 387 on
both; `unit_reconstruction`, `lib_reconstruction suite=fractional_reconstruction`, `unit_heterogeneity`,
`lib_heterogeneity`, `unit_pftc_align2D3D`, `solve3D_addon`, `flex_pca_blobs nthr=4` on the CPU and the GPU,
`gpu_route mlx=yes`, `stream_chains`, `simulated_workflow suite=6vxx` and `multistate_workflows
suite=labels_lane_reset` pass with the earlier phases' counts; identity as section 5. The ledger's counts of five
checks could be lowered (`scripts/house/check.py --lower`); under R9 `scripts/house_ledger.txt` is left to the
maintainer.

`scripts/check_tree.sh`:

```text
check: 21 checks passed, 2063 finding(s) left in the ledger; lower its entries of file_header, block, use_only, visibility, public_attribute with --lower
check_tree: warning: 4 source file(s) git does not track build here and are missing from a commit:
    src/utils/comm/simple_part_exchange.f90
    src/utils/comm/simple_part_exchange_tester.f90
    src/utils/comm/simple_part_layout.f90
    src/utils/comm/simple_shared_memory.f90
check_tree: warning: 1 page(s) or script(s) git does not track pass here and are missing from a commit:
    AI_notes/notes/planned/part_exchange_report.md
check_tree: passed
```

`git status --porcelain` (the four new Fortran files and this report are untracked):

```text
 M AI_notes/notes/README.md
 M AI_notes/notes/planned/part_exchange.md
 M AI_notes/policies/2D/solve2D_policy.md
 M AI_notes/policies/3D/reconstruct3D_policy.md
 M AI_notes/policies/3D/refine3D_policy.md
 M AI_notes/policies/importance_sampling_fractional_update_policy.md
 M AI_notes/policies/layering_and_project_ownership_policy.md
 M AI_notes/policies/mlx_flex_policy.md
 M AI_notes/policies/resources_policy.md
 M AI_notes/policies/test_environment_policy.md
 M AI_notes/specification/fortran-indexes/api_index.md
 M AI_notes/specification/fortran-indexes/module_graph.dot
 M AI_notes/specification/fortran-indexes/module_index.md
 M AI_notes/specification/fortran-indexes/modules.md
 M AI_notes/specification/fortran-indexes/symbol_index.csv
 M docs/algorithms/heterogeneity_analysis/flex_pca.md
 M docs/guides/project_workflows.md
 M src/defs/simple_defs_qsys.f90
 M src/defs/simple_refine3D_fnames.f90
 M src/fileio/simple_posix.c
 M src/fileio/simple_syslib.f90
 M src/main/class/simple_cavg_sums.f90
 M src/main/class/simple_cavg_sums_tester.f90
 M src/main/class/simple_classaverager.f90
 M src/main/class/simple_classaverager_restore.f90
 M src/main/commanders/simple/simple_commanders_mkcavgs.f90
 M src/main/commanders/test/simple_commanders_test_class.f90
 M src/main/commanders/test/simple_commanders_test_highlevel_msworkflows.f90
 M src/main/flex/fit/simple_flex_pca_fit_driver.f90
 M src/main/flex/fit/simple_flex_pca_fit_types.f90
 M src/main/flex/fit/simple_flex_probe_fit.f90
 M src/main/flex/fit/simple_flex_probe_fit_engine.f90
 M src/main/flex/fit/simple_flex_probe_fit_estep.f90
 M src/main/flex/fit/simple_flex_probe_fit_tester.f90
 M src/main/flex/fit/simple_flex_probe_fit_update.f90
 M src/main/flex/run/simple_flex_pca_artifacts.f90
 M src/main/flex/run/simple_flex_pca_rounds.f90
 M src/main/resources/simple_flex_demand.f90
 M src/main/resources/simple_node.f90
 M src/main/resources/simple_refine2D_demand.f90
 M src/main/resources/simple_refine3D_demand.f90
 M src/main/resources/simple_resource_plan.f90
 M src/main/resources/simple_resource_plan_tester.f90
 M src/main/strategies/parallelization/simple_cavgassemble_strategy.f90
 M src/main/strategies/parallelization/simple_flex_pca_strategy.f90
 M src/main/strategies/parallelization/simple_make_cavgs_strategy.f90
 M src/main/strategies/parallelization/simple_rec3D_exec.f90
 M src/main/strategies/parallelization/simple_rec3D_master.f90
 M src/main/strategies/parallelization/simple_rec3D_master_assembly.f90
 M src/main/strategies/parallelization/simple_rec3D_master_halves.f90
 M src/main/strategies/parallelization/simple_rec3D_service.f90
 M src/main/strategies/parallelization/simple_rec3D_service_tester.f90
 M src/main/strategies/parallelization/simple_refine2D_strategy.f90
 M src/main/strategies/parallelization/simple_refine3D_strategy.f90
 M src/main/strategies/search/simple_strategy2D_matcher.f90
 M src/main/ui/simple_test/simple_test_ui_class.f90
 M src/main/volume/simple_rec_lattice.f90
 M src/main/volume/simple_reconstructor.f90
 M src/main/volume/simple_reconstructor_tester.f90
 M src/utils/qsys/simple_qsys_ctrl.f90
 M src/utils/qsys/simple_qsys_env.f90
 M src/utils/qsys/simple_qsys_process_pool.f90
 M src/utils/qsys/simple_qsys_resident.f90
 M src/utils/qsys/simple_qsys_resident_frame.f90
 M src/utils/qsys/simple_qsys_resident_lane.f90
 M src/utils/qsys/simple_qsys_resident_tester.f90
?? AI_notes/notes/planned/part_exchange_report.md
?? src/utils/comm/simple_part_exchange.f90
?? src/utils/comm/simple_part_exchange_tester.f90
?? src/utils/comm/simple_part_layout.f90
?? src/utils/comm/simple_shared_memory.f90
```

`git diff --stat aba3dc8bb` (tracked files; the untracked ones add 1944 lines of Fortran and this report):

```text
 AI_notes/notes/README.md                           |    2 +-
 AI_notes/notes/planned/part_exchange.md            | 1433 ++++++++-
 AI_notes/policies/2D/solve2D_policy.md             |   20 +-
 AI_notes/policies/3D/reconstruct3D_policy.md       |   33 +-
 AI_notes/policies/3D/refine3D_policy.md            |   21 +-
 ...importance_sampling_fractional_update_policy.md |   12 +-
 .../layering_and_project_ownership_policy.md       |    5 +-
 AI_notes/policies/mlx_flex_policy.md               |   20 +-
 AI_notes/policies/resources_policy.md              |   17 +
 AI_notes/policies/test_environment_policy.md       |    2 +-
 .../specification/fortran-indexes/api_index.md     | 3138 ++++++++++---------
 .../specification/fortran-indexes/module_graph.dot |   85 +-
 .../specification/fortran-indexes/module_index.md  |  368 ++-
 AI_notes/specification/fortran-indexes/modules.md  |   50 +-
 .../specification/fortran-indexes/symbol_index.csv | 3273 +++++++++++---------
 docs/algorithms/heterogeneity_analysis/flex_pca.md |    7 +-
 docs/guides/project_workflows.md                   |    7 +
 src/defs/simple_defs_qsys.f90                      |    8 +-
 src/defs/simple_refine3D_fnames.f90                |    6 +-
 src/fileio/simple_posix.c                          |  222 +-
 src/fileio/simple_syslib.f90                       |   78 +-
 src/main/class/simple_cavg_sums.f90                |  204 +-
 src/main/class/simple_cavg_sums_tester.f90         |  192 +-
 src/main/class/simple_classaverager.f90            |   10 +-
 src/main/class/simple_classaverager_restore.f90    |  107 +-
 .../simple/simple_commanders_mkcavgs.f90           |   15 +-
 .../test/simple_commanders_test_class.f90          |   16 +-
 ...imple_commanders_test_highlevel_msworkflows.f90 |    6 +-
 src/main/flex/fit/simple_flex_pca_fit_driver.f90   |    5 +-
 src/main/flex/fit/simple_flex_pca_fit_types.f90    |  224 +-
 src/main/flex/fit/simple_flex_probe_fit.f90        |   71 +-
 src/main/flex/fit/simple_flex_probe_fit_engine.f90 |  422 +--
 src/main/flex/fit/simple_flex_probe_fit_estep.f90  |    2 +-
 src/main/flex/fit/simple_flex_probe_fit_tester.f90 |  210 +-
 src/main/flex/fit/simple_flex_probe_fit_update.f90 |    2 +-
 src/main/flex/run/simple_flex_pca_artifacts.f90    |    8 +-
 src/main/flex/run/simple_flex_pca_rounds.f90       |   42 +-
 src/main/resources/simple_flex_demand.f90          |   43 +-
 src/main/resources/simple_node.f90                 |   14 +-
 src/main/resources/simple_refine2D_demand.f90      |   67 +-
 src/main/resources/simple_refine3D_demand.f90      |   71 +-
 src/main/resources/simple_resource_plan.f90        |   74 +-
 src/main/resources/simple_resource_plan_tester.f90 |   95 +-
 .../simple_cavgassemble_strategy.f90               |   48 +-
 .../parallelization/simple_flex_pca_strategy.f90   |  101 +-
 .../parallelization/simple_make_cavgs_strategy.f90 |   34 +-
 .../parallelization/simple_rec3D_exec.f90          |  114 +-
 .../parallelization/simple_rec3D_master.f90        |   11 +-
 .../simple_rec3D_master_assembly.f90               |   41 +-
 .../parallelization/simple_rec3D_master_halves.f90 |   23 +-
 .../parallelization/simple_rec3D_service.f90       |   42 +-
 .../simple_rec3D_service_tester.f90                |   41 +-
 .../parallelization/simple_refine2D_strategy.f90   |   79 +-
 .../parallelization/simple_refine3D_strategy.f90   |   94 +-
 .../search/simple_strategy2D_matcher.f90           |   23 +-
 src/main/ui/simple_test/simple_test_ui_class.f90   |    6 +-
 src/main/volume/simple_rec_lattice.f90             |   22 +
 src/main/volume/simple_reconstructor.f90           |  349 ++-
 src/main/volume/simple_reconstructor_tester.f90    |  247 ++
 src/utils/qsys/simple_qsys_ctrl.f90                |   65 +-
 src/utils/qsys/simple_qsys_env.f90                 |   44 +-
 src/utils/qsys/simple_qsys_process_pool.f90        |   10 +-
 src/utils/qsys/simple_qsys_resident.f90            |  125 +-
 src/utils/qsys/simple_qsys_resident_frame.f90      |   50 +-
 src/utils/qsys/simple_qsys_resident_lane.f90       |   64 +-
 src/utils/qsys/simple_qsys_resident_tester.f90     |  790 ++++-
 66 files changed, 8881 insertions(+), 4249 deletions(-)
```

**Review-before-push:** the resident lane protocol and the pool (descriptor 5, the JOB's fourth counted string, the
pool's shared backing: `simple_qsys_resident*.f90`, `simple_qsys_process_pool.f90`, `simple_posix.c`), a boundary
every program with lanes crosses; the carrier rule and its accounting in `simple_resource_plan.f90` and the demands
(decisions 6 and 9, the double count of section 10), decisions the plan left to the run; the public routines
deleted (four `cavg_sums` bindings, the FLEX part codec, `remove_rec_raw_files`) and the renamed constant; the
policies rewritten as built; and the platforms not seen: macOS, Metal and the script queues wait for Phase 7.
