# cls_expansion

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Class Expansion.** `cls_expansion` splits the 2D classes into ncls subclasses in total. The classes are grouped by class-average correlation (nclust groups); a group gets subclasses in proportion to the square root of its population, counting the classes it already has, and its classes in proportion to their populations, at most pop/minpop each; a class with fewer than 2\*minpop particles (or than 3\*(neigs+1), the model floor) is kept whole. Per split class, its particles masked by the box's inscribed circle: a CTF- and noise-weighted low-rank covariance model (rank neigs, pose fixed, pose tangents and contrast as nuisance) on a data-derived band. The latent of every particle and its uncertainty weigh the other particles (every particle's pre-image), the latent rank and the bandwidth are chosen by predicting held-out Fourier coefficients, the subclasses are the pre-images of as many particles as the budget, chosen to cover the latent distribution (preferring pre-images of at least minpop effective particles), and their averages are kernel-weighted, CTF-corrected means of the particles (cls_expansion_cavgs.mrc, each filtered by its own even/odd FRC, plus the even/odd halves; the FRCs as class FRCs); per subclass the population, the effective population (also per half), the cross-validation z-score of the pre-images over the class mean and the cross-half reproducibility (os_cls2D pop, neff, sep, repro); a subclass half without members is written inactive (os_cls2D state_even/state_odd 0).

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=cls_expansion \
  ncls=<number> \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `ncls` | Total number of subclasses over all classes, at least the number of classes. |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `nparts` | `1` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `class` | `1` | Optional class index to split. Optional 2D class index to split; omit to process all classes. |
| `minpop` | `25` | Minimum particles per subclass: a class holds at most pop/minpop subclasses and is kept whole below 2\*minpop particles (and below 3\*(neigs+1)). |
| `nclust` | `20` | Number of class-average groups. Number of groups of similar class averages the subclass budget is spread over, by average linkage on their aligned correlation; without class averages every class is its own group. |
| `neigs` | — | Rank of the per-class covariance model (default 16). |
| `lp` | `20` Å | Fit band limit in A (default: data-derived per class). The covariance model is fitted up to this resolution; without it the band is derived per class from the even/odd FRCs, at most 20 A; the sub-class averages use the full band. |
