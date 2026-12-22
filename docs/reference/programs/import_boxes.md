# import_boxes

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Import Particle Coordinates.** `import_boxes` is a program for importing EMAN1.9 box coordinates to the project. The \*box (text) files should be listed in boxtab.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=import_boxes
```

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `boxtab` | — | List of box files. List of per-micrograph box files (\*.box) to import. |
