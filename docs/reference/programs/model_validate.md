# model_validate

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Validate an Atomic Model.** `model_validate` is a program to validate the PDB atomic model given a 3D experimental density map in MRC.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=model_validate \
  vol1=<file> \
  pdbfile=<file> \
  smpd=<number> \
  smpd_target=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Experimental volume. |
| `pdbfile` | PDB input coordinates file. Input coordinates file in PDB format. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `smpd_target` | Target sampling distance. Distance between neighbouring pixels in Angstroms. |
