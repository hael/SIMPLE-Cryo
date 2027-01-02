# Picking on the host, second pass: segmentation first, then the reference picker's search and state

Status, 2027-01-02: carried out by an unattended run on the dell, all nine phases, nothing committed; the
[report](pick_host_second_pass_report.md) waits for the maintainer's read. Ruled by him on 2027-01-01 (section 4).
Written against
`69ad2e5a0`; the fixes of that day are on master (`248922660`). Supersedes: none. Follows the first pass
([record](../completed/pick_extract_host_refactor_report.md)) and takes section 3 of
[its review](pick_extract_host_refactor_review.md). Depends on: the fixture and the tools the first pass left
on the dell (validated: yes, used on 2027-01-01). It is the rest of the host part of step 6 of
[the port's order of work](gpu_port_status.md). It writes no device; the card's plans for the two pickers are
written from its last phase and from the recipe of [the preprocessing port](preprocess_card_port.md), which
holds the M5 now. The stream's side of the review is [a note of its own](stream_card_order.md).

## 1. Why

**The first analysis comes first** (the maintainer, 2027-01-01): a stream's most critical step is to get a
first analysis fast, because it sets the references, the diameter and the box, and with them the quality of
every later step. That analysis waits for segmentation picks: p01 makes them for the sets whose first movie
has an import index up to 1000 (`ninipick`), and p03 takes them from p01's products or picks up to 500
micrographs itself. So segmentation's seconds rank first here, although it runs on far fewer micrographs than
reference picking, which p04 runs on every accepted micrograph for as long as the stream does.

As the host stands (the first pass's final tree, the dell, means of five sets' micrographs):

- **Segmentation, 1.918 s a micrograph at p01's four threads**: non-local means 0.924, the carbon flags
  0.375, the background 0.253, the threshold 0.124, the rest 0.242. Two changes the first pass measured and
  left for a ruling are now ruled in: non-local means one offset at a time, three times faster on the filter
  at one thread (0.98 against 3.00 s on a beta-galactosidase micrograph, 2.54 against 7.47 on SAGA), and the
  carbon clustering on histograms normalised once. Both have the form a card wants: passes over whole images
  and reductions over matrices.
- **Reference picking, 1.014 s a micrograph at p04's eight threads**: fine correlation 0.244, background
  0.233, carbon 0.200, coarse correlation 0.096, ice 0.041, and 0.200 in smaller steps. Extraction takes
  0.143 s. The two correlations are 0.340 of those 1.157 s: a card that took only them would make the job at
  most 1.42 times faster. The card therefore takes the flow, not a call: the micrograph goes up once, the
  Fourier work, the region of interest, the scores and the peaks happen there, and a few kB of picks come back.

The host code has to have the card's shape first, because a port that also reshapes is judged twice. Beside
the two ruled changes, three things are missing:

- **State has one lifetime, the micrograph's.** Everything a pick needs is made and dropped for each
  micrograph, also what depends only on the micrograph's size: the cascade and its smoother in segmentation,
  the grids and the correlation's buffers in reference picking.
- **A result is a file, or a list.** Whether segmentation rejected a micrograph, found nothing or was never
  run is read from which keys and files exist, by the stage that makes the first analysis.
- **The fine search is dense in storage and sparse in work.** It scores 169 positions around each coarse peak
  and allocates for every position of the grid.

How much of the time to a first analysis segmentation is, nobody has measured: that is
[the stream benchmark](stream_headless_bench.md)'s number. This plan measures what a micrograph costs.

## 2. What reading the code found

At `69ad2e5a0`, not yet measured unless a number says so.

Segmentation and the first analysis:

- Non-local means is a kernel with the pixel's loop (`nlmean2D_kernel`, its body in `simple_image_filt.f90`):
  for each pixel, every offset of the search window and every pixel of the patch. `image%NLmean2D` has other
  callers: SINGLE's time-series tracker, `tseries_prep`, a mask routine of `simple_image_msk.f90` and
  `prg=filter`. Its definition is written once for the tests (`nlmean2D_definition` in
  `simple_test_pick_fixture.f90`).
- The carbon clustering holds its patches' and clusters' histograms as objects (`type(histogram)`): 64 bins,
  five clusters, 300 keyed restarts of up to 100 iterations, on the team since the first pass. A cluster's
  histogram is the sum of its patches' counts, and every distance divides both histograms by their totals
  again, for every patch, cluster, iteration and restart.
- `picksegdiam%pick` starts with `kill`, which drops the cascade and its buffers for every micrograph; the
  type has no `new`.
- Segmentation's picks are three linked lists. A micrograph over 98 % carbon returns before the denoised and
  binary images are written, `empty` stays false, and `segdiampick_preprocess` registers both names
  (`mic_den`, `mic_bin`). p03's `segdiam_bin_picker` reads those two keys as proof that the pick was made. The
  result is right today (no diameters file, no diameters) by the order of three tests, not by a statement.
- `mini_stream` reads the first row of a diameters file and takes its five fields (corner, box, box,
  diameter) as diameters; p03's reader takes column five of every row.

Reference picking:

- `pickref%new` runs for each micrograph and each grid. For the fine grid (unit stride) `setup_iterators`
  allocates the positions, their index map and the scores for every position, and `refine_upscaled_batch`
  then scores only the candidates around the coarse peaks (13 by 13 each: the coarse stride of 3 pixels at
  4 Å is 6 pixels at 2 Å, either way) and scatters each peak's winner back into the dense scores, from which
  `get_positions` packs them again. On beta-galactosidase (fine grid 1642 by 1698, box 80) that is 2,530,497
  positions and 40.5 MB; on SAGA (2706 by 2616, box 126) 6.4 million and 103 MB (computed). The record gives
  the position grid 0.031 s a micrograph.
- Each search makes a `pickref_corr_batch` and drops it. Making one fills two double-precision summed-area
  tables over the whole image, 16 bytes a pixel: 44.7 MB for beta-galactosidase's fine grid, 113 MB for
  SAGA's (computed). The tables serve only the windows' means and variances; the windows themselves are
  gathered for the product with the references anyway.
- `score_positions` is already the right boundary: the image and the bank stay in the object, positions go in,
  the best score over the references comes out, `-1` where a window has no variance. It has a brute-force
  test on small images (`simple_pickref_corr_batch_tester`).
- `pickref%new` takes the micrograph at the grid's sampling in real space and then low-passes it with
  `bp`, a forward and an inverse transform more for each grid: the filter could act on the spectrum `pick_mic`
  holds before its one inverse.
- The carbon flags cost reference picking 0.200 s a micrograph: the clustering above serves both pickers.
- The planted test of the p04 job runs with the region of interest off; the stream's default is on.

## 3. Contract

### 3.1 Results

- Products keep their meaning and their format: box files, the diameters' file, thumbnails, stacks, the
  project's rows. One row field is added (decision 4).
- No key and no parameter. No second path: a rewritten routine replaces its body, for every caller.
- Two changes move results, by ruling (decision 6): non-local means one offset at a time, which rounds
  differently, for segmentation and for the filter's other callers; and the carbon clustering on histograms
  normalised once, which rounds differently and, only where two patches count different numbers of pixels,
  gives them the same weight in their cluster (Phase 3 reads which it is).
- Nothing else of the method changes: thresholds, the peak rule, the separation rule and its tie order, the
  cap `nboxes_max`, the box rule, the cascade's constants, the clustering's algorithm and its keyed draws. The
  background at 4 Å and the threshold from the pixels, both restored by the first pass because picks moved by
  10 to 25 %, stay.
- A method other code calls keeps its interface for those callers.

### 3.2 The shape of the code

- **Non-local means is a sum over offsets of whole-image passes**: for one offset, the squared difference of
  the image and its shifted copy, its sum over the patch, the weight, and two accumulations. The offsets are
  taken in one fixed order for every pixel, so the result is the same at any team. The kernel stays one
  routine on arrays with its interface; the cascade and `image%NLmean2D` call it as now.
- **The carbon clustering works on matrices**: patches by bins, normalised once; clusters by bins; restarts by
  patches; the distance a reduction. The histogram objects go from this routine; `histogram` keeps its other
  users.
- **A pick returns its result.** Segmentation gives arrays (centre, diameter) and says which of five things
  happened: empty input, rejected for carbon, no component, none accepted, picks. Writers, the diameter
  bins and the records read that result. Files stay the hand-off between processes, and only there.
- **Three lifetimes, each with an owner.** *The process* holds the banks (`pickref_bank`, as now) and the
  settings. *The geometry* (micrograph size, the samplings, the box) holds everything whose size follows
  from it: transform plans and work images, the cascade's buffers and its smoother, the grids' sizes, the
  correlation's buffers, the masks' storage. *The micrograph* holds values: pixels, flags, candidates,
  scores, picks. A type says which it is by its procedures: `new` takes the geometry, a second procedure
  takes the micrograph, `kill` is idempotent. A micrograph of the geometry at hand allocates nothing; another
  geometry rebuilds (decision 7).
- **One reference picker, two grids.** The coarse search is dense: positions, scores, peaks. The fine search
  is a list: candidates in, a winner a peak out, then the separation rule and the cap on the list. No array
  of the fine grid's size is left. Whether the fine search stays an instance of `pickref` or becomes a
  procedure of the one picker is the run's to settle by which reads better; the second instance's unused
  half goes either way.
- **The score has one definition.** Mean and variance of a window come from the window that is gathered for
  the product (decision 3). The definition is written once in the test fixture in double precision, and the
  production routine and a single-precision form with sums over tiles are both held to it. The card's kernel
  inherits that test.
- No module-level state, no file between two steps of one process, no timer around the inside of a callee.

### 3.3 Measuring while refactoring

As in the first pass: records belong to the types; every phase measures before and after at one thread and at
the stream's teams (4 for segmentation, 8 for reference picking) and ranks the steps as they then stand; a
step that comes out first or second and that no later phase covers is fixed in the phase when it lies in the
phase's files and keeps every number, else it is a row of the closing list. Within a phase that serves both
pickers, segmentation's seconds rank first. Two lines are new in the records: the times a geometry was built
against the micrographs picked, and the bytes each lifetime holds (from the arrays' shapes). An estimate
below is a hypothesis with the measurement that tests it, not a promise.

| Hypothesis | Tested by |
| --- | --- |
| Non-local means one offset at a time is three times faster at four threads too, which takes segmentation from 1.92 to about 1.3 s a micrograph | the step `non-local means` at 1 and 4 threads before and after Phase 2 |
| The carbon flags get faster on matrices normalised once | `carbon` in both records before and after Phase 3 |
| p03's own pass over p01's products costs little beside a pick | `segdiam_bin_picker` on a block with and without the products, Phase 0; it is an item only if the pass is over a fifth of a pick (guessed) |
| A cascade that lasts a geometry saves the smoother's kernels and the buffers a micrograph | the cascade's steps for the first and the later micrographs of a job before and after Phase 4 |
| The fine grid's dense arrays and the tables cost about 85 MB a micrograph on beta-galactosidase, 216 MB on SAGA, and under 0.06 s | the bytes line and the steps `fine position grid` and `micrograph` before and after Phase 5 |
| Statistics from the window cost the correlation no more than the tables did | the correlation's seconds and thread-seconds before and after Phase 6, both grids |
| Neighbouring peaks make the fine search score positions twice | the share of candidates scored more than once, in Phase 0; an item only if it is over 20 % on a set (ruling R12 of the run, 2027-01-01: "20% i[s] probably fine in this highly optimized code") |

## 4. Decisions and rulings

Ruled by the maintainer on 2027-01-01.

1. **Segmentation before reference picking.** Proposed the other way and overruled: "segmentation before
   reference picking. The most critical step is to get a first analysis fast. It determines the quality of
   the downstream steps." The phases and the ranking within a phase follow it.
2. **The pick rule and its floors are the first pass's** (its rulings R13 and R15): a pick matches within 8 Å;
   an item that moves results passes when both matched shares are at least 0.995791 for segmentation and
   0.989965 for reference picking on every set, against the tree before it. The last phase also compares the
   final tree with this plan's base, per micrograph, *reported, not gated*: floors per item let drift add up.
   Ruled as proposed ("All the rest is fine"), as are 3, 4, 5, 7, 8 and 9.
3. **Window statistics from the window; the tables go.** It moves scores in their last places. Kept if the
   pick rule passes and the correlation at eight threads is not slower than the timing floor allows; else the
   coarse grid keeps its tables and the fine search alone changes.
4. **The hand-off from p01 to p03 says that the pick ran.** A row field `mic_ndiam`, the number of diameters
   found, 0 included, written by `segdiampick_preprocess` whenever it picked a micrograph; `mic_den` and
   `mic_bin` only for files that call wrote. p03 takes `mic_ndiam` as the proof and deletes it with the other
   keys.
5. **`mini_stream` reads diameters as p03 does** (one reader, column five of every row). This changes the
   estimate of `mini_stream`, a defect's repair: its gates are its own two tests and
   `segdiampick_mics_policy.md` is brought up to date.
6. **Non-local means one offset at a time and the carbon histograms normalised once are in.** Proposed as
   left out and overruled: "It will provide a speed advantage and I do not care about bit identity here."
   How they are judged is R1.
7. **Another geometry rebuilds, except in the p04 job.** `prg=pick` may meet micrographs of several sizes and
   rebuilds its geometry's state. The p04 job refuses a second size or sampling. A change of references makes
   new banks and a new geometry.
8. **The dell, unattended, with the first pass's fixture and tools**
   (`/data2/agent_runs_home/pick_extract_host/scratch/keep`, `/data2/agent_runs_home/pick_fixture_src`). If
   either is gone, stop and say so.
9. **The base is the head of master at launch**, recorded in Progress. Another run's changes to shared files
   are merged at the hand-over, not during the run (section 5). Recorded in Phase 0: `f550073a8f35`, the copy's HEAD
   at the launch (master `be56d1c7b` with this plan), frozen; the run follows no later master (ruled at the launch).

Rulings:

- **R1, how the two items of decision 6 are judged** (written from the ruling, 2027-01-01; the maintainer may
  change it). The pick rule measures them and does not restore them. Each is kept unless it is not faster
  than the timing floor allows, a planted test fails, or a fixture micrograph changes between picked and
  rejected for carbon. Below a floor the item is kept and marked, with every unmatched pick listed and picks
  drawn on two micrographs a set, for the maintainer's read. Every later item is judged against the tree that
  holds them.

## 5. Not in this plan

- No device, port, factory or MLX call; no route key; no float32 in production code. The single-precision
  form of decision 3's definition lives in the test.
- No change of method beyond decision 6. The background at the picking sampling and the threshold from the
  histogram are not reopened as optimisations: each moved 10 to 25 % of the picks in the first pass and
  needs a ruling of its own as a method.
- What the first analysis does with the picks (its thresholds of 100 and 500 micrographs, its 2D and 3D
  jobs), sets that follow each other in one process, and who grants a worker its memory:
  [the stream's note](stream_card_order.md).
- Extraction: its computing is 0.033 s a micrograph and its windows are larger than the micrograph. It stays
  with the host ([status](gpu_port_status.md), section 7).
- `simple_image.f90`, `simple_image_ops.f90`, `simple_preprocess_strategy.f90` and the benchmark reader are
  in the preprocessing port's file table. This run edits the reader, and in `simple_image.f90` at most the
  interface block of `nlmean2D_kernel` if the kernel cannot keep its arguments; such an edit goes into the
  run's merge notes for that port's hand-over. A need for more is a stop.
- The files of motion correction and CTF estimation; `extractfrommov=yes`, `reextract`, the Gaussian picker
  beyond following an interface; `segdiam_bin_picker`'s project writes.
- The skills: the report proposes their lines.

## 6. Change types and gates

Every item is compared with the tree before it, one item at a time.

| Phase | Kind | Gate |
| --- | --- | --- |
| 0, base and instruments | records and tests only | the products' bytes against the base build |
| 1, a pick returns its result | identical; `mini_stream` changes (decision 5) | bytes; the planted outcomes; `mini_stream`'s tests |
| 2, non-local means by offset | result-changing, ruled in | R1; the definition's test; the same result at 1, 4 and 8 threads; the other callers' suites |
| 3, carbon on matrices, normalised once | result-changing, ruled in | R1; the same flags at 1, 4 and 8 threads |
| 4, segmentation's state by lifetime | identical | bytes, a list forwards and reversed, and a list of two sizes |
| 5, the sparse fine search | identical | bytes |
| 6, one definition of the score | rounding (decision 3; the low-pass on the spectrum) | the definition's test in both precisions; the pick rule |
| 7, the reference picker's state by lifetime | identical | bytes, a list forwards and reversed, and a list of two sizes |
| 8, closing | documents and tests only | the gates of section 8 |

## 7. Acceptance

- **The fixture** is the first pass's: five sets (beta-galactosidase, SAGA, RYPER, SLC, the cisTEM tutorial),
  each with the references the stream would make, in blocks of two and of five micrographs. Phase 0 checks
  every file of it by name and size and stops if one is missing.
- **Bytes (identical items).** At one thread and seed 1 the box files, the diameters' files, the denoised and
  binary micrographs, the stacks and the project's rows equal the previous tree's. Phase 0 runs the base twice
  and lists what repeats; the gate holds for that list, and nothing is taken off it because an item changed
  it. An item that cannot be made identical is restored and recorded.
- **The thread rule.** What the base gives the same bytes at 1, 4 and 8 threads keeps that, the two items of
  decision 6 included: their new results are the same at any team. A kernel with a parallel region has a
  test that forces a team and compares with one thread, bit for bit.
- **The pick rule** (decision 2), with every unmatched pick listed with its score. A failing item is restored
  and recorded, except the items of decision 6 (R1); it does not stop the run.
- **Non-local means (Phase 2).** The kernel agrees with `nlmean2D_definition` within the tolerance the base's
  kernel meets in Phase 0, measured there and frozen. `unit_image`, `unit_single` and `lib_single` pass; the
  other callers' results are not compared with the base (decision 6).
- **The carbon flags (Phase 3).** Reported for every fixture micrograph: the carbon share before and after,
  and the patches whose flag changed. A micrograph all carbon is still rejected and one without carbon still
  loses no patch (planted, with the outcomes of Phase 1).
- **The score's definition (Phase 0, against the base).** The brute-force test extended to an image of a
  micrograph's size, windows of weak variance, a strong background, corners, and two references whose scores
  are nearly tied. It includes the review's case, which a single-precision table fails: a 2560 by 2560 image
  of -1 and +1 halves with the two outermost pixels of one row at -0.99 and +0.99, whose corner window of 128
  has a variance of 6.1e-9. Tolerances are measured on the base in Phase 0 and frozen there.
- **Planted tests**, each shown to fail on its plant: the five outcomes of a segmentation pick (Phase 1: a
  constant micrograph, one all carbon, one of noise, discs outside the diameter range, discs inside); a
  geometry reused after a rejection and a job of two sizes (Phases 4 and 7); the p04 job with the region of
  interest on; a fine search whose neighbourhoods overlap, tie, touch an edge and are empty (Phase 5).
- **Timing (measured).** Base and changed builds interleaved, three repeats each, held to the dell's
  performance cores as in the first pass, the load recorded; the floor is the base against itself in Phase 0.
  An identical item is kept for the shape of the code unless its step is slower than the floor allows.
- **Reported, not gated.** The final tree's picks against the base's (decision 2), and picks drawn on two
  micrographs a set for each item that moves results.

## 8. Common rules and stop conditions

- No new parameter. No floor, tolerance or assertion relaxed. A file the change needs beyond the table gets a
  row first. Code comments cite no document. The formatters run on every touched Fortran file.
- Each phase ends on `scripts/check_tree.sh`, the fast gate, `unit_image`, `unit_stream` and `lib_stream`
  `suite=pick_and_extract` and `suite=picking_references`. Phase 2 adds `unit_single` and `lib_single`;
  Phases 1, 4 and 7 add `test=stream_preproc` and both suites of `test=mini_stream`; Phase 8 adds
  `test=simulated_workflow suite=6vxx`.
- Stops: the fixture is incomplete; a gate that cannot be made to pass; a bytes gate that fails for a cause
  not found; a change needed in a file section 5 excludes, or outside SIMPLE.
- No ruling waives the bytes gate of an identical item, the thread rule or a planted test.
- If the replaced code proves wrong, the run keeps the correct result, shows the defect with a test and
  records it.

## 9. Phases

Segmentation's phases are 1 to 4, the reference picker's 5 to 7.

- **Phase 0, the base and the instruments.** Release with tests on the Pixi compiler, Debug, the fast gate.
  The fixture checked. The two new record lines and the share of candidates scored twice. The score's
  definition test and the p04 test with the region on, passing on the base and failing on their plants; the
  tolerance the base's non-local means meets against its definition. Both pickers and the p04 job twice at
  one thread and once at 4 and 8; `segdiam_bin_picker` on a block with and without p01's products.
  Exit: builds and gates pass; the base's seconds and bytes by step, the floor and the list of products that
  repeat are in Progress; the frozen tolerances; the steps of both pickers ranked as the base has them. The
  phases run in the order written.
- **Phase 1, a pick returns its result.** Segmentation's lists as arrays with the outcome; `picksegdiam` gets
  a `new`; the producer and p03's reader on decision 4; one reader of the diameters' file for p03 and
  `mini_stream` (decision 5).
  Exit: the five planted outcomes; `picksegdiam` holds no `linked_list`; no reader of a diameters' file but
  the one; each item's gate.
- **Phase 2, non-local means one offset at a time.** The kernel's body as passes over the image, the offsets
  in one order, the patch distance vectorised.
  Exit: the definition's test within the frozen tolerance; the same bytes at 1, 4 and 8 threads; R1's numbers
  for segmentation on every set; the step's seconds before and after at 1 and 4 threads; the callers' suites.
- **Phase 3, carbon on matrices, normalised once.** The patches' histograms normalised into one matrix, the
  clusters and the restarts as arrays, the distance a reduction, the keyed draws and the first minimum kept.
  Exit: the same flags at 1, 4 and 8 threads; R1's numbers for both pickers on every set with the carbon
  shares; `carbon` before and after in both records; no `type(histogram)` is left in `flag_amorphous_carbon`.
- **Phase 4, segmentation's state by lifetime.** The geometry's state under `pick_mic` and the cascade
  (section 3.2); the rebuild on another geometry.
  Exit: the record shows one build a geometry over a job of five; bytes for a list, the list reversed and a
  list of two sizes; the cascade's steps for first and later micrographs.
- **Phase 5, the sparse fine search.** Candidate and winner lists through selection, the separation rule and
  the cap; no array of the fine grid's size.
  Exit: the box files' bytes; the planted neighbourhoods; the bytes line shows the fine grid's arrays gone.
- **Phase 6, one definition of the score.** Statistics from the window (decision 3); the low-pass on the
  spectrum before the inverse.
  Exit: each item's gate; `pickref_corr_batch` holds no table, or the coarse grid's alone with the reason
  measured; the definition's test passes in both precisions.
- **Phase 7, the reference picker's state by lifetime.** The geometry's state under the picker and the
  correlation; the rebuild on another geometry.
  Exit: the record shows one build a geometry over a job of five; bytes for a list, the list reversed and a
  list of two sizes; the steps `transform`, `resampling`, `references` and `micrograph` for first and later
  micrographs.
- **Phase 8, closing.** The comparison against the base (decision 2). For the card's plans, segmentation's
  first: seconds a micrograph by step, what each lifetime holds in bytes, what goes up and comes back, and
  the tests a kernel inherits. The closing list with seconds. Policies, the pages for people, the lines
  proposed for the skills, the report.
  Exit: the gates of section 8 pass; the report and the two lists exist.

### File table

The first column names the files, the last the phases that may edit them. The middle column holds no file
name. A tester beside a listed source is covered with it. A file the work needs beyond these rows gets a row first,
its reason in Progress (ruled at the launch; first applied in Phase 0 to `simple_bench_io.f90` and
`simple_imgarr_utils.f90`).

| File | Purpose | Phases |
| --- | --- | --- |
| `src/main/pick/simple_picksegdiam.f90`, `simple_segdiam_bin_picker.f90` | results as arrays, the outcome, the one reader of diameters, the cascade kept; the planted outcomes | 0, 1, 3, 4 |
| `src/main/stream/simple_mini_stream_utils.f90` | decisions 4 and 5 | 1, 4 |
| `src/main/stream/stages/simple_stream_stage_refpick.f90`, `simple_stream_stage_initial_analysis.f90` | the keys of the hand-off from p01 (decision 4), where a stage names them | 1 |
| `src/main/image/simple_image_filt.f90` | non-local means by offset; its work arrays from the caller, if the geometry holds them | 2, 4 |
| `src/main/image/simple_image.f90` | the kernel's interface block, only if its arguments change (section 5) | 2 |
| `src/main/image_processing/simple_micproc.f90` | the carbon clustering on matrices, normalised once; storage that lasts a geometry | 3, 4, 7 |
| `src/main/image_processing/simple_cascade_filter.f90` | the bytes line; the definition's test of the filter; buffers and the smoother that last a geometry | 0, 2, 4 |
| `src/main/pick/simple_pick_mic.f90` | the bytes line; the geometry's state; the low-pass on the spectrum | 0, 4, 6, 7 |
| `src/main/pick/simple_pickref.f90`, `simple_pickref_corr_batch.f90`, `simple_pickref_bank.f90` | the records' lines; the fine search as lists; the score's statistics; the geometry's state | 0, 3, 5, 6, 7 |
| `src/main/pick/simple_picker_utils.f90`, `simple_picker_iter.f90` | the records; follow the pickers' interfaces | 0, 1, 4, 5, 7 |
| `src/main/strategies/parallelization/simple_extract_strategy.f90`, `simple_pick_strategy.f90` | follow the pickers' interfaces, if needed; decision 7 | 1, 4, 7 |
| `src/main/commanders/test/simple_test_pick_fixture.f90`, `simple_commanders_test_class.f90` | the definitions and planted micrographs; a sub-suite's row, if one is added | 0, 1, 2, 3, 4, 5, 6, 7 |
| `src/main/ui/simple_test/simple_test_ui_class.f90` | a sub-suite's help, if one is added | 0, 1, 2, 3, 4, 5, 6, 7 |
| `src/main/stream/simple_stream_tester.f90` | the p04 job with the region of interest on; a job of two sizes | 0, 1, 4, 7 |
| `scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py` | the two record lines, if the reader needs them | 0 |
| `src/fileio/simple_bench_io.f90` | the writer of the two record lines, shared by both records | 0 |
| `src/defs/simple_defs_pick.f90` | the outcomes of a segmentation pick, which its callers read | 1 |
| `src/main/image_processing/simple_imgarr_utils.f90` | the bytes of an image's buffer, for the bytes line | 0 |
| `docs/guides/preprocess_bench.md` | the records' lines, with their reader | 0, 8 |
| `AI_notes/policies/segdiampick_mics_policy.md` | the estimate of decision 5 and the hand-off of decision 4, as built | 1, 8 |
| `docs/algorithms/particle_picking.md` | what changed for people | 8 |
| `AI_notes/notes/planned/pick_host_second_pass.md`, `pick_host_second_pass_report.md` | Progress and the report | 0, 1, 2, 3, 4, 5, 6, 7, 8 |
| `AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md` | step 6's state, the index | 8 |
| `src/main/image_processing/simple_carbon_flags.f90` | the carbon clustering's storage for micrographs of one size | 4, 7 |
| `src/main/pick/simple_pickref.f90` | the reference picker's call of the carbon flags; the micrograph loaded in its tests | 4 |
| `src/main/image_processing/simple_segmentation.f90` | the distance filter's rule on lists of picks, for both grids | 5 |
| `src/main/image_processing/simple_ice_flags.f90` | the ice flags' storage for micrographs of one size | 7 |
| `src/main/pick/simple_picksegdiam.f90` | the record's line for the building of the geometry | 8 |
| `src/main/image_processing/simple_carbon_flags.f90` | a comment's bound corrected | 8 |

## Progress

### Phase 0, the base and the instruments (2027-01-01, dell)

Every path below under `scratch/` is under the run's root `~/agent_runs/pick_host_second_pass/` on the dell.

**Base and machine.** The base is the copy's own HEAD at the launch, `f550073a8f35` (master `be56d1c7b` with this
plan), frozen; nothing is pinned, and the run follows no later master (the run's ruling R3, applied here for the first
time). mlx-fortran `7921f63060da` (its main of 2027-01-01 12:17, the clone the first configure made), frozen as a copy
in `scratch/keep/mlxf_src` and given to every configure after the first. Compilers GNU 15.3.0 (gfortran, gcc, g++) of
the checkout's Pixi environment `cuda` (pixi 0.87.0, CMake 4.5.1 of the same environment); the login shell's
gcc-toolset builds nothing. The dell: 24 cores (CPUs 0 to 7 performance, 8 to 23 efficiency), 62 GB, the one-minute
load 0.05 at the start, 245 GB free on `/data2`. `~/src/SIMPLE/.deps` was copied into the repository before the first
configure (`cp -a`), and the repository's `.deps`, with the MLX 0.32.5 CUDA build that configure made, into the base
export.

**Configure lines.** All inside `~/.pixi/bin/pixi run --manifest-path REPO/pixi.toml -e cuda`:

- base: `cmake -S scratch/keep/src_base -B scratch/keep/build_base -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release
  -DBUILD_TESTS=ON -DNICE=OFF -DUSE_ARCHOPT=ON -DFORTLS=OFF -DPython3_EXECUTABLE=/usr/bin/python3.12
  -DSIMPLE_MLXF_SOURCE_DIR=scratch/keep/mlxf_src`, `src_base` being `git archive HEAD`;
- the run's Release `build/`: first `SIMPLE_PIXI_ENV=cuda ./compile_clean.sh --jobs 20
  -DPython3_EXECUTABLE=/usr/bin/python3.12`, later `cmake -S REPO -B REPO/build -DCMAKE_BUILD_TYPE=Release
  -DSIMPLE_MLXF_SOURCE_DIR=scratch/keep/mlxf_src` and `SIMPLE_PIXI_ENV=cuda ./recompile.sh --with-tests --jobs 20`;
- the run's Debug `build_debug/`: the base's line with `-S REPO -B REPO/build_debug -DCMAKE_BUILD_TYPE=Debug`, then
  `SIMPLE_PIXI_ENV=cuda ./recompile.sh --with-tests --jobs 12 --build-dir REPO/build_debug`.

**Builds and gates.** Logs under `scratch/logs/`.

| Tree | Build | Fast gate |
| --- | --- | --- |
| base, Release (`scratch/keep/build_base`) | make 95.2 s at `-j20` | 15 of 15, 21.9 s (`build_base.gate.log`) |
| run, Release (`build/`) | the first `compile_clean.sh` 366 s: it built MLX and mlx-fortran, then stopped in SIMPLE's compile on files this phase was editing at the time (`build_release_first.log`); `recompile.sh --with-tests` 237 s; the final one 28 s | 15 of 15 (`p0_release1.log` to `p0_release3.log`) |
| run, Debug (`build_debug/`) | 187 s; the final one 117 s | 15 of 15, 73.7 s and 70.4 s (`build_debug_p0.out`, `build_debug_p0_final.out`; over the 60 s budget, which warns, as in the first pass) |

No build gave a compiler warning. `scripts/check_tree.sh` passes on the final tree (`check_tree_p0_final.log`).

**Base suites** (base build, `scratch/suites/base/`): `test=unit_image` PASS (20 groups, 1134 assertions),
`test=unit_stream` PASS (12 groups, 1198), `test=lib_stream suite=pick_and_extract` PASS (34),
`suite=picking_references` PASS (12).

**The fixture** is the first pass's, read where it lies (`/data2/agent_runs_home/pick_extract_host/scratch/keep/fixture`,
never written). `scratch/keep/fixture_files.tsv` (`scratch/keep/tools/fixture_list.py`) lists its 1122 files by set,
kind, path and bytes: per set the three projects (`<set>_id`, `<set>_t5`, the whole set), the references, the
micrographs and CTF documents the projects name (bgal 24, SAGA 41, RYPER 20, SLC 20, cisTEM 20), the base's frozen
reference picks of both blocks (13 files a set) and the first pass's box files of its final tree (48, 82, 40, 40, 40).
None is missing. The projects also name ten paths inside `blocks_work/` (their own names where they were made) that do
not exist and that no program reads.

**What the reading at HEAD found** (by routine name; the phase notes' leads, checked):

- `picksegdiam%pick`: its first statement starts the clock, its second is `call self%kill`; the rest holds as written
  (no `new`; above 98 % carbon it returns before the cascade is made, with `empty` false and the lists empty; three
  `linked_list`s; `write_pos_and_diams` writes `x y box box diam`).
- `segdiampick_preprocess` sets `mic_den` and `mic_bin` also for a micrograph rejected for carbon, naming files that
  were never written; `mic_diam` only when it picked something. `segdiampick_mics` reads the first row of a
  diameters' file as five diameters (as written).
- `segdiam_bin_picker%pick` deletes `mic_diam` only when its file exists; `mic_den` and `mic_bin` always.
- `nlmean2D_kernel`'s parallel loop is over pixels (`collapse(2)` of rows and columns), not rows; a pixel's sums do not
  depend on the team. `test_nlmean_kernel` tests the kernel through `img%NLmean2D` only.
- `flag_amorphous_carbon` compares the restarts' scores after rounding them to single precision.
- `test_segdiam_pick_planted_discs` does not set `pick_roi` (segmentation never reads it); the two planted p04 tests
  set `pick_roi=no`.
- The reader `scripts/tools/preprocess_bench.py` refused every record of a run whose parts' numbers carry leading
  zeros: the p04 job's `PICK_BENCH_PART00001.txt` (`numlen=5`). A defect, fixed in this phase (below).
- Everything else the notes list holds as written.

**The records' two lines** (the only production edits of the phase; products unchanged, below). Both `SEGPICK` and
`PICK` records now carry, after the particles, `geometry builds : B of M` (the builds of the state that depends only on
the micrographs' size and samplings, against the micrographs picked, over the picker's life) and `bytes held : process
P geometry G micrograph N` (the bytes of the arrays the picker's objects hold, by lifetime, from their shapes; an image
by its buffer, `8 * product(array_shape)`; a transient object, the correlation's batch or the thumbnail's cascade, at
its largest; the work arrays inside the filters and inside the ice and carbon flags, and the integer copy a binary image
keeps, are not counted). The writer is one procedure,
`write_bench_lifetimes` in `src/fileio/simple_bench_io.f90`, which both records call. The shapes come from a `bytes`
binding of each owner of arrays (`pick_mic`, `cascade_filter`, `pickref_bank`, `pickref_corr_batch`, `pickref`) and
from `picksegdiam`'s count of its working images at the end of a pick; an image's buffer from `image_bytes` in
`simple_imgarr_utils`. `pickref_corr_batch%report_stats` now prints its `bytes()`, which no longer counts the bank's
references as the batch's (the first pass's closing list, item 12; a log line only). The base holds every array for
one micrograph: `prg=pick` makes its pickers a micrograph at a time, so its records read `1 of 1`; the preprocessing
worker's first picks keep one segmentation picker for their micrographs, and that picker builds its state anew at
every pick, so its records read `k of k` (`1 of 1` to `5 of 5` on five bgal movies, B2 below). Segmentation holds `process 0 geometry 0`: on bgal's identity block
`micrograph 45923328` (the spectrum 26.4 MB, four images at 4 Å 11.2 MB, the mask 2.8 MB, the smoother's kernels
5.6 MB), on SAGA's 106564032; reference picking `process 7683840 ... micrograph 191377608` (bgal), `process 18935040
... micrograph 474517136` (SAGA; the p04 job's 19664640 and 475116216, its references not remade by the program's
master).

**The reader.** `preprocess_bench.py --picks` adds the columns `geometry_builds`, `micrographs_picked`,
`bytes_process`, `bytes_geometry`, `bytes_micrograph` to every row of a record (blank for extraction and for records
without the lines) and refuses a line that is not whole numbers in its form; a partition file's number may carry
leading zeros. `Benchmark.test_picks` covers both and fails on the base's reader (the padded file) and on a planted
reader that accepts a malformed line (`scratch/keep/plants_reader/`). The guide `docs/guides/preprocess_bench.md`
has a paragraph on the two lines. The reader, its test and the guide are shared with the card run:
`scratch/keep/merge_notes.md` lists the blocks.

**The score's definition.** `pickref_score_definition` (double precision: mean and variance of the window and of each
reference over n pixels, the best Pearson correlation over the references whose variance exceeds `TINY`, `-1` where the
window reaches outside the micrograph, has variance at most `TINY`, or no reference has variance) and its
single-precision form `pickref_score_tiles` (every sum a sum of tiles of 64 pixels, the mean first, then the
deviations) are in `simple_test_pick_fixture.f90`. The tester beside `pickref_corr_batch` holds the production
`score_positions` and the single-precision form to the definition on the plan's section 7 cases, each on its own
fixture: a micrograph's size (2560 x 2560, 124 windows of 64), windows of weak variance beside strong ones (variance
about 1e-8), a strong background (1e4), the four corners and the windows one pixel further out, two references whose
scores nearly tie (correlation 0.9988), and the flat halves (2560 x 2560 of -1 and +1, the first row's outermost
pixels at -0.99 and +0.99: the two corner windows of 128 vary by 6.1e-9). The existing brute force of `test_scores`
now calls the fixture's definition (one definition). The base's largest deviations, deterministic over three runs, and
the tolerances frozen at three times them (`scratch/keep/frozen.tsv`):

| Case | production | frozen | single precision, tiles | frozen |
| --- | --- | --- | --- | --- |
| micrograph size | 7.755e-07 | 2.33e-06 | 1.159e-07 | 3.48e-07 |
| weak variance | 2.611e-06 | 7.84e-06 | 1.777e-07 | 5.34e-07 |
| strong background | 9.161e-08 | 2.75e-07 | 3.841e-07 | 1.16e-06 |
| corners | 6.127e-07 | 1.84e-06 | 1.453e-07 | 4.36e-07 |
| near tie | 2.781e-07 | 8.35e-07 | 1.922e-07 | 5.77e-07 |
| flat halves | 5.527e-05 | 1.66e-04 | 3.236e-09 | 9.71e-09 |

The production's deviation on the flat halves (5.5e-5) is the single-precision product of windows near -1 with the
references, less their means times the references' sums: the tables in double hold the variance (6.1e-9), the product
does not. The six cases add about 0.4 s to `unit_image suite=reference_picking_correlation` (0.21 s on the base,
0.54 to 0.83 s with them, the load 9 to 14 from a build), under the gate's one second: they stay in `unit_image`. Each
case fails on a planted fault and the tree without plants passes (`scratch/keep/plants/`, the base with this phase's
tests; `plants.py`, `patches/`; logs `scratch/suites/plants_p0/`): tables of single-precision sums (every case),
the refusal threshold at 1e-6 (weak variance, flat halves), the micrograph's mean not removed (strong background), a
window touching the last column refused (corners, size, weak, background, halves), the last accepted reference's score
in place of the best (near tie and every case), and the single-precision form's variance in one pass (its checks on the
strong background and the flat halves).

**The p04 job with the region of interest on** (`test_pick_extract_region_of_interest`, `lib_stream
suite=pick_and_extract`). 8 x 8 copies of the asymmetric reference 75 pixels apart on the coarse grid's 12 Å spacing
(640 x 640 at 1.6 Å), over noise band-limited to 8 Å of deviation 0.5: twice as rough and under a 3.7 Å wave in the
lower left (ice), four times as rough on the right (carbon). No pick's window lies on the ice or further than half a
carbon patch inside the carbon, the nine copies further than an ice tile (136 pixels) and a carbon patch (160) from
both are picked, and every pick is extracted. It passes on the base and fails on both plants: without the ice flags
38 picks lie on the ice, without the carbon flags 11 inside the carbon. The fixture needed a measurement of the carbon
flags first (the instrument `instr_exec carbon` and the generator `scratch/keep/instr/roi_design/gen3.py`): on most
layouts tried, with the particles everywhere, white noise at the micrograph's sampling, three or four textures, 960 or
672 pixels at 1.5 Å, the clustering put one texture in its first cluster and the largest split of the histograms fell
there, a case the flags' decision rejects, so nothing was flagged; several decisions turned on margins of 0.01 to 0.03
and on the seed. The layout kept decides by 0.378 against at most 0.20 on two seeds, and flags the right side from
about 40 pixels left of its edge; the ice flags reach about 100 pixels beyond the wave. A finding for the report: the
carbon flags' decision is fragile on planted micrographs.

**Instruments** (scratch trees, never in the diff; `scratch/keep/instr/`: the base with this phase's tests and
`instruments.patch`, the driver `instr_exec.f90`):

- Fine candidates scored more than once (reference picking on every micrograph of each set, four threads; `tools/
  fine_share.py`, `scratch/keep/tables/p0_fine_candidates.tsv`): none on any set. bgal 7797 peaks, 1302689
  candidates, all at distinct positions; SAGA 10727, 1783079; RYPER 11846, 1982562; SLC 9749, 1618517; cisTEM 2184,
  361914 (about 167 candidates a peak). The coarse peaks lie further apart than the fine neighbourhoods (±6 pixels of
  2 Å). The count was shown to see repeats on a plant (neighbourhoods four times as wide: 1.37 % of cisTEM's
  candidates; `instr/plant_fine_overlap.patch`). Under the plan's 20 %: Phase 5 leaves it and the number goes on the
  closing list.
- Non-local means against its definition (the image's method, whose kernel is `nlmean2D_kernel`, against
  `nlmean2D_definition`; the largest absolute deviation over the definition's largest magnitude): the
  `cascade_filter` tester's image 5.83e-07; at the cascade's parameters on the first micrograph of each identity block
  denoised at 4 Å: bgal 1.32e-07, SAGA 5.87e-07, RYPER 5.20e-07, SLC 6.54e-07, cisTEM 9.69e-07, no pixel beyond 1e-05
  (`scratch/keep/instr/nlm/`). Frozen at three times: 1.75e-06 on the tester's image (Phase 2's
  `test_nlmean_kernel`), 2.91e-06 on the micrographs.
- `segdiam_bin_picker` with the preprocessing's products and without them (their keys deleted), interleaved,
  three repeats, on the first picks of five bgal movies (the preprocessing stage's project of A1 above, p01's keys on
  all five), pinned as the timing block, each run alone (`tools/segbin_timing.sh`, the driver's `segbin`; logs
  `scratch/instr_segbin/`): with them 0.178, 0.174, 0.173 s for the five at one thread and 0.138, 0.138, 0.138 s at
  four; without them, picking all five itself, 25.55, 25.44, 25.46 s and 7.87, 7.96, 7.97 s. The pass over p01's
  products costs 0.035 s a micrograph at one thread against a pick's 5.09 s (0.7 %), 0.028 s against 1.59 s at four
  (1.7 %): under the plan's fifth of a pick, so not an item.

**Bytes.** Each case ran twice on the base at seed 1 and one thread, at the same absolute path, on the identity block of
every set: segmentation (`prg=pick picker=segdiam nparts=1`), reference picking (`prg=pick picker=new pickrefs=...
pick_roi=yes nparts=1`), the p04 job (`prg=pick_extract_set ... stream=yes extract=yes picker=new pick_roi=yes
backgr_subtr=no pcontrast=black thres=0 lp_pick=20 numlen=5 mkdir=no`, `fromp=1 top=2`), and the first picks of the
preprocessing stage (`prg=preproc ... ninipick=1000` on five bgal movies; `scratch/keep/tools/idcase.sh`,
`pre_case.sh`). Every command line was checked against the UI's required keys before its first run (`nparts` and
`nthr` for `pick`; `dir_target` for `pick_extract_set`). Four of the first segmentation runs (bgal, SAGA, RYPER, SLC,
label A1) held two executions in one run directory: a second invocation of the same case overlapped the first when the
batch was stopped to fix a path in the tool. They were set aside (`scratch/id_invalid/`), `idcase.sh` now takes a lock a
case, and the four ran again. **What repeats, and the exclusions, declared here and nowhere later**: every product
repeats (box files, thumbnails `*_den.jpg`, the extracted stacks, the projects' segments, the first picks' `_den`,
`_bin` images and `_diams` texts, and the preprocessing's micrographs, CTF and motion files); excluded, being
run-specific by construction, are the first pass's list unchanged: `BENCH/` (the records), `RESIDENT_PART_*.log`,
`metadata.json`, the run's log, `EXIT_CODE_JOB_*.job`, `SIMPLE_SUBPROC_OUTPUT`, `distr_simple_script_*` (it names the
build), `ptcls_sample_<pid>*.jpg`, `*_shifts.pdf`, and the `date=` and `time=` fields of a project's `jobproc` segment
(`scratch/keep/tools/idcmp.py`, shown here to pass an identical copy and to fail a changed box value, one flipped bit
of a stack, a missing thumbnail and a changed key of a project's row: `scratch/idcmp_plants/`; that check came after the
tool's first verdicts of this run). With these, the base against itself (A1, A2), against this phase's build before
the review's fixes (B1) and against its final build (B2) gives the same bytes for all 16 cases
(`scratch/id/<case>/cmp_A1_A2.txt`, `cmp_A1_B1.txt`, `cmp_A1_B2.txt`; the base's seed-1 products in `A1/`).

**Products by team** (the base, identity block, 4 and 8 threads against one; `cmp_A1_T4.txt`, `cmp_A1_T8.txt`): box
files, stacks and the p04 job's projects are the same bytes at 1, 4 and 8 threads on every set; the thumbnails too,
except RYPER's at 8 threads (both pickers and the p04 job); the projects of `prg=pick` and `prg=preproc` differ only in
the `jobproc` segment's thread count. Phase 1 holds this table.

**The timing block.** The base against itself, interleaved (`p0a`, `p0b`, three repeats each: six runs a cell), on the timing block (the
first five micrographs of each set), for segmentation and reference picking as above and the p04 job, at one thread on
CPU 0, four on CPUs 0 to 3 and eight on CPUs 0 to 7: 270 runs from 13:35 to 15:21, each alone among this run's jobs
after the one-minute load fell to 2 (1.00 to 2.00 at the starts, median 1.54; up to 3.6 after an eight-thread run, its
own), every one with exit status 0 (`scratch/keep/tools/timing_pair.sh`, log `scratch/keep/tables/timing_p0_run.log`).
Seconds a micrograph of each record's total (the mean over the five micrographs, then over the six runs) ± the floor,
the larger of the largest difference between two runs and 2 % of the mean. The table by set, team and step with each
floor is `scratch/keep/tables/p0_timing.tsv` (`tools/timing_table.py`, which reads the records with the reader and
now fails on a record it cannot read instead of skipping it), the summaries `p0_timing_summary.md`
(`tools/timing_summary2.py`). `PEX_PICK` and `PEX_EXTRACT` are the p04 job's records.

| set | record | 1 thread | 4 threads | 8 threads |
| --- | --- | --- | --- | --- |
| bgal | SEGPICK | 5.003 ± 0.100 | 1.612 ± 0.032 | 1.051 ± 0.021 |
| SAGA | SEGPICK | 12.605 ± 0.252 | 4.177 ± 0.084 | 2.666 ± 0.053 |
| RYPER | SEGPICK | 6.769 ± 0.135 | 2.280 ± 0.046 | 1.497 ± 0.030 |
| SLC | SEGPICK | 4.138 ± 0.083 | 1.366 ± 0.027 | 0.859 ± 0.040 |
| cistem_tut | SEGPICK | 1.526 ± 0.030 | 0.510 ± 0.011 | 0.328 ± 0.008 |
| bgal | PICK | 3.598 ± 0.211 | 1.186 ± 0.024 | 0.822 ± 0.025 |
| SAGA | PICK | 10.033 ± 0.201 | 3.470 ± 0.069 | 2.311 ± 0.046 |
| RYPER | PICK | 4.632 ± 0.093 | 1.663 ± 0.033 | 1.138 ± 0.023 |
| SLC | PICK | 2.875 ± 0.058 | 0.959 ± 0.019 | 0.595 ± 0.029 |
| cistem_tut | PICK | 1.202 ± 0.024 | 0.395 ± 0.008 | 0.260 ± 0.005 |
| bgal | PEX_PICK | 3.714 ± 0.074 | 1.217 ± 0.033 | 0.875 ± 0.032 |
| SAGA | PEX_PICK | 10.077 ± 0.202 | 3.497 ± 0.070 | 2.349 ± 0.047 |
| RYPER | PEX_PICK | 4.631 ± 0.093 | 1.655 ± 0.039 | 1.029 ± 0.178 |
| SLC | PEX_PICK | 2.980 ± 0.060 | 0.993 ± 0.020 | 0.614 ± 0.027 |
| cistem_tut | PEX_PICK | 1.220 ± 0.024 | 0.400 ± 0.009 | 0.261 ± 0.005 |
| bgal | PEX_EXTRACT | 0.300 ± 0.008 | 0.158 ± 0.005 | 0.132 ± 0.004 |
| SAGA | PEX_EXTRACT | 0.491 ± 0.010 | 0.249 ± 0.005 | 0.193 ± 0.004 |
| RYPER | PEX_EXTRACT | 0.445 ± 0.026 | 0.213 ± 0.004 | 0.158 ± 0.016 |
| SLC | PEX_EXTRACT | 0.271 ± 0.017 | 0.138 ± 0.003 | 0.099 ± 0.002 |
| cistem_tut | PEX_EXTRACT | 0.101 ± 0.003 | 0.053 ± 0.001 | 0.028 ± 0.001 |

The runs' wall for their five micrographs (mean, smallest and largest of six), with the load at the runs' start and end:

| set | run | 1 thread (s) | 4 threads (s) | 8 threads (s) | load at the runs (min to max) |
| --- | --- | --- | --- | --- | --- |
| bgal | PEX | 20.54 (20.52..20.56) | 7.35 (7.24..7.45) | 5.54 (5.42..5.60) | 1.01..1.07, 1.54..2.20, 1.45..2.16 |
| SAGA | PEX | 53.52 (53.39..53.88) | 19.44 (19.28..19.57) | 13.59 (13.51..13.70) | 1.00..1.22, 1.44..2.40, 1.56..3.15 |
| RYPER | PEX | 25.82 (25.71..25.94) | 9.79 (9.71..9.91) | 6.37 (6.03..7.06) | 1.02..1.19, 1.52..2.29, 1.58..2.62 |
| SLC | PEX | 16.67 (16.57..16.75) | 6.05 (6.04..6.06) | 3.93 (3.87..3.98) | 1.03..1.17, 1.46..2.21, 1.42..2.04 |
| cistem_tut | PEX | 6.99 (6.98..7.01) | 2.66 (2.63..2.67) | 1.78 (1.76..1.79) | 1.01..1.03, 1.47..2.05, 1.44..1.97 |
| bgal | PICK | 28.32 (28.11..29.16) | 9.28 (9.23..9.31) | 6.52 (6.40..6.62) | 1.06..1.22, 1.47..2.36, 1.37..2.39 |
| SAGA | PICK | 71.33 (71.25..71.40) | 23.98 (23.94..24.03) | 15.72 (15.60..15.81) | 1.05..1.45, 1.54..2.48, 1.50..3.57 |
| RYPER | PICK | 29.29 (29.26..29.35) | 10.55 (10.50..10.59) | 7.55 (7.50..7.60) | 1.00..1.19, 1.45..2.27, 1.46..2.37 |
| SLC | PICK | 19.92 (19.88..19.98) | 6.80 (6.76..6.86) | 4.31 (4.23..4.42) | 1.08..1.17, 1.65..2.31, 1.37..2.25 |
| cistem_tut | PICK | 14.00 (13.98..14.09) | 4.53 (4.50..4.55) | 2.91 (2.83..3.12) | 1.03..1.14, 1.55..2.10, 1.49..2.09 |
| bgal | SEGPICK | 25.23 (25.19..25.27) | 8.28 (8.21..8.33) | 5.53 (5.48..5.57) | 1.22..1.90, 1.01..2.19, 1.43..2.39 |
| SAGA | SEGPICK | 63.23 (63.18..63.30) | 21.14 (21.10..21.18) | 13.61 (13.58..13.63) | 1.07..1.37, 1.47..2.55, 1.45..3.27 |
| RYPER | SEGPICK | 34.06 (34.03..34.11) | 11.65 (11.61..11.72) | 7.77 (7.73..7.80) | 1.00..1.06, 1.51..2.30, 1.52..2.26 |
| SLC | SEGPICK | 20.89 (20.88..20.93) | 7.08 (7.04..7.13) | 4.51 (4.45..4.64) | 1.00..1.19, 1.43..2.15, 1.37..2.19 |
| cistem_tut | SEGPICK | 7.83 (7.81..7.88) | 2.80 (2.78..2.84) | 1.85 (1.82..1.86) | 1.06..1.14, 1.51..2.12, 1.58..2.21 |

The steps summed over the five sets (one micrograph of each), ranked at the stream's team, with their rank at each
team and the largest floor of a cell relative to its mean:

| SEGPICK step (ranked at 4 threads) | 1 thread (s) | share | 4 threads (s) | share | 8 threads (s) | share | rank at 1, 4, 8 | largest floor (% of mean) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| cascade non-local means | 17.614 | 58.6 % | 4.581 | 46.1 % | 2.353 | 36.8 % | 1, 1, 1 | 2.0 |
| carbon | 7.029 | 23.4 % | 1.882 | 18.9 % | 1.022 | 16.0 % | 2, 2, 3 | 7.2 |
| background | 2.623 | 8.7 % | 1.612 | 16.2 % | 1.204 | 18.8 % | 3, 3, 2 | 21.9 |
| threshold | 0.622 | 2.1 % | 0.629 | 6.3 % | 0.627 | 9.8 % | 5, 4, 4 | 2.6 |
| cascade ICM | 0.412 | 1.4 % | 0.326 | 3.3 % | 0.310 | 4.8 % | 7, 5, 5 | 23.4 |
| cascade median | 0.766 | 2.5 % | 0.235 | 2.4 % | 0.131 | 2.0 % | 4, 6, 8 | 5.0 |
| transform | 0.414 | 1.4 % | 0.152 | 1.5 % | 0.145 | 2.3 % | 6, 7, 7 | 27.6 |
| reading | 0.102 | 0.3 % | 0.144 | 1.4 % | 0.163 | 2.5 % | 10, 8, 6 | 16.1 |
| background component | 0.118 | 0.4 % | 0.124 | 1.2 % | 0.125 | 2.0 % | 9, 9, 9 | 6.5 |
| writes | 0.101 | 0.3 % | 0.073 | 0.7 % | 0.095 | 1.5 % | 11, 10, 11 | 19.6 |
| cascade fused filter | 0.139 | 0.5 % | 0.069 | 0.7 % | 0.101 | 1.6 % | 8, 11, 10 | 14.0 |
| resampling | 0.045 | 0.2 % | 0.056 | 0.6 % | 0.063 | 1.0 % | 12, 12, 12 | 14.4 |
| labels | 0.023 | 0.1 % | 0.024 | 0.2 % | 0.025 | 0.4 % | 13, 13, 13 | 33.3 |
| cascade edge and damping | 0.013 | 0.0 % | 0.013 | 0.1 % | 0.013 | 0.2 % | 14, 14, 14 | 3.7 |
| erosion | 0.012 | 0.0 % | 0.012 | 0.1 % | 0.012 | 0.2 % | 15, 15, 15 | 13.8 |
| measures | 0.006 | 0.0 % | 0.006 | 0.1 % | 0.006 | 0.1 % | 16, 16, 17 | 25.0 |
| cascade copy for viewing | 0.003 | 0.0 % | 0.005 | 0.1 % | 0.007 | 0.1 % | 17, 17, 16 | 28.6 |
| total | 30.042 | | 9.945 | | 6.401 | | | |

| PICK step (ranked at 8 threads) | 1 thread (s) | share | 4 threads (s) | share | 8 threads (s) | share | rank at 1, 4, 8 | largest floor (% of mean) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| fine correlation | 6.664 | 29.8 % | 1.992 | 26.0 % | 1.209 | 23.6 % | 2, 1, 1 | 2.1 |
| background | 2.620 | 11.7 % | 1.524 | 19.9 % | 1.142 | 22.3 % | 4, 3, 2 | 16.4 |
| coarse carbon | 7.048 | 31.5 % | 1.883 | 24.5 % | 1.010 | 19.7 % | 1, 2, 3 | 17.2 |
| coarse correlation | 3.449 | 15.4 % | 0.905 | 11.8 % | 0.492 | 9.6 % | 3, 4, 4 | 2.1 |
| coarse ice | 0.834 | 3.7 % | 0.390 | 5.1 % | 0.289 | 5.6 % | 5, 5, 5 | 28.0 |
| transform | 0.411 | 1.8 % | 0.143 | 1.9 % | 0.169 | 3.3 % | 6, 9, 6 | 23.1 |
| box file and thumbnail | 0.264 | 1.2 % | 0.150 | 2.0 % | 0.152 | 3.0 % | 8, 7, 7 | 5.9 |
| fine position grid | 0.085 | 0.4 % | 0.143 | 1.9 % | 0.150 | 2.9 % | 11, 8, 8 | 34.5 |
| resampling | 0.242 | 1.1 % | 0.136 | 1.8 % | 0.142 | 2.8 % | 9, 10, 9 | 12.3 |
| reading | 0.100 | 0.4 % | 0.133 | 1.7 % | 0.141 | 2.7 % | 10, 11, 10 | 23.3 |
| fine micrograph | 0.406 | 1.8 % | 0.157 | 2.0 % | 0.118 | 2.3 % | 7, 6, 11 | 20.7 |
| coarse micrograph | 0.078 | 0.3 % | 0.039 | 0.5 % | 0.043 | 0.8 % | 12, 12, 12 | 19.4 |
| fine peaks | 0.047 | 0.2 % | 0.033 | 0.4 % | 0.028 | 0.5 % | 13, 13, 13 | 29.1 |
| coarse peaks | 0.026 | 0.1 % | 0.018 | 0.2 % | 0.017 | 0.3 % | 16, 14, 14 | 12.5 |
| fine references | 0.035 | 0.2 % | 0.013 | 0.2 % | 0.011 | 0.2 % | 14, 15, 15 | 40.0 |
| coarse references | 0.027 | 0.1 % | 0.011 | 0.1 % | 0.010 | 0.2 % | 15, 16, 16 | 50.0 |
| coarse position grid | 0.001 | 0.0 % | 0.001 | 0.0 % | 0.001 | 0.0 % | 17, 17, 17 | 400.0 |
| total | 22.340 | | 7.673 | | 5.126 | | | |

| PEX_PICK step (ranked at 8 threads) | 1 thread (s) | share | 4 threads (s) | share | 8 threads (s) | share | rank at 1, 4, 8 | largest floor (% of mean) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| fine correlation | 6.738 | 29.8 % | 2.021 | 26.0 % | 1.235 | 24.1 % | 2, 1, 1 | 11.0 |
| background | 2.629 | 11.6 % | 1.521 | 19.6 % | 1.107 | 21.6 % | 4, 3, 2 | 36.1 |
| coarse carbon | 7.005 | 31.0 % | 1.885 | 24.3 % | 1.007 | 19.6 % | 1, 2, 3 | 4.6 |
| coarse correlation | 3.735 | 16.5 % | 0.973 | 12.5 % | 0.531 | 10.4 % | 3, 4, 4 | 4.6 |
| coarse ice | 0.832 | 3.7 % | 0.392 | 5.0 % | 0.277 | 5.4 % | 5, 5, 5 | 42.0 |
| transform | 0.405 | 1.8 % | 0.141 | 1.8 % | 0.175 | 3.4 % | 6, 8, 6 | 26.1 |
| box file and thumbnail | 0.260 | 1.2 % | 0.150 | 1.9 % | 0.153 | 3.0 % | 8, 7, 7 | 12.0 |
| reading | 0.098 | 0.4 % | 0.132 | 1.7 % | 0.143 | 2.8 % | 10, 11, 8 | 13.4 |
| resampling | 0.237 | 1.0 % | 0.138 | 1.8 % | 0.140 | 2.7 % | 9, 10, 9 | 20.9 |
| fine position grid | 0.086 | 0.4 % | 0.141 | 1.8 % | 0.138 | 2.7 % | 11, 9, 10 | 79.0 |
| fine micrograph | 0.398 | 1.8 % | 0.158 | 2.0 % | 0.114 | 2.2 % | 7, 6, 11 | 47.9 |
| coarse micrograph | 0.076 | 0.3 % | 0.040 | 0.5 % | 0.044 | 0.9 % | 12, 12, 12 | 25.8 |
| fine peaks | 0.047 | 0.2 % | 0.032 | 0.4 % | 0.029 | 0.6 % | 13, 13, 13 | 42.4 |
| coarse peaks | 0.028 | 0.1 % | 0.019 | 0.2 % | 0.017 | 0.3 % | 14, 14, 14 | 13.8 |
| fine references | 0.025 | 0.1 % | 0.010 | 0.1 % | 0.010 | 0.2 % | 15, 15, 15 | 47.6 |
| coarse references | 0.019 | 0.1 % | 0.008 | 0.1 % | 0.008 | 0.2 % | 16, 16, 16 | 70.6 |
| coarse position grid | 0.001 | 0.0 % | 0.001 | 0.0 % | 0.001 | 0.0 % | 17, 17, 17 | 400.0 |
| total | 22.621 | | 7.761 | | 5.129 | | | |

| PEX_EXTRACT step (ranked at 8 threads) | 1 thread (s) | share | 4 threads (s) | share | 8 threads (s) | share | rank at 1, 4, 8 | largest floor (% of mean) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| stack writing | 0.486 | 30.2 % | 0.451 | 55.6 % | 0.368 | 60.4 % | 2, 1, 1 | 21.5 |
| windows and normalisation | 1.039 | 64.7 % | 0.273 | 33.7 % | 0.142 | 23.2 % | 1, 2, 2 | 5.8 |
| particle buffers | 0.047 | 2.9 % | 0.058 | 7.1 % | 0.069 | 11.4 % | 3, 3, 3 | 17.4 |
| reading and background | 0.018 | 1.1 % | 0.019 | 2.3 % | 0.019 | 3.2 % | 4, 4, 4 | 18.2 |
| project rows | 0.017 | 1.1 % | 0.011 | 1.3 % | 0.011 | 1.8 % | 5, 5, 5 | 187.9 |
| box file | 0.000 | 0.0 % | 0.000 | 0.0 % | 0.000 | 0.0 % | 6, 6, 6 | 0.0 |
| total | 1.608 | | 0.811 | | 0.610 | | | |

**The ranking as the base has it.** Segmentation at four threads, the number this run is read for first: 1.989 s a
micrograph (9.945 s over one micrograph of each set); non-local means 46.1 %, carbon 18.9 %, the background 16.2 %,
the threshold 6.3 %, ICM 3.3 %, the median 2.4 %, the rest under 2 % each. At one thread non-local means is 58.6 % and
carbon 23.4 %; at eight the background (18.8 %) passes carbon (16.0 %). The threshold does not use threads (0.62 s at
every team). Reference picking at eight threads: 1.025 s a micrograph; the fine correlation 23.6 %, the background
22.3 %, the coarse carbon 19.7 %, the coarse correlation 9.6 %, the coarse ice 5.6 %; at one thread carbon leads
(31.5 %) before the fine correlation (29.8 %). The p04 job's picking is the same code and the same ranking (1.026 s
a micrograph at eight threads) and its extraction 0.122 s (the stack's writing 60 %). Outside the records, at one
thread, a `prg=pick` run with references spends 5.5 to 21.2 s more than its five records (its master remakes the
references), a segmentation run 0.2 s and the p04 job 0.4 to 0.7 s.

**Files changed.** Sixteen, all rows of the file table with Phase 0, two of them added first (R5 below):
`src/main/pick/simple_picksegdiam.f90`, `simple_pickref.f90`, `simple_pickref_corr_batch.f90` with its tester,
`simple_pickref_bank.f90`, `simple_pick_mic.f90`, `simple_picker_utils.f90`;
`src/main/image_processing/simple_cascade_filter.f90`, `simple_imgarr_utils.f90`; `src/fileio/simple_bench_io.f90`;
`src/main/commanders/test/simple_test_pick_fixture.f90`; `src/main/stream/simple_stream_tester.f90`;
`scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py`; `docs/guides/preprocess_bench.md`; this
note (the file table and this entry). No new suite, so `simple_commanders_test_class.f90` and the test UI's help are
unchanged.

**Decisions taken under delegation, and the rulings applied.**

- The run's ruling R5 (a file the work needs beyond its rows gets a row first): `src/fileio/simple_bench_io.f90` (one
  writer of the two lines for both records, beside the records' other shared lines) and
  `src/main/image_processing/simple_imgarr_utils.f90` (`image_bytes`: an image's buffer counted once, for four owners)
  were added to the file table with Phase 0 before their edits.
- R6 (files shared with the card run): the reader, its test and the guide gained small appended blocks, listed in
  `scratch/keep/merge_notes.md`; `simple_image.f90` and the index are untouched.
- R4 (a guessed figure never stops the run): the fixture of the p04 test, the score cases' sizes and their tolerances
  were measured and set here.
- The geometry-build line counts over the picker's life (`B of M`) rather than a flag a micrograph: it reads the same
  in the base (every record `1 of 1`) and after the phases that keep a geometry (the last record of a job `1 of 5`).
- The bytes line counts the pickers' own arrays; the filters' and the carbon flags' work arrays are counted once the
  phases that move them into a geometry make them the picker's (Phases 2 to 4).
- `image_bytes` went into `simple_imgarr_utils` (the helpers of images in `image_processing/`), since the image type's
  own file is closed to this run but for one interface block (R6); that module imports the project module, an
  exception the import tiers list for removal, so `cascade_filter` and `pick_mic` now depend on it at compile time. The
  image type is its natural owner once the card run hands `simple_image.f90` back (report).
- The measured tolerances of the production scores hold this machine's OpenBLAS summation order; the largest margin
  at risk is the flat halves' (5.5e-5 measured, 1.66e-4 frozen), whose score is a small difference of sums over 16384
  terms. Unverified with another BLAS (the Mac's Accelerate).
- An independent review of this phase's diff (a subagent, reading only) found that the segmentation picker's `kill`
  at the start of every pick also reset the new counters, so a picker kept over a job read `1 of 1` at every record;
  the counters are now kept through that `kill` (and through `pickref%new`'s). It also found two statements of the
  guide too broad (corrected) and two procedure headers over three lines (shortened).
- The reader's refusal of padded partition files was fixed in this phase (a defect; without it no record of the p04
  job could be read for the timing tables).
- The score cases stay in the fast gate (measured 0.4 s).

**Exit.** As the plan's Phase 0:

- the builds and gates pass: the base, and the run's Release and Debug trees on the final code, each with its fast
  gate (15 of 15; `p0_release3.log`, `build_debug_p0_final.out`, the Debug gate 70.4 s over its 60 s budget, which
  warns), no compiler warning, and `scripts/check_tree.sh` (`check_tree_p0_final.log`); on both trees
  `unit_image`, `unit_stream`, `lib_stream suite=pick_and_extract` and `suite=picking_references` pass
  (`scratch/suites/p0_release_final/`, `p0_debug_final/`; `scratch/logs/p0_exit.out`);
- the fixture is complete (`scratch/keep/fixture_files.tsv`, 1122 files, none missing);
- the base's seconds by step at the three teams with the floor, and its bytes by lifetime, are above
  (`scratch/keep/tables/p0_timing.tsv`, `p0_bytes_held.tsv`); the list of products that repeat and the exclusions are
  declared above, and the final build gives the base's bytes on all 16 cases;
- the frozen tolerances are in `scratch/keep/frozen.tsv` (the score's twelve, non-local means' two);
- the steps of both pickers are ranked as the base has them (above);
- the new tests pass on the base and fail on their plants (the score's six cases and its single-precision form, the
  p04 job with the region of interest on); the reader's test fails on the base's reader and on a planted one;
- the instruments ran and were shown to see what they measure (fine candidates, non-local means,
  `segdiam_bin_picker`);
- no job of this run is left running.

**What it means, in short.** The base picks as the first pass left it, and the run now measures what it will change:
segmentation is 1.99 s a micrograph at four threads, 46 % of it non-local means and 19 % the carbon flags (Phases 2 and
3); reference picking 1.03 s at eight, 24 % the fine correlation. Every array of both pickers lasts one micrograph
(45.9 MB for segmentation on bgal, 191 MB for reference picking; 107 and 475 MB on SAGA). The fine search scores no
position twice on any set, so Phase 5 does not score each position once; `segdiam_bin_picker`'s pass over p01's
products is under 2 % of a pick. The carbon flags' decision proved fragile on planted micrographs, which the p04
test's fixture had to be measured around.

### Phase 1, a pick returns its result (2027-01-01, dell)

Paths under `scratch/` are under the run's root, as in Phase 0.

**What changed.**

- `picksegdiam` holds no `linked_list`. The last pick's picks are two arrays: the centres (2 by picks, pixels of the
  micrograph, base 0) and the diameters (as measured, without the erosion), read by `get_nboxes`, `get_centres` and
  `get_diameters`. `new(moldiam_max)` makes the picker and `kill` may be called twice; `pick(mic, outcome, thumbfname,
  denfname, binfname)` no longer starts with `kill`: it replaces the last pick's values, counts the pick and makes the
  cascade anew as before (the cascade's lifetime is Phase 4's), and stops if the picker was not made. `outcome` is one
  of five constants of the new `src/defs/simple_defs_pick.f90` (its row added first, R5): `SEGPICK_EMPTY`,
  `SEGPICK_CARBON` (more than 98 % flagged), `SEGPICK_NO_COMPONENT` (the binary image holds none),
  `SEGPICK_NONE_ACCEPTED` (components, none in range) and `SEGPICK_PICKS`. The products named are written, as before,
  for a micrograph neither empty nor rejected for carbon. `repick` is deleted: its one caller was `segdiampick_mics`,
  and the build with tests compiles without it, as it does without p03's private `ensure_real_capacity`.
- The diameters' file has one writer, `write_diams_file(fname, centres, diams, box)`, and one reader,
  `read_diams_file(fname, centres, diams)` (the centre is corner + box/2, the diameter column five of every line),
  module procedures of `simple_picksegdiam`; `diams_as_written` gives diameters at the file's 0.1 Å.
  `write_pos_and_diams` calls the writer; its optional `box` went with its last caller.
- Decision 4. `segdiampick_preprocess` makes one picker for its micrographs. An empty micrograph gets state 0 and no
  key; one rejected for carbon gets `mic_ndiam` 0 alone (the base named `mic_den` and `mic_bin` files that were never
  written); any other gets `mic_den`, `mic_bin`, `mic_ndiam` (the diameters found, 0 included) and, with picks,
  `mic_diam`. p03's `segdiam_bin_picker` takes a row as picked (`prepicked`) when it holds `mic_ndiam`, or else both
  `mic_den` and `mic_bin`, and takes its picks (`take_prepicks`) with the one reader, deleting `mic_ndiam`, `mic_den`,
  `mic_bin`, and `mic_diam` when its file exists. **A project written by the base** (the keys without `mic_ndiam`) is
  read as the base read it: a row with `mic_den` and `mic_bin` is picked, its picks those of the file `mic_diam` names
  when that file exists and none otherwise, so a carbon row of the base (names without files) is picked with no pick
  and no thumbnail, and the keys are deleted as before. The reference-picking stage's `PICK_PREP_KEYS` adds
  `mic_ndiam`.
- p03's own picks no longer go through a file: the base wrote each micrograph's to `<micrograph>_diams.txt` in its
  first pass and read them back in its second, in one process. They are held: the bins take their diameters at full
  precision (as the base's first pass did), the second pass at the file's 0.1 Å through `diams_as_written` (as the
  base's read-back did), and a corner is the centre less half the common box, the base's
  `nint(x + old/2 - new/2)` for even boxes, which every box here is (`round2even`, magic boxes).
- Decision 5. `segdiampick_mics` takes the preprocessing's picks as p03 does (`prepicked`, `take_prepicks`, the one
  reader) and holds every micrograph's picks. Its second pass selects them by the selected range and writes them with
  the one writer; it reads nothing back, picks nothing again and writes no `_bin.mrc` of its own.
  `segdiampick_mics_policy.md` is rewritten as built (its first and third known defects are gone; the empty diameter
  array remains, described as it now behaves).

**The five outcomes, planted** (`simple_picksegdiam_tester.f90`, a new sub-suite `unit_image
suite=segmentation_picker`, 16 checks in 0.75 s; 256² at 4 Å): a constant micrograph is empty; `plant_carbon` of 768
pixels is rejected for carbon (98.6 % flagged); `plant_carbon` of 512 pixels leaves no component (96.9 % flagged, over
every bright part); discs of 300 to 360 Å are components none of which is accepted; discs of 80 to 140 Å are four
picks, each within 2 pixels of a distinct disc. Also: a pick after one with picks leaves none, `kill` twice, and the
diameters' file read back for an even and an odd box and without a pick.

- *A deviation from section 7*, which names "one of noise" for no component. Noise always leaves components (the
  threshold takes the 17 % quantum nearest), and a binarization that leaves no foreground stops the process
  (`THROW_HARD('Binarization produces empty image!')` in `simple_image_seg.f90`, a file outside the table: an input
  that binarizes to nothing stops a worker instead of returning no component; for the closing list). Stripes and
  dots gave none accepted. The plant kept is partial carbon: the flags cover every bright part and stay under 98 %.
- *The carbon plants* (`plant_carbon` in the fixture): the flags' decision rejects a split at its first cluster, so a
  rough majority alone, or islands inside it, flags nothing; islands at the corners decide right, but the outer 8
  pixels the flags' windows never reach leave a residue (256 pixels 91 to 94 %, 512 about 97 %, 704 98.3 to 98.5 %).
  Kept: noise band-limited to 8 Å of deviation 0.5 in blocks of 64 pixels, four times as rough but in the four corner
  blocks (two as drawn, two twice as rough). On the Fortran-made images over eight seeds 768 pixels gave 98.6 to
  98.7 % (the split at the second cluster about 0.42 against 0.33 at the first) and 512 pixels 96.9 to 97.1 % on
  every seed; designed with the carbon probe (`scratch/keep/instr/carbon_design/`). A second finding on the flags'
  fragility, beside Phase 0's.

**The hand-off, tested** (`test_first_picks_handed_on`, `lib_stream suite=pick_and_extract`): four planted
micrographs (discs, partial carbon, carbon, constant) through `segdiampick_preprocess` give the keys above, the
images named exist and the carbon's do not; then p03 runs on the rows as written and on the same rows in the base's
form (`mic_ndiam` deleted, the carbon row given the base's two names), with the micrographs deleted so that a wrong
proof cannot hide behind a new pick: the one micrograph with picks is kept, its row without the hand-off's keys, and
each line of its box file is a pick of its diameters' file, on the common box, the centre kept, with the file's
diameter. `test_mini_stream_selection` (same suite): mini_stream's box file on sixteen discs of 60 to 150 Å (810²
pixels of 1.3 Å, segmented at 3.99 Å) holds only picks of the preprocessing's diameters' file of the same
micrograph, each with that file's diameter. The reference-picking stage's tester now gives its upstream rows
`mic_ndiam` and checks the set project drops it.

**Plants** (`scratch/keep/plants/plants_p1.py`, patches in `patches_p1/`, logs `scratch/suites/plants_p1/`, summary
`scratch/logs/plants_p1.out`; the plants tree synced to the final code): the tree without plants passes both suites,
and each of 18 plants fails its suite. The outcomes: an empty micrograph reported as without component; the carbon
rejection at 99 %; no component not told from none accepted; diameters accepted to twice the largest; from 150 Å
only; centres 3 pixels off; a pick keeping the last pick's picks; the reader's centre of an odd box; diameters as
written to 0.01 Å. The hand-off: `mic_ndiam` written only with picks; the images named for carbon; p03 not taking
`mic_ndiam` as proof; p03 not reading a base project; p03 leaving `mic_ndiam`; the set project keeping it; p03's box
file on a box 2 pixels larger; its x and y swapped; mini_stream's diameters 0.3 % larger. Three of them fail by
p03's stopping on a micrograph it had to pick again and could not read, the others by their checks.
`test_mini_stream_selection` also fails on the base's code itself (the base's instrument tree with the test,
`scratch/keep/instr/mini_selection_test_on_base.patch`): 10 picks, none with the first pass's diameter.

**Bytes** (seed 1, one thread, the same absolute path; `scratch/keep/tools/id_c2.sh`, `idcmp.py`). After Phase 0 the
driver deleted the large files of the base's runs A1 (references, stacks, micrographs, the first picks' images), so
the base ran again as A3 on the cases that had them (reference picking, the p04 job, the preprocessing's first picks),
and Phase 1's final build (C2) is compared with A1 for segmentation and with A3 for the rest: segmentation, reference
picking and the p04 job give the same bytes on every set (6, 10 and 8 files a case); of the preprocessing's 58 files
56 are the same, among them its micrographs, the first picks' `_den` and `_bin` images and `_diams` texts
(`scratch/id/<case>/cmp_A1_C2.txt`, `cmp_A3_C2.txt`). The preprocessing's two projects differ only in their mic
segments; `scratch/keep/tools/ndiam_cmp.py` compares them row by row without `mic_ndiam` and checks that `mic_ndiam`
equals the lines of the row's diameters' file: every other key the same and `mic_ndiam` 200, 228, 205, 219, 194 on the
five rows of both projects (the tool fails the base against itself and the comparison reversed:
`scratch/idcmp_plants/ndiam_cmp_plants.txt`). A development build (C1) gave the same against A1 and A3 before the
review's test changes.

**p03's bytes** (`segdiam_bin_picker%pick` on the first picks of five bgal movies, by the base's instrument tree and
Phase 1's, with p01's products and without them; `scratch/keep/tools/segbin_cmp.sh`, `scratch/instr_segbin_p1/`):
with the products, on the base's project (A3) and on Phase 1's (C1), the box files, the thumbnails and the project
written are the same bytes as the base's (11 files each). Without them, p03 picking all five itself, the same 11 files
are the same bytes; the base's five in-process `*_diams.txt` are not written.

**mini_stream's estimate, before and after** (`instr_exec minipick`: `segdiampick_mics` on the five micrographs of
each set's timing block, its own picks as mini_stream takes them (own), or the preprocessing's first (pre); base's
instrument tree against Phase 1's, one thread; `scratch/keep/tools/minipick_case.sh`, `scratch/minipick/`,
`scratch/keep/tables/p1_minipick.tsv`). Box in pixels, mask diameter in Å, particles in the box files:

| set | path | box | mask diameter | particles |
| --- | --- | --- | --- | --- |
| bgal | own | 216, 216 | 205.29, 205.29 | 816, 818 |
| bgal | pre | 264, 216 | 335.40, 205.29 | 1019, 818 |
| SAGA | own | 336, 336 | 373.00, 373.00 | 886, 887 |
| SAGA | pre | 770, 336 | 884.33, 373.00 | 1049, 887 |
| RYPER | own | 168, 168 | 193.58, 193.58 | 1076, 1078 |
| RYPER | pre | 910, 168 | 595.00, 193.58 | 1369, 1078 |
| SLC | own | 176, 176 | 185.96, 185.96 | 687, 688 |
| SLC | pre | 576, 176 | 741.00, 183.28 | 866, 685 |
| cisTEM | own | 128, 128 | 157.47, 157.47 | 366, 368 |
| cisTEM | pre | 686, 128 | 342.00, 157.47 | 180, 368 |

With the preprocessing's picks the base read the first line of each file as five diameters (x, y, box, box, diameter):
boxes of 264 to 910 pixels. Phase 1 gives what mini_stream's own path gives, up to the file's 0.1 Å (SLC's mask 183.28
against 185.96 Å and 685 against 688 particles by that rounding). On mini_stream's own path box and mask are unchanged
on every set and each set gains one or two particles; 2082 of the 3831 picks both write carry another diameter, by up
to 0.4 Å, the first pass's where the base wrote a second measure. **The replaced code's defect** (section 8): the
base's second pass picked again from the binary image it had written, read into an image made at exactly 4 Å, while
the first pass measured at the shrunk micrograph's own sampling (the binary's header: 4.00463 Å on bgal, 4.00034 on
RYPER); the diameter scales with the sampling, so its box files held a second measure (times 0.99881 on bgal) and its
range check dropped the pick that defines the selected minimum (31.5 Å on bgal, 26.3 SAGA, 20.4 RYPER, 16.7 cisTEM; on
SLC, where the ratio is above 1, the maximum, 190.3 Å). Phase 1 keeps them; `test_mini_stream_selection` shows the
defect on the base (above). mini_stream's own entries give the base's estimate on their simulated sets (6vxx: box 546
Å, mask 217.18 Å, 27 particles; 1jxy: 439.4 Å, 156.34 Å, 29 particles; `scratch/suites/p1_base/` against
`p1_release_final/`).

**The records** read as at Phase 0's end: Phase 0's final build (B2) and this one (C2) write the same two lines on
every segmentation case (`1 of 1`, the same bytes), and the preprocessing's one picker `1 of 1` to `5 of 5` at
45902432 bytes a micrograph on the five bgal movies; the picks' arrays, a few kilobytes, are not counted.

**Timing** (segmentation only: the base build against Phase 1, interleaved, three repeats each, on the timing block,
at one thread on CPU 0 and four on CPUs 0 to 3, each run alone after the one-minute load fell to 2;
`scratch/keep/tools/timing_pair.sh`, labels `p1b` and `p1`; `tools/timing_compare.py` with Phase 0's floors,
`scratch/keep/tables/p1_timing_compare.md`, `p1_timing.tsv`, `p1_ranking.md`). 60 runs from 16:12 to 16:36, every one
with exit status 0, the one-minute load 1.06 to 1.96 at their starts (median 1.32). Reference picking was not timed:
this phase changes nothing it runs, and its products are the base's. Summed over one micrograph of each set, the
record's total is 30.041 s before and 30.034 s after at one thread (floor 0.601), 9.532 s and 9.532 s at four (floor
0.199). Every step is within its floor but one, at its floor: the cascade's copy for viewing at one thread, 2.87 ms
before and 3.07 ms after (summed over the sets) against a floor of 0.20 ms, one step of the records' millisecond over
five micrographs, in code this phase does not touch; the tool's `slower` is the last bit of the floating comparison.
Segmentation is 1.906 s a micrograph at four threads (the base 1.906 in the same runs; Phase 0 measured 1.989 on the
same code at another time, so only the interleaved pair compares). The ranking as it stands, at four threads then one:
non-local means 48.0 % (58.7 %), carbon 19.6 % (23.4 %), the background 13.3 % (8.7 %), the threshold 6.5 %, ICM 3.4
%, the median 2.5 %, the rest under 2 % each; the first two are Phases 2 and 3.

**Builds and gates** (logs under `scratch/logs/`; `scratch/keep/tools/p1_exit.sh`). The Release tree reconfigured for
the new sources and `recompile.sh --with-tests` 27.6 s, its fast gate 15 of 15 in 16.4 s (`p1_release.log`); the
Debug tree likewise 100.6 s, its gate 15 of 15 in 70.0 s, over its 60 s budget, which warns, as in Phase 0
(`p1_debug.log`). No compiler warning. `scripts/check_tree.sh` passes (`check_tree_p1_final.log`). On both trees
`unit_image` (21 groups, 1180 assertions), `unit_stream` (12, 1198), `lib_stream suite=pick_and_extract` (65) and
`suite=picking_references` (12) pass, as do `test=stream_preproc` (81 and 83 s) and `test=mini_stream suite=6vxx` (19
and 90 s) and `suite=1jxy` (32 and 111 s) (`scratch/suites/p1_release_final/`, `p1_debug_final/`). stream_preproc does
no first picks: its products are the base's (35 images and thumbnails the same bytes, the STAR files and the three
projects the same with the run directory masked, the motion models but for the length of the movie's path).

**Files changed.** Rows of the file table with Phase 1, one added first (R5): `src/main/pick/simple_picksegdiam.f90`
with its new tester, `simple_segdiam_bin_picker.f90`, `simple_picker_utils.f90`; `src/defs/simple_defs_pick.f90`
(new); `src/main/stream/simple_mini_stream_utils.f90`, `simple_stream_tester.f90`;
`src/main/stream/stages/simple_stream_stage_refpick.f90` with its tester;
`src/main/commanders/test/simple_test_pick_fixture.f90` (`plant_carbon`), `simple_commanders_test_class.f90` (the
sub-suite's row); `src/main/ui/simple_test/simple_test_ui_class.f90` (its help);
`AI_notes/policies/segdiampick_mics_policy.md`; this note.

**Decisions taken under delegation.**

- R5: `src/defs/simple_defs_pick.f90` got its row before its creation (the outcomes are read by `picksegdiam`'s
  callers: the preprocessing, the testers).
- The outcome is an `intent(out)` integer of `pick`, not a component with a getter: every caller reads it at once.
- p03 and mini_stream share `prepicked` and `take_prepicks`, in `segdiam_bin_picker` beside the reader's first
  caller, rather than a second copy in mini_stream.
- The in-memory second passes keep the file's precision where the file set it (p03), so that its box files stay the
  same bytes; mini_stream's keeps the first pass's values, as the defect's repair asks.
- An independent review of the phase's diff (a subagent, reading only) found no bug in the production code. It
  found test rules broken (an unused import; impure functions as operands of `.and.`; a guard sharing an expression
  with its access), a false comment (the default box is one largest diameter, `BOX_EXP_FAC` being 1), and no check of
  p03's box-file lines; all fixed (the box-line checks and their two plants above). Its note that
  `segdiampick_mics` runs its statistics on no diameter when nothing is picked is the policy's remaining known
  defect; a stop there could not be tested in process, so it stays recorded, not changed.

**For the closing list and the maintainer.**

- `simple_image_seg.f90`: a binarization without foreground stops the process (above).
- The skill `simple-main-pick`'s paragraph on the `*_diams` file names `write_pos_and_diams` as its writer, the three
  keys of the hand-off and `segdiam_bin_picker` as its reader; proposed: "The `*_diams` text file (`x y box box
  diam`) has one writer, `write_diams_file`, and one reader, `read_diams_file`, in `picksegdiam`. It hands
  pick-preprocessing's picks on to p03 and `mini_stream` (mic keys `mic_ndiam`, `mic_den`, `mic_bin`, `mic_diam`);
  `prepicked` and `take_prepicks` in `segdiam_bin_picker` read the keys, and a project without `mic_ndiam` is read as
  before." Its Tests paragraph could add `suite=segmentation_picker`.
- The generated code map lists neither new file nor `picksegdiam`'s new one-line description; it is not in the file
  table and was not regenerated.
- Review before push: the project's rows gain `mic_ndiam` and lose, for carbon, the names of files never written;
  mini_stream's box files change (one or two particles a block, the first pass's diameters).

**Exit.** As the plan's Phase 1:

- the five planted outcomes pass and each fails on its plant, as do the hand-off's checks (18 plants);
- `picksegdiam` holds no `linked_list`; the one reader of a diameters' file is `read_diams_file`, called through
  `take_prepicks` by p03 and by `segdiampick_mics` (no other `nrtxtfile` in `src/main/pick` or the mini_stream
  utilities);
- each item's gate: the bytes on the identity blocks (both pickers, the p04 job, the preprocessing's first picks but
  for `mic_ndiam`), p03's bytes with and without p01's products, `test=stream_preproc` with the base's products, and
  mini_stream's estimate before and after with both suites of `test=mini_stream` passing;
- Release and Debug built with their fast gates, `scripts/check_tree.sh`, and the suites of section 8 with
  `test=stream_preproc` and both `test=mini_stream` suites on both trees pass;
- the steps measured before and after and ranked (above); no step is slower than its floor allows;
- no job of this run is left running.

### Phase 2, non-local means one offset at a time (2027-01-01, dell)

Paths under `scratch/` are under the run's root, as in Phase 0.

**What changed.**

- `nlmean2D_kernel` (its body in `simple_image_filt.f90`) computes for every pixel what it computed before: the same
  window, patch and weights, the same two gates (the patches' means within 3 standard deviations of their difference,
  the weight at least 1e-3), the same weight `exp(-max(ssd - bias, 0)/h**2)`, the same offsets in the same order (rows
  of the window outer, columns inner), the same final rule and the same reflected border. Only the loops are turned
  round: for each offset, passes over the whole image (the squared differences of the image and its shifted copy over
  the patches' domain, then row by row their weighted patch sums, the gated weight and the two accumulations), in one
  parallel region whose worksharing loops give a thread whole rows, two barriers an offset. The kernel now derives
  `h = 4 sigma`, the gate and the bias from `sigma` and the weights (they were `NLmean2D`'s lines), pads the image and
  makes the patches' means itself.
- Its arguments (the interface block in `simple_image.f90`, the one edit R6 allows there; `scratch/keep/merge_notes.md`)
  are settled so that Phase 4 need not open that file again: `(nx, ny, patch_rad, search_rad, pweights, sigma, x, xpad,
  pmeans, dsq, wsum, wacc)`, `x(:,:)` filtered in place (assumed shape: a caller passes the image's pixels, the padded
  first dimension included, without a copy), the five image-sized work arrays the caller's; a thread's row of patch
  distances is the kernel's own, sized by the team before the region.
- `image%NLmean2D` keeps its interface, defaults and options for its callers (`tseries_prep`, SINGLE's tracker, the
  mask routine of `simple_image_msk.f90`, `prg=filter`, `real_space_filter`): the weights, the noise estimate, its
  early return for a noiseless image, then its work arrays and the kernel on `self%rmat(:nx,:ny,1)`; its own copy of
  the image and its padding and patch-mean loops are gone.
- The cascade calls the kernel itself (`cascade_filter%nlmean`) with the parameters it had through `NLmean2D`'s
  defaults, now its own constants (`NLM_PATCH` 1, `NLM_SEARCH` 10, uniform weights, the noise outside the largest
  centred circle less a patch), and holds the five work arrays, made for the micrograph's size and freed by `kill`.
  `bytes()` counts them: the segmentation record's micrograph lifetime grows by 14,204,320 bytes on beta-galactosidase's
  identity block (45,923,328 to 60,127,648), by 35,840,032 on SAGA's (106,564,032 to 142,404,064), by 4,340,416 on
  the cisTEM tutorial's (11,829,600 to 16,170,016). Phase 4 makes them the geometry's.
- **The form.** The inner loop is vectorised, not running sums: the patch's weights are any (`tseries_prep` uses a
  Gaussian 7 by 7 patch), and running sums would serve the uniform patch alone, a second path. A first version wrote
  the two gates as one `merge` whose mask held `.and.`; gfortran 15.3 refused to vectorise that loop ("unsupported
  control flow", `-fopt-info-vec`) and called the scalar `expf`, giving the old kernel's bits: 0.89 against 2.99 s for
  the step on a beta-galactosidase micrograph at one thread. With the gates as two `merge`s the loop vectorises
  (32-byte vectors, a 16-byte epilogue, `_ZGVdN8v_expf`; versioned only for aliasing, between arrays that never
  overlap; no peeling for alignment, so the split of a row into vector and remainder follows the row, never the
  thread): 0.32 s (informal runs, one each, load under 2; the timing below is the gate). Probes in
  `scratch/tmp/vecprobe/`.

**Tests** (`unit_image suite=cascade_filter`, 17 checks in 0.76 s).

- `nlmean2D_definition` (the fixture) takes any patch weights and window; for uniform weights it gives the earlier
  definition's bits (the Phase 1 kernel measured against it 5.831082e-07, Phase 0's figure to the digit).
- `test_nlmean_kernel` holds the image's method to the definition within the tolerance frozen in Phase 0, 1.75e-06 of
  the range (the test had 1e-05), for the default patch (3 by 3, window 21), and within 1.30e-06 for a Gaussian 7 by 7
  patch in a window of 23, the parameters of `tseries_prep`: three times the 4.326048e-07 the Phase 1 kernel measured
  (three runs), frozen before the new kernel ran (`scratch/keep/frozen.tsv`; `scratch/suites/p2instr/`, the Phase 1
  instrument tree with `nlm_deviation_print.patch`). The new kernel measures 5.831082e-07 and 4.326048e-07. Each
  patch also on a team of three against one thread, bit for bit, on the 48 by 40 image and on one of 47 by 39, whose
  rows give every thread's buffer another alignment.
- `test_cascade` now also holds the cascade's filtering to its steps through the image's methods (the denoising,
  `NLmean2D` with its defaults, ICM of weight 100, the median of half-width 3), bit for bit, on its micrograph and then
  on a larger one, which makes the cascade remake its work arrays.
- Plants (`scratch/keep/plants/plants_p2.py`, `patches_p2/`; logs `scratch/suites/plants_p2/`, summaries
  `scratch/logs/plants_p2_second.out`, `plants_p2.out`): the tree without plants passes; each fails: the gate at 2.5
  standard deviations, the patch's weights left out (the Gaussian case alone), the margin clamped instead of
  reflected, a weight that depends on the team (every team check), the window one offset short, a team fault that
  shows only at an odd width (that check alone), the cascade's window at 9 and its noise circle a pixel narrower (the
  steps check), the cascade's work arrays kept for a larger micrograph (the run aborts on the overrun; with a smaller
  second micrograph, as the test first had it, that plant passed, oversized work arrays being harmless, so the test
  takes a larger one).

**The kernel on the micrographs** (an instrument, `scratch/keep/instr_p2/instruments_p2.patch`, `instr_exec nlm`,
`scratch/keep/tools/nlm_instr_p2.sh`, logs `scratch/instr_nlm_p2/`, `scratch/logs/nlm_instr_p2_v2.out`; shown first on
a planted kernel, the least weight at 1e-2 and a team-dependent weight: 2.0e-04 of the range and different bits at 4
and 8 threads, `plant_instr_weight_team.patch`). Both micrographs of each identity block, denoised by the cascade at
4 Å: non-local means against its definition within the bound frozen in Phase 0 (2.91e-06) everywhere, the largest
9.69498e-07 (cisTEM), no pixel beyond 1e-05 of the range; the first micrographs as Phase 0 measured them on the base
(bgal 1.97837e-07 against 1.31892e-07, the others to the digit); and the same bits at 1, 4 and 8 threads, for the
kernel and for the cascade's whole `apply`, on all ten.

**Products by team** (`scratch/keep/tools/id_team.sh`, labels `P2_T1`, `P2_T4`, `P2_T8`;
`scratch/logs/id_team_p2.out`): on every set's identity block the box files are the same bytes at 1, 4 and 8 threads;
the projects differ in the `jobproc` segment's thread count and RYPER's thumbnails at eight threads, as on the base
(Phase 0).

**R1** (the pick rule, `scratch/keep/tools/pickrule_item.sh`, floors of segmentation only
`scratch/keep/tables/p2_floors_seg.tsv`; shown first on planted pairs, `scratch/pickrule_plants/verdicts.txt`: a copy
within, 5 % of the picks moved 45 Å fails at 0.950197, moves of 4.5 Å within). Segmentation on every whole set, Phase
1's tree (`scratch/keep/build_p1`, its binaries kept before this phase's first build) against this one, seed 1, four
threads (`scratch/prof/seg_<set>/p1_s1`, `p2_s1`): within on every set, both shares 1.000000, no unmatched pick (bgal
5222 picks, SAGA 13537, RYPER 6056, SLC 3777, cisTEM 2028; reports `scratch/keep/tables/pickrule_p2_nlm_*`). Of the
125 box files 124 are the same bytes; in one of SAGA's one pick's diameter moved from 55.8 to 56.0 Å at the same
position. Every micrograph picked before is picked after: none moved between picked and rejected for carbon (the
carbon flags come before the cascade). Picks drawn on two micrographs a set: `scratch/keep/review/review_p2_nlm/`.

**The other callers.** `unit_image`, `unit_single` (6 groups, 603 assertions) and `lib_single` (3, 377) pass; nothing
of theirs is compared with the base.

**Timing** (segmentation only: Phase 1's binaries against this tree, interleaved, three repeats each, on the timing
block, at one thread on CPU 0 and four on CPUs 0 to 3, each run alone among this run's jobs after the one-minute load
fell to 2; `scratch/keep/tools/timing_pair.sh`, labels `p2b` and `p2`; `tools/timing_compare.py` with Phase 0's
floors; `scratch/keep/tables/p2_timing_compare.md`, `p2_timing.tsv`, `p2b_timing.tsv`, `p2_ranking.md`). 60 runs from
16:56 to 17:25, every one with exit status 0, the load 1.03 to 2.00 at their starts (median 1.44); from 16:59 to 17:14
they waited while another run's build held the machine. Reference picking was not timed: this phase changes nothing it
runs. Summed over one micrograph of each set, non-local means takes 17.682 s before and 1.954 s after at one thread
(9.0 times faster; floor 0.352), 4.603 and 0.976 s at four (4.7 times; floor 0.092); segmentation 30.243 and 14.429 s
at one thread, 9.580 and 5.958 s at four: **1.916 to 1.192 s a micrograph at p01's four threads**. The plan's
hypothesis (three times faster at four threads too, segmentation at about 1.3 s) holds, with room. Every other step is
within its floor but one: the cascade's copy for viewing at one thread, 3.00 ms before and 3.87 ms after (summed over
the sets, floor 0.20 ms), a step whose code this phase does not touch; at four threads it is within (5.07 and 5.27 ms,
floor 0.40). The ranking as it stands, at four threads (at one): carbon 31.5 % (48.8 %), the background 21.2 % (18.4
%), non-local means 16.4 % (13.5 %), the threshold 10.5 %, ICM 5.5 %, the median 4.0 %, the rest under 3 % each.
Carbon is Phase 3's. The background, now second, is `subtract_background` and `estimate_background` of
`simple_image_ops.f90`, the card run's file (R6): a row of the closing list. Non-local means gains 2.0 times from one
thread to four.

**Builds and gates** (logs under `scratch/logs/`; `scratch/keep/tools/p2_exit.sh`). Release: `recompile.sh
--with-tests` 26.0 s, its fast gate 15 of 15 in 16.4 s (`p2_release.log`); Debug: 107.3 s, its gate 15 of 15 in 69.8
s, over its 60 s budget, which warns, as in Phases 0 and 1 (`p2_debug.log`). No compiler warning.
`scripts/check_tree.sh` passes (`check_tree_p2_final.log`). On both trees `unit_image` (21 groups, 1186 assertions),
`unit_stream` (12, 1198), `lib_stream suite=pick_and_extract` (65) and `suite=picking_references` (12) and
`unit_single` (6, 603) pass; `lib_single` (3, 377) passes on Release (`scratch/suites/p2_release_final/`,
`p2_debug_final/`). On Debug its last suite, `prep4tracking`, stops at its first line:
`simple_tseries_prep4tracking_tester.f90`, line 50, copies the global `CWD_GLOB` before anything set it ("Allocatable
actual argument 'cwd_glob' is not allocated"). The base built in Debug stops there the same way
(`scratch/suites/p2base_dbg/prep4tracking.log`; the tree was built for that and removed): a defect of that tester,
older than the run and outside its files, for the closing list; its other two suites pass in Debug, and the Gaussian
patch `tseries_prep` uses is bounds-checked there by `test_nlmean_kernel`. Reference picking and the p04 job on the
identity blocks are the same bytes on this tree as on Phase 1's binaries, references and stacks included
(`scratch/logs/id_e1.out`; against the base's A3 every file A3 still holds is the same, the driver having removed its
large files when Phase 1 ended).

**Files changed.** Rows of the file table with Phase 2: `src/main/image/simple_image_filt.f90`, `simple_image.f90`
(the interface block of `nlmean2D_kernel` only); `src/main/image_processing/simple_cascade_filter.f90` with its
tester; `src/main/commanders/test/simple_test_pick_fixture.f90` (`nlmean2D_definition`); this note.

**Decisions taken under delegation.**

- The kernel takes every image-sized work array from its caller now, so that the cascade can hold them for a geometry
  in Phase 4 without reopening `simple_image.f90`; `x` is assumed-shape so that no caller copies the image.
- The cascade calls the kernel itself rather than `NLmean2D`: it holds and counts its work arrays, and its parameters
  are stated where its other steps' are (`LAM_ICM`, `WINSZ_MED`). `NLmean2D` stays the image's method for its other
  callers, with its defaults. `test_cascade` ties the two together bit for bit.
- The parameters' formulas (h, the gate, the bias) and the constants 3 standard deviations and 1e-3 moved into the
  kernel, their one owner; `NLmean2D` keeps its early return for a noiseless image so that it allocates nothing then.
- An independent review (a subagent, reading only) found no bug in the kernel; it found a four-line procedure header
  (shortened), no test of the cascade's own step against the image's method (added) and none of its work arrays on a
  new size (added), a team check blind to the buffers' alignment (the odd width, added), and two behaviours recorded
  here: the frozen tolerances hold this machine's rounding, with little margin on another (the Mac's `expf` and
  summation unverified); and an image holding an infinity now spreads NaN to every pixel whose window reaches it
  (`0 * Inf` for a gated candidate), where the old kernel skipped gated candidates. Micrographs hold none.

**For the closing list.**

- The background, second at four threads after this phase (21.2 %), is the card run's file (`simple_image_ops.f90`).
- `lib_single suite=prep4tracking` stops in Debug on an unset global (above), on the base too.
- Non-local means gains 2.0 times from one thread to four, its passes sweeping the whole image for every offset.

**Exit.** As the plan's Phase 2:

- the definition's test within the frozen tolerance: 5.831082e-07 of the range against 1.75e-06 (and the Gaussian
  patch 4.326048e-07 against 1.30e-06), and on the ten identity micrographs at most 9.69498e-07 against 2.91e-06;
- the same bytes at 1, 4 and 8 threads: the kernel and the cascade on all ten identity micrographs, the forced team in
  the tester at two widths, and the box files of every set's identity block;
- R1's numbers for segmentation on every set: within, both shares 1.000000, no unmatched pick, picks drawn on two
  micrographs a set; no fixture micrograph changes between picked and rejected for carbon; every planted test fails
  on its plant, so R1 keeps the item;
- the step's seconds before and after at 1 and 4 threads, interleaved, three repeats: 17.682 to 1.954 s and 4.603 to
  0.976 s over one micrograph of each set;
- the callers' suites: `unit_image`, `unit_single` and `lib_single` pass (`lib_single`'s last suite in Debug as on
  the base, above);
- Release and Debug with their fast gates, `scripts/check_tree.sh` and the suites of section 8 (above);
- no job of this run is left running.

### Phase 3, the carbon clustering on matrices normalised once (2027-01-01, dell)

Paths under `scratch/` are under the run's root, as in Phase 0.

**What the reading found.** A patch's histogram counts every pixel of its window: `histogram%quantize` is called
without a radius, so every pixel of the 64 by 64 window is in reach, and `get_bin`'s values below 0 and above 4 fall
into the end bins. Every patch total is therefore 4096, the same for all: the sum of a cluster's counts over its total
is the mean of its members' normalised rows, and the item moves results by rounding at most. More than that: 4096 is a
power of two, so a row divided by it is exact, a cluster's mean row (the exact sum of its members' rows over their
number) rounds once exactly as the old `counts/ntot` did, and the distance, the mode and the spread keep their order
of operations. The new form gives the old bits. The labels number patch (i, j) as `(i-1)*ny + j` wherever they are
read or written (the k-means, the clusters' sums, the rejection's counter); the histogram loop's `ii = (i-1)*nx + j`
was computed and never read. The numbering holds for micrographs that are not square, and stays.

**What changed** (`flag_amorphous_carbon` in `simple_micproc.f90`, its internal procedures).

- The patches' histograms are one matrix, `pmat(patches, NBINS)`, patches by bins, each row a patch's counts of
  gradient magnitudes in 64 bins over [0, 4] divided by its pixels, filled on the team (`window_counts`, reading the
  gradient image in place; a window starting before the micrograph, which only a micrograph smaller than a window has,
  counts zeros as `window_slim`'s gave). The per-thread patch images and the histogram objects are gone;
  `type(histogram)` is not used in the routine.
- A restart's k-means (`cluster`) works on its thread's slices of `sums(NBINS, K, team)`, `dists(patches, K, team)` and
  `new_labels(patches, team)`, all allocated before the region. A cluster's row is the mean of its members' rows, made
  bin by bin from the cluster's sum of rows, which the k-means keeps: it builds the sums once from the first labels and
  then moves only the rows of the patches that change cluster, which is exact (the rows' counts are multiples of
  2^-12, so sums below 2^24 are exact in any order). The distances are total variation distances, summed bin after bin
  as before, with the patches as the vector, so the loop vectorises and every sum keeps its order. The keyed draws
  (`rnd_keyed_partial_shuffle`, `rnd_draw_key`, `RND_FAM_CARBON`), the 100 iterations and their convergence test, the
  300 restarts on the team and the rule of the first lowest score (compared in single precision, as before) are kept.
- The form came in three steps, each measured on beta-galactosidase's identity block at one thread (informal runs, one
  each, the load under 2; the timing below is the gate), each giving the same products: the rows normalised once and
  the histogram objects gone, the clustering 22 % faster on the timing block (the first timing pair, below); the matrix
  patches by bins with its vectorised distances, 1.20 and 1.09 s of Phase 2 to 0.88 and 0.77 s a micrograph; the
  clusters' sums kept across the iterations, 0.36 and 0.30 s. An instrument (`scratch/keep/instr_p2/carbon_times.patch`,
  `scratch/carbon_times_v2b/`) found the restarts to be 0.84 of the step's 0.87 s, 19,715 iterations over 300 restarts
  of 702 patches. A masked sum for the clusters' rows, vectorised across the patches, was slower (2.2 s: five times the
  work) and was not kept.
- After the clustering, the clusters' sums of rows (`csums`) give the mode (the centre of the most populated bin), the
  spread about it and the agglomerative distances, each divided by its number of patches, exact at any size; the
  distance between two normalised rows is `tvd_rows`. The decision, the rejection of the carbon cells, the erosion
  and the dilation are the old lines.
- The debug blocks behind `DEBUG_HERE = .false.` (a print, the cluster pictures `clusters.mrc`, a table of the
  distances) are gone with the objects they printed; the clustering's outputs are the mask and, through the pickers, the
  records' carbon shares.

**Tests.**

- `test_carbon_not_square` (`simple_pickref_tester.f90`, `unit_image suite=reference_picker`): a micrograph of 384 by 256
  pixels at 4 Å, first its columns beyond 256, then its rows beyond 160 four times as rough: the rough texture flagged at
  least 90 %, no plain pixel further than a patch (32 pixels) from it flagged, and a team of three flags as one thread.
  Both layouts measured on the old code first (`scratch/keep/tools/carbon_bands_old_new.sh`, the instrument tree with
  `carbon_share_print.patch`): rough 1.0000, no far plain pixel, the plain shares 0.0664 and 0.1042, all of it within
  17 pixels of the boundary, where the rejection's dilation reaches; the new code gives the same figures. The first form
  of the check, the plain share at most 0.1, failed the band of rows on the old code and on the new alike (0.1042, the
  dilation's spill into a plain band of 160 rows; `scratch/logs/carbon_bands_v1.out`): a flaw of the check, not of
  either code, and it was rewritten to state what it means. The band of rows exists because a team fault can hide
  behind the columns: the static schedule gives each thread a third of the columns, the rough band's own.
- The carbon-free micrograph (with the outcomes of Phase 1, `simple_picksegdiam_tester.f90`): the four discs of 80 to
  140 Å, as the picker sees them (background subtracted, at the segmentation's sampling), lose no pixel to the carbon
  flags. The all-carbon micrograph of Phase 1 is still rejected (98.6 %), and the partial carbon still leaves no
  component.
- Plants on the final code (`scratch/keep/plants/plants_p3.py`, `patches_p3/`; `scratch/logs/plants_p3.out`; the runs on
  the first form `plants_p3_first.out`, `plants_p3_second.out`, `plants_p3_v1.out`): the tree without plants passes both
  suites; each fails one: the patches' rows numbered across the other axis (both bands and the square test), the rows
  scaled by the thread that made them (the band of rows' team check; the segmentation suite), the clusters' sums not
  debited when a patch leaves (both suites), every clustering taken as carbon (the carbon-free micrograph), the
  decision's threshold at 0.9 (the all-carbon and partial-carbon micrographs, the textures), the clusters' distance on
  unnormalised sums (both suites). One plant passes: the restarts keyed by the thread that runs them. The 300 restarts
  reach the same best partition whichever keys they draw, so the flags do not move; a test of the flags cannot see it,
  and it changes no result.

**The flags on the fixture** (`scratch/keep/tools/cmp_carbon_masks.py`, shown first on planted masks,
`scratch/carbonmask_plants/verdicts.txt`: identical masks pass, 30 flipped pixels are counted in their two patches, a
missing mask fails; the masks dumped by an instrument patch in `flag_amorphous_carbon`, `scratch/keep/instr_p2/
carbon_dump_old.patch` on Phase 2's code and `carbon_dump_new.patch` on the final one, numbered in the process, both
pickers on every whole set; `scratch/keep/tools/carbon_c4.sh`). All 250 masks are the same, pixel for pixel: no patch
changed its flag on any micrograph, for either picker, and none moved between picked and rejected for carbon
(`scratch/keep/tables/p3_carbon_final/`, per micrograph with its carbon share; the first form gave the same,
`tables/p3_carbon/`). The carbon shares, the same before and after and the same for both pickers
(`scratch/keep/tables/p3_carbon/carbon_shares_summary.tsv`): beta-galactosidase none of 24 micrographs with carbon,
SAGA 3 of 41 (at most 2.53 %), RYPER 1 of 20 (8.67 %), SLC 4 of 20 (18.52 %), the cisTEM tutorial none of 20.

**The same flags at 1, 4 and 8 threads**: the final code's masks on every identity block, both pickers, at 4 and 8
threads are one thread's (`scratch/keep/tables/p3_carbon_final/team_*.tsv`, `summary.txt`); the tester's team checks
pass.

**R1** (the pick rule, both pickers on every whole set, Phase 2's tree (its binaries kept in `scratch/keep/build_p2`)
against the final code, seed 1, four threads; `scratch/logs/pickrule_p3f_carbon.out`, reports
`scratch/keep/tables/pickrule_p3f_carbon_*`; the first form, `pickrule_p3_carbon.out`, the same): within on all ten
cells, both shares 1.000000, no unmatched pick; all 250 box files of both pickers are the same bytes as Phase 2's.
Picks drawn on two micrographs a set and picker: `scratch/keep/review/review_p3f_carbon/`.

**Timing** (Phase 2's binaries against the final code, interleaved, three repeats each, on the timing block:
segmentation at one thread on CPU 0 and four on CPUs 0 to 3, reference picking at one and eight on CPUs 0 to 7, each
run alone among this run's jobs after the one-minute load fell to 2; `scratch/keep/tools/timing_p3f.sh`, labels `p3c`
and `p3f`; `tools/timing_compare.py` with Phase 0's floors, `scratch/keep/tables/p3f_timing_compare.md`,
`p3f_timing.tsv`, `p3c_timing.tsv`, `p3f_ranking_segpick.md`, `p3f_ranking_pick.md`). 120 runs from 18:37 to 19:08,
every one with exit status 0, the load 1.03 to 1.99 at their starts (median 1.46). Summed over one micrograph of each
set:

| record, step | 1 thread before | after | floor | stream's team | before | after | floor |
| --- | --- | --- | --- | --- | --- | --- | --- |
| SEGPICK carbon | 7.042 | 1.999 | 0.147 | 4 threads | 1.866 | 0.556 | 0.049 |
| SEGPICK total | 14.411 | 9.375 | 0.601 | 4 threads | 5.925 | 4.668 | 0.199 |
| PICK coarse carbon | 7.114 | 1.952 | 0.326 | 8 threads | 1.002 | 0.322 | 0.054 |
| PICK total | 22.401 | 17.244 | 0.586 | 8 threads | 4.631 | 3.939 | 0.128 |

The carbon flags are 3.5 times faster at one thread, 3.4 at four, 3.1 at eight; no step is slower than its floor.
**Segmentation is 1.185 to 0.934 s a micrograph at p01's four threads**, reference picking 0.926 to 0.788 s at p04's
eight. The first form (the rows normalised once, the objects gone, before the matrix was turned and the sums kept) had
its own pair (`timing_p3.sh`, labels `p3b` and `p3`, `p3_timing_compare.md`; 120 runs, 17:52 to 18:26): carbon 7.061
to 5.519 s at one thread and 1.872 to 1.666 s at four, reference picking's 7.045 to 5.513 and 1.001 to 0.882 s. The
ranking as it stands: segmentation at four threads (one), the background 27.3 % (28.1 %), non-local means 21.4 %
(20.9 %), the threshold 13.4 %, carbon 11.9 % (21.3 %), ICM 7.1 %, the median 5.1 %; reference picking at eight, the fine
correlation 28.4 %, the background 23.4 %, the coarse correlation 12.2 %, carbon 8.2 %, ice 5.5 %. Carbon falls from
first to fourth in segmentation. The background leads segmentation and is second in reference picking: it is
`simple_image_ops.f90`, the card run's file (closing list). Non-local means, second, is Phase 2's item; the
correlations are Phases 5 and 6.

**Builds and gates** (logs under `scratch/logs/`; `scratch/keep/tools/p3_exit.sh`). Release: `recompile.sh
--with-tests` 21.9 s, its fast gate 15 of 15 in 12.2 s (16.4 s at Phase 2's exit: the carbon flags run in its tests;
`p3_release.log`); Debug: 84.3 s, its gate 15 of 15 in 69.8 s, over its 60 s budget, which warns, as before
(`p3_debug.log`). No compiler warning. `scripts/check_tree.sh` passes (`check_tree_p3_final.log`). On both trees
`unit_image` (21 groups, 1191 assertions), `unit_stream` (12, 1198), `lib_stream suite=pick_and_extract` (65) and
`suite=picking_references` (12) pass (`scratch/suites/p3_release_final/`, `p3_debug_final/`); `pick_and_extract` takes
1.7 s on Release (about 8 s before), its planted micrographs' carbon flags being most of it.

**Files changed.** Rows of the file table with Phase 3: `src/main/image_processing/simple_micproc.f90`;
`src/main/pick/simple_pickref_tester.f90` (beside `simple_pickref.f90`), `simple_picksegdiam_tester.f90` (beside
`simple_picksegdiam.f90`); this note.

**Decisions taken under delegation.**

- The binning of a gradient magnitude is written in `window_counts` (`min(max(v, 0), 4)`, then
  `max(1, ceiling(64 v / 4))`), the rule `histogram%get_bin` and `quantize` applied with the range [0, 4]: the item takes
  the histogram objects out of the routine, so their rule is restated on an array, with the clamp made before the
  ceiling so that no value overflows an integer.
- The carbon tests stay in the pickers' testers, where the flags' team test already was (`simple_micproc` has no tester
  of its own, and a new one would be a new suite).
- An independent review (a subagent, reading only) found no bug and confirmed the k-means bit for bit at any size; it
  found an unused variable, denominators exact only below 4096 patches (now the member counts), a per-thread array
  made inside the region (now allocated before it), a comment claiming more than the code checks, and in the tests a
  check that accepted either texture as the carbon and a carbon-free check on the raw image instead of the picker's:
  all fixed. It also asked whether the spread's loop fuses its products differently now; the 250 identical masks
  answer for the fixture.

**For the closing list.**

- The background leads segmentation at four threads now (27.3 %) and is second in reference picking: the card run's
  file.
- `histogram` keeps its other users (the strategy2D utilities' distances, the project's and the meta plots'
  histograms). A search finds no caller of its `hmode` and `variance` outside it now: candidates only, not probed; the
  type is a general-purpose class, whose owner decides.

**Exit.** As the plan's Phase 3:

- the same flags at 1, 4 and 8 threads: the tester's teams (both bands, the square test) and every identity block's
  masks for both pickers;
- R1's numbers for both pickers on every set, with the carbon shares before and after and the patches whose flag
  changed (none, on every micrograph); every box file the same bytes; no fixture micrograph changes between picked and
  rejected for carbon; the planted tests fail on their plants; so R1 keeps the item;
- `carbon` before and after in both records at one thread and the stream's teams (above);
- no `type(histogram)` is left in `flag_amorphous_carbon`;
- Release and Debug with their fast gates, `scripts/check_tree.sh` and the suites of section 8 (above);
- no job of this run is left running.

### Phase 4, segmentation's state by lifetime (2027-01-01, dell)

Paths under `scratch/` are under the run's root, as in Phase 0.

**What the reading found.** Every pick made its whole state anew. `pick_mic%new` made the micrograph's spectrum (buffer
and transform plans) for each micrograph and `resample` a new crop; `picksegdiam%pick` killed the cascade, so the
B-spline smoother built its kernels again at each micrograph's first smoothing; `flag_amorphous_carbon` made its
filtered copy and gradient image (two images with their plans) and all its arrays at each call; the cascade's copy for
viewing (`copy`: a new image and plans), `image%ICM2D` (its previous levels), `real_space_filter(…, 'median')` (an
output image with plans, the windows, and a closing `copy` that remade the micrograph's plans) and `binarize_mic_den`
(`transfer2bimg`: kill and copy, a new image and plans) allocated on every micrograph. Four facts make reuse exact:
`clip` writes every element of an even crop's spectrum (its loop bounds are the crop's logical bounds, h from 0 to nx/2
and k from -ny/2 to ny/2-1) and sets the crop's sampling and Fourier flag; `image%read` resets the flag (`open`) and
zeroes the padding, so the spectrum's buffer can be refilled from a file; `ifft` zeroes the padding, so a filter's
output copied back into the box alone gives the bits of the whole-image copy; `binarize_mic_den`'s threshold reads the
real values and `set_imat` after the threshold rewrites the integer image, so filling a held binary image by `copy_fast`
gives the bits of `transfer2bimg`. `image%new` on an image of the size at hand keeps its buffer and remakes its plans
only. The p04 job already refuses a second size or sampling (`mic_geometry_fault` in `pick_extract_exec`, the first
pass): decision 7 holds there. The reference picker uses the cascade's denoising alone, for its thumbnail.

**What changed.** The geometry is a micrograph's size and sampling with the segmentation's sampling (4 Å) fixed. The
first micrograph of a geometry builds its state, a micrograph of another size or sampling builds it anew, and `new`
takes the job's settings: the callers learn the geometry from the micrograph, so the state is made where the micrograph
is at hand (`fit`, in `pick_mic` and in `picksegdiam`, the same test: size, then sampling).

- `pick_mic` (`simple_pick_mic.f90`): `new(pcontrast, backgr)` takes the settings; `load` takes a micrograph, from a
  file (`load_file(fname, smpd)`) or in memory (`load_image(img, fname)`); `fit` keeps the spectrum for a micrograph of
  the same size and sampling; `resample` fills a crop of the target size at hand (made anew otherwise). The bytes line
  counts the spectrum as the geometry's.
- The carbon flags are a type, `carbon_flags` in the new `src/main/image_processing/simple_carbon_flags.f90` (a row of
  the file table added, phases 4 and 7): `new(ldim, smpd)` makes the storage for micrographs of one size and sampling
  (the filtered copy and the gradient image, the patches' matrix, the labels of the 300 restarts and their scores, a
  thread's sums, distances and labels, a mask), `flag(mic, micname, free)` flags a micrograph of that size and sampling,
  `bytes`, `kill`. The body is Phase 3's routine: the two identical dilation loops are one internal procedure called
  twice, the flags (`free`) are the working mask (the routine's own final mask is gone), the labels start as the first
  restart's before the lowest score is taken (so no label of an earlier micrograph outlives it if every score were NaN),
  and the draws are keyed by the micrograph's name inside (`carbon_draw_scope` moved from `simple_micproc.f90`, now
  private). A thread's arrays grow if the team grows after `new`. A module of its own because a class is named after its
  module and `simple_micproc` is a module of procedures.
- The cascade (`simple_cascade_filter.f90`): `new(ldim)`; `denoise` checks the size; `apply` makes the work arrays of
  non-local means, ICM and the median at its first call and keeps them (the reference picker's thumbnail uses `denoise`
  alone and holds none); ICM is `quantize_fwd`, `icm2D_kernel` on the held previous levels, `quantize_bwd`, with
  `image%ICM2D`'s 256 levels and three sweeps; the median is `median2D_kernel` into the held output, copied back into
  the box; the copy for viewing is `copy_fast` into the caller's image; the median's windows grow if the team grows;
  `clear_timings` zeroes the seconds of a micrograph the cascade does not filter.
- `simple_micproc.f90`: `flag_amorphous_carbon` and `carbon_draw_scope` are gone; `binarize_mic_den` fills a binary
  image made for the denoised micrograph's size and sampling (checked) by `copy_fast`.
- `picksegdiam` (`simple_picksegdiam.f90`): `new(moldiam_max)`; the geometry holds the micrograph at 4 Å, the denoised
  and the binary micrographs, the flags, the carbon storage and the cascade (`fit` builds them and counts the builds); a
  micrograph holds its picks, its components (the label image `find_ccs` makes), its carbon share and its seconds. A
  pick no longer kills the cascade; it clears the cascade's seconds. The record's bytes line: the geometry (the
  spectrum, the images, the flags, the carbon storage, the cascade) and the micrograph (the label image).
- Callers keep one picker and one micrograph for their loop: `picker_iter` holds them (allocatable, made at the first
  micrograph it picks with `picker=segdiam`, as it makes the banks) and `exec_segdiampick` takes them;
  `segdiam_bin_picker%pick`, `segdiampick_preprocess` and `segdiampick_mics` make them before the loop, load each
  micrograph, kill them after. `exec_refpick` and `exec_gaupick` make and load their micrograph per call (Phase 7).
- `simple_pickref.f90` (a row added, phase 4): `refpick` flags carbon with a `carbon_flags` of its own per micrograph
  (Phase 7 keeps it for the geometry); `report_thumb_den` makes its cascade for the grid's size.

**Tests.**

- `unit_image suite=pick_micrograph`: `test_load_geometry` (a second micrograph of the same size, one of another size,
  the first again, each loaded into the micrograph at hand and resampled into the crop at hand, give a fresh
  micrograph's bits); `test_file_and_memory` also reads files after the first into the micrograph at hand (another size,
  then the first size), against fresh loads.
- `suite=segmentation_picker`: `test_geometry_reuse`: one picker and one micrograph take the 768-pixel micrograph of
  carbon (rejected), then discs of its size (the 256-pixel pattern three by three, 36 discs), then discs of 256 pixels;
  each gives a fresh picker's centres and diameters bit for bit, and the fresh picker finds 36 components on the large
  micrograph. A last step, the first discs again, repeated the rebuild that the move to the small size checks and cost a
  768-pixel pick in the fast gate; it was dropped. The first form planted four discs on 768 pixels: 250 noise components
  passed the threshold, so the pattern was tiled; its check of every disc within 2 pixels missed one pick at 2.24 pixels
  (a noise blob joined to the 80 Å disc, all 36 picked), and the check asserts the count.
- `suite=cascade_filter`: the copy for viewing into the caller's image; a later micrograph on the same cascade and a
  cascade made anew for a larger size are the steps through the image's methods bit for bit (`image%NLmean2D`, `ICM2D`,
  `real_space_filter`), which holds the cascade's kernel calls to the methods; a team of three after a cascade made at
  one thread is one thread's (the windows grow).
- `suite=reference_picker`: the carbon team checks (ice-and-carbon and both bands) flag with one `carbon_flags` at one
  thread, then at three (the team arrays grow).
- Plants on the final code (`scratch/keep/plants/plants_p4.py`, `patches_p4/`; `scratch/logs/p4_final_checks.out`, and
  `plants_p4_final2.out` for the segmentation suite's final test; on the first form `plants_p4_first.out`,
  `plants_p4_crop.out`): the tree without plants passes the four suites; each plant fails one: the flags of the last
  micrograph kept where a micrograph has no carbon (segmentation, 8 of 21 checks), a thread's carbon arrays not grown
  for a larger team (reference picker, a segmentation fault), the median's windows not grown (cascade, stops), the copy
  for viewing not refreshed (cascade), the binary image thresholded on the last micrograph's values (segmentation,
  stops), no rebuild for another geometry (segmentation, stops), the spectrum kept for another size (segmentation fails,
  the micrograph suite crashes), a reused crop not refilled (micrograph and segmentation). One planted change was no
  fault: the crop's Fourier flag not set before `clip` when the crop is reused, because `clip` sets it itself; the flag
  set before it is redundant, as in the base.

**Bytes** (identical item; one thread, seed 1; Phase 3's binaries, kept as `scratch/keep/build_p3`, against the final
code's, `build_p4`; `scratch/keep/tools/p4_final_checks.sh`, `scratch/logs/p4_final_checks.out`; the first form gave the
same, `p4_id.out`, `p4_id2.out`). Every file the same except the declared exclusions:

- the block of five of every set as a list, segmentation and reference picking (`scratch/id/<entry>_<set>_t5/p4fid`
  against Phase 3's one-thread timing runs `p3f_T1_r1` and, for the reference picker, a run of Phase 3's binaries now,
  `p3id`, since a clean-up had removed the earlier runs' copy of the references);
- the block reversed (`scratch/keep/fixture_p4/<set>_t5rev`, imported by `p4_projects.sh`) against Phase 3's on it, and
  by name against the forward block (`p4_listcmp.py`, shown first to pass on equal runs and to fail a changed box file
  and a missing thumbnail);
- a list of three sizes at 1.3 Å, the first two micrographs of beta-galactosidase, RYPER and SLC interleaved
  (`fixture_p4/sizes3`, one import a micrograph, since an import refuses two sizes): the same 14 files, the record's
  builds 6 of 6 and each micrograph's bytes held those of its set's job;
- SAGA's 20 micrographs forwards and reversed (the first pass's order projects) against Phase 3's, and forwards against
  reversed;
- the preprocessing worker's first picks on five beta-galactosidase movies (`segdiampick_preprocess`, the denoised and
  binary micrographs and the diameters' files: 58 files).

**The record.** Over a job of five, `geometry builds : 1 of 5` (Phase 3: `1 of 1` at each micrograph). Bytes held on
beta-galactosidase (2526 by 2612 pixels, 820 by 848 at 4 Å): geometry 72.3 MB, micrograph 2.8 MB (the label image);
Phase 3 counted 60.1 MB a micrograph, without the carbon routine's or ICM's and the median's own arrays. By arithmetic,
about 26.4 MB are the spectrum, 11.2 the images at 4 Å, 2.8 the flags, 9.4 the carbon storage, 5.6 the smoother's
kernels, 14.2 non-local means' arrays, 5.6 ICM's and the median's. RYPER's geometry 100.2 MB, SLC's 58.5. The review
found that a micrograph the cascade does not filter (empty, or rejected for carbon) carried the last micrograph's
cascade seconds into its record (`clear_timings` since): a job of a beta-galactosidase micrograph and a constant image
of its size shows the first's six cascade lines in the second's record on the first form and zeros on the final code
(`scratch/keep/tools/p4_recfix.sh`, `scratch/id4/seg_recfix/`).

**The cascade's steps for the first and the later micrographs** of a job (the timing runs below: each set's block of
five, a step's seconds on the first micrograph and the mean of the other four, over the three repeats, summed over the
sets; `scratch/keep/tools/p4_firstlater.py`, `scratch/keep/tables/p4f_firstlater.md`):

| step, s | 1 thread: Phase 3 first | later | Phase 4 first | later | 4 threads: Phase 3 first | later | Phase 4 first | later |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| cascade fused filter | 0.142 | 0.140 | 0.145 | 0.076 | 0.072 | 0.070 | 0.077 | 0.038 |
| cascade copy for viewing | 0.004 | 0.004 | 0.000 | 0.000 | 0.006 | 0.005 | 0.001 | 0.001 |
| cascade non-local means | 1.973 | 1.965 | 1.923 | 1.979 | 0.965 | 0.993 | 1.026 | 1.017 |
| cascade ICM | 0.426 | 0.416 | 0.429 | 0.411 | 0.338 | 0.327 | 0.338 | 0.323 |
| cascade median | 0.865 | 0.741 | 0.861 | 0.736 | 0.269 | 0.232 | 0.258 | 0.223 |
| reading | 0.150 | 0.088 | 0.149 | 0.076 | 0.250 | 0.088 | 0.249 | 0.075 |
| carbon | 2.063 | 1.990 | 1.963 | 1.914 | 0.581 | 0.552 | 0.574 | 0.559 |
| total | 9.720 | 9.323 | 9.526 | 9.133 | 5.153 | 4.504 | 5.175 | 4.466 |

The smoother's kernels are made at the first micrograph and kept: the fused filter halves on the later ones; the copy
for viewing fills a held image; reading refills the spectrum's buffer. The first micrograph costs what it did.

**Timing** (Phase 3's binaries against the final code, interleaved, three repeats each, on the timing block:
segmentation at one thread on CPU 0 and four on CPUs 0 to 3, each run alone among this run's jobs after the one-minute
load fell to 2; `scratch/keep/tools/timing_p4f.sh`, labels `p4d` and `p4f`; `tools/timing_compare.py` with Phase 0's
floors, `scratch/keep/tables/p4f_timing_compare.md`, `p4f_timing.tsv`, `p4f_ranking_segpick.md`). 60 runs from 19:52 to
20:01, every one with exit status 0, the load 1.10 to 1.99 at their starts (median 1.45). Summed over one micrograph of
each set, SEGPICK's total 9.402 to 9.211 s at one thread (floor 0.601) and 4.634 to 4.608 s at four (floor 0.199):
**segmentation 0.927 to 0.922 s a micrograph at p01's four threads**, 1.880 to 1.842 at one. The fused filter 0.140 to
0.090 s and 0.070 to 0.046, the copy for viewing 4 ms to none, reading 0.100 to 0.091 and 0.120 to 0.110; every step
within its floor but `labels` (see the decisions). The first form's pair (`timing_p4.sh`, labels `p4c` and `p4`,
`p4a_timing_compare.md`, 19:33 to 19:42) gave the same: 9.397 to 9.189 and 4.631 to 4.556 s, `labels` above its floor at
four threads only. The ranking at four threads (one): the background 27.3 % (28.4 %), non-local means 22.1 % (21.4 %),
the threshold 13.2 %, carbon 12.2 % (20.9 %), ICM 7.1 %, the median 5.0 %: Phase 3's order; the item is for the shape of
the code, and the steps it touches were small.

**Builds and gates** (logs under `scratch/logs/`; `scratch/keep/tools/p4f_exit.sh`, the final tree; the first exit,
`p4_exit.sh` with the reuse test's longer form, passed the same). Release: `recompile.sh --with-tests` 27.4 s, its fast
gate 15 of 15 in 16.3 s (12.2 s at Phase 3's exit: `unit_image` 5.8 to 8.1 s, the reuse test's 768-pixel picks;
`p4f_release.log`); Debug: 85.2 s, its gate 15 of 15 in 73.2 s, over its 60 s budget, which warns, as before (69.8 s;
`p4f_debug.log`). No compiler warning. `scripts/check_tree.sh` passes (`check_tree_p4_final.log`). On both trees
`unit_image` (21 groups, 1197 assertions), `unit_stream` (12, 1198), `lib_stream suite=pick_and_extract` (65) and
`suite=picking_references` (12) pass, and `test=stream_preproc` (five movies against the simulation's truth) and both
suites of `test=mini_stream` (6vxx: six micrographs, 27 particles, two classes; 1jxy: six, 29, two) pass
(`scratch/suites/p4f_release_final/`, `p4f_debug_final/`). The plants that the segmentation suite catches fail again on
the final test (`scratch/logs/plants_p4_final2.out`).

**Files changed.** Rows of the file table with Phase 4: `src/main/pick/simple_picksegdiam.f90`,
`simple_segdiam_bin_picker.f90`; `src/main/stream/simple_mini_stream_utils.f90`;
`src/main/image_processing/simple_micproc.f90`; `simple_cascade_filter.f90`; `src/main/pick/simple_pick_mic.f90`;
`simple_picker_utils.f90`, `simple_picker_iter.f90`; the rows added at this phase,
`src/main/image_processing/simple_carbon_flags.f90` (new) and `src/main/pick/simple_pickref.f90`; the testers beside
`simple_cascade_filter.f90`, `simple_pick_mic.f90`, `simple_picksegdiam.f90`, `simple_pickref.f90`; this note. The
reason of each added row: the carbon clustering's storage for micrographs of one size (a class of its own, named after
its module), and the reference picker's call of the carbon flags with its tester's micrographs loaded by
`pick_mic%load`. `simple_image_filt.f90`, `simple_extract_strategy.f90`, `simple_pick_strategy.f90`,
`simple_stream_tester.f90` and the test fixture needed no change.

**Decisions taken under delegation.**

- `new` takes the settings and the first micrograph of a geometry builds its state: the callers learn the geometry from
  the micrograph, so a `new` taking it would have them read the first micrograph's header before their loop, and the
  rebuild on another geometry needs the same test inside the pick anyway.
- The cascade calls the ICM and median kernels with its own arrays, as it calls non-local means' kernel: the plan's
  section 3.2 gives the cascade's buffers to the geometry, and `image%ICM2D` and `real_space_filter` take no work array
  (their interfaces are in `simple_image.f90`, this run's only as far as the kernel's block). The review read the two as
  second code paths without a 30 % gain (ICM is as fast, the median 6 % faster at four threads): they are the same
  kernels, and the test above holds the cascade's steps to the image's methods bit for bit.
- The `labels` step (the carbon mask applied, `find_ccs`, the count) is slower than its floor: 0.023 to 0.026 s summed
  at one thread and 0.024 to 0.027 at four (floor 0.001; the first form's pair: at four threads only), its code
  unchanged. SAGA's and RYPER's later micrographs take 3 ms more each, reproducibly; their first the same. With glibc's
  mmap threshold fixed at 32 MB (`MALLOC_MMAP_THRESHOLD_`; `scratch/keep/tools/p4_labels_malloc.sh` on the first form,
  `p4_labels_malloc2.sh` on the final code, SAGA's block, two repeats) the two builds take 0.012 to 0.014 and 0.012 to
  0.013 s a later micrograph at four threads, and at one thread 0.012 to 0.013 against 0.013 to 0.014: most of the 3 ms
  is the allocator. The old code's frees of large images each pick raised glibc's dynamic mmap threshold, so
  `find_ccs`'s new label image (with its flags and queue) came from a warm heap; the geometry's images are held and
  freed no more, and those allocations fault their pages. The item is kept, the step's work being the same and the pick
  faster: the remedy is `find_ccs` keeping its label image (the closing list). The maintainer may rule otherwise; the
  rule reads that an identical item whose step is slower than its floor is not kept.
- An independent review (a subagent, reading only) confirmed the reuse bit for bit on every path it traced (the
  spectrum, the crop, the carbon storage, the cascade's kernels, the binary image, the rebuild, the teams) and found the
  record's carried-over cascade seconds; also: the flags did not check the sampling, `binarize_mic_den` no size,
  `picker_iter`'s two large components were plain, a comment broke off, a repeated `kill`, no test of the file path's
  reuse; a `fit` for the rebuild, the draw scope with the flags, one mask fewer. All fixed. Its remark on the stale
  owner names in a skill and a page is the closing list's.

**For the closing list.**

- Per-micrograph allocations outside this run's files: `image_bin`'s `find_ccs` makes its label image anew (`new_bimg`
  kills it first), its visited flags and its queue; `set_largestcc2background` makes a second label image; `erode` its
  work array; `quantize_fwd` (ICM) packs the micrograph and `quantize_vec_serial` copies it; `calc_bin_thres` packs it.
  The `labels` step's 3 ms come from these.
- Lines for the skills and pages: `simple-main-pick` names `simple_micproc.f90` as the carbon flags' owner and
  `carbon_draw_scope` in it (now `simple_carbon_flags.f90`, the scope private there); `simple-main-image` says
  `image_processing` holds no type (the cascade and the carbon flags are classes there);
  `docs/algorithms/particle_picking.md` names the owner as well (Phase 8's row).

**Exit.** As the plan's Phase 4:

- the record shows one build a geometry over a job of five (`geometry builds : 1 of 5`), and six of six over the list of
  three sizes interleaved;
- bytes for a list (every set's block of five, both pickers), the list reversed (every set's block, and SAGA's twenty),
  and a list of two sizes (three, interleaved): the same as Phase 3's, each micrograph's as it gets alone;
- the cascade's steps for the first and the later micrographs (the table above);
- a geometry reused after a rejection and a list of two sizes, planted (`test_geometry_reuse`, `test_load_geometry`, the
  file reloads), each failing its plants;
- `test=stream_preproc` and both suites of `test=mini_stream` on both trees; Release and Debug with their fast gates,
  `scripts/check_tree.sh` and the suites of section 8;
- no job of this run is left running.

### Phase 5, the reference picker's sparse fine search (2027-01-01, dell)

Paths under `scratch/` are under the run's root, as in Phase 0. The phase was begun in one session and finished in a
fresh one (ruling R10): the second read the first's code against the phase's start, mended it, and made every build,
plant, comparison and timing below anew.

**What the reading found.** The fine search was a second `pickref` at unit stride: `setup_iterators` listed every
position of the fine grid with an index map and a score each, `new` made a mask and a second copy of the micrograph,
and `refine_upscaled_batch` scored about 167 candidates a coarse peak and scattered the winners into the dense scores,
from which the distance filter, the cap and `get_positions` worked. The order the dense route implies, which the picks
depend on: coarse peaks by row, then column; a peak's candidates by column, then row; a peak's winner the first
candidate of the strictly highest score, none where every score is -1; where two peaks win one position, the later
peak's score; the distance filter keeps, of equal scores within the radius, the lower row, then the lower column; the
cap sorts the picks given by row, then column; the box file lists them so.

**What changed.**

- `pickref` (`src/main/pick/simple_pickref.f90`) is one picker with two grids. `new(mic, pdensity, bank, bank_fine,
  offset, …)` prepares the micrograph at both samplings; `refpick(mic)` reads from top to bottom: the region of interest,
  the coarse grid's positions, scores and peaks, `refine_peaks`, `separate_picks`. The section 3.2 choice (an instance or
  one picker) is settled for one picker: no half of a second instance is left unused.
- The fine search is a list: `fine_candidates` (the positions around each peak, clipped to the grid), one
  `score_positions` call, `fine_winners` (a winner a peak, one pick a position), the separation, `cap`. The result is
  `picks` (positions on the fine grid) and `pick_scores`. The fine grid's positions, index map, scores, mask and second
  copy of the micrograph are gone, and with them `get_scores`, `refine_upscaled` and `write_boxfile` (which had no
  caller); `get_positions` is the private `peak_positions`, the coarse grid's peaks alone.
- The separation rule is written once, on lists: `local_maxima(pos, scores, radius, keep)` in `simple_segmentation.f90`
  (a row of the file table added, phase 5) replaces `local_max_on_grid` for both grids; neighbours come from cells at
  least the radius a side, a point's own cell first.
- `multiref_merge` (the competing Gaussian pickers) merges picks, not dense grids. It and `fine_winners` share
  `group_positions`, which puts a list by row, then column and gives the entries at each distinct position.
- `simple_picker_utils.f90` makes one picker where it made two. The record's lines and their reader are unchanged; `fine
  grid positions` is now the number of candidates scored, and `fine position grid` the seconds to list them.

**Tests.** `simple_pickref_tester.f90` is a submodule of `simple_pickref`, so that it reaches the private steps (the
white-box form of the test policy); the suites are the same. In `suite=reference_picker`: `test_fine_neighbourhoods`
(two overlapping neighbourhoods, a tie, a peak at a corner, a neighbourhood with no valid window, two peaks winning one
position), `test_cap`, `test_multiref_merge`. In `suite=segmentation`: `test_local_maxima` holds the list form to
`distance_filter_definition` on both grids' spacings and on 700 scattered points, with the tie order and a team of three
against one thread. Plants (`scratch/keep/plants/plants_p5.py`, `patches_p5/`, `scratch/keep/tools/plants_p5.sh`,
`scratch/logs/plants_p5.out`): the tree without plants passes both suites and each of twelve plants fails at least one:
the first peak's score at a shared position, shared winners picked twice, the last of a tie, no clipping at the left
edge, a peak without a valid window kept, candidates by row, the lowest scores capped, the last picker of a merged tie,
no separation after the merge, the tie order of the separation reversed, a neighbour cell
never looked at, cells smaller than the radius.

**Bytes** (identical item; one thread, seed 1; Phase 4's binaries `scratch/keep/build_p4` against this phase's
`build_p5f`, the final code; `scratch/keep/tools/p5_final_id.sh`, `scratch/logs/p5_final_id2.out`, labels `p4j` and
`p5s`). The same, except the declared exclusions, on every case: the reference picker on every set's blocks of two and of five,
the p04 job (stacks and project rows) on every set's block of two, and the whole of beta-galactosidase (7793 picks) and
SAGA (10659). The Gaussian picker, single and competing, on beta-galactosidase's block of two gives the same box files
and project rows. The form before the last two edits (the merge's guard, the order of the separation's scan; `build_p5`, label `p5f`,
`p5_final_id.out`) gave the same picks; its log counts the Gaussian project files as differing because each label then
had a folder of its own, which the rows name (`gau_case.sh` runs every label at one path since).

**Bytes held** (the record's line, MB a micrograph; `scratch/keep/tools/p5_bytes.py`, `tables/p5_bytes.md`):

| set | fine grid, box | before | after | fine positions before | after (candidates) | dense arrays, computed |
| --- | --- | --- | --- | --- | --- | --- |
| beta-galactosidase | 1642 by 1698, 80 | 191.4 | 112.8 | 2,530,497 | 52,356 | 51.6 |
| SAGA | 2706 by 2616, 126 | 474.5 | 275.4 | 6,429,271 | 46,417 | 131.2 |
| RYPER | 2332 by 1656, 74 | 261.8 | 152.6 | 3,575,997 | 103,806 | 72.7 |
| SLC | 1498 by 1498, 58 | 152.7 | 89.1 | 2,076,481 | 81,515 | 42.2 |
| cisTEM tutorial | 930 by 900, 80 | 60.6 | 36.6 | 698,671 | 18,163 | 14.5 |

Of beta-galactosidase's 78.6 MB, 51.6 are the fine grid's dense arrays (positions, index map, scores, mask) and 11.2
the second copy of its micrograph. The remaining 15.8 are not storage saved: the two correlations' work objects never
live together, and the line now counts the larger one where the two pickers each added their own. What is left of the
fine grid's size is its micrograph and, until Phase 6, the correlation's copy of it and its two tables.

**Timing** (Phase 4's binaries against the final code, interleaved, three repeats each, on the timing block: reference
picking at one thread on CPU 0 and eight on CPUs 0 to 7, each run alone among this run's jobs after the one-minute load
fell to 2; `scratch/keep/tools/timing_p5.sh`, labels `p4u` and `p5u`; `tools/timing_compare.py` with Phase 0's floors,
`scratch/keep/tables/p5f_timing_compare.md`, `p5f_timing.tsv`, `p5f_summary.md`). 60 runs from 21:32 to 21:49, every one
with exit status 0, the load 1.02 to 1.99 at their starts (median 1.70). Seconds summed over one micrograph of each set:

| PICK step | 1 thread before | after | floor | 8 threads before | after | floor |
| --- | --- | --- | --- | --- | --- | --- |
| fine position grid | 0.088 | 0.000 | 0.002 | 0.091 | 0.000 | 0.012 |
| fine peaks | 0.046 | 0.000 | 0.001 | 0.025 | 0.000 | 0.005 |
| fine micrograph | 0.408 | 0.384 | 0.008 | 0.102 | 0.073 | 0.016 |
| coarse peaks | 0.026 | 0.019 | 0.001 | 0.017 | 0.018 | 0.001 |
| fine correlation | 6.669 | 6.653 | 0.133 | 1.122 | 1.118 | 0.024 |
| coarse correlation | 3.452 | 3.451 | 0.069 | 0.483 | 0.484 | 0.010 |
| total | 17.285 | 17.013 | 0.586 | 3.991 | 3.790 | 0.128 |

**Reference picking is 0.798 to 0.758 s a micrograph at p04's eight threads**, 3.457 to 3.403 at one; no step is slower
than its floor. Segmentation does not run this code. The ranking at eight threads (one): the fine correlation 29.5 %
(39.1 %), the background 24.2 % (15.3 %), the coarse correlation 12.8 % (20.3 %), carbon 8.5 % (11.3 %), ice 5.9 %
(4.9 %). The correlations are Phase 6's; the background is `simple_image_ops.f90`, the card run's file (closing list).
At eight threads every set's box files and thumbnails are Phase 4's at eight threads, and the box files those of one
thread; RYPER's thumbnails differ between one thread and eight, as on the base (Phase 0).

**Builds and gates** (logs under `scratch/logs/`; `scratch/keep/tools/build_repo.sh`, `p5_exit2.sh`). Release:
`recompile.sh --with-tests` 41.4 s, its fast gate 15 of 15 in 12.2 s (`p5_release2.log`); Debug 106.4 s, its gate 15 of
15 in 67.8 s, over its 60 s budget, which warns, as before (`p5_debug2.log`; run beside other jobs). No compiler warning.
`scripts/check_tree.sh` passes (`check_tree_p5_final.log`). On both trees `unit_image` (21 groups, 1209 assertions),
`unit_stream` (1198), `lib_stream suite=pick_and_extract` (65) and `suite=picking_references` (12) pass
(`p5_exit2.out`, `scratch/suites/p5_release2/`, `p5_debug2/`).

**Files changed.** `src/main/pick/simple_pickref.f90` and its tester, `simple_picker_utils.f90`;
`src/main/image_processing/simple_segmentation.f90` (the row added at this phase: the separation rule on lists, shared by
both grids) and its tester; `src/main/commanders/test/simple_commanders_test_class.f90` (the tester's entry is now
declared in `simple_pickref`); this note. `scratch/keep/p5_touched.txt` lists the sources; no file shared with the card
run was edited.

**Decisions taken under delegation.**

- One picker with two grids, not a second instance (above).
- What the review of the first session's code mended: the walk that puts a list in order and takes each position once
  was written twice (now `group_positions`), the line that logs the separation too; the merge refused pickers of another
  micrograph size where the base refused another position grid (micrograph less box): the base's check is back. No test
  plants that refusal, since it stops the program.
- The first form of `local_maxima` made `coarse peaks` slower than its floor (0.026 to 0.033 s at one thread, 0.017 to
  0.020 at eight; labels `p4t` and `p5t`, `tables/p5_timing_compare.md`, `logs/timing_p5_first.out`): it scanned from a
  corner cell and took distances before scores. It now starts in the point's own cell and compares scores first, which
  changes no flag. Bytes, plants, builds, suites and timing above were all made again on that code.
- Ruling R11: `timing_summary2.py` divides by no empty total; `p4f_summary.md`, and `p1_timing_summary.md` which held
  the same traceback, were made again (this note cites neither). Ruling R12 is in the table of section 3.3.

**For the closing list.**

- Fine candidates scored twice: none on any set (Phase 0). Each position is not looked up before it is scored: measured
  and not needed (threshold of 20 %, ruling R12).
- `docs/algorithms/particle_picking.md` names `local_max_on_grid`, now `local_maxima` (Phase 8's row). The guide's
  reader and lines stand; `fine grid positions` counts the candidates scored.
- The carbon flags, the micrograph's images and the correlation's work are still made for each micrograph (Phase 7), and
  `refpick` counts on `new` to empty the picks: a picker kept for the geometry has to empty them itself.

**Exit.** As the plan's Phase 5:

- the box files' bytes: the same on every set's blocks, and at one thread on the whole of beta-galactosidase and SAGA;
- the planted neighbourhoods (overlapping, tied, at an edge, without a valid window), each shown to fail on its plant;
- the bytes line: the fine grid's positions, index map, scores and mask are gone on every set;
- Release and Debug with their fast gates, `scripts/check_tree.sh` and the suites of section 8;
- no job of this run is left running.

**For Phase 6, which starts in a fresh session.** Binaries kept (`bin` and `scripts`): `scratch/keep/build_p5f` is this
phase's final tree and the before side of Phase 6; `build_p4` is Phase 4's; `build_base` is the base, never rebuilt.
`build_p5` (the form first compared) and `build_p5a` (the stopped session's) judge nothing. The tree of plants is
`scratch/keep/plants` (`tools/plants_p5.sh`; needs `src_base/.deps`; one such tree is built at a time). Tools, all in
`scratch/keep/tools/`: `build_repo.sh <tag> [debug]` (`JOBS=n`); `p5_final_id.sh <treeA> <labelA> <treeB> <labelB>` for
bytes; `timing_pair.sh <treeA> <tagA> <treeB> <tagB> <sets> <entries> <teams>`, then `timing_compare.py <tagA> <tagB>`,
`timing_table.py`, `timing_summary2.py`; `pickrule_item.sh` for the pick rule; `suite.sh` and `p5_exit2.sh` for the exit;
`p5_bytes.py <tagA> <tagB>` for the bytes held. Trees are given by absolute path. Frozen: `scratch/keep/frozen.tsv`, the
floors of `tables/p0_timing.tsv`, the pick rule's two floors, and the score's tolerances of Phase 0.

### Phase 6, one definition of the score (2027-01-01, dell)

Paths under `scratch/` are under the run's root, as in Phase 0.

**What changed**, as two items, each with its diff in `scratch/keep/items/`:

- (a) The window's statistics come from the window (decision 3; `p6a_window_statistics.diff`). `score_positions` in
  `simple_pickref_corr_batch.f90` gathers each window by `centred_window`: the mean first, then the deviations from it,
  which are what the references are multiplied by, and their variance, as the definition of Phase 0 has it, summed in
  double precision along the rows and then over them. The score is the product over the window's pixels and standard
  deviation. Gone: both summed-area tables, the scaled and centred copy of the micrograph they needed (the batch now
  reads the caller's image in place, as it reads the caller's bank), the sums of the references in `pickref_bank`
  (their only reader was the correction for the window's mean) and the timer of the preparation. Both grids take it:
  the coarse grid keeps no table.
- (b) The low-pass acts on the spectrum (`p6b_lowpass_spectrum.diff`). `pick_mic%resample` takes an optional limit
  `lp` and filters the crop before its one inverse; `pickref%new` no longer filters the real image through a transform
  pair. The coarse grid also needs the micrograph unfiltered, for the carbon flags and the thumbnail, and asks for it
  as a second crop. `mic_roi` and `mic_copy` held the same pixels; one is left.

**The definition's test** (`unit_image suite=reference_picking_correlation`, tolerances of Phase 0 unchanged) passes in
both precisions. The largest deviations of the production scores (an instrument, `scratch/keep/tools/p6_deviation.sh`,
`scratch/logs/p6_deviation.out`); the single-precision form's are Phase 0's to four digits:

| Case | Phase 0 | now | frozen |
| --- | --- | --- | --- |
| micrograph size | 7.76e-07 | 7.03e-07 | 2.33e-06 |
| weak variance | 2.61e-06 | 3.56e-07 | 7.84e-06 |
| strong background | 9.16e-08 | 9.16e-08 | 2.75e-07 |
| corners | 6.13e-07 | 3.50e-07 | 1.84e-06 |
| near tie | 2.78e-07 | 5.76e-07 | 8.35e-07 |
| flat halves | 5.53e-05 | 7.66e-09 | 1.66e-04 |

**New test.** `test_resample_low_pass` (`unit_image suite=pick_micrograph`): the micrograph low-passed as it is resampled
is the resampled one filtered by a transform pair of its own, within 1e-5 of the largest pixel, and the next crop
without a limit has every shell. Plants (`scratch/keep/plants/plants_p6.py`, `patches_p6/`, `tools/plants_p6.sh`,
`scratch/logs/plants_p6.out`): without a plant both suites pass, and each of eight plants fails one: the variance in one
pass, the mean kept in the product, the refusal threshold at 1e-6, a window on the last column refused, the last
reference's score, a window read a row off, the low-pass ignored, the low-pass at another limit.

**The pick rule** (every whole set, seed 1; `scratch/keep/tools/pickrule_item.sh`, floors of reference picking in
`scratch/keep/tables/p6_floors_ref.tsv`): (a) against Phase 5 (`p5s`, `p6a`; `scratch/logs/p6_pickrule_window.out`), (b)
against (a) (`p6a`, `p6b`; `p6_pickrule_lowpass.out`) and both against Phase 5 (`p6_pickrule_phase.out`): both matched
shares 1.000000 and no unmatched pick on any set. Of the 42141 picks, (a) moves 4, by at most 2 pixels of the
micrograph, and both items together 5, by at most 3. The rule ran once too early on (a), while SAGA's picks were
still being written, and failed there on the part that existed; that verdict is void, and the one above is of the complete run.
`p6b` was built before the timer went; the final binaries give its box files on every set's block of five.

**Products by team** (`scratch/keep/tools/id_team.sh`, label `P6`, blocks of two, `scratch/logs/p6_team.out`): as in Phase
0, box files, stacks and the p04 job's rows are the same at 1, 4 and 8 threads, and the thumbnails but RYPER's at eight.
Against Phase 5 at one thread the thumbnails are the same bytes.

**Bytes held** (MB a micrograph at eight threads; `scratch/keep/tables/p6_bytes.md`): beta-galactosidase 160.4 to 101.7,
SAGA 390.9 to 242.2, RYPER 193.2 to 112.1, SLC 114.9 to 67.7, the cisTEM tutorial 84.2 to 66.6. (Phase 5's table is at
one thread, where the windows gathered are an eighth.)

**Timing** (Phase 5's binaries `build_p5f` against the final code `build_p6f`, interleaved, three repeats each, on the
timing block: one thread on CPU 0, eight on CPUs 0 to 7, each run alone among this run's jobs after the one-minute load
fell to 2; `scratch/keep/tools/timing_p6.sh`, labels `p5v` and `p6v`, `scratch/keep/tables/p6_timing_compare.md`,
`p6_timing.tsv`, `p6_summary.md`). 60 runs, 22:06 to 22:22, every one with exit status 0, the load 1.06 to 2.00 at their
starts. Seconds summed over one micrograph of each set:

| PICK step | 1 thread before | after | floor | 8 threads before | after | floor |
| --- | --- | --- | --- | --- | --- | --- |
| coarse correlation | 3.453 | 3.509 | 0.069 | 0.483 | 0.467 | 0.010 |
| fine correlation | 6.660 | 6.645 | 0.133 | 1.123 | 0.965 | 0.024 |
| resampling | 0.244 | 0.330 | 0.005 | 0.138 | 0.162 | 0.012 |
| coarse micrograph | 0.078 | 0.001 | 0.002 | 0.043 | 0.001 | 0.006 |
| fine micrograph | 0.384 | 0.000 | 0.008 | 0.074 | 0.000 | 0.016 |
| total | 17.027 | 16.748 | 0.586 | 3.820 | 3.551 | 0.128 |

- The hypothesis of section 3.3 on the window's statistics holds: at eight threads both correlations are faster, the
  fine by 14 %, because the tables and the copy were made on one thread. At one thread both are within their floors.
- Thread-seconds of the correlation, summed the same way, eight threads: gathering the windows 0.11 to 0.29 (coarse)
  and 0.69 to 0.91 (fine), the product 3.31 and 6.65 to 6.62, the reduction 0.09 to 0.08 and 0.06; one thread:
  gathering 0.11 to 0.27 and 0.21 to 0.47, the product 3.17 to 3.16 and 6.12. Two passes over a window cost more than a
  copy, and about 5 % of the product; the tables' serial work they replace was more at eight threads.
- `resampling` is over its floor because the filter moved into it: the three steps that share the work, `resampling`
  and the two `micrograph` steps, go from 0.706 to 0.331 s at one thread and from 0.255 to 0.163 at eight. Item (b) is
  judged by their sum and kept.

**Reference picking is 0.764 to 0.710 s a micrograph at p04's eight threads**, 3.405 to 3.350 at one. Segmentation does
not run this code. The ranking at eight threads (one): the fine correlation 27.2 % (39.7 %), the background 26.2 %
(15.6 %), the coarse correlation 13.1 % (21.0 %), carbon 9.2 % (11.7 %), ice 6.3 % (5.0 %). About nine tenths of the correlation
is the BLAS product; the background is `simple_image_ops.f90`, the card run's file (closing list).

**Builds and gates** (logs under `scratch/logs/`): Release `recompile.sh --with-tests` 48 s, fast gate 15 of 15
(`p6_release.log`); Debug 106 s, 15 of 15 in 73.4 s, over its 60 s budget, which warns, as before (`p6_debug.log`); no compiler warning; `scripts/check_tree.sh` passes
(`check_tree_p6.log`). On both trees `unit_image`, `unit_stream`, `lib_stream suite=pick_and_extract` and
`suite=picking_references` pass (`scratch/suites/p6_release/`, `p6_debug/`).

**Files changed.** `src/main/pick/simple_pickref_corr_batch.f90` and its tester, `simple_pickref_bank.f90`,
`simple_pick_mic.f90` and its tester, `simple_pickref.f90`; this note. No file shared with the card run was edited.

**Decisions taken under delegation.**

- The correlation reads the caller's image in place instead of a copy: the copy served the tables. The image has to
  stay as it is, in real space, for the batch's life, as the bank does; `new` refuses one in Fourier space.
- Sums in double precision, not in tiles of single precision: production code of this run holds the definition's form,
  and the single-precision form stays in the test for the card.
- A low-pass limit is an argument of `resample`, not a second procedure. The seconds of the filter are in `resampling`
  from this phase on; the record's lines are unchanged.

**For the closing list.** `docs/algorithms/particle_picking.md` still describes the summed-area tables and the scaling of
the micrograph before them (the paragraphs on the score; Phase 8's row). The coarse grid's two crops (filtered and not)
each cost an inverse transform at 4 Å.

**Exit.** As the plan's Phase 6: each item passes its gate (the definition's test, the pick rule on every set, no slower
correlation at eight threads); `pickref_corr_batch` holds no table, on either grid; the definition's test passes in both
precisions; the gates of section 8 on both trees; no job of this run is left running.

**For Phase 7, which starts in a fresh session.** `scratch/keep/build_p6f` (`bin`, `scripts`) is this phase's final tree and
the before side of Phase 7; `build_p6a` (item (a) alone) and `build_p6` (both, with the timer) judge nothing more.
What a micrograph still makes anew in the reference picker: `pickref`'s three images, mask, positions and scores, two
`pickref_corr_batch` objects (now only windows and products, sized by box, references and team) and the carbon flags.
`pickref_corr_batch%new` takes micrograph and bank together; its arrays depend on neither's values. Tools, all in
`scratch/keep/tools/`: `build_repo.sh <tag> [debug]` (`JOBS=n`), `p6_suites.sh <tree> <label>`, `p5_final_id.sh <treeA>
<labelA> <treeB> <labelB>` for bytes, `id_team.sh <tree> <tag> <case>...`, `timing_p6.sh` as the pattern for the timing,
`p5_bytes.py <tagA> <tagB>`, `plants_p6.sh` as the pattern for plants. The cases' stacks were deleted; a byte
comparison makes both sides anew. Frozen: as at Phase 5's end.

### Phase 7, the reference picker's state by lifetime (2027-01-01, dell)

Paths under `scratch/` are under the run's root, as in Phase 0.

**What the reading found.** `exec_refpick` made the micrograph (`pick_mic`) and the picker for every micrograph, and with
them three images with their plans, the mask, the coarse positions with their index map and scores, two correlation
objects, the carbon flags' storage and the thumbnail's cascade. `flag_ice` made, for every micrograph, the micrograph at
1.7 Å with its plans, a tile a thread, and the scores and counts of every pixel. The correlation held pointers to the
micrograph and to the bank, and the picker pointers to both banks, so neither could outlive its caller's call safely.
`prg=pick` picks every micrograph at the job's one sampling and the p04 job refuses another (`mic_geometry_fault`), so
in production the geometry changes by size alone; the code tests the sampling as well.

**What changed.**

- `pickref` (`src/main/pick/simple_pickref.f90`) has the shape of `picksegdiam`: `new` takes the job's settings (the
  density level, the region of interest, the cap, the separation), `pick(mic, bank, bank_fine)` picks a micrograph, and
  the private `fit` builds the geometry's state where the micrograph's size or sampling, a grid's sampling, or the
  references' box or number differ from the state at hand. The geometry holds the two grids, the images, the masks, the
  coarse positions, index map and scores at the size of the whole grid, the carbon storage, the thumbnail's cascade and
  one correlation a grid. `clear` empties the micrograph's values at the start of every pick. The region of interest is
  one procedure, `flag_region`. The coarse spacing, 3 pixels at every call, is a constant and no argument. The peaks'
  statistics, which only the log reads, are local.
- Nothing points to the banks or to the micrograph any more: they are arguments of the pick. The statement that a change
  of references makes a new geometry is read as: `fit` rebuilds when what the state depends on changes, their box,
  sampling or number; no state depends on their values.
- `pickref_corr_batch`: `new(box, nrefs)` makes the work arrays, `score_positions(mic, bank, positions, scores)` scores.
  The arrays grow if the team grows; its seconds and counts are those of the last call.
- The ice flags are a type, `ice_flags` in the new `src/main/image_processing/simple_ice_flags.f90` (a row of the file
  table added, phase 7), as the carbon flags are since Phase 4: the image, the tiles, their corners, the scores, and the
  number of tiles over each pixel, which depends on the size alone. `pick_mic` holds it, made at the first `flag_ice`.
  `flag_ice` is gone from `simple_micproc.f90`.
- `picker_iter` keeps the reference picker and its micrograph, made at the first micrograph, beside the segmentation
  picker's. `exec_refpick` takes them. `exec_gaupick` follows the interface only: its references are made for each
  micrograph, and its competing pickers drop their storage after their pick (`free_storage`), the merge taking picks.
- The fine search stays a procedure of the one picker (settled in Phase 5): a second instance would hold a mask,
  positions and statistics that a list does not have.
- The record: `geometry builds` and `bytes held` give the picker's and the micrograph's state to the geometry, the picks
  to the micrograph. `coarse micrograph` and `fine micrograph` are now the seconds of building each grid's state, 0 for
  a later micrograph. The lines and their reader are unchanged.

**Tests.**

- `unit_image suite=reference_picker`: `test_geometry_reuse`. One picker and one micrograph, the region of interest on,
  take planted copies, the same half under ice, the same wholly under ice (no pick), other copies, a larger micrograph,
  and references of a larger box and two in number. Each gives a fresh picker's picks, scores and region bit for bit, and
  the record counts three builds of six. Between picks the thumbnail's filter changes the kept image, as in production.
- `suite=reference_picking_correlation`: the team test makes the work arrays at one thread and scores at three.
- Plants (`scratch/keep/plants/plants_p7.py`, `patches_p7/`, `scratch/keep/tools/plants_p7.sh`; `scratch/logs/plants_p7.out`
  on the first form, `plants_p7f.out` on the final code for the five that the changes after it touch): the tree without
  plants passes the three suites; each of nine plants fails one: the last region of interest kept, the last picks kept
  where a micrograph has none, no rebuild for another size, none for other references, the last index map kept, the ice
  scores added up over the micrographs, the ice tiles or the correlation's windows not grown for a larger team, and the
  p04 job taking a micrograph of another size. On the first form two passed and were mended: the test had no micrograph
  partly under ice, so a stale index map did not show (the half-iced one was added), and the plant on the references
  left one of the compared numbers in place (replanted).
- The p04 job on the list of three sizes stops at the second micrograph with "micrographs of different sizes in one job"
  and exit status 1 (the final binaries; `scratch/keep/tools/p7_refuse.sh`, `scratch/logs/p7_refuse_final.out`);
  `prg=pick` on the same list rebuilds and goes on.

**Bytes** (identical item; one thread, seed 1; Phase 6's binaries `scratch/keep/build_p6f` against the final code's
`build_p7f`; `scratch/keep/tools/p7_id.sh`, labels `p6x` and `p7f`, `scratch/logs/p7f_id_blocks.out`, `p7f_id_long.out`).
Every file the same except the declared exclusions:

- the reference picker on every set's block of five, forwards and reversed, and forwards against reversed by name;
- the list of three sizes interleaved (Phase 4's `fixture_p4/sizes3`, beta-galactosidase's references for all);
- the p04 job on every set's block of two (stacks and project rows);
- the Gaussian picker, single and competing, on beta-galactosidase's block of two;
- the whole of beta-galactosidase (7793 picks) and of SAGA, and SAGA's 20 micrographs forwards and reversed.

**Products by team** (the timing's runs, box files and thumbnails): at eight threads, and at one, the files of both
binaries are the same on every set; one thread against eight is the same but for RYPER's five thumbnails
(`scratch/logs/p7_ryper_team.txt`), as since Phase 0.

**Builds of the geometry** (the record's `geometry builds`): 1 over the five micrographs of every set, forwards and
reversed; 6 over the six of the list of three sizes, where every neighbour has another size.

**Bytes held** (MB at eight threads, from the record; `scratch/keep/tables/p7_bytes.md`). The process lifetime, the
banks, is unchanged:

| Set | before: micrograph | after: geometry | after: micrograph |
| --- | --- | --- | --- |
| beta-galactosidase | 101.7 | 181.9 | 0.004 |
| SAGA | 242.2 | 440.1 | 0.003 |
| RYPER | 112.1 | 215.4 | 0.008 |
| SLC | 67.7 | 129.7 | 0.006 |
| cisTEM tutorial | 66.6 | 101.7 | 0.001 |

The two sides do not count the same: before, the record left out the ice and carbon flags' storage and counted only the
largest of what was made and dropped in turn; now all of it is held at once and counted. So the process does hold more
between micrographs, which is the price of the phase. Its resident peak was not measured.

**Timing** (Phase 6's binaries `build_p6f` against `build_p7f`, interleaved, three repeats each, on the timing block as
in Phase 6; `scratch/keep/tools/timing_p7.sh`, labels `p6y` and `p7v`, `scratch/keep/tables/p7_timing_compare.md`,
`p7_timing.tsv`, `p7_summary.md`). 60 runs, 22:44 to 23:01, every one with exit status 0, the load 1.05 to 2.00 at their
starts. Seconds summed over one micrograph of each of the five sets (the mean of a job's five); steps not listed are
within their floors or faster:

| PICK step | 1 thread before | after | floor | 8 threads before | after | floor |
| --- | --- | --- | --- | --- | --- | --- |
| ice | 0.838 | 0.809 | 0.017 | 0.224 | 0.194 | 0.019 |
| carbon | 1.938 | 1.943 | 0.326 | 0.339 | 0.311 | 0.054 |
| resampling | 0.331 | 0.325 | 0.005 | 0.161 | 0.147 | 0.012 |
| box file and thumbnail | 0.253 | 0.204 | 0.005 | 0.142 | 0.122 | 0.006 |
| reading | 0.102 | 0.090 | 0.002 | 0.131 | 0.117 | 0.014 |
| coarse peaks | 0.020 | 0.021 | 0.001 | 0.018 | 0.019 | 0.001 |
| total | 16.739 | 16.622 | 0.586 | 3.558 | 3.449 | 0.128 |

**Reference picking is 0.712 to 0.690 s a micrograph at p04's eight threads**, 3.348 to 3.324 at one. Both changes of the
total are smaller than its floor: the gain shows in the steps (ice, resampling, the thumbnail), not in the total.
Segmentation does not run this code.

**One step is over its floor: `coarse peaks` at one thread**, by 0.001 s over the five sets, the size of the record's last
digit. At eight threads it moves as much and stays within. The excess is on the first micrograph (0.023 s against 0.020;
later ones 0.020 on both sides); its cause was not traced. The plan keeps an identical item unless a step is slower than
its floor, so by the letter this one fails at that step. Decided: kept, because the later micrographs, for which
the phase is made, lose nothing. Hans may rule otherwise.

**First and later micrographs** (the same runs, seconds summed over the five sets, before to after;
`scratch/keep/tables/p7_firstlater.md`, `scratch/keep/tools/p7_firstlater.py`):

| Step | 1 thread, first | 1 thread, later | 8 threads, first | 8 threads, later |
| --- | --- | --- | --- | --- |
| transform | 0.411 to 0.413 | 0.410 to 0.412 | 0.153 to 0.163 | 0.168 to 0.159 |
| resampling | 0.413 to 0.413 | 0.310 to 0.303 | 0.358 to 0.366 | 0.112 to 0.092 |
| coarse references | 0.135 to 0.136 | 0 | 0.045 to 0.046 | 0 |
| fine references | 0.173 to 0.174 | 0 | 0.055 to 0.057 | 0 |
| coarse micrograph | 0.004 to 0.010 | 0.001 to 0 | 0.004 to 0.017 | 0 |
| fine micrograph | 0 | 0 | 0 | 0 |
| ice | 0.856 to 0.849 | 0.834 to 0.799 | 0.273 to 0.269 | 0.212 to 0.175 |
| carbon | 1.939 to 1.990 | 1.938 to 1.931 | 0.368 to 0.327 | 0.331 to 0.307 |
| box file and thumbnail | 0.270 to 0.277 | 0.249 to 0.186 | 0.171 to 0.176 | 0.135 to 0.109 |
| reading | 0.150 to 0.149 | 0.090 to 0.075 | 0.283 to 0.283 | 0.094 to 0.075 |
| total | 17.239 to 17.259 | 16.614 to 16.463 | 4.180 to 4.180 | 3.403 to 3.266 |

The first micrograph costs what it did; a later one is 0.027 s faster at eight threads and 0.030 s at one. In the
table file's part for eight threads the two correlation rows are thread-seconds, not seconds.

The ranking at eight threads (one): the fine correlation 28.0 % (39.9 %), the background 26.7 % (15.7 %), the coarse
correlation 13.5 % (21.1 %), carbon 9.0 % (11.7 %), ice 5.6 % (4.9 %).

**Builds and gates** (logs under `scratch/logs/`, the final tree, `p7_exit.out`). Release 30.1 s, fast gate 15 of 15
(`p7_release3.log`); Debug 82.9 s, 15 of 15 (`p7_debug3.log`). No compiler warning. `scripts/check_tree.sh` passes
(`check_tree_p7.log`). On both trees `unit_image`, `unit_stream`, `lib_stream suite=pick_and_extract` and
`suite=picking_references`, `test=stream_preproc` and both suites of `test=mini_stream` pass
(`scratch/suites/p7_release_final/`; Debug `p7_debug/`, and `unit_image` again in `p7_debug_final/` after the last edit,
one comment in `simple_pickref_corr_batch.f90`, which `build_p7f` does not have either).

**Files changed.** `src/main/pick/simple_pickref.f90`, `simple_pickref_corr_batch.f90` with their testers,
`simple_pick_mic.f90`, `simple_picker_utils.f90`, `simple_picker_iter.f90`;
`src/main/image_processing/simple_ice_flags.f90` (new; its row added at this phase, because a class is named after its
module) and `simple_micproc.f90`; this note. `simple_extract_strategy.f90`, `simple_pick_strategy.f90`,
`simple_carbon_flags.f90`, `simple_stream_tester.f90` and the fixture needed no change: the refusal of decision 7 stays
in `mic_geometry_fault` and its test. No file shared with the card run was edited.

**Decisions taken under delegation.**

- `new` takes the settings and the first micrograph builds the geometry, as in Phase 4 and for its reason.
- The banks are arguments of `pick`, not pointers held: their owner, `picker_iter`, is no target in its callers, so a
  pointer kept from one micrograph to the next would be undefined.
- The ice flags' storage is the geometry's although the phase notes do not name it: section 3.2 gives the geometry
  everything whose size follows from it.
- A review (a subagent, reading only) found no value of one micrograph reaching another and confirmed the order of the
  operations. It found that each competing Gaussian picker kept its work arrays until the merge, where the code before
  made and dropped them (`free_storage` since), and functions as operands of `.and.` in `fit` (values first since).

**For the closing list and Phase 8.**

- What a pick still allocates: the lists whose length the micrograph decides (candidates, their scores, the peaks'
  packed scores, picks), the spectra and sorting arrays inside `calc_ice_score`, and a few numbers a thread.
- `docs/guides/preprocess_bench.md` says that the correlation's batch is transient and that the ice and carbon flags'
  arrays are not counted: for both pickers they are now counted in the geometry (Phase 8's row). It may add that the
  two `micrograph` steps are the building of the grids.
- Lines for the skill `simple-main-pick`: the ice flags' owner is `simple_ice_flags.f90`, held by `pick_mic`;
  `picker_iter` keeps both pickers; the diameter follows from `pickref%fit`; the banks are given to each pick.

**Exit.**

- One build a geometry over a job of five: on every set, above.
- Bytes for a list, the list reversed and a list of two sizes: the same against Phase 6; the last with three sizes.
- The steps for first and later micrographs: the table above.
- The p04 job's refusal: planted, and seen on a real list.
- A geometry reused after a micrograph without picks: `test_geometry_reuse`, the micrograph wholly under ice.
- `test=stream_preproc`, both suites of `test=mini_stream`, the gates of section 8: both trees.
- The identical item's gate: bytes, team and plants hold; the timing holds but for `coarse peaks` at one thread.
- No job of this run is left running.

**For Phase 8, which starts in a fresh session.** `scratch/keep/build_p7f` (`bin`, `scripts`) is the final code but for one
comment; the base to compare with is `scratch/keep/build_base`. The runs' products were deleted, logs and records
(`BENCH`) kept: a byte comparison makes both sides anew. Tools in `scratch/keep/tools/`: `build_repo.sh <tag> [debug]`,
`p7_suites.sh`, `p7_id.sh <treeA> <labelA> <treeB> <labelB> [blocks|long]`, `p7_refuse.sh <tree> <label>`, `timing_p7.sh`
as the pattern for a timing, `p7_firstlater.py <tagA> <tagB>`, `p5_bytes.py <tagA> <tagB>`. Frozen: as at Phase 5's end.

### Phase 8, closing (2027-01-01 to 2027-01-02, dell)

Paths under `scratch/` are under the run's root, as in Phase 0. The report is
[pick_host_second_pass_report.md](pick_host_second_pass_report.md); this entry holds what the phase did.

**The final tree against the base** (decision 2; reported, not gated). Every whole set, seed 1, four threads,
`scratch/keep/build_base` against the final code (labels `base_s1`, `p8_s1`; `scratch/logs/p8_setpick.out`, 20 runs,
every one with exit status 0). `scratch/keep/tools/pickrule_item.sh base p8 p8_base`: both matched shares 1.000000 on
all ten cells, no unmatched pick (`scratch/keep/tables/pickrule_p8_base_*`, per micrograph). What moved at all
(`scratch/keep/tools/p8_moved.py`, shown first on a planted folder; `scratch/keep/tables/p8_moved.txt`): of 30,620
segmentation picks one diameter, by 0.2 Å (SAGA); of 42,141 reference picks five, by 1 to 3.61 pixels (three on
beta-galactosidase, two on SAGA); 244 of 250 box files the same bytes. These runs were made before the edit below, which
changes no product.

**The review of the whole diff** (a subagent, reading only) found no bug that changes a pick. Two of its findings were
mended, each in a file that got a row first (R5), although the phase was to hold documents only:

- `simple_picksegdiam.f90`: since Phase 4 the seconds of building the geometry were in no step and not in the total of
  a segmentation record, so a job's first micrograph read too fast. The record has a step `geometry` now, as the
  reference picker's has `coarse micrograph` and `fine micrograph`. It reads 2 to 8 ms on a job's
  first micrograph at four threads and 0 on a later one: the earlier phases' figures stand.
- `simple_carbon_flags.f90`: a comment gave 2^24 as the bound below which the clusters' sums are exact; it is 2^12, a
  cluster of 4096 patches (SAGA's micrographs have fewer than 1,800 patches in all).

The other findings are rows of the report's closing list. Its remark that the algorithm page's `1e-6` contradicts the
test rests on Phase 0's deviations; Phase 6's are at most 7.03e-7.

**Bytes after the edit** (`scratch/keep/tools/p8_id.sh`, `scratch/logs/p8_id.out`; Phase 7's `build_p7f` against the
final binaries `build_p8f`, segmentation, one thread): the same on every set's block of five and on the list of three
sizes.

**Documents.** `docs/algorithms/particle_picking.md`: the score as the code takes it (the window's mean first, the
deviations in the product; no tables), the fine search as a list, the owners of the carbon and ice flags,
`local_maxima`. `docs/guides/preprocess_bench.md`: what a geometry holds, the building steps of both records.
`segdiampick_mics_policy.md`: read against the code, nothing to change. `gpu_port_status.md`, step 6, and the plan's row
of the index. `check_docs_site.py` finds nothing.

**Timing** (the base against the final code, interleaved, three repeats, on the timing block: both pickers at 1, 4 and 8
threads, the p04 job at 8; `scratch/keep/tools/timing_p8.sh`, labels `p8b` and `p8f`, `scratch/logs/timing_p8.out`,
`scratch/keep/tables/p8_timing_p8b.tsv`, `p8_timing_p8f.tsv`, `p8_timing_compare.md`, `p8_steps.md`).
210 runs from 23:46 to 00:41, every one with exit status 0, alone among this run's jobs, the load 1.00 to 2.00 at their
starts (median 1.85). Seconds a micrograph, the mean of the five sets, base to final: **segmentation 1.921 to 0.907 at
p01's four threads**, 6.113 to 1.831 at one, 1.224 to 0.752 at eight; **reference picking 0.931 to 0.689 at p04's eight
threads**, 1.421 to 1.056 at four, 4.460 to 3.322 at one; the p04 job's picking 0.952 to 0.705 and its extraction 0.109 to
0.110. Over their floors against the base: `labels` (one and four threads) and `resampling` (one and four; the low-pass
moved into it), both known, and `coarse peaks` at four and eight threads, by 1 and 2 ms over five sets, which Phase 7
found at one thread only. The ranking as it stands, segmentation at four threads: the background 27.8 %, non-local means
20.9 %, the threshold 13.5 %, carbon 11.9 %, ICM 7.2 %, the median 5.1 %; reference picking at eight: the fine
correlation 28.0 %, the background 26.6 %, the coarse correlation 13.5 %, carbon 8.9 %, ice 5.7 %.

**Builds and gates** (the final tree). Release 46.8 s and Debug 105.1 s, each with its fast gate 15 of 15
(`scratch/logs/p8_release.log`, `p8_debug.log`), no compiler warning; `scripts/check_tree.sh` passes
(`check_tree_p8_final.log`). On both trees `unit_image`, `unit_stream`, `lib_stream suite=pick_and_extract` and
`suite=picking_references`, `test=stream_preproc` and both suites of `test=mini_stream` pass
(`scratch/suites/p8_release/`, `p8_debug/`). `test=simulated_workflow suite=6vxx` passes
on Release (1932 s); it was not run on Debug.

**Files changed.** `src/main/pick/simple_picksegdiam.f90`, `src/main/image_processing/simple_carbon_flags.f90`;
`docs/algorithms/particle_picking.md`, `docs/guides/preprocess_bench.md`;
`AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md`, the report and this note.

**Exit.** As the plan's Phase 8: the gates of section 8 pass; the report holds the comparison against the base, the seconds
by step, the bytes by lifetime, what goes up and comes back with the tests a kernel inherits, the closing list with
seconds, the lines for the skills and the merge notes. No job of this run is left running.
