---
name: simple-main-pick
description: Use when working in SIMPLE's src/main/pick subsystem, including segmentation-based (diameter) picking, batch picking with one diameter-bin and box decision, reference-based picking and its correlation kernel, Gaussian (moldiam) picking, the picker iterator, box files and their coordinate convention, and the picking used by pick, pick_extract, preprocessing and the stream's initial analysis.
---

# `src/main/pick`: particle picking

Owns finding particles on integrated micrographs and writing them as box files: the micrograph for
picking (`pick_mic`), the reference picker (`pickref`, its references `pickref_bank`, its BLAS
correlation `pickref_corr_batch`, `multiref_merge` for several Gaussian diameters), the segmentation
picker (`picksegdiam`), its batch driver with one diameter-bin and box decision (`segdiam_bin_picker`,
the stream's picker in p03), and the per-micrograph dispatch (`picker_iter`, `simple_picker_utils`).
It does not filter or flag (segmentation's cascade is `image_processing/simple_cascade_filter.f90`;
the carbon and ice flags are classes, `carbon_flags` and `ice_flags`, in
`image_processing/simple_carbon_flags.f90` and `simple_ice_flags.f90`), make references
(`make_pickrefs` in `strategies/parallelization/simple_pick_strategy.f90`), loop micrographs or write
part documents (that strategy; the p04 job is `run_pick_extract` in
`strategies/parallelization/simple_extract_strategy.f90`, its commander a wrapper), extract (the same
module, `preprocess/`), or pick-preprocess the stream's first micrographs (`segdiampick_preprocess`
in `stream/simple_mini_stream_utils.f90`).

## Rules

Silent ones first: nothing reports these.

- Box files: one line per particle, `x y box box` then `-3` (reference picker) or the diameter in A
  (segmentation). `x y` is the base-0 corner of a `box`-pixel window in pixels of the integrated
  micrograph at its own sampling; the centre is corner + box/2 (`preprocess/simple_particle_extractor`).
  A new box size keeps the centre: corner - (new - old)/2, as in `report_boxfile`, `segdiam_bin_picker`
  and extraction. Extraction takes the box from the first box file unless `box=` is given, and stops
  on mixed sizes. A column change reaches every `boxfile` reader (`rg boxfile src/main`).
- No picks, no file: with nptcls = 0 nothing is written and the returned name is empty;
  `sp_project%set_boxfile(i, name, nptcls=0)` sets `nptcls` 0 and no `boxfile` key. Consumers drop a
  micrograph without `nptcls` > 0 and a `boxfile` (`stream/shared/simple_mic_selection.f90`).
- A picker takes its micrograph as a `pick_mic`: read (or given in memory), its background subtracted
  and transformed once, then handed out at a sampling by `resample`, particles white. No module holds
  a micrograph. The micrograph's file name keys the draws of the carbon clustering
  (`carbon_draw_scope` in `simple_carbon_flags`): a micrograph's picks depend neither on the micrographs
  picked before it nor on the thread count, and a change that makes them do so is a defect.
- A picker has three lifetimes. `new` takes the job's settings; the first micrograph of a size and
  sampling builds the geometry's state in the private `fit`, and another size or sampling (for
  `pickref` also references of another box, sampling or number) builds it anew; `pick` replaces the
  last micrograph's values. `picker_iter` keeps both pickers, each with its `pick_mic`, and the two
  banks, which are arguments of each `pick`. State added to a picker is cleared at the start of
  `pick` or belongs to `fit`: anything else carries one micrograph's values into the next one's picks.
- The references are a `pickref_bank` for each grid, made once a process from references that stay as
  given: `picker_iter` holds the two banks and `exec_refpick` makes them at the first micrograph.
  Reference picking takes one micrograph at a time per process, never several on threads; its
  threading is inside the bank, the correlation and the distance filter.
