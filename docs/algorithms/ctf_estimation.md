# CTF Modeling and Estimation

This chapter is for a reader who wants to know how SIMPLE finds the defocus
of a micrograph: which spectrum is fitted, how the search is run, and what
the reported quality numbers mean. The programs are `ctf_estimate` and
`preprocess`, and the numbers quoted are their defaults.

## Problem

Estimate, for each micrograph, the two defoci `dfx` and `dfy`, the angle of
astigmatism `angast`, and optionally the additional phase shift of a phase
plate, from the oscillation pattern (the Thon rings) in the micrograph's
power spectrum. Every later comparison of an image with a reference depends
on these parameters through the contrast transfer function (CTF).

A micrograph is rarely at one defocus. A tilted or bent specimen has a
defocus gradient across the field, so the estimate has two parts: one fit for
the whole micrograph, and a smooth surface of defocus over the micrograph
from which every particle takes its own values.

## Model

The defocus in direction $\theta$ is

$$
d(\theta)=\tfrac12\bigl[d_{fx}+d_{fy}+(d_{fx}-d_{fy})\cos\bigl(2(\theta-\mathrm{angast})\bigr)\bigr],
$$

and with wavelength $\lambda$, spherical aberration $C_s$, phase shift $\phi$
and amplitude-contrast phase $\alpha$, the phase aberration and the CTF at
spatial frequency $s$ are

$$
\begin{aligned}
\chi(s,\theta) &=
  \pi\lambda s^2\bigl[d(\theta)-\tfrac12\lambda^2s^2C_s\bigr]+\phi,\\
\mathrm{CTF}(s,\theta) &= \sin\bigl(\chi(s,\theta)+\alpha\bigr),\qquad
\alpha=\arctan\frac{A}{\sqrt{1-A^2}},
\end{aligned}
$$

where $A$ is the fraction of amplitude contrast, `fraca`. Underfocus is
positive. Defoci are in microns, `angast` is the direction of `dfx` in
degrees from the $x$ axis, and the phase shift is in radians.

The power spectrum of a micrograph is proportional to $\mathrm{CTF}^2$ times
the power of the specimen and of the envelope, on top of a smooth background.
The fit therefore compares the oscillating part of the amplitude spectrum
with $\lvert\mathrm{CTF}\rvert$, and scores the comparison by a correlation,
which does not depend on the unknown scale.

The fit does not work on `dfx`, `dfy` and `angast` directly, because without
astigmatism the angle has no effect and a solver that starts there cannot
move it. It works on the mean defocus $m$ and two components of astigmatism,
$a_1$ and $a_2$:

$$
d(\theta)=m+a_1\cos 2\theta+a_2\sin 2\theta,\qquad
d_{fx}-d_{fy}=2\sqrt{a_1^2+a_2^2},\qquad
\mathrm{angast}=\tfrac12\operatorname{atan2}(a_2,a_1).
$$

The phase $\chi+\alpha$ is linear in $m$, $a_1$, $a_2$ and $\phi$. With the
spectrum $S_p$ at the $n$ pixels $p$ of the fitted band, normalized to zero
mean and unit variance, and $A_p=\lvert\sin(\chi_p+\alpha)\rvert$, the cost
that is minimized is

$$
f(m,a_1,a_2,\phi)=-\frac{\sum_pA_pS_p}{\sqrt{n\sum_pA_p^2}}
+\frac{1}{2N}\left(\frac{d_{fx}-d_{fy}}{\mathrm{astigtol}}\right)^2,
$$

where $N$ is the number of Fourier pixels of the band and `astigtol`, 0.05
microns, is the astigmatism that is expected. The first term is the negated
correlation. The second makes implausible astigmatism cost a little without
forbidding it.

Because $\lvert\sin\rvert$ has the period $\pi$, a spectrum fixes the phase
shift only up to a half turn, and the two solutions have transfer functions
of opposite sign. The window in which the phase is searched picks one of
them.

## Algorithm

### 1. The image that is fitted

For a movie, `preprocess` fits the plain sum of the aligned frames that
motion correction makes for this purpose, without frame weights and without
the exposure filter, which would attenuate the rings at high resolution.
`ctf_estimate` fits the same sum when the project still has it, and the
micrograph otherwise. A micrograph that was imported as such is fitted
directly.

