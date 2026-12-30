# Report: `automsk=file`, a focus mask in 3D refinement

Report of the unattended run `mskfile_focus` (dell, 2026-12-21/22) that carried out
[automsk_file.md](automsk_file.md), Phases 0 to 4, on base `4975f946d`. Nothing is committed: the change is the
working tree against that base, and the driver wrote each phase's diff to
`~/agent_runs/mskfile_focus/review/phase_N.diff`. Paths below without a folder are under
`~/agent_runs/mskfile_focus/scratch/`; the plan's Progress section holds the detail of each phase.

## Read first: deviations Hans has to read (rulings R10, R11)

1. **Shared memory and two parts are not byte identical at the base.** `refine3D maxits=1 nthr=1` on E25 under
   `automsk=density`, shared memory against `nparts=2 ncpus=1`, differs in 16 files (maps by about 2e-4, sigma2,
   `ptcl3D`): a part's sums are reduced in another order than one process's. Two two-part runs agree byte for byte.
   The contract's "shared-memory and distributed execution give identical results" was therefore tested as `file`
   equal to `density` within each mode (library case and E25 runs, `keep/phase2_modes_compare.txt`), and shared
   against two parts differs in the same 16 files under `file` as under `density`.
2. **The provenance hashes the mask's voxels itself.** Decision 12 names `final_voxel_digest`;
   `simple_final_halfmaps` imports `simple_refine3D_provenance`, so the import would be a cycle. `hash_mask_voxels`
   puts the float32 bit patterns of the native mask, in array order, into the settings hash through the module's
   own `hash_reals`; the mask's path is left out.
