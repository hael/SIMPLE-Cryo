# solve3D_stream

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Run streaming 3D analysis as new data arrive.** `solve3D_stream` is a distributed workflow that executes 3D analysis in streaming mode as the microscope collects the data.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=solve3D_stream \
  dir_target=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `dir_target` | Target directory. Directory where the pool2D application is running. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Controller parts. Use 0 to plan the local controller team. The jobs use nparts3D and nthr3D. |
| `nthr` | — | Controller threads. With nparts=0, omit or use 0 for the available cores. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `nstates` | `3` | Number of states of the reference volumes, at most; the states that hold class averages are kept. |
| `nparts3D` | `8` | Partitions of each 3D job. Number of partitions of each 3D job (solve2D, cls_expansion, solve3D_cavgs, reconstruct3D). |
| `nthr3D` | `8` | Threads of each 3D job. Number of OpenMP threads of each 3D job. |
| `walltime` | `172740` seconds | Walltime. Maximum execution time for job scheduling and management. |
