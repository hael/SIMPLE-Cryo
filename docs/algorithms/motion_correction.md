# Reference-free Motion Correction

This chapter is for a reader who wants to know exactly what SIMPLE does to a
movie between reading its frames and writing the micrograph: how the frames
are padded, resampled and trimmed, how the shifts of the frames and of the
patches are optimized, and how the deformation model is built from them. The
programs are `motion_correct` and `preprocess`, and the numbers quoted are
their defaults.

## Problem

A dose-fractionated movie records $n$ frames $I_1,\ldots,I_n$ of one field of
view while the specimen drifts and deforms under the beam. The task is to
find, for every frame, the displacement that registers it with a reference
frame, and to deliver the sum of the registered frames.

The estimate is made in two stages. The first finds one translation per frame
for the whole field of view. The second describes the motion that this
translation leaves by a polynomial that is smooth in position and in time,
fitted to the translations of many small patches. The polynomial is used only
if it reproduces the measured patch translations within a tolerance.
Otherwise the translations of the first stage alone are applied.

No reference image is needed: a frame is registered against the other frames
of its own movie. A movie gives two sums. The micrograph is weighted for the
best signal, by frame and optionally by dose. A second, plain sum is made for
the CTF fit.

## Model

### Shifts

A shift $\mathbf s_f=(s_{f,x},s_{f,y})$ is the translation that registers
frame $f$. The registered frame is

$$
\tilde I_f(\mathbf r)=I_f(\mathbf r-\mathbf s_f),
$$

so what the reference frame shows at $\mathbf r$ is found in frame $f$ at
$\mathbf r-\mathbf s_f$. In Fourier space the shift is a phase ramp,

$$
\tilde F_f(h,k)=F_f(h,k)\,
\exp\left[-2\pi i\left(\frac{h\,s_{f,x}}{n_x}+\frac{k\,s_{f,y}}{n_y}\right)\right],
$$

on a grid of $n_x$ by $n_y$ pixels with Fourier indices $h$ and $k$.

The reference is the central frame, number $n/2$ rounded to the nearest
integer, and its shift is zero. With `mcconvention=first` or `relion` the
shifts are referred to frame 1 instead, after the alignment.

### The five sizes of a frame

A fast Fourier transform is quick only at sizes that are products of small
primes, and few detectors have such sizes: a transform of 3710 pixels can cost
a few times one of 3750. A movie is therefore corrected on grids chosen for
the transform, and the micrograph is delivered on the sampling that was asked
for. Each side of the frame has five sizes, chosen one side at a time. A size
is called efficient here when it is even and a product of 2, 3, 5 and 7 alone.

| Size | Symbol | What it is |
| --- | --- | --- |
| native | $N$ | the frame as it was recorded, or as the EER decoder delivers it |
| padded | $P$ | the smallest efficient size at or above $N$; the size at which a frame is transformed |
| output | $O$ | the even size nearest $sP$, and $P$ at most; the size at which a sum is brought back to real space |
| work | $W$ | the smallest efficient size at or above $O$, and $P$ at most; the size at which the frames are aligned, shifted, weighted and warped |
| micrograph | $M$ | $2\lfloor NO/(2P)\rfloor$, the even number of output pixels that the native frame covers; the size that is written |

The scale $s$ is the native sampling over the sampling asked for with
`smpd_downscale`. It is at most 1, and a scale of 0.99 or more counts as 1.
Without `smpd_downscale` the movie keeps its sampling. A movie that is not
scaled is padded and nothing else: its work and output sizes are the padded
size and its micrograph has the native size.

All of $P$, $W$ and $O$ span the same padded field, so the pixel changes with
the grid. With a native pixel of $a$ Angstrom, a work pixel is $aP/W$ and a
pixel of the output and of the micrograph is $aP/O$, each along its own side.
The two sides have ratios of their own, so a pixel is not exactly square: in
the example below the sides differ by 0.9 percent on the work grid and by
0.03 percent in the micrograph. The project records the asked sampling,
$a/s$, for the micrograph.

The first sample of a frame is the same place on every grid. A position $x$,
counted from 1, on a grid of size $A$ is at $1+(x-1)B/A$ on a grid of size
$B$, and a displacement is multiplied by $B/A$.

