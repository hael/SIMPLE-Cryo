# Cluster jobs and resident lanes

**Design review only · 2026-12-23 · master `5f41394e2`**

No implementation authorised. This plan can run with the existing executables or with [one executable](../completed/simple_exec_unification.md).
**Planned order (review, 2026-12-23): after the one-executable plan**, which needs no open decision or scheduler
and fixes the lane lookup and the local job record first.

## What changes for a run

**The queue places a whole job on one node. The job’s master runs its parts on resident lanes on that node.**
A stream can use many nodes by placing different jobs on them. A single refinement must fit on one node.

Consider a `refine3D` job with `nparts=8 nthr=8` and all parts running at once.

- **Local** — the master starts eight resident lanes. Each lane uses eight threads.
- **SLURM** — from a login node, SIMPLE submits one script requesting 64 CPUs on one node and waits for its
  exit status. Inside a suitable allocation the master starts the same eight lanes immediately.
- **Inside the stream** — the stream gives the script to a persistent worker with 64 CPUs free and enough
  memory. The worker runs the job. The job starts its eight lanes. The worker can take another job afterwards.

With `ncunits=4`, the same eight parts run on four lanes and need 32 CPUs. A persistent worker holds a
scheduler allocation across jobs. A resident lane lives inside one job and can run many parts over successive
iterations. The scheduler sees scripts for jobs or worker launches. It never sees an individual part.

**Keep the launch commands of the starting build.** With separate binaries, keep `simple_stream` for
the master, `simple_persistent_worker` for workers, `simple_private_exec --resident` for lanes and
`simple_test_exec` for tests. With a unified build, use its existing `simple_exec` entries.
Verify that the master, workers and lanes come from the same build before measuring the baseline.
Keep all targets. Remove only command entries used exclusively by the retired part scripts: in the planned
order, the one-executable plan's `<program>_part` entries.

If this plan runs first, it still takes that plan's lane rule before any scheduler run: a master starts the
`simple_private_exec` in its own executable's folder, never the one `SIMPLE_PATH` names, so a cluster node
cannot start lanes of another build.

## Two decisions still open

### How large should the stream’s workers be? (Decision 10)

Today the stream can request **16 workers × 16 threads**. It can spread a refinement’s parts across workers.
After the change, a worker must hold the whole job. These are the
[stage defaults](../../../src/main/stream/master/simple_stream_master_resources.f90) with all lanes active.

| Work placed by the stream | Meaning of the count | CPUs per job |
| --- | --- | ---: |
| Preprocessing set | Up to 16 independent sets, 4 threads each | 4 |
| Reference-picking set | Up to 8 independent sets, 8 threads each | 8 |
| Initial analysis 2D or 3D job, sieve chunk | One 16-thread team per job | 16 |
| Pool 2D iteration | 6 lanes × 8 threads | 48 |
| Multistate 3D refinement | 8 lanes × 8 threads | 64 |

**Proposal** — test **4 workers × 64 threads**. Compute the size from the largest job after stage overrides,
then fit as many workers as possible within today’s default 256 threads. Honour explicit `workers` and
`worker_nthr`. Reject an impossible layout before launching workers and name the job and resources needed.

Equal CPU totals do not guarantee equal throughput. Four 4-thread sets, one on each worker, leave 240 CPUs
free but nowhere to start the 64-thread job. When a large job waits, let one worker drain while the others
continue taking sets. Check memory as well as CPUs for every placement. Measure waiting times and completed
sets against the current stream under sustained input before accepting this default.

Two worker sizes complicate the meaning of `worker_nthr`. Reducing stage defaults changes the workload.
A site with fewer than 64 CPUs per node needs a smaller concurrent layout even with direct submission.

### If workers cannot connect, should the stream submit jobs directly?

**Proposal** — fall back to direct submission only if no worker registers before the startup deadline.
Workers need TCP access to the master and a shared filesystem. A queued allocation alone tells us nothing
about connectivity.

Start the registration deadline when the scheduler reports a running worker. Before switching, retire the
pool, cancel outstanding allocations and exclude late registrations. Log the reason and submit each job once
with the same resource request. If any worker has taken work, handle loss through job recovery. Never replay
the whole queue. Test partial registration and measure startup time on a real scheduler before setting a deadline.
SGE cannot report a running worker today. The fallback works there only through the `JOB_ID` query this plan
adds in Phase 1; on an SGE site where that query is unverified, a stream whose workers never register stops with
the reason instead of falling back.

