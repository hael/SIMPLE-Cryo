# Picking on the host, second pass: state by lifetime, a sparse fine search, results without files

Status, 2027-01-01: planned, for the maintainer's review; not launched. Written against `69ad2e5a0` with the
fixes of the same day (the extraction box, the combined region of interest, the size and sampling guard), which
are in before a launch. Supersedes: none. Follows the first pass
([record](../completed/pick_extract_host_refactor_report.md)) and takes section 3 of
[its review](pick_extract_host_refactor_review.md). Depends on: the fixture and the tools the first pass left
on the dell (validated: yes, used on 2027-01-01). It is the rest of the host part of step 6 of
[the port's order of work](gpu_port_status.md). It writes no device; the card's plan for reference picking is
written from its last phase and from the recipe of [the preprocessing port](preprocess_card_port.md), which
holds the M5 now. The stream's side of the review is [a note of its own](stream_card_order.md).

## 1. Why

Reference picking is the picking the stream keeps paying for: p04 runs it on every accepted micrograph, while
segmentation runs in p01 only on sets whose first movie has an import index up to 1000 (`ninipick`, set by the
master) and on at most 500 micrographs that p03 picks itself. The first pass's report said otherwise in its
section 8, and its order (segmentation first) rested on that.

As the host stands (the first pass's final tree, the dell, means of five sets' micrographs), reference picking
takes 1.014 s a micrograph at p04's eight threads: fine correlation 0.244, background 0.233, carbon 0.200,
coarse correlation 0.096, ice 0.041, and 0.200 in smaller steps. Extraction takes 0.143 s. The two
correlations are 0.340 of those 1.157 s: a card that took only them would make the job at most 1.42 times
faster. The card therefore takes the flow, not a call: the micrograph goes up once, the Fourier work, the
region of interest, the scores and the peaks happen there, and a few kB of picks come back. The host code has
to have that shape first, because a port that also reshapes is judged twice. Three things are missing:

- **State has one lifetime, the micrograph's.** Everything a pick needs is made and dropped for each
  micrograph, also what depends only on the micrograph's size.
- **The fine search is dense in storage and sparse in work.** It scores 169 positions around each coarse peak
  and allocates for every position of the grid.
- **A result is a file, or a list.** Whether segmentation rejected a micrograph, found nothing or was never
  run is read from which keys and files exist.

## 2. What reading the code found

At `69ad2e5a0`, not yet measured unless a number says so.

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
- `picksegdiam%pick` starts with `kill`, which drops the cascade and its buffers for every micrograph.
- The carbon flags cost 0.200 s in reference picking and 0.375 s in segmentation (four threads). The
  clustering holds its patches' and clusters' histograms as objects (`type(histogram)`), 64 bins, five
  clusters, 300 restarts; the restarts run on the team since the first pass.
- Segmentation's picks are three linked lists. A micrograph over 98 % carbon returns before the denoised and
  binary images are written, `empty` stays false, and `segdiampick_preprocess` registers both names
  (`mic_den`, `mic_bin`). p03's `segdiam_bin_picker` reads those two keys as proof that the pick was made. The
  result is right today (no diameters file, no diameters) by the order of three tests, not by a statement.
- `mini_stream` reads the first row of a diameters file and takes its five fields (corner, box, box,
  diameter) as diameters; p03's reader takes column five of every row.
- The planted test of the p04 job runs with the region of interest off; the stream's default is on.

## 3. Contract

### 3.1 Results

- Products keep their meaning and their format: box files, the diameters' file, thumbnails, stacks, the
  project's rows. One row field is added (decision 4).
- No key and no parameter. No second path: a rewritten routine replaces its body.
- The picking method is not changed: thresholds, the peak rule, the separation rule and its tie order, the
  cap `nboxes_max`, the box rule, the cascade's constants, the carbon clustering's algorithm and its keyed
  draws. The background at 4 Å and the threshold from the pixels, both restored by the first pass, stay.
- A method other code calls keeps its interface and results for those callers (the list of the first pass's
  contract holds).

### 3.2 The shape of the code

- **Three lifetimes, each with an owner.** *The process* holds the banks (`pickref_bank`, as now) and the
  settings. *The geometry* (micrograph size, the two samplings, the box) holds everything whose size follows
  from it: transform plans and work images, the grids' sizes, the correlation's buffers, the cascade's buffers
  and its smoother, the masks' storage. *The micrograph* holds values: pixels, flags, candidates, scores,
  picks. A type says which it is by its procedures: `new` takes the geometry, a second procedure takes the
  micrograph, `kill` is idempotent. A micrograph of the geometry at hand allocates nothing; another geometry
  rebuilds (decision 7).
- **One picker, two grids.** The coarse search is dense: positions, scores, peaks. The fine search is a list:
  candidates in, a winner a peak out, then the separation rule and the cap on the list. No array of the fine
  grid's size is left. Whether the fine search stays an instance of `pickref` or becomes a procedure of the
  one picker is the run's to settle by which reads better; the second instance's unused half goes either way.
- **The score has one definition.** Mean and variance of a window come from the window that is gathered for
  the product (decision 3). The definition is written once in the test fixture in double precision, and the
  production routine and a single-precision form with sums over tiles are both held to it. The card's kernel
  inherits that test.
- **The carbon clustering works on matrices**: patches by bins, clusters by bins, restarts by patches. The
  histogram objects go from this routine; `histogram` keeps its other users.
- **A pick returns its result.** Segmentation gives arrays (centre, diameter) and says which of five things
  happened: empty input, rejected for carbon, no component, none accepted, picks. Writers, the diameter
  bins and the records read that result. Files stay the hand-off between processes, and only there.
- No module-level state, no file between two steps of one process, no timer around the inside of a callee.

### 3.3 Measuring while refactoring

As in the first pass: records belong to the types; every phase measures before and after at one thread and at
the stream's teams (8 for reference picking, 4 for segmentation) and ranks the steps as they then stand; a
step that comes out first or second and that no later phase covers is fixed in the phase when it lies in the
phase's files and keeps every number, else it is a row of the closing list. Two lines are new in the records:
the times a geometry was built against the micrographs picked, and the bytes each lifetime holds (from the
arrays' shapes). An estimate below is a hypothesis with the measurement that tests it, not a promise.

| Hypothesis | Tested by |
| --- | --- |
| The fine grid's dense arrays and the tables cost about 85 MB a micrograph on beta-galactosidase, 216 MB on SAGA, and under 0.06 s | the bytes line and the steps `fine position grid` and `micrograph` before and after Phase 3 |
| Statistics from the window cost the correlation no more than the tables did | the correlation's seconds and thread-seconds before and after Phase 4, both grids |
| A geometry that lasts saves what `transform`, `resampling`, `references` and the two `micrograph` steps hold beyond their arithmetic | the same steps for the first and the later micrographs of a job before and after Phase 5 |
| The carbon flags get faster as matrices | `carbon` in both records before and after Phase 2 |
| Neighbouring peaks make the fine search score positions twice | the share of candidates scored more than once, in Phase 0; an item only if it is over 20 % on a set (guessed) |

## 4. Decisions and rulings

Proposed 2027-01-01; none is ruled. 1, 3, 4 and 6 want the maintainer's word before a launch.

1. **Reference picking first.** Within a phase that serves both pickers, its seconds rank first. Replaces the
   first pass's order (segmentation first). Rests on section 1.
2. **The pick rule and its floors are the first pass's** (its rulings R13 and R15): a pick matches within 8 Å;
   an item that moves results passes when both matched shares are at least 0.989965 for reference picking and
   0.995791 for segmentation on every set, against the tree before it. New: the last phase also compares the
   final tree with this plan's base, per micrograph, *reported, not gated*: floors per item let drift add up
   (segmentation on SAGA ended 0.995790 over the first pass).
3. **Window statistics from the window; the tables go.** It moves scores in their last places (the kind is
   rounding). Kept if the pick rule passes and the correlation at eight threads is not slower than the timing
   floor allows; else the coarse grid keeps its tables and the fine search alone changes.
4. **The hand-off from p01 to p03 says that the pick ran.** A row field `mic_ndiam`, the number of diameters
   found, 0 included, written by `segdiampick_preprocess` whenever it picked a micrograph; `mic_den` and
   `mic_bin` only for files that call wrote. p03 takes `mic_ndiam` as the proof and deletes it with the other
   keys. The name is a default taken without a question.
5. **`mini_stream` reads diameters as p03 does** (one reader, column five of every row). This changes the
   estimate of `mini_stream`, a defect's repair: its gates are its own two tests and
   `segdiampick_mics_policy.md` is brought up to date.
6. **Left out unless ruled in:** non-local means one offset at a time (three times faster on the filter;
   rounds the time series' results), and the carbon histograms normalised once (changes the patches' weights).
   Both were found by the first pass and are the maintainer's.
7. **Another geometry rebuilds, except in the p04 job.** `prg=pick` may meet micrographs of several sizes and
   rebuilds its geometry's state. The p04 job refuses a second size or sampling (the guard of 2027-01-01).
   A change of references makes new banks and a new geometry.
8. **The dell, unattended, with the first pass's fixture and tools** (`/data2/agent_runs_home/pick_extract_host/scratch/keep`,
   `/data2/agent_runs_home/pick_fixture_src`). If either is gone, stop and say so.
9. **The base is the head of master at launch**, recorded in Progress. Another run's changes to shared files
   are merged at the hand-over, not during the run (section 5).

## 5. Not in this plan

- No device, port, factory or MLX call; no route key; no float32 in production code. The single-precision
  form of decision 3's definition lives in the test.
- No change of method (section 3.1), and neither item of decision 6 without a ruling.
- Extraction: its computing is 0.033 s a micrograph and its windows are larger than the micrograph. It stays
  with the host ([status](gpu_port_status.md), section 7).
- Sets that follow each other in one process, who grants a worker its memory, and anything else of the
  stream's stages: [the stream's note](stream_card_order.md).
