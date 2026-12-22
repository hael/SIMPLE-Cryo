# ptcl_consensus

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Particle consensus.** Match labels and register orientations and shifts from projects with the same particles and halves. Use the first project as frame and hand reference. Fallback poses remain active for search.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=ptcl_consensus \
  projtab=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projtab` | Project file table. Ordered table of SIMPLE projects. Relative paths start at the table directory. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `projfile` | — | Target project (defaults to first entry in projtab). Copy the first listed project or specify another target. An in-place run needs a separate target. |
| `consensus` | `joint` | Consensus quantity. 3D state vote, fixed-label poses or joint labels and poses. One of `state`, `pose`, `joint`. |
| `oritype` | `ptcl3D` | Particle field. Particle orientations. `ptcl2D` or `ptcl3D`. |
| `nstates` | — | Number of 3D states (inferred from particle labels if omitted). Omit to use the highest active state label. Up to eight states are supported. Used with `oritype=ptcl3D`. |
| `pgrp` | — | Point-group symmetry (required for 3D poses). For 3D poses specify the group shared by all runs and states. Use c1 for no symmetry. Leave blank for 2D. Used with `consensus=pose` or `consensus=joint`. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `package_dir` | — | Dataset package folder. New folder for the dataset package of a 3D pose or joint consensus: the target's selected particles, a relocatable project of them with their 2D solution, the consensus reference and the maps of the consensus poses. Used with `consensus=pose` or `consensus=joint`. |
| `prune` | `no` | Automated particles pruning. Whether to prune deselected particles. `yes` or `no`. |
| `mskdiam` | `0` Å | Mask diameter of the package's reconstruction and of the solve3D its README names. Required with package_dir. Used with `consensus=pose` or `consensus=joint`. |
