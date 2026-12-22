# trajectory_extract_substk

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Extract a Time-Series Substack.** `trajectory_extract_substk` is a shared-memory workflow for extraction of a substack segment of time-series of metallic nanoparticles.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=trajectory_extract_substk \
  projfile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `fromp` | `1` | From index. Start index for stack copy. |
| `top` | `1` | To index. Stop index for stack copy. |
| `state` | `1` | State index. Only particles with this state are extracted. |
