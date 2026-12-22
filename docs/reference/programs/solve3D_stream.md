# solve3D_stream

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Run streaming 3D analysis as new data arrive.** `solve3D_stream` is a distributed workflow that executes 3D analysis in streaming mode as the microscope collects the data.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_stream prg=solve3D_stream \
  dir_target=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `dir_target` | Target directory. Directory where the pool2D application is running. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `nstates` | `3` | Number of states of the reference volumes, at most; the states that hold class averages are kept. |
| `nparts3D` | `8` | Partitions of each 3D job. Number of partitions of each 3D job (solve2D, cls_expansion, solve3D_cavgs, reconstruct3D). |
| `nthr3D` | `8` | Threads of each 3D job. Number of OpenMP threads of each 3D job. |
| `walltime` | `172740` seconds | Walltime. Maximum execution time for job scheduling and management. |
