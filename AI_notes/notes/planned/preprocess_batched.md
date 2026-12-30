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

    (2026-12-29, Hans, ruling R21 on the stop of Phase 1: "Six-seed baseline. Baseline from base seeds 1-6") A
    movie's baseline is made from six seeds of the base, 1 to 6, where this plan first said three. The floors
    and caps above, the factor of two, the `wide` mark, the one-way `ctfres`, the patch decisions, the truth
    margins and the time floors stay. Seeds 7 to 9 are held out. It is the only change of a baseline: none is
    made again for a tree that fails. Phase 1's entry in Progress has the measurement behind it.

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
- **Spread and baseline (measured in Phase 0, frozen there; made again once in Phase 1 by ruling R21).** The base
  at one thread with seeds 1 to 6 on the scientific block (seeds 1, 2 and 3 as first written and as Phase 0 froze
  them: the unchanged base failed those baselines at held-out seeds, and they are kept as the record). A movie's
  baseline is, for each field, the largest difference between two of its seeds,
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
| `src/main/motion/simple_motion_align_batch_kernels.f90` | new: the aligner's kernels on rows, a submodule (the module and its tester both call them) | 2, 3 |
| `AI_notes/policies/test_environment_policy.md` | the suites' lists, when a suite comes or goes | 2, 3, 4 |
| `src/main/motion/simple_motion_correct_iter.f90` | hands the frames to the aligner; then holds the movie | 2, 3 |
| `src/main/motion/simple_motion_correct_utils.f90` | the alignment weights and the shifts' RMSD on rows, if needed; none of its gain or EER routines | 2 |
| `src/main/motion/simple_movie_stack.f90` | new: the type that owns one movie | 3 |
| `src/main/motion/simple_motion_model.f90` | the constructor takes the frame count, the size and the sampling, not the frames; the file's layout and version stay | 3 |
| `src/main/commanders/test/simple_test_fraction_dose_fixture.f90`, `src/main/strategies/parallelization/simple_fractionate_model_tester.f90`, `src/main/preprocess/simple_particle_extractor_tester.f90` | the arguments of their calls of the motion model's constructor, and nothing else: two testers and a test fixture that build a model | 3 |
| `src/main/ctf/simple_ctf_estimate_cost.f90` | the block sums; then the costs on rows | 1, 4 |
| `src/main/ctf/simple_ctf_estimate_fit.f90` | the block sums; then the tiles, the spectra and the fits in batches | 1, 4 |
| `src/main/opt/simple_opt_de.f90`, `src/main/opt/simple_opt_spec.f90`, `src/main/opt/simple_opt_tester.f90` | the evolution in a form that can be resumed, its keyed draws, the batch cost and the block's size in the specification, their cases | 4 |
| `src/main/image/simple_ft_expanded.f90`, `src/main/image/simple_ftexp_shsrch.f90` | the sums, then their retirement | 1, 2 |
| `src/main/image/simple_image.f90`, `src/main/image/simple_image_geom.f90`, `src/main/image/simple_image_ops.f90`, `src/main/image/simple_image_fft.f90` | the warp, the dose weights and the transforms on a stack, if needed | 2, 3, 4 |
| `src/main/image/simple_image_freq_anal.f90` | the dampening of a spectrum's central cross on an array, which the image's method then calls | 4 |
| `src/main/ctf/simple_ctf_estimate_iter.f90` | its call of the fit's constructor, when that takes the key of the micrograph's draws | 4 |
| `src/main/ctf/simple_ctf_estimate_fit_tester.f90` | the truth margins of its planted fits, as Phase 0 froze them | 5 |
| `src/utils/math/simple_rnd.f90`, `src/utils/math/simple_math.f90`, `src/utils/math/simple_lm_solver.f90` | the program and the families of the movie's draws; a block sum or a form of the engine, if one is missing | 1, 2, 4 |
| `src/utils/text/simple_string.f90` | the string's hash as an integer, if the key needs that form | 1 |
| `src/defs/simple_fftw3.f90` | plan interfaces, if needed | 2, 3, 4 |
| `src/defs/simple_defs_motion.f90`, `src/defs/simple_defs_ctf.f90` | new, if a constant must be shared: the bound of rounds, a block's size | 1, 2, 3, 4 |
| `src/main/commanders/test/simple_commanders_test_class.f90` | the suite tables, when a suite comes or goes | 1, 2, 3, 4 |
| `src/main/ui/simple_test/simple_test_ui_class.f90` | the `suite=` help of the unit suites, with the tables | 1, 2, 3, 4 |
| `src/main/commanders/test/simple_test_motion_fixture.f90` | new: the movie in closed form that the motion testers share (a scene seen through a planted displacement field) | 2, 3 |
| `docs/guides/preprocess_bench.md` | the readers' modes, the thread sentence, new columns | 0, 1, 5 |
| `docs/algorithms/motion_correction.md`, `docs/algorithms/ctf_estimation.md` | what the code does | 2, 3, 4, 5 |
| `AI_notes/policies/motion_correction_policy.md`, `AI_notes/policies/phase_shift_ctf_policy.md` | a changed contract | 1, 2, 3, 4, 5 |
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

### Phase 0, the base and the instruments (2026-12-29, M5 Ultra, DONE)

Paths below are under the run directory `/Users/hael/agent_runs/preprocess_batched`; `keep/` is its
`scratch/keep/`. Nothing in the repository was edited but this plan, the two readers, their test and the
benchmark guide.

**Base, machine, builds.** The base is the copy's HEAD at the launch, `3585a5bc1`, frozen (ruling R2: nothing
was pinned). Apple M5 Ultra, 30 cores (10 + 20), 96 GB, macOS (Darwin 27.2); Homebrew GCC 16.2.0
(`/opt/homebrew/bin/gfortran-16`), CMake 4.5.1, Python 3.15.2; load 4.4 at the start, 2.3 to 14.6 around the
timed runs, which raise it themselves. Every tree is configured by hand with `cmake -S <src> -B <tree>
-DCMAKE_BUILD_TYPE=<Release|Debug> -DBUILD_TESTS=ON -DNICE=OFF -DUSE_ARCHOPT=ON -DFORTLS=OFF -DUSE_MLX=OFF
-DCMAKE_INSTALL_PREFIX=<tree>`, `make -j12`, `make install` (`keep/tools/build_tree.sh`), with `.deps` copied from
the maintainer's checkout without its `mlx/`.

| Tree | Source | Build | Fast gate |
| --- | --- | --- | --- |
| `keep/build_base` | `keep/src_base` (`git archive HEAD`) | Release, 48 s | 15 of 15, exit 0 (`keep/build_base.logs/`) |
| `repo/build` | the repository | Release | 15 of 15, exit 0, again at the exit (`scratch/logs/exit_fast_gate_release.log`) |
| `repo/build_debug` | the repository | Debug | 15 of 15, exit 0, again at the exit (`scratch/logs/exit_fast_gate_debug.log`) |
| `keep/build_instr2` | `keep/src_instr` = the base + `keep/instr.patch` (446 lines) | Release | not run: it is an instrument |

`scripts/check_tree.sh` passes (21 checks, `scratch/logs/exit_check_tree.log`), and the site check of the docs
skill reports no problem. One warning of the base is left as found: `simple_ui_visibility_tester.f90:152`,
`'input' is used uninitialized`. Declared and left: Ghostscript and gnuplot are not installed on this machine, so
the patch-shift plot stays an `.eps` and the two `lib_reconstruction` suites that need them were not run here.

**Rulings applied here for the first time.** R2 (the base is the launch's HEAD); R5 (four base runs a list for the
floors, one seed elsewhere); R12 (disk: 110 GB free throughout, the run's scratch is 2.4 GB); R14 (the three
rules are exit statuses, each shown to fail on its plants, the thread mode also on the base); R16 (the
instruments are a copy of the base under `keep/`, shown to give the base's bytes); R18 (the two blocks, a
baseline a movie from three seeds, the tolerance and the `wide` mark); R19 (quiet is decision 12's measure;
the load is recorded and judges nothing); R1b (nothing of `~/src/SIMPLE` but its `.deps` was read, no process
of another job was touched).

**The gallery** is complete: `relion30_tutorial/Movies` (24 TIFF), `RYPER/movies` (20), `SLC/movies` (20),
`cistem_tut/Movies` (20). The lists are in `keep/lists/<list>.txt`, five movies each in bytewise order; a run is
`keep/tools/run_list.sh <name> <tree> <list> <sci|time|first> <seed> <nthr> [quiet]`, which writes the three
command lines of the phase notes into `run_info.txt`. The UI took every key as written.

**What moved since `1d87fd0f2`.** Nothing: `git diff --stat 1d87fd0f2 HEAD -- src/` names 14 files, none on the
preprocessing path, and every routine the plan names is the same text. Where the plan's text and the source
differ (digest of the re-read in `keep/reports/phase0_reread.md`):

- The reductions. The production costs and `corr` of `ft_expanded` are serial double sums; its one OpenMP
  reduction (`corr_unnorm`) is called by the tester only. `gen_roavspec1d` is serial; the 1D average with a
  reduction is `gen_profiles` inside `calc_ctfres`, and it feeds `ctfres` only. The summed tile spectra of
  `motion_correct_mic2spec` reach the thumbnail only, and the patches' `corr_avg` only the log. The reductions
  that reach the model, the CTF text or `intg` are therefore the two CTF costs (`calc_cost2D`,
  `cost4Dcont%fdf`); for motion the draws are what is left (`ran3` inside the patch region, `gasdev` inside the
  repair's loop over frames), which the base's own numbers below agree with.
- The aligner has six step rows, not five (`expanded transforms` between the discrete and the continuous
  stage), and the patch rows are thread-seconds beside `patch window gathering`.
- `LBFGSB_MAXITS = 60` and the CTF's `maxits=100` bound evaluations, tested at a new iterate, not iterations.
  `ftexp_shsrch%minimize` keeps the previous correlation when the gain is at most 0.01 but applies the shift.
  The patches align with the fixed global frame weights; the global alignment computes its own. The fit's
  RMSD against the acceptance threshold is accumulated in single precision.
- `ctfres` is `box * smpd_sc / shell` with `smpd_sc = smpd * box / round2even(smpd / 1.40 * box)` below 1.40 Å,
  and is clamped: decision 12's shell, `box * smpd / ctfres`, is 0.93 of a true shell on the lists at 1.3 Å.
- `DE scores` counts spectrum scores; a proposal beyond twice the astigmatism tolerance costs 1 unscored but
  counts as an evaluation. The evolution's stream length a trial is not fixed (the pair's redraw loop, `ran3()`
  as an operand of `.or.`). `eval_recorder` of the optimiser tester holds one point, not a sequence of trials.
