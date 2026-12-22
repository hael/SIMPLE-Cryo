# select_clusters

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Select Particle Clusters.** `select_clusters` is a program for selecting clusters from a project.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=select_clusters
```

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `select_flag` | `cluster` | flag to use for selection. `cluster` or `class`. |
| `prune` | `yes` | Automated particles pruning. Whether to prune deselected particles. `yes` or `no`. |
| `clustinds` | — | Comma separated cluster indices. |
| `clustind` | `0` | Cluster index. |
