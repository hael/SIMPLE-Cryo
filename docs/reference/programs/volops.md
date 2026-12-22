# volops

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Edit a Volume.** `volops` is a program that provides standard single-particle image processing routines for MRC or SPIDER volumes.

```text
simple_exec prg=volops \
  vol1=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume to mask. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

### Images

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | — | Output volume name. |

### Files

| Input | Default | Description |
| --- | --- | --- |
| `outfile` | `outfile.simple` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `smpd` | `1.3` Å | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `guinier` | `no` | Guinier plot. Calculate Guinier plot. `yes` or `no`. |
| `neg` | `no` | Invert contrast. `yes` or `no`. |
| `snr` | `0` | SNR. Adds noise to the volume. |
| `mirr` | `no` | Perform mirroring. Whether to mirror and along which axis. One of `no`, `x`, `y`. |
| `e1` | `0` degrees | Rotation along Phi. Phi Euler angle. |
| `e2` | `0` degrees | Rotation along Theta. Theat Euler angle. |
| `e3` | `0` degrees | Rotation along Psi. Psi Euler angle. |
| `xsh` | `0` pixels | Translation along x-axis. Shift along X in pixels. |
| `ysh` | `0` pixels | Translation along y-axis. Shift along Y in pixels. |
| `zsh` | `0` pixels | Translation along z-axis. Shift along Z in pixels. |
| `mul` | `1` | Multiplication factor. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
| `hp` | `100` Å | High-pass limit. High-pass resolution limit. |
| `bfac` | `200` Å² | B-factor for sharpening in Angstroms^2. |

### Masking

| Input | Default | Description |
| --- | --- | --- |
| `mskdiam` | `0` Å | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
