# mini_stream

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Mini Stream Quick Look.** `mini_stream` is a program for doing a standalone mini_stream for a quick look.

```text
simple_exec prg=mini_stream \
  filetab=<file> \
  smpd=<number> \
  kv=<number> \
  cs=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `filetab` | List of files (\*.mrcs) to process. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `kv` | Acceleration voltage in kV. |
| `cs` | Spherical aberration constant(in mm). |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `pcontrast` | `black` | Input particle contrast. `black` or `white`. |
| `fraca` | `0.1` | Amplitude contrast fraction. Fraction of amplitude contrast used for fitting CTF. |
| `moldiam_max` | `500` Å | Max molecular diameter(in Angstroms). |
| `fit_phshift` | `no` | Fit CTF phase shift. Fit the additive phase shift during CTF estimation. `yes` or `no`. |
| `ncls` | `500` | Number of 2D clusters. Number of groups to sort the particles into prior to averaging to create 2D class averages with improved SNR. |
| `nptcls_per_cls` | `200` | Number of particles per class. |
| `phshift_min` | `0` degrees | Minimum CTF phase shift. Minimum fitted additive phase shift in degrees, 0-360; a window narrower than 180 degrees fixes the sign of the fitted CTF. |
| `phshift_max` | `180` degrees | Maximum CTF phase shift. Maximum fitted additive phase shift in degrees, 0-360; fitting is blind to a 180-degree offset, so narrow the window around the expected phase. |
| `phshift_step` | `10` degrees | CTF phase-shift step. Initial phase-shift grid step in degrees. |

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `pspecsz` | `512` pixels | Size of power spectrum in pixels. |
| `ctfpatch` | `no` | Patch CTF estimation. Whether to perform patch CTF estimation. `yes` or `no`. |
| `pick_roi` | `yes` | Artefactual regions exclusion(new picker only). Whether to exclude regions of disinterest(carbon, thick ice, new picker only). `yes` or `no`. |
| `dfmin` | `0.2` microns | Expected minimum defocus in microns. |
| `dfmax` | `5` microns | Expected maximum defocus in microns. |
| `hp` | `30` Å | High-pass limit. High-pass resolution limit. |
| `lp` | `5` Å | Low-pass limit. Low-pass resolution limit. |