As an example, a frame of 3710 by 3838 pixels at 0.885 A, asked for at 1.3 A,
has these sizes.

| Size | Pixels | Pixel in A |
| --- | --- | --- |
| native | 3710 by 3838 | 0.885 |
| padded | 3750 by 3840 | 0.885 |
| work | 2560 by 2646 | 1.2964 by 1.2844 |
| output | 2552 by 2614 | 1.3005 by 1.3001 |
| micrograph | 2524 by 2612 | 1.3005 by 1.3001 |

The plain product of the native size and the scale is 2525.7 by 2612.8, so
the micrograph is a pixel or so smaller. What is cut is the padding and,
because the size is even, less than two pixels of the frame's far edge.

### The objective of the alignment

The same objective is used for the whole frame and for a patch. Let
$F_f(\mathbf h)$ be the Fourier components of frame $f$ of the patch,
$\tilde F_f$ the same components shifted by $\mathbf s_f$, and $w_f$ the
frame weights, which sum to one. The reference of frame $f$ is the weighted
sum of all the other frames,

$$
R_f(\mathbf h)=\sum_{g}w_g\tilde F_g(\mathbf h)-w_f\tilde F_f(\mathbf h),
$$

and the score of the frame is its normalized correlation with that reference
over a band of components with weights $m(\mathbf h)$,

$$
c_f=\frac{\operatorname{Re}\sum_{\mathbf h}m(\mathbf h)\,
      R_f(\mathbf h)\,\overline{\tilde F_f(\mathbf h)}}
     {\sqrt{\sum_{\mathbf h}m(\mathbf h)\lvert R_f(\mathbf h)\rvert^2\;
            \sum_{\mathbf h}m(\mathbf h)\lvert\tilde F_f(\mathbf h)\rvert^2}}.
$$

The aligner raises every $c_f$ by moving $\mathbf s_f$ with the other frames
held, and repeats, because a frame's reference depends on all the other
shifts.

The band runs from a high-pass limit `hp` to a low-pass limit. For the whole
frame, `hp` is a quarter of the shorter output side in Angstrom, and 1000 A at
most. For a patch it is in addition no longer than the patch's own side. The
low-pass limit is `lpstart`, 8 A, and later `lpstop`, 5 A, and never finer
than the work grid can hold. Within the band a component at spatial frequency
$\nu$ is weighted by the square of the envelope $\exp(-B\nu^2/4)$, with
$B=50\,\text{Å}^2$ (`bfac`), so that the noisy high frequencies count less.

### Frame weights

In the alignment of the whole frames the weights follow the scores, so that a
frame that agrees poorly with the others contributes less to the references
and to the micrograph. Negative scores are set to zero. If the largest score
is at least 1.5 times the smallest positive one, the scores are stretched
onto $[0,1]$ by

$$
c_f\leftarrow\frac{\exp\left[(c_f-c_{\min})/(c_{\max}-c_{\min})\right]-1}{e-1},
$$

which gives the frame with the lowest score a weight of zero. The weights are
then

$$
w_f=\frac{\exp[-(1-c_f)]}{\sum_g\exp[-(1-c_g)]}
$$

over the frames with a positive score, and zero for the others. If no frame
has a positive score, every frame gets the weight $1/n$ and a warning is
written. The patches do not have weights of their own: they use the weights
of the whole frames.

### The deformation model

The motion that the whole-frame shifts leave is modeled separately in $x$ and
$y$ as a polynomial that is cubic in time and quadratic in space, with 18
terms:

$$
\begin{aligned}
u_d(x,y,t) &= \sum_{k=1}^{18} c_{d,k}\,\phi_k(x,y,t),\qquad d\in\{x,y\},\\
\phi &\in \{t,t^2,t^3\}\otimes\{1,x,x^2,y,y^2,xy\}.
\end{aligned}
$$

The coordinates $x$ and $y$ run from $-1/2$ at the first native sample to
$1/2$ at the last, so the padding is outside the model's field. The time $t$
is counted in frames from the reference frame, where $\mathbf u=0$ by
construction. The spatial terms describe the doming of the support film under
the beam, and the time terms the fast initial motion and the slower drift
that follows. This is the MotionCor2 model (Zheng et al., Nature Methods 14,
331 (2017)).

The model moves a frame in the same sense as a shift does. After both stages
the registered frame is

