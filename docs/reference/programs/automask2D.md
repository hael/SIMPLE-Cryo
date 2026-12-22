# automask2D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Automatic 2D Envelope Mask.** `automask2D` is a program for automated envelope masking in 2D.

```text
simple_exec prg=automask2D \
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
| `amsklp` | `20` Å | Low-pass limit for envelope mask generation in Angstroms. |
| `winsz` | `5` pixels | Window size for median filter(in pixels). |
| `ngrow` | `3` pixels | # layers to grow. Binary layers grown for molecular envelope in pixels. |
| `edge` | `6` pixels | Envelope mask soft edge. Cosine edge size for softening molecular envelope in pixels. |
