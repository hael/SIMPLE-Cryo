# `automsk=file`: a focus mask in 3D refinement

Status: planned 2026-12-21 at base `0e5d81669` (with uncommitted edits of `docs/algorithms/` only), rewritten the same
day after the maintainer's second ruling: the mask is never a PCG support. Decisions 1 to 5 and 7 to 9 are the
maintainer's of 2026-12-21. Decision 6 follows from 1; the moves it names (`refine_tomo`, `reconstruct3D_wave`, the
oracles) and decisions 10 to 13 were proposed and written up without a separate ruling. Nothing implemented.
flex_pca's use of `mskfile` is the next plan.

## Why

`mskfile` is meant for focused masking: the user marks the region whose detail should drive alignment, and the rest
of the molecule must still take part at low resolution. Today the code does something else. The file is a PCG
support under `automsk=no` (`build_rec_state_support`) and the FSC mask of a particle final (`build_final_mask`).
A support that excludes imaged density takes that density out of the reference, and the reported resolution then
depends on what the user drew. The code check of 2026-12-21 also found:

- `refine3D_auto` defaults to `automsk=nu`, so a `mskfile` stops the run unless `automsk=no` is given too.
- Under `mkdir=yes` the existence check in `validate_parameter_consistency` runs after `setup_execution_context` has
  changed into the run directory, so a relative `mskfile` fails as "does not exist". `check_vol` resolves the
  `vol<N>` keys; nothing resolves `mskfile`.
- At a cropped grid the file is resampled by Fourier clipping (`read_and_crop`). On a simulated soft sphere (numpy,
  same clip and normalization, 128 to 80 voxels) the clipped mask is positive on 295 323 voxels against the mask's own
  81 217 (3-voxel edge). flex_pca met the same ringing and fixed it in `flex_support_volume` (clamp to [0, 1], zero
  below `FLEX_MSTEP_SUPPORT_FLOOR` = 0.05); with that floor no positive voxel is left outside the mask for 3- and
  6-voxel edges.
- `solve3D` copies the user's command line into every stage (`cline_refine3D = cline` in `simple_solve3D_utils.f90`).
- Plain `refine3D` defaults to `center=yes`; `calcrefvolshift_and_mapshifts2ptcls` can recentre the map each
  iteration while the mask stays where it is.
- The mask is not part of the state digest (`simple_refine3D_provenance`).

In the shared reconstruction code the only production caller of the explicit support is SINGLE `refine_tomo`, which
writes a density envelope of its previous stage map (`make_mask`) and passes it as `mskfile`: `automsk=density` by
hand, once per stage. `reconstruct3D_wave` takes its support from the same branch. The other callers are tests (the
flex state-refinement runs and the final-delivery oracles).

## Contract

- **The mask is never a PCG window and never enters an FSC.** Under `automsk=file` the support and every FSC mask
  are those of `automsk=density`.
- **The mask acts through the NU filter only.** Inside it the reference keeps the bandwidth its half-maps support;
  outside it takes the coarsest candidate (nominally 20 Å). The rest of the molecule therefore keeps its
  low-frequency density in the matching references while only the masked region contributes fine detail.
- **Equal to density mode except the cutoff field.** One iteration under `automsk=file` from the same start reference
  as one under `automsk=density` gives the same support window, prior-free and regularized pairs, FSC curves (direct
  and corrected), `automask3D_stateNN.mrc` and FSC record; only the NU cutoff field and the maps composed from it
  differ. (A spherical bootstrap without `ml_reg` is the exception: density mode then writes its cutoff taper as
  `automask3D_stateNN.mrc`, file mode does not.) A particle final under `automsk=file` equals the
  `automsk=density` final byte for byte.
- **Off state.** A run without a `mskfile` executes none of the new branches and is byte identical to the base at one
  thread under `automsk=no|density|nu`. Exceptions, by decision 6: `refine_tomo`, and `reconstruct3D_wave` runs that
  gave a `mskfile`.
- **Unchanged.** No mask multiplies a matching reference or a display. Shared-memory and distributed execution give
  identical results.

## Decisions and rulings (2026-12-21)

1. **`mskfile` is a focus mask**, never a PCG support and never an FSC mask, in every program. flex_pca and the flex
   tree, which read it as the support of their own solver, are the next plan and are not touched here (decision 10
   aside).
