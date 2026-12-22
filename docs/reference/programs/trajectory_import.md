# trajectory_import

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Import Particle Time Series.** `trajectory_import` is a workflow for importing time-series data.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=trajectory_import \
  stk=<file> \
  smpd=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Particle image stack. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `deftab` | `deftab.simple` | CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format with dfx, dfy and angast values. |
