# Preprocessing in batches: report of the run `preprocess_batched`

The run carried out [the plan](preprocess_batched.md) in six phases on 2026-12-29, on the M5 Ultra, against the
base `3585a5bc1` (the copy's HEAD at the launch, frozen). Nothing is committed: the change is the working tree, and
the driver's diffs of the phases are `review/phase_0.diff` to `review/phase_5.diff` under the run directory
`/Users/hael/agent_runs/preprocess_batched`. Below, `keep/` is that directory's `scratch/keep/`. The plan's Progress
section holds the detail of every phase; this report reads without it.

Both programs are accepted in the new form. **Motion correction** by checkpoints 2a (the patch search on arrays,
the base's solver), 2b (its continuous stage as Levenberg-Marquardt solves in lockstep) and Phase 3 (the movie as
one stack). **The CTF fit** by checkpoints 4a (tiles and spectra as arrays), 4b (the continuous fits in lockstep)
and both steps of 4c (the six bins' evolutions in lockstep on keyed draws; their trials in blocks). No form was
restored. By the plan's decision 1 the GPU attempt may start once the two items the run leaves outside itself are
done: the x86 block (section 8) and a build with MLX, which was not made here (every tree of the run was built with
`-DUSE_MLX=OFF`, and no line of the diff imports `mlxf`).

## 1. What was learned

1. **The form holds on the host.** A movie's scaled frames, its patch-by-frame rows, a micrograph's tiles and its
   patches' spectra are each one array with the batch index last; every search runs in rounds that do the same
   operation on every live row under constant bounds; the kernels are procedures on arrays. With that form a
   list's worker seconds at 30 threads are 40 to 63 % of the base's (section 5), with no device involved.
2. **The products are the same bytes at any thread count, which the base's were not.** On the base only the
   first movie's drift and weights agreed between 1 and 30 threads. Two things reached the products: random
   draws taken in thread order (the start shifts of the alignment, the repair of outlier pixels) and sums
   grouped by the team. Keyed draws and sums over fixed blocks of 128 elements removed both; the thread rule
   returns 0 on all five lists in every phase since.
3. **Where the base's time went was not the arithmetic.** In the patch search, gathering a patch's windows and
   cropping their transforms were 66 to 74 % of the thread-seconds and the two searches 14 to 25 %. In the CTF
   fit, each of about 3,000 scores a micrograph was a parallel region of its own over one small array; with
   five scoring rounds a micrograph the refinement fell from 3.2 s to 0.43 s over five movies with as many
   scores as before. The same holds for a device: the round is the unit a device call would carry.
4. **Three seeds of the base do not describe its spread.** The quality rule holds a candidate to the larger of
   a floor and twice the base's own spread over seeds. Under baselines of three seeds the unchanged base failed
   the rule against itself at held-out seeds; the run stopped in Phase 1 and the maintainer ruled six (R21).
   An acceptance rule is run on the unchanged base at a held-out seed before it is frozen.
5. **The gallery cannot show the local shifts.** Across the base's own seeds a raw patch shift moves by 8 to
   47 px and the total shift by 0.1 to 17 px on these movies, so the tolerances of those fields are above
   their caps (`wide`, section 5). The closed-form truth fixtures carry them alone: a planted track, a planted
   18-term field, a frame that has to move, far starts, and for the sums a field that is not zero.
6. **The curvature decides whether lockstep Levenberg-Marquardt works on noisy rows.** The matrix the earlier
   `'lm'` shift search used bounds the Hessian from above and is 20 to 50 times stiffer than it on rows whose
   correlation is 0.02 to 0.05. With the exact Hessian where it is positive definite, 0.17 to 0.57 % of the
   patches' solves end on the bound of rounds; with the bounding matrix alone 1.6 to 9.3 % did.
7. **A truth fixture with equal weights hid a fault that a real movie showed.** With learned frame weights the
   first form of the continuous stage took a frame out of its reference with the new weight, so the frame
   leaked into its own reference (0.46 px of drift on list C). A reference now keeps the weights it was summed
   with, and the tester changes the weights after the sum.
8. **For the CTF, Levenberg-Marquardt takes more evaluations than L-BFGS-B at the same stops**, 1.4 to 1.6
   times on these lists, each with the curvature's sums; one or two of a micrograph's six bins use all 62
   rounds. The patches' step is slower than the base's on two lists for it (section 5), inside a fit that is
   four times faster.
9. **A Debug and a Release build evolved differently.** The evolution's loop held
   `i == jrand .or. ran3() <= CR`: the compiler skips the call at `-O3` when the first operand decides and makes
   it at `-O0`, so the two build types drew different variates. The resumable form writes the Release order.
10. **Machine facts that cost time until they were found.** On a machine of two kinds of cores a static loop ends
    with its slowest thread, so a loop a frame or a score is three to ten times dearer than one loop over the
    batch. An in-place real transform of 4096 points did not gain from a team; out of place it did. Arrays of
    100 MB first touched in a parallel loop are four times dearer after the process has released a movie of
    20 GB.
11. **`prg=motion_correct` and `prg=preprocess` gave different models on the base** for every list's second
    movie, because the base's draws followed from what ran before a movie in the process. On the final tree
    both programs give the same model and `intg`, byte for byte, on both movies of every list.

## 2. What changed, phase by phase

| Phase | Diff | Files | What |
| --- | --- | --- | --- |
| 0 | `review/phase_0.diff` | 5 | No production code. The readers gained `--thread-identity`, `--within` with `--spread`, and `preprocess_bench.py quiet`; the base's profiles, floors, baselines, the instrumented base |
| 1 | `review/phase_1.diff` | 22 | Keyed draws for the start shifts and the repair (`simple_rnd`), sums in fixed blocks (`simple_math`), per-thread arrays sized by the team; the baselines made again from six seeds (R21) |
| 2 | `review/phase_2.diff` | 27 | `motion_align_batch` with its kernels: all patches and frames of a movie aligned together, the discrete and the continuous stage in lockstep; `motion_align_hybrid`, `ft_expanded` and `ftexp_shsrch` retired with their testers |
| 3 | `review/phase_3.diff` | 28 | `movie_stack`: one object holds one movie as two arrays; the native frames reduced in batches by a cropped transform; the shift, the dose weights, the inverse transform and the warp as kernels on stacks; nothing of a movie at module level |
| 4 | `review/phase_4.diff` | 16 | The CTF fit on arrays: tiles, rows, the grid in one batch, the continuous fits and the evolutions in lockstep; `opt_de` can be resumed; the cost module holds kernels only (its three optimiser-wrapping types are gone) |
| 5 | `review/phase_5.diff` | 10 | The bench guide's new columns, the regenerated Fortran indexes, the fit tester's truth margins set to the frozen ones, this report, the notes index row |

The layers are where they were (`ui -> exec -> commander -> strategy -> motion_correct_iter / ctf_estimate_iter`):
no commander, strategy, key, environment variable, CMake target or CTest entry was added or changed, and the
`.mmodel` layout and version, the STAR export and the products' names are the base's. Production lines: the
motion aligner 1,279 new against 1,754 retired or removed; the movie's own code the size it was, with 239 lines
of stack kernels added to the image files; the CTF fit and the evolution 2,355 against 2,416.

## 3. Decisions taken under delegation

Each is recorded with its reason in the Progress entry of its phase; the numbers are those entries' own.

- **Phase 0.** `--spread` is a fourth reader mode, since the file `--within` reads needs one writer (1);
  `ctfres` is held one way (2); `quiet` starts the command after its wait in any case and then returns 75 (3);
  a patch decision is written as text and a field without a baseline fails (5, 6). The truth margins were
  frozen at 0.02 px, 0.001 um and 0.05 rad, the last two being decision 12's floors instead of the plan's
  guess of 0.005 um.
- **Phase 1.** The fields of the key (the movie as the hash of its file name, the pass, the frame, the patch or
  the pixel, the ordinal); blocks of 128 elements; the continuous CTF cost takes the difference of the two
  defoci before scaling, so that it is exactly zero without astigmatism.
- **Phase 2.** The curvature of a solve (finding 6); the bound of 24 rounds, frozen on the truth fixtures; the
  stops and the box of the base's solver; the two stages keep the base's two bands; double where a decision is
  made (the peak's parabola, both stops, a trial's cost, gradient and curvature).
- **Phase 3** (items 1 to 12). One class with the former steps as methods; the spectra kept when the real
  frames are made, which removes a forward transform a frame; the reduction's kernel reads the native frames
  where they are instead of a batch array (a copy of every native frame cost more than it gave); its loops run
  over the whole batch and its row pass is out of place (finding 10); the cropped transform, the plan's
  optional item, stays; the scaled frames keep the base's two samplings for the bytes of the model.
- **Phase 4** (items 1 to 11). The cost module becomes kernels and the fit drives `lm_state` and `opt_de`
  itself; the bound of 62 rounds, frozen on the truth fixture where 124 gave the same digits; the
  always-mutated component takes no draw (finding 9); no batch cost pointer in `opt_spec`, because the fit
  scores its six states with its own kernel and a pointer would have had the tester as its only caller; the
  block of 103 trials by a rule frozen before its table was made; the last column of a tile's spectrum kept as
  the base has it; the tiles gathered in the array that stays.
- **Phase 5.** The maintainer's compiler was run on the 41 changed Fortran files with their 766 dependencies
  compiled first for the module files, since it cannot read the module files of the run's compiler.

## 4. Deviations from the plan

- **The stop of Phase 1 and ruling R21.** The baselines are from six seeds of the base, not three; nothing
  else of the rule moved. The three-seed files are kept as the record.
- **The truth margins of the CTF fit.** Phase 0 froze 0.001 um and 0.05 rad. Phase 4 wrote its tester with
  0.005 um and 0.02 rad, which the close found. Every checkpoint's errors are inside the frozen margins (the
  largest excess over the base's error is 1.7e-4 um and 1.8e-3 rad), so no verdict moved; the tester carries
  the frozen values now, and the row for it was added to the file table with Phase 5.
- **Files outside the table, each with a row added first.** Phase 1: the two files that register a unit suite
  and the motion policy gained the phase. Phase 2: the aligner's kernels as a submodule, the shared test
  fixture of the motion testers, the test policy. Phase 3: two testers and one test fixture that call the
  motion model's constructor (four lines). Phase 4: `simple_image_freq_anal.f90` (the cross dampening on an
  array) and `simple_ctf_estimate_iter.f90` (it passes the key of the micrograph's draws). Phase 5: the fit's
  tester. None is a file the plan's section 4 excludes.
- **Phase 4's final tree changed after its first time block.** The block showed the tiles' step slower on R;
  the cause was the first touch of three new arrays, and the form with one array fewer replaced it. Every rule
  was run again on the result, which is byte-identical in its products.
- **One planted fault was not caught.** The curvature oracle of the continuous CTF cost, the base's check
  moved onto the kernels, does not see the normalised model's rank-one term on its fixture; it is shown to
  fail on another fault.
- **Phase 3's entry left out a slower step** that its own table marked: the global discrete search on S40
  (section 7).
- **Expected and not found.** The repeat of the base at one thread passed, so Phase 1 had no first item from
  it. The lattice of sub-pixel offsets, the plan's second form of the motion search, was not needed. The
  earlier verdict that `'lm'` is slower holds for a solve taken alone and does not decide solves in lockstep,
  as the plan's decision 4 expected.

## 5. Evidence against the baseline

**Gates on the final tree.** Release and Debug each build without a warning of the run's and pass the fast gate,
15 of 15; `scripts/check_tree.sh` exits 0; the docs check finds 0 problems. The 41 changed Fortran files compile
with the maintainer's gfortran 15.3 under the Release and the Debug flags without a warning
(`keep/tables/p5_pixi_release.txt`, `p5_pixi_debug.txt`).

**Suites** (`keep/tables/p5_suites_release.txt`, `p5_suites_debug.txt`), in table order and with
`SIMPLE_UNIT_ORDER=reverse`, the same counts both ways and in both builds: `unit_motion` 877 assertions,
`unit_numerics` 3,800, `unit_image` 1,067, `unit_stream suite=preprocessing` 65. `test=stream_preproc` passes in
both builds. `simulated_workflow suite=6vxx`, once, reported: exit 0, 49 checks passed and
none failed (section 7).

**Planted faults.** Every new check was shown to fail on a fault: 18 of 18 in Phase 2, 18 of 18 in Phase 3,
21 of 22 in Phase 4 (above), and 54 of 54 mutations of the readers.

**The closing block, a list** (`keep/tables/p5_rules.log`, `keep/tables/time_tb5.md`). Thread rule: 1 against 30
threads, seed 1, the scientific block. Quality rule: the final tree at 30 threads against the base at one, seed
1, under the six-seed baselines. Time: base, final, final, base on the timing block at 30 threads, every counted
run quiet; seconds over five movies as the mean of two runs, with the floor of Phase 0.

**B.**

| Seconds over five movies | base, two runs | final, two runs | difference of the means | floor |
| --- | --- | --- | --- | --- |
| worker seconds | 16.864, 16.045 | 9.136, 9.108 | -7.333 | 1.029 |
| motion correction | 12.837, 12.050 | 8.065, 8.039 | -4.392 | 0.961 |
| the stack's steps (transform and crop, shift, inverse, sums) | 3.613, 3.570 | 2.348, 2.346 | -1.244 | 0.069 |
| patch search | 2.998, 2.986 | 0.902, 0.897 | -2.093 | 0.138 |
| the CTF fit | 4.018, 3.988 | 1.066, 1.065 | -2.938 | 0.073 |

Thread rule status 0; quality rule status 0. Wide: `ctfres`, `export_px`, `export_rms_px`, `intg_rms`, `local_px`,
`local_rms_px`, `major_grid_um`, `raw_patch_px`, `total_px`, `total_rms_px`. On a bound, of the two movies: 648 of
7,488 patch rows in the discrete stage and 6,264 in the continuous; 206 of 36,408 continuous solves of a frame's
shift; no row or solve of the whole frames; 3 of 52 continuous CTF fits; 12 of 12 defocus bins on their budget of
trials.

**R.**

| Seconds over five movies | base, two runs | final, two runs | difference of the means | floor |
| --- | --- | --- | --- | --- |
| worker seconds | 62.906, 60.079 | 37.760, 39.892 | -22.666 | 2.733 |
| motion correction | 58.782, 55.972 | 36.456, 38.553 | -19.872 | 2.775 |
| the stack's steps (transform and crop, shift, inverse, sums) | 14.517, 14.523 | 8.218, 8.292 | -6.265 | 0.038 |
| patch search | 9.292, 9.283 | 2.254, 2.294 | -7.013 | 0.086 |
| the CTF fit | 4.116, 4.099 | 1.278, 1.309 | -2.814 | 0.047 |

Thread rule status 0; quality rule status 0. Wide: `drift_px`, `export_px`, `export_rms_px`, `intg_rms`, `local_px`,
`local_rms_px`, `raw_patch_px`, `total_px`, `total_rms_px`. On a bound, of the two movies: 108 of 22,032 patch rows
in the discrete stage and 3,294 in the continuous; 129 of 77,058 continuous solves of a frame's shift; no row or
solve of the whole frames; 4 of 68 continuous CTF fits; 12 of 12 defocus bins on their budget of trials.

**S20.**

| Seconds over five movies | base, two runs | final, two runs | difference of the means | floor |
| --- | --- | --- | --- | --- |
| worker seconds | 26.419, 25.116 | 9.979, 10.696 | -15.430 | 2.768 |
| motion correction | 22.661, 20.987 | 8.974, 9.585 | -12.544 | 2.694 |
| the stack's steps (transform and crop, shift, inverse, sums) | 6.766, 7.115 | 2.284, 2.460 | -4.569 | 0.071 |
| patch search | 8.665, 8.704 | 2.887, 3.158 | -5.662 | 0.095 |
| the CTF fit | 3.753, 4.124 | 0.996, 1.103 | -2.889 | 0.072 |

Thread rule status 0; quality rule status 0. Wide: `ctfres`, `export_px`, `export_rms_px`, `icefrac`, `intg_rms`,
`local_px`, `local_rms_px`, `major_grid_um`, `minor_grid_um`, `raw_patch_px`, `total_px`, `total_rms_px`. On a
bound, of the two movies: 10,908 of 15,012 patch rows in the discrete stage and 14,094 in the continuous; 424 of
74,412 continuous solves of a frame's shift; no row or solve of the whole frames; 3 of 44 continuous CTF fits; 12 of
12 defocus bins on their budget of trials.

**S40.**

| Seconds over five movies | base, two runs | final, two runs | difference of the means | floor |
| --- | --- | --- | --- | --- |
| worker seconds | 14.786, 14.920 | 7.326, 9.855 | -6.262 | 1.256 |
| motion correction | 10.940, 10.949 | 6.158, 8.724 | -3.503 | 1.203 |
| the stack's steps (transform and crop, shift, inverse, sums) | 3.605, 3.647 | 1.380, 1.320 | -2.276 | 0.063 |
| patch search | 3.546, 3.564 | 1.533, 1.551 | -2.013 | 0.626 |
| the CTF fit | 3.841, 3.965 | 1.159, 1.121 | -2.763 | 0.105 |

Thread rule status 0; quality rule status 0. Wide: `ctfres`, `export_px`, `export_rms_px`, `icefrac`, `intg_rms`,
`local_px`, `local_rms_px`, `major_grid_um`, `minor_grid_um`, `raw_patch_px`, `total_px`, `total_rms_px`. On a
bound, of the two movies: 2,808 of 7,506 patch rows in the discrete stage and 5,859 in the continuous; 183 of 35,640
continuous solves of a frame's shift; no row or solve of the whole frames; 3 of 44 continuous CTF fits; 12 of 12
defocus bins on their budget of trials.

**C.**

| Seconds over five movies | base, two runs | final, two runs | difference of the means | floor |
| --- | --- | --- | --- | --- |
| worker seconds | 7.581, 7.433 | 3.331, 3.330 | -4.176 | 0.193 |
| motion correction | 4.074, 3.967 | 2.504, 2.505 | -1.516 | 0.156 |
| the stack's steps (transform and crop, shift, inverse, sums) | 0.810, 0.819 | 0.619, 0.622 | -0.194 | 0.013 |
| patch search | 1.362, 1.395 | 0.619, 0.620 | -0.759 | 0.019 |
| the CTF fit | 3.503, 3.465 | 0.823, 0.820 | -2.663 | 0.037 |

Thread rule status 0; quality rule status 0. Wide: `ctfres`, `export_px`, `export_rms_px`, `intg_rms`, `local_px`,
`local_rms_px`, `raw_patch_px`, `total_px`, `total_rms_px`. On a bound, of the two movies: 300 of 3,600 patch rows
in the discrete stage and 1,250 in the continuous; 57 of 14,600 continuous solves of a frame's shift; no row or
solve of the whole frames; 2 of 20 continuous CTF fits; 12 of 12 defocus bins on their budget of trials.

The time rule holds on every list: worker seconds and each changed step (the patch search, the stack's steps, the
CTF fit) are below the base, each run of the final tree by more than its floor. Steps the table marks slower,
each diagnosed in the phase that changed it unless said otherwise: the frames' inverse transform (0.01 to 0.14 s
over five movies: it copies each spectrum, and the dose step repays it where there is one); the patches' step of
the CTF fit on R (+0.17 s; finding 8); the tiles' step on R (+0.05 s: the first touch of the tiles' memory, which
the base paid in its fit setup, 0.21 s dearer there); the resolution estimate (+1 ms a movie); S40's global
discrete search (+0.09 s) and S20's outlier curation (+0.03 s), neither diagnosed (section 7); and in one of
S40's two runs the reading of the EER files (4.2 s against 1.6 s, as in two of the base's runs in Phase 0).

