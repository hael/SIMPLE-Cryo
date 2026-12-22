# reconstruct3D_wave

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Wave-Model 3D Reconstruction.** `reconstruct3D_wave` reconstructs half maps from oriented particles with known CTF under a wave model of the image (projection, first Born or Rytov on the Ewald paraboloid of either curvature sign, or multislice), in shared memory. Per state, the flat PCG maps of the two halves are the start and their FSC sets the maximum-likelihood prior; each half is then solved by nonlinear conjugate gradients on the potential in volts, with the gain sqrt(total_dose) smpd linking it to the normalised particles. The maps are written at the scale of reconstruct3D.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

For explanations and worked examples, see [reconstruct3D_wave](../reconstruct3D_wave.md).

```text
simple_exec prg=reconstruct3D_wave \
  total_dose=<number> \
  pgrp=<value> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `total_dose` | Electron dose. Total exposure in electrons per square Angstrom; its root times the pixel size is the gain from relative intensity to the noise-normalised particles. |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `wave_model` | `rytov` | Wave model of the image formation: projection exp(i sigma V) of the projected potential, first_born 1 + i sigma V, rytov exp(i sigma V) on the Ewald surface, multislice slice-by-slice propagation. One of `projection`, `first_born`, `rytov`, `multislice`. |
| `ewald` | `neg` | Ewald-sphere curvature of the wave models: neg samples the paraboloid kz = -lambda \|k\|^2/2 (specter's negative sign), pos the opposite one, no the central section. One of `neg`, `pos`, `no`. |
| `maxits` | `4` | Wave solve iterations. Nonlinear conjugate-gradient iterations of each half, one pass over its particles each. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `box_crop` | `0` pixels | Reconstruction box. Even Fourier-cropped reconstruction box; native project geometry remains authoritative. |
| `maxits_rec` | `2` | PCG maximum iterations. Maximum kernel PCG iterations of the flat start solves. |
| `maxits_ml` | `0` | Regularized-solve PCG iterations. Coupled PCG iterations of the regularized flat start from the closed-form Wiener start; 0 = closed form only. |
| `winsz` | `1.5` | Wave operator KB window. Half-width of the Kaiser-Bessel window of the wave operator's lattice: 1.5 is the PCG backend's three taps, 3 gives seven taps and ten times smaller interpolation errors at about 1.4 times the run time. |
| `mskfile` | — | Support mask volume. Real-space \[0,1\] mask volume whose nonzero voxels are the support of the start and wave solves; the spherical mskdiam support when absent. |
