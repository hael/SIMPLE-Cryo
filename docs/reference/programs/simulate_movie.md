# simulate_movie

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Simulate a Movie.** `simulate_movie` is a program for crude simulation of a DDD movie. Input is a set of projection images to place. Movie frames are then generated related by randomly shifting the base image and applying noise.

For explanations and worked examples, see [simulate_movie](../simulate_movie.md).

```text
simple_exec prg=simulate_movie \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `stk` | — | Particle image stack. |
| `snr` | `0` | SNR. Signal-to-noise ratio of movie frame. |
| `kv` | `300` kV | Acceleration voltage in kV. |
| `cs` | `2.7` mm | Spherical aberration constant(in mm). |
| `fraca` | `0.1` | Amplitude contrast fraction. Fraction of amplitude contrast used for fitting CTF. |
| `ctf` | `yes` | CTF status. Contrast Transfer Function status; flip indicates that images have been phase-flipped prior. One of `yes`, `no`, `flip`. |
| `defocus` | `2` microns | Underfocus(in microns). |
| `trs` | `3` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `nframes` | `30` | Number of frames. Number of movie frames. |
| `xdim` | `0` pixels | x-dimension. Number of pixels in x-direction. |
| `ydim` | `0` pixels | y-dimension. Number of pixels in y-direction. |
| `bfac` | `200` Å² | CTF B-factor. B-factor of CTF in Angstroms^2. |
