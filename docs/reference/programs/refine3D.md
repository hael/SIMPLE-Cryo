# refine3D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Refine 3D Structure.** `refine3D` is a distributed workflow for 3D refinement based on probabilistic projection matching.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=refine3D \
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
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | `1` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

### Images

| Input | Default | Description |
| --- | --- | --- |
| `vol1` | `vol1.mrc` | Reference volume for creating polar 2D central sections for particle image matching. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `box_crop` | `0` pixels | Refinement box. Even Fourier-cropped refinement box; native project geometry remains authoritative. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `nspace` | `2500` | Number of projection directions used. |
| `mirr_proj` | `no` | Mirror reference projections. Project half the 3D reference directions and generate their paired views by mirroring. `no` or `yes`. |
| `trs` | `0` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `center` | `yes` | Center reference volume(s) by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `topk` | `3` | Poses per particle in the reconstruction. Probabilistic modes (refine=prob\|prob_neigh): the poses a particle enters each iteration's reconstruction at, its committed draw and up to topk-1 extras, the refined entries of its row of highest posterior at the particle's own temperature within the cone about the committed pose where a rotation and shift move the rim by less than the map's FSC=0.5 resolution, each with its share of that posterior (an extra below 1% is not inserted); the search and the final reconstruction use the committed pose alone; 1 is the committed pose alone, the single-draw run; gridding backend. |
| `shift_prior` | `yes` | Shift prior in the probability tables. The tables' shift refinements and seed estimates carry a Gaussian prior on the shift's distance from the seed, with the previous iteration's shift variance as its width and the particle's temperature converting it to loss units; the row holds the MAP loss, so a refinement does not wander onto a noise optimum far from its seed. `yes` or `no`. |
| `shift_sigma` | `10` Å | Polar shift map prior width. Sigma (in A) of the Gaussian prior on each particle's shift from its current origin (the picking error's width); the polar modes (refine=shc, neigh, greedy, greedy_inpl, prob, prob_neigh) centre each particle as it needs: one not yet centred in this workflow, or whose shift posterior is wider than a third of the window, locates its likely directions over the disk of 3 sigma with a coarse polar shift map under the box's mask and refines from the map's optimum, the others refine from the map over the window of trs; 0 is the window search; off under refine=cont and objfun=cc. |
| `pose_cont` | `no` | Continuous pose refinement. Follow every discrete iteration by a continuous Cartesian pose pass over the same particles; not with refine=cont. `yes` or `no`. |
| `athres_cont` | `10` degrees | Local search radius. Halfwidth of the total rotation a continuous Cartesian pose solve (refine=cont, pose_cont=yes) may move a particle from its seed, and of the cone of directions prob_neigh_mode=geom searches about it. |
| `cont_conv_rot` | `0.5` degrees | Continuous pose convergence rotation. A refine=cont particle is stable when it moved by at most this rotation since its last pose. |
| `cont_conv_shift` | `1` Å | Continuous pose convergence shift. A refine=cont particle is stable when it moved by at most this shift since its last pose. |
| `cont_conv_frac` | `0.9` | Continuous pose convergence fraction. Refine=cont converges when this fraction of every state is stable, over iterations that together sampled this fraction of the particles. |
| `maxits` | `100` | Max iterations. Maximum number of iterations. |
| `update_frac` | `1` | Fractional update per iteration. Fraction of particles to update per iteration in incremental learning scheme for accelerated convergence rate(0.1-0.5). |
| `nstates` | `1` | Number of states. Number of conformational/compositional states to reconstruct. |
| `objfun` | `euclid` | Objective function. One of `euclid`, `cc`, `prob`. |
| `refine` | `shc` | Refinement mode; cont refines stored poses continuously; diagnostic shift holds Euler angles and state, refining translations against the nearest polar direction. One of `shc`, `neigh`, `prob`, `prob_neigh`, `cont`, `shift`. |
| `cont_view` | `no` | Continuous polar view solver. Solve one view per active state on polar sections, from a seed drawn among up to topk proposals of the state or geometric neighborhood search. The coarse bank uses nspace directions (1000 when it is not given). `no` or `lm`. |
| `prob_neigh_mode` | `state` | Prob-neigh neighborhood mode: state scores the coarse representatives, geom the directions within athres_cont of the previous one; hhcnn (developer level, needs cont_view=lm) scores each particle's shortlist of directions from predict_poses. One of `state`, `geom`, `shc`, `snhc`, `hhcnn`. |
| `keep_centring` | `no` | Keep the centring state. Keep the particles' centring state (shift-prior widths) the workflow before left at the first iteration instead of restarting it; prob_neigh_mode=geom always keeps it. `yes` or `no`. |
| `continue` | `no` | Continue previous refinement. `yes` or `no`. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `30` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the reference volume(s) and centering. |
| `lp` | `20` Å | Static low-pass limit. |
| `lpstop` | `8` Å | Low-pass limit for frequency limited refinement. Low-pass limit used to limit the resolution to avoid possible overfitting. |
| `lplim_crit` | `0.143` | Low-pass limit FSC criterion. FSC criterion for determining the low-pass limit(0.143-0.5). |
| `filt_mode` | `none` | Filtering mode. One of `none`, `uniform`, `fsc`, `nonuniform`, `nonuniform_lpset`. |
| `envmsklp` | `20` Å | Density envelope low-pass limit. Low-pass limit used to generate the density envelope used for automasking. |
| `ml_reg` | `yes` | ML regularization. Regularization (ML-style) based on the signal power. `yes` or `no`. |
| `maxits_rec` | `2` | PCG maximum iterations. Maximum kernel PCG iterations; independent of refine3D outer maxits. |
| `maxits_ml` | `0` | Regularized-solve PCG iterations. Coupled PCG iterations of the ML-regularized system from the closed-form Wiener start; 0 = closed form only. |
| `mskfile` | — | Focus mask. Real-space \[0,1\] weights at the particles' box, in the reference's frame: the region whose detail drives alignment. Sets automsk=file, which needs a nonuniform filt_mode: the NU filter keeps its local cutoff inside the mask and takes its coarsest outside; the PCG support and every FSC mask stay the density envelope. |
| `combine_eo` | `no` | Whether e/o references are combined for final alignment(yes\|no)\{no\}. Whether e/o references are combined for final alignment. `yes` or `no`. |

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
| `ncpus` | `0` | CPU threads of the run. The CPU threads the whole run may use, its master and its parts together; 0 or absent: every processor of the node. |
| `ngpus` | `-1` | GPUs of the run. The GPUs the run may use; absent: every usable one; 0: none, so that mlx=yes stops and mlx=auto takes the CPU route. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
