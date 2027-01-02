# The opening's first build: the analysis stage up to the state volumes

Status, 2027-01-01: planned and on hold at the maintainer's word ("Let's hold this"); not launched. Revised
the same day after [the review](stream_opening_review.md), whose findings were checked in the source
(section 10). Read against `2beb6d391`. Supersedes: none. It is build O1 of
[the opening's design](stream_opening.md), whose rulings are cited here as "design ruling n". Depends on:

- picking's second pass on master ([its record](../completed/pick_host_second_pass_report.md); validated: no:
  committed on 2027-01-02, after this plan was read). It rewrites `segdiam_bin_picker`, the reading of diameters and the
  hand-off from preprocessing, which Phase 1 moves. Items 3 to 6 and 14 of section 2 and the picker's row of
  section 3.2 are read again on the head that holds it, before a launch;
- micrographs and movies on the dell (validated: yes, read on 2027-01-01: 2072 integrated micrographs of SAGA
  in `/data/SAGA-polii/intg`, 110 GB, with `fraca=0.1 kv=300. smpd=1.41 cs=2.7` in the README beside them; the
  24 tutorial movies in `/data/relion_tut/Movies` with `gain.mrc` one folder up);
- `solve3D` on particles without a 2D solution, with three states and `lpstop=12` (validated: no; Phase 0);
- what a stage of that solve leaves on disk after the process has ended (validated: no; item 12 is read, and
  Phase 0 has the exit test), and the maintainer's word on decision 6, which changes `solve3D`;
- room on `/data2` of the dell (222 GB free at 20:25 on 2027-01-01, while another run wrote there).

## 1. Why

The maintainer wants a tool that gets particles flowing on a pre-collected and on a streaming data set, and
ruled that finding the selection of volumes is part of the work: "take the dev up to the point where we have
state volumes for a bunch of data sets and then see if we can figure it out" (design ruling 17). This build
delivers that point. Its time is reported and is no gate.

## 2. What reading the code found

At `2beb6d391`; read, not run. Phase 0 reads it again at the head.

1. **What moves.** In `simple_stream_stage_initial_analysis.f90` the procedures `attach_upstream`,
   `import_projects`, `update_upstream_state`, `collect_extractions` and the loop of `pick_extract_all` over
   the projects, with the module procedures `start_extract` and `finish_extract`, hold no 2D, sieve or 3D
   logic. Their state is the watcher, the two record lists, the picker, the extraction jobs with their
   collected flags, five counters and the four fields of the upstream watch.
2. **What stays.** Inside those procedures the initial analysis starts its sieve, sets the sieve's final
   ingestion, applies its cap of 500 micrographs, leaves a failed extraction out, goes on with what it has
   when preprocessing pauses, and sends GUI messages. These are its own decisions.
3. **The picker decides once, and the decision is arithmetic.** The first call of
   `segdiam_bin_picker%pick(spproj, pcontrast, nmics)` pools the diameters of `nmics` micrographs and
   decides: five fixed bins from 20 to 500 A, a bin accepted when its mean lies within three robust
   deviations of the pooled median, the box from the largest diameter of the accepted bins. It then writes
   the box files and the project; later calls take bins and box. It stops the program when the pool is empty.
4. **The accepted count can fall when a set arrives.** The review's example, checked by hand: 2400
   candidates at 80 A, 220 at 110 and 2300 at 150 accept both bins, 4920 candidates; 300 more at 82 A move
   the median to 82 and the robust deviation to 2.97, the second bin drops out and 2700 are left.
5. **A diameter has two routes.** One handed over is read from its file, written with one decimal. One
   segmented in the stage enters the decision from memory and the box files from the same file. Near a bin's
   edge the two can differ.
6. **A box file counts more than extraction keeps.** Writing counts every accepted candidate after moving its
   window to the common box; extraction leaves out a window that is not inside the micrograph
   (`window_inside`).
7. **Extraction is one job a set**, the `extract` part entry at four threads, and the stage starts a job for
   every set it has; only the queue bounds them. Twenty sets ask for 80 threads.
8. **A folder does not state the order of its sets.** The watcher lists it in directory order (`ls -1f`); its
   sorted history serves look-ups. `stream_job_sets` numbers a set when it is written, before its job runs. A
   failed job's number never appears, a set without an accepted micrograph is not published, a published set
   can hold no eligible row once the thresholds are applied, and a restart numbers on above unfinished sets.
   A reader that holds sets 1 and 3 cannot tell whether 2 is slow or will never come.
