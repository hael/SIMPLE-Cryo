# center2D_nano

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Center Nanoparticle Images.** `center2D_nano` is a distributed workflow implementing a reference-free 2D alignment/clustering algorithm suitable for the first pass of cleanup after time-series tracking.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=center2D_nano \
  ncls=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `ncls` | Number of 2D clusters. Number of groups to sort the particles into prior to averaging to create 2D class averages with improved SNR. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `center` | `no` | Center class averages by their center of gravity and map shifts back to the particles. `yes` or `no`. |
| `trs` | `0` pixels | Maximum translational shift. Maximum half-width for bund-constrained search of rotational origin shifts. |
| `script` | `no` | Generate script for shared-mem exec on cluster. `yes` or `no`. |
