# Picking and extraction on the host, ahead of the card

Status, 2026-12-31: carried out as an unattended run on the dell, at the maintainer's word of that day ("We need
to launch this on the dell as an autonomous run"), all eight phases. Base: `d20a54a3e` and this note. Supersedes:
none. Depends on: the records by step of [the stream's profile](stream_preprocess_profile.md) (`44175b203`,
validated: yes). [The joint fits](../rejected/preprocess_joint_fits.md) ran on the M5 at the same time on shared
files (`simple_image.f90`, the extractor's tester, the reader of the records and its guide) and were rejected on
2026-12-31 with nothing left in the tree: there is no second diff to merge. This is the host part of step 6 of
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

All six decisions are ruled. Decisions 1 to 5 were ruled as recommended after the launch (Hans, 2026-12-31,
asked whether they stand as launched: "They stand"); each stays an item of its own that can be taken out alone,
with its own comparison and diff, and the report lists them.

1. **Background at the picking sampling.** Subtract the 400 Å background after the shrink, at 4 Å a pixel,
   in place of two padded full-size transform pairs. Values near the edges change. Ruled: yes, judged by
   the pick rule of section 6.
2. **Keyed draws for the carbon clustering.** `flag_amorphous_carbon` reseeds the process for every
   micrograph: without a seed from the system's random source, so no pick repeats; with a seed from the count
   of earlier reseeds in the process, so a micrograph's picks follow its place in the worker's list.
   Ruled: its draws keyed as a movie's are in motion correction (the seed if one is given, the
   micrograph's file name, the pass). The picks change once; after that a micrograph has its picks whatever
   the worker, the list or the order, which the comparison of a card with the host needs.
3. **The micrograph from memory in the preprocessing worker.** `pick_mic` takes an image as well as a file.
   Whether motion correction hands its sum to the picker, or later its spectrum, touches files of the joint
   fits and of [the card port of preprocessing](preprocess_card_port.md). Ruled: the seam here, the
   hand-over in that plan.
4. **The four files of the hand-over from p01 to p03** (`_den`, `_topo`, `_bin`, `_diams`). Ruled:
   Phase 0 proves each file's readers with the compiler probe, and a file without a reader is no longer
   written. Users see fewer files in the folder.
5. **Results at rounding.** The fused Fourier filter and the threshold from the histogram may move a pick
   that sits on a threshold; the closed form of the ICM differs at exact ties. Ruled: such an item is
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
  Ruled after Phase 1's stop (R13, 2026-12-31; applied first in Phase 1): that floor failed the unchanged tree
  against its own held-out seed and was 1 where no seed moves a pick. A picker's yardstick is the largest
  unmatched share between two seeds on any set of the profile (0.001403 segmentation, 0.003345 reference
  picking); a cell passes when both shares are at least one minus three times it, 0.995791 and 0.989965 on every
  set. A cell is *within a seed's effect* (both shares at least the set's lowest share between two seeds),
  *kept, marked* (below that, at or above the floor; its moved picks listed and drawn) or *fails* (restored).
  These floors are frozen for every later phase. The maintainer ruled that they stand (R15, 2026-12-31).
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
  and `test=mini_stream suite=6vxx`. Phase 7 adds `test=simulated_workflow suite=6vxx`.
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
| `src/main/pick/simple_picksegdiam.f90` | its record, the key of its draws, the cascade's class, then one pick on the prepared micrograph; the corners it writes; a comment the run made false | 0, 1, 2, 3, 4, 6, 7 |
| `src/main/pick/simple_pickref.f90`, `simple_pickref_corr_batch.f90` | the record's steps; the key of its draws; the micrograph and the bank as objects; the thumbnail's denoising by the cascade; the peaks; the corners it writes | 0, 1, 2, 3, 5, 6 |
| `src/main/pick/simple_pick_mic.f90` | new: the micrograph for picking | 2 |
| `src/main/pick/simple_pickref_bank.f90` | new: the references, once per process | 5 |
| `src/main/pick/simple_picker_utils.f90`, `simple_picker_iter.f90` | the dispatch on the new objects; the records; the picker's end | 0, 1, 2, 3, 4, 5, 6 |
| `src/main/pick/simple_segdiam_bin_picker.f90` | its call of the picker; the hand-over files it reads | 2, 4 |
| `src/main/image_processing/simple_cascade_filter.f90` | new: the cascade | 3 |
| `src/main/image_processing/simple_micproc.f90` | the keyed draws; what the new classes replace; ice and carbon | 0, 1, 2, 3, 4, 5 |
| `src/main/image_processing/simple_segmentation.f90` | the peak thresholds, if an interface changes | 5 |
| `src/main/image/simple_image.f90` | the interfaces of the new kernels | 2, 3, 4, 6 |
| `src/main/image/simple_image_filt.f90` | the kernels of the cascade | 3 |
| `src/main/image/simple_image_bin.f90`, `simple_image_seg.f90` | erosion, labels, measures; the threshold | 4 |
| `src/main/image/simple_image_msk_tester.f90` | the binary image's tests: the measures and the erosion | 4 |
| `src/main/image/simple_image_ops.f90`, `simple_image_norm.f90` | the background; the ramp and the noise normalisation on a stack | 2, 6 |
| `src/utils/math/simple_linalg.f90` | the plane's fit as its design and its solve | 6 |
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
| `src/main/stream/stages/simple_stream_stage_refpick.f90` | the hand-over keys a set project drops | 4 |
| `src/main/stream/stages/simple_stream_stage_initial_analysis_tester.f90` | the hand-over keys of a pre-picked micrograph | 4 |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `simple_test_pick_fixture.f90` | the sub-suites; the planted micrograph and the kernels' definitions | 0, 1, 2, 3, 4, 5, 6 |
| `src/main/ui/simple_test/simple_test_ui_class.f90` | the sub-suites' help | 0, 1, 2, 3, 4, 5, 6 |
| `scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py` | the reader of the new records | 0, 2, 3, 4, 5, 6 |
| `docs/guides/preprocess_bench.md` | the records' lines, with their reader | 0, 2, 3, 4, 5, 6, 7 |
| `docs/algorithms/particle_picking.md` | what changed for people | 7 |
| `AI_notes/policies/segdiampick_mics_policy.md`, `AI_notes/policies/layering_and_project_ownership_policy.md` | the contracts as built | 7 |
| `AI_notes/notes/planned/pick_extract_host_refactor.md`, `pick_extract_host_refactor_report.md` | Progress and the report | 0, 1, 2, 3, 4, 5, 6, 7 |
| `AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md` | step 6's state, the index | 7 |
| `AI_notes/specification/fortran-indexes/api_index.md`, `module_graph.dot`, `module_index.md`, `modules.md`, `symbol_index.csv` | the generated indexes, regenerated | 7 |

## Progress

(One entry per phase, written by the run.)

### Phase 0, the base and the instruments (2026-12-31, dell)

**Base and machine.** The base is the copy's own HEAD at the launch, `0ad1e3304cc0` (master `d20a54a3e` with
this plan), frozen; nothing is pinned (ruling R5). mlx-fortran `f3f95cd95bf8`, frozen as a copy under
`scratch/keep/mlxf_src` and given to every configure after the first. Compiler: gfortran 15.3 of the
checkout's Pixi environment `cuda` (the login shell's gcc-toolset-15 is used for no SIMPLE tree), CMake
3.26.5, Python 3.12 for the gate's scripts. The dell: 24 cores (CPUs 0 to 7 performance, 8 to 23
efficiency), 62 GB. `~/src/SIMPLE/.deps` was copied into the repository before the first configure, and
the repository's `.deps` (with the MLX build of the first configure) into the base export.

**Ruling R12** (decisions 1 to 5 ruled as recommended) is applied for the first time here, by Phase 0's
proof of the hand-over files' readers (decision 4); section 3 now says so.

**Configure lines.** All inside `~/.pixi/bin/pixi run --manifest-path REPO/pixi.toml -e cuda`:

- base: `cmake -S scratch/keep/src_base -B scratch/keep/build_base -DCMAKE_BUILD_TYPE=Release
  -DBUILD_TESTS=ON -DNICE=OFF -DUSE_ARCHOPT=ON -DFORTLS=OFF -DPython3_EXECUTABLE=/usr/bin/python3.12
  -DSIMPLE_MLXF_SOURCE_DIR=scratch/keep/mlxf_src` (`src_base` is `git archive HEAD`);
- the run's Release `build/`: `SIMPLE_PIXI_ENV=cuda ./compile_clean.sh --jobs 20
  -DPython3_EXECUTABLE=/usr/bin/python3.12`, later `./recompile.sh --with-tests
  -DSIMPLE_MLXF_SOURCE_DIR=scratch/keep/mlxf_src`;
- the run's Debug `build_debug/`: the base's line with `-S REPO -B REPO/build_debug
  -DCMAKE_BUILD_TYPE=Debug`, then `./recompile.sh --with-tests --build-dir REPO/build_debug`.

**Builds and gates.** Logs under `scratch/logs/`.

| Tree | Build | Fast gate |
| --- | --- | --- |
| base, Release (`scratch/keep/build_base`) | configure and make 107.8 s at `-j20` | 15 of 15, 15.5 s (`build_base.gate.log`) |
| run, Release (`build/`) | first `compile_clean.sh` 407.7 s with the MLX dependencies; final `recompile.sh --with-tests`, reconfigured on the frozen mlx-fortran, 116.7 s | 15 of 15, 16.5 s (`final_release.log`) |
| run, Debug (`build_debug/`) | first 165.6 s; final 114.4 s | 15 of 15, 70.5 s (`final_debug.log`; over the 60 s budget, which warns) |

`scripts/check_tree.sh` passes on the final tree (`final_check_tree.log`; its one warning names the new,
untracked fixture module). No compiler warning in any build. On the
final trees, `unit_image`, `unit_stream`, `lib_stream suite=pick_and_extract` and `suite=picking_references` pass
in Release and in Debug (`scratch/suites/final_build*/`).

**Base suites** (base build, one thread, `scratch/suites/base/`): `test=unit_image` PASS (16 sub-suites,
1076 checks), `test=unit_stream` PASS, `test=lib_stream suite=pick_and_extract` PASS (15 checks),
`suite=picking_references` PASS (12 checks).

**The gallery's copy** (R8): RYPER 20 `.tiff` movies and `gain/gainref_05_23_2022_flipy.mrc`; SLC 20 `.eer`
and `gain/20231208_160118_EER_GainReference.gain`; cisTEM 20 `.mrc` (no gain). Every set is whole.

**What the reading at HEAD changed** (by routine name; the phase notes' claims, checked):

- `segdiampick_preprocess` calls `pick_3` (it passes the bins `MOLDIAMS_PICK`), not `pick_1`. It picks
  every micrograph of the worker's project with an `intg` and state 1, once after the loop over the movies.
  Its first-micrograph read is unused, as are its argument `moldiam_max` and four local constants.
- `inmem_execute` starts the timer of `initial picks` before its test, so the line also counts the test
  when nothing is picked.
- The first picks run only on a project whose first micrograph carries `importind`, which only the
  stream's preprocessing stage (p01) sets: `prg=preprocess` after `import_movies` never picks, whatever
  `ninipick`.
- `pick_1` (`prg=pick picker=segdiam`) and `pick_3` (the worker's first picks, p03's own picks,
  `segdiampick_mics`) differ in the size rule (pick_1: `diam + 8 > moldiam_max` or `diam < 12`; pick_3:
  `diam + 8` outside the bins' range), in the thumbnail (pick_1 only) and in `pick_3`'s early return. Both
  binarise the fully filtered image; the denoised file is the copy after the B-spline smoother.
- `pick_2` is called only by `segdiampick_mics` (the batch `mini_stream`), never in the stream.
- `prg=pick` with `pickrefs` remakes the references in its master (`make_pickrefs_impl`, `nrots =
  nint(100/n)`, so none for 240 references, clipped to the automask's box).
- `pick_extract` is the stream stage (it needs `dir_target`); its job is the private program
  `pick_extract_set`, which p04 gives `fromp=1 top=n` (without them extraction refuses the set).
- Everything else the notes list holds as written.

**The fixture** (`scratch/keep/fixture/`, made on the base, seed 1). bgal: the maintainer's 24 preprocessed
micrographs copied and the project relocated (`update_project`); SAGA: every fiftieth micrograph by bytewise
name (positions 50 to 2050, 41 micrographs) cut from the CTF project with `selection infile= prune=yes`,
copied and relocated. `update_project` remaps movie, micrograph and box paths only, so the CTF documents
(read by extraction) and thumbnails still name the read-only sources. RYPER, SLC and cisTEM: `new_project`,
`import_movies`, `prg=preprocess nparts=1` with the keys of the phase notes (336, 183 and 54 s). The
references are made the stream's way: segmentation picks of the whole set (`prg=pick picker=segdiam`),
extraction at a box of 1.5 times the 75th percentile of the picked diameters (diameter + 16 Å) rounded up to
a magic size, `solve2D` with p03's settings (ncls = particles/100 in 10..100, nsample, `lpstop=8`, centre,
autoscale, `mskdiam` = (box - 6) × smpd), the chunk quality model (`model_cavgs_rejection`) and
`make_pickrefs` with p04's settings (`nrots=12 mirr=yes trust_header=yes ncls=10`). Where the model selects
no class, p03 keeps every populated class, and so did the fixture (cisTEM).

| Set | Micrographs | Size | Å/pixel | kV | Segmentation picks | 2D: box, mask (Å), particles, classes | Classes selected | References |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| bgal | 24 | 2526 × 2612 | 1.30 | 200 | 5222 | 176, 221, 4324, 43 | 20 of 43 | 240 of 136² |
| SAGA | 41 | 3838 × 3710 | 1.41 | 300 | 13538 | 256, 352.5, 10982, 100 | 10 of 100 | 240 of 182² |
| RYPER | 20 | 3588 × 2548 | 1.30 | 200 | 6056 | 160, 200.2, 5264, 52 | 16 of 52 | 192 of 118² |
| SLC | 20 | 2306 × 2306 | 1.30 | 300 | 3779 | 168, 210.6, 3225, 32 | 19 of 32 | 240 of 102² |
| cisTEM | 20 | 1240 × 1200 | 1.50 | 300 | 2028 | 108, 153, 1587, 15 | none; all 15 kept | 240 of 108² |

Every set gives references that pick (identity block: bgal 631 picks, RYPER 1267, SLC 993, cisTEM 214,
SAGA 575 on two micrographs), so no set is left out. The identity block is the first two micrographs of
a set in bytewise name order, the timing block the first five (`<set>_id.simple`, `<set>_t5.simple`); the
base's reference picks of both blocks are frozen as extraction's input (`picks_ref_id/`, `picks_ref_t5/`).

**Command lines**, checked against the UI's required keys before their first run (`nparts` and `nthr` are
required by `pick`, `extract` and `preprocess`; `pick_extract_set` requires `dir_target`):

- `prg=pick projfile=<block> picker=segdiam nparts=1 nthr=T`
- `prg=pick projfile=<block> picker=new pickrefs=<set's references> pick_roi=yes nparts=1 nthr=T`
- `prg=pick_extract_set projfile=<block> fromp=1 top=n pickrefs=<references> dir_target=<dir> dir=<run>
  stream=yes extract=yes picker=new pick_roi=yes backgr_subtr=no pcontrast=black thres=0 lp_pick=20
  numlen=5 mkdir=no nthr=T` (p04's job: its stage's keys)
- `prg=extract projfile=<the base's reference picks of the block> nparts=1 nthr=T`
- the first picks: `prg=preproc` (p01) on the first five bgal movies, `ninipick=1000 nmics=5 nparts=1
  nthr=T smpd=0.885 kv=200 cs=1.4 fraca=0.1 gainref=gain.mrc smpd_downscale=1.3`, whose worker runs
  `preprocess` and makes the first picks in `pick_preprocessing/` (the smallest reading of "`prg=preprocess`
  with `ninipick`" that runs the code: see the reading above).

**What repeats, and the exclusions** (declared here and nowhere later). Each entry ran twice on the base at
seed 1 and one thread, at the same absolute path, on the identity block of every set (the first picks on
five bgal movies), and once on the run's build. Every product repeats: box files, thumbnails
(`*_den.jpg`), the references and `moldiam.txt` a pick writes, the projects' segments, the stacks, the
first picks' `_den`, `_topo`, `_bin` images and `_diams` text, and the micrographs, CTF and motion files of
the preprocessing stage. Excluded, being run-specific by construction: `BENCH/` (the records),
`RESIDENT_PART_*.log`, `metadata.json`, the run's log, `EXIT_CODE_JOB_*.job`, `SIMPLE_SUBPROC_OUTPUT`,
`distr_simple_script_*` (it names the build), `ptcls_sample_<pid>*.jpg` (named by the extraction worker's
pid), `*_shifts.pdf` (creation dates), and the `date=` and `time=` fields of a project's `jobproc` segment.
With these, base against base and base against the run's build give the same bytes for all 21 cases
(`scratch/keep/id_base/<case>/cmp_A1_{A2,B1}.txt`, the base's seed-1 products in `A1/` beside them; the
comparison, `scratch/keep/tools/idcmp.py`, was shown to fail on a changed box value, one flipped bit of a stack
and a missing thumbnail).

**Products by team** (base, identity block, 4 and 8 threads against one): the box files of both pickers and
of `pick_extract_set`, and the first picks of the preprocessing worker, are the same bytes at 1, 4 and 8
threads on every set; the thumbnails too, except RYPER's at 8 threads; the extracted stacks differ at 4 and
8 threads on every set (their project rows do not) (`cmp_A1_T{4,8}.txt`). Phase 1 freezes this table.

**The records** (the phase's only source edits; products unchanged, as above):

- `SEGPICK`, one record a micrograph from `picksegdiam` (binding `write_bench(part, numlen)`, called after a
  pick by `exec_segdiampick` and `segdiampick_preprocess`, which now takes the part): context (micrograph,
  its size and the picking size, carbon %, components, particles, process) and the wall seconds of 17 steps:
  reading, background, shrink, carbon, the cascade's seven (edge and damping, low-pass, B-spline smoother,
  copy for viewing, non-local means, ICM, median), threshold, erosion, background component, labels,
  measures, writes; total and share accounted for. The callees time themselves: `read_mic_subtr_backgr_shrink`
  (optional `rt_steps(3)`), `cascade_filter` and `cascade_filter_biomol` (`rt_steps(7)`), `binarize_mic_den`
  (`rt_steps(3)`), each with the clock of `simple_timer` (`clock_count`, no shared timer state).
- `PICK`: `reading` and `background` in place of `reading and background` (optional `rt_steps(2)` of
  `read_mic_raw_pickref`); for each grid `references` and `micrograph` (timed in `pickref%new`) in place of
  the top-level `shrinking and references`, and `ice` and `carbon` in place of `region of interest`.
- `scripts/tools/preprocess_bench.py --picks` reads `SEGPICK`, `PICK` and `EXTRACT` in long form (one row
  a step of a record); `Benchmark.test_picks` covers it and fails on two planted faults of the reader
  (thread-seconds read as timings; negative times accepted); `docs/guides/preprocess_bench.md` has a section
  on the records.

**The planted tests** (in `lib_stream suite=pick_and_extract`, no new suite; fixture
`simple_test_pick_fixture`, which the three-particle test now shares): reference picking on 5 × 5 planted
copies (uncapped; one pick a copy, each on a distinct copy within 4 pixels of 2 Å, box at least twice the
reference's) and segmentation on nine dark discs of known centres and diameters 100 to 200 Å (nine picks,
each within 4 pixels; each written diameter + 16 Å within 8 Å of the planted one). A first, sparse
reference field (six copies) gave 30 picks on the base: in a sparse field the base's threshold passes
noise peaks, so the fixture is a dense field as real micrographs are. On the base with the tests added the
suite passes (25 checks); each plant fails it: segmentation centre shifted by 5 pixels, diameters × 1.25,
one pick dropped; reference centre shifted by 5 pixels, one pick dropped (`scratch/keep/plants/`, the base
tree with the tests and one patch each; logs `scratch/suites/plants/final_*.log`). The base's margins on the
discs: diameter + 16 Å − planted diameter from −3.4 to +5.8 Å, centres within one pixel. The fixtures' noise is
drawn from fixed seeds.

**The hand-over files** (keys `mic_den`, `mic_topo`, `mic_bin`, `mic_diam`; suffixes `DEN_SUFFIX`,
`TOPO_SUFFIX`, `BIN_SUFFIX`, `DIAMS_SUFFIX`). The compiler probe of the four suffixes (`scripts/
probe_entity_users.py`, plant tree, tests built) found exactly three users: `simple_segdiam_bin_picker`,
`simple_picker_utils` (`DEN_SUFFIX` for thumbnail names) and `simple_mini_stream_utils`; with them accepted
the build passes. The keys are string literals; every one was found and each site read:

| File | Written by | Read by |
| --- | --- | --- |
| `_den` image | `picksegdiam` (`denfname`) for the worker's first picks, p03's own picks and `segdiampick_mics` | `segdiam_bin_picker` and `segdiampick_mics`, for the thumbnail `<mic>_den.jpg` |
| `_topo` image | `picksegdiam` (`topofname`), same callers | nothing; its key is read into a name and deleted |
| `_bin` image | `picksegdiam` (`binfname`), same callers | `picksegdiam%pick_2`, only from `segdiampick_mics` (`mini_stream`); not in the stream |
| `_diams` text | `write_pos_and_diams` from the worker's first picks and p03's own picks | `segdiam_bin_picker` (bins, then box files); `segdiampick_mics` (one line only, a defect) |

No file of the four is ever deleted by SIMPLE; only the keys are (by `segdiam_bin_picker`,
`segdiampick_mics` and p04's set projects). Nothing outside `src/` names them.

**The timing block.** Phase 0's build (the records; products as the base's) against itself, on the first five
micrographs of each set: `prg=pick picker=segdiam`, `prg=pick` with the set's references and `pick_roi=yes`, and
`prg=extract` on the base's reference picks. Three repeats of base against base, interleaved (six runs a cell),
at one thread on CPU 0, four on CPUs 0 to 3 and eight on CPUs 0 to 7; each run alone among this run's jobs after
the one-minute load fell to 2 (1.0 to 1.9 before a run; up to 4.2 after an eight-thread run, its own load).
270 runs, 03:03 to 04:39, none failed. Below, seconds a micrograph from the records (the mean over the five
micrographs, then over the six runs) ± the floor, the larger of the largest difference between two runs and
2 % of the mean. The table by set, team and step, with each floor, is `scratch/keep/tables/p0_timing.tsv`
(`scratch/keep/tools/timing_table.py`); the step tables add one micrograph of each set. The timed build is the
Phase-0 tree before the review's last edits (the reset of `pickref`'s timers in `kill`, the tests' seeds and
comments), which change no timed step.

