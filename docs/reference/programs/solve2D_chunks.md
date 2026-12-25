# solve2D_chunks

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Solve 2D in Particle Chunks.** `solve2D_chunks` splits a project into particle-balanced subsets and runs independent solve2D jobs.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=solve2D_chunks \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nptcls_per_cls` | `500` | Number of particles per cluster. Initial number of particles per cluster. |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nchunks` | `0` | Number of chunks. Number of particle-balanced subset projects to run with independent solve2D jobs. Omit or set to 0 to target about 100 classes per chunk. |
| `nchunks_in_parallel` | — | Number of chunks run in parallel. Maximum number of chunks executed at the same time. Each chunk uses nparts parts, so the peak load is about nchunks_in_parallel\*nparts processes. Defaults to 1 (one chunk at a time). Set to 0 to run all chunks in parallel. With mlx=yes or auto no more chunks run at once than the GPU holds, and chunks of several parts take it in turn. |
| `center` | `yes` | Center class averages by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `refine` | `prob_neigh` | Refinement mode. One of `prob_neigh`, `prob`, `snhc_smpl`. |
| `sigma2_anneal` | `yes` | Anneal bootstrap noise for matching. Start from white noise at the smoothed bootstrap's largest variance in the matching band, then reach the seven-shell quadratic Savitzky-Golay bootstrap in log variance in equal steps over solve2D stages 1-3. The last two stages release it to measured noise (0 to 0.5, then 0.5 to 1 measured weight). Standalone refine2D ramps from white noise to measured noise (-1 to 1) over its iteration budget. Reconstruction retains measured spectra. Requires Euclidean scoring and a fresh bootstrap or its saved companion. `yes` or `no`. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `gold_std_stage` | `0` | Stage gold-standard refinement starts at. First stage with half-specific references in each solve2D chunk (0: stage 2). |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
| `cenlp` | `20` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the class averages and centering. |
| `lpstop` | `8` Å | Final low-pass limit. Low-pass limit that controls the degree of downsampling in the second phase. Give estimated best final resolution. |
| `walltime` | `1740` seconds | Walltime. Maximum execution time for job scheduling and management(29mins). |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
