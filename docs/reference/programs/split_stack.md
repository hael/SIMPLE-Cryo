# split_stack

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Split a Project Stack.** `split_stack` is a program for splitting a stack into nparts substacks.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=split_stack \
  nparts=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nparts` | Number of parts balanced splitting of the stack. # parts. |
