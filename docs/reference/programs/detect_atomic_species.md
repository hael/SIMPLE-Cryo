# detect_atomic_species

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Detect Atomic Species.** `detect_atomic_species` is a program for calling the species of the atoms of an atomic-resolution nanoparticle map from the density model of detect_atoms (its _ATMS.pdb with the _atoms.csv and _model.txt beside it): intensity classes fitted on ln I = ln S_k + beta (c - 12), one beta for every class, each atom carrying its measurement variance and the coordination spread measured within the classes; _species.csv holds every atom with its class posteriors, their standard error and the coordination spread, _species.pdb the atoms by class, _species.txt the classes, _species_radial.csv their radial profiles. element= names the species brightest first (element=Pt,Ni), its length the class count.

```text
single_exec prg=detect_atomic_species \
  vol1=<file> \
  pdbfile=<file> \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume. Nanoparticle volume detect_atoms analysed. |
| `pdbfile` | Atoms. The _ATMS.pdb of detect_atoms; its _atoms.csv and _model.txt are read from beside it. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `element` | — | Species. The species brightest first, comma-separated (e.g. Pt,Ni); their number is the class count. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `vol_even` | — | Even half map: with vol_odd, the measurement variance of the intensities and the label agreement. |
| `vol_odd` | — | Odd half map: with vol_even, the measurement variance of the intensities and the label agreement. |
| `nspecies` | `0` | Number of species (intensity classes), 0 = from the data. |