A field is wide when the tolerance taken from the base's spread is above the field's cap: it is still held to
that tolerance and passes, but the gallery does not show a change in it, and the truth fixtures carry it. The
mean defocus, both components of the astigmatism, the phase, `ctfcc` and the frame weights are never wide. The
counts are equal at 1 and 30 threads (`keep/tables/counts_p5_sci.md`, `p5_counts_sci.txt`).

The outer bounds of the alignment (10 and 5) and the evolution's budget are the base's own, and the base's
patches and bins ended on them as often (Phase 0's distributions). The two bounds this run set are the rounds
of a solve: 24 for a frame's shift, 62 for a CTF fit.

**The truth rule** (in the testers; the base's errors measured by instruments outside the diff). Motion: a
planted track of shifts, identical frames, a frame at rest that has to move and far starts within the base's
error plus 0.02 px; a planted 18-term field within 0.073 + 0.02 px. CTF, on a micrograph whose defocus rises
across the field, largest error over three seeds with the base's in brackets: fixed phase: mean defocus
1.81e-3 um (1.78e-3), astigmatism 5.59e-3 (5.52e-3), patches 3.009e-2 (3.007e-2); fitted phase of 0.9 rad:
4.91e-3 (4.88e-3), 4.86e-3 (4.88e-3), 2.851e-2 (2.849e-2) um and 3.01e-2 rad (2.98e-2).

**Identity where the arithmetic was untouched.** 4a against Phase 3: the same bytes on all five lists. The
resumable evolution with the stream's draws against 4b: the same bytes. Six bins in turn on the keys they have
in lockstep against the lockstep tree: the same bytes. Two sizes of every batch (patches, frames, tiles): the
same bytes. Where the arithmetic changed by rounding (2a, Phase 3) the first differing array was found and the
quality rule passed.

**Time, phase by phase** (worker seconds over five movies, base and final tree of each phase's block):

| Block | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| Phase 2 (`tb2bf`) | 16.50 to 13.55 | 59.48 to 48.84 | 24.61 to 18.95 | 14.54 to 11.87 | 7.56 to 6.46 |
| Phase 3 (`tb3g`) | 16.68 to 12.13 | 61.28 to 42.58 | 25.62 to 13.73 | 16.05 to 10.09 | 7.51 to 6.05 |
| Phase 4 (`tb4g`) | 16.39 to 9.12 | 60.82 to 37.13 | 24.91 to 10.77 | 14.76 to 6.64 | 7.59 to 3.44 |
| the close (`tb5`) | 16.45 to 9.12 | 61.49 to 38.83 | 25.77 to 10.34 | 14.85 to 8.59 | 7.51 to 3.33 |

R's remaining time is reading its TIFF frames, about 23 s of five movies, which is outside the plan.

**The evolution's two steps** (decision 11). Trials are the bins' scored proposals over five movies; seconds are
the fit's refinement timer (the six evolutions and the six continuous fits) over five movies at 30 threads, from
a look that ran the trees one after the other (`keep/tables/p4c_ctf_time_look.txt`) and, for the base, from the
time blocks.

| | Evolution scores, five movies | Rounds a micrograph | Refinement seconds: B, R, S20, S40, C |
| --- | --- | --- | --- |
| base: six bins in turn, a score at a time | 12,449 to 13,825 | about 3,000 scores, each a parallel region | 3.25, 3.28, 3.17, 3.19, 3.11 |
| continuous fits in lockstep (4b), evolutions as the base's | the base's | the same | 3.16, 3.19, 3.25, 3.27, 3.06 |
| step one: six bins in lockstep on keyed draws | 13,041 to 13,462 | 401 rounds of six | 0.91, 0.90, 0.95, 0.90, 1.05 |
| step two: trials in blocks of 103 | the same | 5 rounds | 0.43, 0.43, 0.45, 0.43, 0.53 |

Step one changed the draws and nothing else (the in-turn instrument gave its bytes). Step two changes the method:
a trial comes from a population up to one block old. On the truth fixture every block size from 8 to 103 kept
the recovered defocus and astigmatism inside the block-of-one's range over six seeds plus its width, and the
fit's final correlation to six digits. At one thread the base's six evolutions were 84 to 88 % of the
refinement.

**The sums' share** (decision 8). The three sums (`forctf`, the dose weighting, `intg`) were 2.5 to 12.6 % of the
base's motion time (B 1.60 of 12.78 s, R 2.38 of 57.67, S20 0.51 of 20.97, S40 0.28 of 11.12, C 0.45 of 4.00)
and are 4 to 13 % of the final tree's, which is itself 32 to 57 % shorter (B 0.90 of 8.05 s, R 1.50 of 37.50,
S20 0.52 of 9.28, S40 0.30 of 7.44, C 0.32 of 2.50). Their order is the base's. A one-pass sum (warp once,
weight the warped frame) gives another `intg`, because a warp that varies over the field does not commute with
the dose weights.
It would need a ruled formula for the dose weights of a warped frame, and a control whose field is not zero:
the constant-frame control passes either order. The field control now exists (`test_field_control` of the
movie's tester: three cosines seen through a strain that grows with time, with the dose-weighted frames known
in closed form) and fails when the order is swapped.

## 6. The boundary: what a device would take

For each batched kernel, its arrays (the batch index last), the bytes of one movie on each list as B / R / S20 /
S40 / C, how often a movie calls it, and what would carry it in mlx-fortran. Sizes are from Phase 0's table of
arrays; float32 is 4 bytes and complex 8. Read from `~/src/mlx-fortran/docs/reference/api_reference.md` and
`binding_contract.md`; nothing was built or run with MLX.

| Kernel (owner) | In | Out | Bytes a movie (GB) | Calls a movie | Carried by |
| --- | --- | --- | --- | --- | --- |
| `fft_crop_frames` (image) | a batch of native frames `(nx, ny, b)` real | scaled half spectra `(nxs/2+1, nys, b)` complex | in 1.37 / 20.4 / 3.63 / 1.81 / 0.30 a movie, a batch at most 4 GiB with its spectra; out 0.63 / 1.98 / 1.15 / 0.57 / 0.30 | 1 / 11 / 2 / 1 / 1 batches | `mlx_rfft` along the first dimension, `mlx_slice` for the kept columns, `mlx_fft` along the second, `mlx_slice`, a sign mask. No centred Fourier crop exists: slices build it |
| `shift_stack`, `dose_weight_stack` (image) | the spectra, a shift a frame; a weight a component and frame | the spectra, in place | the spectra | 1 each | elementwise: `cos`, `sin`, `cmplx`, a product (a complex `exp` is not documented) |
| `ifft_stack` (image) | the spectra | real frames `(nxs, nys, n)` | 0.63 / 1.98 / 1.15 / 0.57 / 0.30 | 1, and 1 more with dose weights on an accepted patch model | `mlx_irfft2` on dimensions 1 and 2 |
| `sum_spectra` (movie) | the spectra, a weight a frame | one micrograph spectrum | the spectra | 2 when the movie is shifted as a whole | a broadcast product and `sum` over the batch dimension |
| `warp_stack_and_sum` (image) | the real frames, a weight a frame, 36 polynomial coefficients | a micrograph `(nxs, nys)` | the frames; out 0.026 / 0.037 / 0.021 / 0.021 / 0.006 | 2 (`forctf`, `intg`) | a custom kernel (`mlx_custom_kernel`): bilinear reading at positions from an 18-term polynomial in space and time. `mlx_gather` could do it with four index arrays the size of the frames, which is the memory of the movie again |
| aligner: windows and rows (motion) | the real frames, the patches' corners | windows `(bx, by, rows)` real, their half spectra, band rows `(ncomp, n, patches)` complex | windows 0.65 / 2.06 / 1.22 / 0.61 / 0.30, the spectra as much, rows 0.15 / 0.44 / 0.26 / 0.13 / 0.09; a batch at most 4 GiB (R: two) | 1 a batch, twice (the two stages' bands) | `mlx_gather` or slices for the windows, `mlx_rfft2`, `mlx_take` with the band's component list |
| aligner: discrete round (motion) | rows, shifts, weights | shifted rows, references `(ncomp, patches)`, correlation maps `(mx, my, rows)`, a peak a row | maps 0.20 / 0.64 / 0.38 / 0.19 / 0.11 and their spectra | 10 to 15 rounds | elementwise phase ramps, a weighted `sum`, `mlx_scatter` of the band into the maps' spectra, `mlx_irfft2`, `maxloc` over each window; the parabola through the peak stays on the host in double |
| aligner: continuous round (motion) | rows, references, the weights the references were summed with, a trial shift a live row | cost, gradient and Hessian a live row (6 numbers) | rows and shifted rows | 94 to 231 rounds | one custom kernel or elementwise sums a row; the `lm_state` of every row stays on the host: MLX's linear algebra runs on the CPU only, and the 2 x 2 systems are the host's anyway |
| tiles (CTF) | the micrograph, the tiles' corners | amplitudes `(box, box, tiles)` real | 0.094 / 0.132 / 0.085 / 0.085 / 0.017, the half spectra as much | 1 batch | slices or `mlx_gather`, elementwise normalisation, `mlx_rfft2`, `abs` |
| patches' rows (CTF) | the tiles, a weight a tile and patch | rows `(pixels of the mask, patches + 1)` real | 0.0045 / 0.0062 / 0.0036 / 0.0036 / 0.0014 | 1 | a weighted sum over the tiles (a broadcast product and `sum`, not a matrix product), `mlx_cumsum` for the background's box mean, `mlx_take` with the mask's pixel list |
| `ctf_grid_costs` (CTF) | a 1D spectrum, 200 defoci, the phases | a cost a candidate | under 1 MB | 1 | elementwise and `sum` |
| `ctf_abs_costs` (CTF) | row 0, the mask's frequencies and angles, up to 618 vectors of 3 or 4 | a cost a vector | `618 x 53,596` values of the model, 0.13 GB as float32, never held on the host | 5 rounds | elementwise and `sum` over blocks of 128 pixels, the blocks added on the host in double; or a custom kernel |
| `ctf_fit_sums` and `ctf_fit_terms` (CTF) | the rows, a trial point a live fit (2 to 4 numbers) | cost, gradient and curvature a live fit | under 0.1 GB of model values a round | up to 62 rounds for the bins, as many for the patches | as the row above, with the derivatives' sums; the `lm_state` of every fit on the host |

