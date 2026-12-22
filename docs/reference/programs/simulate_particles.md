# simulate_particles

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Simulate Particles.** `simulate_particles` is a program for simulating single-particle cryo-EM images. It is not a very sophisticated simulator, but it is nevertheless useful for testing purposes. With nstates=K it projects each particle from the volume of its state (vol1 to volK): the states come from the state field of oritab, or are drawn with the population fractions of state_pops (equal by default), in exact counts, and are written to the output orientations. Without wave_model it does no multi-slice simulation and it cannot be used for simulating molecules containing heavy atoms. It does not accept a PDB file as an input. Input is a cryo-EM map, which we usually generate from a PDB file using EMANs program pdb2mrc. The volume is projected using Fourier interpolation, 20% of the total noise is added to the images (pink noise), they are then Fourier transformed and multiplied with astigmatic CTF and B-factor. Next, the they are inverse FTed before the remaining 80% of the noise (white noise) is added. With wave_model the images are instead those of the wave model: the map, divided by the scale link of total_dose, is the potential in volts; the predicted electron counts get Poisson shot noise at the dose, then Gaussian detector noise set by snr.

For explanations and worked examples, see [simulate_particles](../simulate_particles.md).

```text
simple_exec prg=simulate_particles \
  vol1=<file> \
  smpd=<number> \
  nptcls=<number> \
  snr=<number> \
  ctf=<yes|no|flip> \
  pgrp=<value> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume to project; with nstates=K, vol1 to volK, one per state. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nptcls` | Number of particles. Number of particle images. |
| `snr` | SNR. Signal-to-noise ratio of particle images. |
| `ctf` | CTF status. Contrast Transfer Function status; flip indicates that images have been phase-flipped prior. One of `yes`, `no`, `flip`. |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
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
| `outfile` | `outfile.simple` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `deftab` | `deftab.simple` | CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format with dfx, dfy and angast values. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `even` | `no` | Generate even projections. Generate quasi-even projection directions. `yes` or `no`. |
| `sherr` | `0` pixels | Shift error half-width. Uniform rotational origin shift error half-width(in pixels). |
| `kv` | `300` kV | Acceleration voltage in kV. |
| `cs` | `2.7` mm | Spherical aberration constant(in mm). |
| `fraca` | `0.1` | Amplitude contrast fraction. Fraction of amplitude contrast used for fitting CTF. |
| `defocus` | `2` microns | Underfocus(in microns). |
| `dferr` | `1.5` microns | Underfocus error half-width. Uniform underfoucs error half-width(in microns). |
| `astigerr` | `0.5` microns | Astigmatism error. Uniform astigmatism error(in microns). |
| `wave_model` | `rytov` | Wave model of the image formation: projection exp(i sigma V) of the projected potential, first_born 1 + i sigma V, rytov exp(i sigma V) on the Ewald surface, multislice slice-by-slice propagation. One of `projection`, `first_born`, `rytov`, `multislice`. |
| `ewald` | `neg` | Ewald-sphere curvature of the wave models: neg samples the paraboloid kz = -lambda \|k\|^2/2 (specter's negative sign), pos the opposite one, no the central section. One of `neg`, `pos`, `no`. |
| `total_dose` | `0` Å | Electron dose. Total exposure in electrons per square Angstrom, with wave_model: the scale link of the map and the shot noise. |
| `nstates` | `1` | Number of states. Number of conformational/compositional states to reconstruct. |
| `state_pops` | — | State populations. Comma-separated population fractions of the states, summing to 1, every state at least one particle; refused beside an oritab that holds states. By default the states are equal in size. |
| `nframes` | `0` | # of particle frames. # of lower SNR particle frames. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `bfac` | `200` Å² | CTF B-factor. B-factor of CTF in Angstroms^2. |
| `bfacerr` | `0` Å² | B-factor error. Uniform B-factor error(in Angstroms^2). |
