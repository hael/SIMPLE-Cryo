# refine2D_nano

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Cluster Nanoparticle Time Series.** `refine2D_nano` is a distributed workflow implementing a reference-free 2D alignment/clustering algorithm for time-series of nanoparticle images.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=refine2D_nano \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `moldiam` | `140` Å | Molecular diameter(in Angstroms). |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `nptcls_per_cls` | — | Number of particles per cluster. Initial number of particles per cluster, by default 20. |
| `center` | `yes` | Center class averages by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `winsz` | `1.5` | Half-window size(frames). |
| `maxits` | `100` | Max iterations. Maximum number of iterations. |
| `trs` | `0` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `20` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the class averages and centering. |
| `lp` | — | Static low-pass limit, by default 1 A. |
| `lpstart` | `0` Å | Initial low-pass limit. |
| `lpstop` | `8` Å | Final low-pass limit; without effect, because lp is always set and takes its place. |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `script` | `no` | Generate script for shared-mem exec on cluster. `yes` or `no`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mlx` | `no` | GPU route through MLX. Use no for CPU, yes to require a GPU for eligible steps or auto to allow CPU fallback. GPU matching requires greedy refinement with shifts, objfun=euclid and tseries=no. One of `no`, `yes`, `auto`. |