What a device would hold between calls: the scaled frames or their half spectra (0.63 / 1.98 / 1.15 / 0.57 /
0.30 GB), one batch of the reduction or one batch of the patch search (at most 4 GiB each, by the same bound),
two micrographs, and for the CTF fit the tiles and the rows. Never a native movie: its frames go to the device
a batch at a time and only their scaled spectra stay.

What mlx-fortran lacks or forbids for it, and what follows:

- **No float64 on the GPU.** The host's rule is float32 rows with partial sums combined in double and every
  decision in double. A device can return sums over blocks in float32 for the host to add in double, as the
  kernels' block sums already do; the continuous CTF cost, whose model the host evaluates in double, needs a
  precision validation of its own before it is trusted in float32 (`precision_validation_policy.md`).
- **Linear algebra on the CPU only.** No loss: the solves are 2 x 2 to 4 x 4 a row and belong to the host's
  `lm_state`. It fixes the shape of a port: the device evaluates a round's terms for all live rows, the host
  advances the states. A movie's patch search is 94 to 231 such round trips, a micrograph's fit about 110.
- **No interpolation primitive.** The warp is a custom kernel.
- **One submitting thread.** Device calls come from the program's initial thread; the host loops that remain
  around a call (the states, the peaks) may use the team, the calls may not.