## Decisions

Original decisions 2–5, 9 and 11 were settled on 2026-12-23. Decision 8 records the invariants.
Decision 10 and the startup fallback above remain open.

| Decision | Contract |
| --- | --- |
| 2 | A lane receives JOB and returns DONE over pipes. Rejection, missing declaration or exit before DONE fails the part. No part scripts or completion files. |
| 3 | Keep local, SLURM, LSF, PBS, SGE and the stream. `script=yes` writes a script and launches nothing. |
| 4 | One job owns its project and all its lanes on one node. Lanes write scientific partial results for the master to merge. |
| 5 | A cluster master that runs parts submits itself once outside an allocation and returns the job’s exit status. Inside, verify capacity before work. |
| 8 | Keep numerical methods, sampling, project format, stream IPC, forked stages and concurrency settings. Keep `nparts=0` planning local to refine3D and solve3D. |
| 9 | Place pool 2D iterations and solve2D chunks through the project queue. Otherwise their lanes could land on the stream master’s node. |
| 11 | SIMPLE owns worker lifetime. The stream reuses workers. Standalone jobs and FLEX tree submit directly. Read old project names such as `slurm_worker` as `slurm`. Reject the suffix in CLI and environment settings with the replacement. |

No new CLI key, cross-node lane protocol or change to scientific thresholds.

## Where the code can break the stream

Source paths below are relative to `src/` at the review base.

### Count what actually runs

- Share the strategy’s decision with the code requesting resources. `nparts=1` can launch a lane in 1JXY.
  A preprocessing set inherits `nparts=16` but has `part`, `fromp` and `top` and runs one team.
  `calc_pspec` computes multiple partitions in one process. Check each caller of
  `gen_scripts_and_schedule_jobs` and `schedule_dealt_jobs` before generalising.
  See [motion correction](../../../src/main/strategies/parallelization/simple_motion_correct_strategy.f90)
  and [calc_pspec](../../../src/main/strategies/parallelization/simple_calc_pspec_strategy.f90).
- For explicit layouts let L be `min(nparts, ncunits)`, defaulting to all parts. Request L × effective
  lane threads. The master computes in turn within the same CPU cap. For one team request its own threads.
  For sequential commands request the peak. Preserve explicit `ncpus` limits and per-program overrides.
  Before Phase 1, establish how to size a request when `nthr` is absent or zero and no allocation exists.
  The login host’s OpenMP count cannot size a remote job.
- Proposed memory request for L lanes is L + 1 shares of `job_memory_per_task`, including the master.
  One team needs one share. Keep per-process buffer limits separate from the total. Verify units and actual
  simultaneous use against the [resource policy](../../policies/resources_policy.md).
  Separately check the 32-thread initial analysis stage on the stream master’s host.
- Read `main/stream/master/simple_stream_master_resources.f90` before starting the pool. Today
  [the stream master](../../../src/main/commanders/stream/simple_commanders_stream_p00_master.f90)
  starts it first with fixed settings. Preserve the queue order in
  `utils/qsys/simple_qsys_env.f90` (job description, command line, `SIMPLE_QSYS`). Stages connect to the
  master’s server. Starting lanes must never submit parts to the queue or start another pool.

### Finish or cancel exactly one job

| Owner | Evidence it needs |
| --- | --- |
| Job master | DONE for each dispatched part. On lane loss, collect the child and report its exit or signal. |
| Stream set scheduler | Exit status zero **and** that set’s `JOB_FINISHED_<n>`. Initial analysis extraction is a separate async job even though it can write a similar marker. |
| Pool 2D | Successful exit and the expected iteration output before publication. Preserve the one retry from the input snapshot. Cancel on hard stop instead of fabricating part markers. |
| solve2D chunk | Use `qsys_async_job` for all submissions. Detect failure even if the expected output marker never appears. |

Today `utils/qsys/simple_qsys_ctrl.f90` records inherited scheduler IDs and `simple_qsys_job_record.f90`
cancels by that ID. Cancelling a pool iteration could kill every job sharing the allocation.
Record the scheduler ID at submission, a local process group and host at launch, or a worker task ID at
enqueue. Keep that ID through completion. In the planned order the one-executable plan has already fixed the
local case (its Phase 1); otherwise this plan's Phase 1 does. The [worker server](../../../src/utils/persistent_worker/simple_persistent_worker_server.f90)
currently clears it on dispatch and checks only threads.

