# binarize

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Binarize Images or Volumes.** `binarize` is a program for binarizing volumes and image stacks.

```text
simple_exec prg=binarize \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

**Input data.** Supply either a volume or an image stack. Give exactly 1 of `vol1`, `stk`.

| Input | Description |
| --- | --- |
| `vol1` | Volume to binarize. |
| `stk` | Stack to binarize. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `fill_holes` | `no` | Fill holes. `yes` or `no`. |
| `ndev` | `2.5` | Binarization threshold in # sigmas. |
| `winsz` | `1.5` pixels | Half-window size(in pixels). |
