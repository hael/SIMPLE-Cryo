# prune_project

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Prune Deselected Data.** `prune_project` is a program for discarding deselected data (particles,stacks) from a project.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=prune_project \
  nparts=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `state` | `1` | State index. Index of state to extract. |
