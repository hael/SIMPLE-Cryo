# consolidate_particles

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Consolidate Particles.** `consolidate_particles` is a program that drops deselected particles and copies the images of the rest, byte for byte, into one stack in the execution directory; every stack row of the new project points at it.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=consolidate_particles \
  projfile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