- **Unchecked indices** in gathers: the window corners and the mask's pixel list are the host's and are
  validated once (`mlx_check_indices`).
- **Real transforms packed in pairs on Metal** can let a strong image reach a weak neighbour; `mlx_irfft2` over
  two dimensions is protected, forward transforms are not. The frames of a movie are of one strength; the
  correlation maps and the tiles should be checked.
- The draws stay the host's (`rnd_keyed`): a row's start shift and a bin's trials are arrays handed to the
  device, so MLX's own keyed generator, which differs between devices, is not needed.
- The readers already carry optional device columns (calls, transfers, waits); the rounds counted in the
  record are the number of device calls a port would make.

## 7. Left open for the maintainer

Reported, not gated:

- **The micrographs.** `keep/read/<list>/<base|final>/` holds, for two movies a list, `intg`, `forctf`, the
  thumbnail and the CTF diagnostic of the base and of the final tree, with an `INDEX.md` in each folder and one
  above them. `forctf` is from a run of `prg=motion_correct`; on the base its second movie's model and `intg`
  differ from the preprocess run's (finding 11), on the final tree they are the same bytes.
- **`simulated_workflow suite=6vxx`**, once on the final Release build, 22 minutes: exit 0, 49 checks passed
  and none failed; 679 particles extracted, the map against the truth at FSC 0.143: 4.23 A (the test's bound is
  6 A), docking correlation 0.995, whole-volume correlation 0.912
  (`keep/runs/p5_units/final_simulated_workflow_6vxx.log`). It is a robustness profile: one run shows that
  nothing broke, not that anything improved, and the base was not run beside it.

