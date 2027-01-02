# Review: the stream opening and its first analysis stage

2027-01-01. Review of [the design](stream_opening.md) and [O1](stream_opening_stage.md)
against `2beb6d391`. The maintainer's clarification after the first reading was to limit the
3D step to **12 Å with `lpstop`**. The recommendations below include that change of premise.
They are not a launch instruction. This is a source review with independent arithmetic checks,
not a run of the Dell fixtures or a measurement of opening latency. Recheck the picker and its
hand-off now that [picking's second pass](../completed/pick_host_second_pass_report.md) is on master (2027-01-02).

**Keep the design. Revise O1 before launching it.** Use one analysis stage for a finished and
a growing source. Start gathering on arrival, freeze one chunk and go straight to particle 3D.
Do not replace p03, insert a 2D selection, grow the solve or publish references in O1. Run the
five stages with `nstates=3 lpstop=12`. Report elapsed time; speed is not a launch gate.

Three questions need answers before moving the existing analysis:

1. Which sets precede a given set, and how does a live reader know they are all accounted for?
2. Will at least 5,000 **active particles** reach the solve with the box the prefix chose?
3. After the solve exits, which measurements can still be attributed to each stage's map?

## 1. The source must define the prefix

The two-feed test in O1 section 7 delivers sets in the watcher's order. That tests replay of
one favourable delivery order. It does not establish the same chunk on a live acquisition.

- The [watcher](../../../src/main/stream/simple_stream_watcher.f90#L360) calls
  [a directory listing with `ls -1f`](../../../src/fileio/simple_syslib.f90#L1421). The
  sorted history is for membership tests, not ordering. A file may also settle a poll later
  than a file published after it.
- [Job sets](../../../src/main/stream/shared/simple_stream_job_sets.f90#L90) are numbered
  before dispatch. [Preprocessing](../../../src/main/stream/stages/simple_stream_stage_preprocess.f90#L751)
  counts failed jobs and does not publish every set. Its publication test uses the worker
  states before the additional thresholds, so a published set can also yield no eligible rows.
  [Restart](../../../src/main/stream/shared/simple_stream_job_sets.f90#L183) continues above
  unfinished numbers as well as completed ones.

If 1 and 3 are visible and 3 would cross the threshold, the reader cannot tell whether 2 is
slow or will never appear. Sorting the current poll can close too soon. Waiting for every
integer can hang. This is missing information at the producer, not a watcher sorting defect.

**Recommendation.** Define the order once, by source set and row within the set. For strict
live equivalence, have the producer record the disposition of each set or publish the highest
sequence through which every earlier set is resolved, with skipped and failed inputs accounted
for. Retries must not contribute twice. An unresolved failure is not a scientific rejection.
For O1 the project adapter and test feeder can supply this ordering. If p01 remains out of
scope, limit the live guarantee to sources that supply it. A finished legacy folder can be
enumerated once in numeric order; it cannot retroactively certify a live decision.

Keep discovery separate from admission. Buffer later arrivals, evaluate one eligible prefix
at a time, and stop gathering at the first qualifying boundary even if a poll returned 50
projects. Freeze the ordered set and micrograph identities, bins, box and candidate counts
**at closure**, not at solve launch. Merge extraction results in that order, not the order
jobs finish. Check the merged stack ranges, particle-to-stack indices, active rows, CTF,
sampling and source identities. A batch adapter must preserve these inputs and resolve paths
against the source project, not the new stage's working directory.

The finished-folder rule is a **fallback only**. Apply the ordinary first-crossing rule first.
If no prefix qualified, exhaust the settled input, take all eligible rows if the floor is met,
otherwise finish with an insufficient-input result. Never mark a live upstream folder finished
from the reader. [The existing `upstream_done`](../../../src/main/stream/simple_stream_utils.f90#L55)
accepts both idle and finished, deliberately so for p03. Share the observation and the
[settle and capped-watch checks](../../../src/main/stream/stages/simple_stream_stage_initial_analysis.f90#L543),
not p03's decision to act on a pause.

## 2. What to count

Keep the proposed starting numbers. At a set boundary let `m` count eligible micrographs,
including those that genuinely yielded no picks. Let `p` count candidates in the prefix's
accepted bins that can be extracted **with that prefix's common box**. The pure predicate is
`p >= 25000 or (m >= 100 and p >= 5000)`. Obtaining `p` is not a sum of per-set counts.

An independent example using the [bin test](../../../src/main/pick/simple_segdiam_bin_picker.f90#L177)
and [Gaussian-scaled MAD](../../../src/utils/math/simple_stat.f90#L1482), with diameters in Å
after the erosion correction:

| Prefix | Candidates | Median | Scaled MAD | Means of populated bins | Accepted before edge checks |
| --- | ---: | ---: | ---: | --- | ---: |
| 2,400 at 80, 220 at 110, 2,300 at 150 | 4,920 | 110 | 44.478 | 80.00, 146.51 | 4,920 |
| Add 300 at 82 | 5,220 | 82 | 2.9652 | 80.22, 146.51 | 2,700 |

The second bin drops out. The new set reduced the count by 2,220. Neither binary search for
the first crossing nor jumping ahead by the estimated number of micrographs is valid. Report
the estimate as provisional, and as unknown at zero density. Measure repeated scans on a
long sparse feed before optimising them. No scan should reread an image or repick a set.

[Box writing](../../../src/main/pick/simple_segdiam_bin_picker.f90#L268) recentres a window
and counts it. [Extraction](../../../src/main/strategies/parallelization/simple_extract_strategy.f90#L448)
normally rejects outside windows. Retain the centres and image dimensions with the diameter
measurements. Use the same rounding and window predicate to predict eligibility, then reconcile
against the active rows of the merged project. A missing job or a count mismatch is a failure
to investigate, not permission to run below the floor or silently reopen the frozen chunk.

Keep a zero-result segmentation distinct from no segmentation and from a missing or malformed
promised file. On this base [local gathering](../../../src/main/pick/simple_segdiam_bin_picker.f90#L151)
uses in-memory diameters, while [the writer](../../../src/main/pick/simple_picksegdiam.f90#L264)
rounds to one decimal and box selection reads the file again. Test both routes near bin edges,
zero MAD, no diameters and no accepted bin. The current picker stops on an empty diameter pool;
O1 must be able to wait for the next set without changing p03's behaviour by accident.

## 3. The actual 3D experiment

### Make Phase 0 representative

`pick picker=segdiam` is a useful installation check, not an oracle for the opening.
[Batch picking](../../../src/main/pick/simple_picker_utils.f90#L121) writes candidates per
micrograph. [p03](../../../src/main/stream/stages/simple_stream_stage_initial_analysis.f90#L770)
uses the pooled bin picker. Different membership and box change the mask, crop, storage and
scientific input to the solve. A solve on all 400 SAGA micrographs, or 5,000 rows sliced out
of that solve's input, does not exercise a prefix's own decision.

Before the p03 move, exercise the existing pooled picker on a representative prefix, extract
and merge the classless projects, and run the intended three-state job. Use a test harness
calling the owner, not a second implementation of the picker. Keep the 5,000-row run as a
solver floor test, and a real near-floor prefix as the intake test. Use 400 micrographs for
stress if space permits. On the tutorial fixture account for the partial last set and verify
which rows actually carry segmentation results.

### Keep the stages, cap the matching band

The [particle commander](../../../src/main/commanders/simple/simple_commanders_solve3D.f90#L1135)
supports a project without a usable 2D solution under `balance=none`. This is the right route.
For O1 pass **`lpstop=12`** to that child, not the class-average defaults. Verify the emitted
stage lines and actual limits. Keep five stages to study when the states separate.

- The [classless ladder](../../../src/main/commanders/simple/simple_commanders_solve3D.f90#L1310)
  starts from [mask diameter divided by 12, bounded to 8–15 Å](../../../src/utils/filter/simple_estimate_ssnr.f90#L163),
  not the size ladder's diameter divided by eight. The mask derives from the box, not directly
  from the object. For small masks the calculated start can already be finer than 12 Å.
  Check the actual matching band as well as the planned crop in that case.
- The [matcher](../../../src/main/strategies/search/simple_matcher_smpl_and_lplims.f90#L123)
  enforces the ceiling. The [crop schedule](../../../src/utils/filter/simple_estimate_ssnr.f90#L360)
  targets 4 Å/pixel at 12 Å instead of 2 Å/pixel at 6 Å, before box rounding and native-grid
  constraints. This is not a claim of measured resolution or a timing prediction.
- Changing `nstages` redistributes the ladder; a single stage takes the stop limit. A third-stage
  display from a five-stage solve is not a three-stage experiment. The [multistate evidence](../../policies/3D/solve3D_policy.md#L894)
  includes a case where shortening the probabilistic stages lost a state. Reaching template
  resolution is not evidence that the states have separated.
- Every multistate schedule still runs [an all-active assignment](../../../src/main/commanders/simple/simple_commanders_solve3D.f90#L2460)
  followed by [native reconstruction and postprocessing](../../../src/main/commanders/simple/simple_commanders_solve3D.f90#L1525).
  In an [earlier 20,000-particle benchmark](../../policies/3D/solve3D_policy.md#L1147) assignment
  took 8–12.5 minutes and changed 1–3% of labels. Those are not estimates for O1 at 12 Å.
  Report these steps separately. Do not stop the process when a display appears.

### The trigger is not a sampling cap

[Automatic sampling defaults off](../../../src/main/params/simple_parameters.f90#L132).
With the ordinary 10,000 target and three states, [the switch](../../../src/main/commanders/simple/simple_commanders_solve3D.f90#L1263)
tests `10000 / active > 0.9`, **not** `30000 / active`. Otherwise the fraction is
`min(0.9, 30000 / active)`. The resulting nominal ordinary draws, excluding special passes:

| Active | 5,000 | 25,000 | 30,000 | 40,000 |
| --- | ---: | ---: | ---: | ---: |
| Draw | 5,000 | 22,500 | 27,000 | 30,000 |

These are global draws, not guaranteed populations per state. [Least-updated particles](../../../src/main/ori/simple_oris_sampling.f90#L198)
rotate in. A larger chunk can therefore increase both the ordinary draw and cumulative coverage.
Keep 25,000 as a density and latency hypothesis for O1r, not a consequence of the solver.

## 4. Prove the evidence survives the solve

**Make this a Phase 0 exit test.** After process exit, produce rows for the same populated state
at two different stages, with independently attributable last iteration, map, numerical FSC,
population and projection distribution. Confirm neither row borrowed the other's files or the
final assignment. O1 promises all of these while excluding changes to the solver.

| What exists on this base | What it can establish |
| --- | --- |
| [Stage snapshots](../../../src/main/solve/simple_solve3D_utils.f90#L549) | The current particle display, not an archive of its curve, halves and poses. A missing display is not by itself proof of an empty state. |
| [Optional `print_states=yes`](../../../src/main/solve/simple_solve3D_utils.f90#L1242) | Per-row labels at a stage, not directions or proof that all labelled particles entered that reconstruction. |
| [FSC filenames](../../../src/defs/simple_refine3D_fnames.f90#L129) and [plots](../../../src/utils/filter/simple_fsc.f90#L214) | The binary name is per state. Iteration plots are not numerical curve files. |
| [Orientation heatmaps](../../../src/defs/simple_refine3D_fnames.f90#L242) and [run manifest](../../../src/main/solve/simple_solve3D_manifest.f90#L68) | The heatmap name is per state. The stage record describes the ladder, not stage-specific poses. |

If the test fails, explicitly narrow the table or approve a small export by the solve owner
at [the stage boundary](../../../src/main/commanders/simple/simple_commanders_solve3D.f90#L1492),
before references or labels change. Prefer that export if O1r is to study early selection.
Do not poll mutable solver files from the stream, reconstruct directions from a JPEG, duplicate
the volumes or pair an early display with final particle poses.

Record run and prefix identity, seed, stage and iteration, state, actual band, grid, mask,
map kind, assigned and contributing counts, and whether a current reconstruction exists.
Keep final delivery separate. Flag missing or band-limited FSC crossings, not a fictitious
resolution. Multistate matching is [not gold-standard matching](../../../src/main/solve/simple_solve3D_controller.f90#L550).
Use a common angular grid and symmetry for comparing coverage, with occupancy counts.
Record the low-pass and mask radius in pixels passed to [the component measurement](../../../src/main/image/simple_image_bin.f90#L573)
and tag its output by stage and state. A [probabilistic startup with five or fewer particles
in a state](../../../src/main/strategies/parallelization/simple_refine3D_strategy.f90#L1338)
can fail the solve; that is not a successful table with an empty row.

Write the table under a temporary name and rename it last. On restart validate the run,
source, frozen membership, settings, expected rows and their files. A stale or truncated
table is not completion. Isolate unfinished job directories before reusing names and confirm
that cancellation reached the workers, not just the launcher.

## 5. Sharing, resources and the whole opening

**Share mechanics, not decisions.** The intake can own discovery, retained candidate records
and bounded extraction jobs. The picker owns tentative decisions and box materialisation.
Keep tentative decisions read-only: [the existing project writes](../../policies/layering_and_project_ownership_policy.md#L287)
must not multiply with every prefix. Work on stage-owned copies. Keep p03's cycles, caps,
sieve, GUI and [failed-extraction policy](../../../src/main/stream/stages/simple_stream_stage_initial_analysis.f90#L665)
outside the common component. O1 owns its closure, reconciliation and terminal outcome.
An inherited defect needs its own failing test and decision, not an exception to the p03
identity gate in the middle of a move.

**Separate the logical set from the execution budget.** At 100 micrographs, 20 five-movie
sets at [four threads per extraction](../../../src/main/stream/stages/simple_stream_stage_initial_analysis.f90#L1284)
could request 80 threads. Bound outstanding work. [Automatic layout](../../../src/utils/qsys/simple_qsys_env.f90#L254)
is local-only; `nparts=0` plans one job, not the whole stream. Check the queued child as well
as the shell run. In O3 budget the solve alongside preprocessing, optics and any persistent
workers. Preflight disk from the chosen box: 25,000 float32 windows at 384 pixels alone occupy
13.7 GiB, before repeat feeds, solver products and scratch space.

Report wall time from input availability, including project conversion, settling, polling,
local versus handed-over segmentation, repeated decisions, box writing, queue wait, extraction,
merge, each solve stage, final assignment, reconstruction and evidence publication. Compare
dense and sparse arrivals. Do not sum overlapping jobs or compare time to O1 volumes with
time to p03 references as a speedup. O3 must also measure the first usable picked particles
and preprocessing backlog under overlap. The [headless benchmark](stream_headless_bench.md)
already describes the event accounting.

**Drain is not stop.** Keep the proposed runner separate from the GUI, but preserve the
[master's process and worker ownership](../../../src/main/commanders/stream/simple_commanders_stream_p00_master.f90#L134).
Specify these outcomes before building the runner:

- For finite input, dispatch the last partial set, account for every source item and drain jobs
  before success. [p01 finalization](../../../src/main/stream/stages/simple_stream_stage_preprocess.f90#L345)
  cancels jobs before marking finished. A stopped source is not proof of complete processing.
- On insufficient input or no selected state, do not start p04, or explicitly stop it as
  skipped. [p04 waits for references before updating idle](../../../src/main/stream/stages/simple_stream_stage_refpick.f90#L331).
  Waiting for both an analysis that gave up and an idle p04 can wait forever.
- On success require the final optics map to cover the relevant import indices before the
  last project write. [Stopping optics](../../../src/main/stream/stages/simple_stream_stage_optics.f90#L207)
  writes what it has, not a final watch. Account for [zero-particle sets](../../../src/main/stream/stages/simple_stream_stage_refpick.f90#L662)
  separately from failures and pending work. Keep cancellation and computational failure
  distinct from a scientifically insufficient result.

## 6. Acceptance additions and the next study

| When | Evidence to require |
| --- | --- |
| Phase 0 | Pooled prefix and classless solve at 12 Å; recover two distinct stage rows after exit. Record any needed scope decision before refactoring. |
| Phase 1 | Preserve repeatable p03 products. Compare one pooled call with incremental gathering on handed-over, local and mixed rows, including the falling-count example. |
| Phases 2–3 | All at once versus shuffled and delayed sets, permanent gap, duplicate retry, idle then resume, final marker before settle, empty and rejected rows, and a qualified prefix followed by a large tail. Reverse extraction completion and compare frozen identities, boxes, stacks and merged row order. |
| Phase 4 | Exactly 5,000 candidates with edge losses, failed extraction, collapsed state, cancellation during extraction and solve, interrupted publication, stale result and restart with changed input. Verify no orphaned job or false completion. |
| O3 | A partial final set, no references, zero picks, delayed optics, failed worker and clean drain with every input accounted for once. |

For O1r compare actual schedules, repeated seeds and disjoint micrograph subsets. Match states
by structure, not state number. Reserve unseen micrographs and trusted picks or maps where
available. Agreement with segmentation alone rewards reproducing the same contamination.
For O2 judge the references by the useful particles they recover on held-out images. If two
states pass, trace which state supplied each of the [ten medoids](../../../src/main/strategies/parallelization/simple_pick_strategy.f90#L202):
placing both in one input stack does not guarantee both survive clustering. Leave the selection
algorithm open until that evidence exists.
