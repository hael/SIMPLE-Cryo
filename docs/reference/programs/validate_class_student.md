# validate_class_student

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Validate Class Student.** `validate_class_student` is a developer workflow that draws a random sample of nsample active particles, runs solve2D on it, trains the class student on its class averages, centres every particle with center_ptcls, predicts the classes of the unseen particles, compares them with one dense pass against the teacher's class averages, and reports the agreement statistics and the timings of the phases.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=validate_class_student \
  projfile=<file> \
  nsample=<number> \
  ncls=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
| `nsample` | Training particles. Size of the random sample of active particles the solve2D teacher runs on; the rest are predicted unseen. |
| `ncls` | Number of 2D clusters. Number of groups to sort the particles into prior to averaging to create 2D class averages with improved SNR. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
