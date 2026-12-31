# Reference-free Motion Correction

## Problem

A dose-fractionated movie records `n` frames of the same field of view while
the specimen drifts and deforms under the beam. The task is to estimate a
displacement field `u(x, y, t)` and produce an integrated micrograph in which
every frame has been warped by `-u` before summation. The estimate is made in
two stages: a single translation per frame for the whole field of view, then a
smooth space-time polynomial for the residual local motion. A model is only
accepted if it reproduces the measured data within tolerance; otherwise the
simpler model is used.

## Preprocessing

Frames are gain-corrected, optionally EER-fractionated, hot-pixel cured
(values outside 6 standard deviations replaced by a local window median/random
value), optionally truncated by dose, and scaled by cropping their Fourier
transforms. The scaling takes a fixed number of frames at a time, bounded in
bytes: the rows of a batch are transformed, only the columns that are kept are
transformed, and the full-size frames are released. From there on the movie is
two arrays, the half transforms of the scaled frames and, once the patches
need them, the frames themselves. The central frame is the fixed reference
(frame 1 under the RELION convention).

A frame must have an even number of pixels on both sides. A movie with an odd
side is refused with an error that names it, before its frames are read.

## The sizes of a movie

A fast Fourier transform is quick only at sizes that are products of small
primes, and few detectors have such sizes: a transform of 3710 pixels can cost
a few times one of 3750. A movie is therefore corrected on grids chosen for
the transform, and the micrograph is delivered on the sampling that was asked
for. Each side of the frame has five sizes, chosen one side at a time. A size
is called efficient here when it is even and a product of 2, 3, 5 and 7 alone.

| Size | What it is |
| --- | --- |
| native | the frame as it was recorded, or as the EER decoder delivers it |
| padded | the smallest efficient size at or above the native one; the frame is padded on its high side with its mean while it is transformed |
| output | the even size nearest the padded size times `scale_movies`, which is the asked sampling; a sum is cropped to it in Fourier space and brought to real space here |
| work | the smallest efficient size at or above the output size; the frames are aligned, shifted and warped here |
| micrograph | the part of the output image that the detector covers, an even size; the padding is cut off again |

A movie that is not scaled is padded and nothing else: its work and output
sizes are the padded size and its micrograph has the native size.

The micrograph can be a few pixels smaller than the native size times
`scale_movies`. A frame of 3710 by 3838 pixels at 0.885 A, asked for at 1.3 A,
is padded to 3750 by 3840, summed at 2552 by 2614 and delivered as 2524 by
2612 pixels, where the plain product is 2525.7 by 2612.8. What is cut is the
padding and, because the size is even, less than two pixels of the frame's
far edge. The project records the asked sampling for the
micrograph. Its true pixel is the native one times the padded size over the
output size on each side, and differs from the asked sampling by less than one
pixel over the whole side: a few parts in ten thousand.

The first sample of a frame is the origin at every size, so a position on one
grid is found on another by the ratio of the two sizes alone, and the two
sides have ratios of their own.

## Global alignment

**Objective.** With frame transforms `F_j` and per-frame weights `w_j`, the
shift vector $d=(d_1,\ldots,d_n)$ maximizes the leave-one-out correlation of each
frame with the weighted sum of the others,

$$
J(d)=\sum_i\operatorname{corr}\left(
  \operatorname{shift}(F_i,d_i),
  \sum_{j\ne i}w_j\,\operatorname{shift}(F_j,d_j)
\right),
$$

evaluated in a band `[hp, lp]` with a cosine-tapered band-pass and an
optional B-factor envelope $\exp(-B s^2/4)$ ($B=50\,\text{Å}^2$ by default in
preprocessing). Leaving frame `i` out of its own reference removes the
trivial self-correlation that would otherwise bias `d_i` to zero.

