# preprocess — Motion Correction and CTF Estimation of Movies

`preprocess` takes the movies of a project to micrographs with fitted CTF
parameters. This page is for a user who has imported movies and wants to run
the step, check what it left and know which options matter. The methods are
described in [Reference-free Motion Correction](../algorithms/motion_correction.md)
and [CTF Modeling and Estimation](../algorithms/ctf_estimation.md), and every
input with its default is listed on the
[generated page](programs/preprocess.md).

## What it does

For every movie of the project, one after another, `preprocess`

1. corrects the motion of the frames and writes the micrograph, a plain sum
   of the aligned frames for the CTF fit, and the motion model;
2. fits the CTF on the plain sum, over the whole micrograph and, by default,
   as a smooth surface of defocus over it;
3. deletes the plain sum;
4. records the files and the fitted values in the micrograph's row of the
   project.

The result is what `motion_correct` followed by `ctf_estimate` gives, in one
pass over the movies. A row that already holds a micrograph and no movie gets
the CTF fit alone.

`preprocess` does not pick or extract particles. Those are the next steps,
`pick` and `extract`.

## Running it

Run the program in the folder that holds the project file, after the movies
were imported with their sampling and microscope parameters.

```shell
simple_exec prg=import_movies cs=2.7 fraca=0.1 kv=300 smpd=0.885 filetab=movies.txt
simple_exec prg=preprocess gainref=gain.mrc total_dose=50 smpd_downscale=1.3 nparts=4 nthr=8
```

| Input | What it decides |
| --- | --- |
| `gainref` | The gain reference that every frame is multiplied by. Leave it out for movies that are already gain corrected. |
| `total_dose` | The dose of the whole movie in electrons per square Angstrom. Giving it turns the exposure filter on. Without it the micrograph is not dose weighted. |
| `smpd_downscale` | The sampling of the micrographs in Angstrom. Without it they keep the sampling of the movies. |
| `nparts` | The number of worker processes. Each takes a share of the movies. |
| `nthr` | The number of threads of each worker. |

The run makes a numbered folder, such as `2_preprocess/`, with the updated
project file and all output files in it.

## Sampling and the size of the micrographs

Movies recorded with a pixel much finer than the resolution that is aimed
for are best brought to a coarser sampling here: the micrographs are smaller
and every later step is faster. With `smpd_downscale=1.3`, a movie of 3710 by
3838 pixels at 0.885 A gives a micrograph of 2524 by 2612 pixels.

The size is not exactly the movie's size times the ratio of the samplings.
Frames are padded to a size that suits the Fourier transform before they are
resampled, and the padding is cut from the sum, which leaves an even number
of pixels a pixel or so below the plain product. The project records the
sampling that was asked for and the micrograph's size, and the first pixel of
the micrograph is the first pixel of the frames. The chapter on motion
correction gives the sizes exactly.

## The gain reference

The gain reference must have the size of the frames. EER movies are the
exception: their gain may be at the detector's size or at twice that size,
and is resampled to the decoded frames when the two differ. A `.gain` file is
accepted only with EER movies.

If the gain is stored in another orientation than the movies, `flipgain`
turns it: `x` reverses the first axis, `y` the second, and `xy` and `yx`
both. The gain is turned once, before the workers start, and written beside
the outputs as a new file whose name ends in `_flip` and the mode. A picture
of the gain reference is written there as well.

## Dose and EER movies

`total_dose` is used for two things. It sets the exposure filter that weights
the frames of the micrograph, and for EER movies it sets how many EER frames
go into one fraction: as many as carry about `fraction_dose_target`, 1
electron per square Angstrom. `eer_fraction` gives that number directly
instead. An EER movie needs one of the two.

`max_dose` leaves out the late frames: only the frames up to the one in which
the accumulated dose first exceeds it are used.

## Workers and memory

The movies are divided evenly over the `nparts` workers. A worker corrects
its movies one at a time with `nthr` threads and writes its rows to a file of
its own, and the program merges those into the project when all are done.
Workers never write the project.

A worker holds one movie in memory at a time, so the memory of a run grows
with `nparts` and with the size and the number of frames of a movie. The
[memory estimator](../guides/memory_estimator.md) gives numbers for the
motion correction of a movie format.

## What a movie leaves

