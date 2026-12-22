# check_refpick

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Validate Reference-Based Picking.** `check_refpick` is a program for validation of reference-based picking.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=check_refpick \
  pickrefs=<file> \
  filetab=<file> \
  smpd=<number> \
  kv=<number> \
  cs=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `pickrefs` | Stack of class-averages/reprojections for picking. |
| `filetab` | List of files (\*.mrcs) to process. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `kv` | Acceleration voltage in kV. |
| `cs` | Spherical aberration constant(in mm). |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Developer options

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `pcontrast` | `black` | Input particle contrast. `black` or `white`. |
| `fraca` | `0.1` | Amplitude contrast fraction. Fraction of amplitude contrast used for fitting CTF. |
| `fit_phshift` | `no` | Fit CTF phase shift. Fit the additive phase shift during CTF estimation. `yes` or `no`. |
| `pspecsz` | `512` pixels | Size of power spectrum in pixels. |
| `ctfpatch` | `no` | Patch CTF estimation. Whether to perform patch CTF estimation. `yes` or `no`. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `nptcls_per_cls` | `200` | Number of particles per class. |
| `pick_roi` | `yes` | Artefactual regions exclusion(new picker only). Whether to exclude regions of disinterest(carbon, thick ice, new picker only). `yes` or `no`. |
| `particle_density` | `optimal` | Particle density in micrographs. One of `low`, `optimal`, `high`. |
| `dfmin` | `0.2` microns | Expected minimum defocus in microns. |
| `dfmax` | `5` microns | Expected maximum defocus in microns. |
| `nboxes_max` | `0` | Max # boxes per micrograph. |
| `phshift_min` | `0` degrees | Minimum CTF phase shift. Minimum fitted additive phase shift in degrees, 0-360; a window narrower than 180 degrees fixes the sign of the fitted CTF. |
| `phshift_max` | `180` degrees | Maximum CTF phase shift. Maximum fitted additive phase shift in degrees, 0-360; fitting is blind to a 180-degree offset, so narrow the window around the expected phase. |
| `phshift_step` | `10` degrees | CTF phase-shift step. Initial phase-shift grid step in degrees. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `hp` | `30` Å | High-pass limit. High-pass resolution limit. |
| `lp` | `5` Å | Low-pass limit. Low-pass resolution limit. |
