# extract

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Extract Particle Images.** `extract` is a program for extracting particle images from integrated movies.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=extract \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `box` | `0` pixels | Particle box size(in pixels), even. |
| `pcontrast` | `black` | Input particle contrast. `black` or `white`. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `dir_box` | — | Box files directory. Directory to read the box files from. |
| `outside` | `no` | Extract outside stage boundaries. Extract boxes outside the micrograph boundaries. `yes` or `no`. |
| `backgr_subtr` | `no` | Perform micrograph background subtraction(new picker only). Perform micrograph background subtraction before picking/extraction. `yes` or `no`. |
| `wfloat16` | `no` | Write float16 particle stacks. Write particle stacks as MRC mode 12 IEEE binary16 data. `yes` or `no`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mov_sampling` | `micrograph` | Sampling of particles from the movies. With extractfrommov=yes: particles at the sampling of the micrograph or at the native one of the movie, in a box of the same extent. `micrograph` or `native`. |
