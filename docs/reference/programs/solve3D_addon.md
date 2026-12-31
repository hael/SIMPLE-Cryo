# solve3D_addon

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Extend Solve 3D Map.** `solve3D_addon` is a distributed workflow that searches the particles a superset project adds against a frozen solve3D solution whose particles contribute unsearched; when the run completes, its project replaces the superset project file.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=solve3D_addon \
  projfile=<file> \
  projfile_frozen=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Superset project. SIMPLE project file whose particles are a superset of the frozen set in projfile_frozen; the particles it adds are searched and, when the run completes, it is replaced by the run's project. |
| `projfile_frozen` | Frozen solution project. Project of a completed solve3D run (its run directory copy) whose particles are frozen. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nsample` | `0` | Number of particles to sample each iteration. |
| `nparts` | `1` | Number of parts. Use 0 to plan local workers automatically or a positive count to fix the number of parts. |
| `nthr` | — | Threads per part. Omit or use 0 to divide available cores evenly among local workers. Give a positive count per part on a cluster. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `addon_diag` | `no` | Cohort-only diagnostic map. Also reconstruct the searched particles alone, without the frozen term, into addon_diag/. `yes` or `no`. |
| `nsample_auto` | — | Automatic particle sample. Set the searched particles per iteration from the stage and their number (see solve3D); default is the frozen run's value; nsample, when given, overrides it. `yes` or `no`. |
| `mirr_proj` | `no` | Mirror reference projections. Project half the 3D reference directions and generate their paired views by mirroring. `no` or `yes`. |
| `overlap` | — | Convergence overlap target. Required overlap of the searched particles' assignments for early stopping when the last stage is stage 3, by default 0.95. |
| `balance` | — | Fractional-update sampling units. Units every fractional-update sample of the searched particles is balanced over (see solve3D); default is the frozen run's value; none needs no 2D solution in the superset project, class and cavg need its 2D classes. One of `none`, `class`, `cavg`. |
| `nclust` | — | Number of class-average groups. Number of groups of similar class averages formed with balance=cavg; default is the frozen run's value. Used with `balance=cavg`. |
| `mskdiam` | — | Mask diameter in A of the searched particles and the union maps; default is the frozen run's value (the frozen accumulators are mask-free, so it may differ from the frozen run's). |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