The image is first high-pass filtered at the length of the spectrum box in
Angstrom, that is at `pspecsz` pixels: a spectrum of that box cannot express
lower frequencies. The fitted band runs from the high-pass limit, 30 A, to
the low-pass limit, 5 A, and never beyond the Nyquist limit. The keys are
`hp` and `lp` in `ctf_estimate`, and `hp_ctf_estimate` and `lp_ctf_estimate`
in `preprocess`.

### 2. Tiles

The micrograph is cut into square tiles of $b$ pixels, where $b$ is
`pspecsz`, 512. Along a side of $L$ pixels there are $\lfloor 2L/b\rfloor$
tiles, the first against one edge, the last against the other and the rest
evenly between them, so that neighbours overlap by about half. Each tile is brought to zero mean and
unit variance, and the mean of its edge pixels is subtracted. The tiles are
Fourier transformed, as many at a time as fit in 4 GiB, and what is kept of a
tile is the amplitude of its transform.

### 3. The spectrum of the micrograph

The spectrum is the mean of the tiles' amplitudes, cleaned in two steps. The
row and the column through the origin, which carry the edges of the tiles
rather than the specimen, are replaced pixel by pixel by the median of a
small window. Then a smooth background is subtracted: at every pixel, the
mean of the spectrum over a square window whose side is $\sqrt2$ times the
radius of the high-pass limit in pixels. The disc inside the high-pass limit
is set to zero. What remains is the oscillating part.

When the phase shift is fitted, the spectrum below half the Nyquist frequency
is in addition multiplied by $\sin(\pi g)$, with $g$ the radius as a fraction
of the Nyquist radius. A phase plate moves the first rings toward the origin,
where the background is steepest, and the taper keeps what the subtraction
leaves there from deciding the fit.

Two forms of the spectrum are fitted. The rotational average over rings one
pixel wide, normalized to zero mean and unit variance over the fitted band,
is a 1D spectrum for the first search. The 2D spectrum is normalized in the
same way over the annulus of the band without the row and column through the
origin, and is read as a list of its pixels, one of every Friedel pair, with
the squared frequency and the angle of each.

### 4. Search on the rotational average

The mean defocus is scanned without astigmatism at 200 values, from `dfmin`,
0.2 microns, in steps of a 200th of the range up to `dfmax`, 5 microns. If the
phase is fitted, each defocus is tried with every phase of a grid from
`phshift_min` to `phshift_max` in steps of `phshift_step`, by default 0 to
180 degrees in steps of 10. The score is the Pearson correlation of
$\lvert\mathrm{CTF}\rvert$ with the 1D spectrum over the shells of the band,
and all candidates are scored in one batch. A defocus keeps the best of its
phases.

### 5. Starting points

One best defocus would often sit in a side maximum, where the rings of a
wrong defocus line up with some of the true ones. The range of defoci is
therefore divided into six bins, and the best scan value of every bin is
taken further.

Strong astigmatism smears the rings of the rotational average and can move
its best defocus by several steps. In every bin the cost $f$ is therefore
evaluated on the 2D spectrum at a fixed set of points: the bin's best defocus
and the four scan steps to either side of it, each combined with every point
$(a_1,a_2)$ of a triangular lattice with 0.022 microns between neighbours,
out to `astigtol` from zero. With the default `astigtol` that is 9 defoci
times 19 astigmatisms, 171 points a bin and 1026 in all, scored as one batch.
The phase of each point is the one its bin's defocus kept.

### 6. Refinement

The best point of each of the three best bins is refined over
$(m,a_1,a_2)$, and over $\phi$ too when the phase is fitted. A fit is held
inside a box: the mean defocus within $2\max(\mathrm{astigtol},\Delta)$ of
its start, with $\Delta$ the step of the scan, and inside
`[dfmin, dfmax]`; each component of astigmatism within the same distance of
zero; the phase within 30 degrees of its start, or one grid step if that is
larger, and inside its window. With the defaults the distance is 0.1 microns.

The steps are damped Newton (Levenberg-Marquardt) steps. Because the phase
is linear in the parameters, one pass over the spectrum gives the cost, its
gradient and its matrix of second derivatives. The second derivative of
$\lvert\sin\rvert$ is not defined at its zeros, so it is averaged over 0.1
radians to either side, which keeps the kink at a zero in the curvature.
Where the matrix of second derivatives is positive definite it is used as it
is. Elsewhere the Gauss-Newton matrix of the normalized model takes its
place, scaled by the correlation, and by 0.05 at least. A step solves
$(C+\mu\operatorname{diag}C)\,\boldsymbol\delta=-\mathbf g$ with the damping
$\mu$ starting at $10^{-3}$, and is clipped to the box. A trial point is
accepted when the cost falls by at least a quarter of what the quadratic
model predicted. The damping is halved after a step that achieved more than
three quarters of the prediction and raised after a rejected one.