**Discrete phase.** Every frame but the reference starts within half a pixel
of rest, by a draw that depends only on the seed, the movie's file name, the
pass, the patch, the frame and the axis. Iterate (3 to 10 times): form the
weighted reference, compute the cross-correlation map of each frame by FFT,
take the integer peak within $[-\mathrm{trs},\mathrm{trs}]^2$, and refine to
sub-pixel precision by parabolic interpolation along each axis,
$\delta=\frac{a-c}{2(a+c-2b)}$. The band
tightens from $\mathrm{lp}_{\mathrm{start}}=8\,\text{Å}$ to $\mathrm{lp}_{\mathrm{stop}}=5\,\text{Å}$ over the iterations, and
the weights are recomputed from the correlations:

$$
\begin{aligned}
\mathrm{cc}_i &\leftarrow \max(\mathrm{cc}_i,0)
  &&\text{(normalize to }[0,1]\text{ if }\max/\min\ge 1.5\text{)},\\
w_i &= \frac{\exp[-(1-\mathrm{cc}_i)]}{\sum_j \exp[-(1-\mathrm{cc}_j)]}.
\end{aligned}
$$

Convergence is an inter-iteration shift RMSD below 0.5 pixels after the band
has reached `lp_stop`. When a movie has at least 12 frames, the shifts are
replaced by their cubic polynomial in frame index before each iteration but
the first.

**Continuous phase.** The same objective is then refined in Fourier space,
where a shift is a phase ramp and the correlation has an analytic gradient
and Hessian. Each frame's shift is solved against its own leave-one-out
reference by damped Newton (Levenberg-Marquardt) steps within $\pm5$ pixels.
A step uses the Hessian of the correlation where it is positive definite, and
otherwise a matrix that bounds it and is positive semi-definite everywhere,
so that a frame far from its peak still moves downhill. All frames are solved
in lockstep: one pass evaluates the trial shift of every frame that is not
done, and a frame takes at most 24 trial shifts. When the frames are solved,
the references are rebuilt from the new shifts and the solves start again
from them. This is repeated 2 to 5 times, until the mean correlation changes
by less than 0.1 percent and the shifts by less than 0.1 pixels RMSD, and the
shifts and weights of the iteration with the highest mean correlation are
kept. The global shifts are applied to all frames before local estimation.

## Local patch alignment

The field of view, the native frame without its padding, is tiled into
patches of about 200 A on a side (at least 200 pixels at the asked sampling),
$n_x=\lfloor\mathrm{width}/(200\,\text{Å})\rfloor$, and the same
two-phase aligner is run on all patches together, with the frame weights of
the global alignment. The patches are cut from the frames and transformed in
one batch; every frame of every patch becomes a row of the Fourier components
inside the alignment band, the same components for every row, and each phase
works on all rows at once. A patch still has its own references, its own
resolution schedule and its own convergence test, and a patch that has
converged takes no further part. The result is a measured trajectory `d_p(t)`
per patch center `(x_p, y_p)`. A movie with many patches is aligned in batches
of whole patches whose arrays stay below 4 GiB; the patches are independent,
so the batch size does not change any shift.

## Deformation model

The residual displacement is modeled separately in `x` and `y` as a
polynomial that is cubic in time and quadratic in space, with 18 terms:

$$
\begin{aligned}
u_d(x,y,t) &= \sum_{k=1}^{18} c_{d,k}\phi_k(x,y,t),\\
\phi &\in \{t,t^2,t^3\}\otimes\{1,x,x^2,y,y^2,xy\},
\end{aligned}
$$

in coordinates that run from $-1/2$ to $1/2$ over the native frame, from its
first sample to its last, with $t$ measured from the fixed frame, so
that $u=0$ there by construction. The spatial terms describe the doming of the
support film under the beam. The time terms capture fast initial motion and
slower drift. This is the MotionCor2 model (Zheng et al., Nature Methods 14,
331 (2017)).

A poor shift measurement in the fixed frame can bias an entire patch track.
To avoid that bias, the least-squares fit gives each patch a free offset
$b_p$ and fits the measured shifts to $b_p+u(x_p,y_p,t)$. Only $u$ moves
the image. The offset absorbs the arbitrary origin of the measured track.

