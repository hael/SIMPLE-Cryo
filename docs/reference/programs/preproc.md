# preproc

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Run streaming preprocessing as new data arrive.** `preproc` is a distributed workflow that executes motion_correct, ctf_estimate and pick in sequence.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_stream prg=preproc \
  dir_movies=<folder> \
  kv=<number> \
  cs=<number> \
  fraca=<number> \
  smpd=<number> \
  nparts=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `dir_movies` | Input movies directory. Where the movies to process are located or will squentially appear. |
| `kv` | Acceleration voltage in kV. |
| `cs` | Spherical aberration constant(in mm). |
| `fraca` | Amplitude contrast fraction. Fraction of amplitude contrast used for fitting CTF. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nparts` | Number of computing nodes. Number of partitions for distributed memory execution. One part typically corresponds to one CPU socket in the distributed system. On a single-socket machine there may be speed benefits to dividing the jobs into a few (2-4) partitions, depending on memory capacity. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `gainref` | — | Gain reference image. |
| `dir_meta` | — | Directory containing per-movie metadata in XML format. Directory containing per-movie metadata XML files from EPU. |
| `total_dose` | `50` | Total exposure dose (e/Ang^2). |
| `fraction_dose_target` | `1` | EER fraction dose target (e/Ang^2). EER fraction dose target, used to determine how many EER frames are included in each movie fraction(e/Ang^2). |
| `smpd_downscale` | `1.3` Å | Sampling distance after downscale. Distance between neighbouring pixels in Angstroms after downscale. |
| `fit_phshift` | `no` | Fit CTF phase shift. Fit the additive phase shift during CTF estimation. `yes` or `no`. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `trs` | `20` pixels | Max shift per iter in pixels. Maximum half-width for bund-constrained search of movie frame shifts. |

## Developer options

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `nmics` | `0` | Micrographs before termination. Number of micrographs after which the preprocessing terminates; 0 = no limit. |
| `eer_fraction` | `20` | # of EER frames to fraction together. Number of raw EER frames in a movie fraction. |
| `eer_upsampling` | `1` | EER up-sampling factor. Up-sampling factor of EER movies (1 or 2): 1 renders 4K and 2 renders 8K frames. |
| `max_dose` | `0` e⁻/Å² | Maximum dose threshold(e/A2). Threshold for maximum dose and number of frames used during movie alignment(e/A2), if &lt;=0 all frames are used. |
| `pspecsz` | `512` pixels | Size of power spectrum in pixels. |
| `ctfpatch` | `yes` | Patch CTF estimation. Whether to perform patch CTF estimation. `yes` or `no`. |
| `flipgain` | `no` | Gain reference processing. Flip the gain reference along the given axis, detect the flip from the movies (flip_auto), or generate a gain reference from the movies (generate); none and flip_x\|flip_y\|flip_xy are accepted as aliases of no and x\|y\|xy. One of `no`, `x`, `y`, `xy`, `yx`, `flip_auto`, `generate`. |
| `algorithm` | `patch` | Algorithm for motion correction. `iso` or `patch`. |
| `mcconvention` | `simple` | Frame of reference during movie alignment; simple/unblur/motioncorr:central; relion:first(simple\|unblur\|relion\|motioncorr). |
| `mcpatch` | `yes` | Patch-based motion correction. Whether to perform Patch-based motion correction. `yes` or `no`. |
| `mcpatch_thres` | `yes` | Use motion correction patch threshold. Whether to use the threshold for motion correction patch solution. `yes` or `no`. |
| `ninipick` | `0` | Number of micrographs to perform initial picking preprocessing on. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `dfmin` | `0.2` microns | Expected minimum defocus in microns. |
| `dfmax` | `5` microns | Expected maximum defocus in microns. |
| `phshift_min` | `0` degrees | Minimum CTF phase shift. Minimum fitted additive phase shift in degrees, 0-360; a window narrower than 180 degrees fixes the sign of the fitted CTF. |
| `phshift_max` | `180` degrees | Maximum CTF phase shift. Maximum fitted additive phase shift in degrees, 0-360; fitting is blind to a 180-degree offset, so narrow the window around the expected phase. |
| `phshift_step` | `10` degrees | CTF phase-shift step. Initial phase-shift grid step in degrees. |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `lpstart` | `8` Å | Motion-correction low-pass start. Starting low-pass limit for motion correction. |
| `lpstop` | `5` Å | Motion-correction low-pass stop. Final low-pass limit for motion correction. |
| `bfac` | `50` Å² | B-factor for sharpening in Angstroms^2. |
| `hp_ctf_estimate` | `30` Å | CTF estimation high-pass limit. High-pass limit for CTF parameter estimation. |
| `lp_ctf_estimate` | `5` Å | CTF estimation low-pass limit. Low-pass limit for CTF parameter estimation. |
| `ctfresthreshold` | `10` Å | CTF Resolution rejection threshold. Micrographs with a CTF resolution above the threshold (in Angs) will be ignored from further processing. |
| `icefracthreshold` | `1` | Ice Fraction rejection threshold. Micrographs with an ice ring/1st pspec maxima fraction above the threshold will be ignored from further processing. |
| `astigthreshold` | `10` | Astigmatism rejection threshold. Micrographs with astigmatism (%) above the threshold will be ignored from further processing. |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `walltime` | `1740` seconds | Walltime. Maximum execution time for job scheduling and management. |