$$
\hat I_f(\mathbf r)=\tilde I_f\bigl(\mathbf r-\mathbf u(\mathbf r,t_f)\bigr).
$$

### The exposure filter

When `total_dose` is given, the frames are filtered by the critical-exposure
model of Grant and Grigorieff (eLife 4, e06980 (2015)). The critical exposure
at spatial frequency $\nu$ is $N_e(\nu)=0.245\,\nu^{-1.665}+2.81$ electrons
per square Angstrom, scaled by 0.8 at 200 kV and by 0.64 at 100 kV. With the
dose of one frame $e$, the total dose over the number of frames, frame $i$ is
multiplied by

$$
q_i(\nu)=q_1(\nu)\,r(\nu)^{i-1},\qquad
r(\nu)=\exp\left[-\frac{e}{2N_e(\nu)}\right],\qquad
q_1(\nu)=\sqrt{\frac{1-r^2}{1-r^{2n}}},
$$

so that $\sum_i q_i^2=1$ at every frequency. A frequency is a Fourier index
over the length of the padded field in Angstrom along its axis.

## Algorithm

One movie is corrected by one process, in these steps.

### 1. Reading and repairing the frames

The frames are read, and an EER movie is decoded into fractions. With
`eer_fraction` the fractions hold that many EER frames each. Without it they
are sized so that a fraction carries about `fraction_dose_target`, 1 electron
per square Angstrom, of `total_dose`. EER frames that do not fill a last
fraction are left out and the total dose is lowered by their share.
`eer_upsampling=2` doubles both sides of the decoded frame and halves its
sampling. With `max_dose`, only the frames up to the one in which the
accumulated dose first exceeds it are kept.

A frame must have an even number of pixels on both sides, and a movie must
keep at least two frames. A movie that fails either is refused with an error
that names it.

Every frame is multiplied by the gain reference when one is given. Defective
pixels are then found once for the movie: a pixel is an outlier when its sum
over the frames lies more than 6 standard deviations from the mean of that
sum over the detector, and for an EER movie also where the gain is zero. In
every frame an outlier is replaced by the median of the sound pixels in the
11 by 11 window around it. Where fewer than 85 percent of the window is
sound, it is replaced by a normal draw around the mean of the sound pixels of
the window, bounded by their smallest and largest values, and where the
window has at most one sound pixel, by a draw around the mean of the frame.
Like the start shifts of step 3, these draws depend only on the seed and the
movie.

### 2. Padding and reduction to the work grid

Each frame is brought from the native grid to the work grid by one Fourier
transform. The result is what these four operations give.

1. The mean $\mu_f$ of the frame's $N_x N_y$ pixels is taken.
2. The frame is laid into the low corner of an array of $P_x$ by $P_y$
   pixels, its first pixel on the array's first pixel. The columns above
   $N_x$ and the rows above $N_y$ are filled with $\mu_f$.
3. The array is Fourier transformed and divided by its number of pixels,
   $P_xP_y$, with the phase origin at its centre pixel.
4. The components with $0\le h\le W_x/2$ and $-W_y/2\le k\le W_y/2-1$ are
   kept, and the others are dropped. The components with negative $h$ follow
   from these by Friedel symmetry.

No weight is applied before the cut. The inverse transform of the kept
components on $W_x$ by $W_y$ pixels is the padded frame resampled on the
coarser pixel, with the same mean, and without the detail beyond the new
Nyquist frequency. The padded array itself is never made. The transform of
its constant margin is known in closed form and is added to the transform of
the frame's own rows and columns.

The frames are reduced a few at a time, as many as fit in 4 GiB together with
their transforms, and then released. The number in a batch changes no value.
From here on the movie is one array, the half transforms of the $n$ work
frames, and later a second, the work frames in real space.

### 3. Alignment of the whole frames

The whole padded field is aligned as one patch, read directly from the
frames' transforms. The alignment has a discrete stage, which finds every
shift to a fraction of a pixel on correlation maps, and a continuous stage,
which refines it with derivatives.

**The start.** The reference frame starts at rest. Every other frame starts
at a random shift within half a work pixel along each axis. The draw depends
only on the seed, the movie's file name, the pass, the patch, the frame and
the axis, so a movie has the same start on any machine and with any number of
threads.

