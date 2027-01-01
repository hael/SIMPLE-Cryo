# Picking and extraction on the host: the run's report

The report of the unattended run of 2026-12-31 on the dell that carried out
the plan (deleted at the close: section 16), Phases 0 to 7. The base is the copy's HEAD at the launch, `0ad1e3304`
(master `d20a54a3e` with the plan), frozen. The run committed nothing; section 16 has the commit. The driver's diff of
each phase is `~/agent_runs/pick_extract_host/review/phase_N.diff` on the dell (N = 0 to 7). The plan's Progress
holds every phase's detail; this page reads without it. Every path under `scratch/` is under
`~/agent_runs/pick_extract_host/`.

## 1. What was learned

- **Picks did not repeat in the base, and now do.** The carbon clustering reseeded the process for every micrograph,
  and `pickref%new` transformed the given references forward and back in place at every micrograph, so a
  micrograph's picks followed its place in the worker's list. Picked in a list of twenty SAGA micrographs and in the
  reversed list, segmentation gave different box files for 7 of 20 and reference picking for 5 of 20. With the draws
  keyed by the micrograph's name (decision 2) and the references transformed in copies (a defect, shown by a test),
  none of the 40 comparisons differs for either picker, alone, in the list or reversed (Phase 1).
- **Segmentation is sensitive to the edges of its input.** The cascade's zero level is the mean of the micrograph's
  outermost pixels. The background subtracted at 4 Å (decision 1) changes the input by 10⁻⁴ of its deviation away from
  the edges, yet it moved 10 to 25 % of segmentation's picks. R16's measurement traced it: the two versions differ
  by 300 to 400 times more from `zero_edgeavg` on. The threshold from the histogram (decision 5) moved whole
  micrographs' binary images the same way. Both failed the pick rule and were restored. A card's cascade or threshold
  will meet the same sensitivity and be judged by the pick rule (Phases 2 to 4).
- **Where the seconds went, and go now.** Over the timing block (one micrograph of each set), the final tree
  against the base's picking (the Phase-0 tree): segmentation 35.2 to 30.1 s at one thread (−14 %), 15.2 to 9.6 at
  four (−37 %), 12.8 to 6.4 at eight (−50 %); reference picking 29.5 to 22.0 (−26 %), 12.7 to 7.0 (−45 %), 11.8 to
  5.1 (−57 %); the stream's p04 job, wall for the 25 micrographs, 160.2 to 121.9 s (−24 %), 71.4 to 41.2 (−42 %),
  67.3 to 31.8 (−53 %). The largest gains: the peaks' upper bound by selection with the local-maximum test (4.75 to
  0.03 s at one thread), ICM's closed minimum (3.49 to 0.41 s), the carbon restarts on threads (2.96 to 1.00 s at
  eight), the micrograph transformed once (reference picking's two grid micrographs 2.41 to 0.48 s, ice 1.30 to 0.47
  s), the measures in one pass (1.00 to 0.006 s), the references made once a process (0.63 to 0.06 s). What is left:
  non-local means (17.7 of segmentation's 30.1 s at one thread, 2.4 of 6.4 at eight), the carbon clustering (7.0 s
  at one thread in each picker, 1.0 at eight), the correlation (10.1 s at one thread, 1.7 at eight) and the
  background (2.6 s a picker at one thread, 1.2 at eight).
- **Bit-identity constrains kernels.** On this machine gfortran takes `exp` from the vector library in a vectorised
  loop's body and from the scalar one in its remainder, and a vectorised sum fuses its multiply-adds differently.
  Non-local means as a pass per offset was three times faster, but moved the time series' results at rounding, so
  the kernel keeps the pixel's loop (the closing list's first row). In a hot loop, assumed-shape dummies cost 10 %
  against explicit-shape ones. Per-thread work buffers side by side cost the median a quarter of its speed at four and
  eight threads until 64 spare values separated them (Phase 3).
