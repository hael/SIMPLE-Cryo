# crys_score

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Score Crystal Structure.** `crys_score` is a program that computes crystal score.

```text
single_exec prg=crys_score \
  fname=<file> \
  smpd=<number> \
  box=<number> \
  element=<value> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `fname` | PDB file list. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `box` | Particle box size(in pixels), even. |
| `element` | Atom element or crystal selector. Atom element or compound crystal selector. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
