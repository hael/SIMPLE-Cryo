# refine2D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Refine 2D Class Averages.** `refine2D` is a distributed workflow for 2D alignment and clustering of particle images into class averages, the 2D counterpart of refine3D and the program solve2D runs its stages with.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=refine2D \
  projfile=<file> \
  mskdiam=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | `1` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

### Search

| Input | Default | Description |
| --- | --- | --- |
| `ncls` | `500` | Number of 2D clusters. Number of groups to sort the particles into prior to averaging to create 2D class averages with improved SNR. |
| `refine` | `snhc_smpl` | Refinement mode: snhc_smpl and snhc search stochastically, prob assigns from the dense probabilistic table, prob_neigh from a sparse one. One of `snhc_smpl`, `snhc`, `prob`, `prob_neigh`. |
| `shift_prior` | `yes` | Shift prior in the probability tables. The 2D tables' shift refinements and seed estimates carry a Gaussian prior on the shift's distance from the seed, with the previous iteration's shift variance as its width and the particle's temperature converting it to loss units; the row holds the MAP loss. `yes` or `no`. |
| `shift_sigma` | `10` Å | Polar shift map prior width. Sigma (in A) of the Gaussian prior on each particle's shift from its current origin (the picking error's width); the probability tables and the classic modes centre each particle as it needs: one not yet centred in this workflow, or whose shift posterior is wider than a third of the window, locates its likely classes over the disk of 3 sigma with a coarse polar shift map under the box's mask and refines from the map's optimum, the others refine from the map over the window of trs; 0 is the window search; off under objfun=cc. |
| `maxits` | `30` | Max iterations. Maximum number of iterations. |
| `sigma2_anneal` | `no` | Anneal bootstrap noise for matching. Start from white noise at the smoothed bootstrap's largest variance in the matching band, then reach the seven-shell quadratic Savitzky-Golay bootstrap in log variance in equal steps over solve2D stages 1-3. The last two stages release it to measured noise (0 to 0.5, then 0.5 to 1 measured weight). Standalone refine2D ramps from white noise to measured noise (-1 to 1) over its iteration budget. Reconstruction retains measured spectra. Requires Euclidean scoring and a fresh bootstrap or its saved companion. `yes` or `no`. |
| `startit` | `1` | First iteration. Index of first iteration when starting from a previous run. |
| `update_frac` | `1` | Fractional update per iteration. Fraction of particles to update per iteration in incremental learning scheme for accelerated convergence rate(0.1-0.5). |
| `trs` | `0` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `objfun` | `euclid` | Objective function. One of `euclid`, `cc`, `prob`. |
| `cls_init` | `ptcl` | Scheme for initial class generation. Initiate 2D analysis from raw images\|random classes\|noise images\|previous 2D clustering in the project (solve2D only). One of `ptcl`, `randcls`, `rand`, `prev`. |
| `center` | `yes` | Center class averages by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `autoscale` | `yes` | Automatic down-scaling of images for accelerated computation. `yes` or `no`. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
| `ml_reg` | `yes` | ML regularization. Regularization (ML-style) based on the signal power. `yes` or `no`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
