# map_cavgs_selection

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Map Class Selection to Particles.** `map_cavgs_selection` is a program for mapping selection based on class averages to the individual particles using correlation matching.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=map_cavgs_selection \
  stk2=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk2` | Stack of selected cavgs. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `stk` | — | Stack of cavgs to select from. |
| `prune` | `no` | Automated particles pruning. Whether to prune deselected particles. `yes` or `no`. |