- `simple_image.f90`, `simple_image_ops.f90`, `simple_preprocess_strategy.f90` and the benchmark reader are
  in the preprocessing port's file table. This run edits the reader and no other of them; a need for one is a
  stop.
- The files of motion correction and CTF estimation; `extractfrommov=yes`, `reextract`, the Gaussian picker
  beyond following an interface; `segdiam_bin_picker`'s project writes.
- The skills: the report proposes their lines.

## 6. Change types and gates

Every item is compared with the tree before it, one item at a time.

| Phase | Kind | Gate |
| --- | --- | --- |
| 0, base and instruments | records and tests only | the products' bytes against the base build |
| 1, a pick returns its result | identical; `mini_stream` changes (decision 5) | bytes; the planted rejections; `mini_stream`'s tests |
| 2, carbon on matrices | identical | bytes, at 1, 4 and 8 threads, each against the same team |
| 3, the sparse fine search | identical | bytes |
| 4, one definition of the score | rounding (decision 3; the low-pass on the spectrum) | the definition's test in both precisions; the pick rule |
| 5, state by lifetime | identical | bytes, a list forwards and reversed, and a list of two sizes |
| 6, closing | documents and tests only | the gates of section 8 |

## 7. Acceptance

- **The fixture** is the first pass's: five sets (beta-galactosidase, SAGA, RYPER, SLC, the cisTEM tutorial),
  each with the references the stream would make, in blocks of two and of five micrographs. Phase 0 checks
  every file of it by name and size and stops if one is missing.