- **Holding a micrograph costs more than reading it again.** The plan's one pass cut a micrograph's windows from the
  image it had picked. It gave the same bytes but was slower at 4 and 8 threads: holding the micrograph and the
  extraction's buffers (~180 MB on RYPER) while the next micrograph was picked made every fresh allocation of the
  picker dearer (picking alone +0.6 s over RYPER's five micrographs at eight threads). The kept form holds the picks
  and reads each micrograph again for extraction (Phase 6).
- **Extraction leaves the card little.** At p04's team of eight its computing, the windows and the normalisation,
  takes 0.03 s a micrograph against picking's 1.01 s; its largest step writes the stack (0.08 s), and the windows
  would have to come back whole, 17 to 122 MB a micrograph (section 8).
- **Products that followed the team now do not.** The extracted stacks differed at 4 and 8 threads in the base (their
  headers' statistics were reductions whose order followed the team); they are now the same bytes at 1, 4 and 8. The
  carbon clustering's restarts and the ice tiles give one thread's sums at any team. Box files were already
  team-independent and stay so; RYPER's thumbnails at eight threads still differ (Phases 1 to 6).
- **Latent faults found.** Per-thread images sized by `nthr_glob` in both region-of-interest routines wrote past their
  end on a larger team (fixed with Phase 5's items). The ice test cuts its tiles at 1.7 × the micrograph's sampling
  while labelled 1.7 Å, so the 3.7 Å band is examined at 3.7 × that sampling; it is right only at 1 Å a pixel (method,
  open). `segdiampick_mics` reads one line of each `_diams` file as five diameters (open). Phase 0's finding that
  `exec_gaupick` can leave its count unset does not hold: it is set to 0 before both paths, in the base and now.

## 2. The design as it reads now

Three classes, each in the owner whose code it replaced:

```fortran
! src/main/pick/simple_pick_mic.f90: one micrograph as both pickers take it, transformed once
type :: pick_mic
    private
    type(string) :: name              ! the micrograph's file name: it keys the draws and names the records
    type(image)  :: spec              ! its spectrum, made once
    integer      :: ldim(3) = 0       ! its size (pixels)
    real         :: smpd    = 0.      ! its sampling (A a pixel)
    logical      :: l_black = .true.  ! particles black in the micrograph
    logical      :: l_empty = .false. ! a constant image
    logical      :: exists  = .false.
    real(dp)     :: rt_read = 0._dp, rt_backgr = 0._dp, rt_ft = 0._dp, rt_resample = 0._dp
  contains
    generic            :: new => new_from_file, new_from_image
    procedure          :: resample        ! resample(smpd, img): the micrograph at smpd, a Fourier crop, particles white
    procedure          :: flag_ice        ! flag_ice(mask): the ice, from the spectrum, in the coarse grid's mask
    procedure          :: get_name, get_ldim, get_smpd, is_empty, black_particles
    procedure          :: bench_context, bench_timings   ! its lines of a picker's record
    procedure          :: kill
end type pick_mic
! new_from_file(fname, smpd, pcontrast, backgr); new_from_image(img, fname, pcontrast, backgr)

! src/main/image_processing/simple_cascade_filter.f90: segmentation's filter cascade
type :: cascade_filter
    private
    type(bspline_smoother) :: bs          ! the smoother's kernels, made at the first denoising for its size
    real(dp)               :: rt_steps(6) ! wall seconds of the last apply, step by step
  contains
    procedure :: new           ! new()
    procedure :: denoise       ! denoise(mic): the edges' zero level, the damping, the fused low-pass and smoother
    procedure :: apply         ! apply(mic, mic_den): denoise, the copy for viewing, non-local means, ICM, median
    procedure :: bench_timings ! bench_timings(fnr, prefix, rt_sum): its lines of the SEGPICK record
    procedure :: kill
end type cascade_filter

! src/main/pick/simple_pickref_bank.f90: the references of one grid, made once a process
type :: pickref_bank
    private
    real                 :: smpd_raw, smpd    ! the references' sampling as given; the grid's
    integer              :: box_raw, box, nrefs
    real,    allocatable :: refs(:,:)         ! (box*box, nrefs): zero mean, unit variance, flattened
    real,    allocatable :: ref_sums(:)
    logical, allocatable :: valid(:)          ! .false. for a reference without variance
    real(dp)             :: rt_new
    logical              :: exists
  contains
    procedure :: new          ! new(imgs, smpd_raw, smpd)
    procedure :: products     ! products(windows, dots): dots = transpose(refs) windows, the correlation's product
    procedure :: get_smpd_raw, get_smpd, get_box_raw, get_box, get_nrefs, get_ref_sums, get_valid, is_made
    procedure :: take_seconds ! take_seconds(seconds): new's seconds for one record, 0 for every later one
    procedure :: kill
end type pickref_bank
```

The kernels on plain arrays, public procedures that the image's methods call (one body each) and that a card's
kernels will be held to: `nlmean2D_kernel`, `icm2D_kernel`, `median2D_kernel` (`simple_image_filt.f90`),
`ramp_design` and `subtr_backgr_ramp_kernel` (`simple_image_ops.f90`), `lsq_plane_design` and `lsq_plane_solve`
(`simple_linalg`), `local_max_on_grid` (`simple_segmentation`); `image_bin%measure_ccs` gives every component's size,
centre and diameter from one pass, and `erode(radius)` is one minimum filter. Their plain definitions in double
precision, or the old routines they are checked against, are in `simple_test_pick_fixture` and the testers.

**Segmentation's pick** (`picksegdiam%pick`, as it reads now, timers and logging left out):

```fortran
call mic%resample(SMPD_SHRINK1, mic_shrink)                                        ! 4 A, particles white
call flag_amorphous_carbon(mic_shrink, picking_mask, carbon_draw_scope(self%micname))
call self%cascade%apply(mic_shrink, mic_den)                                       ! mic_den: the view
call binarize_mic_den(mic_shrink, FRAC_FG, mic_bin, ...)                           ! threshold, erosion, holes
if( nmasked > 0 ) call mic_bin%apply_mask(picking_mask)
call mic_bin%find_ccs(img_cc)
call self%keep_ccs(img_cc, [DIAM_MIN, moldiam_max], mic%get_ldim(), keep)          ! measures, selection, picks
! then the products asked for: the denoised image, the thumbnail, the binary image of the kept components
```

**Reference picking** (`exec_refpick` and `pickref%refpick`):

```fortran
call mic%new(micname, smpd, params%pcontrast, backgr=l_backgr_subtr)
if( .not. bank_coarse%is_made() ) call bank_coarse%new(pickrefs, smpd, SMPD_SHRINK1)   ! once a process
if( .not. bank_fine%is_made()   ) call bank_fine%new(pickrefs, smpd, SMPD_SHRINK2)
call refp%new(mic, params%particle_density, bank_coarse, offset=OFFSET, roi=l_roi, ...)  ! the 4 A grid
call refp_refine%new(mic, params%particle_density, bank_fine, offset=1, ...)              ! the 2 A grid
call refp%refpick(mic, refp_refine)
!   refpick: mic%flag_ice, flag_amorphous_carbon (keyed), the coarse positions, match_boximgs (the bank's
!   product), detect_peaks (the upper bound by selection, local_max_on_grid), then the fine grid around the peaks
call refp_refine%report_boxfile(box, smpd, boxfile, nptcls, boxes)
call refp%report_thumb_den(fname_thumb_den)                                            ! the cascade's denoising
```

**The stream's pick-and-extract job** (p04; `run_pick_extract` in `simple_extract_strategy`, its commander a wrapper):
every micrograph picked from its file and its picks held in memory (`mic_picks`, the lines each picker hands back),
then each micrograph's windows cut at them by `mic_extraction%extract`, the extraction's body for a micrograph that
the extract program also calls with its box files' lines; the job's project written once.

## 3. What changed, phase by phase

| Phase | What | Files | Diff |
| --- | --- | --- | --- |
| 0, base and instruments | the fixture (five sets), the records `SEGPICK` and `PICK`'s missing steps with their reader, the planted tests of both pickers, the hand-over files' readers by the compiler probe | 12 | `review/phase_0.diff` |
| 1, picks that repeat | A: the carbon clustering's draws keyed (decision 2); B: the references left as given (a defect); the profile over eight seeds and the pick rule's floors (R13) | 9 | `review/phase_1.diff` |
| 2, the micrograph | C: `pick_mic` under both pickers, one transform; E: decision 1 (restored) | 13 | `review/phase_2.diff` |
| 3, the cascade | F1 to F3: non-local means, ICM and the median as kernels on arrays; F5: the class `cascade_filter`; F4: the fused filter (decision 5) | 13 | `review/phase_3.diff` |
| 4, segmentation | I1: the measures in one pass; I3: the erosion as one minimum filter; I4: one `pick`; I5: the hand-over files (decision 4); I2: the threshold from the histogram (decision 5, restored) | 12 | `review/phase_4.diff` |
| 5, reference picking | P1: the distance filter as a local-maximum test; P2: the carbon restarts on threads; P3: the bank `pickref_bank`; P4: the ice tiles without the critical section; P5: the peaks' upper bound by selection | 13 | `review/phase_5.diff` |
| 6, one pass and extraction | X1: the ramp on a design made once, the stack's statistics in a fixed order; X2: the job as one routine | 15 | `review/phase_6.diff` |
| 7, closing | the pages for people, two policies, the port's status note, the index, the regenerated Fortran indexes, one comment corrected, this report | 13 | `review/phase_7.diff` |

In all, 34 files changed and 7 new before Phase 7 (`git status`, section 14). Three new types (`pick_mic`,
`cascade_filter`, `pickref_bank`), two private ones in the extraction's strategy (`mic_extraction`, `mic_picks`).
Twelve procedures are gone (the compiler proves it): `read_mic_subtr_backgr_shrink`, `read_mic_subtr_backgr`,
`cascade_filter` and `cascade_filter_biomol` (the free procedures), `bs_smoother`, `bs_smoother_biomol`,
`read_mic_raw_pickref`, `distance_filter_grid`, `pick_1`, `pick_2`, `pick_3`, `border_mask`; so are `simple_pickref`'s
module variables (`mic_raw`, `smpd_raw`, `ldim_raw`), the constant `TOPO_SUFFIX` and the key `mic_topo`. No living
file but the skill `simple-main-pick` (section 12) names them.

## 4. The items

Each item was compared with the tree before it, at one thread and seed 1, on the identity block (the first two
micrographs of each set), and where it moves picks on every micrograph of the five sets by the pick rule (R13: a
cell passes when both matched shares within 8 Å are at least 0.995791 for segmentation, 0.989965 for reference
picking; *marked* below a set's lowest share between two seeds). Drawings: white matched, red only before, cyan only
after, under `scratch/keep/review/`.

| Item | Decision | Kind | Gate and numbers | Moved picks, drawings | Outcome |
| --- | --- | --- | --- | --- | --- |
| A, keyed carbon draws | 2 | changes results once | pick rule: 8 cells within; SAGA segmentation 0.998449, 0.998080 and SLC reference picking 0.996351, 0.998679 marked | 47 and 49 picks on carbon micrographs; `phase1/itemA_marked/`, `phase1/itemA/` | kept (R14) |
| B, references as given | a defect | rounding | pick rule: 10 cells, every share 1; a test that fails on the base | none; `phase1/itemB/` | kept |
| C, `pick_mic`, one transform | 3 (the seam) | identical (segmentation), rounding (reference) | segmentation bytes, 125 of 125 box files; reference picking: SAGA 0.998770, 0.997542 and RYPER 0.999915, 0.999491 marked | 39 and 7 picks where the region of interest moved; `phase2/itemC_marked/`, `phase2/itemC/` | kept |
| E, the background at 4 Å | 1 | changes results | pick rule fails 7 of 10 cells (segmentation 0.747941 to 0.911474 on every set; reference picking SAGA 0.980809, SLC 0.987973) | thousands, across the whole field; `phase2/itemE_failed/`, `phase2/itemE_failed_marked/` | restored |
| F1, non-local means kernel | | identical | bytes, every caller's parameters | none | kept |
| F2, ICM's closed minimum | 5 (ties) | identical (proved) | bytes | none | kept |
| F3, the median kernel | | identical | bytes | none | kept |
| F5, the class `cascade_filter` | | identical | bytes | none | kept |
| F4, the fused filter | 5 | rounding | pick rule: SAGA 0.997342, 0.997784 marked, the rest within | 66 picks on one SAGA micrograph; `phase3/itemF4_marked/`, `phase3/itemF4/` | kept |
| I1, the measures in one pass | | identical | bytes | none | kept |
| I3, the erosion as one minimum filter | | identical | bytes | none | kept |
| I4, one `pick` | | identical | bytes | none | kept |
| I5, the hand-over files | 4 | identical, fewer files | bytes but the `_topo` images and their key | none | kept |
| I2, the threshold from the histogram | 5 | rounding | pick rule fails SAGA 0.958484, 0.965689 (1023 picks), RYPER 0.946334, 0.968565 (511), SLC 0.979613, 0.969348 (194) | whole micrographs; `phase4/itemI2_failed/` (drawn at the close) | restored |
| P1 to P5 | | identical | bytes on the identity block and 250 of 250 whole-set box files; the Gaussian picker the same | none | kept |
| X1, the ramp on a fixed design | | identical | bytes of stacks and rows | none | kept |
| X2, the job as one routine | | identical | bytes of box files, thumbnails, stacks and the job's project against the two-pass tree | none | kept after two restructures (section 6) |

**The sum of the items, reported and not gated.** The base's picks against the final pickers' on every micrograph of
the five sets, seed 1 (`pickrule_item.sh p0 p5f p7cum`, the Phase-0 tree against Phase 5's final tree, whose box files
Phase 6 kept on the identity block; reports `scratch/keep/tables/pickrule_p7cum_<set>_<picker>.txt`, log
`scratch/logs/p7_pickrule_cumulative.log`):

| Set | Segmentation (shares, unmatched) | Reference picking (shares, unmatched) |
| --- | --- | --- |
| bgal, cisTEM | 1, 1 (0) | 1, 1 (0) |
| SAGA | 0.995790, 0.995863 (113) | 0.999054, 0.998487 (26) |
| RYPER | 1, 1 (0) | 0.999915, 0.999491 (7), marked |
| SLC | 0.999206, 0.999735 (4) | 0.995946, 0.998780 (52), marked |

On SAGA segmentation the two kept items that move its picks, A (47 picks) and F4 (66), add up to 113 unmatched
picks and a share of 0.995790: one millionth below the floor that judges one item (0.995791). Each passed against
the tree before it, as the plan's gates are built; together they would not pass as one item. The moved picks lie
on the carbon micrographs of Phase 1's diagnostic and on the one micrograph of F4 (Phases 1 and 3, drawings in
`phase1/itemA_marked/` and `phase3/itemF4_marked/`).

## 5. Decisions taken under delegation

The maintainer's rulings are in the run's `spec/rulings.md` and recorded in the plan: R12 (decisions 1 to 5 stand,
section 3), R13 to R15 (the pick rule's floors, section 6), R16 (the measurement of the cascade's sensitivity,
Phase 3). The run's own decisions, each in its phase's Progress entry:

- Phase 0: the fixture (SAGA's every fiftieth micrograph by name is 41, not 40; references made the stream's way,
  cisTEM keeping all its classes as p03 does); the exclusions of the identity comparison (the records, logs, pids,
  dates); the first picks run through `prg=preproc`, the only route that makes them; the floor of the timing (the
  larger of the largest difference of two base runs and 2 % of the mean).
- Phase 1: item B made in this phase (the order test needed it), as section 7 of the plan allows for a defect.
- Phase 2: decision 1 judged on both pickers (the reference picker subtracts the background in the stream too);
  reference picking under item C judged by the pick rule (no one spectrum gives both pickers the base's bits).
- Phase 3: non-local means keeps the pixel's loop (the per-offset form rounds the time series); ICM gated as
  identical (the windowed search is proved equal); the median on values, not levels (one body for every caller);
  the kernels left public (the card's interface; a private module procedure does not link from a submodule).
- Phase 4: decision 4 applied by writer (a file no process reads is not written; one read back by its writer became
  the product it was read for); one `pick` with the bounds 20 Å to `moldiam_max`; `repick` for `mini_stream`'s second
  pass.
- Phase 5: the tie rule of the local-maximum test (the earlier in column order); a guard of the review that stopped
  every pick removed; the upper bound by selection found by the records and done as its own item.
- Phase 6: the one pass restructured twice and kept as one routine with the picks held in memory; a form that read
  the box files back set aside for section 2.2 before it was timed; `extract=yes` set in the wrapper when absent so
  that the extraction's checks run on the default; the timing rule read as binding the steps an item changes (six
  marked rows recorded, not acted on).
- Phase 7: the report's timing pair against the Phase-0 tree (the base's products with the records), not the base,
  which has no segmentation record.

## 6. Deviations from the plan

- Decision 1 and decision 5's threshold were built, failed the pick rule and were restored; the plan allowed it.
- Non-local means is a kernel with the pixel's loop, not a pass per offset (above).
- "The windows as a stack" (Phase 6) and "the ice tiles as a stack" (Phase 5): the windows stay image objects, the
  tiles a list scored on the team. A contiguous stack needs a stack writer and a change of the extractor's interface,
  whose tester is shared with the Mac run.
- "One labelling with every component's size, centre and diameter from one pass" (Phase 4): the labelling stays
  `find_ccs`' flood fill (0.011 s on SAGA); the measures come from one pass over its labels.
- "One micrograph at a time through pick and extraction ... from the micrograph in memory" (Phase 6, section 2.2):
  measured slower and not kept; the picks are held in memory and the micrograph is read twice.
- `pickref_bank`'s interface was entered in Progress after its bodies (section 2.2 asks before).
- Files added to the file table (R6): `simple_image_msk_tester.f90`, `simple_stream_stage_refpick.f90`,
  `simple_stream_stage_initial_analysis_tester.f90` (Phase 4), `simple_linalg.f90` (Phase 6), the Fortran indexes
  (Phase 7); rows gaining a phase: `simple_pickref.f90` and `simple_picker_utils.f90` (Phase 3, the first after the
  edit), `simple_picksegdiam.f90` and `simple_pickref.f90` (Phase 6).
- Phase 1 stopped once (06:37) on the first floor of the pick rule; R13 and R14 resumed it.
- I2's picks were listed in its reports in Phase 4 and drawn only at the close (`phase4/itemI2_failed/`, two
  micrographs a set).
- Found at the close and left for the maintainer, since Phase 7 changes documents only: `picksegdiam%pick` remakes
  its `cascade_filter` for every micrograph, so the class does not keep the smoother's kernels across micrographs as
  section 2.2 intends; `flag_ice`'s real-space branch, which the run left unreachable, is still in the code (section 9,
  items 6 and 11). One comment the run had made false was corrected (`picksegdiam`'s `EROSION`; its file-table row
  gained phase 7).

## 7. Evidence against the baseline

**Gates.** Every item's comparison is in section 4 and its phase's Progress entry. The thread rule held in every
phase: box files the same at 1, 4 and 8 threads on the five sets, the preprocessing worker's first picks too, the
projects differing only in the job history's thread count; RYPER's thumbnails differ at eight threads, as in the base;
the extracted stacks, which differed at 4 and 8 threads in the base, are the same since Phase 6. Every phase ended on
its Release and Debug builds with their fast gates (15 of 15), `scripts/check_tree.sh` and the suites of the plan's
section 7, and no build gave a compiler warning. Phase 7's exit (`scratch/logs/p7_exit.out`, the suites' logs in
`scratch/suites/p7_build/` and `p7_build_debug/`): the Release and Debug trees with their fast gates (15 of 15 each;
the Debug gate's 60 s budget warned at 70.8 s, the time of `unit_pftc_align2D3D`, as in Phases 5 and 6),
`scripts/check_tree.sh` passed, and on both trees `unit_image`, `unit_stream`, `lib_stream suite=pick_and_extract`
and `suite=picking_references`, `test=stream_preproc`, `test=mini_stream suite=6vxx`, `test=stream_chains` (both
chains, 28 of 28 assertions; 620 and 1413 s) and `test=simulated_workflow suite=6vxx` (1601 and 5882 s) pass.

**The seconds by set.** The final tree against the Phase-0 tree (the base's products with the records; the base
itself writes no segmentation record), both with the stream's settings, on the timing block (the first five
micrographs of each set), interleaved, three repeats each at the pinned teams of 1 (CPU 0), 4 (CPUs 0 to 3) and 8
threads (CPUs 0 to 7): 360 runs from 22:23 to 00:19, each alone among the run's jobs, exit status 0, the one-minute
load at their starts 1.00 to 2.00 (median 1.52) (`scratch/keep/tools/timing_pair.sh`, log
`scratch/logs/timing_p7.log`; `scratch/keep/tables/p7_sets.tsv`, `p7_timing_compare.tsv`, `p7_pex_*.tsv`,
`p7_timing_before.tsv`, `p7_timing_after.tsv`). Seconds a micrograph of each record's total, the mean of five
micrographs and three repeats; the p04 job's wall for its five micrographs. The three repeats of a cell lie within
2.2 % of their mean of each other at one thread and within 8.6 % at four and eight threads (the tables give each).

