# fsc

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Calculate FSC.** `fsc` is a program for calculating the FSC between the two input volumes.

```text
simple_exec prg=fsc \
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
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
