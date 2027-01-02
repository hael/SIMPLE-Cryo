# The stream without the GUI: a test of its accounting and a benchmark on movies

Status, 2027-01-01: planned, under discussion; not launched. The maintainer put an opening workflow before
this benchmark (decision 6), and what stays of the plan is not ruled. Written against `69ad2e5a0`;
section 2 read again in the source at `be56d1c7b`.
Supersedes: none. Takes the measuring part of section 4 of the picking review (a note removed on 2027-01-01;
its text: `git show 1c05f6860:AI_notes/notes/planned/pick_extract_host_refactor_review.md`); what the numbers are for is in
[the stream and the card](stream_card_order.md). Depends on: movies on the run's machine (validated
2027-01-01: the dell holds the 24 movies of the RELION tutorial in `/data/relion_tut/Movies`, 31 GB, as
32-bit `.mrcs` files of 1.37 GB, with a `gain.mrc` one folder up in `/data/relion_tut`; `/data2` is XFS with
reflinks, a file system of its own, so the movies are copied there once before a reflink can repeat them; it
had 246 GB free at noon and 203 GB at 14:42 while another run wrote there);
that the master runs all its stages on one node without the GUI (not validated: Phase 0 shows it or stops).
[The preprocessing profile](stream_preprocess_profile.md) planned a whole-stream phase on the x86 node with
given references; that phase can use this plan's tools once they are in.

## 1. Why

The maintainer asked for a headless stream test and a benchmark on movies (2026-12-31). Three things make
them the next step for the stream, before any stage takes the card.

- **No test runs the master with its stages.** `test=stream_preproc` runs p01 on five simulated movies,
  `test=mini_stream` is the batch form, and the unit suites cover the stages' bookkeeping.
- **No record holds a time of the stream.** Jobs write a record a micrograph or an iteration under
  `L_BENCH_GLOB`; the master and the stages write none. How long a movie waited for a slot, how long from its
  arrival to its micrograph and to its particles, and how long a pool iteration took as a whole are not
  written anywhere. The reader `preprocess_bench.py` refuses a folder with several parts of a family, which
  is what a stream leaves.
- **The refactorings asked of the stream change who lives how long.** A worker that takes one set after
  another must keep what the stream promises today: one writer a set, a set published by a rename, a set
  that was not published done again after a restart, a partial last set published after its quiet time,
  every movie counted once. None of these has a test, so a change there cannot be shown to be safe.

The order of the card work in the stream also waits for numbers nobody has: whether the 2D pool or picking
holds more core-seconds a movie, whether the first references wait for segmentation or for the 2D and 3D
analysis, and what a job waits for when it is not computing.

## 2. What reading the code found

At `69ad2e5a0`, read again at `be56d1c7b` on 2027-01-01 (no source named here changed between the two); not
yet run.

- `prg=master` is a command-line program. Its descriptor requires `dir_movies`, `cs`, `fraca`, `kv`,
  `smpd`, `smpd_downscale` and `total_dose`. `niceserver` is optional: without it the heartbeat's post
  fails every 5 s with a warning in the log and the master runs on. The queue is no key of the stages:
  they take it from `SIMPLE_QSYS`, and `SIMPLE_PATH` must be set. The loop ends on the GUI's terminate,
  SIGTERM or Ctrl-C; `nmics` ends preprocessing once it has imported that many micrographs, and its
  `STREAM_FINISHED` marker ends the intake of the stages after it.
- The stages' resources are a table of constants (`simple_stream_master_resources.f90`): preprocessing 16
  jobs of 4 threads; the initial analysis 32 threads of its own, jobs of 16 and 4 chunks at once; picking 8
  jobs of 8; the sieve 4 chunks of 16; the pool 6 parts of 8; the 3D stage 8 threads of its own and jobs of
  8 parts of 8. The table reads neither the node's cores nor its memory. Environment variables override 13
  of its 17 values. None reaches the initial analysis' own 32 threads (its segmentation picking runs in
  them), its 4 chunks at once, the 3D stage's own 8 threads or the optics stage's one. Each stage has its
  own queue partition.