9. **`upstream_done` is true for an idle and for a finished folder**, which suits the initial analysis.
10. **`solve3D` on a project without a 2D solution** runs under `balance=none`, its default above one state.
    Its ladder starts at the mask diameter over 12, within 8 to 15 A (`mskdiam2lplimits`), and ends at a
    given `lpstop`; independent states run five stages; the box is cropped for 4 A a pixel at 12 A before
    rounding. Under a mask of 144 A the start is finer than 12 A, and what the ladder does then was not
    read. After the stages a run of several states assigns every active particle once and reconstructs at
    the original sampling.
11. **Its sample.** Automatic sampling is off by default. With the target of 10000 a state the run takes all
    active particles when 10000 over their number exceeds 0.9, and else the fraction min(0.9, 30000 over
    their number) for three states: 5000 of 5000, 22500 of 25000, 27000 of 30000, 30000 of 40000. The least
    updated particles rotate in, so a larger chunk adds coverage.
12. **What a stage leaves.** One display volume a state and stage (`save_stage_volumes`), and with
    `print_states=yes` the labels at each stage; both are in `simple_solve3D_utils.f90`. The FSC file and
    the heat map of directions are named by state, not by stage, and the next stage overwrites the poses.
    The 3D policy holds a ruling of 2026-10-21 that no stage of a run of several states is cut short by a
    resolution rule.
13. **Batch `pick` with the segmentation picker is another route.** It writes each micrograph's candidates
    without the pooled bins and box. The pooled picker has one caller, the initial analysis.
14. **Preprocessing hands the diameters over** for the sets whose first movie has an import index up to 1000
    (`ninipick`, as the master sets it); picking's second pass adds their count as a row field. The picker
    segments a micrograph that comes without them, in the stage's process.
15. **Keys and owners that exist.** `nstates_pickrefs`, `nstages_pickrefs`, `lpstop_pickrefs` and
    `print_states`; `merge_chunk_projfiles`, `image_bin%vol_shape_descr`, `window_inside`, `set_number`, and
    `gen_pickrefs` as the model of the chain from the UI to the stage. Today's counts are constants of the
    initial analysis' module, not keys.

## 3. Contract

### 3.1 Results

- **The initial analysis does not change** (design ruling 9). What its moved steps write is the same bytes as
  before: the imported records in order, the diameters' and box files, the bins and the box, the extracted
  stacks and the projects' rows. It stops where it stops today.
- **Off state.** Unless the new program is run, no line of the new stage runs. The master starts nothing new.
- **Order.** Sets are ordered by their number and rows by their place in the set. A source accounts for its
  sets when it records, through `stream_job_sets`, the number up to which every set is published or given
  up. On such a source a set is admitted only when every lower number is resolved, and later arrivals wait.
  A set is admitted once, whatever is delivered again, and a set given up counts no micrograph: a failed
  job is not a rejection. The program's own publication of a project and the tests' feeder are such
  sources. A preprocessing folder is not one today (item 8). One that is finished and settled when the
  stage reads it is listed whole and taken by number, so its chunk follows from its content; on one that
  still grows the stage admits at each pass what has arrived, by number.
- **Count.** m is the eligible micrographs of the admitted sets, those without a pick included. p is the
  candidates in the bins the prefix's own decision accepts whose window, at that prefix's box, lies inside
  the micrograph by extraction's own test. Both come from records kept at the intake (centre, first box,
  diameter, the micrograph's size): no image is read again and no set is picked again. Bins, box and p are
  one pure function of the records, and the rule of decision 3 is a pure predicate on m and p.
- **The chunk** is the shortest admitted prefix that meets the rule, found one set at a time and never by a
  jump (item 4). Admission stops at that set whatever else has arrived. The close freezes the identities of
  its sets and micrographs in order, the bins, the box and p. On a source that accounts for its sets, every
  feed of the same sets gives the same frozen chunk, whatever the order, the delays and the gaps. On a
  preprocessing folder the chunk is recorded and not promised against a replay.
- **A finished source is the fallback.** Only when no prefix met the rule and the source is finished and
  settled, the chunk is all eligible rows if p is at least 5000; else the stage ends with insufficient
  input. On an idle source the stage waits. It never marks a source finished.
- **Extraction** uses the frozen box, a job a set, with no more jobs outstanding than the program's cores
  over four. Its results are merged in the frozen order, not in the order the jobs end, with paths resolved
  against the source. The merged project's active rows must number p, with its stack ranges, its indices
  into the stacks, CTF, sampling and identities checked. A missing job or another count is a failure with
  its cause: no solve under the floor, and the chunk is not opened again.
