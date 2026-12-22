# select_particles

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Select Balanced Particles.** Select exactly nsample refined particles of state with capped equal quotas across symmetry-aware viewing bins. Higher subset_score values rank first within each bin. Poses are preserved; halves are rebalanced by default. The execution-directory project copy is pruned and remapped to selected_particles.mrc; selected_particles.txt contains matching native SIMPLE orientation and CTF rows. Input files stay unchanged.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=select_particles \
  projfile=<file> \
  nsample=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |
| `nsample` | Particles to retain. Exact number of eligible refined particles to keep. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `subset_score` | `corr` | Particle ranking score. Corr is the last polar score; corr_cart is the committed Cartesian score. Use comparable final-pass scores. `corr` or `corr_cart`. |
| `state` | `1` | Target structural state. Only active refined particles of this state are eligible. |
| `pgrp` | `c1` | Point-group symmetry. Use the symmetry of the finished reconstruction. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `eo_rebalance` | `yes` | Rebalance particle halves. Pair nearby scores within each direction bin across halves. Splits micrographs and mixes original halves; original gold-standard independence is not preserved. Set no to keep existing halves. `yes` or `no`. |
| `nspace` | `64` | Viewing direction bins. Even number of symmetry-aware spiral directions for balanced selection. |