2. **`mskfile` sets `automsk=file`** in `refine3D`, `refine3D_auto` (all modes), `refine3D_states`,
   `classify3D_refs` and the reconstructions they run. A `mskfile` with `automsk=no`, `density` or `nu` stops the
   run ("mskfile sets automsk=file"); `automsk=file` without a `mskfile` stops it; `automsk=file` given with a
   `mskfile` is accepted. The parameters apply the rule when `automsk` is not on the command line; the commanders
   that set their own default (`refine3D_auto`: `nu` or `density`; `refine3D_states`, `classify3D_refs`: `no`) set
   `file` through one shared helper when a `mskfile` is given.
3. **Support and FSC are density mode's.** Under `automsk=file` PCG solves on the density envelope exactly as under
   `automsk=density`: the lag-one prior-free average on the sphere, the spherical bootstrap, the bootstrap replay
   window. Where an FSC mask is used it is the density mask: with `envfsc=yes` the window of the base solve (recorded
   as the `density` convention); in a particle final $M$ and $W$ are the density envelope of the full-box average.
4. **The NU taper is the mask.** The selected bank index $j$ becomes $1+w(j-1)$ with $w$ the mask's window at the
   working grid, as density mode does with its PCG window. The NU objective keeps the `mskdiam` sphere.
   `automsk=file` requires `filt_mode=nonuniform` or `nonuniform_lpset`. A final runs no NU filter: its command line
   gets `automsk=density` and no `mskfile`.
5. **Standalone `reconstruct3D` refuses a `mskfile`** ("no point in giving mskfile to reconstruct3D"). A
   reconstruction run by a refinement (`sphere_fsc` or `part` on its command line) accepts it: in the distributed
   path the NU filter runs there. The test is the one that refuses `envfsc=yes` on a standalone `reconstruct3D`.
6. **The explicit-support path is deleted**: the `mskfile` branch of `build_rec_state_support`, the `explicit`
   support kind and final mask origin, the explicit clause of `final_window_on_mask`, the rule in
   `validate_rec_common`. Its callers move: `refine_tomo` gives `automsk=density` with its envelope settings
   (`envmsklp` = its `amsklp`, `binwidth` and `edge` from `MASK_GROW_A`) on its child command lines and stops writing
   `tomo_mask.mrc`; `reconstruct3D_wave` refuses a `mskfile` and solves on the `mskdiam` sphere; the final-delivery
   oracles solve the same snapshot on the same window in-process instead of through `reconstruct3D mskfile=`.
7. **Centring.** `center=yes` with a `mskfile` is forced to `no`, and the run says so once (the master; worker parts
   apply the rule silently).
8. **`solve3D` and `solve3D_cavgs` refuse a `mskfile`.** `solve3D_addon` runs `solve3D` and is covered.
9. **No binarity check.** The mask has a soft falloff; it is not tested for one.
10. **One reader.** `flex_support_volume` moves to `simple_image_msk`: box equal to the particle box, Fourier crop to
    the target grid, clamp to [0, 1], zero below 0.05, diagnostics, plus the range checks the final applies today
    (values outside [0, 1] by more than 1e-6, or no voxel above 0.5, stop the run). The NU taper and flex_pca call
    it; the floor constant moves to `src/defs/simple_defs_volume.f90`.
11. **Paths.** `mskfile` is resolved as `check_vol` resolves `vol<N>`: prefixed under `mkdir=yes` when relative, made
    absolute and written back to the command line.
12. **Provenance.** Under `automsk=file` the state digest takes the text "focus-tapered NU cutoffs" and the voxel
    digest of the native mask (`final_voxel_digest`). No new output file: `automask3D_stateNN.mrc` holds the density
    window as under `automsk=density`, and `_nu_locres` shows the taper.
13. **Child command lines.** An internal caller that sets `automsk=no` or `density` on a child command line built
    from its own deletes `mskfile` with it (the spherical startup already does; the final by decision 4;
    `fractionate_model` and any other found by `rg` in Phase 0).

Defaults taken without a question: the floor also applies at the native box; the header pixel size is not checked
(`read_and_crop` does not trust it; the box is); the UI lists `file` among the `automsk` choices as "set by mskfile";
the log line is `MASKING | focus mask <path>` beside the `AUTOMASKING` line of `simple_convergence`.

## Not in this plan

