# refine3D_auto

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Automated 3D Refinement.** `refine3D_auto` is an automated workflow for single-state 3D refinement based on probabilistic projection matching.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=refine3D_auto \
  pgrp=<value> \
  mskdiam=<number> \
  nparts=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `refine` | `prob_neigh` | Pose refinement. Prob_neigh refines a polar seed with continuous LM. cont continues stored poses in Cartesian coordinates. `prob_neigh` or `cont`. |
| `prob_neigh_mode` | — | Polar view seed. State seeds LM from the image posterior on a bank of 1000 directions by default. geom continues from stored poses and seeds LM from nearby directions. `state` or `geom`. Used with `refine=prob_neigh`. |
| `nthr` | `1` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

### Images

| Input | Default | Description |
| --- | --- | --- |
| `vol1` | — | Starting template volume. Starting reference volume for particle matching. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `box_crop` | `0` pixels | Refinement box. Even Fourier-cropped box for refinement and startup reconstruction. The final map uses the native box. |
| `state` | — | State to refine. By default every state is refined. With state, refine this state alone, on a copy of the project that holds it as its only state; the project itself is not written. With m_estimator=flex the copy holds the state's members (a particle is a member of the states that carry 95% of its squared weights), otherwise the particles labelled with it. Without state, a project with several states to refine is refined state by state in this way (a state sweep) and the results are merged into a copy of the project in the run's directory. |
| `m_estimator` | `no` | Particle weighting. Flex aligns the members of the refined state and weighs each by its frozen weight in the project's state weight set (written by flex_pca) in every reconstruction, one state at a time: give state, or none for a state sweep; with nstates (3 or more) on a single-state project flex_pca makes the weight set first. no reconstructs from the hard state labels. `no` or `flex`. |
| `nstates` | `1` | Flex states to initialize. With m_estimator=flex and no state, flex_pca first divides a single-state project into at most this many states (at least 3) with soft weights, which a state sweep then refines. Leave it out to refine the weight set of an earlier flex_pca run. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `maxits` | `100` | Max iterations. Maximum number of iterations. |
| `sigma2_anneal` | `yes` | Anneal smoothed noise for matching. Score against the starting noise spectra, log-smoothed, and reach model-based noise by minits (3 unless given; maxits when maxits is given). Reconstruction retains measured spectra. `yes` or `no`. |
| `athres_cont` | `10` degrees | Local search radius. Halfwidth of the total rotation a local Cartesian pose solve may move a particle from its seed, and of the cone of directions the polar local search covers about it. |
| `continue` | `no` | Continue previous refinement. `yes` or `no`. |
| `mirr_proj` | `no` | Mirror reference projections. Project half the 3D reference directions and generate their paired views by mirroring. `no` or `yes`. Used with `refine=prob_neigh`. |
| `ref_pose_init` | `none` | External-reference pose initialization. When vol1 has independent provenance, run one fixed-reference CC pose-initialization pass at 15 Angstroms before Euclidean refinement. `cc` or `none`. Used with `prob_neigh_mode=state`. |
| `trs` | — | Maximum translational shift. Maximum translation search half-width in pixels. Leave blank to derive it from the working sampling. |
| `cont_prior` | `none` | Continuous local refinement prior. Regularize shift or pose updates around each particle seed. One of `none`, `shift`, `pose`. Used with `refine=cont`. |
| `cont_prior_shift_sigma` | `0` | Fixed shift prior standard deviation. Per-axis standard deviation in A; zero estimates the width from all active stored shift increments. Used with `refine=cont`. |
| `cont_prior_rot_sigma` | `0` degrees | Rotation prior standard deviation. Fixed per-axis standard deviation in degrees; required for cont_prior=pose. Used with `refine=cont`. |
| `cont_conv_rot` | `0.5` degrees | Continuous pose convergence rotation. A continuous pose (refine=cont) is stable when it moved by at most this rotation since its last pose. Used with `refine=cont`. |
| `cont_conv_shift` | `1` Å | Continuous pose convergence shift. A continuous pose (refine=cont) is stable when it moved by at most this shift since its last pose. Used with `refine=cont`. |
| `cont_conv_frac` | `0.9` | Continuous pose convergence fraction. Continuous refinement converges when this fraction of every state is stable, over iterations that together sampled this fraction of the particles. Used with `refine=cont`. |
| `center` | `no` | Center reference volume(s) by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `regpass` | — | Global registration pass. Register every active particle over 1000 directions at the startup FSC band. Native projects trust their poses and centring by default. An external vol1 enables registration in state mode. `yes` or `no`. Used with `prob_neigh_mode=state`. |
| `regpass_fsc` | `0.143` | Registration-pass FSC criterion. FSC value of the startup pair whose resolution band-limits the registration pass. Used with `prob_neigh_mode=state`. |
| `autoscale` | — | Automatic down-scaling of images for accelerated computation (local continuation defaults to no). `yes` or `no`. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `maxits_rec` | `2` | PCG maximum iterations. Maximum kernel PCG iterations during refinement; the cold original-sampling final reconstruction uses at least 5. |
| `maxits_ml` | `0` | Regularized-solve PCG iterations. Coupled PCG iterations of the ML-regularized system from the closed-form Wiener start; 0 = closed form only. |
| `envmsklp` | `20` Å | Density envelope low-pass limit. Low-pass limit used to generate the density envelope used for automasking. |
| `res_target` | `3` Å | Resolution target (in A). Resolution target in Angstroms. |
| `lpstop` | `8` Å | Matching resolution cap. Cap the matching band while keeping separate even/odd references. |
| `filt_mode` | `nonuniform` | Filtering mode. One of `none`, `nonuniform`, `nonuniform_lpset`. |
| `combine_eo` | `no` | Whether e/o references are combined for final alignment(yes\|no)\{no\}. Whether e/o references are combined for final alignment. `yes` or `no`. |

### Masking

| Input | Default | Description |
| --- | --- | --- |
| `automsk` | `nu` | Refinement envelope mode. Density, nu and file use PCG density support. NU filtering tapers the cutoff with the density envelope (density), the evidence envelope (nu) or the focus mask (file, set by mskfile). no uses spherical support. One of `density`, `nu`, `file`, `no`. |
| `mskfile` | — | Focus mask. Real-space \[0,1\] weights at the particles' box, in the reference's frame: the region whose detail drives alignment. Sets automsk=file, which needs a nonuniform filt_mode: the NU filter keeps its local cutoff inside the mask and takes its coarsest outside; the PCG support and every FSC mask stay the density envelope. |
| `amsklp` | `8` Å | NU evidence smoothing limit. Smoothing scale for the NU evidence envelope in Angstroms. |
| `nu_msk_sig` | `3` | NU envelope mask threshold. Evidence threshold in MADs above the solvent null; higher gives a tighter mask. |
| `envfsc` | `no` | Mask-corrected iteration FSC. Correct each refinement iteration's FSC in the automsk mask by phase randomization and use that curve; requires automsk=density or nu. `yes` or `no`. |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `ncpus` | `0` | CPU threads of the run. The CPU threads the whole run may use, its master and its parts together; 0 or absent: every processor of the node. |
| `ngpus` | `-1` | GPUs of the run. The GPUs the run may use; absent: every usable one; 0: none, so that mlx=yes stops and mlx=auto takes the CPU route. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `minits` | `0` | Minimum automatic iterations. Minimum number of iterations used when automatic refinement calculates its iteration budget. |
| `nsample` | `25000` | Particle samples. Number of particles sampled per refinement iteration. |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
