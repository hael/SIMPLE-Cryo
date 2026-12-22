# scale

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Rescale Stacks and Volumes.** `scale` is a program for re-scaling, clipping and padding MRC and SPIDER stacks and volumes.

```text
simple_exec prg=scale \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

**Input data.** Supply one image stack, volume, stack list, or project input. Give exactly 1 of `stk`, `vol1`, `filetab`, `projfile`.

| Input | Description |
| --- | --- |
| `stk` | Particle image stack. |
| `vol1` | Input volume to re-scale. |
| `projfile` | Project file. SIMPLE projectfile. |
| `filetab` | Stacks list. List of stacks of images to rescale. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | — | Output volume name. |
| `outstk` | — | Output stack name. Output images stack name. |
| `smpd_target` | `0.5` Å | Target sampling distance. Distance between neighbouring pixels in Angstroms. |
| `newbox` | `0` pixels | Scaled box size. Target for scaled box size in pixels. |
| `scale` | `1` | Scaling ratio. Target box ratio for scaling(0-1+). |
| `clip` | `0` pixels | Clipped box size. Target box size for clipping in pixels. |
| `fromp` | `1` | First stack index. First project stack index to scale. |
| `top` | `1` | Last stack index. Last project stack index to scale. |