- A set is `STREAM_NMOVS_SET = 5` movies and a new process. Its project is written in `spprojs/` and
  published by a rename into `spprojs_completed/`, but only if one of its micrographs was accepted: a set
  with none stays in `spprojs/`. A restart sets `spprojs/` aside and puts the movies of the published sets
  into the watcher's history. Every other movie is found again and goes into a new set, with a new number
  and new import indices, so the movies of a set without an accepted micrograph are computed again after
  every restart. A partial set goes after 180 s without a new movie. Nothing retries a set within a run.
- The watcher takes a movie once its access, modification and status-change times are all more than 60 s
  old (`LONGTIME`), and knows a movie by its base name. A rename sets the status-change time and a read
  the access time (`/data2` is mounted `relatime`), so a fed movie that anything reads waits again.
- Thresholds that shape a start-up: preprocessing also runs segmentation picks on every set whose first
  import index is at most 1000; the initial analysis runs its first cycle on 100 accepted micrographs,
  picks up to 500, and publishes the references once, after a 2D analysis, a 3D solve and a reprojection of
  what the 500 gave (of fewer once preprocessing has stopped or seen no movie for 900 s); picking waits for
  its references; the sieve starts on picking's `moldiam.txt` and cuts chunks above 5000 (coarse) and
  10000 (fine) particles; the pool's first iteration waits for a number of particles that follows from the
  classes and the particles a micrograph; the pool publishes for the 3D stage at 100000 accepted particles,
  at 500 micrographs' worth of them, at the sieve's final set or after its tenth iteration, whichever comes
  first, so a run that feeds 500 micrographs starts the 3D stage.
- The profile's run found that a fed movie must be a copy, not a link: the stage names its products after the
  file a link points to, and ten links to six movies gave six micrographs.

## 3. Contract

### 3.1 Results

- The stream computes what it computes today. No key, no default, no threshold, no resource row and no rule
  of recovery changes. A defect the test finds is shown with the test and recorded; it is repaired here only
  when the repair is a few lines in a file of the table, else it is a row of the closing list.
- Events are written only under `L_BENCH_GLOB`, as the other records are.
- Every stage runs on the host: no `mlx`.

### 3.2 The shape of the code

- **One writer of the stream's events**, in `src/main/stream/shared/`, with one procedure a stage or the
  master calls: which stage, which event, which set or iteration, how many movies, micrographs or particles.
  It adds the wall clock and writes one line of a family `STREAM`, one file a process, laid out as the other
  families are. No stage formats a line or reads a clock for it.
- **Events, not timers.** What is recorded is that something happened and when: a movie seen, a set
  submitted, started, published, failed; references published; a micrograph picked; a chunk cut, submitted,
  accepted; a pool iteration started and ended with its particles; a job that asked for a slot and got one.
  Durations are differences taken by the reader. The jobs keep their own records.
- **One reader**, `scripts/tools/stream_bench.py`, which takes the record parser from `preprocess_bench.py`
  and does not copy it. It joins the feeder's arrival log, the events and the jobs' records and refuses what
  does not add up: a set published twice, a movie in no set, an end before its start, a missing part.
- **One feeder**, `scripts/tools/stream_feeder.py`: it copies movies from a list into the watched folder at a
  given rate under new names (a reflink where the file system has them), each under a temporary name and
  then renamed, and logs the time of each rename.
- **The test is a high-level entry that ends in assertions** on what the stream published, made by the
  commander that owns the stream's other high-level tests. It is not a program that only runs.

## 4. Decisions and rulings

Proposed 2027-01-01; none is ruled. 1, 2 and 5 want the maintainer's word before a launch.

1. **The dell, with the RELION tutorial's movies fed as copies under new names.** The same 24 movies come
   round again, so the classes are of repeated particles: the run measures the stream's mechanics and rates,
   not its maps. The numbers that rank the stages for the card are taken again on a session's own movies
   (the x86 node's sets, by the maintainer's launch) before they decide anything.
2. **A scaled table, said with every number.** The default table asks for more threads than any one node
   has (preprocessing alone 64). On the dell's 24 cores the run gives each stage's environment variables one
   scaled table, fixed in Phase 0 and written into every report line. No rate of a production node is claimed
   from it. This is a layout given by hand because the stream has no planner yet; it ends when it has one.
3. **The end of a headless run is the driver's**: it knows what it fed, waits until the events say that every
   movie is published or failed and every accepted micrograph is picked and extracted, lets the sieve and the
   pool run on for a fixed tail (guessed: 600 s), and sends SIGTERM. The master gets no new way to end.