- `solve_view_lanes` (the lockstep precedent's round loop, in `simple_eul_prob_tab_neigh.f90`) compacts the live
  lanes every round; `lm_state%begin` reallocates; `lm_outcome` does not say which stop ended a solve.
- `rnd_key` has five free 32-bit fields beside `scope`; program 6 and families from 10 are free; there is no
  keyed normal; `gasdev_bounded` returns an out-of-bounds value after 500 attempts.
- `motion_model%new` is also called by `simple_particle_extractor_tester.f90`, `simple_fractionate_model_tester.f90`
  and `simple_test_fraction_dose_fixture.f90`, which have no row: Phase 3 keeps them compiling by a row or by a
  signature they can still call.
- The tiles of the CTF fit are spread evenly over the micrograph, not exactly half a box apart.

**The readers.** `scripts/tools/preprocess_compare.py` gained three modes and the writer of the file one of them
reads; `scripts/tools/preprocess_bench.py` gained `quiet`; `scripts/tests/test_preprocess_bench.py` has 22 cases
(5 before); `docs/guides/preprocess_bench.md` has a paragraph for each.

- `--thread-identity`: two runs of one build and seed; refuses two runs of one thread count (status 2); status 1
  unless the six products of every movie are the same bytes; the table of differences is printed as well.
- `--within <file> <base> <candidate>`: one row a movie and field with the value, the tolerance (the larger of
  the floor and twice the movie's spread) and `wide` above the cap; status 1 on a field outside, on a patch
  decision the baseline does not hold, on a movie or a field without a baseline, and on a movie of the
  baseline that the runs leave out. A baseline written with other floors or caps than the reader's is refused
  (status 2). `raw_patch_px` reads `n/a` where the two runs have no accepted grid in common; `intg_max` is
  listed and judges nothing.
- `--spread <file> <run> <run> ...` writes that file from runs of the base: decision 12's floors and caps, and
  for every movie each field's largest difference between two runs, the decisions shown and the poorest `ctfres`.
- Fields: `drift_px`; `local_px`, `export_px`, `total_px` each with an RMS column; `raw_patch_px`; `weights`
  over their mean; `mean_um`, `astig_cos_um`, `astig_sin_um` in place of the two defoci and the angle;
  `phase_rad`; `ctfres` in shells (`box * smpd / ctfres`, the box from the record's `spectrum size`); `ctfcc`,
  `icefrac`; the patch polynomial's defoci on the 5 x 5 grid; `intg_rms` over the first micrograph's standard
  deviation, `intg_max` reported.
- `preprocess_bench.py quiet [--wait S] [--report FILE] -- command`: samples `ps -Ao pid=,ppid=,time=`,
  the swap-outs (`vm_stat`, `/proc/vmstat`), the memory pressure and the load every 5 s from 60 s before the
  command to its end; the command's tree is followed by parent, and a member stays one when its parent has
  gone; status 75 when the processes outside used more than 1.5 cores before or on average during the run, or
  the swap-outs grew; otherwise the command's own status (128 plus the signal for a command that was killed).
- The one-thread refusal of the plain comparison and of `--identity` stays.

Decisions taken under delegation for the readers, each with its reason:

1. `--spread` is a fourth entry beside the plan's three: the file `--within` reads has one owner for its
   writer and its reader, tested together, and the x86 block has to make its own baselines.
2. `ctfres` is held one way in `--within` (the candidate's shells no fewer than the baseline's poorest minus
   the tolerance), as section 6 words it; the spread is the two-sided difference between seeds.
3. `quiet` starts the command when the wait is over even if the machine is not quiet, and then returns 75: the
   run's products and records exist, and its seconds judge nothing. 75 is the system's code for a temporary
   failure, apart from every status SIMPLE returns.
4. `preprocess_compare.py` puts its own folder on the module path: under `python3 -I`, which the phase notes
   ask for, the base's import of `preprocess_bench` failed.
5. A patch decision is written as text, `accepted=T patches=12x13 box=216x200 searched=156`, so that the
   baseline file can be read by eye.
6. A field whose spread the baseline lacks fails (`no baseline`) and is not held to its floor: section 6 says so.
   It can happen to `raw_patch_px` alone, when no two seeds of a movie shared a grid; no movie of the gallery
   is in that case.
7. The plain table changed with the fields: `ctfres` is in shells, the two defoci and the angle are gone, the
   weights are over their mean, `intg_rms` is relative, and an unpaired `raw_patch_px` reads `n/a`.

The plants, all in the test, each a failing case of its rule: a drift changed by 0.06 px under a spread of zero
(0.04 passes); a third movie without a baseline; a field without one; a wrong global drift under an unchanged
local field and two frame weights exchanged, each written at two thread counts with the same bytes, which
`--thread-identity` passes with status 0 and `--within` refuses on `drift_px` and on `weights` while `local_px`
stays `ok`; a retried grid the baseline does not hold; `ctfres` two shells poorer; a changed byte in a thumbnail
and in `intg` under `--thread-identity`; two runs of one thread count; for `quiet`, samples with four cores of
somebody else's work during the run, before it, and a growth of the swap-outs. Beyond them, 41 faults were
planted one at a time in a copy of the two readers (`keep/tools/p0_reader_plants.py`: no floor, a missing movie
skipped, weights or drift not held, `ctfres` not held or held both ways, `wide` never marked, the same thread
count accepted, bytes not read, the command's own tree counted as outside, a new process not counted, and
others): the test fails on every one (`scratch/logs/p0_reader_plants.log`).

A reader that had not written the change reviewed it against sections 3 and 6 before the phase closed. It
confirmed the arithmetic of every field on a copy of the base's C run and found, each with a failing input:
`quiet` stopped with a division by zero on a command that exits at once; `--within` took its fields, floors
and caps from the baseline file, so an edited file passed; a list of one movie passed against a baseline of
two; `ctfres=0` and a malformed baseline gave status 1, the rule's status, where 2 is meant; a killed command
returned a negative status; and mutations that the first 18 cases let through (the readers' numbers beyond
the shift floor, the weights' and `intg`'s normalisation, the phase wrap, `ctfres` against the base run in
place of the poorest, the limit of 1.5 from above, `quiet` itself never run). All are fixed, the test gained
four cases, and 22 of the 41 plants are these defects and mutations. The timed runs above were measured before these
fixes; none of them changes a sample or a verdict of a run that completed.

Limits of `quiet` that the measure of decision 12 has by its sampling, written into the guide and left: what
a process uses after its last sample is not counted, so short jobs read low (this run's own build at `-j12`
beside `prof_B_1a` read 2.45 cores, and was refused all the same); a process the command detaches before a
sample has seen it under its parent counts as outside, which refuses and never passes (`prg=preprocess` with
`nparts=1` keeps its worker as a child); and a command that itself returns 75 reads as a run that was not
quiet.

**The repeat.** The base twice at `nthr=1`, seed 1, on the first movie of each list (`keep/runs/base_<list>_rep_a`,
`_rep_b`): `--identity` returns 0 on all five lists. The model, the STAR file, the CTF text, `intg`, the CTF
diagnostic and the thumbnail are the same bytes, so all six stay products of the thread rule and Phase 1 has no
item from the repeat.

**The instrumented base.** `keep/src_instr` is the base with one module, `simple_instr`, and 12 edited files
(`keep/instr.patch`; `keep/tools/make_instr.sh` rebuilds it from `keep/src_base`): a side file a movie,
`<movie>_instr.txt`, with a line for every aligner (its patch, frames, discrete and continuous outer
iterations and the sizes of its arrays), for every frame's L-BFGS-B solve (iterations, evaluations, the task it
ended on), for every bin's evolution (trials, evaluations, scores, seconds, its end) and continuous fit, and
for every patch's fit. It ran at `nthr=1`, seed 1, on the scientific block (`keep/runs/instr_<list>_sci_s1_t1`):
`--identity` against the base's run returns 0 on both movies of all five lists
(`keep/tables/instr_identity_<list>.csv`). It was built twice, the second time with the sizes; the runs and
comparisons reported are those of the second build, and the first build is deleted.

The distributions of the instrumented base, on the scientific block (two movies a list): for each quantity the
median, the 95th and the 99th percentile and the largest, with the number of solves or alignments. They are the
start of decision 4's bounds, which Phase 2 and Phase 4 set on their truth fixtures: an L-BFGS-B evaluation is
not a round of the lockstep solves.

| Quantity: median / 95th / 99th / largest (count) | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| global frame solve: iterations | 3 / 3 / 3 / 3 (96) | 3 / 4 / 4 / 4 (270) | 3 / 4 / 4 / 4 (216) | 3 / 4 / 4 / 4 (108) | 3 / 4 / 4 / 5 (200) |
| global frame solve: evaluations | 9 / 28 / 39 / 39 (96) | 10 / 25 / 37 / 42 (270) | 8 / 15 / 25 / 33 (216) | 8 / 12 / 31 / 31 (108) | 9 / 15 / 37 / 43 (200) |
| global alignment: discrete outer iterations | 4 / 4 / 4 / 4 (2) | 6 / 6 / 6 / 6 (2) | 3 / 3 / 3 / 3 (2) | 3 / 3 / 3 / 3 (2) | 4 / 4 / 4 / 4 (2) |
| global alignment: continuous outer iterations | 2 / 2 / 2 / 2 (2) | 3 / 3 / 3 / 3 (2) | 2 / 2 / 2 / 2 (2) | 2 / 2 / 2 / 2 (2) | 2 / 2 / 2 / 2 (2) |
| patch frame solve: iterations | 4 / 5 / 6 / 12 (36408) | 3 / 5 / 5 / 9 (77004) | 4 / 6 / 7 / 15 (74358) | 4 / 6 / 7 / 14 (35586) | 4 / 5 / 6 / 8 (14450) |
| patch frame solve: evaluations | 12 / 20 / 32 / 54 (36408) | 11 / 16 / 26 / 55 (77004) | 13 / 24 / 35 / 71 (74358) | 13 / 22 / 34 / 62 (35586) | 11 / 17 / 27 / 48 (14450) |
| patch alignment: discrete outer iterations | 3 / 10 / 10 / 10 (312) | 3 / 6 / 8 / 10 (408) | 10 / 10 / 10 / 10 (278) | 6 / 10 / 10 / 10 (278) | 3 / 10 / 10 / 10 (72) |
| patch alignment: continuous outer iterations | 5 / 5 / 5 / 5 (312) | 3 / 5 / 5 / 5 (408) | 5 / 5 / 5 / 5 (278) | 5 / 5 / 5 / 5 (278) | 4 / 5 / 5 / 5 (72) |
| evolution of a bin: trials | 400 / 400 / 400 / 400 (12) | 400 / 400 / 400 / 400 (12) | 400 / 400 / 400 / 400 (12) | 400 / 400 / 400 / 400 (12) | 400 / 400 / 400 / 400 (12) |
| evolution of a bin: evaluations | 503 / 503 / 503 / 503 (12) | 503 / 503 / 503 / 503 (12) | 503 / 503 / 503 / 503 (12) | 503 / 503 / 503 / 503 (12) | 503 / 503 / 503 / 503 (12) |
| evolution of a bin: spectrum scores | 472 / 482 / 482 / 482 (12) | 471 / 503 / 503 / 503 (12) | 470 / 482 / 482 / 482 (12) | 458 / 482 / 482 / 482 (12) | 460 / 503 / 503 / 503 (12) |
| continuous fit of a bin: iterations | 11 / 24 / 24 / 24 (12) | 12 / 23 / 23 / 23 (12) | 6 / 17 / 17 / 17 (12) | 8 / 32 / 32 / 32 (12) | 9 / 28 / 28 / 28 (12) |
| continuous fit of a bin: evaluations | 30 / 49 / 49 / 49 (12) | 24 / 55 / 55 / 55 (12) | 23 / 33 / 33 / 33 (12) | 28 / 62 / 62 / 62 (12) | 27 / 61 / 61 / 61 (12) |
| continuous fit of a patch: iterations | 7 / 13 / 15 / 15 (40) | 8 / 11 / 12 / 12 (56) | 8 / 11 / 12 / 12 (32) | 7 / 9 / 11 / 11 (32) | 5 / 8 / 8 / 8 (8) |
| continuous fit of a patch: evaluations | 20 / 34 / 41 / 41 (40) | 16 / 30 / 34 / 34 (56) | 19 / 35 / 44 / 44 (32) | 19 / 32 / 34 / 34 (32) | 17 / 27 / 27 / 27 (8) |

| Ends of the solves | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| global frame solve | FACTR 80, PGTOL 16 | FACTR 241, PGTOL 29 | FACTR 196, PGTOL 20 | FACTR 100, PGTOL 8 | FACTR 188, PGTOL 12 |
| patch frame solve | ABNORMAL 3, FACTR 33931, PGTOL 2474 | ABNORMAL 4, FACTR 72143, PGTOL 4857 | ABNORMAL 17, EVALS 3, FACTR 66881, PGTOL 7457 | ABNORMAL 5, FACTR 32411, PGTOL 3170 | FACTR 13649, PGTOL 801 |
| evolution | MAXITS 12 | MAXITS 12 | MAXITS 12 | MAXITS 12 | MAXITS 12 |
| continuous fit of a bin | FACTR 12 | FACTR 10, PGTOL 2 | FACTR 11, PGTOL 1 | FACTR 12 | FACTR 10, PGTOL 2 |
| continuous fit of a patch | FACTR 40 | FACTR 56 | FACTR 32 | FACTR 32 | FACTR 8 |

| Seconds at one thread, two movies | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| six evolutions a micrograph | 2.261 | 2.748 | 2.161 | 2.214 | 2.774 |
| six continuous fits a micrograph | 0.447 | 0.368 | 0.335 | 0.417 | 0.500 |
| the evolutions' share of the two | 83.5% | 88.2% | 86.6% | 84.1% | 84.7% |
| the patches' fits (thread-seconds) | 0.925 | 1.310 | 0.718 | 0.628 | 0.180 |

What they say: a frame's solve takes a median of 11 to 13 evaluations in a patch and 16 to 24 at the 95th
percentile (the start of the motion rounds' bound); at most 17 of 74,358 solves a list end abnormally in the
line search and 3 on the bound of evaluations. Half or more of the patches run the discrete stage to its bound
of 10 on S20 and the continuous outer loop to its bound of 5 on B, S20 and S40. Every evolution runs its 400
trials: the tolerance never ended one on these ten micrographs, so the 503 evaluations a bin are a constant,
of which a median of 458 to 472 are scored. A bin's continuous fit takes 33 to 62 evaluations at the 95th percentile, a
patch's 27 to 35 (the start of the CTF rounds' bound). At one thread the six evolutions are 84 to 88 % of the
refinement's seconds.

**The spread and the baselines.** The base at `nthr=1`, seeds 1, 2 and 3, on the scientific block of each list
(`keep/runs/base_<list>_sci_s<seed>_t1`; the seed 1 runs are kept whole as the base side of every later
comparison). Frozen before any edit of Fortran in `keep/frozen/baseline_<list>.json` (read-only, checksums in
`keep/frozen/SHA256.txt`), which is the file `--within` reads. Each cell is the spread, the largest difference
between two seeds, then the tolerance, the larger of the floor and twice the spread; **w** marks a tolerance
above the cap. Shifts in scaled pixels, defoci in microns, `ctfres` in shells of the 512 box.

| Field (floor, cap) | B 1 | B 2 | R 1 | R 2 | S20 1 | S20 2 | S40 1 | S40 2 | C 1 | C 2 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `drift_px` (0.05, 0.2) | 0.0304 / 0.0608 | 0.00205 / 0.05 | 0.00735 / 0.05 | 0.00516 / 0.05 | 0.0103 / 0.05 | 0.0141 / 0.05 | 0.0205 / 0.05 | 0.0115 / 0.05 | 0.00563 / 0.05 | 0.00309 / 0.05 |
| `local_px` (0.05, 0.2) | 0.346 / 0.692 **w** | 0.846 / 1.69 **w** | 0.08 / 0.16 | 2.54 / 5.07 **w** | 3.39 / 6.78 **w** | 8.81 / 17.6 **w** | 4.7 / 9.4 **w** | 4.84 / 9.67 **w** | 1.14 / 2.28 **w** | 0.332 / 0.664 **w** |
| `local_rms_px` (0.05, 0.2) | 0.0534 / 0.107 | 0.144 / 0.288 **w** | 0.00909 / 0.05 | 0.192 / 0.383 **w** | 0.448 / 0.896 **w** | 0.983 / 1.97 **w** | 0.395 / 0.791 **w** | 0.748 / 1.5 **w** | 0.128 / 0.257 **w** | 0.0351 / 0.0702 |
| `export_px` (0.05, 0.2) | 0.439 / 0.877 **w** | 0.96 / 1.92 **w** | 0.323 / 0.647 **w** | 3.17 / 6.34 **w** | 4.25 / 8.51 **w** | 9.33 / 18.7 **w** | 3.92 / 7.85 **w** | 7.09 / 14.2 **w** | 4.37 / 8.74 **w** | 0.495 / 0.989 **w** |
| `export_rms_px` (0.05, 0.2) | 0.0844 / 0.169 | 0.164 / 0.327 **w** | 0.071 / 0.142 | 0.673 / 1.35 **w** | 0.921 / 1.84 **w** | 1.79 / 3.57 **w** | 0.429 / 0.859 **w** | 1.38 / 2.76 **w** | 1.28 / 2.55 **w** | 0.105 / 0.21 **w** |
| `total_px` (0.05, 0.2) | 0.346 / 0.692 **w** | 0.847 / 1.69 **w** | 0.0781 / 0.156 | 2.54 / 5.08 **w** | 3.38 / 6.76 **w** | 8.8 / 17.6 **w** | 4.68 / 9.37 **w** | 4.83 / 9.66 **w** | 1.14 / 2.28 **w** | 0.332 / 0.664 **w** |
| `total_rms_px` (0.05, 0.2) | 0.052 / 0.104 | 0.144 / 0.288 **w** | 0.00908 / 0.05 | 0.192 / 0.384 **w** | 0.448 / 0.895 **w** | 0.982 / 1.96 **w** | 0.395 / 0.79 **w** | 0.748 / 1.5 **w** | 0.128 / 0.257 **w** | 0.0351 / 0.0701 |
| `raw_patch_px` (0.05, 0.2) | 9.71 / 19.4 **w** | 32.1 / 64.2 **w** | 9.49 / 19 **w** | 29.1 / 58.1 **w** | 41.7 / 83.5 **w** | 37 / 74.1 **w** | 29.9 / 59.9 **w** | 23.3 / 46.7 **w** | 32.3 / 64.5 **w** | 6.37 / 12.7 **w** |
| `mean_um` (0.001, 0.02) | 3.73e-05 / 0.001 | 0.000275 / 0.001 | 8.82e-06 / 0.001 | 0.000302 / 0.001 | 0.00162 / 0.00324 | 0.000954 / 0.00191 | 0.000304 / 0.001 | 0.000593 / 0.00119 | 0.000273 / 0.001 | 0.000346 / 0.001 |
| `astig_cos_um` (0.001, 0.02) | 0.000389 / 0.001 | 0.000851 / 0.0017 | 0.000237 / 0.001 | 0.000304 / 0.001 | 0.00107 / 0.00214 | 0.00186 / 0.00372 | 0.000819 / 0.00164 | 0.000958 / 0.00192 | 0.00464 / 0.00929 | 0.00119 / 0.00238 |
| `astig_sin_um` (0.001, 0.02) | 0.000219 / 0.001 | 0.000191 / 0.001 | 4.1e-05 / 0.001 | 0.00101 / 0.00203 | 0.00853 / 0.0171 | 0.00533 / 0.0107 | 0.00107 / 0.00215 | 0.00311 / 0.00622 | 0.00173 / 0.00346 | 0.000695 / 0.00139 |
| `major_grid_um` (0.001, 0.02) | 0.0161 / 0.0322 **w** | 0.00327 / 0.00655 | 0.000467 / 0.001 | 0.00323 / 0.00646 | 0.012 / 0.024 **w** | 0.0329 / 0.0658 **w** | 0.00649 / 0.013 | 0.00893 / 0.0179 | 0.00609 / 0.0122 | 0.00117 / 0.00234 |
| `minor_grid_um` (0.001, 0.02) | 0.00206 / 0.00413 | 0.00187 / 0.00374 | 0.000258 / 0.001 | 0.00119 / 0.00237 | 0.014 / 0.028 **w** | 0.0165 / 0.0329 **w** | 0.0175 / 0.0351 **w** | 0.0115 / 0.023 **w** | 0.00679 / 0.0136 | 0.00154 / 0.00307 |
| `phase_rad` (0.05, 0.5) | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 |
| `weights` (0.05, 0.5) | 0.000193 / 0.05 | 1.09e-05 / 0.05 | 0.000806 / 0.05 | 0.000783 / 0.05 | 0.00339 / 0.05 | 4.05e-05 / 0.05 | 0.0173 / 0.05 | 2.97e-05 / 0.05 | 0.000927 / 0.05 | 0.000604 / 0.05 |
| `intg_rms` (0.13, 0.5) | 0.118 / 0.235 | 0.266 / 0.531 **w** | 0.0195 / 0.13 | 0.306 / 0.611 **w** | 0.496 / 0.993 **w** | 0.604 / 1.21 **w** | 0.342 / 0.684 **w** | 0.581 / 1.16 **w** | 0.32 / 0.64 **w** | 0.0359 / 0.13 |
| `ctfres` (1, 3) | 0 / 1 | 1.86 / 3.72 **w** | 0 / 1 | 0 / 1 | 9.3 / 18.6 **w** | 17.7 / 35.3 **w** | 3.72 / 7.44 **w** | 16.7 / 33.5 **w** | 21 / 42 **w** | 3 / 6 **w** |
| `ctfcc` (0.01, 0.1) | 4.57e-05 / 0.01 | 0.000318 / 0.01 | 1.57e-05 / 0.01 | 0.000668 / 0.01 | 0.00131 / 0.01 | 0.00284 / 0.01 | 0.000187 / 0.01 | 0.00187 / 0.01 | 0.00048 / 0.01 | 0.000149 / 0.01 |
| `icefrac` (0.01, 0.1) | 0.00462 / 0.01 | 0.0039 / 0.01 | 0.000111 / 0.01 | 0.0048 / 0.01 | 0.032 / 0.0639 | 0.0138 / 0.0275 | 0.0119 / 0.0237 | 0.0218 / 0.0435 | 0.0411 / 0.0823 | 0.0004 / 0.01 |
| poorest `ctfres` (shells) | 129.2 | 183.1 | 194.3 | 142.2 | 185.0 | 216.6 | 185.0 | 212.9 | 216.0 | 226.0 |

- B 1: `20170629_00021_frameImage.tiff`: accepted=T patches=12x13 box=216x200 searched=156
- B 2: `20170629_00022_frameImage.tiff`: accepted=T patches=12x13 box=216x200 searched=156
- R 1: `FoilHole_23266250_Data_23265032_23265034_20220523_171524_fractions.tiff`: accepted=T patches=17x12 box=216x216 searched=204
- R 2: `FoilHole_23266293_Data_23264062_23264064_20220523_175548_fractions.tiff`: accepted=T patches=17x12 box=216x216 searched=204
- S20 1: `FoilHole_13477770_Data_13474096_26_20231213_160343_EER.eer`: accepted=T patches=11x11 box=216x216 searched=121
- S20 2: `FoilHole_13483261_Data_13474096_7_20231213_172123_EER.eer`: accepted=T patches=6x6 box=384x384 searched=157
- S40 1: `FoilHole_13477770_Data_13474096_26_20231213_160343_EER.eer`: accepted=T patches=11x11 box=216x216 searched=121
- S40 2: `FoilHole_13483261_Data_13474096_7_20231213_172123_EER.eer`: accepted=T patches=6x6 box=384x384 searched=157
- C 1: `May08_03.05.02.bin.mrc`: accepted=T patches=6x6 box=208x200 searched=36
- C 2: `May08_03.13.02.bin.mrc`: accepted=T patches=6x6 box=208x200 searched=36

Wide (twice the spread above the cap), by field: `local_px` on B 1, B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `local_rms_px` on B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1; `export_px` on B 1, B 2, R 1, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `export_rms_px` on B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `total_px` on B 1, B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `total_rms_px` on B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1; `raw_patch_px` on B 1, B 2, R 1, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `major_grid_um` on B 1, S20 1, S20 2; `minor_grid_um` on S20 1, S20 2, S40 1, S40 2; `intg_rms` on B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1; `ctfres` on B 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2.
Never wide: `drift_px`, `mean_um`, `astig_cos_um`, `astig_sin_um`, `phase_rad`, `weights`, `ctfcc`, `icefrac`.

Every movie showed one patch decision in its three seeds; the second movie of S takes the retry on the halved
grid in every seed. The fields marked wide are not shown by the gallery on that movie: a candidate is still
held to the tolerance, and the truth rule carries the field. On the shifts that is nearly every movie: two
seeds of the base differ by 6 to 42 px in a raw patch shift and by 0.3 to 9 px in the fitted field on the
reader's grid, where R's first movie alone stays under 0.1 px. The global drift, the frame weights, the mean
defocus, both components of the astigmatism, `ctfcc` and the ice fraction are never wide: the gallery judges
those on all ten movies. As section 6 says, this spread is the method's sensitivity to its draws and would hide
a summation-order effect of pixels.

**The thread rule on the base.** `--thread-identity`, seed 1, `nthr=1` against `nthr=30`, on the scientific
block (`keep/runs/base_<list>_sci_s1_t30`, tables in `keep/tables/thread_base_<list>.csv`): status 1 on every
list, as expected. All six products differ on all ten movies. The size of the differences:

| Movie | status | changed products | `raw_patch_px` | `drift_px` | `weights` | `local_px` | `export_px` | `total_px` | `mean_um` | `astig_cos_um` | `astig_sin_um` | `ctfres` | `ctfcc` | `major_grid_um` | `intg_max` | `intg_rms` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B 1 | 1 | 6 of 6 | 7.6 | 0 | 0 | 0.33 | 0.388 | 0.33 | 1.6e-05 | 0.000285 | 4.93e-05 | 0 | 5.94e-05 | 0.000652 | 0.0627 | 0.07 |
| B 2 | 1 | 6 of 6 | 18.9 | 0 | 0 | 0.546 | 0.726 | 0.546 | 0.000177 | 0.000217 | 0.000906 | 1.86 | 0.000192 | 0.00182 | 0.0858 | 0.278 |
| R 1 | 1 | 6 of 6 | 3.74 | 0 | 0 | 0.0562 | 0.318 | 0.0562 | 2.5e-06 | 1.99e-05 | 9.32e-06 | 0 | 1.36e-05 | 0.000374 | 0.00249 | 0.0158 |
| R 2 | 1 | 6 of 6 | 29.1 | 0 | 0 | 2.01 | 1.98 | 2.01 | 0.000127 | 0.000112 | 0.000498 | 0 | 0.000275 | 0.00221 | 0.00502 | 0.258 |
| S20 1 | 1 | 6 of 6 | 32.3 | 0 | 0 | 2.47 | 3.68 | 2.47 | 5.36e-05 | 0.000656 | 0.00204 | 5.58 | 0.00164 | 0.00715 | 0.177 | 0.425 |
| S20 2 | 1 | 6 of 6 | 42.7 | 0.0113 | 3.17e-05 | 15.7 | 6.69 | 15.7 | 0.0015 | 0.00506 | 0.00271 | 1.86 | 0.000362 | 0.0281 | 0.212 | 0.684 |
| S40 1 | 1 | 6 of 6 | 28 | 0 | 0 | 4.8 | 5.29 | 4.8 | 0.000261 | 0.000216 | 0.0011 | 0.93 | 0.000182 | 0.00196 | 0.407 | 0.341 |
| S40 2 | 1 | 6 of 6 | 39.1 | 0.0107 | 2.59e-05 | 7.15 | 8.18 | 7.16 | 3.79e-05 | 0.000665 | 0.000102 | 4.65 | 0.000379 | 0.00761 | 0.376 | 0.511 |
| C 1 | 1 | 6 of 6 | 5.51 | 0 | 0 | 0.557 | 0.304 | 0.557 | 1.9e-05 | 0.000419 | 0.000321 | 1 | 0.000152 | 0.00177 | 0.168 | 0.115 |
| C 2 | 1 | 6 of 6 | 8.27 | 0.007 | 0.00149 | 0.346 | 0.388 | 0.346 | 0.000277 | 0.000767 | 0.000626 | 4 | 8.8e-06 | 0.00113 | 0.131 | 0.0509 |

On the first movie of every list the global drift and the frame weights are the same at both thread counts
(the global alignment draws on one thread), and everything after the patch search differs; on the second movie
the drift differs too on S20, S40 and C, by 0.007 to 0.011 px, and not on B and R: why is Phase 1's to find.
The differences between two thread counts are of the size of the differences
between two seeds.

**`quiet` on the machine.** Positive case: the four timed runs of R, all cores, one after the other, each
qualified: 0.14 cores used outside in the 60 s before each, 0.31 to 0.33 on average during it, no swap-outs
(`keep/runs/prof_R_<n>a/quiet.txt`). All 20 runs of the profiles qualified, two of them at the second attempt:
`prof_B_1a` was refused at 2.45 cores (this run's own instrument build was still running, a mistake of the run's
ordering) and `prof_S40_3a` at 1.77 cores (not this run's work); each slot was run again and the refused runs
are not among the four. Negative case: one run of C beside four `yes > /dev/null` loops that the script started
and stopped: 4.94 cores before, 4.62 during, status 75 (`keep/runs/quiet_negative_C/quiet.txt`). Observed, for
the later blocks: during a short all-core list the measure sits at 0.6 to 1.05 cores on a machine with nothing
else running, of which `mediaanalysisd` of macOS takes up to one core (`keep/tools/outside_diag.py`); the limit
of 1.5 leaves little above that.

**The profiles and the floors.** The base without instruments, `nthr=30`, seed 1, the timing block of five
movies, each run under `quiet`: B, R, S20, S40, C, then in reverse, and both once more
(`keep/tools/p0_profiles.sh`, `keep/runs/prof_<list>_<n><attempt>`, the four quiet runs a list; load 2.3 to 14.6,
recorded in each `run_info.txt`). The floor of a quantity is the largest difference among its four runs. Both
tables are frozen in `keep/frozen/time_floors.json` (read-only), for the reader's columns and for every timer
of the three records summed over the movies; `keep/tables/profiles.md` has the four runs of each.

| Step: mean of four runs (floor), seconds, five movies | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| command wall | 17.157 (1.040) | 62.718 (2.780) | 25.230 (2.960) | 15.332 (1.250) | 7.635 (0.190) |
| worker seconds (`worker_s`) | 16.826 (1.029) | 61.798 (2.733) | 24.845 (2.768) | 15.012 (1.256) | 7.522 (0.193) |
| input (`input_s`) | 3.612 (0.737) | 26.510 (2.818) | 3.318 (2.624) | 1.993 (1.064) | 0.260 (0.160) |
| of it: frame reading | 3.223 (0.738) | 22.660 (2.795) | 1.471 (2.582) | 0.540 (1.028) | 0.173 (0.168) |
| of it: EER decoding | 0.000 (0.000) | 0.000 (0.000) | 0.950 (0.038) | 0.687 (0.069) | 0.000 (0.000) |
| transform and crop (`crop_s`) | 1.367 (0.021) | 11.399 (0.039) | 5.525 (0.068) | 2.922 (0.068) | 0.247 (0.008) |
| global discrete search | 0.607 (0.012) | 1.484 (0.008) | 0.354 (0.018) | 0.162 (0.005) | 0.124 (0.005) |
| global continuous search | 0.386 (0.040) | 2.668 (1.618) | 0.591 (0.042) | 0.322 (0.005) | 0.295 (0.014) |
| frame shift (`shift_s`) | 0.010 (0.001) | 0.034 (0.004) | 0.017 (0.005) | 0.010 (0.001) | 0.005 (0.001) |
| frames to real space (`inverse_s`) | 0.617 (0.014) | 0.716 (0.005) | 0.768 (0.011) | 0.390 (0.012) | 0.102 (0.003) |
| patch search (`patch_search_s`) | 3.034 (0.138) | 9.267 (0.086) | 7.978 (0.095) | 3.548 (0.626) | 1.375 (0.019) |
| patch polynomial fit | 0.064 (0.002) | 0.083 (0.006) | 0.104 (0.004) | 0.076 (0.015) | 0.053 (0.002) |
| sum for the CTF (`plain_s`) | 0.148 (0.003) | 0.371 (0.004) | 0.257 (0.007) | 0.140 (0.005) | 0.114 (0.003) |
| dose weighting (`dose_s`) | 1.304 (0.050) | 1.640 (0.012) | 0.000 (0.000) | 0.000 (0.000) | 0.232 (0.008) |
| weighted sum (`weighted_s`) | 0.152 (0.005) | 0.371 (0.002) | 0.255 (0.002) | 0.141 (0.003) | 0.103 (0.003) |
| the three sums (`combined_sums_s`) | 1.604 (0.057) | 2.383 (0.012) | 0.512 (0.008) | 0.281 (0.005) | 0.449 (0.007) |
| power spectra (thumbnail) | 0.532 (0.014) | 0.642 (0.009) | 0.530 (0.025) | 0.530 (0.011) | 0.497 (0.015) |
| motion correction (`motion_s`) | 12.783 (0.961) | 57.671 (2.775) | 20.971 (2.694) | 11.118 (1.203) | 3.998 (0.156) |
| CTF: tile spectra | 0.069 (0.002) | 0.096 (0.001) | 0.066 (0.004) | 0.067 (0.006) | 0.031 (0.001) |
| CTF: grid search | 0.000 (0.000) | 0.000 (0.000) | 0.000 (0.000) | 0.000 (0.000) | 0.000 (0.000) |
| CTF: refinement (six bins) | 3.252 (0.036) | 3.275 (0.033) | 3.166 (0.049) | 3.190 (0.095) | 3.112 (0.022) |
| CTF: patch refinement | 0.279 (0.046) | 0.262 (0.046) | 0.259 (0.054) | 0.253 (0.038) | 0.185 (0.044) |
| CTF fit (`ctf_s`) | 4.037 (0.073) | 4.120 (0.047) | 3.868 (0.072) | 3.888 (0.105) | 3.521 (0.037) |
| the sums' share of `motion_s` | 0.126 | 0.041 | 0.025 | 0.025 | 0.112 |
| worker peak RSS (GB), four runs | 3.65, 3.74, 3.81, 3.83 | 26.71, 26.64, 26.62, 26.65 | 11.00, 10.86, 11.03, 10.96 | 7.06, 6.92, 7.03, 6.90 | 2.19, 2.42, 2.14, 2.44 |

| Patch search by the aligner's steps, share of its thread-seconds (mean of four) | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| thread-seconds of the search | 88.136 s | 268.123 s | 220.019 s | 99.621 s | 32.748 s |
| patch window gathering | 27.6% | 33.0% | 30.6% | 31.6% | 27.4% |
| patch frame cropping | 39.4% | 40.5% | 35.8% | 37.6% | 43.9% |
| patch frame shifting | 0.6% | 0.5% | 1.1% | 0.9% | 0.8% |
| patch reference sum | 0.2% | 0.2% | 0.5% | 0.4% | 0.4% |
| patch discrete search | 5.2% | 4.4% | 10.7% | 7.9% | 8.7% |
| patch expanded transforms | 0.9% | 0.9% | 1.0% | 0.9% | 1.4% |
| patch continuous search | 13.0% | 9.2% | 14.7% | 13.1% | 15.0% |

| CTF work of a list (five movies), four runs | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| grid scores | 1000, 1000, 1000, 1000 | 1000, 1000, 1000, 1000 | 1000, 1000, 1000, 1000 | 1000, 1000, 1000, 1000 | 1000, 1000, 1000, 1000 |
| evolution scores | 13257, 13210, 13095, 13230 | 13825, 13776, 13688, 13691 | 13191, 13012, 13115, 12449 | 12865, 13002, 13292, 13521 | 13133, 13066, 13166, 12989 |
| continuous evaluations | 3107, 3136, 3068, 3122 | 3057, 3089, 3271, 3279 | 2644, 2724, 2552, 2596 | 2562, 2825, 2324, 2318 | 1043, 1075, 1043, 1051 |
| patch continuous outer iterations (motion) | 3828, 3822, 3828, 3826 | 3834, 3843, 3840, 3837 | 3466, 3470, 3465, 3467 | 3085, 3342, 3215, 3211 | 694, 696, 698, 696 |

What this machine's rows say, against the M2's of section 1:

- R is input: 26.5 of 61.8 worker seconds, 22.7 of them reading the TIFF frames (outside this plan); 11.4
  transform and crop the native frames, 9.3 are the patch search and 4.1 the CTF fit. On S20 the patch search (8.0 s) and the
  transform and crop (5.5 s) lead; on B the patch search, the CTF fit and the reading are of one size.
- Inside the patch search, gathering the patch windows and cropping their transforms are 66 to 74 % of the
  thread-seconds; the discrete and the continuous stage together are 14 to 25 %. The per-patch objects cost
  more than the search they serve.
- The CTF fit is 3.5 to 4.1 s a list whatever the micrograph's size, 3.1 to 3.3 s of it the six bins'
  refinement: on C that is 47 % of the worker's seconds, on B 24 %.
- The sums are 2.5 to 12.6 % of the motion time (reported, it decides nothing): the dose weighting's two
  transforms a frame are most of it on B and R, and the two warps are 0.2 to 0.7 s a list.
- The floors: most step timers repeat within 0.01 to 0.14 s. Two do not: S40's patch search (0.63 s; its
  outer iterations differ from run to run at 30 threads) and R's global continuous search (3.47 s in two runs,
  1.86 s in the other two). The worker's seconds repeat only within 1.0 to 2.8 s on the lists that read large
  files, because the reading's seconds move by as much. A step is judged on its own timer, as section 6 says.

**The arrays.** Sizes read from the instrumented base on the first movie of each list (first patch grid) and
the records; bytes computed. An `image` of `nx x ny` holds `(nx/2+1) * ny` complex values and is real or
Fourier in place. Float32 is 4 bytes, complex float32 8.

| List | native | frames | scaled | patch grid, try 1 | patch box | cropped patch | band rectangle | in band | window | global: cropped, band |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B | 3710 x 3838 | 24 | 2526 x 2612 | 12 x 13 = 156 | 216 x 200 | 120 x 112 | 57 x 113 | 4978 | +-7 | 1486 x 1536, 657 x 1313 (676572 in band) |
| R | 11520 x 8184 | 54 | 3588 x 2550 | 17 x 12 = 204 | 216 x 216 | 120 x 120 | 57 x 113 | 4978 | +-3 | 1944 x 1382, 934 x 1867 (1368223 in band) |
| S20 | 4096 x 4096 | 54 | 2306 x 2306 | 11 x 11 = 121 | 216 x 216 | 120 x 120 | 57 x 113 | 4978 | +-6 | 1296 x 1296, 600 x 1199 (564150 in band) |
| S40 | 4096 x 4096 | 27 | 2306 x 2306 | 11 x 11 = 121 | 216 x 216 | 120 x 120 | 57 x 113 | 4978 | +-6 | 1296 x 1296, 600 x 1199 (564150 in band) |
| C | 1240 x 1200 | 50 | 1240 x 1200 | 6 x 6 = 36 | 208 x 200 | 128 x 124 | 63 x 125 | 6092 | +-12 | 750 x 726, 373 x 745 (217689 in band) |

Gigabytes (1e9 bytes) of each array as one contiguous batch, all rows of a movie:

| List | native movie | scaled frames | their half spectra | patch rectangle | its half spectra | band rows | shifted rows | references | correlation maps | their half spectra | rows (patches x frames) | bytes a row, all row arrays |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B | 1.37 | 0.633 | 0.634 | 0.647 | 0.653 | 0.149 | 0.149 | 0.149 | 0.201 | 0.205 | 3744 | 575088 |
| R | 20.37 | 1.976 | 1.977 | 2.056 | 2.075 | 0.439 | 0.439 | 0.439 | 0.635 | 0.645 | 11016 | 610608 |
| S20 | 3.63 | 1.149 | 1.150 | 1.219 | 1.231 | 0.260 | 0.260 | 0.260 | 0.376 | 0.383 | 6534 | 610608 |
| S40 | 1.81 | 0.574 | 0.575 | 0.610 | 0.615 | 0.130 | 0.130 | 0.130 | 0.188 | 0.191 | 3267 | 610608 |
| C | 0.30 | 0.298 | 0.298 | 0.300 | 0.302 | 0.088 | 0.088 | 0.088 | 0.114 | 0.116 | 1800 | 608576 |

| List | CTF box | tiles | tiles array (GB) | tile amplitudes (GB) | mask pixels | patches | patch spectra rows (GB) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| B | 512 | 90 | 0.094 | 0.094 | 53596 | 20 | 0.0043 |
| R | 512 | 126 | 0.132 | 0.132 | 53596 | 28 | 0.0060 |
| S20 | 512 | 81 | 0.085 | 0.085 | 53596 | 16 | 0.0034 |
| S40 | 512 | 81 | 0.085 | 0.085 | 53596 | 16 | 0.0034 |
| C | 512 | 16 | 0.017 | 0.017 | 71060 | 4 | 0.0011 |

The plan's figures for R hold: 17 x 12 patches of 216 x 216 and 54 frames are 2.06 GB as float32 and 2.08 GB
as half spectra, beside 20.37 GB of native frames and 1.98 GB of scaled ones. A row of the search is small once
it is cropped: 4,978 components in the band (6,092 on C) against 46,656 pixels of the patch.

Which are alive together today, from the code, at one thread:

1. `motion_correct_init`: all native frames, the gain image, and in `cure_outliers` a sum and a mask of the
   native size; then the reduction, in which a native frame is freed as soon as its scaled frame is made.
2. From there to the movie's release: the scaled frames, real or half spectrum in place, never both.
3. The global alignment: beside them two cropped images a frame and a reference (discrete), freed before
   three `ft_expanded` a frame over the band rectangle (complex and mask, 12 bytes a component) and a
   double-complex product a frame (16 bytes).
4. The patch search: a thread holds one patch at a time, its frames as images, two cropped images a frame, then
   the three `ft_expanded` and the product a frame; 30 threads hold 30 patches.
5. The sums: the scaled frames and two micrographs; the CTF fit: the micrograph, one image a tile, the patch
   spectra.

| Peak of live host bytes (GB) | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| computed, the arrays above: where | 1.71, global continuous stage | 21.5, reading and repair | 3.83, reading and repair | 2.01, reading and repair | 1.02, global continuous stage |
| measured peak RSS, first movie, 1 thread | 2.69 | 22.74 | 6.30 | 3.55 | 1.21 |
| measured peak RSS, five movies, 30 threads | 3.83 | 26.71 | 11.03 | 7.06 | 2.44 |

The measured peak is the process's high-water mark and holds what the count leaves out: the reader's and the
EER decoder's buffers (S is 1.5 and 2.5 GB above its count), the plans, the per-thread objects and the pages
the allocator keeps after a free. The native movie is the host's in this plan and after it.

What a device would hold, apart from that: the scaled frames and their half spectra (B 1.27, R 3.95, S20 2.30,
S40 1.15, C 0.60 GB), one batch of the reduction or one batch of the search, and two micrographs; never a
native movie.

The rows of a batch (rule 5.2). A batch is bounded at 4 GiB (4,294,967,296 bytes): about a sixteenth of the
memory free on this machine at the launch (68.3 GB) and a twenty-fourth of its 96 GB. Counted against it are all the
row arrays of the table as if alive together (the patch rectangle, its half spectra, the band rows, the
shifted rows, the references, the correlation maps and their half spectra): 575,088 to 610,608 bytes a row. A
batch holds whole patches, `floor(bound / (frames * bytes a row))` of them:

| | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| patches a batch may hold | 311 | 130 | 130 | 260 | 141 |
| patches of the movie, batches | 156, one | 204, two (130 and 74 with 56 padded) | 121, one | 121, one | 36, one |
| rows of a batch | 3,744 | 7,020 | 6,534 | 3,267 | 1,800 |
| native frames a batch of the reduction (native real, its half spectrum and the scaled half spectrum a frame) | 30: all 24 | 5: eleven batches | 27: two batches | 27: one | 240: all 50 |

A movie larger than the gallery's is cut by the same bound. Phase 2 counts the bytes of its own row arrays
against it, since it may not materialise every array of this table.

**The truth fixtures.** What exists and how well the base recovers it (`keep/runs/p0_units/`, all three suites
pass on the base: `unit_motion` 768 assertions, `unit_numerics suite=shift_search` 293, `unit_image suite=ctf` 99):

| Fixture | Plants | Asserts | The base recovers |
| --- | --- | --- | --- |
| `simple_motion_align_hybrid_tester`, `test_rectangular_tracks` | a drift of 0.47 and -0.31 px a frame on one noise image, 13 frames, 160 x 94, 94 x 160 and 96 x 96, no random start, no fit over time | 0.03 px from zero, 2e-4 px from the truth | 2.5e-5, 3.5e-5 and 1.2e-4 px from zero; 2.4e-7 px from the truth (read with a print in a copy of the tester, `keep/truth_print.patch`) |
| `simple_ftexp_shsrch_tester`, `test_optimiser` | 100 shifts within 5 px of a disc in 32 x 32 | 0.05 px, correlation 0.999 | L-BFGS-B 1.4e-6 px in 12.3 evaluations a solve; the `'lm'` solver 3.3e-4 px in 3.6 |
| `simple_ctf_estimate_cost_tester`, `test_cont_solver_comparison` | a noise-free spectrum on the mask, defoci 2.0 and 2.3 microns, angle 27 degrees, phase 0, eight starts within 0.02 microns and 5 degrees | only that the solves ran | L-BFGS-B: mean defocus error 0.00163, largest 0.00169 microns in 40.6 evaluations; `'lm'`: 0.00150 and 0.00169 in 26.6 |
| `simple_motion_model_tester`, `test_refit_polynomial_known_coefficients` | 18 coefficients on 129 x 97, 3 x 3 patches, 7 frames, as offsets | 1e-10 | the refit only: no frames, no search |

No fixture yet for: an 18-term field recovered from frames by the patch search on a non-square grid; a frame
at rest against the first reference that has to move once its neighbours have; spectra with a defocus gradient
across the patches fitted by `ctf_estimate_fit`, at a fixed phase and with a fitted phase that is not zero.
`ctf_estimate_fit%new` takes no `parameters` object, so a tester can drive the base's fit on a simulated
micrograph. Phase 2 and Phase 4 write these and run them against the base's code first.

The truth margins, set here and frozen: 0.02 px for a shift, the plan's guess, which is 60 times what the two
solvers differ by on the pair fixture and under decision 12's floor of 0.05 px; 0.001 microns for a defocus,
a component of the astigmatism and a patch's defocus, and 0.05 rad for a fitted phase: decision 12's floors,
because the plan's guess of 0.005 microns is above what decision 12 lets two correct implementations differ
by, and the two solvers differ by at most 0.00013 microns on the one fixture there is. Where a fixture draws,
the base's recovery is its largest error over seeds 1, 2 and 3, so that the margin is not spent on the base's
own sensitivity to its draws.

**Exit.**

- The gates pass: Release and Debug with their fast gates, `scripts/check_tree.sh`.
- The tables: above, with their files under `keep/tables/` and `keep/frozen/`.
- The baselines with their tolerances and the fields marked wide: the table above and
  `keep/frozen/baseline_<list>.json`.
- The floors of the time rule: the table above and `keep/frozen/time_floors.json`.
- The start of decision 4's bounds: the instrumented base's distributions; the bounds themselves are Phase 2's
  and Phase 4's.
- The rows of a batch and the sums' share: above.
- The readers' three modes, their cases and plants; the repeat; the thread rule shown to fail on the base;
  `quiet` shown both ways: above.
- Changed in the repository: `scripts/tools/preprocess_compare.py`, `scripts/tools/preprocess_bench.py`,
  `scripts/tests/test_preprocess_bench.py`, `docs/guides/preprocess_bench.md` and this plan.

What it means, in short: the base repeats itself at one thread and not across thread counts or seeds; the
gallery can judge the drift, the weights and the CTF's values of a candidate, and not its local shifts, which
the truth fixtures have to carry; and on this machine the patch search spends two thirds of its threads on
building per-patch objects and the CTF fit most of its seconds in six evolutions of 400 dependent trials.

### Phase 1, the same bytes at any thread count (2026-12-29, M5 Ultra, DONE after a stop and ruling R21)

Every exit item is met. The phase stopped once: under the three-seed baselines of Phase 0 the quality rule
returned 1 on S20, and the unchanged base failed the same rule against itself. The maintainer ruled a baseline
of six seeds (R21), under which the rule returns 0 on every list; the measurement, the ruling's application and
the new baselines, which supersede the table of Phase 0's entry, are below. Paths are under the run directory
`/Users/hael/agent_runs/preprocess_batched`; `keep/` is its `scratch/keep/`.

**What changed.**

- *Keyed draws (decision 7).* `simple_rnd` gained the program `RND_PROG_MOTION`, the passes `RND_PASS_REPAIR`,
  `RND_PASS_GLOBAL`, `RND_PASS_PATCH` and `RND_PASS_RETRY`, the families `RND_FAM_START_SHIFT` and
  `RND_FAM_REPAIR`, and three procedures: `rnd_seed_if_given` (the run's seed when `SIMPLE_SEED` is set, one
  constant otherwise: ruling R17, applied here for the first time), `rnd_lane` (a 64-bit hash folded into one field
  of a key) and `rnd_keyed_gasdev` (the bounded normal of the repair, each attempt from its own two ordinals).
  The fields of `rnd_key`, as its table in `simple_rnd` says:

  | Field | start shift (`RND_FAM_START_SHIFT`) | repaired pixel (`RND_FAM_REPAIR`) |
  | --- | --- | --- |
  | `seed` | the run's seed if given, else the constant | the same |
  | `scope` | motion, and the pass: whole frames, first patch grid, retry | motion, the repair |
  | `iteration` | the movie: `rnd_lane` of the hash of its file name without the folder | the same |
  | `particle` | the frame | the frame |
  | `reference` | the patch, 0 for the whole frames | the pixel's place in the frame |
  | `ordinal` | the axis, 1 or 2 | the uniforms of the attempts: 2a-1 and 2a for attempt a |

  `string%to_fnv1a_int64` is the hash as an integer; `to_fnv1a_hash64` formats it, and no second hash was
  written. `motion_align_hybrid%set_rand_init_shifts` takes the scope and the patch; `motion_patched%correct`
  takes the scope of its pass; `simple_motion_correct` reads the seed and the movie once a movie in serial code
  and keys the repair in `cure_outliers`. No strategy, commander or iterator was edited.
- *Sums in fixed blocks.* `simple_math` gained `nsum_blocks` and `sum_block_range` (128 elements a block). The
  two CTF costs sum the mask's pixels in such blocks behind kernels on index ranges (`sums2D`, `fdf_sums`),
  the blocks added in order after the region. The 1D average of the resolution estimate is summed a row of the
  spectrum at a time (`shell_average`, `shell_row`, taken out of `calc_ctfres`), the tile spectra of the
  thumbnail a row of tiles at a time, and the patches' average correlation, which only the log shows, after
  the region.
- *Per-thread work arrays.* `gen_tiles` and `motion_correct_mic2spec` sized theirs by `nthr_glob`, so a forced
  team larger than that wrote through a null image: sized by `omp_get_max_threads()` now.
- *The readers.* The one-thread refusal of `preprocess_compare.py`, its test case and the guide's sentence are
  gone; the guide says that the thread count is free.
- *The policy.* `motion_correction_policy.md` states the keyed start shifts and the keyed repair (its row in the
  file table gained this phase, as did the two files that register a unit suite: `simple_commanders_test_class.f90`
  and `simple_test_ui_class.f90`, for the sub-suites `motion_correction` and `ctf_fit`).

**What the reading and the runs found.**

- The repeat of Phase 0 left no item: it passed.
- The reductions that could reach a product were the two CTF costs, the 1D average (`ctfres` only) and the
  tile spectra (the thumbnail only). `ft_expanded`'s production sums are serial; its one reduction
  (`corr_unnorm`) is called by its tester only and goes with the file in Phase 2: not changed.
- Plans: every image on the path that is made without `wthreads=.false.` has a threaded FFTW plan when the
  process has more than one thread (the sums, the micrograph of the CTF fit, the spectra). Their results did
  not depend on the count: the tile spectra, the fit with its resampled spectrum and all six products of the
  gallery are the same bytes at 1 and 30 threads. No plan was changed.
- Seeds: the only per-thread streams on the path were the two draw sites, now keyed. The evolution of the CTF
  fit draws on one thread after `seed_rnd` and repeats for one list in one order; across orders it does not
  (below), which is Phase 4's.
- A fused multiply-subtract: with the continuous cost's loop moved into a kernel the compiler fused
  `vec(1)*c - vec(2)*c`, which is no longer exactly zero at `dfx = dfy`; the angle's derivatives then did not
  vanish and the existing case `test_cont_isotropic_start` failed. The kernel takes the difference of the
  inputs, `(vec(1) - vec(2))*c`, which is exact.
- An out-of-bounds write of the base: a pixel for which the 1D average finds no shell (`get_shell` returns -1
  with a warning) was added at index -1. The gallery never takes that path; the row kernel leaves such a
  pixel out.
- Left as found, for the report: `moment_2d` of `simple_stat` (27 callers, outside the file table) sums by an
  OpenMP reduction, and `cure_outliers` takes its thresholds and the draws' deviation from it. Its results are
  float32 values of double sums, so a team moves them only where a rounding difference of the double sum
  crosses a float32 rounding boundary; ten movies at two thread counts did not show it. It is the one sum on
  the path whose grouping still follows the team. The extractor's own copy of the repair
  (`cure_outlier_coords`) still draws from the stream inside a parallel loop: extraction is outside this plan.

**Tester cases, each shown to fail on its plant.**

| Suite | Case | What it holds | Plant, and what failed |
| --- | --- | --- | --- |
| `unit_numerics suite=random_draws` | `test_keyed_gasdev` | the first attempt within the limits, from its own ordinals; mean and variance; a pixel's attempts move no other pixel's draw; a pixel is redrawn in every frame | every attempt from the same two ordinals: 192 assertions |
| | `test_seed_if_given` | the given seed, and one constant twice without a seed; the fold of a hash | the run's seed ignored: 1 assertion |
| `unit_numerics suite=math` | `test_sum_blocks` | the blocks cover the elements once, in order, with a fixed size | a block overlapping the next: 452 assertions |
| `unit_motion suite=motion_alignment` | `test_start_shift_draws` | an alignment of 13 noisy frames, bit for bit: the same for a key at teams of 1, 3 and 5 and after another movie; another movie of the same geometry, the retry's pass, the whole frames' pass, another patch and another seed each give another | the start shifts from the stream: 3 assertions, and the existing three-thread case |
| `unit_motion suite=motion_correction` (new) | `test_repair_draws` | a movie file with hot pixels in a corner, on an edge, alone and as a block, corrected as whole frames by the production entry: its repaired frames and its shifts are the serial bits at teams of 1, 3 and 5 and after another movie; the folder does not reach them; a second file of the same pixels and another name is repaired by other draws, which change no sound pixel and no median; a pixel is drawn anew in every frame | the repair and the start shifts from the stream: 7 assertions |
| | `test_tile_spectra_any_team` | the summed tile spectrum, bit for bit at teams of 1, 3 and 5 | the rows grouped by thread: 2 assertions |
| `unit_image suite=ctf` | `test_block_sums` | the 2D cost's sums and the continuous cost with its gradient and curvature are the serial bits at teams of 1 to 5; inside the case the same sums in a team's grouping differ between teams of 2 and 3 | the blocks added by a reduction: 10 assertions |
| `unit_image suite=ctf_fit` (new) | `test_shell_average_any_team` | the 1D average, bit for bit at teams of 1 to 5; inside the case the average in a team's grouping differs between teams of 2 and 3 | the rows added by a reduction: 4 assertions |
| | `test_fit_any_team` | a noise micrograph under a planted transfer function, fitted with its patches at teams of 1, 3 and 5: ten fitted numbers with the same bits | none catches: see below |

The plants are copies of the working tree under `keep/` (`keep/tools/p1_plants.sh`, `keep/p1_plant_A.patch`,
`keep/p1_plant_B.patch`, logs in `keep/runs/p1_plants/`); none is in the diff. `test_fit_any_team` passes under
both plants of the CTF sums: a fit's float32 results do not move when its double sums are regrouped, so the case
is a regression check of the whole fit and not the case of a sum, which the two cases with their own plants are.
The draws' cases of the exit are covered as follows: a seed given and absent (`test_seed_if_given`); one thread
and many, a worker's second movie, reversed order (`test_start_shift_draws`, `test_repair_draws`, and the
gallery in reverse below); the retry's own pass, two movies of one geometry, two passes
(`test_start_shift_draws`, `test_repair_draws`); two attempts of one pixel's repair, none moving another
pixel's draws (`test_keyed_gasdev`).

