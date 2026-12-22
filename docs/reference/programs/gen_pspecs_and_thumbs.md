# gen_pspecs_and_thumbs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Power Spectra and Thumbnails.** `gen_pspecs_and_thumbs` is a distributed workflow for generating power spectra and thumbnails for imported integrated movies.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=gen_pspecs_and_thumbs \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `pspecsz` | `512` pixels | Size of power spectrum in pixels. |
