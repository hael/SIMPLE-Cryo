# assign_optics

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Assign optics groups from microscope metadata.** `assign_optics` is a program to assign optics groups during streaming.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_stream prg=assign_optics \
  dir_target=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `dir_target` | Target directory. Directory where the preprocess_stream application is running. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `nmics` | `0` | Micrographs before termination. Number of micrographs after which the optics assignment terminates; 0 = no limit. |
| `tilt_thres` | `0.05` | Beam-shift clustering threshold. Distance threshold of the hierarchical clustering of the beam-image shifts into optics groups. |
| `beamtilt` | `no` | Use beam-tilt groups. Split the micrographs by beam-tilt group before their beam-image shifts are clustered into optics groups. `yes` or `no`. |
