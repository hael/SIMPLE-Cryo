# master

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Coordinate streaming jobs, metadata, and NICE communication.** `master` master process that forks streaming programs, collates metadata,communicates with Nice and provides job control.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_stream prg=master \
  dir_movies=<folder> \
  cs=<number> \
  fraca=<number> \
  kv=<number> \
  smpd=<number> \
  smpd_downscale=<number> \
  total_dose=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `dir_movies` | Input movies directory. |
| `cs` | Spherical aberration (mm). |
| `fraca` | Amplitude contrast fraction. |
| `kv` | Acceleration voltage (kV). |
| `smpd` | Pixel size (A). |
| `smpd_downscale` | Downscaled pixel size (A). |
| `total_dose` | Total exposure dose (e/A2). |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `dir_meta` | — | Input metadata directory. |
| `gainref` | — | Gain reference. |
| `flipgain` | `none` | Gain processing. One of `none`, `flip_auto`, `flip_x`, `flip_y`, `flip_xy`, `generate`. |
| `fit_phshift` | `no` | Fit CTF phase shift. Fit the additive phase shift during CTF estimation. `yes` or `no`. |
| `pickrefs` | — | 2D averages for use as picking references (optional). |
| `box_extract` | `0` | Force box size (px, optional). Force a box size (px) eg. to match an existing dataset". |

## Developer options

### Files

| Input | Default | Description |
| --- | --- | --- |
| `dir_preprocess` | — | Pre-existing preprocessing directory. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `phshift_min` | `0` degrees | Minimum CTF phase shift. Minimum fitted additive phase shift in degrees, 0-360; a window narrower than 180 degrees fixes the sign of the fitted CTF. |
| `phshift_max` | `180` degrees | Maximum CTF phase shift. Maximum fitted additive phase shift in degrees, 0-360; fitting is blind to a 180-degree offset, so narrow the window around the expected phase. |
| `phshift_step` | `10` degrees | CTF phase-shift step. Initial phase-shift grid step in degrees. |
| `dfmin` | `0.2` microns | Expected minimum defocus in microns. |
| `dfmax` | `5` microns | Expected maximum defocus in microns. |
| `nicedispid` | `0` | Optics group offset delta multiplier. |
| `thres` | `0` | Distance threshold for peak picking(A). |
| `nmics` | `0` | Number of micrographs to collect before termination. |
| `beamtilt` | `no` | Use beam-tilt groups. Split the micrographs by beam-tilt group before their beam-image shifts are clustered into optics groups. `yes` or `no`. |
| `tilt_thres` | `0.05` | Beam-shift clustering threshold. Distance threshold of the hierarchical clustering of the beam-image shifts into optics groups. |

### Search

| Input | Default | Description |
| --- | --- | --- |
| `nstates_pickrefs` | — | Picking-reference 3D states. Number of states of the solve3D_cavgs run in the 3D route of the initial analysis (picking references); 0 uses its default of 3. |
| `nstages_pickrefs` | — | Picking-reference 3D stages. Number of solve3D_cavgs stages in the 3D route of the initial analysis (picking references); 0 uses its default of 3. |
| `nspace_pickrefs` | — | Picking-reference reprojections. Number of reprojections of the 3D route's volume used as picking references by the initial analysis; 0 uses its default of 50. |
| `nrestarts_collapse` | `3` | Picking-reference 3D restarts. Number of solve3D_cavgs restarts when states collapse, in the 3D route of the initial analysis (picking references). |

### Filtering

| Input | Default | Description |
| --- | --- | --- |
| `lpstop_pickrefs` | — | Picking-reference final low-pass limit. Final low-pass limit (in Angstroms) of the solve3D_cavgs run in the 3D route of the initial analysis (picking references); 0 uses its default of 8. |
| `lpstart_ini3D` | `100` Å | Picking-reference initial 3D starting low-pass limit. Starting low-pass limit (in Angstroms) of the solve3D_cavgs initial 3D model in the 3D route of the initial analysis (picking references). |
| `lpstop_ini3D` | `20` Å | Picking-reference initial 3D final low-pass limit. Final low-pass limit (in Angstroms) of the solve3D_cavgs initial 3D model in the 3D route of the initial analysis (picking references). |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `nthr3D_pickrefs` | `0` | Picking-reference 3D threads. Number of OpenMP threads of the solve3D_cavgs run and the reprojection in the 3D route of the initial analysis (picking references); 0 uses the master's resources table (16, or SIMPLE_STREAM_REFGEN_NTHR). |