4. **The 3D stage is let run but not waited for**: whether a run reaches 100000 accepted particles is
   reported, not required.
5. **One new high-level test entry**, `stream_master`, on simulated movies with given references, in the
   gate class that `test=nightly` runs. It raises `SIMPLE_CTEST_BUDGET` by one: the reason is that no
   existing entry starts the master, and the owner's agreement is this decision. If Phase 0 finds that it
   cannot finish in 30 minutes (guessed) it becomes a suite of the benchmark's driver and no entry.
6. (2027-01-01, maintainer) An opening workflow comes before this benchmark. His words: "it would be more
   important to create a fully automated workflow that does: (1) preprocessing (motion, CTF, extraction)
   (2) segmentation based picking of a subset of micrographs (3) fast heavily downscaled 3-state solve3D on
   the particles extracted from the micrograph chunk (4) automated selection of volume(s) for picking
   (5) reference-based picking". "(4) as far as I am concerned is unsolved." It should "run both in stream
   and as a batch workflow", as "a robust approach for 'getting started,' to get particles flowing", and
   "this is the foundation"; sieving and 3D come once it runs. It replaces nothing, and the stream this
   plan measures stays as it is: "I am not looking to replace anything yet. I want an initial analysis tool
   that I can run for a pre-collected data set and for a streaming data set." Decisions 1 to 5 are not
   ruled.
   Later the same day, on that tool: "shouldn't we start analyzing micrographs as soon as they become
   available rather than waiting until the number we plan to analyze has arrived. We can still build this
   and run the steps that don't have GPU porting on the CPU. We have lots of test data sets available for
   this dev." "This is something we haven't really thought of in the past and it may require some
   attention to how we control the stream processes in terms of architectural design. No growing 3D, the
   3D starts as soon as a sufficient number of particles have arrived." The tool's design is
   [the opening](stream_opening.md), proposed the same day; its runner (section 3.4 there) would end a
   run without a GUI, which decision 3 here works around.

## 5. Not in this plan

- No change to a stage's work, resources, scheduling or recovery; no lane that outlives a set; no planner.
- No device and no route key in any stage.
- The GUI, NICE and the REST side.
- Quality of classes or maps (decision 1).
- `preprocess_bench.py` is in the preprocessing port's file table: this plan imports from it and edits it
  only at the hand-over if the import needs a function made public.
- `src/main/stream/simple_stream_tester.f90` and `simple_mini_stream_utils.f90`, which
  [picking's second pass](../completed/pick_host_second_pass_report.md) edited: the two runs share no file.

## 6. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0, the base | nothing changed | a fed run ends in order on the base build |
| 1, events and reader | records only | `test=stream_preproc`'s products, same bytes with and without the events; the reader's planted faults |
| 2, the accounting test | tests only | each assertion fails on its plant |
| 3, the benchmark | measurement | two runs of an arm agree within the base's spread, measured in Phase 0 |
| 4, closing | documents | the gates of section 8 |

## 7. Acceptance

- **Accounting (the test, each assertion shown to fail on a plant).** On simulated movies with given
  references, a count that is not a multiple of five:
  every fed movie is in exactly one published set or is reported failed; the partial last set is published
  after its quiet time; after a SIGTERM while sets are running and a second start in the same folder every
  movie is still in exactly one published set and none was picked twice; every accepted micrograph has one
  row with particles or a stated zero. Plants: a set's project copied back into `spprojs/`, a published set
  removed, a movie fed twice under one name.
- **The events add up.** For every set, seen ≤ submitted ≤ started ≤ published. Over a run, the jobs'
  recorded seconds and the waits the events give cover at least 95 % (guessed) of each stage's wall time;
  Phase 1 may lower the share once, with the missing part named.
- **The reader** refuses each planted fault of section 3.2 and has a unit test for it, with the others of
  `scripts/tests/`.
- **The benchmark's arms**, each twice: *saturated*, the feeder faster than preprocessing works, which gives
  what the node sustains; and *paced*, one movie every 12 s (guessed: a microscope's 300 an hour), which
  gives the delays a user sees. Enough copies to reach the pool's steady iterations (guessed: 600 movies;
  Phase 0 sets it). The bytes each run read from the disk are recorded (the disk's counters before and
  after), so that a run that had its movies in memory is told from one that read them.
- **What a run reports**, from the reader alone:
  *start-up*: from the first movie to the first references, to picking's first particles, to the pool's first
  classes, with each stage's share of that time and what it waited for;
  *sustained*, over the window after the first pool iteration: accepted micrographs and particles an hour,
  the oldest input each stage has not taken and the depth of each queue over time, the time from a movie's
  arrival to its micrograph and to its particles (median and 95th percentile);
  *drain*: from the last arrival to the last particle extracted and to the pool's last iteration;
  *cost*: core-seconds a movie by stage and by step, the peak memory of each kind of job from its record,
  and the seconds jobs waited for a slot.
- **Timing rules.** The load and the other users' cores are recorded with every run; a run during which
  others used more than two cores (guessed) is marked and done again once.

## 8. Common rules and stop conditions

- No new parameter. No assertion relaxed. A file beyond the table gets a row first. Code comments cite no
  document. The formatters run on every touched Fortran file; scripts keep to the standard library and
  Python 3.7.
- Each phase ends on `scripts/check_tree.sh`, the fast gate, `unit_stream`, `lib_stream` and
  `test=stream_preproc`; Phase 2 adds the new entry, in Release and in Debug.
- The dell: nothing under `/home`, nothing written under `/data`, the maintainer's checkout and its `build/`
  untouched, only programs the run started are stopped, `uptime` with every timing. The card is another
  user's: the run opens no device.
- Stops: the master does not run its stages to the pool on one node without the GUI, for a cause outside the
  files of the table; the movies or reflinks are gone; a gate that cannot be made to pass; a fault in the
  stream's recovery whose repair is not a few lines (reported with its test, the run goes on without the
  repair unless the test cannot then pass).