**The discrete stage.** The correlation of a frame with its reference at
every trial shift is one inverse Fourier transform, and it is taken on a
coarse grid: the patch cropped in Fourier space to the stop resolution, so
that a pixel of the correlation map is close to half of `lpstop`. The stage
works in pixels of that map. The band weight of a component is

$$
m(\mathbf h)=\beta(\mathbf h)^2\exp(-B\nu^2/2),
$$

where $\beta$ is one inside the band, zero outside it, and has cosine edges
three Fourier indices wide at both ends. There are two sets of weights, one
with the low-pass edge at `lpstart` and one with it at `lpstop`. An iteration
does the following.

1. From the second iteration on, and if the movie has at least 12 frames,
   each axis of the track of shifts is replaced by its least-squares cubic in
   time. A patch in which some frame has no usable signal keeps its track as
   it is.
2. The shift of the reference frame is subtracted from all shifts.
3. Every frame's components are shifted, and their weighted sum is formed.
4. For every frame the product
   $m(\mathbf h)\,R_f(\mathbf h)\,\overline{\tilde F_f(\mathbf h)}$ is
   transformed to a correlation map.
5. The largest value of the map within `trs` of its origin is found. The
   default of `trs` is 20 pixels of the movie, converted to pixels of the
   map. Along each axis, when both neighbours of the peak are lower, the peak
   is moved to the top of the parabola through the three values $a$, $b$ and
   $c$, by $\delta=(a-c)/\bigl(2(a+c-2b)\bigr)$.
6. The frame's shift is moved by the position of the peak, and its score is
   the peak over the normalizer of $c_f$.
7. The frame weights are recomputed from the scores.

The stage starts with the weights of `lpstart`. The first time the track
changes by less than 0.5 map pixels RMSD over an iteration, it changes to the
weights of `lpstop`. The second time, and not before the third iteration, the
stage ends. It ends after 10 iterations in any case, the last of which uses
the weights of `lpstop`. The shifts leave the stage in work pixels.

**The continuous stage.** The second stage works on the patch's own grid,
without the crop. Its band is the Fourier indices between `hp` and `lpstop`
with sharp edges, and every component carries the envelope
$\exp(-B\nu^2/4)$. With a frame's reference held, the score at a further
shift $\mathbf v$ of that frame is a sum of phase ramps,

$$
c_f(\mathbf v)=\frac{1}{D_f}\operatorname{Re}\sum_{\mathbf h}
  T_f(\mathbf h)\,e^{i\,\mathbf q(\mathbf h)\cdot\mathbf v},\qquad
T_f=R_f\overline{\tilde F_f},\qquad
\mathbf q=2\pi\left(\frac{h}{n_x},\frac{k}{n_y}\right),
$$

where $D_f$ is the normalizer of $c_f$, which a shift does not change. The
cost $-c_f$ therefore has a gradient and a matrix of second derivatives in
closed form,

$$
\mathbf g=\frac{1}{D_f}\sum_{\mathbf h}\mathbf q\,
  \operatorname{Im}\bigl(T_fe^{i\mathbf q\cdot\mathbf v}\bigr),\qquad
H=\frac{1}{D_f}\sum_{\mathbf h}\mathbf q\mathbf q^{\mathsf T}
  \operatorname{Re}\bigl(T_fe^{i\mathbf q\cdot\mathbf v}\bigr),
$$

and one pass over the band gives all three.

Each frame's shift is solved by damped Newton (Levenberg-Marquardt) steps. A
step $\boldsymbol\delta$ solves
$(C+\mu\operatorname{diag}C)\,\boldsymbol\delta=-\mathbf g$. The curvature $C$
is $H$ where $H$ is positive definite. Elsewhere it is

$$
C=\frac{\max(c_f,0.01)}{D_f}\sum_{\mathbf h}
  \lvert T_f(\mathbf h)\rvert\,\mathbf q\mathbf q^{\mathsf T},
$$

a matrix that is positive semi-definite at every shift, so that a frame far
from its peak still moves downhill. The damping $\mu$ starts at $10^{-3}$. A
trial shift is accepted when the cost falls by at least a quarter of what the
quadratic model predicted, and $\mu$ is halved when it falls by more than
three quarters of it. A rejected trial multiplies $\mu$ by 4, and each further
rejection in a row by twice as much as the one before. A step is clipped to a
box of 5 movie pixels to either side of the shift the solve started from. A
solve ends when the predicted or the accepted decrease is negligible, after 8
rejections in a row, or after 24 trial shifts.

