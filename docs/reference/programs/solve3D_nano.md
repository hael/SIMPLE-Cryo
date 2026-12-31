# solve3D_nano

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Solve Nanoparticle Map.** `solve3D_nano` is a wrapper around solve3D that applies nanoparticle-oriented defaults while allowing overrides.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=solve3D_nano \
  mskdiam=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Number of parts. Use 0 to plan local workers automatically or a positive count to fix the number of parts. |
| `nthr` | — | Threads per part. Omit or use 0 to divide available cores evenly among local workers. Give a positive count per part on a cluster. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nsample` | `5000` | Number of particles to sample each iteration. |
| `hp` | `5` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `5` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the reference volume(s) and centering. |
| `lpstart` | `3` Å | Starting low-pass limit. |
| `lpstop` | `1` Å | Final low-pass limit. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