## 9. Phases

- **Phase 0, the base.** Release with tests on the Pixi compiler, Debug, the fast gate. The feeder and the
  driver. One paced run on the base build with a scaled table, to the pool's first iterations: what ends in
  order, what the run leaves, how long the stages take, how many copies the later phases need, the spread of
  two runs. The simulated movies of `test=stream_preproc` through the master with given references: how long.
  Exit: builds and gates pass; the scaled table, the number of copies and the spread are in Progress; the
  run's length is known; decision 5's time is measured.
- **Phase 1, events and the reader.** The writer, its calls in the master and the stages, the reader with
  its tests.
  Exit: the gates of its row; one Phase 0 run repeated with events gives every item of the report's list.
- **Phase 2, the accounting test.** The entry of decision 5 with its plants.
  Exit: passes in Release and Debug; each plant fails its assertion; the budget and the policy's counts are
  changed in the same change.
- **Phase 3, the benchmark.** The two arms, each twice.
  Exit: the report's list for each arm, the marked runs done again, the table of core-seconds a movie by
  stage.
- **Phase 4, closing.** The answers the card's order waits for, each with its evidence and with what the
  repeated movies cannot say: the stage and the step that hold the most core-seconds a movie; what the first
  references wait for; what jobs wait for. The closing list. The skill's line on the missing test, proposed.
  The report.
  Exit: the gates of section 8; the report exists.

### File table

| File | Purpose | Phases |
| --- | --- | --- |
| a new module in `src/main/stream/shared/` with its tester | the writer of the stream's events | 1 |
| `src/main/stream/stages/*.f90`, `src/main/stream/master/*.f90`, `src/main/stream/pool2D/simple_stream_pool2D.f90`, `src/main/sieve/simple_ptcl_sieve.f90`, `src/main/commanders/stream/*.f90` | one call an event, nothing else | 1 |
| `src/main/commanders/test/simple_commanders_test_stream.f90` (it owns `stream_preproc`), `src/main/exec/simple_test_exec_stream.f90`, `src/main/ui/simple_test/simple_test_ui_highlevel.f90`, `simple_test_registry.f90`, `production/CMakeLists.txt`, `AI_notes/policies/test_environment_policy.md` | the entry, its route and descriptor, its row, the budget | 2 |
| `scripts/tools/stream_feeder.py`, `scripts/tools/stream_bench.py`, `scripts/tests/test_stream_bench.py` | the feeder, the reader, its tests | 0, 1 |
| `AI_notes/policies/stream/` (the page that owns the master), `docs/` where a user meets the headless run, the index, this note and its report | the record | 4 |

## Progress

Nothing run.
