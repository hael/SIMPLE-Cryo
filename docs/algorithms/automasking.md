# Automasking in 3D refinement

This chapter is for a reader who wants to know which envelope a 3D refinement
uses, where that envelope acts, and how to read the masks a run writes.

## Problem

A particle occupies only part of the reconstructed box. Restricting the
reconstruction to an envelope around it keeps solvent noise out of the
estimate, and a mask is also needed to report a resolution that the solvent
does not dilute. An envelope that is too tight removes real density, however,
and multiplying two half-maps by the same mask raises their correlation by
itself. In SIMPLE, `automsk` chooses the envelope of a refinement, `envfsc`
chooses whether each iteration's Fourier shell correlation (FSC) between the
even and odd half-maps is corrected in that envelope, and `mskfile` supplies
an envelope from a file instead of computing one.

| Setting | Reconstruction support | Nonuniform cutoff taper | Iteration FSC | Final: FSC mask $M$, support $W$ |
| --- | --- | --- | --- | --- |
| `automsk=no` | sphere of `mskdiam` | none | direct FSC of the spherical half-maps | density envelope of the final average; sphere |
| `automsk=no mskfile=mask.mrc` | the mask in the file | none | direct FSC of the spherical half-maps | the file; the file |
| `automsk=density` | density envelope of the previous iteration | the density envelope | direct, or with `envfsc=yes` corrected in the density envelope | density envelope of the final average; the same |
| `automsk=nu` | density envelope of the previous iteration | the current half-pair's evidence envelope | direct, or with `envfsc=yes` corrected in the **previous** evidence envelope | last iteration's evidence envelope; density envelope of the final average |

In particle refinement `automsk=nu` requires `filt_mode=nonuniform` or
`filt_mode=nonuniform_lpset`. Density support also works without nonuniform
filtering. A `mskfile` requires `automsk=no`, and `envfsc=yes` requires
`automsk=density` or `automsk=nu`, so the two cannot be combined. The
refinement programs do not accept `automsk=tight`, which belongs to the
standalone mask programs.

An envelope acts in the reconstruction and in the FSC measurement, never on a
matching reference: the support a reference has is the support its
reconstruction gave it. The display maps carry no envelope either
([map postprocessing](postprocessing.md)).

### Defaults

| Program | Default `automsk` |
| --- | --- |
| `refine3D` | `no` |
| `refine3D_auto`, global and local | `nu` with the default nonuniform filter; `density` when `filt_mode` is not a nonuniform mode |
| `solve3D` | `no`; a requested `density` or `nu` acts from stage 7 |
| `refine3D_states`, `classify3D_refs` | `no` |
| `solve3D_cavgs`, `refine3D_states_cavgs` | always `no` |

The final all-particle reconstruction of a refinement takes `automsk` and
`mskfile` from the command line of the refinement it continues from; under
`solve3D` that is the last stage's command line.

## Model

**Density envelope.** SIMPLE builds the window for its preconditioned
conjugate-gradient (PCG) reconstruction from the previous iteration's even and
odd maps, solved on the `mskdiam` sphere without a prior. It averages the maps,
low-pass filters the average at `envmsklp` (default 20 Å), thresholds it by
Otsu's method and keeps the largest connected component. It then dilates the
component by `binwidth` layers and adds a cosine skirt of `edge` voxels
(default 6) at the working sampling. The dilation is at least 7.5 Å at every
sampling unless `binwidth` is given on the command line. The source map was
never cut by an earlier envelope, so a support that was too tight can grow back
in the next iteration. When the reference itself was solved on an envelope,
the spherical average is saved beside it as `recvol_stateNN_sphere.mrc` for
this purpose. A start volume carried across a stage boundary without that
average supplies the envelope from its prior-free half-maps.

**Nonuniform (NU) evidence envelope.** NU filtering compares candidate low-pass
filters by how well one half predicts the other. The evidence at each voxel
is the reduction in prediction error from the coarsest candidate to the best
candidate. SIMPLE smooths this improvement at `amsklp` (default 8 Å) and
segments it relative to the solvent median. The threshold `nu_msk_sig` defaults
to 3 Gaussian-scaled median absolute deviations above that median. If solvent
calibration or segmentation fails, SIMPLE uses a density envelope for the
cutoff and logs the fallback.

