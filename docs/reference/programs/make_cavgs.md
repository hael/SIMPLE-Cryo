# make_cavgs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Create Class Averages.** `make_cavgs` is a distributed workflow for generating class averages or initial random references for refine2D execution. On a workstation, nparts=0 plans CPU workers at the output box size.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=make_cavgs \
  nparts=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nthr` | `1` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `refs` | — | Output 2D references. |
| `ncls` | `500` | Number of 2D clusters. Number of groups to sort the particles into prior to averaging to create 2D class averages with improved SNR. |
| `mul` | `1` pixels | Shift multiplication factor. Origin shift multiplication factor. |
| `remap_cls` | `no` | Whether to remap 2D clusters. Whether to remap the number of 2D clusters. `yes` or `no`. |
| `nspace` | `2500` | Number of projection directions used. |
| `ncpus` | `0` | CPU threads of the run. The CPU threads the whole run may use, its master and its parts together; 0 or absent: every processor of the node. |
