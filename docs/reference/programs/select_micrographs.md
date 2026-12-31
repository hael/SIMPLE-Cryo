# select_micrographs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Select Micrograph Subset.** Select exactly nmics micrographs into a separate project, retaining eligible particles in state. quality_coverage balances all eligible particles across symmetry-aware viewing directions and existing halves. particles exactly maximizes active particle count. Search limits are reported; image stacks and input stay unchanged.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=select_micrographs \
  projfile=<file> \
  nmics=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
| `nmics` | Micrographs to retain. Exact number of eligible micrographs to select. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `subset_mode` | `quality_coverage` | Selection objective. Quality_coverage uses angular support; particles maximizes eligible particle count. `quality_coverage` or `particles`. |
| `state` | `1` | Target structural state. Keep eligible particles of this state only. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outfile` | — | Subset project. New .simple project; also writes .micrographs.txt with selected absolute intg paths. |
| `subset_score` | `corr` | Particle score. Positive finite scores contribute score/(1+score); none gives unit support. One of `corr`, `corr_cart`, `none`. |
| `subset_max_nodes` | `100000` | Search node budget. Budget for exact search nodes or local swap trials. |
| `nspace` | `64` | Viewing direction bins. Even number of symmetry-aware spiral directions used for coverage. |
| `pgrp` | `c1` | Point-group symmetry used for viewing-direction coverage. |
