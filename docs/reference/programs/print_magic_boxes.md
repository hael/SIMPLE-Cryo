# print_magic_boxes

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**List FFT-Efficient Box Sizes.** `print_magic_boxes` is a program for printing magic box sizes (fast FFT).

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=print_magic_boxes \
  smpd=<number> \
  box=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `box` | Particle box size(in pixels), even. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `moldiam` | `140` Å | Molecular diameter(in Angstroms). |
