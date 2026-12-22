# pick_extract

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Pick and Extract During Acquisition.** `pick_extract` is a distributed workflow that executes picking and extraction in streaming mode as the microscope collects the data.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_stream prg=pick_extract \
  dir_target=<file> \
  nthr=<number> \
  nparts=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `dir_target` | Target directory. Directory where the preprocess_stream application is running. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `pickrefs` | — | Stack of class-averages/reprojections for picking. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `dir_exec` | — | Previous run directory. Directory where a previous pick_extract application was run. |
| `pcontrast` | `black` | Input particle contrast. `black` or `white`. |
| `box_extract` | `0` pixels | Extracted particle image size(in pixels). |
| `lp_pick` | `20` Å | Low-pass limit for picking in Angstroms. |
| `walltime` | `1740` seconds | Walltime. Maximum execution time for job scheduling and management. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `optics_dir` | — | Optics assignment directory. Directory where the assign_optics application publishes its optics maps; the optics groups of the newest map are applied to the picked micrographs. |
| `backgr_subtr` | `no` | Perform micrograph background subtraction(new picker only). Perform micrograph background subtraction before picking/extraction. `yes` or `no`. |
| `pick_roi` | `yes` | Artefactual regions exclusion(new picker only). Whether to exclude regions of disinterest(carbon, thick ice, new picker only). `yes` or `no`. |
| `thres` | — | Peak-picking distance threshold. Distance threshold in Angstroms for peak picking; 0 uses the picker default. |
