# CTF Modeling and Estimation

## Problem

Estimate, for each micrograph, the defocus pair `(dfx, dfy)`, the
astigmatism angle, and optionally the additional phase shift of a phase
plate, from the oscillation pattern (Thon rings) in the micrograph's power
spectrum. Every downstream comparison of images with references depends on
these parameters through the contrast transfer function.

## Model

The astigmatic defocus in direction $\theta$ is

$$
d(\theta)=\tfrac12\bigl[d_{fx}+d_{fy}+(d_{fx}-d_{fy})\cos\bigl(2(\theta-\mathrm{angast})\bigr)\bigr],
$$

and with wavelength $\lambda$, spherical aberration `Cs`, phase shift $\phi$,
and amplitude-contrast phase $\alpha$, the phase aberration and CTF at
spatial frequency `s` are

$$
\begin{aligned}
\chi(s,\theta) &=
  \pi\lambda s^2\bigl[d(\theta)-\tfrac12\lambda^2s^2C_s\bigr]+\phi,\\
\mathrm{CTF}(s,\theta) &= \sin\bigl(\chi(s,\theta)+\alpha\bigr).
\end{aligned}
$$

Underfocus is positive. The power spectrum of the micrograph is proportional
to $\mathrm{CTF}^2$ times the specimen and envelope power, so the fitting target is
the modulation $\lvert\mathrm{CTF}\rvert$. Because $\lvert\sin\rvert$ is invariant to a sign flip of its
argument, phase windows spanning about `pi` admit sign-opposite equivalent
solutions; a warning is issued when a fitted phase lies at such a window
edge.

## Spectrum construction

The micrograph is tiled with `512`-pixel tiles at half-tile stride (50
percent overlap). The tiles are gathered into one array, each normalized and
edge-averaged to zero, and Fourier transformed a batch at a time; what is
kept of a tile is its amplitude spectrum. The micrograph's spectrum is the
mean over the tiles and a patch's spectrum a weighted sum over them. The
mean tile spectrum then has its central cross damped and a slowly varying background removed:
the background at each pixel is the mean over a square window of side
`~1.4 x` the high-pass radius, computed with a summed-area table. What
remains is the oscillatory part. The spectrum is normalized to zero mean and
unit variance inside the annulus `[hp, lp]` so that the fitting objective is
a correlation rather than a power comparison. The fits read a spectrum as a
row: its values at the pixels of the annulus, one of every Friedel pair,
beside the squared spatial frequency and the angle of each. A rotational average gives a cheaper 1D
spectrum for initialization.

## Algorithm

1. **Coarse 1D search.** Evaluate 200 mean-defocus values on `[dfmin,
   dfmax]` (default 0.2 to 5 um) against the rotational average, and if phase
   fitting is enabled, a grid of phase values at each, all candidates in
   one batch. The score is the centered cosine correlation between
   $\lvert\mathrm{CTF}\rvert$ and the normalized spectrum.
2. **Multi-start selection.** Divide the defocus range into six bins and
   promote the best sample from each bin. A single best start would often
   sit in a narrow basin created by ring aliasing; six starts from distinct
   defocus regions make the global optimum reachable.
3. **Astigmatism search.** The fit does not work on `(dfx, dfy, angast)`,
   because without astigmatism the angle has no effect and a solver that
   starts there cannot move it. It works on the mean defocus $m$ and two
   astigmatism components $a_1,a_2$, with

    $$
    d(\theta)=m+a_1\cos 2\theta+a_2\sin 2\theta,\qquad
    d_{fx}-d_{fy}=2\sqrt{a_1^2+a_2^2},\qquad
    \mathrm{angast}=\tfrac12\operatorname{atan2}(a_2,a_1).
    $$

    In every defocus bin the cost is evaluated on a fixed set of starting
    points: the best sample and the four grid steps to either side of it, since
    strong astigmatism smears the rotational average and can move its best
    defocus, each with a triangular lattice of astigmatisms, 0.022 um between
    neighbours, out to `astigtol`. With the default `astigtol` of 0.05 um that
    is 171 points a bin and 1026 in all, scored as one batch. The objective is

    $$
    \mathrm{cost}=-\operatorname{corr}(P,|\mathrm{CTF}|)
    +\frac{1}{2N}\left(\frac{d_{fx}-d_{fy}}{\mathrm{astigtol}}\right)^2,
    $$

    where $N$ is the number of Fourier pixels in the annulus. The penalty
    regularizes implausible astigmatism without forcing equality.
