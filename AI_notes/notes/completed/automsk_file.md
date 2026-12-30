# `automsk=file`: a focus mask in 3D refinement

Delivered, 2026-12-22: Phases 0 to 4 ran ([report](automsk_file_report.md)), the missed gate was accepted (ruling R11)
and the work is on master (`6654aece7`). Two reads are the maintainer's: a focused real dataset, and `refine_tomo` on
FePt (commands in the report). The status below is the plan's own, as written.

Status: implemented 2026-12-22 by the unattended run `mskfile_focus` on base `4975f946d`, uncommitted in the working
tree for the maintainer's review ([report](automsk_file_report.md)); Phase 4's gate was missed and accepted (ruling
R11). Planned 2026-12-21 at base `0e5d81669` (with uncommitted edits of `docs/algorithms/` only), rewritten the same
day after the maintainer's second ruling: the mask is never a PCG support. Decisions 1 to 5 and 7 to 9 are the
maintainer's of 2026-12-21. Decision 6 follows from 1; the moves it names (`refine_tomo`, `reconstruct3D_wave`, the
oracles) and decisions 10 to 13 were proposed and written up without a separate ruling (built as written, ruling R1).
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
| `src/main/image/simple_image_msk.f90`, `simple_image_msk_tester.f90` | the shared reader and its tests (2: a test header shortened, ruling R7) | 1, 2 |
| `src/defs/simple_defs_volume.f90` | the floor constant (2: its comment reworded, ruling R7) | 1, 2 |
| `src/main/flex/fit/simple_flex_pca_coupled_op.f90` | call the reader; delete `flex_support_volume` and its constant | 1 |
| `src/main/params/simple_parameters_phases.f90`, `simple_parameters.f90`, `simple_parameters_tester.f90` | path (1); `automsk` rule, standalone refusal, centring, `envfsc` rule, key comments (2) | 1, 2 |
| `src/main/params/simple_mskfile_rules.f90` (new) | the pure rule functions of decisions 2, 5, 7 and 8 and the shared helper of decision 2; a module of its own, since `simple_commanders_api` imports `simple_default_clines` whole (row added in Phase 0 for `simple_default_clines.f90`, moved in Phase 2) | 2 |
| `src/main/strategies/parallelization/simple_rec3D_exec.f90` | explicit branch deleted; `file` in support, FSC correction and final pairs | 2 |
| `src/main/volume/simple_final_halfmaps.f90` | explicit mask origin deleted | 2 |
| `src/main/volume/simple_nu_state_filter.f90` | taper with the mask | 2 |
| `src/main/volume/simple_halfmap_diagnostics.f90` | FSC convention under `file` | 2 |
| `src/main/volume/simple_refine3D_provenance.f90` | digest | 2 |
| `src/main/refine3D/simple_final_rec.f90` | final takes `density` and no mask | 2 |
| `src/main/commanders/simple/simple_commanders_refine3D.f90` | defaults of `refine3D_auto`, `refine3D_states`, `classify3D_refs` | 2 |
| `src/main/commanders/simple/simple_commanders_solve3D.f90` | refusal | 2 |
| `src/main/commanders/simple/simple_commanders_motion.f90` | `fractionate_model` deletes `mskfile` beside its `automsk=no` (decision 13; row added in Phase 2) | 2 |
| `src/main/ui/simple/simple_ui_postprocess.f90`, `src/main/commanders/simple/simple_commanders_volops.f90` | help text and a message that name the deleted explicit window (row added in Phase 2) | 2 |
| `src/main/commanders/single/single_commanders_tomo.f90` | `automsk=density` on child lines; `make_mask` deleted | 2 |
| `src/main/strategies/parallelization/simple_rec3D_wave_strategy.f90` | refuse a `mskfile` | 2 |
| `src/main/strategies/parallelization/simple_convergence.f90` | log line | 2 |
| `src/main/strategies/parallelization/simple_fractionate_model_strategy.f90`, `simple_refine3D_strategy.f90` | child lines, if needed; the staged NU bundle of `refine3D_auto` local requires the density window under `file` as under `density` | 2 |
| `src/main/strategies/parallelization/simple_rec3D_service_tester.f90` | `file` cases; oracles in-process | 2 |
| `src/main/commanders/test/simple_commanders_test_highlevel_cont.f90` | final suites lose the `mskfile` route (2); `suite=mskfile` (4) | 2, 4 |
| `src/main/commanders/test/simple_commanders_test_highlevel_flex.f90` | state refinements keep the mask as a focus mask (3: the header comment of `SWEEP_SUPPORT` still called it a support file) | 2, 3 |
| `src/main/ui/simple_test/simple_test_ui_highlevel.f90` | the choice `suite=mskfile` of `cont_refine3D_bench` (ruling R4) | 4 |
| `src/main/ui/simple_ui_params_common.f90`, `src/main/ui/simple/simple_ui_refine3D.f90`, `simple_ui_heterogeneity.f90`, `simple_ui_reconstruct3D.f90` | `automsk` choice; `mskfile` as focus mask; removed from `reconstruct3D` and `reconstruct3D_wave` | 2 |
| `AI_notes/policies/3D/automasking_policy.md`, `final_delivery_policy.md`, `reconstruct3D_policy.md`, `refine3D_policy.md`, `wave_model_policy.md`, `AI_notes/policies/test_environment_policy.md` | contracts | 3 |
| `AI_notes/policies/NU/nonuniform_filtering_policy.md` | the cutoff taper per mode, with `file` (ruling R4) | 3 |
| `AI_notes/policies/heterogeneity/refine3D_states_policy.md` | section 6 said no public focus-mask input exists; decision 2 gives `refine3D_states` one (row added in Phase 3) | 3 |
| `AI_notes/notes/README.md` | the index row of this note (ruling R4) | 4 |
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