An envelope weight $w$ changes the selected filter-bank index $j$ to
$1+w(j-1)$. At zero weight each half retains its coarsest filtered density.
At full weight each retains its selected bandwidth. Across the soft edge the
two halves use the same weight to interpolate between their own filtered maps.
A detergent belt, for example, can lie inside the density support yet receive
the coarsest bandwidth under `automsk=nu` if finer filters add no reproducible
detail there. Its low-frequency density still contributes to matching. [Nonuniform filtering](nonuniform_filtering.md)

**Explicit mask.** `mskfile` names a real-space volume with values in
`[0, 1]`. SIMPLE reads it at the particles' original box and pixel size and
resamples it to the working box of each iteration. It replaces the sphere as
the support of every reconstruction in the refinement, the prior-free and the
regularized solves alike, and it does not change from one iteration to the
next. The iteration FSC is still measured on half-maps solved on the sphere.
No cutoff taper is applied when NU filtering is on.

Because the mask is fixed, it has to stay in register with the map. It must be
made in the frame of the starting reference, and the reference must not be
recentred during refinement (`center=no`). A support constrains the
least-squares solve to zero outside the mask. Density in the particle images
that lies outside the mask then has nowhere to go but the voxels inside it, and
biases them. A mask therefore has to enclose all the density the particles
carry, including a detergent micelle. A mask around one part of the particle
(focused refinement) calls for particles from which the rest of the density
has been subtracted.

## Algorithm

1. **Choose the support.** Under `automsk=no` the support is the sphere of
   `mskdiam`, or the `mskfile`. Under `automsk=density` or `automsk=nu` it is
   the density envelope of the previous iteration. Without a previous
   reference, the first solve uses the sphere; with `ml_reg=yes`, the
   envelope of the pair just solved supports the regularized solve of the same
   iteration.
2. **Reconstruct the state.** PCG solves the reference halves on the support.
   For the iteration FSC, PCG uses prior-free halves solved on the sphere from
   the same particle observations. When the support is the sphere, the
   reference solve supplies this measurement directly.
3. **Select the measurement mask.** With `envfsc=no`, report the direct spherical
   FSC. With `envfsc=yes`, apply the envelope to copies of the spherical halves.
   In density mode use the window of the reference solve, or the density envelope
   of the current pair at a spherical bootstrap. In NU mode use the envelope
   recorded with the incoming reference. A fresh NU run reports the direct FSC
   in the first iteration and publishes an envelope for the second.
4. **Correct for the mask.** For an envelope measurement, compute the masked
   FSC $t$. Independently randomize the phases of each half from the first shell
   where the direct FSC falls below 0.8, then apply the same mask and measure
   the randomized FSC $n$. Keep $t$ through the shell after the onset. From
   the following shell use $(t-n)/(1-n)$, bounded to $[0,1]$. SIMPLE keeps the
   direct curve if there is no usable onset or if its 0.143 crossing is finer.
5. **Filter.** With NU filtering, the cutoffs selected over the `mskdiam`
   sphere are tapered with the envelope of the mode: the reconstruction window
   under `automsk=density`, or the current evidence envelope under
   `automsk=nu`. Under `automsk=no`, with or without a `mskfile`, the cutoffs
   are not tapered.
6. **Read the result.** The reported FSC supplies the resolution crossings,
   the maximum-likelihood prior and the FSC input to filtering and matching.
   The directional cFAR diagnostic still describes the spherical pair. In
   `FSC MODE` (for example, in `RESOLUTION_STATE01_ITER086`), `support=sphere`
   identifies the pair used for the measurement. The same line reports the
   correction mask and outcome when one was used. Read `PCG SUPPORT` in the
   run log, or `recvol_stateNN_support.txt` beside the reference, for the
   window of the reference solve (`sphere`, `density` or `explicit`).

### Staged refinement