Cancel queued tasks before dispatch. For running tasks stop the script’s process group, including its lanes.
Confirm the end before retry, restart or cleanup. On timeout isolate the attempt and its paths, or stop.
Renaming a folder alone cannot protect a reused path from a late script.

## Execution and acceptance

The [local backend](../completed/local_backend_resident.md) is closed. Record the actual starting commit, machine and
build. Recheck launch commands if executable consolidation has landed. Capture the existing stream’s
behaviour before changing placement.

| Phase | Owners and change | Evidence required to finish |
| --- | --- | --- |
| 0 | Inventory qsys, strategies, stream stages and NICE. Record each job’s parts rule, resource needs, markers and cancellation owner. | Run baselines below. Verify requests, allocation detection, CPU visibility and memory units. Establish the rule for omitted threads. |
| 1 | qsys, worker protocol, POSIX, pool 2D and chunks implement resource checks, identity and cancellation. | Admit jobs by CPU and memory. Prove pending and running cancellation on a shared worker and local cancellation inside an allocation. |
| 2 | Strategies, qsys and NICE place whole jobs and start lanes. The stream master owns worker sizing and lifetime. | A login-node refinement submits once, returns its real status and matches local results. Check old project queues, plain scheduler names and write-only `script=yes`. |
| 3 | Exercise the real stream with NICE and stage IPC on a candidate build. | Pass the stream checks below before switching production placement. |
| 4 | Remove part submission, polling and any internal entries used solely by those scripts. Update checks, queue, resource and stream policies and docs. | Preserve job records and scientific partials. Prove a planted part script writer fails the static gate. Recheck both builds and installation. |

**Baselines.** Build Release and Debug, run static and fast gates and verify the test-disabled build.
Repeat fixed-seed one-thread 1JXY, distributed refine3D and stream chains twice. Freeze repeatable products
before changes and compare byte for byte excluding paths, PIDs, times and provenance. Run the real stream
twice at default concurrency. Record throughput, wait times, master-loss and cancellation latency, direct
and worker submissions and scheduler IDs. Stop on unexplained baseline variation.

**Parts.** In `run_labels_lane_reset`, compare identical seeded descriptions on fresh and reused lanes.
If the test still reads scripts, source the descriptions before script generation and retain the fresh-run
control. Run `unit_parallel`, `forked_process`, `unit_stream`, `unit_ipc` and `stream_preproc`. Collect a
lost lane and report its exit code or signal when available. No part may
write a submission script, completion marker, exit-status file or job record. Self-submission needs a real
exit status. The current `script=yes` pipeline through `tee` cannot supply it.

**Real stream checks.** `simple_stream_chain_tester.f90` bypasses the master and uses one part for pool 2D
and 3D. Run the master locally and on a scheduler, with both connected and unreachable workers. Require
16 preprocessing and 8 picking sets in flight under load, progress of the 48- and 64-CPU jobs, and no
duplicate publication. Cancel pending and running jobs, restart mid-iteration, kill a worker, test late
registration and reject undersized allocations before computation. Sibling jobs must finish.

Stop before Phase 1 without scheduler access or agreed sizing and fallback. Stop on ambiguous roles, unknown
capacity, unsafe cancellation or changed science. SGE lacks CPU and memory mappings and job tracking today.
Verify its requests, `JOB_ID`, liveness and `qdel` on site. Mark unavailable backends unverified.

## Progress

2026-12-23 — Split from the combined design. Source review only. No baseline runs or scheduler evidence
for this plan. Review the same day: planned after the one-executable plan, whose part-script entries this plan
removes; the lane rule applies if this plan runs first; SGE's fallback waits for its `JOB_ID` query.
2026-12-24 — Read against the code at `39d7a6cae` with the one-executable plan. The stage table matches
`simple_stream_master_resources.f90`. Not found in the code: where "16 workers × 16 threads" and the default of
256 threads come from (`workers` and `worker_nthr` default to 0 in `parameters`); Phase 0 names the source before
Decision 10 is judged. The dell and dell2 have no scheduler commands, so no phase after 0 can run there. Decision 4
ends the spreading of one refinement's parts over several nodes: the change users of a cluster see first. The
one-executable plan's part-script capture changed (a stand-in submit command, not `script=yes`); this plan's
baselines can reuse it.

Record each phase’s results and deviations here and finish with
`cluster_job_placement_report.md` using the [plan guide](../../guides/how2write_agent_plans.md).
