# volcluster

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Cluster Docked Volumes.** `volcluster` is a program for affinity-propagation clustering of pre-docked volumes.

```text
simple_exec prg=volcluster \
  filetab=<file> \
  smpd=<number> \
  lp=<number> \
  mskdiam=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `filetab` | Volumes list. List of docked volumes to cluster. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `lp` | Low-pass limit. Low-pass resolution limit. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outfile` | `volcluster.txt` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `ncls` | `500` | Number of 2D clusters. Number of groups to sort the particles into prior to averaging to create 2D class averages with improved SNR. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `nthr` | `1` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
