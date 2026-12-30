# Sizes and samplings in motion correction: padding first, a work grid, a native model, the asked micrograph

Status, 2026-12-30: carried out by an unattended run on the M5 (the maintainer: "I need an autonomous run for
this dev"), launched 2026-12-30 at his word, all six phases. Written on `091519a5f`. Base: the copy's head at
the launch, recorded in Progress; nothing is pinned. Supersedes decision 5 of
[the card port](preprocess_card_port.md). Depends on [preprocessing in batches](preprocess_batched.md)
(validated: yes on the gallery). The card port waits for this (2026-12-30, Hans: "it needs to be dealt with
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
- **Sums.** A completed sum's spectrum is cropped from `W` to `O`, which is exact, inverted once and trimmed on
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
- **Quality rule.** `preprocess_compare.py --within baseline.json <base> <candidate>` returns 0 on the
  scientific block. Acceptance, retry and fallback are judged apart from the numbers. Raw offsets are compared
  on corresponding patch grids only; otherwise the field at common physical positions, in the micrograph's
  nominal pixels.
- **Image rule.** Equal sizes: `intg_rms` as today. Sizes that differ: the gate is replaced, not dropped, in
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
- **Time rule.** On the timing block at `nparts=1`, with `nthr=4` and with `nthr=30`, two runs each under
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
