# analysis2D_nano

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Analyze Nanoparticle Time Series.** `analysis2D_nano` is a program for 2D analysis for nanycrystal time-series.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=analysis2D_nano \
  element=<value> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `element` | Atom element or crystal selector. Atom element or compound crystal selector. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nptcls_per_cls` | — | Number of particles per cluster. Initial number of particles per cluster, by default 20. |
| `script` | `no` | Generate script for shared-mem exec on cluster. `yes` or `no`. |
