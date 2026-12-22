# uniform_filter2D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Cross-Validated 2D Filter.** `uniform_filter2D` is a program for 2D uniform filter by minimizing/searching the fourier index of the CV cost function.

```text
simple_exec prg=uniform_filter2D \
  stk=<file> \
  stk2=<file> \
  smpd=<number> \
  lpstart=<number> \
  lpstop=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Odd stack. |
| `stk2` | Even stack. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `lpstart` | Starting resolution limit (in Angstroms). |
| `lpstop` | Stopping resolution limit (in Angstroms). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
