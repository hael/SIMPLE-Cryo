# export_relion

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Export to RELION.** `export_relion` is a program to export simple project to relion.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=export_relion
```

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `xmlloc` | — | Pathname of EPU XML files. |
| `tiltgroupmax` | `0` | Max movies in a tilt/optics group. Sub-divide beamtilt/optics groups. |
| `reliongroups` | `0` | Number of Relion groups based on defocus. Divide particles into X groups based on defocus for relion. |
| `tilt_thres` | `0.05` | Distance threshold for hierarchical clustering of beamtilt/shift groups. |
| `optics_offset` | `0` | Offset to apply to optics group numbering. |
