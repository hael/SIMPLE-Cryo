# pdb2mrc

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Create Density Map from PDB.** `pdb2mrc` is a program to simulate a 3D density map in MRC format using a PDB format coordinates file.

```text
simple_exec prg=pdb2mrc \
  pdbfile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `pdbfile` | PDB input coordinates file. Input coordinates file in PDB format. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | — | Output volume name. |
| `pdbout` | `pdbout.pdb` | Output PDB volume-centered molecule. Output coordinates file in PDB format for the volume-centered molecule. |
| `smpd` | `1.3` Å | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `vol_dim` | `0` | Simulated volume dimensions. Dimensions of the simulated volume in voxels. |
| `center_pdb` | `no` | Whether to move the PDB atomic center to the center of the box. `yes` or `no`. |
