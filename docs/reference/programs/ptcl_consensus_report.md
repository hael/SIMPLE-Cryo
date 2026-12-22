# ptcl_consensus_report

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Particle consensus report.** Register the 3D poses of a project on the same images to the consensus_reference.txt of a 3D pose or joint ptcl_consensus run. Report coverage and full rotation angles to the consensus. The project is not changed.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=ptcl_consensus_report \
  projfile=<file> \
  infile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. Project with the same ordered particle images, halves and point group as the consensus. |
| `infile` | Consensus reference. Consensus_reference.txt written by ptcl_consensus with consensus=pose or joint. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nthr` | `1` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