| set | record | 1 thread | 4 threads | 8 threads |
| --- | --- | --- | --- | --- |
| bgal | SEGPICK | 5.849 ± 0.117 | 2.495 ± 0.265 | 2.121 ± 0.149 |
| SAGA | SEGPICK | 15.197 ± 0.304 | 6.316 ± 0.132 | 5.075 ± 0.197 |
| RYPER | SEGPICK | 7.998 ± 0.160 | 3.555 ± 0.179 | 2.924 ± 0.274 |
| SLC | SEGPICK | 4.755 ± 0.095 | 2.158 ± 0.185 | 1.815 ± 0.128 |
| cistem_tut | SEGPICK | 1.734 ± 0.035 | 0.949 ± 0.076 | 0.988 ± 0.117 |
| bgal | PICK | 4.459 ± 0.089 | 1.798 ± 0.068 | 1.718 ± 0.316 |
| SAGA | PICK | 14.731 ± 0.295 | 6.516 ± 0.202 | 5.524 ± 0.172 |
| RYPER | PICK | 6.061 ± 0.121 | 2.738 ± 0.293 | 2.494 ± 0.256 |
| SLC | PICK | 3.552 ± 0.071 | 1.480 ± 0.074 | 1.269 ± 0.109 |
| cistem_tut | PICK | 1.300 ± 0.026 | 0.671 ± 0.041 | 0.843 ± 0.052 |
| bgal | EXTRACT | 0.321 ± 0.006 | 0.155 ± 0.006 | 0.127 ± 0.004 |
| SAGA | EXTRACT | 0.703 ± 0.014 | 0.299 ± 0.011 | 0.233 ± 0.011 |
| RYPER | EXTRACT | 0.568 ± 0.011 | 0.260 ± 0.007 | 0.213 ± 0.004 |
| SLC | EXTRACT | 0.269 ± 0.005 | 0.153 ± 0.008 | 0.124 ± 0.005 |
| cistem_tut | EXTRACT | 0.108 ± 0.002 | 0.074 ± 0.002 | 0.060 ± 0.004 |

| SEGPICK step | 1 thread (s) | share | 4 threads (s) | 8 threads (s) | largest floor (% of mean) |
| --- | --- | --- | --- | --- | --- |
| cascade non-local means | 17.693 | 49.8 % | 4.633 | 2.391 | 11.9 |
| carbon | 7.167 | 20.2 % | 3.112 | 3.072 | 45.7 |
| cascade ICM | 3.494 | 9.8 % | 3.489 | 3.484 | 2.0 |
| background | 3.012 | 8.5 % | 1.526 | 1.240 | 25.0 |
| cascade median | 1.067 | 3.0 % | 0.284 | 0.153 | 19.6 |
| measures | 1.002 | 2.8 % | 0.980 | 1.014 | 6.3 |
| shrink | 0.875 | 2.5 % | 0.319 | 0.310 | 27.0 |
| threshold | 0.621 | 1.7 % | 0.621 | 0.630 | 3.3 |
| cascade B-spline smoother | 0.130 | 0.4 % | 0.056 | 0.088 | 31.2 |
| reading | 0.120 | 0.3 % | 0.168 | 0.207 | 14.4 |
| background component | 0.118 | 0.3 % | 0.120 | 0.127 | 9.0 |
| writes | 0.101 | 0.3 % | 0.074 | 0.094 | 17.1 |
| cascade low-pass | 0.072 | 0.2 % | 0.026 | 0.038 | 53.3 |
| labels | 0.023 | 0.1 % | 0.024 | 0.026 | 14.3 |
| erosion | 0.022 | 0.1 % | 0.022 | 0.023 | 11.3 |
| cascade edge and damping | 0.013 | 0.0 % | 0.013 | 0.013 | 3.7 |
| cascade copy for viewing | 0.001 | 0.0 % | 0.003 | 0.006 | 150.0 |
| total | 35.532 | | 15.473 | 12.924 | |

| PICK step | 1 thread (s) | share | 4 threads (s) | 8 threads (s) | largest floor (% of mean) |
| --- | --- | --- | --- | --- | --- |
| coarse carbon | 7.150 | 23.8 % | 2.985 | 2.880 | 36.7 |
| fine correlation | 6.749 | 22.4 % | 2.028 | 1.232 | 2.5 |
| coarse peaks | 4.757 | 15.8 % | 3.729 | 3.758 | 65.5 |
| coarse correlation | 3.462 | 11.5 % | 0.913 | 0.490 | 32.0 |
| background | 3.009 | 10.0 % | 1.491 | 1.177 | 19.9 |
| fine micrograph | 1.450 | 4.8 % | 0.516 | 0.542 | 12.4 |
| coarse ice | 1.328 | 4.4 % | 0.463 | 0.490 | 22.4 |
| coarse micrograph | 0.966 | 3.2 % | 0.366 | 0.427 | 37.1 |
| fine references | 0.345 | 1.1 % | 0.146 | 0.172 | 45.7 |
| box file and thumbnail | 0.326 | 1.1 % | 0.167 | 0.178 | 7.3 |
| coarse references | 0.283 | 0.9 % | 0.113 | 0.139 | 38.3 |
| fine peaks | 0.124 | 0.4 % | 0.092 | 0.132 | 97.1 |
| fine position grid | 0.108 | 0.4 % | 0.130 | 0.146 | 41.6 |
| reading | 0.045 | 0.1 % | 0.065 | 0.082 | 17.4 |
| coarse position grid | 0.001 | 0.0 % | 0.001 | 0.001 | 600.0 |
| total | 30.104 | | 13.204 | 11.848 | |

| EXTRACT step | 1 thread (s) | share | 4 threads (s) | 8 threads (s) | largest floor (% of mean) |
| --- | --- | --- | --- | --- | --- |
| windows and normalisation | 1.197 | 60.8 % | 0.344 | 0.188 | 32.4 |
| stack writing | 0.617 | 31.3 % | 0.451 | 0.406 | 16.1 |
| particle buffers | 0.094 | 4.8 % | 0.090 | 0.105 | 94.3 |
| box file | 0.027 | 1.4 % | 0.026 | 0.026 | 12.8 |
| reading and background | 0.022 | 1.1 % | 0.022 | 0.023 | 22.2 |
| project rows | 0.013 | 0.7 % | 0.009 | 0.009 | 44.4 |
| total | 1.970 | | 0.943 | 0.756 | |

Outside the records, a `prg=pick` run with references spends 10 to 23 s (the master remakes the references and
starts the job), a segmentation run under 0.5 s and an extraction run about 1 s (program start; a micrograph's
extraction is 0.1 to 0.7 s). The ranking: segmentation is non-local means (50 % at one thread), carbon (20 %), ICM
(10 %) and the background (8.5 %); ICM, the measures and the threshold do not use threads (3.48, 1.01 and 0.63 s at
every team), and carbon gains nothing beyond four, so at eight threads ICM and carbon lead (3.48 and 3.07 s) before
non-local means (2.39 s). Reference picking is carbon (24 %), the fine correlation (22 %), the coarse peaks (16 %),
the coarse correlation (12 %) and the background (10 %); the coarse peaks do not scale (4.76, 3.73, 3.76 s) and lead
at eight threads, before carbon (2.88 s). The references made twice a micrograph cost 0.63 s of 30.1 (2 %), ice
1.33 s (4 %). Extraction is the windows (61 %) and the stack's write (31 %).

**Findings** for the report:

- Two one-pixel erosions at 4 Å take 16 Å off a diameter; `picksegdiam` documents and `segdiam_bin_picker`
  adds back 8 Å (`2 * SMPD_SHRINK1`). On the planted discs, diameter + 16 Å lies within −3.4 to +5.8 Å of the
  planted diameter.
- In a sparse field the reference picker's thresholds pass noise peaks (30 picks for 6 planted copies).
- `segdiampick_mics` reads one line of each `_diams` file as five diameters, and would call `pick_2` on the
  missing binary file of an empty micrograph (`mini_stream` only).
- None of the four hand-over files is ever deleted.
- `flag_ice` adds its tile scores inside `omp critical`, so their order follows the team.
- `exec_gaupick` can leave `nptcls` unset on its competitive path.
- Arguments that are optional but always given or never given: `mic_mask` of
  `read_mic_subtr_backgr_shrink` (never), `mic4viz` of the cascade (always, used without `present`),
  `subtr_backgr` of `read_mic_raw_pickref` (always).

**Files changed.** Twelve, all rows of the file table with Phase 0:
`src/main/pick/simple_picksegdiam.f90`, `simple_pickref.f90`, `simple_picker_utils.f90`;
`src/main/image_processing/simple_micproc.f90`; `src/main/stream/simple_mini_stream_utils.f90`;
`src/main/strategies/parallelization/simple_preprocess_strategy.f90`; `src/main/stream/simple_stream_tester.f90`;
`src/main/commanders/test/simple_test_pick_fixture.f90` (new); `scripts/tools/preprocess_bench.py`,
`scripts/tests/test_preprocess_bench.py`; `docs/guides/preprocess_bench.md`; this note (section 3 and this entry).
No new suite, so `simple_commanders_test_class.f90` and the test UI's help are unchanged. The shared files of R9
are listed in `scratch/keep/merge_notes.md`: the reader, its test and the guide gained a block each, appended.

**Exit.** As the plan's Phase 0:

- the builds and gates pass: base and the run's Release and Debug, each with its fast gate, and
  `scripts/check_tree.sh` (above);
- the fixture's sizes and counts are above; no set is left out;
- the base's seconds by step at the three teams, with the floor, are above and in
  `scratch/keep/tables/p0_timing.tsv`;
- the products that repeat, and the exclusions, are declared above; the base and the final Phase-0 build give
  the same bytes on all 21 cases (`scratch/keep/id_base/<case>/cmp_A1_B2.txt`, the base's seed-1 products beside
  them in `A1/`);
- the planted tests pass on the base and fail on each of their five plants;
- the readers of the four hand-over files are listed above, the suffixes by the compiler probe.

Tools for the later phases are in `scratch/keep/tools/` (`idcase.sh` and `idcmp.py` for identity, with the
exclusions frozen; `timing_block.sh`, `timing_table.py`, `timing_summary.py`; `make_blocks.sh`;
`freeze_refpicks.sh`; `pre_case.sh`; `plant.py` with the plant tree in `scratch/keep/plants/`).

### Phase 1, picks that repeat (2026-12-31, dell)

**Outcome.** Both items are kept. Item A, decision 2's keyed draws of the carbon clustering, makes a
micrograph's picks independent of its place in the worker's list. Item B fixes a defect of the base that the same
test found in reference picking. Under the floor first frozen, item A failed on two cells and the phase stopped
(06:37). Ruling R13 then replaced the floor (section 6), and R14 judged item A from the comparison that had run, at
seed 1 and with no new picking: it passes, with two cells marked. The maintainer has since ruled that R13's
floors stand (R15). The diagnostic of the stop is kept below.

**What changed.** Two items, each with its own comparison and its diff under `scratch/keep/items/`.

- **Item A, keyed draws of the carbon clustering (decision 2).** `flag_amorphous_carbon` no longer reseeds the
  process (`seed_rnd`) and no longer shuffles with the process's generator (`ran_tabu`): each of its 300 restarts
  permutes its initial labels with `rnd_keyed_partial_shuffle`, keyed by the restart within a scope the caller
  gives. The scope of a micrograph comes from `carbon_draw_scope(micname)` beside it in `simple_micproc`: the run's
  seed if one was given (`rnd_seed_if_given`), picking's program and the carbon pass, and the micrograph's file
  name without its folder (`rnd_lane` of its FNV-1a hash), as motion correction keys a movie. `simple_rnd` gains
  `RND_PROG_PICK`, `RND_PASS_CARBON` and the family `RND_FAM_CARBON`. Both pickers pass the scope:
  `picksegdiam` (`pick_1`, `pick_3`) always, `pickref%refpick(draw_scope, self_refine)` under `pick_roi=yes`, from
  `exec_refpick` and `exec_gaupick`. Interfaces, as they read now:

  ```fortran
  subroutine flag_amorphous_carbon( micrograph, picking_mask, draw_scope )   ! draw_scope: type(rnd_key)
  function carbon_draw_scope( micname ) result( draw_scope )
  ! e.g.  call flag_amorphous_carbon(mic_shrink, picking_mask, carbon_draw_scope(micname))
  ```

- **Item B, the references left as given (a defect of the base).** The order test below showed reference picking
  still order-dependent after item A. An instrument (a copy of the tree with checksums at each stage of a pick,
  `scratch/keep/instr/`) found the cause: `pickref%new` transformed the given references forward and back in
  place to cut them to its grid, and the round trip is not exact, so the references drifted at every `new` (two
  a micrograph) and a micrograph's picks depended on how many micrographs the process had picked before it (the
  references' checksum of a micrograph picked second differs from the same micrograph picked alone; the picked
  positions moved by a pixel). `new` now transforms each reference in a per-thread copy (`alloc_imgarr`,
  `copy_fast`) and takes the references `intent(in)`. Section 7's rule for a defect of the replaced code applies:
  the correct result is kept, the defect is shown by a test and recorded. The test is a new sub-suite of
  `unit_image`, `reference picker` (`simple_pickref_tester`, `test_new_keeps_references`: preparing the coarse and
  the fine grid leaves three noise references bit for bit as given); it fails on the base with the test added
  (`scratch/suites/plants/p1_reference_picker_on_base.log`) and passes on the fix (0.09 s).

**Picks that repeat** (the exit's first item). Twenty SAGA micrographs (positions 13 to 32 in name order, chosen
because the keyed draws change four of them) were imported as micrographs into a project in name order, one in
reverse order and twenty single-micrograph projects (`scratch/keep/fixture/SAGA/order/`), and picked at one
thread and seed 1 with both pickers (`scratch/keep/tools/ordercase.sh`, `ordercmp.sh`: each micrograph's box file
compared byte for byte, list against reversed list and list against alone).

| Tree | Segmentation: micrographs that differ | Reference picking: micrographs that differ |
| --- | --- | --- |
| Phase 0 (list against reversed) | 7 of 20 | 5 of 20 |
| Phase 0 with item A | 0 of 20 (and alone) | 3 of 20 (the drifting references) |
| Phase 1 (items A and B) | 0 of 20, list, reversed and alone | 0 of 20, list, reversed and alone |

The check fails on the base, so it can fail; on the tree with both items no comparison of the 40 differs for
either picker (`scratch/logs/ordercmp_p1_{seg,ref}.txt`).

**Products by team** (the exit's second item; frozen here). The tree with both items on the identity block at 1,
4 and 8 threads (`scratch/id/<case>/cmp_p1f_T1_T{4,8}.txt`): the box files of both pickers and of `pick_extract_set` are
the same bytes at 1, 4 and 8 threads on all five sets, and so are the preprocessing worker's first picks; the
thumbnails are too, except RYPER's at 8 threads; the extracted stacks differ at 4 and at 8 threads on every set;
the project rows do not (only the job history records the thread count). The same table as the base's in
Phase 0. The thread rule of section 6 holds every later phase to it.

**The base's profile and the floors** (the exit's third item, measured on the tree with items A and B, the tree
the plan meant to leave): seeds 1 to 8, every micrograph of every set, both pickers (80 runs,
`scratch/logs/setpick_profile2.log`, box files in `scratch/prof/<picker>_<set>/p1_s<seed>/1_pick`). The pick rule's
script (`scratch/keep/tools/pickrule.py`, standard library: two folders of box files in; picks within 8 Å matched
one to one, closest pairs first; both shares and every unmatched pick out; exit status the verdict) was shown on
planted pairs first (`scratch/keep/plants/pickrule/`): the same folder passes at a floor of 1; one pick moved by
10.4 Å is unmatched in both folders and fails; one moved by 5.2 Å matches; a dropped and an added pick each fail
one share; a missing folder is refused (status 2). The floors, the lowest share of the 28 pairs of seeds in either
direction, were frozen before any comparison of two trees ran (`scratch/keep/tables/p1_pickrule_floors.tsv`,
md5 `0c410c6a89c32af054b38904b05884ee`; every pair in `p1_profile_pairs.tsv`):