**Phase 0, base measurement, 2026-12-21/22, dell (unattended run `mskfile_focus`), base `4975f946d`.**
`git rev-parse HEAD` 4975f946d0a1b14dc06476395ff237648d68ce79; GNU Fortran 15.2.1 20260123 (gcc-toolset-15); `nproc`
24; `uptime` at the start 23:53, load 0.44, 5.14, 5.59. Rulings applied here for the first time: R5 (the base is the
launched copy's HEAD, master is not followed), R4 (the three rows it names are in "## Files"), R2 (one more row,
`simple_default_clines.f90`, below). Run directory `~/agent_runs/mskfile_focus`; every path below is under its
`scratch/`. Files changed: this note only.

*Builds.* Two Release trees by the machine's recipe with `-DCMAKE_INSTALL_PREFIX=<tree>/install`: `base/build` from a
`git archive HEAD` (source `keep/base/src`) and `work/build` from the repository; `~/src/SIMPLE/.deps` copied into each
source (its OpenBLAS cache is for Pixi's GNU 15.3.0, so the configure built OpenBLAS 0.3.34 again for the toolset's
15.2.1). Two settings differ from the recipe, the same in both trees:
- `-DUSE_MLX=OFF`. The machine now has an RTX PRO 2000 (driver of 2026-12-21). The configure chose MLX with CUDA,
  tried to move its mlx-fortran clone to the head of main on GitHub and began building MLX from source in each tree,
  with different mlx-fortran build hashes in the two; the run may not download, the trees must match, and every gate
  of this plan is on the host.
- `-DCMAKE_EXE_LINKER_FLAGS=-static-libgcc`. With gcc-toolset-15 no executable of the base links:
  `__gcc_nested_func_ptr_created` and `_deleted` are undefined. `11858d75d` puts trampolines on the heap
  (`-ftrampoline-impl=heap`) and the toolset links libgcc_s through the system's GCC 8 `/lib64/libgcc_s.so.1`, which
  lacks them; the toolset's `libgcc_eh.a` defines them. A base failure of this toolchain, not of the code (the
  maintainer's own tree builds with Pixi's gfortran 15.3).

Fast gate 15 of 15 on both trees, static gate passed (logs `logs/builds/`).

*The code against the plan.* `git diff --stat 0e5d81669 HEAD -- src`: eight files, the host fallback of the master's
GPU solve (`simple_compute_route`, `simple_refine3D_demand`, `simple_rec_device_factory`, `simple_master_gpu_pass` and
their testers) and one assertion of `simple_rec3D_service_tester.f90` about that route; nothing this plan changes.
"Why" holds at the base except its second bullet: `mskfile` is bound with `add_file`, which makes a file that exists
in the launch directory absolute and writes it back before `mkdir=yes` enters the run directory (a probe,
`refine3D mkdir=yes mskfile=rel_mask.mrc atm_prior=yes`, stopped at the later `atm_prior` check, line 989, not at the
`mskfile` check). The `vol<N>` keys have no such binding, hence `check_vol`. Phase 1's parameters case is therefore a
guard that passes at the base too; decision 11 is built as written (R1).

*Suites, base, twice each.* `unit_image suite=masks` PASS (78 checks) twice; `unit_core suite=parameters` PASS (87)
twice; `lib_reconstruction suite=fractional_reconstruction` PASS (215) twice; `flex_pca_blobs nthr=4` PASS (180 checks;
233 s, 255 s) twice. `flex_pca_blobs` has no sub-suite selection, so the whole gate ran, its `mskfile` runs
(`run_state_refinements`, the hard sweep and its chain) included. Its two runs differ only in the seventh digit of the
truth correlations of the runs with the mask (threaded `refine3D_auto`); metrics `keep/phase0/flexblobs_base_*`.
No suite calls `flex_support_volume`: no test runs `flex_pca` with a `mskfile`. Phase 1's flex identity is therefore
`flex_pca` from the command line on the E25 fixture with `mskfile` (the arm (b) envelope at the native box 144, read
at `box_crop=72`, `nthr=1`; `keep/tools/flex_identity.sh`), which reaches the reader ("mskfile at box 72 smpd 2.600:
before clamp min=-0.071 max= 1.075 out-of-[0,1] fraction= 0.4626"); two base runs identical (73 files), reference
`keep/identity_base/flex`.

*Identity runs, the off-state reference.* Fixture `keep/fixture_e25` (seed 1 of the E25 fixture below). `refine3D
maxits=1 nthr=1` (`refine=cont objfun=euclid ml_reg=yes filt_mode=nonuniform lp=8 trs=5 athres_cont=15`,
`SIMPLE_SEED=20261221`) under `automsk=no`, `density`, `density envfsc=yes` and `nu`; `refine3D_auto maxits=1 nthr=1
nparts=1` under its default (`nu`) and `density`, which add the startup, the bootstrap, the registration pass and the
particle final. Every pair is byte identical, and every base run equals the same case on the work build. Exclusions,
fixed here: logs, plots and `BENCH/`; `*_diagnostics.txt` (wall times); the GUI's `metadata.json` (time stamps, pid,
paths); the bytes of `*.simple`, judged instead by its `ptcl3D`, `out` and `cls3D` segments (`print_project_field`)
with the run directory replaced; other text files compared with the run directory replaced (the provenance records
name the project file). A one-ulp plant in `recvol_state01_nu_filt.mrc` fails the comparison. Tools
`keep/tools/identity_{run,auto,cmp}.sh`, `compare_dirs.py`; base references `keep/identity_base/<case>`.