4. **Local refinement.** The best starts of the three best bins are refined
   together over $(m,a_1,a_2[,\phi])$ by damped Newton steps, the mean defocus
   within $\pm 2\max(\mathrm{astigtol},\mathrm{df\_step})$ of the start, each component within as
   much of zero, and the phase within $\pm\pi/6$ (or one phase step, if larger)
   of the start. The phase
   aberration is linear in these parameters, so one pass over the spectrum
   gives the cost, its gradient and its second derivatives. Where the matrix
   of second derivatives is not positive definite, the Gauss-Newton matrix
   takes its place. A solve stops when its relative decrease falls below
   `1e-6` or its projected gradient vanishes, or after 62 rounds; the record
   counts the solves that end on that bound.
5. **Selection.** The best of the refined solutions is the estimate, the first
   of equal ones. The larger defocus is reported as `dfx`, with its angle in
   $[0,180)$.

The search draws no random numbers: a micrograph has the same fit in every run,
whatever the seed, the worker, the order of the list or the thread count.

## Diagnostics

**CTF resolution.** The spectrum is resampled to at most 1.4 A per pixel and
normalized between the third and fourth zeros. Along the mid-astigmatism
direction, two 1D profiles are formed, the observed spectrum and $\lvert\mathrm{CTF}\rvert$,
both rank-normalized within each half-period so that amplitude decay does not
dominate. A sliding-window Pearson correlation between them is computed with a
window that widens with the density of extrema. Starting at 10 percent of
Nyquist, the first shell at which the correlation drops below 0.1 after three
shells above it, below 0.5 after three shells above it, or below 0.5 in more
than three of the last five shells, defines the resolution to which the
fitted model explains the observed rings.

**Ice fraction.** When the sampling admits 3.7 A, the ratio of the spectrum
amplitude at the crystalline-ice peak (3.7 A, searched within 10 shells) to
the amplitude of the first CTF maximum, each averaged over 3 shells, measures
ice contamination. If the CTF resolution is better than 3.8 A, half the CTF
peak is subtracted from the ice peak to correct for Thon-ring overlap.

**Astigmatism** is reported as $\lvert d_{fx}-d_{fy}\rvert/\operatorname{mean}(d_{fx},d_{fy})$.

## Patch CTF

With `ctfpatch=yes`, local spectra are formed at half the tile-grid density
as Gaussian-weighted mixtures of nearby tiles ($w=\exp[-(r/\mathrm{box})^2/2]$), and
each is fitted for `(dfx, dfy)` alone, holding the angle and the phase of the
global solution. The mean defocus stays within 1 um of the global one, and half
the difference of the two defoci within $\pm 2\max(\mathrm{astigtol},\mathrm{df\_step})$ of it.
The patches' fits are one batch of the same solves, started from the global
solution. The patch values are then regressed onto a 10-term
polynomial in normalized position,

$$
\{1,x,x^2,x^3,y,y^2,y^3,xy,xy^2,x^2y\},
$$

giving a smooth defocus surface that can be evaluated at any particle
coordinate. Tilted or bent specimens produce a defocus gradient of a few
hundred nanometers across a micrograph; the polynomial captures it without
propagating the noise of independent patch fits.

## Implementation

- Model: `src/main/ctf/simple_ctf.f90`.
- Objectives, gradients and curvature, as kernels on rows: `src/main/ctf/simple_ctf_estimate_cost.f90`.
- Spectrum, search, patch fit, diagnostics: `src/main/ctf/simple_ctf_estimate_fit.f90`.
- Per-micrograph driver: `src/main/ctf/simple_ctf_estimate_iter.f90`.
- The damped solver: `src/utils/math/simple_lm_solver.f90`.
