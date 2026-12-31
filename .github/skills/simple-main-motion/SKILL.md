---
name: simple-main-motion
description: Use when working in SIMPLE's src/main/motion or src/main/preprocess subsystems, including reference-free movie motion correction (the movie as a stack of arrays, whole-frame and patched alignment on arrays, the 18-term polynomial, frame and dose weighting, EER fractions, defect curation), the binary motion model (.mmodel) and its STAR export, gain references and gain flipping (flip_auto analysis), the intg/forctf products, particle extraction from micrographs or motion-corrected movie frames (ptcl_extractor), power-spectrum thumbnails, and the nano time-series aligner.
---

# `src/main/motion` and `src/main/preprocess`: motion correction and particle extraction

`motion/` corrects one movie without references: `motion_correct_iter` (one movie, its products and
micrograph row), `movie_stack` (the movie as two arrays, the frames on the work grid and their half spectra:
frames, gain, defects, scaling, whole-frame then patch alignment, sums), `motion_align_batch` (every
patch and frame aligned together on arrays; its kernels on rows are a submodule), `motion_patched`,
`motion_model` (the `.mmodel`), `simple_motion_correct` (the detector repair `cure_outliers` and the
tile spectrum `motion_correct_mic2spec`), `motion_correct_utils` (gain, EER fractions, the polynomial
basis and its fit), the gain-flip analysis,
`eer_factory` (EER movies) and `motion_align_nano` (SINGLE time series). `preprocess/` holds
`ptcl_extractor` (particles from the
micrograph, or from the movie through the `.mmodel`) and `pspec_thumb_iter`. `motion/` also holds
`simple_dose_series_manifest` (the dose-series half maps of `fractionate_model`, `dose_series.txt`;
its tests run in `unit_reconstruction suite=dose_series_manifest`). Scheduling, gain
preparation and project writes belong to the strategies in `strategies/parallelization` and the
stream's preprocessing stage; CTF to `ctf/`; box files to `pick/`.

## Rules

Silent ones first: nothing reports these.

