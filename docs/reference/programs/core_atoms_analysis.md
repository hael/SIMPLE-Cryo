# core_atoms_analysis

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Nanoparticle Core Atom Analysis.** `core_atoms_analysis` is a program that analysis atomic time-series coordinates.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
single_exec prg=core_atoms_analysis \
  pdbfiles=<file> \
  smpd=<number> \
  element=<value>
```

## Required inputs

| Input | Description |
| --- | --- |
| `pdbfiles` | txt. List of PDB format coords files. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `element` | Atom element name: Au, Pt etc. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `frac_diam` | `0.5` | Fraction of atomic diameter used for thresholding. |
