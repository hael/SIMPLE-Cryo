# simulate_scattering

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Simulate Scattering Images.** `simulate_scattering` generates detector intensities from a 3D electrostatic potential with the wave models of reconstruct3D_wave (projection, first Born, Rytov on the Ewald paraboloid) or multislice, with Kirkland's sign conventions and the defocus referred to the specimen midplane. A PDB input is converted with SIMPLE pdb2mrc. The exit wave passes the objective lens of SIMPLE's CTF before dose and detector noise are applied.

For explanations and worked examples, see [simulate_scattering](../simulate_scattering.md).

```text
simple_exec prg=simulate_scattering \
  nptcls=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nptcls` | Number of particles. Number of particle images. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

**Scattering object.** Select exactly one source for the 3D electrostatic potential. Give exactly 1 of `pdbfile`, `vol1`.

| Input | Description |
| --- | --- |
| `vol1` | Potential volume. Sampled 3D electrostatic potential in volts. |
| `pdbfile` | PDB coordinates. Atomic coordinates converted to an electrostatic potential with SIMPLE pdb2mrc. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `outstk` | `scattering_images.mrcs` | Output stack name. Output images stack name. |
| `smpd` | `1.3` Å | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `wave_model` | `multislice` | Wave model of the image formation: projection exp(i sigma V) of the projected potential, first_born 1 + i sigma V, rytov exp(i sigma V) on the Ewald surface, multislice slice-by-slice propagation. One of `projection`, `first_born`, `rytov`, `multislice`. |
| `kv` | `300` kV | Acceleration voltage in kV. |
| `defocus` | `2` microns | Underfocus. Mean underfocus in microns, referred to the specimen midplane (the box centre). |
| `total_dose` | `20` Å | Electron dose. Poisson exposure dose; zero disables shot noise. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | — | Output volume name. |
| `oritab` | `oritab.simple` | Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `outfile` | `scattering_oris.txt` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `vol_dim` | `0` | Simulated volume dimensions. Dimensions of the simulated volume in voxels. |
| `ewald` | `neg` | Ewald-sphere curvature of the wave models: neg samples the paraboloid kz = -lambda \|k\|^2/2 (specter's negative sign), pos the opposite one, no the central section. One of `neg`, `pos`, `no`. |
| `fraca` | `0.1` | Amplitude contrast fraction. Fraction of amplitude contrast used for fitting CTF. |
| `cs` | `2.7` mm | Spherical aberration constant(in mm). |
| `dferr` | `0` microns | Underfocus error half-width. Uniform underfoucs error half-width(in microns). |
| `astigerr` | `0` microns | Astigmatism error. Uniform astigmatism error in microns. |
| `noise_sdev` | `0` | Detector noise. Additive Gaussian detector-noise standard deviation after dose normalization. |
| `bfac` | `64` Å | Detector envelope B-factor. Gaussian Fourier-amplitude envelope B-factor. |