**Thread rule: met.** `--thread-identity`, seed 1, `nthr=1` against `nthr=30`, scientific block
(`keep/runs/p1c_<list>_sci_s1_t1` and `_t30`, `keep/tables/thread_p1c_<list>.csv`, `scratch/logs/p1c_thread.out`):
status 0 on B, R, S20, S40 and C. All six products of all ten movies are the same bytes. The tree was run
three times as it grew (`p1a` the first candidate, `p1b` with the 1D average in its kernel, `p1c` with the
block of 128 elements, the final tree): each passed the thread rule on every list, and each gave the bytes of
the one before (`--identity` status 0, `scratch/logs/p1b_rules.log`, `p1c_rules.log`).

**The lists in reverse order** (`keep/runs/p1b_<list>_sci_rev_s1_t30`, B, S40 and C; reported, on the tree before the
block's size changed, whose bytes the final tree gives): a movie's model,
`intg`, STAR file and thumbnail are the same bytes whether it is the first or the second of its list. Its CTF
text is not: the evolution's stream is seeded by the ordinal of the fit in the process, as the phase notes say,
and that is left to Phase 4's keyed draws.

**Suites and gates: met.** `unit_motion` 800 assertions, `unit_image` 1,060, `unit_numerics` 4,069
(`keep/runs/p1_units/`). Release and Debug rebuilt, fast gate 15 of 15 each, run again at the exit
(`scratch/logs/p1_exit_fast_gate_release.log`, `p1_exit_fast_gate_debug.log`); `scripts/check_tree.sh` passes
(`scratch/logs/p1_exit_check_tree.log`); the readers' test has 22 cases and fails on each of its 40 plants
(`scratch/logs/p1_reader_plants.log`).

**Time: reported, no gate of this phase.** Two time blocks, base, candidate, candidate, base on the timing
block of each list at 30 threads under `quiet` (`keep/tools/time_block.sh`, `time_table.py`; four slots of
forty were refused for outside work, at 1.7 to 2.6 cores, and run again). The first block, with a block of
1,024 elements, found the refinement of the six bins 0.11 to 0.16 s a list slower than the base on every list
(3 to 5 %, above its floor of 0.02 to 0.10 s; `keep/tables/time_block_p1.md`): the mask's 53,596 pixels made 53
blocks, which 30 threads share as two blocks or one. With 128 elements a block (`keep/tables/time_block_p1_final.md`):

| Seconds, five movies: base, candidate (mean of two), difference, floor | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| worker | 16.01, 16.07, +0.06, 1.03 | 60.23, 61.12, +0.89, 2.73 | 25.33, 25.04, -0.29, 2.77 | 14.77, 14.76, -0.01, 1.26 | 7.54, 7.50, -0.04, 0.19 |
| CTF fit | 3.97, 4.01, +0.04, 0.07 | 4.14, 4.12, -0.02, 0.05 | 3.70, 3.88, +0.18, 0.07 | 3.86, 3.90, +0.04, 0.10 | 3.51, 3.48, -0.04, 0.04 |
| of it: the six bins' refinement | 3.21, 3.24, +0.02, 0.04 | 3.28, 3.26, -0.02, 0.03 | 3.02, 3.17, +0.15, 0.05 | 3.17, 3.19, +0.02, 0.10 | 3.10, 3.09, -0.01, 0.02 |

No list's worker seconds are above the base's by their floor. The refinement is within its floor on four
lists. On S20 it is 0.15 s above: there the candidate's micrographs, which differ from the base's by the draws,
take 12,787 evolution scores against the base's 12,587 and 12,314, so the candidate does 2 to 4 % more work,
not the same work more slowly. The resolution estimate is 2 to 5 ms a list slower on B, S20 and C (a row of
shell sums a call); nothing else moved beyond what the draws explain.

**Quality rule under the three-seed baselines: status 1 on S20, and the base did not meet it either.** Candidate
at seed 1 against the base at seed 1 and the baselines Phase 0 froze, by `--within`
(`keep/tables/within_p1c_<list>.csv`, `scratch/logs/p1c_rules.log`):

| List | status | outside |
| --- | --- | --- |
| B | 0 | none |
| R | 0 | none |
| S20 | 1 | movie 1 `astig_cos_um` 0.002150 against 0.002138; movie 2 `icefrac` 0.0550 against 0.0275 |
| S40 | 0 | none |
| C | 0 | none |

The comparison was not run again to pass: the three trees give the same bytes and the same verdict. It was
diagnosed. On S20's second movie the fit has a correlation of 0.15 and almost no astigmatism (0.002 to 0.005
microns), so its angle is free: 131, 180 and 140 degrees in the base's three seeds, 39 in the candidate, and
the ice fraction follows the angle (0.28, 0.28 and 0.29 against 0.23). The keyed draws make the candidate
another sample of the base's own sensitivity to its draws, as a fourth seed would be. So the rule was run on
the unchanged base, as a fourth to a ninth seed against seed 1 (`keep/tools/p1_heldout.sh`,
`scratch/logs/p1_heldout.out`, `keep/tables/heldout_<list>_s<seed>.csv`), and for a baseline of the first six
and of all nine seeds, which freezes nothing (`keep/tools/p1_rule_diagnosis.py`, `keep/tables/p1_rule_diagnosis.md`;
"1" and "2" are the movies):

