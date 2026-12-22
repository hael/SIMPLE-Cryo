# simulate_nanoparticle

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Simulate a Nanoparticle.** `simulate_nanoparticle` is a program for simulation of nanoparticle for lattice density.

```text
single_exec prg=simulate_nanoparticle \
  smpd=<number> \
  box=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `box` | Particle box size(in pixels), even. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | — | Output volume name. |
| `pdbfile` | — | PDB. Input coordinates file in PDB format. |
| `pdbout` | `simatms.pdb` | Output PDB. Output coordinates file for simulated atoms. |
| `element` | — | Atom element or crystal selector. Atom element or compound crystal selector. |
| `moldiam` | `140` Å | Molecular diameter(in Angstroms). |
| `pdb_bfac` | `no` | B factors from the PDB. With pdbfile, the B column broadens the element kernels as a Debye-Waller factor. `yes` or `no`. |
