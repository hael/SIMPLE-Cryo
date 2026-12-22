# make_oris

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Create Orientation Files.** `make_oris` is a program for making SIMPLE orientation files. Random Euler angles and random origin shifts are generated. If ndiscrete is set to an integer number &gt; 0, the orientations produced are randomly sampled from the set of ndiscrete quasi-even projection directions, and the in-plane parameters are assigned randomly. If even is set to yes, then all nptcls orientations are assigned quasi-even projection directions and random in-plane parameters. If nstates is set to some integer number &gt; 0, then states are assigned randomly.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=make_oris \
  nptcls=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nptcls` | Number of per-particle orientations to produce. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `outfile` | `outfile.simple` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `ncls` | `500` | Number of random class labels to produce. |
| `nstates` | `1` | Number of random state labels to produce. |
| `pgrp` | `c1` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `sherr` | `0` pixels | Shift error half-width. Uniform rotational origin shift error half-width(in pixels). |
| `angerr` | `0` degrees | Rotation angle error half-width. Uniform rotation angle shift error half-width(in degrees). |
| `even` | `no` | Generate even projections. Generate quasi-even projection directions. `yes` or `no`. |
| `ndiscrete` | `0` | Number of discrete projection directions to sample from. |
| `oritype` | `ptcl3D` | Oritype segment in project. One of `mic`, `stk`, `ptcl2D`, `cls2D`, `cls3D`, `ptcl3D`, `out`, `projinfo`, `jobproc`, `compenv`. |
