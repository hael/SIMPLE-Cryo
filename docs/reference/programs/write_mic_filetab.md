# write_mic_filetab

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Write Micrograph File Table.** `write_mic_filetab` is a program for writing a filetable of selected micrographs.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=write_mic_filetab \
  fname=<file> \
  projfile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `fname` | Filename micrograph list. Filename for list of micrograph files (\*.mrc). |
| `projfile` | Project file. SIMPLE projectfile. |
