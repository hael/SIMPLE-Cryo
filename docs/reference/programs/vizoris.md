# vizoris

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Visualize Orientation Distribution.** `vizoris` is a program for extracting projection directions from orientations for visualization in UCSF Chimera.

```text
simple_exec prg=vizoris \
  oritab=<file> \
  pgrp=<value>
```

## Required inputs

| Input | Description |
| --- | --- |
| `oritab` | Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nspace` | `2500` | Number of projection directions used. |
| `oritype` | `ptcl3D` | Oritype segment in project. One of `mic`, `stk`, `ptcl2D`, `cls2D`, `cls3D`, `ptcl3D`, `out`, `projinfo`, `jobproc`, `compenv`. |
| `tseries` | `no` | Time series analysis. Orientations originate from analysis of a time-series. `yes` or `no`. |
