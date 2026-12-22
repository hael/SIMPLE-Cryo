# sieve_cavgs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Analyze Streaming 2D Data.** `sieve_cavgs` is a distributed workflow that executes 2D analysis in streaming mode as the microscope collects the data.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_stream prg=sieve_cavgs \
  dir_target=<file> \
  nchunks=<number> \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `dir_target` | Target directory. Directory where the pick_extract application is running. |
| `nchunks` | Number of subsets to classify simultaneously. Maximum number of particles subsets (chunks) to classify simultaneously. |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `walltime` | `1740` seconds | Walltime. Maximum execution time for job scheduling and management. |

## Developer options

### Images

| Input | Default | Description |
| --- | --- | --- |
| `refs` | — | Compatibility-model references. Class averages that pre-train the coarse and fine size-compatibility models before sieving starts; skipped when the file does not exist. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `nptcls_coarse` | `5000` | Target coarse-pass particle count. Target number of particles in each coarse sieving chunk. |
| `nptcls_fine` | `10000` | Target fine-pass particle count. Target number of particles in each fine sieving chunk. |
| `box_coarse` | `128` pixels | Coarse-pass box size. Box size used during coarse streaming sieving. |
| `box_fine` | `128` pixels | Fine-pass box size. Box size used during fine streaming sieving. |
| `nsample_coarse` | `2000` | Coarse-pass sample count. Number of particles sampled during coarse streaming sieving. |
| `nsample_fine` | `10000` | Fine-pass sample count. Number of particles sampled during fine streaming sieving. |
| `ncls_coarse` | `100` | Coarse-pass class count. Number of 2D classes used during coarse streaming sieving. |
| `ncls_fine` | `100` | Fine-pass class count. Number of 2D classes used during fine streaming sieving. |
| `use_model` | `yes` | Use class-average rejection model. Use the class-average rejection model during streaming sieving. `yes` or `no`. |
| `single_pass` | `no` | Run coarse sieving pass only. Run only the coarse pass of streaming sieving. `yes` or `no`. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `lpstart` | `0` Å | Initial sieving low-pass limit. Low-pass limit used to initialize streaming sieving. |
| `lpstop_coarse` | `15` Å | Coarse-pass low-pass limit. Final low-pass limit for coarse streaming sieving. |
| `lpstop_fine` | `10` Å | Fine-pass low-pass limit. Final low-pass limit for fine streaming sieving. |
