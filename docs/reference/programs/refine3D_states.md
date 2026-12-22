# refine3D_states

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Conformational State Refinement.** `refine3D_states` refines conformational states from existing particle poses. Input without state labels is split into states by flex PCA; the pose policy searches a local neighborhood or permits global matching.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=refine3D_states \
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

### Search

| Input | Default | Description |
| --- | --- | --- |
| `maxits` | `100` | Max iterations. Maximum number of iterations. |
| `mirr_proj` | `no` | Mirror reference projections. Project half the 3D reference directions and generate their paired views by mirroring. `no` or `yes`. |
| `sigma2_anneal` | `yes` | Anneal smoothed noise for matching. Score against the starting noise spectra, log-smoothed, over the frequency march and reach model-based noise over its last three iterations. Reconstruction retains measured spectra. `yes` or `no`. |
| `min_state_frac` | — | Minimum flex state population fraction. For state=0/1 input, initialized by flex PCA (nstates&gt;=3), every initial state must hold at least this fraction of the particles; under-populated flex clusters are dropped and their particles randomized over the delivered states. By default 0.1. |
| `nspace` | `2500` | Continuous view bank size. Directions per state when cont_view is active. |
| `cont_view` | `lm` | Continuous polar view solver. Solve one view per active state on polar sections, from a seed drawn among up to topk proposals of the state or geometric neighborhood search. The coarse bank uses nspace directions (1000 when it is not given). `no` or `lm`. |
| `center` | `no` | Center reference volume(s) by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `continue` | `no` | Continue previous refinement. `yes` or `no`. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `filt_mode` | `nonuniform_lpset` | Filtering mode. One of `fsc`, `nonuniform_lpset`, `none`. |
| `lpstart` | `10` Å | Starting low-pass limit for the common frequency schedule across states. |
| `lpstop` | `6` Å | Final low-pass limit for the common frequency schedule across states. |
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
| `nsample` | `0` | Particle sample target. Particles sampled per iteration; set 0 to derive the automatic target from the number of states. |
| `local_ang_bound` | `-1` degrees | Local projection-angle bound. Advanced override for the automatically derived local projection-direction neighborhood in degrees. |
| `local_shift_bound` | `-1` pixels | Local shift bound. Advanced override for the automatically derived local translational half-width in pixels. |
| `overlap` | `0.99` | State-overlap convergence target. Required overlap of state assignments for convergence during frequency marching. |
