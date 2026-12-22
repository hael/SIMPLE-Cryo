# volanalyze

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Analyze a Volume Ensemble.** `volanalyze` is a program for statistical analysis an ensemble of ab initio volumes.

```text
simple_exec prg=volanalyze \
  filetab=<file> \
  smpd=<number> \
  hp=<number> \
  lp=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `filetab` | Volumes list. List of volumes to analyze. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `hp` | High-pass limit. High-pass resolution limit. |
| `lp` | Low-pass limit. Low-pass resolution limit. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `ref_ind` | `0` | Reference volume index. Index of volume in voltab to use as reference. |