- References must be at the micrograph's pixel size: `pickref_bank%new` ignores their header and
  `pickref%fit` takes maxdiam = `smpd_raw` x reference box. `make_pickrefs` rescales them
  (`trust_header=yes`). The written box is `find_larger_magic_box` of 2 maxdiam / smpd (`BOX_EXP_FAC` = 1).
- Units: diameters, `moldiam`, `moldiam_max` and `thres` (peak separation) are in A, positions and
  boxes in pixels (`picksegdiam`'s default box `BOX_EXP_FAC*moldiam_max/smpd_raw`, the Gaussian
  references' `(1+BOX_EXP_FAC)*moldiam/smpd + 2`). Segmentation runs at 4 A/pixel; reference matching
  at 4 then 2 A/pixel, or the micrograph's if coarser. `picksegdiam` stores and writes diameters
  without the 8 A of its 2-pixel erosion: `segdiam_bin_picker` adds them back both to decide the bins
  and to assign each pick to one (its box files keep the stored diameter).
- `segdiam_bin_picker`: the first `pick` decides the accepted bins and the box, later calls reuse
  them; `new(accepted_bins, box)` supplies both (`THROW_HARD` if one comes alone). `pick` writes box
  files and thumbnails in the working directory, deletes from `os_mic` the micrographs with state 0,
  no picks or no box file, and writes the caller's project (a deviation listed in
  `AI_notes/policies/layering_and_project_ownership_policy.md` section 8: add no more project writes here).
  Micrograph indices held across the call are stale.
- The `*_diams` text file (`x y box box diam`) has one writer, `write_diams_file`, and one reader,
  `read_diams_file` (columns 1-3 and 5), both in `simple_picksegdiam`. It hands p01's picks to p03
  and `mini_stream` through the mic keys `mic_ndiam` (the proof that the pick ran, 0 included),
  `mic_den`, `mic_bin` and `mic_diam`; `prepicked` and `take_prepicks` in `segdiam_bin_picker` read
  the keys and take them out of the row, and a project without `mic_ndiam` is read as before.

## Where to start

- `simple_picker_iter.f90`: `picker=new` with `pickrefs` (reference) or `moldiam`/`multi_moldiams`
  (Gaussian; returns no `thumb_den`), `picker=segdiam` (the thumbnail of its denoised micrograph, as
  the reference picker); `simple_picker_utils.f90` names the outputs and sets the box. The pick strategy
  stores `thumb_den` only when a picker returned one.
- `simple_segdiam_bin_picker.f90` (header has the lifecycle); its caller
  `stream/stages/simple_stream_stage_initial_analysis.f90`.
- `docs/algorithms/particle_picking.md` (both pickers), `AI_notes/policies/stream/reference_generation_policy.md`,
  `AI_notes/policies/segdiampick_mics_policy.md` (`mini_stream`'s estimate).

## Tests

- `build/bin/simple_exec test=unit_image suite=reference_picker` (the banks leave the references as
  given, a second pick of a micrograph gives the same bits, the ice and carbon flags of a team of
  three are one thread's), `suite=pick_micrograph` (`pick_mic` against its definition, from a file
  and from memory), `suite=cascade_filter` (the kernels against their definitions),
  `suite=segmentation_picker` (the five outcomes, a geometry reused) and
  `suite=reference_picking_correlation` (the score against its definition in both precisions).
- `test=lib_stream suite=pick_and_extract` (`pick_extract` on three planted particles: every centre
  within tolerance, box file, stack) and `suite=picking_references` (`make_pickrefs`).
- `test=unit_stream suite=reference_picking` and `suite=initial_analysis` cover the stages'
  bookkeeping only.
- `test=simulated_workflow suite=6vxx` picks with `segdiam`. With `picker=new` it uses the
  reprojections as references. Also run `test=mini_stream suite=6vxx`. Use a multi-seed profile
  to assess any improvement.

## See also

Skills `simple-main-stream`, `simple-main-image` (`image_bin`, segmentation), `simple-main-project`.
