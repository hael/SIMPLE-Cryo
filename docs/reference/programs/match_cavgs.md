# match_cavgs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Match Class Averages.** `match_cavgs` is a program for analyzing class averages with k-medoids.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=match_cavgs \
  projfile=<file> \
  projfile_ref=<file> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
| `projfile_ref` | Reference project file. SIMPLE projectfile. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `trs` | `10` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `prune` | `no` | Automated particles pruning. Whether to prune deselected particles. `yes` or `no`. |
| `clust_crit` | `hybrid` | Clustering criterion. One of `sig`, `sig_clust`, `cc`, `res`, `hybrid`. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `lp` | `6` Å | Low-pass limit. Low-pass resolution limit. |
