# skeletonize

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Skeletonize Density Map.** `skeletonize` writes a map in which each voxel holds the number of neighbour directions, out of 13, along which the input density is a local maximum. High counts follow ridges and filaments of density.

```text
simple_exec prg=skeletonize \
  vol1=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume to skeletonize. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | `skeleton.mrc` | Output volume name. |
| `thres` | — | Minimum density. Voxels of the input below this density get zero; by default all voxels are scored. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `smpd` | — | Sampling distance in Angstroms. By default, read from the input volume header. |