The stage first scores the shifts that the discrete stage left. It then runs
up to 5 iterations. In an iteration every frame is solved against its own
reference, all frames in lockstep: one round evaluates the trial shift of
every frame that is not done. When the frames are solved, the references are
rebuilt from the new shifts and weights for the next iteration. The frame
weights are recomputed from the scores after every iteration. The stage ends
after the second or a later iteration in which the mean score rose by less
than 0.1 percent and the track changed by less than 0.1 work pixels RMSD. The
shifts and weights of the iteration with the highest mean score are kept, and
the shift of the reference frame is subtracted from all of them.

### 4. Shifting the frames

Every frame's transform is multiplied by the phase ramp of its shift. A shift
in Fourier space is periodic over the padded field: what a frame loses at one
edge it receives from the opposite one, which is padding where the frame was
padded.

### 5. Alignment in patches

The local stage runs when `mcpatch=yes`, which is the default, unless
`algorithm=iso` or the movie gets a single patch.

**The number of patches.** A patch is about 200 A wide, and at least 200
pixels at the asked sampling. Along a side of $N$ native pixels of $a$
Angstrom there are

$$
n_p=\left\lfloor\frac{sN}{\max\bigl(200,\ \operatorname{round}(sN/n_0)\bigr)}\right\rfloor,
\qquad n_0=\max\left(1,\left\lfloor\frac{aN}{200\,\text{Å}}\right\rfloor\right)
$$

patches, and one at least, unless `nxpatch` and `nypatch` give the numbers.
The example frame above gets 12 by 13 patches of 216 by 208 work pixels.

**The layout.** The shifted frames are brought to real space on the work
grid, once. The patches are laid over the native frame's part of that grid,
without the padding. The side of a patch is the field's side over the number
of patches, rounded to an even number and then up to the next size of a table
of transform-friendly sizes. The first patch lies against the low edge of the
field and the last against its high edge. The centres of the others are
spread evenly between them, so neighbouring patches overlap a little where
the rounding made them larger than their share. A patch of a frame is the
window of pixels as it is, without a taper.

**The search.** The two stages of the whole-frame alignment run on all
patches of all frames together. Every patch has its own references, its own
change of band and its own tests of convergence, and a patch that has
converged takes no further part. The frame weights are those of the
whole-frame alignment and stay fixed. The result is, for every patch $p$ with
centre $(x_p,y_p)$, a track $\mathbf d_p(f)$ of shifts relative to the
reference frame. A movie with many patches is aligned in batches of whole
patches whose arrays stay below 4 GiB. The patches are independent, so the
batch size does not change any shift.

### 6. Fitting the deformation model

A patch's track is known only up to a constant, because the whole track
moves with the error of its shift in the reference frame. The fit therefore
gives each patch a free offset $\mathbf b_p$ and minimizes

$$
\sum_p\sum_{f\in K_p}\bigl\lVert\mathbf d_p(f)-\mathbf b_p
  -\mathbf u(x_p,y_p,t_f)\bigr\rVert^2
$$

over the 18 coefficients of each axis and the offsets, where $K_p$ is the set
of frames of patch $p$ that are kept. Only $\mathbf u$ moves the image. The
offset absorbs the arbitrary origin of the measured track.

The offsets are eliminated first. The best offset of a patch is the mean of
its residuals over its kept frames, which amounts to subtracting from each
power of the time its mean over those frames. What is left is a linear
least-squares problem with one 18 by 18 normal matrix for both axes. Time is
counted in units of the movie's length, so that the three powers have
comparable sizes. The matrix is scaled to a unit diagonal and decomposed by
singular values, and singular values below $10^{-10}$ of the largest are set
to zero. Terms that the patches cannot tell apart, such as a quadratic term
and the constant one on a grid of two patches, then share the smallest
coefficients that fit, instead of large ones that cancel. The solution is
corrected once with the residuals it leaves, which removes its rounding error.

Poor tracks are left out by their distance from the fit. The first fit uses
every shift. After each fit the residual of every shift is measured as a
length in the plane, in native pixels whatever grid the correction works on,
and the shifts with

