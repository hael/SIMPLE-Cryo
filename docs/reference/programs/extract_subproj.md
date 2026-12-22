# extract_subproj

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Extract a Time-Series Subproject.** `extract_subproj` is a shared-memory workflow for extraction of a subproject of time-series of metallic nanoparticles.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=extract_subproj \
  projfile=<file> \
  subprojname=<value>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
| `subprojname` | Subproject name. Name of subproject to create ./myproject/myproject.simple. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `fromp` | `1` | From index. Start index for extraction. |
| `top` | `1` | To index. Stop index for extraction. |
| `clustind` | `0` | Cluster index. |
| `class` | `1` | 2D class index. 2D classs index. |
