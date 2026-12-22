# filter

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Filter Images or Volumes.** `filter` is a program for filtering stack/volume.

```text
simple_exec prg=filter \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

**Input data.** Supply either a volume or an image stack. Give exactly 1 of `stk`, `vol1`.

| Input | Description |
| --- | --- |
| `stk` | Stack to filter. Stack of images to filter. |
| `vol1` | Volume to filter. |

## Advanced options

### Images

| Input | Default | Description |
| --- | --- | --- |
| `outstk` | — | Output stack name. Output images stack name. |
| `outvol` | `filtered.mrc` | Output volume name. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `phrand` | `no` | Phase randomization. Fouirer phase randomization by white noise substitution. `yes` or `no`. |
| `bfac` | `200` Å² | B-factor of Gaussian low-/high-pass filter in Angstroms^2. |
| `winsz` | `1.5` pixels | Half-window size(in pixels). |
| `width` | `10` pixels | Cosine low-pass filter falloff. Number of cosine edge pixels of Fourier low-pass filter in pixels. |
| `real_filter` | `no` | Real-space filter. One of `median`, `average`, `stdev`, `bman`, `NLmean`, `no`. |
| `fsc` | `fsc_state01.bin` | FSC file. |
| `frcs` | — | Projection FRCs file. |
| `filter` | `no` | Filter type(bs\|nlmean\|no)\{no\}. Filter type. One of `bs`, `nlmean`, `no`. |
| `lambda` | `1` | BS smoother lambda. Strength of noise reduction. |
| `sigma` | `1` pixels | sigma, for Gaussian generation(in pixels). |
