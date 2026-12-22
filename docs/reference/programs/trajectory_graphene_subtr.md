# trajectory_graphene_subtr

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Remove Graphene Signal.** Removes graphene Fourier peaks in time-series.

```text
single_exec prg=trajectory_graphene_subtr \
  stk=<file> \
  stk2=<file> \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Tracked NP image stack. Xxx.mrc file with NP time-trajectory. |
| `stk2` | background power spectra stack, one per image of the trajectory. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outstk` | — | Output stack name. Output images stack name. |
