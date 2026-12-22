# fsc_area_score

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Conical FSC Area Score.** `fsc_area_score` is a program for calculating a CryoSPARC-like conical FSC area ratio from two half maps.

```text
simple_exec prg=fsc_area_score \
  vol1=<file> \
  vol2=<file> \
  smpd=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Odd volume. |
| `vol2` | Even volume. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nspace` | `256` | Number of cone axes. Number of Fibonacci-sampled cone axes used for conical FSC area scoring. |
| `athres` | `20` degrees | Cone half-angle in degrees for conical FSC area scoring. |
| `fbody` | `fsc_area_score` | Output file body. File body for fsc_area_score output tables. |
| `lplim_crit` | `0.143` | Low-pass limit FSC criterion. FSC criterion for determining the low-pass limit(0.143-0.5). |
| `automsk` | `no` | Density envelope masking. Density envelope from the low-passed map (amsklp, binwidth, edge): density = Otsu, tight = tight Otsu, no = spherical mask. One of `density`, `tight`, `no`. |
