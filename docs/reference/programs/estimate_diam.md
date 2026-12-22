# estimate_diam

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Estimate Nanoparticle Diameter.** `estimate_diam` is a program for estimation of a suitable mask diameter for spherical masking of nanoparticle time-series.

```text
single_exec prg=estimate_diam \
  stk=<file> \
  smpd=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Particle image stack. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `roavg` | `no` | Rotationally average before diam estimate. `yes` or `no`. |
| `lp` | `7` Å | low-pass limit in Angstroms\{7.\}. Low-pass resolution limit. |
| `amsklp` | `0` Å | Automask low-pass limit. Low-pass limit for automask generation; set 0 to follow the selected low-pass limit. |
| `automsk` | `density` | Density envelope masking. Density envelope from the low-passed map (amsklp, binwidth, edge): density = Otsu, tight = tight Otsu, no = spherical mask. One of `density`, `tight`, `no`. |
