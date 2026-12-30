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
row: its values at the pixels of the annulus, beside the squared spatial
frequency and the angle of each. A rotational average gives a cheaper 1D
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
3. **Global 2D search.** From each start, differential evolution over
   `(dfx, dfy, angast[, phi])` with a population of 103 and a budget of 400
   trials, within $\pm 2\max(\mathrm{astigtol},\mathrm{df\_step})$ of the start in
   defocus. The six evolutions run in lockstep. Each builds a block of 103
   trials from its population as it stands; the trials of all six are scored
   together; each evolution then takes its trials in their order, a trial
   replacing its member when it is no worse, and tests its tolerance (the
   relative spread of its best and worst costs, `1e-5`) after the block. The
   draws are keyed: each is a function of the run's seed (a constant when
   the run has none), the micrograph's file name, the bin and the draw's
   ordinal, so a micrograph is fitted the same way whatever the worker, the
   order of the list or the thread count. The objective is

    $$
    \mathrm{cost}=-\operatorname{corr}(P,|\mathrm{CTF}|)
    +\frac{1}{2N}\left(\frac{d_{fx}-d_{fy}}{\mathrm{astigtol}}\right)^2,
    $$

    Here $N$ is the number of Fourier pixels in the annulus and `astigtol`
    defaults to 0.05 um. Solutions with $\lvert d_{fx}-d_{fy}\rvert>2\,\mathrm{astigtol}$ are
    rejected outright. The penalty regularizes implausible astigmatism without
    forcing equality.
4. **Local refinement.** Six bounded Levenberg-Marquardt solves in lockstep
   on the same parameters, angle within $\pm 30$ degrees and phase within
   $\pm\pi/6$ of the start. A round evaluates the trial points of all
   solves that have not stopped: the cost with the analytic gradient of the
   normalized correlation (quotient rule) and, as curvature, the
   Gauss-Newton matrix of the normalized model plus the penalty's Hessian. A
   solve stops on its relative decrease or its projected gradient, or after
   62 rounds; the record counts the solves that end on that bound.
5. **Selection.** The best final correlation among the six refined solutions
   is the estimate, the first of equal ones. Axes are ordered and the angle
   canonicalized before publication.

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
each is fitted for `(dfx, dfy)` alone within 1 um of the global solution,
holding angle and phase. The patches' fits are one batch of the same
lockstep solves, started from the global solution. The patch values are then regressed onto a 10-term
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
- Differential evolution: `src/main/opt/simple_opt_de.f90`; the Levenberg-Marquardt engine:
  `src/utils/math/simple_lm_solver.f90`.
