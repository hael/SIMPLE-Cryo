# validate_pose_student

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Validate Pose Student.** `validate_pose_student` trains on nsample particles using a solve3D teacher, a frozen teacher, or a map reconstructed at supplied poses. It aligns unseen particles over the predicted cone and compares their committed poses with the supplied poses or the dense physical posterior. It reports pose agreement, maps and timings.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=validate_pose_student \
  nsample=<number> \
  pgrp=<value> \
  mskdiam=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nsample` | Training particles. Number of training particles. Selected 2D classes supply a balanced sample. A posed stack without classes uses a repeatable random sample. The remaining selected particles are predicted unseen. |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nstates` | `1` | Number of states. Number of conformational/compositional states to reconstruct. |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | `1` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
| `nthr_ini3D` | `0` | Number of threads for ini3D phase, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

### Images

| Input | Default | Description |
| --- | --- | --- |
| `vol1` | — | Starting template volume. Starting reference volume for particle matching. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `maxits_rec` | `2` | PCG maximum iterations. Maximum kernel PCG iterations per refinement iteration; the cold original-sampling final reconstruction uses at least 5. |
| `maxits_ml` | `0` | Regularized-solve PCG iterations. Coupled PCG iterations of the ML-regularized system from the closed-form Wiener start; 0 = closed form only. |
| `cavg_ini` | `no` | 3D initialization on class averages. `yes` or `no`. |
| `cavg_ini_ext` | `no` | External class-average 3D initialization. Use existing ptcl3D orientations and state assignments from a prior solve3D_cavgs run that searched the symmetry axis; starts at stage 4 in pgrp. `yes` or `no`. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `center` | — | Center reference volume(s) by their center of gravity and map shifts back to the particles, by default no. `yes` or `no`. |
| `mirr_proj` | `no` | Mirror reference projections. Project half the 3D reference directions and generate their paired views by mirroring. `no` or `yes`. |
| `pgrp_start` | `c1` | Initital point-group symmetry. Initial point-group symmetry(cn\|dn\|t\|o\|i). |
| `trs` | `0` pixels | Maximum translational shift. Translation-search half-width in pixels replacing the planned trslim for every stage; 0 uses the automatic stage-dependent limits; particle stages 1 and 2 still do not search shifts. |
| `balance` | — | Fractional-update sampling units. Units every fractional-update sample is balanced over: none draws globally from the lowest update-count particles; class shares every sample equally over the selected 2D classes, so rare views are sampled more often; cavg first shares it equally over groups of similar class averages, then over the classes inside a group. Default is class for one state with a 2D solution, none otherwise. One of `none`, `class`, `cavg`. |
| `nclust` | `20` | Number of class-average groups. Number of groups of similar class averages formed with balance=cavg, by average linkage on their aligned correlation; a group with fewer than 2.5% of the particles joins its nearest group; with no more selected classes than this, none that small, every class is its own group. Used with `balance=cavg`. |
| `nstages` | — | Last solve3D stage to run; default is 5 for nstates&gt;1 and 8 otherwise; a multi-state run writes final volumes at its last stage. |
| `topk` | `3` | Poses per particle in the reconstruction. Probabilistic modes (refine=prob\|prob_neigh): the poses a particle enters each iteration's reconstruction at, its committed draw and up to topk-1 extras, the refined entries of its row of highest posterior at the particle's own temperature within the cone about the committed pose where a rotation and shift move the rim by less than the map's FSC=0.5 resolution, each with its share of that posterior (an extra below 1% is not inserted); the search and the final reconstruction use the committed pose alone; 1 is the committed pose alone, the single-draw run; gridding backend. |
| `shift_prior` | `yes` | Shift prior in the probability tables. The tables' shift refinements and seed estimates carry a Gaussian prior on the shift's distance from the seed, with the previous iteration's shift variance as its width and the particle's temperature converting it to loss units; the row holds the MAP loss, so a refinement does not wander onto a noise optimum far from its seed. `yes` or `no`. |
| `shift_sigma` | `10` Å | Polar shift map prior width. Sigma (in A) of the Gaussian prior on each particle's shift from its current origin (the picking error's width); in every stage with shifts the probability tables centre each particle as it needs: one not yet centred in this workflow, or whose shift posterior is wider than a third of the stage's window, locates its likely directions over the disk of 3 sigma with a coarse polar shift map under the box's mask and refines from the map's optimum, the others refine from the map over the window; 0 is the window search in every stage. |
| `state` | `1` | Continuation state label. State label to select from an existing multi-state solve3D project and continue as a single-state stage-5 search. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `20` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the reference volume(s) and centering. |
| `lpstart` | — | Starting low-pass limit, default mskdiam/8 within 10-30 A, never finer than the last limit; the ladder is linear in A. |
| `lpstop` | `8` Å | Final low-pass limit; a value coarser than the size rule sets the last stage, any value caps the limits FSC=0.5 sets. |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
| `force_lp_range` | `no` | Force low-pass range. Use lpstart/lpstop directly for solve3D low-pass stages instead of the size-derived limits. `yes` or `no`. |
| `filt_mode` | — | Filtering mode, by default nonuniform; nonuniform_lpset promotes the NU frontier into an explicit merged-reference LP-set matching run. One of `none`, `nonuniform`, `nonuniform_lpset`. |
| `gold_std_stage` | `0` | Stage gold-standard refinement starts at. First stage with half-specific references (0: stage 6); single-state particles only. The matching band becomes adaptive; use lpstop for an explicit ceiling. A stage beyond nstages defers the switch past this run. |
| `nu_stage` | — | Stage NU filtering starts at. Solve3D stage that switches on NU filtering (0: the built-in default); 5 is the earliest that works, tested on PfCRT and streptavidin. |
| `lpstart_ini3D` | `20` Å | Starting low-pass limit ini3D. |
| `lpstop_ini3D` | `8` Å | Final low-pass limit ini3D. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `infile` | — | Frozen training rows. Pose student model header of a previous run on the same teacher and sample. Its adjacent rows supply the training targets. |
| `projfile_ref` | — | Project with known poses. Ptcl3D angles and shifts for the same particle rows. Supplies the unseen reference and, unless dir_refine supplies the teacher, the training reconstruction poses. |
| `dir_refine` | — | Frozen teacher. Teacher directory of an earlier validation with its training_set.simple and map. A supplied projfile_ref takes precedence over a cached pose_reference.txt for the unseen particles. |
| `overlap` | `0.9` | Convergence overlap target. Required overlap of particle assignments for solve3D stage convergence. |
| `student_arch` | `volume` | Pose student architecture. Encoder and direction templates used by the pose student. One of `hhcnn`, `radial`, `volume`. |
| `student_k` | `0` | Shortlist length. Number of ranked mirror pairs to align per particle (0 uses the adaptive cone). |
| `student_width` | `0` | Fixed channel width. Width to use for a paired architecture comparison (0 selects by held-out recovery). |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