| List | baseline of seeds | held-out seeds that fail | fields outside (movie field value/tolerance) | candidate |
| --- | --- | --- | --- | --- |
| B | 1 to 3 | 0 of 6 | - | passes |
| B | 1 to 6 | 0 of 3 | - | passes |
| B | 1 to 9 | 0 of 0 | - | passes |
| R | 1 to 3 | 2 of 6 (4, 9) | s4: 2 drift_px 0.146/0.05; s9: 2 drift_px 0.122/0.05 | passes |
| R | 1 to 6 | 0 of 3 | - | passes |
| R | 1 to 9 | 0 of 0 | - | passes |
| S20 | 1 to 3 | 6 of 6 (4, 5, 6, 7, 8, 9) | s4: 1 astig_cos_um 0.00265/0.00214; s5: 2 icefrac 0.0653/0.0275; s6: 1 astig_cos_um 0.00264/0.00214; s7: 2 icefrac 0.0523/0.0275; s8: 1 astig_cos_um 0.00312/0.00214; s8: 2 astig_cos_um 0.00409/0.00372; s9: 2 icefrac 0.0391/0.0275 | outside: 1 astig_cos_um 0.00215/0.00214; 2 icefrac 0.055/0.0275 |
| S20 | 1 to 6 | 0 of 3 | - | passes |
| S20 | 1 to 9 | 0 of 0 | - | passes |
| S40 | 1 to 3 | 4 of 6 (4, 6, 7, 8) | s4: 2 astig_cos_um 0.00231/0.00192; s4: 2 icefrac 0.0546/0.0435; s6: 2 mean_um 0.0016/0.00119; s7: 2 astig_cos_um 0.00208/0.00192; s8: 2 astig_cos_um 0.0024/0.00192 | passes |
| S40 | 1 to 6 | 0 of 3 | - | passes |
| S40 | 1 to 9 | 0 of 0 | - | passes |
| C | 1 to 3 | 0 of 6 | - | passes |
| C | 1 to 6 | 0 of 3 | - | passes |
| C | 1 to 9 | 0 of 0 | - | passes |

Under the frozen three-seed baselines the unchanged base fails its own quality rule in 12 of 30 held-out runs:
never on B and C, twice in six on R (the global drift of its second movie, 0.12 and 0.15 px against 0.05), four
times in six on S40 and six times in six on S20, there on the very two fields on which the candidate is
outside and by more (`astig_cos_um` 0.0026 to 0.0031, `icefrac` 0.039 to 0.065). Three seeds do not span what
the base does on the EER lists and on R's drift. With six seeds the three held-out seeds pass on every list, and
the candidate passes on every list under six and under nine. Seeds 2 and 3, run again for this, reproduce the
frozen baselines exactly.

**The stop, and ruling R21.** The baselines and tolerances were frozen and no ruling waived them (section 7,
R4, R18), so the run did not move them, did not run the comparison again and did not read the rule its own
way: it stopped with these numbers and three choices (more seeds, the frozen baselines judging B and C only,
another statistic). The maintainer ruled on 2026-12-29 (R21: "Six-seed baseline. Baseline from base seeds
1-6"), applied here for the first time and recorded in decision 12 and in section 6: a movie's baseline is
made from seeds 1 to 6 of the base at one thread, from the runs on disk; nothing else of the rule moves; seeds
7 to 9 stay held out; no baseline is made again for a tree that fails.

Applied once, in this order (`keep/tools/p1_r21.sh`, `scratch/logs/p1_r21.log`):

1. The three-seed files are kept as the record, `keep/frozen/baseline_<list>_three_seeds.json`, with the
   checksums they had.
2. `preprocess_compare.py --spread` wrote `keep/frozen/baseline_<list>.json` from the six runs
   (`keep/runs/base_<list>_sci_s1_t1`, `_s2_t1b`, `_s3_t1b`, `_s4_t1`, `_s5_t1`, `_s6_t1`); they are read-only,
   their SHA-256 in `keep/frozen/SHA256.txt`, and they are the baselines of this exit and of every later phase.
3. The base at the held-out seeds 7, 8 and 9 against seed 1 under them: status 0 in all 15 runs, three a list
   (`keep/tables/heldout6_<list>_s<seed>.csv`).
4. The quality rule on this phase's final tree, once (below).

The six-seed baselines. Each cell is the spread, the largest difference between two of the six seeds, then
the tolerance, the larger of the floor and twice the spread; **w** marks a tolerance above the cap. This table
replaces the one of Phase 0's entry.

| Field (floor, cap) | B 1 | B 2 | R 1 | R 2 | S20 1 | S20 2 | S40 1 | S40 2 | C 1 | C 2 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `drift_px` (0.05, 0.2) | 0.0304 / 0.0608 | 0.00205 / 0.05 | 0.00994 / 0.05 | 0.157 / 0.314 **w** | 0.0127 / 0.05 | 0.0293 / 0.0587 | 0.0267 / 0.0533 | 0.0201 / 0.05 | 0.00563 / 0.05 | 0.0121 / 0.05 |
| `local_px` (0.05, 0.2) | 0.545 / 1.09 **w** | 1.03 / 2.07 **w** | 0.0952 / 0.19 | 2.54 / 5.07 **w** | 4.14 / 8.28 **w** | 16.6 / 33.2 **w** | 4.7 / 9.4 **w** | 9.91 / 19.8 **w** | 1.39 / 2.79 **w** | 0.645 / 1.29 **w** |
| `local_rms_px` (0.05, 0.2) | 0.0677 / 0.135 | 0.16 / 0.321 **w** | 0.00957 / 0.05 | 0.192 / 0.383 **w** | 0.597 / 1.19 **w** | 1.47 / 2.94 **w** | 0.413 / 0.825 **w** | 1.22 / 2.43 **w** | 0.137 / 0.274 **w** | 0.0519 / 0.104 |
| `export_px` (0.05, 0.2) | 0.657 / 1.31 **w** | 1.35 / 2.71 **w** | 0.323 / 0.647 **w** | 3.17 / 6.34 **w** | 4.68 / 9.36 **w** | 14.8 / 29.6 **w** | 3.92 / 7.85 **w** | 8.78 / 17.6 **w** | 4.91 / 9.82 **w** | 0.68 / 1.36 **w** |
| `export_rms_px` (0.05, 0.2) | 0.125 / 0.251 **w** | 0.242 / 0.483 **w** | 0.071 / 0.142 | 0.684 / 1.37 **w** | 1.09 / 2.18 **w** | 2.98 / 5.95 **w** | 0.429 / 0.859 **w** | 1.93 / 3.85 **w** | 1.28 / 2.56 **w** | 0.122 / 0.243 **w** |
| `total_px` (0.05, 0.2) | 0.525 / 1.05 **w** | 1.03 / 2.07 **w** | 0.0926 / 0.185 | 2.54 / 5.08 **w** | 4.14 / 8.27 **w** | 16.6 / 33.1 **w** | 4.68 / 9.37 **w** | 9.9 / 19.8 **w** | 1.4 / 2.79 **w** | 0.646 / 1.29 **w** |
| `total_rms_px` (0.05, 0.2) | 0.0638 / 0.128 | 0.16 / 0.321 **w** | 0.00961 / 0.05 | 0.192 / 0.384 **w** | 0.596 / 1.19 **w** | 1.47 / 2.94 **w** | 0.412 / 0.824 **w** | 1.22 / 2.43 **w** | 0.137 / 0.274 **w** | 0.052 / 0.104 |
| `raw_patch_px` (0.05, 0.2) | 9.71 / 19.4 **w** | 32.1 / 64.2 **w** | 9.5 / 19 **w** | 29.1 / 58.1 **w** | 41.8 / 83.6 **w** | 47.3 / 94.6 **w** | 32.7 / 65.4 **w** | 36.7 / 73.4 **w** | 32.3 / 64.5 **w** | 8.27 / 16.5 **w** |
| `mean_um` (0.001, 0.02) | 0.00044 / 0.001 | 0.000478 / 0.001 | 2.07e-05 / 0.001 | 0.000302 / 0.001 | 0.00164 / 0.00327 | 0.00101 / 0.00202 | 0.00079 / 0.00158 | 0.0016 / 0.0032 | 0.000431 / 0.001 | 0.000348 / 0.001 |
| `astig_cos_um` (0.001, 0.02) | 0.000697 / 0.00139 | 0.000874 / 0.00175 | 0.000987 / 0.00197 | 0.000304 / 0.001 | 0.00265 / 0.00531 | 0.00307 / 0.00614 | 0.00228 / 0.00456 | 0.00327 / 0.00654 | 0.00464 / 0.00929 | 0.00139 / 0.00278 |
| `astig_sin_um` (0.001, 0.02) | 0.000971 / 0.00194 | 0.000736 / 0.00147 | 0.000138 / 0.001 | 0.00101 / 0.00203 | 0.00853 / 0.0171 | 0.00712 / 0.0142 | 0.0027 / 0.0054 | 0.00503 / 0.0101 | 0.00209 / 0.00418 | 0.000737 / 0.00147 |
| `major_grid_um` (0.001, 0.02) | 0.0205 / 0.0409 **w** | 0.00506 / 0.0101 | 0.00137 / 0.00274 | 0.00323 / 0.00646 | 0.012 / 0.024 **w** | 0.0467 / 0.0933 **w** | 0.0115 / 0.0229 **w** | 0.0148 / 0.0296 **w** | 0.00609 / 0.0122 | 0.0013 / 0.0026 |
| `minor_grid_um` (0.001, 0.02) | 0.00266 / 0.00533 | 0.00339 / 0.00678 | 0.000657 / 0.00131 | 0.00131 / 0.00263 | 0.018 / 0.0359 **w** | 0.0251 / 0.0502 **w** | 0.0207 / 0.0414 **w** | 0.0171 / 0.0341 **w** | 0.00701 / 0.014 | 0.00181 / 0.00362 |
| `phase_rad` (0.05, 0.5) | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 | 0 / 0.05 |
| `weights` (0.05, 0.5) | 0.000193 / 0.05 | 1.09e-05 / 0.05 | 0.00142 / 0.05 | 0.00585 / 0.05 | 0.00573 / 0.05 | 9.21e-05 / 0.05 | 0.0173 / 0.05 | 4.94e-05 / 0.05 | 0.00113 / 0.05 | 0.00233 / 0.05 |
| `intg_rms` (0.13, 0.5) | 0.137 / 0.274 | 0.336 / 0.671 **w** | 0.0195 / 0.13 | 0.306 / 0.611 **w** | 0.562 / 1.12 **w** | 0.688 / 1.38 **w** | 0.358 / 0.716 **w** | 0.646 / 1.29 **w** | 0.326 / 0.652 **w** | 0.0555 / 0.13 |
| `ctfres` (1, 3) | 0.93 / 1.86 | 1.86 / 3.72 **w** | 0 / 1 | 0 / 1 | 11.2 / 22.3 **w** | 19.5 / 39 **w** | 3.72 / 7.44 **w** | 16.7 / 33.5 **w** | 21 / 42 **w** | 6 / 12 **w** |
| `ctfcc` (0.01, 0.1) | 0.000128 / 0.01 | 0.000534 / 0.01 | 3.06e-05 / 0.01 | 0.000668 / 0.01 | 0.00235 / 0.01 | 0.00284 / 0.01 | 0.00033 / 0.01 | 0.00376 / 0.01 | 0.000685 / 0.01 | 0.000168 / 0.01 |
| `icefrac` (0.01, 0.1) | 0.00632 / 0.0126 | 0.0063 / 0.0126 | 0.000145 / 0.01 | 0.00519 / 0.0104 | 0.038 / 0.0761 | 0.0885 / 0.177 **w** | 0.012 / 0.024 | 0.0628 / 0.126 **w** | 0.0413 / 0.0826 | 0.00272 / 0.01 |
| poorest `ctfres` (shells) | 128.3 | 183.1 | 194.3 | 142.2 | 183.1 | 214.8 | 185.0 | 212.9 | 216.0 | 225.0 |

- B 1: accepted=T patches=12x13 box=216x200 searched=156; poorest ctfres was 129.2
- B 2: accepted=T patches=12x13 box=216x200 searched=156
- R 1: accepted=T patches=17x12 box=216x216 searched=204
- R 2: accepted=T patches=17x12 box=216x216 searched=204
- S20 1: accepted=T patches=11x11 box=216x216 searched=121; poorest ctfres was 185.0
- S20 2: accepted=T patches=6x6 box=384x384 searched=157; poorest ctfres was 216.6
- S40 1: accepted=T patches=11x11 box=216x216 searched=121
- S40 2: accepted=T patches=6x6 box=384x384 searched=157
- C 1: accepted=T patches=6x6 box=208x200 searched=36
- C 2: accepted=T patches=6x6 box=208x200 searched=36; poorest ctfres was 226.0

Became wide with six seeds: `drift_px` on R 2; `export_rms_px` on B 1; `major_grid_um` on S40 1, S40 2; `icefrac` on S20 2, S40 2.
Wide now, by field: `drift_px` on R 2; `local_px` on B 1, B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `local_rms_px` on B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1; `export_px` on B 1, B 2, R 1, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `export_rms_px` on B 1, B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `total_px` on B 1, B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `total_rms_px` on B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1; `raw_patch_px` on B 1, B 2, R 1, R 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `major_grid_um` on B 1, S20 1, S20 2, S40 1, S40 2; `minor_grid_um` on S20 1, S20 2, S40 1, S40 2; `intg_rms` on B 2, R 2, S20 1, S20 2, S40 1, S40 2, C 1; `ctfres` on B 2, S20 1, S20 2, S40 1, S40 2, C 1, C 2; `icefrac` on S20 2, S40 2.
Never wide: `mean_um`, `astig_cos_um`, `astig_sin_um`, `phase_rad`, `weights`, `ctfcc`.

A movie still shows one patch decision in all its seeds. Six pairs of a field and a movie became wide that
three seeds had not shown so: the global drift of R's second movie (two seeds of the base differ by 0.16 px there), the RMS of the
exported shifts on B's first, the major defocus of the patch polynomial on both movies of S40, and the ice
fraction on the second movie of S20 and of S40. The gallery does not show those fields on those movies; the
candidate is still held to the tolerance. The mean defocus, both components of the astigmatism, the phase, the
frame weights and `ctfcc` are wide nowhere.

**Quality rule: met.** Candidate (the final tree, 30 threads) against the base at seed 1 (one thread) and the
six-seed baselines, by `--within`, run once (`keep/tables/within6_p1c_<list>.csv`, `scratch/logs/p1_r21.log`):
status 0 on B, R, S20, S40 and C; no field outside, every patch decision one the baseline holds, no movie or
field without a baseline.

**Exit, item by item.** The thread rule: met (status 0 on five lists). The quality rule: met under the
baselines of R21 (status 0 on five lists), after status 1 on S20 under the three-seed ones. The draws' cases, a
case for each changed sum with the team's grouping as its plant, the suites, both gates: met. Changed in this phase: `src/utils/text/simple_string.f90`, `src/utils/math/simple_rnd.f90`,
`src/utils/math/simple_math.f90`, `src/main/motion/simple_motion_align_hybrid.f90`, `simple_motion_patched.f90`,
`simple_motion_correct.f90`, `src/main/ctf/simple_ctf_estimate_cost.f90`, `simple_ctf_estimate_fit.f90`, their
testers and the two new ones (`simple_motion_correct_tester.f90`, `simple_ctf_estimate_fit_tester.f90`),
`src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90`,
the two readers, their test, the benchmark guide, the motion policy and this plan.

What it means, in short: a movie now has its results whatever the thread count, the worker and its place in the
list, and that is shown on the gallery and in the testers. The yardstick for "no worse than the base" was cut
too short on three lists, which the base itself showed; it is now six seeds long, holds the base's own
held-out seeds, and from this phase's exit on the identity and quality runs use all cores.

### Phase 2, the patch search in lockstep (2026-12-29, M5 Ultra, DONE)

Every exit item is met, and the search was not restored: the lockstep Levenberg-Marquardt form passed its rules,
so the lattice form was not built. Motion correction's search is accepted in this form; Phase 3 may start.
Paths are under the run directory `/Users/hael/agent_runs/preprocess_batched`; `keep/` is its
`scratch/keep/`.

**What changed.**

- *One aligner on arrays.* `simple_motion_align_batch.f90` holds the type `motion_align_batch`: a movie's patches
  and frames aligned together, a batch of whole patches at a time. A row is the Fourier components of one frame
  of one patch inside a stage's band, the same list for every row, kept as the line `h = 0` and runs of
  consecutive `h` at constant `k` (the order of a half spectrum's memory, so the inner loops run along `h`). The
  windows of a batch are gathered from the frames in one pass into one array (each written with its centre
  pixel first, which is where the transform has its origin: the base's quadrant swap without a pass), transformed
  in one batch and reduced to rows. A patch's reference is the weighted sum of its shifted rows, one array a
  patch; the reference "without the frame" is formed on the fly in the kernels (`ref - w*row`), with the weights
  the sum was made with (`wref`). The whole frame is one patch whose rows are read from the frames' spectra:
  `motion_correct_iso` and `motion_patched%det_shifts` call the same type. Its kernels (shift a row, a row's
  correlation-map spectrum and energies, a map's peak, a row's cost terms at a trial shift, the bounding
  curvature, the lists of a band) are procedures on arrays in the submodule
  `simple_motion_align_batch_kernels.f90`.
- *The discrete stage in lockstep.* An iteration shifts the rows of every patch that is not done, sums the
  references, fills the correlation maps' half spectra, transforms all live maps in one batch
  (`ifft_noshift_stack`) and reads each peak in its window with wrapped indices. A patch has its own state: the
  set of weights (`lpstart` or `lpstop`), the count of resolution updates, whether the cubic over time is
  fitted, done or not.
- *The continuous stage in lockstep (decision 4).* A row holds an `lm_state` and an `lm_box_problem` of
  `simple_lm_solver`. An outer iteration of every patch that is not done shifts its rows, sums its reference,
  begins every frame's solve anew at rest with its terms there, and runs rounds: one loop over the rows
  evaluates the trial point of every live row (`row_shift_terms`: one pass over the band for the cost, the
  gradient and the Hessian, in double from single-precision rows) and supplies it; nothing in that loop
  allocates. Then the moves, the scores (kept unless they move by more than 0.01, as the base did), the
  weights, the patch's best iteration and the base's test (`MINITS_CORR`, `MAXITS_CORR`, `corrfrac > 0.999`,
  RMSD below 0.1). `lm_state%begin` keeps its arrays when begun again (`simple_lm_solver.f90`; the states are
  begun once where the batch is allocated).
- *The stack transforms.* `fft_noshift_stack` and `ifft_noshift_stack` (`simple_image_fft.f90`, interfaces in
  `simple_image.f90`): a stack of 2D images held as one array, out of place, one `FFTW_ESTIMATE | FFTW_UNALIGNED`
  plan a call made outside the loop over the images, every image on one thread; the inverse takes a mask of the
  images that are live.
- *Shared helpers.* `motion_align_row_weights` (`simple_motion_correct_utils.f90`) gives the discrete stage's
  weights of a list of components; `motion_align_weights`, which `motion_align_nano` still calls, is now a loop
  over it. `parabolic_peak_offset` (`simple_math.f90`) is generic over single and double.
- *Retired.* `simple_motion_align_hybrid.f90`, `simple_ft_expanded.f90`, `simple_ftexp_shsrch.f90` and their
  two testers (probe below); `motion_patched` lost its per-patch image stacks, `gen_patch` and four unused
  optimiser imports. Production lines: 1,668 retired and 86 fewer in `motion_patched` and `motion_correct`,
  1,279 new in the aligner and its kernels.
- *The record.* A movie's `BENCH` record holds, for the whole frames (`global`) and for the patches (`patch`),
  nine counts: `discrete iterations`, `discrete rounds`, `discrete trials`, `discrete rows on the bound`,
  `continuous iterations`, `continuous rounds`, `continuous trials`, `continuous solves on the bound`,
  `continuous rows on the bound`. The aligner's steps are six wall-clock timers (`window gathering`,
  `transforms and rows`, `row shifting`, `reference sum`, `discrete search`, `continuous search`): the global
  ones in the timings as before, the patches' in their own section, `PATCH SEARCH STEPS`, where the
  thread-seconds were (a lockstep search has no per-patch thread seconds). `preprocess_bench.py` sums the
  counts over a list (columns `global_*`, `patch_*`), reads records without them as before, and refuses a
  missing or a negative count; `test_preprocess_bench.py` has the case `test_alignment_counts` (23 cases).
- *Tests.* `motion alignment` of `unit_motion` is the new tester (a submodule): the kernels against
  double-precision oracles, planted tracks, the zero-motion control, a frame at rest that has to move, far
  starts, undefined energies, keyed starts and a forced team, batches. New sub-suites: `motion patches`
  (`simple_motion_patched_tester.f90`: a planted 18-term field) and `motion iterator`
  (`simple_motion_correct_iter_tester.f90`: accepted, retried, bypassed, fallen back, on movies whose signal is
  everywhere, away from the border only, or nowhere; and a window of a time series through the same iterator
  with a b-factor, which is the route of the SINGLE time-series commanders: they build, and it runs). `shift search` of
  `unit_numerics` went with `ftexp_shsrch`. The suite table, the `suite=` help and the lists of
  `test_environment_policy.md` follow.
- *Documents.* `motion_correction_policy.md` (owner table, the aligner's contract, where each contract of its
  validation list is tested) and `docs/algorithms/motion_correction.md` (the continuous phase, the patches
  aligned together, the implementation list; and one sentence that was wrong before this run: the cubic over
  time is fitted when a movie has at least 12 frames, not fewer).

**Files added to the table, with their reasons.**

- `src/main/motion/simple_motion_align_batch_kernels.f90`: the kernels are called by the module and by its
  tester, which is a submodule; `submodule_linkage` refuses a private module procedure called from a submodule,
  and no entity is public only for its tester, so they are separate module procedures with their bodies in a
  submodule of their own.
- `src/main/commanders/test/simple_test_motion_fixture.f90`: the scene in closed form (a sum of plane waves seen
  through a displacement field, with noise from a generator of its own) that the three motion testers and the
  base instrument share; the folder is where shared test fixtures live.
- `AI_notes/policies/test_environment_policy.md`: its table of sub-suites named `shift search` and lacked the
  suites this run added (also Phase 1's two, corrected here).

**Decisions under delegation.**

- Decision 4, the curvature of a solve. The start was the matrix the `'lm'` shift search formed, the sum of
  `|T| t t^T`, which bounds the Hessian from above. It is 20 to 50 times stiffer than the Hessian on rows whose
  correlation is 0.02 to 0.05, which is what the earlier verdict on `'lm'` measured. The solves take the exact
  Hessian of the cost (three more sums in the same pass) where it is positive definite, and elsewhere the
  bounding matrix times the row's correlation (at least 0.01): positive semi-definite, and of the size the
  Hessian has at the peak of a row that noisy. With the bounding matrix alone as the fallback 1.6 to 9.3 % of
  the patches' solves ended on the bound of rounds on the timing block (`keep/tables/counts_tb2b.md`); with it
  scaled, 0.17 to 0.57 % on the scientific block (below), and the far-start fixture recovers the same.
- Decision 4, the bound of rounds: `MAXROUNDS = 24`, the top of the base's 95th percentile of evaluations
  (16 to 24, Phase 0). Frozen before a list was judged: on the truth fixtures no solve ends on it, with 48
  every recovered value and count is the same bit for bit, and with 3 the values are still the same while 8
  solves end on it (`keep/runs/p2b_variants/rounds24.log`, `rounds48.log`, `rounds3.log`). The tester asserts
  that no solve of the truth fixtures ends on the bound.
- A solve's stops are those the base's bounded solver ran with (`factr = 1e7` machine epsilons on the predicted
  and on the accepted relative reduction), its box the base's (5 pixels of the movie either way).
- The two stages keep the base's two bands as they were (the discrete stage's on the cropped grid, from
  `calc_fourier_index` on the shorter side; the continuous stage's on the patch's grid, from the Fourier
  iterator on the first axis): two lists, the rows filled anew for the second stage from the spectra.
- Double where a decision is made: the peak's parabola, the RMSD of both stops, the means of the scores, a
  trial's cost, gradient and curvature. The discrete stage's two energies stay single-precision sums in the
  base's order.
- Defaults taken: the names (`motion_align_batch`, `band_list`, the kernels), the wording of the `BENCH` rows,
  the fixtures.

**What the runs found.**

- *2a against Phase 1.* `--identity` returned 1 on every list. The first array that differs, from instrumented
  copies of both trees on C's first movie (`keep/tools/p2a_dump.sh`, `keep/tables/p2a_first_difference_C.md`):
  in the global alignment the rows, the start shifts, the weights, the shifted rows, the reference and the
  energies are the same bits, and the correlation map's half spectrum differs in 273 to 293 of 159,404
  components by at most 2.4e-8 of the largest value. Those are the last elements of each run's loop, where the
  compiler's scalar tail contracts the multiply-add differently from the vector body: rounding. For patch 1
  the windows' spectra and the rows are the same bits for a frame whose pixels are (frame 1) and differ for
  frames whose global shift already differs. The differences on the lists (`keep/tables/table_p1c_p2a_*.csv`):
  C 2e-6 px, B 6e-5 px of drift, S40 4e-5; on R and S20 a raw patch shift moves by up to 4.9 px and the total
  shift by up to 0.046 px, the rounding amplified by the discrete peak of a noisy patch. The quality rule on
  2a returned 0 on all five lists, the thread rule 0 on all five.
- *Two sizes of batch.* The tester case (six patches in batches of 6, of 4 with 2 filled up, of 1: the same
  bits and counts) and S40's scientific block with a bound of 536,870,912 bytes (34 patches a batch, four
  batches a movie) against the 4 GiB bound: `--identity` 0 (`keep/tools/p2a_small_batch.sh`,
  `keep/patches/p2a_batch_536870912.patch`). R's movies are two batches under the production bound (139 and 65
  patches) and pass the thread rule.