| Set | Segmentation: lowest share between two seeds | Reference picking: lowest share between two seeds |
| --- | --- | --- |
| bgal | 1 | 1 |
| SAGA | 0.998597 | 0.998204 |
| RYPER | 1 | 0.999491 |
| SLC | 0.999206 | 0.996655 |
| cisTEM | 1 | 1 |

Carbon is found on few micrographs, so only SAGA, SLC and RYPER's references vary with the seed. These per-set
lowest shares are now each cell's line for *within a seed's effect*. The floors that judge an item are R13's,
from the same profile, frozen for every later phase (`scratch/keep/tables/p1_pickrule_floors_r13.tsv`, md5
`17058454fe443f3edcc026a4e1111c08`, both columns; the first file is kept): a picker's yardstick is the largest
unmatched share between two seeds on any set, 0.001403 for segmentation and 0.003345 for reference picking, and a
cell passes when both shares are at least 0.995791 (segmentation) or 0.989965 (reference picking). The script
names each cell's outcome (`pickrule.py compare --floor --floor-seed`, `pickrule_item.sh` on the R13 file), shown
first on three planted pairs, one per outcome (`scratch/keep/plants/pickrule_r13/`: unchanged picks, within;
three picks moved by 10.4 Å of 5222, marked and listed; thirty moved, fails with exit status 1).

**The items' pick rule** (seed 1, every micrograph of every set; `scratch/keep/tools/pickrule_item.sh`, reports
`scratch/keep/tables/pickrule_{A,B}_r13_<set>_<picker>.txt`):

| Item | Comparison | Within a seed's effect | Kept, marked | Fails |
| --- | --- | --- | --- | --- |
| A, keyed carbon draws | Phase 0 with A against Phase 0 | 8 cells | SAGA segmentation 0.998449 and 0.998080 (47 unmatched picks); SLC reference picking 0.996351 and 0.998679 (49) | none |
| B, references as given | both items against Phase 0 with A | 10 cells (every share 1) | none | none |

The marked cells' moved picks are listed in their reports and drawn (`scratch/keep/review/phase1/itemA_marked/`,
every micrograph with a moved pick: on SAGA 3657633 (26), 3657741 (10), 3657799 (6) and 1582057 (5); on SLC
14488783 (31), 14566346 (13) and 13488668 (5)); two micrographs a set and picker before and after each item are
drawn in `itemA/` and `itemB/` (white: matched within 8 Å; red: only before; cyan: only after). On SAGA the moved
picks lie where carbon is flagged.

The diagnostic of the stop: the carbon found on the four SAGA micrographs that make most of item A's difference,
by tree and seed (%): 3657633: Phase 0 5.8, keyed draws seed 1 2.5, seeds 2 to 8 5.2 to 5.8; 3657741: Phase 0 2.3,
seed 1 0, seeds 2 to 8 2.3; 3657799: Phase 0 none, every keyed seed 1.8; 1582057: Phase 0 0.6, seed 1 0, seed 6 0.6.
Seed 1 of the keyed draws gives the atypical outcome on two of them; on 3657799 every keyed seed flags carbon and
the base flags none. R13 reads from the same profile that the first floor fails the unchanged tree against its
own held-out seed in these two cells (seed 1's unmatched share 2.71 and 2.36 times the largest among the other
seven seeds), and that a floor of 1 on the sets where no seed moves a pick would let no rounding item move one.

**Timing** (before: the Phase-0 tree, `scratch/keep/build_p0`; after: this phase's Release tree;
`scratch/keep/tools/timing_pair.sh`, log `scratch/logs/timing_p1.log`): both pickers with the stream's settings on
the timing block of all five sets, the two builds interleaved, three repeats each at the pinned teams of 1, 4 and
8 threads, 180 runs from 07:19 to 08:47, every one with exit status 0, alone on the machine (the 1-minute load at
the runs' starts 1.02 to 2.00, median 1.51; at their ends up to 3.35, the runs' own threads). Seconds a
micrograph, summed over the five sets, against Phase 0's floor summed the same way
(`scratch/keep/tools/timing_compare.py`, every step in `scratch/keep/tables/p1_timing_compare.tsv`; the
after-tree's table by set in `p1_timing.tsv`):

| Step | 1 thread: before, after (floor) | 4 threads | 8 threads |
| --- | --- | --- | --- |
| segmentation, total | 35.137, 35.049 (0.711) | 15.129, 15.229 (0.837) | 12.386, 12.439 (0.865) |
| segmentation, carbon | 7.158, 7.064 (0.189) | 3.045, 3.128 (0.769) | 2.903, 2.981 (0.820) |
| reference picking, total | 29.576, 29.304 (0.602) | 12.581, 12.752 (0.678) | 11.429, 11.275 (0.905) |
| reference picking, coarse carbon | 7.171, 7.140 (0.143) | 2.891, 3.035 (0.574) | 3.015, 2.874 (0.583) |
| reference picking, coarse references | 0.284, 0.175 (0.006) | 0.112, 0.100 (0.013) | 0.138, 0.136 (0.024) |
| reference picking, fine references | 0.345, 0.237 (0.007) | 0.143, 0.141 (0.012) | 0.170, 0.179 (0.040) |

No step that the phase changes is slower than its floor: the keyed restarts cost what the process's generator
did, and the references, transformed in copies, take 0.41 s instead of 0.63 s at one thread. Of the 102 rows two
are marked slower, both steps that the phase does not touch and both at the record's resolution of 1 ms, where
Phase 0's base runs never differed and the floor is 0: the copy of the cascade for viewing (segmentation, one
thread; one RYPER run recorded 1 ms instead of 0) and the coarse position grid (reference picking, four threads;
RYPER 0.20 to 0.33 ms, SAGA 1.00 to 1.33 ms). They are recorded, not acted on.

The ranking as the steps stand after the phase. Segmentation: non-local means (17.71 s, 50.5 % at one thread),
carbon (7.06 s, 20.2 %), ICM (3.49 s, 10.0 %), the background (2.62 s, 7.5 %); at eight threads ICM (3.48 s),
carbon (2.98 s) and non-local means (2.39 s). Reference picking: carbon (7.14 s, 24.4 %), the fine correlation
(6.67 s, 22.8 %), the coarse peaks (4.75 s, 16.2 %), the coarse correlation (3.45 s, 11.8 %), the background
(2.61 s, 8.9 %); at eight threads the coarse peaks (3.69 s), carbon (2.87 s) and the fine correlation (1.13 s). The
first and second steps of each picker at every team are later phases' work: non-local means and ICM Phase 3's,
carbon's restarts, the correlation on the bank and the coarse peaks Phase 5's. Nothing goes to the closing list
from this phase.

**Readings of the plan** (section touched):

- 2.3, thread-seconds by step: the records hold per-thread seconds only for the correlation and for extraction's
  windows. At one thread the wall seconds are the thread-seconds; the tables give wall seconds by step at 1, 4 and
  8 threads.
- 6, "every unmatched pick listed with its score and the threshold it met": a box file holds no score; the
  comparison lists each unmatched pick's centre and the value of its fifth column (a segmentation pick's
  diameter, which met the size bounds; -3 for a reference pick).
- The pick rule is run with the pickers at four threads: their box files are the same bytes at 1, 4 and 8
  threads (above), so the shares are those of one thread.
- 7, a defect of the replaced code: item B is such a fix, outside decision 2, made in this phase because the
  phase's exit needs it; it changes results at rounding (no pick moved by 8 Å) and is an item of its own.

**Files changed** in this phase: `src/utils/math/simple_rnd.f90`, `src/main/image_processing/simple_micproc.f90`,
`src/main/pick/simple_picksegdiam.f90`, `simple_pickref.f90`, `simple_pickref_tester.f90` (new),
`simple_picker_utils.f90`, `src/main/commanders/test/simple_commanders_test_class.f90`,
`src/main/ui/simple_test/simple_test_ui_class.f90` (the sub-suite `reference picker` and its help), this note
(section 6, R13 and R15; this entry). Each item's diff: `scratch/keep/items/p1_A_keyed_carbon_draws.diff`,
`p1_B_references_unchanged.diff`. No shared file of R9.

**Builds and gates** (`scratch/logs/p1_*.log`): Release `recompile.sh --with-tests` 46.4 s, fast gate 15 of 15
(16.5 s); Debug 126.1 s, fast gate 15 of 15 (70.5 s); `scripts/check_tree.sh` passes; no compiler warning.
`unit_image` (with `reference picker`), `unit_stream`, `lib_stream suite=pick_and_extract` and
`suite=picking_references` pass in Release and in Debug (`scratch/suites/p1_build*/`). The source is byte for byte
the tree the order test, the products by team and the profile measured; the Gaussian picker ran on the changed
interface (`scratch/gau_check/run.log`, 118 picks).

**Exit.** As the plan's Phase 1: (1) at one thread a micrograph's picks have the same bytes alone, in a list of
twenty and in that list reversed, for both pickers (above); (2) the table of products by team is measured and
frozen (above); (3) the base's profile over eight seeds is measured, and the pick rule's floors are frozen (R13's,
beside the per-set lowest shares). Section 2.3's records before and after are measured and ranked (Timing, above).

### Phase 2, the micrograph for picking (2026-12-31, dell)

**Outcome.** One item kept, one restored. Item C, the micrograph as an object (`pick_mic`) under both pickers with
one forward transform, keeps segmentation's products bit for bit and moves reference picking at rounding within
its pick rule (two cells marked); it also removes a defect of the base, shown by a test. Item E, decision 1 (the
background at the picking sampling), fails its pick rule on seven of ten cells and is restored and recorded. The
exit holds: `simple_pickref` holds no micrograph at module level, nothing calls `read_mic_subtr_backgr_shrink`
(deleted with the uncalled `read_mic_subtr_backgr`; the build with tests proves it), and the records are measured
before and after.

**The interface of `pick_mic`** (`src/main/pick/simple_pick_mic.f90`), written here before its bodies and shown
as built. One micrograph as both pickers take it: read from its file or given in memory, transformed once, and
handed to a picker at the sampling it asks for, its particles white. It replaces `read_mic_subtr_backgr_shrink` of
`simple_micproc` and the module variables `mic_raw`, `smpd_raw`, `ldim_raw` and the routine `read_mic_raw_pickref`
of `simple_pickref`. Against the text written first, the review removed a flag nothing read (`l_backgr`) and added
`bench_context`, the records' context line (section 2.3: a type writes its own context).

```fortran
type :: pick_mic
    private
    type(string) :: name              ! the micrograph's file name: it keys the draws and names the records
    type(image)  :: spec              ! its spectrum, made once
    integer      :: ldim(3) = 0       ! its size (pixels)
    real         :: smpd    = 0.      ! its sampling (A a pixel)
    logical      :: l_black, l_empty, exists
    real(dp)     :: rt_read, rt_backgr, rt_ft, rt_resample    ! the record's seconds
  contains
    generic :: new => new_from_file, new_from_image
    procedure :: resample             ! the micrograph at a sampling: Fourier crop, particles white, real space
    procedure :: flag_ice             ! the ice of the micrograph, flagged in a picking mask (on the spectrum)
    procedure :: get_name, get_ldim, get_smpd, is_empty, black_particles
    procedure :: bench_context, bench_timings                 ! its lines of a picker's record
    procedure :: kill
end type pick_mic

subroutine new_from_file ( self, fname, smpd, pcontrast, backgr )   ! pcontrast black|white; backgr: subtract 400 A
subroutine new_from_image( self, img, fname, pcontrast, backgr )    ! the micrograph of fname, already in memory
subroutine resample( self, smpd, img )                              ! img made here, at smpd (at least the micrograph's)
subroutine flag_ice( self, mask )                                   ! mask: the coarse picking grid's
```

The pickers take the object; they no longer read a file or take the contrast:

```fortran
call mic%new(micname, smpd, params%pcontrast, backgr=.true.)
call segpicker%pick(mic, moldiam_max, thumbfname=fname_thumb_den)   ! picksegdiam: resamples to 4 A inside
call refp%new(mic, params%particle_density, SMPD_SHRINK1, pickrefs, offset=OFFSET, roi=l_roi, thres=params%thres)
call refp_refine%new(mic, params%particle_density, SMPD_SHRINK2, pickrefs, offset=1, thres=params%thres)
call refp%refpick(mic, refp_refine)                                  ! the ice from mic, the carbon draws keyed by its name
call mic%kill
```

**What changed.** Two items, each with its own comparison and diff under `scratch/keep/items/`.

- **Item C, the micrograph for picking** (`p2_C_pick_mic.diff`). `pick_mic` reads the micrograph (or copies it
  from memory, the seam of decision 3), tests it for emptiness, subtracts its background when asked and transforms
  it once. `resample` crops that spectrum to the size the sampling gives, flips the contrast of black particles,
  scales by the micrograph's pixel count and transforms back: element for element what segmentation's reader did
  to the whole spectrum before cropping it, so segmentation keeps its bits. `simple_pickref` loses its module
  variables and `read_mic_raw_pickref`; `pickref%new(mic, pdensity, smpd_shrink, refs, ...)` takes the grid's
  micrograph from `resample` (and its size from the result, so that the crop size has one owner) and the contrast
  for the thumbnail from `black_particles`; `refpick(mic, self_refine)` flags ice through `mic%flag_ice` (micproc's
  `flag_ice` on the spectrum: no transform of the whole micrograph, no round trip) and keys the carbon draws by
  `carbon_draw_scope(mic%get_name())`, so the draw key is no longer an argument. `picksegdiam`'s `pick_1` and `pick_3`
  take the object (`pick_2` reads its binary file until Phase 4) and `write_bench(mic, part, numlen)` writes the
  micrograph's lines. The callers make and kill one `pick_mic` per micrograph: `exec_refpick`, `exec_segdiampick`
  and `exec_gaupick` (whose competitive loop now crops one spectrum for every diameter), `segdiam_bin_picker%pick`,
  `segdiampick_preprocess` and `segdiampick_mics`. The worker's unused first-micrograph read is gone, and
  `segdiampick_mics`, which used only its size, reads the header. Interfaces as they read now:

  ```fortran
  subroutine new( self, mic, pdensity, smpd_shrink, imgs, offset, roi, nboxes_max, thres )   ! pickref
  subroutine refpick( self, mic, self_refine )                                                ! pickref
  subroutine pick_1( self, mic, moldiam_max, denfname, topofname, binfname, empty, thumbfname ) ! picksegdiam
  subroutine pick_3( self, mic, moldiams, denfname, topofname, binfname, empty )                ! picksegdiam
  subroutine write_bench( self, mic, part, numlen )                                             ! picksegdiam
  ```

- **Item E, decision 1, the background at the picking sampling** (`p2_E_background_at_sampling.diff`, restored).
  `pick_mic` transformed the micrograph without its background and `resample` subtracted the 400 Å background from
  each micrograph it handed out, at 4 Å (segmentation, the coarse grid) and 2 Å (the fine grid).

**Item C's gates.** Segmentation is identical: on the identity block at one thread and seed 1 (the Phase-1 tree
`scratch/keep/build_p1` against this tree, at one absolute path; `scratch/keep/tools/id_items.sh`, reports
`scratch/id/<case>/cmp_P2b_P2c.txt`) every product of `prg=pick picker=segdiam` on the five sets and of the
preprocessing worker's first picks (63 files: `_den`, `_topo`, `_bin`, `_diams`, micrographs, CTF) has the same
bytes, and so has `prg=extract`; on every micrograph of every set (seed 1, four threads) the segmentation box files
are the same bytes, 125 of 125 (`scratch/keep/tables/p2_C_seg_wholeset_bytes.txt`). Reference picking changes at
rounding: the base cropped its fine grid from a micrograph that its coarse `new` had transformed forward and back in
place (and flagged ice on one transformed twice), and the two pickers scaled by the pixel count on either side of the
transform, so no single spectrum gives both pickers the base's bits. On the identity block its box files are the
same, its thumbnails differ, and so does one bgal micrograph of `pick_extract_set` (box file, stack, rows). Its pick
rule (R13; `pickrule_item.sh p1 pc p2C`, exit status 0; reports
`scratch/keep/tables/pickrule_p2C_<set>_<picker>.txt`):

| Set | Segmentation (shares, unmatched) | Outcome | Reference picking (shares, unmatched) | Outcome |
| --- | --- | --- | --- | --- |
| bgal | 1, 1 (0) | within | 1, 1 (0) | within |
| SAGA | 1, 1 (0) | within | 0.998770, 0.997542 (39) | kept, marked |
| RYPER | 1, 1 (0) | within | 0.999915, 0.999491 (7) | kept, marked |
| SLC | 1, 1 (0) | within | 0.999492, 1 (5) | within |
| cisTEM | 1, 1 (0) | within | 1, 1 (0) | within |

The marked cells' moved picks lie on micrographs whose region of interest changed: on SAGA 3657741 (18 picks),
3657687 (11), 3657633 (8) and 1582057 (2), the coarse grid's positions inside the region (from the records) went from
174816 to 179296, 179296 to 178464, 171118 to 175286 and 178058 to 179296; these are the carbon micrographs of
Phase 1's diagnostic, where the clustering's outcome turns on small differences of its input. RYPER's seven are on
24229746. The moved picks are listed in the reports and drawn (`scratch/keep/review/phase2/itemC_marked/`, and two
micrographs a set and picker in `itemC/`; white: matched within 8 Å, red: only before, cyan: only after).

**The defect, shown by a test** (section 7). `simple_pickref_tester` gains `test_picks_repeat`: a micrograph of four
planted copies of an asymmetric reference, picked twice in one process on a coarse and a fine grid, gives the same
positions and scores bit for bit. Written in the Phase-1 interface (one micrograph read once, two rounds of `new`;
`scratch/keep/plants_p2/p1_test_picks_repeat_on_p1.patch`) it fails on the Phase-1 tree, "a second pick of the
micrograph gives the same scores" (`scratch/suites/plants_p2/p1_test_picks_repeat_on_p1.log`); on this tree it
passes. `test_new_keeps_references` now builds its micrograph in memory and writes no file.

