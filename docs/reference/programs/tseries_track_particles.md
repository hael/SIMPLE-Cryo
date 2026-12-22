# tseries_track_particles

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Track Particles.** `tseries_track_particles` is a distributed workflow for particle tracking in time-series data.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=tseries_track_particles \
  boxfile=<file> \
  fbody=<value> \
  ncunits=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `boxfile` | List of particle coordinates. .txt file with EMAN particle coordinates. |
| `fbody` | Template output tracked series. |
| `ncunits` | Concurrent particle trackers. Maximum number of independent particle tracking jobs to run at once. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `neg` | `yes` | Invert contrast. `yes` or `no`. |
| `fromf` | `1` | Frame to start tracking from. |
| `offset` | `20` pixels | Shift half-width search bound(in pixels). |
| `nframesgrp` | `50` | Number of contigous frames to average. # contigous frames to average before tracking. |
| `lp` | `2.3` Å | Low-pass limit in Angs. |
| `cenlp` | `5` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the particle and centering. |
| `filter` | `nlmean` | Alternative filter for particle tracking. One of `no`, `tv`, `nlmean`. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `tester` | `no` | Write periodic tester-mode outputs. Periodically write masked reference images and registered particle chunks for debugging. `no` or `yes`. |
