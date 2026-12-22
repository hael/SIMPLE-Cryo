# sample_classes

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Sample Particles by Class.** `sample_classes` is a program for probabilistic sampling of particles based on class statistics.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=sample_classes \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nptcls_per_part` | `0` | Number of ptcls per part to select when balancing. # ptcls per part after balancing. |
| `greedy_sampling` | `yes` | Greedy balanced selection. `yes` or `no`. |
| `nparts` | `1` | Number of partitions in balancing. # balanced parts. |
| `nsample` | `0` | Number of particles to sample each iteration. |
| `frac_best` | `1` | Fraction of best particles to sample from(0-1). |
| `frac_worst` | `1` | Fraction of worst particles to sample from(0-1). |
| `prune` | `no` | Automated particles pruning. Whether to prune deselected particles. `yes` or `no`. |
