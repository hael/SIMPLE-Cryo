# tseries_motion_correct

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Correct Time-series Motion.** `tseries_motion_correct` is a distributed workflow for anisotropic motion correction of time-series (movies) of nanoparticles.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=tseries_motion_correct \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `boxfile` | — | List of particle coordinates. .txt file with EMAN-convention particle coordinates. |
| `trs` | `10` pixels | Max shift per iter in pixels. Maximum half-width for bund-constrained search of movie frame shifts. |
| `nframesgrp` | `5` | # frames in time moving time window subjected to correction. |
| `bfac` | `5` Å² | B-factor applied to frames (in Angstroms^2). |
| `mcpatch` | `yes` | Patch-based motion correction. Whether to perform Patch-based motion correction. `yes` or `no`. |
| `nxpatch` | `10` | # of patches along x-axis. |
| `nypatch` | `10` | # of patches along y-axis. |
| `algorithm` | `patch` | Algorithm for motion correction. `iso` or `patch`. |
| `lpstart` | `5` Å | Initial low-pass limit. Low-pass limit to be applied in the first iterations of movie alignment (in Angstroms). |
| `lpstop` | `3` Å | Final low-pass limit. Low-pass limit to be applied in the last iterations of movie alignment (in Angstroms). |
| `wcrit` | `softmax` | Correlation to weights conversion scheme. One of `softmax`, `zscore`, `sum`, `cen`, `exp`, `inv`, `uniform`, `no`. |
