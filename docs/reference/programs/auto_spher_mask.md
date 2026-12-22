# auto_spher_mask

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Automatic Spherical Mask.** `auto_spher_mask` is a program for automated spherical masking.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=auto_spher_mask \
  vol1=<file> \
  smpd=<number> \
  amsklp=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Odd volume. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `amsklp` | Low-pass limit for envelope mask generation in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
