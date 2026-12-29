# reconstruct3D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Reconstruct a 3D Map.** `reconstruct3D` is a distributed workflow for reconstructing volumes from MRC and SPIDER stacks, given input orientations and state assignments. The algorithm is based on direct Fourier inversion with a Kaiser-Bessel (KB) interpolation kernel.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=reconstruct3D \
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
| `nthr` | — | Threads per process. Omit or use 0 for the OpenMP team in one process or to divide cores evenly among local workers. Give a positive count per worker on a cluster. |

## Advanced options

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `box_crop` | `0` pixels | Reconstruction box. Even Fourier-cropped reconstruction box; native project geometry remains authoritative. |
| `m_estimator` | `no` | Particle weighting. Flex weighs every member of a state by its weight in the project's state weight set (written by flex_pca; a particle is a member of the states that carry 95% of its squared weights); no reconstructs from the hard state labels. `no` or `flex`. |
| `state` | — | State to reconstruct. Reconstruct only this state: with m_estimator=flex from its members, otherwise from the particles labelled with it. By default every state is reconstructed. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `trs` | `0` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `filt_mode` | `none` | Matching reference filtering. Generate NU matching references. One of `none`, `nonuniform`, `nonuniform_lpset`. |
| `envmsklp` | `20` Å | Density envelope low-pass limit. Low-pass limit used to generate the density envelope used for automasking. |
| `postprocess` | `yes` | Postprocess final map. Postprocess reconstructed volumes using the generated FSC curves. `yes` or `no`. |
| `maxits_rec` | `2` | PCG maximum iterations. Maximum kernel PCG iterations. |
| `maxits_ml` | `0` | Regularized-solve PCG iterations. Coupled PCG iterations of the ML-regularized system from the closed-form Wiener start; 0 = closed form only. |
| `atm_prior` | `no` | PCG atomicity prior. Atomicity prior: after the prior-free base solve, each half is solved again with the map outside the span of the atom kernels of pdbfile penalized; the base pair stays the FSC authority. `yes` or `no`. |
| `pdbfile` | — | Atom model. Atom positions of the atomicity prior in PDB format, in the map frame (A = 0-based voxel times smpd). Used with `atm_prior=yes`. |
| `lambda_atm` | `0` | Atomicity prior strength. Strength relative to the data precision per voxel; 0 = the moment estimate of the base pair. Used with `atm_prior=yes`. |
| `bfac_data` | `0` | Atomicity prior kernel B. B (A^2) added to the narrowest Gaussian kernel; fitted on the base map when not given. Used with `atm_prior=yes`. |
| `maxits_atm` | `30` | Atomicity prior PCG iterations. Cap of the PCG iterations of the atomicity-prior solve. Used with `atm_prior=yes`. |
| `rtol_atm` | `0` | Atomicity prior PCG tolerance. Stop the atomicity-prior solve at this true L2 relative residual; &lt;=0 runs exactly maxits_atm. Used with `atm_prior=yes`. |
| `rtol` | `0` | PCG relative residual tolerance. Stop at this true L2 relative residual; use &lt;=0 for exactly maxits_rec iterations. |

### Masking

| Input | Default | Description |
| --- | --- | --- |
| `automsk` | `no` | Refinement envelope mode. Density, nu and file use PCG density support. NU filtering tapers the cutoff with the density envelope (density), the evidence envelope (nu) or the focus mask (file, set by mskfile). no uses spherical support. One of `density`, `nu`, `file`, `no`. |
| `amsklp` | `8` Å | NU evidence smoothing limit. Smoothing scale for the NU evidence envelope in Angstroms. |
| `nu_msk_sig` | `3` | NU envelope mask threshold. Evidence threshold in MADs above the solvent null; higher gives a tighter mask. |
| `envfsc` | `no` | Mask-corrected iteration FSC. Correct each refinement iteration's FSC in the automsk mask by phase randomization and use that curve; requires automsk=density or nu. `yes` or `no`. |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Reconstruction parts. Omit or use 1 to run in one process. Use 0 to plan local workers from the available cores and memory, or give a fixed count above 1. |
| `ncpus` | `0` | CPU threads of the run. The CPU threads the whole run may use, its master and its parts together; 0 or absent: every processor of the node. |
| `ngpus` | `-1` | GPUs of the run. The GPUs the run may use; absent: every usable one; 0: none, so that mlx=yes stops and mlx=auto takes the CPU route. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
