# oristats

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Orientation Statistics.** `oristats` is a program for analyzing SIMPLE orientation/parameter files. If two orientation tables (oritab and oritab2) are inputted, statistics of the distances between the orientations in the two documents are provided.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=oristats \
  oritab=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `oritab` | Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `oritab2` | `oritab2.simple` | 2nd orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `pgrp` | `c1` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `nspace` | `2500` | Number of projection directions used. |
| `oritype` | `ptcl3D` | Oritype segment in project. One of `mic`, `stk`, `ptcl2D`, `cls2D`, `cls3D`, `ptcl3D`, `out`, `projinfo`, `jobproc`, `compenv`. |
| `ctfstats` | `no` | CTF statistics. Provide statistics about CTF. `yes` or `no`. |
| `classtats` | `no` | Class statistics. Provide statistics about 2D clusters. `yes` or `no`. |
| `projstats` | `no` | Projection statistics. Provide statistics about projection directions. `yes` or `no`. |
| `trsstats` | `no` | Shift statistics. Provide statistics about rotational origin shifts. `yes` or `no`. |
