# refine3D_nano

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Refine Nanoparticle Structure.** `refine3D_nano` is a distributed workflow for 3D refinement of metallic nanoparticles based on probabilistic projection matching.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=refine3D_nano \
  pgrp=<value> \
  mskdiam=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Number of parts. Use 0 to plan local workers automatically or a positive count to fix the number of parts. |
| `nthr` | — | Threads per part. Omit or use 0 to divide available cores evenly among local workers. Give a positive count per part on a cluster. |

## Advanced options

### Images

| Input | Default | Description |
| --- | --- | --- |
| `vol1` | — | FCC reference volume. FCC lattice reference volume for creating polar 2D central sections for nanoparticle image matching. |
| `vol_odd` | — | Odd volume. |
| `vol_even` | — | Even volume. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `nspace` | `2500` | Number of projection directions used. |
| `trs` | `5` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `center` | `yes` | Center reference volume(s) by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `maxits` | `30` | Max iterations. Maximum number of iterations. |
| `update_frac` | `1` | Fractional update per iteration. Fraction of particles to update per iteration in incremental learning scheme for accelerated convergence rate(0.1-0.5). |
| `refine` | `neigh` | Refinement mode; cont refines the stored poses continuously. One of `shc`, `neigh`, `prob`, `prob_neigh`, `cont`. |
| `continue` | `no` | Continue previous refinement. `yes` or `no`. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `hp` | `3` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `5` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the reference volume(s) and centering. |
| `lp` | `1` Å | Static low-pass limit. |
| `lpstop` | `0.5` Å | Low-pass limit for frequency limited refinement. Low-pass limit used to limit the resolution during refinement. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
