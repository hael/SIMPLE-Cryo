# detect_atoms

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Detect Atoms.** `detect_atoms` is a program for identifying atoms in atomic-resolution nanoparticle maps and generating bin and connected-components map. Each atom is then fitted as a Gaussian of its own intensity and width, seen through the transfer of the reconstruction, measured on the map as a radial curve; atoms the first detection misses are recovered from the residual map as weak atoms. _ATMS.pdb holds the atoms (chain A strong, B weak; occupancy the intensity over the particle scale, B the width), _FIT.mrc the model of the map (every atom with its own intensity and width, through the transfer), _RES.mrc its residual, _atoms.csv the per-atom table, _model.txt the particle parameters and _transfer.tsv the transfer by Fourier shell. Detection is species-free: the element belongs to atoms_stats (lattice analyses) and detect_atomic_species (species call). Outputs are gathered in a numbered execution directory by default; mkdir=no writes them in the current directory.

```text
single_exec prg=detect_atoms \
  vol1=<file> \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume. Nanoparticle volume to analyse. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `min_nbrs` | `3` | Neighbours a weak atom needs. Already found atoms within 1.15 nearest-neighbour distances that a weak atom of the second residual stage needs, 0 = no requirement. |
| `mskdiam` | `0` Å | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `transfer_tab` | — | Transfer table. A known transfer (a _transfer.tsv) held instead of the one measured on the map; the unit tests hand a known transfer to the fit this way. |
