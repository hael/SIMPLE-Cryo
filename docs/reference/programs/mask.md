# mask

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Mask Images or Volumes.** `mask` is a program for masking of 2D images and volumes. If you want to mask your images with a spherical mask with a soft falloff, set mskdiam to the diameter in A.

```text
simple_exec prg=mask \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

**Input data.** Supply either a volume or an image stack. Give exactly 1 of `stk`, `vol1`.

| Input | Description |
| --- | --- |
| `stk` | Particle image stack. |
| `vol1` | Volume to mask. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `oritab` | `oritab.simple` | Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `outfile` | `outfile.simple` | Output Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `center` | `yes` | Center input volume by its center of gravity. `yes` or `no`. |
| `lp_backgr` | `20` Å | Background low-pass resolution. Low-pass resolution for solvent blurring. |
| `mskdiam` | `0` Å | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `width` | `10` pixels | Falloff of inner mask. Number of cosine edge pixels of inner mask in pixels. |
| `edge` | `6` pixels | Envelope mask soft edge. Cosine edge size for softening molecular envelope in pixels. |
| `taper_edges` | `no` | Taper edges. Whether to taper the edges of image/volume. `yes` or `no`. |
| `pdbfile` | — | PDB for 3D envelope masking. PDB file used to determine the mask. |