**The tests of `pick_mic`** (`simple_pick_mic_tester`, sub-suite `pick micrograph` of `unit_image`, 8 checks,
0.1 s): `resample` against its definition step by step (the old reader's order) bit for bit at 4 and 2 Å, both
contrasts, with and without the background; a sampling asked for again after another gives the same bits and the
given image stays as given; the micrograph from its file and from memory give the same bits, size, sampling and name.
Planted faults (`scratch/keep/plants_p2/plant_*.patch` on a copy of the tree, `scratch/keep/tools/plant_run.sh`):
no contrast flip fails the definition; the image from memory without its background fails the definition and the
file-against-memory check; a transform round trip of the spectrum inside `resample` (the base's kind of defect)
fails the definition and the repeat. A fourth plant, scaling the spectrum by the pixel count and back around the
crop, left the bits unchanged (its output equals the definition by construction and the round trip came back
exact): not a fault, recorded and replaced by the round trip.

**Item E's gate: fails, restored.** The pick rule (`pickrule_item.sh pc pe p2E`, exit status 1; reports
`scratch/keep/tables/pickrule_p2E_*.txt`):

| Set | Segmentation (shares, unmatched) | Outcome | Reference picking (shares, unmatched) | Outcome |
| --- | --- | --- | --- | --- |
| bgal | 0.899081, 0.911474 (983) | fails | 0.997819, 0.998973 (25) | kept, marked |
| SAGA | 0.751089, 0.747941 (6799) | fails | 0.980809, 0.990548 (302) | fails |
| RYPER | 0.882596, 0.873794 (1483) | fails | 0.998557, 0.997372 (48) | kept, marked |
| SLC | 0.764893, 0.760463 (1798) | fails | 0.993495, 0.987973 (183) | fails |
| cisTEM | 0.844181, 0.853440 (610) | fails | 0.999083, 0.997712 (7) | kept, marked |

To tell the decision from a fault of its implementation, an instrument on a copy of the tree
(`scratch/keep/plants_p2/instr_diag_background.patch`, logs `scratch/suites/plants_p2/diag/`) made the 4 Å micrograph
both ways. On bgal the two differ by 1.2·10⁻⁴ of the micrograph's standard deviation (root mean square) more than
400 Å from the edges and by 0.65 % within 400 Å of them; on SAGA by 5.5·10⁻⁴ and 3.2 %. The implementation is
faithful; the edges change as the decision said. Yet segmentation's moved picks are spread over the micrograph in
proportion to its area (bgal: 433 within 400 Å of an edge, 550 inside; SAGA 2607 and 4192), and the drawings
(`scratch/keep/review/phase2/itemE_failed/`, `itemE_failed_marked/`) show components lost and found across the whole
field (bgal 00042: 277 picks before, 234 after, 157 only before, 114 only after): a global step of the cascade or the
threshold carries the edges' change to every pick. Which step does is not measured here. The records of the whole-set
runs (untimed: five runs side by side at four threads) put the background at 0.678 s a micrograph before and 0.050 s
after for segmentation, 0.576 and 0.252 s for reference picking.

**Products by team** (the thread rule; this tree on the identity block at 1, 4 and 8 threads, `scratch/id/<case>/
cmp_p2f_T1_T{4,8}.txt`): the box files of both pickers and of `pick_extract_set` are the same bytes at 1, 4 and 8
threads on all five sets, and so are the worker's first picks; RYPER's thumbnails differ at 8 threads; the extracted
stacks differ at 4 and 8; the project rows differ only in the job history's thread count. Phase 1's table, unchanged.

**The review** (a reader given the diff and the rules, not the conclusions): it confirmed segmentation's bits by
reading and found that the `PICK` record counted the resampling twice (`pickref%new`'s micrograph timer spanned the
call); fixed, with the smaller points it raised (the emptiness test timed in the read, `l_empty` false until a
micrograph is made, an import moved into its procedure, two comments, the crop size taken from the resampled
micrograph, `l_backgr` removed, `bench_context` added). The fixed tree gives the measured item C's bytes in all 21
identity cases (`scratch/id/<case>/cmp_P2c_P2c4.txt`) and on all 250 box files of the whole sets
(`scratch/keep/tables/p2_final_vs_C_wholeset_bytes.txt`); the `PICK` record now accounts for 100.00 % (100.77 %
before).

**Timing** (before: the Phase-1 tree, `scratch/keep/build_p1`; after: this phase's Release tree;
`scratch/keep/tools/timing_pair.sh`, log `scratch/logs/timing_p2.log`): both pickers with the stream's settings on
the timing block of all five sets, the two builds interleaved, three repeats each at the pinned teams of 1, 4 and 8
threads, 180 runs from 09:39 to 11:07, every one with exit status 0, alone among the run's jobs (the 1-minute load at
the runs' starts 1.01 to 2.00, median 1.53; at their ends up to 3.87, the runs' own threads). Seconds a micrograph,
summed over the five sets, against Phase 0's floors summed the same way (`scratch/keep/tools/timing_compare.py`,
every step in `scratch/keep/tables/p2_timing_compare.tsv`; the after-tree's table by set in `p2_timing.tsv`). The
micrograph's preparation changed its steps' names, so it is compared as a group
(`scratch/keep/tools/timing_groups.py`, `p2_timing_groups.tsv`: segmentation's reading, background and shrink against
reading, background, transform and resampling; reference picking's reading, background, coarse and fine micrograph
and coarse ice against the same with transform and resampling; the group's floor is the sum of its old steps' floors;
shown to pass the same records and to fail them with a planted floor of zero):

| Step | 1 thread: before, after (floor) | 4 threads | 8 threads |
| --- | --- | --- | --- |
| segmentation, total | 35.063, 34.668 (0.711) | 15.039, 15.017 (0.837) | 12.380, 12.448 (0.865) |
| segmentation, the micrograph | 3.615, 3.207 (0.132) | 1.744, 1.581 (0.113) | 1.445, 1.302 (0.116) |
| reference picking, total | 29.322, 27.226 (0.602) | 12.666, 12.036 (0.678) | 11.334, 10.442 (0.905) |
| reference picking, the micrograph | 6.378, 4.325 (0.154) | 2.591, 1.972 (0.161) | 2.377, 1.654 (0.240) |
| of which coarse ice | 1.303, 0.477 (0.027) | 0.435, 0.179 (0.019) | 0.453, 0.172 (0.057) |
| of which coarse and fine micrograph | 2.413, 0.483 (0.048) | 0.863, 0.175 (0.037) | 0.907, 0.138 (0.100) |
| of which reading | 0.045, 0.104 (0.002) | 0.064, 0.123 (0.002) | 0.076, 0.134 (0.002) |

After the phase the micrograph costs, summed over the five sets at one thread, 0.41 s for its one transform and 0.05
s (segmentation) or 0.24 s (reference picking, two grids) for its resamplings; the background stays at 2.6 s for each
picker. Reference picking is 2.1 s (7 %) faster at one thread, 0.6 and 0.9 s at four and eight: its micrograph is
transformed once instead of three times forward and three times back, and its ice is cut from the spectrum.
Segmentation saves the inverse transform that served only for a size, 0.4 s at one thread. No step is slower than its
floor but one: reference picking's `reading` (+0.06 s over the five micrographs at every team), which now holds the
emptiness test the micrograph makes for segmentation, a pass that the base's reference picker never made (12 ms a
micrograph). It is recorded, not acted on: that part of item C is of rounding kind, the timing rule of section 6
binds identical items, and the group the step belongs to is 2.1 s faster. Segmentation's steps, the identical part,
are none of them slower.

The ranking as the steps stand after the phase. Segmentation at one thread: non-local means 17.70 s (51.1 %), carbon
7.10 s (20.5 %), ICM 3.49 s (10.1 %), the background 2.64 s (7.6 %), the median 1.06 s, the measures 1.00 s; at eight
threads ICM 3.49 s, carbon 3.10 s, non-local means 2.39 s. Reference picking at one thread: carbon 7.10 s (26.1 %),
the fine correlation 6.67 s (24.5 %), the coarse peaks 4.75 s (17.4 %), the coarse correlation 3.46 s (12.7 %), the
background 2.61 s (9.6 %); at eight threads the coarse peaks 3.57 s, carbon 2.93 s, the fine correlation 1.12 s. The
first and second steps of each picker at every team are Phase 3's (non-local means, ICM) and Phase 5's (carbon, the
correlation on the bank, the coarse peaks). The background, which decision 1 addressed, is fourth for segmentation
and fifth for reference picking: a row of the closing list (2.6 s of 34.7 and of 27.2 at one thread over the five
micrographs; decision 1's form moves segmentation's picks, above).

**Readings of the plan** (section touched):

- 3, decision 1, and the phase notes ("segmentation, which is the picker that subtracts the background in the
  stream"): p04 sets `pick_roi=yes`, and `exec_refpick` subtracts the background whenever the region of interest is
  picked, so the reference picker subtracts it in the stream too. Decision 1 lives in `pick_mic`, which serves both
  pickers, and was judged on both.
- The phase notes expected one cropped spectrum to give both samplings the same bits. It does for segmentation; for
  reference picking it cannot (above), so that part of item C is of rounding kind and was judged by the pick rule, as
  the notes provide, with the defect it removes shown by a test (section 7).
- 2.3, records: `pick_mic` writes its own lines of both records, `micrograph size` (context) and `reading`,
  `background`, `transform`, `resampling` (timings); the pickers no longer time them (`shrink` leaves `SEGPICK`; a
  reference pick's coarse and fine `micrograph` steps keep their own copies and low-pass). The reader needs no change.
- 2.3, the order of items: decision 1 addresses more seconds than item C but needs `pick_mic`, and the phase notes
  put it last.
- The ice: `simple_micproc` sits below `src/main/pick` in the import tiers, so `flag_ice` cannot take a `pick_mic`;
  the micrograph flags its own ice by calling it on its spectrum (`pick_mic%flag_ice`).

**Findings for the report.**

- Segmentation's picks follow a change of 10⁻⁴ of its input across the whole micrograph (item E). The items of
  rounding kind still ahead (Phase 3's fused filter and ICM, Phase 4's threshold) meet the same sensitivity, and the
  card's version of the cascade will too.
- Older defects seen and left: `subtract_background` (`simple_image_ops.f90`) selects on its optional `mode` even when
  it is absent; the reference picker's thumbnail shows white particles for `pcontrast=white` while segmentation's
  are always black; an empty micrograph now pays its background and transform before the picker returns.
- `segdiampick_preprocess` keeps an unused argument, `moldiam_max`; its caller is Phase 4's file.
- Stale texts outside the run's files: the skill `simple-main-pick` (the module variables of `simple_pickref`, "no
  unit sub-suite runs a picker") and the generated indexes (regenerated in Phase 7).

**Files changed** in this phase: `src/main/pick/simple_pick_mic.f90` and `simple_pick_mic_tester.f90` (new),
`simple_pickref.f90`, `simple_pickref_tester.f90`, `simple_picker_utils.f90`, `simple_picksegdiam.f90`,
`simple_segdiam_bin_picker.f90`, `src/main/stream/simple_mini_stream_utils.f90`,
`src/main/image_processing/simple_micproc.f90`, `src/main/commanders/test/simple_commanders_test_class.f90` and
`src/main/ui/simple_test/simple_test_ui_class.f90` (the sub-suite `pick micrograph`),
`docs/guides/preprocess_bench.md` (R9: the two bullets name the transform and the resampling;
`scratch/keep/merge_notes.md`), this note.

**Builds and gates** (`scratch/logs/p2_*.log`): Release `recompile.sh --with-tests` 22 s, fast gate 15 of 15 (12.3 s);
Debug 98 s, fast gate 15 of 15 (70.3 s, over the 60 s budget, which warns, as in Phase 0); `scripts/check_tree.sh`
passes; no compiler warning. `unit_image` (with `pick micrograph` and `reference picker`), `unit_stream`,
`lib_stream suite=pick_and_extract` and `suite=picking_references` pass in Release and in Debug
(`scratch/suites/p2_build*/`).

**Exit.** As the plan's Phase 2: (1) `simple_pickref` holds no micrograph at module level and nothing calls
`read_mic_subtr_backgr_shrink` (both removed; the build with tests compiles every caller); (2) each item's gate: item
C passes (bytes for segmentation, the pick rule for reference picking), item E fails its pick rule and is restored;
(3) the records before and after (Timing, above).

### Phase 3, the filter cascade (2026-12-31, dell)

**Outcome.** Five items, all kept. Three kernels on arrays take the cascade's heavy steps (non-local means, ICM, the
median) with every caller's results bit for bit; the cascade becomes a class; the fused filter (decision 5) moves one
SAGA micrograph's picks within the pick rule (one cell marked). No free `cascade_filter` procedure is left. Ruling
R16's lead is measured (below). The plan's form of non-local means, a pass over the image per offset, was built and
measured but not kept: vectorised it is three times faster and moves the time series' results at rounding; kept
bit for bit it is slower than the old loop (F1, below; the first row of the closing list).
Segmentation is 3.5 s faster at one thread over the five sets (10 %), 27 % at eight threads.

**The interface of `cascade_filter`** (`src/main/image_processing/simple_cascade_filter.f90`), written before its
bodies, shown as built. The segmentation's filter cascade as one object: its constants (the 15 Å low-pass, the damping
of 10 below the edges' level, the smoother's weight 7, ICM's weight 100, the median's half-width 3), the smoother's
kernels made once for a micrograph size, and the seconds of its steps. It replaces the free procedures
`cascade_filter`, `cascade_filter_biomol`, `bs_smoother` and `bs_smoother_biomol` of `simple_micproc`.

```fortran
type :: cascade_filter
    private
    type(bspline_smoother) :: bs        ! the B-spline smoother's kernels, made for the size of the first micrograph
    real(dp)               :: rt_steps(6) = 0._dp ! the record's seconds of the last apply, step by step
  contains
    procedure :: new                    ! new()
    procedure :: denoise                ! denoise(mic): the edges' zero level, the damping, the fused filter
    procedure :: apply                  ! apply(mic, mic_den): denoise, the copy for viewing, NLM, ICM, median
    procedure :: bench_timings          ! bench_timings(fnr, prefix, rt_sum): its lines of the SEGPICK record
    procedure :: kill
end type cascade_filter
```

```fortran
call self%cascade%apply(mic_shrink, mic_den)   ! picksegdiam holds one; mic_shrink filtered in place
call cascade%denoise(self%mic_copy)            ! pickref's thumbnail: the denoising alone
```

The kernels, public procedures of `simple_image` on plain arrays (bodies in `simple_image_filt.f90`); the image's
methods call them, one body each:

```fortran
subroutine nlmean2D_kernel( nx, ny, patch_rad, search_rad, xpad, pmeans, pweights, h_sq, mean_gate, noise_bias,&
    &min_weight, xfilt )                                        ! explicit-shape arrays
subroutine icm2D_kernel( x, lambda, nlevels, nsweeps, prev )    ! x: levels 0 .. nlevels-1, in place; prev: work
subroutine median2D_kernel( nx, ny, winsz, x, xfilt, win )      ! x periodic; win: ((2*winsz+1)**2 + 64, team)
```

**What changed.** Five items, in the order of the seconds they address; the diffs under `scratch/keep/items/`
(`p3_F1235_kernels_and_class.diff` for the four identical ones, `p3_F4_fused_filter.diff`).