- Apply the gain once. The scheduler flips: `flip_gain` writes `./<gain>_flip<MODE>.mrc` and
  repoints `gainref`, then the caller sets `params%flipgain` and the command line's `flipgain` to
  `no` (the strategies, the stream's worker command). Frames are multiplied by the gain as given; the
  `.mmodel` stores that file and the `flipgain` in force, and the extractor reapplies exactly that.
  A path that flips without the reset flips twice. X reverses the first index, Y the second; a
  non-EER gain must match the frames (`THROW_HARD`). The stream resolves `flip_auto` and `generate`
  before workers start.
- A side of a movie (after EER upsampling) has five sizes, made by `scaled_frame_sizes`
  (`simple_magic_boxes`) a side at a time: native `N`; padded `P` (the smallest even product of 2, 3, 5
  and 7 at or above `N`; the frame is padded on its high side with its mean inside `fft_crop_frames`);
  output `O` (the even size nearest `P * scale_movies`); work `W` (the smallest such efficient size at or
  above `O`, `P` at most); micrograph `M` (the even floor of `N * O/P`). The frames are aligned, shifted
  and warped at `W`; the sums are inverted at `O` and trimmed to `M`. The first sample is the origin at
  every size: a position is `1 + (x - 1) * ratio`, a displacement times the ratio, each axis with its
  own.
- The solvers and the warp know work pixels. `movie_stack` converts on hand-over (`P/W` to the model,
  `O/W` to the row, the acceptance test and `bid`); the `.mmodel` (file version 2) and the STAR file hold
  native pixels, with frame 1 as reference, and the polynomial runs over the native field; the extractor
  converts on load by `O/P`. No other routine converts, and none rescales model arrays in place:
  consumers use the model's saved sizes, not the project's sampling. `trs` is in movie pixels.
- The row's `smpd` is the asked sampling, `smpd/scale_movies` (`movie_stack%get_smpd()`, which
  `motion_correct_iter%iterate` writes over the caller's `ctfparams%smpd` for the CTF fit of `forctf`),
  with `xdim` and `ydim` the micrograph's size. The micrograph's own pixel is the native one times `P/O`.
  Weights (dose, B-factor) take the field's two lengths in Angstrom, never a size times one sampling.
- `fit_patch_poly` (`motion_correct_utils`) is the one fit of the polynomial: for the warp, in work
  pixels, and for the first-frame export and the model's refit at extraction. Each patch has a free
  offset, and a shift is left out by the length of its residual in movie pixels, so a caller gives the
  size of its pixel in movie pixels (`movie_per_pixel`). A fit that judged in its own pixels would keep
  other shifts than the refit of the saved model.
- Offsets are frame displacements: frames are shifted by their negative, the extractor windows at
  `corner - offset`. `mcconvention=simple` refers them to the central frame; `first`/`relion`
  re-reference to frame 1 before the frames are shifted.
- `nframesgrp` is for time series: `motion_correct_iter%iterate` stops on it otherwise (the temporary
  grouped movie would be recorded as the movie).
- `forctf` is the plain (1/nframes) sum without dose weights, made before dose weighting touches the
  spectra, and transient (deleted after the CTF fit); `intg` uses the alignment frame weights
  and, with `total_dose`, dose weights. Both sums weight the stack with `dose_weight_stack`, the
  extractor (`prepare_frames`) its images with `apply_dose_weighing(..., mode='GG')`; the two take
  their weights from `gg_dose_weights` (`image/simple_image_ops.f90`): change the weights there.
- Patches are accepted only when both fit RMSDs are below 4 pixels of the micrograph (5 for
  `first`/`relion`), after one retry on a halved grid; else the sums are global-only. Consumers honour
  `patch_accepted`: rejected patch arrays may still be in the model.
- The patch search runs both stages, discrete then continuous, on every frame of every patch. Leaving
  the continuous stage out, or correlating frames in groups, is faster and loses accuracy: neither is
  taken up again without a new measurement. `gofx` and `gofy` measure the tracks' scatter about the
  model, not the field's error: a smoother track lowers them whether or not the field is better. Judge
  a change of the search on the field the iterator delivers for planted movies, and on the correlation
  between the sums of the even and of the odd frames of real movies.
- One `movie_stack` object holds one movie, and nothing of a movie is kept at module level.
  `motion_correct_iter` holds it for one `iterate` and kills and deallocates it at the end. Its
  kernels open their own parallel regions: movies are corrected one after another in a process,
  never on parallel threads.
- The draws of a movie (the detector repair, the aligner's start shifts) are keyed: the run's seed
  when one is given, the hash of the movie's file name without the folder, and the pass. A movie has
  its draws whatever the worker, the order of the list or the thread count; renaming it changes them.
- The `.mmodel` is the only motion metadata SIMPLE reads (`mc_starfile` is for other software).
  Readers reject other `FILE_VERSION`s: a layout change bumps it and the tester's binary fixture.
  Version 1 holds scaled-grid pixels and is refused with a message that tells the user to repeat motion
  correction; it is never converted.
- Extractor: `init_mic`; `init_mov` falls back to `init_mic` with only a warning when `mcmodel` is
  missing; `init_model` (`fractionate_model`) stops. Coordinates are box-file corners on the
  `intg` grid. `centre_on_frames` is the one place that makes a box's centre: `corner + box/2` on the
  micrograph's grid, both zero-based, times the frames' pixels in a micrograph pixel; plus one for the
  polynomial. With `mov_sampling=native` (only with `extractfrommov=yes`) the frames stay at `P`, the
  centre is scaled by `P/O` an axis, its whole part places the window and the rest goes into the
  sub-pixel shift; the box is the even size nearest `box / scale` by the nominal ratio. A native stack's
  row holds the native sampling and box; `xpos`, `ypos` stay on the micrograph's grid as the centre less
  half the stack's box. Only `reextract` with the mode reads native particles rightly. Motion is
  referred to the model's
  `fixed_frame` (central), so `extractfrommov=yes` needs `mcconvention=simple`: motion correction records
  the convention on the micrograph row and `init_mov` stops on `first`/`relion` (which register `intg` to
  frame 1); a row of an earlier run without the key passes.
  `local_polynomial = .false.` in the extractor is an experiment to keep. Per-thread buffers are
  sized `nthr_glob`: call `extract_particles*` outside a parallel region. `post_process` negates for
  `pcontrast=black`, removes the ramp, normalises noise.

## Where to start

- `AI_notes/policies/motion_correction_policy.md` (the convention tables), then
  `simple_motion_correct_iter.f90` (one movie; with `tseries=yes` no `forctf`, model or STAR). It
  shows the stack's order: `new` -> `plain_sum` -> `align` -> `shift_frames` -> `align_patches` ->
  `sum_warped` or `sum_shifted` -> `write_model` -> `kill`.
- Callers: `strategies/parallelization/simple_preprocess_strategy.f90`, `simple_extract_strategy.f90`,
  `simple_fractionate_model_strategy.f90`; `stream/stages/simple_stream_stage_preprocess.f90` (gain).

## Tests

- `build/bin/simple_exec test=unit_motion` (about 2 s): `suite=motion_gain`, `motion_alignment`,
  `motion_patches`, `movie_stack`, `micrograph_spectrum`, `motion_iterator`, `motion_model`,
  `particle_extractor`, `fraction_dose_metadata`. Also
  `test=unit_image suite=image` (flips), `test=unit_stream suite=preprocessing`.
- `test=stream_preproc` (five simulated movies through the stage and its worker jobs),
  `test=lib_stream suite=pick_and_extract`, `test=lib_reconstruction suite=fraction_dose_export`.
- Alignment, sums or extraction: `test=simulated_workflow suite=6vxx`. Its map
  correlation is a robustness profile: one run shows breakage, not improvement.

## See also

`AI_notes/policies/motion_gain_analysis_policy.md`, `AI_notes/policies/fractionate_model_policy.md`,
`docs/algorithms/motion_correction.md`; skills `simple-main-ctf`, `simple-main-pick`, `simple-main-stream`.