$$
\lVert\mathbf r\rVert\le 4\sigma,\qquad
\sigma=\max\bigl(0.01,\ \operatorname{median}\lVert\mathbf r\rVert/1.17741\bigr),
$$

are kept for the next fit. The divisor turns the median length into the
standard deviation of one axis for errors that are normal and the same in
both. Both coordinates of a shift are kept or left out together. The fitting
stops when the selection no longer changes, and after 20 fits at most.

### 7. Accepting the model

The test is the root-mean-square residual of each axis after the offsets are
removed, over every shift, including those the fit left out. Both axes must
be below 4 pixels of the micrograph, or 5 with `mcconvention=first` or
`relion`. If they are not, the number of patches is halved along both sides
and the patches are aligned and fitted once more, provided at least two
patches remain. If the second fit fails too, the polynomial is discarded and
the whole-frame shifts alone are applied. With `mcpatch_thres=no` the first
fit is always accepted, with a warning when it would have failed.

### 8. The two sums

The sum for the CTF fit is made first, with the weight $1/n$ for every frame
and no exposure filter. Then, when `total_dose` is given, the transform of
every frame is multiplied by its exposure filter. The micrograph is made
last, with the frame weights. Each sum is made in one of two ways.

Without an accepted polynomial, a sum is the weighted sum of the shifted
frames' transforms on the work grid. It is cropped to the output size by
keeping the components with $0\le h\le O_x/2$ and $-O_y/2\le k\le O_y/2-1$,
brought to real space by one inverse transform of $O_x$ by $O_y$ pixels, and
trimmed to its first $M_x$ by $M_y$ pixels.

With an accepted polynomial, a sum is made in real space on the work grid.
Pixel $\mathbf r$ of the sum is

$$
\sum_f w_f\,\tilde I_f\bigl(\mathbf r-\mathbf u(\mathbf r,t_f)\bigr),
$$

where a frame is read between its pixels by bilinear interpolation and a
position outside the array takes the nearest pixel of its edge. Frames with a
weight of zero are skipped. When the exposure filter was applied, the
real-space frames are first made again from the filtered transforms, for the
micrograph. Where the work size is the output size, the warp writes the first
$M_x$ by $M_y$ pixels and that is the sum. Otherwise the warped sum is
transformed once, cropped to the output size as above, transformed back and
trimmed.

In both ways the trim cuts the high side only, so the first pixel of the
micrograph is the first pixel of the frames.

### 9. What a movie leaves

With the movie's file name without its extension as `<name>`, a movie leaves
these files in the output folder.

| File | Content |
| --- | --- |
| `<name>_intg.mrc` | the micrograph |
| `<name>_forctf.mrc` | the plain sum for the CTF fit, which is deleted after that fit |
| `<name>_thumb.jpg` | a power spectrum, half of it from the frames before correction and half after it, beside a thumbnail of the micrograph |
| `<name>_shifts.eps` | the whole-frame and patch tracks, drawn 40 times enlarged; a PDF when Ghostscript is installed |
| `<name>.mmodel` | the motion model, described below |
| `<name>.star` | the same motion for other software |

The micrograph's row of the project receives the paths of these files, the
asked sampling as `smpd`, the micrograph's size as `xdim` and `ydim`, the
numbers of patches, the two residuals of the fit as `gofx` and `gofy`, and
`bid`, the root-mean-square local displacement of the patches over the
frames in pixels of the micrograph, which is zero when the polynomial was not
accepted.

The motion model is a binary file with what a later program needs to repeat
the correction on the movie's frames: the gain reference and how it was
turned, the defective pixels, the dose, the frame weights, the whole-frame
shifts, the patch tracks, the polynomial and whether it was accepted, and the
sizes of the correction. Its
displacements and positions are in native pixels and referred to frame 1,
whatever grids the correction worked on, so that particles can later be cut
from the movie's own frames: `extract` and `reextract` with
`extractfrommov=yes`, and `fractionate_model`, read it. A reader fits the
polynomial again about the frame it needs, with the fit of step 6.

A model written by an earlier build holds its numbers on that build's scaled
grid and is refused with a message that says so. Micrographs, particle stacks
and everything made from them stay valid. Only the programs that go back to
the movie's frames need the new model: run motion correction again before
extracting or fractionating movie frames in a project that was preprocessed
with an earlier build.

