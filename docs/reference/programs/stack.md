# stack

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Combine Images into a Stack.** `stack` is a program for stacking individual images (list) or multiple stacks into one.

```text
simple_exec prg=stack \
  filetab=<file> \
  smpd=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `filetab` | Stacks list. List of stacks of images to stack into one. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outstk` | — | Output stack name. Output images stack name. |
| `clip` | `0` pixels | Clipped box size. Target box size for clipping in pixels. |
