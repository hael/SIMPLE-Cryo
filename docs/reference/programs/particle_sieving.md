# particle_sieving

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Select Particles.** `particle_sieving` workflow for automated particle sieving.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=particle_sieving \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Number of chunks classified simultaneously. Number of particle-subset (chunk) solve2D jobs run concurrently on the local machine. Each chunk job uses nthr OpenMP threads. |

## Advanced options

### Search

| Input | Default | Description |
| --- | --- | --- |
| `nmics` | `50` | Max # of micrographs per chunk. Maximum number of micrographs accumulated into one chunk. |
| `nptcls_coarse` | `5000` | Target # of particles per coarse chunk. |
| `nptcls_fine` | `10000` | Target # of particles per fine chunk. |
| `maxnchunks` | `0` | Max # of chunks to process. Cap on the total number of chunks processed, 0 = no limit. |
| `box_fine` | `128` pixels | Box size for fine sieving. |
| `box_coarse` | `128` pixels | Box size for coarse sieving. |
| `ncls_coarse` | `100` | Number of clusters for coarse sieving. |
| `ncls_fine` | `100` | Number of clusters for fine sieving. |
| `nsample_coarse` | `2000` | Number of particles to sample in coarse sieving. |
| `nsample_fine` | `10000` | Number of particles to sample in fine sieving. |
| `use_model` | `yes` | Use model for class-average rejection in sieving(yes\|no). |
| `refs` | — | Reference class averages to initialise size compatibility model. |
| `single_pass` | `no` | Coarse pass only(yes\|no). |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `lpstart` | `0` Å | Initial low-pass limit. Low-pass limit to be applied in the first iterations of particle sieving (in Angstroms); 0 leaves it to solve2D. |
| `lpstop_coarse` | `15` Å | Final low-pass limit for coarse sieving. Low-pass limit to be applied in the last iterations of coarse particle sieving (in Angstroms). |
| `lpstop_fine` | `10` Å | Final low-pass limit for fine sieving. Low-pass limit to be applied in the last iterations of fine particle sieving (in Angstroms). |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `walltime` | `172740` seconds | Walltime. Maximum execution time for job scheduling and management. |
