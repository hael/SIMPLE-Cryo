# print_project_field

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Print a Project Field.** `print_project_field` is a program for printing an orientation field in the project data structure (segment in \*.simple project file).

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=print_project_field \
  oritype=<value>
```

## Required inputs

| Input | Description |
| --- | --- |
| `oritype` | Oritype segment in project. One of `mic`, `stk`, `ptcl2D`, `cls2D`, `cls3D`, `ptcl3D`, `out`, `projinfo`, `jobproc`, `compenv`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `json` | `no` | output in JSON format. `yes` or `no`. |
| `boxes` | `no` | output coordinates in JSON format. `yes` or `no`. |
| `sort` | — | sort oris on key. |
| `plot_key` | — | plot plot_key on , sort on x. |
