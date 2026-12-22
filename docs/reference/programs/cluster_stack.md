# cluster_stack

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Cluster an Image Stack.** `cluster_stack` is a program for analyzing class averages with k-medoids.

```text
simple_exec prg=cluster_stack \
  stk=<file> \
  lp=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Particle image stack. |
| `lp` | Low-pass limit. Low-pass resolution limit. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `ncls` | `500` | Number of clusters. |
| `trs` | `10` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `clust_crit` | `hybrid` | Clustering criterion. One of `sig`, `sig_clust`, `cc`, `res`, `hybrid`. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
