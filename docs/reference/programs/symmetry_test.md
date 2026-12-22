# symmetry_test

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Test Map Symmetry.** `symmetry_test` is a program that implements a statistical test for point-group symmetry. Input is a volume reconstructed without symmetry (c1) and output is the most likely point-group symmetry.

```text
simple_exec prg=symmetry_test \
  vol1=<file> \
  smpd=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | C1 Volume to identify symmetry of. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `cn_stop` | `10` | Rotational symmetry order stop index. |
| `center` | `yes` | Center input volume by its center of gravity before symmetry axis search. `yes` or `no`. |
| `platonic` | `yes` | Search for Platonic symmetries. `yes` or `no`. |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `20` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the input volume and centering. |
