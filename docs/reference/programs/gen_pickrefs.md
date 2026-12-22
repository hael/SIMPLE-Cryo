# gen_pickrefs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Do a mini stream to create the opening 2D for generation of picking references.** `gen_pickrefs` is a program to do a mini stream to create the opening 2D.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_stream prg=gen_pickrefs \
  dir_target=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `dir_target` | Target directory. Directory where the preprocess_stream application is running. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `pcontrast` | `black` | Input particle contrast. `black` or `white`. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `nptcls_per_cls` | `100` | Number of particles per cluster. Initial number of particles per cluster. |
| `nstates_pickrefs` | — | Picking-reference 3D states. Number of states of the solve3D_cavgs run in the 3D route of the initial analysis (picking references); 0 uses its default of 3. |
| `nstages_pickrefs` | — | Picking-reference 3D stages. Number of solve3D_cavgs stages in the 3D route of the initial analysis (picking references); 0 uses its default of 3. |
| `nspace_pickrefs` | — | Picking-reference reprojections. Number of reprojections of the 3D route's volume used as picking references by the initial analysis; 0 uses its default of 50. |
| `nrestarts_collapse` | `3` | Picking-reference 3D restarts. Number of solve3D_cavgs restarts when states collapse, in the 3D route of the initial analysis (picking references). |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `amsklp` | `20` Å | Automask low-pass limit. Low-pass limit used before opening-2D automask generation. |
| `lpstop_pickrefs` | — | Picking-reference final low-pass limit. Final low-pass limit (in Angstroms) of the solve3D_cavgs run in the 3D route of the initial analysis (picking references); 0 uses its default of 8. |
| `lpstart_ini3D` | `100` Å | Picking-reference initial 3D starting low-pass limit. Starting low-pass limit (in Angstroms) of the solve3D_cavgs initial 3D model in the 3D route of the initial analysis (picking references). |
| `lpstop_ini3D` | `20` Å | Picking-reference initial 3D final low-pass limit. Final low-pass limit (in Angstroms) of the solve3D_cavgs initial 3D model in the 3D route of the initial analysis (picking references). |

### Masking

| Input | Default | Description |
| --- | --- | --- |
| `ngrow` | `3` | Automask growth layers. Number of binary-image layers grown during opening-2D automasking. |
| `winsz` | `5` | Automask window size. Window size used during opening-2D automask estimation. |
| `edge` | `6` pixels | Automask soft edge. Cosine edge width used to soften the opening-2D automask. |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `nthr3D_pickrefs` | — | Picking-reference 3D threads. Number of OpenMP threads of the solve3D_cavgs run and the reprojection in the 3D route of the initial analysis (picking references); 0 uses its default of 16. |
