# Review of sizes and samplings in motion correction

2026-12-30, of the revised [motion_work_grid.md](motion_work_grid.md), against `091519a5f`. The displacement
formulas, the B example (1.14 native pixels) and the split between file version and model version were
checked in the source. No gallery run was repeated.

**Verdict: the contract is the right one, and the phase order is the right one. Do not start until the
four conversions below are written so they cannot be applied twice.** Padding, a free work grid and a
native model are separable, and the note already separates them. What remains are formulas an
implementer can resolve in more than one way.

## What holds

A displacement in work pixels converts by `P/W`, and a native displacement converts to the micrograph
by `O/P`. Those are the same physical length, and they match a high-side pad whose first sample is the
native first sample. The B numbers in section 2 follow from the stated sizes. Keeping the polynomial
on `(x_N - 1)/(N - 1) - 0.5`, which is what [pix2polycoords](../../../src/main/motion/simple_motion_correct_utils.f90)
does today, means a later change of `W` does not reinterpret a saved coefficient.

Phasing the file before the grids is what makes a failure attributable. The existing
`--within` floors already cover a zero spread, and `preprocess_bench.py quiet` is the right timing
wrapper. Refusing version 1, rather than converting it on read, is the safe break.

Today's [fft_crop_frames](../../../src/main/image/simple_image_fft.f90) is the transform that already
registers the micrograph to the movie. The impulse plant is the right check that padding inside those
buffers does not move that origin. It has to be run on a frame that is actually padded, not only on a
crop of an already efficient image.

## Fix before the first patch

### 1. The native-extraction centre is one formula away from the forbidden conversion

Phase 4 writes `c_O = corner_O + B_O/2` and `c_N = c_O * P/O`, and calls `c_O` zero-based. Box-file
corners in this code are one-based: the extractor's centre is `corner + box/2`, and
`pix2polycoords` adds one. A one-based corner put through that formula is the conversion section 7
plants against ("a one-based position scaled directly").

Write the corner as a zero-based edge, or write the one-based form
`c_N = 1 + (c_O - 1) * P/O` and say which. The round-trip particles have to be planted as box-file
corners, not as coordinates invented in the tester. The native box is one square even size while
`P/O` can differ by axis: name the axis that sets it. On the gallery the other axis is off by a
fraction of a pixel; the formula should say so rather than leave the choice to the patch.

### 2. The STAR writer still scales, and the note does not tell it to stop

[write_doc](../../../src/main/motion/simple_motion_model.f90) divides shifts and polynomial
coefficients by `1/binning`. That division exists because the binary is in scaled pixels and the STAR
file is in movie pixels. Once the binary is native, the same division converts a second time.
Section 2 defines `d_STAR(t) = d_binary(t) - d_binary(1)` for the shifts and is silent on the
coefficients.

State both: the reported binning is nominal and is not applied to the numbers; the local
coefficients are the native coefficients, unscaled. The round-trip plant should fail if the old
division remains. Relion still has one binning for two axes. That limitation is already named; the
missing sentence is that this writer must not use it as a scale.

### 3. The acceptance residual has two legal units, and only one threshold

[polyfit_rmsd](../../../src/main/motion/simple_motion_patched.f90) is in the pixels of the grid that
was fitted. The threshold is 4 (5 for `first`/`relion`) and is stored as `gofx`/`gofy`. Section 2
says the residual is in work pixels, the threshold in micrograph pixels, and the stored value in
native pixels, with each component converted before the components are combined.

That is three units. Write the one comparison that is executed:
`r_O = r_W * O/W` against the existing threshold, and the one value that is stored. A fit done after
the shifts have already been multiplied by `P/W` must not be multiplied again; that double conversion
is already a plant, and this is where it would enter production. Combining the two components in
micrograph pixels is fine: the output anisotropy is the landing error, not the 0.9 % of the work
grid.

### 4. The image rule names a mapping it does not use

Section 7 maps the two sums by area averaging and calls that mapping band-limited. Area averaging is
not band-limited, and the next sentence says a Fourier resampler is out of the tool's reach. Keep the
split that is actually proposed: area averaging, mean and neighbour correlation in the comparison
tool; shell amplitudes of the planted sum in the tester, with the direct-to-output warp as the plant.
Delete the words "band-limited" from the tool's mapping. The tester's "not below the base" needs the
Phase 0 numbers and a tolerance; a strict inequality fails on rounding when the two sums are the same
image.

## Smaller corrections

- **Trim the high side.** The origin argument requires it, and the note only says trimming changes
  the extent. A centred trim would move every particle. Say it next to the pad.
- **The speedup is not yet a gate.** "Below the base" with no floor will fail a real gain smaller
  than the run-to-run spread, and will pass a gain that is only noise. Require the drop to exceed
  the floor. In Phase 2 the frame inverse moves to `W`; the sums are still cropped to today's `O`
  before their inverse, so `combined_sums_s` is not the quantity Phase 2 should have to improve.
  `inverse_s` is. `crop_s` in Phase 3 is the right timer for the pad.
- **Held-out seeds.** "Fails twice" can mean two seeds or two attempts. The card port's ruling is the
  second: rebuild from eight seeds, then stop. A seventh seed of the same method can exceed the
  maximum spread of six. Either adopt that ruling or say that a held-out failure widens the recorded
  spread instead of stopping the run.
- **The version message has to live in `read`.** [fractionate_model](../../../src/main/strategies/parallelization/simple_fractionate_model_strategy.f90)
  calls `motion_model%read` itself, before the extractor. A message that exists only on the extractor
  path will not be the message the old-file rule demands. The absent-file fallback in
  [init_mov](../../../src/main/preprocess/simple_particle_extractor.f90) must stay the fallback for a
  missing file, not for a version it did not recognise.
- **Weights.** [dose_weight_stack](../../../src/main/image/simple_image_ops.f90) takes one sampling,
  and the stack passes the first axis's. Per-axis lengths are a change to that procedure, not a new
  argument at the call. The index-space circle in `set_bands` stays, as section 3 says; decision 6's
  "same Fourier components" then means the same `lpstop` in Å on the first axis, not the same
  physical disc. One clause would stop those two sentences being read as a contradiction.
- **Do not call `find_larger_magic_box`.** Its table admits 13 and, past 12500, returns an even size
  with whatever factors it has. The new function belongs beside it and is not a search of that table.
  The Metal observation (non-powers of two above 4096) is not a host constraint; the card port has to
  remeasure, which Phase 5 already says.
- **Nominal sampling.** `get_smpd` returns the asked sampling, and the sums are built with it, while
  the pixels are at `s_N * P/O`. Keeping that is the stated default. The policy sentence is that the
  row is nominal and the CTF is told the nominal value. It should not be left as an accident of
  `get_smpd`.
- **An unscaled movie.** `M = N` and `M` the even floor of `N * O/P` disagree when `N` is odd. Odd
  native sizes already fail the crop; say the even floor wins.

## What not to reopen

Native units in the file, independent of the transform sizes. No key for the sizes. The work grid at
the smallest efficient size at or above the output, not at the padded size. One route, handed over a
phase at a time. The card stays behind this.