- *What 2a did to the time* (time block `tb2a`, base, 2a, 2a, base; `keep/tables/time_tb2a.md`; seconds, the
  mean of two runs):

  | List | patch search, base | 2a | worker, base | 2a | global continuous search, base | 2a |
  | --- | --- | --- | --- | --- | --- | --- |
  | B | 3.00 | 1.15 | 16.49 | 14.92 | 0.38 | 0.70 |
  | R | 9.27 | 2.84 | 61.51 | 54.75 | 1.91 | 5.10 |
  | S20 | 8.27 | 3.75 | 24.95 | 20.23 | 0.59 | 1.52 |
  | S40 | 3.57 | 1.54 | 16.15 | 12.99 | 0.33 | 0.72 |
  | C | 1.37 | 0.82 | 7.53 | 7.12 | 0.30 | 0.75 |

  The gather and the batched transform took the patch search down by 40 to 69 %; the global continuous search
  was slower under the bridge (expanded transforms set from the rows a frame at a time), which 2b removed.
- *A fault found on a list before any rule ran.* The first try of 2b on C differed from the base by 0.46 px of
  drift and 0.32 in a frame weight. With weights learned from the scores, the weights change after the first
  references are summed, and the continuous stage took a frame out of its reference with the new weight: the
  frame leaked into its own reference. The base kept the references it had built. A reference now keeps its
  weights, and `test_leave_one_out` changes the weights after the sum. The truth fixtures had equal weights
  and did not show it.
- *The retirement.* `scripts/probe_entity_users.py` on `motion_align_hybrid`, `ft_expanded`, `ftexp_transfmat`,
  `ftexp_transfmat_init`, `ftexp_transfmat_kill` and `ftexp_shsrch`: run 1, with the two testers accepted, failed
  in `simple_ftexp_shsrch.f90` (it uses `ft_expanded`); run 2, with the two retiring modules accepted as well,
  built clean. No reference outside the three modules and their two testers.

**Truth rule.** The fixtures are a scene in closed form; the base's errors are from an instrumented copy of the
base tree, its aligner and patch model run on the same fixtures with its random starts from seeds 1, 2 and 3
(`keep/tools/p2b_truth_base.py`, `keep/tables/p2b_truth_base.txt`). Tolerance: the base's largest error plus
0.02 px. Pixels:

| Fixture | base, largest of three seeds | candidate | tester case |
| --- | --- | --- | --- |
| planted track, 160 x 94, noise 0.5 | 0.06276 | 0.06275 (spectra), 0.06280 (windows) | `test_planted_tracks` |
| planted track, 94 x 160 | 0.04328 | 0.04327, 0.04327 | the same |
| planted track, 96 x 96 | 0.06150 | 0.06142, 0.06140 | the same |
| planted track, 96 x 96, noise 3 | 0.24097 | 0.24096, 0.24096 | the same |
| identical frames (three boxes, with and without the cubic) | 2.96e-4 | 3.9e-4 | `test_zero_motion` |
| a frame at rest that has to move (nine frames, unequal weights) | 0.02065 | 0.02296 | `test_frame_at_rest` |
| far starts (1.8 and 1.2 px off), noise 0.5, 3, 12 | 0.04799, 0.33953, 3.0117 | 0.0352, 0.3155, 1.5417 | `test_far_starts` |
| planted 18-term field, 4 x 3 patches of 320 x 216, reference frame 6 of 12 | 0.07307 | 0.07305 | `test_planted_field` |

In the frame-at-rest fixture the last frame's slope against the first references is 4e-9 a pixel and the
others' 0.17 to 0.21; the planted fault that leaves a solve frozen once it made no move fails the case.
Planted faults: 19 in six builds of scratch copies (`keep/tools/p2b_plants.sh`, `keep/tables/p2b_plants_all.txt`,
patches `keep/patches/p2b_plant_*.patch`), each caught by its case: the window's origin, the gradient's factor,
the parabola's sign, the frame threshold of the cubic, the patch in the key, the b-factor's power, the shift's
sign, the reference's weights, the test of a row's energy, a state begun again, the frozen solve, the key by
the place in a batch, the sign of the patches' shifts, the threshold of the patch model, the sign of the
solve's move, the forward transform's scale, the mask of the inverse transform, the axis of the crop's scale, a motion model written for a window of a time
series.
One fault was not caught at first (a redundant test of the energies in `row_norm`): the test was removed, and
the fault on the test that remains is caught. The readers: 46 mutations, all caught
(`keep/tables/p2b_reader_plants.txt`).

**Quality rule** (`--within`, six-seed baselines, base at one thread, the final tree at 30; run once):
status 0 on B, R, S20, S40 and C (`keep/tables/within_p2bf_<list>.csv`). Differences from the base at seed 1 over
their tolerance, a movie a column (`w`: the tolerance is above the field's cap):

| Field | B 1 | B 2 | R 1 | R 2 | S20 1 | S20 2 | S40 1 | S40 2 | C 1 | C 2 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `drift_px` | 0.0055 / 0.061 | 0.0017 / 0.05 | 0.0078 / 0.05 | 0.044 / 0.31 w | 0.0046 / 0.05 | 0.014 / 0.059 | 0.027 / 0.053 | 0.0044 / 0.05 | 0.0017 / 0.05 | 0.00065 / 0.05 |
| `total_px` | 0.60 / 1.05 w | 0.80 / 2.07 w | 0.077 / 0.185 | 2.06 / 5.08 w | 5.56 / 8.27 w | 11.5 / 33.1 w | 2.81 / 9.37 w | 5.29 / 19.8 w | 0.84 / 2.79 w | 0.17 / 1.29 w |
| `total_rms_px` | 0.073 / 0.128 | 0.099 / 0.321 w | 0.0068 / 0.05 | 0.126 / 0.384 w | 0.71 / 1.19 w | 1.22 / 2.94 w | 0.34 / 0.82 w | 0.80 / 2.43 w | 0.109 / 0.274 w | 0.024 / 0.104 |
| `raw_patch_px` | 5.95 / 19.4 w | 16.4 / 64.2 w | 4.6 / 19.0 w | 27.4 / 58.1 w | 37.9 / 83.6 w | 38.3 / 94.6 w | 20.3 / 65.4 w | 32.5 / 73.4 w | 20.2 / 64.5 w | 6.4 / 16.5 w |
| `weights` | 5.7e-5 / 0.05 | 4.1e-5 / 0.05 | 0.0022 / 0.05 | 0.0068 / 0.05 | 0.0020 / 0.05 | 3.6e-5 / 0.05 | 0.016 / 0.05 | 1.7e-5 / 0.05 | 3.7e-4 / 0.05 | 1.9e-4 / 0.05 |
| `intg_rms` | 0.139 / 0.274 | 0.248 / 0.671 w | 0.016 / 0.13 | 0.231 / 0.611 w | 0.53 / 1.12 w | 0.64 / 1.38 w | 0.34 / 0.72 w | 0.57 / 1.29 w | 0.165 / 0.652 w | 0.041 / 0.13 |

Every patch decision is the base's at seed 1. The global alignment, which the gallery does show (drift and
weights are narrow but for the drift of R 2), agrees with the base to 0.0007 to 0.044 px. The patches' fields
are wide on most movies: the base's own seeds move a raw patch shift by 8 to 47 px and the total shift by 0.1
to 17 px, so the gallery does not show these fields, and the truth rule carries them alone (the planted field,
the tracks, the far starts). The wide fields by list: B `ctfres`, `export_px`, `export_rms_px`, `intg_rms`,
`local_px`, `local_rms_px`, `major_grid_um`, `raw_patch_px`, `total_px`, `total_rms_px`; R `drift_px` and the
same shift fields and `intg_rms`; S20 and S40 those of B with `icefrac` and `minor_grid_um`; C those of B
without `major_grid_um`.

**Thread rule** (`--thread-identity`, 1 against 30 threads, seed 1): status 0 on all five lists on the final
tree (`keep/tables/thread_p2bf_<list>.csv`), as on 2a.

**Rule 5 for the search, by search and by count.**

- 5.1: `type(image)` is named three times in the aligner, the frames handed to `align`, `gather_windows` and
  `fill_rows` (Phase 3 changes that source to the stack); none in the stages or the kernels. No optimiser is
  named in `src/main/motion` outside testers (`rg 'minimize|opt_factory|opt_spec|lbfgsb|optimizer'`: none).
- 5.2: a batch holds whole patches by the 4 GiB bound on the bytes of its row arrays (windows, their half
  spectra, rows, shifted rows, references, correlation maps and their half spectra): 139 patches a batch on
  R (two batches), one batch on the other lists; the last batch is filled with patches that are done from
  the start; two sizes give the same bytes (above).