- **Bytes (identical items).** At one thread and seed 1 the box files, the diameters' files, the denoised and
  binary micrographs, the stacks and the project's rows equal the previous tree's. Phase 0 runs the base twice
  and lists what repeats; the gate holds for that list, and nothing is taken off it because an item changed
  it. An item that cannot be made identical is restored and recorded.
- **The thread rule.** What the base gives the same bytes at 1, 4 and 8 threads keeps that. A kernel with a
  parallel region has a test that forces a team and compares with one thread, bit for bit.
- **The pick rule** (decision 2), with every unmatched pick listed with its score. A failing item is restored
  and recorded; it does not stop the run.
- **The score's definition (Phase 0, against the base).** The brute-force test extended to an image of a
  micrograph's size, windows of weak variance, a strong background, corners, and two references whose scores
  are nearly tied. It includes the review's case, which a single-precision table fails: a 2560 by 2560 image
  of -1 and +1 halves with the two outermost pixels of one row at -0.99 and +0.99, whose corner window of 128
  has a variance of 6.1e-9. Tolerances are measured on the base in Phase 0 and frozen there.
- **Planted tests**, each shown to fail on its plant: the five outcomes of a segmentation pick (Phase 1: a
  constant micrograph, one all carbon, one of noise, discs outside the diameter range, discs inside); the p04
  job with the region of interest on; a fine search whose neighbourhoods overlap, tie, touch an edge and are
  empty (Phase 3); a job of two sizes and a geometry reused after a rejection (Phase 5).
- **Timing (measured).** Base and changed builds interleaved, three repeats each, held to the dell's
  performance cores as in the first pass, the load recorded; the floor is the base against itself in Phase 0. An identical item is kept for the shape
  of the code unless its step is slower than the floor allows.
- **Reported, not gated.** The final tree's picks against the base's (decision 2), and picks drawn on two
  micrographs a set for each item that moves results.

## 8. Common rules and stop conditions

- No new parameter. No floor, tolerance or assertion relaxed. A file the change needs beyond the table gets a
  row first. Code comments cite no document. The formatters run on every touched Fortran file.
- Each phase ends on `scripts/check_tree.sh`, the fast gate, `unit_image`, `unit_stream` and `lib_stream`
  `suite=pick_and_extract` and `suite=picking_references`. Phases 1 and 5 add `test=stream_preproc` and both
  suites of `test=mini_stream`; Phase 6 adds `test=simulated_workflow suite=6vxx`.