The first fit uses every shift. Each subsequent fit uses shifts whose
two-dimensional residual length is at most $4\sigma$, with
$\sigma=\max(0.01,\mathrm{median}(\lVert r\rVert)/1.17741)$ in native pixels,
whatever grid the correction works on.
The divisor converts the median radius to the per-axis standard deviation
for isotropic Gaussian errors. Both coordinates of a shift enter or leave
together. The fit stops when the selection stabilizes or after 20 fits.

## Model acceptance

The acceptance test uses the root-mean-square residual on each axis after
removing the fitted patch offsets. It counts every shift, including those
excluded from the fit. Both axes must
be below 4 pixels of the micrograph (5 under the RELION convention). If not, the patch grid is
halved in each direction and the fit retried once; if it still fails, the
local model is discarded and the global translation alone is applied. A
polynomial that cannot reproduce the patch trajectories is more likely to be
fitting patch-alignment failures than real motion.

## Dose weighting and integration

When dose weighting is on, each frame is filtered before warping by the
Grant and Grigorieff critical-exposure model. With cumulative exposure `e_i`
at frame `i` and critical exposure $N_e(k)=0.245\,k^{-1.665}+2.81$
electrons per square Angstrom at spatial frequency `k` (scaled by 0.8 at
200 kV and 0.64 at 100 kV), the per-frame Fourier weight is
$q_i(k)=q_1 r^{i-1}$ with $r=\exp[-\text{dose per frame}/(2N_e)]$, normalized so
that $\sum_i q_i^2=1$ at every frequency. The frames are then warped through
the accepted deformation field, weighted by $w_i$, and summed. A second
uniform-weight, non-dose-weighted sum is produced for CTF estimation, where
the high-frequency Thon rings that dose weighting attenuates are needed.
That sum is made first, from the frames as the alignment left them. The dose
weights are then applied to the frames' transforms, which the movie keeps, and
the frames are made from them once more before they are warped: a
deformation that varies over the field does not commute with a filter, so the
order, filter and then warp, is part of the definition of the micrograph.

## The saved motion model

Each corrected movie leaves a binary motion model beside its micrograph: the
frame shifts, the patch trajectories, the polynomial and the five sizes. Its
displacements and positions are in native pixels, whatever grids the
correction worked on, so that particles can later be cut from the movie's own
frames: `extract` and `reextract` with `extractfrommov=yes`, and
`fractionate_model`, read it. A STAR file with the same motion in native
pixels is written for other software.

A model written by an earlier build holds its numbers on that build's scaled
grid and is refused with a message that says so. Micrographs, particle stacks
and everything made from them stay valid. Only the programs that go back to
the movie's frames need the new model: run motion correction again before
extracting or fractionating movie frames in a project that was preprocessed
with an earlier build.

Particles are cut from the frames on the micrograph's sampling.
`mov_sampling=native`, an option for developers, cuts them on the movie's own
sampling instead, in a box of the same extent.

## Implementation

- The sizes of a side: `src/utils/math/simple_magic_boxes.f90`. The motion model and its file:
  `src/main/motion/simple_motion_model.f90`; particles from the frames:
  `src/main/preprocess/simple_particle_extractor.f90`.
- One movie as two arrays, from reading to the sums: `src/main/motion/simple_movie_stack.f90`;
  the workflow of a movie: `src/main/motion/simple_motion_correct_iter.f90`; the repair of
  detector outliers: `src/main/motion/simple_motion_correct.f90`.
- Transforms, shift, dose weights and warp of a stack of frames: `src/main/image/simple_image_fft.f90`,
  `src/main/image/simple_image_geom.f90`, `src/main/image/simple_image_ops.f90`.
- Aligner of all patches and frames of a movie: `src/main/motion/simple_motion_align_batch.f90`,
  with its kernels on rows in `src/main/motion/simple_motion_align_batch_kernels.f90`; the
  Levenberg-Marquardt engine: `src/utils/math/simple_lm_solver.f90`.
- Patch trajectories and deformation model: `src/main/motion/simple_motion_patched.f90`.
- Shared fit for correction, export and extraction: `src/main/motion/simple_motion_correct_utils.f90`.
- Frame weights: `src/utils/math/simple_stat.f90`; dose weighting:
  `src/main/image/simple_image_ops.f90`.
