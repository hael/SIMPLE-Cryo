# atoms_stats

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Analyze Radial Symmetry.** `atoms_stats` is a program that generates statistics at different radii and across the whole nano map.

```text
single_exec prg=atoms_stats \
  vol1=<file> \
  vol2=<file> \
  pdbfile=<file> \
  smpd=<number> \
  element=<value> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Raw volume of grey valued pixel intensities. |
| `vol2` | Connected components volume produced by detect atoms. |
| `pdbfile` | PDB. Input coords file in PDB format. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `element` | Atom element name: Au, Pt etc. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `vol3` | — | Volume. Nanoparticle volume to use for lattice fitting. |
| `pdbfile2` | — | PDB. Subset coords for stats calc. |
