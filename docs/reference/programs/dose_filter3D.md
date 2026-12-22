# dose_filter3D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Dose Series Filter.** `dose_filter3D` is a program that fits one B-factor per dose window and a line of those B-factors in dose, then accumulates the windows with the matched-filter weights the fit implies.

```text
simple_exec prg=dose_filter3D \
  filetab=<file> \
  smpd=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `filetab` | Dose series manifest. Manifest of the per-window half-map pairs and their doses, written by fractionate_model. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | `dose_series.mrc` | Output volume name. |
| `zerodose` | `no` | Write the zero-dose extrapolation. Also write the zero-dose extrapolation of the accumulated map. `yes` or `no`. |
| `hp` | `20` Å | High-pass limit. High-pass resolution limit. |
| `bfac_model` | `line` | Per-window B-factor treatment. Shrink each window B-factor towards the dose curve or keep the window own value. `line` or `free`. |