The three fits advance in lockstep: one pass evaluates the trial point of
every fit that is not done. A fit ends when the predicted or the accepted
decrease falls below $10^{-6}$ of the cost, when the gradient vanishes inside
the box, or after 62 rounds.

### 7. The result

The fit with the highest correlation is the estimate, and the first of equal
ones. It is reported with the larger defocus as `dfx`,

$$
d_{fx}=m+\sqrt{a_1^2+a_2^2},\qquad d_{fy}=m-\sqrt{a_1^2+a_2^2},
$$

and `angast` in $[0,180)$ degrees. `dfmin` and `dfmax` bound the mean
defocus, so `dfx` and `dfy` may lie outside them by half their difference.

The search draws no random numbers. A micrograph has the same fit in every
run, whatever the seed, the worker, the order of the list or the number of
threads.

When the phase is fitted in a window at least 180 degrees wide, less one grid
step, and the fitted phase lies within a step of either end, a warning is
written. The solution a half turn away fits equally well there, and
micrographs may divide between the two, with transfer functions of opposite
sign. The remedy is to centre the window on the phase that is expected.

### 8. CTF resolution

`ctfres` is the resolution to which the fitted model explains the rings that
are observed. The measure follows CTFFIND4 (Rohou and Grigorieff, Journal of
Structural Biology 192, 216 (2015)).

1. The spectrum of step 3, before any taper, is taken. If the sampling is
   finer than 1.4 A, the spectrum is resampled as if the micrograph had 1.4 A
   pixels, so that the rings are spread over the whole box.
2. The mean and standard deviation of the spectrum between the third and
   fourth zeros of the model are measured. The disc inside the high-pass
   limit is set to that mean, values are clipped at 4 standard deviations
   from it, and the spectrum is scaled to unit standard deviation about it.
3. A 1D profile of the model is made along the direction 45 degrees from
   `angast`, kept at least 10 degrees from the axes. Every pixel of the 2D
   spectrum is then assigned to the shell of that profile with the same
   number of CTF extrema inside it and the nearest CTF value. The mean over
   each shell is the observed 1D spectrum. It is an average along the
   elliptical rings of the astigmatic model, where a rotational average would
   blur them.
4. Between successive extrema of the model, the observed values are replaced
   by their ranks while fewer than seven extrema have passed, and scaled
   between their smallest and largest beyond. This removes the decay of the
   amplitudes, which would otherwise dominate.
5. The Pearson correlation of the observed profile with
   $\lvert\mathrm{CTF}\rvert$ is taken in a window that slides along the
   shells and widens with the number of extrema.
6. Starting at a tenth of the shells, the first shell is found at which the
   correlation is below 0.1 after more than three shells above 0.1, or below
   0.5 after more than three shells above 0.5, or below 0.5 in more than
   three of the last five shells.

The resolution of that shell is `ctfres`. It is no finer than the Nyquist
limit of the spectrum it was measured on, which is 2.8 A after the
resampling of step 1, and no coarser than the high-pass limit. A micrograph in which no ring
is explained, which would be reported at the high-pass limit, is reported at
`ctfresthreshold` instead, 50 A by default.

### 9. Ice and astigmatism

`icefrac` compares the ring of crystalline ice at 3.7 A with the Thon rings.
On a rotational average of the spectrum out to the Nyquist limit, the largest
value within 10 shells of 3.7 A and the largest value between the first and
second zeros of the model are found, and each is averaged with its two
neighbours where they are positive. The ratio of the first to the second is
the ice fraction. If `ctfres` is finer than 3.8 A and the ice value is more
than half the other, half the other is subtracted from the ice value first,
because Thon rings reach the ice band then. The value is zero when the
sampling cannot hold 3.7 A, and when the phase shift is fitted.

`astig` is $\lvert d_{fx}-d_{fy}\rvert$ over the mean of the two defoci.

### 10. Patch CTF

With `ctfpatch=yes`, which is the default, a surface of defocus is fitted
when the micrograph has more than two tiles along both sides.

Patches lie at half the density of the tiles, at the centre of every second
tile or midway between two tiles. The spectrum of a patch is the mean of all
tiles' amplitudes with the weight $w=\exp[-(r/b)^2/2]$, where $r$ is the
distance of the tile's centre from the patch's and $b$ the box. Tiles with a
weight below 0.01 are left out. The spectrum is cleaned and normalized as the
micrograph's is, with $b$ the box of step 2.