Particles are cut from the frames on the micrograph's sampling.
`mov_sampling=native`, an option for developers, cuts them on the movie's own
sampling instead, in a box of the same extent.

## Rationale

**Padding to an efficient size.** Every frame is transformed once at full
size. Padding by a few pixels to a product of small primes can make that
transform a few times faster than it is at an awkward detector size. Filling
the margin with the frame's own mean keeps the mean of the frame and avoids a
step down to zero at the frame's edge.

**Padding on the high side only.** With the frame in the low corner, its
first sample is the first sample of every grid. A position then moves between
grids by a ratio of sizes and nothing else, which is why the saved model can
hold native pixels while the correction works on another grid.

**A work grid apart from the output grid.** The output size follows from the
sampling that was asked for, and is rarely efficient. The frames are aligned
and warped many times, a sum is transformed once, so the frames live on the
nearest efficient size above the output size and only the sums pay for the
awkward one.

**Leaving a frame out of its own reference.** A frame correlates perfectly
with itself. If it were part of its reference, that term would pull its shift
toward the shift it already has, the more so the larger its weight.

**Two stages.** A correlation map finds the peak anywhere within `trs`
without a starting guess, but only on a pixel grid. The continuous stage has
exact derivatives and converges to a small fraction of a pixel, but only from
inside the peak's basin. Each does what the other cannot.

**Two band limits in the discrete stage.** At 8 A the correlation peak is
broad and survives a poor reference. Once the track has settled, the
references are sharp enough for the finer detail at 5 A to add precision
rather than noise.

**A curvature that is always usable.** Away from its peak the correlation is
not concave, and a Newton step with the true second derivatives can point
uphill. The substitute matrix bounds those derivatives at every shift, so a
step with it never overshoots, and scaling it by the score gives it the size
the true matrix has at the peak of a frame that noisy.

**A cubic in time during the discrete stage.** Specimen motion is smooth in
time, while the peak of a single noisy frame is not. Replacing a track by its
cubic keeps one bad peak from entering the next references.

**Free offsets and robust rejection.** A poor shift in the reference frame
moves a whole patch track by a constant, and a fit without offsets would bend
the polynomial to follow it. Measuring the rejection in native pixels makes a
program that fits the saved model again leave out the same shifts.

**The acceptance test.** A polynomial that cannot reproduce the patch tracks
is more likely to be fitting failures of the patch alignment than real
motion. The whole-frame shifts are the safer correction then.

**Filter, then warp.** A deformation that varies over the field does not
commute with a filter. The exposure filter is therefore applied to the
frames' transforms and the frames are made from them again before the warp,
and that order is part of the definition of the micrograph.

**A separate sum for the CTF fit.** The exposure filter attenuates the Thon
rings at high resolution, which the CTF fit needs. The plain sum keeps them.

## Implementation

- The sizes of a side: `src/utils/math/simple_magic_boxes.f90`.
- One movie as two arrays, from reading to the sums: `src/main/motion/simple_movie_stack.f90`;
  the workflow of a movie, the number of patches and the acceptance test:
  `src/main/motion/simple_motion_correct_iter.f90`; the repair of detector outliers:
  `src/main/motion/simple_motion_correct.f90`.
- Padding, transform and crop of the frames, and the inverse of a stack:
  `src/main/image/simple_image_fft.f90`; shift and warp: `src/main/image/simple_image_geom.f90`;
  the exposure filter: `src/main/image/simple_image_ops.f90`.
- The aligner of all patches and frames of a movie: `src/main/motion/simple_motion_align_batch.f90`,
  with its kernels on rows in `src/main/motion/simple_motion_align_batch_kernels.f90`; the
  Levenberg-Marquardt engine: `src/utils/math/simple_lm_solver.f90`.
- The layout of the patches and their tracks: `src/main/motion/simple_motion_patched.f90`.
- The band weights of the discrete stage, the polynomial and its fit, shared by correction, export and
  extraction, and the EER fractions: `src/main/motion/simple_motion_correct_utils.f90`.
- Frame weights: `src/utils/math/simple_stat.f90`.
- The motion model and its file: `src/main/motion/simple_motion_model.f90`; particles from the frames:
  `src/main/preprocess/simple_particle_extractor.f90`.
