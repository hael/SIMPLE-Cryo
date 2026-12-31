# refine3D_states_cavgs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Class-Average State Refinement.** `refine3D_states_cavgs` sorts the sub-class averages of cls_expansion into conformational states: flex PCA initializes the states on the even and odd class averages, the refine3D_states frequency march refines them with PCG reconstruction, and the states are handed back to the particles.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=refine3D_states_cavgs \
  pgrp=<value> \
  mskdiam=<number> \
  nparts=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nparts` | Number of parts. Use 0 to plan local workers automatically or a positive count to fix the number of parts. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nstates` | `1` | Number of states. Number of conformational/compositional states to reconstruct. |
| `pose_policy` | `global` | Pose-search policy. Local uses the current geometric neighborhood; global permits full probabilistic matching. `local` or `global`. |
| `nthr` | — | Threads per part. Omit or use 0 to divide available cores evenly among local workers. Give a positive count per part on a cluster. |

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
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
