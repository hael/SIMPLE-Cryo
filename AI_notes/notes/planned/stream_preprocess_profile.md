# What limits the stream's movies an hour: a profile of preprocessing and picking

Status, 2026-12-24: Phases 0 and 1 done and committed (`44175b203`); Phase 2 started, its timed runs wait for a quiet node. Base: `095f7b9a6`. Supersedes: none. Depends on: nothing unproven.
Step 1 of the [GPU port's order of work](gpu_port_status.md).

## 1. Why

Live stream throughput has priority (maintainer, 2026-12-24), and the next port is meant to raise it. No profile of motion
correction, CTF estimation, picking or extraction on real movies was found in the notes. The only seconds on record are of 16
simulated movies at one thread: 82 and 97 s for `motion_correct`, 42 and 44 s for `ctf_estimate`
([report](../completed/lm_optimizer_report.md)). The timers in the motion code were switched off in the source (`L_BENCH = .false.` in
`simple_motion_correct.f90` and `simple_motion_align_hybrid.f90`) and printed to the log instead of a `BENCH/` record.

The profile answers four questions:

1. Where do the core-seconds of a movie go, step by step, for each movie format?
2. How many movies an hour does a node sustain, and what stops it: cores, memory, the disk or job handling?
3. What rate is left as the ceiling if every step that could move to a card cost the host nothing?
4. What do the other stages take from preprocessing when the whole stream runs?

## 2. What reading the code found

At the base commit, not yet measured:

- **Memory may bind before the cores.** `motion_correct_init` holds every native frame in single precision until all are
  transformed and cropped. A super-resolution movie of 54 frames of 11520 × 8184 is 20 GB (computed). The stream's 16 jobs at
  once could ask for 326 GB; the x86 node has 251. Cropped to 1.3 Å the same movie is 2 GB. A port should send frames up one
  at a time and keep only the cropped ones; the outlier rule needs the sum over the native frames first.
- **The CTF step reads back what motion correction just wrote.** `forctf` goes to disk, is read, filtered and deleted.
- **Each patched movie starts Ghostscript** to turn its shift plot into a PDF (`plot_shifts`).
- **One movie at a time per process.** The movie's state is in module variables.
- **Every set of five movies is a new process** (`STREAM_NMOVS_SET`), and a movie is taken only after 60 s untouched.
- **Transform sizes are awkward.** The tutorial's frames are 3710 × 3838, and 3838 = 2 · 19 · 101. A GPU library's speed and
  precision at such sizes has to be measured.

## 3. Contract

- No output of `preprocess`, `preproc`, `pick_extract` or `extract` changes. The timers add records and nothing else.
- The benchmarking follows `refine3D`, `refine2D` and FLEX (decision 2): the global switch `L_BENCH_GLOB`, `tic` and `toc`,
  records in `BENCH/` through `open_bench_report`. No switch, clock, module, key or environment variable of its own.
- Nothing is ported or made faster in this plan. A cheap gain is reported with its measurement, not built.

## 4. Decisions and rulings

1. (2026-12-24, maintainer) Live stream throughput has priority.
2. (2026-12-24, maintainer) The timers are permanent and follow the standard of the benchmarking already in `refine3D`,
   `refine2D` and FLEX, under `L_BENCH_GLOB`, which stays on. The motion code's local `L_BENCH` switches and prints go.
3. (2026-12-24, maintainer) The rate to reach is "as fast as possible". There is no target to pass: the profile ranks what
   raises the rate, and the work ends when what is left cannot be removed.
4. (2026-12-24) The maintainer does not know the doses of D1 to D3. Two are read from the data: D1 0.123 electrons a pixel a
   frame, the mean raw count of one frame, so 0.75 e/Å² a frame and 40.5 in all; D2 26.49 electrons a pixel in the EER
   header, so 55.2 e/Å² at 0.693 Å. D3 runs without dose weighting. For the EER set the dose sets the number of fractions,
   and so the cost: Phase 2 measures D2 at two counts. Fits and maps are not judged here.
5. (2026-12-24, maintainer, "I think") RYPER was collected at 200 kV. Its old project says 300.

Default taken without a question: the camera formats are those of section 6 and the rates are the x86 node's.

## 5. Not in this plan

- Any device code, any change to the stream's defaults, the queue system or the placement of jobs.
- The quality of motion correction. The port needs known-motion tests and a double-precision reference
  ([motion policy](../../policies/motion_correction_policy.md), "Validation and change control"); they belong to its plan.
- The 2D and 3D stages, except for the cores they take in Phase 4.

## 6. Data and machine

Node `fwl-c142985`: 2 × 24 cores (96 logical), 251 GB, Linux. The movies are on rotating disks (`/usr/local/data`, 2.7 TB
free), the home folder on NVMe with 58 GB free: enough for one set of 100 movies at a time, barely.

| Set | Movies | Format | Frame | Parameters known |
| --- | ---: | --- | --- | --- |
| D0 `tutorial_betagalactosidase` | 24 | TIFF, 16 bit, Deflate, 24 frames | 3710 × 3838 | all, from the [tutorial](../../../docs/tutorials/betagal/index.md), gain included |
| D1 `picker_testing/RYPER` | 100 | TIFF, 8 bit, LZW, 54 frames | 11520 × 8184 | pixel 0.405 Å, Cs 2.7, gain; 200 kV (decision 5); 40.5 e/Å² (decision 4) |
| D2 `picker_testing/SLC` | 100 | EER, about 0.5 GB each, 1080 frames | 4096 × 4096 | 0.693 Å, 300 kV, Cs 2.7, gain; 55.2 e/Å² (decision 4) |
| D3 `picker_testing/FlipQR` | 100 | MRC, 32 bit, 1.1 GB each, 20 frames | 3838 × 3710 | 300 kV, Cs 2.7; pixel 0.822 Å, derived from its old project (2426 × 2346 at 1.3 Å); no gain, no dose |

The other nine folders of `picker_testing` are EER sets of 100 movies and are not needed. D3 is there
to separate decompression from reading. Input folders are read only. Runs write to a scratch
folder of their own on `/usr/local/data`; one timed run on the NVMe shows what the slower disk costs.

**The page cache hides the disk.** A set of about 50 GB fits in memory, so a second pass reads no disk. Every timed run says
*cold* (the set's pages dropped first with `posix_fadvise(DONTNEED)`, checked by the bytes read in `/proc/diskstats`) or *warm*.

## 7. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | measurement on the base | two runs of the base agree, or what differs is listed |
| 1 | identical | byte identity, static gate, fast gate, `unit_motion`, `stream_preproc` |
| 2 to 5 | measurement | the accounting rule of section 8 |
| 6 | documents | static gate |

## 8. Acceptance

*Identity (Phase 1).* D0's first four movies, one thread, fixed seed, `preprocess` then `pick` and `extract`: micrographs,
`.mmodel`, CTF documents, box files, stacks and project rows byte for byte against the base. The aligner starts from random
shifts, so Phase 0 first shows that the seed fixes them. Exclusions are declared in Phase 0 and never added later.

*Accounting.* In every record the steps add up to at least 95 % of the movie's wall time (guessed; Phase 1 may lower it once,
with the reason). A larger remainder is found before the profile goes on.

*Spread.* Two runs an arm, in turn, on a machine with a load of at most 3. Their difference is the noise of every table.

*Overhead of the timers.* Phase 1's build against the base on D0, within that noise.

*Verdict (Phase 6).* For each format: the measured rate; what bound it, with the evidence; the ceiling of question 3, which is
cores × 3600 / the core-seconds a movie that must stay on the host. The ceiling is a bound, not a forecast: it leaves out the
card's own time. The steps are ranked by core-seconds a movie, and the first port is the unbroken chain of steps whose removal
raises that ceiling most. Two results come before it in the report if they are found: a layout that is faster than the
default today, which costs no port, and reading or decoding as the limit, which no card removes.

## 9. Phases

- **Phase 0, the base.** Release and Debug builds, fast gate. Frame sizes and counts of D2 and D3, the missing parameters.
  Command lines checked against the UI: `prg=import_movies`, `prg=preprocess`, `prg=preproc`, `prg=pick`, `prg=extract`. One
  movie of each set through `preprocess`. D0 twice at one thread for identity. A feeder that adds movies to a watched folder
  at a set rate, under new names, so that 100 movies can stand for more.
  Exit: a table of the sets with nothing missing or a set dropped; the list of outputs that repeat; the feeder run once.
- **Phase 1, the records.** Five families, laid out as `REFINE2D` is (`maybe_write_bench` in the 2D matcher): a
  `*** BENCHMARK CONTEXT ***`, `*** TIMINGS (s) ***` of steps that do not overlap, ending in `total time` and
  `% accounted for`, and `*** THREAD-SECONDS ***` with the load balance of a region whose threads each do whole pieces.

  | Family | A record | Written by | Steps |
  | --- | --- | --- | --- |
  | `PREPROCESS` | a process | the strategy | setup and project read; motion correction; CTF; segmentation picks; project write |
  | `MOTION_CORRECT` | a movie | `motion_correct_iter` | read and decode; gain; outliers; transform and crop; global search; frame shift; patch search; fit and plot; the two sums; dose weights; spectra; writing |
  | `CTF_ESTIMATE` | a micrograph | `ctf_estimate_iter` | read and filter; tiles; grid search; refinement; patches; resolution and ice; diagnostic |
  | `PICK` | a micrograph | the reference picker | read and shrink; region of interest; coarse correlation; peaks; fine correlation; writing |
  | `EXTRACT` | a micrograph | the extracting job | read; windows; normalisation; writing |

  The context holds the movie or micrograph, format, frames, native and scaled size, patches, search iterations, threads,
  partition, process id, load, peak memory and the node's memory in use (`write_process_bench_context` of `simple_bench_io`). Thread-seconds: the
  patch search, one patch a thread, split into discrete and continuous; the correlation, from what `pickref_corr_batch` keeps.
  Every process writes the file of its partition, as in the matchers. A stream set has one too: `part` is the slot it runs
  in. All sets of a stage share the `BENCH/` of the stage's job folder, one file a slot, and a slot runs one set at a time.
  Exit: the gates of section 7; the accounting rule on D0; `scripts/tools/plot_refine3d_bench.py` lists the five families in
  `bench_records.csv`; `stream_preproc` counts the records of a run, as the FLEX application's test does.
- **Phase 2, a movie's cost.** Twenty movies of each set, one process, alone on the node, at 1, 4 and 8 threads, warm; four
  threads also cold. D2 also with half the fractions, at 4 threads. Picking and extraction on the same micrographs with each set's references from an earlier project.
  Exit: the table of question 1 for each format, in seconds and core-seconds, with peak memory.
- **Phase 3, a node's rate.** `prg=preproc` alone, fed faster than it can work, on D1 and D2. Layouts: the default 16 × 4;
  then 48 threads as 6 × 8, 12 × 4, 24 × 2 and 48 × 1. A layout whose peak memory from Phase 2 does not fit is not started and
  is reported as such; for D1 that is expected of the default. Cores in use, disk bytes and memory are sampled through the
  run.
  Exit: movies an hour for each layout after the first ten sets, and the resource that bound each one.
- **Phase 4, the whole stream.** `prg=master` on D2 with given picking references, which skips p03's analysis, the feeder at
  the best rate of Phase 3 and at half of it. The time from a movie's arrival to its accepted micrograph and to its particles;
  the cores each stage holds; p01's rate beside Phase 3's.
  Exit: the table of question 4, or the reason a run of this size cannot give it.
- **Phase 5, the card's side.** On the M5 once the `solve2D` run has ended, and on the Blackwell: a scratch program on
  mlx-fortran that sends frames up, transforms them at 4096 × 4096, 3710 × 3838 and 11520 × 8184, and crops them. Seconds a
  frame for transfer and transform, memory, and the error against a double-precision transform.
  Exit: the table for both machines, or the machine named as not run.
- **Phase 6, the report.** `stream_preprocess_profile_report.md`: the answers to the four questions, the verdict of section 8,
  the gains found on the CPU route, what the placement plan needs (memory and cores a process, the case for lasting
  processes), and the update of the [status page](gpu_port_status.md).
  Exit: the report, the index row, the static gate.

If Phase 2 shows that one step is most of the cost, Phase 5 measures that step's kernel beside the transforms.

## 10. Common rules and stop conditions

- No default, floor or tolerance changes. No run is repeated until it looks right; every run is kept and listed.
- Timed runs do not start while another job of the maintainer's is on the node.
- Code comments cite no plan, phase or date.
- A change stays unstaged for review and is committed only when the maintainer asks. Nothing is pushed.

Stops: an output changes and cannot be made identical; the seed does not fix the aligner's start; the scratch disk falls below
200 GB; a set's parameters contradict its files.

### File table

Paths under `src/main/` unless they start at the top of the repository. No row is in the `solve2D` plan's file table.

| File | Work | Phases |
| --- | --- | --- |
| `motion/simple_motion_correct.f90`, `motion/simple_motion_align_hybrid.f90`, `motion/simple_motion_patched.f90`, `motion/simple_motion_correct_iter.f90` | `rt_*` under `L_BENCH_GLOB`; the `MOTION_CORRECT` record in place of the prints | 1 |
| `ctf/simple_ctf_estimate_fit.f90`, `ctf/simple_ctf_estimate_iter.f90` | The same, `CTF_ESTIMATE` | 1 |
| `pick/simple_pickref.f90`, `pick/simple_pickref_corr_batch.f90`, `pick/simple_picker_utils.f90`, `preprocess/simple_particle_extractor.f90` | The same, `PICK` and `EXTRACT` | 1 |
| `strategies/parallelization/simple_preprocess_strategy.f90`, `strategies/parallelization/simple_extract_strategy.f90` | The `PREPROCESS` record; the `EXTRACT` record. The stream's `pick_extract` job runs both routes and needs no code of its own | 1 |
| `src/fileio/simple_bench_io.f90` | The lines the five families share: process context, total, team | 1 |
| `commanders/test/simple_commanders_test_stream.f90` | The count of records in `stream_preproc` | 1 |
| `AI_notes/specification/` (generated indexes) | Regenerated: public names changed | 1 |
| `AI_notes/notes/planned/stream_preprocess_profile.md`, its report, `AI_notes/notes/planned/gpu_port_status.md`, `AI_notes/notes/README.md` | Progress, report, status, index | 0 to 6 |

## Progress

### Phase 0 (2026-12-24, `fwl-c142985`, on `095f7b9a6`): done

- Release and Debug builds, fast gate 15 of 15 in both. The node has no usable GPU, so Phase 5 cannot run here.
- One movie of D1, D2 and D3 and four of D0 went through `preprocess` with the parameters of section 6. No set is dropped.
- **What repeats.** D0's first four movies, one movie a process, one thread, `SIMPLE_SEED=1`, run twice: micrographs, `.mmodel`,
  STAR files, CTF documents and diagnostics, thumbnails, box files and stacks are the same bytes; so are the rows of the
  micrographs, stacks and particles, printed as text without the run's paths. With `SIMPLE_SEED=2` all of them change: the
  seed fixes the aligner's start.
- **Excluded from identity**, for good: the dates in the shift plots' PDFs, the project's job history, logs, `metadata.json`,
  `BENCH/`, and the particle samples whose names carry a process id.
- **The feeder needs copies, not links.** The stage resolves a symbolic link to the original file and names its outputs after
  that: ten links to six movies gave six micrographs, the repeats written over each other. Reflink copies (`cp
  --reflink=always`, same file system, no space taken) gave ten. A copy has pages of its own in the cache, so a repeated
  movie is read from the disk again.
- `preproc` also needs `projname`, which its usage text does not list as required.

### Phase 1 (2026-12-24, same node): done

- The five families are written under `L_BENCH_GLOB`; the local switches and prints are gone. A window of a time series
  (`tseries`) is not a movie and writes no record.
- `tic` and `toc` share their last time point, so they are not used inside the patch loop: the times taken there use
  `clock_count` and `clock_seconds_since`, as the picking correlation did already.
- **Identity**: everything Phase 0 found to repeat is the same as on the base, for `preprocess`, `pick` and `extract` and for the
  stream's job `pick_extract_set`.
- **Accounting**: the steps add up to at least 99.9 % of the total in every record of D0 to D3.
- Gates: static gate, fast gate 15 of 15 in Release and in Debug, `unit_motion`, `stream_preproc` with its new count of records.
  With the CTF record taken out the count fails (0 of 5).
- `plot_refine3d_bench.py` lists the five families in `bench_records.csv` without a change. It needs Python 3.7; the node's own
  is 3.6, the checkout's Pixi environment has 3.12.
- Overhead of the timers: none seen. One D0 movie at 8 threads, four pairs in turn: 12.25 s on the base (12.18 to 12.39) and
  12.29 s with the records (12.12 to 12.44). Another job used about 2.4 cores, so the node was not as quiet as section 8 asks.
- **To do later**: `write_mem_bench_context` of `simple_matcher_ptcl_io` writes two of the lines of
  `write_process_bench_context`. It should use it once the `solve2D` run, which has its callers in its file table, has landed.
- **Seen, not measured**: the runs so far shared the node. Two things to look at first in Phase 2: reading one RYPER movie took
  about as long as transforming it (13 and 12 of 44 s, 8 threads), and the region of interest took over half of picking (5.7 of
  10.9 s, one thread).
- Kept in `/usr/local/data/elmlundho/agent_runs/stream_profile` for Phase 2: the binaries of the base (`base`) and of the change
  (`new2`), the runs, and `scripts` (feeder, identity, overhead, one movie a set).

### Phase 2 (2026-12-24, same node): started, nothing timed yet

- Set before the first timed run:
  - Twenty movies a set: D0's first twenty, every fifth of the hundred of D1 to D3. They run as four blocks of five movies a
    process, the size of a stream set. Every arm runs twice in a block, the second time in reverse order, so each block is a
    complete table and the later ones narrow it. The one-thread arms of blocks 2 to 4 come last: they take most of the time.
  - `SIMPLE_SEED=1` in every run, so the two runs of an arm search alike and their difference is the machine's.
  - Quiet is measured, not read from the load average, which still counts the run before. An arm starts when no other job is on
    the node, 60 GB of memory are available and others use at most 1.5 cores. An arm during which others used more is marked
    disturbed; a warm arm that read over 5 % of its movies from the disk, or a cold one that read under 90 %, is marked too.
    Marked arms run again, two times at most, whatever their time was. All are kept in `runs.tsv`.
  - Picking and extraction follow each warm arm, on its micrographs and at its threads. References: D0 the tutorial's
    reprojections; D1 and D2 `selected.mrcs` of the set's folder; D3 `prev/selected.mrcs`.
  - D2 has 54 fractions of 20 frames by default and 27 of 40 in the arm with half of them (`eer_fraction=40`).
- An untimed trial of block 1 at eight threads, and one cold arm, ran through for all sets beside another job. That job's
  memory (172 GB) pushed movies out of the page cache, which is why a warm arm's bytes are checked.
- The binaries are those built from the committed source before the commit, so their logs name `095f7b9a`.
- Expected to take about twelve hours on a quiet node, block 1 about three. Driver, analysis and runs: `scripts/phase2.py`,
  `scripts/analyse.py` and `runs/p2` of the scratch folder. A file `runs/p2/STOP` ends the series after the running arm.
