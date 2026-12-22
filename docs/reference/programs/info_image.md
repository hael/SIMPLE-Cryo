# info_image

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Inspect Image Metadata.** `info_image` is a program for printing header information in MRC and SPIDER stacks and volumes.

```text
simple_exec prg=info_image \
  fname=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `fname` | Name of image file. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `stats` | `no` | Output statistics. `yes` or `no`. |
| `vis` | `no` | Visualize image with gnuplot. `yes` or `no`. |