*`rg` lists* (`keep/phase0_rg_lists.txt`). Callers that pair a `mskfile` with `automsk=no`: the flex state refinements
and the hard sweep (`simple_commanders_test_highlevel_flex.f90` 446, 577), `refine_tomo` (its children run under the
default `no`), the final-delivery oracles of `simple_rec3D_service_tester.f90` (741, 1051, 1121) and the final suites
of `cont_refine3D_bench` (`STAGE_KEYS`). Production lines that set `automsk` on a child or on their own line:
`refine3D_auto` (`nu`, or `density` without a NU filter), `refine3D_states` and `classify3D_refs` (`no`),
`refine3D_states_cavgs` and `solve3D_cavgs` (`no`; the first refuses a `mskfile` already), `solve3D` (`no` on a short
run) and its stage lines (controller), the final (`prep_final_rec_cline`, which also forwards `mskfile`), the
spherical startup (`no`, and deletes `mskfile`), `fractionate_model` (`no` on its own line and on fresh child lines
that never carry a `mskfile`), `estimate_diam` (2D) and the `solve3D` planning strip. Policies that name `mskfile`:
`automasking_policy` (7), `final_delivery_policy` (4), `reconstruct3D_policy` (3), `refine3D_policy`, `wave_model_policy`,
`test_environment_policy` (1 each; the flex sweep's relative mask), `refine3D_states_cavgs_policy` (1, the refused keys:
still true). `docs/`: `algorithms/automasking.md` (11), `postprocessing.md` (5), `refine3d.md` (3),
`reference/reconstruct3D_wave.md` (1); no SINGLE page describes `refine_tomo`'s mask (its UI's `amsklp` text, "the
density envelope (the PCG support)", stays true). Skills: `simple-main-flex`, `simple-main-volume`
(`references/lifecycles.md`), `simple-nonuniform-regularization` (`references/nonuniform-regularization-map.md`),
`simple-refine3d` (`references/volume-postprocessing.md`): proposals for the report. Generated UI sources:
`simple_ui_default_values.f90` (`scripts/default_audit.py`) and `simple_args.f90` regenerate at build; neither is edited.

*What `file` must do at each reader of `params%automsk`.*
- `simple_parameters_phases.f90`: the mode `select case` stops on anything but `density|nu|tight|no`, so `file` is
  added with the rule of decision 2 and decision 4's nonuniform requirement (checked after the `filt_mode` flags, as
  `nu`'s is); `nu_filt3D` keeps `no|nu`; `mask` and `automask` refuse `file` as they refuse `nu`; `envfsc=yes` accepts
  `file`; `l_density_envelope` (the dilation floor and the `envmsklp` check) includes `file`; the `mskfile` check
  follows decision 11.
- `simple_rec3D_exec.f90`: `rec_density_support_enabled` (`/= 'no'`) gives `file` the density support already; the
  `mskfile` branch of `build_rec_state_support` goes. `l_correct_fsc` (`density|nu`) and `correct_pair_fsc` (no default
  case: `file` would correct nothing) take `file` as `density`. The NU window pointer needs nothing (under `file` the
  filter tapers with the mask). The final's `explicit` clauses go; no final runs under `file`. `validate_rec_common`
  loses the explicit rule and names `file`.
