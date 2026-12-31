# autorefine3D_nano

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Automated Nanoparticle Refinement.** `autorefine3D_nano` automatically refines metallic nanoparticles by projection matching and atom detection. Each subsequent refinement stage uses the detected model's _FIT.mrc, including the reconstruction transfer and background.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=autorefine3D_nano \
  vol1=<file> \
  smpd=<number> \
  pgrp=<value> \
  lp=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | FCC reference volume. FCC lattice reference volume for creating polar 2D central sections for nanoparticle image matching. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `lp` | Initial low-pass limit. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

### Search

| Input | Default | Description |
| --- | --- | --- |
| `nspace` | `2500` | Number of projection directions used. |
| `trs` | `0` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `center` | `yes` | Center reference volume(s) by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `maxits` | `5` | Max iterations. Maximum number of iterations. |
| `nrestarts` | `1` | Number of restarts. Number of program restarts to execute. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `20` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the reference volume(s) and centering. |
| `atm_prior` | `no` | Detected-atom reconstruction loop. Run the first stage without a model, detect atoms, then use each detected model as the atomicity prior of the next PCG reconstruction; atom detection and FSC continue to use the prior-free base half maps. `yes` or `no`. |
| `lambda_atm` | `0` | Atomicity prior strength. Strength relative to the data precision per voxel; 0 = the moment estimate of the base pair. Used with `atm_prior=yes`. |
| `maxits_atm` | `30` | Atomicity prior PCG iterations. Cap of the PCG iterations of each atomicity-prior solve. Used with `atm_prior=yes`. |
| `rtol_atm` | `0` | Atomicity prior PCG tolerance. Stop each atomicity-prior solve at this true L2 relative residual; &lt;=0 runs exactly maxits_atm. Used with `atm_prior=yes`. |

### Masking

| Input | Default | Description |
| --- | --- | --- |
| `mskdiam_detect` | `0` Å | Detect-atoms mask diameter. Optional mask diameter in Angstroms passed only to detect_atoms. |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `script` | `no` | Generate script for shared-mem exec on cluster. `yes` or `no`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `overlap` | `0.98` | Convergence overlap target. Required overlap of particle assignments for nanoparticle-refinement convergence. |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
