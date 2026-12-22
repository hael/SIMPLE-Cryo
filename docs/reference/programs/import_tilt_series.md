# import_tilt_series

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Import Tilt Series.** `import_tilt_series` is a program for importing a tilt series with per-projection angles in the SIMPLE, single-axis tilt or GENFIRE/RESIRE convention, ready for refine_tomo.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=import_tilt_series \
  stk=<file> \
  angtab=<file> \
  angconv=<simple|tilt|genfire> \
  smpd=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Tilt series. Stack of projection images, image x along the first array dimension. |
| `angtab` | Projection angles. Per-projection angles in the convention of angconv, one projection per line in stack order. |
| `angconv` | Angle convention. Convention of angtab: simple, an oritab (e1 e2 e3 x y); tilt, one single-axis tilt angle about image x per line, optionally followed by x y; genfire, phi theta psi of GENFIRE/RESIRE per line, optionally followed by x y. One of `simple`, `tilt`, `genfire`. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nspace` | `2500` | Number of projection directions used. |
