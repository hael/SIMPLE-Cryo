# classify3D_refs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Reference-guided 3D Classification.** `classify3D_refs` competitively classifies particles against a complete set of references that may have independent provenance, then reconstructs maps from the resulting hard assignments.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=classify3D_refs \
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
| `vol1` | `vol1.mrc` | Reference volume. First member of the complete vol1..volN fixed-reference set. |
| `nstates` | — | Number of states. By default the number of supplied references; at least 2, with every reference vol1..volN given. |
| `nthr` | — | Threads per part. Omit or use 0 to divide available cores evenly among local workers. Give a positive count per part on a cluster. |

## Advanced options

### Search

| Input | Default | Description |
| --- | --- | --- |
| `maxits` | `50` | Maximum iterations. Total number of frequency-marched classification iterations; must be &gt;= 1. |
| `nspace` | `1000` | Continuous view bank size. Directions per state when cont_view is active. |
| `cont_view` | `lm` | Continuous polar view solver. Solve one view per active state on polar sections, from a seed drawn among up to topk proposals of the state or geometric neighborhood search. The coarse bank uses nspace directions (1000 when it is not given). `no` or `lm`. |
| `center` | `no` | Center reference volume(s) and map shifts back to particles. `yes` or `no`. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `filt_mode` | `nonuniform_lpset` | Filtering mode. `nonuniform_lpset` or `none`. |
| `lpstart` | `10` Å | Starting low-pass limit for frequency-marched classification. |
| `lpstop` | `6` Å | Final low-pass limit for frequency-marched classification. |
| `ml_reg` | `yes` | ML regularization. Regularization (ML-style) based on the signal power. `yes` or `no`. |
| `envmsklp` | `20` Å | Density envelope low-pass limit. Low-pass limit used to generate the density envelope used for automasking. |

### Masking

| Input | Default | Description |
| --- | --- | --- |
| `automsk` | `no` | Refinement envelope mode. Density, nu and file use PCG density support. NU filtering tapers the cutoff with the density envelope (density), the evidence envelope (nu) or the focus mask (file, set by mskfile). no uses spherical support. One of `density`, `nu`, `file`, `no`. |
| `mskfile` | — | Focus mask. Real-space \[0,1\] weights at the particles' box, in the reference's frame: the region whose detail drives alignment. Sets automsk=file, which needs a nonuniform filt_mode: the NU filter keeps its local cutoff inside the mask and takes its coarsest outside; the PCG support and every FSC mask stay the density envelope. |
| `amsklp` | `8` Å | NU evidence smoothing limit. Smoothing scale for the NU evidence envelope in Angstroms. |
| `nu_msk_sig` | `3` | NU envelope mask threshold. Evidence threshold in MADs above the solvent null; higher gives a tighter mask. |
| `envfsc` | `no` | Mask-corrected iteration FSC. Correct each refinement iteration's FSC in the automsk mask by phase randomization and use that curve; requires automsk=density or nu. `yes` or `no`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `nsample` | `10000` | Particle sample target per state. Particles sampled per iteration per state. |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
