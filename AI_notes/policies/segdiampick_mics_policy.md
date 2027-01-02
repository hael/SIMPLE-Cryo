# segdiampick_mics Policy

## 1. Purpose and Scope

`segdiampick_mics` in `src/main/stream/simple_mini_stream_utils.f90` estimates the
particle diameter from the first `mic_to` micrographs of a project, returns a box
size in pixels and a mask diameter in Angstroms, writes a box file for each
micrograph with picks in the selected range, and writes the project's mic segment.

Its only caller is the `mini_stream` validation program
(`commanders/simple/simple_commanders_validate.f90`). The stream does not use it:
the stream picks with `segdiam_bin_picker` (`src/main/pick/simple_segdiam_bin_picker.f90`),
described in [stream/reference_generation_policy.md](stream/reference_generation_policy.md).
The `moldiam_max` argument is not read.

This document covers the diameter collection, the selection of diameters, the box
and mask derivation, the selection of the picks, the constants and the known defects.

## 2. Algorithm

### Stage 1: diameter collection

The micrographs are the project's active micrographs that have an `intg`
(`get_mics_table`); `mic_to` is cut to their number with a warning. For each of the
first `mic_to` micrographs:

1. If the preprocessing picked the micrograph (`prepicked` in
   `simple_segdiam_bin_picker.f90`: the row has `mic_ndiam`, written by
   `segdiampick_preprocess` whenever it picked, or, in a project written before that
   key, both `mic_den` and `mic_bin`), its picks are taken from the row
   (`take_prepicks`): the centre and the diameter of every line of the diameters' file
   that `mic_diam` names, when that file exists, and none otherwise, with the name of
   the preprocessing's density image. The row loses the keys of the hand-off:
   `mic_ndiam`, `mic_den`, `mic_bin`, and `mic_diam` when its file exists. p03's
   `segdiam_bin_picker` takes the preprocessing's picks in the same way.
2. Otherwise the micrograph is read into a `pick_mic` (background subtracted) and
   `picksegdiam%pick` segments and picks it, keeping the components whose diameter,
   the erosion added back, lies from 20 A to `maxval(MOLDIAMS_PICK)`. The pick writes
   the thumbnail `<micrograph>_den.jpg` and no other file.

The picks of every micrograph, centres and diameters, are held for stage 6. A
diameter read from a file has the file's 0.1 A; one picked here is as measured. All
diameters go into one array, and `2 * SMPD_SHRINK1` Angstroms are added once to every
diameter of it, for the 2-pixel erosion of the binarization.

### Stage 2: statistics

`calc_stats` gives the mean, median, standard deviation, minimum and maximum of the
corrected diameters. `mad = mad_gau(diams, median)` is `1.4826 * MAD`.

### Stage 3: selection

`sortmeans` partitions the diameters into `NQ_DIAMS = 10` clusters. For each
cluster the absolute z-score of its mean is `|mean_i - median| / mad`. Clusters 1
and 10 are never accepted. Clusters 2 to 9 are accepted when their z-score is below
`SIGMA_CRIT`. The diameters of the accepted clusters form the selected set, and
`calc_stats` is applied to it again.

### Stage 4: box size

```
box_in_pix = find_magic_box( BOXFAC * nint( median_selected / smpd ) )
```

with the median of the selected set and `BOXFAC = 3`.

### Stage 5: mask diameter

```
mskdiam = min( (box_in_pix - COSMSKHALFWIDTH) * smpd, max_selected )
mskdiam = min( mean_selected + SIGMA_CRIT_MSK * sdev_selected, mskdiam )
```

### Stage 6: selection of the picks and output

Each micrograph of `1 .. mic_to` keeps the picks of stage 1 whose diameter, the
erosion added back, lies in `[min_selected, max_selected]`: a selection, with nothing
read back and nothing picked again. A micrograph with such picks gets a box file
(named after the micrograph, written by `write_diams_file` with `box_in_pix` as box
around each pick's centre), registered with `set_boxfile`; one without gets none. A
pre-picked micrograph's thumbnail (`_den.jpg`) is made from the preprocessing's
density image; the thumbnail, when it exists, is stored in the row as `thumb_den`.
The mic segment is written with `write_segment_inside('mic')` to the project's own
file.

## 3. Constants

| Name | Value | Role |
|---|---|---|
| `SMPD_SHRINK1` | 4.0 A | sampling of the segmentation; twice it is the erosion correction |
| `NQ_DIAMS` | 10 | number of `sortmeans` clusters |
| `SIGMA_CRIT` | 2.0 | accepted-cluster threshold on the z-score of the cluster mean |
| `BOXFAC` | 3 | box factor on the median selected diameter, in pixels |
| `SIGMA_CRIT_MSK` | 2.5 | mask cap, in standard deviations above the mean selected diameter |

All five are active. `COSMSKHALFWIDTH` is the global soft-edge half-width.

## 4. Invariants

- The erosion correction is applied exactly once, before any statistic.
- The box, the mask diameter and the range of the picks kept come from the selected
  set, not from the full array.
- The keys of a pre-pick are deleted when imported and are not used by a later call.
- A diameters' file has one reader, `read_diams_file`, and one writer,
  `write_diams_file`; this routine and p03 call both.

## 5. Ownership

`segdiampick_mics` owns the estimate, the selection of diameters and of picks, the box
and mask derivation and the write of the mic segment. `pick_mic` owns the micrograph as
the picker takes it. `picksegdiam` owns the segmentation, the picks (`pick`,
`get_centres`, `get_diameters`) and the diameters' file (`write_diams_file`,
`read_diams_file`). `segdiam_bin_picker` owns the proof of a pre-pick and its import
(`prepicked`, `take_prepicks`). `sortmeans` (`simple_math.f90`) owns the quantization,
`calc_stats` and `mad_gau` (`simple_stat.f90`) the statistics, `find_magic_box` the
FFT-friendly rounding.

## 6. Known defects

These are the current behaviour.

- There is no guard on an empty diameter array. When no micrograph yields a pick the
  statistics are taken of no diameter (the moments only warn), and nothing guards the
  box and mask that follow.

## 7. Do Not

- Do not change the erosion correction without the segmentation picker's
  binarization.
- Do not use the full-array statistics for the box, the mask diameter or the range
  of the picks kept.