flex_pca, the flex tree and the variance mask (`mskfile` as their solver's support): the next plan. Until then the
rule of decision 2 is not applied to `flex_pca`. Also out: signal subtraction; the NU evidence envelope combined with
a focus mask; the GUI widgets (UI metadata only). Files outside the table are out of bounds.

## Phases

**Phase 0: base.** Build (`./recompile.sh --with-tests`), static gate, and twice each:
`simple_test_exec test=unit_image suite=masks`, `test=unit_core suite=parameters`,
`test=lib_reconstruction suite=fractional_reconstruction`, the suite that calls `flex_support_volume`, and the
`flex_pca_blobs` sub-suites whose `refine3D_auto` runs give a `mskfile`. Two `refine3D maxits=1 nthr=1` runs on the
E25 recipe (below) under each of `automsk=no`, `density` and `nu`, byte compared: the off-state reference. The Phase 4
arms (a) and (b) on the base, three seeds, seed 1 twice. `rg` lists: callers that pair a `mskfile` with
`automsk=no` or set `automsk` on a child line; every policy and `docs/` page that names `mskfile`; generated UI
sources.
Exit: everything recorded (base failures recorded, not judged); each identity pair byte identical; the spread of arm
(a) recorded.

**Phase 1: one reader, resolved paths.** Decisions 10 and 11. Masks suite: a soft sphere at the native box read at a
cropped box is positive nowhere outside the native mask's domain dilated by one working voxel, stays in [0, 1], and
the box and range checks stop as specified; planted failure: the same assertion fails on `read_and_crop` plus clamp
without the floor. Parameters suite: a relative `mskfile` under `mkdir=yes` resolves to the absolute path of the
caller's file.
Exit: the tests pass and the planted failure was seen failing; flex outputs byte identical to Phase 0.

**Phase 2: `automsk=file` and the deletions.** Decisions 1 to 9, 12 and 13. The rule of decision 2, the standalone
refusal of decision 5 and the centring of decision 7 are pure functions, tested with every combination in the
parameters suite. Cases in `fractional_reconstruction`:
- one iteration under `file` and under `density` from the same start reference: support window digest, pairs, both
  FSC curves, `automask3D_stateNN.mrc` and record identical; the NU outputs differ;
- with NU filtering, a voxel of zero mask weight takes the coarsest candidate in `_nu_locres`, and a voxel of full
  weight in both windows the density run's label;
- with `envfsc=yes` the corrected curve equals the density run's;
- a particle final after a `file` stage equals the `density` final byte for byte, and its command line carries
  `automsk=density` and no `mskfile`;
- shared-memory and two-part distributed results are identical.
The final-delivery oracles move in-process; the flex state-refinement runs drop `automsk=no` and keep their mask as a
focus mask; `refine_tomo` and `reconstruct3D_wave` change as decision 6 says.
Exit: all cases pass; the Phase 0 identity runs reproduce byte for byte; every Phase 0 suite passes or keeps its
recorded base failure; `rg -n "explicit" src/main/strategies/parallelization/simple_rec3D_exec.f90
src/main/volume/simple_final_halfmaps.f90` finds no support kind or mask origin.

**Phase 3: policy and docs.** Policies: `automasking_policy.md` (roles table, an `automsk=file` section, the
explicit support removed), `final_delivery_policy.md` section 2, `reconstruct3D_policy.md` (explicit-mask paragraph,
standalone refusal), `refine3D_policy.md`, `wave_model_policy.md`, `test_environment_policy.md` where it names the flex
sweep's mask. Skill text that names `mskfile` is proposed in the report, not edited.

The masking pages of `docs/algorithms/` start from the state committed with this plan (Progress, plan preparation),
which describes the code at the base. Each page then says what the code does after Phase 2:

- `automasking.md`
  - *Problem*: `mskfile` is a focus mask that shapes the local bandwidth, not an envelope; the sentence "supplies an
    envelope from a file" goes.
  - *Mode table*: the `automsk=no mskfile=` row becomes `automsk=file` (set by `mskfile`): support the density
    envelope of the previous iteration; cutoff taper the focus mask; iteration FSC direct, or with `envfsc=yes`
    corrected in the density envelope; final $M$ and $W$ the density envelope of the final average.
  - *Rules*: `automsk=file` requires a nonuniform filter mode; a `mskfile` with another `automsk` stops the run;
    `envfsc=yes` takes `density`, `nu` or `file`; standalone `reconstruct3D`, `solve3D` and `solve3D_cavgs` refuse a
    `mskfile`; `center=yes` is turned off with a log line.
  - *Defaults*: a `mskfile` makes the mode `file` in `refine3D`, `refine3D_auto`, `refine3D_states` and
    `classify3D_refs`.
  - *Model*: the "Explicit mask" paragraphs become "Focus mask": the cutoff field $1+w(j-1)$ with $w$ the mask's
    window; full selected bandwidth inside, the coarsest candidate outside, so the rest of the molecule keeps its
    low-frequency density in the matching references; never a support and never an FSC mask; a soft falloff, given
    at the particles' box and in the reference's frame, resampled to the working grid with values clamped to
    `[0, 1]` and those below 0.05 set to zero. The paragraph on a support that excludes imaged density stays as the
    reason the density envelope is conservative, not as a requirement on the mask.
  - *Algorithm*: step 1 gives `file` the density support; step 5 tapers with the focus mask under `file`; step 6
    lists the support kinds `sphere` and `density`.
  - *Final resolution*: $M$ and $W$ never come from the mask; a final after `file` stages is the density final.
    The `mskfile` range-check sentence goes.
  - *Rationale*: one sentence: the focus mask acts on bandwidth, so imaged density outside it stays in the
    reference and the FSC does not depend on what was drawn.
  - *Implementation*: the reader in `src/main/image/simple_image_msk.f90`; the taper in
    `src/main/volume/simple_nu_state_filter.f90`.
- `nonuniform_filtering.md`, "Softening the cutoff outside the molecule": a paragraph for `automsk=file` (the taper
  is the focus mask, PCG keeps the density support); "In either mode" becomes "In every mode".
- `postprocessing.md`: step 1 names the density envelope only; step 2 drops the `mskfile` (M is the density envelope,
  or under `automsk=nu` the NU envelope; the working reconstruction is on the density envelope under `density`,
  `nu` and `file`, on the sphere under `no`); the last paragraph of *Rationale* drops "or a `mskfile`".
- `refine3d.md`: *Resolution estimate* ships maps on the sphere or the density envelope (`density`, `nu`, `file`);
  *Automasking and nonuniform filtering* replaces "with `automsk=no`, a `mskfile` can replace the sphere" by the
  focus mask acting through the NU taper, and the pointer names "a focus mask (`mskfile`)".
- `README.md` entry 12: "or a focus mask" in place of "or an explicit mask".
- Outside `docs/algorithms/`: `docs/reference/reconstruct3D_wave.md` loses the `mskfile` bullet (support the
  `mskdiam` sphere), and any SINGLE page Phase 0 finds for `refine_tomo` names `automsk=density`.

Exit: `check_docs_site.py`, `human_docs`, `doc_layout` and the static gate pass; `rg -n mskfile AI_notes/policies
docs` shows no sentence that makes the file a support or an FSC mask, outside the flex sections.

**Phase 4: validation on simulated data.** Fixture: the E25 recipe of `cont_refine3D_bench` (the embedded 1JYX
model, box 144, 1.3 Å, 1000 particles, SNR 1, poses perturbed by 15 degrees), `refine3D_auto` global with
`autoscale=yes`, as a measurement suite `suite=mskfile` of `cont_refine3D_bench`. Arms: (a) `automsk=density`; (b)
a soft whole-particle envelope of the truth map as `mskfile`; (c) a soft mask over about half of the particle (that
envelope times a soft sphere) as `mskfile`. Metric: per-particle rotation and shift error against the truth, median
and fraction within 5 degrees; no FSC is judged. Three seeds, paired per seed.
Gate (measured, frozen before the run): arm (b)'s median rotation error at most arm (a)'s plus twice the largest
seed-1 difference of Phase 0. Arm (c) is reported, not gated: a rigid phantom can show what focusing costs, not what
it gains; the gain needs a flexible complex (the maintainer's data). `refine_tomo` before and after on the FePt tilt
series is reserved for the maintainer.
Exit: the gate met, the report written.

| Phase | Change type | Gate |
| --- | --- | --- |
| 0 | measurement | none |
| 1 | identical, but a relative `mskfile` under `mkdir=yes` now resolves | flex outputs byte identical; masks suite with the planted failure |
| 2 | identical without a `mskfile` (but `refine_tomo`, `reconstruct3D_wave` with a mask); result-changing with one | Phase 0 identity runs; new cases; shared equals distributed |
| 3 | documents | docs checks, static gate |
| 4 | measurement with one gate | arm (b) against arm (a) |

## Common rules and stop conditions

No new parameter beyond `automsk=file`; no tolerance relaxed; bugs found on the way fixed in the phase that finds
them, with a file table row first. No new CTest entry. The reader is serial.

Stop when: a floor or tolerance would have to move; a file outside the table needs an edit; a run without a
`mskfile` changes (but the two named exceptions); a support or FSC under `automsk=file` would have to read the mask;
a `flex_pca_blobs` gate moves; the E25 fixture cannot run on the machine. No ruling waives the off-state identity,
the equality with density mode outside the cutoff field, or shared/distributed equivalence.

## Files

| Path | Purpose | Phases |
| --- | --- | --- |
| `src/main/image/simple_image_msk.f90`, `simple_image_msk_tester.f90` | the shared reader and its tests | 1 |
| `src/defs/simple_defs_volume.f90` | the floor constant | 1 |
| `src/main/flex/fit/simple_flex_pca_coupled_op.f90` | call the reader; delete `flex_support_volume` and its constant | 1 |
| `src/main/params/simple_parameters_phases.f90`, `simple_parameters.f90`, `simple_parameters_tester.f90` | path (1); `automsk` rule, standalone refusal, centring, `envfsc` rule, key comments (2) | 1, 2 |
| `src/main/strategies/parallelization/simple_rec3D_exec.f90` | explicit branch deleted; `file` in support, FSC correction and final pairs | 2 |
| `src/main/volume/simple_final_halfmaps.f90` | explicit mask origin deleted | 2 |
| `src/main/volume/simple_nu_state_filter.f90` | taper with the mask | 2 |
| `src/main/volume/simple_halfmap_diagnostics.f90` | FSC convention under `file` | 2 |
| `src/main/volume/simple_refine3D_provenance.f90` | digest | 2 |
| `src/main/refine3D/simple_final_rec.f90` | final takes `density` and no mask | 2 |
| `src/main/commanders/simple/simple_commanders_refine3D.f90` | defaults of `refine3D_auto`, `refine3D_states`, `classify3D_refs` | 2 |
| `src/main/commanders/simple/simple_commanders_solve3D.f90` | refusal | 2 |
| `src/main/commanders/single/single_commanders_tomo.f90` | `automsk=density` on child lines; `make_mask` deleted | 2 |
| `src/main/strategies/parallelization/simple_rec3D_wave_strategy.f90` | refuse a `mskfile` | 2 |
| `src/main/strategies/parallelization/simple_convergence.f90` | log line | 2 |
| `src/main/strategies/parallelization/simple_fractionate_model_strategy.f90`, `simple_refine3D_strategy.f90` | child lines, if needed | 2 |
| `src/main/strategies/parallelization/simple_rec3D_service_tester.f90` | `file` cases; oracles in-process | 2 |
| `src/main/commanders/test/simple_commanders_test_highlevel_cont.f90` | final suites lose the `mskfile` route (2); `suite=mskfile` (4) | 2, 4 |
| `src/main/commanders/test/simple_commanders_test_highlevel_flex.f90` | state refinements keep the mask as a focus mask | 2 |
| `src/main/ui/simple_ui_params_common.f90`, `src/main/ui/simple/simple_ui_refine3D.f90`, `simple_ui_heterogeneity.f90`, `simple_ui_reconstruct3D.f90` | `automsk` choice; `mskfile` as focus mask; removed from `reconstruct3D` and `reconstruct3D_wave` | 2 |
| `AI_notes/policies/3D/automasking_policy.md`, `final_delivery_policy.md`, `reconstruct3D_policy.md`, `refine3D_policy.md`, `wave_model_policy.md`, `AI_notes/policies/test_environment_policy.md` | contracts | 3 |
| `docs/algorithms/automasking.md`, `nonuniform_filtering.md`, `postprocessing.md`, `refine3d.md`, `README.md`, `docs/reference/reconstruct3D_wave.md`, a SINGLE page if Phase 0 finds one | pages for people | 3 |
| this note | progress and report | all |

## Progress

**Plan preparation, 2026-12-21, base `0e5d81669`.** The masking pages of `docs/algorithms/` were brought up to date
with the code at the base and committed with this plan: `automasking.md` rewritten (mode table with `automsk=no`
and `automsk=no mskfile=`, defaults per program, the density envelope's dilation floor and edge, the explicit
mask, the final's $M$ and $W$ in every mode, the short-`solve3D` fallback, the files); `postprocessing.md` step 2
corrected (under `automsk=no` without a `mskfile` the working reconstruction is on the sphere, not on $M$);
`README.md` entry 12 and the pointer in `refine3d.md`. They describe the explicit support this plan deletes; Phase 3
rewrites them. Checked: `check_docs_site.py`, `human_docs`, `doc_layout`, the static gate's house checks (its cmake
step did not run in the sandbox). `mkdocs build --strict` not run.

## Report

To be written at the end: what was learned, decisions taken under delegation, deviations, evidence, what is left
(the maintainer's read of a focused real dataset and of `refine_tomo` on FePt; flex_pca and the flex tree).