- **F1, non-local means as a kernel** (17.7 s of 35.1 at one thread before the phase). `nlmean2D_kernel` holds the
  pixel's own loop over its 441 offsets, unchanged, with explicit-shape dummies; `NLmean2D` prepares the margin, the
  patch means and the gates as before and calls it. The item keeps every caller's bits and its seconds, and gives the
  card its reference on plain arrays. The plan's form, a pass over the image for each offset, was built and measured
  (timed alone and pinned at one thread, a micrograph's non-local means on bgal and SAGA; `scratch/id/seg_*_t5/
  {w,x,y}[12]_T1_*`): with the patch distance vectorised over the pixels it took 0.98 and 2.54 s against the old
  loop's 3.00 and 7.47 (segmentation's total 3.11 and 8.2 s against 5.72 and 14.6), but a vectorised distance fuses
  its multiply-adds where the old in-order sum did not, which moves the time series' results at rounding (7 x 7
  Gaussian patches; the review caught it; the uniform patches of the cascade keep their bits); written to keep every
  caller's bits it took 3.45 and 8.81 s, 15 to 18 % slower than the old loop and above the timing floor. Section 6
  restructures such an item and section 2.1 allows no second path for the uniform case alone, so the kernel keeps the
  pixel's loop and the vectorised pass per offset is the first row of the closing list. A pinned micro-benchmark on
  copies of the trees (`scratch/keep/plants_p2/instr_nlm_time.patch`, `NLmean2D` on 960 x 960 at one thread; logs
  `scratch/logs/nlm_bench_*.log`) found why even the old loop in a kernel was 10 % slower: assumed-shape dummies
  (4.55 s against 4.09, `contiguous` did not help); with explicit-shape dummies 4.09 s. An exact shortcut that skips
  `exp` where the weight cannot reach the gate gained nothing (4.10 s) and was left out.
- **F2, ICM's closed minimum** (3.5 s). The energy of a pixel at level x, (pix − x)²/10 + λ Σ (y − x)², is a convex
  quadratic with its minimum at x* = (pix/10 + λ Σy)/(1/10 + λ n). Its potential term is an integer below 2²⁴ for 256
  levels, so only the last two operations round; two levels 1.5 or more from x* differ in energy by at least
  2(1/10 + λn), far above that rounding, so the search over all 256 levels and a search over the 5 levels around
  `nint(x*)` find the same first minimum of the float energies. `icm2D_kernel` searches those 5 with the loop's own
  expression and tie rule: the loop's bits, not those of the closed form at ties (the plan's reading was "ties"; the
  test proves bits). A thread takes whole rows of the sweep.
- **F3, the median** (1.1 s). `median2D_kernel`: the cyclic window gathered into one buffer a thread (no allocation a
  pixel) and `median_nocopy`'s selection; the selected value is unique for an odd window, so the bits stay for every
  caller of `real_space_filter(…, 'median')` in 2D. The first build was faster at one thread but slower at four and
  eight (the timing showed 0.284 against 0.369 s at four threads): the threads' 49-value windows lay side by side in
  one array and the hardware fetches cache lines in pairs. A pinned micro-benchmark (`scratch/keep/plants_p2/
  instr_median_time.patch`, a 960 x 960 image of levels; logs `scratch/logs/median_bench*.log`) settled it: old 0.430,
  0.111, 0.056 s at 1, 4, 8 threads; 16 spare values a window 0.363, 0.127, 0.069; 64 spare values 0.364, 0.110,
  0.057. The callers give the buffers with 64 spare values; the kernel takes explicit-shape arrays.
- **F5, the class** `cascade_filter` (shape; identical): the steps of the old free procedures, the smoother's kernels
  kept in the object, the steps timed by the class and written by it into `SEGPICK`. `picksegdiam` holds one;
  `pickref`'s thumbnail calls `denoise`.
- **F4, the fused filter (decision 5)**: `denoise` transforms once, applies the low-pass and the smoother's ratio to
  the one spectrum (both methods skip their own transforms when given a spectrum) and transforms back: one transform
  pair in place of two. The record's `low-pass` and `B-spline smoother` become `cascade fused filter`.

**The gates.** Identical items (F1, F2, F3, F5), as first built, at one thread and seed 1 on the identity block
(`scratch/keep/tools/ id_items.sh`, `id_again.sh`; reports `scratch/id/<case>/cmp_Q0_Q1.txt`, `cmp_Q1_Q2.txt`,
`cmp_Q0_Q2.txt`): the three kernels against the Phase-2 tree (`scratch/keep/build_p2`) give the same bytes for
segmentation on the five sets and for the worker's first picks (63 files: `_den`, `_topo`, `_bin`, `_diams`,
micrographs, CTF); the class against the kernels' tree the same, and reference picking (its thumbnail now through the
class) against the Phase-2 tree the same on the five sets, box files and thumbnails. On every micrograph of the five
sets (seed 1, four threads) segmentation's box files after the four items are the Phase-2 tree's, 125 of 125
(`scratch/keep/tables/p3_identical_items_wholeset_bytes.txt`). F1 was then restructured (above) and the review's
fixes applied: the final tree's segmentation box files on the five sets are those of the tree whose F4 was measured,
125 of 125 (`scratch/keep/tables/p3_final_vs_F4_wholeset_bytes.txt`), and its non-local means gives the Phase-2
tree's bytes for every caller's parameters (below). F4 by the pick rule (R13; `pickrule_item.sh p3b p3f4 p3F4` on
segmentation's rows of the frozen floors, exit status 0; reports `scratch/keep/tables/pickrule_p3F4_<set>_seg.txt`;
reference picking's picks do not pass through the denoising, only its thumbnail does):

| Set | Segmentation (shares, unmatched) | Outcome |
| --- | --- | --- |
| bgal | 1, 1 (0; 3 box files differ, every pick within 8 Å) | within |
| SAGA | 0.997342, 0.997784 (66) | kept, marked |
| RYPER, SLC, cisTEM | 1, 1 (0; the same bytes) | within |

All 66 moved picks lie on one SAGA micrograph, 1583080 (220 picks before, 214 after; 36 only before, 30 only after),
spread over a field with a steep illumination gradient; drawn in `scratch/keep/review/phase3/itemF4_marked/` and, two
micrographs a set, in `itemF4/`.

**The tests** (`simple_cascade_filter_tester`, sub-suite `cascade filter` of `unit_image`, 11 checks, 0.2 s; the
definitions in `simple_test_pick_fixture`): non-local means through `NLmean2D` against its definition a pixel at a
time with the weights summed in double precision, within 10⁻⁵ of the range, and a team of three against one thread bit
for bit; ICM's kernel against the search over every level bit for bit at three weights (0.5, 100, 10⁴) and a team of
three; the median against the sorted window at two widths and a team of three; the cascade: its denoising against the
step-by-step definition (each filter with its own transforms) within 10⁻⁵, the copy for viewing equal to the
denoising alone, at most 256 values after the cascade, the whole cascade on a team of three as on one thread bit for
bit. Planted faults on a copy of the tree (`scratch/keep/plants_p2/plant_*.patch`, logs
`scratch/suites/plants_p2/<name>.log`), each failing its test: ICM searching the rounded minimum alone (every level:
the test data hold near ties), the median's edges clamped (definition), the smoother left out of the fused filter (the
denoising's definition), and on the final non-local means the mean gate reversed (definition) and a result that
depends on the thread (both team tests); the forms of non-local means measured on the way failed the same two
(`nlm_*`, `nlm2_*`). One plant was no fault: in an intermediate form the sums shared between threads stayed correct,
the compiler keeping them in registers; it is recorded and was replaced.

**R16, measured** (an instrument on a copy of item C's tree, `scratch/keep/plants_p2/instr_r16_cascade_steps.patch`,
logs `scratch/suites/plants_p3/r16/`): Phase 2's item E against item C, the 4 Å micrograph taken through the cascade
step by step on bgal 20170629_00021 and SAGA 40811, the root mean square of the difference over the micrograph's
standard deviation, more than 400 Å from the edges:

| Step | bgal | SAGA |
| --- | --- | --- |
| input | 1.2·10⁻⁴ | 5.5·10⁻⁴ |
| `zero_edgeavg` | 3.9·10⁻² | 2.1·10⁻¹ |
| `div_below` | 4.4·10⁻² | 2.5·10⁻¹ |
| low-pass | 5.6·10⁻² | 3.7·10⁻¹ |
| B-spline smoother | 1.2·10⁻¹ | 1.1 |
| non-local means | 1.6·10⁻¹ | 1.4 |
| ICM | 1.9·10⁻¹ | 1.5 |
| median | 2.1·10⁻¹ | 1.5 |

The two differ by more than at the input from `zero_edgeavg` on, 300 to 400 times more: the zero level is the average
of the outermost pixels (bgal 8796 with the background subtracted at full size, 22574 at 4 Å; SAGA 10011 and −44534),
where the two backgrounds differ most, and `div_below(0., 10.)` then damps another set of pixels; the threshold that
follows differs (bgal 1.386·10⁵ and 1.326·10⁵). The cascade's results were not changed because of it (R16).

**Every caller of non-local means** (an instrument on copies of the Phase-2 tree and of this one,
`scratch/keep/plants_p2/instr_nlm_parameters.patch`, results in `scratch/suites/plants_p3/nlm/`): `NLmean2D` on a 96
x 80 noise image with the cascade's parameters (3 x 3 uniform patches, radius 10), the time series' (7 x 7 Gaussian,
11) and a third set (5 x 5 uniform, 7) gives the same bytes in both trees.

**The review** (a reader given the diff and the rules, with the objects' disassembly): it found the time series' bits
(above, fixed), a leak (`exec_segdiampick` never killed its picker, which now holds the smoother's two images; it
kills it now, the row of `simple_picker_utils.f90` in the file table gaining phase 3), the cascade used without
`new`, headers over three lines, work arrays allocated inside the kernels (the median's are now given by its callers,
section 2.2; the restructured non-local means needs none), and ICM's domain (it now refuses a negative weight and
more than 1024 levels, where its proof does not hold, and starts from the window's first level as the loop starts
from level 0). It left public the kernels that only the image's methods and the tester call: they are the card's
interface, and a private separate module procedure does not link from a submodule with gfortran 15.

**Products by team** (the thread rule; the final tree on the identity block at 1, 4 and 8 threads, `scratch/id/<case>/
cmp_p3h_T1_T{4,8}.txt`): the box files of both pickers and of `pick_extract_set` are the same bytes at 1, 4 and 8
threads on the five sets, and so are the worker's first picks; RYPER's thumbnails differ at 8 threads and the
extracted stacks at 4 and 8. Phase 1's table, unchanged.

**Timing** (before: the Phase-2 tree, `scratch/keep/build_p2`; after: this phase's final Release tree;
`scratch/keep/tools/timing_pair.sh`): both pickers with the stream's settings on the timing block of all five sets,
the two builds interleaved, three repeats each at the pinned teams of 1, 4 and 8 threads, every run alone among the
run's jobs. Segmentation was timed on the final tree (90 runs, 15:17 to 15:57, log `scratch/logs/timing_p3_seg.log`),
reference picking in the block before the median's last change, which it does not run (180 runs, 13:34 to 14:56, log
`scratch/logs/timing_p3.log`); every run with exit status 0, the 1-minute load at the runs' starts 1.03 to 2.00
(median 1.5). Seconds a micrograph summed over the five sets, against Phase 0's floors summed the same way (every
step in `scratch/keep/tables/p3_timing_compare_final.tsv`, the after-tree's tables by set in `p3_timing_seg.tsv` and
`p3_timing.tsv`); the fused filter against the two steps it replaces:

| Step | 1 thread: before, after (floor) | 4 threads | 8 threads |
| --- | --- | --- | --- |
| segmentation, total | 34.659, 31.114 (0.711) | 15.076, 11.868 (0.837) | 12.442, 9.102 (0.865) |
| cascade non-local means | 17.706, 17.636 (0.354) | 4.639, 4.714 (0.098) | 2.368, 2.369 (0.088) |
| cascade ICM | 3.495, 0.412 (0.070) | 3.474, 0.324 (0.070) | 3.490, 0.310 (0.070) |
| cascade median | 1.064, 0.764 (0.023) | 0.285, 0.234 (0.006) | 0.152, 0.130 (0.010) |
| low-pass and smoother, then fused | 0.202, 0.139 (0.004) | 0.084, 0.061 (0.007) | 0.130, 0.092 (0.013) |
| reference picking, total | 27.241, 27.142 (0.602) | 12.101, 12.047 (0.678) | 10.603, 10.440 (0.905) |
| of which box file and thumbnail | 0.326, 0.264 (0.006) | 0.167, 0.147 (0.005) | 0.177, 0.149 (0.008) |

Segmentation is 3.5 s (10 %) faster at one thread over the five sets, 3.2 s (21 %) at four and 3.3 s (27 %) at eight:
ICM is eight to eleven times faster and no longer the eight-thread team's first step, the median a fifth to a quarter
faster, the fused filter a third. Non-local means is unchanged within its floor at every team. No step the phase
changed is slower than its floor. Three rows are marked slower, all at the records' resolution of 1 ms where the
floor is 0: the copy for viewing (1 to 2 ms over the five micrographs; the same copy as before) and two steps of the
micrograph that Phase 2 added and Phase 0 had no floor for (`transform`, `resampling`, at most 0.001 s). They are
recorded.

The ranking as the steps stand after the phase. Segmentation at one thread: non-local means 17.64 s (56.7 %), carbon
7.06 s (22.7 %), the background 2.63 s (8.5 %), the measures 1.00 s, the median 0.76 s, the threshold 0.62 s, ICM
0.41 s; at eight threads carbon 3.00 s, non-local means 2.37 s, the measures 0.98 s, the background 0.97 s. Reference
picking at one thread: carbon 7.07 s (26.1 %), the fine correlation 6.66 s (24.5 %), the coarse peaks 4.76 s (17.5
%), the coarse correlation 3.45 s, the background 2.61 s; at eight threads the coarse peaks 3.65 s, carbon 2.85 s,
the fine correlation 1.13 s. Non-local means stands first and lies in this phase's files, but the form that makes it
three times faster does not keep every caller's numbers (F1): it is the first row of the closing list, with its
seconds (0.98 against 3.00 s a bgal micrograph, 2.54 against 7.47 a SAGA one, at one thread). Carbon, the correlation
and the coarse peaks are Phase 5's.

**Readings of the plan** (section touched):

- 2.2, the cascade "apply on an array": the class's `apply` takes the micrograph as the pickers hold it, an image, and
  runs its steps through the image's methods; the heavy steps are kernels on plain arrays that those methods call (one
  body each), and the light ones (the edges' zero level, the damping, the noise estimate, the quantisation) stay the
  image's. Taking an array would have needed a second copy of each light step. What one size needs once is the
  smoother's kernels, kept in the object; the fused filter needs no table of its own (the low-pass and the smoother
  apply their factors to the one spectrum).
- 5, ICM's kind is "ties": the windowed search is identical (proved in the tester against every level, and by the
  bytes gate), so it was gated as identical.
- 3, "the median on the levels": the cascade's image holds 256 levels by then, but a selection on the values gives
  the same answer as on the levels and serves every caller of `real_space_filter`'s median with one body; a histogram
  on levels would be a second path for the same computation.
- File table: `simple_pickref.f90` gains phase 3 (its thumbnail's denoising by the class; the row was added after
  the edit, which the run records) and `simple_picker_utils.f90` (the picker's `kill`, against the leak).

**Findings for the report.**

- R16's answer (above): the cascade's zero level is set by the micrograph's outermost pixels, so any change near the
  edges (decision 1's background, a different crop) moves every threshold that follows.
- The vector library's `exp` and the scalar one differ in the last bits on this machine, and so does a sum whose
  multiply-adds the compiler fuses differently: a kernel that must keep a scalar loop's results keeps both (`!GCC$
  novector`, as `simple_hhcnn` does, and the loop's own expression). The card's non-local means will not reproduce
  the host's bits; with the segmentation's sensitivity (R16, Phase 2) its picks would be judged by the pick rule.
- The cascade's remaining cost is non-local means (17.6 of 31.1 s at one thread over the five sets); its pass per
  offset vectorised is the first row of the closing list, a decision for the maintainer because of the time series'
  rounding.
- Per-thread work buffers that lie side by side cost the median a quarter of its speed at four and eight threads until
  64 spare values separated them (the hardware fetches cache lines in pairs); one value's cache line is not enough.
- In a hot loop, assumed-shape dummies cost this kernel 10 % against explicit-shape ones even with `contiguous`
  (the skill `simple-modern-fortran` says it for complex arrays; it holds for real ones here).

**Files changed** in this phase: `src/main/image/simple_image.f90` (R9: one export line and three interfaces;
`scratch/keep/merge_notes.md`), `simple_image_filt.f90`, `src/main/image_processing/simple_cascade_filter.f90` and
`simple_cascade_filter_tester.f90` (new), `simple_micproc.f90`, `src/main/pick/simple_picksegdiam.f90`,
`simple_pickref.f90`, `simple_picker_utils.f90`, `src/main/commanders/test/simple_test_pick_fixture.f90`,
`simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90` (the sub-suite `cascade
filter`), `docs/guides/preprocess_bench.md` (R9), this note (the file table's rows of `simple_pickref.f90` and
`simple_picker_utils.f90`, each gaining phase 3).

**Builds and gates** of the final tree (`scratch/logs/p3_*.log`, `p3_exit_checks3.log`): Release `recompile.sh
--with-tests` 25 s, fast gate 15 of 15 (16.3 s); Debug 119 s, fast gate 15 of 15 (70.1 s, over the 60 s budget, which
warns, as in Phase 0); `scripts/check_tree.sh` passes; no compiler warning. `unit_image` (with `cascade filter`),
`unit_stream`, `lib_stream suite=pick_and_extract` and `suite=picking_references` pass in Release and in Debug
(`scratch/suites/p3_build*/`).

**Exit.** As the plan's Phase 3: (1) the kernels' tests pass and fail on their plants (above); (2) each item's gate:
F1, F2, F3 and F5 identical, F4 within the pick rule with one cell marked; (3) the cascade's seconds by step before
and after (Timing, above); (4) no free `cascade_filter` procedure is left (the free procedures removed; the build
with tests compiles every caller).

### Phase 4, segmentation (2026-12-31, dell)

**Outcome.** Five items; four kept, one restored. Every component's size, centre and diameter come from one pass over
the labels (the measures, 1.00 s over the timing block's five micrographs at one thread before the phase, take
0.006 s); the two erosions are one minimum filter over a box; `picksegdiam` has one `pick` on a `pick_mic`,
writes its products at the end and reads no file; the topographic image is no longer written, and the stream's own
picks make their thumbnail at the pick instead of writing the denoised image and reading it back. These four keep
every product's bytes but the files no longer written. The threshold from the histogram (decision 5) moved whole
micrographs' binary images and failed the pick rule on SAGA, RYPER and SLC: restored and recorded (I2 below).
Segmentation is 0.93 s (3 %) faster at one thread over the five sets, 1.01 s (8 %) at four and 0.90 s (10 %) at
eight.

**Interfaces** (no new type in this phase; the public interfaces it adds or changes, as built):

```fortran
! simple_image_bin: every component of a 2D label image from one pass (get_cc_voxels): its size (pixels), its centre
! of mass (pixels from the image centre, as masscen_cc) and its diameter (A, as diameter_cc)
procedure :: measure_ccs   ! measure_ccs(nlabels, sizes, masscens, diams): sizes(nlabels), masscens(2,nlabels), diams(nlabels)
procedure :: erode         ! erode([radius]): the minimum over the box of half-width radius (1 if absent), cut at the border
! simple_picksegdiam
procedure :: pick          ! pick(mic, moldiam_max, [thumbfname, denfname, binfname, empty]): mic a pick_mic
procedure :: repick        ! repick(bin, ldim_raw, smpd_raw, diam_range): picks again from a binary image in memory
! simple_mini_stream_utils
subroutine segdiampick_preprocess( spproj, pcontrast, outdir, part, numlen )   ! the unread moldiam_max removed
```

`diameter_cc` and `masscen_cc` keep their interfaces and share the arithmetic with `measure_ccs` (private
`cc_diameter`, `cc_masscen`); `erode`'s kernel `erode_kernel(bin, radius, work)` is a private procedure on arrays (a
pass along each dimension: the minimum over a box is separable). `border_mask` and `erode`'s `label` had no caller
and are gone. `picksegdiam`'s private `keep_ccs` holds the one selection both `pick` and `repick` make.

**What changed.** In the order of the seconds they address (SAGA at one thread before the phase: measures 0.448 s,
threshold 0.284, labels 0.011, erosion 0.010, writes 0.035 a micrograph; the background component, 0.050, is not in
the plan's list). Diffs under `scratch/keep/items/`: `p4_I134_measures_erosion_pick.diff` (the three identical
items), `p4_I5_handover_files.diff` (decision 4) and `p4_I2_threshold_histogram_FAILED.diff` (restored).

- **I1, the measures in one pass.** `diameter_cc` copied the label image for every component and `masscen_cc` counted
  over the whole image again; `picksegdiam` zeroed each rejected component with a whole-image `where`. Now
  `measure_ccs` takes `get_cc_voxels`' one gather of every label's pixels and gives the three measures; the kept
  components' binary image is made in one pass (`kept_binary`). The pixels' order differs (`get_cc_voxels` against
  `get_pixel_pos`), but the centre is an integer sum and the diameter a maximum, so the bits are the same: the test
  proves it on more than 50 components.
- **I2, the threshold from the histogram (decision 5): fails, restored.** `bin_thres_kernel` ran the ten-cluster
  k-means of `calc_bin_thres` on the distinct values weighted by their counts. On SAGA, RYPER and SLC it fails the
  pick rule (table below). The old means are single-precision sums over the pixels in their order
  (`sortmeans`), the kernel's double sums over the histogram: a value at a cluster boundary changes cluster, the
  k-means path moves and the threshold becomes another cluster's minimum. The binary image moves with it (SAGA's
  third micrograph: 106 components before, 118 after), so whole micrographs' picks move. No form from the histogram
  can repeat the pixel order's single-precision sums. The diff is kept; the closing list has the question.
- **I3, the erosion as one minimum filter.** `binarize_mic_den` called `erode` twice; each call built a border mask
  with a neighbour routine for every foreground pixel. `erode(2)` is one minimum over a 5 x 5 box cut at the border,
  in three separable passes at most; two one-pixel erosions are exactly that (the test holds the definition, the
  eight-neighbour rule radius times).
- **I4, one `pick` body.** `pick_1` (the `pick` program) and `pick_3` (the stream's picks) were near copies; their
  lower bounds coincide (`diam < 12` on the measured diameter and 20 Å = `min(MOLDIAMS_PICK)` on the diameter with
  the erosion's 8 Å added back), so one `pick(mic, moldiam_max, ...)` takes `[DIAM_MIN, moldiam_max]` with
  `DIAM_MIN = 3 * 4 + 8 = 20` Å; its callers pass `maxval(MOLDIAMS_PICK)` where they passed the bins. The products
  (denoised image, thumbnail, binary image of the kept components) are written at the end, the binary image only made
  when it is asked for. `pick_2` read a binary file inside the picker; `repick(bin, ...)` takes the image and
  `segdiampick_mics` reads it, skipping a micrograph without one (Phase 0's defect: an empty micrograph has none,
  and the old code stopped on the missing file).
- **I5, the hand-over files (decision 4).** The topographic image had no reader: `TOPO_SUFFIX`, the key `mic_topo`
  (written by the worker; tested and deleted by p03, `segdiampick_mics` and p04's set projects; planted by the
  initial analysis's tester) and `pick`'s `topofname` are gone. p03's own picks (`segdiam_bin_picker`) wrote the
  denoised and the binary image and read the first back for the thumbnail; nothing else reads either: they now make
  the thumbnail at the pick and write no image. `segdiampick_mics`' own picks do the same for the thumbnail and keep
  writing the binary image, which their second pass reads (the closing list). A thumbnail made goes into the project
  in the second pass, as before, so the rows' keys keep their order. The worker keeps `_den`, `_bin` and `_diams`
  (readers: p03 and `segdiampick_mics`). The worker's unread `moldiam_max` argument went with it.

**The gates.** Identical items at one thread and seed 1 on the identity block (`id_items.sh`, `id_again.sh`; reports
`scratch/id/<case>/cmp_R0_R1.txt`, `cmp_R1_R3.txt`, `cmp_R3_R5.txt`): I1 against the Phase-3 tree
(`scratch/keep/build_p3`), I3 and I4 against I1's run: segmentation on the five sets and the worker's first picks (63
files) the same bytes. I5 against them: segmentation the same; the first picks' 56 other files the same, the five
`_topo` images gone, and the two projects' mic segments differ by `mic_topo` alone (`print_project_field`, the key
removed from the text: the same). `mini_stream` 6vxx before (the Phase-3 tree) and after (the final tree), seed 1: both
pass with the same `metrics.tsv`; box files, the `_den.jpg` thumbnails, the binary images, particle stacks, class
averages and STAR files the same bytes; the own picks' `_den` and `_topo` images gone; the project the same with the
run directory's name replaced, `sigma2_state.bin` differing in its 8-byte layout digest of the stack paths, which
hold the directory's process id, `metadata.json` in its timestamps. The final tree on every micrograph of the five
sets (seed 1, four threads): segmentation's box files those of Phase 3's final tree, 125 of 125
(`scratch/keep/tables/p4_final_vs_p3_wholeset_bytes.txt`). I2 by the pick rule (R13; `pickrule_item.sh p3u p4b p4I2`
on segmentation's rows of the frozen floors, exit status 1; reports `scratch/keep/tables/pickrule_p4I2_<set>_seg.txt`;
the tree with I1 and I2 against Phase 3's final tree, every micrograph of the five sets):

| Set | Segmentation (shares, unmatched) | Box files differing | Outcome |
| --- | --- | --- | --- |
| SAGA | 0.958484, 0.965689 (1023) | 5 of 41 (13537 picks, then 13436) | fails |
| RYPER | 0.946334, 0.968565 (511) | 1 of 20 | fails |
| SLC | 0.979613, 0.969348 (194) | 2 of 20 | fails |
| bgal, cisTEM | 1, 1 (0) | 0 | within |

**The tests** (in the existing sub-suites, beside their code; definitions in `simple_test_pick_fixture`):
`test_measure_ccs` (`binary image` of `unit_image`): a label image of more than 50 irregular components, some at the
border, measured bit for bit as `size_ccs`, `masscen_cc` and `diameter_cc` give them one at a time; a 5 x 5 block's
centre and diameter 2√8 pixels. `test_erode_radius` (`binary image`): random binary images of two sizes eroded at
radius 1 and 2 against the definition (`erode_definition`, the eight-neighbour rule radius times); a 5 x 5 x 5 block
eroded once keeps its 3 x 3 x 3 core. The sub-suite: 77 checks, 0.02 s. I2's `test_bin_thres` (`image`) left with
the item. **Plants** (a plant tree of the final source, deleted after use; patches
`scratch/keep/plants_p2/plant_{measure_ccs_centre,erode_window_short,erode_no_third_dim}.patch`; log
`scratch/logs/plants_p4.log`): unplanted the sub-suite passes; the centre taken from `bldim/2` fails the bit-for-bit
check and the block's centre; the first dimension's window shortened by one fails the radius test, the 3D core (36
voxels for 27) and the older morphology test; the third dimension skipped fails the 3D core (45 voxels).

**Products by team** (the thread rule; the final tree on the identity block at 1, 4 and 8 threads,
`scratch/id/<case>/cmp_p4j_T1_T{4,8}.txt`): Phase 1's table. Box files the same at every team; RYPER's two thumbnails
differ at eight threads; the projects differ in `jobproc` only; the first picks the same but for `jobproc`.

**Timing** (before: the Phase-3 tree, `scratch/keep/build_p3`; after: this phase's final Release tree; the timing
block, one micrograph of each set, segmentation only, 1, 4 and 8 threads pinned to the performance cores, three
repeats interleaved, each run alone after a one-minute load of at most 2, 1.04 to 2.00 at the starts, 90 runs, rc 0;
`timing_pair.sh`, log `scratch/logs/timing_p4_seg.log`; tables `scratch/keep/tables/p4_timing_compare_seg.tsv` and
`p4_timing_seg.tsv`). Seconds summed over the five micrographs, the mean of three repeats, and Phase 0's floor:

| Step | 1 thread: before, after (floor) | 4 threads | 8 threads |
| --- | --- | --- | --- |
| segmentation, total | 31.114, 30.188 (0.711) | 11.851, 10.844 (0.837) | 8.985, 8.088 (0.865) |
| measures | 0.997, 0.006 (0.020) | 0.980, 0.006 (0.034) | 0.970, 0.006 (0.039) |
| erosion | 0.024, 0.012 (0.001) | 0.023, 0.012 (0.001) | 0.022, 0.011 (0.001) |
| threshold (I2 restored) | 0.624, 0.622 (0.013) | 0.623, 0.621 (0.013) | 0.621, 0.619 (0.016) |
| labels | 0.023, 0.023 (0.001) | 0.024, 0.024 (0.001) | 0.025, 0.025 (0.001) |
| writes | 0.100, 0.100 (0.002) | 0.073, 0.074 (0.008) | 0.090, 0.093 (0.005) |

The measures are 160 times faster and leave the ranking; the erosion takes half its time. No step this phase changed
is slower than its floor. Four rows are marked slower by the tool, all where Phase 0 had no floor (0): the
micrograph's `transform` (one thread) and `resampling` (four threads), both +0.000 s at the records' resolution, and
the fused filter at one thread (+0.000) and eight (0.090 to 0.093 s), whose floor in Phase 3's table is that of the
two steps it replaced (0.004 and 0.013 s). None of their code changed in this phase (the files are Phase 3's). They
are recorded.

The ranking as the steps stand after the phase. Segmentation at one thread: non-local means 17.67 s (58.5 %), carbon
7.13 s (23.6 %), the background 2.62 s (8.7 %), the median 0.76 s, the threshold 0.62 s, ICM 0.41 s, the transform
0.41 s; at eight threads carbon 3.01 s, non-local means 2.36 s, the background 0.95 s, the threshold 0.62 s, ICM
0.31 s. Of this phase's steps only the threshold is left above 0.1 s, and it is the restored item's.

**Readings of the plan** (section touched):

- Phase 4 ("one labelling with every component's size, centre and diameter from one pass"): the labelling stays
  `find_ccs`' flood fill (0.011 s on SAGA); the measures come from one pass over its labels.
- Phase 4 ("`picksegdiam`'s one `pick`"): `pick_2` is not a near copy of the others but the second pass of
  `mini_stream` on a binary image; it became `repick`, which shares the selection with `pick` and reads no file.
- Decision 4 is applied by writer: a file a writer makes that no process reads is no longer written (the topographic
  image everywhere; p03's own denoised and binary images), and a file read back by the process that wrote it became
  the product it was read for (the thumbnail). Files read by another process stay.
- Rule R6: two rows added to the file table for the key `mic_topo` (`simple_stream_stage_refpick.f90`, whose set
  projects deleted it, and `simple_stream_stage_initial_analysis_tester.f90`, which planted it).
- `erode`'s optional `label` and `border_mask` had no caller (the build proves it): deleted.

**Findings for the report** (the closing list).

- The threshold from the histogram (I2) cannot repeat the pixels' single-precision sums. A threshold made the card's
  way needs its own ruling: the pick rule's floors hold `calc_bin_thres` as it is (0.28 s on SAGA at one thread).
- `segdiam_bin_picker` still hands itself its own picks' `_diams` file (written in pass 1, read in pass 2). Its bins
  are decided on the picks' diameters as measured but assigned from the file's diameters rounded to 0.1 Å: holding
  the picks in memory would move the assignments at rounding, a decision of its own.
- `segdiampick_mics` still hands itself its own picks' binary images (written in pass 1, read by `repick`); its
  second pass equals a selection of the first pass's picks by diameter, so the binary images could stay in memory or
  go. It still reads one line of each `_diams` file as five diameters, and its `moldiam_max` is unread (its caller,
  `simple_commanders_validate.f90`, is not in the file table).
- `ptcl_sieve` and `class_compatibility` erode a mask five times in a loop; one `erode(5)` is the same (the test
  holds the equality for radius 2), and `dilate` has the same shape.
- The thumbnail's name is built by four copies of four lines (`simple_picker_utils` twice, `segdiam_bin_picker`,
  `segdiampick_mics`).
- The skill `simple-main-pick` names `mic_topo` and "the four keys" of the hand-over, and
  `AI_notes/policies/segdiampick_mics_policy.md` the key `mic_topo` (Phase 7; R10 for the skill: report text).

**Files changed** in this phase: `src/main/image/simple_image_bin.f90` (measures, erosion),
`src/main/image/simple_image_msk_tester.f90` (two tests; row added), `src/main/image_processing/simple_micproc.f90`
(`erode(2)`), `src/main/pick/simple_picksegdiam.f90` (one `pick`, `repick`, `keep_ccs`; no topographic image),
`src/main/pick/simple_segdiam_bin_picker.f90`, `src/main/stream/simple_mini_stream_utils.f90` (the picks' calls, the
hand-over files), `src/main/strategies/parallelization/simple_preprocess_strategy.f90` (the worker's call),
`src/defs/simple_defs_fname.f90` (`TOPO_SUFFIX`), `src/main/stream/stages/simple_stream_stage_refpick.f90` and
`simple_stream_stage_initial_analysis_tester.f90` (the key; rows added), `src/main/commanders/test/
simple_test_pick_fixture.f90` (`erode_definition`), and this plan. No file of R9 changed (`scratch/keep/merge_notes.md`).

**Builds and gates** of the final tree (`scratch/logs/build_p4d_build1.log`, `p4_exit_checks.log`): Release
`recompile.sh --with-tests` 112 s, its static checks and fast gate 15 of 15; the exit's Release 26 s, Debug 124 s, each
fast gate 15 of 15; `check_tree.sh` passed; no compiler warning. The Debug gate warned once that its tests took 70.7 s
against the 60 s budget: `unit_pftc_align2D3D`, which runs no code of this phase, took 70.7 s against Phase 3's 57.8
at a load of 4 to 6; run once more at a load of 0.6 it took 57.7 s and the gate gave no warning
(`scratch/logs/p4_debug_again.log`).

**Exit.** As the plan's Phase 4: (1) each item's gate: I1, I3 and I4 the same bytes; I5 the same bytes but the files
no longer written and the key they named; I2 fails the pick rule and is restored; (2) `picksegdiam` has one `pick`
body and reads no file; (3) the records (timing above); (4) the suites of section 7 with the two this phase adds:
`unit_image`, `unit_stream`, `lib_stream suite=pick_and_extract` and `suite=picking_references`, `test=stream_preproc`
and `test=mini_stream suite=6vxx` pass on the Release and the Debug tree.

### Phase 5, reference picking (2026-12-31, dell)

**Outcome.** Five items, all kept, every one identical (the same bytes at one thread, and the same products at
every team): the distance filter as a local-maximum test (P1), the carbon clustering's restarts on threads (P2), the
references as a bank made once per process (P3), the ice tiles as one list without the critical section (P4), and
the upper bound of the peaks' threshold by selection (P5), which the records found after P1. Reference picking is
5.2 s (19 %) faster at one thread over the five sets, 5.0 s (42 %) at four and 6.0 s (57 %) at eight; segmentation,
whose carbon flagging is shared, 1.3 s (12 %) at four and 2.0 s (24 %) at eight, unchanged at one. The records carry
the references' seconds once per process. Two latent faults came up: per-thread images sized by `nthr_glob` in both
region-of-interest routines (fixed with P2 and P4) and the ice flagging's sampling (method, not changed: the closing
list).

**The interface of `pickref_bank`** (`src/main/pick/simple_pickref_bank.f90`). It was designed before its bodies but
entered here after them, so this is the interface as built. The references of one grid's sampling, made once for
every micrograph of a process: each reference cropped to the grid's sampling in Fourier space, given zero mean and
unit variance, and flattened, with its sum and whether it could be normalised. It replaces what `pickref%new` and
`pickref_corr_batch%new` did for every micrograph.

```fortran
type :: pickref_bank
    private
    real                 :: smpd_raw, smpd    ! the references' sampling as given, the micrographs'; the grid's (A)
    integer              :: box_raw, box, nrefs
    real,    allocatable :: refs(:,:)         ! (box*box, nrefs): zero mean, unit variance, flattened
    real,    allocatable :: ref_sums(:)
    logical, allocatable :: valid(:)          ! .false. for a reference without variance
  contains
    procedure :: new          ! new(imgs, smpd_raw, smpd)
    procedure :: products     ! products(windows, dots): dots = transpose(refs) windows, the correlation's product
    procedure :: get_smpd_raw, get_smpd, get_box_raw, get_box, get_nrefs, get_ref_sums, get_valid, is_made
    procedure :: take_seconds ! take_seconds(seconds): new's seconds for one record, 0 for every later one
    procedure :: kill
end type pickref_bank
```

```fortran
! exec_refpick, the first micrograph of a process (picker_iter holds the two banks)
if( .not. bank_coarse%is_made() ) call bank_coarse%new(pickrefs, smpd, SMPD_SHRINK1)
if( .not. bank_fine%is_made()   ) call bank_fine%new(pickrefs, smpd, SMPD_SHRINK2)
call refp%new(mic, params%particle_density, bank_coarse, offset=OFFSET, roi=l_roi, nboxes_max=nboxes_max, thres=params%thres)
! pickref, each grid: the micrograph's part made here, the references by pointer
call corr%new(self%mic_shrink, self%bank)
```

Interfaces this phase changes: `pickref%new(mic, pdensity, bank, offset, roi, nboxes_max, thres)` (the bank in
place of the sampling and the images; `offset` required, every caller gave it); `pickref_corr_batch%new(mic, bank,
batch_size)` (`score_positions` unchanged); `exec_refpick(params, micname, boxfile_out, thumb_den_out, smpd, nptcls,
pickrefs, bank_coarse, bank_fine, dir_out, nboxes_max)`; `exec_gaupick` loses the `nboxes_max` no caller gave;
`dir_out` of the three `exec_*pick` routines required (every caller gave it). New in `simple_segmentation`:

```fortran
subroutine local_max_on_grid( scores, valid, spacing, radius, keep ) ! keep the valid points above every other valid
                                                                    ! point within radius, the earlier of equal ones
```

**What changed.** In the order of the seconds they address (reference picking before the phase, the timing block's
five micrographs at one and at eight threads: carbon 7.07 and 2.85 s, the fine correlation 6.66 and 1.13 s, the
coarse peaks 4.76 and 3.65 s, the coarse correlation 3.45 and 0.49 s, ice 0.48 and 0.18 s, the references 0.41 and
0.30 s). Diffs under `scratch/keep/items/`: `p5_P1_local_max.diff`, `p5_P2_carbon_restarts.diff`,
`p5_P3_bank.diff`, `p5_P4_ice_tiles.diff`, `p5_P5_upper_bound_selection.diff` as each was gated, and
`p5_phase_final.diff` with the review's changes (below).

- **P1, the distance filter as a local-maximum test** (the coarse peaks: 4.76 s at one thread, the first step at
  eight). `distance_filter_grid` sorted the candidates and, from the highest down, let each one still selected clear
  every other candidate within the radius but the best of them, with a parallel region for each. A candidate
  survives that loop exactly when it scores above every other candidate within its radius. If it does not, the best
  in its radius scores higher, and its own turn, or the earlier turn of one that cleared it, clears it. If it does,
  every candidate that could clear it scores lower and comes after it, and its turn clears them first. This holds for
  distinct scores. With exactly equal scores in a chain of three, the old loop followed the sort's unstable order (the
  review's example: a row 5, 5, 10, 20, radius 1.5, keeps {4} or {1, 4} by that order). `local_max_on_grid` keeps a
  point that scores above every other valid point within the radius, or equals it and comes earlier in column order
  (the order `maxloc` took), on whole columns a thread. The test holds it against the old loop (the fixture's
  `distance_filter_definition`) on distinct random scores at both grids' spacing and radius. `pickref`'s
  `distance_filter` calls it; the Gaussian picker's `multiref_merge` goes through the same filter.
- **P2, the carbon clustering's restarts on threads** (carbon: 7.07 s at one thread, 2.85 at eight). Each of the 300
  restarts opened a parallel region for each k-means iteration, and the iteration's score was a `reduction` whose
  order followed the team. Now the restarts run on the team, each a serial k-means with its own cluster histograms,
  and the restart of the lowest score is chosen afterwards, the first of equal ones, as one thread chose it. At one
  thread the arithmetic is the old serial order. At any team the result is one thread's, where before only the
  thread table's products showed it was. One thread's seconds stay: the restarts are the method.
- **P5, the upper bound of the peaks' threshold by selection** (found by the records after P1: SAGA's coarse peaks
  still took about 3.2 s a micrograph, untimed). `detect_peak_thres` took the lowest of the `n_ub` highest scores
  through `maxnloc`, which compares every score with every kept one (tens of thousands each on the coarse grid). The
  same value is the `n - n_ub + 1`-th smallest: `selec` (`simple_srch_sort_loc`, the owner) finds it in linear time.
  `maxnloc` stays (3D refinement uses it for a few peaks).
- **P3, the bank** (the references: 0.41 s a micrograph for the five sets at one thread, and the correlation's
  flattening). The references were transformed, cropped and normalised for every micrograph at both samplings and
  flattened again by each correlation. `pickref_bank` does it once per process: `picker_iter` holds the two banks,
  `exec_refpick` makes them at the first micrograph (inside that record's total), and the correlation keeps a pointer
  to the bank (as `volpft_corrcalc` keeps its volumes) with copies of the sums and the refusals. The Gaussian
  picker makes its banks per micrograph, one fine bank per diameter in its competitive mode.
- **P4, the ice tiles as one list without the critical section** (0.48 s at one thread). Three near-identical loops
  (the grid of half-overlapping boxes, the last row, the last column) added each tile's score inside `omp critical`,
  in an order that followed the team. Now one list of the tiles' corners in the old serial order is scored on the
  team into an array, and the scores are added in the list's order: one thread's sums at any team.

**The gates.** Each item against the tree before it, at one thread and seed 1, on the identity block
(`scratch/keep/tools/id_p5.sh`; reports `scratch/id/<case>/cmp_<before>_<after>.txt`): reference picking (`prg=pick`
with the set's references and `pick_roi=yes`) and the stream's pick-and-extract job (`pick_extract_set`) on the five
sets, and for P2 and P4 also segmentation on the five sets and the worker's first picks (58 files with the images,
against a rerun of the Phase-4 tree, `scratch/keep/build_p4`, because the driver deletes large files between
phases). Every item gave the same bytes: S0 (the Phase-4 tree) to S1 (P1), S2 (P2), S3 (P4), S4 (P3), S5 (P5) and S7
(the review's changes); segmentation R5 to R6 (P2) and R7 (P4); the first picks R5b to R6 and R7. The Gaussian
picker, once (bgal's identity block, `scratch/keep/tools/gau_case.sh`): one diameter, 181 picks, and the competitive
mode over three diameters, 155 picks, the same box files on the Phase-4 tree and on the bank's. On every micrograph
of the five sets (seed 1, four threads) the final tree's box files are the Phase-4 tree's, by reference picking and
by segmentation: 250 of 250 (`scratch/keep/tables/p5_final_vs_p4_wholeset_bytes.txt`).

**The review** (a reader given the diff and the rules): no blocking defect. It confirmed P2, P4 and P5 bit for bit at
any team. It found the ties of P1 (above) and asked for the bank's images to be made before its parallel loop (now
made once and zeroed for each reference, the state a fresh image had), a team test for the bank, guards (no
references, a bank not made), the two always-given optional arguments, and the removal of an assertion that could no
longer fail. One of its guards, a check that the correlation's micrograph is at the bank's sampling, stopped every
pick: the micrograph is cropped in Fourier space to an even size, so its sampling is the size ratio's, not the bank's
nominal one. It was removed; the tree with the other changes gave S5's bytes (S7).

**The tests.** In the existing sub-suites of `unit_image`. `segmentation`: `test_local_max_on_grid` (the
definition on distinct random scores at spacing 3 and radius 17.3 and at 1 and 9; equal scores keep the earlier; a
team of three gives one thread's flags) and, in `test_detect_peak_thres`, the upper bound against
`minval(x(maxnloc(x, n_ub)))` on 2000 scores with many ties. `reference picking correlation`: the correlation on a
bank (reference 2 flat, refused by the bank; a bank of the flat reference alone scores no window; a bank made on a
team of three is one thread's: sums, refusals, products). `reference picker`: the tests on banks and
`test_region_of_interest_team` (a 1 A micrograph with a 3.7 A wave on its right half: ice on 64 % at one thread and
at three, the same flags; a 4 A micrograph with a four times rougher half: carbon found, the same flags at one and
three threads). Its first version forced three threads into `flag_ice` and crashed the gate: the per-thread images of
both region-of-interest routines were sized by `nthr_glob`, so a team larger than it wrote past them (now sized by
the team that runs). **Plants** (a plant tree of the reviewed source, deleted after; patches in
`scratch/keep/plants_p2/`, logs `scratch/logs/plants_p5*.log`): unplanted the three sub-suites pass. Equal scores
keeping the later point fail the tie check; a reach one point short fails the definition; the upper bound shifted by
20 places fails the new check (one place is hidden by the ties and fails the older count check); a bank that refuses
nothing fails three checks; the ice tiles all cut into one image and the carbon patches all windowed into one image
crash the suite. A race on the restarts' shared cluster histograms passes: the planted micrograph's carbon flags do
not move with it (a ramp of roughness, tried to make them move, found no carbon). The restarts' bits rest on the
bytes gates and the thread table.

**Products by team** (the thread rule; the final tree on the identity block at 1, 4 and 8 threads, both pickers and
the first picks; `scratch/id/<case>/cmp_p5j_T1_T{4,8}.txt`): Phase 1's table. Box files the same at every team; RYPER's
two thumbnails differ at eight threads; the projects differ in `jobproc` only.

**Timing** (before: the Phase-4 tree, `scratch/keep/build_p4`; after: this phase's final Release tree; the timing
block, one micrograph of each set, reference picking and segmentation, 1, 4 and 8 threads pinned to the performance
cores, three repeats interleaved, each run alone after a one-minute load of at most 2, 1.02 to 2.00 at the starts,
180 runs, rc 0; `timing_pair.sh`, log `scratch/logs/timing_p5.log`; tables `scratch/keep/tables/
p5_timing_compare.tsv` and `p5_timing.tsv`). Seconds summed over the five micrographs, the mean of three repeats,
and Phase 0's floor:

| Step | 1 thread: before, after (floor) | 4 threads | 8 threads |
| --- | --- | --- | --- |
| reference picking, total | 27.164, 21.970 (0.602) | 11.996, 6.952 (0.678) | 10.605, 4.571 (0.905) |
| coarse peaks | 4.759, 0.026 (0.095) | 3.747, 0.018 (0.129) | 3.705, 0.017 (0.398) |
| coarse carbon | 7.098, 7.038 (0.143) | 2.895, 1.865 (0.574) | 2.956, 0.991 (0.583) |
| coarse and fine references | 0.412, 0.062 (0.013) | 0.249, 0.024 (0.025) | 0.306, 0.022 (0.064) |
| fine peaks | 0.099, 0.045 (0.005) | 0.075, 0.029 (0.015) | 0.132, 0.028 (0.072) |
| coarse ice | 0.480, 0.475 (0.027) | 0.180, 0.184 (0.019) | 0.174, 0.175 (0.057) |
| fine and coarse correlation | 10.116, 10.104 (0.204) | 2.817, 2.801 (0.061) | 1.607, 1.598 (0.042) |
| segmentation, total | 30.150, 30.091 (0.711) | 10.896, 9.550 (0.837) | 8.072, 6.103 (0.865) |
| segmentation's carbon | 7.071, 7.020 (0.189) | 3.185, 1.871 (0.769) | 2.981, 1.017 (0.820) |

The peaks take milliseconds where they took seconds: the local-maximum test and, above all, the upper bound by
selection (P5). The references are paid once per process: the timing block's five micrographs of a set run in one
process, and their mean carries a fifth of the bank's seconds. The carbon restarts on threads take the clustering
from 2.9 to 1.9 s at four threads and to 1.0 s at eight; at one thread they are the old serial loop. The ice tiles
keep their seconds: the critical section cost little, and the item gives one thread's sums at every team. No step
this phase changed is slower than its floor. The tool marks five rows where Phase 0 had no floor (0), none of them in
this phase's code: the micrograph's `resampling` (one thread, +0.000 s) and `transform` and `resampling` at eight
(+0.007, +0.006) in reference picking; in segmentation the `transform` at each team (+0.001 to +0.003) and the fused
filter at four and eight (+0.008, +0.011), whose floors in Phase 3's table (those of the two steps it replaced) are
0.007 and 0.013 s. All lie at the records' resolution of a millisecond a micrograph, and they are recorded.

The ranking as the steps stand after the phase. Reference picking at one thread: carbon 7.04 s (32.0 %), the fine
correlation 6.66 s (30.3 %), the coarse correlation 3.45 s (15.7 %), the background 2.62 s (11.9 %), ice 0.48 s, the
transform 0.41 s, the fine micrograph 0.41 s; at eight threads the fine correlation 1.12 s (24.5 %), carbon 0.99 s
(21.7 %), the background 0.92 s (20.1 %), the coarse correlation 0.48 s. Segmentation at one thread: non-local means
17.67 s (58.7 %), carbon 7.02 s (23.3 %), the background 2.63 s (8.7 %); at eight threads non-local means 2.36 s,
carbon 1.02 s, the background 0.95 s. Carbon stands first for reference picking at one thread and lies in this
phase's files, but section 4 keeps its algorithm and allows only its draws and the layout of its restarts: at one
thread it is the closing list's. The correlation stands second and keeps its interface and numbers here: it is the
card's product.

**Readings of the plan** (section touched):

- Section 8, "the ice tiles as a stack": the tiles are one list scored on the team, not gathered into an image stack.
  `calc_ice_score` works on an `image`, and the stack kernels are `simple_image`'s, not a file of this phase.
- Section 8, "the distance filter as a local-maximum test": exact for distinct scores; with equal ones the new rule is
  defined where the old loop followed its sort (above).
- Section 2.2, "`pickref_corr_batch` keeps `score_positions` and takes the bank and the micrograph": `new(mic, bank)`
  with a pointer to the bank; `score_positions` keeps its interface and its numbers.
- File table: `simple_segmentation.f90`'s row reads "the peak thresholds, if an interface changes"; it took the
  local-maximum kernel (peak detection, public as the module is) and the upper bound by selection.
- Section 2.3: the records' `coarse references` and `fine references` lines carry the bank's seconds on the first
  micrograph of a process and 0 on the others; the guide says so (`docs/guides/preprocess_bench.md`, R9: one sentence).
- Section 2.2 asks for a new type's interface in Progress before its bodies; `pickref_bank`'s was entered after them.

**Findings for the report** (the closing list).

- `flag_ice` takes the size ratio `ldim_raw/ldim_shrink` for a sampling: its tiles are cut at 1.7 x `smpd_raw` A a
  pixel while labelled 1.7 A, so the 3.7 A ice band is examined at 3.7 x `smpd_raw` A (4.8 A at 1.3 A a pixel); it is
  right only at 1 A a pixel. A method change for the maintainer.
- The carbon clustering, first for reference picking at one thread (7.0 s over the five micrographs) and second for
  segmentation: its k-means computes every distance from raw histograms, `TVD` dividing each of the 64 bins of the
  centre and of the patch by their totals for every patch, cluster, iteration and restart (300). Histograms
  normalised once would remove those divisions, but the distance's reduction would then be another expression: a
  change of its arithmetic, outside section 4's limits for this phase.
- The correlation (the fine grid's 6.66 s and the coarse 3.45 s at one thread): the BLAS product with the bank's
  references, the part the card takes.
- The carbon clustering keeps 300 restarts of a five-cluster k-means over 64-bin histograms at one thread; its
  histograms as a matrix and the distance as a reduction over it would be a kernel on arrays (the card's shape).
- `peak_vs_nonpeak_stats` only prints its statistics (cheap now that the peaks take milliseconds): keep it as a log
  diagnostic or delete it with its fields, the maintainer's call.
- `pickref%get_box` has no caller found by a search (a candidate; the probe of `simple-dead-code` was not run).
- The thread check of the carbon flags does not see a race inside the restarts (above).

**Files changed** in this phase: `src/main/pick/simple_pickref_bank.f90` (new), `simple_pickref.f90`,
`simple_pickref_corr_batch.f90` and its tester, `simple_pickref_tester.f90`, `simple_picker_utils.f90`,
`simple_picker_iter.f90`; `src/main/image_processing/simple_micproc.f90` (ice and carbon),
`simple_segmentation.f90` and its tester; `src/main/commanders/test/simple_test_pick_fixture.f90`
(`distance_filter_definition`); `docs/guides/preprocess_bench.md` (one sentence, R9; `scratch/keep/merge_notes.md`);
this plan.

**Builds and gates** of the final tree (`scratch/logs/p5f_build*.log`, `p5_exit_checks.log`): Release
`recompile.sh --with-tests`, its static checks and fast gate 15 of 15; the exit's Release 26 s and Debug 114 s, each
fast gate 15 of 15; `check_tree.sh` passed; no compiler warning. The Debug gate warned that its tests took 70.1 s
against the 60 s budget, and again (69.9 s) at a load of 1.4 to 2.0. The slow test is `unit_pftc_align2D3D`, which
runs no code of this phase; in Debug it takes 58.3 s pinned to a performance core and 71.8 s pinned to an efficiency
core, so the warning follows the core it is given (Phase 3: 57.8 s).

**Exit.** As the plan's Phase 5: (1) each item's gate: P1 to P5 the same bytes, on the identity block for both
pickers and the first picks and on every micrograph of the five sets, the Gaussian picker the same in both modes;
(2) the references' seconds are paid once per process: the first micrograph's record carries the bank's seconds and
the others 0; (3) the records before and after (Timing, above); (4) the suites of section 7 (`unit_image`,
`unit_stream`, `lib_stream suite=pick_and_extract` and `suite=picking_references`) with `test=stream_preproc` and
`test=mini_stream suite=6vxx` pass on the Release and the Debug tree.

### Phase 6, one pass and extraction (2026-12-31, dell)

**Outcome.** Two items, both kept, both identical. The extraction's ramp is fitted on a design made once per box, and
the stack's statistics are combined in a fixed order (X1). The stream's pick-and-extract job is one strategy routine,
its commander a wrapper (X2). The routine picks every micrograph from its file and holds the picks in memory. It then
cuts each micrograph's windows at them with the extract program's body for a micrograph, on the same parameters and
project, and writes the project once. There is no second command line, no second parameters object, no project read
back and no box file read back. The stacks and rows have the two-pass result's bytes on all five sets. The extracted
stacks are now the same bytes at 1, 4 and 8 threads; they differed at 4 and 8 before. The one pass the plan names,
each micrograph picked and extracted "from the micrograph in memory", was built first and gave the same bytes, but it
was slower at 4 and 8 threads. Holding the micrograph and the extraction's buffers while the next micrograph is picked
makes every picker step that allocates new images slower. Keeping one micrograph image across micrographs did not
cure it, so it was restructured into the kept form (Timing, below). The kept form makes the job faster at every team:
over the five sets by 0.86 s at one thread, 0.47 s at four and 0.27 s at eight. The extract program's windows and
normalisation are 13 % faster at one thread.

**The interfaces of the job** (private to `simple_extract_strategy`, designed in the journal before their bodies).
`mic_extraction` holds what one run of extraction keeps over a project's micrographs: the extractor, the windows'
buffers, the micrograph's buffer, the stacks' box and sampling and the particles written so far. The extract program
and the job share its body for a micrograph. `mic_picks` holds a micrograph's picks between the job's two loops.

```fortran
type :: mic_extraction
    private
    type(ptcl_extractor)     :: extractor
    type(image), allocatable :: imgs(:)      ! a micrograph's windows
    type(image)              :: micrograph   ! a micrograph read from its file
    type(string)             :: output_dir
    integer                  :: ldim(3), stk_box, iptcl_glob
    real                     :: stk_smpd
    logical                  :: l_box_given, l_native, l_stk_known
  contains
    procedure :: new      ! new(params, output_dir, ldim, l_box_given): once the box is known
    procedure :: extract  ! extract(params, spproj, imic, boxdata, t_mic, l_extracted): micrograph imic's windows at
                          ! boxdata (x, y, box, box, ...; a column a particle) cut from its file, normalised, written as
                          ! its stack; its nptcls and its particles' rows; its EXTRACT record; l_extracted .false. when
                          ! no window lies inside
    procedure :: kill
end type mic_extraction

type :: mic_picks
    integer, allocatable :: boxes(:,:)   ! x, y, box, box a column, as the picker wrote them
end type mic_picks
```

```fortran
! pick_extract_exec: every micrograph picked from its file, its picks held ...
call piter%iterate(params, cline, params%smpd, micname, output_dir_picker, boxfile, thumb_den, nptcls,&
    &boxes=picks(imic)%boxes)
! ... then each micrograph's windows cut at them
boxdata = real(picks(imic)%boxes)
call extraction%extract(params, spproj, imic, boxdata, t_mic, mics_mask(imic))
```

The public interfaces this phase adds or changes:

- `run_pick_extract(cline)` in `simple_extract_strategy`.
- `picker_iter%iterate(..., nptcls_out, boxes)` and the three `exec_*pick` routines with the lines they write
  (`boxes`, optional: only the job asks for them).
- `pickref%report_boxfile(box, smpd, fname, nptcls, boxes)` and `picksegdiam%write_pos_and_diams(fname, nptcls, box,
  boxes)`.
- In `simple_linalg`, `lsq_plane_design(x, y, design)` and `lsq_plane_solve(design, x, y, z, a, b, c, err)`, which
  `fit_lsq_plane` now calls.
- In `simple_image` (R9), the kernels on arrays `ramp_design(msk, bg, design)` and `subtr_backgr_ramp_kernel(x, msk,
  bg, design)`, which `image%subtr_backgr_ramp` now calls.

**What changed.** In the order of the seconds they address. Phase 0 measured extraction at one thread: windows and
normalisation took 1.20 s of 1.97 over the five micrographs, the normalisation 95 % of it. On SAGA's 256 windows of
364 pixels the windows took 0.021 s and the normalisation 0.409 s.

- **X1, the ramp on a fixed design.** The least-squares plane of a window's background took eight sums over its
  pixels. Five of them are over the coordinates alone and are the same for every window of a box. `fit_lsq_plane` is
  split into its design (the count, the coordinate sums and the determinant) and its solve (the value sums and the
  closed form), with its expressions unchanged. `ramp_design` packs the mask's background and makes the design once;
  `subtr_backgr_ramp_kernel` gathers a window's background values in the same order, solves and subtracts. The
  extractor makes the design with its mask, and `image%subtr_backgr_ramp` calls the two kernels (one body). The
  micrograph path also keeps each window's statistics and combines them after the parallel loop in window order.
  They were `reduction`s whose order followed the team, which is why the stacks' headers differed at 4 and 8 threads.
- **X2, one routine.** `exec_pick_extract` picked every micrograph and then ran the extraction commander on a second
  command line: a second `params%new`, the project read back, and every box file and micrograph read again.
  `run_pick_extract` and its body `pick_extract_exec` (`simple_extract_strategy`) pick every micrograph from its file.
  Each picker hands back the lines it writes (`x y box box`), and the routine holds them. Then each micrograph's
  windows are cut at them by `mic_extraction%extract`, into which the extraction's body for a micrograph moved
  unchanged in its order; the extract program calls it with its box files' lines. The box is `box_extract`, else
  `box=`, else the first picks', as the second command line had it. The job's project is written once, with the GUI's
  particle metadata as the extraction commander wrote it. The commander normalises the command line (`extract=yes`
  when absent), keeps the extraction's two checks when it extracts, and calls `run_pick_extract`.

**The gates.** Each item was run against the tree before it, at one thread and seed 1, on the identity block. The
before is the Phase-5 tree (`scratch/keep/build_p5`); the runs are made by `scratch/keep/tools/id_p5.sh`, with
reports in `scratch/id/<case>/cmp_*`.

- X1, V0 to V1: the extract program (`prg=extract` on the base's reference picks) and the pick-and-extract job
  (`pick_extract_set`) on the five sets. All the same bytes: stacks, box files, thumbnails and projects.
- X2 as kept, V1 to V5: the same two cases on the five sets, the same bytes. The pickers, with the lines they hand
  back, were also run: reference picking (S9 against a fresh Phase-5 run, S8b) and segmentation (R10 against R7),
  ten and six files each; the worker's first picks (58 files, R11 against the Phase-5 tree's R9b); and the Gaussian
  picker in both modes (box files of G3 against G1). All the same. The Gaussian runs' projects in `1_pick` store the
  run's own folder, so any two of them differ in the mic and jobproc segments; G0 and G1 on one tree differ the same
  way.
- The forms set aside gave the same bytes as well: the one pass from memory (V1 to V2, with S8, R9, the worker's R9
  and G2) and its first restructure (V2 to V3).

**The tests** (in the existing sub-suites):

- `test_ramp_kernel` (`unit_image`, `image`): two noisy images with planted planes, the design made once. It gives
  the same bits as the fixture's `ramp_definition` (the old per-image fit), and a plane alone is taken away whole.
- `test_mic_windows_team` (`unit_motion`, `particle extractor`; R9: a call and the subroutine appended): a
  micrograph's windows and its stack's statistics on a team of three are one thread's, bit for bit.
- **Plants** (a plant tree of the source, deleted after; patches in `scratch/keep/plants_p2/`, log
  `scratch/logs/plants_p6.log`): unplanted, both tests pass. The background gathered rows first fails both ramp
  checks. The mean accumulated in the parallel loop by a reduction fails the team check.

**Products by team** (the final tree on the identity block at 1, 4 and 8 threads, `scratch/id/<case>/
cmp_p6k_T1_T{4,8}.txt`): box files, thumbnails (but RYPER's at eight threads), stacks and the job's projects are the
same at every team, and the extract program's projects differ in `jobproc` only. The stacks join the table: they
differed at 4 and 8 threads before (Phase 1's table). The final tree at one thread gives V5's bytes on all ten cases.

**Timing** (before: the Phase-5 tree, `scratch/keep/build_p5`; after: the kept form;
`scratch/keep/tools/timing_pair.sh`, log `scratch/logs/timing_p6y.log`). The extract program and the job ran on the
timing block of the five sets, the two builds interleaved, three repeats each at the pinned teams of 1, 4 and 8
threads. That was 180 runs from 21:35 to 22:07, every one with exit status 0, alone among the run's jobs; the 1-minute
load at the runs' starts was 1.01 to 2.00, median 1.50. The table gives seconds a micrograph, summed over the five
sets, against Phase 0's floors summed the same way (`timing_compare.py`, `pex_compare_pick.py`,
`pex_compare_extract.py`; every step in `scratch/keep/tables/p6y_*.tsv`), and the job's wall seconds over the five
sets (`pex_walls.py`):

| Step | 1 thread: before, after (floor) | 4 threads | 8 threads |
| --- | --- | --- | --- |
| extract program, total | 1.782, 1.626 (0.040) | 0.881, 0.843 (0.035) | 0.749, 0.716 (0.028) |
| of which windows and normalisation | 1.197, 1.042 (0.024) | 0.342, 0.305 (0.021) | 0.194, 0.162 (0.025) |
| of which stack writing | 0.431, 0.431 (0.019) | 0.387, 0.390 (0.020) | 0.396, 0.395 (0.017) |
| the job's extraction, total | 1.749, 1.574 (0.040) | 0.803, 0.748 (0.035) | 0.691, 0.640 (0.028) |
| of which box file | 0.025, 0.000 (0.001) | 0.024, 0.000 (0.001) | 0.025, 0.000 (0.001) |
| the job's picking, total | 22.301, 22.325 (0.602) | 7.202, 7.183 (0.678) | 5.173, 5.188 (0.905) |
| the job's wall, five micrographs a set | 122.70, 121.84 | 42.34, 41.87 | 32.07, 31.80 |

X1 takes 13 % off the windows and normalisation at one thread (0.155 s over the five micrographs), 11 % at four and
16 % at eight. X2 takes away the box files' reading (0.025 s) and the second parameters object, the project read back
and its second write: the job is 0.86 s faster over the five sets at one thread, 0.47 s at four and 0.27 s at eight.
The tool marks six rows, none of them a step X2 changes:

- transform (one and four threads) and resampling (four), where Phase 0 had no floor (0): +0.001 to +0.003 s;
- the picker's reading: +0.005 s at eight threads (floor 0.002) and +0.002 s at one (0.002). Its code is Phase 5's,
  and the same tree's reading spans 0.134 to 0.146 s across this phase's sessions;
- the extraction's particle buffers at one thread: +0.004 s (floor 0.002), all of it on SLC (0.016 to 0.020 s in each
  repeat). The code moved unchanged.

They are recorded, not acted on: the timing rule binds the steps an item changes, and the groups these rows belong to
are faster or within their floors, as with Phase 2's reading.

*The one pass from memory, set aside.* Its first form read each micrograph once, picked it from a copy in memory and
cut its windows from the same image (pairs `p6v` and `p6w`, logs `timing_p6.log` and `timing_p6w.log`, tables
`scratch/keep/tables/p6_*.tsv` and `p6w_*.tsv`). It gave the same bytes but was slower at 4 and 8 threads. The job's
wall over the five sets went 45.40 to 45.56 s at four threads and 31.46 to 32.64 s at eight. The picker's box file and
thumbnail step went up by 0.059 s at eight threads (floor 0.008), and its resampling by 0.043 s. Keeping one micrograph
image across micrographs left the steps as slow (+0.063 and +0.032 s; wall at eight threads 31.89 to 32.63 s).

Two diagnostics, not verdicts (instrument copies in `scratch/keep/instr/p6/`, logs `p6_diag_timev.log` and
`p6_diag_noext.log`), found the cause:

- RYPER's job at eight threads peaked at 775 MB resident on the Phase-5 tree and at 958 MB on the one pass, with the
  same page faults within their spread.
- Picking alone (`extract=no`) at eight threads took 5.65 s to 6.25 s on RYPER and 11.65 s to 11.93 s on SAGA.
  Only the steps that make new images slowed: the thumbnail, the resamplings, the coarse and fine micrographs. The
  steps on buffers already made did not.

So the one pass held the micrograph it read for both steps, the extraction's own micrograph buffer and its window
buffers while the next micrograph was picked. On this machine (1.5 GB free, 58 GB of page cache) every fresh
allocation of the picker cost more with them held. That cost more than the reading the one pass saved: 0.05 s over
the five sets.

*The ranking after the phase*, the job at eight threads, the stream's team of p04, a micrograph of each set. Picking
takes 5.19 s and extraction 0.64 s. Of the extraction, the stack's writing takes 0.40 s, the windows and normalisation
0.14 s, the particle buffers 0.07 s, the reading 0.02 s and the rows 0.01 s. At one thread picking takes 22.3 s and
extraction 1.57 s: windows and normalisation 1.04 s, the stack's writing 0.44 s.

**Readings of the plan** (section touched):

- Section 8, Phase 6, and section 2.2, "one micrograph at a time through pick and extraction ... from the micrograph
  in memory": built, identical, and measured slower at 4 and 8 threads (Timing). The kept form picks every
  micrograph first and holds its picks, then extracts each micrograph from its file. The micrograph is an input that
  is read twice; no step of the job hands the next a file (section 2.2). A form that read the box files back was
  written and set aside for that rule before it was timed (`scratch/keep/items/p6_README.txt`).
- Section 8, "the windows as a stack": the windows stay image objects. The stack writer (`simple_stack_io`, outside
  the file table), the movie path and the extractor's tester (shared with the Mac run, R9) take them. The ramp's
  kernel works on one window's array with the design made once. A contiguous stack of windows with the image index
  last, written in one call, goes on the closing list.
- Section 2.2, "the pass ... as a strategy routine with a thin commander": `pick_extract_set` is a worker step of the
  stream (layering policy, section 3), and its job project is updated in place (the documented exception). Its body
  is in the extraction's strategy module with a `run_` entry.
- File table: rows extended for `simple_picksegdiam.f90` and `simple_pickref.f90` (the corners they write) and added
  for `simple_linalg.f90` (the plane's fit as its design and its solve), each with phase 6.

**Findings for the report** (the closing list).

- Extraction leaves the card little. At the stream's team of eight its computing, the windows and the normalisation,
  takes 0.14 s over the five micrographs: 2.7 % of picking's 5.19 s, 28 ms a micrograph. Its largest step is writing
  the stack (0.40 s), which a device cannot take, and the windows would have to come back whole to be written. The
  card's seconds are in picking.
- The reference picker makes its images afresh for every micrograph: the thumbnail's copy, the two resamplings, and
  the coarse and fine micrographs. At eight threads they take 0.09 s a micrograph on RYPER, 8 % of its record (1.10
  s). These are the steps that buffers held across micrographs made slower in the one pass from memory (0.18 s). A
  picker that kept its buffers for a micrograph's size would save the allocations, and would let a one pass hold its
  micrograph without that cost.
- `pick_mic`'s constructor from an image in memory (`new_from_image`) has no production caller. The testers build
  their micrographs with it, and the one pass from memory was the production use it was made for.
- The windows as one contiguous stack with the image index last (the card's shape) need a writer of an array stack in
  `simple_stack_io` and a change to the extractor's interface, whose tester is shared with the Mac run.
- `pickref%report_boxfile` keeps a branch that never runs, behind a `.false.` parameter (`l_write_outside`).

**Files changed** in this phase:

- `src/main/strategies/parallelization/simple_extract_strategy.f90`: the extraction's run and the job's routine.
- `src/main/commanders/simple/simple_commanders_pick.f90`: the wrapper.
- `src/main/pick/simple_picker_iter.f90`, `simple_picker_utils.f90`, `simple_pickref.f90`, `simple_picksegdiam.f90`:
  the lines they write, handed back.
- `src/main/preprocess/simple_particle_extractor.f90` (the design, the statistics) and its tester (R9).
- `src/main/image/simple_image.f90` (R9: an export line and two interfaces), `simple_image_ops.f90` (the ramp's
  kernels) and `simple_image_tester.f90`.
- `src/utils/math/simple_linalg.f90`; `src/main/commanders/test/simple_test_pick_fixture.f90` (`ramp_definition`).
- `docs/guides/preprocess_bench.md` (R9: one sentence); this plan.

`scratch/keep/merge_notes.md` lists the R9 edits. The items' diffs are in `scratch/keep/items/p6_*.diff`.

**Builds and gates** of the final tree (`scratch/logs/p6f_build1.log`; at the exit `p6b_exit_checks.out` and the logs
beside it):

- `recompile.sh --with-tests` on the Release tree, with its static checks and the fast gate: 15 of 15.
- At the exit, the Release (23 s) and Debug (77 s) trees, each with its fast gate 15 of 15; `check_tree.sh` passed.
- On both trees `unit_image`, `unit_stream` and `lib_stream`'s `pick_and_extract` and `picking_references` pass, as do
  `stream_preproc` (81 s, 82 s) and `mini_stream` `6vxx` (29 s, 93 s).
- No compiler warning.
- The Debug gate's budget warning (63.2 s of 60) is Phase 5's. The tests run side by side, and the gate's wall is
  the 63.2 s of `unit_pftc_align2D3D`, which the phase does not touch.

**Exit.** As the plan's Phase 6:

1. The stacks and rows equal the two-pass result's bytes. The kept form against the two-pass tree on the five sets
   gives the same box files, thumbnails, stacks and job project.
2. The commander is a wrapper: `exec_pick_extract` sets the command line's kind and the extraction's default, keeps
   the extraction's two checks and calls `run_pick_extract`.
3. The records, and from them the card's question: Timing, above.
4. The suites of section 7, with `test=stream_preproc` and `test=mini_stream suite=6vxx`, pass on the Release and the
   Debug tree. The movie path of `extractfrommov=yes` moved with the extraction's body, unchanged in its order;
   `reextract` and `fractionate_model` are not touched. The tests that cover them pass (`unit_motion`'s particle
   extractor, in the fast gate); no test runs the extract program with `extractfrommov=yes`, before or after.

### Phase 7, the close and the report (2026-12-31 and 2027-01-01, dell)

**Outcome.** The report, [pick_extract_host_refactor_report.md](pick_extract_host_refactor_report.md), is beside this
plan, with the two lists: the card's (its section 8: the host's seconds a micrograph by step, the bytes in and out of
each step, what the host needs back and where a device's boundary would lie) and the closing list of further host
refactoring with its seconds (its section 9). The phase changed documents, and in the source one comment that the
run had made false. The gates of section 7 pass on the Release and the Debug tree.

**The seconds before and after** (the report's section 7 has the tables by set). The final tree against the Phase-0
tree, with the stream's settings on the timing block of the five sets: `prg=pick picker=segdiam`, `prg=pick` with the
set's references and `pick_roi=yes`, `prg=extract` on the base's reference picks and the p04 job
(`pick_extract_set`). The two builds ran interleaved, three repeats each at the pinned teams of 1, 4 and 8 threads:
360 runs from 22:23 to 00:19, every one with exit status 0, alone among the run's jobs, the one-minute load at their
starts 1.00 to 2.00 (median 1.52). Log `scratch/logs/timing_p7.log`, tables `scratch/keep/tables/p7_*.tsv`. The
Phase-0 tree had been deleted by the driver and was built again from `scratch/keep/src_p0` (fast gate 15 of 15). A
first start of the pair gave that tree as a relative path; its first run exited 127 and the pair was stopped, the
folder removed and the pair started again (`timing_p7_relative_path_failed.log`; no comparison had run).
Over the five micrographs:

| Step | 1 thread: before, after | 4 threads | 8 threads |
| --- | --- | --- | --- |
| segmentation, total | 35.171, 30.087 (−14 %) | 15.204, 9.588 (−37 %) | 12.804, 6.441 (−50 %) |
| reference picking, total | 29.548, 21.955 (−26 %) | 12.730, 6.969 (−45 %) | 11.819, 5.071 (−57 %) |
| extraction, total | 1.786, 1.631 (−9 %) | 0.843, 0.805 (−4 %) | 0.746, 0.717 (−4 %) |
| the p04 job's wall, 25 micrographs | 160.23, 121.85 (−24 %) | 71.42, 41.24 (−42 %) | 67.32, 31.79 (−53 %) |

No step the run changed is slower than its floor. The marked rows are those of earlier phases: the reference
picker's reading (+0.06 s, Phase 2's emptiness test), the copy for viewing (1 to 2 ms) and the extraction's
particle buffers at one thread (+0.006 s on SLC, Phase 6). The ranking as the host now stands: segmentation at one
thread non-local means 17.66 s (58.7 %), carbon 7.01 s, the background 2.63 s; at four threads (p01) non-local means
4.62 s, carbon 1.88 s, the background 1.27 s; reference picking at one thread carbon 7.01 s, the fine correlation
6.66 s, the coarse correlation 3.45 s, the background 2.64 s; at eight threads (p04) the fine correlation 1.22 s, the
background 1.17 s, carbon 1.00 s. Each is a row of the closing list or the card's.

**The documents.**

- `docs/algorithms/particle_picking.md` (for people): the carbon clustering's keyed draws, so that a micrograph's
  picks do not depend on its place in a list; the low-pass and the smoother applied to one transform; the median's
  window, 7 x 7 (the page said 3 x 3, which the base's half-width of 3 never was); the stand-alone picker's bounds,
  20 Å to `moldiam_max` with the erosion added back; the references prepared once a process; the non-maximum
  suppression as the local-maximum test it is; the Implementation pointers to the new owners.
  `check_docs_site.py` reports no problem. `docs/guides/preprocess_bench.md` needed no change.
- `AI_notes/policies/segdiampick_mics_policy.md`: the contract as built (the pick on a `pick_mic`, the binary image
  and the thumbnail it writes, `repick` on the image read back, no `mic_topo`, an empty micrograph skipped), and
  a known defect added (the binary image handed over by file between the two passes of one process).
- `AI_notes/policies/layering_and_project_ownership_policy.md`: section 3's worker step names the stream's
  pick-and-extract job as built (`run_pick_extract` beside the extraction's strategy).
- `AI_notes/notes/planned/gpu_port_status.md`: step 6's row (run, handed over, the report) and a row of section 7
  (extraction in p04 not worth porting, with its seconds).
- `AI_notes/notes/README.md` (R9: this plan's row only): the outcome, the report, and R12 (decisions 1 to 5 ruled).
- The Fortran indexes regenerated (`perl scripts/tools/gen_fortran_indexes.pl --root src --out
  AI_notes/specification/fortran-indexes`, a row added to the file table first); the code map too (`perl
  generate_codeoverview.pl` in `scripts/`, ignored by git). The base's indexes were stale for modules this run never
  touched, so their diff carries those as well.

**Retired names.** The old and new symbol indexes give twelve procedures gone: `border_mask`, `bs_smoother`,
`bs_smoother_biomol`, the free `cascade_filter` and `cascade_filter_biomol`, `read_mic_subtr_backgr`,
`read_mic_subtr_backgr_shrink`, `distance_filter_grid`, `read_mic_raw_pickref`, `pick_1`, `pick_2`, `pick_3`; with
`simple_pickref`'s module variables, `TOPO_SUFFIX` and the key `mic_topo`. The Release and Debug builds with tests
compile every caller. A search of the living files (skills, policies, guides, the specification, `docs/`, code
comments and scripts; `rg --hidden`) finds them only in the policy above, now edited, and in the skill
`simple-main-pick`, whose lines the report proposes (R10).

**Reported, not gated.** The cumulative pick rule, the base against the final pickers on the five whole sets
(the report's section 4): SAGA segmentation 0.995790, 0.995863 (113 picks: item A's 47 and F4's 66), one millionth
below the floor of one item; RYPER and SLC reference picking marked; the rest within. Item I2's picks, listed in
Phase 4 but not drawn, are drawn here (`scratch/keep/review/phase4/itemI2_failed/`, two micrographs a set;
`scratch/logs/p7_draw_I2.log`).

**The review** (a reader given the final code and section 2.2, not the run's conclusions). Twenty-two findings
(`scratch/keep/review_p7.txt`): no module-level state, no kernel taking `parameters`, a project or a file name, no
comment citing a document; both hand-overs by file inside a process come from the base. One was acted on: the comment of
`picksegdiam`'s `EROSION`, written in Phase 4, said the constant was the erosion taken off a diameter; two one-pixel
erosions take 16 Å, and the 8 Å is what the method adds back. The comment now says that (the file table's row gained
phase 7 first). The others are code, which this phase of documents does not change: they are rows of the report's
closing list (its item 12 and items 6 and 11), among them two the run introduced, the cascade remade for every
micrograph and `flag_ice`'s real-space branch left unreachable.

**Readings of the plan** (section touched):

- Section 2.3, "the seconds by step before and after at the three teams, per set": the before is the Phase-0 tree,
  the base's products with the records; the base writes no segmentation record.
- Phase 7's "pages for people": `docs/algorithms/particle_picking.md` is the page the file table names; the users'
  guide to the records needed no change.

**Files changed** in this phase: `docs/algorithms/particle_picking.md`, `AI_notes/policies/segdiampick_mics_policy.md`,
`AI_notes/policies/layering_and_project_ownership_policy.md`, `AI_notes/notes/planned/gpu_port_status.md`,
`AI_notes/notes/README.md` (R9; `scratch/keep/merge_notes.md`), the five files of
`AI_notes/specification/fortran-indexes/`, `src/main/pick/simple_picksegdiam.f90` (one comment), this plan (two
file-table rows and this entry) and the report (new).

**Builds and gates** (`scratch/keep/tools/p7_exit.sh`, log `scratch/logs/p7_exit.out`; the suites' logs in
`scratch/suites/p7_build/` and `p7_build_debug/`):

- `recompile.sh --with-tests` on the Release tree, with its static checks and fast gate, 15 of 15; the Debug tree
  the same, 15 of 15 (its 60 s budget warned at 70.8 s, the time of `unit_pftc_align2D3D`, as in Phases 5 and 6);
  `scripts/check_tree.sh` passed; no compiler warning.
- On both trees `unit_image`, `unit_stream` and `lib_stream`'s `pick_and_extract` and `picking_references` pass, as
  do `test=stream_preproc` (81 s, 83 s) and `test=mini_stream suite=6vxx` (19 s, 72 s).
- `test=stream_chains`: both chains (sieve to 3D, movies to 3D) pass, 28 of 28 assertions (Release 620 s, Debug
  1413 s).
- `test=simulated_workflow suite=6vxx`: passes on the Release tree (1601 s, every pose metric) and on the Debug tree
  (5882 s).
- The Release and Debug suites of the last two ran side by side, each at its own thread count; nothing was timed
  then.

**Exit.** As the plan's Phase 7: (1) the gates of section 7 pass (above); (2) the report exists, with the card's list
(section 8) and the closing list (section 9).
