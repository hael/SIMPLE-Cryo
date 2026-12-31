# trajectory_reconstruct3D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Time-Windowed 3D Reconstruction.** Time windowed 3D reconstruction from oriented particles.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=trajectory_reconstruct3D \
  pgrp=<value> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `stepsz` | `500` | Time window size (# frames)\{500\}. Time window size (# frames) for windowed 3D rec. |
| `fromp` | `1` | From particle index. Start index for 3D reconstruction. |
| `top` | `1` | To particle index. Stop index for 3D reconstruction. |
| `nchunks` | `0` | Number of temporal chunks. Fixed number of contiguous chunks; overrides the stepsz-derived count when positive. |
| `maxits` | `100` | Max iterations. Maximum number of iterations. |
| `trs` | `5` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
