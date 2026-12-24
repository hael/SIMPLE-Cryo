# flex_pca

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Covariance Heterogeneity States.** `flex_pca` fits a sigma-whitened low-rank 3D covariance factor directly from fixed-pose particles, performs MAP latent inference, and reconstructs combined/even/odd kernel states without a diffusion graph.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=flex_pca
```

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `vol1` | — | Consensus mean volume. Fixed mean subtracted from every particle; when omitted, the project consensus map (out segment, state 1) at native sampling is used. |
| `mode` | `single` | One fit or the state tree (default single). Single runs one flex_pca fit; tree splits the particles recursively: at every node flex_pca, refine3D of its states and a split by occupied state, the root fit focused by a variance mask from its whole-map states. `single` or `tree`. |
| `neigs` | `0` | Covariance components (default 10). Number of fitted low-rank covariance factors; capped at 48. Over-ranking dilutes cross-half reproducibility (cnga1: 9 of 10 reproducible at 10, 3 of 32 at 32; TRPM4 kept 10 of 10 at 10 and 2 of 20 at 20) and the fit cost grows as the square of the rank. |
| `npreimages` | `4` | Max state volumes (default 4). Upper bound on the number of delivered states; states left without particles are dropped, so the delivered count can be lower. |
| `rec_states` | `yes` | Reconstruct the state volumes (default yes). No delivers the latent embedding, the state labels and the tables in seconds, without reconstructing any map -- the maps are the dominant cost of a run. `yes` or `no`. |
| `lp` | — | Variance resolution limit (default 16 A). Resolution to which the variability is resolved. It sets the working sampling to lp/2.5 and the working box from it (magic-box autoscale, never finer than the data, floor 64). With an explicit box_crop, lp instead defaults to 2.5\*smpd_crop. |
| `min_state_frac` | `0` | Minimum state population fraction (default 0 = off). Population floor: every delivered state must hold at least this fraction of the embedded particles. Under-populated clusters are dropped, the targets re-placed on the retained particles with the count raised by the deficit until npreimages states qualify, and the dropped or unassigned particles receive a random label among the delivered states, which are then reconstructed from their hard labels. |
| `mskdiam` | `0` Å | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | — | Threads per fit or worker. Omit or use 0 to divide the available cores among local workers. Specify a positive count per worker for distributed cluster jobs and scripts. |

## Advanced options

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `infile` | — | Cached embedding to resume from. Path to a flex_pca_embedding.bin written by an earlier run. Skips the covariance basis fit and the per-particle embedding (~77% of the runtime) and re-enters at the state-weighting stage, so a different npreimages/min_neff/state_axis can be tried without refitting. The cache is tied to the particle selection it was built from. |
| `box_crop` | `0` pixels | Working box size (override; default from lp). Even box used for covariance fitting and the latent embedding. Normally derived from lp (sampling lp/2.5) through the magic-box autoscale (never finer than the data, floor 64); set it only to pin a box for tests. |
| `oritype` | `ptcl3D` | Particle orientation segment. Fixed to ptcl3D. |
| `umap` | `yes` | UMAP plot of the final embedding. Write flex_pca_umap.txt: 2-D UMAP coordinates of a bounded subsample of the final all-N latent embedding, for plotting. Serial and not part of state placement. `yes` or `no`. |
| `maxdepth` | `0` | Deepest tree level split further (default 0 = no cap). Mode=tree: nodes below this depth are leaves without a fit; the root is depth 1. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `n_probe_iters` | `4` | Half-set EM iterations (default 4). EM iterations refining the covariance basis. Two fits on disjoint particle halves each run this many iterations; after their merge, one joint EM iteration over all particles follows, which this count does not include. More iterations raise the likelihood but lowered cross-half reproducibility on low-SNR data. At least 2, as the half-set merge needs. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `rec_states_box` | `0` | Box of the delivered state maps (default 0 = particle box). Box the final state maps are reconstructed at; 0 keeps the particle box. |
| `state_axis` | `0` | Latent axis the states are clustered along (default 0 = all components). With 0 the states are the clusters of the deconvolution mixture over all retained components. A positive value clusters the particles along that single component with a Gaussian mixture of npreimages components, whose responsibilities are the state weights. |
| `nkern` | `0` | Latent components entering the state stage (default 0 = all). Decouples the state stage from neigs. neigs sets how many eigenvolumes are estimated; nkern sets how many of them define "nearby" for target placement and the state weights. Components past the first few are usually dominated by fitting noise, and each one still contributes to the latent distance, so leaving them in lets noise directions decide which particles pool at a target and drives every state map toward the consensus. Rank components by observed spread over posterior variance and keep those above ~1.5. |
| `column_separation` | `2` | Minimum grid separation between columns (default 2). Selected frequencies closer than this are suppressed; also decorrelates the column noise. |
| `maxits_rec` | `2` | PCG maximum iterations. Iterations of each PCG basis solve from zero (every M-step and the merge's joint solve). |
| `rtol` | — | PCG relative residual tolerance. Stop at this true L2 relative residual (a diminishing-returns stop on the update applies too); &lt;=0, the default, runs exactly maxits_rec iterations. |
| `mskfile` | — | PCG support-constraint mask volume. Real-space \[0,1\] mask volume at the project box installed as the hard support of every PCG solve (state maps and basis); spherical mskdiam support when absent; with mode=tree it also multiplies the variance mask of every node. |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Fit partitions. Omit or use 1 for shared memory. Use 0 to plan local workers for a fresh single fit, or give a fixed number of parts above 1. |
| `ncunits` | `0` | Concurrent parts. Limit the number of fixed parts running together. Leave out with nparts=0. |
| `ncpus` | `0` | CPU threads of the run. The CPU threads the whole run may use, its master and its parts together; 0 or absent: every processor of the node. |
| `ngpus` | `-1` | GPUs of the run. The GPUs the run may use; absent: every usable one; 0: none, so that mlx=yes stops and mlx=auto takes the CPU route. |
| `mlx` | `no` | GPU acceleration of a fresh single fit. Use no for CPU, auto for eligible GPU stages, or yes to require the E-step, insertion and solve on GPU. Distributed GPU fits require local workers. State maps are reconstructed on CPU. One of `no`, `yes`, `auto`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `smpd_target` | — | Working sampling distance (expert alias of lp; default lp/2.5). Sampling distance of the covariance lattice in Angstroms. Ignored when lp is given; the default is lp/2.5 = 6.4 A. |
