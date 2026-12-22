# import_starproject

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Import Project from STAR.** `import_starproject` is a program to import a SIMPLE projectfile from star format.

```text
simple_exec prg=import_starproject \
  import_dir=<folder>
```

## Required inputs

| Input | Description |
| --- | --- |
| `import_dir` | Import directory. Directory to import data from. In auto mode should be output from an external job e.g. relion. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `starfile` | — | Metadata starfile. Path to starfile containing micrograph/particle metadata. Only required when not using auto mode. |
| `import_type` | — | Import type. Type of data contained in starfile. Auto mode (default) will attempt to determine this automatically. One of `auto`, `mic`, `ptcl2D`, `ptcl3D`. |
