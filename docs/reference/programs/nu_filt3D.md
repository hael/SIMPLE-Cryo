# nu_filt3D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Nonuniform 3D Filter.** `nu_filt3D` is a program for 3D nonuniform local low-pass filtering of even/odd volumes.

```text
simple_exec prg=nu_filt3D \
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
| `outvol` | — | Output volume name. |
| `automsk` | `no` | NU cutoff envelope. Coarsen the local cutoff outside the NU evidence envelope. `nu` or `no`. |
| `amsklp` | `8` Å | NU evidence smoothing limit. Smoothing scale for the NU evidence envelope in Angstroms. |
| `nu_msk_sig` | `3` | NU envelope mask threshold. Evidence threshold in MADs above the solvent null; higher gives a tighter mask. |
