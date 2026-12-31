# reextract

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Re-extract Particle Images.** `reextract` is a program for re-extracting particle images from integrated movies based on determined 2D/3D shifts.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=reextract \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `box` | `0` pixels | Particle box size(in pixels), even. |
| `oritype` | `ptcl3D` | Oritype segment in project. `ptcl2D` or `ptcl3D`. |
| `pcontrast` | `black` | Input particle contrast. `black` or `white`. |
| `backgr_subtr` | `no` | Perform micrograph background subtraction(new picker only). Perform micrograph background subtraction before picking/extraction. `yes` or `no`. |
| `outside` | `no` | Extract outside stage boundaries. Extract boxes outside the micrograph boundaries. `yes` or `no`. |
| `wfloat16` | `no` | Write float16 particle stacks. Write particle stacks as MRC mode 12 IEEE binary16 data. `yes` or `no`. |
| `extractfrommov` | `no` | Extract from the movies. Extract the particles from the motion-corrected movie fractions instead of the micrographs. `yes` or `no`. |
| `dose_weighting` | `gg` | Movie fraction weights. Weight the movie fractions by Grant & Grigorieff or by the dose curve dose_filter3D measured. `gg` or `measured`. Used with `extractfrommov=yes`. |
| `dose_curve` | — | Measured dose curve. Dose curve written by dose_filter3D, read with dose_weighting=measured. Used with `dose_weighting=measured`. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `mov_sampling` | `micrograph` | Sampling of particles from the movies. With extractfrommov=yes: particles at the sampling of the micrograph or at the native one of the movie, in a box of the same extent. `micrograph` or `native`. Used with `extractfrommov=yes`. |
