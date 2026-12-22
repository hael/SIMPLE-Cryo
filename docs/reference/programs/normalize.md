# normalize

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Normalize Images or Volumes.** `normalize` is a program for normalization of MRC or SPIDER stacks and volumes.

```text
simple_exec prg=normalize \
  smpd=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

**Input data.** Supply either a volume or an image stack. Give exactly 1 of `stk`, `vol1`.

| Input | Description |
| --- | --- |
| `stk` | Stack to normalize. Stack of images to normalize. |
| `vol1` | Volume to normalize. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `norm` | `no` | Normalize. Statistical normalization: avg=zero, var=1. `yes` or `no`. |
| `noise_norm` | `no` | Noise normalize. Statistical normalization based on background. `yes` or `no`. |
