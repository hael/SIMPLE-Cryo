# stackops

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Edit an Image Stack.** `stackops` is a program that provides standard single-particle image processing routines for MRC or SPIDER stacks. To extract a particular state, give oritab and set state. To apply noise, give the desired signal-to-noise ratio via snr. To calculate the autocorrelation function, set acf=yes. To extract a contiguous subset of images from the stack, set fromp and top. To extract a number of particle images at random, set nran to the desired number. With avg=yes the global average of the stack is calculated. If nframesgrp is set to some integer number &gt;1, averages with chunk sizes of nframesgrp are produced, which may be useful for analysis of dose-fractionated image series. neg inverts the contrast of the images.

```text
simple_exec prg=stackops \
  stk=<file> \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Particle image stack. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

### Images

| Input | Default | Description |
| --- | --- | --- |
| `outstk` | — | Output stack name. Output images stack name. |

### Files

| Input | Default | Description |
| --- | --- | --- |
| `oritab` | `oritab.simple` | Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `outfile` | `outfile.txt` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `mirr` | `no` | Perform mirroring. Whether to mirror and along which axis. One of `no`, `x`, `y`. |
| `nran` | `0` | Number of random samples. Number of entries to randomly sample. |
| `state` | `1` | State index. Index of state to extract. |
| `class` | `1` | Class index. Index of class to extract. |
| `neg` | `no` | Invert contrast. `yes` or `no`. |
| `acf` | `no` | Autocorrelation, A \* conjg(A). Generate autocorrelation function: A \* conjg(A). `yes` or `no`. |
| `avg` | `no` | Average stack. Generate global stack average. `yes` or `no`. |
| `nframesgrp` | `0` | Number of stack entries to group & average. |
| `vis` | `no` | Visualize stack images with gnuplot. `yes` or `no`. |
| `snr` | `0` | Apply noise to give SNR. Apply noise to give this signal-to-noise ratio of output. |
| `fromp` | `1` | From particle index. Start index for stack copy. |
| `top` | `1` | To particle index. Stop index for stack copy. |
| `stats` | `no` | Provide statistics about images in stack. `yes` or `no`. |
| `roavg` | `no` | Rotationally average images in stack. `yes` or `no`. |
| `angstep` | `5` degrees | Angular stepsize for rotational averaging(in degrees). |
| `makemovie` | `no` | Whether to make a movie. Generates images and script to make a movie with FFmpeg. `yes` or `no`. |
| `winsz` | `1.5` pixels | Window size for local sdev estimation(in pixels). |
