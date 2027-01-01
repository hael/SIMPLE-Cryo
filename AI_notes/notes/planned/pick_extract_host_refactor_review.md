# Review: host picking and extraction before the stream GPU port

2027-01-01. Review of the working tree against `9aa556727`, including the new sources,
the plan (deleted at the close: `git show 8729c0b03:AI_notes/notes/planned/pick_extract_host_refactor.md`)
and the [run report](../completed/pick_extract_host_refactor_report.md).
The recommendations below are for the maintainer, not decisions already taken.

**Keep the host refactoring. Do not freeze it as the GPU reference yet.** The combined p04
worker has lost a check on the extraction box. The reference picker also inherits a more
consequential scientific defect: carbon detection discards the ice mask. Resolve these
separately, so that a deliberate change in which particles are picked does not become part
of the tolerance allowed for a change of hardware.

The next host work should establish what stays in memory between micrographs, which results
leave a worker, and who grants it memory on a node. A port of the matrix multiplication
alone would leave most of p04's elapsed work untouched.

## 1. What to keep, and what the measurements establish

The [timing comparison](../completed/pick_extract_host_refactor_report.md#L291) is the run's on the Dell.
For picking, each entry sums five per-micrograph means, one per data set. The p04 row sums
the wall times of five jobs of five micrographs each. These are isolated jobs, not the
throughput of a live stream.

| Work | Threads | Before (s) | After (s) | Time saved |
| --- | ---: | ---: | ---: | ---: |
| Segmentation | 4 | 15.20 | 9.59 | 37% |
| Segmentation | 8 | 12.80 | 6.44 | 50% |
| Reference picking | 8 | 11.82 | 5.07 | 57% |
| p04 jobs, wall | 8 | 67.3 | 31.8 | 53% |

Keep these changes independently of whether a device eventually wins:

- [The micrograph](../../../src/main/pick/simple_pick_mic.f90#L16) owns one prepared
  spectrum for both samplings. [The banks](../../../src/main/pick/simple_pickref_bank.f90#L43)
  prepare copies of the references rather than repeatedly transforming the originals.
  A pick no longer depends on where its micrograph was in the list.
- The keyed carbon restarts, ordered ice-tile reduction and grid-local peak comparison
  remove scheduling dependencies. Keep the specified tie order, not just the peak count.
- [The cascade](../../../src/main/image_processing/simple_cascade_filter.f90#L21), the
  quadratic ICM minimiser, the component measurements and the fixed ramp design expose
  numerical operations that can be checked independently. Combining extracted-window
  statistics in window order makes the micrograph route's stack headers reproducible.
- [The p04 strategy](../../../src/main/strategies/parallelization/simple_extract_strategy.f90#L630)
  holds the picks, shares extraction with the standalone program and writes the job
  project once. Keep the second micrograph read for now: the run measured the retained-image
  alternative as slower. Revisit it only if workspace reuse changes the trade-off.

The [breakdown](../completed/pick_extract_host_refactor_report.md#L347) gives 0.096 + 0.244 = 0.340 s
for coarse and fine correlation, 1.014 s for reference picking and 0.143 s for extraction.
Even eliminating **all** correlation saves at most `0.340 / (1.014 + 0.143) = 29.4%`
of that serial sum, or about 1.42x, before transfers and startup. This is an illustrative
bound on those measured components, not on a concurrent node. GEMM alone buys less.

## 2. Findings before accepting the host baseline

### R1. Restore validation of the effective extraction box (regression)

The old commander forwarded `box_extract` as `box` before the extraction program constructed
its parameters. The [combined worker](../../../src/main/strategies/parallelization/simple_extract_strategy.f90#L726)
assigns it afterwards. The [minimum of 26 for positive boxes](../../../src/main/params/simple_parameters_phases.f90#L323)
is bypassed: `box_extract=24` passes the new parity check. An explicit zero now selects the
first pick's box instead of being distinguished from an omitted override. The parity check
itself is reached only when a micrograph has picks.

Resolve precedence once (`box_extract`, then `box`, then the first pick) and share validation
with standalone extraction. Validate explicit values even for an empty result. Test omitted,
zero, undersized even, odd and valid overrides, and a valid override that moves every window
outside the image. Check the base-zero corner and unchanged centre, not just the stack size.

### R2. Decide and test the combined region of interest (inherited scientific defect)

[Reference picking](../../../src/main/pick/simple_pickref.f90#L90) writes the ice acceptance
mask, then passes it to [carbon detection](../../../src/main/image_processing/simple_micproc.f90#L89),
which deallocates it and starts again with every position accepted. Both the 1% remaining-area
test and the coarse search therefore see carbon acceptance alone. This was already true in
the base. Matching its picks does not demonstrate that ice was excluded.

The [mask test](../../../src/main/pick/simple_pickref_tester.f90#L130) checks two separate arrays.
The [planted p04 test](../../../src/main/stream/simple_stream_tester.f90#L297) disables the region
of interest, unlike the [live default](../../../src/main/commanders/stream/simple_commanders_stream_p04_refpick_extract.f90#L76).

Produce two masks on the same grid and explicitly take `ice_allowed .and. carbon_allowed`.
Plant attractive matches in clean, ice-only, carbon-only and overlapping regions. Check the
remaining area and final candidate coordinates with one and several threads. Include a
non-unit native sampling: [the ice-band calculation](../../../src/main/image_processing/simple_micproc.f90#L453)
uses a grid-size ratio as a physical pixel size without the native angstroms-per-pixel factor.
Verify the 3.7 A band at several samplings. Judge the resulting pick changes on real data
before freezing a new reference.

### R3. Check geometry at admission, not after reusing storage

The [job takes sampling from row one](../../../src/main/strategies/parallelization/simple_extract_strategy.f90#L667)
and passes it to every pick. The [extraction loop](../../../src/main/strategies/parallelization/simple_extract_strategy.f90#L737)
reads each image's dimensions but constructs the extractor only for the first eligible one.
[Window acceptance](../../../src/main/strategies/parallelization/simple_extract_strategy.f90#L424)
then uses the retained dimensions. A bank comparing its sampling with the same first-row
value cannot detect a different sampling in a later row.

Either require homogeneous dimensions and sampling and reject a mismatch before use, or
rebuild the affected workspace. Test a smaller image after a larger one, the reverse order,
and a sampling change with unchanged dimensions. On a reference revision invalidate both banks.
At [bank construction](../../../src/main/pick/simple_pickref_bank.f90#L58), check positive native
sampling and uniformly sized square, real-space 2D references before `copy_fast`. Define the
all-invalid-bank result explicitly and retain the correlation test for it.

### R4. Distinguish rejection, zero picks and missing products

[Segmentation](../../../src/main/pick/simple_picksegdiam.f90#L87) can reject a micrograph
above 98% carbon before it writes the denoised and binary images. This does not set the
constant-input `empty` flag. [The producer](../../../src/main/stream/simple_mini_stream_utils.f90#L54)
can still register both names, and [p03](../../../src/main/pick/simple_segdiam_bin_picker.f90#L114)
treats the keys as evidence that preprocessing ran. Checking for an old file would not
prove that the current attempt produced it.

Return an explicit outcome and the products made by this call. Distinguish empty input,
carbon rejection, a valid run with no components or no accepted particles, success with
picks, and failure. Test retries with stale files and the hand-off of a set with no picks.
Keep the same interpretation of diameter rows in validation and production: the
[mini-stream reader](../../../src/main/stream/simple_mini_stream_utils.f90#L112) takes the
first row's fields as diameters rather than column five of every row. Share the live
reader's rule and handle an empty input.

Also correct the [background mode selection](../../../src/main/image/simple_image_ops.f90#L351)
before relying on it as a portable reference. It constructs a defaulted `cmode` but selects
on `mode`, which [the new caller](../../../src/main/pick/simple_pick_mic.f90#L103) can omit.

### R5. Reject incomplete benchmark evidence

Two independent probes of [the new `--picks` reader](../../../scripts/tools/preprocess_bench.py#L215)
gave these results despite the existing tests passing:

| Input | Observed result |
| --- | --- |
| Empty `PICK_BENCH_PART2.txt` alone | Unhandled `IndexError` |
| `PICK_BENCH_PART2.txt` declaring part 1 and no micrograph identity | Successful CSV row for part 1 with an empty identity |

Require a record per expected input, including deliberate zero-output outcomes. Check the
declared part against the filename, identify missing and duplicate inputs, and join picking
to extraction by set, attempt and micrograph rather than record order. Preserve process,
route, lane, team, memory and outcome. Report node elapsed time separately from sums of
concurrent worker times. A missing expensive input must not improve the benchmark.

## 3. The next host refactoring

### 3.1. Keep workspaces alive for the right interval

| Lifetime | Retain | Reset or rebuild when |
| --- | --- | --- |
| Worker | Reference banks, settings, eventual device session | References, sampling or allocation change |
| Geometry | FFT plans, smoother, masks, image and bounded correlation buffers | Image dimensions, grids, boxes or filter geometry change |
| Micrograph | Pixel values, candidate counts, scores, results and diagnostics | Every input, including rejection and failure |

[Segmentation](../../../src/main/pick/simple_picksegdiam.f90#L68) tears down the cascade on
each call. The [coarse](../../../src/main/pick/simple_pickref.f90#L256) and
[fine](../../../src/main/pick/simple_pickref.f90#L566) searches each construct correlation
state. Reuse storage, not the previous input's data. Bound it per lane and measure allocations
and peak bytes across consecutive sets. A persistent queue by itself does not extend the
lifetime of a job's picker. No general GPU image framework is needed.

### 3.2. Keep the coarse grid dense and the fine search sparse

[The fine grid is built](../../../src/main/pick/simple_pickref.f90#L83) before the region or
coarse peaks are known. [Its iterators](../../../src/main/pick/simple_pickref.f90#L212) allocate
positions and indices for the full grid. Yet [refinement](../../../src/main/pick/simple_pickref.f90#L566)
already enumerates only neighbourhoods of coarse peaks. Keep those lists through winner
selection and suppression instead of scattering winners back to dense storage.

For an illustrative 2560 by 2560 fine image, 128-pixel box, unit stride and full mask:

- `(2560 - 128 + 1)^2 = 5,919,489` positions. Two coordinates, an index and a score at
  four bytes each total 94.7 MB before masks, images or correlation scratch.
- At a coarse stride of three and a 4 to 2 A sampling ratio, 250 peaks need at most
  `250 * 13 * 13 = 42,250` candidate entries before clipping, about 140 times fewer.
- Materialising every such window once would move **2.77 GB** of float32 values. This is
  cumulative payload, not the current peak allocation. Even the bounded host example of
  256 windows per thread at eight threads uses 128 MiB for windows alone.

Preserve enumeration order, the first tied winner, duplicate-position handling, physical
separation, final ordering and `nboxes_max`. Compare coordinates and scores on overlapping
neighbourhoods, ties, edges and no peaks. Measure the sparse form on crowded images too.

### 3.3. Port the scoring operation, not the BLAS call

Use [score_positions](../../../src/main/pick/simple_pickref_corr_batch.f90#L89) as the boundary:
resident image and bank plus coordinates in, best score per position out. Gather bounded
tiles, compute window statistics, multiply, correct for the reference means, normalise and
reduce over valid references together. Preserve the `-1` rejection result. Never upload
each overlapping window. The coarse score map is only 0.08 to 0.71 MB in the report;
first measure host peak selection with the image and bank still resident.

**Do not translate the double-precision summed-area tables directly to float32.** A
counterexample from this review uses a 2560-square image with left half -1 and right half
+1. Change the two outermost pixels of the bottom row to -0.99 and +0.99 respectively.
The bottom-right 128-square window contains one perturbed pixel. With `m = 128^2` and
`d = 1 - float32(0.99)`, its population variance is `d^2 * (m - 1) / m^2`.

| Calculation | Variance |
| --- | ---: |
| Direct | 6.10313e-9 |
| Four integral-image corners in double precision | 6.10313e-9 |
| Same corners rounded to float32 before differencing | 0 |

The result crosses the `1e-10` cutoff. This is an arithmetic probe, not an observed device
failure. Compare tile-local sums and direct centred reductions against the existing
[brute-force Pearson reference](../../../src/main/pick/simple_pickref_corr_batch_tester.f90#L76).
Extend it to large images, weak variance, strong backgrounds, corners and near-tied references.
Require the intended correlations and decisions, not a particular summation algorithm.

### 3.4. Batch carbon clustering and return numerical results

[Carbon clustering](../../../src/main/image_processing/simple_micproc.f90#L360) has 64 bins,
five clusters and 300 independent restarts. Represent patch histograms, centres, labels,
populations, scores and active restarts as dense arrays. Keep the keyed initial labels,
empty-cluster handling, stopping rule, score precision and first-minimum selection explicit.
First prove the representation change preserves results. Normalising patch histograms
before accumulation can change their weights and needs a separate comparison.

Replace [the three segmentation lists](../../../src/main/pick/simple_picksegdiam.f90#L31)
with compact coordinate, diameter and score arrays plus the outcome. Let extraction,
diameter selection, diagnostics and writers consume the same result. Keep the durable
cross-process files, base-zero corners and the 0.1 A rounding where rereading the file
affects bin selection. Do not make writing a file a prerequisite for obtaining the result.

## 4. Stream architecture and priorities

**Separate the restart unit from the execution lifetime.** Keep the
[logical set](../../../src/main/stream/shared/simple_stream_job_sets.f90#L90), normally
[five movies](../../../src/defs/simple_defs_stream.f90#L61), as the unit of ownership,
publication and recovery. Let a resident lane process consecutive sets under a node
allocation. A numerical batch may be smaller or larger than a set. Preserve one project
writer per set, temporary-name publication followed by rename, cancellation, retries,
partial final sets and exactly-once accounting after restart.

**Measure startup and sustained acquisition separately.** Contrary to the frequency
assumption in section 8 of the report, the [master](../../../src/main/commanders/stream/simple_commanders_stream_p00_master.f90#L451)
sets an [initial limit of 1,000](../../../src/defs/simple_defs_stream.f90#L47).
[p01](../../../src/main/strategies/parallelization/simple_preprocess_strategy.f90#L320)
tests the first import index and processes the whole eligible set. p03 reuses supplied
products where available. Changing device batch size must not silently change the initial
cohort. p04 waits for references and then supplies sustained picking. Keep the integrated
micrograph as a durable hand-off; do not assume p01 and p04 can share a resident image.

Measure time to first useful references and classes, then accepted micrographs and particles
per hour, oldest queued input, queue depth and drain time. Record cold and warm startup,
peak host and device memory, and time waiting for inputs or capacity. Non-local means takes
0.924 of 1.918 s of initial segmentation, but that alone does not establish its priority
over a recurring p04 or pool bottleneck.

**Admit work before opening the device.** The [stream resource table](../../../src/main/stream/master/simple_stream_master_resources.f90)
assigns CPU jobs and teams, not independent GPU allowances. Start with the
[whole-node preprocessing decision](preprocess_card_port.md#L155) and memory-planned lanes.
Open the device in the scheduled worker, not the master before it forks. Resolve the route
once per allocation. A required GPU route must not silently fall back per image. Account
for resident data, peak scratch and allocator cache. On a shared node coordinate competing
stages; do not let each assume it owns the whole device. Reuse the
[resource policy](../../policies/resources_policy.md#L256) and
[chunk admission logic](../../../src/main/commanders/simple/simple_commanders_solve2D.f90#L1011).

| Stage | Recommended work |
| --- | --- |
| p02 optics | Keep on the host unless a live measurement identifies a bottleneck. |
| [p03 initial analysis](../../../src/main/stream/stages/simple_stream_stage_initial_analysis.f90#L1342) and [p05 sieve](../../../src/main/sieve/simple_ptcl_sieve.f90#L1218) | Qualify existing `solve2D` GPU routes after admission. Pass each job its allowance and preserve chunk retries and hand-offs. |
| p04 extraction | Keep on the host. Windows and normalisation cost 0.033 s per micrograph; writes cost 0.079 s. Returning windows would move 17 to 122 MB instead of a few kB of picks. |
| [p06 pool](../../../src/main/stream/pool2D/simple_stream_pool2D.f90#L269) | Give it a separate host campaign. Streamed [matching](../../../src/main/strategies/search/simple_strategy2D_matcher.f90#L501), [greedy poses](../../../src/main/strategies/search/simple_matcher_gpu_pass.f90#L111) and [cropping](../../../src/main/strategies/search/simple_matcher_ptcl_batch.f90#L489) have explicit exclusions. Do not just remove them. |
| [p07 state assignment](../../../src/main/solve/simple_state_assignment.f90#L1085) | Profile each invocation. `refine=cont` does not imply that its expensive pose work runs on the device. Leave class expansion outside this effort. |

For p06, separate [fresh and already searched particles](../../../src/main/strategies/search/simple_strategy2D_matcher.f90#L626)
into homogeneous batches and scatter results back to original indices. Preserve sampling,
update counts, half assignments, full and working boxes, class-sum order, carried sums and
the publication of one completed iteration. Only then consider retaining state between
rounds; imports and changing references must invalidate the right data.

Do not reopen the rejected reduced-sampling background or histogram threshold as mere
optimisations. Leave flood fills, further erosion work and contiguous extraction stacks
off the critical path. None is needed to establish the first useful device boundary.

## 5. Acceptance and recommended order

The [cumulative comparison](../completed/pick_extract_host_refactor_report.md#L206) is Phase 0 against
Phase 5, not a final real-data comparison of the refitted tree. SAGA segmentation gave
matched shares of 0.995790 and 0.995863, against a **per-change** floor of 0.995791.
The one-millionth shortfall is not by itself a reason to reject the work. It is a reason
to judge the cumulative comparison explicitly. Inspect per-micrograph outliers as well as
the total: the fused filter alone moved 66 picks on one SAGA micrograph.

1. Correct R1, decide R2 independently, and make geometry, outcomes and timing records
   trustworthy. Freeze the accepted host results on the final tree, with fixed seeds.
2. Reuse geometry storage and separate numerical results from files. Compare a fresh
   worker with a reused one, including reordered inputs, rejection and a reference change.
3. Compact fine search, qualify correlation arithmetic and batch carbon clustering one
   change at a time. Compare masks, scores, peak coordinates and bidirectional match
   distributions against the frozen host, not just the preceding change.
4. Exercise consecutive sets under memory-derived admission. Include a five-micrograph
   job with default contrast and ROI, a partial set, no picks, boundary boxes, interruption
   and restart. Check particle centres, stack indices and contents, CTF metadata and
   project rows. Qualify extraction from movies separately.
5. Measure a concurrent stream through class rejection and the pool. Check retained
   particles, class quality and downstream reconstruction stability alongside latency
   and throughput. Use those results to choose the next GPU operation.

**Evidence boundary.** This review ran the 21 static checks and 34 Python benchmark tests,
the malformed-record probes and the precision example. The [hand-over](../completed/pick_extract_host_refactor_report.md#L700)
reports the Linux Debug and Release and M2 Release builds and workflow tests. It did not
repeat the pick, byte or timing comparisons after the refit. This review did not rebuild
Fortran, repeat the scientific runs or benchmark a GPU.
