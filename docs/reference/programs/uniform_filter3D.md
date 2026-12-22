# uniform_filter3D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Uniform 3D Filter.** `uniform_filter3D` is a program for 3D uniform filter by minimizing/searching the fourier index of the CV cost function.

```text
simple_exec prg=uniform_filter3D \
  vol1=<file> \
  vol2=<file> \
  smpd=<number> \
  lpstart=<number> \
  lpstop=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Odd volume. |
| `vol2` | Even volume. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `lpstart` | Starting resolution limit (in Angstroms). |
| `lpstop` | Stopping resolution limit (in Angstroms). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
