# validate_cavgs_vs_model

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Validate Class Averages Against a Model.** `validate_cavgs_vs_model` is a program to validate the class averages against model projections using cross-correlation.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=validate_cavgs_vs_model \
  vol1=<file> \
  smpd=<number> \
  pgrp=<value> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume. Input volume. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `pgrp` | Point-group symmetry of particle(cn\|dn\|t\|o\|i). |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `script` | `no` | Generate script for shared-mem exec on cluster. `yes` or `no`. |
