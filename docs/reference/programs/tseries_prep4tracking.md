# tseries_prep4tracking

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Prepare Time Series for Tracking.** Prepare FLEX-denoised display images for Nanotation and track_fname metadata for the return handoff (https://github.com/cyrilreboul/nanotation). SINGLE does not yet read the annotations back.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=tseries_prep4tracking \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `neigs` | `32` | Largest latent rank offered to denoising cross-validation (0 selects 32). |
| `halfwin` | `0` | Temporal window half-width. Frames pool within this many frames of their block; 0 allows the whole processing batch. |
| `eo_pool` | `no` | Pool by row parity. Restrict denoising to frames of the same row parity. `yes` or `no`. |
