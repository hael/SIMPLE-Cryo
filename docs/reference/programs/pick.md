# pick

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Pick Particles from Micrographs.** `pick` is a distributed workflow for template-based particle picking.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=pick \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `pickrefs` | — | Stack of class-averages/reprojections for picking. |
| `ndev` | `2` | # of sigmas for outlier detection. # of standard deviations threshold for outlier detection; with picker=segdiam it is 1.5 when not given. |

## Advanced options

### Files

| Input | Default | Description |
| --- | --- | --- |
| `dir` | `pick` | Output directory. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `pcontrast` | `black` | Input particle contrast. `black` or `white`. |
| `moldiam` | `140` Å | Molecular diameter(in Angstroms). |
| `picker` | `new` | Which picker to use. `new` or `segdiam`. |
| `nmoldiams` | `1` | Number of molecular diameters to investigate. Number of molecular diameters tested. |
| `moldiam_max` | `500` Å | Max molecular diameter(in Angstroms). |
| `multi_moldiams` | — | Comma-separated molecular diameters with which to execute multiple gaussian pick. Molecular diameters with which to execulte multiple gaussian pick. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `ncls` | — | Cluster input pickrefs before template generation. If &gt;0, run cluster_cavgs on pickrefs and use medoids only for make_pickrefs. By default the pickrefs are not clustered. |
| `pick_roi` | `yes` | Artefactual regions exclusion(new picker only). Whether to exclude regions of disinterest(carbon, thick ice, new picker only). `yes` or `no`. |
| `backgr_subtr` | `no` | Perform micrograph background subtraction(new picker only). Perform micrograph background subtraction before picking/extraction. `yes` or `no`. |
| `particle_density` | `optimal` | Particle density in micrographs. One of `low`, `optimal`, `high`. |
| `winsz` | `1.5` pixels | Window size for sauvola. Window size for local sauvola binarisation. |
| `nboxes_max` | `0` | Max # boxes per micrograph. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
