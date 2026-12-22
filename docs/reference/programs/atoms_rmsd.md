# atoms_rmsd

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Analyze Atomic Trajectories.** `atoms_rmsd` is a program that analyzes atomic time-series coordinates.

```text
single_exec prg=atoms_rmsd \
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

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `frac_diam` | `0.5` | Fraction of atomic diameter used for thresholding. |
