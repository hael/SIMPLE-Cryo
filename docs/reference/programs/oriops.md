# oriops

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Edit Orientations.** `oriops` is a program for modifying SIMPLE orientation/parameter files. If errify=yes, uniform random angular errors, and uniform origin shift errors, and uniform random defocus errors are introduced. If nstates &gt; 1 then random states are assigned. If mirr=2d, then the Euler angles in oritab are mirrored according to the relation e1=e1, e2=180+e2, e3=-e3. If mirr=3d, then the Euler angles in oritab are mirrored according to the relation R=M(M\*R), where R is the rotation matrix calculated from the Euler angle triplet and M is a 3D reflection matrix. If e1, e2, or e3 is inputted, the orientations are rotated correspondingly. If you input state, only the orientations assigned to state state are rotated. If mul is defined, the origin shifts are multiplied with mul. If zero=yes, then the shifts are zeroed.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=oriops \
  oritab=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `oritab` | Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |

## Developer options

### Files

| Input | Default | Description |
| --- | --- | --- |
| `outfile` | `outfile.simple` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `e1` | `0` degrees | Rotation along Phi. Phi Euler angle. |
| `e2` | `0` degrees | Rotation along Theta. Theat Euler angle. |
| `e3` | `0` degrees | Rotation along Psi. Psi Euler angle. |
| `nstates` | `1` | Number of random state labels to insert. |
| `pgrp` | `c1` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `ctf` | `no` | CTF status. Contrast Transfer Function status; flip indicates that images have been phase-flipped prior. One of `yes`, `no`, `flip`. |
| `angerr` | `0` degrees | Rotation angle error half-width. Uniform rotation angle shift error half-width(in degrees). |
| `sherr` | `0` pixels | Shift error half-width. Uniform rotational origin shift error half-width(in pixels). |
| `dferr` | `1` microns | Underfocus error half-width. Uniform underfoucs error half-width(in microns). |
| `zero` | `no` | Zero shifts. `yes` or `no`. |
| `ndiscrete` | `0` | Number of discrete projection directions. Number of projection directions to use for discretization of input orientations. |
| `state` | `1` | State to modify. Index of state to modify. |
| `mul` | `1` pixels | Shift multiplication factor. Origin shift multiplication factor. |
| `mirr` | `no` | Mirror orientations. One of `2d`, `3d`, `no`. |
| `symrnd` | `no` | Randomize over subgroubs of point-group. Expand orientations over entire unit sphere by permutation according to randomly selected subgroup symmetry. `yes` or `no`. |
| `oritype` | `ptcl3D` | Oritype segment in project. One of `mic`, `stk`, `ptcl2D`, `cls2D`, `cls3D`, `ptcl3D`, `out`, `projinfo`, `jobproc`, `compenv`. |
