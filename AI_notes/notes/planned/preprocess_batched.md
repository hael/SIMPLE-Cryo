# Preprocessing in batches: motion correction and CTF estimation a GPU can take

Status, 2026-12-29: launched at the maintainer's word as the unattended run `preprocess_batched` on the M5, from
a snapshot of master at `60af01f40` that holds this plan; planned 2026-12-28. Reviewed 2026-12-28 and again
2026-12-29, and revised after each: sections 9 and 10 are the record of the findings and of what each changed.
Decisions 1 to 11 are ruled by the maintainer, the seed rule of decision 7 on 2026-12-29 after the second
review. The numbers of decision 12 were set here before the launch.
Base: the run's HEAD at its launch, recorded in Progress and frozen from then on; written against `1d87fd0f2`.
Nothing is pinned before the launch, which departs from the plan guide by the maintainer's standing word.
Supersedes: none; follows the stopped experiment of [preprocess_on_card.md](preprocess_on_card.md). Depends on:
nothing unvalidated.

## 1. Why

The Metal prototype of standalone preprocessing lost to the all-core CPU route on every list (M2 Ultra, five
movies a list, seconds; these and the counts below are the measurements of `preprocess_on_card.md`, none of them
repeated for this plan):

| List | CPU | Metal |
| --- | --- | --- |
| B, 3710 x 3838 x 24 | 23.88 | 54.77 |
| R, 11520 x 8184 x 54 | 95.13 | 282.29 |
| S20, 4096 x 4096, 54 fractions | 39.67 | 57.86 |
| S40, 27 fractions | 20.85 | 35.23 |
| C, 1240 x 1200 x 50 | 10.11 | 11.04 |

The arithmetic was not the obstacle: the same transform and crop, alone on the card, took 9.4 ms a frame on B
where the production route took 90.9 ms. A list waited for the card 6,753 to 38,020 times in motion correction and
14,287 to 17,869 times in the CTF fit, and the worker held 1.07 to 1.76 host cores busy where the CPU route held
12.85 to 16.96. The prototype followed the host's control flow, and the host's control flow is this (read at
`1d87fd0f2`):

- A movie is an array of `image` objects in module variables of `simple_motion_correct`.
- `motion_patched%det_shifts` makes one `motion_align_hybrid` a patch (121 on S, 204 on R). Each builds three
  `ft_expanded` a frame and runs one L-BFGS-B a frame and outer iteration, with as many evaluations as its line
  searches ask for: 384,987 on the first R movie.
- The start shifts (`ran3` in `align_dcorr`) are drawn by every patch's aligner inside the patch search's parallel
  region, and the outlier repair's values (`gasdev` in `cure_outliers`) inside another. `ran3` is the intrinsic
  generator, of which gfortran keeps a state a thread: which patch, frame or pixel gets which draw follows the
  schedule, and no race is needed for that. Several sums are OpenMP reductions, whose grouping follows the team:
  the CTF costs, the correlation of `ft_expanded`, the patches' average correlation, the summed tile spectra. A
  result therefore depends on the thread count and on the order of a sum: on S20 another summation order moved
  one raw patch shift by 6.991 px, and the earlier CPU controls failed their own repeat on B, C and S20.
- The patched sums warp every frame twice, and with dose weighting every frame is transformed, weighted and
  transformed back between the two.
- In the CTF fit `gen_tiles` makes an `image` a tile. `srch` refines the best candidate of each of six defocus
  bins in turn: six differential evolutions of 103 members and up to 400 trials, one score at a time, each score
  a parallel region of its own, and six continuous solves. `fit_patches` then runs one L-BFGS-B a patch.

## 2. Contract

1. One route. The batched code replaces the code it re-implements in the phase that passes its gates; the replaced
   code goes in that phase with the tests that exist only for it. Nothing is behind a key (decision 6).
2. The layers stay: `ui -> exec -> commander -> strategy -> motion_correct_iter / ctf_estimate_iter`. The two
   iterators keep their public interfaces. No production commander, strategy, stream stage or project routine is
   edited; the suite tables of the test commanders are the one exception, named in the file table. No new key,
   environment variable, CMake target or CTest entry.
3. The files stay: the `.mmodel` layout and its version, the STAR export, `intg`, `forctf`, the thumbnail, the
   `ctfdoc`, the project rows' keys. `forctf` and `intg` keep their definitions: `forctf` is the sum of the warped
   frames before a dose weight touches them, `intg` the sum of the frames dose-weighted and then warped
   (decision 8). A `BENCH` record may gain rows; `scripts/tools/preprocess_bench.py` reads them in the same change.
4. No MLX: no `use mlxf`, no device folder, no test of `USE_MLX`, no change to mlx-fortran (the permission of
   decision 3 is not used). A build without MLX preprocesses as before.
