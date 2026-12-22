# solve3D_nano

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Solve Nanoparticle Map.** `solve3D_nano` is a wrapper around solve3D that applies nanoparticle-oriented defaults while allowing overrides.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=solve3D_nano \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nsample` | `5000` | Number of particles to sample each iteration. |
| `hp` | `5` Å | High-pass limit. High-pass resolution limit. |
| `cenlp` | `5` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the reference volume(s) and centering. |
| `lpstart` | `3` Å | Starting low-pass limit. |
| `lpstop` | `1` Å | Final low-pass limit. |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
