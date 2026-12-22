# fractionate_model

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Fractionate Model.** Re-extract non-dose-weighted particle fractions using saved motion, then generate class averages from ptcl2D metadata or reconstruct each interval from ptcl3D poses, with NU-filtered maps and raw FSC diagnostics.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=fractionate_model \
  mskdiam=<number> \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `oritype` | `ptcl3D` | Oritype segment in project. `ptcl2D` or `ptcl3D`. |
| `pgrp` | `c1` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `box` | `0` pixels | Particle box size(in pixels), even. |
| `pcontrast` | `black` | Input particle contrast. `black` or `white`. |
| `fromf` | `1` | Starting frame. Starting movie frame for particle re-extraction. |
| `tof` | `0` | Final frame. Final movie frame for particle re-extraction(0=all). |
| `stepf` | `3` | Incremental frame step size. Frames per output stack; the final block ends at tof and overlaps if needed. |