- **One solve** on the chunk (design rulings 5 and 8): `solve3D` on the particles, three states, `lpstop=12`
  and the five stages of its own schedule (design ruling 21), masked with the box's default diameter, with
  `print_states=yes` and none of the keys of the class-average solve. The stage waits for the process to
  end, its last assignment and reconstruction included.
- **The states' table** has a row a state for the final result, kept apart, and a row a state and stage
  with what can be attributed to that stage (decision 6). A row names the run, the frozen chunk, the seed,
  the stage and its last iteration, the state, the stage's limit, box and sampling, the mask, the kind of
  map, the particles assigned and those that entered the map, and whether the stage made a map of the
  state: a missing display alone does not say the state is empty. Directions are counted on one angular
  grid and symmetry for all rows. The shape's row gives the low-pass and the mask radius in pixels it was
  measured with. An FSC crossing that is missing or lies at the band's limit is flagged and not given as a
  resolution. No row pairs a stage's map with later poses, reads a solver's file while the solve runs or
  takes directions from an image. The table is written under another name and renamed last.
- **Four outcomes**, kept apart: the states are written; insufficient input; failed, with the cause;
  cancelled. A restart takes a table as completion only when the run, the source, the frozen chunk, the
  settings, the rows and their files agree with it; it sets unfinished job folders aside, and a cancel
  reaches the workers.

### 3.2 The shape of the code

Mechanics are shared; decisions are not.

| Unit | Holds | Procedures |
| --- | --- | --- |
| `segdiam_bin_picker`, `src/main/pick/` | as today; it decides from records and writes nothing until asked | `gather` (a set's candidate records, handed over or segmented, with each micrograph's outcome: segmented with its count, not segmented, file missing or malformed), `decide` (pure: bins, box and eligible count, or no decision yet), `write_boxes`; `pick` is the three in a row and stops where it stops today |
| `stream_mic_intake`, `src/main/stream/shared/` | discovery, the buffer of arrivals, the candidate records, the bounded extraction jobs | `new`, `attach`, `import`, `update_upstream_state`, `admit`, `start_extract`, `collect`, getters for what a stage reads, `cancel`, `kill` |
| `stream_job_sets`, `src/main/stream/shared/` | as today, and the record of resolved sets | its writer and its reader |
| `stream_stage_initial_analysis` | one intake, allocated; item 2 as today | unchanged outside the moved code |
| `stream_stage_opening`, `src/main/stream/stages/` | its `parameters`, queue, one intake, the close, the reconciliation, the solve's job, the outcome | `new`, `iterate`, `finished`, `finalize`, `kill`, one procedure a step |
| its commander | nothing | normalises the command line, loops, as the initial analysis' does |

The source is a folder. With `dir_target` the stage attaches to that folder; without it the program first
publishes the micrographs of its own project as sets in a folder of its own, with the record of resolved
sets, and marks it finished. The publication keeps each row's CTF, sampling and identity and resolves its
paths against the source project, not against the folder it writes. The stage has one code path for both.

### 3.3 Measuring while building

The report gives wall time from the moment the input is there, by step: a project's conversion, settling and
polls, segmentation in the stage against handed over, the repeated decisions (on a long sparse feed too,
before anyone makes them cheaper), box writing, the wait in the queue, extraction, the merge, each stage
of the solve, its last assignment, its reconstruction and the table.
Dense and sparse arrival are compared. Jobs that overlap are not summed, and the time to these volumes is not
set against the initial analysis' time to its references as a gain. Reported, not gated.

## 4. Decisions and rulings

The design's rulings hold. This plan's own are its author's proposals of 2027-01-01 unless they say
otherwise; none is ruled except 5, and 6 must be ruled before a launch.

1. **The base is the head of master at launch**, recorded in Progress; it must hold picking's second pass.
   Later commits of master are merged at the hand-over, not during the run.
2. **Bins and box are decided at the close, on the chunk's own records** (the author's working-out of design
   ruling 20). The decisions before the close are tentative and write nothing.
3. **The chunk's rule** (the maintainer's numbers; design rulings 19 and 20 have his words; m and p as
   section 3.1 defines them, after the review). The chunk closes at the first admitted set where p has
   reached 25000, or where m has reached 100 and p is at least 5000. Past 100 micrographs under 5000 the
   stage goes on and logs how many more micrographs it expects to need, as a provisional figure, and as
   unknown while no candidate has come. The three numbers are constants of the opening; no key is added.
