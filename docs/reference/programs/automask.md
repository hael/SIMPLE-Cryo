# automask

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Automatic 3D Envelope Mask.** `automask` is a program for automated envelope masking.

```text
simple_exec prg=automask \
  vol1=<file> \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `amsklp` | `8` Å | Low-pass limit for envelope mask generation in Angstroms. |
| `binwidth` | `1` pixels | Envelope binary layers width. Binary layers grown for molecular envelope in pixels. |
| `thres` | `0` | Volume threshold for envelope mask generation. |
| `edge` | `6` pixels | Envelope mask soft edge. Cosine edge size for softening molecular envelope in pixels. |
| `automsk` | `no` | Density envelope masking. Density envelope from the low-passed map (amsklp, binwidth, edge): density = Otsu, tight = tight Otsu, no = spherical mask. One of `density`, `tight`, `no`. |