| Set | Record | 1 thread: before, after (change) | 4 threads | 8 threads |
| --- | --- | --- | --- | --- |
| bgal | segmentation | 5.852, 5.004 (-14.5 %) | 2.447, 1.558 (-36.3 %) | 2.147, 1.040 (-51.5 %) |
| bgal | reference picking | 4.445, 3.498 (-21.3 %) | 1.769, 1.103 (-37.6 %) | 1.696, 0.814 (-52.0 %) |
| bgal | extraction | 0.293, 0.265 (-9.4 %) | 0.139, 0.131 (-5.4 %) | 0.129, 0.125 (-2.9 %) |
| bgal | the p04 job, wall | 25.16, 20.30 (-19.3 %) | 10.33, 6.80 (-34.1 %) | 9.94, 5.29 (-46.8 %) |
| SAGA | segmentation | 14.862, 12.630 (-15.0 %) | 6.217, 4.021 (-35.3 %) | 4.936, 2.676 (-45.8 %) |
| SAGA | reference picking | 14.270, 9.875 (-30.8 %) | 6.211, 3.128 (-49.6 %) | 5.548, 2.244 (-59.6 %) |
| SAGA | extraction | 0.608, 0.558 (-8.2 %) | 0.257, 0.246 (-4.1 %) | 0.224, 0.214 (-4.5 %) |
| SAGA | the p04 job, wall | 74.42, 52.93 (-28.9 %) | 33.74, 17.45 (-48.3 %) | 30.89, 13.30 (-56.9 %) |
| RYPER | segmentation | 7.962, 6.787 (-14.8 %) | 3.467, 2.185 (-37.0 %) | 2.889, 1.487 (-48.5 %) |
| RYPER | reference picking | 5.986, 4.548 (-24.0 %) | 2.641, 1.451 (-45.1 %) | 2.500, 1.109 (-55.6 %) |
| RYPER | extraction | 0.530, 0.481 (-9.3 %) | 0.237, 0.225 (-4.8 %) | 0.210, 0.204 (-2.9 %) |
| RYPER | the p04 job, wall | 33.26, 25.42 (-23.6 %) | 14.85, 8.77 (-40.9 %) | 14.15, 7.00 (-50.5 %) |
| SLC | segmentation | 4.759, 4.138 (-13.1 %) | 2.074, 1.312 (-36.7 %) | 1.836, 0.901 (-50.9 %) |
| SLC | reference picking | 3.549, 2.860 (-19.4 %) | 1.428, 0.901 (-36.9 %) | 1.256, 0.638 (-49.2 %) |
| SLC | extraction | 0.263, 0.242 (-8.2 %) | 0.139, 0.134 (-3.3 %) | 0.121, 0.117 (-3.1 %) |
| SLC | the p04 job, wall | 19.90, 16.42 (-17.5 %) | 8.47, 5.68 (-32.9 %) | 7.78, 4.28 (-45.0 %) |
| cisTEM | segmentation | 1.735, 1.529 (-11.9 %) | 1.000, 0.512 (-48.8 %) | 0.996, 0.337 (-66.2 %) |
| cisTEM | reference picking | 1.299, 1.174 (-9.6 %) | 0.682, 0.386 (-43.4 %) | 0.818, 0.267 (-67.4 %) |
| cisTEM | extraction | 0.091, 0.084 (-7.1 %) | 0.071, 0.068 (-4.4 %) | 0.063, 0.058 (-9.1 %) |
| cisTEM | the p04 job, wall | 7.50, 6.78 (-9.6 %) | 4.03, 2.53 (-37.2 %) | 4.56, 1.93 (-57.8 %) |

