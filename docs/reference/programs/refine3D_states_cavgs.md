# refine3D_states_cavgs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Class-Average State Refinement.** `refine3D_states_cavgs` sorts the sub-class averages of cls_expansion into conformational states: flex PCA initializes the states on the even and odd class averages, the refine3D_states frequency march refines them with PCG reconstruction, and the states are handed back to the particles.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=refine3D_states_cavgs \
  pgrp=<value> \
  mskdiam=<number> \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nstates` | `1` | Number of states. Number of conformational/compositional states to reconstruct. |
| `pose_policy` | `global` | Pose-search policy. Local uses the current geometric neighborhood; global permits full probabilistic matching. `local` or `global`. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `maxits` | `100` | Max iterations. Maximum number of iterations. |
| `mirr_proj` | `no` | Mirror reference projections. Project half the 3D reference directions and generate their paired views by mirroring. `no` or `yes`. |
| `min_state_frac` | `0.1` | Minimum flex state population fraction. For class averages without multi-state labels, initialized by flex PCA (nstates&gt;=3), every initial state must hold at least this fraction of the class-average rows. |
| `lpstart` | `10` Å | Starting low-pass limit of the frequency march, also the covariance band of the flex PCA initialization. |
| `lpstop` | `6` Å | Final low-pass limit of the frequency march. |
| `ml_reg` | `yes` | ML regularization. Regularization (ML-style) based on the signal power. `yes` or `no`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `overlap` | `0.99` | State-overlap convergence target. Required overlap of state assignments for convergence during frequency marching. |
