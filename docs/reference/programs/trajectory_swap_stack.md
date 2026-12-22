# trajectory_swap_stack

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Swap a Trajectory Stack.** `trajectory_swap_stack` is a program for substituting stack into an existing project.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=trajectory_swap_stack \
  stk=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Particle image stack. |
