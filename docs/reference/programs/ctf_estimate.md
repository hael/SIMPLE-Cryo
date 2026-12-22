# ctf_estimate

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Estimate CTF.** `ctf_estimate` is a distributed SIMPLE workflow for CTF parameter fitting.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=ctf_estimate \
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
| `pspecsz` | `512` pixels | Size of power spectrum in pixels. |
| `ctfpatch` | `yes` | Patch CTF estimation. Whether to perform patch CTF estimation. `yes` or `no`. |
| `fit_phshift` | `no` | Fit CTF phase shift. Fit the additive phase shift during CTF estimation. `yes` or `no`. |
| `dfmin` | `0.2` microns | Expected minimum defocus in microns. |
| `dfmax` | `5` microns | Expected maximum defocus in microns. |
| `astigtol` | `0.05` microns | Expected astigmatism. Expected (tolerated) astigmatism(in microns). |
| `phshift_min` | `0` degrees | Minimum CTF phase shift. Minimum fitted additive phase shift in degrees, 0-360; a window narrower than 180 degrees fixes the sign of the fitted CTF. |
| `phshift_max` | `180` degrees | Maximum CTF phase shift. Maximum fitted additive phase shift in degrees, 0-360; fitting is blind to a 180-degree offset, so narrow the window around the expected phase. |
| `phshift_step` | `10` degrees | CTF phase-shift step. Initial phase-shift grid step in degrees. |
| `lp` | `5` Å | Low-pass limit. Low-pass resolution limit. |
| `hp` | `30` Å | High-pass limit. High-pass resolution limit. |
