# import_cavgs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Import 2D Class Averages.** `import_cavgs` is a program for importing class averages movies to the project.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=import_cavgs \
  stk=<file> \
  smpd=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Stack of class averages. Stack of class average images to import. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
