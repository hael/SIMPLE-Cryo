# fix_projfile

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Fix Project Stack Indices.** `fix_projfile` is a program to fix the stack indexing of a SIMPLE project written by an earlier release. It repairs stack ranges and particle stack assignments, takes a missing physical image count (nptcls_stk) from the stack file header, and sets the physical image index (indstk) from the project rows where the stack holds exactly one image per row. Anything it cannot prove is reported and the input is left unchanged; otherwise it replaces the input project after writing the repaired project successfully.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=fix_projfile \
  projfile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
