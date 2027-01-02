# The card port of batched preprocessing

Status, 2027-01-01: carried out by the unattended run `preprocess_card_port` on the M5 (2026-12-31 to 2027-01-01).
The flow was built and passed its gates of precision and identity; its keep rule said not kept. The run's tree,
its Progress and its report are in `/Users/hael/agent_runs/preprocess_card_port`, not fetched (the maintainer,
2027-01-01). How the flow is driven (a part a lane, a movie a launch) is superseded by
[the second pass](preprocess_card_owner.md), which takes the flow up. The text below is the plan as launched.

Status, 2026-12-31: planned, not ruled, nothing started. Read against master of that evening at the
maintainer's word ("critically go over the preprocess on the card plan in light of the latest code") and
revised: section 9 says what the reading found, and the earlier text is in this file's history. Base: the head
of `master` on the day of launch, recorded by the run with the commit of mlx-fortran it builds (no pinned base:
the maintainer's standing rule, a departure from the plan guide). Supersedes
[the stopped M2 plan](preprocess_on_card.md) as the plan of step 3a of
[the GPU port's order of work](gpu_port_status.md), whose row 3a still names the stopped plan. Depends on
[preprocessing in batches](preprocess_batched.md), [the work grid](motion_work_grid.md) and the one astigmatism
of a micrograph's CTF patches, all on master. The layout is ruled (2026-12-31): a node's lanes are estimated
from memory, as in the other GPU workflows, and none is set by hand. Decisions 1, 3, 4, 7, 8, 9 and 11 and the
rule of decision 6 wait for the maintainer; 1, 4, 6, 7, 9 and 11 changed in this reading. A review of the
same evening was checked against the code and the kept records and is taken in (section 10); what it
recommends is no ruling. At the maintainer's word of the same evening the continuous solves follow the
view solves of refine3D, and the policies for a card with its own memory are read in (section 10).

Questions of method are no part of this plan. Those that readings of Warp's and of MotionCor3's source
left were tried on the host by two runs ([joint fits](../rejected/preprocess_joint_fits.md),
[the patch search](patch_search_after_motioncor3.md)). Neither kept a change of the motion code, and the
maintainer ruled that the warp keeps its bilinear read and the continuous patch search stays. The port takes
the host's method as it is: both stages on every patch, every frame a measurement.

## 1. Why

The M2 prototype lost every list to the host (2026-12-28) for three reasons its record names: large arrays went
through the API in the wrong form, full-frame transforms were repeated, and an ordered search made 6,753 to
38,020 waits a list in the motion search. The host code has since been rebuilt. The searches are fixed-shape
batches in lockstep. A movie of `n` frames takes `n` forward transforms at the padded size `P`; at the work
size `W` `n` inverses, `n` more where dose weights are applied, and a forward for each of the two warped sums;
and three inverses at the output size `O` (one where `W = O`, as on C). `P` and `W` have no factor above 7.
This plan moves that code's arithmetic onto the card as one flow, and keeps it only where it is measured
faster.

**What a movie costs on the host now.** From the base of
[the host run on the patch search](patch_search_after_motioncor3.md): a build without MLX, M5 Ultra (30
cores), one worker, seed 1, under `quiet`, seconds over a list's five movies, the mean of two runs, read from
the movies' records. No commit has touched `src/main/motion` since
`fea01481d`, so this is the head's motion code. The runs are `time_base_<list>_t<threads>_<run>` in
`/Users/hael/agent_runs/patch_search_host/scratch/keep/runs`.

At 4 threads:

| Step | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| motion correction, whole | 13.42 | 61.35 | 21.89 | 11.61 | 4.47 |
| input (allocation, read, decode, gain, repair) | 3.11 | 28.43 | 5.21 | 3.48 | 0.27 |
| reduction (pad, transform at `P`, crop) | 1.50 | 11.94 | 2.98 | 1.63 | 0.39 |
| whole-frame search | 1.83 | 6.19 | 1.88 | 0.92 | 1.09 |
| of it: discrete stage | 1.44 | 4.18 | 1.19 | 0.57 | 0.82 |
| of it: continuous stage | 0.15 | 1.21 | 0.32 | 0.15 | 0.14 |
| frames shifted and to real space | 0.55 | 1.62 | 1.07 | 0.55 | 0.21 |
| patch search | 3.66 | 6.96 | 8.20 | 3.22 | 1.60 |
| of it: windows cut and transformed | 0.76 | 2.15 | 1.58 | 0.65 | 0.28 |
| of it: discrete stage | 1.55 | 2.54 | 2.95 | 1.12 | 0.79 |
| of it: continuous stage | 1.06 | 1.64 | 2.92 | 1.15 | 0.39 |
| sums (for the CTF, dose weights, weighted) | 1.81 | 5.02 | 1.74 | 1.06 | 0.62 |
| display spectra | 0.49 | 0.56 | 0.35 | 0.35 | 0.10 |
| files, plot, thumbnail, release | 0.46 | 0.62 | 0.44 | 0.40 | 0.18 |
| the CTF step, its own record | 0.88 | 0.98 | 0.81 | 0.82 | 0.46 |

At 30 threads:

| Step | B | R | S20 | S40 | C |
| --- | --- | --- | --- | --- | --- |
| motion correction, whole | 7.63 | 38.60 | 8.29 | 5.29 | 2.10 |
| input | 3.37 | 24.78 | 2.44 | 1.97 | 0.19 |
| reduction | 0.71 | 6.65 | 1.04 | 0.56 | 0.20 |
| whole-frame search | 0.61 | 1.68 | 0.66 | 0.40 | 0.33 |
| of it: discrete stage | 0.38 | 0.93 | 0.31 | 0.21 | 0.21 |
| of it: continuous stage | 0.04 | 0.25 | 0.08 | 0.04 | 0.04 |
| frames shifted and to real space | 0.25 | 0.55 | 0.35 | 0.23 | 0.09 |
| patch search | 1.14 | 2.29 | 2.39 | 1.06 | 0.62 |
| of it: windows cut and transformed | 0.22 | 0.70 | 0.51 | 0.22 | 0.11 |
| of it: discrete stage | 0.41 | 0.66 | 0.72 | 0.33 | 0.24 |
| of it: continuous stage | 0.33 | 0.57 | 0.72 | 0.33 | 0.17 |
| sums | 0.84 | 1.57 | 0.63 | 0.35 | 0.25 |
| display spectra | 0.26 | 0.36 | 0.26 | 0.26 | 0.14 |
| files, plot, thumbnail, release | 0.46 | 0.70 | 0.52 | 0.47 | 0.28 |
| the CTF step, its own record | 0.51 | 0.60 | 0.49 | 0.47 | 0.24 |

What the tables say:

- **The port's reach.** The searches, the frames and the sums hold 59, 32, 59, 50 and 79 % of motion
  correction at four threads and 37, 16, 49, 39 and 61 % at thirty. Input and reduction, which stay with the
  host, hold 34, 66, 37, 44 and 15 % at four threads and 54, 81, 42, 48 and 18 % at thirty. On R the host's
  remainder is already what the user waits for (rule 6 of the status note). These shares are ceilings, not
  predictions.
- **Inside the searches** the discrete stages (correlation maps, their inverse transforms, the peaks) hold
  41 to 60 % at four threads and 34 to 47 % at thirty; the windows 10 to 16 % and 12 to 18 %; the continuous
  stages 20 to 32 % and 21 to 26 %. The discrete stages and the windows are library transforms and array
  arithmetic. Only the continuous stage needs a kernel of its own.
- **The continuous stage's rounds.** A movie's patch search runs 102 to 221 continuous rounds. A solve takes
  2.2 to 4.5 trial points on average, and the lockstep goes on to 24 rounds for the slowest row, so a round
  holds 4 to 16 % of the movie's rows. A round costs the host 0.34 to 1.0 ms at thirty threads and 0.8 to
  4.1 ms at four.
- **The CTF fits** cost 16 to 22 ms a micrograph at thirty threads and 47 to 70 at four (measured before the
  patches fitted one unknown): a card has nothing to take there. Since `9f7778733` the display spectra cost a
  fifth or less of what they did at four threads, and half at thirty.

**What the card does at the sizes of this code.** M5 Ultra GPU, MLX 0.32.5 through the mlx-fortran the checkout
builds, warm, evaluation and synchronisation inside the clock; program and logs in
`/Users/hael/agent_runs/preprocess_card/probe`, measured 2026-12-30 before the work grid was written, at the
sizes its rule would choose. A transform does not depend on the host code, so the numbers stand; Phase 0 repeats
them. The host's column is the step's seconds of the tables above over its frames.

| Quantity, ms a frame | Host, 30 threads | Host, 4 threads | Card | Card, with the upload |
| --- | --- | --- | --- | --- |
| reduction, B, 3750 x 3840 to 2560 x 2646 | 6.0 | 12.8 | 0.5 to 1.1 (3840 x 3840 to 2520 x 2592), 0.8 to 1.3 (3750 x 3840, no crop) | 1.5 to 1.8 |
| the same, R, 11520 x 8192 to 3600 x 2560 | 25.1 | 46.0 | 36 to 40 | 40 to 43 |
| the same, S, 4096 x 4096 to 2352 x 2352 | 4.0 to 4.1 | 11.5 to 12.2 | 0.5 to 1.1 (to 2304 x 2304) | 1.3 to 2.0 |
| the same, C, 1250 x 1200 | 0.81 | 1.76 | 0.06 to 0.10 (1240 x 1200), 0.14 to 0.15 (1248 x 1200) | 0.18 to 0.20 |
| inverse at `W`, B, 2560 x 2646 | 1.9 | 4.2 | 0.27 to 0.28 | |
| the same, R, 3600 x 2560 | 1.9 | 5.6 | 0.42 to 0.48 | |
| the same, S, 2352 x 2352 | 1.2 to 1.5 | 3.8 | 0.45 to 0.76 | |
| the same, C, 1250 x 1200 | 0.34 | 0.90 | 0.10 to 0.16 (1240 and 1248 x 1200) | |
| inverse at `O`, S, 2306 x 2306 | | | 4.5 to 4.6 | |

The host's reduction holds the padding and the plain sum; its shift of a frame, apart, is 0.02 to 0.11 ms at 30
threads. The card's forward has two ranges where two forms of it were timed. Not measured on the card: 1250 x
1200, and `O` of B and R (at the nearby 2526 x 2612 and 3588 x 2550 of the earlier code 5.0 and 6.3 ms).

A round's 3,744 correlation maps of 120 x 112 invert in 4.3 ms. One small call (evaluate and fetch 180 kB) is
0.15 ms. The upload runs at 72 GB/s (shared memory). What the measurements say:

1. A call costs 0.15 ms on Metal. A movie's patch search is 111 to 238 rounds, nine in ten of them in the
   continuous stage: as calls 17 to 36 ms a movie. A call's floor alone is 15 to 44 % of what a continuous
   round costs the host at thirty threads, and 4 to 20 % at four: a call a round cannot win at thirty threads,
   a call an iteration can (five calls a batch where the rounds are up to 120). A call a row is not affordable.
2. Sending is cheap on the M5 if the probe's rate holds: 4 to 28 ms for a movie's work spectra at 72 GB/s.
   That rate was not measured on a complex array of a movie's size, nor with other lanes sending. For a card
   with its own memory there is one record, [the Blackwell
   benchmark](../completed/blackwell_porf_solve3D_bench_report.md) of `solve3D` (an RTX PRO 5000 on a host
   whose link is probably PCIe 3): the master's crossings ran at about 2.6 GB/s by their copy seconds. The
   record also read how MLX crosses there. An array made from host data is put in managed memory; its pages
   cross when a kernel first touches them, and those seconds are the evaluation's wait, not a copy. A fetch
   copies from the device to managed memory and then once more on the host. At 2.6 GB/s a movie's work spectra
   (0.3 to 2.0 GB) take 0.12 to 0.77 s: 44 to 63 % of what the port reaches of a movie at thirty threads and
   16 to 20 % at four. That is arithmetic on one recorded rate, which holds no upload's first touch; the
   dell's card and link are not measured. On such a card the upload can decide the outcome. In the finished
   flow the spectra go up once a movie and nothing of a movie's size goes up again or comes back; the probe of
   decision 9 times the upload through its first evaluation.
3. At `W` the card inverts a frame 1.6 to 7 times faster than 30 host threads and 5 to 16 times faster than
   four. At `P` it transforms B, S and C 4 to 13 times faster than 30 threads, 2 to 4.5 times with the upload;
   R's 94 million pixels are slower on the card than on 30 threads and level with four, and the cause was not
   looked for. `O` is not efficient (2306 = 2 x 1153, 2552 = 8 x 11 x 29), costs the card about 5 ms a
   transform, and is touched three times a movie.
4. With the windows left to the host, it cuts and transforms them and sends them a batch at a time: 18 to
   31 % of the patch search's seconds.

So the flow is one. The work spectra go up once a movie, and the searches, the shift, the inverses, the warp
and the sums run on what is there. The reduction, the three transforms at `O` and the CTF step stay with the
host.

**What the stream asks.** Live stream throughput is the campaign's priority (the status note). Today its
preprocessing stage queues a job a set of five movies, sixteen jobs of four threads at once, each a new
process. That is to change (the maintainer, 2026-12-31): the stream will hand a preprocessing job a node, a
mode that is planned and not in the library yet, and on that node the work runs as the other GPU workflows
do, on resident lanes whose number is estimated from memory. The number that says whether the port pays is
therefore a node's movies an hour at the layout that estimate gives each route. One worker's seconds with the
card to itself say less: without the card a node already uses every core, and with it each lane's device work
waits for the others'. `preprocess` has no estimator in `src/main/resources` yet: nothing plans its lanes, and
the parts of a given `nparts` divide the card whatever a movie holds. A movie's work spectra and its
frames in real space are 0.56 to 3.71 GiB together (C to R). The planner charges a lane its working set times
1.10, a cache of one more working set and, on a card of its own, a reserve of 1 GiB: with those two arrays
live at once that is at least 2.2 GiB a lane of C and 8.8 GiB a lane of R, seven lanes of C and one of R on a
card with 16 GiB free, before the search's own arrays are counted (arithmetic on the planner's rule; nothing
was planned or run). The host counts as well: one worker's peak was 27 GB on R, 10.5 GB on S20 and 2.4 to
7.6 GB on the other lists.

**What a card with its own memory adds.** From `mlx_backend_policy.md` (sections 3, 5 and 8),
`resources_policy.md` and the Blackwell records; the M5 shows none of it.

- *Kernels are compiled in every process.* MLX compiles a custom kernel's source at its first evaluation, once
  a source and process: 60 ms on the M5, 1.2 to 1.8 s on the Blackwell, unless MLX has a directory to keep
  compiled kernels in. The look at the node names one before any other call of the library
  (`<SIMPLE_PATH>/mlx_kernels`). It is one user's: on an installation several people run, the first on a GPU
  has it and the others compile in every process until they name a directory of their own
  (`MLX_PTX_CACHE_DIR`). A matching part's start-up was 10.4 s without a directory and 0.7 s on a filled one.
  Another grid or output shape is another kernel object from the same source and costs no compile; a source
  that held a movie's sizes would be compiled again for each geometry.
- *A new process pays the start-up.* A resident lane pays it once. Today's stream, a new process every five
  movies, would pay it every set: the node mode is what makes the card usable there.
- *Memory has more tenants.* A part's context is 0.4 to 0.7 GiB (the reserve of 1 GiB), a lane that waits
  keeps 354 MiB, and the library's host memory is charged to the lane. The plan divides what is free on the
  card at its survey, never the card. The cache's cap is charged whole there; on shared memory what is above
  its floor is spare. The Blackwell benchmark found the cache nearly half of a lane's device charge, the
  whole-run flow found a larger cache slower, and a smaller limit was not measured.
- *Transfers* are point 2 above. An upload's seconds are inside the first evaluation that touches it, so a
  record shows them as wait, not as copies.

## 2. Contract

- **The key.** The existing `mlx`: `no` (default) is the host route with the same bytes as the base at any
  thread count and no MLX call; `yes` stops without a usable card; `auto` takes the card where there is one. No
  new key. The default stays `no` until the maintainer rules on it after real data.
- **One route a run, chosen before dispatch** (`mlx_backend_policy.md`). The master decides once and hands
  every part `yes` or `no`, never `auto` (`parts_mlx_key`). A part opens its route once, with
  `open_gpu_route`, and takes its share of the device. A movie opens nothing and no movie changes route: a
  part handed `yes` that cannot take the GPU route stops with the bytes it needs and has, and the run with it.

  | `mlx=` | `nparts=0`, the GPU layout does not fit | `nparts` given, the card does not hold a part |
  | --- | --- | --- |
  | `no` | the host; the GPU is not looked at | the same |
  | `auto` | fewer GPU lanes are tried, then the host for the whole run | the host for the whole run, by the master's one look |
  | `yes` | fewer lanes are tried; if none fits the master stops, with the bytes | the part stops; the layout is not shrunk |

- **Kernels and the start-up.** The part's pass owns the session, the budget, the traffic record and the two
  devices; a movie loads its arrays into them and gives them back at its end. The devices make their kernels
  and run each on a trial input before the first movie: a kernel the back end refuses is a refusal at the
  start, and its compile is in the start-up's seconds, not in a movie's. No kernel's source holds a size of a
  movie: sizes are inputs, never template integers or constants of the text. A lane then compiles each source
  once and the CUDA cache holds one entry a kernel whatever the movies; a movie of another size builds kernel
  objects from the same sources. A threadgroup is at most 256 threads, the matching device's bound: a Metal
  pipeline admits fewer threads the more registers a kernel holds, and MLX stops the process above it. One
  text serves Metal and CUDA through the shared header, with its unit case in `scripts/mlx_cuda_text.py`. Only
  the session sets the cache's limit, and SIMPLE sets no environment variable.
- **The layout** (`resources_policy.md`). `nparts` and `nthr` given are used as given. `nparts=0` asks for the
  planned layout, on the local queue: the most lanes whose part fits the node, by what a part holds on the
  host and on the card for the largest input of the run, with the cores divided evenly over them and no more
  lanes than inputs. A lane is resident: it opens its route once and keeps it for all its movies. No estimate
  stops or shrinks a layout the command line gave.
- **One method.** A device kernel has one text for Metal and CUDA, on the shared header of
  `simple_gpu_kernel_text.f90`. No branch on the vendor outside that header, and no tuning for one.
- **The seam** of `mlx_backend_policy.md`: a port in host terms, a factory, the device under the class's `mlx/`
  folder, a stand-in fixture that implements the port in double. The domain modules take a port and never test
  `USE_MLX`.
- **Who owns what.** The host: reading, decoding, gain, repair, the reduction to the work frames' half spectra,
  every keyed draw, the cubic track fit, the frame weights, the tests between iterations, the patch polynomial
  (`fit_patch_poly`, with its rejection of shifts) and its acceptance, every conversion between work, native and
  micrograph pixels, the `.mmodel`, the transforms at the output size, the CTF step, the files and the
  micrograph's row. The device: arithmetic on frames and rows that are already there, in work pixels, each axis
  with its own pixel.
- **What crosses.** Never a native frame. The work spectra go up once a movie and nothing else of that size
  (Phase 2 also sends the shifted frames once, which Phase 3 makes on the card). A call carries all live rows;
  none carries one row. A round brings back at most a handful of numbers a row (a peak, its four neighbours
  and its normaliser, or a solve's result). A movie brings back its sums at the work size.
- **Arithmetic.** Float32 on the card: Metal has no double. The continuous solves follow the view solves of
  refine3D (`mlx_backend_policy.md`, section 10), which drive the same solver (`lm_state` on a box) to the
  same stops (both relative stops at 1e7 machine epsilons of the double) and run whole on the card. As there:
  the threads' partial sums are float32 and are reduced with compensation; the step rule is `lm_state`'s in
  float32, with the three stops the host's numbers as they are, the numeric floor and the largest damping
  float32's, the damping's floor the host's number (1.5e-8 of the matrix's largest entry) and a Cholesky pivot
  refused below 16 float32 epsilons of it; `eval` returns partial sums, which the host adds in double and
  steps with its own `lm_state`. A trial whose gain is below what a float32 cost resolves is decided otherwise
  than in double. That is accepted here as it is there: a solve is judged by where it ends, on the cost in
  double (the precision rule). `precision_validation_policy.md` binds every device kernel.
- **Draws.** `mlx=yes` at a seed takes the draws `mlx=no` takes at that seed: the aligner's start shifts and the
  repair's. The CTF fit draws nothing.
- **Results.** The route's products are inside the quality rule of `mlx=no` (section 6) and recover planted
  values within the bounds the host's suites assert.
- **Memory.** A lane's device demand is the largest set of arrays live at once in a movie, not the sum of what
  a movie allocates, with the planner's charge on it (the safety factor, the cache, the reserve). The plan and
  the allocation use one fit predicate. Live and cached bytes are recorded apart; where the host shares its
  memory the device's bytes are counted once, in the combined footprint; on a card of its own the plan divides
  what is free, and a lane is also charged the library's host memory and the copy of a movie's arrays on its
  way up. The cache's limit is the session's, from the lane's share less what is resident. It is kept between
  the movies of a part, which ask for the same sizes again, and given back at the part's end, as a resident
  lane does. A batch of patches is the smaller of what is left of the lane's share and the host's batch bound,
  and never below the smallest batch the search takes.
- **Records.** `BENCH` carries the route, the budget, the calls, the bytes sent and fetched, the device wait and
  the MLX peak (the reader has the columns: `gpu_calls`, `gpu_wait_s`, `gpu_peak_bytes`). A step's timer stops
  after its device work has been evaluated and synchronised, so that a step's seconds hold its waits.
  `RESOURCES` carries the plan and, for each part, its estimate beside the measured peak with its kind.
  A movie's record names the route it ran, and a part's its lane, process, team and layout.
  The devices count their calls, the bytes sent and fetched and their waits on the part's `gpu_traffic`,
  and a part logs its route, its budget and, on CUDA, its kernel cache as a matching part does (the
  qualification's runner reads those lines). Under CUDA an upload's seconds are in the wait of the first
  evaluation that touches it: the record gives the bytes, the probe of decision 9 the seconds.
- **Repeats.** Two runs of `mlx=yes` at one seed give the same bytes, at any thread count.
- **Image formation.** The device keeps the host's conventions, each held by a test against the host's routine:

  | Operation | What is kept |
  | --- | --- |
  | frame inverse | the origin at the centre pixel, not scaled (`ifft_stack`) |
  | patch transform | a window stored centre pixel first, divided by its pixel count (`gather_windows`, `fft_noshift_stack`) |
  | correlation map | the inverse without a shift; the signed search window, the first of equal values in Fortran's order, neighbours that wrap (`map_peak`) |
  | leave-one-out reference | a frame leaves the sum with the weight it entered with, not a later one |
  | display sum | the frames as reduced, weight one, before any shift |
  | `forctf`, `intg` | all frames at 1/n before the dose weights; then the alignment's weights and, when asked, the dose weights |
  | warp at the edge | where either axis lacks its two samples, the clamped lower sample on both axes: a clamp-to-edge bilinear read, which still interpolates along the other axis, is another result |
  | `W` equal to `O` | the warped sum is the micrograph, with no transform there and back |
  | dose weights | the host's recurrence, which runs in double inside the image operations (`gg_dose_weights`): the device takes the first weight and the ratio a frequency, not a weight array of the movie's size |

## 3. Decisions and rulings

Each has a recommendation. "Waits" marks the ones the maintainer has not ruled.

1. **The run's scope (waits; changed 2026-12-31).** Recommended: one flow, built in two phases and judged
   once, at the end. Phase 2 puts the searches on the card, reading arrays that are on the card from the
   start; Phase 3 puts the frames and the sums there. No phase's timing ends the run. The earlier text fed
   the searches with rows made on the host, judged them alone and ended the run if neither was kept. A
   step judged alone inside a host-card-host flow does not show what the joined flow gives (the particle
   flow's lesson of 2026-12-16), and its form of `load` would have been built twice. For the same reason a
   chain found slower at the end is not taken out on its own seconds: the flow without it has other
   transfers, another demand and perhaps another layout, and is measured whole before it replaces the first
   (section 6). Alternative: the earlier text.
2. **The boundary.** The host makes the work frames' half spectra; the card never transforms a native frame.
   At the padded sizes the reduction would gain on B, S and C on the M5 and lose on R, and a card with its
   own memory pays the upload of 0.3 to 20 GB a movie: a second path chosen by size. It is the largest
   arithmetic step left to the host (9 to 19 % of motion correction), and is looked at again when R's
   transform is understood and the Blackwell's upload rate is known.
3. **The order (waits).** The searches, then the frames. Inside the searches the discrete stage and the
   windows come first: they hold 57 to 70 % of the searches at four threads and need no kernel of their own.
   Then the continuous solves, `eval` before `solve` (decision 4). The CTF fits are not ported.
4. **The continuous solves (waits; changed 2026-12-31).** A port has two operations: `eval` (one round of all
   live rows, the host's `lm_state` deciding in double) and `solve` (the whole loop of an iteration's solves
   in one kernel call, as `pftc_view_device%solve`). Recommended: the recipe of the view solves, which is
   refine3D's production route and whose host solver has the stops this one has.
   - The order that port was built in: `eval` first, the host stepping the rows, then `solve`, with `eval` and
     the host's rows kept as what the tests hold it against. `solve` is production if it passes the view's
     gates, transposed to a row (the precision rule); `eval` is production if it does not.
   - The arithmetic is the contract's. A row's solve is smaller than a view's: two unknowns and six sums
     (three more where the bound replaces the Hessian) against five and twenty-one, with the normaliser fixed
     for the solve. Section 1's counts say why `solve` is the target: a call a round cannot win at thirty
     threads.
   - 128 threads a solve, the view's number, which is the device's and not the kernel text's. It is tuned only
     if the flow's record shows the solves as its limit, never above 256, and on CUDA by the Blackwell
     (decision 9).
   - What that port learned is a gate from the start. Its first candidate took the solver's square-root floors
     with float32's epsilon, passed every fixture and eighteen `solve3D` runs, and was wrong on a three-state
     run: 74.7 % of its solves improved their start against 93.0 %. The ill-conditioned fixture and, on real
     data, the share of solves that improve their start are what show such a fault.
   - The Levenberg-Marquardt step in kernel text is written in `simple_gpu_kernel_text.f90`, its one owner,
     and the new kernel takes it from there. The view device's `SOLVE_BODY` is not edited in this run: it
     moves onto the shared text in a change of its own, checked on Metal and on CUDA, since this run cannot
     run CUDA and that kernel is refine3D's production route. Until then the step has two copies, recorded as
     a defect with that change as its remedy.

   Withdrawn: the study of float32 forms on the host that a text of this evening put before any kernel
   (section 10). If `solve` misses its bounds on this cost, the remedies are known and are no stop: the change
   of the cross term summed directly for the acceptance (a row's normaliser is constant in a solve), or `eval`
   as production. Alternative (the text of 2026-12-30): production takes the faster of the two forms, six
   layouts measured through the timing block, and the view kernel moves with the searches if its fixtures give
   the same bits on Metal.
5. **The real-space grid (ruled 2026-12-30, and done).** It is the work grid, on master as `be481a33d`.
6. **The keep rule (the layout ruled 2026-12-31; the rule waits).** The maintainer, on the layout an earlier
   text of this reading had set by hand (`nparts=7 nthr=4`): "Why are we locking in a layout. We should be
   making an estimate of the number of resident lanes required based on memory considerations, jut like we do
   in the other workflows". And on the stream: "The stream will have to change to allocate a preprocessing
   job to a node (this mode is not yet in-place in the library, just planned) and we operate on this node
   just like we do with the other gpu workflows, setting up resident lanes based on memory considerations".
   So both routes are judged at `nparts=0`, each at the layout the estimator of decision 7 gives it. What
   waits is the rule on those runs (section 6, "keep rule"). Recommended, after the review: three numbers
   with three uses.
   - What a user gains is the command's elapsed seconds for the whole node block, each route at its own
     layout: they fall by more than their floor on at least three of four lists (B, R, C, and S as the mean
     of S20 and S40, two fractionations of the same movies) and rise by more than it on none.
   - What the port duplicates is the flow's computation: its seconds at one layout, the host run again at
     the layout the GPU route was given, are more than 30 % below the host's on at least three of the four
     (the repository's rule for a second code path).
   - The time to the last lane, a lane's first movie, the chains and one worker's seconds are diagnostics.

   An earlier text of this evening divided the flow's seconds by the lanes. That is a lane's mean, not the
   node's time: two lanes of 10 s against lanes of 10 s and 3 s gain 35 % by it and nothing for the user.
   Alternatives: the 30 % on the command's elapsed seconds (out of the port's reach on R, where reading and
   the reduction are two thirds of a movie and more); the rule of 2026-12-30 (one worker, more than 30 % at
   `nthr=4` on three lists and above the host on none at either thread count, movies 2 to 5).
7. **Programs (waits; changed 2026-12-31).**
   - The key: `mlx` on `preprocess` and `motion_correct`, at Developer visibility, as `8de6f3d8f` added it:
     the shared parameter, both programs in the list `test_mlx_contract` holds, the generated program pages,
     a sentence on the page for people. `ctf_estimate` does not get it: nothing of the CTF fit runs on the
     card, and a key that is taken and does nothing misleads.
   - The planned layout: `nparts=0` on `preprocess`, `motion_correct` and `ctf_estimate` (the maintainer,
     2026-12-31: "I guess ctf_estimate would also get this?"), through one estimator in `src/main/resources`,
     beside `simple_refine2D_demand` (`resources_policy.md`). It charges the steps a program runs: what a
     part holds for one movie or one micrograph on the host and, on the GPU route, on the card. The lanes
     are tried from the most down until a part fits, the cores are divided evenly over them, and `ncunits`
     is refused with it. A given `nparts` or `nthr` is used as given. The sizes are the largest over the
     run's inputs, from their headers and the command line: the movie's constructor derives fractions,
     upsampling, the cut at the largest dose and the grids an input, so the first movie is no bound. What
     a route does when the card does not hold a part is the contract's table. A part of `ctf_estimate`
     holds a micrograph and its spectra, so the cores bound its lanes on any node of today: it gets the
     layout so that the keys mean the same in the three programs, not for the memory.

   The stream is not touched: its node mode is not in the library, and when it is, it asks this estimator
   (step 3b).
8. **The baseline and the scientific checks (waits; changed 2026-12-31).** Twice the seeds' spread is not
   numerical agreement. On single movies of the kept ten-seed baselines it allows 7.7 px of local and 10.0 px
   of exported displacement on S20 and 8.8 px of total displacement on S40, because seeds differ in their
   patch decisions; the tool marks such a tolerance `wide` and does not hold it to its cap of 0.2 px.
   Recommended, three checks (section 6): the same draws, `mlx=yes` against `mlx=no` at one seed, every
   field inside the tool's bound and the patch decisions equal; where that fails on a movie, eight seeds an
   arm, after the base's own two sets of eight (seeds 1 to 8 against 9 to 16), defined for displacements,
   image distances and decisions alike; and the closing block on five movies a list. A field over its cap or
   without a baseline does not judge: it is neither a pass nor a failure, and the report says which. The CTF
   fit draws nothing: its fields vary only through the sums the aligner's draws move. Alternative: the earlier
   text (the spread alone, at seed 1 and then over eight seeds).
9. **CUDA and Linux (waits; changed 2026-12-31).** The run is on the M5 and cannot compile a CUDA kernel.
   Recommended:
   - Before launch, in session, on the dell's Blackwell (16 GB): the probe of section 1 at the sizes of this
     port (the patch transform, the whole-frame and the patch maps), and what only such a card shows. The
     upload of a complex array of a movie's size, timed through the first evaluation that touches it, alone
     and with a second process sending; the fetch of a sum; a call's floor; the link's generation and width. A
     custom kernel's compile into an empty cache directory and a new process's start-up on the filled one. A
     process's context, the library's host memory, the live and cached peaks, and one lane of R under the
     planner's charge. They are inputs of "what crosses", of the estimator and of decision 6, not results.
   - At the hand-over, on the dell (the maintainer, 2026-12-30: "Better run it on dell where there is a
     card"): the CUDA build; `scripts/run_mlx_qualification.sh cuda build`, whose kernel-cache steps run
     `test=gpu_route mlx=yes` on an empty cache and again on the cache it left (entries written, the same
     counts, nothing written the second time); `scripts/mlx_cuda_text.py check` and `run`; the threadgroup's
     size there; and the scientific block under the quality rule if the lists are copied there. A timing there
     is on a filled cache, with the start-up on an empty one reported apart. The Linux gate of the CPU build
     as before.
   - The timing on the Blackwell and a stream node are the maintainer's to place. By the campaign's rule the
     flow is not closed before the Blackwell has run its qualification and a production workflow: until then
     the report calls the result Metal-only.
10. **mlx-fortran.** May be changed (maintainer, 2026-12-28). The calls the searches need exist at `f3f95cd`,
    still its head. The windows need the batched forward transform, checked for the isolation of its images
    on Metal as `mlx_irfft2` was. The warp is a custom kernel: mlx-fortran has gathers but no interpolation.
    A change the run finds necessary is made in a clone of mlx-fortran with that repository's tests and
    handed over as a patch beside SIMPLE's. R's slow transform is not looked into in this run. Known
    beforehand for a card with its own memory: an upload goes into managed memory without a prefetch
    (section 1, point 2). If the probe of decision 9 finds its first touch slow, that path is what to
    change, here or in MLX's allocator, and it is measured before anything is built.
11. **Files other work edits (waits; changed 2026-12-31).** Rule 5 of the status note gives the shared GPU
    files to one campaign at a time. This run needs two of them, the kernel text and
    `scripts/mlx_cuda_text.py`, and at its closing the MLX policy. It also shares four files with
    [the picking run](../completed/pick_extract_host_refactor_report.md) on the dell: `simple_preprocess_strategy.f90`,
    `scripts/tools/preprocess_bench.py`, its test and `docs/guides/preprocess_bench.md`. Recommended: the
    maintainer keeps other work off the kernel text until the hand-over; an edit on master to any other of
    these files is met when the run's diff is refitted, and stops nothing. The refitted diff passes its
    gates again on the master of the hand-over.
12. **The warp's reading of a frame (ruled 2026-12-31: bilinear).** The warp kernel is held to the host's
    bilinear loop.
13. **A joint fit of the local model (ruled 2026-12-31: none).** The search is ported as it is.

Defaults taken without a question: the gallery lists, keys and blocks of the host runs; the comparison tool's
floors and caps; `mcconvention=simple`; `ctfpatch=yes`; timings only from runs `quiet` passes.

## 4. Not in this plan

- The stream (p01). Its handing of a preprocessing job to a node is planned and not in the library; this plan
  makes the program it will run there and the estimator it will ask. Picking, extraction and the extractor's
  frames.
- Reading, EER decoding, gain, repair and the reduction; reading ahead of the next movie.
- The CTF step, the transforms at the output size, the display spectra and the files.
- `tseries=yes`, `nframesgrp` and `motion_align_nano`.
- Any default, any new key, any change of the host's method.
- The transforms of a size or vendor the measurements show the card loses at.
- The x86 blocks of the host changes and their ledger: they are the host plans'.
- The M2 prototype's code. Nothing of it is taken up.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | tests, tools and records; products identical | every rule run once on the base; the reader's new mode with planted cases; the lifetimes |
| 1 | identical at a given layout; `nparts=0` new | identity rule; the planner's cases; estimate rule at `mlx=no`; `nparts=0` run, and refused with `ncunits` |
| 2 | identical at `mlx=no`; a new route at `mlx=yes` | identity rule; precision, truth, repeat, quality and estimate rules; the flow's seconds recorded |
| 3 | identical at `mlx=no`; route extended | the same |
| 4 | none | everything above on the final tree; the keep rule; the closing block |

Every phase also passes `scripts/check_tree.sh`, the fast gate, `test=unit_motion`, `test=unit_image`,
`test=gpu_route mlx=yes`, from Phase 1 on `test=unit_parallel suite=resource_plan` and, with a kernel added,
`scripts/mlx_cuda_text.py`.

## 6. Acceptance

The lists are the first five movies in bytewise name order of B, R, S (as S20 and S40) and C, with the keys of
`preprocess_on_card.md`, "Gallery and reproducible runs" (the command lines as last run are in
`/Users/hael/agent_runs/patch_search_host/scratch/keep/tools/run_list.sh`). The *scientific block* is the
first two movies of each list; the *timing block* is all five; the *node block* is the first 20 movies of each
list's set at `nparts=0`, each route at the layout its estimate gives. The two routes are compared in one build,
with the key turned, the host arm timed beside the device arm; only the identity rule compares two builds.

- **Identity rule (off state).** `preprocess_compare.py --identity <base>/2_preprocess <candidate>/2_preprocess`
  returns 0 on the scientific block at `mlx=no`, seed 1, the base built from the launch commit. The device
  columns of the candidate's `BENCH` are blank. Shown to fail once in Phase 0: one pixel changed in a copy of
  an `intg` returns 1.
- **Repeat rule.** `--identity` on two runs of `mlx=yes` at seed 1 returns 0, and `--thread-identity` on its
  runs at 4 and at 30 threads names no product but the thumbnail (the base's own `_thumb.jpg` differs between
  16 and 17 threads on the Pixi build: excepted and reported). Where a difference comes from the order of a
  reduction the library chooses, the kernel takes the reduction over in a fixed order.
- **Route evidence.** A run counts for a route only when its records say so: a comparison reads the route in
  every movie's record before it reads a value. `test=simulated_workflow` hands `mlx` to its motion step from
  Phase 2 on; as the code is, only its 2D and 3D steps take it.
- **Quality rule.** In three parts. A field passes, fails or *does not judge* (over its cap, without a
  baseline, nothing to pair), and the three are reported apart.
  - *The same draws.* `mlx=yes` against `mlx=no` at seed 1 on the scientific block: every field inside the
    tool's bound, which is its floor where the base's spread is below it and never above its cap, and the
    patch decisions (accepted, the grid, the retry) equal. `--within` as it is marks a tolerance above the
    cap `wide` and passes it: the rule holds it to the cap.
  - *Eight seeds.* A movie that fails the first part goes to seeds 2 to 8 in both arms. The means of a
    displacement field as vectors, of an image distance, and the rates of the decisions may differ by three
    of the base's deviations or the field's bound, after the base's seeds 9 to 16 have been held against its
    seeds 1 to 8 by the same rule: where the base fails against itself the field does not judge on that
    movie. The kept `quality_verdict.py` judged the CTF fields alone and only reported the model's and the
    micrograph's: for a port of an unchanged method the verdict is written anew, with planted cases.
  - *The baseline* is written by `--spread` from seeds 1 to 10 of the base and frozen with its hash; seeds 11
    to 16 are run when the second part first asks for them.
- **Closing block (once, on the final tree).** `mlx=yes` against `mlx=no`, paired on the same movies and
  seeds, the instruments reading the route's own arrays: the half sums are made by the route's sum with half
  the weights, since a device model warped by the host validates no device warp.
  - *Ring correlation.* The sums of the even and of the odd frames on the timing block's five movies a list,
    S counted once, with the ten noise movies (five of B's geometry, five of C's) and the margins frozen
    before the comparison. The loss, as the paired mean plus two standard errors, is within 0.001 in both
    bands; a band whose noise floors differ by more than its margin does not judge. Replayed on the kept
    tables, the rejected discrete-only search lost 0.0040 on C's five movies and 0.0042 on its first two:
    two movies found that loss and would not find a smaller one.
  - *The delivered field* of the planted movies, within that run's margin: the grouped searches failed there
    while the first ring band held.
  - *The sums.* The halves add up to the sum without dose weights within rounding; the dose-weighted sum, an
    accepted and a rejected patch model, the retry and the global-only sum, each against the host's.

  The scripts (`ring_table.py`, `ring_verdict.py`, `noise_floor.py`, `planted_study.sh`, `planted_verdict.py`,
  `verdict_plants.py`, the instrument patch) are in
  `/Users/hael/agent_runs/patch_search_host/scratch/keep`: Phase 0 copies them to the run's scratch, reads
  them, points the instruments at the route and runs their planted cases again.
- **Truth rule.** The device suites recover the planted values of the host's fixtures within the bounds the
  host's suites assert: `unit_motion suite=motion_alignment` and `suite=motion_patches` for the searches,
  `suite=movie_stack` for the frames. Same fixtures, same bounds, in `test=gpu_route`. The bounds are an older
  solver's error plus 0.02 pixel, and the patch search without its continuous stage missed two of them, one
  by 0.0003 pixel: Phase 0 records the host's own error against each bound, so that a miss by rounding can be
  told from a fault.
- **Precision rule.** `precision_validation_policy.md`, section 2, for each kernel. The oracle is the
  stand-in: double, from the same float32 inputs, sharing no intermediate with the device. The decisions
  judged: the argmax of a correlation map inside the search window (the first of equal ones), whether a row
  has energy, and the place the warp reads a frame at (the displacement is computed apart from the pixel's
  index, which is exact). Errors are in the consumer's units with a margin of 10. The stress cases: a
  correlation near one, a reference one weight dominates, a frame of zero weight, shifts at the `trs` bound, a
  band with DC, a patch on the padded edge, work pixels that differ between the axes, a displacement that
  reads outside the frame; for the dose weights late frames, DC and the frequencies next to it, both axis
  lengths and the voltage's scaling, against weights computed apart. Two plants a kernel fail its suite: a
  wrong sign in a gradient term and an uncompensated reduction.

  The continuous solves are judged as the view solves are (`test_view_device`), by where they end:
  - `eval`: a row's sums within 1e-4 of the host's, each relative to its largest term, and not another row's.
    A row stepped point by point through the stand-in is the host's solve bit for bit.
  - `solve` on rows with signal: every end within 0.01 pixels of the host's end and 1e-3 of its cost, both
    costs taken in double, and not at another row's end.
  - `solve` on ill-conditioned rows (a flat row, a nearly flat peak, a weak direction, a Hessian that is not
    positive definite, a start on the bound): the mean gain on the start's cost at least 0.99 of the host's,
    at most 2 of 96 ending above the host's cost by more than 1e-3, every end finite and inside its box. With
    float32's own square-root floors planted the same assertions fail.
  - More rows than one call of the kernel takes end as their first copies. The CUDA reading of the text agrees
    with the Metal reading on the host within 1e-5.
  - Through the aligner, on the planted movies: the whole tracks, the best iteration kept and its weights,
    device against host. On real movies: the share of rows that improve their start and the trial points a
    row, beside the host's.

  The bounds are the view's own; 0.01 pixels is also a tenth of what the tracks' test acts on (0.1 pixels),
  and 1e-3 of a cost at most a tenth of what a frame's score moves by. None is measured on this cost yet.
- **Estimate rule.** From the `RESOURCES` records of the node block, run with `memreport=yes`: on no list is
  a part's measured peak above its estimate, on the host and, under `mlx=yes`, on the device (contract,
  "Memory"). A value that was not measured is `missing`, and the rule unverified, never passed. An estimate
  more than a quarter above its peak costs lanes (the charge of twice a part's use did at refine3D): it is
  looked into in its phase, and where it stands it is recorded with its cause. The plan is recorded with
  what bound its lanes: the cores, the host's memory or the card.
- **Keep rule.** Both routes run the node block at `nparts=0`, two runs an arm, and the host once more at
  the layout the GPU route was given. The reader takes every part's records: each expected part and movie
  once, with its lane, process, team and route. It refuses a run with a part or a movie missing or counted
  twice, with a route other than the arm's, or with a failed `quiet`.
  - *The node* (what a user gains): the command's elapsed seconds, measured outside the workers from its
    start to the merged project, with the start-up, the scheduling, the transfers, the waits and the last
    part in them, and the movies an hour they give.
  - *The computation* (the 30 %): the flow's seconds summed over the block's movies, `mlx=yes` against the
    host at the same layout. The flow's lines: the seven lines `global ...`, `frame shift`, `frames to real
    space`, `patch search`, the display sum (a line of its own from Phase 0 on: as the code is, it is timed
    with the reduction), `sum for the CTF`, `dose weighting`, `weighted sum` and, on the GPU route, the
    opening of the route and the upload of a movie, each a line. Under CUDA the upload's seconds are in
    the first evaluation's wait; the flow's sum holds them either way.
  - *Diagnostics*: the time to the last lane, with each lane's start, end, movies and first movie; the
    flow's mean a lane; the chains (*whole-frame search*, *patch search*, *frames to sums*); one worker on
    the timing block at `nparts=1`, with `nthr=4` and with `nthr=30`.

  The lists are four: B, R, C, and S as the mean of S20 and S40, which are reported apart. The floors are
  the largest difference between two runs of one arm, for the elapsed seconds, the flow and each chain
  apart, each in its own unit and never below 2 % of the host's value (guessed). The flow is kept when the
  node's seconds fall by more than their floor on at least three of the four lists and rise by more than it
  on none, and the computation is more than 30 % below the host's on at least three of the four. Which lists
  and movies count is decision 6.

  A chain slower than the host's is looked into. It is taken out only after the flow without it has been
  built, planned and measured whole, with the gates it touches run again; its seconds are not subtracted
  from the first flow's. Nothing kept: the report says so, and the diff holds the estimator, the tools and
  the tests of the host code alone.
- **Reported, not gated.** Worker seconds and wall seconds of every block; each route's plan on the node
  block (lanes, team, and what bound them); calls, bytes, waits and the MLX peak a movie;
  `test=simulated_workflow suite=6vxx` once with `mlx=yes` and once with `mlx=no`, counted only with its
  route evidence (a robustness profile: one run shows breakage, not improvement).

Numbers and their kind: 30 % (rule); the floors (measured in the phase; their 2 % minimum guessed); the tool's
floors and caps (measured and ruled, host runs); 0.001, the ring margins and the planted field's margin (the
patch search's host run); the margin of 10 (policy); the solves' bounds, 0.01 pixels, 1e-3 of the cost, 0.99
of the gain and 2 of 96, and 1e-4 and 1e-5 for `eval`'s sums and the CUDA reading (the view solves', not yet
measured on this cost); the quarter of the estimate rule (guessed); the safety factor of a part, the cache of
a lane and the least team of a lane (the planner's); 128 threads a solve (the view device's) and 256 at most
(the matching device's bound); 2.6 GB/s (one record, of another card); a bound the run meets that nobody
measured is set at about three times its first measurement and recorded.

## 7. Common rules and stop conditions

- No new parameter. No floor, cap or tolerance relaxed to pass. A test's expected value comes from outside the
  code under test.
- Code comments are self-contained: none names this plan, a decision, a section or another document.
- The run works in a clone, leaves everything unstaged, commits nothing and pushes nothing. Formatters on the
  Fortran files it touched and on no other.
- A file outside the table is edited only after a row for it is added to the table, with the reason. The view
  device's files are not edited (decision 4).
- Device calls come from the primary thread, outside parallel regions. SIMPLE sets no environment variable.
- The host route is not restructured to suit the device: where the port needs a seam, the host's kernels are
  called through it unchanged. No routine but `movie_stack` converts between work, native and micrograph
  pixels, on the card as on the host.
- The run measures lightly (the maintainer, 2026-12-19: "It is more important to get it in and tested by me
  than it is that we benchmark very carefully against what is already in there"): a phase runs the scientific
  block at seed 1, one timing of the flow and the node block once for the route it changed; the node block
  for both routes and the closing block run in Phase 4.
- Stops: the off-state identity is lost and cannot be restored; a gate cannot run as written.
- Not stops: a flow that fails the keep rule or the quality rule (it is not kept); a chain that is slower (the
  flow without it is measured whole); `solve` missing its bounds on this cost (the remedies of decision 4,
  then `eval` as production); an unmeasured bound (set by the run); a needed change in mlx-fortran (decision
  10); an edit on master to a file of decision 11.
- Gates no ruling may waive: the identity rule, `scripts/checks/mlx_seam.py`, `scripts/mlx_cuda_text.py`, the
  static gate and the fast gate.

## 8. Phases

- **Phase 0, baseline.** A Release build with MLX and the Pixi compiler, as the checkout's `build/` is
  configured; the commits of SIMPLE and mlx-fortran recorded. Static gate, fast gate, `test=unit_motion`,
  `test=unit_image`, `test=gpu_route mlx=yes`, each twice. One scratch project a list. The baseline: seeds 1
  to 10 (decision 8). Then, in this order:
  - *The records.* The display sum gets a timer line of its own, and a movie's record its route, a part's
    its lane, process, team and layout. The products are the same bytes.
  - *The reader.* `preprocess_bench.py` gets a mode that reads every part's records of two runs an arm and
    applies the keep rule, with planted cases in `scripts/tests/test_preprocess_bench.py`: the computation
    31 % lower on three lists passes and 29 % fails; two lanes of 10 s against lanes of 10 s and 3 s are not
    kept, since the node's seconds do not fall; a list whose elapsed seconds rise above the floor fails; S20
    and S40 count once; a part or a movie missing or twice, a wrong route and a refused `quiet` are refused.
  - *The lifetimes.* For the reduction, the whole-frame search, the patch search, the dose weighting and the
    warp: the arrays live at once, on the host as the code is and on the card as this plan places them, with
    the retry's grid, the smallest batch, the largest single buffer, MLX's lazy evaluation and its cache.
    The largest set a stage is what the estimator charges.
  - The identity rule on base against base, and on the changed pixel. The closing block's scripts with
    their plants and with the instruments on the route. The host's error against each bound of the truth
    rule. The probe of section 1 repeated at this port's sizes, with the upload of a complex array of a
    movie's size alone and with two processes sending, and what a new process pays to open the route, cold
    and with a filled kernel cache.

  The host is not timed apart: its arm is timed beside the device's in each phase.
  Exit: every rule of section 6 that reads products or one worker's seconds has run once on unchanged code
  with its status recorded; the baseline is frozen with its hash; the lifetimes are in Progress.

- **Phase 1, the planned layout.** The estimator of `preprocess`, `motion_correct` and `ctf_estimate`, for
  the host route: `simple_preprocess_demand.f90`, with the part's demand for the steps a program runs (the
  largest set of Phase 0's lifetimes, for the largest input; what a thread adds), the master's, and
  `plan_preprocess` (the route from `mlx`, the team from `nthr`, the lanes from the most down until a part
  fits, never more than inputs, through `resource_plan`; the planner's least team is five threads, so the
  M5's 30 cores give six lanes at most). Each size is a function beside the allocation it describes, in
  `movie_stack`, `motion_align_batch` and `ctf_estimate_fit`, tested exactly at two sizes against the bytes
  the module allocates; another owner whose allocation the measured peak shows gets its size function, and
  its row in the table first. The three masters take `nparts=0`: `check_plan_keys` before pickup, every
  input's header and the command line for the sizes, the plan into the lane table, the plan and the parts'
  estimates beside their peaks into `RESOURCES`. A given `nparts` runs as before.
  Exit: identity rule at a given `nparts`; the planner on synthetic nodes in `test=unit_parallel
  suite=resource_plan` (a node the cores bound, one the host's memory bounds, a given `nthr`, a movie no lane
  holds, a CTF step alone, a small first movie before a larger one and the reverse, fewer inputs than
  lanes); `nparts=0` run on each list, and refused with `ncunits`; `ctf_estimate` at `nparts=0` on one list's
  micrographs, with the rows a given `nparts` gives (the fit draws nothing, so they are the same bytes); the
  node block at `mlx=no` with the estimate rule, which gives the host's elapsed seconds and movies an hour.

- **Phase 2, the searches on the card.** Two ports. `movie_frames_device` holds a movie's arrays on the card:
  in this phase `load` (the work spectra, once a movie) and the shifted frames in real space, sent by the host
  once. `motion_align_device` follows `motion_align_batch` and reads those arrays: the rows of a stage (for
  the whole frames the band's components of the spectra; for the patches a batch's windows cut from the frames
  and transformed on the card, then their band's components), `discrete` (an iteration of every patch that is
  not done: rows shifted on the map's grid, references summed with the weights of that moment, the maps'
  spectra, the maps inverted, of each row the peak inside the window, its four neighbours and its normaliser
  back; the parabola stays in double on the host), `eval` (a round of every live row at its trial point: the
  threads' partial sums, which the host adds in double and steps with its own `lm_state`), `solve` (an
  iteration's solves whole: at most 24 trial points a row inside the box, the step and the stops of the
  contract), `kill`. Built in that order: the discrete stage and the windows in library transforms and array
  arithmetic, then `eval`, then the kernel of `solve` (decision 4). Before the windows' transforms are
  trusted, the batched forward transform is checked for the isolation of its images on Metal. The start
  shifts, the track fit, the weights, the tests between iterations and the best iteration kept stay on the
  host. `mlx` on `preprocess` and `motion_correct`; the master decides the route and hands it to its parts
  (the contract's table); a part's strategy opens the route and its pass, which makes the two devices and
  their kernels once, before the first movie, and lends them to each movie's stack; the simulated workflow
  hands the key to its motion step. The part's demand gets its device terms: the largest set the two devices
  hold at once, as size functions in the ports, which build without MLX. A batch of patches is sized from what
  is left of the lane's share.
  Exit: identity rule; precision and truth rules for `discrete`, `eval` and `solve`, the solves by the view's
  gates; the rows of the contract's table of image formation that this phase touches, each against the host's
  routine; two movies of different sizes through one pair of devices, with no source compiled after the first
  (the devices count the sources they hand over); quality rule; the node block once at `mlx=yes` with the
  estimate rule and its route evidence, its seconds recorded beside the host's and judging nothing; the
  alignment's counts in `BENCH` (iterations, rounds, trial points, rows on the bound and, new on both routes,
  rows that improved their start) beside the host's; the view device's suites unchanged.

- **Phase 3, the frames on the card.** `movie_frames_device` follows `movie_stack` from the reduction on: the
  weighted sum of the spectra (the display sum, and the two sums of a movie without an accepted patch model),
  `shift` (every frame by minus its shift), the frames in real space (the `n` inverses at `W`, which stay on
  the card, so that Phase 2's upload of them goes), the dose weights (the host's recurrence, through an
  interface of the image operations that gives the first weight and the ratio a frequency) and the frames
  again, `warp_sum` (a custom kernel with the host's bilinear reading of a frame and its rule at the edge;
  the polynomial and the weights come from the host; one call a sum), `kill`. A sum comes back at the work
  size, and the host crops it and inverts it at `O` as it does now, or takes it as the micrograph where `W`
  is `O`. The part's device terms follow what the card holds now.
  Exit: as Phase 2, for the whole flow and the rest of the table of image formation; the bytes that cross a
  movie in `BENCH`.

- **Phase 4, closing.** The final tree through every gate of section 5; the identity, quality and estimate
  rules; the node block for both routes and for the host at the GPU route's layout, the timing block for one
  worker, and the keep rule; the closing block; the reported items. The records: a section for the two devices
  and their stops in `mlx_backend_policy.md`, the route in `motion_correction_policy.md`, the three programs
  among those that plan in `resources_policy.md`, row 3a of `gpu_port_status.md`, the bench guide, the
  generated program pages (the maps are generated again at the hand-over), proposals for the skills
  `simple-main-motion` and `simple-main-resources` (not edited without approval), and the report
  `preprocess_card_port_report.md`, written to be read without this plan: at the close it is the record and
  the plan is deleted. The report calls its result Metal-only. For the hand-over, outside the run: decision 9.
  Exit: the report says for the flow kept or not, with the three numbers of the keep rule, what a slower
  chain's look found, and what is unverified.

### File table

| File | What | Phases |
| --- | --- | --- |
| `scripts/tools/preprocess_bench.py`, `scripts/tests/test_preprocess_bench.py`, `docs/guides/preprocess_bench.md` | the keep rule's reader and its planted cases (0); a record's new lines with their reader, its test and the guide's paragraph | 0, 1, 2, 3, 4 |
| `src/main/motion/simple_movie_stack.f90`, `simple_motion_correct_iter.f90`, `src/main/strategies/parallelization/simple_preprocess_strategy.f90`, `simple_motion_correct_strategy.f90` | the display sum's timer line; the route, lane, process, team and layout in the records | 0 |
| `src/main/resources/simple_preprocess_demand.f90` (new), `src/main/resources/simple_resource_plan_tester.f90` | the estimator and the planner's cases; its device terms with the route | 1, 2, 3 |
| `src/main/motion/simple_movie_stack.f90`, `simple_motion_align_batch.f90`, `src/main/ctf/simple_ctf_estimate_fit.f90` and their testers | the size functions of what a movie and a CTF fit hold, with their exact tests | 1 |
| `src/main/strategies/parallelization/simple_preprocess_strategy.f90`, `simple_motion_correct_strategy.f90` | `nparts=0`: the plan, the lanes, the records; then the master's key for its parts, the route, and the part's pass with its devices | 1, 2, 3 |
| `src/main/strategies/parallelization/simple_ctf_estimate_strategy.f90` | `nparts=0`: the plan, the lanes, the records | 1 |
| `src/main/motion/simple_movie_frames_device.f90`, `src/main/motion/simple_movie_frames_device_factory.f90` (new) | port and factory, with the sizes of what the device holds | 2, 3 |
| `src/main/motion/mlx/mlx.inf`, `simple_movie_frames_device_mlx.f90` (new) | the device folder's marker, as the other device folders have it; the device, with the warp's kernel in Phase 3 | 2, 3 |
| `src/main/motion/simple_movie_frames_device_tester.f90`, `src/main/commanders/test/simple_test_movie_frames_device_fixture.f90` (new) | suites and stand-in | 2, 3 |
| `src/main/motion/simple_motion_align_device.f90`, `src/main/motion/simple_motion_align_device_factory.f90` (new) | port and factory, with the sizes of what the device holds | 2 |
| `src/main/motion/mlx/simple_motion_align_device_mlx.f90` (new) | device, with the kernel of `solve` | 2 |
| `src/main/motion/simple_motion_align_device_tester.f90`, `src/main/commanders/test/simple_test_motion_align_device_fixture.f90` (new) | suites and stand-in | 2 |
| `src/main/motion/simple_motion_align_batch_tester.f90`, `simple_motion_patched_tester.f90`, `simple_movie_stack_tester.f90`, `src/main/commanders/test/simple_test_motion_fixture.f90` | the planted movies, shared with the device suites | 2, 3 |
| `src/main/motion/simple_motion_align_batch.f90`, `simple_motion_patched.f90`, `simple_movie_stack.f90`, `simple_motion_correct_iter.f90` | take and hand down the ports; `BENCH`, with the count of rows that improved their start | 2, 3 |
| `src/main/mlx/mlx/simple_gpu_kernel_text.f90` | the solver step's text (decision 4) | 2 |
| `src/main/ui/simple/simple_ui_preproc.f90`, `src/main/ui/simple_ui_visibility_tester.f90` | the planned layout in the three programs' help (1); `mlx` on the two programs, and both in `test_mlx_contract` (2) | 1, 2 |
| `src/main/commanders/simple/simple_commanders_preprocess.f90` | the three programs' keys checked before the parameters are made, where that check is the commander's | 1, 2 |
| `docs/reference/programs/preprocess.md`, `motion_correct.md`, `ctf_estimate.md`, `docs/reference/preprocess.md` | the program pages are written by the command reference's script from the interface, never by hand; a sentence for people on `nparts=0`; the key on the generated pages and in that sentence | 1, 2, 4 |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90` | the suites under `test=gpu_route` | 2, 3 |
| `src/main/commanders/test/simple_commanders_test_highlevel_workflow.f90` | the simulated workflow hands `mlx` to its motion step | 2 |
| `src/main/image/simple_image_ops.f90`, `simple_image.f90` | the dose recurrence's first weight and ratio a frequency, for the device | 3 |
| `scripts/mlx_cuda_text.py` | the new device folder in `DEVICE_GLOBS`; the new kernels' input types and unit cases | 2, 3 |
| `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/motion_correction_policy.md`, `AI_notes/policies/resources_policy.md` | the route's contracts; the three programs among those that plan | 4 |
| `AI_notes/notes/planned/gpu_port_status.md`, `preprocess_card_port_report.md` (new), `AI_notes/notes/README.md` | status, report, index | 4 |

No CTest entry is added: the suites join `test=gpu_route`. The class folders' `mlx/` files are found by the rule
`src/CMakeLists.txt` already has.

## 9. The reading against the code of 2026-12-31

Made in session at the maintainer's word, after the patch search's host run and the day's commits.

What still holds, looked up in the source: every file the table names exists, but the ones marked new; the
comparison tool's four modes; `quiet`; the reader's device columns; `test=gpu_route` and the suites of the
truth rule; `scripts/checks/mlx_seam.py` and `scripts/mlx_cuda_text.py`; the view device's `solve` with 128
threads a group; mlx-fortran at `f3f95cd`. The aligner is as Phase 2 describes it: two stages in lockstep, at
most 10 discrete iterations, at most 5 continuous ones of solves in up to 24 rounds, with the track fit, the
weights and the tests between them. No commit has touched `src/main/motion` since the reading of 2026-12-30.

What no longer held, and is corrected above:

1. Section 1's tables were not taken on a quiet machine, and their row of the display spectra (2.2 to 2.6 s
   a list at four threads) was of the code before `9f7778733`. The plan called those spectra a host change
   worth more than the CTF fits: it is made.
2. The tables did not split the searches. The records do: the discrete stages and the windows hold over half
   of them, the continuous stage a fifth to a third. The plan's care went to the continuous solves.
3. The searches' phase was fed with rows from the host, left the windows there, was judged alone and could
   end the run (decision 1).
4. The keep rule judged one worker with the card to itself, and left a node's layout to a line of the
   report, "if it runs as the code is". A node runs several lanes on one card, and `preprocess` had no
   estimate of how many (decisions 6 and 7, section 1).
5. Decision 4 let the run edit the view device's kernel on the evidence of Metal alone, and measured six
   layouts through the timing block.
6. The key's way into the UI changed with `8de6f3d8f`: a list of programs the visibility suite holds, and
   generated program pages. The master's handing of the key to its parts was not named (decision 7, the
   contract).
7. Decision 9 left every CUDA check to the maintainer. Since 2026-12-30 a change of the GPU route is tested
   on the dell's card in session, and three numbers the design rests on can be measured there before launch.
8. The quality rule alone would not have found what the patch search's host run found: its two measures are
   the closing block now.
9. Phase 0 timed the host apart, in a block the later phases repeat beside the device's arm.
10. Four files of the table are also the picking run's (decision 11).
11. The plan carried a reading of Warp's source, against the rule that a port plan ports only. What was tried
    of it failed and is recorded with [the joint fits](../rejected/preprocess_joint_fits.md); the section is
    deleted (the maintainer, 2026-12-31: "That was a failed experiment") and is in this file's history, last
    at `1a6c3b60e`.
12. The report was to sit beside a completed plan. Since 2026-12-31 it is the record, and the plan goes.

Corrected the same evening at the maintainer's word: this reading first judged the flow at a layout set by hand
(`nparts=7 nthr=4`). A node's lanes are estimated from memory, as in the other GPU workflows, and the stream is
to hand a preprocessing job a node (decision 6 has the words). The plan gained the estimator and its phase
(decision 7, Phase 1) and judges each route at the layout the estimate gives it. `ctf_estimate` gets the layout
with them, and not the key.

Not measured in this reading: anything on the card (the probe's numbers are of 2026-12-30), several lanes on
a node, what a part holds in memory, CUDA.

## 10. The review of 2026-12-31

A review of this plan, handed over by the maintainer the evening it was revised. Each claim was looked up in
the source or replayed on the kept records of the patch search's host run before it was taken. All held as
facts; one was taken too far and is corrected below. What it changed:

| Finding | Looked up in | Taken in |
| --- | --- | --- |
| The flow's seconds over the lanes are a lane's mean, not the node's time | its example of two lanes | decision 6, keep rule |
| The reader takes one `PART1` file a family; the display sum is timed with the reduction | `preprocess_bench.py`, `plain_sum` | Phase 0 |
| The planner charges a reserve, the working set times 1.10 and a cache of one more: one lane of R on 16 GiB, where this plan said three | `resource_plan`, `gpu_cache_cap` | section 1, contract |
| One worker's host peak is 27 GB on R | the kept `time_base.csv` | section 1 |
| Under a part's `yes` a movie that does not fit cannot go to the host | `mlx_backend_policy.md`, `parts_mlx_key` | contract |
| The first movie's header is no bound | `movie_stack%new` | decision 7, Phase 1 |
| The solver stops at 2.2e-9 and accepts on a difference float32 loses | `ROUND_FACTR`, `lm_state`, the view kernel | true of one trial; the study it led to is withdrawn (below) |
| Twice the seeds' spread allows pixels of displacement, and `wide` is not held to the cap | the kept baselines, recomputed; `preprocess_compare.py` | decision 8, quality rule |
| The ring check needs five movies a list and the noise movies; its instruments read the host's sums | `ring_table.py`, `ring_verdict.py`, the instrument patch; C's loss replayed | closing block |
| The simulated workflow's motion step does not take `mlx` | the workflow's commander | route evidence |
| Nine conventions of image formation, the dose recurrence in double among them | the image and motion sources | contract |
| A chain's seconds do not give the flow without it | | decision 1, keep rule |
| The Blackwell before closure; a threadgroup size from Metal says nothing of CUDA | the status note's rule 2 | decisions 4 and 9 |

One consequence is open, and this plan does not settle it: with one lane of R on a card of 16 GiB against
several lanes on the host, the GPU route can lose a node's throughput on such movies whatever a lane gains.
Phase 0's lifetimes say how small a lane's working set can be made, and the probe of decision 9 says what
that card gives.

**Corrected the same evening, at the maintainer's word** ("The continuous solve has already been ported to the
GPU for the 3D refinement. It should be possible to gate that to work by following that recipe"). From the
review's point on the solver's precision this plan had made a study of float32 forms on the host before any
kernel, and had said that the view kernel shows nothing for this solver. That was wrong, and was not looked
up: `pftc_view_lane` sets both relative stops to 1e7 machine epsilons, as `motion_align_batch` does, and its
device takes the step in float32 and is held to the host by where its solves end. The study is out of Phase 0;
the view's recipe and its gates are in the contract, decision 4 and the precision rule.

In the same reading the policies for a card with its own memory were taken in: the kernels' compile and their
cache, the start-up of a process, the cache's charge and how an upload crosses (section 1; the contract's
"Kernels and the start-up", "Memory" and "Records"; decisions 9 and 10). Three texts of this plan changed for
it. A transfer to such a card was called unmeasured, and one record exists. A threadgroup of 1,024 threads was
a candidate, above the bound the matching device keeps. And the upload had a timer line of its own, which
CUDA's records cannot fill.

## Progress

(one entry a phase, written by the run)

- 2026-12-30, the reading against `fea01481d` (section 9). The timing block of section 1: five movies a list at
  30 and at 4 threads, the checkout's build at `2e9e084e0`, `mlx=no`, seed 1, every run status 0, all patch
  models accepted, 180 to 1,020 patches searched a list. Rounds a list of five movies, discrete and continuous:
  B 50 and 600, R 85 and 1,104, S20 60 and 720, S40 50 and 598, C 43 and 510. The discrete stage holds half to
  two thirds of the whole-frame search at 30 threads and three fifths to four fifths at four.
- 2026-12-30, the base after the work grid's run (its report, section 7). On the gallery: B `P` 3750 x 3840,
  `W` 2560 x 2646, `O` 2552 x 2614, micrograph 2524 x 2612; R 11520 x 8192, 3600 x 2560, 3588 x 2552, 3588 x
  2548; S 4096 x 4096, 2352 x 2352, 2306 x 2306; C 1250 x 1200 at all three, micrograph 1240 x 1200. The frame
  is padded with its mean on the high side inside the transform's buffers, and of its rows at `P` only the
  columns of `W` are transformed. The model and the STAR file are in native pixels (file version 2), the patches
  lie over the native field in work pixels, and the two searches work on rows as before.
- 2026-12-30, before any run: the probe of section 1, in session, on the M5. Not a route: transforms, an upload
  and a call's floor through mlx-fortran, a few seconds of the card. A card with its own memory and CUDA were not
  measured.
- 2026-12-31, the host run of decisions 12 and 13 ([its record](../rejected/preprocess_joint_fits.md)), stopped
  by the maintainer in its fourth phase with nothing kept. For this plan: the search and the bilinear read are
  ported as they are; decision 8 and the quality, repeat and stop rules were rewritten for what stopped that
  run (a held-out test of a seed spread; the thumbnail between 16 and 17 threads). The base's seconds under
  `quiet` at `d20a54a3e`, five movies, a worker without reading: at four threads B 12.0, R 42.2, S20 20.9, S40
  12.7, C 4.8; at thirty 5.3, 18.2, 8.1, 5.2, 2.2. Timed runs were refused while macOS's `mediaanalysisd` held
  more than a core. Left on the M5 in `~/agent_runs/preprocess_joint_fits/scratch/keep`: the run tools as last
  used, the verdict scripts with their planted cases (paired comparison, quality over seeds, thread), and the
  ten-seed baseline of that base.
- 2026-12-31, the reading against master of that evening (section 9). Section 1's tables are the base's quiet
  timing block of the patch search's host run, summed by step from the movies' records in session. Counts over
  a list's five movies: patches searched 780, 1,020, 641, 605 and 180; the patches' discrete rounds 50, 85, 60,
  50 and 43; their continuous rounds 600, 1,104, 720, 598 and 510, with 297,938, 455,792, 762,606, 307,313 and
  82,645 trial points over 3,799, 3,814, 3,139, 2,945 and 704 iterations of a patch. Nothing was run on the
  card, with several lanes or on CUDA. The same evening the maintainer ruled the layout: lanes estimated
  from memory, none set by hand (decisions 6 and 7, Phase 1).
