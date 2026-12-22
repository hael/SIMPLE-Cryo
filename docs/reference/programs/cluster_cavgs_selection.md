# cluster_cavgs_selection

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Cluster Selected Class Averages.** `cluster_cavgs_selection` is a program for analyzing selected class averages with affinity propagation.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=cluster_cavgs_selection \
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
| `trs` | `10` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `clust_crit` | `hybrid` | Clustering criterion. One of `sig`, `sig_clust`, `cc`, `res`, `hybrid`. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `lp` | `6` Å | Low-pass limit. Low-pass resolution limit. |