For a decision:

- **Fits on the bound of 62 rounds**, one or two of a micrograph's six bins. The bound and the stops are the
  frozen ones; whether a bin that will not win should stop earlier, or the stops be looser than L-BFGS-B's
  were, would make the patches' step faster and change results.
- **The last column of a tile's spectrum** holds the component at `h = box/2` where `h = box/2 - 1` belongs,
  as in the base; outside the resolution mask, it reaches the last bit of the ice fraction. Kept for the bytes.
- **`image%shift2Dserial` and `shift_stack`** hold the same loop twice (`shift2Dserial_into` a third time); one
  loop for all would move the image method's bits by rounding in every program that shifts.
- **`moment_2d` of `simple_stat`** (27 callers, outside the table) sums by an OpenMP reduction and gives the
  repair its thresholds: the one sum on the path whose grouping still follows the team. Ten movies at two
  thread counts did not show it.
- **The extractor's own repair** (`cure_outlier_coords`) still draws from the stream inside a parallel loop;
  extraction is outside the plan.
- **A Debug build's evolution changed** (finding 9): any Debug run of a program that uses `'de'`.

Not diagnosed:

- **The global discrete search on S40** is 0.07 s slower than the base's over five movies (0.046 s a movie
  against 0.033) since Phase 3, whose entry did not list it.