4. **The source states the order, and this build does not change preprocessing** (after the review).
   Section 3.1's promise of one chunk for every feed holds for sources that account for their sets.
   Preprocessing gets the record with the whole opening (the design's O3), if the maintainer wants it there.
5. **The solve is limited to 12 A with `lpstop` and keeps its five stages.** The maintainer's, as the review
   records it (design ruling 21). The opening's default of the existing key `lpstop_pickrefs` is 12.
6. **Open, the maintainer's to approve: an export of a stage's evidence by `solve3D`.** Item 12 says a
   stage's FSC and projection directions cannot be had after the process has ended; Phase 0's exit test
   shows it. Proposed, as the review prefers: the owner of a stage's products (`save_stage_volumes` and
   `print_states`) keeps, at the stage's end and before the next stage changes references or labels, the
   stage's FSC as numbers beside its display and the particles' labels, directions and update counts under
   the stage's name. It is written with `print_states=yes` only, so no key is added and a run without it
   writes what it writes today. Two reasons: the five stages are kept to study when the states separate,
   and the runs on many sets are launched by hand at work, where a second round for missing evidence costs
   a campaign. Without his approval `solve3D` is not touched, and a stage's row holds the map, the labels
   and the shape only.
7. **No typed layout.** The solve gets `nparts=0`, checked on the job the stage queues as well as from the
   shell: a planned layout knows one node and one job.
8. **The dell, unattended**, with a run root under `/data2/agent_runs_home`. It reads `/data` and writes
   nothing there or under `/home`, and does not touch `~/src/SIMPLE`.

Defaults taken without a question: the program is `opening`, the stage `stream_stage_opening`, the shared
type `stream_mic_intake`, the table `opening_states.txt`, the tests a sub-suite `opening` of `unit_stream`.

## 5. Not in this plan

- The selection, reprojection and publication of references; reference picking; the runner, the whole
  opening and the key that ends preprocessing on a complete folder (the design's O2 and O3).
- The runs on many data sets: the last phase writes their plan, and the maintainer launches it at work.
- A change of preprocessing, of extraction or of what the master starts, a change of `solve3D` beyond the
  export of decision 6, and a change of the picker beyond section 3.2. A need for one is a stop.
- The initial analysis beyond the moved code. A defect found in moved code gets a failing test and goes to
  the maintainer; it is not mended inside the move.
- A gate on speed, a port to the card, a resource table, the GUI's view of the program.
- The skills: the report proposes their lines.

## 6. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | none | builds, the fast gate, the fixtures, the identity list, the premises of section 7 |
| 1 | identical | the bytes of section 7 for the initial analysis; the decision's tests |
| 2 | new code, tests only | a folder the initial analysis attaches to; the record of resolved sets |
| 3 | new code | one frozen chunk for every feed; the reconciliation; planted tests |
| 4 | new code; identical for `solve3D` without `print_states` | the table; the outcomes; the stop and restart tests; the solve's products with the key off |
| 5 | documents | the gates of section 8; the report and the runs' plan exist |

## 7. Acceptance

- **Fixture T**, the tutorial: a preprocessing folder made in Phase 0 by `preproc` on the 24 movies with
  `ninipick` as the master sets it, kept for the run. Phase 0 lists which rows carry segmentation results
  and accounts for the last set, which is partial. **Fixture S**, SAGA: a project of the first 400
  micrographs in the order of their names (400 guessed), with the README's parameters and `ctf_estimate`
  run on it; its micrographs carry no diameters. Phase 0 lists every file of both by name and size.
- **The premises (Phase 0).** A scratch driver in the run's clone, not handed over, calls the pooled picker
  on the prefix of S that the rule of decision 3 closes; the run extracts a set a job, merges, and runs the
  solve of section 3.1. It records the stage lines and the limits the solve emits, which must lie between
  15 and 12 A, and the schedule it prints for a mask of 120 A, band and crop. The same solve runs on 5000
  rows as the solver's floor, on the shortest prefix of S that holds 5000 eligible candidates, and on all
  400 micrographs if the disk rule allows. After the processes have ended the run writes two rows of one
  populated state at two stages, neither taking the other's files nor the final assignment, and records
  what it could attribute (decision 6).
- **Bytes (Phase 1).** `gen_pickrefs` on T with `SIMPLE_SEED=1` set by the run's shell, twice on the base:
  what repeats is the identity list, which must hold the products of section 3.1 (expected; if one does
  not repeat, it is recorded and left off with its cause). The changed tree equals the base on that list.
  Nothing is taken off the list because the change moved it.
- **The decision (Phase 1).** `gather` set by set and then `decide` and `write_boxes` give the bins, the
  box and the box files of one `pick` on the same micrographs, byte for byte, on rows handed over, rows
  segmented in the stage and a mix. On tables of diameters: the example of item 4 with its counts of 4920
  and 2700, a diameter on a bin's edge by both routes, a robust deviation of zero, no diameter and no
  accepted bin, each with the stated result and none a stop of the opening.
- **One chunk for every feed (Phases 2 and 3).** S through the project's publication and through a feeder
  that accounts for its sets: all at once, shuffled, delayed, with a gap that never fills, with a set
  delivered twice, idle and then resumed, and with the finished marker before the settle. The frozen
  identities, bins, box, box files and extracted stacks are the same, byte for byte. A prefix that meets
  the rule with a long tail behind it closes at its set. Extraction jobs made to end in reverse give the
  same merged rows in the same order.
- **Planted tests**, each shown to fail on its plant: the intake takes a micrograph of state 0; the chunk
  closes at 25000 before 100 micrographs, and at 100 with 5000 or more; with fewer it goes on and closes
  at 5000; a set after the prefix that arrived early is left out; exactly 5000 candidates of which some
  windows lie outside do not close; a failed extraction and a count that differs end as failed; a finished
  source with fewer ends as insufficient input and an idle one waits; a state that collapses ends as
  failed, not as a table with an empty row; a cancel during extraction and during the solve leaves no job
  running; a table cut short, a stale one and a restart on a changed source are not completion.
- **The states (Phase 4)** on S, and on T if Phase 0 counts 5000 eligible candidates there; else T shows
  insufficient input. The volumes are not judged here: *reported, not gated*, with a central section of
  each state and stage as an image under the run root for the maintainer's read.
- **Disk.** Before each extraction the run computes the stacks' size from the box and p (25000 windows of
  384 pixels are 13.7 GiB) and stops when `/data2` has under three times that free (three is guessed).

