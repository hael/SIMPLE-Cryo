# center_ptcls

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Centre Particles.** `center_ptcls` is a workflow that centres the active particles: refine2D makes a few low-resolution class averages from a random sample, then one pass searches every particle against them over the polar shift map's disk; only the shifts and their widths are written, so later runs search the window about them.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=center_ptcls \
  projfile=<file> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nsample` | `10000` | Particles for the references. Number of randomly drawn particles the references are made from; every active particle when there are fewer. |
| `ncls` | `10` | Number of 2D clusters. Number of groups to sort the particles into prior to averaging to create 2D class averages with improved SNR. |
| `shift_sigma` | `10` Å | Polar shift map prior width. Sigma (in A) of the Gaussian prior on each particle's shift (the picking error's width): the pass searches the disk of 3 sigma. |
| `lp` | `20` Å | References low-pass limit. Low-pass limit (in A) of the references, which also sets the working box by the library's rule. |
| `lpstop` | `12` Å | Pass low-pass limit. Low-pass limit (in A) of the pass over all particles, finer than the references'. |
