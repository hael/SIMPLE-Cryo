# Volume ridge scores

The volume commander `skeletonize` reads a map, calls `simple_map_ridges`, and writes the number of strict maxima over the 13 opposite-neighbour pairs at each interior voxel. Ties contribute zero. The border is zero and an explicit `thres` includes voxels equal to the threshold. Omitting it scores all densities. ChimeraX's interactive command uses the displayed surface level when its level is omitted. Supply the same level to compare the two commands.

The map ridges sub-suite in `unit_image` covers isolated peaks, lines, planes, the border, thresholds and thread agreement. On macOS the CLI output for a seeded 32³ integer-valued density map matched ChimeraX 1.9's `ridge_matrix` at every voxel with the level omitted and with level 2, using one and four SIMPLE threads respectively. Both MRC files retained the 1.5 Å sampling.
