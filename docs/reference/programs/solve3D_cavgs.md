# solve3D_cavgs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Solve 3D Map from Class Averages.** `solve3D_cavgs` is a distributed workflow for de novo map determination from class averages that couples ab initio 3D reconstruction with initial 3D refinement.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=solve3D_cavgs \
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

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nstates` | `1` | Number of states. Number of conformational/compositional states to reconstruct. |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `center` | `yes` | Center reference volume(s) by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `pgrp_start` | `c1` | Initital point-group symmetry. Initial point-group symmetry(cn\|dn\|t\|o\|i). |
| `mirr_proj` | `no` | Mirror reference projections. Project half the 3D reference directions and generate their paired views by mirroring. `no` or `yes`. |
| `reseed_states` | `no` | Reseed emptied states. Between stages, a state left (nearly) empty takes the worst-fitting class averages of the most populated state, so a state cannot collapse for good; with nstates&gt;1. `yes` or `no`. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `20` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the reference volume(s) and centering. |
| `lpstart` | `0` Å | Starting low-pass limit. |
| `lpstop` | `8` Å | Final low-pass limit. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `overlap` | `0.9` | Convergence overlap target. Required overlap of class-average assignments for solve3D stage convergence. |
