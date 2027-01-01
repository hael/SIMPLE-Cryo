# Joint fits and the warp's read, on the host

Rejected 2026-12-31 by maintainer decision: "Drop all three" (the whole note closed, the warp keeps its bilinear
read), then "stop the run, delete intermediate files, lets get this one the card instead". Three changes of
method taken from a reading of Warp's source (section 10 of the card plan, `preprocess_card_port.md`, at
`1a6c3b60e`; deleted from it since) were built and judged on the host by the unattended run
`preprocess_joint_fits` on the M5 Ultra (2026-12-31, 00:54 to 07:36; stopped by the maintainer in the fourth
of its five phases):

- **B**, the warped sums read with a prefiltered cubic spline in place of the bilinear read;
- **A**, the patches' motion polynomial fitted to all patches and frames at once;
- **C**, the defocus polynomial fitted to all patches' spectra at once, with one astigmatism.

None is kept. The run took B and A out because each failed gates of its own; C held every gate it reached and
showed no gain. Nothing of the run's code is in the repository. The plan (contract, decisions, judging rules,
file table) is in `c7b33d6f1`, its first form in `1a6c3b60e`. The numbers below are the run's own, from its
journal; they were read at the close, not repeated.

## Decisions

- 2026-12-30, the maintainer: both changes from Warp are tried on the host before the card port ("Both, one
  plan"), with a joint fit of the defocus surface ("worth having a look at for the same reason we consider it for
  the motion. Nothing else"). Decisions on the key (none), the patch model's acceptance, one astigmatism, what
  the cubic read may cost and the keep rules were ruled as recommended ("Take your picks").
- 2026-12-31, the maintainer on a start of the joint fits from the patches' own fits: "I just want the run to
  evaluate whether it is useful since the patch-based implementation is already in-place. I am not married to the
  idea, but if it gives gains I want them." Both starts were built for A and for C.
- 2026-12-31, after the maintainer's review: a part is judged on data it did not fit, by a paired comparison over
  movies with three outcomes and margins stated before the data (accepted: "Accept, draft the spec").
- During the run the reviewer, not the maintainer, replaced the baseline's held-out test (below) and declared the
  thumbnail's thread dependence a failure of the base.

## Data, base and judging

The gallery of the host runs ([the stopped M2 plan](../planned/preprocess_on_card.md), "Gallery and
reproducible runs"): lists B, R, S (as S20
and S40) and C, the first two movies of a list for products and the first five for seconds and for the half
sums. Base `d20a54a3e`: master `a4d7b0a28` with the plan's revision (on origin as `c7b33d6f1` after a rebase).
Release builds without MLX, gfortran 15.3 of the Pixi environment, 30 and 4 threads. A part was held to: the
same bytes where it should change nothing, the same products at 1 and 30 threads, its planted values, the spread
of the base over ten seeds (a field outside it goes to eight seeds a side), the correlation of the even and odd
frames' sums by ring band (to 0.75 of Nyquist, and 0.75 to 0.9), a planted study at three noise levels, the fit
of one half scored on the other half's spectra, and seconds against the floor of two base runs.

## B, the cubic spline read

Held: model and STAR file unchanged on all 10 movies, the thread rule, its truth and edge tests (five planted
faults each fail). What it does to the sums: the sum for the CTF keeps 0.86 to 0.97 of its power at 0.75 of
Nyquist against 0.45 to 0.80 under the bilinear read, and 0.69 to 0.95 against 0.35 to 0.76 at 0.9, as the
transfer of linear interpolation at the gallery's models predicts (0.86 to 0.96).

Failed, and why it is not kept:

- The half sums' correlation does not rise with the amplitude. Base less B over a list's five movies, band 1:
  B +0.00018, R -0.00011, S +0.00018, C +0.00113; band 2: +0.00006, -0.00055, -0.00003, +0.00258 (margin
  0.001). No list is better and C is worse in both bands. The read scales the signal and the noise of a frame
  alike; only the frames' unequal damping is recovered, and the gallery's half sums do not show it.
- `icefrac` rises by 7 to 38 % on every movie and is outside the base's spread on 7. It is the ice band's
  amplitude over the first CTF peak's in the spectrum of the sum, so it follows the read's transfer: the rule
  measured the intended effect. Without it the verdict is the same.
- Seconds: +9 to +31 % of a worker's time without reading at four threads and +7 to +13 % at thirty. The three
  warped steps cost 2.3 to 3.3 times the base's: sixteen taps and a prefilter of every frame.

Not settled by this run: whether a map that reaches beyond 0.75 of the micrograph's Nyquist gains from the
read. Single micrographs' half sums have almost no signal there.

## A, the joint motion fit

One Levenberg-Marquardt state a movie over the polynomial's directions, references frozen within an outer
iteration, from two starts: after today's whole patch search, and from the polynomial of the pixel grid's
shifts without the patches' continuous stage. Held from both starts: the whole frame's drift and the weights
(zero difference), the thread rule, its tests (ten planted faults each fail), and the patch model's acceptance
(25 movies: every decision and count of patches searched is the base's). The two starts end in one model.

Failed from both starts:

- The planted study, at 8 and at 24 seeds. Mean error in native pixels at the three noise levels: base 0.700,
  0.868, 1.639; start from the patches 0.702, 0.927, 1.782; cheap start 0.699, 0.908, 1.708 (margins 0.033,
  0.042, 0.082).
- The base's spread: `intg_rms` of one movie a list is outside it on B, R and C.
- The ring correlation judged nothing: the joint fit raises the half sums' correlation of pure-noise movies in
  band 1 from 0.0015 to between 0.0022 and 0.0030, as much as its gain on the gallery.

The mechanism: a fit that maximises the rows' correlation with references built from the same rows fits noise
in the model's own coefficients, which the patch tracks fit freely and the regression then averages away. The
regression's rejection of outlying shifts is not the cause (the base without it loses nothing, 24 seeds). On
clean fixtures the joint stage does not move from today's model (0.0005 pixel).

## C, the joint defocus surface

Built from both starts (after the patches' fits and their regression; from the micrograph's flat surface with
the patches' own fits removed). At the stop, from both starts: only the CTF document changes among the
products, the micrograph's row keeps its values and the thread rule holds; the planted study is within the
margin at the patch centres and better on the grid to the corners; one half's surface scored on the other
half's spectra is within the margin (+0.000013 against 0.0015) and not better; the half difference does not
fall (mean change +3 % and +2 %, standard error 3 %, where a fall by a tenth was asked); seconds are within
the floor from the first start (the second start's block was not finished). By its rule C would have been
taken out.

Why there is nothing to gain: on the base a patch's fitted mean defocus lies on the regressed polynomial to
0.0002 to 0.0003 micron, a fortieth of the half difference. The regression smooths nothing, so the joint fit
finds the same surface: the held-out score changes in its fourth digit at most (B 0.06843 to 0.06846).

## Measured on the base, of use elsewhere

- Seconds for five movies, a worker without reading, two runs: at four threads B 12.0, R 42.2, S20 20.9, S40
  12.7, C 4.8; at thirty 5.3, 18.2, 8.1, 5.2, 2.2. The floors of R and S40 at four threads are 5 and 10 %.
- The thumbnail (`_thumb.jpg`) differs between 1 to 16 and 17 to 30 threads on this build, by at most 5 of 255
  in about 240 of 525,000 pixels. The image type plans a 2D transform on the team, and this FFTW gives other
  bits at 30 threads for the 512 x 512 box of the display spectrum. Every other product keeps its bytes. Not
  mended.
- A spread over a few seeds does not hold the next seed: the spread of six seeds failed 3 of 400 rows at seeds 7
  and 8, that of eight seeds 1 of 400 at seeds 9 and 10 (`major_grid_um` at a corner of the defocus grid, 0.015
  micron). A held-out test of a spread is no gate; the spread of all seeds is frozen, and a field that fails is
  held to the base's own two sets of seeds first.
- On C, the list without a gain reference, the half sums correlate most without the patch model (0.1290 in band
  1), less with it (0.1281) and least under the spline (0.1269): above half of Nyquist something fixed to the
  detector correlates them, and the ring correlation does not measure the specimen there. A hypothesis, not
  tested.

## What is left of the run

Its clone, builds, runs and noise movies were deleted on 2026-12-31 at the maintainer's word. On the M5,
`~/agent_runs/preprocess_joint_fits` keeps 39 MB: the plan with its journal (`state/plan_at_stop.md`), the
rulings (`spec/rulings.md`), the phases' journals and status files, the tables, the tools and verdict scripts
with their planted cases, the frozen baseline, and the parts as diffs against the base
(`scratch/keep/removed/B.diff`, `A.diff`, `scratch/keep/plants/p2_step1.diff`, `p3_step1.diff`,
`p3_step2.diff`). The run's last phase and its report were not written.