Summed over the five micrographs (one of each set), against Phase 0's floors summed the same way:

| Step | 1 thread: before, after (floor) | 4 threads | 8 threads |
| --- | --- | --- | --- |
| segmentation, total | 35.171, 30.087 (0.711) | 15.204, 9.588 (0.837) | 12.804, 6.441 (0.865) |
| non-local means | 17.722, 17.664 (0.354) | 4.620, 4.620 (0.098) | 2.387, 2.357 (0.088) |
| carbon | 7.167, 7.013 (0.189) | 3.115, 1.876 (0.769) | 2.962, 1.027 (0.820) |
| ICM | 3.494, 0.414 (0.070) | 3.485, 0.323 (0.070) | 3.490, 0.309 (0.070) |
| measures | 1.000, 0.006 (0.020) | | 1.017, 0.006 (0.039) |
| reference picking, total | 29.548, 21.955 (0.602) | 12.730, 6.969 (0.678) | 11.819, 5.071 (0.905) |
| coarse peaks | 4.752, 0.026 (0.095) | | 3.684, 0.017 (0.398) |
| coarse carbon | 7.158, 7.008 (0.143) | | 2.957, 0.999 (0.583) |
| coarse and fine micrograph | 2.414, 0.484 (0.048) | | 0.955, 0.160 (0.100) |
| coarse ice | 1.303, 0.472 (0.027) | | 0.487, 0.203 (0.057) |
| coarse and fine references | 0.629, 0.063 (0.013) | | 0.313, 0.022 (0.064) |
| extraction, total | 1.786, 1.631 (0.040) | 0.843, 0.805 (0.035) | 0.746, 0.717 (0.028) |
| windows and normalisation | 1.197, 1.043 (0.024) | | 0.194, 0.165 (0.025) |

