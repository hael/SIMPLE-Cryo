# Picking and extraction on the host, ahead of the card

Status, 2026-12-31: carried out as an unattended run on the dell, at the maintainer's word of that day ("We need
to launch this on the dell as an autonomous run"), all eight phases. Base: `d20a54a3e` and this note. Supersedes:
none. Depends on: the records by step of [the stream's profile](stream_preprocess_profile.md) (`44175b203`,
validated: yes). [The joint fits](preprocess_joint_fits.md) run on the M5 at the same time and share
`simple_image.f90`, the extractor's tester, the reader of the records and its guide: the two diffs are merged by
hand at the hand-over, and this run lists what it changed in those files. This is the host part of step 6 of
[the port's order of work](gpu_port_status.md). It writes no device; the card's plan is written from its last
phase.

## 1. Why

The maintainer, 2026-12-31: both picking phases of the stream go onto the card, the segmentation's filter
cascade as a kernel in place of a chain of calls, and more of reference picking than its BLAS product. The host
code is refactored first. The refactoring measures as it goes, so that it finds the bottlenecks and what else
needs refactoring before the card. The code that results is to be elegant, functional and easy to read.

A reading of the code at the base found three patterns in the way, and each costs the host too: micrographs
travel between steps as files, the pixel work is calls on `image` objects with a loop per pixel, and work that
is constant over a run is redone for every micrograph. None of it is timed. The one number on record is a
remark of the profile note (a shared node, one thread: the region of interest took 5.7 of 10.9 s of reference
picking), and segmentation has a total but no record by step. Each finding is therefore a hypothesis, with the
record that tests it:

| What the reading found | The record that tests it |
| --- | --- |
| Segmentation's front end makes three forward and three inverse full-size transforms a micrograph: two padded pairs for the 400 Å background (one of a mask of ones) and the shrink, whose inverse serves only to read a size. The reference picker makes up to five pairs | read, background and shrink, by picker |
| The preprocessing worker reads every micrograph back from disk for segmentation, and the first one once more for sizes that nothing uses | read |
| The cascade: two transform pairs for the low-pass and the B-spline smoother; non-local means visits 441 candidates a pixel behind two gates; the ICM loops over 255 grey levels a pixel, serially, where its energy is a quadratic with a closed minimum; the 7 × 7 median allocates per pixel | the cascade, by step |
| The threshold is a k-means over every pixel of an image that holds 256 levels; an erosion calls a neighbour routine per pixel; every component costs a full-image copy and several passes | threshold, erosion, labels, measures |
| About 100 references (200 with mirrors) are transformed, clipped and normalised twice for every micrograph | references (in the record today) |
| The region of interest: one transform per ice tile inside a critical section; 300 k-means restarts for carbon with a parallel region per iteration | ice and carbon, by step |
| The distance filter is a sorted loop with a parallel region per peak; it keeps exactly the positions that are the best within their radius | peaks |
| p04 picks every micrograph, then the extraction commander reads the project, every box file and every micrograph again | the extraction's read against its windows |

## 2. Contract

### 2.1 Results

- The products keep their meaning and their format: box files, the diameters' file, the thumbnails, the stacks
  and the rows of the project. Where a product's values may move, section 5 says by which kind and gate.
- No key and no parameter. No second path: a rewritten routine replaces its body. There is no switch, so the
  new code is the only code in every phase.
- A method that other code calls keeps its interface and its results for those callers: `NLmean2D` (the time
  series' preparation, with other parameters), `real_space_filter` (masks, the tracker, the image-operation
  commanders),
  `diameter_cc` and `masscen_cc` (class-average quality, masks, the tracker, 2D centring).
- The picking method is not changed: the cascade's constants, the foreground fraction, the peak thresholds,
  the box rule and the diameter bins stay.

### 2.2 The shape of the code

Each piece lives with the owner it has today; the plan adds three small classes and removes the free procedures
and module variables they replace.

| Layer | Owner | After the plan |
| --- | --- | --- |
| Kernels on arrays | `src/main/image`: the filter, binary-image and segmentation parts of the image class | One procedure per operation on plain arrays, with its work arrays given by the caller and one loop nest that reads as the operation's definition. The `image` methods call it: one body each. These kernels are what the card's are held to |
| The cascade | a class `cascade_filter`, `src/main/image_processing` | What one micrograph size needs once (the fused transfer function, the work arrays): `new`, `apply` on an array, `kill`. Replaces the free procedures `cascade_filter` and `cascade_filter_biomol` |
| The micrograph for picking | a class `pick_mic`, `src/main/pick` | One micrograph as both pickers need it: read or taken from memory, transformed once, contrast and background applied, given at a sampling on request. Replaces `read_mic_subtr_backgr_shrink` and the module variables of `simple_pickref` |
| The references | a class `pickref_bank`, `src/main/pick` | The references at both samplings, normalised and flattened, made once per process. `pickref_corr_batch` keeps `score_positions` and takes the bank and the micrograph |
| The pickers | `picksegdiam`, `pickref` | `pick` is the list of its steps on a `pick_mic`, each a call named for what it does. `picksegdiam` has one `pick` body where it has two near copies. Products are written at the end |
| The pass | `src/main/strategies/parallelization` | One micrograph at a time through pick and extraction, as a strategy routine with a thin commander; a micrograph's windows as one stack |

Rules across the layers, each checked at a phase's exit by reading its diff:

- State is in objects with `new` and `kill`. Nothing of a micrograph is at module level.
- Inside one process no step hands the next a file. A file is a product, or a hand-over to another process.
- A kernel's arguments are arrays and scalars in the host's terms, so that a device can later take the same
  interface. No kernel takes a `parameters`, a project or a file name.
- One name per concept in both pickers: the micrograph, the bank, the mask, a pick.
- A helper has one owner: a capability that is missing is added to the owner
  (`simple-modern-fortran`'s `references/library_owners.md`), never beside it.
- The reference definition of a kernel (the plain form, in double precision) lives in its tester or in a shared
  test fixture. It is the expected value now and the card's reference later.

The maintainer judges readability, not the run. For that read each phase keeps its diff, and the report quotes
every new or changed public interface in full.

### 2.3 Measuring while refactoring

- Records belong to the types. `pick_mic`, `cascade_filter`, `picksegdiam` and `pickref` each write their own
  context and timings under `L_BENCH_GLOB`, as `pickref` does today; a caller puts no timer around the inside
  of a callee. Segmentation gets a record `SEGPICK` beside `PICK` and `EXTRACT`, and
  `scripts/tools/preprocess_bench.py` reads all three.
- Every phase from 1 on measures before it changes and after: wall seconds and thread-seconds a micrograph by
  step, at one thread and at the stream's teams (4 threads in p01, 8 in p04), then ranks the steps as they
  stand after the phase. The table goes into Progress.
- What the ranking finds: a step that stands first or second for its picker and that no later phase covers is
  fixed in the phase when it lies in the phase's files and keeps every number. Otherwise it becomes a row of
  the closing list, with its seconds, for the maintainer.
- Within a phase the items are taken in the order of the seconds they address. An item whose step is below
  the timing floor is still done when it is identical and the shape of the code needs it; an item there that
  moves results is left out and recorded.

## 3. Decisions and rulings

All six are ruled. Decision 6 was ruled at the launch. Decisions 1 to 5 were launched as recommended and ruled
so by the maintainer on 2026-12-31, after the launch ("They stand"). Each stays an item of its own that can be
taken out alone, with its own comparison, and the report lists them with their numbers.

1. **Background at the picking sampling.** Subtract the 400 Å background after the shrink, at 4 Å a pixel,
   in place of two padded full-size transform pairs. Values near the edges change. Recommended: yes, judged by
   the pick rule of section 6.
2. **Keyed draws for the carbon clustering.** `flag_amorphous_carbon` reseeds the process for every
   micrograph: without a seed from the system's random source, so no pick repeats; with a seed from the count
   of earlier reseeds in the process, so a micrograph's picks follow its place in the worker's list.
   Recommended: its draws keyed as a movie's are in motion correction (the seed if one is given, the
   micrograph's file name, the pass). The picks change once; after that a micrograph has its picks whatever
   the worker, the list or the order, which the comparison of a card with the host needs.
3. **The micrograph from memory in the preprocessing worker.** `pick_mic` takes an image as well as a file.
   Whether motion correction hands its sum to the picker, or later its spectrum, touches files of the joint
   fits and of [the card port of preprocessing](preprocess_card_port.md). Recommended: the seam here, the
   hand-over in that plan.
4. **The four files of the hand-over from p01 to p03** (`_den`, `_topo`, `_bin`, `_diams`). Recommended:
   Phase 0 proves each file's readers with the compiler probe, and a file without a reader is no longer
   written. Users see fewer files in the folder.
5. **Results at rounding.** The fused Fourier filter and the threshold from the histogram may move a pick
   that sits on a threshold; the closed form of the ICM differs at exact ties. Recommended: such an item is
   kept under the pick rule, with every moved pick listed.
6. **How it is carried out.** Ruled (Hans, 2026-12-31): "We need to launch this on the dell as an autonomous
   run". One unattended run on the dell, his x86 machine, all phases. The macOS build with MLX and its gate are
   made on the M5 at the hand-over, not by the run.

Defaults taken without a question: the names `pick_mic`, `pickref_bank`, `cascade_filter` and `SEGPICK`; the
teams 1, 4 and 8; the fixture of section 6; the one-pass routine as a strategy routine with a `run_` entry, as
the layering policy asks; no timing on the M5, whose seconds the card's plan measures itself.

## 4. Not in this plan

- No device, port, factory or MLX call; no route key. Who owns the card in a stream is decision B of the
  status note.
- No change of method (section 2.1). The carbon clustering keeps its algorithm; only its draws and the layout
  of its restarts are touched.
- `extractfrommov=yes`, `reextract` and `fractionate_model`; the Gaussian picker beyond following an interface.
- The files of motion correction and CTF estimation. `segdiam_bin_picker`'s project writes (a listed
  deviation of the layering policy) are neither widened nor mended here.
- The skills: the report proposes their lines; the maintainer approves an edit.

## 5. Change types and gates

Every item is compared with the tree before it, one item at a time.

| Phase | Kind | Gate |
| --- | --- | --- |
| 0, base and instruments | records and tests only | the products' bytes against the base build |
| 1, picks that repeat | changes results once (decision 2) | a micrograph's picks have the same bytes alone, in a list and in the list reversed; the pick rule against the base's profile |
| 2, the micrograph | identical; the background changes results (decision 1) | bytes; the pick rule |
| 3, the cascade | identical (non-local means, median); ties (ICM); rounding (the fused filter) | bytes; the pick rule for the last two (decision 5) |
| 4, segmentation | identical (erosion, labels, measures, one `pick`); rounding (the threshold) | bytes; the pick rule for the threshold |
| 5, reference picking | identical | bytes |
| 6, one pass and extraction | identical | bytes of the stacks and the rows |
| 7, closing | documents and tests only | the gates of section 7 |

## 6. Acceptance

- **The fixture (Phase 0).** Five sets of micrographs on the dell, each with its own detector and sampling:
  beta-galactosidase (the 24 micrographs of `/data2/relion30_tutorial`), SAGA (40 of the 2072 micrographs of
  `/data/SAGA-polii`, every fiftieth by name), and three sets of the preprocessing gallery copied to the dell
  for this run (`/data2/agent_runs_home/pick_fixture_src/gallery`: RYPER, SLC and the cisTEM tutorial's
  apoferritin, 20 movies each), preprocessed once by the base. For each set the references the stream would
  make: segmentation picks, extraction, `solve2D`, `make_pickrefs`. A set whose 2D gives no references is left
  out of the reference fixture and named. If a set's files are absent, stop and say so.
- **Bytes (identical items).** At one thread and seed 1, the box files, the diameters' files, the denoised and
  binary micrographs, the stacks and the project's rows equal the previous tree's, on the same list in the
  same order. Phase 0 runs the base twice and lists which products repeat; the gate holds for those. A product
  is not taken off the list because an item changed it. An item that cannot be made identical is restored and
  recorded.
- **The thread rule.** A product that the base gives the same bytes at 1, 4 and 8 threads (Phase 1, measured)
  keeps that. Every kernel with a parallel region has a test that forces a team and compares with the serial
  result, bit for bit.
- **The pick rule (items that move results).** On every fixture micrograph, the picks of the changed tree
  against the previous tree's. A pick matches when a pick of the other tree lies within 8 Å (two pixels of the
  segmentation's grid; guessed). The item passes when both matched shares are at least the lowest share
  between two seeds of the base on that data set (measured in Phase 1 over seeds 1 to 8, frozen before
  Phase 2), and every unmatched pick is listed with its score and the threshold it met. A failing item is
  restored and recorded; it does not stop the run.
- **Kernels.** Each new kernel is tested against its plain definition in double precision (section 2.2), and
  the test is shown to fail on a planted fault. Both pickers get a test on a planted micrograph (discs of
  known centres and diameters, planted references), written in Phase 0 against the base and passing on it.
  The new sub-suites go into `unit_image` and `lib_stream`: no new test process.
- **Timing (measured).** Base and changed builds interleaved, three repeats each, with the load recorded. The
  dell has cores of two kinds: a timed run is held to the performance cores, one thread on one of them and the
  teams of 4 and 8 on the eight. The floor is the spread of the base against itself (Phase 0). An identical
  item is kept for the shape of the code unless its step is slower than the floor allows; then it is
  restructured or restored.
- **Reported, not gated.** Picks drawn on two micrographs a set before and after each result-changing item,
  for the maintainer's eye, under the run's `scratch/keep/review`.

## 7. Common rules and stop conditions

- No new parameter. No floor, tolerance or assertion relaxed. The file table guides: a file the change needs
  beyond it (the registry, a help string, a defs file, a page) gets a row first. Code comments are
  self-contained and cite no document. The formatters run on every touched Fortran file.
- Each phase ends on `scripts/check_tree.sh`, the fast gate, `unit_image`, `unit_stream` and
  `lib_stream suite=pick_and_extract` and `suite=picking_references`. Phases 4 and 6 add `test=stream_preproc`
  and `test=mini_stream_6vxx`; Phase 7 adds `test=stream_chains` and `test=simulated_workflow suite=6vxx`.
- Order: segmentation before reference picking before extraction (the maintainer's). Phase 2 serves both
  pickers and comes first.
- Stops: the fixture cannot be made; a gate that cannot be made to pass; a bytes gate that fails for a cause
  not found; a change needed in the files of motion correction or CTF estimation, or outside SIMPLE.
- No ruling waives the bytes gate of an identical item, the thread rule or the planted tests.
- If the replaced code proves wrong (a bytes gate fails because the old body had a defect), the run keeps the
  correct result, shows the defect with a test and records it.

## 8. Phases

- **Phase 0, the base and the instruments.** Release with tests on the Pixi compiler, Debug, the fast gate.
  The fixture. `SEGPICK` and the missing steps of `PICK` (ice and carbon by step) with the reader's lines. The
  planted tests of both pickers. `prg=pick` with `picker=segdiam` and with the references, `prg=pick_extract`
  and the worker's first picks, each twice at one thread and once at 4 and 8.
  Exit: the builds and gates pass; the fixture's sizes and counts and the base's seconds by step at the three
  teams, with the floor, are in Progress; the list of products that repeat; the planted tests pass on the base
  and fail on their plants; the readers of the four hand-over files, by the probe.
- **Phase 1, picks that repeat** (decision 2). The carbon clustering's draws keyed.
  Exit: at one thread a micrograph's picks have the same bytes alone, in a list of twenty and in that list
  reversed; the table of products by team; the base's profile over eight seeds and the pick rule's shares,
  frozen.
- **Phase 2, the micrograph.** `pick_mic` under both pickers; one forward transform for both samplings; the
  inverse and the first-micrograph read that nothing uses removed; the background (decision 1).
  Exit: `simple_pickref` holds no micrograph at module level and nothing calls `read_mic_subtr_backgr_shrink`;
  each item's gate; the records before and after.
- **Phase 3, the cascade.** The kernels on arrays (the fused filter, non-local means per offset with its gates
  as a mask, the ICM's closed minimum as three stencil passes, the median on the levels), then the class.
  Exit: the kernels' tests; each item's gate; the cascade's seconds by step before and after; no free
  `cascade_filter` procedure is left.
- **Phase 4, segmentation.** The threshold from the histogram; the two erosions as one minimum filter; one
  labelling with every component's size, centre and diameter from one pass; `picksegdiam`'s one `pick` on a
  `pick_mic`; the hand-over files (decision 4).
  Exit: each item's gate; `picksegdiam` has one `pick` body and reads no micrograph file; the records.
- **Phase 5, reference picking.** The bank made once per process; `pickref_corr_batch` on the bank and the
  micrograph; the distance filter as a local-maximum test; the ice tiles as a stack without the critical
  section; the clustering's restarts on threads.
  Exit: each item's gate; the references' seconds are paid once per process in the record; the records.
- **Phase 6, one pass and extraction.** Pick and extraction of a micrograph in one strategy routine, from the
  micrograph in memory; the windows as a stack; the ramp's fit on a fixed design.
  Exit: the stacks and rows equal the two-pass result's bytes; the commander is a wrapper; the records, and
  from them whether extraction leaves the card anything to gain.
- **Phase 7, closing.** For the card's plan: seconds a micrograph by step as the host now stands, bytes in
  and out of each step, what the host needs back, and where a device's boundary would lie. The closing list of
  further host refactoring, with seconds. The pages for people, the policies, the lines proposed for the
  skills, the report, with what the hand-over has to build and run on the M5.
  Exit: the gates of section 7 pass; the report and the two lists exist.

### File table

The first column names the files, the last the phases that may edit them. The middle column holds no file
name. A tester beside a listed source is covered with it.

| File | What | Phases |
| --- | --- | --- |
| `src/main/pick/simple_picksegdiam.f90` | its record, the key of its draws, the cascade's class, then one pick on the prepared micrograph | 0, 1, 2, 3, 4 |
| `src/main/pick/simple_pickref.f90`, `simple_pickref_corr_batch.f90` | the record's steps; the key of its draws; the micrograph and the bank as objects; the peaks | 0, 1, 2, 5 |
| `src/main/pick/simple_pick_mic.f90` | new: the micrograph for picking | 2 |
| `src/main/pick/simple_pickref_bank.f90` | new: the references, once per process | 5 |
| `src/main/pick/simple_picker_utils.f90`, `simple_picker_iter.f90` | the dispatch on the new objects; the records | 0, 1, 2, 4, 5, 6 |
| `src/main/pick/simple_segdiam_bin_picker.f90` | its call of the picker; the hand-over files it reads | 2, 4 |
| `src/main/image_processing/simple_cascade_filter.f90` | new: the cascade | 3 |
| `src/main/image_processing/simple_micproc.f90` | the keyed draws; what the new classes replace; ice and carbon | 0, 1, 2, 3, 4, 5 |
| `src/main/image_processing/simple_segmentation.f90` | the peak thresholds, if an interface changes | 5 |
| `src/main/image/simple_image.f90` | the interfaces of the new kernels | 2, 3, 4, 6 |
| `src/main/image/simple_image_filt.f90` | the kernels of the cascade | 3 |
| `src/main/image/simple_image_bin.f90`, `simple_image_seg.f90` | erosion, labels, measures; the threshold | 4 |
| `src/main/image/simple_image_ops.f90`, `simple_image_norm.f90` | the background; the ramp and the noise normalisation on a stack | 2, 6 |
| `src/utils/filter/simple_bspline_smoother.f90` | its transfer function, for the fused filter | 3 |
| `src/utils/math/simple_rnd.f90` | the key field of picking's draws | 1 |
| `src/main/stream/simple_mini_stream_utils.f90` | the worker's first picks on the new objects | 0, 2, 4 |
| `src/main/strategies/parallelization/simple_preprocess_strategy.f90` | the record's line | 0, 4 |
| `src/main/strategies/parallelization/simple_pick_strategy.f90`, `simple_extract_strategy.f90` | the bank's maker; the one pass | 5, 6 |
| `src/main/commanders/simple/simple_commanders_pick.f90` | the wrapper of the one pass | 6 |
| `src/main/preprocess/simple_particle_extractor.f90` | the windows as a stack | 6 |
| `src/main/strategies/parallelization/simple_reextract_strategy.f90` | its call of the extractor, if the interface changes | 6 |
| `src/main/stream/simple_stream_tester.f90` | the planted particles of the pick and extract tests | 0, 5, 6 |
| `src/defs/simple_defs_fname.f90` | the suffix of a hand-over file that is no longer written | 4 |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `simple_test_pick_fixture.f90` | the sub-suites; the planted micrograph and the kernels' definitions | 0, 1, 2, 3, 4, 5, 6 |
| `src/main/ui/simple_test/simple_test_ui_class.f90` | the sub-suites' help | 0, 1, 2, 3, 4, 5, 6 |
| `scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py` | the reader of the new records | 0, 2, 3, 4, 5, 6 |
| `docs/guides/preprocess_bench.md` | the records' lines, with their reader | 0, 2, 3, 4, 5, 6, 7 |
| `docs/algorithms/particle_picking.md` | what changed for people | 7 |
| `AI_notes/policies/segdiampick_mics_policy.md`, `AI_notes/policies/layering_and_project_ownership_policy.md` | the contracts as built | 7 |
| `AI_notes/notes/planned/pick_extract_host_refactor.md`, `pick_extract_host_refactor_report.md` | Progress and the report | 0, 1, 2, 3, 4, 5, 6, 7 |
| `AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md` | step 6's state, the index | 7 |

## Progress

(One entry per phase, written by the run.)