- **Outlier curation on S20** is 0.04 s slower over five movies since Phase 4, on the movies after the first.
- **The curvature oracle's blind spot** (section 4).

Outside the run, before the merge:

- **The x86 block** (section 8) and **a build with MLX**.
- **Skills** name what moved (`simple-main-motion`, `simple-main-image`, `simple-main-ctf`, `simple-main-opt`,
  `simple-main-pftc`): the sentences are listed in `keep/reports/phase2_skill_sentences.txt`,
  `phase3_skill_sentences.txt` and `phase4_skill_sentences.txt`; the run does not edit skills (R11).
  `scripts/house_ledger.txt` still counts the five retired files; the gate only notes that counts fell.
- The plans of the earlier `'lm'` work name `ctf_estimate_cost4Dcont` and `ftexp_shsrch`; they are another
  work's record and were not edited.

## 8. The x86 block, for the read

The gallery has to be copied to the machine first: `/Users/hael/data2/preproc_mlx_project` with
`relion30_tutorial/Movies` (TIFF movies and `gain.mrc`), `RYPER` (`movies/`, `gain/`), `SLC` (`movies/`, `gain/`)
and `cistem_tut/Movies`. A list is the first five movies of a folder in bytewise name order, as absolute paths in
`movies.txt`; `$G` is the gallery. Build the base (`3585a5bc1`) and the final tree without MLX, and for each tree
and list, in a fresh directory, with that build first on `PATH` and in `SIMPLE_PATH`:

```bash
export SIMPLE_QSYS=local SIMPLE_SEED=1 LC_ALL=C
simple_exec prg=new_project projname=gallery dir=.
simple_exec prg=import_movies projfile=gallery.simple filetab="$PWD/movies.txt" $IMPORT
preprocess_bench.py quiet --wait 1800 --report quiet.txt -- \
    simple_exec prg=preprocess projfile=1_import_movies/gallery.simple $KEYS nparts=1 nthr=$CORES
```

| List | `$IMPORT` | `$KEYS` |
| --- | --- | --- |
| B | `smpd=0.885 kv=200 cs=1.4 fraca=0.1` | `gainref=$G/relion30_tutorial/Movies/gain.mrc total_dose=30.648 smpd_downscale=1.3` |
| R | `smpd=0.405 kv=200 cs=2.7 fraca=0.1` | `gainref=$G/RYPER/gain/gainref_05_23_2022_flipy.mrc flipgain=no total_dose=40.5 smpd_downscale=1.3` |
| S20 | `smpd=0.732 kv=300 cs=2.7 fraca=0.1` | `gainref=$G/SLC/gain/20231208_160118_EER_GainReference.gain eer_fraction=20 smpd_downscale=1.3` |
| S40 | `smpd=0.732 kv=300 cs=2.7 fraca=0.1` | `gainref=$G/SLC/gain/20231208_160118_EER_GainReference.gain eer_fraction=40 smpd_downscale=1.3` |
| C | `smpd=1.5 kv=300 cs=0.0 fraca=0.1` | `total_dose=100` |

Run base, final, final, base on each list at all cores, and the final tree once more at `nthr=1` on the first two
movies. Then, with the final tree's scripts:

```bash
preprocess_bench.py base1/2_preprocess/BENCH final1/2_preprocess/BENCH final2/2_preprocess/BENCH base2/2_preprocess/BENCH > lists.csv
preprocess_compare.py --thread-identity final_t1/2_preprocess final_two_movies/2_preprocess > threads.csv
preprocess_compare.py base_two_movies/2_preprocess final_two_movies/2_preprocess > differences.csv
```

The rows to read: `worker_s`, `motion_s`, `patch_search_s`, `crop_s`, `combined_sums_s` and `ctf_s` of the final
tree against the base's two runs and their difference; the counts, which have to be equal in the final tree's two
runs (`ctf_de_rounds` 5 a movie, `ctf_continuous_fits_on_the_bound`, the `patch_*_on_the_bound` columns); the
status of `--thread-identity`, which has to be 0; and in `differences.csv` the mean defocus, the two components of
the astigmatism and `drift_px`, against the floors of the bench guide. The frozen baselines of this run
(`keep/frozen/baseline_<list>.json`) are for these movies on any machine and can be given to `--within` with a
base run at seed 1 and one thread.

## 9. A commit message

```
Preprocess in fixed-shape batches searched in lockstep

Motion correction and the CTF fit of prg=preprocess work on arrays: a
movie is one stack reduced in batches, its patches and frames are aligned
together in rounds, a micrograph's tiles and patch spectra are arrays, and
the fit's evolutions and continuous fits run in lockstep. Draws are keyed
by the movie, so a list gives the same bytes at any thread count, and
motion_correct and preprocess give the same model.

motion_align_batch replaces motion_align_hybrid, ft_expanded and
ftexp_shsrch; movie_stack owns a movie; opt_de can be resumed; the CTF
cost module holds kernels on rows. The continuous stages are
Levenberg-Marquardt solves of simple_lm_solver. No key, no MLX.

Judged against 3585a5bc1 on five gallery lists: results inside the
base's six-seed spread, truth fixtures recovered as the base recovers
them, worker seconds at 30 threads 40 to 63 % of the base's.

Review-before-push: the continuous stages changed method (L-BFGS-B to
lockstep Levenberg-Marquardt, bounds of 24 and 62 rounds) and the CTF
evolution scores trials in blocks of 103: result-changing, judged by the
quality rule only on this machine. Read preprocess_batched_report.md,
sections 5, 7 and 10, and run its x86 block before pushing.
```