## 8. Common rules and stop conditions

- No new parameter. No assertion relaxed. A file the change needs beyond the table gets a row first. Code
  comments cite no document. The formatters run on every touched Fortran file. No new CTest entry: the tests
  join `unit_stream`.
- Each phase ends on `scripts/check_tree.sh`, the fast gate, `unit_stream`, `lib_stream`,
  `test=stream_preproc` and both suites of `test=mini_stream`.
- Stops: the head lacks picking's second pass; another run holds the dell at launch; a fixture file is
  missing or no micrograph of T is accepted; the disk rule of section 7; the solve of Phase 0 cannot run in
  the dell's memory, refuses its command line or emits a limit outside 15 to 12 A; a bytes gate fails for a
  cause not found; a change is needed in a file section 5 excludes.
- No ruling waives the bytes gate of Phase 1 or a planted test.

## 9. Phases

- **Phase 0, the base and the premises.** Release with tests on the Pixi compiler, Debug, the fast gate; the
  machine, its load and free space. Section 2 read again at the head, with what changed. Every command line
  checked against its descriptor's required keys before it runs. Fixtures T and S. `gen_pickrefs` on T
  twice. The premises of section 7, with each step's seconds and the files it leaves; the picker's seconds
  on a set with and without the diameters handed over; how the queue bounds extraction jobs today.
  Exit: builds and gates pass; the identity list; the solve's stage lines and limits; the two rows; what is
  attributable to a stage, recorded for decision 6 before any code moves.
- **Phase 1, the shared intake.** The picker gets its three steps. The state and steps of item 1 become
  `stream_mic_intake`; the initial analysis holds one and keeps item 2; its tester follows.
  Exit: the bytes gate; the decision's tests; `rg` finds none of the moved procedures in the initial
  analysis' module; the planted intake test.
- **Phase 2, a project as a folder.** The record of resolved sets in `stream_job_sets`, and the program's
  source without `dir_target`.
  Exit: on S the folder holds every accepted micrograph once, in sets, with the record and the finished
  marker; `gen_pickrefs` of the base attaches to it and imports the same count.
- **Phase 3, the stage up to the chunk.** The type, its commander, the descriptor and the route; the steps
  take in, admit, count, close, extract and reconcile.
  Exit: one chunk for every feed; the planted tests up to the reconciliation; the checks `cli_chain` and
  `test_registry` pass with the new program and sub-suite.
