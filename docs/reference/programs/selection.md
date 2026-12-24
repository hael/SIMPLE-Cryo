# selection

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Apply an External Selection.** `selection` is a program for reporting external (GUI) selections to the SIMPLE project.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=selection \
  projfile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |

**Selection source.** Supply a selection method or one or more states to select. Give at least 1 of `infile`, `deselfile`, `nran`, `ctfresthreshold`, `icefracthreshold`, `dfmin`, `res_threshold`, `state`, `states`.

| Input | Description |
| --- | --- |
| `infile` | File with selection state (0/1) flags. Plain text file (.txt) with selection state (0/1) flags. |
| `deselfile` | File with deselection indices. Plain text file (.txt) with deselection indices. |
| `state` | State number. State to extract: its particles alone are left, as state 1, and the others are pruned unless prune=no. |
| `states` | State numbers to select and merge. Comma-separated list of states to extract and merge: their particles alone are left, all as state 1, and the others are pruned unless prune=no. |
| `dfmin` | Expected minimum defocus in microns. |
| `nran` | Number of random samples. Number of entries to randomly sample. |
| `ctfresthreshold` | CTF Resolution rejection threshold. Reject the micrographs whose CTF resolution (in A) is above this. By default none is rejected for it. |
| `icefracthreshold` | Ice Fraction rejection threshold. Micrographs with an ice ring/1st pspec maxima fraction above the threshold will be ignored from further processing. |
| `res_threshold` | Class resolution threshold. Select classes based on resolution threshold(oritype=cls2D only). |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `oritype` | `ptcl3D` | Oritype segment in project. One of `mic`, `stk`, `ptcl2D`, `cls2D`, `cls3D`, `ptcl3D`, `out`, `projinfo`, `jobproc`, `compenv`. |
| `prune` | — | Automated particles pruning. Whether to prune deselected particles. By default only a selection by state or states alone prunes. `yes` or `no`. |
| `append` | `no` | Append selection to existing. Previously deselected particles will stay deselected. `yes` or `no`. |
