# replace_project_field

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Replace a Project Field.** `replace_project_field` is a program for hard substitution of project field, for development purposes.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=replace_project_field \
  projfile=<file> \
  projfile_target=<file> \
  oritype=<value>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
| `projfile_target` | Another project file. SIMPLE projectfile. |
| `oritype` | Oritype segment in project. One of `mic`, `stk`, `ptcl2D`, `cls2D`, `cls3D`, `ptcl3D`, `out`, `projinfo`, `jobproc`, `compenv`. |