With the movie's file name without its extension as `<name>`, these files
are in the run's folder.

| File | Content |
| --- | --- |
| `<name>_intg.mrc` | the micrograph |
| `<name>_thumb.jpg` | power spectrum before and after correction, beside a thumbnail of the micrograph |
| `<name>_shifts.eps` | the tracks of the whole frames and of the patches, a PDF when Ghostscript is installed |
| `<name>.mmodel` | the motion model, which the programs that cut particles from movie frames read |
| `<name>.star` | the same motion for other software |
| `<name>_ctf_estimate_diag.jpg` | the observed Thon rings in one half and the fitted CTF in the other |
| `<name>_ctf.txt` | the fit of the micrograph and the defocus surface over it |

With `fbody`, the names begin with its value and an underscore.

The row of the micrograph in the project holds the paths of these files and
the following values.

| Field | Meaning |
| --- | --- |
| `smpd`, `xdim`, `ydim` | the sampling and the size of the micrograph |
| `nxpatch`, `nypatch` | the numbers of patches of the local motion correction |
| `gofx`, `gofy` | how well the deformation model reproduces the patch shifts, as a root-mean-square residual per axis in pixels |
| `bid` | the root-mean-square local motion in pixels, zero when the deformation model was not accepted |
| `dfx`, `dfy`, `angast`, `phshift` | the fitted CTF: defoci in microns, angle of astigmatism in degrees, phase shift in radians |
| `df` | the mean of the two defoci |
| `ctf_estimatecc` | the correlation of the fitted CTF with the spectrum |
| `ctfres` | the resolution in Angstrom to which the fitted CTF explains the Thon rings |
| `icefrac` | the strength of the ring of crystalline ice at 3.7 A against the Thon rings |
| `astig` | the difference of the two defoci over their mean |

`ctfres`, `icefrac` and `astig` are what micrographs are usually selected
on. Look at the diagnostic pictures as well: that a file exists does not make
a micrograph useful.

For movies recorded with EPU, the row also receives the beam shift from the
movie's XML file, when the project names it, and the tilt group from the
file name.

## Options that are changed most often

| Input | Default | When to change it |
| --- | --- | --- |
| `mcpatch` | `yes` | `no` corrects the whole-frame motion only. `algorithm=iso` does the same. |
| `nxpatch`, `nypatch` | from the size of the frame | To set the number of patches by hand. The default gives patches of about 200 A, and at least 200 pixels. |
| `mcpatch_thres` | `yes` | `no` applies the deformation model even when it reproduces the patch shifts poorly. |
| `trs` | 20 | The largest shift of a frame that the search looks for, in pixels of the movie. |
| `dfmin`, `dfmax` | 0.2, 5 | The range of the mean defocus in microns. Widen it for data recorded far from focus. |
| `fit_phshift` | `no` | `yes` for phase-plate data. Set `phshift_min` and `phshift_max` to a window narrower than 180 degrees around the expected phase, because a spectrum cannot tell two phases a half turn apart. |
| `ctfpatch` | `yes` | `no` skips the defocus surface. Every particle of a micrograph then gets the micrograph's defocus. |
| `mcconvention` | `simple` | `first` or `relion` refers the motion to the first frame instead of the central one. Particles can then not be cut from the movie frames in SIMPLE. |

## Repeating a run

The CTF fit uses no random numbers. Motion correction starts its search from
small random shifts, which depend on the movie's file name and, when one is
set with the environment variable `SIMPLE_SEED`, on the seed of the run. They
do not depend on the worker that takes the movie, on the order of the movies
or on the number of threads. Two runs with the same seed therefore start
every movie in the same way, and two runs with different seeds differ
slightly in their shifts and in everything that follows from them.

## Limits

- Both sides of a frame must have an even number of pixels, and a movie must
  have at least two frames after `max_dose`. A movie that fails either stops
  the run with an error that names it.
- A project preprocessed with an earlier build keeps its micrographs,
  particles and everything made from them. Its motion models cannot be read
  by the programs that go back to the movie frames (`extract` and `reextract`
  with `extractfrommov=yes`, and `fractionate_model`): run motion correction
  again before using those.
- The phase shift of a fit is determined up to a half turn. The search window
  picks the solution, and a warning is written when a fitted phase lies at
  the edge of a window that is 180 degrees wide.
