# Sizes and samplings in motion correction: padding first, a work grid, a native model, the asked micrograph

Status, 2026-12-30: carried out by an unattended run on the M5 (the maintainer: "I need an autonomous run for
this dev"), launched 2026-12-30 at his word, all six phases, and complete;
[the report](motion_work_grid_report.md) is what the maintainer reads first. Refitted in session onto
`13b81d1c0`, which had replaced the patch fit, and committed the same day at his word (the report's
section 8). Written on `091519a5f`. Base: the copy's head at
the launch, recorded in Progress; nothing is pinned. Supersedes decision 5 of
[the card port](preprocess_card_port.md). Depends on [preprocessing in batches](preprocess_batched.md)
(validated: yes on the gallery). The card port waited for this and starts from it (2026-12-30, Hans: "it needs to be dealt with
before we worry too much about mlx and the card"). Reviewed twice 2026-12-30 and both reviews taken in.
Decisions 4, 6 and 8 are ruled; 1, 3 and 7 go into the run as recommended.

## 1. Why

The user gives `smpd_downscale`; `scale_movies` is the movie's sampling over it, and the scaled frame is
`round2even` of the native size times `scale_movies`. That lands within 0.03 % of the asked sampling, on sizes
nobody chose for their transforms: 2306 = 2 x 1153, 2526 = 2 x 3 x 421, 2612 = 4 x 653. The native sizes are
no better: 3710 = 2 x 5 x 7 x 53, 3838 = 2 x 19 x 101, 8184 = 8 x 3 x 11 x 31. A movie takes one transform a
frame at the native size and two at the scaled size.

The maintainer (2026-12-30): "If a user sets the downsampled sampling distance to 1.3 we should land as closely
as possible to 1.3. However, nothing prevents us to used padding for the calculations to whatever size is the
most efficient to use." And, on the first draft of this note, which left the native frame alone: why not pad in
real space first, before anything else. Nothing prevents it, and it is the first step here.

Measured 2026-12-30 on the M5, ms a frame (programs and logs in `/Users/hael/agent_runs/preprocess_card/probe`).
The reduction is the native transform with its crop, on one host thread; the inverse is at the scaled size
today and at the work size of section 3, on one host thread and on the card (mlx-fortran, warm).

| Movie | Native | Padded | Reduction, today | Reduction, padded | Inverse, today | Inverse, work size | Card, today | Card, work size |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B | 3710 x 3838 | 3750 x 3840 | 117.8 | 27.1 | 58.0 | 13.4 | 5.0 | 0.27 |
| R | 11520 x 8184 | 11520 x 8192 | 191.3 | 130.7 | 44.3 | 22.4 | 6.3 | 0.42 |
| S | 4096 x 4096 | as it is | 22.3 | 22.3 | 54.4 | 12.4 | 4.5 | 0.45 |
| K3, 0.83 Å | 5760 x 4092 | 5760 x 4096 | 80.2 | 50.3 | not run | not run | not run | not run |
| K2 super-resolution | 7420 x 7676 | 7500 x 7680 | 389.8 | 107.4 | not run | not run | not run | not run |

The padding is at most 1.1 % of an axis on these detectors. On the host the reduction is 1.5 to 4.3 times
faster a thread where the native size is poor and the inverse 2.0 to 4.4 times; on the card the inverse is 10
to 19 times faster, which is what lets the frames move there at all. At 30 threads the reduction is 0.6 to
5.9 s and the frames' first inverse 0.5 to 0.9 s of a worker's 9 to 39 s over five movies, so the host's own
gain is bounded; at the stream's four threads a worker the share is larger and not measured.

**What padding cannot do.** A finer Fourier grid does not bring an efficient crop closer to the asked
sampling. A crop to any even size lands within one pixel of it already, 0.03 % on these movies without
padding, and padding by p makes that step finer by 1 + p only. The limit is that the cropped size must be
efficient too: the padded size over the cropped size is then a ratio of products of 2, 3, 5 and 7, and those
ratios are sparse. Searched with padding up to 100 % (`pad_rule.py`): no pair within 0.1 % of 1.3 Å for R, S,
K2 super-resolution and EER at 0.46 Å, the nearest being 0.10 to 0.14 % off; over 3,000 draws of detectors and
scales no pair within 0.1 % in 29 % of them and none within 0.05 % in 53 %. So no single efficient grid lands
on the asked sampling, and the calculations and the output get sizes of their own.

## 2. The contract

**The permanent contract is a native motion field and an exact mapping to its delivered micrograph.** The
transform sizes that estimate the field stay free to change without another change of the file.

An axis at a time: `N` the decoded native size (unpadded, at the recorded EER upsampling), `P` the padded
size, `W` the work size, `O` the Fourier output size before trimming, `M` the delivered micrograph's size;
`s_N` the native sampling. Native units are pixels of the `N` grid, not Å: a recalibrated sampling does not
invalidate a displacement in pixels.

**The origin** is the first sample, at every size. Padding is on the high side, a Fourier crop keeps the first
sample where it is, and the trim from `O` to `M` is on the high side too: a centred trim would move every
particle. So a zero-based position scales by the sizes' ratio. Patch centres and bounds in the code are
one-based. Box corners are zero-based: `window` adds one, and the extractor's centre, the corner plus half
the box, is zero-based until it adds one for `pix2polycoords`.

| Quantity | Work to native |
| --- | --- |
| Whole-frame and local displacement, one component | `d_N = d_W * P/W` |
| RMSD of one displacement component | `r_N = r_W * P/W` |
| Polynomial coefficients of one component | times `P/W`, on the common basis below |
| One-based position (patch centres and bounds) | `x_N = 1 + (x_W - 1) * P/W` |
| Detector outliers, frame weights, reference frame | unchanged |

Native to the micrograph: `d_O = d_N * O/P` and `x_O = 1 + (x_N - 1) * O/P`. Trimming changes the extent, not
the sampling: the ratio is never `M/N`. On B's first axis (`N, P, O, M` = 3710, 3750, 2552, 2524) the two
differ by 1.14 native pixels at the last delivered sample.

**The polynomial is defined on the native field**, with today's normalisation
(`motion_correction_policy.md`, "Residual local motion") on the `N` grid:

```text
u = (x_N - 1) / (N - 1) - 0.5 = (x_W - 1) * (P/W) / (N - 1) - 0.5 = (x_O - 1) * (P/O) / (N - 1) - 0.5
```

The denominator is the native first-to-last sample distance; neither the padded array nor the trimmed
micrograph defines it. The fit, the measured centres, the warp, the model's refit at another reference frame,
the extractor's evaluation and the STAR file use this one basis, so only amplitudes are scaled between grids.

**Each conversion is made once, in one place.** The solvers (`motion_align_batch`, `motion_patched`) and the
warp know work pixels only; of the sizes they take the basis's denominator, the field's extent in work
pixels, `(N - 1) * W/P` an axis, and nothing else. `movie_stack` converts on hand-over: to the model times
`P/W`, to the row and the acceptance test times `O/W`, each from the solver's value and never from the
other's product. The model, its refit and the STAR writer know native pixels only and multiply by nothing.
The extractor converts on load, times `O/P`, for the micrograph's grid. No other routine converts a
displacement or a position.

**The STAR file.** Today's writer multiplies the shifts and the coefficients by `binning`, because the binary
is in scaled pixels. In version 2 it writes the native shifts and the native coefficients as they are: the
binning it reports is nominal and is applied to no number. Spatial units and temporal reference stay
separate: the binary keeps its reference frame, the STAR file subtracts the first frame's drift as now, so
`d_STAR(t) = d_binary(t) - d_binary(1)` and the coefficients are the binary's.

**The fit's residual.** `polyfit_rmsd` is one value a component, in work pixels. The test that is executed is
`r_O = r_W * O/W` a component, each against the existing threshold (4 pixels, 5 for `first` and `relion`),
all below it as today. The row's `gofx` and `gofy` hold `r_O`, their meaning today; the model holds
`r_N = r_W * P/W`. The project's patch motion statistic converts each component to the micrograph's pixels
before the two are combined: there the two axes differ by the landing error only.

**The row's sampling is nominal.** The row's `smpd` and the sums' headers hold the asked sampling, and CTF
fitting is told that value, as today; the pixels are at `s_N * P/O` an axis, within one pixel in `O` of it.
The policy says so; it is not left as what `get_smpd` happens to return.

**The `.mmodel`, file version 2** (the model version stays: the basis's terms are the same). It holds the
decoded native size and sampling with the EER metadata, as now; `P`, `O`, `M` an axis as integers, and `W` as
provenance; the micrograph's nominal sampling; native displacements, coefficients and RMSD an axis; the fitted
patch centres as native positions in floating point, and the bounds as the native positions of a patch's first
and last samples. No `binning`: the ratios are the integers'. A reader replays from the saved sizes and never
reruns the sizing rule, so a later change of the efficient sizes moves nothing in an old project. The STAR
file's one binning value reports the nominal ratio, the asked sampling over the native one; it cannot hold two
axes' ratios and says so in the policy.

**Older files.** Production refuses version 1 with: "Motion model file version 1 uses scaled-grid coordinates.
This build requires version 2, which uses native movie coordinates. Repeat motion correction before extracting
or fractionating movie frames." Extraction from movies and `fractionate_model` need the new model; micrographs,
particle stacks, extraction from micrographs and refinement of existing particles do not. An incompatible model
never takes the missing-model fallback to the micrograph: the message is `motion_model%read`'s own, since
`fractionate_model` reads the model itself before any extractor, and the extractor's fallback stays for an
absent file only. The comparison tool alone reads both versions. The pages for users say what the break means
once padding is in: a repeated motion correction can change a micrograph's size and estimates, so older picks
are checked against the new micrograph, not reused under a replaced model. A converter, if old data sets ever
justify one, is a separate operation.

## 3. The design

- **Padding.** `P` is the smallest efficient size at or above `N`. After gain correction and detector repair
  the frame is padded on its high side with its mean, inside the transform's row and column buffers: the
  frames are not copied. An efficient `N` takes none (S, the first axis of R and K3).
- **Output.** `O` is the even size nearest `P` times `scale_movies`: the asked sampling lands within one pixel
  in `O` (0.005 to 0.035 % on the gallery, 0.014 to 0.030 % today). `M` is the even floor of `N * O/P`, the
  field's share: today's size on S, R's first and B's second axis, two pixels fewer on B's first and R's
  second, never more than four away. The even floor holds in every case: an unscaled movie of even size has
  `O = P` and `M = N`, and an odd native size is refused before any size is made, as today.
- **Work.** `W` is the smallest efficient size from `O` to `P`, and `P` where there is none (an unscaled
  movie before its padding). The padded spectrum is cropped to it, so the
  work grid holds a slightly wider band of the same frames. The whole-frame search, the shift, the inverses,
  the patch search, the dose weights and the warp run on it.
- **Patches** are laid over the native field's extent in work pixels, not over the array: B's 40 padded
  columns are 27 work columns, 13 % of a patch.
- **Weights from physical lengths.** The dose weights and the searches' B-factor weights take a frequency as
  the index over the length in Å: `P * s_N` an axis for whole frames, a patch's own size times the work
  sampling of its axis for patches. `dose_weight_stack` takes one sampling today, the first axis's from the
  stack; the procedure itself changes to take the two lengths. The rule that selects the band is left as it
  is, the same `lpstop` in Å on the first axis and a circle in index space, not one physical disc where the
  pixels are not square: changing it is a scientific decision of its own.
- **Sums.** (Ruling R16, 2026-12-30: where `W` equals `O` on both axes a warped sum is delivered as the warp wrote
  it, without the transform pair.) A completed sum's spectrum is cropped from `W` to `O`, which is exact, inverted once and trimmed on
  the high side to `M`. A sum made in Fourier space is cropped before its one inverse, as today; a warped sum
  takes one forward transform at `W` first. The warp does not write the output grid directly: its bilinear read
  would then fall between samples at every pixel, and a movie with little local motion would lose signal near
  Nyquist that it keeps today.
- **The extractor** shares the stack's padding and crop, replays the saved sizes, and takes the model's
  displacements times `O/P` on the micrograph's grid, or as they are at the full sampling (decision 8).

On the work grid the pixels are not square (up to 0.9 % on the gallery; `work_rule.py`). Every conversion is
an axis at a time and every frequency a physical length, so nothing depends on it.

## 4. Decisions and rulings

1. **The scheme (as recommended).** Padding first, the work grid, the output on the asked sampling. Both
   reviews hold it and the maintainer asked for the run of this development; he has not ruled it in words.
   Alternatives: the work grid without padding (the native transform stays slow); one padded grid with both
   sizes efficient (0.03 to 0.14 % off the asked sampling whatever the padding, section 1).
2. **The efficient sizes.** Even, factors 2, 3, 5 and 7, an axis at a time. Measured: a size with 13 squared
   inverts in 19.7 ms against 8.4 ms beside it, and on Metal sizes above 4096 that are not powers of two are
   slow. The function sits beside `find_larger_magic_box` in `simple_magic_boxes` and neither calls
   it nor searches its table, which admits 11 and 13 and above 12500 returns any even size. The Metal figure
   is the card's, no constraint on the host: the card port measures again.
3. **The hand-overs (the run's form).** The representation first: Phase 1 changes the model's file and units
   at today's sizes, Phase 2 turns on the work grid, Phase 3 the padding, Phase 4 the extractor's mode. The
   driver writes one diff a phase, so a failure is attributable, and one in all; the maintainer reads at the
   end. A phase whose gate cannot be met stops the run before the next one builds on it.
4. **How it is carried out (ruled 2026-12-30: "I need an autonomous run for this dev").** An unattended run
   on the M5 under arun, in a copy of the checkout. It commits nothing.
5. **The baseline.** The card port's ruling, adopted: six seeds of the base, tested on two held-out seeds
   before it is frozen; if the unchanged base fails there, the baseline is made from eight seeds and tested
   on two more, and a second failure stops.
6. **The work sampling (ruled 2026-12-30).** The maintainer's idea was no crop before the motion model is
   fitted; measured, and his ruling: "Doing the MC at full sampling is too expensive." The smallest work size
   is the rule. For the record, one frame's inverse on a host thread at the padded size: B 40.9 ms against
   13.4 at the work size and 58.0 today, S 44.5 against 12.4 and 54.4, R 289 against 22.4 and 44.3; on the
   card 0.65 and 1.06 ms for B and S; pixels and memory 2.1, 3.0 and 10.2 times. The searches stop at
   `lpstop`, 5 Å by default, and select the same indices on either grid (the same `lpstop` in Å on the first
   axis; section 3 says what that band is).
7. **The model's units (as recommended; the maintainer's proposal, the reviews' first point).** "We can select
   a crop factor that suits our calculations, and nevertheless return the motion model in the native sampling
   and the micrograph at the requested downsampling." Section 2 is that contract. It is decided apart from
   any speed-up: the model describes motion in the acquired movie, and a change of transform sizes should not
   change how a reader interprets a saved displacement. The cost is the refusal of older files.
8. **The extractor at the full sampling (ruled 2026-12-30: "I agree with the extractor at full sampling"; its
   key ruled the same day: "Yes, with Phase 4").** An explicit opt-in: `mov_sampling=micrograph|native`,
   default `micrograph`, and `native` only with `extractfrommov=yes`. `reextract` refuses particle scaling
   with movie frames today, and that refusal is where the mode joins.

Defaults taken without a question: no key for the sizes; the row's `smpd` stays the asked sampling; the
gallery's lists, keys and blocks; the floors and caps of `preprocess_compare.py`.

## 5. Not in this plan

- What reads the micrograph later (picking, CTF tiles, boxing): their transforms keep the micrograph's size.
- `tseries=yes`: it makes no real frames.
- The rule that selects the searches' band.
- A converter for version 1 models.
- Aligned buffers for the stack's inverse. Its plans are unaligned; an aligned plan measured 9.9 against 13.4
  ms at 2560 x 2646 in two programs, not a controlled pair. A lead for later.
- Anything on the card.

## 6. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | tests and tools only | every rule once on the base; the comparison's new cases with planted pairs |
| 1 | the model's file and units; every other output within rounding | round-trip, representation and old-file rules |
| 2 | result-changing where `O` is not efficient | round-trip, geometry, quality, image, truth, thread and time rules |
| 3 | result-changing where `N` is not efficient; identical elsewhere | the same, with the landing and padding rules; identity on S against Phase 2 |
| 4 | a new mode behind a key; identical without it | round-trip rule through native extraction; the key's two values and a refusal |
| 5 | none | everything on the final tree; `test=stream_preproc`; the records |

Each phase passes `scripts/check_tree.sh`, the fast gate in Release and in Debug, `test=unit_motion`,
`test=unit_image` and `test=unit_numerics`, and compiles its changed Fortran files with the maintainer's
compiler (Pixi's gfortran 15.3); the close builds the whole tree with it. The Linux gate and a build with MLX
are not the run's: they are made at the read, on the fetched diff, before the hand-over to the maintainer.

## 7. Acceptance

Lists and blocks as in the host run: the first five movies of B, R, S (as S20 and S40) and C; the scientific
block is the first two of each, the timing block all five.

- **Round-trip rule (hard, from Phase 1).** One planted movie in the testers: a rectangular detector whose
  sizes give padding on both axes, unequal `P/W` on the two, a trimmed margin, a drift that is not zero, a
  local field that is not constant, a reference frame that is not the first, and particles near all four
  corners, given as box corners the way the project holds them and taken through the extractor's own entry.
  The planted values are compared through the work grid's solve, the binary model, the STAR file, the
  default extraction and, from Phase 4, the native extraction. An impulse shows that the transforms keep the
  origin: through the crop in Phase 1, and from Phase 3 on a frame that is padded on both axes. Before
  Phase 2 the same movie runs at today's sizes. Each plant fails it: `M/N` for `O/P`; a one-based position
  scaled directly; the first axis's ratio on the second; normalisation by the padded array; the STAR
  writer's old multiplication by the binning kept; the residual converted twice; a rounded centre; a centred
  trim; the wrong temporal reference.
- **Representation rule (Phase 1).** On the scientific block, at the base's seed, every output but the
  `.mmodel` equals the base's within rounding. `--within` returns 0, and a check with fixed bounds, kept in
  the run's scratch and frozen before the first comparison, returns 0 on the plain comparison's table:
  `drift_px`, `local_px` and `total_px` under 1e-4 pixel and `intg_rms` under 1e-3 (guessed; a bound that
  rounding alone exceeds is corrected and reported, never a stop). The model is compared as a field at the
  patch centres, not coefficient by coefficient: the basis's denominator moves by about one part in 10,000,
  and the base's one `binning` hid up to 0.04 % on an axis.
- **Old-file rule.** A version 1 file stops `extract` with `extractfrommov=yes` and `fractionate_model` with
  the message of section 2, written by `motion_model%read`, and neither falls back to the micrograph.
- **Geometry rule.** Acquisition metadata are the base's in every phase. `P`, `W`, `O` and `M` are judged by
  their own rules, not against the base: in Phases 1 and 2 `M` and the row's `smpd`, `xdim` and `ydim` are the
  base's; from Phase 3 the landing rule holds (`O` within one pixel of `P` times the scale, `W` efficient
  between `O` and `P`, `M` the even floor of `N * O/P`), in the size function's tests over a table of
  detectors and on the gallery's records.
- **Quality rule.** (Rulings R18 and R20, 2026-12-30: `drift_px` is taken over the frames that have a weight in
  either run, the others listed as `drift_idle_px` and never judged; the tolerance of the five fields in microns
  is wider by `2 D (|ex| + |ey|)` where the two micrographs' pixels differ by `ex` and `ey`. A list's verdict is
  taken from the table's rows under R13, R14, R19 and R20.)
  `preprocess_compare.py --within baseline.json <base> <candidate>` returns 0 on the
  scientific block. Acceptance, retry and fallback are judged apart from the numbers. Raw offsets are compared
  on corresponding patch grids only; otherwise the field at common physical positions, in the micrograph's
  nominal pixels.
- **Image rule.** (Ruling R19, 2026-12-30: on a list padded on an axis the six `intg_*_edge` fields against the
  base, which wraps where the padded frame holds its mean, are reported and not judged; the interior judges. From
  Phase 4 on a list's products are held to the Phase 3 exit runs, `--identity` where the phase did not touch what
  makes them and `--within` against those runs otherwise, the edge too.)
  Equal sizes: `intg_rms` as today. Sizes that differ: the gate is replaced, not dropped, in
  two parts. In the comparison tool both sums are averaged by area onto one physical lattice over the common
  field and judged there for the interior and for the edge apart: the mean, the normalisation and the
  neighbour correlations at lags 1 and 2 an axis, with tolerances from the baseline's seeds (Phase 0). Area
  averaging is no band-limited mapping, and a Fourier resampler is out of the tool's reach, since the gate
  runs its tests on the standard library only. So the spectrum is judged in the testers: the planted image's
  amplitude by shell in the sum is not below the base's by more than a tolerance, the largest shell
  difference between two sums of the same image (Phase 0). The plant is the warp written straight to the
  output grid; if its loss does not exceed the tolerance, the check gates nothing and the phase stops.
- **Padding rule (Phase 3).** In the testers: a constant frame gives a constant sum with the mean and the
  normalisation kept; a strong gradient, a structure near the edge and motion towards and away from the
  margin recover their planted shifts within today's bounds.
- **Truth rule.** The planted shifts of `suite=motion_alignment`, `motion_patches`, `movie_stack` and
  `particle_extractor` are recovered within the bounds asserted today.
- **Thread rule.** `preprocess_compare.py --thread-identity` returns 0 between 1 and 30 threads.
- **Time rule.** (Ruling R15, 2026-12-30, restates two lines: `worker_s` is judged without the reading of the
  files, as `worker_s - read_s`; where `W` differs from `O` the quantity that must not lose is
  `inverse_s + combined_sums_s`, with `combined_sums_s` reported, and where the two are equal `combined_sums_s`
  must not lose. Their floors are made as below from the base's two runs of a slot.)
  On the timing block at `nparts=1`, with `nthr=4` and with `nthr=30`, two runs each under
  `preprocess_bench.py quiet`. A gain is a drop larger than the timer's floor; a loss is a rise larger than
  it. No list loses on `worker_s` at either thread count. At four threads `inverse_s` gains on B, R, S20 and
  S40 (Phase 2) and `crop_s` on B and R (Phase 3). `combined_sums_s` is not asked to gain: the sums' own
  inverse stays at `O`, and a warped sum takes one more forward transform; it must not lose. Floors: the
  largest difference between two runs of the base (measured, Phase 0), never below 2 % of the base's seconds
  (guessed). The one-thread timings of section 1 support the experiment; they are no claim on the worker.
- **Reported, not gated.** `worker_s`, peak memory, and from the stack's record every movie's sizes and its
  transforms at each.

## 8. Common rules and stop conditions

- No new parameter in Phases 1 to 3; Phase 4's key as ruled. No floor relaxed; comments self-contained;
  formatters on the touched Fortran files only.
- No commit, no push: the driver's diffs are the hand-over. A file outside the table gets a row first, with
  its reason in Progress. A guessed bound never stops the run: it is measured, set, recorded.
- (Ruling R14, 2026-12-30: `astig_cos_um` or `astig_sin_um` outside its tolerance at seed 1 is not a stop by
  itself. The candidate then runs seeds 2 to 8 on that list; if the two builds' means over eight seeds differ by
  at most three of the base's standard deviations the values go into Progress and the run goes on, and if by more
  the phase looks for an axis or a ratio taken for another, fixes it and compares once more, or stops. Ruling R20
  gives the limit a floor: three of the base's deviations or the field's tolerance with its allowance, whichever
  is larger.)
- Stops: the gallery is absent; the round-trip rule cannot be met; the quality rule fails on a list after the
  truth rule passes (a question of method for the maintainer); the baseline fails its held-out test again after
  the rebuild from eight seeds; the image rule's plant does not exceed its tolerance.
- Gates no ruling may waive: the round-trip rule, the old-file rule, the static gate and the fast gate.

## 9. Phases

- **Phase 0, baseline.** Release and Debug builds; the gates of section 6; the baseline
  (seeds 1 to 6, tested on 7 and 8); the timing block twice at each thread count; the floors. The comparison
  compares fields at common physical positions and sums of two sizes, each new case with a planted pair (it
  learns version 2 of the model in Phase 1, with the format); the planted movie of the round-trip rule; the
  amplitude by shell on the base, its tolerance and the plant's loss. The round-trip movie runs on the base read
  with today's conversions, and what the base misses is recorded.
  Exit: every rule's command has run once on the base with its status recorded.
- **Phase 1, the representation.** Version 2 of the `.mmodel` and its conversions at today's sizes (`P = N`,
  `W = O = M`): native units, the saved sizes, centres in floating point, the native-field basis in the fit,
  the warp, the refit, the extractor and the STAR file; the refusal of version 1 in both consumers; the
  comparison reads both versions.
  Exit: the round-trip, representation and old-file rules.
- **Phase 2, the work grid.** The size function and its tests; the reduction to `W`; the sums cropped to `O`;
  the weights from physical lengths; the conversions at the stack's edge now with `P/W` not 1.
  Exit: Phase 2's rules.
- **Phase 3, padding.** The reduction pads in its buffers; patches over the native field; the sums trimmed to
  `M`; the extractor pads and crops as the stack does.
  Exit: Phase 3's rules.
- **Phase 4, the extractor at the full sampling.** The key of decision 8, validated and with its help, each
  value run once and one refused. A box corner is zero-based and so
  is the centre the extractor makes from it, `c_O = corner_O + B_O/2`. That centre scales, an axis at a time:
  `c_N = c_O * P/O`, then `corner_N = c_N - B_N/2`. The value the polynomial takes is one-based, `c_N + 1`,
  the same number as `1 + ((c_O + 1) - 1) * P/O`; scaling `c_O + 1` itself is the plant. The fractional
  centre goes through the integer window and the sub-pixel shift, never a rounded corner. The native box is
  one even, square size and no axis sets it: `B_N` is the even size nearest `B_O` over `scale_movies`, the
  nominal ratio the row's sampling reports. Each axis's exact extent, `B_O * P/O`, is within the landing
  error of it, a fraction of a pixel on the gallery, and the stack's sampling is `s_N` exactly. Stack
  headers, the particles' and stacks' rows and the sampling a reconstruction reads are checked.
  Exit: Phase 4's rules.
- **Phase 5, closing.** The final tree through the gates and `test=stream_preproc`; the scientific and the
  timing block once more on the final tree; the pages for people (`docs/algorithms/motion_correction.md` and
  the break, said as a user needs it); the report `motion_work_grid_report.md` beside this note, with the
  per-phase tables, what is unverified (Linux, a build with MLX, real data downstream), a proposal for the
  skill `simple-main-motion` as text, and what the card port has to measure again on this code.
  Exit: the report; `scripts/check_tree.sh` passes.

### File table

The table guides: a file the work needs beyond its rows gets a row first. Paths are from the root.

| File | What | Phases |
| --- | --- | --- |
| `scripts/tools/preprocess_compare.py`, `scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py`, `docs/guides/preprocess_bench.md` | fields at physical positions and sums of two sizes (0); both versions of the model (1); the sizes as columns (2, 3) | 0, 1, 2, 3 |
| `src/main/commanders/test/simple_test_motion_fixture.f90`, `src/main/motion/simple_movie_stack_tester.f90`, `src/main/motion/simple_motion_model_tester.f90`, `src/main/motion/simple_motion_patched_tester.f90`, `src/main/preprocess/simple_particle_extractor_tester.f90` | the round-trip movie, its plants, the amplitude by shell | 0, 1, 2, 3, 4 |
| `src/main/motion/simple_motion_model.f90` | version 2, native units, the saved sizes, the refusal in its reader | 1, 2, 3 |
| `src/main/motion/simple_movie_stack.f90` | the conversions on hand-over (1); the sizes, the crop and the record (2); the pad and the trim (3) | 1, 2, 3 |
| `src/main/motion/simple_motion_patched.f90`, `src/main/motion/simple_motion_align_batch.f90`, `src/main/motion/simple_motion_correct_utils.f90` | the native-field basis and floating centres (1); the weights from lengths (2); patches over the field (3) | 1, 2, 3 |
| `src/main/motion/simple_motion_correct_iter.f90` | the acceptance test, the row and the patch statistic in the micrograph's pixels | 1, 2, 3 |
| `src/main/image/simple_image.f90`, `src/main/image/simple_image_ops.f90`, `src/main/image/simple_image_fft.f90`, `src/main/image/simple_image_geom.f90`, `src/main/image/simple_image_tester.f90` | the warp's basis (1); the dose weights take the two lengths (2); the reduction pads (3) | 1, 2, 3 |
| `src/utils/math/simple_magic_boxes.f90`, `src/utils/math/simple_math_tester.f90` | the sizes of an axis, a function of its own, tested in the numerics suite | 2, 3 |
| `src/main/preprocess/simple_particle_extractor.f90` | the model's units (1); the stack's sizes replayed (2, 3); the full sampling (4) | 1, 2, 3, 4 |
| `src/main/strategies/parallelization/simple_fractionate_model_strategy.f90`, `src/main/strategies/parallelization/simple_extract_strategy.f90`, `src/main/strategies/parallelization/simple_reextract_strategy.f90` | no fallback on an old model (1); the mode (4) | 1, 4 |
| `src/main/params/simple_parameters.f90`, `src/main/params/simple_parameters_parse.f90`, `src/main/ui/simple/simple_ui_preproc.f90`, `src/main/commanders/simple/simple_commanders_pick.f90`, `docs/reference/programs/extract.md`, `docs/reference/programs/reextract.md` | the key, its validation and its help; the two pages are written by the command reference's script | 4 |
| `src/main/commanders/test/simple_test_fraction_dose_fixture.f90`, `src/main/strategies/parallelization/simple_fractionate_model_tester.f90` | the model's constructor takes the saved sizes: its callers in two more testers (row added in Phase 1) | 1, 2, 3 |
| `AI_notes/policies/motion_correction_policy.md`, `AI_notes/policies/fractionate_model_policy.md` | the contract, in the phase that changes it | 1, 2, 3, 4, 5 |
| `docs/algorithms/motion_correction.md`, `docs/algorithms/fractionate_model.md`, `AI_notes/notes/planned/motion_work_grid_report.md`, `AI_notes/notes/planned/preprocess_card_port.md`, `AI_notes/notes/README.md` | the pages for people, the report, the card port's base and the index | 5 |

## Progress

(one entry a phase)

- 2026-12-30, before any start: the measurements of section 1, in session. In the probe's folder: `size_rule.py`
  and `pad_rule.py` (what one efficient grid reaches, with the padding free), `work_rule.py` (the work grid's
  pixels), `fftw_padfirst.log` and `fftw_staged.log` (the reduction), `fftw_work.log` and `fftw_native.log`
  (the inverse, with the stack's unaligned plan), `probe_run3.log` to `probe_run5.log` (the card).
- 2026-12-30, the review: its source claims were checked and hold (the model's one-based patch geometry and
  version check, the STAR file's native units and first-frame reference, the extractor's refit and its
  fallback when a model is absent, `fractionate_model` reading through the extractor, the normalisation
  `(x - 1)/(n - 1) - 0.5`).
- 2026-12-30, the second review: its source claims hold (the STAR writer's multiplication by the binning,
  the residual a component against 4 or 5 and stored as `gofx` and `gofy`, `fractionate_model` reading the
  model itself, `dose_weight_stack`'s one sampling, the magic-box table) but one: box corners are zero-based
  here (`window` adds one; the extractor marks its centre base 0 and adds one for the polynomial). Phase 4's
  formula was right for that convention and now says so, with the one-based form beside it. Where the plan
  differs from the review's letter: the native box follows the nominal ratio, not an axis.

### Phase 0, the base (2026-12-30, the M5 Ultra, unattended): done

Paths below are under the run's directory `/Users/hael/agent_runs/motion_work_grid` (`R`), its kept scratch
`R/scratch/keep` (`K`).

**Base and builds.** The base is the copy's head at the launch, `35efe8052ed596d7c52e4463027e03d9840a7fc4`
(master with this plan), exported to `K/src_base` and never rebuilt. Apple M5 Ultra, 30 cores, 96 GB; Homebrew
gfortran 16.2.0, CMake 4.5.1; load 3.1 at the start (02:28). Every tree is configured by hand:
`cmake -S <src> -B <tree> -DCMAKE_BUILD_TYPE=<Release|Debug> -DBUILD_TESTS=ON -DNICE=OFF -DUSE_ARCHOPT=ON
-DFORTLS=OFF -DUSE_MLX=OFF -DCMAKE_INSTALL_PREFIX=<tree>`, `make -j12`, `make install`,
`env -u SIMPLE_PATH scripts/run_fast_gate.sh <tree>`, with `.deps/` copied from `~/src/SIMPLE` without `mlx/`.
The base (`K/build_base`, Release): fast gate 0, 15 of 15. The run's `build` (Release) and `build_debug`
(Debug) at the phase's exit: fast gate 0 on both (15 of 15; 12 s and 54 s), `scripts/check_tree.sh` passed (21
checks), `unit_motion` 1132, `unit_image` 1067 and `unit_numerics` 3828 assertions passed on both, and the five
changed Fortran files compile without a warning under the maintainer's compiler (Pixi's gfortran 15.3.0) with the
Release and the Debug flags (`R/scratch/logs/p0_exit.out`, `p0_check_tree.log`, `p0_pixi_build*.log`,
`K/runs/p0_units/`). `unit_motion` costs the fast gate 6.5 s where the base's costs 5.9 s (Debug 12.5 against 11.2).

**Rulings applied here for the first time.** R5 (the run is on the M5 under arun, `uptime` with every timing, no
other checkout touched), R6 (the base is the copy's head, nothing pinned), R7 (no file beyond the table was
needed), R8 (three guessed figures measured and set, below), R9 (the base's seeds and timing block once),
R10 (the gallery has its four folders; the amplitude check's plant exceeds its tolerance), R11 (every tree built
with `-DUSE_MLX=OFF`).

**Files changed.** `scripts/tools/preprocess_compare.py`, `scripts/tests/test_preprocess_bench.py`,
`docs/guides/preprocess_bench.md`, `src/main/commanders/test/simple_test_motion_fixture.f90`,
`src/main/motion/simple_movie_stack_tester.f90`, `src/main/motion/simple_motion_model_tester.f90`,
`src/main/motion/simple_motion_patched_tester.f90`, `src/main/preprocess/simple_particle_extractor_tester.f90`,
and this note. No production source. The phase-start texts are in `K/phase0_start/`.

**The re-read against the head, by routine name.** `src` and `scripts` are the same at `091519a5f` and the head.
The phase notes hold but for these: `smpd_frames` is set in the stack's private `reduce`, not in `new`;
`ifft_stack` makes its plan with `FFTW_ESTIMATE` alone, and the plans flagged `FFTW_UNALIGNED` are those of
`fft_noshift_stack` and `ifft_noshift_stack` (section 5's "its plans are unaligned" is not the code's; nothing
here depends on it); `align_patches` does not use the centres `get_poly4star` returns, the model makes its own
in `add_patches` by the same formulas; the model's `rmsd_fit` is set by `refit_polynomial` only, so the file
that motion correction writes holds zero there; the stored coefficients are the first-frame fit and the extractor
refits at the fixed frame; its `scale` from `binning` is displayed and used nowhere.

**The comparison's two new cases** (`preprocess_compare.py`, 26 tests pass; decisions of the run):

- *Motion at common places, in nominal pixels.* The 5 x 5 grid is fractions of the native field, first to last
  native sample, mapped into each file's own polynomial coordinate; every shift (`drift_px`, `local_px`,
  `export_px`, `total_px`, `raw_patch_px`, the refit residuals) is Angstrom over the sampling of the CTF
  document, which is the row's. For file version 1 a scaled pixel is the native sampling times the sizes' ratio
  of its axis. Two runs must now share what was acquired and asked for (movie, native size and sampling,
  frames, dose, reference frame, and the document's `smpd`, `kv`, `cs`, `fraca`), no longer the scaled size, its
  sampling and `binning`: those are the representation that Phases 2 and 3 change.
- *The patch decision* no longer holds the patch box in pixels: it follows from the grid a run worked on. It is
  accepted or not, the patches an axis, the patches searched. With the box in it the frozen baselines would refuse
  every run of Phases 2 and 3.
- *Sums of two sizes.* Both micrographs are averaged by area onto cells of 8 nominal pixels over their common
  field, the first sample the same place; the edge is the outer 4 cells, 32 nominal pixels (B's 40 padded columns
  are 27 output pixels). For the interior and the edge: `intg_mean` (the means' difference over the first one's
  deviation on the lattice), `intg_norm` (the deviations' ratio less one), `intg_lag1x`, `intg_lag2x`,
  `intg_lag1y`, `intg_lag2y` (the difference of a cell's correlation with its first and second neighbour an axis).
  Where the sizes differ `intg_rms` reads `n/a` and these twelve are held to their tolerances; where they are
  equal `intg_rms` judges as before and the twelve are written with the verdict `reported`.
- *Their floors, set before any candidate.* The method's own difference was measured on one image at two
  samplings: the base's micrographs of B and R against band-limited copies at Phase 3's size and sampling, made
  outside SIMPLE (`K/tools/resample_mrc.cpp`, FFTW; identity to 8e-7; `K/tools/p0_lattice_control.py`,
  `R/scratch/logs/p0_lattice_control.log`). Largest values at cells of 8: mean 1.8e-4, norm 2.6e-3, lag 6.3e-3
  (cells of 4: 3.6e-4, 9.2e-3, 2.1e-2; of 16: 9e-5, 9e-4, 2e-3). Floors, doubled and rounded up: 0.0005, 0.006,
  0.013; caps 0.01, 0.05, 0.1 (guessed). Between two seeds of the base the twelve are 1e-6 to 3e-3 on B, R and
  C, so their tolerances there are the floors; S's edge moves more (table below).
- *Planted pairs* (`TwoGrids` in the tests): one movie with motion along both axes, held on 100 x 90 and on
  80 x 60 pixels, compares as zero, and the same numbers copied unconverted read 0.9 pixel off in the drift and
  0.80 in the local motion; one scene on 200 x 180 and on 198 x 178 pixels passes the lattice, and a brighter, a
  stronger, a smoother sum and one with a margin left in each fail in the field they belong to. Twelve faults
  planted in the tool each fail its tests, the first axis's stretch or unit used on the second among them
  (`K/tools/p0_reader_plants.py`, `R/scratch/logs/p0_reader_plants.log`). The guide has both cases.
- What the lattice cannot see, by construction: it compares statistics, not places, and says nothing above the
  cells' own frequency. A cell's mean by area also weakens a wave of two or three cells by up to 1 % where the
  cell's borders fall between pixels. The testers' amplitude by shell and the round-trip movie hold what it misses.

**The lists.** The first five movies of each folder in bytewise order, the first two as the scientific block
(`K/lists`). `new_project`, `import_movies` and `preprocess` take the keys of the phase notes as they are: no key
was refused and no run of the base warned (`K/runs/*/run_info.txt` holds each command line, `run.log` its output).

**Thread rule on the base: holds.** Seed 1, `nthr=1` against `nthr=30`, scientific block: status 0 on B, R, S20,
S40 and C with the base's reader and with the repository's (`K/tools/p0_thread.sh`, `R/scratch/logs/p0_thread.out`,
`K/tables/thread_base_*.csv`). Peak memory at 30 threads: B 5.8, R 30.8, S20 13.3, S40 7.7, C 2.3 GB.

**The baseline: frozen from six seeds, no rebuild.** Seeds 1 to 6 at 30 threads, `--spread`; the base at seeds 7
and 8 against seed 1 with `--within` returns 0 on all five lists, and the lattice fields of those held-out runs
reach at most 0.68 of their tolerances (`K/tools/p0_baseline.sh`, `R/scratch/logs/p0_baseline.out`,
`K/tables/heldout_*.csv`, `K/tables/baseline_table.csv`). `K/frozen/baseline_<list>.json`, read-only, with
`SHA256.txt`. A movie's tolerance is the larger of the floor and twice its spread; the larger of a list's two:

| Field | Floor | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- | --- |
| `drift_px` | 0.05 | 0.070 | 0.105 | 0.052 | 0.05 | 0.05 |
| `local_px` | 0.05 | 1.97 wide | 5.97 wide | 32.3 wide | 33.0 wide | 2.91 wide |
| `local_rms_px` | 0.05 | 0.30 wide | 0.39 wide | 3.45 wide | 4.14 wide | 0.38 wide |
| `total_px` | 0.05 | 1.97 wide | 5.98 wide | 32.3 wide | 33.0 wide | 2.91 wide |
| `raw_patch_px` | 0.05 | 48 wide | 58 wide | 142 wide | 77 wide | 66 wide |
| `mean_um` | 0.001 | 0.001 | 0.001 | 0.0036 | 0.0033 | 0.0019 |
| `weights` | 0.05 | 0.05 | 0.05 | 0.05 | 0.05 | 0.05 |
| `intg_rms` | 0.13 | 0.69 wide | 0.63 wide | 1.43 wide | 1.49 wide | 0.72 wide |
| `ctfres`, shells | 1 | 5.6 wide | 1 | 40.9 wide | 29.7 wide | 34 wide |
| `intg_mean_in`, `intg_norm_in` | 0.0005, 0.006 | floors | floors | 0.0006, floor | floors | floors |
| `intg_lag*_in` | 0.013 | floor | floor | floor | floor | floor |
| `intg_mean_edge` | 0.0005 | 0.0011 | floor | 0.042 wide | 0.044 wide | 0.0020 |
| `intg_norm_edge` | 0.006 | floor | floor | 0.016 | 0.028 | floor |
| `intg_lag*_edge` | 0.013 | floor | floor | to 0.025 | to 0.026 | floor |

Decisions held by the baseline: B 12 x 13, R 17 x 12, C 6 x 6 patches, accepted; S 11 x 11 on the first movie and
6 x 6 after a retry on the second. The local fields of the base differ by pixels between seeds on every list
(tens of pixels on S at the field's corners): fields marked wide cannot show a change there, and the drift, the
weights, the defocus and the lattice are what the movies at hand can hold.

**The timing block and the floors of the time rule.** Every list's five movies at seed 1, twice at 4 and twice at
30 threads, each under `preprocess_bench.py quiet`, B, R, S20, S40, C and then reversed
(`K/tools/p0_time_block.sh`, `R/scratch/logs/p0_time_block.out`; runs `K/runs/time_base_*`). All 20 slots have a
quiet run; the first slot's first attempt was refused, because comparisons of this run ran beside it, and its
second attempt is the one counted. Seconds of the two runs, and the floor (the larger of their difference and
2 % of their mean), frozen in `K/frozen/time_floors.json`:

| List, threads | `worker_s` | floor | `inverse_s` | floor | `crop_s` | floor | `combined_sums_s` | floor | Peak GB |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B, 4 | 27.56, 27.68 | 0.55 | 3.07, 3.15 | 0.082 | 4.55, 4.53 | 0.091 | 3.98, 4.07 | 0.088 | 5.3 |
| B, 30 | 9.15, 9.89 | 0.74 | 0.62, 0.63 | 0.012 | 0.83, 0.82 | 0.016 | 0.91, 0.91 | 0.018 | 5.4 |
| R, 4 | 84.14, 81.81 | 2.33 | 4.28, 4.26 | 0.085 | 20.07, 20.22 | 0.40 | 7.00, 6.99 | 0.14 | 28.4 |
| R, 30 | 37.33, 40.02 | 2.69 | 0.83, 0.87 | 0.036 | 5.28, 5.27 | 0.11 | 1.47, 1.47 | 0.029 | 28.9 |
| S20, 4 | 35.87, 35.87 | 0.72 | 4.87, 4.89 | 0.098 | 4.48, 4.45 | 0.089 | 1.48, 1.49 | 0.030 | 11.7 |
| S20, 30 | 10.39, 11.51 | 1.11 | 0.83, 0.83 | 0.017 | 1.01, 1.00 | 0.020 | 0.51, 0.49 | 0.019 | 12.9 |
| S40, 4 | 22.17, 19.54 | 2.63 | 2.42, 2.40 | 0.048 | 2.35, 2.40 | 0.048 | 0.74, 0.74 | 0.015 | 6.8 |
| S40, 30 | 6.65, 6.61 | 0.13 | 0.46, 0.45 | 0.009 | 0.51, 0.51 | 0.010 | 0.26, 0.25 | 0.005 | 7.3 |
| C, 4 | 10.37, 10.14 | 0.23 | 0.51, 0.50 | 0.010 | 0.61, 0.62 | 0.012 | 0.95, 0.95 | 0.019 | 2.1 |
| C, 30 | 3.33, 3.35 | 0.067 | 0.11, 0.12 | 0.005 | 0.18, 0.19 | 0.008 | 0.32, 0.32 | 0.006 | 2.2 |

By step, the mean of the two runs in seconds (`K/tables/time_base.csv` has every run, its load and its counts):

| List, threads | input | crop | inverse | patch search | sums | motion | CTF | native, scaled transforms |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B, 4 | 3.2 | 4.5 | 3.1 | 2.9 | 4.0 | 23.9 | 3.8 | 120, 245 |
| B, 30 | 3.3 | 0.8 | 0.6 | 0.9 | 0.9 | 8.4 | 1.1 | 120, 245 |
| R, 4 | 27.2 | 20.1 | 4.3 | 7.6 | 7.0 | 78.9 | 4.0 | 270, 545 |
| R, 30 | 24.0 | 5.3 | 0.9 | 2.3 | 1.5 | 37.3 | 1.3 | 270, 545 |
| S20, 4 | 5.5 | 4.5 | 4.9 | 11.4 | 1.5 | 32.5 | 3.4 | 270, 275 |
| S20, 30 | 2.6 | 1.0 | 0.8 | 3.1 | 0.5 | 9.9 | 1.1 | 270, 275 |
| S40, 4 | 3.9 | 2.4 | 2.4 | 4.4 | 0.7 | 17.5 | 3.4 | 135, 140 |
| S40, 30 | 1.6 | 0.5 | 0.5 | 1.4 | 0.3 | 5.7 | 1.0 | 135, 140 |
| C, 4 | 0.2 | 0.6 | 0.5 | 1.4 | 1.0 | 7.2 | 3.0 | 250, 505 |
| C, 30 | 0.2 | 0.2 | 0.1 | 0.6 | 0.3 | 2.5 | 0.8 | 250, 505 |

At four threads the reduction and the frames' inverse are 28 % of a worker on B, 29 % on R, 26 % on S20 and 23 %
on S40: that share is what Phases 2 and 3 can reach. The loads at the runs' starts were 1.8 to 8.1.

**The round-trip movie** (`planted_movie` in `simple_test_motion_fixture.f90`). A detector of 362 x 238 pixels at
scale 0.72, eight frames, the fourth fixed; a drift of (0.9, -0.5) native pixels a frame; a local field of all
six spatial terms in native pixels on the native-field basis, up to 2 work pixels; frames that fade out over 6
native pixels at the border. A frame shows at a place the scene's point at that place plus the drift and the
local motion there, which is how the sums and the extractor read frames, so the planted values are exact for
both. By section 3's rule, computed outside SIMPLE and without a rounding tie: `P` 378 x 240, `O` 272 x 172,
`W` 280 x 180, `M` 260 x 170, and today's scaled size 260 x 172. Padding and a trim on both axes; `N/S` 1.39231
and 1.38372, `P/W` 1.35 and 1.3333, `P/O` 1.38971 and 1.39535. (364 x 260 at 0.75 was dropped: 273.0 and 195.0
are ties of `round2even`.) The cases, all passing on the base, where a solver's pixel is read as native pixels
by the sizes' ratio of its axis and a place by that ratio from the first sample:

- `movie stack`, `test_round_trip`: the movie's file through `new`, `align`, `shift_frames`, `align_patches` and
  `sum_warped`. Drift and local motion together are the planted ones within 0.15 work pixel over the part of the
  field the patch centres span, a fifth to four fifths along each axis (measured 0.109); the model takes the
  solver's shifts; the patch statistic is the RMS of the offsets the model holds; the warped sum correlates above
  0.98 with the scene at rest (0.9989).
- `movie stack`, `test_origin_kept`: a blob at a native place comes out of `fft_crop_frames` at that place times
  the sizes' ratio from the first sample, within 0.01 pixel, on each axis with its own ratio.
- `motion patches`, `test_round_trip_field`: the frames without their drift, sampled on the work grid, whose
  pixels are not square: the fitted model is the planted field within 0.15 work pixel over the same part of the
  field (measured 0.078; 0.131 over the whole field).
- `motion model`, `test_round_trip_files`: the planted motion handed over, written and read back. The binary file
  gives the drift and, after a refit at the fixed frame, the local motion to 1e-4 pixel (measured 2e-7); the STAR
  file gives both from the first frame, along x to its text's precision, along y to that and the mismatch's share
  of the motion at each place and frame.
- `particle extractor`, `test_round_trip_particles`: four particles as box corners 10 pixels from the micrograph's
  corners through `init_mov` and `extract_particles`. The extractor's drift and polynomial, read at the box's
  centre as the test computes it from the corner, give the planted drift and local motion there in every frame
  to 1e-4 pixel (measured 2e-7). Each particle correlates above 0.999 with the scene's pixels of its box, cut by
  hand from a zero-based corner and sharing only the normalisation (measured 0.99994 to 0.99996); 0.999 refuses
  a particle 0.065 pixel off its place on this scene's band.

Three figures were guessed, measured and set (R8). The stack's track bound of 0.15 was first held over the whole
field and failed at the frame's border, 0.21 work pixel, the same at twenty seeds of the start shifts
(`R/scratch/logs/p0_rt_profile.log`): the 3 x 3 patch model extrapolates there, and the case now holds the bound
where the patches measure and does not judge the extrapolation. The local field was first under one work pixel
and was made 2.5 times stronger before any bound was read against it. The STAR file's polynomial is held to 5.5e-4
pixel beyond 1e-4, which is what six decimals of a coefficient carry through the cube of seven frames (measured
7.7e-5 along x).

**The review of the diff** (a subagent that was given the code and the plan, read only). It found no error in
the conversions, the lattice, or the fixture's reading of the frames against `shift_frames`, `warp_stack_and_sum`
and `extract_ptcl`. Taken from it: the tool's fixture had motion along x only, so the second axis's stretch and
unit were not exercised (motion along y added, three plants more); the STAR polynomial's allowance along y was
the largest over all places (now place by place); the particles' expected boxes came through the extractor's own
window (now cut by hand) under a bound of 0.98 (now 0.999); locals named `scaled` hid the stack's constant
`SCALED` (renamed); two comments held history (rewritten); and the patches' case stood 0.02 from its bound (it
now reads the places the stack's case reads). Left as they are, and to be known: the stack's check that the model
holds the solver's shifts is an identity until Phase 1 puts a ratio between them; the amplitude's reference is
the base's own sum, as section 7 defines it; and no pixel-level check holds the place at which `extract_ptcl`
reads the polynomial. A fault that reads it at the box's corner, 12 pixels off, passes
(`K/plants/p0_extract_centre.py`): it moves the last frame's particle by 0.1 pixel and the weighted sum by less
than the bound sees, and on one frame alone the extractor's own sub-pixel shift of a cut window costs as much
(0.9983 to 0.9999 against an exact expectation). Phase 4 changes that arithmetic and has to hold it where it is
computed.

**What the base misses of section 2, read with today's conversions.** Measured on the round-trip movie: the STAR
file multiplies both axes by one `binning`, the first axis's ratio, so its second axis is off by the two ratios'
mismatch, 0.62 % here: 0.032 native pixel on a local motion of 5.2, and by the same ratio 0.022 on a drift of 3.5
(up to 0.04 % on the gallery). The test allows that mismatch's share of each value and nothing else, and Phase 1
takes the allowance away. By reading: the binary file is in scaled pixels with that one `binning`; the polynomial is
over the scaled array, not the native field, which moves a place by 0.11 % and 0.16 % of the field here (0.39 native
pixel at the last sample, 0.003 pixel of displacement on this field); the centres and bounds are integers of the
scaled grid recomputed by the model, not what the solver fitted; the file's `rmsd_fit` is zero.

**The amplitude by shell** (`movie stack`, `test_amplitude_by_shell`). Twenty-four waves of whole cycles in six
shells from 0.5 to 0.98 of the sum's Nyquist frequency, seen through a local motion of up to 0.45 pixel and summed
by `sum_warped` on 260 x 172 pixels. What the base's sum keeps of each shell, under two motions of one size:
0.933, 0.907, 0.882, 0.856, 0.833, 0.814 and 0.933, 0.906, 0.882, 0.856, 0.832, 0.813. The tolerance is their
largest difference, 0.0012; the test holds a sum to the reference less the tolerance, one-sided. The plant, the
frames on Phase 2's work grid of 270 x 180 and the warp written straight to the 260 x 172 output
(`K/plants/amp_direct.py`), keeps 0.354 less in its worst shell: 295 times the tolerance, so the check gates and
the stop of section 8 does not arise.

**Every new check fails on a planted fault** (one scratch tree a fault, `K/plants/*.py` with their `.diff`,
`K/tools/p0_plants.sh`, `R/scratch/logs/p0_plants.out`): the warp straight to the output (the amplitude); the
reduction's origin moved on one axis (`test_origin_kept` reads 86 pixels, and the stack's round trip fails); the
frames moved by plus their shifts (the round trip reads 5.2 pixels); the STAR file's drift taken from the fixed
frame, the wrong temporal reference (the files' case, eight assertions); the fit normalising y by the frame's
width (the patches' case 1.2, the stack's 1.4 pixels); the extractor normalising y by the micrograph's width (the
particles' shift 0.87 pixel, and a particle's correlation); a box corner counted from one (all four particles'
correlations). The plants were run again on the phase's final text (`R/scratch/logs/p0_plants2.out`,
`p0_plants3.out`), and the instrument's numbers quoted here are from a tree built from it
(`R/scratch/logs/p0_instr_final.log`). The nine plants of section 7 belong to Phase 1, where the rule becomes hard.

**The representation rule's check, frozen.** `K/frozen/representation_check.py` reads the plain table and returns
1 when `drift_px`, `local_px` or `total_px` is not under 1e-4 nominal pixel or `intg_rms` not under 1e-3, or a
patch decision differs. Two runs of the base at seed 1 give zeros and status 0 on every list; seed 1 against seed
2 on C returns 1.

**Every rule's command once on the base** (the base against itself at seed 1, one thread against thirty, unless
said; `K/tools/p0_rules_on_base.sh`, `R/scratch/logs/p0_rules_on_base.log`):

| Rule | Command | Status on the base |
| --- | --- | --- |
| Round-trip | the five cases above in `unit_motion` | pass, with the STAR file's allowance on the second axis |
| Representation | `--within`, and `representation_check.py` on the plain table | 0 and 0 on five lists |
| Old-file | none yet: the base's version is 1, and `read` already throws on any other | not applicable before Phase 1 |
| Geometry | `K/tools/geometry_check.py` (the record's movie, native size and frames; the micrograph's size and the document's `smpd`, `xdim`, `ydim`) | 0 on five lists |
| Quality | `--within` with the frozen baselines, seeds 7 and 8 against seed 1 | 0 on five lists |
| Image | `intg_rms` in `--within`; the lattice on the control and on the held-out seeds; the amplitude by shell | 0; within the floors; pass |
| Padding | none yet: its cases come with Phase 3 | not applicable |
| Truth | `motion_alignment`, `motion_patches`, `movie_stack`, `particle_extractor` of `unit_motion` | pass, Release and Debug |
| Thread | `--thread-identity`, 1 against 30 threads | 0 on five lists |
| Time | the timing block under `quiet` | 20 quiet slots; the floors above |

**Declared and left.** Ghostscript and gnuplot are not installed: the plot of the patch shifts is not converted
and the two `lib_reconstruction` suites that need them were not run. The log of `unit_numerics` holds a line
`FAIL: nan = NaN floor 0.00000` on the base too, with every assertion passed and status 0. `SIMPLE_SEED` does not
reach a unit test's keyed draws: the profile over seeds set the stack's seed in an instrument
(`K/plants/rt_seed.py`).

**Kept for later phases.** `K/build_base` and `K/src_base`; `K/runs/base_<list>_sci_s1_t1` and `_t30` with their
products; the timing runs' records; `K/frozen`; `K/lists`; `K/tools`; `K/tables`; `K/plants`. The products of
seeds 2 to 8, the control's micrographs and the scratch trees were deleted once their numbers were recorded.

**What it means, in short.** The base holds every rule that exists for it, the thread count does not reach its
products, and its own spread is frozen with a held-out test passed. The comparison can now judge a run whose
model and micrograph are on other grids than the base's, the one gap it leaves (the finest detail) is closed by a
tester whose plant fails by a wide margin, and one planted movie with unequal ratios on its two axes runs through
the solve, both files and the extractor. The reduction and the frames' inverse are a quarter of a four-thread
worker.

### Phase 1, the representation (2026-12-30, the M5 Ultra, unattended): done

Paths as in Phase 0's entry: `R` is `/Users/hael/agent_runs/motion_work_grid`, `K` its `scratch/keep`. The base is
`K/build_base`; the phase's start texts are in `K/phase1_start/`.

**What changed.** The motion model is file version 2 and holds native pixels: drift, local offsets, coefficients
over the native field and the fit's residual, with the padded, output, micrograph and work sizes of the correction
and the micrograph's nominal sampling. It holds no `binning`, no scaled size and no patch size in pixels, and its
patch centres and bounds are the positions the solver fitted, in floating point. `motion_model%read` refuses a file
of version 1 with section 2's sentence. The conversions are in two places: `movie_stack` on hand-over (`align` for
the drift, `align_patches` for everything of the patches) and the extractor on load (`prepare_motion` for the
displacements, `evaluate_local_shift_2` for a place). The polynomial's coordinate is one function,
`pix2polycoords(position, extent)`, whose second argument is the distance from the first to the last native sample
in the pixels the position is in; `motion_patched` and `warp_stack_and_sum` are given that extent in work pixels
and know nothing else of the sizes.

**Rulings applied here for the first time.** R3 (the file is version 2 in native pixels; version 1 is refused and
never converted, and production holds no reader of it); R12 (no key: one route).

**Files changed** (21; no file outside the table but its new row): `src/main/motion/simple_motion_model.f90`,
`simple_motion_patched.f90`, `simple_movie_stack.f90`, `simple_motion_correct_utils.f90`,
`simple_motion_correct_iter.f90` (one comment), `src/main/image/simple_image.f90` and `simple_image_geom.f90`,
`src/main/preprocess/simple_particle_extractor.f90`; the testers `simple_test_motion_fixture.f90`,
`simple_movie_stack_tester.f90`, `simple_motion_model_tester.f90`, `simple_motion_patched_tester.f90`,
`simple_particle_extractor_tester.f90`, and by a row added to the file table `simple_test_fraction_dose_fixture.f90`
and `simple_fractionate_model_tester.f90`, which call the model's constructor;
`scripts/tools/preprocess_compare.py`, `scripts/tests/test_preprocess_bench.py`, `docs/guides/preprocess_bench.md`;
`AI_notes/policies/motion_correction_policy.md`, `AI_notes/policies/fractionate_model_policy.md`; this note.
Not edited though the table allows it in this phase: `simple_motion_align_batch.f90`, the image files but the warp,
and the three strategy files.

**Decisions of the run, and where the code made a sentence of the plan read otherwise.**

- *The strategies need no edit for the old-file rule (file table, "no fallback on an old model").* The fallback to
  the micrograph is inside `ptcl_extractor%init_mov` and only for a model file that is absent; a file that is there
  goes to `motion_model%read`, which throws. `fractionate_model` reads the model itself and has no fallback.
- *The representation rule's "every output but the `.mmodel`" (section 7) is read as every output but the model's
  two files.* The STAR file is the model's export and changes with it by section 2 (its second axis, its basis,
  its binning). The rule's check reads neither file as bytes.
- *The model's `smpd` is the micrograph's nominal sampling (section 2).* It was the sampling the crop leaves on the
  first axis. The extractor's particle images now carry the nominal value, as particles cut from the micrograph do.
- *The model no longer makes patch geometry.* `determine_patch_coordinates` is gone; `add_patches` allocates, and
  the stack hands over the solver's centres and limits through `set_patch_geometry`. `set_fit_rmsd` takes the
  residual: the file used to hold zero there.
- *The output size over the work size is one while the sums are made on the work grid.* `movie_stack` has two
  private functions, `native_per_work` (`P/W`) and `mic_per_work` (`O/W`), so that each conversion is written with
  its own ratio now; Phase 2 gives the second its sizes.
- *The extractor's check of an EER movie's sampling after the crop* compared two single-precision routes for
  equality to 1e-10 and would have stopped valid movies once the model stopped holding the crop's sampling (found by
  the review, by arithmetic: 0.6 A at scale 0.75). It now allows 1e-4 of the value; a wrong upsampling is a factor
  of two.
- *Existing assertions restated, none relaxed.* `test_movie_geometry` asserted the scaled size, the crop's sampling
  and `binning` in the model, and a STAR drift multiplied by the binning: it now asserts the four sizes, the nominal
  sampling, a STAR binning that is the nominal ratio, and a STAR drift that is the model's own whatever the binning.
  The binary fixture written by hand in the tester is version 2. Phase 0's allowance for the STAR file's second axis
  is gone: both axes are held to 1e-4 pixel.
- *Rank-deficient patch grids.* With two patches on an axis the least-squares solution of least norm depends on the
  basis, so the field between the patches' centres moves with the basis's denominator, by about 1e-5 of the local
  motion at these sizes (the review's estimate); at the centres it does not. The retry on a halved grid can reach
  such a grid. The gallery's grids are full rank.
- *Not regenerated here:* the tracked indexes under `AI_notes/specification/fortran-indexes/` (the model's public
  procedures changed). Left for the close.

**The comparison reads both versions** (`preprocess_compare.py`, 28 tests). A file of version 2 gives native pixels
over the native field; its micrograph's pixel is the native one times the padded size over the output size. New
planted pairs: one movie held by a file of version 1 and by files of version 2 on two grids compares as zero, and a
version 2 file holding unconverted numbers reads 0.9 pixel off; a frame padded from 400 x 360 to 420 x 378 before
its crop is held by the lattice against the unpadded one. Sixteen faults planted in the tool each fail its tests
(`K/tools/reader_plants.py`, `R/scratch/logs/p1_reader_plants.log`). The record's 'scaled size' is held to the
model's output size for version 2; a micrograph trimmed below its output size waits for Phase 3's records.

**Round-trip rule: met** (`unit_motion`, 994 assertions, Release and Debug). The planted movie of Phase 0, at
today's sizes (`N` 362 x 238, `W = O = M` 260 x 172, ratios 1.39231 and 1.38372):

- `movie stack`, `test_round_trip`: the model's drift, offsets and coefficients are the solver's times the ratio
  of their axis (to 1e-5); a centre and a bound are `1 + ratio * (x - 1)` and no whole pixels; the model's
  residual is the solver's times the ratio, converted once, and the row's is the solver's; the model's stored
  coefficients are the fit of its own offsets at its own centres over the native field, and its refit at the
  fixed frame leaves the residual it holds; the statistic is the RMS of the offsets in the micrograph's pixels;
  drift and local motion read from the model in native pixels are the planted ones within 0.15 work pixel over
  the span of the patch centres; the warped sum is the scene at rest.
- `motion patches`, `test_round_trip_field`: given the native field's extent in work pixels, the solver's
  polynomial is the planted field at native places.
- `motion model`, `test_round_trip_files`: the planted native motion through both files, with five sizes that all
  differ. The binary file returns the bits it was given, centres and bounds included; the STAR file holds the
  drift from the first frame and the polynomial over the native field on both axes to 1e-4 pixel and its text's
  precision, and a binning that is the nominal ratio.
- `particle extractor`, `test_round_trip_particles` and `test_saved_sizes_replayed`: the extractor's shift at a
  box's centre is the planted native motion times the output size over the padded size, at today's sizes through
  `init_mov` with the particles cut and compared, and for a model whose saved sizes pad and trim both axes
  (`P` 378 x 240, `W` 280 x 180, `O` 272 x 172, `M` 260 x 170) through the same loading routines without frames.
- `movie stack`, `test_origin_kept`: unchanged, the impulse through the crop.

The plants of section 7, each a scratch tree built from the final text (`K/plants/p1_*.py` with their `.diff`,
`K/tools/plants.sh`, `R/scratch/logs/p1_plants.out`), each failing the rule:

| Plant of section 7 | Where planted | What failed |
| --- | --- | --- |
| `M/N` for `O/P` | the extractor's ratio on load | the replay of saved sizes, 0.009 pixel |
| a one-based position scaled directly | the stack's centres | the centre check, 0.39 pixel; the model's own refit |
| the first axis's ratio on the second | the stack's drift | the drift's hand-over, 0.013 pixel |
| normalisation by the padded array | the stack's extent for the solver; the extractor's basis | the model's own refit, 1.8e-3; the replay, 0.12 pixel |
| the STAR writer's multiplication by the binning kept | `write_doc`, drift and coefficients | the files case and the geometry case |
| the residual converted twice | the stack's hand-over to the model | the residual's two checks |
| a rounded centre | the stack's hand-over | the centre check, 0.43 pixel; "no whole pixels"; the refit |
| a centred trim | not plantable: nothing is trimmed before Phase 3 | owed by Phase 3 |
| the wrong temporal reference | `write_doc`; the extractor's drift | the STAR drift, 2.7 pixels; the particles |

Four more faults for the phase's other checks fail too: the statistic combined in native pixels, the warp over
half the field, a version 1 file given up without a stop, and a version 1 file taken for an absent one (the
extractor's fallback). `M/N` for `O/P` and the padded array cannot differ from the truth at today's sizes: they are
shown on the model that pads and trims.

**Representation rule: met at the first run** (`K/tools/phase_rules.sh p1 <build> representation`,
`R/scratch/logs/p1_rules.out`, tables `K/tables/p1_*`). The candidate at seed 1 and 30 threads against the base's
run of the same seed, scientific block: `--within` returns 0 and the frozen bounds check returns 0 on B, R, S20,
S40 and C. The largest values over a list's two movies, in nominal pixels:

| List | `drift_px` | `local_px` | `total_px` | `raw_patch_px` | `export_px` | `intg_rms` | CTF fields |
| --- | --- | --- | --- | --- | --- | --- | --- |
| B | 1.6e-7 | 1.7e-7 | 2.4e-7 | 6.0e-7 | 1e-12 | 0 | 0 |
| R | 7.9e-7 | 3.4e-7 | 9.1e-7 | 1.2e-6 | 4e-11 | 2.3e-8 | to 1e-6 um |
| S20 | 1.2e-7 | 7.4e-7 | 7.3e-7 | 1.1e-6 | 2e-11 | 3.4e-10 | to 2e-7 um |
| S40 | 1.2e-7 | 6.1e-7 | 6.1e-7 | 8.6e-7 | 2e-12 | 0 | 0 |
| C | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

The bounds (1e-4 pixel, 1e-3) stand as guessed, with two to three orders to spare: the differences are single
precision's. Eight of the ten micrographs are the base's bytes. `export_px`, the stored polynomial of the two
versions evaluated at the same physical places, agrees to 1e-11: the basis changed and the field did not.
Geometry rule: `K/tools/geometry_check.py` returns 0 on five lists (the micrograph's size and the document's
`smpd`, `xdim`, `ydim` are the base's). Peak memory at 30 threads is the base's (B 5.8, R 30.8, S20 13.4, S40
8.1, C 2.3 GB).

**Thread rule: holds.** `--thread-identity` between the candidate at one thread and at 30, seed 1: 0 on five lists.

**Old-file rule: met** (`K/tools/old_file_rule.sh`, `R/scratch/logs/p1_old_file_rule.out`). On a copy of the base's
project of C, whose models are version 1, with picks made by the base: the new build's `extract` from the
micrographs works; `extract extractfrommov=yes` and `fractionate_model` each stop with status 1 on the sentence of
section 2, written by `motion_model%read`; the first prints no warning of an absent model and writes no particle.
The same script returns 1 on the base build, which reads version 1
(`R/scratch/logs/p1_old_file_rule_on_base.log`). In the testers a forked reader and a forked `init_mov` each stop
on a version 1 file. The sentence itself is held by the script, not by a tester: a stop ends a tester's process.

**Beyond the plan's rules: extraction from the real movies' frames against the base** (`K/tools/extract_compare.sh`,
`R/scratch/logs/p1_extract_compare.out`). The base and the new build each extract, from their own run of a list
and at the boxes the base picked, with `SIMPLE_SEED=1` and one thread; the stacks are compared image by image
against a bound of 1e-3 of an image's deviation, set before the comparison.

| List | Particles | Largest RMS difference over an image's deviation |
| --- | --- | --- |
| C (unscaled) | 70 of 324 pixels | 0 (the same bytes) |
| B (ratios 1.4687 and 1.4694) | 87 of 560 pixels | 1.5e-6, the second movie's the same bytes |
| S20 (EER, ratio 1.776) | 57 of 480 pixels | 3.4e-5 |

Without a seed two extractions of one build differ by 1.6 % of an image's deviation on C: the extractor's repair
draws from the process's stream. The base's stacks are kept in `K/runs/extract_base_<list>` with the picks in
`K/runs/picks_<list>`.

**The review of the diff** (a subagent given the code and section 2, read only). Section 2 holds in the code as
written: the hand-over, the one basis in fit, warp, refit and extractor, the STAR file, and the file's layout in
writer, reader, the tester's hand-written fixture and the comparison agree record for record; no other consumer of
the old fields is left; a model that cannot be read cannot reach the fallback. Taken from it: the EER check above;
a tester for the extractor's stop on a version 1 file; the files case's sizes made all different, so that the work
size cannot stand for the output size; the planted ratio passed into the shift check and not read from the object
under test; a comment that had ended up over the wrong procedure; "today" taken out of the policy. Left: the
skill `simple-main-motion` still states scaled-grid pixels, the STAR conversion and "4 scaled pixels"; skills are
not edited by the run, and its text goes into the report.

**Exit gates** (`K/tools/p1_final.sh`, `R/scratch/logs/p1_exit.out`, `p1_pixi.out`). Release and Debug rebuilt, no
warning; fast gate 0 on both (15 of 15; 12 s and 54 s); `scripts/check_tree.sh` passed; `unit_motion` 994,
`unit_image` 1067, `unit_numerics` 3828 assertions on both builds; the 15 changed Fortran files compile without a
warning under gfortran 15.3 with both sets of flags.

| Exit item of Phase 1 | How it was met |
| --- | --- |
| Round-trip rule | the testers' cases pass; eight of section 7's nine plants fail them, the ninth owed by Phase 3 |
| Representation rule | `--within` 0 and the frozen bounds check 0 on five lists, at the first run |
| Old-file rule | the script returns 0 on the new build and 1 on the base; two forked tester cases |

**Kept for later phases.** `K/runs/p1_<list>_sci_s1_t30` with their products (the phase's exit at seed 1);
`K/tools/phase_rules.sh`, `old_file_rule.sh`, `extract_compare.sh`, `stack_compare.py`, `plants.sh`,
`reader_plants.py`; `K/plants/p1_*`.

**What it means, in short.** A saved displacement now means the same thing whatever grid estimated it, and every
product but the model's two files is the base's to single precision, on five lists and through extraction from
frames. The solvers and the warp still work on today's grid; Phase 2 can change that grid by changing two ratios
and the sizes handed to the model.

### Phase 2, the work grid (2026-12-30, the M5 Ultra, unattended): done under rulings R13 to R17, the quality rule's verdict on S20 recorded

Paths as before: `R` is `/Users/hael/agent_runs/motion_work_grid`, `K` its `scratch/keep`; the base is
`K/build_base`; the phase's start texts are in `K/phase2_start/`. The phase stopped at 06:30 on the quality rule
(ruling R10) with its code complete and its tree left as it was (`K/phase2_stop/` holds those texts). At 07:20 the
maintainer ruled (R13): "Go on to Phase 3"; the shift is recorded, not a stop. The phase was then closed as R16
says, with one change to the code and the time rule as R15 restates it. Nothing was added to get past the rule
that failed: its verdict stands below as it was found.

**The quality rule's verdict on S20, and the stop.**
`preprocess_compare.py --within K/frozen/baseline_S20.json <base> <candidate>` returns 1 on the
scientific block of S20 at seed 1 (`K/tables/p2_within_S20.csv`; runs `K/runs/base_S20_sci_s1_t30` and
`K/runs/p2_S20_sci_s1_t30`, kept with their products). One field of 66 is outside: `astig_cos_um` of the second
movie (`FoilHole_13483261...`, the movie whose patches are accepted on 6 x 6 after a retry), 0.00472 um against
its tolerance of 0.00376 um. The truth rule passes, so this is ruling R10's stop and section 8's question of
method. The comparison was run once, on the final text, and is not run again; no tolerance is moved.

What the files on disk say about that field (read after the verdict; it changes nothing of it):

| Run, second movie of S20 | `dfx` um | `dfy` um | angle | `astig_cos_um` | `astig_sin_um` | `ctfres` A | `ctfcc` |
| --- | --- | --- | --- | --- | --- | --- | --- |
| base, seed 1 | 0.94337 | 0.94208 | 35.6 | +0.0004 | +0.0012 | 3.06 | 0.1504 |
| base, seeds 2 to 6 | 0.94315 to 0.94495 | 0.93764 to 0.94065 | 140 to 147 | +0.0008 to +0.0023 | -0.0063 to -0.0034 | 2.80 to 3.06 | 0.1485 to 0.1509 |
| base, seeds 7 and 8 | 0.94491, 0.94356 | 0.94008, 0.94200 | 159, 101 | +0.0036, -0.0014 | -0.0032, -0.0006 | 3.11, 3.06 | 0.1512, 0.1517 |
| candidate, seed 1 | 0.94547 | 0.93738 | 154.7 | +0.0051 | -0.0062 | 2.80 | 0.1501 |

The movie's astigmatism is a few nm at 0.94 um of defocus and its angle is not determined: the base's own seeds
put it at 36, 101 and 140 to 159 degrees. The tolerance is twice the largest difference from seed 1 over seeds 2
to 6 (0.00188 um); seed 7, held out in Phase 0, sits at 0.00318. The candidate's value is 0.0015 um beyond the
largest of the base's eight seeds; its `dfx` and `dfy` are 0.5 and 0.3 nm outside their ranges. The same movie at
40 fractions (S40), the first movie of S20 and every field of B, R, S40 and C are inside.

Ruling R13: the verdict stays in the record, the frozen baseline is not rebuilt, no tolerance moves, and it ends
no phase. The shift is real, about 2 nm, its cause is not known and it is not searched for in this run. Ruling
R14's table, from the CTF documents of the base at seeds 1 to 8 (`K/runs/base_S20_sci_s<k>_t30`) and of the
Phase 2 build at seed 1 (`K/runs/p2_S20_sci_s1_t30`) and at seeds 2 to 8 (`K/runs/read_p2_S20_sci_s<k>_t30`, made
at the read on the build as it stood at the stop; the build that closes the phase gives seed 1's bytes again, see
below). Standard deviations are over the eight seeds with n - 1:

| S20, seeds 1 to 8 | Base | Phase 2 build | Means, base and build | Base's deviation | Difference in deviations |
| --- | --- | --- | --- | --- | --- |
| second movie, `astig_cos_um` | +0.0004 +0.0023 +0.0015 +0.0015 +0.0008 +0.0008 +0.0036 -0.0014 | +0.0051 +0.0041 +0.0020 +0.0037 +0.0046 +0.0032 +0.0014 +0.0034 | +0.0012, +0.0034 | 0.0015 | 1.5 |
| second movie, `astig_sin_um` | +0.0012 -0.0063 -0.0034 -0.0056 -0.0042 -0.0045 -0.0032 -0.0006 | -0.0062 -0.0065 -0.0005 -0.0023 -0.0072 -0.0055 -0.0037 -0.0018 | -0.0033, -0.0042 | 0.0025 | 0.4 |
| second movie, `mean_um` | 0.94272 0.94099 0.94129 0.94171 0.94280 0.94170 0.94250 0.94278 | 0.94143 0.94080 0.94238 0.94149 0.94106 0.94148 0.94149 0.94150 | 0.94206, 0.94145 | 0.00072 | 0.8 |
| second movie, `ctfres` | 3.06 2.80 2.89 3.06 2.92 2.86 3.11 3.06 | 2.80 3.10 2.97 2.88 3.06 2.98 2.89 3.02 | 2.97, 2.96 | 0.12 | 0.1 |
| second movie, `ctfcc` | 0.1504 0.1498 0.1492 0.1509 0.1503 0.1485 0.1512 0.1517 | 0.1501 0.1540 0.1534 0.1509 0.1501 0.1533 0.1533 0.1546 | 0.1503, 0.1525 | 0.0010 | 2.1 |
| first movie, `astig_cos_um` | -0.0043 -0.0027 -0.0034 -0.0033 -0.0026 -0.0047 -0.0033 -0.0040 | -0.0032 -0.0021 -0.0037 -0.0019 -0.0025 -0.0021 -0.0027 -0.0014 | -0.0035, -0.0025 | 0.0007 | 1.5 |
| first movie, `astig_sin_um` | -0.0050 -0.0034 -0.0056 -0.0056 -0.0045 -0.0043 -0.0032 -0.0060 | -0.0051 -0.0020 -0.0051 -0.0024 -0.0035 -0.0034 -0.0047 -0.0035 | -0.0047, -0.0037 | 0.0010 | 1.0 |
| first movie, `mean_um` | 1.36007 1.35958 1.35919 1.35882 1.35955 1.36012 1.35996 1.35962 | 1.35948 1.35999 1.35963 1.36004 1.35930 1.36026 1.35984 1.35985 | 1.35961, 1.35980 | 0.00045 | 0.4 |
| first movie, `ctfres` | 3.58 3.60 3.44 3.63 3.54 3.51 3.56 3.44 | 3.63 3.65 3.65 3.63 3.65 3.58 3.60 3.63 | 3.54, 3.63 | 0.07 | 1.3 |
| first movie, `ctfcc` | 0.1641 0.1637 0.1661 0.1655 0.1638 0.1645 0.1651 0.1648 | 0.1654 0.1657 0.1635 0.1644 0.1643 0.1661 0.1633 0.1644 | 0.1647, 0.1647 | 0.0009 | 0.1 |

The field that was outside differs by 1.5 of the base's deviations between the two means, under R14's three: the
values are recorded and the run goes on. Read off the table, not judged by any rule: the second movie's `ctfcc` is
higher in the Phase 2 build on six of eight seeds, and the first movie's `ctfres` is 0.09 A poorer on average.

**What changed.** A movie is reduced to half spectra on a work grid `W`, the smallest efficient size (even, prime
factors 2, 3, 5 and 7) at or above the output size `O`, and `P` where none lies between them. The whole-frame
search, the shift, the frames' inverses, the patch search, the dose weights and the warp run on `W`. A sum of
spectra is cropped to `O` (`crop_spectra`) and inverted once; a warped sum is made at `W`, transformed once there,
cropped by the reduction's own kernel and inverted at `O`. The two crops share one rule of rows (`spectrum_row`).
Where `W` equals `O` on both axes the warp writes the micrograph and that pair of transforms is not taken (ruling
R16; the same routine, `sum_frames_warped`, the pair left out by the sizes). `P = N` in this phase and `M = O`. One rule makes the sizes of an axis, `scaled_frame_sizes(native, padded, scale,
out, work, mic)` in `simple_magic_boxes`, on `find_larger_efficient_size`, a search that is not built on the
magic-box table. On the gallery: B 3710 x 3838 gives `O` 2526 x 2612 and `W` 2560 x 2646; R 11520 x 8184 gives
3588 x 2550 and 3600 x 2560; S 4096 x 4096 gives 2306 and 2352; C, unscaled, keeps 1240 x 1200 for all.

Frequencies are physical lengths. `dose_weight_stack(ldim, lengths, ...)`, `motion_align_row_weights(ldim, smpd,
lengths, ...)` and, after the review, the extractor's `apply_dose_weighing` and `apply_frame_bfactor_weights` take
the field's two sides in A; the band stays a circle of indices on the first axis's sampling. The aligner is given
the frames' sampling an axis and the size of a movie pixel in frame pixels an axis (`W/P`): `trs` and the
continuous solve's half-width are stated in movie pixels and searched in work pixels. The stack converts on
hand-over with `P/W` to the model and `O/W` to the row, the acceptance test and the patch statistic. The record
of a movie holds its padded, work, output and micrograph sizes and its transforms at the padded, the work and the
output size; `preprocess_bench.py` reads both layouts and `preprocess_compare.py` holds the record's output size
to the model's.

**Rulings applied here for the first time.** R2 (the work grid is the smallest efficient size at or above the
output size, never the padded size where a smaller one exists); R1 as far as this phase goes (the output lands on
the asked sampling; padding is Phase 3's); R9 (the candidate's timing block twice at each thread count); R10 (the
stop); R13 (the verdict on S20 recorded, the run goes on); R14 (the astigmatism fields over eight seeds); R15 (the
time rule's two restated lines; noted in section 7); R16 (no transform pair where `W = O`, and how the phase is
closed; noted in section 3). R14 is noted in section 8. R17 is Phase 5's.

**Files changed in this phase** (22, all in the table): `src/utils/math/simple_magic_boxes.f90`,
`simple_math_tester.f90`; `src/main/image/simple_image.f90`, `simple_image_ops.f90`, `simple_image_fft.f90`,
`simple_image_tester.f90`; `src/main/motion/simple_movie_stack.f90`, `simple_motion_align_batch.f90`,
`simple_motion_patched.f90`, `simple_motion_correct_utils.f90` and the testers of the first three;
`src/main/preprocess/simple_particle_extractor.f90` and its tester;
`src/main/commanders/test/simple_test_motion_fixture.f90`; `scripts/tools/preprocess_bench.py`,
`preprocess_compare.py`, `scripts/tests/test_preprocess_bench.py`, `docs/guides/preprocess_bench.md`;
`AI_notes/policies/motion_correction_policy.md`; this note. Not edited though the table allows it:
`simple_motion_model.f90`, `simple_motion_correct_iter.f90`, `simple_image_geom.f90`, the model's tester, the
fractionate policy.

**Decisions of the run.**

- *Two procedures and no option for the sizes.* The caller gives the padded size; Phase 3 passes the efficient
  one. `O` is `round2even(real(P) * scale)`, the stack's own arithmetic, so that the micrograph's size is the
  base's; a `scale_movies` of 0.99 or more is no scaling, as before.
- *A warped sum goes through `fft_crop_frames` as a batch of one image*, which runs its rows and columns on the
  whole team; a sum of spectra goes through `crop_spectra`. Both keep rows by `spectrum_row`, and a tester holds
  `crop_spectra` of a work spectrum to the bytes of the reduction straight to the output size.
- *The extractor stays on the output grid.* Its windows are cut on the micrograph's grid and its particles share
  the micrograph's sampling; on the work grid they would have another pixel size. Its timer cannot move in this
  phase. Its frame weights changed after the review: the stack's dose weights now take the field's two lengths,
  and the extractor's took one sampling from the cropped frame (0.044 % in the second axis's frequency on B), so
  the two image kernels take `lengths` and the extractor passes the padded size times the native sampling.
- *C is not the base byte for byte, and one rounding is why.* R16 expected identity on C once the transform pair
  was gone. With the pair gone C's two micrographs still differ from the base's in a million bytes each: the drift
  moves by 1.9e-6 and 4.8e-7 pixel and `intg_rms` is 8e-6 of a deviation. The B-factor weight's frequency is an
  index over a length, one division, as section 3 states it; the base divides by the size and then by the
  sampling. An instrument that writes the base's two divisions in both stages (`K/plants/instr_base_bfactor.py`
  with its `.diff`; a scratch tree) gives C the base's bytes in both micrographs and zero in every field. It is
  not in the tree: it would move the last bits of B, R and S as well, and R16 holds those lists to the bytes of
  the runs made. As R16 provides, the difference is reported and the exit's rules judge C.
- *The record of a movie worked on at its output size* shows one inverse at the output size where its sums are
  warped (the display sum); the reader asks for one there and for two elsewhere.
- *`find_larger_efficient_size` is public* and only the numerics tester calls it from outside the module in this
  phase (the review's finding 5). The plan asks for a function of its own tested in the numerics suite, and
  Phase 3's stack calls it.
- *Existing assertions restated, none relaxed.* `test_constant_frames`: the transforms are counted at the padded,
  the work and the output size (shifted sums: two inverses at `O`, none at `W`; warped sums: an inverse a frame at
  `W`, one more with dose weighting, a forward transform each, and two inverses at `O`), where it counted native
  and scaled. Under R16 it runs twice: unscaled, where a warped sum takes no forward transform and no inverse,
  and at a scale of 0.7 (`W` 90 x 70, `O` 90 x 68, one axis equal), where it takes both. `test_reduction` and `test_whole_frame_sampling` name the work grid; the second's negative control
  changes the sampling alone (the review's finding 3). `test_round_trip` and the extractor's round trip run with
  `W` 270 x 180 and `O = M` 260 x 172: the model's values are the solver's times `P/W`, the row's times `O/W`. The
  amplitude check holds frames on `W` and the sum on `O` against Phase 0's reference and tolerance, unchanged.
  The image tester's two closed forms of frame weights take sides that are not size times sampling.
- *Not regenerated:* the tracked indexes under `AI_notes/specification/fortran-indexes/`. The skill
  `simple-main-motion` is not edited; its text goes into the report.

**Checks added, each shown to fail on a planted fault.** `math` of `unit_numerics`, `test_frame_sizes`: every
size to 12 960 against a list of products of 2, 3, 5 and 7 built apart from the rule, the gallery's sizes worked
out by hand, twelve detectors padded and unpadded, and the landing rule. `movie stack`: the crop of spectra
against the direct reduction, bit for bit; the dose weights of frames reduced from a field with ratios 0.75 and
0.80; the transform counts; the round trip with `W` not `O`; the amplitude by shell; `test_equal_sizes_sum`
(R16): where the two grids are one the warped sum is the warp's pixels bit for bit and no transform is counted,
and with an output two pixels narrower it takes the pair and is a resampling. `motion alignment`,
`test_frame_scale`: the continuous stage's B-factor weights on two lengths and the search widths an axis;
`test_row_weights` on unequal sides. `particle extractor`, `test_frame_weights_of_the_field`. The tool's tests
(30): the record's sizes and counts, ten refused records, a list of two work sizes, the record against the model.

Plants on the final text, each a scratch tree (`K/plants/*.py` with `.diff`, `K/tools/p2_plants.sh`,
`R/scratch/logs/p2g_plants.out`; at the stop `p2f_plants.out`, 48 built and 46 failing): 50 built, 48 fail
`unit_motion`, `unit_numerics` or `unit_image`. Of Phase 2's 30: the transform pair taken where `W = O`, the pair
left out where one axis alone is equal, a factor 11 admitted, an odd size, `W = P`, `W = O`, `W` above `P`, `M = O`, `O` from `N`, the other Nyquist
row, a column short, dose weights from one ratio and from the nominal sampling, B-factor weights from one length
in each stage, the search width of one axis and in movie pixels, the continuous box in movie pixels, the row's
residual in work and in native pixels, the statistic in work pixels, a transform not counted and one counted at
the wrong size, `P/O` for `P/W`, the work sampling taken for the nominal, the extractor's weights from its
cropped frames, each image kernel from one side, and the warp written straight to the output grid. That last
one, the amplitude check's plant, loses 0.354 of a shell against the tolerance of 0.0012: the check gates. Of
the 20 plants of Phases 0 and 1, 19 fail as before (three patches had gone stale against the new text and judged
nothing until they were updated). Two plants pass every suite, both recorded limits:

- `p2_movie_pixel_unit`: the stack tells its aligners that a movie pixel is one work pixel. The aligner's use of
  the value is held; the stack's hand-over of it is not. The search range is a bound, and no planted movie moves
  near it.
- `p0_extract_centre`, declared in Phase 0.

Thirty-one faults planted in the two tools each fail the tool's tests (`K/tools/reader_plants.py`,
`R/scratch/logs/p2r_reader_plants.out`), fifteen of them new.

**The rules at the exit** (`K/tools/phase_rules.sh p2`, `R/scratch/logs/p2_rules.out`, tables `K/tables/p2_*`;
seed 1, the scientific block, the candidate at 30 threads against the base's run).

| Rule | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| Geometry (`M`, the row's `smpd`, `xdim`, `ydim` are the base's) | 0 | 0 | 0 | 0 | 0 |
| Quality (`--within`) | 0 | 0 | **1** | 0 | 0 |
| Thread (`--thread-identity`, 1 against 30 threads) | 0 | 0 | 0 | 0 | 0 |

Truth rule: `unit_motion` 1005 assertions on Release and Debug, the planted shifts within the bounds asserted
before. The largest value over a list's two movies beside its tolerance (wide marks a tolerance widened by the
base's own spread in Phase 0):

| List | `drift_px` | `local_px` (wide) | `intg_rms` | `mean_um` | `astig_cos_um` | `astig_sin_um` | Lattice, worst share of its tolerance |
| --- | --- | --- | --- | --- | --- | --- | --- |
| B | 1.3e-4 / 0.070 | 1.20 / 1.97 | 0.43 / 0.69 | 2.4e-4 / 1e-3 | 8.2e-4 / 1.15e-3 | 4.4e-4 / 1e-3 | 0.41 |
| R | 2.5e-3 / 0.105 | 0.14 / 0.26 | 0.055 / 0.13 | 1.8e-4 / 1e-3 | 1.2e-4 / 1e-3 | 2.1e-4 / 2.4e-3 | 0.19 |
| S20 | 2.6e-4 / 0.052 | 22.5 / 32.3 | 0.71 / 1.43 | 1.3e-3 / 3.6e-3 | **4.7e-3 / 3.8e-3** | 7.5e-3 / 1.5e-2 | 0.77 |
| S40 | 1.3e-3 / 0.05 | 2.9 / 6.7 | 0.35 / 0.75 | 3.2e-4 / 1e-3 | 2.6e-3 / 5.7e-3 | 2.7e-3 / 5.4e-3 | 0.31 |
| C | 1.9e-6 / 0.05 | 1.2e-6 / 0.73 | 7.2e-6 / 0.14 | 1.2e-7 / 1e-3 | 9.3e-8 / 1.8e-3 | 2.2e-7 / 1e-3 | 0.005 |

The patch decisions are the base's on every movie (B 12 x 13, R 17 x 12, S 11 x 11 and 6 x 6 after a retry, C
6 x 6, all accepted). The image rule (`intg_rms`, the sizes are equal) holds on all five. C, whose five sizes are
equal, is the base to single precision.

The table's rows of B, R, S20 and S40 are from the runs made at the stop (`K/runs/p2_<list>_sci_s1_t30`); C's row
and C's three statuses are from the text that closes the phase (`K/runs/p2r_C_sci_s1_t30` and `_t1`,
`R/scratch/logs/p2r_rules.out`, tables `K/tables/p2r_*`). As R16 asks, B, R, S20 and S40 were run once more at
seed 1 and 30 threads on that text and held to the runs made: `--identity` returns 0 on all four, and each list's
two micrographs, two models and two CTF documents are the same bytes. Nothing moved for them; their verdicts stand
and their comparisons were not made again.

**Old-file rule: holds** (`K/tools/old_file_rule.sh`, `R/scratch/logs/p2r_old_file_rule.out`): status 0.

**The time rule as ruling R15 restates it: met on every line** (`K/tools/time_table_r15.py`,
`R/scratch/logs/p2r_time_rule.out`, table `K/tables/time_r15_rule.csv`; the floors of the two derived quantities,
made from the base's two frozen runs of each slot as section 7 makes a floor, in `K/tables/time_floors_r15.json`).
B, R, S20 and S40 are judged from the runs made at the stop, whose bytes the closing text reproduces; C from its
own block on the closing text, alone, twice at each thread count (`K/tools/time_block.sh p2r` with `LISTS=C`,
`R/scratch/logs/p2r_time_block.out`, runs `K/runs/time_p2r_C_*`; three attempts were refused for other load and
repeated). Seconds a block of five movies, the means of two runs, base then candidate:

| List, threads | `inverse_s` | `worker_s - read_s` | `inverse_s + combined_sums_s` (`W` not `O`), `combined_sums_s` (C) | `combined_sums_s` alone, reported |
| --- | --- | --- | --- | --- |
| B, 4 | 3.11 to 0.76, gain (asked) | 24.9 to 20.3, gain | 7.14 to 2.86, gain | 4.02 to 2.10 |
| B, 30 | 0.62 to 0.20 | 6.51 to 5.71, gain | 1.53 to 0.80, gain | 0.91 to 0.60 |
| R, 4 | 4.27 to 2.51, gain (asked) | 61.9 to 59.0, gain | 11.27 to 8.39, gain | 7.00 to 5.88 |
| R, 30 | 0.85 to 0.59 | 17.6 to 17.5, within | 2.32 to 1.99, gain | 1.47 to 1.40 |
| S20, 4 | 4.88 to 1.55, gain (asked) | 33.5 to 29.8, gain | 6.36 to 3.37, gain | 1.48 to 1.82, a rise |
| S20, 30 | 0.83 to 0.32 | 10.1 to 9.7, gain (split) | 1.33 to 0.96, gain | 0.50 to 0.64, a rise |
| S40, 4 | 2.41 to 0.74, gain (asked) | 19.3 to 17.6, gain | 3.16 to 1.78, gain | 0.74 to 1.05, a rise |
| S40, 30 | 0.46 to 0.21 | 6.39 to 6.41, within (split) | 0.71 to 0.58, gain | 0.25 to 0.37, a rise |
| C, 4 | 0.50 to 0.51 | 10.09 to 10.08, within | 0.95 to 0.95, within | the same |
| C, 30 | 0.12 to 0.12 | 3.26 to 3.24, within | 0.32 to 0.32, within | the same |

With R16 in the tree C's sums are the base's again (0.95 and 0.32 s, where the text at the stop took 1.00 and
0.34). Peak memory as below; C 2.1 and 2.2 GB.

**The time rule as the plan wrote it, at the stop** (`K/tools/time_block.sh p2`,
`R/scratch/logs/p2_time_block.out`, runs `K/runs/time_p2_*`; judged by `K/tools/time_table.py`,
`R/scratch/logs/p2_time_rule.out`, tables `K/tables/time_p2.csv` and `time_p2_rule.csv`). Kept for the record; R15
replaces two of its lines. It was run after the stop, for the read: R12 puts the timers beside the quality fields. All
20 slots have a quiet run; two first attempts were refused for other load and their second attempts count. The
verdicts are on the means of the two runs, a convention written down before any candidate timing existed. Seconds
a block of five movies, base then candidate:

| List, threads | `worker_s` | `inverse_s` | `combined_sums_s` | `crop_s` | Peak GB |
| --- | --- | --- | --- | --- | --- |
| B, 4 | 27.6 to 23.3, gain | 3.11 to 0.76, gain | 4.02 to 2.10, gain | 4.54 to 4.48 | 5.3 to 5.4 |
| B, 30 | 9.5 to 9.2, within | 0.62 to 0.20, gain | 0.91 to 0.60, gain | 0.82 to 0.82 | 5.4 to 5.5 |
| R, 4 | 83.0 to 80.0, gain | 4.27 to 2.51, gain | 7.00 to 5.88, gain | 20.15 to 20.14 | 28.4 to 28.5 |
| R, 30 | 38.7 to 38.6, within | 0.85 to 0.59, gain | 1.47 to 1.40, gain | 5.28 to 5.62 | 28.9 to 28.8 |
| S20, 4 | 35.9 to 31.6, gain | 4.88 to 1.55, gain | 1.48 to 1.82, **loss** | 4.46 to 4.49 | 11.7 to 14.0 |
| S20, 30 | 10.9 to 10.0, within | 0.83 to 0.32, gain | 0.50 to 0.64, **loss** | 1.01 to 1.00 | 12.9 to 15.4 |
| S40, 4 | 20.9 to 17.8, gain | 2.41 to 0.74, gain | 0.74 to 1.05, **loss** | 2.38 to 2.43 | 6.8 to 7.4 |
| S40, 30 | 6.63 to 7.96, **loss, split** | 0.46 to 0.21, gain | 0.25 to 0.37, **loss** | 0.51 to 0.54 | 7.3 to 7.6 |
| C, 4 | 10.25 to 10.32, within | 0.50 to 0.50 | 0.95 to 1.00, **loss** | 0.62 to 0.62 | 2.1 to 2.1 |
| C, 30 | 3.34 to 3.35, within | 0.12 to 0.12 | 0.32 to 0.34, **loss** | 0.19 to 0.18 | 2.2 to 2.2 |

- `inverse_s` at four threads gains on B, R, S20 and S40, by 41 to 76 %: asked and met.
- `worker_s` gains at four threads on B, R, S20 and S40 (3.0 to 4.4 s a block) and is within its floor elsewhere,
  but for S40 at 30 threads: its two runs are 9.62 and 6.30 s against the base's 6.65 and 6.61. The first read
  its five files in 2.86 s where every other run takes 0.24 s; without the read the two runs agree. By the rule
  as written it is a loss of the mean with a split verdict, and it was not run again.
- `combined_sums_s` must not lose and loses on S20, S40 and C. With dose weighting (B, R) the second inverse of
  the frames is at `W` and the sums gain. Without it (S) nothing offsets what section 3 adds to a warped sum, a
  forward transform at `W` and an inverse at `O`, where the base's warped sum took no transform: 0.02 to 0.07 s
  a movie. On C the same pair is taken though `W = O` and the crop keeps everything: 0.005 to 0.01 s a movie.
  Skipping the pair when the two sizes are equal would give C the base's sums and bytes; it was seen after the
  stop and is not in the tree.
- `crop_s` is not asked to move before Phase 3; R at 30 threads shows 5.35 and 5.90 s against 5.28.
- Peak memory rises on S20 by 2.3 to 2.5 GB, on S40 by 0.3 to 0.6 GB, and nowhere else. It is no leak (twelve
  links to one B movie stay at 5.49 GB, eight to one S movie at the base's 11.3 GB). On the work grid the retry's patches are 400 pixels wide
  where the base's are 384; their row arrays (1.24 GB each) no longer fit the pages the first search freed
  (1.22 GB), and the resident high-water counts both. An instrument that makes them 384 wide gives the base's
  peak (`K/plants/instr_patch384.py`). The live arrays differ by 0.3 GB.

**Extraction from the frames, reported** (`R/scratch/logs/p2_extract_compare.out`, `p2_extract_self.out`). Against
the base's particles at the base's boxes, seed 1, one thread: C agrees to 5e-5 of an image's deviation; B and S20
differ by 0.4 to 1.2 of it, with correlations down to 0.68 and 0.29. These images are noise, and the two builds'
local fields differ by the fractions of a pixel (B) to pixels (S) that the base's own seeds differ by. As a check
that no conversion is off, each build's particles from the frames were compared with the same build's particles
cut from its own micrograph: the two routes differ by 0.53 to 0.84 of a deviation in the base and by 0.56 to
0.78 in the candidate, three movies a little closer in the candidate and B's second further (0.66 against 0.53).
No base-against-base reference of extraction at another seed
exists: the base's seed runs kept no models.

**The review of the diff** (a subagent given the phase's diff, the plan and the rules, read only): no defect in
the numerical path; the sizes' table recomputed apart in single precision; the two crops keep the same
components; both sums keep the base's mean; every hand-over is right. Taken from it: the extractor's weights
(above); three policy sentences the code did not do; the negative control of `test_whole_frame_sampling`; five
procedure headers over three lines; a stale comment; a test and a plant for the reader's `mixed` column. Left
with their reasons: `find_larger_efficient_size` public; the band's high-pass limit can fall on a whole index,
where the rounding of the work sampling decides between 3 and 4 (plausible on a square detector at a scale of
one half with an inefficient output size, not on the gallery; one sentence in the policy's limitations). For
Phase 3, what still assumes `M = O`: `invert_sum` delivers at the output size without a trim, the row's `xdim`
and `ydim` come from that image, and the fixture's `planted_movie%sample` takes its pitch as `N` over the size of
the sum.

**Exit gates on the text that closes the phase** (`K/tools/phase_exit.sh p2r`, `R/scratch/logs/p2r_exit.out`,
`p2r_pixi_compile.out`; at the stop `p2_exit.out`, the same statuses with 1005 assertions in `unit_motion`):
Release and Debug rebuilt without a warning; fast gate 15 of 15 on each (13 s, 57 s); `scripts/check_tree.sh`
passed; `unit_motion` 1036, `unit_image` 1067, `unit_numerics` 3878 assertions on both builds; the run's 22
changed Fortran files compile without a warning under gfortran 15.3. Before the review's fixes the Debug build
corrected one real movie each of S20, B and C without a runtime error. The change made under R16 (seven lines of
`sum_frames_warped`, its two tester cases, the reader's restated check) was not given to a second reviewer.

| Exit item of Phase 2 | Outcome |
| --- | --- |
| Geometry rule | met on five lists |
| Quality rule | met on B, R, S40, C; **returns 1 on S20, one field of one movie**: recorded, not a stop (R13); 1.5 of the base's deviations over eight seeds (R14) |
| Image rule | met on five lists |
| Truth rule | met |
| Thread rule | met on five lists |
| Time rule, `inverse_s` at four threads | met: gains on B, R, S20, S40 |
| Time rule, `worker_s - read_s` (R15) | met on ten of ten: six gains, four within |
| Time rule, `inverse_s + combined_sums_s` where `W` is not `O` (R15) | met: gains on B, R, S20, S40 at both counts |
| Time rule, `combined_sums_s` where `W = O` (R15, R16) | met: C within its floor at both counts |
| R16: C byte for byte the base | **not met**: one rounding in the B-factor weights is left; reported, C judged by the rules |
| R16: B, R, S20, S40 the bytes of the runs made | met on all four |

**Kept.** `K/runs/p2_<list>_sci_s1_t30` and `_t1` with their products (the phase's exit at seed 1 for B, R, S20
and S40), `K/runs/p2r_C_sci_s1_t30` and `_t1` (C's), `K/runs/read_p2_S20_sci_s<k>_t30` (the reviewer's seeds 2 to
8, the Phase 2 build's), `K/runs/time_p2_*` and `time_p2r_C_*` (records, no micrographs), `K/tables/p2_*`,
`p2r_*`, `time_p2*` and `time_r15_rule.csv`, `K/phase2_stop/`, `K/review/phase2_review.diff`, `K/plants/p2_*` and
the two instruments, and the tools `p2_plants.sh`, `time_block.sh`, `time_table.py`, `time_table_r15.py`,
`extract_self.sh`.

**Left open, for the read.** The cause of the 2 nm shift of S20's astigmatism is not known and was not searched
for (R13). C differs from the base in the last bits of its B-factor weights; writing the frequency as the base
does would restore C's bytes and move the last bits of the scaled lists. No test holds the stack's hand-over of
the movie pixel to its aligners. Peak memory on S20 is 2.3 to 2.5 GB higher at the retry. Phase 3 is not started
by this session.

### Phase 3, padding (2026-12-30, the M5 Ultra, unattended): done under rulings R18 to R22, the verdicts of 08:53 recorded

Paths as before: `R` is `/Users/hael/agent_runs/motion_work_grid`, `K` its `scratch/keep`; the base is
`K/build_base`; the phase's start texts are in `K/phase3_start/`. The phase stopped at 09:45 on the quality rule
(ruling R10) with its code complete and its tree left as it was (`K/phase3_stop/` holds the tool's texts of then).
Its gates, its testers, the landing rule, the thread rule, the identity on S and the time rule held. Rulings R18
to R22, the reviewer's, came at 10:16: each corrects a rule of the plan, or the tool that applies it, that judged
the padded build against a base it cannot equal. No file under `src/` changed under them. The phase was closed as
R21 says; the verdicts of 08:53 stand below as they were found, and the closing follows them.

**The verdicts of 08:53, and the stop.** `preprocess_compare.py --within` returned 1 on the scientific block at seed 1 on B, R and C
(`K/tools/p3_rules.sh p3`, `R/scratch/logs/p3_rules.out`, tables `K/tables/p3_within_<list>.csv`; the runs
`K/runs/base_<list>_sci_s1_t30` and `K/runs/p3_<list>_sci_s1_t30`, kept with their products). It returns 0 on S40
and 1 on S20, whose products are the bytes of Phase 2: there it is the field ruling R13 recorded. The fields
outside on the three lists, none of them one of R14's astigmatism fields, so that R10 stops the phase:

| List, movie | Field | Value | Tolerance |
| --- | --- | --- | --- |
| B, both | `intg_mean_edge` | 0.00439, 0.00432 | 0.00102, 0.00110 |
| R, first | `major_grid_um` | 0.00165 um | 0.00130 um |
| R, first and second | `intg_mean_edge` | 0.00222, 0.00432 | 0.0005 |
| R, second | `intg_norm_edge` | 0.00683 | 0.006 |
| C, first | `drift_px` | 0.0841 pixel | 0.05 pixel |

The comparison ran once, on the final text, and is not run again; no tolerance is moved. What the files on disk say
(read after the verdict; it changes nothing of it):

- *C, the drift.* The one value outside is frame 1 of the first movie. Its shift is -27.2 pixels and its weight is
  0.0000: it does not enter the sums. Every other frame of that movie differs from the base by at most 0.03 pixel,
  and the second movie by 0.015.
- *B and R, the edge of the lattice.* By side of the lattice, in the edge cells' deviation, this build less the
  base: on B the bottom band (the first rows) +0.016 and +0.010, the left +0.001 and +0.006, the right and the top
  under 0.001; on R the bottom +0.008 and +0.009, and the top +0.005 on the second movie. Phase 2 less the base is
  under 0.001 on every side of both lists. On B's first movie the first three pixel rows are brighter than the
  base's by about 0.001, where a pixel's deviation is 0.021, and the last rows are darker than the image's mean by
  0.003 to 0.004 in every build. The base shifts a frame periodically and so brings those dark last rows into the
  first rows; a padded frame brings its margin there, which holds the frame's mean. The interior of the lattice is
  the base's (`intg_mean_in` 2e-5 and 9e-5 against 0.0005). On C, where the sizes are equal and the lattice is
  reported, the last cell column moves by +0.37 and +0.016 of the edge deviation for the same reason.
- *R, `major_grid_um`:* the largest difference of the patch fit's defocus grid on the first movie, 1.65 nm against
  1.30. The micrograph is two rows shorter than the base's (3588 x 2548) and its first rows changed as above; no
  other cause was looked for.

No defect was found behind these: the testers hold the padded spectrum to its definition on one axis and on both,
a blob's place through the padded reduction, constant frames, planted drift and the round trip of the planted
movie padded on both axes.

**Closed under rulings R18 to R21** (`R/scratch/logs/p3r_rules.out`, tables `K/tables/p3r_within_<list>.csv` and
`p3r_verdict_<list>.txt`; the read's scripts and output in `K/read_p3/`).

- *R18, in `preprocess_compare.py`.* `drift_px` is the largest difference over the frames whose weight is above
  zero in at least one of the two runs; the largest over the other frames is `drift_idle_px`, a row of its own
  where such frames exist, reported and never judged. The other fields of a frame are as they were. The frozen
  baseline is not rebuilt.
- *R20, in `preprocess_compare.py`.* For the five fields in microns a movie's tolerance is wider by
  `2 D (|ex| + |ey|)`, `D` the base's mean defocus and `ex`, `ey` the candidate's pitch over the base's less one;
  the row carries it in a column `allowance`, empty for two micrographs of one pitch. The verdict script gives
  R14's limit the same floor.
- *R19, in the rule's script and not in the tool* (`K/tools/within_verdict.py`): a list padded on an axis, read
  from the candidate's record, has its six `intg_*_edge` fields against the base reported.
- The tool's tests: 32, with a case for each correction. Eight more faults planted in the tool fail them (a frame
  without a weight judging, a frame with a weight in one run left out, the idle frames' value taken from the
  others, no allowance, the allowance without its factor of two, from one axis alone, between two micrographs of
  one pitch, on a field that is no defocus): 39 of 39 (`R/scratch/logs/p3r_reader_plants.out`). The guide says
  what the tool does. `scripts/check_tree.sh` passes. No Fortran changed: the exit gates of 08:53 stand.

`--within` once more with the corrected tool, from the runs on disk (no run of `preprocess` was repeated), and each
list's verdict from the table's rows:

| List | `--within` | Rows that are not ok | Verdict under R13, R14, R19, R20 |
| --- | --- | --- | --- |
| B | 1 | `intg_mean_edge` on both movies | 0: reported (R19) |
| R | 1 | `intg_mean_edge` on both movies, `intg_norm_edge` on the second | 0: reported (R19) |
| S20 | 1 | `astig_cos_um` of the second movie | 0: recorded (R13); means over eight seeds 0.0022 um apart, limit 0.0044 (R14) |
| S40 | 0 | none | 0 |
| C | 0 | none | 0 |

C's `drift_px` is 0.035 and 0.015 against 0.05, with `drift_idle_px` 0.084 and 0.003 reported. R's
`major_grid_um` is 1.65 nm against 1.30 + 0.79 on the first movie and 2.11 against 6.37 + 0.34 on the second. The
allowances: B 1.56 and 1.41 nm, R 0.79 and 0.34 nm, zero on S and C. No field is outside that the rulings do not
cover.

The read's three tables (`K/read_p3/drift_C.txt`, `edge_lines.txt`, `pixel.txt` and `R_seeds.txt`).

*C, first movie, the frames.* Weight over the mean in the base and in this build, the base's shift, and this
build's shift less the base's, in pixels:

| Frame | Weight | Shift x, y | Difference x, y |
| --- | --- | --- | --- |
| 1 | 0.0000, 0.0000 | -27.165, -8.023 | -0.0841, +0.0011 |
| 2 | 0.8356, 0.8446 | -14.594, -3.504 | -0.0125, +0.0074 |
| 3 | 1.1423, 1.1494 | -10.200, -2.498 | +0.0079, +0.0352 |
| 17 | 1.2057, 1.1979 | -1.958, -0.259 | -0.0208, -0.0053 |
| 41 | 0.7423, 0.7435 | +0.951, +0.488 | +0.0298, +0.0062 |
| 48 | 0.6274, 0.6295 | +0.954, +0.654 | +0.0347, +0.0059 |

Of 50 frames 49 have a weight in both builds; the largest difference over those is 0.0352.

*The line means.* A line's mean less the image's, in a pixel's deviation: the first five and the last five rows,
then the first five and the last five columns, for the base and for this build (Phase 2 is the base to 0.01 on B
and R and to the digits shown on C):

```text
B first   base  rows -0.089 -0.058 -0.051 -0.045 +0.045 | -0.163 -0.171 -0.159 -0.137 -0.155
                cols +0.019 +0.013 +0.044 +0.018 +0.039 | -0.041 +0.008 -0.030 +0.016 +0.023
          here  rows -0.073 -0.023 -0.004 +0.015 +0.038 | -0.157 -0.170 -0.171 -0.142 -0.154
                cols +0.021 +0.023 +0.042 +0.023 +0.034 | -0.041 -0.016 +0.006 -0.016 -0.007
B second  base  rows -0.074 -0.034 -0.047 -0.088 -0.066 | -0.084 -0.086 -0.101 -0.096 -0.126
                cols -0.037 -0.031 -0.035 -0.044 -0.042 | -0.015 -0.033 -0.051 +0.014 -0.014
          here  rows -0.021 -0.059 -0.075 -0.009 -0.034 | -0.087 -0.073 -0.096 -0.080 -0.114
                cols -0.015 -0.021 -0.028 -0.039 -0.044 | -0.034 -0.006 -0.035 -0.025 +0.002
R first   base  rows -0.070 -0.044 -0.006 +0.023 +0.040 | -0.013 +0.014 +0.025 +0.038 +0.014
                cols -0.051 -0.110 -0.132 -0.120 -0.093 | +0.007 +0.021 +0.019 +0.035 +0.054
          here  rows -0.020 -0.009 +0.015 +0.029 +0.031 | -0.019 -0.024 +0.002 +0.015 +0.021
                cols -0.053 -0.111 -0.135 -0.123 -0.095 | +0.009 +0.024 +0.018 +0.037 +0.058
R second  base  rows -0.351 -0.378 -0.381 -0.428 -0.409 | -0.079 -0.090 -0.127 -0.173 -0.238
                cols -0.125 -0.141 -0.144 -0.160 -0.131 | -0.026 -0.005 -0.025 -0.035 -0.055
          here  rows -0.283 -0.329 -0.351 -0.414 -0.404 | -0.051 -0.062 -0.065 -0.078 -0.113
                cols -0.125 -0.140 -0.144 -0.162 -0.131 | -0.026 -0.010 -0.020 -0.034 -0.055
C first   base  rows +0.007 +0.000 -0.022 -0.012 -0.025 | -0.210 -0.135 -0.024 +0.009 +0.101
                cols -0.435 -0.504 -0.593 -0.592 -0.613 | +0.004 -0.049 -0.136 -0.211 -0.282
          here  rows +0.002 +0.001 -0.031 -0.009 -0.022 | -0.207 -0.122 -0.024 +0.016 +0.093
                cols -0.458 -0.519 -0.588 -0.582 -0.596 | +0.163 +0.147 +0.099 +0.091 +0.097
C second  base  rows +0.166 +0.061 -0.031 -0.152 -0.154 | +0.043 +0.046 +0.036 +0.008 +0.101
                cols -0.120 -0.135 -0.121 -0.130 -0.140 | -0.018 -0.012 -0.020 -0.026 -0.075
          here  rows +0.167 +0.062 -0.032 -0.151 -0.154 | +0.043 +0.045 +0.040 +0.010 +0.100
                cols -0.118 -0.137 -0.123 -0.132 -0.141 | -0.018 -0.024 -0.023 -0.012 -0.016
```

Every line that moves, moves towards the image's mean, on the first one to four lines and on the last ones where
the frame is padded. C's first movie shows what the base's edge is: its first columns are dark, its frames shift
by up to 15 pixels, and the base's last columns hold them where the padded build holds the mean. The base's edge
is the far edge of the detector and no reference for a padded frame. The table is reported and judges nothing;
the padded edge is held by the testers, which know the truth.

*The defoci.* Both builds fit the CTF at the asked sampling, while a micrograph's own pixel is the native one
times `N/O` in the base and `P/O` here. A pixel larger by `e` along an axis lowers the defocus fitted along it by
`2 e D`: the mean by `(ex + ey) D`, `astig_cos_um` by `2 (ex - ey) D`, `astig_sin_um` by nothing. Seed 1, this
build less the base, in nm, measured and predicted:

| Movie | Pixel x, y in A, base then here | `ex`, `ey` | `D` um | Mean | `astig_cos` | `astig_sin` | Allowance nm |
| --- | --- | --- | --- | --- | --- | --- | --- |
| B first | 1.299822, 1.300394 then 1.300451, 1.300076 | +4.84e-4, -2.44e-4 | 1.073 | -0.17, -0.26 | -1.83, -1.56 | -0.33, 0 | 1.56 |
| B second | the same | the same | 0.969 | -0.20, -0.23 | -0.74, -1.41 | +0.52, 0 | 1.41 |
| R first | 1.300334, 1.299812 then 1.300334, 1.300063 | 0, +1.93e-4 | 2.036 | -0.43, -0.39 | +0.80, +0.79 | -0.12, 0 | 0.79 |
| R second | the same | the same | 0.879 | -0.10, -0.17 | -0.30, +0.34 | -1.19, 0 | 0.34 |
| C both | 1.5 in both | 0, 0 | 1.94, 2.18 | +0.74, +0.27; 0 | +3.57, +0.42; 0 | +1.01, +0.51; 0 | 0 |

R over eight seeds, the base (`K/runs/base_R_sci_s<k>_t30`) and this build (seed 1 and
`K/runs/read_p3_R_sci_s<k>_t30`, made at the read on the build as it stood at the stop):

| R, eight seeds | Base mean (deviation) | This build's mean (deviation) | Shift |
| --- | --- | --- | --- |
| first movie, `mean_um` | 2.03595 (0.00000) | 2.03553 (0.00001) | -0.42 nm |
| first movie, `astig_cos_um` | +0.00263 (0.00001) | +0.00339 (0.00001) | +0.77 nm |
| first movie, `astig_sin_um` | -0.01849 (0.00001) | -0.01863 (0.00001) | -0.14 nm |
| second movie, `mean_um` | 0.87933 (0.00015) | 0.87912 (0.00005) | -0.21 nm, 1.5 deviations |
| second movie, `astig_cos_um` | +0.02645 (0.00017) | +0.02608 (0.00022) | -0.36 nm, 2.1 deviations |
| second movie, `astig_sin_um` | +0.02977 (0.00042) | +0.02901 (0.00036) | -0.76 nm, 1.8 deviations |

R's first movie is fitted alike to 0.003 nm by the base at every seed, and this build's means sit where the pixel
puts them: the shift is the pixel's, not a seed's. Its grid's node of the seed-1 verdict is 1.75 nm from the
base's over eight seeds. The second movie's fit moves by 0.15 to 0.42 nm between the base's seeds and does not
follow the prediction. C's pixels are the base's; its defoci move with its motion estimates, inside their
tolerances.

**What changed.** A native frame whose size is not efficient is padded on its high side to the smallest efficient
size, with its mean, inside `fft_crop_frames(frames, padded, cstack)`; no padded copy of a frame is made. `O` is
the even size nearest `P` times the scale, `W` as in Phase 2, and a sum that was inverted at `O` is trimmed on its
high side to `M`, the even floor of `N * O/P` (`invert_sum`); where `W = O` the warp writes `M` directly (ruling
R16's route, which C still takes at 1250 x 1200). `motion_patched` lays its patches over the native field in work
pixels, `1 + floor(extent)` an axis, and a patch is no larger than that field. The extractor reduces its frames
with the same kernel, to the saved padded and output sizes, in batches. On the gallery (records of the runs):
B `P` 3750 x 3840, `W` 2560 x 2646, `O` 2552 x 2614, `M` 2524 x 2612; R 11520 x 8192, 3600 x 2560, 3588 x 2552,
3588 x 2548; S unchanged (4096 is efficient); C 1250 x 1200 for `P`, `W` and `O`, `M` 1240 x 1200. The row's
`xdim` and `ydim` are `M`, its `smpd` the asked sampling; the CTF fit and the thumbnail take the size from the
image, and nothing else derives a size from the scale.

**Rulings applied.** R18, R19, R20 and R21 as above, noted in sections 7 and 8; R22 is Phase 5's. R14: S20's field is outside as in Phase 2; this build was run at seeds 2 to 8 on S20 and each
run's eight files are the bytes of the Phase 2 build's runs (`R/scratch/logs/p3_seeds_and_extraction.out`), so
Phase 2's table of eight seeds stands, 1.5 of the base's deviations, and S20 stops nothing. R15: the time rule as
restated. R16: the route without the transform pair, now with the trim. R9: one seed a list, the timing block
twice at each thread count. R10: the stop.

**Files changed in this phase** (16, all in the table; the last three under R18, R20 and R21:
`scripts/tools/preprocess_compare.py`, `scripts/tests/test_preprocess_bench.py`,
`docs/guides/preprocess_bench.md`): `src/main/image/simple_image.f90`,
`simple_image_fft.f90`, `simple_image_geom.f90`; `src/main/motion/simple_movie_stack.f90`,
`simple_motion_patched.f90` and their testers, `simple_motion_model_tester.f90`;
`src/main/preprocess/simple_particle_extractor.f90` and its tester;
`src/main/commanders/test/simple_test_motion_fixture.f90`; `AI_notes/policies/motion_correction_policy.md`; this
note. Not edited though the table allows it: the size function and its tester (they took the padded size since
Phase 2), the aligner, the model, the iterator, the record's reader.

**Decisions of the run, and where the code made a sentence read otherwise.**

- *How the mean enters (the phase note: "a row is copied into the thread's row buffer and its tail filled with the
  frame's mean").* A row is transformed with an empty tail. Its zero frequency is its sum; the frame's mean is
  those sums added in the rows' order, the same bits under any team. In the column pass the tail of every row
  enters as the transform of a tail of ones times the mean, and an added row as its zero frequency alone: the
  spectrum of the frame with its mean beyond its last sample, which the testers hold to the definition. The
  literal form needs the mean before the first transform, a second reading of every native frame. Measured at
  four threads on five movies, not quiet, `crop_s` against Phase 2's quiet runs: with the mean in a pass of its
  own B 4.49 to 2.13 s and R 20.17 to 26.22 s; from the rows' zero frequencies B 1.89 and R 21.17.
- *A column's buffer is a cache line longer than the column.* With 8192 rows the columns a thread holds together
  lay 64 KiB apart and shared the cache's sets: R's `crop_s` went from 21.17 to 19.15 s with the longer stride,
  and S20's, whose 4096 rows had the same stride since the base, from 4.45 to 3.95. No arithmetic changes: S is
  byte for byte Phase 2.
- *The extractor* keeps its frames as images. A batch is cropped to half spectra by the kernel and put back into
  the images for the weights and the inverse; the batches are bounded by a sixteenth of the motion bound, since
  every native frame is still held then. Frames that are neither scaled nor weighted stay as read. Its check of
  an EER movie's sampling after the crop is gone with the crop that made a sampling (it would have refused a
  padded EER movie); the read's own check of the decoder's size and sampling stays. Particles from the frames of
  the Phase 2 runs, Phase 2 text against this text: S20 the same bytes, B 1.9e-6 of an image's deviation.
- *A patch no larger than the field* (the review's finding). An axis of one patch took the magic box at or above
  the field and reached beyond it; before this phase it did so wherever the frames' size was not in that table,
  and a padded field, whose pixel count is usually odd, never is. It is clamped to the field's largest even size.
- *The fixture* has one set of sizes for the planted movie, the padded ones worked out by hand (`P` 378 x 240,
  `W` 280 x 180, `O` 272 x 172, `M` 260 x 170), and samples a frame at a pitch its caller gives.
- *The amplitude check keeps Phase 0's unpadded sizes* (frames 270 x 180, sums 260 x 172), so that its frozen
  reference and tolerance judge the same transform pair. The trim after the pair copies pixels and has no
  spectral check.
- *The padding rule's gradient case.* At ten times the scene's deviation across the frame the planted drift is
  off by 0.83 pixel. Instruments without padding and with it, largest error of the drift by gradient: 0: 0.043
  and 0.039; 1: 0.066 and 0.045; 2: 0.124 and 0.067; 3: 0.225 and 0.115; 5: 0.48 and 0.28; 10: 1.33 and 0.83.
  The mean in the margin is better than today's wrap at every gradient and neither holds 0.1 pixel at ten. The
  case stands at twice the scene's deviation with the bound `test_drift_removed` asserts, 0.1 pixel, unmoved.
- *Restated, none relaxed.* `test_reduction` (130 x 94 padded to 140 x 96, frames with a mean, its oracle the
  frame with its mean beyond its last sample, the zero frequency held apart), `test_origin_kept` (padded on both
  axes: the crops' bytes, components against the definition, the blob's place in a window, the mean kept),
  `test_whole_frame_sampling` (140/108), `test_round_trip` (padded sizes; its precondition "the work grid is
  finer than the output's" reads `< 0.98` where it read `< 0.97`: the padded sizes give 272/280), the patches' and
  the extractor's round trips on the padded grid.
- *Not covered:* SINGLE's time-series windows go through the same stack and are padded where their size is not
  efficient (section 5 leaves `tseries` out; unscaled, their sums keep their size). The Linux gate.

**Checks added, each shown to fail on a planted fault.** `movie stack`: `test_padded_frames`, the padding rule's
four cases on 152 x 122 padded to 160 x 126 (constant frames sum to the constant, scaled and not, shifted and
warped; a gradient, a bright structure at the padded edges and drift either way give the planted drift, scaled
and not); the equal-size route with a trimmed share; the round trip's patch bounds inside the native field.
`motion patches`: the lay-out from the field's first sample to its last (268 and 178 by hand) and
`test_one_patch_axis`. The landing rule on a run's records (`K/tools/geometry_check.py --landing`, worked out
apart from SIMPLE; four planted records fail it).

Plants on the final text (`K/plants/*.py` with `.diff`, `R/scratch/logs/p3f_plants.out` and `p3g_plants.out`): 61
built, 59 fail a suite. This phase's twelve: a centred trim (section 7's plant, owed since Phase 1: the sum is no
longer the scene at rest), no trim, the equal-size route writing the whole output, no padding, the tail's term
left out, the added rows left empty, the mean over the padded count, a tail one sample early, patches over the
padded array, a patch larger than the field, the extractor cropping without padding, and the amplitude plant on
the new text (0.354 against 0.0012). One older patch had gone stale and judged nothing until it was updated. The
two that pass are the limits recorded in Phase 2.

**The rules at the exit, as found at 08:53** (seed 1, the scientific block, 30 threads against the base's run).

| Rule | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| Geometry: acquisition the base's, the landing rule on the records, the row's `xdim`, `ydim`, `smpd` | 0 | 0 | 0 | 0 | 0 |
| Quality and image (`--within`) | **1** | **1** | 1 (R13) | 0 | **1** |
| Thread (`--thread-identity`, 1 against 30 threads) | 0 | 0 | 0 | 0 | 0 |
| Identity against Phase 2 (`--identity`; micrographs, models, CTF documents, STAR files) | | | 0, 8 of 8 | 0, 8 of 8 | |

Truth rule: `unit_motion` 1071 assertions on Release and Debug. The largest value over a list's two movies beside
its tolerance; B and R, whose sums differ in size from the base's, are judged on the lattice:

| List | `drift_px` | `local_px` | `intg_rms` | `mean_um` | `astig_cos_um` | `major_grid_um` | `intg_mean_in` | `intg_mean_edge` | `intg_norm_edge` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B | 0.017 / 0.05 | 1.2 / 2.0 | sizes differ | 2.0e-4 / 1e-3 | 1.8e-3 / 1.8e-3 | 2.0e-3 / 7.6e-3 | 2.2e-5 / 5e-4 | **4.4e-3 / 1.0e-3** | 1.1e-3 / 6e-3 |
| R | 0.046 / 0.11 | 0.20 / 0.26 | sizes differ | 4.3e-4 / 1e-3 | 8.0e-4 / 1e-3 | **1.7e-3 / 1.3e-3** | 8.6e-5 / 5e-4 | **4.3e-3 / 5e-4** | **6.8e-3 / 6e-3** |
| S20 | as Phase 2 | | | | **4.7e-3 / 3.8e-3** (R13) | | | reported | reported |
| S40 | as Phase 2 | | | | | | | reported | reported |
| C | **0.084 / 0.05** | 1.5 / 2.9 | 0.052 / 0.14 | 7.4e-4 / 1.9e-3 | 3.6e-3 / 6.6e-3 | 8.6e-4 / 2.1e-3 | 7.3e-5, reported | 0.023, reported | 2.6e-3, reported |

The patch decisions are the base's on every movie.

**The time rule as ruling R15 restates it, with `crop_s` asked to gain at four threads on B and R: met on every
line** (`K/tools/time_block.sh p3`, `R/scratch/logs/p3_time_block.out`, runs `K/runs/time_p3_*`;
`K/tools/time_table_r15.py`, `R/scratch/logs/p3_time_rule.out`, table `K/tables/time_r15_rule_p3.csv`). It was run
after the stop, for the read. All 20 slots have a quiet run; four attempts were refused for other load and
repeated. Seconds a block of five movies, the means of two runs, base then this build:

| List, threads | `crop_s` | `inverse_s` | `worker_s - read_s` | `inverse_s + combined_sums_s`; C: `combined_sums_s` | Peak GB |
| --- | --- | --- | --- | --- | --- |
| B, 4 | 4.54 to 1.88, gain (asked) | 3.11 to 0.76, gain (asked) | 24.9 to 18.3, gain | 7.14 to 2.88, gain | 5.5 |
| B, 30 | 0.82 to 0.57, gain | 0.62 to 0.20 | 6.51 to 5.78, gain | 1.53 to 0.90, gain | 5.6 |
| R, 4 | 20.15 to 18.70, gain (asked) | 4.27 to 2.51, gain (asked) | 61.9 to 57.8, gain | 11.27 to 8.46, gain | 28.5 |
| R, 30 | 5.28 to 5.38, within (split) | 0.85 to 0.59 | 17.6 to 17.3, within | 2.32 to 2.08, gain | 28.8 |
| S20, 4 | 4.46 to 3.88, gain | 4.88 to 1.56, gain (asked) | 33.5 to 29.3, gain | 6.36 to 3.37, gain | 14.1 |
| S20, 30 | 1.01 to 0.99 | 0.83 to 0.33 | 10.1 to 9.9, gain (split) | 1.33 to 0.97, gain | 15.2 |
| S40, 4 | 2.38 to 2.10, gain | 2.41 to 0.73, gain (asked) | 19.3 to 17.3, gain | 3.16 to 1.78, gain | 7.4 |
| S40, 30 | 0.51 to 0.50 | 0.46 to 0.21 | 6.39 to 6.10, gain | 0.71 to 0.56, gain | 7.7 |
| C, 4 | 0.62 to 0.50, gain | 0.50 to 0.32 | 10.09 to 10.03, within | 0.95 to 0.76, gain | 2.1 |
| C, 30 | 0.19 to 0.21, a rise, not asked | 0.12 to 0.08 | 3.26 to 3.27, within | 0.32 to 0.28, gain | 2.2 |

`combined_sums_s` alone rises on S20 and S40 as in Phase 2 (reported). Peak memory is Phase 2's.

**Extraction from the frames, reported** (`R/scratch/logs/p3_seeds_and_extraction.out`, `p3_extract_self_C.out`).
Against the base's particles at the base's boxes: C 0.34 and 0.09 of an image's deviation, S20 as in Phase 2, B
1.4 with correlations near zero. On B the boxes were picked on the base's micrograph, whose pixel is 3710/2526
native pixels where this one's is 3750/2552: the same corner in pixels is up to 1.2 pixels elsewhere at the far
edge, so the two stacks no longer show the same windows, as section 2 says of picks made before a repeated
correction. Each build's particles from the frames against its own particles from its micrograph, base then this
build: B 0.62, 0.53 and 0.62, 0.59; S20 0.56, 0.84 and 0.56, 0.78; C 0.61, 0.58 and 0.59, 0.58.

**Old-file rule: holds** (`R/scratch/logs/p3_old_file_rule.out`): status 0.

**The review of the diff** (a subagent given the phase's diff, the plan and the rules, read only; the kernel moved
under it and it read both forms): no defect in the numerical path; the pad by linearity, the buffers, the mean's
independence of team and batch, the sizes, the trim, the hand-overs, the extractor's layout and every other reader
of a micrograph's size checked. Taken from it: the extractor's batch bound, the patch within the field, the
reduction test padded on both axes with frames that have a mean, the drift cases scaled as well, the lay-out's
bounds by hand, the kernel's header, a policy sentence. Left with their reasons: the amplitude check's sizes and
the `0.98` above.

**Exit gates on the final text** (`K/tools/phase_exit.sh p3`, `R/scratch/logs/p3_exit.out`,
`p3_pixi_compile.out`): Release and Debug rebuilt without a warning; fast gate 15 of 15 on each (13 s, 56 s);
`scripts/check_tree.sh` passed; `unit_motion` 1071, `unit_image` 1067, `unit_numerics` 3878 assertions on both
builds; the run's 22 changed Fortran files compile without a warning under gfortran 15.3. Before the review's
fixes the Debug build corrected one real movie of B and of C without a runtime error.

| Exit item of Phase 3 | Outcome |
| --- | --- |
| Round-trip rule, the impulse on a frame padded on both axes, the centred trim's plant | met |
| Landing rule (the size function's table; the gallery's records) | met on five lists |
| Padding rule (four cases in the testers) | met, the gradient at twice the scene |
| Identity on S against Phase 2 | met: S20 and S40 byte for byte |
| Quality rule, at 08:53 | S40 met; S20 as R13 recorded; C failed on `drift_px` of a frame of zero weight, R on `major_grid_um` |
| Quality rule, under R18 and R20 | met on B, R, S40, C; S20 recorded (R13, R14) |
| Image rule, sums of two sizes on B and R, at 08:53 | interior met; the edge failed on B and R (`intg_mean_edge`; `intg_norm_edge` on R) |
| Image rule, under R19 | interior met on B and R; the edge reported, with the table of line means |
| Truth rule, thread rule | met |
| Time rule (R15), `crop_s` at four threads on B and R | met |

**Kept.** `K/runs/p3_<list>_sci_s1_t30` and `_t1` with their products: the phase's exit at seed 1 and, by R19,
the reference of every later phase. `K/runs/read_p3_R_sci_s<k>_t30` and `K/read_p3/` (the reviewer's),
`K/runs/time_p3_*` (records), `K/tables/p3_*`, `p3r_*` and `time_r15_rule_p3.csv`, `K/phase3_stop/`,
`K/review/phase3_review.diff`, `K/plants/p3_*` and the instruments (`instr_no_pad.py`, `instr_steep.py`,
`instr_phase2_text.py`), the tools `p3_rules.sh`, `geometry_check.py` and `within_verdict.py`.

**Asked at the stop, and answered.** The edge against a base that wraps: R19. A frame of zero weight and the
drift: R18. R's `major_grid_um`: the micrograph's own pixel moved with the padding, R20. **Left open, for the
read.** The rulings are the reviewer's and the maintainer may overrule them. The micrograph's pixel is within
5e-4 of the asked sampling on an axis in either build; Phase 5's report says where each list lands (R22). From
Phase 4 on a list's products are held to this phase's exit runs, the edge too (R19). Phase 4 is not started by
this session.

### Phase 4, the extractor at the full sampling (2026-12-30, the M5 Ultra, unattended): done

Paths as before; the phase's start texts are in `K/phase4_start/`, its journal is `R/state/journal_phase_4.md`.
Ruling R4 is applied here for the first time: the key is `mov_sampling=micrograph|native`, default `micrograph`,
`native` accepted only with `extractfrommov=yes`, and without the key extraction is what it was. Ruling R19's
second part too: the lists' products are held to the Phase 3 exit runs.

**What changed.** No file was added and none beyond the table's rows was edited;
`simple_fractionate_model_strategy.f90`, a row of this phase, is not changed by it.

| File | Change |
| --- | --- |
| `simple_parameters.f90`, `simple_parameters_parse.f90` | the key, a declared scalar bound in the parser |
| `simple_ui_preproc.f90` | an input of `extract` and of `reextract`, visibility Developer; in `reextract` active with `extractfrommov=yes` |
| `simple_commanders_pick.f90` | `validate_mov_sampling` before the strategy, so before `params%new`: another value stops, `native` without `extractfrommov=yes` stops |
| `simple_particle_extractor.f90` | `centre_on_frames`, the one place that makes a box's centre, in both modes; the native branch of `load_model_metadata` (frames at `P`, displacements as they are, the box, the sampling); `get_smpd`, `get_frame_per_mic` |
| `simple_extract_strategy.f90`, `simple_reextract_strategy.f90` | the stack's box and sampling asked of the extractor in native mode; the row's corner; `reextract`'s places and shifts; `osmpd` with movie frames refused on the command line |
| `simple_test_motion_fixture.f90`, `simple_particle_extractor_tester.f90` | `rest_from` (the scene from a place that is no whole pixel); `test_round_trip_native`, `test_native_box`, the default centre asserted where it is made |
| `docs/reference/programs/extract.md`, `reextract.md` | written by `scripts/command_reference.py` |
| the two policies | the native mode, the rows' convention, the limits |

**The arithmetic, as built.** The plan's, to the letter. `centre_on_frames` makes `c_O = corner + B_O/2`, both
zero-based, and scales it by the frames' pixels in a micrograph pixel, `P/O` an axis (1 without the mode); its
whole part goes to the window and the rest is added to a frame's sub-pixel shift with the motion; the polynomial is
read at that centre plus one. Without the mode the factor is 1.0 and the rest 0.0: the same numbers as before. The
native box is the even size nearest `B_O` over the model's nominal ratio (its native sampling over the
micrograph's nominal one); `box_pd` follows it; the sampling is the model's native one.

**Decided here, beyond the plan's letter.**
- The rows. A native stack's row and header hold the native sampling and box. A particle's `xpos`, `ypos` stay on
  the micrograph's grid and are the corner that with half the stack's box gives the centre there, `c_O - B_N/2`:
  exact (both boxes are even), the convention the STAR import writes for binned particles, and what the STAR
  writers read. A native corner cannot be a row: `c_N` is no whole pixel.
- `reextract` with the mode initialises the extractor at the top of a micrograph's turn (the model's `P/O` is
  needed for the places), reads the previous particles' pixel from the stack row's sampling against the
  micrograph row's (the micrograph's or the native one; another stops), moves a box by whole micrograph pixels and
  leaves the rest of each shift in native pixels. Its refusal of `osmpd` with movie frames moved from the worker's
  body to `validate_reextract_cline`, where the master stops at once; its message names the key.
- `extract`'s UI has no `extractfrommov` input (the key is accepted as a declared parameter): none was added.
- `nparts` is a required key of both programs: there is no shared-memory entry from the command line, and the
  programs were run over one part and over two.

**Identical without the key.**
- Extraction (`K/tools/p4_identity.sh`, `R/scratch/logs/p4_identity_final.out`): a build of the Phase 3 exit text
  (`K/build_p3text`, from `K/plants/instr_p3_text.py`) against the final build without the key and with
  `mov_sampling=micrograph`; `extract` and `reextract` with `extractfrommov=yes` on the Phase 3 exit runs of C, B
  and S20 at the base's picks, seed 1, one thread. Stacks byte for byte and the rows of `mic`, `stk`, `ptcl2D`
  and `ptcl3D` as text: no difference in any of the twelve comparisons. `reextract` with shifts that move boxes
  (below) against the same build: the same bytes on the three lists.
- The lists (R19; `R/scratch/logs/p4_lists.out`, `p4_identity_<list>.txt`): B, R, S20, S40 and C at seed 1 and
  30 threads on the final build against `K/runs/p3_<list>_sci_s1_t30`: `--identity` 0 on five, and the two
  micrographs, models, CTF documents and STAR files of each the same bytes. The phase does not touch what makes
  them; the runs were removed.

**The round-trip rule through native extraction** (`particle extractor` of `unit_motion`, 1119 assertions, 1071
at the phase's start). The planted movie's four particles near the micrograph's corners, boxes of 30 given on the
micrograph's grid: the box is 42 at the movie's sampling in a window of 48 from frames of the padded size; a
centre is the micrograph's times `P/O` an axis, a whole pixel and a rest between 0.12 and 0.42 from one; the shift
in every frame is the planted native drift and local motion there within 1e-4 pixel; a particle is the scene at
rest sampled every native pixel about that centre, correlation above 0.999 (the bound of the default test: it
refuses 0.1 pixel). `test_native_box`: boxes of 24, 28 and 208 give 34, 38 and 288, where the second axis's own
ratio gives 40 for 28 and either axis's 290 for 208. The bounds were set before the first run, which passed.
Phase 0's limit is closed: the place the polynomial is read at is asserted at `centre_on_frames` in both modes,
and `p0_extract_centre` fails.

**The programs, each value once and what each refuses** (`K/tools/p4_programs.sh` on the final build,
`R/scratch/logs/p4_programs_final.out`; the products judged by `K/tools/p4_native_check.py`). Seed 1, the base's
picks, the Phase 3 exit runs. The check takes its expectations from outside the run: the rows of the particles
before (for `extract`, those of the Phase 3 text's build at the same boxes), the sizes of this record's table,
and for the pixels the micrograph-sampled particles of the Phase 3 text's build, both averaged by area onto one
lattice of two micrograph pixels about the native particle's centre; the peak of their correlation, by a parabola
through three lags, must lie within 0.1 micrograph pixel of zero (set before the first run). `reextract` needs
shifts: an instrument (`K/plants/instr_p4_shifts.py`, never in the diff) makes `extract`'s master write some, up
to 3.7 pixels and different in `ptcl2D` and `ptcl3D`.

| List | Native box and sampling, from | Exact extent of an axis, `B_O * P/O` | `extract` native (one part; two parts) | `reextract` native of micrograph-sampled; of native particles | Whole-pixel moves; largest shift error | Farthest peak, micrograph pixel |
| --- | --- | --- | --- | --- | --- | --- |
| B | 822 at 0.885 A, 560 at 1.3 A | 822.88, 822.65 | 0; 0 | 0; 0 | 156, 150; 4.5e-7 pixel | 0.003 |
| S20 | 852 at 0.732 A, 480 at 1.3 A | 852.59, 852.59 | 0; 0 | 0; 0 | 108, 103; 4.6e-7 | 0.004 |
| C | 324 at 1.5 A, 324 at 1.5 A | 324, 324 | 0; 0 | 0; 0 | 131, 131; 2.4e-7 | 0.003 |

Checked in every native run: the stack rows' sampling and box and their counts, each stack's header (size, and
the pixel from its cell), the particle rows' corner (`c_O - B_N/2`, with `c_O` the centre before less the whole
pixels of the `ptcl3D` shift), what is left of both shifts times `P/O`, the defoci, the micrograph rows. With
`mov_sampling=micrograph` both programs give the bytes of the Phase 3 text's build. Refused, with status 1,
the message and no folder made: `mov_sampling=full` (`extract`) and `=movie` (`reextract`), "mov_sampling must be
micrograph or native"; `native` without `extractfrommov=yes`, "mov_sampling=native needs extractfrommov=yes";
`reextract` with `native` and `osmpd`. R has no picks in this run and was not extracted. The sampling a
reconstruction reads: `reconstruct3D box_crop=128` on B's native project gives a volume of pixel 5.683359 A,
which is 0.885 * 822 / 128 (the micrograph's box and sampling give 5.687500). The Debug build ran `extract` and
both `reextract`s in native mode on C and B without a runtime error, B's products passing the check.

**A defect the check found.** At its first run on B `reextract`'s native stacks carried 1.3 A in their headers:
the header's statistics were updated from the micrograph's image, and that update writes the image's sampling.
A particle image updates it now (`p4_reextract_header` is that fault). Nothing else of that run failed.

**The review** (a fresh agent, reading only; the diff in `R/scratch/p4_work/phase4.diff`). The default path and
the extractor's arithmetic: nothing found. I had added two stops beyond the plan, in `reextract` without the mode
and in `fractionate_model`, on stacks whose sampling is not their micrograph's; the review showed that such rows
also come from an import of binned particles, which those programs serve, and both stops were withdrawn: without
the key the programs are the Phase 3 text. Its other findings are the limits below; stale comments, the BENCH
line's box and three policy sentences were corrected.

**Plants.**
- The Fortran tests' plants on the final text (`K/tools/p2_plants.sh p4f`, `R/scratch/logs/p4f_plants.out`,
  `K/runs/p4f_plants`): 76 plants, the 62 of Phases 0 to 3 and 14 of the mode, each built into a scratch tree and
  taken through `unit_motion`, `unit_numerics` and `unit_image`: 75 fail. `p2_movie_pixel_unit` passes, Phase 2's
  recorded limit. `p0_extract_centre`, Phase 0's, fails now. Five extractor plants of Phases 0 and 1 were stale
  on this phase's text and carry the same faults on it. The mode's: the one-based centre scaled itself (the
  plan's plant), a rounded centre, the rest computed and not added to the shift, `N/M` for `P/O`, the nominal
  ratio for `P/O`, the axes swapped, the box from the second and from the first axis's ratio, the box not scaled,
  the displacements scaled in native mode, the frames cropped, the micrograph's sampling, the centre made with
  half the native box, the mode ignored by `init_mov`. `p4_box_from_first_axis` passed at first: 136 over the
  first axis's ratio is a tie, 189.0; the test's third box became 208 and the plant fails.
- The programs' checks (`K/tools/p4_program_plants.sh`, `R/scratch/logs/p4_program_plants_final.out`): 11 plants,
  each through the runs of `p4_programs.sh` on B that should see it: 11 fail. The one-based centre (the peaks read
  0.127 to 0.130 against 0.1); the picked corner in the row; the micrograph's sampling in the stack's row and in
  the particle images, so in the header; `reextract`'s shift left in micrograph pixels, its native previous
  particles read as micrograph-sampled, its row's corner, its row's sampling, its header; `native` accepted
  without the movies; any value accepted. A first form of the header plant, the sampling given to the stack's
  open, changed no output: the header's pixel is the image's that updates the statistics.

**Exit gates on the final text** (`K/tools/phase_exit.sh p4`, `R/scratch/logs/p4_exit.out`,
`p4_pixi_compile.out`): Release and Debug rebuilt without a warning; fast gate 15 of 15 on each (12 s, 54 s);
`scripts/check_tree.sh` passed, the command reference's two pages in step with the registry; `unit_motion` 1119,
`unit_image` 1067, `unit_numerics` 3878 assertions on both builds; the run's 28 changed Fortran files compile
without a warning under gfortran 15.3 with the Release and the Debug flags.

| Exit item of Phase 4 | Outcome |
| --- | --- |
| The key: declared, bound, validated before `params%new`, with its help in both programs' UI | met |
| Each program once with each value, and once with a value it must refuse | met on B, S20 and C; two refusals a program, and `osmpd` with the mode |
| Identical without the key | met: extraction byte for byte on three lists, the five lists' products byte for byte (R19) |
| Round-trip rule through native extraction, with its plants | met |
| The centre, the box, the sampling as the plan writes them | met in the testers and on the gallery |
| Stack headers, the particles' and stacks' rows, the sampling a reconstruction reads | met: the products' check on three lists, a reconstruction on B |

**Limits, for the read.** None is a stop; each is in the policy's limitations.
- Only `reextract` with the mode reads native particles rightly. `reextract` without it and `fractionate_model`
  read a corner, a box and a shift as micrograph pixels and write their stacks at the project's sampling: on
  native particles the centre is right (the rows' convention gives that), the box is the native one in micrograph
  pixels, a shift is misread by `P/O` and the stack row keeps the native sampling. They are not stopped: the stop
  that would do it also refuses imported binned particles (the review, above). Native particles go back to the
  micrograph's sampling by `extract` from their boxes.
- Two conventions for a corner are in the rows and nothing tells them apart: `reextract` with `osmpd` writes it on
  its own scaled grid, the native mode and the STAR import on the micrograph's. `reextract` with the mode takes
  any stack at the native sampling for the second, and `remove_duplicate_particles` (the project's, not this
  phase's) subtracts a native particle's shift, in native pixels, from a corner in micrograph pixels: a pair is
  judged with an error of the shifts' difference times `1 - O/P`. The cure is a decision on the rows, a mark on a
  native stack's row or one convention for all three, and it is the maintainer's.
- One native box and sampling is checked within a part; the master compares the parts' boxes only.
- The native mode holds a movie's padded frames: about 1.4 GB for B and 20 GB for R, which was not run.
  `reextract` with the mode reads a micrograph's movie before it knows whether a particle of it is left.
- No test in the tree runs the two programs: the strategies' side of the mode (the rows, the headers, the shifts,
  the refusals) is held by this record's scripts and their plants, as the gallery's rules are. A commander's
  refusal would have to be tested from a file this phase does not own.
- The peak check reads about half of a planted offset (the parabola through three lags of a two-pixel lattice):
  the one-based plant, 0.27 micrograph pixel, reads 0.13 against the bound 0.1.
- For Phase 5's report, beside what Phases 2 and 3 carried: the skill `simple-main-motion` does not know the key,
  the native mode or the rows' convention; `docs/algorithms/motion_correction.md` says nothing of the mode; the
  generated indexes are not regenerated.

**Kept.** `K/build_p3text` and `K/src_p3text` (the Phase 3 exit text built, the reference of "identical without
the key"), `K/plants/p4_*` and `instr_p3_text.py`, `instr_p4_shifts.py`, the tools `p4_identity.sh`,
`p4_programs.sh`, `p4_program_plants.sh`, `p4_run.sh`, `p4_native_check.py`, `K/phase4_start/`,
`K/review/phase4_review.diff`, `K/runs/p4f_plants/` (logs), and under `R/scratch/logs/` the outputs named above.
The runs' stacks were deleted; their logs and rows are in `R/scratch/p4_ident_<list>` and `p4_prog_<list>`.
Phase 5 is not started by this session.

### Phase 5, closing (2026-12-30, the M5 Ultra, unattended): done

Paths as before; the phase's start texts are in `K/phase5_start/`, its journal is `R/state/journal_phase_5.md`.
Rulings R17 and R22 are applied here for the first time (the eight seeds a list and the micrograph's own pixel,
both in the report), and R9's closing block.

**What changed.** No source. `docs/algorithms/motion_correction.md` (the sizes of a movie, with why a micrograph
may be a few pixels smaller than the scale says; the saved model and the refusal of an earlier build's; the
mode in one sentence), `docs/algorithms/fractionate_model.md` (the model's native pixels, the grids, the
refusal), `AI_notes/notes/planned/motion_work_grid_report.md` (new), `preprocess_card_port.md` (its status and
its base after this run, in its Progress), the plan's row of `AI_notes/notes/README.md`, this entry. The two
policies needed nothing more.

**The final tree through the gates** (`K/tools/p5_gates.sh`, `R/scratch/logs/p5_gates.out`; logs
`K/runs/p5_units/`). Release and Debug rebuilt without a warning; fast gate 15 of 15 on each (12 s, 67 s);
`scripts/check_tree.sh` passed. `unit_motion` 1119, `unit_image` 1067, `unit_numerics` 3878 and `unit_stream
suite=preprocessing` 65 assertions on both builds, in table order and with `SIMPLE_UNIT_ORDER=reverse`: 0 failed.
`test=stream_preproc` on the Release build: status 0, five simulated movies validated against their truth. The
whole tree with the maintainer's compiler (`K/tools/p5_pixi_build.sh`, `R/scratch/logs/p5_pixi_build.txt`,
`p5_pixi_configure.log`, `p5_pixi_make.log`, `p5_pixi_fast_gate.log`): the repository's Pixi environment,
gfortran 15.3.0 of conda-forge with its clang for C and C++, the configure line `scripts/simple_build.sh` makes
for a clean build inside Pixi (Release, `BUILD_TESTS=ON`, `USE_GTK=ON`, `USE_MLX=OFF`, `SIMPLE_CMAKE_ARGS` of
`pixi.toml`) in a tree of its own: 1083 Fortran sources compiled, no warning, installed, fast gate 15 of 15.

**The scientific block on the final tree** (`K/tools/p5_rules.sh`, `R/scratch/logs/p5_rules.out`, tables
`K/tables/final_*`; runs `K/runs/final_<list>_sci_s1_t30` and `_t1`, kept with their products, and
`final_<list>_sci_s<k>_t30` for seeds 2 to 8, which keep their CTF documents and records). Every run status 0.

| List | Geometry and landing | `--within` | Verdict under the rulings | Plain | Thread rule | `--identity` against the Phase 3 exit run |
| --- | --- | --- | --- | --- | --- | --- |
| B | 0 | 1 | 0: `intg_mean_edge` of both movies reported (R19) | 0 | 0 | 0, 8 of 8 files the same bytes |
| R | 0 | 1 | 0: `intg_mean_edge` twice, `intg_norm_edge` reported (R19) | 0 | 0 | 0, 8 of 8 |
| S20 | 0 | 1 | 0: `astig_cos_um` of the second movie, 0.00472 against 0.00376 um, recorded (R13); eight-seed means 0.00224 um apart, limit 0.00440 (R14) | 0 | 0 | 0, 8 of 8 |
| S40 | 0 | 0 | 0 | 0 | 0 | 0, 8 of 8 |
| C | 0 | 0 | 0 | 0 | 0 | 0, 8 of 8 |

The fields, the nearer of a list's two movies to its tolerance as value / tolerance, are in
`K/tables/final_fields.md` (every field, with the marks `wide` and the allowances of R20) and, the main ones, in the
report's section 3. R17: `K/tools/p5_seeds_table.py` writes, for every list and movie, the eight values, the mean
and the deviation of `astig_cos_um`, `astig_sin_um`, `mean_um`, `ctfres` and `ctfcc` for the base and for the
final tree (`K/tables/final_seeds.md`, `final_seeds.csv`); the report holds the means. R22: the micrograph's own
pixel a list and the defocus change it predicts beside the measured one (`K/tables/final_pixel.csv`; the
report's table). Both judge nothing beyond R14.

**The closing timing block** (`K/tools/p5_time_block.sh`, `R/scratch/logs/p5_time_block.out`, 12:04 to 13:03,
alone among this run's jobs; runs `K/runs/time_cbase_*` and `time_final_*`). For every list at 4 and at 30
threads the base, the final tree, the final tree, the base, each under `preprocess_bench.py quiet`: 40 slots with
a quiet run, one attempt refused (C at four threads, the final tree's first pass, 2.13 cores outside) and
repeated; loads at the slots' ends 1.6 to 6.5. No time block was left open by an earlier phase. The time rule as
R15 restates it, against the base's frozen runs and floors (`K/tools/time_table_r15.py crop=B,R`,
`R/scratch/logs/p5_time_rule.out`, `K/tables/time_r15_rule_final.csv`): status 0, every asked line met. Seconds a
block of five movies, the base's mean of this block to the final tree's, and for the peak memory the larger of
the two runs (`K/tools/p5_time_closing.py`, `K/tables/time_closing.md` with every run and the base's runs of
Phase 0 beside):

| List, threads | `worker_s` | `worker_s - read_s` | `crop_s` | `inverse_s` | `combined_sums_s` | `inverse_s + combined_sums_s` | Peak memory, GiB |
| --- | --- | --- | --- | --- | --- | --- | --- |
| B, 4 | 27.93 to 20.92 | 24.88 to 18.26 | 4.55 to 1.89 | 3.10 to 0.76 | 4.04 to 2.11 | 7.13 to 2.87 | 5.5 to 5.5 |
| B, 30 | 9.33 to 8.74 | 6.65 to 5.66 | 0.85 to 0.57 | 0.63 to 0.20 | 0.92 to 0.68 | 1.54 to 0.88 | 5.4 to 5.6 |
| R, 4 | 84.59 to 76.92 | 61.98 to 57.09 | 20.12 to 18.02 | 4.29 to 2.51 | 7.01 to 5.98 | 11.30 to 8.49 | 28.4 to 28.7 |
| R, 30 | 37.64 to 37.06 | 17.89 to 17.24 | 5.56 to 5.14 | 0.87 to 0.58 | 1.47 to 1.49 | 2.34 to 2.07 | 28.9 to 28.9 |
| S20, 4 | 34.96 to 30.80 | 33.64 to 29.18 | 4.55 to 3.87 | 4.90 to 1.54 | 1.48 to 1.81 | 6.38 to 3.36 | 11.7 to 14.0 |
| S20, 30 | 9.96 to 9.61 | 9.68 to 9.33 | 0.98 to 0.94 | 0.81 to 0.31 | 0.48 to 0.58 | 1.29 to 0.90 | 12.8 to 15.3 |
| S40, 4 | 19.62 to 18.76 | 19.38 to 17.25 | 2.39 to 2.08 | 2.40 to 0.73 | 0.75 to 1.05 | 3.15 to 1.77 | 6.8 to 7.4 |
| S40, 30 | 6.68 to 6.40 | 6.44 to 6.16 | 0.52 to 0.51 | 0.47 to 0.22 | 0.25 to 0.35 | 0.72 to 0.57 | 7.2 to 7.7 |
| C, 4 | 10.25 to 10.18 | 10.07 to 10.03 | 0.62 to 0.50 | 0.50 to 0.32 | 0.94 to 0.76 | 1.45 to 1.07 | 2.1 to 2.1 |
| C, 30 | 3.33 to 3.36 | 3.24 to 3.27 | 0.18 to 0.22 | 0.11 to 0.08 | 0.32 to 0.28 | 0.44 to 0.36 | 2.1 to 2.2 |

The transforms of five movies at the padded, the work and the output size: B 120, 250 and 15 (the base: 120 at
the native size and 245 at the scaled one); R 270, 550, 15 (270, 545); S20 270, 280, 15 (270, 275); S40 135,
145, 15 (135, 140); C 250, 500, 5 (250, 505). The sizes are those of Phase 3's entry. `combined_sums_s` alone
rises on S20 and S40 (reported, R15); `crop_s` on C at 30 threads rises by 0.04 s (0.18 to 0.22); the peak rises
on S20 by 2.3 to 2.5 GiB and on S40 by 0.5 to 0.6 (Phase 2's entry has the cause). The base's runs of this block
are near its runs of Phase 0 but not all within the floors: 11 of 60 slot-quantities differ by more, most of them
on S20 at 30 threads, 4 % faster now. The verdict is the tool's, against the frozen runs; read against this
block's own base with the frozen floors, the 24 asked lines hold as well.

**The artifacts for the maintainer's eye**: `K/read/<list>/<base|final>/` (`K/tools/p5_read.sh`), for the two
movies of the scientific block the micrograph, the thumbnail and the CTF diagnostic of each build, and
`K/read/<list>/index.txt`; 431 MB.

**Decided here.** The generated code map, test inventory and Fortran indexes under `AI_notes/specification/` are
not regenerated: they are outside the table and their diff would bury the change; the report names the two
commands. The skills are not edited; the report's section 7 holds the text for `simple-main-motion`,
`simple-main-image` and the owners' list. `build_pixi` was removed after its record; `R/repo/.pixi`, the
environment Pixi installed, stays (an ignored folder).

| Exit item of Phase 5 | Outcome |
| --- | --- |
| The final tree through the gates, both orders, `unit_stream suite=preprocessing`, `test=stream_preproc` | met |
| The whole tree with the maintainer's compiler and its fast gate | met |
| The scientific block at seed 1 through the quality, image and thread rules | met on five lists, under R13, R14, R19 and R20 |
| The timing block, base, final, final, base, under `quiet` | met: the time rule returns 0 |
| The tables a list, the artifacts for the eye | made |
| The pages for people | written; `check_docs_site.py` 0 problems |
| The report | written |
| `scripts/check_tree.sh` | passes |

**Kept.** `K/runs/final_*`, `K/runs/time_cbase_*` and `time_final_*` (records), `K/tables/final_*` and
`time_closing.*`, `K/read/`, `K/phase5_start/`, the tools `p5_*`, and under `R/scratch/logs/` the outputs named
above. The run ends here, for the maintainer's read.