5. What "a GPU can take" means here, each with its check:
   1. *Batches.* A movie's scaled frames, its patch x frame set, a micrograph's tiles and its patch spectra are
      each one contiguous array, the batch index last. The native frames are not: they are reduced to the scaled
      frames a fixed number of frames at a time (rule 5.2), so that a device never has to hold a native movie
      (R's is 20 GB as float32). Check: no `type(image)` inside a search or a sum, and no
      optimiser called once a row of a batch (`rg`, counted in each phase's exit). The evolution on a micrograph's
      spectrum has one row of data: its batch is a block of trials (decision 11).
   2. *Fixed shape.* A batch's size is known before the first round and does not change: a row that is done keeps
      its place and takes no further trial. A batch is bounded in bytes: Phase 0 computes each list's arrays and
      fixes the rows of a batch. A batch of the patch search holds whole patches, every frame of each; a last
      batch is filled with rows that are done from the start; and no result depends on how a movie is cut into
      batches, which two sizes of batch show. A bound on a batch is no bound on live memory: Phase 0 records the
      lifetimes of the arrays, the peak of live host bytes and the bytes a device would hold, apart.
   3. *Lockstep.* A round does the same operation on every live row, and every loop has a constant bound: the
      rounds of a solve and, for motion, the outer iterations that rebuild the references (decision 4). Check:
      `BENCH` holds the outer iterations, the rounds, the executed trials and the rows that ended on a bound of
      each search; all are equal in two runs and at two thread counts, and the trials are at most rows times the
      bounds.
   4. *The same bytes at any thread count.* No draw in thread order, no sum whose grouping follows the team.
      Check: section 6's thread rule.
   5. *Float32 in bulk, double where a decision is made* (`precision_validation_policy.md`, section 1): rows are
      float32, their partial sums are combined in double, fits and accept tests are host double.
   6. *Transforms are counted.* The full-frame transforms of a movie are a stated function of its frame count,
      written to `BENCH`.
   7. *Host terms at the boundary.* A batched kernel is a procedure on arrays, with no object of another domain in
      its interface, so that a port can stand in front of it later.
   8. *No movie at module level.* One object holds one movie and has `new` and `kill`.

## 3. Decisions and rulings

1. (2026-12-28, Hans) The refactoring starts now, without a prototype step, in a worktree. The GPU attempt
   follows once the patched motion correction and the patched CTF estimation are both accepted in this form. A
   search that was restored (section 7) is not accepted in this form.
2. (2026-12-28, Hans) SIMPLE's architectural boundaries hold.
3. (2026-12-28, Hans) mlx-fortran may be changed where the work needs it. This run does not use that permission:
   it has no device code, and contract 4 holds for all of it. What the GPU attempt will need is listed by Phase 5.
4. (2026-12-28, Hans: "the other thing to consider is the lm optimizer") A continuous stage is built first as
   Levenberg-Marquardt solves in lockstep, as the continuous view solves are (`pftc_view_lane`): a row holds an
   `lm_state` of the library's one engine (`simple_lm_solver`), the batch evaluates the trial points of all live
   rows at once and supplies each row its cost, gradient and curvature, and a row that is done takes no further
   trial. The curvature that `ftexp_shsrch` and the CTF's continuous cost form for their `'lm'` solver is the
   start. No second engine is written.
   Motion has two levels, as `align_corr` has. An outer iteration rebuilds a patch's shifted frames and its
   references, each without the frame it is for, solves the frames, updates the correlations and the weights,
   and judges the patch. A frame that is done is done for that reference only: its solve starts anew when the
   reference has changed. So there is a mask a patch for the outer loop and a mask a patch and frame for the
   rounds; a patch's best shifts and weights are kept together; the outer loop keeps the base's test and bounds
   (`MINITS_CORR`, `MAXITS_CORR`), and the rounds get a bound of their own.
   That bound: an L-BFGS-B evaluation is not an LM round, so the base's counts say only where to start. Phase 0
   reads the evaluations and iterations of every solve from an instrumented copy of the base; the bound is set
   on the phase's truth fixtures, frozen before a list is judged, and the rows that end on it are counted on
   every list.
   The stage stays if it passes section 6. For motion, if it fails it is rebuilt once as a lattice of sub-pixel
   offsets around the discrete peak, scored for all rows at once, with a quadratic fit, under the same rule; if
   both fail, the search is restored as section 7 says. For the CTF there is no second form: two defoci, an angle
   and a phase are not two offsets, and no lattice for them is specified here; if the lockstep solves fail
   there, the continuous solver is restored. The engine and the constant bounds are a change of method for these
   stages, judged as result-changing. The earlier verdict on `'lm'` (18 to 50 % slower on noisy movies and 43 to
   56 % on the CTF fit, in pairs, `lm_optimizer_report.md`) was for one solve at a time against L-BFGS-B's stop;
   it does not judge solves in lockstep.
5. (2026-12-29, Hans: stands as proposed) The arrays are Fortran arrays in the layout and the precision a device
   takes without conversion, not MLX arrays on the CPU. Three reasons, read in the sources, not timed: host code
   may not import
   `mlxf` (`simple_check.py mlx_seam`) and a build without MLX must preprocess; MLX's CPU device runs on one
   thread (`mlx/backend/cpu/fft.cpp` calls PocketFFT with its default of one thread, and a stream has one thread),
   where the host route used 13 to 17 cores; and those threads are MLX's own, which a change to mlx-fortran does
   not add. One record is measured: mlx-fortran's transform-heavy reconstruction graph took 1.99 to 8.52 s on
   MLX's CPU device "with one core busy" and 0.084 to 0.332 s on the GPU
   (`mlx-fortran/docs/algorithms/09_pcg_reconstruction.md`); neither was timed against FFTW on all cores. What
   makes the later swap short is rule 5, above all 5.7: a kernel on arrays in the device's layout, behind which
   a port puts the device's transcription, as for the polar matcher and the view solves.
6. (2026-12-28, Hans: "no key, agreed") No key: the base build is the comparison. The motion policy's rule on
   opt-in is for optional scientific behaviour; this is a replacement judged against the base's own spread. Since
   the x86 block is outside the run (decision 9), the result reaches master only after that block has been read:
   until the merge master preprocesses as today, and that is the way out. After the merge there is none.
7. (2026-12-29, Hans: keyed draws; and, after the second review, on the seed: "Seed if given") The random
   start shifts and the outlier repair's values become keyed draws (`rnd_keyed`). Today every frame of the global
   alignment and of every patch starts at its shift plus a uniform draw within half a scaled pixel
   (`SMALLSHIFT`); neither the code nor its history gives a reason. A key names the movie (a hash of its file
   name without the folder, which no scheduling changes), the family of the draw (two new ones), the pass (the
   global alignment, the first grid, the retry), the patch, the frame, the axis or the pixel, and the draw's
   ordinal, which the repair's rejection loop advances for its own pixel only. Two movies of one geometry then
   differ in their draws, and a movie has its draws whatever the worker, the order or the thread count. Phase 1
   fixes which field of `rnd_key` holds what, in `simple_rnd`'s table of families.
   The key's seed is the run's when the run has one (`has_global_seed`) and a constant when it has none. As
   first written the key read `rnd_run_seed`, which stops a program in which no project owner has set a seed
   (`ensure_run_seed`), and no owner of preprocessing does; the gallery's runs set `SIMPLE_SEED` and would not
   have shown it. The owners are the strategies of `preprocess`, `motion_correct` and `ctf_estimate` and the
   time-series commanders of SINGLE, all outside this plan (contract 2). With this rule none of them changes: a
   seed that is given reaches the parts as today (the export line of the job scripts, the seed of a lane's
   job), a run without one corrects a movie the same way every time, and a seed still samples the method's
   sensitivity. Not taken: the owners' call in each of them, which keeps a run without a seed different each
   time and edits four files outside the table; a key without any seed, after which no seed can sample the
   method; dropping the draws, a change of method that nothing here measures. The evolution's draws
   (decision 11) take the same key.
8. (2026-12-28, Hans: "not necessary if there is argument against") The sums keep their order, and a one-pass
   sum is not in this run. Today the frames are warped into `forctf`, then the unwarped frames are dose-weighted
   and warped again into `intg`. Warping once and weighting the warped frame is another `intg`, since a warp that
   varies over the field does not commute with the dose weights, and the policy's closed-form control, a constant
   frame, passes either order. Phase 0 reports the sums' share of the motion time; a one-pass sum would need a
   ruled formula and a control with a field that is not zero.
9. (2026-12-28, Hans: "dell2 is busy, we will do it here on the M5") The run is on the M5: 30 cores of two
   kinds, 96 GB, the gallery in place. Its trees are built without MLX, since it writes host code only. The
   machine is shared with the maintainer's work and other jobs: a timed block waits for a quiet machine and says
   so when it did not get one. An x86 block (the stream's nodes) and a build with MLX follow at the read.
10. (2026-12-28, Hans: "yes") Measurement is light, but a timing has a floor: one seed a list and phase, the base
    four times a list in Phase 0, two pairs in a time block, the closing block once. A number judges only its own
    block on one machine state. No optional item is started after 60 hours from the launch.
11. (2026-12-28, Hans: "not locked in stone, if you have argument for changing it: change it"; restated after the
    second review) The differential evolution of the micrograph's fit. `srch` refines the best candidate of each
    of six defocus bins in turn (`NBINS`), and each `refine` runs an evolution of 103 members and up to 400
    trials, one score at a time, then a continuous solve: at most 618 member scores and 2,400 trial scores a
    micrograph, each a parallel region of its own over one small array, and six continuous solves. The bins
    share the spectrum and, besides, only the random stream, which they consume in turn. The argument for a
    change: once the patches are fitted in lockstep these are the longest chain left in the fit, the pattern
    that made the prototype wait 14,287 to 17,869 times a list. Two steps, judged apart.
    - *The six bins in lockstep.* `opt_de` gets a form that can be resumed, as `lm_state` is: it hands out its
      members or its next trial and takes back the costs. `minimize` is the loop over that form and, with the
      stream's draws, gives today's trials bit for bit, which the tester records; so its other client keeps its
      bytes. The fit holds six such states and scores the trials of the live bins together; each bin keeps its
      bounds, its population and its stop. A bin's draws are keyed (decision 7's key, with the bin and the
      draw's ordinal), so that six bins in lockstep draw what six in turn would. Acceptance and ties stay: a
      trial replaces its member when it is no worse, the best moves when the trial is no worse, and of equal
      fits the first bin's stands. The sequence within a bin does not change, its draws do. The chain falls from
      2,400 dependent scores to 400 steps of six.
    - *Trials in blocks*, only on top of the first. A bin builds a block of trials from its population as it
      stands; they are scored together and applied in their order; the budget stays 400 trials a bin and the
      tolerance is tested after each block. Trials then come from a population one block old, which is a change
      of method. The block's size is set on the truth fixture and frozen before the lists are judged.
    A step that fails its rule is undone alone: without the second the bins keep blocks of one, without the
    first they run in turn as today, and Phase 4 stands on its other batches.
12. (2026-12-29, set after the second review; the maintainer's to change before the launch) The fixed numbers of
    section 6, set before the launch and not from the gallery. A floor is what two correct implementations may
    differ by; above a cap a tolerance taken from the spread tells little.

    | Field | Floor | Cap | From |
    | --- | --- | --- | --- |
    | shifts: local, exported, total, global drift, raw patch (scaled pixels) | 0.05 | 0.2 | a shift error of RMS `s` leaves `exp(-2 pi^2 s^2 k^2)` of the amplitude: 1.2 % and 18 % lost at Nyquist |
    | defoci, the two components of their difference, the patch polynomial's defoci (microns) | 0.001 | 0.02 | a phase error `pi lambda k^2 dz` of 0.07 and 1.4 rad at 3 Å and 300 kV |
    | phase (radians) | 0.05 | 0.5 | an amplitude factor `cos` of the error: 0.1 % and 12 % lost at every frequency |
    | frame weights (over their mean) | 0.05 | 0.5 | weights of relative error `e` leave `1 / sqrt(1 + e^2)` of the signal-to-noise ratio: 0.1 % and 11 % lost |
    | `intg` (RMS difference over the base micrograph's standard deviation) | 0.13 | 0.5 | what shifts at their floor do to white noise, `2 pi s sqrt(1/6)`; shifts of the wrong sign give 1.4; one frame of 54 lost gives 0.14, which this field does not show and the closed-form controls of Phase 3 do |
    | `ctfres` (Fourier shells of the spectrum's box, `box * smpd / ctfres`) | 1 | 3 | the estimate moves in shells; the cap is a judgement |
    | `ctfcc`, the ice fraction | 0.01 | 0.1 | scores between 0 and 1; a judgement, not derived |

    A quiet machine, for a timed run: over the 60 s before it, the CPU time of all processes outside the
    benchmark's own process tree is at most 1.5 cores (5 % of the M5's 30); during it the same measure, sampled
    every 5 s, has a mean of at most 1.5 cores, and the swap-outs do not grow. The memory pressure and the load
    average are recorded and judge nothing: an all-core run raises the load by itself, and it outlasts the run.
    A block waits at most 30 minutes for a quiet start in its phase and at most 6 hours at the close.

Defaults taken without a question: the names of the new types; the wording of new `BENCH` rows; the size of a
sum's block; the fixtures of the new tester cases.

## 4. Not in this plan

- MLX, ports, factories and device code; mlx-fortran; the GPU attempt itself; a build with MLX and the x86
  block.
- Production commanders, strategies, the stream pipeline, project I/O, the picker, extraction.
- Reading and decoding movies (TIFF, EER), gain handling and gain analysis, the dose-series manifest, the layout
  and version of the motion model's file, `motion_align_nano` and the time series tracker.
- A one-pass sum (decision 8).
- The method's choices: the number and size of patches (`calc_npatches`), the 18-term polynomial and its
  acceptance threshold, frame weights, the dose-weighting formula, the CTF model, tile and box sizes, every
  default of a key.
- Skills, `AGENTS.md`, `scripts/house/`, `scripts/house_ledger.txt`: proposals go into the report.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | none in the code; the readers gain three modes | builds, fast gate, the base's profiles, floors, baselines and tolerances; the thread rule shown to fail on the base; the plants of section 6 |
| 1 | result-changing, small | thread rule; quality rule; a forced team against serial, bit for bit, the plant being the team's grouping |
| 2a | identical where the arithmetic is untouched, else rounding | against Phase 1 on the scientific block: the same bytes, or the first array that differs found, its difference shown to be rounding, and the quality rule; two sizes of batch give the same bytes |
| 2b | result-changing | truth rule; quality rule; thread rule; time rule; `unit_motion`, `unit_numerics`, `unit_image` |
| 3 | identical where the arithmetic is untouched, else rounding | bytes against the phase's start, or the quality rule with the rounding named; the field control; time rule |
| 4a | identical where the arithmetic is untouched, else rounding | against the phase's start, as 2a |
| 4b | result-changing | truth rule; quality rule; thread rule; time rule; `unit_image suite=ctf` |
| 4c | result-changing in the draws, then in the blocks | each step against the one before: quality and time rules; `minimize` on a recorded cost; `test=stream_preproc` |
| 5 | none | everything above on the final tree; the closing block |

## 6. Acceptance

The lists are the first five movies in bytewise name order of B, R, S (as S20 and S40) and C, with the keys of
`preprocess_on_card.md`, "Gallery and reproducible runs", and `nparts=1`. Two blocks are cut from them and named
at every exit: the *scientific block*, the first two movies of each list, on which the spread is measured and
every comparison of results is judged; and the *timing block*, all five. Comparisons are read with
`scripts/tools/preprocess_compare.py`, timings with `preprocess_bench.py`.

- **The readers' modes (Phase 0).** Today `preprocess_compare.py` refuses a run that did not use one thread
  before it reads `--identity`, and its exit status says only whether the patch decisions agree. Phase 0 adds
  three modes, each with cases in `scripts/tests/test_preprocess_bench.py` that fail on a planted fault.
  `--thread-identity` takes two runs of one tree and one seed at different thread counts and exits non-zero
  unless the identity products are the same bytes. `--within <file>` holds a candidate against the base and the
  frozen baseline of each movie and exits non-zero on the first field outside its tolerance, on a patch decision
  the baseline does not hold, and on a movie or a field the baseline lacks. `preprocess_bench.py quiet` measures
  the machine around a timed run (decision 12). The plants: a change in a field whose spread is zero; a movie
  without a baseline; an error that both thread counts share (a wrong global drift under an unchanged local
  field; two frame weights exchanged), which `--thread-identity` passes and `--within` refuses; competing work,
  which `quiet` refuses. The thread, quality and time rules are these exit statuses, not a reading of a table.
- **The instrumented base (Phase 0).** The base's records cannot give what the bounds need: one timer covers the
  evolutions and the continuous solves of all six bins, `BENCH` counts the evolution's scores but not its
  seconds, the continuous evaluations of the micrograph and of the patches are one number, and an outer
  iteration of the alignment is not a round of its solves. A copy of the base tree outside the repository, under
  the run's scratch, gets timers and counters and is built beside the base: the seconds of the evolutions and of
  the continuous solves apart; for every solve its iterations, its evaluations and the reason it ended; the
  outer iterations of every alignment; of each, the median, the 95th and 99th percentile and the largest. Its
  one-thread products on the first movie of each list are the base's bytes, where the repeat says they can be.
  It times nothing that a rule compares, and no line of it enters the diff.
- **Repeat (Phase 0).** The base twice at one thread and seed 1 on the first movie of each list. The identity
  products are the model, the STAR file, the CTF text, `intg`, the CTF diagnostic and the thumbnail. A product
  that differs between the two runs is not a product of the thread rule until Phase 1 has found why; the two
  JPEGs are the candidates. If the model, the CTF text or `intg` differ, that is Phase 1's first item.
- **Spread and baseline (measured in Phase 0, frozen there).** The base at one thread with seeds 1, 2 and 3 on
  the scientific block. A movie's baseline is, for each field, the largest difference between two of its seeds,
  with the patch decisions the movie showed and its poorest `ctfres`. The fields: the global drift; the local,
  exported and total shifts (largest and RMS); `raw_patch_px`; the frame weights; `intg` (the RMS difference,
  the largest reported); the mean defocus and the two components of the astigmatism (the difference of the
  defoci times the cosine and the sine of twice the angle, so that an angle at no astigmatism weighs nothing);
  the phase; `ctfres`, `ctfcc` and the ice fraction; the patch polynomial's defoci on the 5 x 5 grid. The spread
  is the method's own sensitivity to its draws. The 6.991 px of the earlier controls may lie inside it, so the
  quality rule is no detector of a summation-order effect: the thread rule is.
- **Quality rule.** Candidate against base, both at seed 1, on the scientific block, by `--within`. A field's
  tolerance for a movie is the larger of its floor (decision 12) and twice the movie's spread (the factor is the
  precedent of the batch pipeline's plan): a field of no spread is held to its floor, not let go. A tolerance
  above the field's cap is marked `wide`: the field is still held to it, Progress and the report list it with
  its spread, and the phase's acceptance says that the gallery does not show that field, which the truth rule
  then carries alone. A movie's patch decision is one its baseline holds, and `ctfres` is no poorer than the
  baseline's poorest by more than its tolerance. Where the candidate's decision is in the baseline but is not
  the base's at seed 1, the grids differ and `raw_patch_px` does not apply: the reader writes `n/a`, and the
  shifts on the reader's own grid, the drift, the weights and `intg` judge the movie. A field that should be
  there and is not fails.
- **Truth rule.** In the testers: a planted global shift; a planted 18-term field on a non-square grid; a movie
  in which one frame is at rest against the first reference and has to move once its neighbours have; and
  spectra simulated with a known defocus, astigmatism and patch gradient, one at a fixed phase and one with a
  fitted phase that is not zero. Each is recovered no worse than the base recovers it on the same fixture, plus
  a margin set in Phase 0 (guessed: 0.02 px, 0.005 microns). The expected values are the planted ones. Where the
  base has no such fixture, it is run against the base's code as an instrument outside the diff, before the
  candidate is judged. Each case is shown to fail on a planted fault.
- **Thread rule, from Phase 1 on.** `--thread-identity` passes between `nthr=1` and `nthr=30` on the scientific
  block at seed 1. Phase 0 shows it fail on the base and records what differs. Until it holds, comparisons are
  at one thread. It shows that the threads do not matter, never that a result is right: an error that both
  thread counts share passes it, and the quality and truth rules are for that.
- **Time rule.** On the timing block, on trees without instruments. The floor is measured in Phase 0: the base
  four times a list at all cores on a quiet machine, twice in the lists' order and twice in reverse; the floor
  of a list's worker seconds, and of each step's timer, is the largest difference among the four. A time block
  is base, candidate, candidate, base on each list at all cores. Neither the list's worker seconds nor the
  changed step's timer, as the mean of the candidate's two runs, is above the mean of the base's two by more
  than its floor. A step that is slower is diagnosed before the phase's exit. Quiet is decision 12's measure,
  taken by `preprocess_bench.py quiet` before and during every timed run: a run that was not quiet judges
  nothing, and running the block again is not a rerun. Phase 0 shows that an all-core run of R on a quiet
  machine qualifies, run after run, and that a run beside four busy cores does not. A block that found
  no quiet machine within its wait is run at the close; if the close finds none either, the report says that
  the time rule is not judged and gives the block's command lines, and the step is not accepted before it is.
- **Precision.** A float32 quantity that feeds a decision (a peak, an accept test, a stop, a patch's acceptance)
  is judged as `precision_validation_policy.md`, section 2, asks: a double oracle that shares no intermediate with
  the production path, and the decision compared with the oracle's. The negative control of that section is a
  plant in the tester (the sum in the team's grouping, a row in float32 where double decides), never a copy of
  the old code left in production.
- **Reported, not gated:** for two movies a list, `intg`, `forctf`, the thumbnail and the CTF diagnostic of base
  and final tree side by side under the run's `scratch/keep/read/`. `preprocess` deletes its `forctf` once the
  fit has read it, so the `forctf` comes from a run of `motion_correct` on the same movies, which is not timed;
  its model and `intg` are compared with those of the `preprocess` run, and a difference is reported with the
  pictures (on the base a movie's draws may follow from what ran before it). `simulated_workflow suite=6vxx`
  once on the final tree. The micrographs are the maintainer's to judge.
- **Before the merge, outside the run:** the x86 block (decision 6) and a build with MLX.

## 7. Common rules and stop conditions

- The repository's rules hold. No comment cites this plan, a decision, a phase or a date. The declaration formatter
  runs on every touched `.f90` and on no other. Every new check is shown to fail once on a planted fault.
- The base is frozen at the launch: the run never fetches, merges or rebases, and master is not followed. Fitting
  the result onto master is the maintainer's, after the read.
- A comparison that ran is never rerun until it passes. No assertion or tolerance of an existing test is relaxed; a
  test that only the replaced code had goes with it, and its contract moves to the new tester first.
- A helper has one owner: keyed draws are `simple_rnd`'s, sums `simple_math`'s, FFTW plans the image subsystem's.
  Code is called dead only on the compiler probe's word (`scripts/probe_entity_users.py`).
- A file outside the table gets a row first, with its reason in Progress, and never a file that section 4
  excludes. `AI_notes/notes/README.md` holds this plan's row among others: Phase 5 changes that row only.
- Every phase leaves one complete route. A checkpoint inside a phase may feed the form it has not replaced yet;
  that bridge is gone at the phase's exit. A form that fails its rule is restored whole and recorded with its
  mechanism: no adapter, shim or second route stays behind, and the tester cases that the base passes stay.
- If Phase 2's search is restored, motion correction is not accepted in this form and Phase 3 is not started: a
  movie in arrays would have to be turned back into `image` objects for the old aligner. Phase 4 needs neither and
  runs. In Phase 4 a checkpoint that fails is undone alone: 4a stands without 4b, 4b without 4c, and of 4c the
  bins in lockstep without the blocks. The fit is accepted in this form with 4a, 4b and the bins in lockstep.
  The close reports which of the two programs is accepted, and the GPU attempt starts on neither before both are
  (decision 1).
- Stop only for: the gallery absent in Phase 0; a gate that cannot be made to pass on the final tree; a hang or a
  leak that cannot be fixed; a change needed outside SIMPLE.
- The instrumented base and the capture of `forctf` are outside the diff and are never part of a timing.
- No ruling waives: the fast gate in Release and Debug and the static gate at each phase's exit; the numbers of
  decision 12; the baselines, tolerances and floors frozen in Phase 0.

## 8. Phases

- **Phase 0, the base and the instruments.** Release and Debug builds with tests, their fast gates, the static
  gate; the base tree and its install kept for every later comparison. The gallery is at
  `/Users/hael/data2/preproc_mlx_project`: if a folder of the four is missing, stop. Re-read the routines this plan
  names against HEAD and list what moved. The readers' three modes with their test and its plants. The
  instrumented base, shown to give the base's products. Then, on the base: the repeat; the spread and each
  movie's baseline on the scientific block; the thread rule, which is expected to fail; the runs that show what
  `quiet` passes and what it refuses; for each list the four timed runs of the time rule, read by step (input,
  transform and crop, shifts, the patch search by the aligner's own steps, sums, the CTF by its counts), with
  the peak memory. On the instrumented base: the seconds of the evolutions and of the continuous solves, the
  distributions of section 6, and the errors on the truth fixtures. From each list's sizes: the bytes of the
  native movie, of the scaled frames and their half spectra, of the patch rectangle and its half spectra, of the
  shifted rows, the references, the correlation maps and the transforms' work arrays; which of them live
  together, hence the peak of live host bytes beside the measured one, and the bytes a device would hold; the
  rows and the native frames of a batch that keep a batch within a stated share of the free memory. By the
  sizes in the source, R's native movie is 20.4 GB as float32, its scaled frames 2.0 GB and their half spectra
  as much, its 204 x 54 patches of 216 x 216 2.1 GB and their half spectra as much (computed, not measured).
  The native movie is the host's, as reading leaves it, in this plan and after it: a batch bounds what a device
  would hold, not that. A movie larger than the gallery's is cut into more batches by the same byte bound.
  Exit: the gates pass; Progress holds the tables, the baselines with their tolerances and the fields marked
  wide, the floors of the time rule, the start of decision 4's bounds, the rows of a batch and the sums' share.
  Nothing in the repository is edited but this plan, the two readers, their test and the benchmark guide.
- **Phase 1, the same bytes at any thread count.** What the repeat found, first. Keyed draws for the start shifts
  and the outlier repair (decision 7); the movie's hash is the string type's own (`to_fnv1a_hash64`), and no
  second hash is written. Every sum whose grouping follows the team (the costs of `ft_expanded` and of
  `simple_ctf_estimate_cost`, the 1D average of the spectrum, the tile spectra summed in `simple_motion_correct`,
  the patches' average correlation, and what `rg reduction` finds besides in the files of the table) is taken in
  blocks of a fixed size, which no batch's size moves, each block in float32 or double as today, the blocks
  combined in double in their order. Plans and seeds that depend on the thread count are found and removed.
  When the thread rule holds, the readers' refusal of more than one thread and the benchmark guide's sentence on
  it go.
  Exit: the thread rule; the quality rule; tester cases for the draws: a logical draw is the same with a seed
  given and in two runs without one, at one thread and at many, with the movies in reverse order, on a worker's
  second movie and in the retry's own pass, and it differs between two movies of one geometry, between two
  passes and between two attempts of one pixel's repair, none of which moves another pixel's draws; a case for
  each changed sum, with the team's grouping as its plant; the suites; both gates.
- **Phase 2, the patch search in lockstep.** One type, in `simple_motion_align_batch.f90`, aligns every patch and
  frame of a movie together. The patches are gathered from the scaled frames in one pass into one array and
  transformed in one batch; a row is its band-limited Fourier components, the same list for every row. A patch's
  reference for a frame is the weighted sum of its shifted rows without that frame. The global alignment is the
  same type with one patch, so that there is one aligner. `motion_patched%det_shifts` hands over the frames and
  takes back the shifts; the polynomial fit, the retry on a halved grid and the fallback are unchanged. Two
  checkpoints, so that a change in the results or in the time is found where it enters.
  *2a, the batch and the discrete stage.* The arrays, and the discrete stage on them: all rows scored with one
  batched inverse transform of the cropped maps, the peak in the search window and its parabolic offset. The
  continuous stage is still the base's solver, a frame at a time, fed from the rows. Judged against Phase 1 on
  the scientific block: the same bytes, or the first array that differs found, its difference shown to be
  rounding, and the quality rule. Two sizes of batch give the same bytes.
  *2b, the continuous stage in lockstep.* Decision 4's two levels: the outer mask a patch, the mask a patch and
  frame for the rounds, a frame's solve started anew on a new reference, a patch's best shifts and weights kept
  together, both loops bounded and counted. Frame weights, the fit of the shifts over time and the stopping
  tests are masks over rows. `motion_align_hybrid` goes, and `ft_expanded` and `ftexp_shsrch` with it if the
  probe finds no other user; their testers' contracts move to the new tester.
  Exit: rules 5.1 to 5.5 and 5.7 for the search; the truth, quality, thread and time rules; the rows that ended
  on a bound, counted on every list; the motion policy's list of contracts covered by the tester (translations,
  sign, the leave-one-out reference, the zero-motion control, local coefficients, accepted and rejected patches,
  the retry, the forced bypass, the fallback); the policy and the algorithm page say what the code does; both
  gates. If the search is restored, section 7 says what follows.
- **Phase 3, the movie as one stack.** Not started on a restored Phase 2. The module variables of
  `simple_motion_correct` become one type, in `simple_movie_stack.f90`, that owns one movie: the scaled frames as
  one real array and one array of half spectra. `motion_correct_iter` holds it, and the aligner gathers from it.
  `motion_model%new` reads the frame count, the size and the sampling from an array of scaled images today: it
  takes them as arguments, and the file's layout, its version and its tester's fixture do not change.
  The native frames stay where reading, gain and repair leave them and are reduced a batch of frames at a time,
  the last batch as short as it comes; a sum over frames keeps its blocks and their order whatever the batch;
  a native frame is transformed once and an inverse is taken once a frame at the scaled size; cropping one axis
  before the other axis is transformed stays only if the step's timer falls by more than its floor. The warp,
  the frame weights and the dose weights work on the stack, in today's order (decision 8).
  Exit: rules 5.1, 5.2, 5.6 and 5.8 for the movie; two sizes of the frames' batch give the same bytes; bytes
  against the phase's start for what leaves the arithmetic alone, the quality rule for the rest; the
  closed-form `intg` and `forctf` controls of the motion policy, with and without dose weighting, on both
  integration paths; a field control in the tester, which the constant frame cannot be: frames of a smooth
  function given in closed form, moved by a planted field that is not zero, whose two sums are known from the
  function to a stated interpolation error, and which fails when the order of warp and dose weight is swapped
  and when one frame is left out; the time rule; both gates.
- **Phase 4, the CTF fit in batches.** Against Phase 3, or against Phase 1 if motion was restored. Three
  checkpoints, each of which stands without the later ones.
  *4a, tiles and spectra.* The tiles are one array, gathered, normalised and transformed in one batch; the
  micrograph's spectrum and the patches' spectra are weighted sums over it; a spectrum is a row over the mask's
  pixels. The grid scores its candidates as one batch. The evolutions and the continuous solves are the base's.
  Judged as 2a is.
  *4b, the continuous solves in lockstep.* The six bins' evolutions run first, in turn, drawing as today; their
  six continuous solves then run in lockstep, and the patches' fits as one batch (decision 4). No lattice
  follows a failure here: the continuous solver is restored.
  *4c, the evolutions.* Decision 11's two steps, the six bins in lockstep on keyed draws and then the trials in
  blocks, each judged against the step before it.
  The polynomial and the `ctfdoc` are unchanged. The tester fits two simulated spectra, one at a fixed phase and
  one with a fitted phase that is not zero, in the suite `unit_image` already runs.
  Exit: rules 5.1 to 5.5 and 5.7 for the fit; `minimize` gives the phase-start's trials and result on a recorded
  cost, `simple_opt_tester`'s cases pass unchanged, six states in lockstep give what six in turn give on the
  same keys, and a case scores a block through the batch cost; the rows that ended on a bound, counted on every
  list; the truth, quality, thread and time rules; `test=stream_preproc`; the CTF's algorithm page says what the
  code does; both gates.
- **Phase 5, the close.** On the final tree: Release and Debug with their gates, the static gate, the touched
  areas' suites, also with `SIMPLE_UNIT_ORDER=reverse`, `unit_stream suite=preprocessing`, `test=stream_preproc`;
  the closing block on every list (the time rule on the timing block, the quality and thread rules on the
  scientific block) and the time blocks still open; rule 5's checks by `rg`; the artifacts of section 6, with
  the capture of `forctf`. Every changed Fortran file is compiled with the maintainer's Pixi compiler
  (gfortran 15.3) under the Release and the Debug flags. The generated maps are regenerated as `AI_notes/README.md`
  says. The report `preprocess_batched_report.md` beside this plan, in the guide's order, holds besides: which of
  the two programs is accepted in this form, and by which checkpoints; the fields marked wide and the rows that
  ended on a bound; for each batched kernel its arrays with their shapes, bytes and lifetimes a movie on each
  list, the mlx-fortran operation or custom kernel that would carry it, and what mlx-fortran lacks for it; the
  evolution's two steps with their numbers (decision 11) and the sums' share (decision 8); and the command lines
  of the x86 block.

### File table

A row names files, not a folder: what section 4 excludes has no row. A tester beside a named file is covered with
it.

| File | What | Phases |
| --- | --- | --- |
| `AI_notes/notes/planned/preprocess_batched.md` | this plan and its Progress | 0, 1, 2, 3, 4, 5 |
| `AI_notes/notes/planned/preprocess_batched_report.md` | the report | 5 |
| `scripts/tools/preprocess_bench.py`, `scripts/tools/preprocess_compare.py` | the thread-identity and tolerance modes and the measure of a quiet machine; then new rows of the records | 0, 1, 2, 3, 4 |
| `scripts/tests/test_preprocess_bench.py` | their test | 0, 1, 2, 3, 4 |
| `src/main/motion/simple_motion_correct.f90` | the keyed repair and the block sums; then the movie's owner | 1, 2, 3 |
| `src/main/motion/simple_motion_patched.f90` | the block sums; `det_shifts` on the new aligner; the warp on the stack | 1, 2, 3 |
| `src/main/motion/simple_motion_align_hybrid.f90` | the keyed start shifts; then its retirement | 1, 2 |
| `src/main/motion/simple_motion_align_batch.f90` | new: the aligner of all patches and frames of a movie | 2, 3 |
| `src/main/motion/simple_motion_correct_iter.f90` | hands the frames to the aligner; then holds the movie | 2, 3 |
| `src/main/motion/simple_motion_correct_utils.f90` | the alignment weights and the shifts' RMSD on rows, if needed; none of its gain or EER routines | 2 |
| `src/main/motion/simple_movie_stack.f90` | new: the type that owns one movie | 3 |
| `src/main/motion/simple_motion_model.f90` | the constructor takes the frame count, the size and the sampling, not the frames; the file's layout and version stay | 3 |
| `src/main/ctf/simple_ctf_estimate_cost.f90` | the block sums; then the costs on rows | 1, 4 |
| `src/main/ctf/simple_ctf_estimate_fit.f90` | the block sums; then the tiles, the spectra and the fits in batches | 1, 4 |
| `src/main/opt/simple_opt_de.f90`, `src/main/opt/simple_opt_spec.f90`, `src/main/opt/simple_opt_tester.f90` | the evolution in a form that can be resumed, its keyed draws, the batch cost and the block's size in the specification, their cases | 4 |
| `src/main/image/simple_ft_expanded.f90`, `src/main/image/simple_ftexp_shsrch.f90` | the sums, then their retirement | 1, 2 |
| `src/main/image/simple_image.f90`, `src/main/image/simple_image_geom.f90`, `src/main/image/simple_image_ops.f90`, `src/main/image/simple_image_fft.f90` | the warp, the dose weights and the transforms on a stack, if needed | 2, 3, 4 |
| `src/utils/math/simple_rnd.f90`, `src/utils/math/simple_math.f90`, `src/utils/math/simple_lm_solver.f90` | the program and the families of the movie's draws; a block sum or a form of the engine, if one is missing | 1, 2, 4 |
| `src/utils/text/simple_string.f90` | the string's hash as an integer, if the key needs that form | 1 |
| `src/defs/simple_fftw3.f90` | plan interfaces, if needed | 2, 3, 4 |
| `src/defs/simple_defs_motion.f90`, `src/defs/simple_defs_ctf.f90` | new, if a constant must be shared: the bound of rounds, a block's size | 1, 2, 3, 4 |
| `src/main/commanders/test/simple_commanders_test_class.f90` | the suite tables, when a suite comes or goes | 2, 3, 4 |
| `src/main/ui/simple_test/simple_test_ui_class.f90` | the `suite=` help of the unit suites, with the tables | 2, 3, 4 |
| `docs/guides/preprocess_bench.md` | the readers' modes, the thread sentence, new columns | 0, 1, 5 |
| `docs/algorithms/motion_correction.md`, `docs/algorithms/ctf_estimation.md` | what the code does | 2, 3, 4, 5 |
| `AI_notes/policies/motion_correction_policy.md`, `AI_notes/policies/phase_shift_ctf_policy.md` | a changed contract | 2, 3, 4, 5 |
| `AI_notes/specification/` | the generated maps | 5 |
| `AI_notes/notes/README.md` | this plan's row, and no other | 5 |

## 9. Review of 2026-12-28

The review's own file was deleted by the maintainer on 2026-12-29, once its findings were in this plan: this
table is their record, with the review's numbers kept as labels. Each finding was checked in the source at
`1d87fd0f2` before it was acted on. All ten of its section 2 held; one figure of 2.9 differed.

| Finding | What the source shows | What changed here |
| --- | --- | --- |
| 2.1 The thread rule cannot be run | `compare` raises on a `BENCH` with more than one thread before `--identity` is read; the exit status is the patch decisions and the changed products only | two modes of the reader, made and shown to fail in Phase 0; the two rules are their exit statuses; `nthr=1` on every list; the repeat decides whether the JPEGs are identity products; the spread is said to hide a summation-order effect |
| 2.2 The evolution is not a generation batch | `de_minimize` scores one trial, updates member and best at once and may stop on `rtol`; clients are the CTF cost and `simple_opt_tester` | decision 11, as ruled afterwards: trials in blocks, a block of one being today's bytes and the default, so the tester's cases keep theirs; the clients are named and the exit holds their identity |
| 2.3 Rule 5.3 against decision 4 | a done lane of `pftc_view_lane` takes no trial | rule 5.3 counts executed trials, equal in two runs, bounded by rows times the rounds; decision 4 names the method change |
| 2.4 A guessed share switching `intg` | `motion_correct_patched_calc_sums`: warp, then transform, dose-weight, transform back, warp again | decision 8: the order stays, a one-pass sum is not in the run; a field control in Phase 3 |
| 2.5 The table wider than the exclusions | the two folders hold gain, EER, the nano aligner, the manifest and the model; the unit suites' help is in `simple_test_ui_class.f90` | files named, two new ones among them; the help file corrected; "no production commander" |
| 2.6 No floor for a step's timer | none | the floor of four base runs, for lists and steps; a block of two pairs; an unquiet run is no comparison |
| 2.7 A failed search has nowhere to go | the old aligner takes `image` objects | section 7: restored whole, no adapter, Phase 3 not started, not accepted, no GPU attempt |
| 2.8 No key, the x86 read, no sync rule | none | decision 6 ties the merge to the x86 block and waits for a ruling; the base is frozen at the launch |
| 2.9 The rectangle may not fit | R: 17 x 12 patches of 216 x 216 (`calc_npatches`, `set_size_frames_ref`), 54 frames: about 2 GB as float32 by these sizes, not tens; computed, not measured | Phase 0 computes the bytes of every list and fixes the rows of a batch; no stop, a batch is the bound |
| 2.10 Decision 3 reads as a waiver | none | decision 3 and contract 4 say that the permission is not used |
| 1, the paired figure | 60.1/42.1 and 68.9/44.2 | 43 to 56 % |
| 1, "every cost is a reduction" | the discrete reference sum is serial | section 1 names the races and the reductions |
| 3, the negative control | none | a plant in the tester, said in section 6 |

## 10. Review of 2026-12-29

A second review, of the plan as section 9 left it, against the checkout at `60af01f40`. Its file lay beside
this plan when it was read and is not linked, since the first one was deleted once its findings were in: this
table is the record, with the review's numbers kept as labels. Each finding was checked in the source before it
was acted on, and all of them hold. Its verdict, to keep the architecture and not to launch yet, is taken: the
launch was on hold and stays so.

| Finding | What the source shows | What changed here |
| --- | --- | --- |
| 1.1 No baseline for three of five movies; a field of no spread goes free | the spread was a list's largest, on two movies; the rule read a movie's decisions and poorest `ctfres` | a scientific block of two movies a list and a timing block of five, named at every exit; a baseline a movie; the tolerance is the larger of a fixed floor and twice the spread, marked wide above a cap (decision 12); two plants |
| 1.2 Phase 0 cannot read its timings and bounds | `srch` times the six `refine` calls as one; `bench_counts` writes grid scores, evolution scores and one number of continuous evaluations | an instrumented copy of the base outside the diff, shown to give the base's products; what it records; decision 4 says how the counts start the bound and that the rows ending on it are counted |
| 1.3 The benchmark can disqualify itself | none; the rule was a load of 3 on 30 cores | quiet is the CPU time outside the benchmark's tree, before and during a run, with swap; thresholds and waits fixed in decision 12; shown both ways in Phase 0 |
| 1.4 No seed owner, no movie in the key | `rnd_run_seed` stops without a seed; only the matcher, the consensus and the wave strategies call `ensure_run_seed`; `gasdev_bounded` is a rejection loop; besides, `seed_rnd` in `ctf_estimate_fit%new` seeds by the call's ordinal in the process, so a micrograph's evolution draws by its place in the list | decision 7 restated: the movie's hash, the pass and the ordinal in the key; the seed is the run's when given and a constant otherwise, so that no owner outside the table is needed; the tests of Phase 1. The review assumed an owner; the maintainer ruled for it the same day |
| 2.1 Six bins, not one evolution | `NSTEPS = 200`, `NBINS = 6`; `srch` calls `refine` for the best of each bin and keeps the best of six | decision 11 restated: the six bins in lockstep first, on keyed draws, with acceptance and ties named; blocks of trials second and apart; `minimize` keeps its bytes |
| 2.2 Motion has two levels | `align_corr`: an outer loop rebuilds the references, solves each frame, updates the weights, keeps the best state and stops on `MINITS_CORR`, the correlation's gain and the shifts' RMSD | decision 4 and rule 5.3: two masks, two bounds, two counters, a solve started anew on a new reference; a truth fixture with a frame that has to move later |
| 2.3 A lattice is no fallback for the CTF | the fit has two defoci, an angle and, when asked, a phase | the lattice is motion's only; a failed lockstep fit of the CTF restores the solver; a fixture with a fitted phase; section 7 says which checkpoints stand alone |
| 2.4 A batch bound is no bound on live memory | reading, gain and repair hold the native movie on the host | rule 5.2 and Phase 0: lifetimes, the peak of live host bytes and a device's bytes apart; whole patches a batch, a short last batch, any movie cut by the byte bound, two sizes of batch with the same bytes |
| 2.5 Thread identity passes a shared error | the reader computes the drift, the total shifts, the weights and the `intg` differences and gates none; `raw_patch_px` is empty when the decisions differ | all of them gated; the astigmatism by its two components; `n/a` apart from missing; a plant that the thread rule passes and the quality rule refuses |
| 3.1 The model's constructor | `motion_model%new` takes `scaled_frames(:)` for the count, the size and the sampling | a row in the file table; the constructor takes the three; layout, version and fixture stay |
| 3.2 `forctf` is deleted | the `preprocess` strategy deletes it after the fit | taken from a run of `motion_correct`, compared and not timed |
| 3.3 Schedule dependence is no race | `ran3` is `random_number` | section 1 says what happens; the keyed draws and their tests stay |
| 4 Batching apart from changes of method | none | checkpoints 2a, 2b, 4a, 4b and 4c in sections 5, 7 and 8, with no switch, second route or test process |

## Progress

(one entry a phase, written by the run)
