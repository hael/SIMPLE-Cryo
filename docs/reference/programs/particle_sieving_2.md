# particle_sieving_2

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Select Particles with the Class Student.** `particle_sieving_2` is a workflow that runs solve2D on the particles of the first micrographs, up to nmics micrographs or 10000 particles, whichever comes first, labels the class averages with the class-average CNN (junk above p_junk 0.9), trains the class student on them and classifies the remaining particles in batches of 10000 by prediction and alignment, with a greedy refine2D round every five batches, after which the classes are labelled again and, after the rounds listed in retrain, the student trained again. Particles in junk classes are deselected at the end.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=particle_sieving_2 \
  infile=<file> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `infile` | Class-average CNN weights. Weights file of the class-average CNN, exported by scripts/sscnn/export_fortran.py. |
| `mskdiam` | Mask diameter (in A) of every step; 0: the seed solve2D's estimate. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nmics` | `100` | # of micrographs of the seed. Most micrographs whose particles the seed solve2D classifies; the seed also ends once it holds 10000 particles. |
| `ncls` | `100` | Number of 2D clusters. Number of groups to sort the particles into prior to averaging to create 2D class averages with improved SNR. |
| `retrain` | — | Rounds after which to retrain the student. Comma-separated greedy rounds after each of which the class student is trained again on the particles classified so far; by default it is trained once, on the seed. |
| `restore_cavgs` | `no` | Restore the class averages at the end. Once the references froze, whether the last greedy round restores the class averages from the carried sums and its new particles; the selection is made on the frozen ones either way. `yes` or `no`. |
| `lpstop` | `10` Å | Alignment low-pass limit. Finest low-pass limit (in A) of the alignment: the seed solve2D's stages march to it (its final FRC stage is not held) and each greedy round's limit from the class FRCs is held at it. |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
