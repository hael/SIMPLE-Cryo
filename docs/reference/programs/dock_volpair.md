# dock_volpair

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Dock Two Volumes.** `dock_volpair` is a program for docking a pair of volumes.

```text
simple_exec prg=dock_volpair \
  vol1=<file> \
  vol2=<file> \
  smpd=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume. Reference volume. |
| `vol2` | Volume. Target volume. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | — | Output volume name. |
| `outfile` | `outfile.simple` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `trs` | `0` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
