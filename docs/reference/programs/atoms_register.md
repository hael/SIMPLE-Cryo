# atoms_register

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Register Nanoparticle Maps.** `atoms_register` is a program that registers two nanoparticles given the maps and the atom position maps.

```text
single_exec prg=atoms_register \
  fname=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `fname` | PDB file list. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