Every patch fits one number, its mean defocus. The astigmatism, its angle
and the phase are those of the micrograph's fit. All patches start from the
micrograph's mean defocus and are refined in lockstep by the solver of
step 6. The mean stays within 1 micron of the micrograph's and inside
`[dfmin, dfmax]`.

The patches' mean defoci are then regressed onto ten terms in the position
$(x,y)$ of the patch, which runs from $-1/2$ to $1/2$ over the micrograph:

$$
\{1,x,x^2,x^3,y,y^2,y^3,xy,xy^2,x^2y\}.
$$

The polynomial of `dfx` is this surface with half the micrograph's
difference of defoci added to its constant term, and that of `dfy` the
surface with the same half subtracted. The micrograph's fit and the two
polynomials are written to a small text file. When particles are extracted,
each particle takes `dfx` and `dfy` from the polynomials at its centre, and
the angle and the phase from the micrograph.

### 11. What a micrograph leaves

With the micrograph's file name without its extension as `<name>`, the fit
leaves `<name>_ctf_estimate_diag.jpg`, a spectrum that shows the observed
rings in one half and the fitted model in the other, and, with patches,
`<name>_ctf.txt`. The micrograph's row of the project receives `dfx`, `dfy`,
their mean as `df`, `angast`, `phshift`, the correlation of the fit as
`ctf_estimatecc`, `ctfres`, `icefrac`, `astig`, and the paths of the two
files as `ctfjpg` and `ctfdoc`. A micrograph that was imported as such also
gets `<name>_thumb.jpg`, its spectrum beside a thumbnail of the micrograph,
which motion correction writes for a movie.

## Rationale

**Amplitudes, a mean over tiles and a subtracted background.** Averaging many
tiles lowers the noise of the spectrum without lowering its resolution in
frequency, which a 512-pixel box sets. The background and the envelope vary
slowly, the rings do not, so a local mean separates them, and a correlation
after normalization needs neither the scale nor the envelope.

**A scan first.** The correlation as a function of defocus has many side
maxima, one wherever some rings of a wrong defocus coincide with true ones. A
local solver finds the nearest of them. The scan on the rotational average is
cheap enough to cover the whole range densely.

**Six bins and a lattice of astigmatisms.** The rotational average of an
astigmatic spectrum is smeared, and its best defocus can be wrong. Taking the
best of each region of the range, and scoring each on the 2D spectrum with a
set of astigmatisms, makes the true solution reachable when it is not the
best of the scan.

**Components instead of an angle.** In $(m,a_1,a_2)$ the model has no
singular point at zero astigmatism, and the phase is linear in all
parameters, which gives exact derivatives in one pass.

**A box around every start.** The scan and the lattice have already chosen
the basin. The box keeps a fit in it, so the three fits remain three
different candidates.

**A penalty on astigmatism.** At low signal a fit can raise its correlation
by a large astigmatism that follows the noise. The penalty is small against
the correlation of a real spectrum and decides only where the data do not.

**A polynomial over the patches.** A tilted or bent specimen gives a defocus
gradient of a few hundred nanometers across a micrograph. The fit of a single
patch is noisy, because it sees few tiles. A low-order surface through all
patches follows the gradient without passing that noise on to the particles.

**One astigmatism for the micrograph.** Astigmatism belongs to the lens, and
the height of the specimen, which is what changes across a micrograph, moves
both defoci by the same amount. A patch that fitted its own astigmatism would
fit noise: it sees a small part of the signal the micrograph's fit has.

**No random numbers.** A fit that is the same in every run can be compared
between builds, machines and thread counts bit for bit, and a micrograph
never changes its defocus because it was processed in another order.

## Implementation

- The model: `src/main/ctf/simple_ctf.f90`.
- The costs, their gradient and curvature, as kernels on lists of pixels:
  `src/main/ctf/simple_ctf_estimate_cost.f90`.
- Tiles, spectra, search, refinement, patches, CTF resolution and ice:
  `src/main/ctf/simple_ctf_estimate_fit.f90`.
- One micrograph, its files and its row: `src/main/ctf/simple_ctf_estimate_iter.f90`.
- The damped solver: `src/utils/math/simple_lm_solver.f90`.
- The defocus of a particle from the patch polynomials:
  `src/main/strategies/parallelization/simple_extract_strategy.f90`.
