# cif2mrc

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Create Density Map from mmCIF.** `cif2mrc` is a program to simulate a 3D density map in MRC format using a PDBx/mmCIF format coordinates file.

```text
simple_exec prg=cif2mrc \
  ciffile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `ciffile` | PDBx/mmCIF input coordinates file. Input coordinates file in PDBx/mmCIF format. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `smpd` | `1.3` Å | Sampling distance. Distance between neighbouring pixels in Angstroms. |
