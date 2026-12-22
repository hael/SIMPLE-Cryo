# tseries_make_pickavg

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Create Time-series Picking Average.** `tseries_make_pickavg` is a program for aligning & averaging the first few frames of the time-series to accomplish SNR enhancement for particle identification.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=tseries_make_pickavg \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nframesgrp` | `100` | # contigous frames to average. Number of contigous frames to average using correlation-based weights. |
| `fromf` | `1` | Frame to start averaging from. |
| `period` | `0` | Period for repeated averaging windows. If &gt; 0, run align+denoise for a nframesgrp-sized window every period frames. |
| `trs` | `20` pixels | Max shift per iter in pixels. Maximum half-width for bund-constrained search of movie frame shifts. |
| `bfac` | `5` Å² | B-factor applied to frames (in Angstroms^2). |
| `mcpatch` | `yes` | Patch-based motion correction. Whether to perform Patch-based motion correction. `yes` or `no`. |
| `nxpatch` | `3` | # of patches along x-axis. |
| `nypatch` | `3` | # of patches along y-axis. |
| `lpstart` | `5` Å | Initial low-pass limit. Low-pass limit to be applied in the first iterations of movie alignment (in Angstroms). |
| `lpstop` | `3` Å | Final low-pass limit. Low-pass limit to be applied in the last iterations of movie alignment (in Angstroms). |
| `wcrit` | `softmax` | Correlation to weights conversion scheme. One of `softmax`, `zscore`, `sum`, `cen`, `exp`, `inv`, `uniform`, `no`. |
