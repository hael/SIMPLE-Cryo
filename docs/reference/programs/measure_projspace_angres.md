# measure_projspace_angres

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Projection-Direction Angular Resolution.** `measure_projspace_angres` is a program for measuring the angular resolution of the nspace projection directions the 3D searches use for point group pgrp: the largest angle from a direction to its third-nearest neighbour, counting the symmetry copies of the other directions. With moldiam it also reports the spatial resolution this angular step supports at the rim of the particle. nspace must be even; the cost grows as nspace squared times the point-group order.

```text
simple_exec prg=measure_projspace_angres \
  nspace=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nspace` | Number of projection directions used. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `pgrp` | `c1` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `moldiam` | `140` Å | Molecular diameter(in Angstroms). |