- `simple_nu_state_filter.f90`: the envelope step runs for `density|nu`; `file` tapers with the mask read at the
  filter's grid and writes no file. `density`'s two branches stay (its bootstrap writes the taper as
  `automask3D_stateNN.mrc`, `file`'s does not).
- `simple_halfmap_diagnostics.f90`: `iteration_fsc_convention` gives `density` for `file` under `envfsc=yes`; the
  support vocabulary loses `explicit`.
- `simple_refine3D_provenance.f90`: the set takes `automask3D_stateNN.mrc` when it exists (under `density` with NU it
  is required); `file` takes it when it exists and takes no NU envelope. `settings_identity` already digests the mode
  string; under `file` it adds "focus-tapered NU cutoffs" and the native mask's voxel digest.
- `simple_refine3D_strategy.f90`: the FSC convention calls follow the owner; `stage_nu_envelope` stays `nu`'s; the
  staged NU bundle of a local `refine3D_auto` requires the density window under `density` and must under `file` (the
  row's purpose now says so); the spherical startup deletes `mskfile` already.
- `simple_rec3D_service.f90`: `no_automsk` sets `no` and restores the caller's value; under `no` nothing reads the
  mask once the explicit branch is gone. No edit.
- `simple_final_rec.f90`: `final_rec_mask_settings` passes the refinement's mode through and the child line takes its
  `mskfile`; under `file` (given, or implied by a `mskfile` on the refinement's line) the child gets `automsk=density`
  and no `mskfile`. `retain_final_nu_envelopes` stays `nu`'s.
- `simple_convergence.f90`: the AUTOMASKING line prints `on, MODE file`; the `MASKING | focus mask <path>` line goes
  beside it.
- The `solve3D` controller: `file` never reaches it (`solve3D` refuses an `automsk` other than `no|density|nu` and will
  refuse a `mskfile`). No edit.
- Standalone programs that branch on "not `no`" (`fsc`, `fsc_area_score`, `uniform_filter3D`, `postprocess`, `mask`):
  `file` reaches them only by hand, with a `mskfile` and a nonuniform filter; they then automask as under `density`.
- Child lines: `flex_pca`'s line from the state initializer (`simple_refine3D_flex_init.f90`, `cline_flex = cline`)
  will carry `automsk=file` beside the `mskfile` it carries today; flex reads neither `automsk` nor the shared PCG
  (its delivered state maps run `reconstruct3D` on a fresh line without either), so its solver is unchanged.

*The shared helper.* Decision 2's helper and the pure functions of decisions 2, 5 and 7 go to
`src/main/params/simple_default_clines.f90`, the owner of command-line defaults that several commanders apply (row
added; the parameters suite already imports it).

*Arms (a) and (b) on the base.* The measurement suite Phase 4 adds was written first on a copy of the base
(`keep/bench/src`, patch `keep/bench/bench_patch.diff`, built as `bench/build` with the same flags; the production code
is the base's). Fixture: the E25 recipe (the embedded 1JYX model centred, box 144, 1.3 Å, 1000 particles, E25's CTF
spread, SNR 1, poses perturbed by 15° about a random axis and 2 px); seed $s$ is `simple_test_exec seed_offset=s`,
which moves the particles, the perturbation and the runs' draws. `refine3D_auto` global (`prob_neigh`, `autoscale=yes`,
its own `maxits`, 4 here) at `nthr=8`. Masks: the envelope is the truth low-passed at 15 Å, above 10% of its maximum,
holes filled, grown 6 Å, cosine edge 6 Å (it holds all of the truth's positive mass at full weight; 27.2% of the box
above 0.5); the half mask is the envelope times a soft sphere centred 40 Å along x with the radius that holds half of
the envelope's sum (68.7 Å). Metric: the rotation error up to the declared D2 of 1JYX (`group_errors`, as the gate's
stages f to h; every run settles in a D2 mate of the truth's frame, the plain median is 179.5 to 179.8°), its median
and the fraction within 5°, and the median shift error. At the base, arm (b) runs with `automsk=no mskfile=` (the
explicit support): its numbers describe the old behaviour and gate nothing.

| seed | nthr | (a) median ° | (a) within 5° | (a) shift px | (b, old) median ° | (b, old) shift px |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 8 | 0.4706381 | 1.000 | 0.2091 | 0.4541339 | 0.2166 |
| 1 (again) | 8 | 0.4706381 | 1.000 | 0.2091 | 0.4541339 | 0.2166 |
| 1 | 4 | 0.4714689 | 1.000 | 0.2093 | 0.4537030 | 0.2167 |
| 1 | 6 | 0.4706374 | 1.000 | 0.2092 | 0.4537030 | 0.2166 |
| 1 | 12 | 0.4714689 | 1.000 | 0.2092 | 0.4541339 | 0.2166 |
| 2 | 8 | 0.3825730 | 1.000 | 0.1088 | 0.2960753 | 0.0979 |
| 3 | 8 | 0.7486042 | 1.000 | 0.1481 | 0.7564052 | 0.1500 |

Seed 1 run twice at 8 threads is byte identical (projects, maps): the literal seed-1 difference is 0. The same seed at
4, 6 and 12 threads differs only in floating-point order and moves arm (a)'s median by at most 0.0008315°; these are
the seed-1 replicates the gate takes its spread from. Tables and metrics: `keep/phase0/`.

*The gate of Phase 4, frozen.* Phase 4 runs `simple_test_exec test=cont_refine3D_bench suite=mskfile nthr=8
seed_offset=s` for $s$ = 1, 2, 3 on the final working build: the suite above, ported with arm (b) given `mskfile`
alone and arm (c) added. With $\Delta(s)$ = `b_median_rotation_error_deg` − `a_median_rotation_error_deg` of seed $s$
(the metrics of that run's `metrics.tsv`), the gate is met when $\Delta(s) \le 2D$ = 0.001663° for each of $s$ = 1, 2,
3, where $D$ = 0.0008315° is the largest difference among arm (a)'s seed-1 medians above (measured). Each seed is
judged on its own pair, as "paired per seed" reads. Why the thread replicates: with the two identical runs alone $D$
would be 0 and the gate would compare (b) with (a) at no margin; the replicates show what rounding alone does (the
medians take two values 0.0008° apart in either arm), which a margin of $2D$ covers.
Expected besides, as the off-state invariant and not part of the gate: Phase 4's arm (a) medians equal the base's
(0.4706381, 0.3825730, 0.7486042) to the last digit, and its seed-1 particle stack and seeded project equal
`keep/bench_runs/base_s1_r1`'s. Reported, not gated: arm (c), the fractions within 5°, the shift medians, each
$\Delta(s)$.

What it means, in short: every case this plan touches is deterministic at a fixed seed and team, so the identity
gates are bytes; on this fixture the masking regimes differ by hundredths of a degree, the base's sensitivity to
rounding by under a thousandth.

**Phase 1, one reader and resolved paths, 2026-12-22, dell, base `4975f946d`.** Decisions 10 and 11, built as
written (ruling R1, applied here for the first time); in `simple_image_msk.f90` the change is one `public ::` line
and an appended routine, nothing else moved or reformatted (ruling R6). Files changed:
`src/main/image/simple_image_msk.f90`, `simple_image_msk_tester.f90`, `src/defs/simple_defs_volume.f90`,
`src/main/flex/fit/simple_flex_pca_coupled_op.f90`, `src/main/params/simple_parameters_phases.f90`,
`simple_parameters_tester.f90`, this note. Paths below are under `~/agent_runs/mskfile_focus/scratch/`.

- *The reader.* `read_mskfile(mskfile, box, smpd, mskdiam, box_t, smpd_t, img, tag)` in `simple_image_msk`: the
  file is cubic at the particles' box; its native weights lie in [0,1] within 1e-6 with a voxel above 0.5, or the run
  stops (the final's checks); `read_and_crop` to the working grid, clamp to [0,1], zero below `MSKFILE_FLOOR` (0.05,
  `simple_defs_volume`, the value of flex's `FLEX_MSTEP_SUPPORT_FLOOR`), the ringing and occupancy diagnostics with
  `tag` in the log (`MSKFILE (<tag>): ...`). Its arithmetic is `flex_support_volume`'s, line for line;
  `flex_support_volume` and its constant are deleted and `flex_env_new` calls the reader. Two things change for
  `flex_pca` with a `mskfile`: its two log lines read `MSKFILE (flex_pca covariance box)` instead of
  `FLEX_PCA PCG SUPPORT (covariance box)`, and a mask outside [0,1] or with no weight above 0.5 now stops it.
- *Paths.* `check_vol` of `resolve_parameter_sources` became `check_input_file(fname, key, what)` and resolves
  `vol<N>` (as before) and `mskfile`: relative under `mkdir=yes` gets the run directory's parent, the file must
  exist, the command line takes the absolute path. The existence check in `validate_parameter_consistency` is gone
  (its message read "mskfile does not exist: X", now "mskfile X does not exist"). As Phase 0 found, `add_file` already
  resolved a file of the launch directory, so the new case is a guard and passes at the base too.
- *Tests* (names and fixture sizes set here). `masks`: `test_read_mskfile_domain`, a soft sphere written at box 128,
  1 Å (radius 30 px, cosine edge 3 and 6 px) read at box 80, 1.6 Å: every weight in [0,1], the plateau above 0.9, no
  positive weight farther than one working voxel (sqrt(3) x 1.6 Å) beyond the sphere's domain; a control asserts that
  the crop clamped without the floor is positive there. `test_read_mskfile_stops` (a forked child per case, box 32
  read at 20): a mask of another box, a weight of 1.01, a weight of -0.01 and a mask of weights at most 0.5 stop the
  child; the sphere and a weight of 1 + 5e-7 do not. `parameters`: `test_mskfile_relative_path`, `make_cavgs
  mkdir=yes mskfile=focus.mrc` from a fixture: the run enters `1_focus` and the parameters and the command line hold
  the absolute path of the fixture's file.
- *Planted failure.* The floor's line replaced by a comment, rebuilt: `masks` FAIL, 2 of 92 checks, "no weight outside
  the native domain dilated by one working voxel expected=0 actual=233088" (edge 3) and "actual=234750" (edge 6);
  removed, rebuilt, PASS. Log `keep/phase1_plant_masks.log`.

Exit. The tests pass: `unit_image suite=masks` PASS 92 checks (78 + 14), three times; `unit_core suite=parameters`
PASS 90 (87 + 3), twice; `unit_image`, `unit_core` and `unit_heterogeneity` whole PASS (logs `logs/suites/p1_*`). The
planted failure was seen failing (above). Flex outputs byte identical to Phase 0: the command-line `flex_pca` run with
`mskfile` (Phase 0's `keep/tools/flex_identity.sh`, `nthr=1`) twice on the working build against
`keep/identity_base/flex`: 73 files identical each time, the log showing the reader at work ("MSKFILE (flex_pca
covariance box): at box 72 ... out-of-[0,1] fraction= 0.4626", the base's numbers). Besides: the six Phase 0 identity
cases reproduce byte for byte (the `vol<N>` resolution changed form); fast gate 15 of 15; `check_tree.sh` passed;
`align_fortran_decls.py` run on the six Fortran files (it realigned the new lines of `simple_image_msk.f90` and the
tester's import block); no compiler warning in them (recompiled from `compile_commands.json`,
`keep/tools/warn_check.py`, since the library builder rebuilds by content). Left for later: the generated indexes of
`AI_notes/specification/fortran-indexes/` still name `flex_support_volume` and `check_vol`; they are regenerated by
their commands, not edited, and are outside the file table.

**Phase 2, `automsk=file` and the deletions, 2026-12-22, dell, base `4975f946d`.** Decisions 1 to 9, 12 and 13, built as
written (R1); in the files the other run also edits (R6) the changes are the lines the plan needs. Files changed:
`src/main/params/simple_mskfile_rules.f90` (new), `simple_parameters.f90`, `simple_parameters_phases.f90`,
`simple_parameters_tester.f90`; `src/main/commanders/simple/simple_commanders_refine3D.f90`,
`simple_commanders_solve3D.f90`, `simple_commanders_motion.f90`, `simple_commanders_volops.f90`;
`src/main/commanders/single/single_commanders_tomo.f90`;
`src/main/commanders/test/simple_commanders_test_highlevel_cont.f90`, `_flex.f90`;
`src/main/strategies/parallelization/simple_rec3D_exec.f90`, `simple_rec3D_service_tester.f90`,
`simple_rec3D_wave_strategy.f90`, `simple_refine3D_strategy.f90`, `simple_convergence.f90`;
`src/main/volume/simple_nu_state_filter.f90`, `simple_halfmap_diagnostics.f90`, `simple_final_halfmaps.f90`,
`simple_refine3D_provenance.f90` (and its tester); `src/main/refine3D/simple_final_rec.f90`;
`src/main/ui/simple_ui_params_common.f90`, `simple/simple_ui_refine3D.f90`, `simple_ui_heterogeneity.f90`,
`simple_ui_reconstruct3D.f90`, `simple_ui_postprocess.f90`; this note. Paths below are under
`~/agent_runs/mskfile_focus/scratch/`.

*Rows (R2).* `simple_default_clines.f90`, the row Phase 0 added for the shared helper, became the new module
`simple_mskfile_rules.f90`: `simple_commanders_api` imports `simple_default_clines` whole, and names added there would
widen that umbrella (skill `simple-main-apis`). Added in this phase: `simple_commanders_motion.f90` (decision 13 names
`fractionate_model`) and `simple_ui_postprocess.f90` with `simple_commanders_volops.f90` (help text and a message that
named the deleted explicit window).

*Shape set by the run.* `simple_mskfile_rules`: the pure functions `automsk_with_mskfile` (a `mskfile` without a given
`automsk` makes it `file`), `automsk_refusal` (a `mskfile` beside another mode, or `file` without a `mskfile`: "mskfile
sets automsk=file ..."), `mskfile_program_refusal` (a standalone `reconstruct3D` — neither `sphere_fsc` nor `part`, the
`envfsc` test's condition, now the function `standalone_reconstruct3D` — `reconstruct3D_wave`, `solve3D`,
`solve3D_cavgs`, `solve3D_addon`), `center_with_mskfile`, and the helper `set_automsk_default(cline, default)` of
`refine3D_auto` (`nu`, or `density` without a NU filter), `refine3D_states` and `classify3D_refs` (`no`). The parameters
apply them in `validate_parameter_consistency` for every program but `flex_pca` (decision 1 says every program; flex is
the next plan), before the mode check, which now takes `file`; `file` needs `filt_mode=nonuniform|nonuniform_lpset`,
standalone masking refuses it, `envfsc=yes` takes it, the density envelope's dilation floor covers it. Centring: with a
`mskfile`, `center` is set to `no` in the parameters and on the command line, and the run that met `center=yes` logs
`CENTERING OFF` once (worker parts are silent, and children inherit `center=no`). `solve3D` and `solve3D_cavgs` refuse
in their commanders before anything else; `reconstruct3D_wave` is refused by the parameters, and its strategy's message
now names the sphere alone.

*`file` is `density` but the taper.* PCG support, bootstrap and replay windows come from `rec_density_support_enabled`
(`/= 'no'`) as before; `l_correct_fsc` and `correct_pair_fsc` take `file` as `density`; `iteration_fsc_convention` gives
`density` for `file` under `envfsc=yes`; the staged NU bundle of a local `refine3D_auto` needs the density window under
`file` too. `prepare_nu_reference_envelope` tapers the cutoff field with `read_mskfile` at the filter's grid and writes
no file under `file`. The final: `final_rec_mask_settings` maps `file` (or a `mskfile` on the refinement's line) to
`density`, the child line gets that `automsk` and no `mskfile`. Provenance: `settings_identity` adds "focus-tapered NU
cutoffs" and the mask's voxels. `final_voxel_digest` cannot be imported there (`simple_final_halfmaps` imports
`simple_refine3D_provenance`: a cycle), so the voxels go into the settings hash through the module's own `hash_reals`,
float32 bit patterns in array order, the mask's path left out. The `convergence` table prints `MASKING | focus mask
<path>` under `AUTOMASKING | on, MODE file`. UI: `automsk` lists `file` ("set by mskfile"); `mskfile` is the focus mask
in `refine3D`, `refine3D_auto`, `refine3D_states`, `classify3D_refs` (an entry per program: `simple_ui_modules` imports
the common parameters whole) and is gone from `reconstruct3D` and `reconstruct3D_wave`; the key comments of `mskfile`
and `automsk` say so.

*Deletions and moved callers.* The `mskfile` branch of `build_rec_state_support`; the rule of `validate_rec_common`; the
`explicit` support kind (`rec3D_exec`, the support sidecar's vocabulary, the provenance tester's kinds); the explicit
final mask (`build_final_mask` gives the density envelope only, `final_window_on_mask(automsk, l_mask)` lost its origin
argument, the records accept `density_envelope` and `nu_envelope`); and, found dead by the change (probe
`final_measurement%get_support_origin`, run 1: no reference outside its module), `get_support_origin` with the component
and the `measure` argument that fed it. `refine_tomo`: its children get `automsk=density`, `envmsklp=amsklp` and its
`binwidth` and `edge` (explicit, so the density envelope's dilation floor does not raise them); its envelope
reconstructions take as `vol1` the map `make_mask` used (the sphere run's map, then the last stage map); `make_mask` and
`tomo_mask.mrc` are gone. A smoke run on the E25 fixture (`logs/p2_tomo_smoke.log`) ran end to end, its envelopes built
at 6 Å from those maps. `fractionate_model` deletes a `mskfile` beside its `automsk=no`. The flex state refinements and
the hard sweep give their soft sphere as the focus mask (no `automsk=no`); the check "retains the explicit solve window"
became "final mask is the density envelope, not the focus mask", and the hard sweep now translates its density window
like the flex sweep. The bench's final suites lost the `mskfile` stage key. `rg -n "explicit"` in
`simple_rec3D_exec.f90` and `simple_final_halfmaps.f90` finds an outfile comment and the record's `bfac` source only.

*Order.* The tester's oracles moved before the production deletions: the standalone refusal stopped
`fractional_reconstruction` at the first oracle. `test_iteration_fsc('no', ...)` is gone (under `automsk=no` the only
window is the sphere); its restart block runs under the first density call.

*Oracles, and what each compares against now.* `assert_oracle_pair`: the particles accumulated by `reconstruct3D`'s
worker in the test's process, reduced and cold-solved by the reconstructor alone on a window volume, at the final's
solve (`maxits_rec` 5, half the threads per half); no master, snapshot, final mask or window choice. It checks the
`automsk=no` final's full-box pair against an all-ones window and the density ML final's base pair against the published
M. Plants, all in one build (`keep/phase2_plants_fracrec.log`): (A) the full-box solve on the sphere: "full-box pair
equals the cold solve of its particles on an all-ones window" FAIL twice; (B) the final's working pair never on M:
"density final: the base pair equals the cold solve of its particles on M" FAIL; (C) no taper under `file`: "every voxel
of zero focus weight takes the coarsest candidate" FAIL (4708 voxels); (D) no density support under `file`: "file equals
density" FAIL on every map and the window. Removed and rebuilt.

*New library cases* (`fractional_reconstruction`, the FLEX phantom at box 32, a focus sphere of 12 px 8 px off the
centre at the native box). `test_focus_mask_iteration` (no ML; ML; envfsc=yes): one iteration's reconstruction under
`density` and `file` from the same lagged reference, each in its own directory, in shared memory and on two parts: every
map (merged, halves, `_unfil`, `_sphere`), both FSC records, the support record and `automask3D_state01.mrc` equal, the
four NU outputs differ; the FSC convention is `density` under `envfsc=yes`; in `_nu_locres` every voxel of zero focus
weight inside the NU sphere holds the coarsest candidate (the value outside the sphere, the map's maximum) and every
voxel of full weight in both windows the density run's value. `test_focus_mask_final`: the final after a `file` stage
equals the density final file for file (maps, halves, M, the FSC TSV, the density window), and its one reconstruction
ran under `automsk=density` without `mskfile` (a probe commander). Parameters: every combination of the pure functions
against a written-out truth table, the helper on three lines, and in forked children: accepted (`file` given or implied,
with `envfsc`, with `nonuniform_lpset`) and refused (`density`, `no`, `nu` beside a `mskfile`, no NU filter, `file`
without a `mskfile`, standalone `reconstruct3D`, `reconstruct3D_wave`, `automask`), each refusal beside its control;
`flex_pca` keeps its mode.

*Shared memory against two parts.* At the base, `density` is not byte identical between the modes: `refine3D maxits=1
nthr=1` on E25, shared against `nparts=2 ncpus=1`, differs in 16 files (maps by about 2e-4, sigma2, `ptcl3D`), and two
two-part runs agree byte for byte. A part's sums are reduced in another order than one process's. The library case
therefore compares `file` with `density` within each mode. Mode equivalences run (refine3D on E25, `half_mask.mrc` as
focus mask, `keep/phase2_modes_compare.txt`): `file` against `density` in shared memory and on two parts, with and
without `envfsc=yes`: equal but `_nu_filt` (3), `_nu_locres` and the two provenance stamps (the mode's word, the
settings digest); shared against two parts: the same 16 files differ under `file` as under `density`.

*Review.* A reviewer's read of the diff found the support record's name cut by a 24-character constant (never compared)
and a comparison that skipped a product both runs lacked: fixed, every product is now required. It also found the dead
accessor above, `fractionate_model`, and stale texts; all are in this entry.

Exit. All cases pass on the final build: `fractional_reconstruction` PASS 413 checks (base 215), twice; `parameters`
PASS 123 twice; `masks` PASS 92 twice; `unit_core`, `unit_image`, `unit_reconstruction`, `unit_heterogeneity` PASS (logs
`logs/suites/p2H_*`). The Phase 0 identity runs reproduce byte for byte after each block and on the final build
(`logs/identity_p2{A,B,D,E,G,H}.txt`). Every Phase 0 suite passes: `flex_pca_blobs` PASS, 181 checks, twice
(`keep/phase2_flexblobs_metrics.tsv`); its runs with the mask moved as the change means them to: hard-refined truth
correlations 0.998633 → 0.998680 (state 1) and 0.997832 → 0.997558 (state 2), the hard sweep's FSC=0.143 9.14 → 8.53 Å,
the chain's hard sweep now translating its window (`masks translated` 0 → 1); the floors that follow those runs moved
with them, no floor constant changed and no check turned. `rg -n "explicit"` as above. Besides: fast gate 15 of 15;
`check_tree.sh` passed; `align_fortran_decls.py` on every touched Fortran file; no compiler warning in them;
`lib_reconstruction suite=wave_reconstruction` PASS on base and work (12 checks). A run of the whole
`lib_reconstruction` on base and work was stopped after 39 minutes in its first sub-suite under the load of the others;
it is not one of the plan's suites.

*Rulings R7 to R9 (2026-12-22, after the file check stopped the phase).* R7: the rows of `simple_image_msk.f90` with
its tester and of `simple_defs_volume.f90` name Phase 2 as well, for the comments reworded after the review (a test
header, the floor constant's comment); nothing compiled changed, so nothing was rebuilt or run again. R8: `fence.py
check 2` passes, every changed file assigned to this phase by the table. R9: the builds stay at `-DUSE_MLX=OFF`; nothing
of this phase was compiled or run with the MLX backend.

**Phase 3, policy and docs, 2026-12-22, dell, base `4975f946d`.** Documents only; one Fortran comment.

*Policies.* `automasking_policy.md`: `automsk=file` among the public modes; roles table (support `density`, `nu` or
`file`; the final's `M` without the file); a paragraph on the focus mask in "NU cutoff envelopes for matching" (the
reader's steps and checks, no file written, `automask3D_stateNN.mrc` as under `density`, the bootstrap exception);
"Both modes" became "Every mode" for $1+w(j-1)$; "Reconstruction and reference use" states the rules (the mode a
`mskfile` sets, the refusals, the reconstructions a refinement runs, centring) and the removal of the explicit
support; the FSC section takes `file` under `envfsc` with the `density` convention; the sidecar kinds lose
`explicit`; the final's mask setting maps `file` to `density`; validation criteria name `file` and the equivalence
with `density` (`fractional_reconstruction`). "Three cases depart" corrected to four (the list had four).
`final_delivery_policy.md` section 2: `M` and `W` never come from a `mskfile`, the final of a `file` refinement is the
density final, and section 7: `mask_origin` is `density_envelope` or `nu_envelope`, a record with `explicit` invalid.
`reconstruct3D_policy.md`: the explicit-mask paragraph rewritten (support and saved envelope of `density`, taper with
the focus mask, the input error, the standalone refusal and the accepted `sphere_fsc`/`part` lines, the removal).
`refine3D_policy.md` (four lines, ruling R6): `envfsc` takes `file`, the taper under `file`, the solve support, the
`_sphere` average beside a density window. `wave_model_policy.md`: the support is the `mskdiam` sphere and the
program refuses a `mskfile`. `test_environment_policy.md`: the flex sweep's relative focus mask, the density-envelope
copies and the hard sweep's finals in the density envelope. `NU/nonuniform_filtering_policy.md` (ruling R4): the taper
per mode with `file` (the reader, its checks, never a support or FSC mask), the step list, mask ownership, the final,
and the `refine3D_auto` default, which read `density` while the code sets `nu` (`density` without a nonuniform
filter); corrected with `file`.

*Rows added (R2, R8).* `AI_notes/policies/heterogeneity/refine3D_states_policy.md` (3): its section 6 said no public
focus-mask input is enabled, while decision 2 gives `refine3D_states` one; rewritten so the boundary stands (the mask
tapers every state's NU cutoffs and nothing else, the matcher does not read it) and the matcher-side focus mask stays
not enabled. `simple_commanders_test_highlevel_flex.f90` (2, 3): the header comment of `SWEEP_SUPPORT` still called the
file a support; the comment only, the formatter run, nothing rebuilt.

*Pages for people.* `docs/algorithms/automasking.md`: Problem (the focus mask), the mode table's `automsk=file` row,
the rules, the defaults, "Focus mask" in Model (cutoff field, the reader, never a support or FSC mask, centring) with
the support paragraph kept as the reason the envelope is conservative, Algorithm steps 1, 3, 5 and 6, the final
(neither $M$ nor $W$ from a `mskfile`), the files, one Rationale sentence, Implementation (the reader, the taper, the
rules module). `nonuniform_filtering.md`: a paragraph for `automsk=file`, "In every mode". `postprocessing.md`: step 1
names the density envelope only, the final's step 2 rewritten, the last Rationale paragraph without the file.
`refine3d.md`: the resolution estimate and the automasking section. `README.md` entry 12: "or a focus mask".
`docs/reference/reconstruct3D_wave.md`: the `mskfile` bullet replaced by the sphere, step 3 on the sphere. No SINGLE
page names `refine_tomo`.

*Skills.* Not edited; the proposed text is in `scratch/keep/phase3_skill_proposals.md` of the run, for the report:
`simple-refine3d/references/volume-postprocessing.md`, `simple-main-volume` (`SKILL.md`, `references/lifecycles.md`),
`simple-nonuniform-regularization` (`SKILL.md`, the map), `simple-main-nu-filt` (`SKILL.md`, `references/algorithm.md`)
and `simple-main-flex/SKILL.md`, whose lines 47 to 53 name procedures the tree does not have at the base either.

*Left for the maintainer.* The generated Fortran indexes (`AI_notes/specification/fortran-indexes/`) still list
`flex_support_volume`, `get_support_origin` and `make_mask`; they are regenerated, not edited.

Exit. `check_docs_site.py`: 0 problems; `check.py human_docs doc_layout`: pass (a planted date in
`docs/algorithms/automasking.md` fails `human_docs`, the restored page passes); `check_tree.sh`: passed (21 checks).
`rg -n mskfile AI_notes/policies docs`: no sentence makes the file a support or an FSC mask; the remaining support
mentions are the flex bullet of `automasking_policy.md` and three sentences that record the explicit support's
removal. `fence.py check 3`: 16 files, each assigned to Phase 3.

**Phase 4, validation on simulated data, 2026-12-22, dell, base `4975f946d`: stopped on the missed gate, finished
under ruling R11.** Files
changed: `src/main/commanders/test/simple_commanders_test_highlevel_cont.f90` (`suite=mskfile` of
`cont_refine3D_bench`: Phase 0's suite ported, arms (b) and (c) give the `mskfile` alone, arm (c) added, the suite list
and the header), `src/main/ui/simple_test/simple_test_ui_highlevel.f90` (the suite's text), this note. Not done because
the phase stops: the index row of `AI_notes/notes/README.md` and the report. Paths below are under
`~/agent_runs/mskfile_focus/scratch/`.

*The measurement.* `simple_test_exec test=cont_refine3D_bench suite=mskfile nthr=8 seed_offset=s`, $s$ = 1, 2, 3, on
the final working build, the three side by side (2 min 53 s each, load 11 to 14, 1.2 GB peak). Arm (b) logs `AUTOMASKING
| on, MODE file`, `MASKING | focus mask <path>`, the reader's `MSKFILE (NU cutoff taper)` lines and the density
`PCG SUPPORT`; `refine3D_auto` sets `center=no` by default, so neither arm centres and the arms differ in the NU cutoff
taper alone. Metrics `keep/phase4_bench_s{1,2,3}_metrics.tsv`, verdict `keep/phase4_verdict.tsv` from
`keep/tools/p4_verdict.py` (which, run on the base's three runs, reports their old arm (b) missed on seed 3: it can
fail).

| seed | (a) median ° | (b) median ° | $\Delta(s)$ = b − a ° | gate $2D$ ° | verdict | (c) median ° | within 5° a, b, c | shift px a, b, c |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 0.4706381 | 0.4689721 | −0.0016660 | 0.001663 | met | 0.4796976 | 1, 1, 1 | 0.2091, 0.2094, 0.1481 |
| 2 | 0.3825730 | 0.3861363 | +0.0035633 | 0.001663 | missed | 0.3189811 | 1, 1, 1 | 0.1088, 0.1080, 0.1731 |
| 3 | 0.7486042 | 0.7558876 | +0.0072834 | 0.001663 | missed | 0.7085879 | 1, 1, 1 | 0.1481, 0.1502, 0.1259 |

The gate frozen in Phase 0 ($\Delta(s) \le 2D$ for each seed) is missed on seeds 2 and 3; as the run's instructions
say, the miss is reported and stops the phase, and it is not judged again with another statistic or more seeds. For
comparison, not as a verdict: the base's old explicit support gave $\Delta$ = −0.0165, −0.0865 and +0.0078° (Phase 0).
Held as expected: arm (a)'s medians equal the base's to the last digit, and the seed-1 particle stack, truth, masks,
seeded project and arm (a)'s project (`ptcl3D`, `ptcl2D`, `stk`) equal `keep/bench_runs/base_s1_r1`'s.

*What is sound on the final tree.* The six Phase 0 identity cases byte identical to the base (`logs/identity_p4.txt`);
the `flex_pca` identity run with `mskfile` identical (73 files and the project's segments,
`logs/identity_p4_flex_cmp.txt`); `unit_image suite=masks` PASS 92, `unit_core suite=parameters` PASS 123
(`logs/suites/p4_*.log`); `lib_reconstruction suite=fractional_reconstruction` PASS 413; `flex_pca_blobs nthr=4` PASS,
181 checks (`keep/phase4_flexblobs_metrics.tsv`: Phase 2's final values but 14 in the seventh digit, the threaded runs
Phase 0 described); the fast gate 15 of 15 (`logs/fastgate_p4.log`); `check_tree.sh` passed; the three changed sources
compiled without a warning. The new suite ran on all three seeds to its end (rc 0).

*For the maintainer to decide.* The miss is the change's effect, not a fault found: the arms differ only in the NU
cutoff taper (the truth's envelope under `file`, the lag-one density envelope under `density`), every particle of every
arm ends within 5° of the truth, and the differences are of the size Phase 0 measured between masking regimes on this
fixture (hundredths of a degree, of either sign). The gate as frozen asks arm (b) to be no worse than arm (a) beyond
rounding. Either the miss stands as a property of `automsk=file` on a rigid phantom and the plan's exit is ruled met or
waived, or another gate is ruled and Phase 4 is run again against it. Left for the resumed phase: the index row and the
report (`keep/report_draft.md` holds the draft, with the maintainer's command lines for the focused real dataset and for
`refine_tomo` on FePt). Decided by ruling R11, below.

*Rulings R11 and R12 (2026-12-22, after the stop), applied here for the first time.* R11, Hans's "Accept and finish":
the miss stands as measured (seed 2 +0.0035633°, seed 3 +0.0072834° against 0.001663°) and is accepted; the gate is not
rewritten, no bench run is added and no other gate is set. After it the run wrote only documents: the report
[automsk_file_report.md](automsk_file_report.md) from the draft, the status line above, this paragraph and the pointer
below, and the index row of `AI_notes/notes/README.md` (row of ruling R4). No source file changed, so nothing was
rebuilt or run again; `check_tree.sh` passed and `fence.py check 4` passes. R12: the MLX evidence measured by the
launching session on Hans's Mac (Apple silicon, Pixi gfortran 15.3, `USE_MLX=ON`, this run's diff on `4975f946d`), not
by this run, is cited in the report; it replaces R9's later check for MLX on Apple silicon, and CUDA stays unchecked.


## Report

[automsk_file_report.md](automsk_file_report.md): findings, changes, decisions, deviations, evidence, what is left.
