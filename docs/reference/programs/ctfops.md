# ctfops

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Apply a CTF to an Image Stack.** `ctfops` is a program for applying CTF to stacked images.

```text
simple_exec prg=ctfops \
  smpd=<number> \
  ctf=<yes|no|flip> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `ctf` | CTF status. Contrast Transfer Function status; flip indicates that images have been phase-flipped prior. One of `yes`, `no`, `flip`. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `stk` | — | Particle image stack. |
| `outstk` | — | Output stack name. Output images stack name. |
| `oritab` | `oritab.simple` | Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `deftab` | `deftab.simple` | CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format with dfx, dfy and angast values. |
| `neg` | `no` | Invert contrast. `yes` or `no`. |
| `bfac` | `200` Å² | CTF B-factor. B-factor of CTF in Angstroms^2. |
