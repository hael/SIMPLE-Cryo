# solve2D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Solve 2D Class Averages.** `solve2D` is a distributed workflow, the 2D equivalent of solve3D, that couples ab initio 2D classification with initial 2D refinement of the class averages.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=solve2D \
  ncls=<number> \
  mskdiam=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `ncls` | Number of 2D clusters. Number of groups to sort the particles into prior to averaging to create 2D class averages with improved SNR. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nsample` | `200000` | Number of particles to sample each iteration; every active particle when there are fewer. |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | `1` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

### Search

| Input | Default | Description |
| --- | --- | --- |
| `center` | `yes` | Center class averages by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `autoscale` | `yes` | Automatic down-scaling of images for accelerated computation. `yes` or `no`. |
| `refine` | `prob_neigh` | Refinement mode of the stages from the third on (the first two always use snhc_smpl): prob_neigh scores a sparse probabilistic table and assigns the last stage from a dense one; prob uses the dense table in every stage; snhc_smpl is prob_neigh with the last stage sparse too. One of `prob_neigh`, `prob`, `snhc_smpl`. |
| `cls_init` | `rand` | Scheme for initial class generation. Initiate 2D analysis from raw images\|random classes\|noise images\|previous 2D clustering in the project (solve2D only). One of `ptcl`, `randcls`, `rand`, `prev`. |
| `sigma2_anneal` | `yes` | Anneal bootstrap noise for matching. Start from white noise at the smoothed bootstrap's largest variance in the matching band, then reach the seven-shell quadratic Savitzky-Golay bootstrap in log variance in equal steps over solve2D stages 1-3. The last two stages release it to measured noise (0 to 0.5, then 0.5 to 1 measured weight). Standalone refine2D ramps from white noise to measured noise (-1 to 1) over its iteration budget. Reconstruction retains measured spectra. Requires Euclidean scoring and a fresh bootstrap or its saved companion. `yes` or `no`. |
| `shift_sigma` | `10` Å | Polar shift map prior width. Sigma (in A) of the Gaussian prior on each particle's shift from its current origin (the picking error's width); from stage 2 on the probability tables centre each particle as it needs: one not yet centred in this workflow, or whose shift posterior is wider than a third of the stage's window, locates its likely classes over the disk of 3 sigma with a coarse polar shift map under the box's mask and refines from the map's optimum, the others refine from the map over the window; mskdiam=0 takes the mask diameter of the later stages from stage 2's class averages; 0 is the window search in every stage. |
| `nstages` | `6` | Number of stages. Number of solve2D stages, at most 6 (5 with eo_stage=no): the low-pass limits from lpstart to lpstop are spread over the stages before the last, and the last uses class FRCs when lp is unset. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `gold_std_stage` | `0` | Stage gold-standard refinement starts at. First stage with half-specific references (0: stage 2); the scheduled frequency limits are retained. A stage beyond nstages defers the switch past this run. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `ml_reg` | `yes` | ML regularization. Regularization (ML-style) based on the signal power. `yes` or `no`. |
| `cenlp` | — | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the class averages and centering; by default the mask diameter / 6, kept within 20-30 A and at least twice the cropped pixel size. |
| `lpstart` | — | Initial low-pass limit. Low-pass limit of the first solve2D stage; by default the mask diameter / 12, kept within 15-20 A and at least twice the cropped pixel size. |
| `lpstop` | — | Final low-pass limit. Low-pass limit the stages march to, reached before the optional final FRC stage; by default the mask diameter / 22, kept within 6-8 A and at least twice the cropped pixel size. |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `stats` | `no` | Write class-average statistics during solve2D. `yes` or `no`. |
| `extr_lim` | `15` | Extreme-particle iteration limit. Iteration limit used to identify and exclude extreme particles during solve2D. |
| `nits_per_stage` | `5` | Iterations per stage. Number of solve2D iterations added at each frequency-marching stage. |
| `eo_stage` | `yes` | Add final FRC stage. Add the final solve2D stage driven by class FRCs when lp is unset. `yes` or `no`. |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