## 10. The review after the run (2026-12-29)

The session that planned the run read the diff against the snapshot. Three things were changed in the tree before
the hand-over:

- **The sampling of the whole frames' alignment.** `movie_stack%align` gave the aligner `smpd / scale_movies`. The
  base's aligner read the sampling of the Fourier-cropped frames, `smpd * nx / nx_scaled`, which differs where the
  scaled size was rounded to an even number (by 0.03 % on list B). The aligner has the frames' sampling again, the
  policy's limitation says which step uses which, and `movie stack` of `unit_motion` holds it
  (`test_whole_frame_sampling`, three assertions; with the old argument two of the suite's 880 fail). The gallery
  of section 5 was judged before this change. After it, the two movies of list B at seed 1 pass the quality rule
  against the frozen baseline (status 0, 40 fields); against this run's final tree the drift moves by 5e-5 pixels
  and the mean defocus by 1e-5 um.
- **Odd frame sizes.** The stack's transforms take even sizes and stopped on others in the reduction, after the
  frames had been read and repaired. Nothing was lost: the base refuses such a movie too (`import_movies` and
  `motion_correct` stop in `shift_phorig`, seen with a movie of 767 x 768 pixels on the base build).
  `movie_stack%new` now stops before the frames are read and names the movie and its size; the policy and the
  algorithm page state the limit. No test runs the stop.
- **A file left behind.** `motion patches` left `test_planted_field_shifts.pdf` where ghostscript is installed;
  the test deletes it now.

Built and run after these changes, all without MLX: the Release build with gfortran 16.2 (static gate, fast gate 15
of 15, `unit_motion` 880 assertions) and the Debug one (fast gate 15 of 15); a build from scratch with Pixi's
gfortran 15.3 (no warnings, fast gate 15 of 15); and the change carried onto master's head `5e0e8d6dd`, 16 commits
after the base, where three notes were
merged and nothing else overlapped (Pixi's gfortran 15.3, no warnings, static gate, fast gate 15 of 15,
`unit_motion` 880). The Fortran indexes of the hand-over are generated on that tree, so their diff also holds what
master's own commits had left stale. Still open: the x86 block, a build with MLX and the ledger's counts, as in
section 7.

The skills were edited after that, at the maintainer's word, as a second patch on the first: the sentences of
section 7's lists in `simple-main-motion`, `simple-main-ctf`, `simple-main-opt` and `simple-main-image` with its
reference `fourier-and-memos.md` (five files), each read against the source of the change on master's head. No
skill names a retired module any more; the static gate passes on the result. `simple-main-pftc` needed no edit:
the two lines listed for it name notes on the polar shift search. The skills' times of `unit_motion` and
`unit_image` are restated as about 2 s each (one run each on the M5; 0.4 s and 0.9 s on the base build).

## 11. The first build on Linux (2026-12-29)

Origin's head `b4e9eb4c5` with the three patches was built on x86 (Ubuntu 26.04, gfortran 15.2, Release, tests on,
no MLX). The static gate passed; three assertions of the fast gate failed, and a fourth fault showed with the
heap's memory scribbled. What was changed, as a fourth patch:

- **Frame weights that followed the team.** `normalize_sigm_1d` of `simple_stat` ran its array statement in a
  `parallel workshare`. With `-O3 -march=native` on glibc, gfortran takes `exp` from the vector library in the
  loop's body and from the scalar library in its remainder, and the two differ in the last bits: a frame's weight
  followed the team's split of the frames, and the shifts with it (`movie stack`, "and so are its shifts", at
  teams of 3 and 4). The base's aligner called the same routine. The statement runs on one thread now; by a search
  `corrs2weights` is its only caller and the aligner the only production caller of that. `statistics` of
  `unit_numerics` holds it (`test_corrs2weights_any_team`): it fails on x86 without the change and passes on the M5
  either way.
- **Rows of a short last batch read without a value.** `align_continuous` set `live` for the batch's patches only
  and asked `any(live)` and `count(live)` of the whole array, so the counts of rounds and trials of a movie's last
  batch could follow what the memory held. `live` is false from the start now. The fast gate does not see this;
  with the heap scribbled (`MALLOC_PERTURB_` on glibc, `MallocScribble` on macOS) "a movie in several batches has
  the shifts, correlations and counts of the movie in one" failed on both machines before the change and passes
  after it.
- **A test that asked more than the fit promises.** `CTF fit` asserted that no continuous fit of the planted
  micrograph ends on its 62 rounds. The fit of one of the six bins, away from the answer, took 44 rounds on the M5
  and all 62 on x86; section 7 has such fits, one or two of a micrograph's six bins. The assertion counts the
  patches' fits now, which start at the micrograph's fit and took 14 to 37 rounds on both machines. No test counts
  the bins' any more.

With these the tree passes on x86: static gate, fast gate 15 of 15, `unit_motion` 880 with the heap scribbled and
at 16 threads. On the M5 with Pixi's gfortran 15.3: no warnings, static gate, fast gate 15 of 15, `unit_motion` 880
plain, scribbled and at all threads, `unit_image` 1067 scribbled, `unit_numerics` 3828. The maintainer built the
first patch with MLX on the M5 and ran the fast gate (his word, 2026-12-29). The gallery's comparison on x86
(section 8) is not run.