- 5.3: the counts on the scientific block (two movies a list; `keep/tables/counts_p2bf_sci.md`), equal at 1 and
  30 threads on every list, and the trials at most rows times the bounds:

  | | B | R | S20 | S40 | C |
  | --- | --- | --- | --- | --- | --- |
  | patch rows (patches searched x frames) | 7,488 | 22,032 | 15,012 | 7,506 | 3,600 |
  | patch discrete iterations, rounds | 1,334, 20 | 1,459, 30 | 2,425, 30 | 1,840, 30 | 313, 18 |
  | patch discrete rows on the bound (10 iterations) | 648 | 108 | 10,908 | 2,808 | 300 |
  | patch continuous iterations, rounds | 1,517, 240 | 1,427, 462 | 1,378, 357 | 1,320, 342 | 292, 188 |
  | patch continuous trials (a solve) | 115,082 (3.2) | 157,088 (2.0) | 310,980 (4.2) | 125,460 (3.5) | 35,373 (2.4) |
  | patch continuous solves on the bound (24 rounds) | 207 (0.57 %) | 129 (0.17 %) | 426 (0.57 %) | 183 (0.51 %) | 57 (0.39 %) |
  | patch continuous rows on the bound (5 iterations) | 6,264 | 3,294 | 14,094 | 5,859 | 1,250 |
  | global continuous iterations, rounds, trials | 4, 7, 115 | 5, 9, 375 | 4, 8, 296 | 4, 8, 134 | 4, 9, 333 |
  | global rows and solves on a bound | 0 | 0 | 0 | 0 | 0 |

  The bounds of the two outer loops are the base's (`MAXITS_DCORR`, `MAXITS_CORR`); its patches ended on them
  as often (Phase 0's distributions: discrete iterations up to 10, continuous up to 5 on every list).
- 5.4: the thread rule. 5.5: rows single precision, decisions double (above); `test_shift_terms` holds the
  sums against a double oracle written from the definition, to 1e-12. 5.7: the kernels take arrays and
  scalars only (`simple_motion_align_batch_kernels.f90`: no `type(image)`, no string, and an allocation only
  where a band's list is built).

**Time rule.** Time block `tb2bf` on the final tree (base, final, final, base on the timing block of each list,
30 threads; all twenty counted runs quiet). `keep/tables/time_tb2bf.md`; seconds, the mean of two runs, and the
floor of Phase 0:

| List | worker, base | final | difference (floor) | patch search, base | final | difference (floor) | global continuous search, base | final |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B | 16.50 | 13.55 | -2.96 (1.03) | 3.01 | 0.95 | -2.05 (0.14) | 0.37 | 0.04 |
| R | 59.48 | 48.84 | -10.63 (2.73) | 9.39 | 2.29 | -7.10 (0.09) | 1.83 | 0.25 |
| S20 | 24.61 | 18.95 | -5.65 (2.77) | 8.00 | 2.91 | -5.09 (0.10) | 0.69 | 0.07 |
| S40 | 14.54 | 11.87 | -2.67 (1.26) | 3.53 | 1.40 | -2.14 (0.63) | 0.30 | 0.04 |
| C | 7.56 | 6.46 | -1.10 (0.19) | 1.38 | 0.64 | -0.74 (0.02) | 0.30 | 0.07 |

Neither the worker seconds nor the changed steps (the patch search; the global discrete and continuous
searches) are above the base on any list: the patch search takes 24 to 46 % of the base's time, the global
continuous search 10 to 24 %. Inside the patch search (block `tb2b`, five movies a list) the continuous stage is
the largest step (0.28 to 1.64 s), then the discrete stage (0.20 to 0.99 s), the transforms and rows (0.06 to
0.40 s) and the gather (0.08 to 0.36 s). The table's reader flags four steps this phase did not touch, each
diagnosed: on B the CTF refinement, +0.13 s (floor 0.04), ran 13,423 evolution scores against the base's
13,039 and 3,143 continuous evaluations against 2,984, on other micrographs; the resolution estimate, +1 to
+5 ms on four lists (floors 0 to 3 ms), is Phase 1's row sums; S20's transform and crop, +0.10 s (floor 0.07),
is code this run has not changed and moved by -0.04 s in block `tb2a`; S40's outlier curation, +3 ms.
Earlier blocks, for the record: `tb2a` (above), and `tb2b` on 2b before the fallback curvature was scaled
(patch search B 1.03, R 2.50, S20 3.54, S40 1.59, C 0.68 s; `keep/tables/time_tb2b.md`). A first try of `tb2bf`
right after the snapshot was refused by `quiet` in every run (Spotlight's indexer held a core) and stopped: it
judged nothing (`scratch/logs/tb2bf_not_quiet.out`). On the timing block 0.31 to 0.68 % of the patches' solves
end on the bound of rounds (`keep/tables/counts_tb2bf.md`), and the two runs of a list have the same counts.

**Gates on the final tree.** Release and Debug fast gates: 15 of 15 each
(`scratch/logs/p2_exit_fast_gate_release.log`, `p2_exit_fast_gate_debug.log`); `scripts/check_tree.sh`: exit 0
(`scratch/logs/p2_exit_check_tree.log`; it lists the eight new source files as untracked, which they are until the
maintainer commits); the docs site check: 0 problems. `unit_motion` 836 assertions (1.9 s, from 0.8 s),
`unit_numerics` 3,776 (the shift search suite's 293 went), `unit_image` 1,060.

**Left as found, and proposals.**

- Skills name the retired modules (`simple-main-motion`, `simple-main-image` and its
  `references/fourier-and-memos.md`, `simple-main-opt`, `simple-main-pftc`) and are not edited by this run (R11):
  the report lists the sentences. `scripts/house_ledger.txt` holds entries of the five deleted files; the gate
  only notes that counts fell.
- `AI_notes/specification/` still maps the retired modules: regenerated in Phase 5.
- `docs/guides/preprocess_bench.md` does not yet list the new columns: Phase 5 (its row).
- Spotlight (`mds_stores`) indexes the trees this run writes and takes a core for minutes after a build: a time
  block right after a snapshot is refused by `quiet`.
- For Phase 3: `gather_windows` and `fill_rows` are the two places that read `type(image)` frames; the trees
  `keep/src_p2bf` and `keep/build_p2bf` are this phase's final tree, the comparison for the next phase's bytes.

### Phase 3, the movie as one stack (2026-12-29, M5 Ultra, DONE)

Every exit item is met. One step that this phase does not touch, the CTF fit's refinement on the two EER lists,
is slower in the final time block and is not diagnosed to its cause: what was excluded is under the time rule,
and it is carried to Phase 4. Paths are under the run directory `/Users/hael/agent_runs/preprocess_batched`;
`keep/` is its `scratch/keep/`. The phase's start is Phase 2's final tree (`keep/src_p2bf`), its final tree
`keep/src_p3g` with the build `keep/build_p3g`. An instrument or a probe named by its patch is the snapshot it
was cut from with that patch applied; the copies themselves were removed.

**What changed.**

- *One object holds one movie.* `simple_movie_stack.f90` holds the type `movie_stack`: the scaled frames' half
  spectra as one array (`spectra`, as `fft` leaves an image: the origin at the centre pixel, over the pixel count),
  the scaled frames in real space as another (`frames`, made once from the shifted spectra when patches are
  searched), the shifts, the weights, the repaired pixels, the patch model, the motion model, the keys of the
  movie's draws and its benchmark record. Its methods are the former steps of `simple_motion_correct`: `new`
  (read, gain, repair, reduce), `plain_sum` (the display sum), `align` (the whole frames), `shift_frames`,
  `align_patches`, `sum_shifted`, `sum_warped`, `write_model`, the three writers of the record, `kill`.
  `motion_correct_iter` holds it as an allocatable component, allocated at the start of `iterate` and killed and
  deallocated at its end; `iterate`'s interface is unchanged. Nothing of a movie is at module level any more: the
  module variables of `simple_motion_correct` are gone, and the iterator's fit threshold, a module variable, is a
  local of `iterate`.
- *What `simple_motion_correct.f90` keeps.* Two procedures on images that need no movie: `cure_outliers` (now with
  arguments: the frames, the draws' scope, whether the EER gain's zeros are repaired, the repaired pixels) and
  `motion_correct_mic2spec`. 786 lines became 220; `simple_movie_stack.f90` has 579.
- *The reduction in batches.* The native frames stay images, as reading, gain and repair leave them. `reduce`
  takes `MOTION_BATCH_BYTES / (a native frame + its half spectrum + the scaled half spectrum)` of them at a time
  (B 24 of 24, R 5, S20 and S40 27, C 50 of 50; the constant is in the new `src/defs/simple_defs_motion.f90` and
  is the aligner's bound too), the last batch as short as it comes, and releases a batch's frames once it is
  reduced. The kernel is `fft_crop_frames` (`simple_image_fft.f90`): every row of a batch is transformed where
  the frame is, the columns of the scaled grid are kept, those columns are transformed and the rows of the scaled
  grid kept, and the origin moves to the centre pixel with the sign of `h + k`. A thread transforms whole rows and
  whole columns with one thread's plans, in two loops over the whole batch.
- *Array kernels in the image subsystem* (interfaces in `simple_image.f90`): `ifft_stack` (the real frames of a
  stack of half spectra, the spectra kept: a thread transforms its copy, taken with the sign of `h + k`, straight
  into the stack), `shift_stack` (the phase ramps of `shift2Dserial` on a stack), `dose_weight_stack` (the
  exposure filter on a stack; `gg_dose_weights` now gives the weights to it and to `apply_dose_weighing`),
  `warp_stack_and_sum` (the former `image%warp_frames_and_sum`, whose one caller was the patch model, on a real
  stack and a real micrograph).
- *The consumers on arrays.* `motion_align_batch%align` is generic over a real stack (patches are cut from it) and
  a stack of half spectra (the whole frame is the one patch); `motion_patched%correct` and `gen_micrograph` take
  the real stack; `motion_model%new` takes the frame count, the size and the sampling. The model's file, its
  version and the tester's binary fixture are unchanged, and `preprocess_compare.py` reads the new models as it
  read the old.
- *Fewer transforms.* The spectra stay valid when the real frames are made, so the dose weights are applied to
  them and the frames made again: the forward transform of every scaled frame that the base took before dose
  weighting is gone, and so is the one a fallback to the global sums took. A movie of `n` frames takes `n`
  transforms at the native size and, at the scaled size, `1` for the display sum, `n` when patches are searched,
  `n` more when the accepted patch model's sum is dose weighted, and `2` for the two sums of frames shifted as a
  whole; the base took `n` and, with dose weighting on accepted patches, `3n + 1`. The record of a movie holds
  both counts (`transforms, native size`, `transforms, scaled size`) and the frames of a batch; the reader shows
  them (`native_transforms`, `scaled_transforms`, `frames_a_batch`) and refuses a record whose native transforms
  are not its frames. On the scientific block: B 24 and 49, R 54 and 109, S20 54 and 55, S40 27 and 28, C 50 and
  101 (`keep/tables/p3g_transforms_sci.txt`).
- *The order of the sums is the base's* (the plan's decision 8, R13): `forctf` from the frames as the alignment
  left them, with `1/n`; then the dose weights; then `intg` with the frames' weights. No one-pass sum.

**Files added to the table, with their reasons.**

- `src/main/commanders/test/simple_test_fraction_dose_fixture.f90`,
  `src/main/strategies/parallelization/simple_fractionate_model_tester.f90`,
  `src/main/preprocess/simple_particle_extractor_tester.f90`: the arguments of their calls of
  `motion_model%new`, four lines in all. The plan orders the constructor's change and names its own file for it;
  these two testers and one test fixture build a model too and would not compile. None is production code of
  what section 4 excludes, and nothing else in them is touched.

**Decisions under delegation** (numbered for this entry: "item 7" below is the seventh of these).

1. One class with the former steps as its methods, not a type of arrays beside free procedures or a second
   workflow type: the Fortran policy asks for a stateful class with its behaviour, and two types would be a layer
   more than the plan's one.
2. `cure_outliers` and `motion_correct_mic2spec` stay in `simple_motion_correct.f90` as procedures on images; the
   repair's draws are tested with the movie that calls it.
3. The spectra are kept when the frames are made (a copy a frame), which removes a forward transform a frame
   wherever dose weighting or the fallback follows. It costs a second array of the movie's size and its first
   touch in the step "frames to real space" (see the time rule).
4. `image%shift2Dserial` is not touched and does not share its loop with `shift_stack`: its bits are those of
   every other program, and the same loop compiled on an explicit-shape array differs from it by rounding at two
   of the gallery's four sizes (below). Proposal for the maintainer: one loop for both, as a change of its own.
5. The reduction's kernel takes the batch as images, not as an array. A batch array costs a copy of every native
   frame: measured on one movie a list, R 1.96 s against 1.70 s and C 0.062 s against 0.049 s (base 0.052 s)
   (`keep/tables/p3_look2.txt`). Its output is the stack. It is the one kernel of the movie whose input is not an
   array, because the plan keeps the native frames as images.
6. The kernel's loops run over the whole batch. With a loop a frame (the team through one image at a time) every
   list was three to ten times slower than the base (`keep/tables/p3_look1.txt`: R 5.3 s against 2.3 s, C 0.62 s
   against 0.05 s): on this machine of two kinds of cores a static loop ends with its slowest thread, and a loop
   a frame pays that a hundred times a movie.
7. The row pass is out of place. In place, the real transform of a row of 4096 pixels did not gain from a team:
   the kernel alone on synthetic frames, 0.233 s on one thread and 0.155 s on thirty, where rows of 4100 went
   from 0.75 s to 0.043 s; out of place 0.192 s to 0.0125 s (`keep/patches/p3f_instr.patch`, the probe's
   numbers in the journal). The first time block (`tb3`, on the form before) had found the stack's steps of S20
   0.116 s above the base over five movies against a floor of 0.071 s; this was its cause.
8. The cropped transform stays (the plan's optional item): its test is the time rule below. Without it a batch of
   five frames of R, a frame's 2D transform on a thread each, takes 9.0 s a movie against the base's 2.3 s
   (`keep/tables/p3_look2.txt`, tree `p3a`), so the restored form could not have met the time rule on R.
9. `kill` releases and `new` resets: the sizes and the benchmark record stay after `kill`, so that the iterator
   times the release and then writes the record, as before.
10. The scaled frames keep the base's two samplings, for the bytes of the model: `smpd / scale_movies` for the
    sums, the row and the alignment of whole frames, and `smpd * nx / nx_scaled` (what the Fourier crop gave the
    scaled images) for the patches, the dose weights and the model. They differ where the scaled size was rounded.
11. The time rule's changed step is the sum of the stack's steps (transform and crop, frame shift, frames to
    real space, the two sums and the dose weighting): work moved between them (the first touch of the frames from
    the crop to the inverse, the forward transform out of the dose step), so one of them alone says little. Its
    floor is the largest difference of that sum among the base's four runs of Phase 0, from the frozen floors file.
12. Suites: `movie stack` is new; `motion correction` holds the tile spectrum alone now and is named
    `micrograph spectrum`. The fixture module gained the definitions two testers had copies of or needed
    (`planted_field`, `dft_component`, `spectra_of`).

**What the runs found, checkpoint by checkpoint.**

- *3a, the stack with the base's arithmetic* (`keep/src_p3a`: a frame's 2D transform by the image type and a copy
  of the kept components, `ifft_stack` with the image's own in-place plan). Against Phase 2's final tree on the
  scientific block, 30 threads, seed 1 (`keep/tables/identity_p3a_<list>.csv`): B and C changed `_intg.mrc` and the
  thumbnail only, the model, the STAR file, the CTF text and the CTF picture the same bytes; R, S20 and S40
  changed all six, with drift and weights identical and raw patch shifts within 3.5e-4 px. Probes in a copy
  (`keep/patches/p3a_probe.patch`): `ifft_stack` gave `image%ifft`'s bits at all four scaled sizes on 1 and 30
  threads; `shift_stack` differed from `image%shift2Dserial` at 2306 x 2306 and 3588 x 2550 (every frame, largest
  1.2e-10) and not at 2526 x 2612 and 1240 x 1200: the same statements compiled on an explicit-shape array, with
  another contraction of the complex multiply. With the shift put through the image's own routine in an
  instrument (`keep/patches/p3a_shiftimg.patch`), S20 and S40 gave `--identity` status 0 and R changed
  `_intg.mrc` and the thumbnail only (`keep/tables/identity_p3ashift_<list>.csv`). So the move to the stack
  changed two things, both rounding: the shift of the spectra, and the dose-weighted sum, whose frames no longer
  pass through a forward and an inverse transform.
- *The reduction's form.* Five forms were timed on one movie a list, sequentially, as looks and not as verdicts
  (`keep/tables/p3_look1.txt` to `p3_look4.txt`): a frame's 2D transform in batches (R 9.0 s against the base's
  2.3 s); the cropped transform on a batch array (R 1.96 s, C 0.062 s against 0.052 s); a loop a frame inside the
  kernel (three to ten times the base everywhere); the cropped transform on the frames in place (R 1.70 s, S20
  1.16 s against 1.15 s, C 0.049 s); and that with the row pass out of place, the final form (R 1.54 s, S20
  0.24 s, S40 0.12 s against 0.62 s, B 0.20 s against 0.28 s, C 0.047 s).
- *The first time block* (`tb3`, on the form before the last, all counted runs quiet; `keep/tables/time_tb3.md`):
  worker seconds fell on every list, the stack's steps fell on B, R and C, and on S20 they were 0.116 s above the
  base over five movies against a floor of 0.071 s. The instrumented copy put it in the row pass (item 7).
  The block is the record of that form; the rules below were all run again on the final tree.
- *The final tree against the phase's start* (reported, `keep/tables/compare_p3g_vs_p2bf_<list>.csv`): the same
  patch decisions; drift within 1.9e-6 px and weights within 5.2e-7 on every movie; local shifts within 0.003 px
  on nine movies of ten and 0.025 px on the second movie of B, where one raw patch shift moved by 2 px;
  `intg` RMS over the base's standard deviation at most 0.0078. The rounding is that of the cropped transform
  (another order of the same sums), of the shift and of the dose step.

**Rules on the final tree** (`keep/src_p3g`, each run once).

- *Thread rule* (`--thread-identity`, 1 against 30 threads, seed 1): status 0 on B, R, S20, S40 and C
  (`keep/tables/thread_p3g_<list>.csv`).
- *Quality rule* (`--within`, six-seed baselines, base at one thread, the final tree at 30): status 0 on all five
  lists (`keep/tables/within_p3g_<list>.csv`). The aligner's counts are equal at 1 and 30 threads
  (`keep/tables/counts_p3g_sci.md`).
- *Two sizes of the frames' batch.* On S40 a copy with a bound of 536,870,912 bytes (3 frames a batch instead of
  27, and fewer patches a batch) gave `--identity` status 0 against the final tree's run
  (`keep/tables/identity_p3g_batch536870912_S40.csv`, `keep/patches/p3g_batch_536870912.patch`). In the tester a
  movie of seven frames reduced in batches of seven, three and one, under teams of one, two and three, has the
  same bytes.
- *The controls of the sums* (suite `movie stack` of `unit_motion`, 877 assertions in the area).
  Constant frames, as the policy asks: `forctf` is the constant and `intg` the constant, or the constant over
  the square root of the frame count with dose weighting, through the sums of shifted frames and through the
  patch model's sums, on a movie read, aligned and summed as production does it.
  The field control: frames of three cosines (12, 10 and their sum, in cycles a frame of 384 x 320) seen through
  a strain about the frame's centre that grows with time and adds whole cycles a frame, so that every frame
  holds whole cycles too and its dose-weighted form is known exactly; four frames, weights 0.1 to 0.4, 80
  e/A2 at 0.3 A. The model is the field's inverse to third order in time and moves the frame's edge by 27 px.
  Both sums are held against the frames' closed forms read at the model's positions, to the bound of the
  bilinear interpolation (`pi^2 f^2 / 2` of each wave's amplitude: 0.016 for `forctf`, 0.004 for `intg`), and the
  sums of frames shifted as a whole against the closed forms themselves (1e-4).
  A planted drift: the alignment of whole frames finds it within 0.1 px and the shifted frames sum to the scene
  at rest (correlation above 0.98): the corrective shift's sign, which no test held before.
  A scaled frame's spectrum against the Fourier components of the native pixels by definition (2e-5), on a
  scaled size that was rounded (130 to 98), so that the two samplings differ.
  A forced team of three gives the serial bits of both sums on both paths, with scaling and dose weighting.
- *Plants* (`keep/tools/p3_plants.py`, six builds of copies, `keep/patches/p3_plant_<set>.patch`,
  `keep/tables/p3_plants.txt`): 18 of 18 caught, among them the dose weights applied after the warp (every frame
  warped, then weighted, then summed), one frame left out of a sum, the frames' weights left out, the dose
  weights not applied to the warped sum, the shift's sign, the warp's sign, the origin's sign in both
  transforms, a batch written to the wrong frames, the scalar weight left out, the sum grouped by the team, the
  transform counts. The readers' mutations, with five new ones for the counts: 51 of 51 caught
  (`keep/tables/p3_reader_plants.txt`).
- *Rule 5 for the movie* (`keep/tables/p3_rule5_checks.txt`). 5.1: the scaled frames, their spectra, the patches'
  windows and rows are arrays; `type(image)` is left in `simple_movie_stack.f90` for the native frames and the
  gain (reading, gain, repair, the reduction's input) and for the three micrographs the iterator gets; no
  optimiser is called a row. 5.2: one byte bound for the frames' batch and the patches' batch, both shown not to
  reach a result. 5.6: the counts above, in the record and the reader. 5.8: no module of the movie has a
  variable at module level.

**Time rule.** Time block `tb3g` on the final tree (base, final, final, base on the timing block of every list,
30 threads, seed 1; all twenty runs quiet at the first attempt; `keep/tables/time_tb3g.md`, made by
`keep/tools/p3_time_table.py`). Seconds over five movies, the two runs of each side; "stack" is the sum of the
stack's steps (item 11).

| List | Quantity | base | final | difference of the means | floor |
| --- | --- | --- | --- | --- | --- |
| B | worker seconds | 17.086, 16.282 | 12.159, 12.100 | -4.554 | 1.029 |
| B | transform and crop | 1.358, 1.357 | 0.814, 0.812 | -0.544 | 0.021 |
| B | stack | 3.569, 3.571 | 2.362, 2.333 | -1.222 | 0.069 |
| R | worker seconds | 63.430, 59.132 | 43.444, 41.708 | -18.705 | 2.733 |
| R | transform and crop | 11.384, 11.374 | 5.821, 5.814 | -5.562 | 0.039 |
| R | stack | 14.515, 14.530 | 8.258, 8.191 | -6.298 | 0.038 |
| S20 | worker seconds | 27.022, 24.221 | 13.487, 13.967 | -11.894 | 2.768 |
| S20 | transform and crop | 5.587, 5.438 | 1.046, 1.067 | -4.456 | 0.068 |
| S20 | stack | 6.901, 6.749 | 2.441, 2.471 | -4.369 | 0.071 |
| S40 | worker seconds | 17.268, 14.827 | 10.156, 10.016 | -5.961 | 1.256 |
| S40 | transform and crop | 2.936, 2.959 | 0.521, 0.545 | -2.414 | 0.068 |
| S40 | stack | 3.616, 3.644 | 1.288, 1.310 | -2.331 | 0.063 |
| C | worker seconds | 7.599, 7.417 | 5.978, 6.126 | -1.456 | 0.193 |
| C | transform and crop | 0.248, 0.246 | 0.174, 0.166 | -0.077 | 0.008 |
| C | stack | 0.801, 0.802 | 0.621, 0.610 | -0.186 | 0.013 |

The rule holds on every list: worker seconds and the stack's steps are below the base, each run of the final
tree by more than the floor. The cropped transform's own test holds too: its step's timer fell by more than its
floor in both runs on every list. Steps the table marks slower, and why:

- *Frames to real space*: R +0.153 s, S20 +0.086, S40 +0.079, C +0.012 over five movies (B +0.007, inside its
  floor). The step now copies every spectrum before it transforms it, and touches a second array of the
  movie's size and a buffer a thread for the first time (item 3). On B, R and C the dose step repays it
  several times over (-0.65, -0.85, -0.11 s); on the EER lists, which have no dose weighting, it is a cost of
  17 ms a movie, inside a stack that is 0.9 s (S20) and 0.47 s (S40) a movie faster.
- *Frame shift* on R, +0.013 s over five movies (0.056 and 0.040 against 0.035): one of the two runs.
- *The two sums* on S40, +0.005 s against a floor of 0.005, and the weighted sum on S20, +0.003 s.
- *Power spectra* (`motion_correct_mic2spec`, not changed): R +0.021 s, S20 +0.039, S40 +0.037 over five movies.
- *The CTF fit's refinement on the EER lists, not diagnosed to its cause.* S20 +0.47 s and S40 +0.30 s over five
  movies (C +0.06; B and R level), in code this phase does not touch and with nearly the same counts (S20
  12,855 evolution scores against 12,458 and 12,764). The seconds a score are 0.24 ms on the base and on Phase
  2's tree for every movie; on this phase's trees they are 0.24 ms for a process's first movie and 0.26 to
  0.35 ms for some later ones, differently from run to run for the same movie, on S20 and S40 only. What was
  excluded, each with an instrument outside the diff or a run (`keep/tools/p3_ctf_score_time.sh`, patches
  `keep/patches/p3g_leak.patch`, `p3g_eer_lifetime.patch`, `p3g_ctf_addr.patch`, `p3g_pause.patch`): the kernels
  of the reduction (the first stack tree, `p3a`, with the base's transforms, has it; Phase 2's tree has not);
  the release of the stack's arrays (kept unreleased: unchanged); the decoder's lifetime (kept to the movie's
  end as the base had it: unchanged); the OpenMP wait policy (active and passive: unchanged, and 0.24 ms on
  Phase 2's tree under both); where the allocator puts the spectrum and the memoised tables (page-aligned alike
  in fast and slow movies); a transient after the motion step (a pause of 2 s before the fit: unchanged). It is
  a state of the process that lasts, on the lists whose movies are EER. Each score of that refinement is a
  parallel region of its own over one small array, the pattern the plan's decision 11 names and Phase 4
  replaces; Phase 4's time block has the fit as its changed step and will show whether it goes with those
  regions. It is carried there as the first item, and into the report.
- *The CTF's resolution estimate*, +1 ms a movie, as in Phase 2's block.

**Gates on the final tree.** Release and Debug fast gates: 15 of 15 each (`repo/build.logs/fast_gate_1.log`,
`repo/build_debug.logs/fast_gate_1.log`); `scripts/check_tree.sh` exit 0; the docs check 0 problems;
`unit_motion` 877 assertions in Release and in Debug, `unit_image` 1,060, `unit_numerics` 3,776, `unit_stream
suite=preprocessing` 65. The repository's tree is `keep/src_p3g`.

**Size.** `simple_motion_correct.f90` went from 786 to 220 lines and `simple_movie_stack.f90` has 579; the four
image files gained 239 lines for the five kernels on stacks (the image form of the warp went). The production
code is 276 lines larger than at the phase's start: the movie's own code is the size it was, and the kernels
are new. The new tester has 564 lines.

**Left as found, and proposals.**

- `image%shift2Dserial` and `shift_stack` hold the same loop twice (item 4), and `shift2Dserial_into` a third
  time: one loop for all three would move the image method's bits by rounding in every program that shifts.
- Frames of 4096 x 4096: the base's step "transform and crop" takes 0.62 s for an S40 movie (27 frames, each
  transformed in place by the image type on a thread of its own), the final tree's 0.12 s. The in-place 1D
  transform of 4096 points did not scale with the team here (item 7); whether the image type's in-place 2D
  plans have the same trouble at powers of two is worth a look outside this plan.
- The scaled frames' two samplings (item 10), and a voltage of 300 kV in the model unless dose weighting is
  on: both are the base's behaviour, kept for the bytes and written into the policy's list of limitations.
- `motion_patched%correct` returns the plot's name ending in a null character, and the iterator stores that
  under `mceps`: as before.
- `motion_patched%set_nframes` has no caller and `set_poly_coeffs` only the tester's field control: left.
- `schedule(static)` on a machine of two kinds of cores leaves the fast cores idle at the end of every loop; the
  base's loop over frames was `guided`. The kernels of this phase are static, as the run's rules ask.
- Skills (`simple-main-motion`, `simple-main-image`) name what moved; the sentences are listed for the report
  (R11). `docs/guides/preprocess_bench.md` lacks the new columns: Phase 5 (its row).
- For Phase 4: `keep/src_p3g` and `keep/build_p3g` are this phase's final tree; the latest candidate's runs at
  seed 1 are `keep/runs/p3g_<list>_sci_s1_t30`.

### Phase 4, the CTF fit in batches (2026-12-29, M5 Ultra, DONE)

Every exit item is met, and the three checkpoints stand, both steps of 4c among them. Paths are under the run
directory `/Users/hael/agent_runs/preprocess_batched`; `keep/` is its `scratch/keep/`. The phase's start is Phase
3's final tree (`keep/src_p3g`, build `keep/build_p3g`); the checkpoints are `keep/src_p4a` (4a), `keep/src_p4b`
(4b), `keep/src_p4c0` (4b with the evolution in its resumable form, the stream's draws), `keep/src_p4c1` (4c, the
bins in lockstep on keyed draws), `keep/src_p4c2` (4c, trials in blocks), `keep/src_p4f` (that with the
record's counts) and the final tree `keep/src_p4g` with the build `keep/build_p4g`, which is the repository's
tree. An instrument named by its patch is the snapshot it was cut
from with that patch applied.

**What changed.**

- *The tiles are one array.* `ctf_estimate_fit` holds `tiles(box, box, n)`: the micrograph's windows gathered,
  each normalised and its edge average removed, transformed a batch at a time by `fft_noshift_stack` (the batch
  bounded in bytes, `TILE_BATCH_BYTES`, 4 GiB: every list's tiles are one batch), and kept as amplitudes. The
  micrograph's spectrum is their mean and a patch's spectrum a weighted sum over them, built on one work array a
  thread. The images a tile and a patch, and the work images sized by the run's thread count, are gone.
- *A spectrum is a row.* `rows(npix, 0:npatches)` holds the micrograph's spectrum (row 0) and the patches' over
  the pixels of the resolution mask, beside `sq_msk` and `ang_msk`, the squared spatial frequency and the angle
  of each pixel, gathered once from the memoised maps. `pspec` stays an image: it is a product (the diagnostic,
  the resolution estimate).
- *The cost module holds kernels only* (`simple_ctf_estimate_cost.f90`, 642 lines at the phase's start, 273 now):
  `ctf_grid_costs` (every defocus and phase of the grid in one batch), `ctf_abs_costs` (the evolution's cost of a
  batch of vectors on a row), `ctf_abs_sums` (its sums over a block of pixels), `ctf_fit_sums` and `ctf_fit_terms`
  (the continuous cost's sums over a block of pixels; cost, gradient and Gauss-Newton curvature from the sums).
  The three types that each wrapped an optimiser (`ctf_estimate_cost1D`, `ctf_estimate_cost2D`,
  `ctf_estimate_cost4Dcont`) are gone, with the wrappers the factory called back through. The analytic-gradient
  copy of the CTF formula is where it was, now in `ctf_fit_sums`; no copy of the formula changed.
- *The continuous fits in lockstep* (4b; decision 4). `fit_rows` holds an `lm_state` of the library's engine a
  fit; a round evaluates the trial points of all live fits (`rows_terms`: one parallel loop over fit and block
  of pixels, a fit's blocks added in their order) and supplies each its cost, gradient and curvature; a fit that
  is done takes no further trial. The six bins' fits are one batch on row 0, the patches' fits one batch on
  their rows. The stops are the ones the factory's `'lm'` adapter derives from the specification the L-BFGS-B
  fit ran with (relative stops of 1e7 machine epsilons, 1e-5 on the free gradient); the bound of rounds is
  `CONT_MAXROUNDS = 62`. L-BFGS-B is no longer called by the CTF fit.
- *The evolution can be resumed* (4c; decision 11, R15). `opt_de` has `begin` (the population), `advance` (hands
  out what is to be scored next: the members, then a block of trials built from the population as it stands,
  no more than the budget leaves; 0 when it has stopped), `supply` (takes the costs in that order: a trial
  replaces its member when it is no worse, the best moves when the trial is no worse, the tolerance is tested
  after the block) and `get_best`. `minimize` is the loop over that form on the scalar cost. `opt_spec` gained
  `nblock` (1 unless given) and `draw_key` with `keyed`: with a key every draw is the keyed variate of the key's
  next ordinal, without one the stream's as before.
- *The six bins in lockstep, in blocks.* `srch` sets the six starts from the grid and calls `evolve` once: six
  `opt_de` states with their bounds, starts and keys; what the bins that have not stopped hand out is scored by
  one call of `ctf_abs_costs` (one parallel loop over vector and block of pixels), and each bin takes its costs
  back. The budget is 400 trials a bin (`EVOL_MAXTRIALS`), the block 103 (`EVOL_BLOCK`): a bin is scored in five
  rounds (its 103 members, then blocks of 103, 103, 103 and 91), where the phase's start took 503 scores one at
  a time, each a parallel region. Ties are as they were: of equal fits the first bin's stands.
- *Keyed draws.* `simple_rnd`'s table has `RND_PROG_CTF`, `RND_PASS_EVOLVE` and `RND_FAM_EVOLUTION`: the key is
  the seed (the run's when it has one, the constant of decision 7 otherwise: `rnd_seed_if_given`), the
  micrograph (the lane of the hash of its file name without the folder), the defocus bin as `reference` and the
  draw's ordinal within the bin. `ctf_estimate_iter` builds the scope and passes it to `ctf_estimate_fit%new`,
  the one new argument of the constructor. `new` still calls `seed_rnd` and still memoises the process-wide
  tables; the fit itself takes nothing from the stream any more.
- *The record.* `CTF_ESTIMATE` records gained `DE rounds`, `DE bins on the budget`, `continuous rounds` and
  `continuous fits on the bound`; the reader shows them (`ctf_de_rounds`, `ctf_de_bins_on_the_budget`,
  `ctf_continuous_rounds`, `ctf_continuous_fits_on_the_bound`), leaves the cells of older records blank and
  refuses a record that holds some of them or a negative one.
- *An array kernel in the image subsystem*: `dampen_central_cross(spec(:,:))`, which the image's
  `dampen_pspec_central_cross` now calls.

**Files added to the table, with their reasons.**

- `src/main/image/simple_image_freq_anal.f90`: the dampening of a spectrum's central cross on an array. The
  patches' spectra are arrays now and the routine existed only as an image method; the method calls the kernel,
  so there is one copy.
- `src/main/ctf/simple_ctf_estimate_iter.f90`: its call of the fit's constructor, which takes the key of the
  micrograph's draws, with the import and the one line that names the micrograph. The iterator is the first
  place that knows the file name; no strategy and no commander is touched (R17).

**Decisions under delegation** (numbered for this entry).

1. The cost module becomes kernels on rows and the drivers move into `ctf_estimate_fit`: a type that held an
   optimiser and pointers to one spectrum cannot score a batch, and three of them were three layers between the
   fit and its arithmetic. The fit drives `lm_state` and `opt_de` itself, as the motion aligner drives
   `lm_state`.
2. The kernels take the CTF domain's own records (`ctfparams`, a `ctf` object) for the microscope's constants:
   the same domain, no object of another (contract 5.7).
3. The phase-start layout of a tile's spectrum is reproduced: its last column holds the component `h = box/2`
   (the loop over `h` ran to `+box/2` and the clamped index wrote it over `h = box/2 - 1`). Outside the
   resolution mask it reaches the ice fraction only; with the correct column `icefrac` moved in its last bit on
   four lists. Kept for the bytes, with a comment that says so; a proposal below.
4. The truth fixture (the fit's tester): a micrograph of 1024 x 768 at 1.3 A, strips of 64 pixels along x under
   the transfer function of a defocus that rises by 0.16 um across the field about 1.8 um, astigmatism 0.06 um
   at 40 degrees, white noise on top; a second case with a phase shift of 0.9 rad that is fitted. The first
   form had 0.12 um of astigmatism, which the fit's tolerance (0.05 um: the evolution's cost rejects a
   difference of the defoci above 0.1) does not admit; it was changed before any candidate was judged, and the
   base measured on the final form. Margins: 0.005 um (the plan's), and 0.02 rad for the phase, set here:
   0.005 um of defocus is up to 0.12 rad at 5 A. (Corrected at the close: Phase 0 had frozen these margins at
   0.001 um and 0.05 rad, and the tester carries those now; every checkpoint's errors are inside them. See
   Phase 5.)
5. The bound of rounds of the continuous fits (decision 4, R20) started at 62, the top of the base's 95th
   percentiles of evaluations a solve (Phase 0: bins 33 to 62, patches 27 to 35). On the truth fixture no fit
   ended on it and 124 gave the same errors to every printed digit: frozen at 62 before a list was judged.
6. `ctf_estimate_cost4Dcont` and its solver comparison went when 4b stood; its curvature oracle runs on the
   kernels, and its isotropic case became the kernel's contract (without astigmatism the angle has neither
   gradient nor curvature).
7. The always-mutated component of a trial takes no draw. The phase-start loop wrote
   `i == jrand .or. ran3() <= CR`: a Release build skips the call when the first operand decides and a Debug
   build makes it, so the two build types evolved differently (the instrument below shows it). The resumable
   form writes Release's order. A Debug build now takes production's draws and differs from a Release build
   only in the last bits, where Release contracts a product and a sum.
8. No batch cost pointer in `opt_spec`. The phase notes allow one; the fit drives its six states itself and
   scores them with its kernel, so a pointer would have had the tester as its only caller. The case "a block
   through the batch cost" is `ctf_abs_costs` on a block of vectors (`test_evolution_costs`, `test_block_sums`).
9. The block's size by a rule frozen before its table was made (R4, R15): sizes 8, 16, 32, 64, 103; the
   fixture's two cases at seeds 1 to 6 of the keyed draws; the error of the mean defocus, the error of the
   astigmatism and the fit's final correlation; for the block of one the range over the seeds `[lo, hi]` of each
   quantity and case and its width `w`, floored at 1e-4; a size passes when every value is inside
   `[lo - w, hi + w]`; the block is the largest size that passes.
10. The evolution's rounds and the bins that took their whole budget are in the record (contract 5.3), beside
    the continuous fits' counts that R20 asks for.
11. The time rule's changed step is the CTF fit's total (`ctf_s`), with the refinement's and the patches'
    timers beside it; their floors are Phase 0's.

**What the runs found, checkpoint by checkpoint.**

- *4a, tiles, spectra and the grid in batches; the base's evolutions and continuous solves.* An instrument with
  a tile's transform by the image type (`keep/patches/p4a_imgfft.patch`) first gave R identical and `_ctf.txt`
  changed on B, S20, S40 and C by the last float32 bit of `icefrac`; a dump of both trees' arrays
  (`keep/tools/p4a_dump_instr.py`, `keep/tables/p4a_dump_*.txt`) showed the mask's pixels identical and the last
  column not (item 3). With the layout reproduced the instrument gave `--identity` status 0 on all five lists
  (`keep/tables/identity_p4aimg_<list>.csv`), and so did 4a itself, with the tiles transformed as a stack
  (`keep/tables/identity_p4a_<list>.csv`): no product changed, so 4a needed no rounding argument. Quality rule
  status 0 on all five (`keep/tables/within_p4a_<list>.csv`). Two sizes of the tiles' batch give the same bits
  (the tester: thirty tiles in one batch and five at a time under a team of three).
- *The truth fixture on the base* (`keep/tools/p4_truth_base.py`, the instrument in a copy of `keep/src_base`, one
  thread because the base sizes its tile images by the run's thread count; `keep/tables/p4_truth_base.txt`):
  fixed phase: mean defocus 1.7839e-3 um, astigmatism 5.5202e-3, patches 3.0068e-2; fitted phase: 4.8760e-3,
  4.8768e-3, 2.8485e-2 um and 2.9841e-2 rad, the same for seeds 1, 2 and 3 (the base seeds its stream by the
  ordinal of the fit). These are the tester's constants. 4a gives them to the printed digits.
- *4b, the continuous fits in lockstep.* Truth (`keep/tables/p4_truth_p4b.txt`): 1.7759e-3, 5.5027e-3, 3.0055e-2;
  4.8976e-3, 4.7535e-3, 2.8573e-2 um, 3.0184e-2 rad: inside the base's plus the margins; no fit on the bound.
  On the gallery, each rule once (`keep/tables/p4b_rules.log`): thread rule status 0 and quality rule status 0
  on all five lists. Fits on the bound of 62 rounds, of the two movies' bins and patches: B 3, R 2, S20 2,
  S40 2, C 2.
- *4c, the instrument first* (`keep/tools/p4c_record.py`, `keep/patches/p4c_record_p3g.patch`: a cost in the
  optimiser tester that records every vector it is asked for, three cases, a Release and a Debug build;
  `keep/tables/p4c_record_p3g.txt`). On the phase's start the two build types differ in every vector and in the
  stream's position afterwards (item 7). On the resumable form (`keep/tables/p4c_record_p4c0.txt`) the Release
  build gives the phase-start's Release record to every bit: 320, 253 and 430 evaluations, the checksum of all
  vectors, the result, its cost and the stream's next variate. The Debug build leaves the stream where Release
  leaves it and ends within 3 units in the last place. On the gallery that tree (`p4c0`: 4b with the resumable
  `minimize`) gave `--identity` status 0 against 4b on all five lists (`keep/tables/identity_p4c0_<list>.csv`):
  the evolution's client kept its bytes. (C's first run was refused by the reader before anything was compared:
  92.43 % of a motion record accounted for, the lists having run beside a build; run alone, status 0.)
- *4c, step one: six bins in lockstep on keyed draws* (`p4c1`). Truth at seeds 1 to 3
  (`keep/tables/p4_truth_p4c1.txt`): largest errors 1.8165e-3, 5.5916e-3, 3.0107e-2; 5.0490e-3, 4.8695e-3,
  2.8610e-2 um, 3.1651e-2 rad; one bin's continuous fit on the bound at seed 2. Thread rule status 0 and quality
  rule status 0 on all five lists (`keep/tables/p4c1_rules.log`). An instrument that runs the bins one after
  the other to their end on the keys they have in lockstep (`keep/patches/p4c_inturn.patch`) gave `--identity`
  status 0 against `p4c1` on all five lists (`keep/tables/identity_p4c1k_<list>.csv`): the step changed the
  draws and nothing else.
- *4c, step two: trials in blocks.* The block's table (`keep/tables/p4c_block_p4c1.txt`, rule
  `keep/tools/p4c_block_judge.py`, status 0): every size passes; the farthest value outside the block-of-one's
  range, in its widths (1 allowed): 8: 0.625, 16: 0.136, 32: 0.221, 64: 0.085, 103: 0.189. The fit's final
  correlation is the same to six digits for every size and seed (0.237043; 0.224328 to 0.224329). The block is
  103, frozen before a list was judged. On its rules (`p4c2`, `keep/tables/p4c2_rules.log`,
  `keep/tables/p4_truth_p4c2.txt`): truth 1.8128e-3, 5.5930e-3, 3.0093e-2; 4.9093e-3, 4.8616e-3, 2.8508e-2 um,
  3.0079e-2 rad, no fit on the bound; thread rule status 0 and quality rule status 0 on all five lists.
- *A look at the steps' time, not a verdict* (`keep/tools/p3_ctf_score_time.sh`, the timing block at 30 threads,
  one tree after the other; `keep/tables/p4c_ctf_time_look.txt`). CTF refinement seconds over five movies, phase
  start / 4b / step one / step two: S20 3.69 / 3.25 / 0.95 / 0.45; S40 3.72 / 3.27 / 0.90 / 0.43; B 3.26 / 3.16 /
  0.91 / 0.43; C 3.09 / 3.06 / 1.05 / 0.53; R 3.22 / 3.19 / 0.90 / 0.43. Each step is faster than the one
  before it on every list.
- *The open item of Phase 3* (the refinement on the EER lists: 0.26 to 0.35 ms a score on some later movies of
  a process, against 0.24). It is still there in 4b (0.27 to 0.29 ms on the fourth and fifth movie of S20 and
  S40) and gone with the lockstep: 0.066 to 0.079 ms a score in step one and 0.032 to 0.039 in step two, on
  every movie of every list. What suffered was the parallel region a score, of which a micrograph's fit had
  about 3,000 and now has five; why later movies of an EER list paid more for them was not found, and no longer
  matters to this code.

- *The first time block and the tiles* (`tb4`, on `keep/src_p4f`, the form before the last; 21 runs, one refused
  by `quiet` and run again; `keep/tables/time_tb4.md`). Worker seconds and the fit fell by more than their floors
  on every list; the table marked the tile spectra slower on R (+0.105 s over five movies). An instrument
  (`keep/patches/p4f_instr.patch`, `keep/tables/p4f_instr_<tag>_<list>.txt`) put a third of the step in each of
  its three parts on R (0.061, 0.057 and 0.053 s) and far less on B (0.013, 0.021, 0.007): each part touched a
  new array of the tiles' size for the first time (the windows, the half spectra, the amplitudes), and a tile
  cost four times as much on R, where the process has just released a movie of 20 GB. With the windows gathered
  and normalised in the tiles' own array, transformed from there and overwritten by the amplitudes, the step
  went from 0.171 to 0.131 s on R and from 0.040 to 0.030 s on B in the instrumented copy; a smaller batch on top
  (64 MiB) gave R 0.120 s and B 0.055 s, more short loops for less first touch, and was not taken. The in-place
  form was adopted (one array fewer; a batch now counts 8 bytes a pixel): the final tree is `keep/src_p4g`, with
  `--identity` status 0 against `p4f` on all five lists (`keep/tables/identity_p4g_<list>.csv`), and every rule
  below was run on it.

**Rules on the final tree** (`keep/src_p4g`, each run once).

- *Truth rule* (the fit's tester, and the instrument at seeds 1 to 3 of the keyed draws,
  `keep/tables/p4_truth_p4g.txt`). Largest errors, with the base's in brackets: fixed phase: mean defocus
  1.8128e-3 um (1.7839e-3), astigmatism 5.5930e-3 (5.5202e-3), patches 3.0093e-2 (3.0068e-2); fitted phase:
  4.9093e-3 (4.8760e-3), 4.8616e-3 (4.8768e-3), 2.8508e-2 (2.8485e-2) um and 3.0079e-2 rad (2.9841e-2): all
  inside the base's plus the margins (0.005 um, 0.02 rad). No continuous fit on the bound of rounds.
- *Thread rule* (`--thread-identity`, 1 against 30 threads, seed 1): status 0 on B, R, S20, S40 and C
  (`keep/tables/thread_p4g_<list>.csv`).
- *Quality rule* (`--within`, six-seed baselines, base at one thread, the final tree at 30): status 0 on all five
  lists (`keep/tables/within_p4g_<list>.csv`).
- *The rows that ended on a bound, on every list* (R20). Continuous fits that used all 62 rounds: on the
  scientific block (two movies; `keep/tables/p4f_ctf_counts.txt`, the same bytes as `p4g`) B 3 of 52 fits, R 4
  of 68, S20 3 of 44, S40 3 of 44, C 2 of 20; on the timing block (five movies; `keep/tables/counts_tb4g_ctf.txt`)
  B 7 of 130, R 9 of 170, S20 5 of 110, S40 7 of 110, C 6 of 50. The instrument's lists of trials show where
  they are: one or two of a micrograph's six bins, a patch rarely (a patch's fit takes 11 to 59 trials). Every
  bin's evolution takes its whole budget of 400 trials, in five rounds, as the base's did one score at a time.
  The counts are equal at 1 and 30 threads and in the two runs of the time block.
- *`minimize` on a recorded cost.* The instrument's record above (bit for bit in a Release build); in the tree,
  `test_de_stream_draws` holds what no build type changes: the evaluations (320 and 253), the stream's next
  variate after the evolution, and the result within 1e-5 of the recorded one. `simple_opt_tester`'s earlier
  cases (`test_de_quadratic`, `test_de_npop`, `test_start_at_origin`) pass unchanged.
- *Six in lockstep as six in turn.* `test_de_lockstep`: six keyed evolutions with their own bounds and starts,
  run in turn by `minimize` and then in lockstep with their trials scored as one batch, end on the same bits, for
  blocks of one and of eight; whole blocks are scored within the budget; a keyed evolution takes nothing from
  the stream; another key is another evolution. On the gallery, the in-turn instrument above.
- *A block through the batch cost.* `test_evolution_costs` (a proposal of excessive astigmatism costs 1 and is
  not scored; on the model's own spectrum the truth costs -1 and any other vector more) and `test_block_sums` (a
  block of eight vectors has the serial costs under teams of one to five, and a vector scored alone the cost it
  has in the block; the plant is the sum in a team's grouping).
- *`test=stream_preproc`*: exit 0 on the base and on the final tree, five simulated movies validated against
  their truth, 98 checks passed (`keep/tables/p4_stream_preproc.txt`, the logs in `keep/runs/p4_units/`).
- *Plants* (`keep/tools/p4_plants.py`, six builds of copies, `keep/patches/p4_plant_<set>.patch`,
  `keep/tables/p4_plants.txt`, set A again on the final tree in `keep/tables/p4g_plants_A.txt`): 22 checks, 21
  caught by the fault planted for them, among them the bound of rounds at 3, a rejected proposal scored, a draw
  for the always-mutated component, the byte bound ignored, a block's phase taken from its first vector, the
  angle's derivative without astigmatism, the draws' ordinal shared between states, a sum that follows the
  team, the cost's sign, a keyed evolution drawing from the stream, another amplification factor, patches of
  equal weights, the amplitude contrast's phase, the gradient's sign, a trial short of the budget, the key's bin
  ignored, the squared frequencies scaled, a block beyond the budget, the fitted angle moved. Not caught: the
  curvature oracle with the rank-one term of the normalised model dropped. On the oracle's fixture that term is
  below its tolerance of 1e-3; the oracle is the base's check, moved onto the kernels, and is shown to fail on
  the matrix doubled (set F). The readers' mutations, with three new ones for the counts: 54 of 54 caught
  (`keep/tables/p4_reader_plants.txt`).
- *Rule 5 for the fit* (by search in `src/main/ctf`). 5.1: the tiles, the rows and the vectors of a block are
  arrays; no `type(image)` is inside a search or a sum (the fit keeps images for the micrograph it is given and
  for its products: the spectrum, the diagnostic, the resolution estimate); no optimiser's `minimize` and no
  factory is called in the folder. 5.2: the tiles' batch is bounded in bytes and two sizes give the same bits;
  the rows of a micrograph are one array of the mask's pixels times its patches and one (tens of MB on the
  gallery) and the evolutions' batch is six bins' members or blocks; a fit that is done keeps its place and
  takes no further trial. 5.3: every loop has a constant bound (`CONT_MAXROUNDS`, `EVOL_MAXTRIALS`, `EVOL_BLOCK`),
  and the record holds the rounds, the evaluations and what ended on a bound of both searches, equal in two
  runs and at two thread counts. 5.4: the thread rule. 5.5: rows are single precision; the sums over blocks of
  pixels, the costs, the accept tests and the solves are double. 5.7: the kernels take arrays, scalars and the
  CTF's own records.

**Time rule.** Time block `tb4g` on the final tree (base, final, final, base on the timing block of every list,
30 threads, seed 1; 21 runs, one refused by `quiet` and run again; `keep/tables/time_tb4g.md`, made by
`keep/tools/p4_time_table.py`). Seconds over five movies, the two runs of each side.

| List | Quantity | base | final | difference of the means | floor |
| --- | --- | --- | --- | --- | --- |
| B | worker seconds | 16.755, 16.025 | 9.131, 9.113 | -7.268 | 1.029 |
| B | the CTF fit | 3.986, 3.994 | 1.079, 1.072 | -2.915 | 0.073 |
| B | refinement (evolutions and the bins' fits) | 3.202, 3.245 | 0.444, 0.437 | -2.783 | 0.036 |
| B | patch refinement | 0.281, 0.251 | 0.315, 0.312 | +0.047 | 0.046 |
| R | worker seconds | 62.636, 58.997 | 37.023, 37.240 | -23.685 | 2.733 |
| R | the CTF fit | 4.152, 4.090 | 1.283, 1.270 | -2.845 | 0.047 |
| R | refinement | 3.291, 3.234 | 0.427, 0.425 | -2.837 | 0.033 |
| R | patch refinement | 0.273, 0.263 | 0.411, 0.410 | +0.142 | 0.046 |
| S20 | worker seconds | 26.464, 23.365 | 10.006, 11.543 | -14.140 | 2.768 |
| S20 | the CTF fit | 3.798, 3.689 | 0.996, 1.086 | -2.703 | 0.072 |
| S20 | refinement | 3.124, 3.001 | 0.411, 0.465 | -2.625 | 0.049 |
| S20 | patch refinement | 0.232, 0.246 | 0.273, 0.285 | +0.040 | 0.054 |
| S40 | worker seconds | 14.740, 14.774 | 6.606, 6.675 | -8.117 | 1.256 |
| S40 | the CTF fit | 3.888, 3.830 | 0.954, 0.970 | -2.897 | 0.105 |
| S40 | refinement | 3.202, 3.136 | 0.431, 0.433 | -2.737 | 0.095 |
| S40 | patch refinement | 0.239, 0.249 | 0.231, 0.237 | -0.010 | 0.038 |
| C | worker seconds | 7.693, 7.493 | 3.327, 3.543 | -4.158 | 0.193 |
| C | the CTF fit | 3.601, 3.546 | 0.822, 0.824 | -2.751 | 0.037 |
| C | refinement | 3.165, 3.131 | 0.532, 0.534 | -2.615 | 0.022 |
| C | patch refinement | 0.213, 0.192 | 0.105, 0.106 | -0.097 | 0.044 |

The rule holds on every list: worker seconds and the changed step, the CTF fit, are below the base, each run of
the final tree by more than the floor. A micrograph's fit takes about 0.2 s where it took 0.8 s, and a list's
worker seconds are 43 to 61 % of the base's. Steps the table marks slower, and why:

- *Patch refinement* on B (+0.047 s over five movies, at its floor of 0.046) and R (+0.142 s); S20 +0.040 inside
  its floor, S40 level, C faster. Diagnosed with the instrument: the step is the patches' fits (R 0.33 s, B
  0.29 s of it; their rows 0.08 and 0.03 s). A Levenberg-Marquardt fit takes more evaluations at these stops
  than L-BFGS-B did (continuous evaluations over five movies, bins and patches: B 4,099 against 2,977, R 4,846
  against 3,026, S20 3,434 against 2,340, S40 3,512 against 2,507, C 1,648 against 1,017), each evaluation also
  forms the curvature's sums, and a batch runs as many rounds as its slowest fit. It is the method decision 4
  asks for, judged as result-changing; the fit as a whole is 2.7 to 2.9 s faster over five movies.
- *Tile spectra* on R, +0.048 s over five movies (B, S40 and C fall, S20 level). The first touch of the tiles'
  array and of the batch's half spectra (above). The base paid it in "fit setup", where it made an image a tile:
  setup and tiles together are 0.338 s on the base and 0.175 s on the final tree for R.
- *Mean spectrum* on R, +0.003 s; *grid search* on R, +0.001 s; *reading and filter* on B, +0.004 s (the
  iterator's reading, not changed): at their floors of 0 to 3 ms.
- *The CTF's resolution estimate*, +1 ms a movie, as in every block since Phase 1.
- Motion's steps, which this phase did not touch. *Frames to real space* (R +0.140, S20 +0.060, S40 +0.078,
  C +0.013) and *power spectra* (R +0.015): as in Phase 3's block, diagnosed there. *The global discrete search
  on S40*, +0.068 s over five movies (0.046 s a movie against 0.033 on every movie): Phase 3's block has it too
  (+0.081) and Phase 2's has not (+0.001); Phase 3's entry does not list it. It came with the whole frames
  aligned as a stack of half spectra; it is not diagnosed and goes into the report. *Outlier curation on S20*,
  +0.041 s over five movies, in both blocks of this phase and not in Phase 3's (0.062, 0.072, 0.076, 0.053,
  0.048 s for the five movies against 0.062, 0.069, 0.062, 0.042, 0.044): the first movie is level and the
  later ones, which follow a fit in the same process, are 5 to 15 ms slower. Not diagnosed further; reported.

**Gates on the final tree.** Release and Debug fast gates: 15 of 15 each (`repo/build.logs/fast_gate_1.log`,
`repo/build_debug.logs/fast_gate_1.log`), both builds without a warning of this run's (the one warning of a
full build, in `simple_ui_visibility_tester.f90`, is the base's); `scripts/check_tree.sh` exit 0
(`keep/tables/p4_exit_check_tree.log`); the docs check 0 problems; `unit_image` 1,067 assertions, `unit_numerics`
3,800. The repository's tree is `keep/src_p4g`.

**Size.** The three production files of the fit and the evolution (`simple_ctf_estimate_cost.f90`,
`simple_ctf_estimate_fit.f90`, `simple_opt_de.f90`) had 2,416 lines at the phase's start and have 2,355: the
cost module went from 642 to 273, the fit from 1,614 to 1,819 (it holds the drivers now), the evolution from
160 to 263. The cost tester went from 343 to 247 lines and the fit's tester from 132 to 260.

**Left as found, and proposals.**

- The last column of a tile's spectrum (item 3): the component at `h = box/2` stands where `h = box/2 - 1`
  belongs, in the tiles, the micrograph's spectrum and the patches'. Outside the resolution mask, it reaches
  the ice fraction's last bit. Proposal: write the right column, as a change of its own.
- Fits on the bound of 62 rounds: one or two of a micrograph's six bins. The bound is the frozen one (item 5);
  whether a bin that is not going to win should stop earlier, or the stops of the continuous fits should be
  looser than L-BFGS-B's were, is a question for the maintainer with the report's numbers.
- The curvature oracle does not see the rank-one term of the normalised model on its fixture (the plants).
- `opt_de` now evolves the same way in a Debug and a Release build up to rounding (item 7): any Debug run of a
  program that uses `'de'` changed its trajectory.
- `ctf_estimate_fit%new` still calls `seed_rnd`, as the phase notes ask; nothing in the fit reads the stream.
- `glob_count`, a debug counter at module level in `simple_ctf_estimate_fit.f90`, is the base's and is left.
- S40's global discrete search and S20's outlier curation (the time rule, above).
- Skills (`simple-main-ctf`, `simple-main-opt`, `simple-main-image`) name what moved: the sentences are listed
  for the report (`keep/reports/phase4_skill_sentences.txt`, R11). `docs/guides/preprocess_bench.md` lacks the
  four new columns: Phase 5 (its row). The plans of the earlier `'lm'` work
  (`AI_notes/notes/planned/lm_optimizer.md`, `lm_optimizer_report.md`) name `ctf_estimate_cost4Dcont`: they are
  another piece of work's record and are not edited.
- For Phase 5: `keep/src_p4g` and `keep/build_p4g` are the final tree; the latest candidate's runs at seed 1 are
  `keep/runs/p4g_<list>_sci_s1_t30`; the time blocks of the final tree are `tb4g`.

### Phase 5, the close (2026-12-29, M5 Ultra, DONE)

Every exit item is met. Paths are under the run directory `/Users/hael/agent_runs/preprocess_batched`; `keep/` is its
`scratch/keep/`. The final tree is the repository's working tree: the sources of `keep/src_p4g` (build
`keep/build_p4g`, which the closing runs used) with one tester's two constants changed (below), built again as
`repo/build` (Release) and `repo/build_debug` (Debug). The report is `preprocess_batched_report.md` beside this plan.

**What changed in this phase.**

- `docs/guides/preprocess_bench.md`: the columns that Phases 2, 3 and 4 added to the reader (the alignment's
  counts, the transforms and the frames of a batch, the fit's rounds and what ended on a bound).
- `AI_notes/specification/fortran-indexes/`: regenerated (`perl scripts/tools/gen_fortran_indexes.pl --root src
  --out AI_notes/specification/fortran-indexes`); the new modules are in and the retired ones out. The code map
  and the test inventory are written by the build and ignored by git.
- `src/main/ctf/simple_ctf_estimate_fit_tester.f90`: the truth margins of the planted fits are 0.001 microns and
  0.05 rad, as Phase 0 froze them. Phase 4 had written 0.005 microns and 0.02 rad, the plan's guess and a figure
  of its own; the close found it when reading Phase 0's entry for the report. The file got a row in the table
  with this phase. No verdict moves: the largest excess of any checkpoint's error over the base's is 1.7e-4
  microns (step one of 4c, the mean defocus with a fitted phase) and 1.8e-3 rad, and the suite passes with the
  frozen margins (`unit_image` 1,067 assertions).
- `AI_notes/notes/README.md`: this plan's row and no other. The report. This entry.
- The two algorithm pages and the two policies of the table needed no change in this phase: Phases 2 to 4
  brought them in line when the code changed, and the docs check passes.

**The closing block, a list** (the scientific runs `keep/runs/p5_<list>_sci_s1_t1` and `_t30`, log
`keep/tables/p5_rules.log`; the time block `tb5`, base, final, final, base on the timing block at 30 threads, seed
1, all twenty runs quiet at the first attempt, `keep/tables/tb5_block.log` and `time_tb5.md`). The thread rule is
`--thread-identity` between 1 and 30 threads; the quality rule `--within` of the final tree at 30 threads against
the base at one thread under the six-seed baselines; each ran once.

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

The time rule holds on every list: worker seconds and each changed step are below the base, each run of the
final tree by more than its floor; a list's worker seconds are 40 to 63 % of the base's. No time block of an
earlier phase was left open. Steps `time_tb5.md` marks slower: frames to real space (R +0.142, S20 +0.060, S40
+0.086, C +0.007 s over five movies), the frame shift on R (+0.010), power spectra (R +0.014, S40 +0.075) and
the two sums on S40 (+0.018, one of the two runs): Phase 3's entry; the CTF's patch refinement (R +0.170), tile
spectra (R +0.049), mean spectrum (R +0.001), resolution estimate (+1 ms a movie) and reading (S20, S40 +0.004 to
+0.005): Phase 4's entry; S40's global discrete search (+0.088) and S20's outlier curation (+0.033), which no
phase diagnosed and the report lists; and S40's input in one of the final tree's two runs (4.18 s against 1.60 s:
the reading of the EER files, as in two of the base's four runs of Phase 0).

The wide fields are those of the baselines (Phase 1): the gallery does not show a change in them, they are held
to their tolerance all the same and pass, and the truth fixtures carry them. The bounds on which rows end are the
base's own outer bounds (10 discrete and 5 continuous iterations a patch, 400 trials a bin) and the two this run
set (24 rounds of a frame's solve, 62 of a CTF fit). The counts are equal at 1 and 30 threads.

**Suites** (`keep/tables/p5_suites_release.txt`, `p5_suites_debug.txt`; logs `keep/runs/p5_units/`). In table order
and with `SIMPLE_UNIT_ORDER=reverse`, in the Release and in the Debug build, the same counts all four times:
`unit_motion` 877 assertions, `unit_numerics` 3,800, `unit_image` 1,067, `unit_stream suite=preprocessing` 65, none
failed. `test=stream_preproc`: exit 0 in both builds, five simulated movies validated against their truth, 98
checks passed. `simulated_workflow suite=6vxx`, once, on the final Release build, 22 minutes: exit 0, 49
checks passed and none failed; 679 particles extracted, the map against the truth at FSC 0.143: 4.23 A (the
test's bound is 6 A), docking correlation 0.995 (`keep/runs/p5_units/final_simulated_workflow_6vxx.log`):
reported, a robustness profile.

**The maintainer's compiler** (`keep/tools/p5_pixi_compile.py`; `keep/tables/p5_pixi_release.txt`,
`p5_pixi_debug.txt`). gfortran 15.3 of `~/src/SIMPLE/.pixi/envs/default`, run with the commands of the trees'
`compile_commands.json`, the compiler replaced and the module folder a scratch folder. It cannot read the module
files of the run's gfortran 16.2, so the 766 files the changed ones depend on were compiled first for their
module files (`-fsyntax-only`), and the 41 changed Fortran files whole: 41 without a warning under the Release
flags and 41 under the Debug flags.

**Rule 5 by search** (`keep/tables/p5_rule5_checks.txt`). 5.1: no optimiser is named in `src/main/motion` outside
testers; in `src/main/ctf` only the six `opt_de` states of the evolutions, whose batch is a block of trials;
`type(image)` is absent from the aligner, its kernels, the patch model and the cost module, and is left in
`simple_movie_stack.f90` for the native frames, the gain and the micrographs, in `simple_motion_correct.f90` for
its two procedures on images, and in the fit for the micrograph and its products. 5.2 and 5.3: the bounds are
named constants (`MOTION_BATCH_BYTES`, `TILE_BATCH_BYTES`, `MAXITS_DCORR`, `MAXITS_CORR`, `MAXROUNDS`,
`CONT_MAXROUNDS`, `EVOL_MAXTRIALS`, `EVOL_BLOCK`), and the record's counts are in the tables above. 5.4: the
thread rule; no draw from the stream in the production files of motion and the fit (`seed_rnd` in the fit's
constructor is the one name, kept as the phase notes ask), and one OpenMP reduction, an integer count in the
thumbnail's spectrum. 5.5 and 5.7: Phases 2 to 4. 5.6: the transform counts are written to the record and
refused by the reader when a native frame is not transformed once. 5.8: no variable at module level in the
movie's modules.

**The artifacts** (`keep/tools/p5_forctf.sh`, `p5_read.py`; `keep/read/<list>/<base|final>/`, 857 MB, with an
`INDEX.md` in every folder and one above them). For the first two movies of every list: `intg`, the thumbnail and
the CTF diagnostic of the preprocess run (the base at one thread, `keep/runs/base_<list>_sci_s1_t1`; the final
tree at 30, `keep/runs/p5_<list>_sci_s1_t30`) and `forctf` of a run of `prg=motion_correct` on the same two movies
with the same keys, seed and thread count, not timed. That run's model and `intg` against the preprocess run's,
by bytes (`keep/tables/p5_forctf_bytes.txt`): on the final tree the same for both movies of every list; on the
base the same for the first movie and different for the second on every list, as the plan foresaw (the base's
draws follow from what ran before a movie in the process: a CTF fit in one program and none in the other). So on
the base the second movie's `forctf` is of another trajectory than its `intg`; the index says so beside it.

**Gates on the final tree.** Release and Debug: built without a warning of the run's, fast gates 15 of 15 each
(`repo/build.logs/fast_gate_1.log`, `repo/build_debug.logs/fast_gate_1.log`); `scripts/check_tree.sh` exit 0
(`keep/tables/p5_exit_check_tree.log`); the docs check 0 problems (`keep/tables/p5_exit_docs_check.log`).

**Exit, item by item.** Release and Debug with their gates and the static gate: met. The touched areas' suites,
also in reverse order, `unit_stream suite=preprocessing`, `test=stream_preproc`: met. The closing block on every
list: the time rule, the quality rule and the thread rule met on B, R, S20, S40 and C; no block was open. Rule
5's checks by search: met. The artifacts with the capture of `forctf`: made. Every changed Fortran file under the
maintainer's compiler, Release and Debug flags: met. The generated maps: regenerated. The report: written, in
the guide's order, with the accepted programs and their checkpoints, the wide fields and the rows on a bound,
the boundary table, the evolution's two steps, the sums' share and the x86 block.
