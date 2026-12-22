# conv_atom_denoise

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Denoise by Atom Convolution.** `conv_atom_denoise` is a program for denoising atomic-resolution nanoparticle maps exactly as in detect_atoms.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
single_exec prg=conv_atom_denoise \
  vol1=<file> \
  smpd=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume. Nanoparticle volume to analyse. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | `denoised.mrc` | Output volume name. |
