# split

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Split a Stack.** `split` is a program for splitting a stack into evenly partitioned substacks.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=split \
  stk=<file> \
  smpd=<number> \
  nparts=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Particle image stack. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
