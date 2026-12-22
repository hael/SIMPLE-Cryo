# pool2D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Run streaming 2D analysis as new data arrive.** `pool2D` is a distributed workflow that executes 2D analysis in streaming mode as the microscope collects the data.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_stream prg=pool2D \
  dir_target=<file> \
  ncls=<number> \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `dir_target` | Target directory. Directory where the sieve_cavgs application is running. |
| `ncls` | Maximum number of 2D clusters. Maximum number of 2D class averages for the pooled particles subsets. |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `mskdiam` | `0` Å | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `center` | `yes` | Center class averages by their center of gravity and map shifts back to the particles. `yes` or `no`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `dir_exec` | — | Previous run directory. Directory where previous 2D analysis took place. |
| `stepwise` | `yes` | Stepwise set import. Each import takes only as many sieved particle sets as its particles need to reach the particle threshold; the other sets wait for a later import. `yes` or `no`. |
| `center_type` | `seg` | Centering scheme. How class averages are centered: by their mass, by segmentation, or from the parameters. One of `mass`, `seg`, `params`. |
| `nsample_max` | `500000` | Particles before fractional updates. Number of selected particles in the pool beyond which each 2D iteration updates only a fraction of them. |
| `update_frac` | `1` | Fractional update per iteration. Fraction of the particles updated per iteration once the pool uses fractional updates (beyond nsample_max particles); when not given, it is derived from the particles added since the previous iteration. |
| `dynreslim` | `yes` | Dynamic resolution limit. Enlarge the working images of the pool once its resolution has stayed at their Nyquist limit, which allows a finer resolution. `yes` or `no`. |
| `lpstop` | `8` Å | Hard resolution limit of the pool 2D analysis (in Angstroms), never finer than the Nyquist limit of the working images; when not given, that Nyquist limit. |
| `cenlp` | `20` Å | Centering low-pass limit. Low-pass limit (in Angstroms) applied before the class averages are centered; when not given, it is derived from the mask diameter. |
| `walltime` | `172740` seconds | Walltime. Maximum execution time for job scheduling and management. |
