# maskops

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**3D Mask Operations.** `maskops` is a developer program for automated 3D envelope masking.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=maskops \
  vol1=<file> \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `amsklp` | `20` Å | Low-pass limit for envelope mask generation in Angstroms. |
| `binwidth` | `1` pixels | Envelope binary layers width. Binary layers grown for molecular envelope in pixels. |
| `thres` | `0` | Volume threshold for envelope mask generation. |
| `edge` | `6` pixels | Envelope mask soft edge. Cosine edge size for softening molecular envelope in pixels. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `fill_holes` | `no` | Fill enclosed holes. Fill background not connected to the box boundary (26-neighbour connectivity) before dilation. `yes` or `no`. |
