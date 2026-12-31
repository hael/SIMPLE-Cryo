# preprocess

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Preprocess Movies.** `preprocess` is a distributed workflow that executes motion_correct and ctf_estimate in sequence.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

For explanations and worked examples, see [preprocess](../preprocess.md).

```text
simple_exec prg=preprocess \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `gainref` | — | Gain reference image. |
| `total_dose` | `50` | Total exposure dose (e/Ang^2). |
| `smpd_downscale` | — | Sampling distance after downscale. Distance between neighbouring pixels in Angstroms after downscale; defaults to native sampling. |
| `flipgain` | `no` | Flip the gain reference along the provided axis. One of `no`, `x`, `y`, `xy`, `yx`. |

## Advanced options

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `fraction_dose_target` | `1` | EER fraction dose target (e/Ang^2). EER fraction dose target, used to determine how many EER frames are included in each movie fraction(e/Ang^2). |
| `max_dose` | `0` e⁻/Å² | Maximum dose threshold(e/A2). Threshold for maximum dose and number of frames used during movie alignment(e/A2), if &lt;=0 all frames are used. |
| `eer_fraction` | `20` | # of EER frames to fraction together. Number of raw EER frames in a movie fraction. |
| `fbody` | `mic_` | Template output micrograph name. Template output integrated movie name. |
| `pspecsz` | `512` pixels | Size of power spectrum in pixels. |
| `numlen` | `0` | Length of number string. |
| `ctfpatch` | `yes` | Patch CTF estimation. Whether to perform patch CTF estimation. `yes` or `no`. |
| `fit_phshift` | `no` | Fit CTF phase shift. Fit the additive phase shift during CTF estimation. `yes` or `no`. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `trs` | `20` pixels | Max shift per iter in pixels. Maximum half-width for bund-constrained search of movie frame shifts. |
| `dfmin` | `0.2` microns | Expected minimum defocus in microns. |
| `dfmax` | `5` microns | Expected maximum defocus in microns. |
| `astigtol` | `0.05` microns | Expected astigmatism. Expected (tolerated) astigmatism(in microns). |
| `phshift_min` | `0` degrees | Minimum CTF phase shift. Minimum fitted additive phase shift in degrees, 0-360; a window narrower than 180 degrees fixes the sign of the fitted CTF. |
| `phshift_max` | `180` degrees | Maximum CTF phase shift. Maximum fitted additive phase shift in degrees, 0-360; fitting is blind to a 180-degree offset, so narrow the window around the expected phase. |
| `phshift_step` | `10` degrees | CTF phase-shift step. Initial phase-shift grid step in degrees. |
| `bfac` | `50` Å² | B-factor applied to frames (in Angstroms^2). |
| `mcpatch` | `yes` | Patch-based motion correction. Whether to perform Patch-based motion correction. `yes` or `no`. |
| `nxpatch` | — | # of patches along x-axis, by default chosen from the size of the micrograph. |
| `nypatch` | — | # of patches along y-axis, by default chosen from the size of the micrograph. |
| `mcconvention` | `simple` | Frame of reference during movie alignment; simple/unblur/motioncorr:central; relion:first(simple\|unblur\|relion\|motioncorr). |
| `algorithm` | `patch` | Algorithm for motion correction. `iso` or `patch`. |
| `mcpatch_thres` | `yes` | Use motion correction patch threshold. Whether to use the threshold for motion correction patch solution. `yes` or `no`. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `lpstart` | `8` Å | Initial low-pass limit for movie alignment. Low-pass limit to be applied in the first iterations of movie alignment (in Angstroms). |
| `lpstop` | `5` Å | Final low-pass limit for movie alignment. Low-pass limit to be applied in the last iterations of movie alignment (in Angstroms). |
| `lp_ctf_estimate` | `5` Å | Low-pass limit for CTF parameter estimation in Angstroms. |
| `hp_ctf_estimate` | `30` Å | High-pass limit for CTF parameter estimation in Angstroms. |
