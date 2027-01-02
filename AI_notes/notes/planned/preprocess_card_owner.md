# Preprocessing on the card, second pass: one owner of the card, several movies a launch

Status, 2027-01-01: launched at 15:10 as the unattended run `preprocess_card_owner` and stopped at 16:49, in its
Phase 0, at the maintainer's word ("it was premature to start this"): a review
of this plan, in a file beside it, had not been read. Revised the same day after that review, and again that evening after a second review, by a fresh agent against the
code; what they changed is listed in section 10. **Not resumed: nothing starts without the maintainer's word.**
Decisions 9 and 12 were ruled that evening: the parts feed one owner, and the owner is the run's master. The stopped run's tree and
records are in `/Users/hael/agent_runs/preprocess_card_owner` (the flow refitted, its gates passed, the steady runs
of four lists). Written against `2beb6d391`. It follows the run `preprocess_card_port`
([its plan](preprocess_card_port.md)), whose flow passed its gates of precision and identity and gained too little
on a node. Supersedes: the way that plan's Phases 2 to 4 drive the flow (a part a lane, a movie a launch); the
flow's kernels, devices and tests are the base here. Depends on: the flow, which is
`/Users/hael/agent_runs/preprocess_card_owner_inputs/flow.diff` (the first run's diff against `53fdc4ac0` without
its plan; validated: yes, on Metal, and refitted onto `2beb6d391` by the stopped run; not on master); mlx-fortran at
`f3f95cd` (validated: yes), and on the Blackwell the maintainer's CUDA changes of 2027-01-01, in mlx-fortran since
its commit `cbd1455` (validated: yes, on that card). Written after
[the guide](../../guides/how2write_agent_plans.md).

## 1. Why

The first run built the whole flow (the searches, the frames and the sums of motion correction on the GPU) and
measured it on a node of 30 cores, where a block of 20 movies took longer than the host route on B, S40 and C
(12.7 to 14.0 s, 11.7 to 14.3, 4.9 to 7.0) and less on S20 (23.9 to 17.3). Its own records say why. List B,
milliseconds a movie, from the `MOTION_CORRECT_BENCH_PART*` records of that run's `scratch/keep/runs_p4.noindex`:

| Step | Host, six parts of five threads | GPU route, six parts of five | GPU route, one worker of 30 threads | Host, one worker of 30 threads |
| --- | ---: | ---: | ---: | ---: |
| reading the frames | 541 | 727 | 465 | 631 |
| gain, outliers, transform and crop | 402 | 463 | 144 | 137 |
| searches, frames and sums (what was ported) | 1,859 | 1,330 | 544 | 607 |
| spectra and files | 168 | 169 | 126 | 126 |
| a movie | 2,980 | 2,703 | 1,288 | 1,513 |

- **With the card to itself the ported part takes what 30 host threads take**: B 544 against 607 ms, S20 794
  against 785, S40 348 against 411, C 250 against 260, R 1,108 against 1,333. Against four threads it is about three
  times faster.
- **Six parts queue on the card.** On B each takes 2.4 times as long there as one part alone, and together they
  pass 2.5 times as many movies through it as one part does (S20 2.3, S40 1.8, C 2.2; R's two parts pass no more
  than one). One part leaves the card idle much of its time.
- **Cores and card take turns.** A part's cores wait while it is on the card, and the card waits for that part
  while it reads. Half of a movie and more is host work the port did not touch.