Particle `solve3D` activates a requested automask from stage 7. If NU filtering
starts later, the intervening masked stages use density mode. A run with fewer
than seven stages warns and runs with `automsk=no` throughout, so its final
reconstruction is solved on the sphere. When a grid change requires a new
startup FSC, SIMPLE preserves the curve belonging to the incoming reference set
while it rebuilds the working curve. A missing or changed file in a recorded
reference set is an integrity error. [Staged 3D refinement](solve3d.md)

### Final resolution

The final all-particle reconstruction solves prior-free halves over the full
box and corrects their FSC by phase randomization in a mask $M$, whatever
`envfsc`. It then solves the working reconstruction, the reference set the run
leaves, on a support $W$.

- $M$ is the density envelope of the average of the full-box halves, or the
  `mskfile` when one is given. A `mskfile` with a value outside `[0, 1]` by
  more than $10^{-6}$, or without a voxel above 0.5, stops the run. Under
  `automsk=nu`, $M$ is the last refinement iteration's verified evidence
  envelope, kept as `final_nu_envmask3D_stateNN.mrc` and resampled to the final
  grid; without a recorded envelope it is the density envelope.
- $W$ is $M$ under `automsk=density` and with a `mskfile`, and the density
  envelope under `automsk=nu`. Under `automsk=no` without a `mskfile`, the
  working reconstruction is solved on the sphere and $M$ serves the FSC only.

The delivered full-box halves remain unmasked. `rec_final_stateNN_mask.mrc`
holds $M$, and `rec_final_stateNN_fsc.tsv` records the mask's origin and the
four FSC curves. [Final map postprocessing](postprocessing.md#final-delivery)

### Files

- `automask3D_stateNN.mrc`: the density window PCG installed on the reference,
  or the cutoff taper of a spherical density-mode bootstrap; in a final, $W$.
  It is not written under `automsk=no`.
- `nu_envmask3D_stateNN.mrc`: the evidence envelope of the last iteration under
  `automsk=nu`, including a density fallback.
- `recvol_stateNN_sphere.mrc`: the prior-free average on the sphere, written
  beside a reference solved on a density or explicit window. It is the source
  of the iteration's display and, under `automsk=density` or `automsk=nu`, of
  the next density envelope.
- `recvol_stateNN_support.txt`: the support PCG installed on the reference.
- `final_nu_envmask3D_stateNN.mrc` and `rec_final_stateNN_mask.mrc`: the
  final's masks, described above.

## Rationale

The spherical solve lets density outside an earlier support contribute to the
next envelope. Measuring every mode on spherical halves also gives them a
common starting FSC. Multiplying both halves by the same envelope mixes
Fourier shells and can raise their apparent correlation. Phase randomization
estimates how much correlation survives masking after the original
high-frequency phase agreement has been removed.

The density envelope is conservative because a support that excludes imaged
density biases the map inside it. For the same reason the NU evidence envelope
only tapers bandwidth: a detergent micelle keeps its low-frequency density in
the matching references, while its high-frequency content does not steer the
alignment. An explicit mask follows the map neither in shape nor in position,
which is why it has to cover all imaged density and stay in register.

## Implementation

- Density segmentation and soft edges are in `src/main/image/simple_image_msk.f90`.
  NU evidence segmentation and cutoff tapering are in `src/main/nu_filt/simple_nu_filter_envmask.f90`,
  and `src/main/volume/simple_nu_state_filter.f90` chooses the taper envelope.
- `src/main/strategies/parallelization/simple_rec3D_exec.f90` selects the reference
  support, including the `mskfile`, and the measurement pair.
  `src/main/volume/simple_halfmap_diagnostics.f90` applies the iteration policy
  using `src/utils/filter/simple_fsc.f90`.
- `src/main/volume/simple_final_halfmaps.f90` selects the final measurement mask
  and writes the FSC record. `src/main/refine3D/simple_final_rec.f90` passes the
  refinement's mask settings to the final.
- The defaults are set in `src/main/commanders/simple/simple_commanders_refine3D.f90`
  and, for the stages of `solve3D`, in `src/main/solve/simple_solve3D_controller.f90`.
