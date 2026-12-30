# The CTF fit without differential evolution, and what GCtfFind offers

Implemented 2026-12-30 on base `8f25cc495`, in the working tree for the maintainer's review. Two questions of the
maintainer: whether GCtfFind (CUDA, version 1.1.7) holds anything for SIMPLE before preprocessing goes on
the card, and whether the differential evolution can go. The user's page is
[CTF estimation](../../../docs/algorithms/ctf_estimation.md).

## 1. The fit as built

The grid over defocus and phase on the rotational average, its six bins, and the interfaces are unchanged. What
followed the grid, six evolutions of 400 trials and six continuous fits, is now:

1. **A lattice of starts.** Around the best grid point of each bin: whole grid steps to four on either side, times a
   triangular lattice of the two astigmatism components, 0.022 um apart, out to `astigtol`. By default 1026 starts, scored
   in one batch against the spectrum.
2. **A damped Newton fit** of the best start of each of the three best bins, in lockstep on the existing engine
   (`lm_state`). Its parameters are the mean defocus, the two astigmatism components and, when fitted, the phase. The
   phase of the CTF is linear in them, so a table of three columns gives values, gradient and curvature in one pass.
   The curvature includes the kinks of the absolute CTF at its zeros; where it is not positive definite the
   Gauss-Newton matrix takes its place.
3. **Patches** by the same fit over the mean and the astigmatism along the micrograph's angle.

A row holds one pixel of each Friedel pair. The fit draws no random numbers, and `ctf_estimate_fit%new` no longer
reseeds the process. `simple_opt_de` and its settings in `opt_spec` are deleted; the CTF fit was their only client.
The restarted simplex (`simple_opt_simplex`, `simple_opt_subs`, `nrestarts` and `nostart`) went with it: its last client
was the symmetry axis search, until `f5d5f87b7`, and a build with both entities renamed found no other user.
The start limits it alone read went last: `limits_init` of `opt_spec`, `lims_init` of the shift searches and the constant
`SHC_INPL_TRSHWDTH`. On beta-galactosidase the particle rows of `refine3D` (`shc`, `prob`) and `refine2D` (`prob`; `snhc_smpl` and
`snhc` at one thread, four iterations, `trs=5`) are identical before and after.

Changed behaviour:

- The result does not depend on a seed, the file name or the team.
- A patch's bound is on its mean (1 um) and on its astigmatism (twice the larger of `astigtol` and the grid's step), where it was
  1 um on each defocus.
- `ctf_de_*` columns of `preprocess_bench.py` became `ctf_lattice_scores`. Logs of earlier builds still load.

## 2. Measurements

Linux, 96 cores, 12 data sets of 20 micrographs, 5 A, seed 1, against the build with the evolution.

| | Mean defocus difference, median / 95 % / largest | Correlation worse / better by over 1e-4 |
| --- | --- | --- |
| Plain | 0.32 / 4.2 / 64 A | 1 / 0 |
| Phase fitted | 0.71 / 23 / 22280 A | 5 / 8 |
| Patches (surface) | 4.8 / 100 / 286 A | |

- The 22280 A is one apoferritin micrograph without rings (correlation 0.010); the new fit's cost is slightly the better.
- Median `ctfres` of the plain fits 3.475 A against 3.467.
- Patch surfaces of 90 micrographs against an independent, tightly converged solution: median, 90 % and largest
  difference 5.8, 31.6 and 151 A, with the evolution 9.9, 69.9 and 429 A.
- Planted micrographs, strong and ordinary astigmatism, box 512: both fits recover 200 of 200. In the hardest set (box 256,
  `lp=3`, strong astigmatism) a lattice of half a grid step found 78 of 80; four steps and the evolution find 80.
- Seconds a micrograph at eight threads (SLC): refinement 0.822 before, 0.014 now; patches 0.333 before, 0.034 now;
  the whole program 1.12 before, 0.32 now, and 1.46 before, 0.34 now with patches.

Workflows on Linux: `test=stream_preproc` and `test=simulated_workflow suite=6vxx` pass (the second before simplex was
deleted; solve3D's pairwise pose error 0.51 degrees). Tests: `suite=ctf` and `suite=ctf_fit` (planted, 12 fits with strong astigmatism added). Errors planted in the kink
term, the definiteness test, the sign of the basis and the lattice each fail them. A lattice of a single defocus is
not caught by a test; the measurement above is its evidence.

## 3. GCtfFind

It scores coarse and then local grids of parameter pairs on the card and ends with a joint Powell minimisation, 30
steps, that evaluates one candidate at a time without a derivative (`mCGRefine`; the class is named for a gradient it
does not use). Nothing in its search is better than section 1. The one thing SIMPLE has no counterpart for is the detection of the laser's fringes.

**What it does.** The Fourier transform of the amplitude spectrum inside 30 A, whose peaks give pitch and angle of two crossed
lasers. The result is printed and does not enter the fit. It always reports a peak, without a significance. In the
example of its own read-me three of ten micrographs disagree with the other seven, two of them with excellent fits,
though the optics fix the pitch. Its averaged peak divides an index by the wrong dimension (`mFindAvgPeak`), and its
local search covers one quadrant only (`mGLocalSearch`).

**What the fringes do to SIMPLE's fit.** Planted: 32 micrographs a plate, 3072 pixels, 1.3 A, `fit_phshift=yes`; phase
of the plate after [Petrov et al.](https://arxiv.org/abs/2410.11328) (waist = wavelength/(pi NA), NA 0.05 single and
0.08 crossed, 90 degrees on the unscattered beam). Shifts against the same micrographs with a uniform plate:

| Plate | Pitch (1/A) | Defocus, phase at `lp=5` | at `lp=3.5` |
| --- | --- | --- | --- |
| single, focal length 14.1 mm | 1.92e-3 | +26 A, -4 deg | +12 A, -3 deg |
| crossed, 14.1 mm | 1.92e-3 | +21 A, -3 deg | +9 A, -3 deg |
| crossed, 6.5 mm (GCtfFind's pitch) | 4.17e-3 | +53 A, -8 deg | +24 A, -7 deg |
| single, 6.5 mm | 4.17e-3 | +72 A, -11 deg | +37 A, -9 deg |

All 320 fits stayed within 500 A of the truth. The shifts are systematic, and the two oppose each other in the CTF.
Leaving out what is coarser than 12 A (`hp=12`) helps about as much as the finer `lp`; with both, the worst plate shifts by
+17 A and -6 deg. The spread of one fit is about 80 A at `lp=5` and 45 A at 3.5.

**Detection.** On the same micrographs, and on 240 real ones without a laser, height of the largest peak in robust
standard deviations:

- A single micrograph is not enough: right in 19 and 13 of 32 for the two crossed plates, and laser-off peaks reach 21.
- The mean over a session's micrographs is: 20 to 106 with a plate, at most 9.6 without.
- The plain transform can miss the pitch by 5 %, since the fringes change sign from ring to ring. Weighting the spectrum by the
  derivative of the fitted CTF gave the right pitch and angle for all four plates, with lower peaks (7 to 42, against
  at most 6.8 without), so the plain transform detects and the weighted one measures.

**Not ported.** The fit needs no fringe handling at this size of error. A session diagnostic (pitch, angle and
significance from the mean over micrographs) is feasible as above; it would say whether a laser is on and aligned.
Neither was tried on laser-on data: the plates here are simulated, and EMPIAR-13528 is not on this machine. The [phase
policy](../../policies/phase_shift_ctf_policy.md) excludes laser branches unless separately reviewed.
