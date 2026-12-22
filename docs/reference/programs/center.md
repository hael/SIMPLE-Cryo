# center

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Center a Volume.** `center` is a program for centering a volume and mapping the shift parameters back to the particle images.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=center \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `vol1` | — | Volume to center. |
| `stk` | — | Particle image stack. |
| `oritab` | `oritab.simple` | Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `outfile` | `outfile.simple` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `cenlp` | `20` Å | Centering low-pass limit. Limit for low-pass filter used in binarisation prior to determination of the center of gravity of the reference volume(s) and centering. |
