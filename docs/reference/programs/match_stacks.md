# match_stacks

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Match Image Stacks.** `match_stacks` is a program for analyzing class averages with k-medoids.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=match_stacks \
  stk=<file> \
  stk2=<file> \
  hp=<number> \
  lp=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Particle image stack. |
| `stk2` | Second Particle image stack. Particle image stack. |
| `hp` | High-pass limit. High-pass resolution limit. |
| `lp` | Low-pass limit. Low-pass resolution limit. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `trs` | `10` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `clust_crit` | `cc` | Clustering criterion. One of `sig`, `sig_clust`, `cc`, `res`, `hybrid`. |
