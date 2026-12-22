# tsegmaps_core_finder

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Time-Segment Map Core Finder.** `tsegmaps_core_finder` is a program that analyses docked time-series density maps.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
single_exec prg=tsegmaps_core_finder \
  filetab=<file> \
  smpd=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `filetab` | Volumes list. List of volumes to analyze. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