- Stops: the fixture is incomplete; a gate that cannot be made to pass; a bytes gate that fails for a cause
  not found; a change needed in a file section 5 excludes, or outside SIMPLE.
- No ruling waives the bytes gate of an identical item, the thread rule or a planted test.
- If the replaced code proves wrong, the run keeps the correct result, shows the defect with a test and
  records it.

## 9. Phases

- **Phase 0, the base and the instruments.** Release with tests on the Pixi compiler, Debug, the fast gate.
  The fixture checked. The two new record lines and the share of candidates scored twice. The definition's
  test and the p04 test with the region on, passing on the base and failing on their plants. Both pickers and
  the p04 job twice at one thread and once at 4 and 8.
  Exit: builds and gates pass; the base's seconds and bytes by step, the floor and the list of products that
  repeat are in Progress; the frozen tolerances of the definition's test; the reorder of Phases 2 to 5 by the
  seconds they address, if the numbers ask for one.
- **Phase 1, a pick returns its result.** Segmentation's lists as arrays with the outcome; the producer and
  p03's reader on decision 4; one reader of the diameters' file for p03 and `mini_stream` (decision 5).
  Exit: the five planted outcomes; `picksegdiam` holds no `linked_list`; no reader of a diameters' file but
  the one; each item's gate.
- **Phase 2, carbon on matrices.** The patches' histograms, the clusters and the restarts as arrays, the keyed
  draws and the first minimum kept.
  Exit: both pickers' products on every fixture micrograph are the previous tree's bytes at 1, 4 and 8
  threads, and the carbon share each segmentation record prints is the same; `carbon` before and after in
  both records; no `type(histogram)` is left in `flag_amorphous_carbon`.
- **Phase 3, the sparse fine search.** Candidate and winner lists through selection, the separation rule and
  the cap; no array of the fine grid's size.
  Exit: the box files' bytes; the planted neighbourhoods; the bytes line shows the fine grid's arrays gone.
- **Phase 4, one definition of the score.** Statistics from the window (decision 3); the low-pass on the
  spectrum before the inverse.
  Exit: each item's gate; `pickref_corr_batch` holds no table, or the coarse grid's alone with the reason
  measured; the definition's test passes in both precisions.
- **Phase 5, state by lifetime.** The geometry's state under `pick_mic`, the picker, the correlation and the
  cascade (section 3.2); the rebuild on another geometry.
  Exit: the record shows one build a geometry over a job of five; bytes for a list, the list reversed and a
  list of two sizes; the steps named in section 3.3 for first and later micrographs.
- **Phase 6, closing.** The comparison against the base (decision 2). For the card's plan: seconds a
  micrograph by step, what each lifetime holds in bytes, what goes up and comes back, and the tests the kernel
  inherits. The closing list with seconds. Policies, the pages for people, the lines proposed for the skills,
  the correction of the first record's section 8, the report.
  Exit: the gates of section 8 pass; the report and the two lists exist.

### File table

| File | Purpose | Phases |
| --- | --- | --- |
| `src/main/pick/simple_pickref.f90`, `simple_pickref_corr_batch.f90`, `simple_pickref_bank.f90` | the fine search as lists; the score's statistics; the geometry's state | 0, 3, 4, 5 |
| `src/main/pick/simple_pick_mic.f90` | the low-pass on the spectrum; the geometry's state | 4, 5 |
| `src/main/pick/simple_picksegdiam.f90`, `simple_segdiam_bin_picker.f90` | results as arrays, the outcome, the one reader | 1, 5 |
| `src/main/pick/simple_picker_utils.f90`, `simple_picker_iter.f90` | follow the pickers' interfaces | 1, 3, 5 |
| `src/main/image_processing/simple_micproc.f90` | the carbon clustering on matrices | 2 |
| `src/main/image_processing/simple_cascade_filter.f90` | buffers that last a geometry | 5 |
| `src/main/stream/simple_mini_stream_utils.f90` | decisions 4 and 5 | 1 |
| `src/main/strategies/parallelization/simple_extract_strategy.f90`, `simple_pick_strategy.f90` | follow the pickers' interfaces, if needed | 1, 5 |
| the testers beside these files, `src/main/commanders/test/simple_test_pick_fixture.f90`, `src/main/stream/simple_stream_tester.f90` | the definition, the planted tests | 0 to 5 |
| `scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py` | the two record lines, if the reader needs them | 0 |
| `AI_notes/policies/segdiampick_mics_policy.md`, `docs/algorithms/particle_picking.md`, the index, the status page, this note and its report | the record | 1, 6 |

## Progress

Nothing run.
