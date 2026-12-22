# assign_optics_groups

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Assign Optics Groups.** `assign_optics_groups` is a program to assign optics groups.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=assign_optics_groups
```

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `xmldir` | — | Directory containing per movie EPU XML files. |
| `maxpop` | `0` | Maximum number of movies/micrographs/stacks in each optics group. |
| `optics_offset` | `0` | Numbering offset to apply to optics groups. Aids with combining datasets. |
| `tilt_thres` | `0.05` | Threshold for hierarchical clustering of beamtilts. |
| `beamtilt` | `yes` | Use beamtilts in optics group assignment. Use beamtilt values (if found in EPU filenames) during optics group assignment. `yes` or `no`. |
