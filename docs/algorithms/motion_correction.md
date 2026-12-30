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
transforms to the grid that `scale_movies` asks for. The scaling takes a fixed
number of frames at a time, bounded in bytes: the rows of a batch are
transformed, only the columns of the scaled grid are kept and transformed, and
the full-size frames are released. From there on the movie is two arrays, the
half transforms of the scaled frames and, once the patches need them, the
frames themselves. The central frame is the fixed reference (frame 1 under the
RELION convention).

A frame must have an even number of pixels on both sides. A movie with an odd
side is refused with an error that names it, before its frames are read.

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

The field of view is tiled into patches of about 200 A on a side (at least
200 pixels after scaling), $n_x=\lfloor\mathrm{width}/(200\,\text{Å})\rfloor$, and the same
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

in normalized patch coordinates with $t$ measured from the fixed frame, so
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
$\sigma=\max(0.01,\mathrm{median}(\lVert r\rVert)/1.17741)$ in scaled pixels.
The divisor converts the median radius to the per-axis standard deviation
for isotropic Gaussian errors. Both coordinates of a shift enter or leave
together. The fit stops when the selection stabilizes or after 20 fits.

## Model acceptance

The acceptance test uses the root-mean-square residual on each axis after
removing the fitted patch offsets. It counts every shift, including those
excluded from the fit. Both axes must
be below 4 pixels (5 under the RELION convention). If not, the patch grid is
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

## Implementation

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
