# trajectory_make_projavgs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Average Initial Trajectory Frames.** `trajectory_make_projavgs` is a program for aligning & averaging the first few frames of the time-series to accomplish SNR enhancement for particle identification.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=trajectory_make_projavgs \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `nspace` | `300` | Number of projection directions used. |
| `athres` | `10` degrees | Angular threshold (degrees). |