- **The frames are read in a serial loop** (`movie_stack`'s `read` loop): 0.45 s a movie on B and 4.9 s on R, the
  same at four and at thirty threads, over half of R's movie.
- **The reduction stays with the cores, and most of it is one transform.** Of its seconds the padded transform and
  the crop hold 63 to 77 % (B at 30 threads: gain 24 ms a movie, repair 26, transform and crop 86; at six parts of
  five 40, 51 and 313; R at 30 threads 142, 250 and 1,258). The first run's probe has the card's transform 4 to 13
  times faster than 30 threads on B, S and C, and slower on R's frame (36 to 40 ms against 25).
- **A movie pays its set-up alone.** A search builds its tables in `begin` and frees them in `finish`, twice a
  patched movie; the kernel objects are tied to the number of rows and are made again when the whole-frame search
  and the patch search alternate. A part's sixth of the card makes the whole-frame search work in turns of frames,
  with two evaluations a turn and every row shifted twice.

Arithmetic on these numbers, not a measurement: the host route passes 2.0, 1.0, 2.2 and 5.5 movies a second on B,
S20, S40 and C; the card passed 4.5, 2.9, 5.3 and 8.6 with six parts sharing it. What a launch of several movies
gives beyond that is not measured. On CUDA only single operations were measured (the probe of 2027-01-01): the
transforms there are 3 to 8 times slower than the M5's, and an upload crosses at 3.4 to 3.9 GB/s.

### What the stopped run's Phase 0 and the review added

Seconds a movie. The steady columns are the launched plan's measure (60 movies less 20, over 40) on the refitted
flow with its six lanes, two runs a point; section 7 says why they are provisional. The host's work outside the
ported steps is preparation (reading, decoding, gain, repair, transform and crop), the finish (spectra, files) and
the CTF step, from the `MOTION_CORRECT` and `CTF_ESTIMATE` records of the 60-movie GPU runs. The records are the
stopped run's: `scratch/keep/tables/p0steady/steady_runs.csv` and the `BENCH` folders under
`scratch/keep/runs_p0steady.noindex`; C's largest footprints are in `RESOURCES_BENCH_PART5.txt` of the first long
GPU run and `PART3.txt` of the second.

| List | Host, steady | Flow with six lanes, steady | Saved | Needed (70 % of the host) | Host work, one movie at a time at 30 threads, reading and transform free | Host work in parts of five or six threads, a node |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| B | 0.516 | 0.403 | 22 % | 0.361 | 0.330 | 0.22 |
| S20 | 0.892 | 0.794 | 11 % | 0.624 | 0.663 | 0.47 to 0.50 |
| S40 | 0.628 | 0.577 | 8 % | 0.440 | 0.548 | 0.33 to 0.38 |
| C | 0.195 | 0.158 | 19 % | 0.136 | 0.159 | 0.047 |

- **The flow as it is saves 8 to 22 %**, none of the four the 30 %.
- **One process that prepares and finishes a movie at a time cannot reach the 30 % on S20, S40 and C**, even with
  the reading and the transform at no cost (the review's reconstruction from the first run's worker of 30
  threads). This plan as launched had that schedule and left its measurement to a late phase.
- **Parts of five or six threads do keep up**, before any change to the reader: the host's work is below what is
  needed on all four lists, by 14 to 65 %. They do it because several movies are in work at once, each with a
  small team.
- **The card has the room by arithmetic**: six chains of one movie each passed a movie in 0.22, 0.34, 0.19 and
  0.12 s (section 1). So the flow's loss is coupling: a part waits for the card and the card for a part.
- **C goes over its memory estimate** in the flow as it is: 9.4 and 10.4 GB a part against 8.9 GB estimated, in
  both 60-movie runs, with 1.5 GB at the allocator's peak and 2.0 GB in its cache. The cause is not known.
- **The launched measure is biased and its verdict unguarded.** Twenty movies over six parts are 4, 4, 3, 3, 3 and
  3, sixty are ten each: the slope gives 0.150 where the sustained value is 0.167 of a part's seconds, 10 % low,
  and not equally for a route with another number of workers. The reader pooled runs of different layouts into
  one slope, and its noise floor (9 to 11 % of the host's value here) guarded a loss and not a gain.
- **A movie's chain made 2,100 to 7,600 library calls and sent 46 to 174 MB of alignment terms.** Calls are not
  launches; the evaluations that block are what a launch of several movies should cut, and they are not counted yet.
- **The openings were not the loss.** Six parts open at once, about 2.5 s each and not 15 s of the node's time;
  with the openings taken out of the flow's work no list saved 30 % in the first run either.
- **What gained, a step** (the first run's report): the patch searches' continuous solves were 1.7 to 3.7 times
  faster and the two warped sums two to nine; the whole-frame solves, the frames' shift and the plain sum were
  slower on every list. A whole-frame solve has 20 to 54 rows where a patch search has thousands: the whole-frame
  searches of a launch's movies in one call give it rows, with the search unchanged.

The review's reconstruction behind the fifth column, seconds a movie from the first run's one GPU worker of 30
threads, five movies a list (`scratch/keep/tables/p4` and `runs_p4.noindex/p4w_gpu_*_t30*` of that run):

| List | Read and allocate | Gain, repair, EER decoding | Transform and crop | Ported steps | Other motion work | CTF step |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| B | 0.465 | 0.050 | 0.094 | 0.544 | 0.135 | 0.103 |
| S20 | 0.068 | 0.398 | 0.190 | 0.794 | 0.147 | 0.104 |
| S40 | 0.061 | 0.304 | 0.083 | 0.348 | 0.138 | 0.093 |
| C | 0.026 | 0.012 | 0.025 | 0.250 | 0.085 | 0.048 |
| R | 4.903 | 0.401 | 1.268 | 1.108 | 0.196 | 0.123 |

A movie's float32 payload, native frames against work spectra: B 1.37 and 0.65 GB, S20 3.62 and 1.20, S40 1.81
and 0.60, C 0.30 and 0.30, R 20.36 and 1.99. Over a link of 3.8 GB/s the native frames cost 0.19, 0.64, 0.32,
nothing and 4.83 s a movie more: arithmetic for where the reduction is placed (section 2), not a measured loss.

## 2. Contract

The first plan's contract holds (the key `mlx` and its default `no`, one route a run chosen before dispatch, the
kernels' rules, the seam, float32 and the precision rule, the draws, the image formation) except where this
section says otherwise.

- **The owner.** At `mlx=yes` one process owns a card for the whole run: it opens the route once, owns the session,
  the budget, the traffic record and the two devices, and is the only process that calls MLX. The thread that
  opened the route makes every MLX call. The owner prepares and finishes no movie (decision 9). It is the run's
  master, which works the launches while its parts prepare and finish (decision 12): the parts stay
  lanes of one kind, one team and one record, all on the host.
- **A launch.** The owner sends the movies of a launch to the card together, and every device step runs once for
  all of them. A launch is the movies handed over and waiting that share their tables: the native sampling and both
  physical lengths, the padded, work and output grids, the frames kept, the EER fraction, the search bands, the
  B-factor, the voltage and the dose. What a movie does not share is indexed by the movie. Its width is at most
  the number the estimate gives and at most the width where the chain's seconds a movie stop falling, a constant
  of the backend that this run measures. The owner does not wait for a full launch while the card is free. A movie
  whose search asks for another patch grid goes again in a launch of its own.
- **Company.** A movie's products do not depend on the movies it shares a launch with, nor on their number or
  order, nor on the thread count, nor on the memory the owner was given: the same bytes alone and in any launch. A
  launch's composition follows the arrival of its movies, so without this rule two runs of one data set would
  differ. Two things follow. A movie's keys and tests are its own: the start shifts' keys (the whole-frame search,
  the patch's original number, the retry's pass for the movie that retries), its best iteration, its convergence,
  its offsets and its weights; a retry shifts no frame twice and touches no neighbour's sums. And a sum's order of
  addition does not follow the physical turns of frames, whose size follows memory: partial sums are grouped by a
  fixed block of frames.
- **The parts prepare and finish** (decision 9). The movies are prepared (reading, decoding, gain,
  repair, and the reduction where it is the host's) and finished (the transforms at the output size, the files,
  the CTF step and what `preprocess` does after it) by the parts: a process a part, a movie at a time in a part,
  every kernel called outside a parallel region as its contract says. A part hands a prepared movie to the owner,
  prepares its next one meanwhile, and finishes a movie when its results are back. Neither side waits for the
  other unless the other is the slower one. The parts write part files and the master the project, as at `mlx=no`.
- **The hand-off is bounded and copies no work spectra.** A movie's arrays cross between a part and the owner in
  memory the two share: the part writes its work spectra there where it makes them, the owner reads them once,
  and the results come back the same way. Where the card reduces, the native frames are gathered into the slot
  once, since an image owns its transform buffer; that copy is timed with the place. The memory is the
  repository's own (`shared_memory`, whose objects the master makes and passes to its lanes, as the part exchange
  of the refinements does): slots made once for the run's largest movie and used again, since the first writing
  of new shared memory is slow (measured 2027-01-01 with a probe of two processes: 14 GB/s on the M5 and 2.5 GB/s
  on dell2, against 40 and 13 GB/s into memory written before; objects of 4 and 8 GB worked, and a larger pool
  is shown to map before it is built on). A slot's state is published by a store that releases and read by a
  load that acquires: written last is not seen last between two processes without it. A part holds at most two
  movies that are not finished; the owner's queue holds what the estimate allows. A part or an owner that fails
  stops the run with its message, and nothing is left mapped.
- **Where there is no owner.** In one process (`nparts=1`, or one thread), and where the parts are not lanes of
  one node (scripts of a queue system), a part has its own route as the flow has it today, and the stages of a
  launch run one after another.
- **The reduction.** At `mlx=yes` a movie's frames, after the host's gain and repair, go up in batches of frames,
  and the card pads, transforms and crops them: the work spectra are made where they are used and are not sent. A
  frame's spectrum does not depend on its batch. Where the card is not the faster place (R's frame on Metal, by the first
  run's probe; a card behind a link, where the native frames are 2 to 10 times the work spectra's bytes), the host
  reduces as at `mlx=no` and the spectra go up. The place is decided once a run, before dispatch, by a rule of the
  backend that this run measures on the whole path, the transfer included: from the backend, the native and the
  work payload, the number of frames and the scratch; never from a timing at run time.
- **What crosses.** Up: a movie's frames once where the card reduces them, its work spectra once where the host
  does, and the small tables of a search. Down: the sums at the work size, the peaks and the solutions. Nothing of
  a frame's size comes back.
- **One set of stages, two schedules.** A movie has three stages: prepared on the host, worked (on the host at
  `mlx=no`, on the card at `mlx=yes`), finished on the host. `mlx=no` runs them one after another in each lane, as
  today; `mlx=yes` overlaps them across launches. No stage has a second copy.
- **A movie's state is the movie's.** Nothing of a movie in flight lives in `params` or in the driver: the patch
  grid, the band limits of the CTF step, the names and the row are held by the movie. (The flow writes the patch
  grid and the limits into `params` a movie at a time.)
- **The layout** (`resources_policy.md`). `nparts` and `nthr` given are used as given: at `mlx=yes` that many parts
  on the host, with the master on the card beside them where there is more than one. `nparts=0` at `mlx=yes`
  plans the parts that the host's memory and the cores allow, the cores the owner is measured to need taken out
  first, and the estimator gives the width of a launch for the largest input of the run. `nparts=0` at `mlx=no`
  is the first run's plan, the most lanes that fit. No estimate stops or shrinks a layout the command line gave.
- **Memory.** One bound covers what is live at once along the whole path, not the largest stage: the results of
  the previous launch that are not collected, the current launch's resident arrays with its transform scratch and
  the library's cache, the movies handed over and waiting, a retry, and in every part its frames, its output and
  the CTF step's scratch. On a card that shares the host's memory it is one sum; on a card with its own, the host
  and the device are bounded apart. The plan and the allocation use one fit predicate, for the width of a launch
  and for what the parts may hold. No measured footprint is above its estimate, over many launches in a row and
  not only at the first, and a part that cannot fill a planned launch still makes progress.
- **One text, and a backend's own route where measured.** A kernel has one text for Metal and CUDA. Where the
  shared route of one operation costs a backend a measured gain above the 30 % rule, in time or in device memory,
  that backend takes its own route for that operation: selected where the operation is owned, from the build's
  backend, with the same result, precision rule and tests on every route, and the measurement in the record.
- **Records.** A movie's record keeps its host steps. A launch's device steps are timed once a launch and written
  with the launch's movies; the reader gives a movie its share. The owner's record has three clocks: the seconds
  it worked on launches, the seconds it waited for a prepared movie, and the seconds the parts waited for room. A
  movie's record has its stamps on one clock: prepared, handed over, taken into a launch, first sent, last result,
  CTF done, row written, memory released. A launch's record has its width, the evaluations that blocked and the
  bytes sent, by kind. A step's timer still stops after its device work is evaluated.
- **The off state.** With `mlx=no` (the default) no line of the owner, the launch or the devices runs, no MLX call
  is made, and the bytes are the base's at any thread count.

## 3. Decisions and rulings

1. (Hans, 2027-01-01) One owner of the card, several movies a launch, their number from memory, the host preparing
   ahead. "Do we need to consider a lane-free implementation and send several movies at the time to the card?" and
   "So we would them estimate how many movies to send based on memory considerations and while the GPU is
   computing, the CPU reads and prepares movies to send?"; then "Plan the lane-free run". This replaces, for the GPU
   route of these programs, the resident lanes of the first plan's decision 6 and its ruling R2.
2. (Hans, 2027-01-01) The start-up is not judged: "Who cares about 2 s." The first plan's keep rule charged six
   parts' openings to a block of 20 movies. Here the judged number is the sustained rate (section 7).
3. (as recommended, with the launch; not ruled by itself; the measure revised after the review) **What is judged,
   and that no rule removes code.** The sustained movies a second of a node at each route's planned layout, on the
   five lists, and a verdict against the house rule of 30 % that can also say "not decided" (section 7). The tree is handed over whole whatever the verdict. The
   first run took its flow out of the tree by its plan's rule: "What is the point of fetching an inferior
   implementation."
4. (as recommended, with the launch) **Company as bytes.** The company rule of section 2 is an identity gate,
   judged by `cmp`. An operation whose result depends on its company is run a movie at a time inside the launch,
   at the cost of that operation's gain, and recorded. That alone does not meet the rule: a sum added in turns of
   frames depends on the turn's size, so its order of addition is fixed apart from the turns (section 2).
5. (as recommended, with the launch) **The layout keys.** No new key; `nparts=0` with `mlx=yes` gives one owner a
   card. The width of a launch is the estimator's and the backend's measured constant, and has no key.
6. (Hans, 2027-01-01) **The reduction on the card is built in this run**, and it closes on the Blackwell: "Why
   leave things out? Inlcude the reduction and a closing on the blackwell drafe the sepc, and launch". What of the
   reduction goes up is the planning session's design and stands with the launch: the padded transform and the
   crop, which hold most of its seconds; the gain and the repair stay with the host, which owns their draws and
   positions; the place follows the frame's size and the backend (section 2).
7. (Hans, 2027-01-01, the same words) **The run closes on the dell's Blackwell** (Phase 10). On the batched inverse
   of mlx-fortran he ruled that day: "Cuda is very important" and "In cases like this we absolutely need cuda
   specific devs". So where the closing measures that the shared route of one operation costs that card more than
   the 30 % rule, its own route is written there (section 2); what is larger than one operation is reported with
   its measurement.
8. Rulings of the first run that hold here (Hans, 2026-12-19 to 2026-12-31): method questions get their own note;
   the continuous solves follow the view solves' recipe; getting it in and tested by the maintainer comes before
   benchmarking, so the run measures lightly, with one quality block at the end; no pinning, the base is the
   clone's HEAD at the launch; the file table names files and guides; a guessed figure never stops the run;
   mlx-fortran is not changed by the run, a need is reported; `_thumb.jpg` is a declared difference between thread
   counts.
9. (Hans, 2027-01-01, by the choice "Parts feed one owner") **Who prepares and finishes the movies at `mlx=yes`:**
   the parts, as processes of a few threads each, which hand their movies to one owner process in shared memory
   (section 2). The other choices put to him were one process, and Phases 0 and 1 first. The plan as
   launched had one process with the host's work on its other threads. The review found that its first suggestion,
   an OpenMP region of two branches, cannot run the CTF step: `memoize_ft_maps` stops inside a parallel region
   before it looks whether the maps fit, `fft_crop_frames` must be called outside one, and the image class plans
   single-threaded transforms inside one. The table of section 1 adds that one movie at a time is too slow on
   three lists, and several movies at once on threads of one process is what the library's own rule forbids
   (movies are corrected one after another in a process) and would need an audit of every buffer a module keeps
   by thread number. What each choice means:
   - *Parts feed one owner.* The host's code runs as it does today and is measured to keep up. New code: memory
     shared between processes on macOS and Linux, the owner's role in the plan, and the messages between a part
     and the owner. At `mlx=yes` a given `nparts` counts the parts that prepare, with one owner beside them.
   - *One process.* No memory shared between processes. Either one movie at a time on the host, which section 1
     says misses the 30 % on S20, S40 and C unless decoding and the CTF step get faster, or the host's kernels
     made safe on concurrent threads, a change of the library's contracts that this plan does not cover.
10. (proposed) **The owner is judged before the reduction moves** (the review's order): at the end of Phase 6 the
   whole owner is measured against the flow reference (the flow with its six lanes as Phase 1 leaves it) and
   against the host route, both with Phase 1's reader, so that a faster reader is not credited to the card and
   the reduction's gain is seen by itself.
11. (proposed) **Three baselines, none pooled**: the host route at the base, the flow with its six lanes, and the
   host route after Phase 1. The verdict is against the last, at its own planned layout.
12. (Hans, 2027-01-01, by the choice "Master owns the card", with the words put to him: the planner and the
   controller may change) **The owner is the run's master.** The
   planner plans lanes of one kind: "lanes of two kinds or of unequal teams are never planned"
   (`simple_resource_plan.f90`), one route and one team for every lane (`simple_qsys_lanes`), one record for
   every part (`simple_allocation_record`); the maintainer's rule of 2026-12-17 says the same ("The whole idea of
   having mixed lanes is not going to fly"). A lane of a second kind for the owner breaks all three. The master
   as the owner breaks one sentence instead, that the master and the lanes compute in turn and the master
   reserves no cores: it already owns the shared memory, knows when the parts are done, and has its host bytes
   charged beside the lanes. Its cost: a step the controller's wait loop calls between the parts' events; in the
   planner the option of a master that works beside its lanes (its cores, its card where the card has its own
   memory, its line); those words of `resources_policy.md`; and a fault of the library ends the process that
   owns the project, where a lane's fault is an event. The other choices put to him: a lane of a second kind
   with a private program; or the owner charged in the preprocess demand module with the planner untouched,
   which cannot check a card with its own memory by the plan's predicate and leaves the plan's line wrong. How
   the step reaches the controller's loop and what the planner's option looks like are the run's, by the
   smallest change, with the refinements' plans unchanged.

Defaults taken without a question: the gallery lists, keys, blocks, seeds and tools of the first run, copied from
`/Users/hael/agent_runs/preprocess_card_port/scratch/keep` (`tools`, `lists`, `frozen`); the timed runs inside a
folder named `.noindex`; the names of new types and procedures; the long lists of Phase 0 (copy-on-write clones
of the gallery's movies under new names, as the stopped run made them).

## 4. Not in this plan

- A change of method: the searches, the fits, the weights, the repair and the CTF step are the host's as they are.
- The gain and the repair on the card, the EER decoding on the card, frames sent in their file's type: leads for
  the report where Phase 8's stamps or the Blackwell's link point at them.
- The stream and its node mode, `ctf_estimate` on the card, picking and extraction. A stream job on a node will
  ask the same planner and get the owner.
- Host kernels made safe for concurrent movies on threads of one process; the check of `memoize_ft_maps` is
  not removed or reordered.
- mlx-fortran and the view device's files (`src/main/pftc/`): not edited. The planner, the controller, the lanes
  and the part exchange serve the refinements too: they are changed only where the master as owner and a slot
  read before its part is done need it, by the smallest change, with their own suites run and the refinements'
  plans unchanged (`simple_resource_plan.f90` only under decision 12, in Phase 4).
- The owner for parts that are scripts of a queue system, on other nodes.
- The two copies of the Levenberg-Marquardt step that the flow carries (its report's finding 1) stay as they are
  and are named in the report.
- The other notes that edit files of this plan: [picking's second pass](../completed/pick_host_second_pass_report.md)
  (`simple_preprocess_strategy.f90`, the reader), under way on the dell, and
  [the headless stream benchmark](stream_headless_bench.md) (the reader). The diffs are fitted together at the read.

## 5. The shape of the code

The code should read as what it does: a movie is prepared, worked and finished, and an owner decides when.

- **`movie_stack`** (exists) stays the one type that takes a movie from its file to its products and holds its
  state. Its work gets three named stages with no hidden order between them, and everything a movie in flight
  needs moves into it from `params` and from the drivers' scalars.
- **A launch** (new, small) is the movies that go to the card together: their hand-offs, and where each movie's frames
  and patches lie in the device's arrays. It holds data; it is not a procedure with a type around it.
- **`movie_gpu_pass`** (exists) becomes the owner: the route, the devices and the loop over launches. It knows
  nothing of motion correction and holds no movie's host state. It runs in the master, as a step the
  controller calls between the parts' events (decision 12).
- **A hand-off** (new, small) is one movie's slot in the memory the parts and the owner share, with its state:
  empty, prepared, taken, returned. The master lays the slots out before dispatch, as the part exchange does; each
  step of a slot's state has one writer, who publishes it last, through one helper that stores with release and
  loads with acquire. The stack's spectra and the returned sums live in
  the slot at `mlx=yes`, so nothing is copied to cross. What the worked stage reads and what it leaves is listed
  once, in the slot's layout, and is all that crosses. It builds on `shared_memory` and adds no second wrapper of
  the system's calls.
- **The devices** keep their ports. In the aligner a movie is more patches: its rows already lie along a patch
  dimension, its references are summed a patch, and `done`, the shifts and the results are a patch. The frames
  device gets a movie dimension in its sums, its warp and its dose weights, and one new step, the reduction of a
  batch of frames.
- **`simple_preprocess_demand`** answers at `mlx=yes`: the parts and the master's cores, the width of a launch,
  what a part may hold, and where a frame size is reduced, by the fit predicate it has.

```
the master, the card:   |  launch b: movies of parts 1..6   |  launch b+1                      |
a part, its cores:      |  prepare its next movie | finish a returned one | prepare | finish   |
```

## 6. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | none (refit, fixtures, baseline, the reader's modes, the stamps) | the flow's gates pass on the refitted tree; plants fail the reader's tests, the cases of section 7 among them |
| 1 | identical | bytes at `mlx=no` against the clone's HEAD, at 4 and 30 threads, twice |
| 2 | identical at both routes | bytes at `mlx=no` against HEAD and at `mlx=yes` against the refitted flow, at the flow's plan and in one process |
| 3 | identical at both routes | as Phase 2, with parts where the turns of frames are those of the flow (recorded in both runs); the overlap shown by the stamps; a failed part and a failed master; the slot's case of two processes |
| 4 | identical at both routes: the plan changes, a movie's bytes do not | as Phase 3 at the new plan; the planner's suite, the refinements' plans unchanged; the estimate rule |
| 5, 6 | result-changing at `mlx=yes` against the flow, identical at `mlx=no` | the company, repeat and thread rules as bytes; the device suites' precision and truth rules; at the end of 6 the owner's rate and memory by width |
| 7 | result-changing at `mlx=yes`, identical at `mlx=no` | the reduction's cases and its precision rule on real frames; both places timed with their transfers; the rules of Phases 5 and 6 |
| 8 | identical, or result-changing under Phase 5's gates | each item alone, with its seconds before and after |
| 9 | tests and records | all of the above on the final tree; the closing block; memory over many launches; the rate table and the verdict |
| 10 | none, or a fault the card shows and a route of its own | the Blackwell's rules of section 7; a changed file passes its phase's gate on both machines |

## 7. Acceptance

- **The sustained rate** (the judged number). One run of a long list (120 movies to begin with) at the route's
  planned layout (`nparts=0`), quiet by the first run's tool. Every movie has a stamp when its row is written,
  after the CTF step and the files, on the node's monotonic clock (`monotonic_ns`), with the process that finished
  it. For each such process its first two and last two completions are left out, and its rate is the least-squares
  slope of its count of completions against their times; the node's rate is the sum. A count between two
  completions is not used: where completions come in bursts (lanes in step, a launch of 8 or 12 movies) it read
  10 to 16 % off on synthetic stamps, differently for the two routes, and the slope read within 1 % at 120 movies.
  A run counts where every such process has at least sixteen completions, twelve of them kept, and, once launches
  are recorded (Phase 4), the run has at least ten; a list is lengthened for both routes alike until it does. Two runs a point. The command's
  whole seconds are recorded beside it and judge nothing.
- **What a run must be to count**: the plan it was given, recorded; its movies by name, each once and on the route
  asked; its settings; the parts' membership. Two runs of a point with different plans are two points: they are
  reported and never pooled, and a run is not repeated until a wanted plan appears.
- **A list's word**, from the four pairings of its two host runs and its two GPU runs: *gains* where every pairing
  saves at least 30 % of the host's seconds a movie; *rises* where every pairing is slower than the host by more
  than the list's margin; *neither* where every pairing lies between the two; *not decided* otherwise. The margin
  is the list's own noise, set in Phase 0 on unchanged code and frozen with the table: from four runs a route,
  one and a half times the largest difference between two runs of one route and one plan, as a fraction of their
  mean, the larger of the two routes', not below 2 %. Where it is above 10 % the list is run once more at twice
  its length, both routes, and is not decided if it still is. A list not decided stays so: more runs cannot
  change a word that needs every pairing, and the report gives its pairings. A route whose runs of a list got
  different plans, or that has no two runs of one plan for the margin, is not decided there.
- **The verdict**, written before any run of the new code. S20 and S40 are one data set cut two ways: both are
  reported, and the family S gains where both gain. *Faster* where at least two of B, S and C gain and none of the
  five lists rises; *slower* where two lists or more rise; *not decided* where a list that is not decided could
  change the word; *level* otherwise. This is not the first run's rule, which counted a block of 20 movies with
  its openings. Decision 3: the verdict is reported and removes nothing. A word on speed says nothing on memory:
  the estimate rule is reported beside it, and a route that fails it is said to fail it.
- **Against what** (decisions 10 and 11): the verdict compares the final tree's two routes, so the host has Phase
  1's reader. At the end of Phase 6 the owner is also compared with the flow reference: the flow with its six
  lanes as Phase 1 leaves it, whose install and rate table are frozen at that phase's exit. Later trees no longer
  run six lanes each on its own route.
- **The slope of the launched plan** (60 movies less 20) stays as a diagnostic on the runs the stopped phase made.
  It reads about 10 % low where 20 movies split unevenly over the parts; it judges nothing and is not run again.
- **The reader's cases**, with plants that fail: lanes in step and launches of 8 and of 12 movies are read within
  2 % of the planted rate; a point over two plans is refused; two repeats that disagree give "not decided" and
  never "gains"; two routes of equal speed read "neither"; a movie twice, a movie on the other route, a missing
  stamp and a process with fewer than sixteen completions are refused. The cases, with their stamps, are a file of
  their own, frozen at the end of Phase 0 and passed unchanged in every later phase: the reader's file changes,
  its rule does not.
- **Identity at `mlx=no`**: `cmp` on the products of the scientific block (the first two movies of each list,
  seed 1) against the clone's HEAD, with the exclusions the first run declared in its Phase 0 and none added.
- **Company, repeat, threads at `mlx=yes`**: `cmp` on a movie's products, names and seed unchanged, between a movie
  alone and in the lists `[A,B,C,D]`, `[D,C,B,A]`, `[B,A]` and `[C,D,A]` of each list's first four movies, and in
  its 20-movie node list; each twice; in one process at 4 and at 30 threads and with parts at `nparts=0`; and once
  with half the memory allowance, which changes the width and the turns. Every movie's bytes are equal in all of
  them, with the identity rule's exclusions. The device suites add what the gallery may not hold: a weak movie, one
  that converges early, one that retries, one rejected after its retry, a short last launch, and the turns of
  frames forced to both sides of a block's boundary. In Phases 3 and 4, where a launch is one movie, the lists fall away
  and the rest holds.
- **Precision and truth**: the device suites of `test=gpu_route` (`motion_align_device`, `movie_frames_device`)
  with their stand-ins in double, extended to launches of several movies and to the reduction, at the bounds they
  have (*measured* by the first run). The reduction's cases, against closed forms and the host's kernel: an
  impulse, a constant, a wave inside and one outside the crop, unequal padding of the two axes, a weak structure
  on a large background, a strong frame beside a weak one; judged on chosen coefficients and on the error without
  the zero-frequency term, which would hide a wrong crop. On real frames: the card's work spectra of the scientific
  block against the host's, the relative error a frame without that term below 1e-5 (*guessed*: float32 rounding;
  measured on the first movie of each list, set at three times that where it is rounding, a larger one is a fault).
- **The estimate rule**: no measured footprint above its estimate, host and device, by the reader's `estimate`
  mode, at every exit on the runs of the rate table (the flow went over its estimate on C at 60 movies and not at
  20); in the closing over at least forty launches in a row on C and on B, and again with two geometries in
  turn, where the footprint, its high-water mark, the library's active and cached bytes and the movies in each stage
  are recorded a launch and the footprint must level off. A rise that does not stop is a leak to find, not a larger estimate. Also with
  half the allowance, and with a part that cannot fill a launch.
- **The closing block**, once, on the final tree, `mlx=yes` against `mlx=no`, as the first plan's closing block
  has it: the quality rule by its second part (eight seeds a route, two movies a list); the ring correlation of
  the even and the odd sums; the delivered field of the planted movies, within that study's margin; and the sums
  (the halves add up to the sum without dose weights, the dose-weighted sum, an accepted, a retried and a rejected
  patch model, and the global-only sum, each against the host's). The first flow missed the quality rule at one
  seed on eight of ten movies and passed these four: the report keeps the two apart. The delivered field stays
  in the block because a ring band has held while the field failed (the grouped searches, in the planted movies' study).
- **On the Blackwell** (Phase 10), each a result and none a stop: the tree builds there with its tests and passes
  its fast gate and the device suites; identity at `mlx=no` against the base built there the same way; the company
  and repeat rules as bytes; the estimate rule; the ring correlation of `mlx=yes` against `mlx=no` on the
  scientific block; the rate table with the same verdict words, said apart from the M5's; a step's device
  seconds a movie beside the M5's, which is where a route of its own is looked for.
- **Reported, not gated**: the owner's clocks and a movie's stamps as a table of where a movie waits; the chain's
  seconds a movie, its blocking evaluations and its bytes sent against the width of a launch (1, 2, 4, 8 and on
  to the planned one), each list; the footprint against the width.
- **What the data cannot say**: the long lists are the gallery's movies under several names, read from the page
  cache: they time decoding and other draws, not a disk and not other specimens. S20 and S40 are one data set.
  Nothing here says what a stream of arriving movies gains or how long a movie waits in one.

## 8. Common rules and stop conditions

- No new key, parameter or environment variable. No floor, tolerance or assertion is relaxed. A file beyond the
  table gets its row before its edit. Code comments stand alone: none cites this plan, a decision or a document.
- The formatters on every touched Fortran file; `scripts/check_tree.sh` before every exit; a warning is fixed.
- Parallel code that is new or changed is run at 30 threads ten times with equal bytes before its phase exits.
- The central mechanism of a phase is shown to work on the production routines before code is built on it: the
  hand-off and the overlap in Phase 3, before Phase 4 starts.
- A guessed figure never stops the run: it is measured, set, and recorded with its evidence.
- The run commits nothing and leaves its tree for the maintainer's read.
- On the dell the run works in one new folder of its own, downloads nothing, and gives way to the run that is
  there: its jobs are niced and use a part of the cores while another run's driver is on that machine, and it
  times nothing then.
- **Stops**: the gallery or the first run's folder absent in Phase 0; identity at `mlx=no` lost and not restored
  by taking the change back; the company rule not met with the offending operation run a movie at a time and its
  sums in fixed blocks; the hand-off not shown to work on the M5 in Phase 3; a need to edit a file section 4
  puts out of bounds. The dell out of reach in Phase 10 is not a stop: the run ends with
  Phase 9's result and says so.
- **No ruling waives**: identity at `mlx=no`; the company rule; the device suites' precision rules; built and run
  before a phase is done.

## 9. Phases

- **Phase 0, the base and the baseline** (the stopped run did the refit, the builds, the flow's gates, the long
  lists and the first steady runs; what is left is marked *left*). Apply the flow's diff to the clone's HEAD and
  build Release and Debug with MLX and Release without. Make the long lists. *Left*: a completion stamp in every
  movie's record on both routes; the reader's `rate` mode and its cases of section 7, with plants; the rate
  table of the host route and of the flow with its six lanes, four runs a route, with each list's margin, frozen
  with the cases; C's overrun of its estimate in the flow as it is, recorded as a finding of its own with the part that
  showed it.
  Exit: three builds without a warning and their fast gates; the static gate; `unit_motion`, `unit_image`,
  `unit_ui`, `unit_parallel suite=resource_plan` and `gpu_route mlx=yes` without a failure; identity at `mlx=no`
  against HEAD on five lists; the repeat rule of the flow; the rate table of both routes.
- **Phase 1, the frames read in parallel.** The serial loop over a movie's frames becomes a loop over the team,
  a reader a thread, after a reading of `simple_imgfile`, `simple_imghead` and the TIFF calls for state two
  readers would share. Separate handles and buffers are not enough. The six declarations
  `class(ImgHead), pointer :: ptr => null()` of `simple_imgfile.f90` are saved, one pointer a routine for all
  threads, so a reader can set the directory on another reader's handle: they lose their initialisation. On the
  EER and gain path `TIFFMuteWarnings` and `TIFFUnMuteWarnings` keep the saved handler in one variable of
  `libtiff_funs.c`, which two readers overwrite: the pair is called outside the region, or the change is made
  without that variable. In the EER file the strips' traversal is told apart from the
  fractions' decoding, which is parallel already. A truncated file gives its error, not a hang or a wrong frame.
  Exit: the gate of section 6; `frame reading` a movie at 4 and 30 threads before and after, five lists; the
  rate table of both routes again: the host's is the baseline of decision 11, and the flow's, with this tree's
  install frozen, the flow reference of decision 10. If the frames cannot be read in parallel
  with equal bytes, the loop is put back, the reason recorded, and the run goes on.
- **Phase 2, a movie's state and its three stages.** In `movie_stack` and the iterator a movie is prepared, worked
  and finished, with no hidden order between the three; its state leaves `params` and the drivers' scalars (the
  patch grid, the band limits of the CTF step, the row, the names); the plot of the shifts and the retry's grid,
  which sit inside the search today, get their stage. One process and the flow's lanes as they are: nothing is
  handed over yet.
  Exit: the gate of section 6, at 4 and at 30 threads; what the worked stage reads and what it leaves, listed in
  Progress as the layout of the slot to come.
- **Phase 3, the hand-off and the owner, a movie a launch** (decisions 9 and 12). The slots in the memory the
  master shares with its parts, their states published through the helper that releases and acquires; a part's
  loop (prepare, publish, prepare its next, finish what came back, at most two unfinished); the owner's loop in
  the master, called between the parts' events; a movie's stamps on the node's clock. The kernels and the device
  calls are the flow's, a movie at a time. The plan is still the flow's, so the master's threads come on top of
  the parts' and no rate is judged.
  Exit: the gates of section 6; from the stamps of a run on the gallery, that a part prepares while its movie is
  with the owner; the CTF step run by the parts as at `mlx=no`; a part that fails while slots are prepared and
  taken, a master that fails in a launch, and a change of sampling between two movies, each ending with its
  message, no process of the run left and nothing mapped; the slot's case of two processes in
  `test=forked_process`; `unit_parallel`, `unit_ipc` and the part exchange's suite.
- **Phase 4, the plan and the records.** The plan of parts on the host and the master on the card: the master's
  cores, measured in Phase 3, taken out before the parts' teams; the card charged to the master by the plan's own
  predicate, also where the card has its own memory; the plan's line and what the reader expects of it; a given
  `nparts` used as given. The launch records and the owner's clocks.
  Exit: the gates of section 6; `unit_parallel suite=resource_plan` with the new cases, and the plans of
  refine3D, refine2D and flex_pca on its fixtures the same lines before and after; from the stamps, the seconds
  a movie waits at each stamp, the parts' rate of preparing and of finishing, each alone and together, and the
  owner's CPU seconds a movie; the rate against the flow reference, recorded and not judged.
- **Phase 5, several movies a launch: the searches.** In the aligner and its host driver: the spectra and the
  frames of a launch loaded with a movie's first frame a patch; the keys, the tests and the frame weights a
  movie; the tables made once a launch; the discrete iterations and the solves in lockstep over the launch's
  patches, a movie leaving when its own test says so and its rows no longer worked on; the patch fit and its
  retry a movie; the sums of a turn in fixed blocks.
  Exit: the gates of section 6 on the searches' products (shifts, tracks, models), the reordered lists and the
  forced turns among them; the suites extended, with plants; the chain's seconds, blocking evaluations and bytes
  a movie at widths 1, 2, 4, 8 and the planned one.
- **Phase 6, several movies a launch: the frames and the sums.** In the frames device: the load, the plain sum,
  the shift, the inverse, the dose weights and the warped sums with a movie dimension; the warp kernel's grid,
  output, coefficients and frame offset a movie; the estimator's terms of a launch and of what waits.
  Exit: the gates of section 6 on every product; the estimate rule at every width; **the owner judged** (decision
  10): its rate and its footprint at widths 1, 2, 4, 8 and on to the planned one, against the flow reference and
  the host route, each list; the width set at the smallest one within the list's margin of the best, as the
  backend's constant.
- **Phase 7, the reduction on the card.** A step of the frames device that takes a batch of native frames and
  leaves their work spectra, with its stand-in and its cases; the stack's reduction by it where the estimator
  places it on the card; both places timed on the whole path, the transfer of the native frames against that of
  the work spectra included, on the gallery's four frame sizes; the rule of this backend written from that; the
  memory terms of a batch and of the frames that wait.
  Exit: the gates of section 6; the estimate rule; a movie's seconds on the path with the host reducing and with
  the card reducing, each list; the rate and the stamps' table.
- **Phase 8, what bounds the node.** From the stamps of the long lists: the stage where a movie waits longest and
  the process that is busy while others wait. A full queue does not name the bound: the stage that serves slowest
  does. Where it is the parts: their reading and decoding, then the serial steps of a movie's finish. Where it is
  the owner: the evaluations that repeat one before them, the rows shifted twice in a turn, the done patches that
  are shifted again, the owner's own cores. An item is kept where it gains 5 % of a list's seconds a movie
  (*guessed*) and meets its gate; the others are recorded with their mechanism.
  Exit: each item's seconds before and after; what is left as the bound on each list, with its seconds.
- **Phase 9, the closing on the M5.** The gates again on the final tree; memory over many launches; the closing
  block; the rate table of both routes with the verdict; the policies (`mlx_backend_policy.md`: the two devices
  and the owner; `motion_correction_policy.md`: the route and the rule that movies are worked one at a time in a
  process; `resources_policy.md` and `layering_and_project_ownership_policy.md`: the parts, and a master that
  works beside them); the reference pages; the status note and the index; the report
  `preprocess_card_owner_report.md`, made to read without this plan.
  Exit: the report, with what is not verified on this machine.
- **Phase 10, the closing on the Blackwell.** The final tree and the base go to a new folder on the dell and are
  built there in Pixi's `cuda` environment, on MLX with the maintainer's two patches and mlx-fortran with his CUDA
  branch, nothing downloaded. Then the rules of section 7 for that card, its memory bounded as two pools and
  measured over many launches; the constants of this backend from its own measurements (the width, and where a
  frame is reduced, with the link's seconds in it); a fault the card shows, mended in the run's tree and gated on
  both machines; one operation's own route where the 30 % rule is met and the change is small.
  Exit: the report's section on the Blackwell, with each rule's result, the rate table or why it was not timed,
  the step table of both machines, what was changed for the card, what is not supported or not verified there,
  each said apart, and what is left in the dell's folder.

### File table

Phase 0 brings in the 52 files of the flow's diff as they are; every one of them has a row here.

| File | What | Phases |
| --- | --- | --- |
| `scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py`, `docs/guides/preprocess_bench.md` | the merge; the rate mode and the slope; the launch records and the clocks | each |
| `scripts/tests/preprocess_rate_cases.json` | new: the frozen cases of the rate rule | 0 |
| `scripts/mlx_cuda_text.py` | the kernel texts' cases | each |
| `src/defs/simple_defs_motion.f90` | constants | each |
| `src/main/motion/simple_movie_stack.f90`, `src/main/motion/simple_movie_stack_tester.f90`, `src/main/motion/simple_motion_correct_iter.f90`, `src/main/motion/simple_motion_correct.f90` | the read loop; the three stages; a movie's state; the reduction's place | each |
| `src/main/motion/simple_eer_factory.f90` | the flow's change; the file's read | 0, 1 |
| `src/main/strategies/parallelization/simple_movie_gpu_pass.f90` | the owner and its loop | each |
| `src/main/strategies/parallelization/simple_preprocess_strategy.f90`, `src/main/strategies/parallelization/simple_motion_correct_strategy.f90`, `src/main/strategies/parallelization/simple_ctf_estimate_strategy.f90` | a part hands its movies to the owner; the planned layout; the callers of the estimator | each |
| `src/main/resources/simple_preprocess_demand.f90`, `src/main/resources/simple_resource_plan_tester.f90` | one owner a card; the movies of a launch and ahead; the device terms | each |
| `src/main/motion/simple_motion_align_batch.f90`, `src/main/motion/simple_motion_align_batch_kernels.f90`, `src/main/motion/simple_motion_align_batch_tester.f90`, `src/main/motion/simple_motion_patched.f90`, `src/main/motion/simple_motion_patched_tester.f90` | the searches over a launch | each |
| `src/main/motion/simple_motion_align_device.f90`, `src/main/motion/simple_motion_align_device_factory.f90`, `src/main/motion/simple_motion_align_device_tester.f90`, `src/main/motion/mlx/simple_motion_align_device_mlx.f90`, `src/main/commanders/test/simple_test_motion_align_device_fixture.f90` | the aligner over a launch, its stand-in and suite | each |
| `src/main/motion/simple_movie_frames_device.f90`, `src/main/motion/simple_movie_frames_device_factory.f90`, `src/main/motion/simple_movie_frames_device_tester.f90`, `src/main/motion/mlx/simple_movie_frames_device_mlx.f90`, `src/main/commanders/test/simple_test_movie_frames_device_fixture.f90`, `src/main/motion/mlx/mlx.inf` | the frames device over a launch and its reduction, its stand-in and suite | each |
| `src/main/mlx/simple_gpu_traffic.f90`, `src/main/mlx/mlx/simple_gpu_kernel_text.f90` | what a launch sends and fetches; the shared kernel text | each |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/commanders/test/simple_commanders_test_highlevel_workflow.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90` | the flow's suites and entries; the slot's case | 0, 2, 3, 4, 5, 6, 7, 8 |
| `src/main/commanders/simple/simple_commanders_preprocess.f90`, `src/main/ui/simple/simple_ui_preproc.f90`, `src/main/ui/simple_ui_params_common.f90`, `src/main/ui/simple_ui_visibility_tester.f90` | the flow's keys; their help where the layout's meaning changes | 0, 4, 7 |
| `src/main/image/simple_image.f90`, `src/main/image/simple_image_geom.f90`, `src/main/image/simple_image_ops.f90`, `src/main/image/simple_image_fft.f90` | the merge; a reader a thread; the host's reduction beside the card's | 0, 1, 7 |
| `src/fileio/simple_imgfile.f90`, `src/fileio/simple_imghead.f90`, `src/main/image/simple_image_io.f90` | a reader a thread | 1 |
| `src/extlibs/tiff/libtiff_funs.c` | the warning handler two readers share | 1 |
| `src/fileio/simple_tifflib.f90` | the warning handler's interface | 1 |
| `src/main/strategies/parallelization/simple_movie_handoff.f90` | new: a movie's slot between a part and the owner | 3, 4, 5, 6, 7, 8 |
| `src/utils/comm/simple_shared_memory.f90`, `src/utils/comm/simple_part_exchange.f90`, `src/fileio/simple_posix.c`, `src/fileio/simple_syslib.f90` | only where a slot read before its part is done needs it; the helper that releases and acquires | 3 |
| `src/utils/qsys/simple_qsys_env.f90`, `src/utils/qsys/simple_qsys_ctrl.f90`, `src/utils/qsys/simple_qsys_resident.f90`, `src/utils/qsys/simple_qsys_lanes.f90` | the master's step between the parts' events; the slots passed to every lane | 3, 4 |
| `src/main/resources/simple_resource_plan.f90` | decision 12: a master that works beside its lanes, and nothing else | 4 |
| `src/main/ctf/simple_ctf_estimate_fit.f90`, `src/main/ctf/simple_ctf_estimate_fit_tester.f90` | the flow's changes, as they are | 0 |
| `src/main/ctf/simple_ctf_estimate_iter.f90` | the band limits from the movie, not from `params` | 2 |
| `src/main/resources/simple_master_layout.f90`, `src/main/mlx/simple_gpu_open.f90` | words that no longer hold where the master owns the card | 4 |
| `src/utils/qsys/simple_qsys_resident_lane.f90`, `src/utils/qsys/simple_qsys_resident_tester.f90` | the flow's changes; a part keeps the slots mapped while it works | 0, 3, 4 |
| `docs/reference/preprocess.md`, `docs/reference/programs/preprocess.md`, `docs/reference/programs/motion_correct.md`, `docs/reference/programs/ctf_estimate.md` | the flow's pages; the owner and the reduction | 0, 4, 7, 9, 10 |
| `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/motion_correction_policy.md`, `AI_notes/policies/resources_policy.md`, `AI_notes/policies/layering_and_project_ownership_policy.md`, `AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md` | the record | 9, 10 |
| `AI_notes/notes/planned/preprocess_card_owner.md` | Progress, a row added | each |
| `AI_notes/notes/planned/preprocess_card_owner_report.md` | the report | 9, 10 |

## 10. What the reviews of 2027-01-01 changed

**The first review** (the maintainer's reviewer; its file, `preprocess_card_owner_review.md` beside this note,
was never committed and was removed on 2027-01-01 at the maintainer's word, once its points and its tables were
in this plan: section 1 has the tables). Taken: the
judged number is a rate inside one long run and the slope a diagnostic; a verdict can be "not decided" and a gain
needs evidence as a loss does; plans are recorded and never pooled; three baselines; a speed word says nothing on
memory; the host's capacity is settled early; the owner is judged before the reduction moves; the EER reader's
shared warning handler; what makes two movies fit one launch; a movie's own keys, tests and retry; the reordered
lists and the forced turns; one memory bound along the whole path, measured over many launches; the width as a
measured plateau; the reduction placed by the whole path's cost, with its spectral cases; the first plan's
delivered field and sum checks in the closing. Where this plan goes further: the review kept the host's work in
the owner's process; the records say it must run on several movies at once (section 1), so the planning session
proposed the parts, and the maintainer ruled so (decision 9). Not checked by the planning session: the review's
reconstruction of the worker of 30 threads (a column of section 1) and its two probes of the reader.

**The second review** (a fresh agent against the code, asked by the maintainer before a resume; its findings
were checked in the source by the planning session). Taken:
- The planner plans lanes of one kind, so a lane for the owner contradicted three stated contracts and this
  plan's own section 4: decision 12, which the maintainer ruled.
- The rate's window counted between two completions and read 10 to 16 % off where completions come in bursts; a
  level list could hardly be called level, and "rises" had no margin: the slope, the margin and the frozen cases
  of section 7.
- The flow with its six lanes could not be run on the tree that is judged against it: the flow reference, frozen
  at the exit of Phase 1.
- The launched Phase 2 held eight deliverables: Phases 2, 3 and 4, and eleven phases in all.
- A state written last is not seen last by another process: the release and acquire helper.
- The image reader keeps one saved pointer a routine for all threads, which a parallel read would share; the
  warning handler is on the EER and gain path only: Phase 1.
- The slot's case of two processes belongs to `test=forked_process`, not to a fast suite.
- The flow went over its estimate on C at 60 movies and not at 20: the estimate rule on the long runs at every
  exit.
- The native frames are gathered into a slot once, so "no copy" holds for the work spectra only.

Not taken: nothing. Decisions 10 and 11 and every point above but decision 12 are the reviews' and the planning
session's, not rulings. Not checked by the planning session: the second review's reading of the controller and the pool
beyond the lines quoted in decision 12.

## Progress

(One entry a phase, written by the run.)