- **Phase 4, the solve and the states.** The export of decision 6, if approved; the solve as a job, the
  table, the four outcomes, the restart.
  Exit: `solve3D` with `print_states` off writes the base's files on the Phase 0 input, same seed; the
  states on S and T; the remaining planted tests; the times of section 3.3.
- **Phase 5, closing.** The stage's page in `AI_notes/policies/stream/`, the line for people, the skills'
  lines proposed. The plan of the runs on many sets, written to stand on its own for the machine at work:
  the build, the command a set, what a set's folder must hold, the table to bring back, and how the three
  numbers and the solve's stages are studied (actual schedules, repeated seeds, disjoint subsets of the
  micrographs, states matched by structure). The report.
  Exit: the gates of section 8; the report and the runs' plan exist.

### File table

A tester beside a listed source is covered with it.

| File | Purpose | Phases |
| --- | --- | --- |
| `src/main/pick/simple_segdiam_bin_picker.f90` | the three steps, `pick` as their sequence | 1 |
| `src/main/stream/shared/simple_stream_mic_intake.f90` | the shared intake | 1, 3 |
| `src/main/stream/stages/simple_stream_stage_initial_analysis.f90` | moved code only | 1 |
| `src/main/stream/shared/simple_stream_job_sets.f90`, `src/main/stream/simple_stream_utils.f90` | the record of resolved sets; a project's micrographs as sets, where the owner is | 2 |
| `src/main/stream/stages/simple_stream_stage_opening.f90` | the stage | 3, 4 |
| `src/main/solve/simple_solve3D_utils.f90` | the export of decision 6, if approved | 4 |
| `src/main/commanders/stream/simple_commanders_stream_opening.f90` | the commander and the source without `dir_target` | 2, 3, 4 |
| `src/main/ui/simple/simple_ui_stream.f90`, `src/main/exec/simple_exec_stream.f90`, the API module that exports the stream commanders | the descriptor at developer visibility, the route | 3 |
| `src/defs/simple_defs_stream_commanders.f90` | the three constants of decision 3, the program's defaults of existing keys | 3, 4 |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90` | the sub-suite's row and help | 1, 3 |
| the build's source lists, if they name files | the three new sources | 1, 3 |
| `AI_notes/policies/stream/README.md` and a page for the stage there | the stage as built | 5 |
| `docs/`, the page that lists the stream's programs, if there is one | one sentence for people | 5 |
| `AI_notes/notes/planned/stream_opening_stage.md`, `stream_opening_stage_report.md`, `stream_opening_runs.md` | Progress, the report, the runs' plan | 0 to 5 |
| `AI_notes/notes/planned/stream_opening.md`, `AI_notes/notes/README.md` | O1's state, the index | 5 |

## 10. What the review of 2027-01-01 changed

[The review](stream_opening_review.md) kept the design and asked for this plan's revision. The planning
session read it twice against this plan; its sections 1 to 4 and, in section 5, reference picking's wait
for references, optics' last write and preprocessing's end were checked in the source and hold.

- **Taken.** The order stated by the source, with admission apart from discovery (its section 1). m and p
  counted as eligible micrographs and as windows extraction keeps, the close that freezes, the
  reconciliation, the finished source as a fallback, the three outcomes of a segmentation (section 2). A
  Phase 0 on the pooled picker, the solve at 12 A with five stages, the last assignment timed apart
  (section 3). The exit test on what a stage leaves, the table's fields, the restart (section 4). Mechanics
  shared and decisions not, bounded extraction, the disk rule, the times (section 5). Its acceptance table.
- **Three claims of the first version were wrong**, and are corrected in section 2: that `solve3D` draws
  30000 particles an iteration for three states, so that a larger chunk gives it nothing (read from the
  automatic sampling, which is off; item 11); that the batch `pick`, `extract` and `solve3D` give the
  opening's volumes (item 13); and that the solve's first limit lies at the picking templates' low-pass
  (read from the ladder of a run with a 2D solution; item 10).
- **Where this plan chooses.** The review leaves open whether preprocessing gets the record of resolved
  sets: decision 4 leaves it as it is in this build. The stage waits on an idle source and takes the
  fallback on a finished one only. On the export the first revision proposed the narrower table; the
  second reading took the review's preference, for the reasons in decision 6.
- **Not checked by the planning session:** the manifest's record of a stage, the FSC plots, the master's
  ownership of processes and workers, and reference picking's count of sets without particles.

## Progress
