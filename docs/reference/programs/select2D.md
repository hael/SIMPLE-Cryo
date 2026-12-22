# select2D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Select Class Averages.** `select2D` is a program that shows the class averages of a project in a window, where classes are selected by clicking and sorted by resolution or population, with adjustable display. Nothing is written until Save selection, which makes &lt;n&gt;_selection/ beside the numbered run folder that holds the input project (or inside the folder that holds it, when that is not a run folder) with the project and the selection applied, as program selection does (each particle takes the state of its class); the input project is not changed. Run as simple_viewer prg=select2D projfile=&lt;project&gt;.simple; needs a desktop session.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_viewer prg=select2D \
  projfile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
