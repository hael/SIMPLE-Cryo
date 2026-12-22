# reimport_particles

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Re-Import Particles.** `reimport_particles` is a program for replacing the project particle stack while preserving particle/class metadata.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=reimport_particles \
  stk=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Denoised particle stack to replace the project stack. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `ctf` | `no` | CTF status. Contrast Transfer Function status; flip indicates that images have been phase-flipped prior. One of `yes`, `no`, `flip`. |
