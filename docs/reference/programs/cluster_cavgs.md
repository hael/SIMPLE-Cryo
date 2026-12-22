# cluster_cavgs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Cluster Class Averages.** `cluster_cavgs` is a program for analyzing class averages with affinity propagation.

```text
simple_exec prg=cluster_cavgs \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `stk` | — | Particle image stack. |
| `ncls` | `500` | Number of clusters. |
| `prune` | `no` | Automated particles pruning. Whether to prune deselected particles. `yes` or `no`. |
| `trs` | `10` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `clust_crit` | `hybrid` | Clustering criterion. One of `sig`, `sig_clust`, `cc`, `res`, `hybrid`. |
| `skip_rejection` | `no` | Skip class-average rejection and leave project selections unchanged. `yes` or `no`. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `lp` | `6` Å | Low-pass limit. Low-pass resolution limit. |