3. **`-static-libgcc`.** With gcc-toolset-15 no executable of the base links (`__gcc_nested_func_ptr_created`
   undefined: `-ftrampoline-impl=heap` of `11858d75d` against the system's GCC 8 `libgcc_s`). Both trees were built
   with `-DCMAKE_EXE_LINKER_FLAGS=-static-libgcc`; the maintainer's Pixi gfortran 15.3 does not need it. A
   toolchain failure of the base, not touched by the change.
4. **flex_pca now stops on a bad mask.** The shared reader (decision 10) checks the range: a `mskfile` with
   weights outside [0, 1] by more than 1e-6, or without a weight above 0.5, stops `flex_pca`, which accepted it
   before. Its two log lines also read `MSKFILE (flex_pca covariance box)` instead of `FLEX_PCA PCG SUPPORT
   (covariance box)`. Its results are byte identical otherwise (Phase 1, 73 files).
5. **The whole of `lib_reconstruction` was not run to its end.** Its plan suite `fractional_reconstruction` and
   `wave_reconstruction` were run (PASS); a run of the whole test on base and work was stopped after 39 minutes in
   its first sub-suite, under the load of the other jobs. It is not one of the plan's suites.
6. **The Phase 4 gate was missed, and accepted (ruling R11).** Arm (b) − arm (a) median rotation error:
   −0.0016660° (seed 1, met), +0.0035633° (seed 2) and +0.0072834° (seed 3), against the frozen 0.001663°. Hans:
   "Accept and finish". The gate was not rewritten and no run was added; it stands as missed.

## Fit onto master

Fitted by hand on 2026-12-22 onto `42a67f5c8`, after the GPU run's commit `86655d64e`. `set_automsk_default` became
`set_mskfile_automsk(cline)`, which sets `file` only when a `mskfile` is given: each commander keeps its literal
default, which `scripts/default_audit.py` reads. The bench builds its envelope with `components_from_lmask` and
`soften`, and the command reference is regenerated.

## What was learned

- The explicit support's callers were few, and the change is small where it acts: under `file` every map, FSC
  curve, support record and window equals the density run's, and only the three `_nu_filt` maps, `_nu_locres` and
  the two provenance stamps differ (library cases and E25, shared memory and two parts, with and without
  `envfsc=yes`).
- Fourier cropping a soft mask rings: a soft sphere read at a cropped box is positive on about 233 000 voxels
  outside its own domain without the 0.05 floor flex_pca already used, and on none with it (Phase 1 plant).
- "Why" was wrong in one point at the base: a relative `mskfile` under `mkdir=yes` already resolved, through the
  `add_file` binding, before the run entered its directory. Decision 11's resolution is built anyway, as a guard.
- At the base the masking regimes of the E25 fixture differ by hundredths of a degree in median rotation error,
  and the base's sensitivity to floating-point order by under a thousandth (Phase 0).
- On the E25 phantom (rigid, all particles within 5° in every arm) the whole-particle focus mask moved the median
  rotation error against density mode by −0.0017°, +0.0036° and +0.0073° on the three seeds, and the half mask by
  +0.0091°, −0.0636° and −0.0400°. The arms differ only in the NU cutoff taper: `refine3D_auto` defaults to
  `center=no`, so the centring rule of decision 7 changes nothing there.
- The frozen gate's margin $2D$ measured rounding alone (thread replicates of one regime), while two masking regimes
  differ by hundredths of a degree in either direction (the base's old arm (b) missed on seed 3 as well). Such a gate
  asks the new regime to be no worse on every seed; a gate between regimes needs a margin from between-regime or
  seed spread, frozen before the run.

## What changed, phase by phase

- **Phase 0** (`review/phase_0.diff`): the plan only. Rows of ruling R4 and one for the helper; the readers of
  `params%automsk` and what `file` must do at each; arms (a) and (b) on the base; the gate frozen.
- **Phase 1** (`review/phase_1.diff`, 6 source files and the plan): `read_mskfile` in `simple_image_msk` (one reader:
  box check, range checks, Fourier crop, clamp, floor `MSKFILE_FLOOR` = 0.05 in `simple_defs_volume`, diagnostics);
  `flex_support_volume` and its constant deleted, flex calls the reader; `check_vol` became `check_input_file`, which
  resolves `vol<N>` and `mskfile`; masks and parameters cases.
- **Phase 2** (`review/phase_2.diff`, 28 modified source files and the new `src/main/params/simple_mskfile_rules.f90`):
  a `mskfile` sets `automsk=file`; the rules (pure functions and `set_automsk_default`), applied by the parameters for
  every program but `flex_pca`; `file` requires a nonuniform filter; standalone `reconstruct3D`, `reconstruct3D_wave`,
  `solve3D`, `solve3D_cavgs` and `solve3D_addon` refuse a `mskfile`; centring off with `CENTERING OFF`; `envfsc` takes
  `file` under the density convention; the NU cutoff taper reads the mask; the final runs under `density` without it;
  the provenance digests the focus; `MASKING | focus mask <path>`; UI. Deleted: the explicit support
  (`build_rec_state_support` branch, `validate_rec_common` rule, the `explicit` support kind and final mask origin,
  `get_support_origin` found dead by the probe). Moved: `refine_tomo` to `automsk=density` with its envelope settings
  (`tomo_mask.mrc` and `make_mask` gone), `reconstruct3D_wave` to the `mskdiam` sphere, the final-delivery oracles in
  process, the flex state refinements to a focus mask, `fractionate_model` drops a `mskfile`. Library cases for every
  claim of the contract.
- **Phase 3** (`review/phase_3.diff`, 8 policies, 6 pages, 1 test comment, the plan): the policies (automasking,
  final delivery, reconstruct3D, refine3D, wave model, test environment, NU filtering, refine3D_states section 6) and
  the pages `docs/algorithms/automasking.md`, `nonuniform_filtering.md`, `postprocessing.md`, `refine3d.md`, `README.md`
  entry 12, `docs/reference/reconstruct3D_wave.md`.
- **Phase 4** (`review/phase_4.diff`): `suite=mskfile` of `cont_refine3D_bench` in
  `simple_commanders_test_highlevel_cont.f90` (Phase 0's measurement ported, arms (b) and (c) give the `mskfile`
  alone), its help text in `simple_test_ui_highlevel.f90`, the plan's
  status, Progress and pointer, the index row of `AI_notes/notes/README.md`, this report. In all, 47 files of the tree
  are modified against the base and two are new (`simple_mskfile_rules.f90` and this report).

## Decisions taken under delegation

Ruling R1: decisions 6 and 10 to 13 of the plan (the deletion of the explicit support and the moves of its callers;
one reader; resolved paths; the provenance digest; `mskfile` deleted from child lines that set another `automsk`)
were built as written. Hans has not ruled on them one by one. Set by the run, each in its phase's Progress entry:

- Builds at `-DUSE_MLX=OFF` (Phase 0; R9): the configure chose MLX with CUDA and fetched from GitHub.
- The gate's spread $D$ from seed-1 thread replicates (4, 6, 12 threads), since two identical runs give $D = 0$
  (Phase 0).
- The arms' masks (Phase 0): the envelope is the truth low-passed at 15 Å, above 10% of its maximum, holes filled,
  grown 6 Å, cosine edge 6 Å; the half mask is that envelope times a soft sphere 40 Å off centre holding half its sum.
- The rules in a new module `simple_mskfile_rules.f90`, not in `simple_default_clines.f90` as Phase 0 planned:
  `simple_commanders_api` imports the latter whole (Phase 2).
- The rules are not applied to `flex_pca` (Phase 2): decision 1 says every program, but flex is the next plan.
- Centring is forced off in the parameters and on the command line; the master logs it once, worker parts are silent
  (Phase 2).
- `refine_tomo` gives `binwidth` and `edge` explicitly, so the density envelope's dilation floor does not raise them,
  and takes the map its old `make_mask` used as `vol1` (Phase 2).
- Test names and fixture sizes (Phases 1, 2): the masks case at box 128 read at 80; the FLEX phantom at box 32 with a
  focus sphere of 12 px, 8 px off centre.
- Rows added to the file table under R2/R8: `simple_mskfile_rules.f90` (for `simple_default_clines.f90`),
  `simple_commanders_motion.f90`, `simple_ui_postprocess.f90` with `simple_commanders_volops.f90` (Phase 2);
  `refine3D_states_policy.md` and the flex test comment (Phase 3).
- The NU policy said `refine3D_auto` defaults to `automsk=density`; the code sets `nu`. Corrected in Phase 3.

## Deviations from the plan

Besides the six above:

- The plan's `./recompile.sh --with-tests` was replaced by the machine's recipe (separate base and work trees,
  `make install`, `scripts/run_fast_gate.sh`), as the run's phase notes require.
- Phase 1's parameters case (a relative `mskfile` under `mkdir=yes`) passes at the base too; it is a guard.
- The Phase 2 library case "shared-memory and two-part distributed results are identical" became "`file` equals
  `density` in each mode" (deviation 1).
- Rulings R7 and R8: Phase 2 reworded comments in two files whose rows named Phase 1 only; the fence stopped the
  phase, R7 set the rows to `1, 2`.
- Nothing was compiled or run with the MLX backend by this run (R9). Changed routines that have a device path:
  `rec3D_master_exec` (the iteration's FSC correction now takes `file`; its PCG solves have the device route),
  `solve_final_pairs` (the final's working window), `nonuniform_filter_state` (the NU optimisation runs on the device;
  the `file` taper after it is on the host) and `prep_final_rec_cline` (forwards `mlx` to the final; its mask lines
  changed). The launching session checked MLX on Apple silicon (ruling R12, under Evidence); CUDA is unchecked.
- `mkdocs build --strict` was not run (not required by the plan; `check_docs_site.py`, `human_docs` and `doc_layout`
  were).
- Phase 4 stopped on the missed gate (deviation 6); the index row and this report were written after ruling R11.
- The generated Fortran indexes (`AI_notes/specification/fortran-indexes/`) still name `flex_support_volume`,
  `check_vol`, `get_support_origin` and `make_mask`: they are regenerated by their commands, never edited, and are
  outside the file table.

## Evidence against the baseline

All on dell, GNU Fortran 15.2.1 (gcc-toolset-15), two Release trees (base from a `git archive` of `4975f946d`, work
from the repository), `-DUSE_MLX=OFF -DCMAKE_EXE_LINKER_FLAGS=-static-libgcc`.

**Off-state identity** (a run without a `mskfile` is byte identical to the base at one thread). `refine3D maxits=1
nthr=1` on the E25 fixture under `automsk=no`, `density`, `density envfsc=yes` and `nu`, and `refine3D_auto maxits=1`
(startup, bootstrap, registration pass and particle final) under `nu` and `density`: every case byte identical to the
base after each block of Phase 2 and on the final tree (`logs/identity_p4.txt`), with the exclusions frozen in Phase 0
(wall times, `metadata.json`, project bytes judged by their `ptcl3D`, `out` and `cls3D` segments); a one-ulp plant
fails the comparison. `flex_pca` from the command line with a `mskfile` at one thread: 73 files and the project's
segments identical to the base, after Phase 1 and on the final tree (`logs/identity_p4_flex_cmp.txt`).

**`file` equals `density` but the cutoff field.** `fractional_reconstruction` cases (no ML, ML, `envfsc=yes`; shared
memory and two parts): every map, both FSC records, the support record and `automask3D_state01.mrc` equal, the four NU
outputs differ; zero focus weight takes the coarsest candidate in `_nu_locres`; the final after a `file` stage equals
the density final file for file and runs under `automsk=density` without the mask. On E25
(`keep/phase2_modes_compare.txt`) the same in shared memory and on two parts, with and without `envfsc=yes`. Plants A
to D showed the oracles and the new cases fail (`keep/phase2_plants_fracrec.log`); the Phase 1 plant (no floor) failed
the masks case (`keep/phase1_plant_masks.log`).

**Suites.**

| suite | base (Phase 0) | final tree |
| --- | --- | --- |
| `unit_image suite=masks` | PASS 78, twice | PASS 92 |
| `unit_core suite=parameters` | PASS 87, twice | PASS 123 |
| `lib_reconstruction suite=fractional_reconstruction` | PASS 215, twice | PASS 413 |
| `flex_pca_blobs nthr=4` | PASS 180, twice | PASS 181 |
| fast gate | 15 of 15 | 15 of 15 |
| `scripts/check_tree.sh` | passed | passed |

`flex_pca_blobs` moved where its runs give the mask, as the change means them to (Phase 2): hard-refined truth
correlations 0.998633 → 0.998680 (state 1) and 0.997832 → 0.997558 (state 2), the hard sweep's FSC=0.143 9.14 → 8.53 Å,
the hard chain now translating its density window; no floor constant changed. Besides: `wave_reconstruction` PASS on
base and work (Phase 2), a `refine_tomo` smoke run on E25 to its end (`logs/p2_tomo_smoke.log`), docs checks with a
planted date shown failing (Phase 3).

**The Phase 4 gate** (`simple_test_exec test=cont_refine3D_bench suite=mskfile nthr=8 seed_offset=s`; rotation error
up to the declared D2 of 1JYX; verdict from the `metrics.tsv` files, `keep/phase4_verdict.tsv`):

| seed | (a) `density` ° | (b) envelope ° | b − a ° | gate ° | | (c) half mask ° | shift px a, b, c |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 0.4706381 | 0.4689721 | −0.0016660 | 0.001663 | met | 0.4796976 | 0.2091, 0.2094, 0.1481 |
| 2 | 0.3825730 | 0.3861363 | +0.0035633 | 0.001663 | missed | 0.3189811 | 0.1088, 0.1080, 0.1731 |
| 3 | 0.7486042 | 0.7558876 | +0.0072834 | 0.001663 | missed | 0.7085879 | 0.1481, 0.1502, 0.1259 |

Missed on seeds 2 and 3 and accepted (R11). Every particle within 5° in every arm. Arm (a) equals the base's medians to
the last digit, and the seed-1 stack, truth, masks, seeded project and arm (a)'s project equal the base run's.

**MLX on Apple silicon** (ruling R12: measured by the launching session on Hans's Mac, Pixi gfortran 15.3,
`USE_MLX=ON`, this run's diff on `4975f946d`; not by this run). Fast gate 15 of 15 and `check_tree` passed; masks,
parameters and `fractional_reconstruction` PASS; `gpu_route mlx=yes` 2428 assertions PASS. `refine3D_auto mlx=yes` on
the bench fixture under `automsk=density` and with the half mask: both complete on the GPU route with the NU filter's
device in use, the same support and FSC mask lines, final corrected FSC=0.143 at shell 56 (3.34 Å) in both;
`refine3D_auto nparts=2` and `classify3D_refs` (two references) with the half mask complete. `suite=mskfile nthr=6`,
default seed: medians a 1.096822°, b 1.093606°, c 1.108535°, all particles within 5°.

## Left open for the maintainer

**Reported, not gated.** Arm (c) and the fractions and shifts above; the R12 bench on the Mac.

**Data-dependent: the maintainer's runs.** The gain of a focus mask needs a flexible complex, which no phantom of the
run has.

**Focused real dataset.** From a consensus refinement's project, two copies: a control under density mode and the
focused run, both local (`refine=cont`) so they start from the same poses and reference.

```shell
simple_exec prg=refine3D_auto refine=cont projfile=ctrl/<proj>.simple automsk=density nparts=<n> nthr=<t>
simple_exec prg=refine3D_auto refine=cont projfile=focus/<proj>.simple mskfile=/abs/focus_mask.mrc nparts=<n> nthr=<t>
```

The mask: real space at the particles' native box (not `box_crop`), in the frame of the reference the run starts from,
values in [0, 1] with a soft falloff and at least one voxel above 0.5. Read in the focused run's log: `AUTOMASKING | on,
MODE file` and `MASKING | focus mask <path>`; `MSKFILE (NU cutoff taper): ... out-of-[0,1] fraction` and the occupancy
line (the mask as the filter sees it); `PCG SUPPORT ... conservative density envelope` (the support is density's); no
`explicit` anywhere. Read in the outputs: `recvol_state01_nu_locres.mrc` (inside the mask the selected cutoffs, outside
the coarsest rung, about 20 Å); `RESOLUTION_STATE01_ITERnnn` (`FSC MODE support=sphere`, as in the control);
`rec_final_state01_fsc.tsv` (`mask_origin=density_envelope`). Compare with the control: the final map in the focused
region, the pose changes of the particles (`print_project_field oritype=ptcl3D`), and the global FSC, which the focus
mask does not enter.

**`refine_tomo` on FePt**, before (the base build `scratch/base/build/install`, through `keep/tools/env.sh`) and
after (a build of this tree), each in its own directory, `KIT=/data/FePt/for_simple`:

```shell
simple_exec prg=new_project projname=fept_tilt && cd fept_tilt
single_exec prg=import_tilt_series projfile=fept_tilt.simple stk=$KIT/FePt_denoised_projections_pad320.mrcs \
    angtab=$KIT/FePt_angles_simple.txt angconv=simple smpd=0.3725
single_exec prg=refine_tomo projfile=fept_tilt.simple mskdiam=108 nthr=8
```

Read: before, `PCG SUPPORT ... explicit mskfile tomo_mask.mrc`; after, `REFINE_TOMO: PCG ON THE DENSITY ENVELOPE` and
`PCG SUPPORT ... conservative density envelope at 6.0 A` (`envmsklp` = `amsklp`), no `tomo_mask.mrc`. Compare
`tomo_final.mrc` (and its halves) and the refined poses between the two; the atoms with `compare_atoms.py` of the kit
against `FePt_final_model_tiltframe320.pdb`. The envelopes are built with the same settings (`amsklp`, `binwidth` and
`edge` from `MASK_GROW_A`), so the maps should be close; they are not expected to be byte identical.

**Follow-up.**

- flex_pca, the flex tree and the variance mask still read `mskfile` as their solver's support; the parameters do not
  apply the `file` rule to `flex_pca`. The next plan.
- The skill texts below (no skill was edited).
- The generated Fortran indexes, to be regenerated (deviations).
- MLX on CUDA unchecked (R12); `mkdocs build --strict` not run; the whole `lib_reconstruction` not run to its end.
- Ruling R6: the run `gpu_whole_run_flow` on the Mac edits `simple_rec3D_exec.f90`, `simple_nu_state_filter.f90`,
  `simple_image_msk.f90`, `simple_refine3D_strategy.f90`, `simple_commanders_refine3D.f90` and `refine3D_policy.md`
  too; the two diffs are merged by hand. In these files this run changed only the lines the plan needs.

### Skill text proposed

Each item: file, the lines as they read now, the proposed text. Line numbers are those of the tree on 2026-12-22.

#### `.github/skills/simple-refine3d/references/volume-postprocessing.md`

- l. 69: "Under `automsk=density` or `nu`, iterative PCG solves" -> "Under `automsk=density`, `nu` or `file`,
  iterative PCG solves".
- l. 72-73: "A standalone `reconstruct3D` on a density or explicit window solves no spherical pair" -> "A
  standalone `reconstruct3D` on a density window solves no spherical pair".
- l. 74-75, after the `automsk=nu` sentence, add: "With `automsk=file`, which a `mskfile` sets (a focus mask,
  nonuniform filter required), the mask read by `read_mskfile` tapers the cutoff instead; support and FSC are
  `automsk=density`'s and the mask is never a support or an FSC mask."
- l. 76-78: "A particle final solves on its mask `M` (the density envelope of the full-box average, or the
  `mskfile`; the sphere only under `automsk=no` without one). Focused PCG with an explicit `mskfile` requires
  `automsk=no`." -> "A particle final solves on the density envelope of its full-box average (the sphere under
  `automsk=no`); after `automsk=file` it runs under `automsk=density` without the mask."

#### `.github/skills/simple-main-volume/references/lifecycles.md`

- l. 24: "`set_window_volume` with the lag-one density envelope or an explicit `mskfile`" -> "`set_window_volume`
  with the lag-one density envelope (`automsk=density|nu|file`)".
- l. 33: "with the reference on a density or explicit window" -> "with the reference on a density window".
- l. 43: "(the sphere without a usable mask or under `automsk=no` without a `mskfile`)" -> "(the sphere without a
  usable mask or under `automsk=no`)".
- l. 62: "beside a reference on a density or explicit window" -> "beside a reference on a density window".
- l. 79: add "Under `automsk=file` it tapers with the focus mask (`read_mskfile` at the filter's grid) and writes
  nothing for it."

#### `.github/skills/simple-main-volume/SKILL.md`

- l. 53: "With NU filtering, `automsk=density` also uses its weights to taper the local cutoff after optimisation."
  -> add "; under `automsk=file` the focus mask (`mskfile`) tapers it instead, and is never a window."

#### `.github/skills/simple-nonuniform-regularization/SKILL.md` and `references/nonuniform-regularization-map.md`

- SKILL l. 47 and l. 86, map l. 57 and l. 153: the taper "under `automsk=density` or `nu`" -> "under
  `automsk=density`, `nu` or `file`", with "the focus mask under `automsk=file`" beside the two envelopes.
- map l. 51: "under `automsk=density` or `nu` also the density window" -> "under `automsk=density`, `nu` or
  `file` also the density window".
- map l. 100 (code excerpt): the condition is now `density .or. nu .or. file`.

#### `.github/skills/simple-main-nu-filt/SKILL.md` and `references/algorithm.md`

- SKILL l. 12 and l. 20: add `file` (the focus mask) beside `density` and `nu`.
- algorithm l. 50: "Both `automsk=density` and `nu` use density support" -> "`automsk=density`, `nu` and `file`
  use density support"; after l. 58 add "Under `automsk=file` the cutoff uses the focus mask, read by
  `read_mskfile` (particles' box, Fourier crop to the filter grid, clamp to [0, 1], zero below 0.05); no file is
  written."

#### `.github/skills/simple-main-flex/SKILL.md`

- l. 47-53 name `reconstruct_state_halves`, `cv_select_bandwidths` and `two_gate_state_merge`, which the tree
  does not have (already at the base, 4975f946d); flex_pca's maps come from its own solver (`rec_env`, which
  reads `mskfile` through `read_mskfile` since Phase 1). Proposed: "(the sphere of `mskdiam`, or flex's own
  `mskfile` envelope)" for "(the sphere of `mskdiam`, or `mskfile`)", and a review of the stale names by the
  flex owner.

## Commit message

```text
Make mskfile a focus mask: automsk=file tapers the NU cutoff field only

A mskfile sets automsk=file. PCG support, iteration and final FSC masks and the particle final are those of
automsk=density; the mask reaches the reference only through the NU filter's cutoff taper (1+w(j-1)), read by one
reader (simple_image_msk read_mskfile: native box, range checks, Fourier crop, clamp, zero below 0.05). A mskfile with
another automsk stops the run; file requires a nonuniform filter; standalone reconstruct3D, reconstruct3D_wave,
solve3D, solve3D_cavgs and solve3D_addon refuse a mskfile; centring is turned off; envfsc takes file under the density
convention; the provenance digests the focus mask. The explicit PCG support is deleted: refine_tomo runs on
automsk=density, reconstruct3D_wave on the mskdiam sphere, the final-delivery oracles solve in process, flex_pca calls
the shared reader. Tests in masks, parameters and fractional_reconstruction; cont_refine3D_bench suite=mskfile;
policies and docs rewritten.

Review-before-push: user-visible: mskfile now sets automsk=file and acts on the NU cutoff only (no longer a PCG support
or a final FSC mask); refused by standalone reconstruct3D, reconstruct3D_wave and the solve3D programs; needs a
nonuniform filt_mode; forces center=no; final records with mask_origin=explicit no longer validate; refine_tomo writes
no tomo_mask.mrc and runs on the density envelope; flex_pca stops on a mask outside [0,1] or without a weight above 0.5,
and its mskfile log lines are renamed; UI help of mskfile and automsk. Decisions not ruled one by one: 6 and 10 to 13
(R1); the rules not applied to flex_pca; the provenance hashing the mask's voxels itself; the new module
simple_mskfile_rules; refine_tomo's explicit binwidth and edge. Not verified as planned: the Phase 4 gate missed on
two seeds and accepted (R11); shared memory against two parts tested as file equal to density, not as bytes; MLX
checked only on Apple silicon by the launching session (R12), CUDA not at all; dell's builds needed -static-libgcc.
```
