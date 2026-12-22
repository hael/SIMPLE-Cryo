# symmetrize_map

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Symmetrize Density Map.** `symmetrize_map` is a program that implements symmetrization of the input density map. Input is a volume and point-group symmetry, output is the volume aligned to the principal symmetry axis and averaged over the symmetry operations.

```text
simple_exec prg=symmetrize_map \
  vol1=<file> \
  smpd=<number> \
  pgrp=<value> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume to symmetrize. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | — | Output volume name. |
| `center` | `yes` | Center input volume by its center of gravity before symmetry axis search. `yes` or `no`. |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `20` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the input volume and centering. |