No step that the run changed is slower than its floor. The tool marks three kinds of row: the reference picker's
reading (+0.06 s over the five micrographs at every team: Phase 2's emptiness test, a pass the base's reference picker
never made, recorded in Phase 2), the copy for viewing (1 to 2 ms, where Phase 0's floor is 0) and the extraction's
particle buffers at one thread (+0.006 s, on SLC, recorded in Phase 6).

## 8. For the card's plan

How often (corrected 2027-01-01: this said that segmentation runs on every micrograph of p01): segmentation runs
in p01's workers (16 jobs of 4 threads) only for a set whose first movie has an import index up to 1000, and on the
at most 500 micrographs p03 picks itself, so it is a cost of a stream's start; reference picking and extraction run
on every micrograph of p04's jobs (8 jobs of 8 threads) for as long as the stream does. Seconds a micrograph as
the host now stands (the mean of the five sets' micrographs, final tree; `scratch/keep/tables/p7_timing_after.tsv`):

| Segmentation at 4 threads | s | Reference picking at 8 threads | s | Extraction at 8 threads | s |
| --- | --- | --- | --- | --- | --- |
| non-local means | 0.924 | fine correlation | 0.244 | stack writing | 0.079 |
| carbon | 0.375 | background | 0.233 | windows and normalisation | 0.033 |
| background | 0.253 | coarse carbon | 0.200 | particle buffers | 0.020 |
| threshold | 0.124 | coarse correlation | 0.096 | box file (the extract program) | 0.005 |
| ICM | 0.065 | coarse ice | 0.041 | reading and background | 0.005 |
| median | 0.047 | transform | 0.034 | project rows | 0.002 |
| transform | 0.029 | fine position grid | 0.031 | | |
| reading | 0.025 | reading | 0.031 | | |
| background component | 0.024 | box file and thumbnail | 0.030 | | |
| writes | 0.015 | resampling | 0.028 | | |
| fused filter | 0.014 | fine and coarse micrograph | 0.032 | | |
| resampling | 0.011 | peaks, references, grid | 0.013 | | |
| labels, erosion, measures, the rest | 0.012 | | | | |
| total | 1.918 | total | 1.014 | total | 0.143 |

Bytes a micrograph (float32; a spectrum counted at its real size; `scratch/keep/tools/card_bytes.py`,
`scratch/keep/tables/p7_card_bytes.tsv`):

| Set | Micrograph (in) | 4 Å image | 2 Å image | Banks, coarse and fine (once a process) | Picks back (segmentation to reference) | Windows back |
| --- | --- | --- | --- | --- | --- | --- |
| bgal | 2526 x 2612, 26.4 MB | 2.8 MB | 11.2 MB | 240 x 44², 240 x 88²: 1.9, 7.4 MB | 207 to 276 picks, 3 kB | 237 x 288², 78.5 MB |
| SAGA | 3838 x 3710, 57.0 MB | 7.1 MB | 28.3 MB | 240 x 64², 240 x 128²: 3.9, 15.7 MB | 210 to 250, 3 kB | 223 x 364², 118.3 MB |
| RYPER | 3588 x 2548, 36.6 MB | 3.9 MB | 15.4 MB | 192 x 38², 192 x 76²: 1.1, 4.4 MB | 274 to 596, 7 kB | 531 x 240², 122.3 MB |
| SLC | 2306 x 2306, 21.3 MB | 2.3 MB | 9.0 MB | 240 x 34², 240 x 66²: 1.1, 4.2 MB | 173 to 403, 5 kB | 359 x 208², 62.2 MB |
| cisTEM | 1240 x 1200, 6.0 MB | 0.8 MB | 3.3 MB | 240 x 40², 240 x 80²: 1.5, 6.1 MB | 96 to 117, 1 kB | 91 x 216², 17.0 MB |

The coarse grid's best score a position is 0.08 to 0.71 MB.

**What the host needs back.** From segmentation: the picks (centre and diameter, a few kB), the carbon share, and a
4 Å image for the thumbnail (the denoised view, 0.8 to 7.1 MB), unless the thumbnail is made on the card. From
reference picking: the picks with their scores (a few kB), the share left by the region of interest, and the 4 Å
image its thumbnail is denoised from. From extraction: the windows, whole, for the stack (17 to 122 MB).

**Where a device's boundary would lie.** The micrograph goes up once (6 to 57 MB) and stays. On it, all Fourier work:
the background's padded transforms, the one transform, the crops to 4 and 2 Å, the ice test on the spectrum's tiles.
On the 4 Å image, the carbon flags (patch histograms and 300 restarts of a five-cluster k-means) and, for
segmentation, the cascade (fused filter, non-local means, ICM, median) in place. The correlation takes the banks,
resident for the process, and gives the best score a position; the upper bound by selection and the local-maximum
test give the peaks, and the fine grid rescoring their neighbourhoods gives the picks. The boundary is after the peaks
for reference picking (0.95 of its 1.01 s a micrograph at eight threads lie before it) and after the cascade or the
binary image for segmentation (1.72 of its 1.92 s at four threads). Three parts have no form on the card yet: the
threshold's k-means over the pixels (0.12 s; its form from the histogram moved picks and needs a ruling), the
labelling's and the background component's flood fills (0.03 s), and the products (box files, thumbnails). Extraction
stays with the host: its computing is 0.03 s a micrograph and its windows are larger than the micrograph. The
cascade's kernels, the local-maximum test, the erosion and the ramp have their plain definitions in
`simple_test_pick_fixture`, and the resampling its definition in `simple_pick_mic_tester`; the background, the
correlation (`pickref_bank%products`, BLAS) and the carbon clustering, whose histograms are not yet a matrix, have
none yet (section 9).

## 9. The closing list: further host refactoring

In the order of the seconds they address (seconds over the timing block's five micrographs, one of each set, at one
thread and at eight, as the host now stands; `scratch/keep/tables/p7_timing_compare.tsv`).

1. **Non-local means**, 17.66 s at one thread, 2.36 s at eight (segmentation). The pass per offset with the patch
   distance vectorised was three times faster (0.98 against 3.00 s on a bgal micrograph, 2.54 against 7.47 on SAGA,
   one thread) but moves the time series' results at rounding: a ruling, since section 2.1 allows no second path.
2. **The correlation**, 10.11 s at one thread, 1.70 at eight (reference picking, fine and coarse): the BLAS product
   with the bank, the card's first candidate.
3. **The carbon clustering**, 7.01 s at one thread and about 1.0 at eight in each picker. Its total-variation distance
   divides the 64 bins of a centre and a patch by their totals for every patch, cluster, iteration and restart;
   histograms normalised once, and held as a matrix with the distance as a reduction (the card's shape), change its
   arithmetic: a ruling.
4. **The background**, 2.63 s at one thread and 1.2 at eight in each picker. Decision 1's form at 4 Å failed; any
   cheaper form meets the cascade's zero level taken from the edges (R16).
5. **The threshold**, 0.62 s at every team (it does not use threads). Its form from the histogram failed the pick
   rule (I2); a form for the card needs its own ruling.
6. **The reference picker's images made afresh for every micrograph** (the thumbnail's copy, the two resamplings, the
   coarse and fine micrographs; at eight threads 0.09 s a micrograph on RYPER, 8 % of its record), two identical
   copies (`mic_roi`, `mic_copy`) and a fine grid's copy nothing reads. Buffers kept for a micrograph's size would save
   the allocations and let a one pass hold its micrograph without the cost measured in Phase 6. The cascade is in
   the same case: `picksegdiam%pick` kills and remakes its `cascade_filter`, so the smoother's kernels are made again
   for every micrograph (inside the fused filter's 0.14 s at one thread).
7. **The ice test's sampling** (0.47 s at one thread, 0.20 at eight): its tiles are at 1.7 × the micrograph's
   sampling, right only at 1 Å a pixel. A method change.
8. **The picker's reading** carries the emptiness test, a pass over the micrograph (+0.06 s over the five
   micrographs); the transform's pass could give it.
9. **Extraction**: the stack's writing (0.43 s at one thread, 0.40 at eight) and the windows as one contiguous stack
   with the image index last (the card's shape, which needs a writer of an array stack in `simple_stack_io` and a
   change of the extractor's interface, whose tester is shared with the Mac run). Little to gain (section 8).
10. **Hand-overs by file inside one process**, both from the base: `segdiam_bin_picker`'s own picks' `_diams` file
    (written in its first pass, read in its second; its bins are assigned from the file's diameters rounded to
    0.1 Å, so holding the picks would move assignments at rounding) and `segdiampick_mics`' binary images (its
    second pass is a selection of the first's picks by diameter).
11. **Dead or test-only code**, to be proved with `simple-dead-code`'s compiler probe: `flag_ice`'s real-space branch
    (the run left it unreachable: `pick_mic` passes the spectrum), `pick_mic%new_from_image` (testers only, the seam
    of decision 3), `pickref`'s `get_box`, `write_boxfile` and the branch behind `l_write_outside = .false.`,
    `refine_upscaled` (a one-line wrapper), `peak_vs_nonpeak_stats` (it only prints).
12. **Interfaces the close's review found** (`scratch/keep/review_p7.txt`): `pickref%refpick`'s optional `self_refine`
    is always given, and the coarse object writes the fine object's fields; `pickref_corr_batch` copies the bank's
    sums and refusals (the bank's getters exist for that copy) and reports the bank's references as its own memory;
    `exec_refpick` makes `picker_iter`'s banks on its first call, with the references passed for every micrograph;
    `picksegdiam` has no `new` (`pick` constructs it), times its steps by index arithmetic, and keeps the filtered 4 Å
    image in an `image_bin`; `kept_binary` belongs to `image_bin`; `SMPD_SHRINK1` and the erosion's 8 Å are copied in
    `segdiam_bin_picker` and `simple_mini_stream_utils`; the thumbnail's name is built in four copies and its file's
    existence signals that it was made; `extract_mic`'s record starts on its caller's clock; `nlmean2D_kernel` is
    public with no caller outside its submodule, and `icm2D_kernel` and `median2D_kernel` for a tester in another
    folder (Phase 3 kept them public as the card's interface).
13. **One erosion for five**: `ptcl_sieve` and `class_compatibility` erode a mask five times in a loop; `erode(5)` is
    the same (the test holds the equality for radius 2).
14. **`segdiampick_mics`** (`mini_stream` only) reads one line of each `_diams` file as five diameters, never reads its
    `moldiam_max`, and has no guard on an empty diameter array.
15. **The erosion's correction**: two one-pixel erosions at 4 Å take 16 Å off a diameter and the method adds 8 Å back
    (on the planted discs, diameter + 16 Å lies within −3.4 to +5.8 Å of the truth). A method question.
16. **Older defects seen and left**: `subtract_background` selects on its optional `mode` when it is absent; the
    reference picker's thumbnail shows white particles for `pcontrast=white` while segmentation's are always black;
    an empty micrograph pays its background and transform before the picker returns.

## 10. Left open for the maintainer

**Reported, not gated.** The drawings of every marked cell and of two micrographs a set before and after each
result-changing item (section 4; I2's made at the close). The cumulative movement of the picks from the base to
the final tree (section 4), which no gate judges: each item was judged against the tree before it.

**Data-dependent.** The pick rule's floors (R13) are measured on these five sets with seed 1 to 8; the keyed draws
give each micrograph one outcome of the carbon clustering, which on SAGA's carbon micrographs is the atypical one for
seed 1 on two of four (Phase 1's diagnostic).

**Follow-up runs.**

- The hand-over: a macOS build with MLX (`./compile_clean.sh`, the default route), its fast gate, and the suites of
  the plan's section 7. Section 16 holds what was done of it on 2027-01-01, on master as it had moved. The kernels'
  team tests compare a team of three with one thread bit for bit; the Mac has no vector library for `exp`, so those
  tests are the check there, and the identity comparisons of this run are the dell's only.
- The card's plan, from section 8.
- The decisions of the closing list (section 9), each a change of method or of rounding that needs a ruling.

**Unverified.**

- The macOS build with MLX and the M5's suites (the hand-over's, decision 6): built and run on a MacBook at the
  hand-over (section 16), not on the M5.
- The Gaussian picker ran on bgal's identity block only, in both modes (the same box files); not on the other sets.
- `extractfrommov=yes`: its path moved with the extraction's body, unchanged in its order; no test runs the extract
  program with it, before or after.
- Each item's pick rule ran at seed 1; the floors come from eight seeds.
- The final tree's whole-set picks: Phase 6 changed what the pickers hand back, and their box files were compared
  on the identity block (the same bytes), not on the whole sets again; the cumulative comparison uses Phase 5's.
- A race inside the carbon clustering's restarts: the thread test of the carbon flags did not see a planted one (the
  restarts' bits rest on the bytes gates and the thread table).
- `pickref%get_box` has no caller found by a search; the compiler probe of `simple-dead-code` was not run on it.
- The seconds are the dell's; the M5's and the card's are the card's plan's to measure.

## 11. The files shared with the joint fits (R9)

`scratch/keep/merge_notes.md` lists every block this run changed in them, by phase; in short:

- `src/main/image/simple_image.f90`: two export lines after the `public ::` lines (`nlmean2D_kernel, icm2D_kernel,
  median2D_kernel`; `ramp_design, subtr_backgr_ramp_kernel`) and five interfaces (three at the end of the filter
  group after `bartlett_reg_3D`, two after `subtr_backgr_ramp`'s). Nothing else.
- `src/main/preprocess/simple_particle_extractor_tester.f90`: one call appended to
  `run_all_particle_extractor_tests` and the subroutine `test_mic_windows_team` at the end of the submodule.
- `scripts/tools/preprocess_bench.py`: the constant `PICK_FAMILIES` and the functions `pick_records`, `pick_rows`
  after `TRAFFIC`; the option `--picks` in `main`. Its test: the method `Benchmark.test_picks` after
  `test_bad_records`.
- `docs/guides/preprocess_bench.md`: the section `## Time picking and extraction` appended, and later sentences inside
  it only.
- `AI_notes/notes/README.md`: this plan's row only.

## 12. Lines proposed for the skills (R10: the maintainer approves an edit)

Each proposal replaces the text quoted or adds a line where named; every one states the code as built.

`simple-main-pick`:

- In the opening paragraph, "(that strategy; `exec_pick_extract` in `commanders/simple/simple_commanders_pick.f90`,
  the p04 job)" becomes "(that strategy; the p04 job is `run_pick_extract` in
  `strategies/parallelization/simple_extract_strategy.f90`, its commander `exec_pick_extract` a wrapper)".
- The rule on `simple_pickref`'s module variables becomes: "A micrograph is a `pick_mic` (`simple_pick_mic.f90`): read
  from its file or given in memory, its background subtracted when asked, transformed once; a picker asks it for a
  sampling (`resample`). No micrograph is held at module level. The references are two `pickref_bank`s (4 and 2 Å)
  that `picker_iter` holds, made at a process's first micrograph; a `pickref` takes its bank by pointer. Reference
  picking takes one micrograph at a time per process; its threads are inside the bank's product, the correlation,
  the ice tiles, the carbon restarts and `local_max_on_grid`, each giving one thread's result at any team."
- "`pickref%new` ignores their header and takes maxdiam = `smpd_raw` x reference box" becomes "`pickref_bank%new`
  ignores their header; maxdiam is the micrographs' sampling times the references' box".
- A new rule: "The carbon clustering's draws are keyed (`carbon_draw_scope`: the run's seed if given, the
  micrograph's file name), so a micrograph's picks do not depend on its place in a list. Picking never reseeds or
  draws from the process's generator."
- In the `*_diams` rule, "(mic keys `mic_den`, `mic_topo`, `mic_bin`, `mic_diam`) ... deletes the four keys"
  becomes "(mic keys `mic_den`, `mic_bin`, `mic_diam`) ... deletes the keys"; add "`picksegdiam%pick` writes only
  the products a caller names (denoised image, thumbnail, binary image of the kept components); `repick` picks
  again from a binary image in memory".
- Under Tests, "No unit sub-suite runs a picker." becomes "`unit_image` holds the pickers' parts: `pick micrograph`,
  `cascade filter`, `reference picker` (picks that repeat, the bank, the region of interest on a team), `reference
  picking correlation`, `segmentation` (`local_max_on_grid`) and `binary image` (measures, erosion).
  `lib_stream suite=pick_and_extract` picks planted discs and planted copies and extracts three planted particles."
- Under Where to start, add `simple_pick_mic.f90`, `simple_pickref_bank.f90`,
  `image_processing/simple_cascade_filter.f90`, and the records `SEGPICK`, `PICK`, `EXTRACT`
  (`docs/guides/preprocess_bench.md`).

`simple-main-image`:

- "`src/main/image_processing` holds procedures on images (...): no type" becomes "... procedures on images (...) and
  one class, `cascade_filter`, segmentation's filter cascade".
- A new rule: "Kernels on plain arrays for picking and extraction: `nlmean2D_kernel`, `icm2D_kernel`,
  `median2D_kernel` (`simple_image_filt.f90`), `ramp_design` and `subtr_backgr_ramp_kernel` (`simple_image_ops.f90`):
  public procedures of `simple_image`, explicit-shape arrays, work arrays from the caller; the image's methods call
  them. Their plain definitions are in `simple_test_pick_fixture`. `NLmean2D` keeps its scalar loop's bits
  for the time series, which calls it with 7 x 7 Gaussian patches."
- For `image_bin`: "`measure_ccs` gives every component's size, centre and diameter from one pass; `erode(radius)` is
  one minimum filter over a box (two one-pixel erosions are `erode(2)`)."

`simple-main-strategies-parallelization`: under Where to start, "`simple_extract_strategy.f90` also holds the
stream's pick-and-extract job (`run_pick_extract`, p04's worker): it picks every micrograph of its project, holds the
picks and extracts each micrograph through `mic_extraction`, the extraction's body for a micrograph that the extract
program shares; it writes the job's project once."

`simple-main-motion`, in the extractor's rule: "On the micrograph path the ramp's design is made once with the mask
(`ramp_design`), and the stack's statistics are combined in window order after the parallel loop: a stack's bytes
do not depend on the team."

`simple-modern-fortran`:

- `references/library_owners.md`, two rows: "the local maxima of scores on a grid within a radius (ties: the earlier
  in column order) | `local_max_on_grid` | `simple_segmentation`" and "a least-squares plane, or its design made once
  for many value sets | `fit_lsq_plane`; `lsq_plane_design`, `lsq_plane_solve` | `simple_linalg`".
- Vectorisation: "Assumed-shape real arrays in a hot loop cost a kernel 10 % against explicit-shape ones, even with
  `contiguous` (the rule holds for real arrays too)."
- OpenMP: "Give each thread's work buffer 64 spare values: buffers side by side cost the median a quarter of its speed
  at four and eight threads, since the hardware fetches cache lines in pairs."

## 13. Review before push

Review-before-push: the pickers' results and the stream's p04 job.

- Results users see: items A, B, C and F4 move picks within the pick rule, with cells marked (section 4, drawings in
  `scratch/keep/review/`); a micrograph's picks no longer depend on its place in a list; the extracted stacks'
  headers now repeat at any team; the topographic images are no longer written, and p03's own picks write no
  denoised or binary image.
- A boundary moved: the p04 job's body is a strategy routine (`run_pick_extract`), its commander a wrapper; three
  classes replace free procedures and module variables; new public kernels in `simple_image`, `simple_linalg` and
  `simple_segmentation`.
- Decisions the request did not settle: non-local means keeps its scalar loop (the faster form rounds the time
  series); the one pass keeps the picks in memory and reads the micrograph twice; the timing rule was read as binding
  the steps an item changes, and rows of untouched steps slower than their floors were recorded, not acted on.
- A number no gate judges: on SAGA segmentation the two kept items A and F4 together move 113 picks, a share of
  0.995790, one millionth below one item's floor (section 4).
- Two defects the run introduced and left (section 6): the cascade remade for every micrograph, and `flag_ice`'s
  unreachable real-space branch.
- Not verified where it has to hold: the macOS build with MLX and the M5's suites.
- The regenerated Fortran indexes also carry changes of commits before the base, whose indexes were stale.

## 14. The tree at the close

`scripts/check_tree.sh` on the final tree passed (`scratch/logs/p7_check_tree_final.log`). Its two warnings
name the files the version control does not track yet, the seven new sources and this report, which the
commit adds.

The porcelain status (`scratch/logs/p7_git_status_porcelain.txt`): 44 modified, 8 new. The new files, with
their lines:

```text
   630  AI_notes/notes/planned/pick_extract_host_refactor_report.md
   345  src/main/commanders/test/simple_test_pick_fixture.f90
    99  src/main/image_processing/simple_cascade_filter.f90
   211  src/main/image_processing/simple_cascade_filter_tester.f90
   209  src/main/pick/simple_pick_mic.f90
   139  src/main/pick/simple_pick_mic_tester.f90
   171  src/main/pick/simple_pickref_bank.f90
   179  src/main/pick/simple_pickref_tester.f90
```

The diff's stat against the base `0ad1e3304`, the tracked files (`scratch/logs/p7_git_diff_stat.txt`). Of its
lines, the plan's Progress holds 1803 and the regenerated indexes 5634:

```text
 AI_notes/notes/README.md                           |    2 +-
 AI_notes/notes/planned/gpu_port_status.md          |    3 +-
 .../notes/planned/pick_extract_host_refactor.md    | 1803 +++++++++++++-
 .../layering_and_project_ownership_policy.md       |    2 +-
 AI_notes/policies/segdiampick_mics_policy.md       |   47 +-
 .../specification/fortran-indexes/api_index.md     | 2504 ++++++++++---------
 .../specification/fortran-indexes/module_graph.dot |   95 +-
 .../specification/fortran-indexes/module_index.md  |  373 ++-
 AI_notes/specification/fortran-indexes/modules.md  |   63 +-
 .../specification/fortran-indexes/symbol_index.csv | 2599 +++++++++++---------
 docs/algorithms/particle_picking.md                |   52 +-
 docs/guides/preprocess_bench.md                    |   37 +
 scripts/tests/test_preprocess_bench.py             |   30 +
 scripts/tools/preprocess_bench.py                  |   40 +-
 src/defs/simple_defs_fname.f90                     |    1 -
 .../commanders/simple/simple_commanders_pick.f90   |  129 +-
 .../test/simple_commanders_test_class.f90          |    6 +
 src/main/image/simple_image.f90                    |   40 +
 src/main/image/simple_image_bin.f90                |  200 +-
 src/main/image/simple_image_filt.f90               |  235 +-
 src/main/image/simple_image_msk_tester.f90         |   95 +
 src/main/image/simple_image_ops.f90                |   68 +-
 src/main/image/simple_image_tester.f90             |   36 +
 src/main/image_processing/simple_micproc.f90       |  352 +--
 src/main/image_processing/simple_segmentation.f90  |   50 +-
 .../simple_segmentation_tester.f90                 |   77 +-
 src/main/pick/simple_picker_iter.f90               |   37 +-
 src/main/pick/simple_picker_utils.f90              |  188 +-
 src/main/pick/simple_pickref.f90                   |  316 +--
 src/main/pick/simple_pickref_corr_batch.f90        |   77 +-
 src/main/pick/simple_pickref_corr_batch_tester.f90 |   70 +-
 src/main/pick/simple_picksegdiam.f90               |  401 ++-
 src/main/pick/simple_segdiam_bin_picker.f90        |   43 +-
 src/main/preprocess/simple_particle_extractor.f90  |   48 +-
 .../simple_particle_extractor_tester.f90           |   43 +
 .../parallelization/simple_extract_strategy.f90    |  655 +++--
 .../parallelization/simple_preprocess_strategy.f90 |    2 +-
 src/main/stream/simple_mini_stream_utils.f90       |  104 +-
 src/main/stream/simple_stream_tester.f90           |  249 +-
 ...simple_stream_stage_initial_analysis_tester.f90 |    1 -
 .../stream/stages/simple_stream_stage_refpick.f90  |    2 +-
 src/main/ui/simple_test/simple_test_ui_class.f90   |    2 +-
 src/utils/math/simple_linalg.f90                   |   51 +-
 src/utils/math/simple_rnd.f90                      |    6 +
 44 files changed, 7201 insertions(+), 4033 deletions(-)
```

## 15. A commit message

```text
Give picking and extraction on the host the form a card port needs

Both pickers take the micrograph as one object, read once and transformed
once (pick_mic). Segmentation's filter cascade is a class (cascade_filter)
whose non-local means, ICM and median are kernels on arrays, ICM by its
closed minimum. The references are a bank made once a process
(pickref_bank), the peaks a local-maximum test with the upper bound by
selection, the carbon restarts run on threads and the ice tiles without a
critical section. Components are measured in one pass and eroded by one
minimum filter; picksegdiam has one pick. The stream's pick-and-extract job
is one strategy routine with its commander a wrapper, and the extraction's
ramp is fitted on a design made once.

The carbon clustering's draws are keyed by the micrograph and the
references are no longer changed in place, so a micrograph's picks no
longer depend on its place in a list; picks move within the pick rule on
SAGA, SLC and RYPER. The extracted stacks are the same at any thread count.
Segmentation is 50 % and reference picking 57 % faster at eight threads on
the five test sets, 14 % and 26 % at one. The background at the picking
sampling and the threshold from the histogram failed the pick rule and are
not in the change.

Report: AI_notes/notes/completed/pick_extract_host_refactor_report.md

Review-before-push: the pickers' results and the p04 job (report, section 13).
```

## 16. The hand-over: the refit onto master (2027-01-01)

Done in session after the run's close, by the agent that prepared the run. The last item has the commit.

- **Master had moved** from `d20a54a3e` to `9aa556727`, 23 commits: the plan and the status note are committed,
  `test=stream_chains` is retired, `mini_stream_6vxx` is `test=mini_stream suite=6vxx`, `unit_image` has a
  `map_ridges` sub-suite, and the joint fits are rejected with nothing left in the tree, so section 11's merge has
  no second diff.
- **The refit.** The run's diff against `0ad1e3304` went onto `9aa556727` by a three-way merge. Four files
  conflicted and were settled by hand: the plan (section 3's sentence on the rulings), the status note and the
  notes' index (master's rows kept, this work's rows as the run wrote them), and the test UI's help line (master's
  `map_ridges` with the run's three sub-suites). No source file conflicted.
- **The Fortran indexes are not in the refit.** Master's committed indexes were stale by thousands of lines before
  this change, so regenerating them here would carry other commits' changes. The command:
  `perl scripts/tools/gen_fortran_indexes.pl --root src --out AI_notes/specification/fortran-indexes`.
- **Checked on the refitted tree**, with gfortran 15.3 from Pixi on both machines and `SIMPLE_SEED=1`:
  - `scripts/check_tree.sh` passed.
  - Linux, the dell: the Debug and the Release tree built from scratch without a compiler warning, the fast gate 15
    of 15 on each; `unit_image`, `unit_stream`, `lib_stream suite=pick_and_extract` and `suite=picking_references`
    pass on both; `test=stream_preproc`, `test=mini_stream suite=6vxx` and `test=simulated_workflow suite=6vxx`
    (1709 s) pass on Release.
  - macOS with MLX, a MacBook with an M2 and 8 GB (the M5 was held by another run): the Release tree built from
    scratch without a compiler warning, the fast gate 15 of 15, and the same seven entries pass
    (`simulated_workflow` in 1804 s).
- **Not run again**: the run's comparisons of picks, bytes and seconds, which stay the dell's of sections 4 and 7;
  the Debug tree's long entries; `stream_chains`, which master retired. Nothing ran on the M5.
- **Committed and closed**, 2027-01-01, at the maintainer's word. The change is `8729c0b03` on master (`d01b18bc9` before the maintainer's rebase), with the plan and
  its Progress journal as the run left them and the picking skill brought up to the code. The close moved this
  report to `completed/` as the record and deleted the plan; restore the plan with
  `git show 8729c0b03:AI_notes/notes/planned/pick_extract_host_refactor.md`.
- **Found in review after the refit and left for a follow-up** (the maintainer: the review is acted on after the
  push): the combined job assigns `box_extract` after its parameters are made, so a value under 26 is no longer
  refused as the extract program refused it; and in reference picking the carbon flags replace the ice flags,
  which the base did too.
