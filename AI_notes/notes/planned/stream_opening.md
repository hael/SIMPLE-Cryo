# The opening: from micrographs to picking references and picked particles, on data that is complete or still arriving

Status, 2027-01-01: proposed design, for the maintainer's rulings. It authorises no code: each build of
section 6 becomes a plan of its own, written after [the guide](../guides/how2write_agent_plans.md). Written
against `6cb808beb`; [reviewed](stream_opening_review.md) against `2beb6d391` the same day: the design is
kept, three of its statements about `solve3D` and batch picking were wrong and are corrected below, and
section 3.6 holds what the review adds for the later builds. Supersedes: none. It came out of the discussion of
[the headless benchmark](stream_headless_bench.md) (its decision 6) and stands beside
[the stream and the card](stream_card_order.md).

The [first build](stream_opening_stage_report.md) implements standalone opening up to the volumes.
See the [stage contract](../../policies/stream/opening_policy.md) and [multi-specimen study](stream_opening_runs.md).
Later builds remain proposals.

## 1. What was asked

The maintainer's words of 2027-01-01, spelling corrected. They are rulings 1 to 6 of section 4.

- The steps: "(1) preprocessing (motion, CTF, extraction) (2) segmentation based picking of a subset of
  micrographs (3) fast heavily downscaled 3-state solve3D on the particles extracted from the micrograph chunk
  (4) automated selection of volume(s) for picking (5) reference-based picking". "(4) as far as I am concerned
  is unsolved."
- For what: "a robust approach for 'getting started,' to get particles flowing"; "this is the foundation".
- Where it runs: "an initial analysis tool that I can run for a pre-collected data set and for a streaming data
  set".
- Beside what exists: "I am not looking to replace anything yet."
- When it works: "shouldn't we start analyzing micrographs as soon as they become available rather than waiting
  until the number we plan to analyze has arrived". "No growing 3D, the 3D starts as soon as a sufficient number
  of particles have arrived".
- The architecture: "it may require some attention to how we control the stream processes in terms of
  architectural design".

The tool is called the opening here. Steps 2 to 4 are its analysis; steps 1 and 5 are stages that exist.

## 2. What reading the code found

At `6cb808beb`. Each item was read in the source; none was run.

1. **Preprocessing is decoupled by its folder.** It publishes each set of five micrographs there by a rename.
   Optics assignment, the initial analysis and reference picking are given the folder as `dir_target` and
   read it. A marker in the folder says that nothing more comes: `STREAM_FINISHED` when preprocessing has
   stopped, `STREAM_IDLE` after 900 s without a movie. The later stages read it through `upstream_done`.
2. **The master already takes a folder that exists.** Given `dir_preprocess` it starts no preprocessing and
   marks the folder finished; given `pickrefs` it starts no initial analysis.
3. **Picking on arrival exists.** Preprocessing started by the master picks by segmentation inside its own
   jobs for the first 1000 movies. `segdiam_bin_picker` takes those picks where they exist and picks itself
   where they do not. It decides the diameter bins and the box once, on a batch, and later batches take both.
4. **Today's analysis waits for counts and goes through 2D.** The initial analysis decides the box on the
   first 100 accepted micrographs, picks up to 500, and runs `solve2D`, a class selection, a sieve, `solve2D`
   and a selection again, then three states of `solve3D_cavgs` on balanced class averages. No stream stage
   runs `solve3D` on particles.
5. **Its choice of a state is provisional.** `choose_state` vetoes a state that is not one object, holds
   under 10 % of the population or is 1.5 times coarser than the best, then orders by the number of distinct
   projection directions, population and state number. The three constants are marked provisional in the
   source, and when no state passes the same order is applied to all of them with a warning.
6. **`solve3D` has the keys the fast solve needs.** With `nstates` above 1 it refines independent states,
   stops at stage 5 and at 6 Å unless `nstages` and `lpstop` say otherwise, and crops the box to each stage's
   limit. On a project without a 2D solution it runs under `balance=none` and starts at the mask diameter
   over 12, within 8 to 15 Å. Its automatic sampling is off by default: with 10000 particles a state as the
   target it draws up to 0.9 of the active particles an iteration and rotates the least updated in.
7. **The references need little resolution.** Reference picking low-passes its templates to 0.15 of the
   largest diameter, within 15 to 30 Å (`template_lowpass`), and measures the mask diameter on the references.
   It clusters the stack it is given into ten medoids, which are its templates, and takes the one low-pass,
   box and mask diameter from the largest of them (`make_pickrefs` with `ncls=10`).
8. **Two programs already do parts of this, neither on both kinds of input.** `mini_stream` takes a list of
   micrographs, picks by segmentation and stops at 2D. `gen_pickrefs` is the initial analysis of item 4 on a
   preprocessing folder.
9. **The master's control is inside one commander.** The start of seven fixed stages, the loop, the GUI's
   heartbeat and commands, and the stop order are internal procedures of `exec_stream_p00_master`. The run
   ends on the GUI's terminate or a signal, never by itself.
10. **Two stages have no end of their own.** Reference picking ends only on the stop file; drained, with
    preprocessing idle or stopped, it writes its own `STREAM_IDLE`. Preprocessing ends on a stop or when
    `nmics` micrographs are imported; it sends a last partial set after 180 s and runs on. Nothing tells it
    that a folder of movies is complete.
11. **Optics assignment is a stage of its own and the analysis does not read it.** Its maps go from import
    index to group; reference picking, the sieve and the pool apply the newest map when one exists, and
    reference picking writes one group when none does. The master stops it first and waits up to a minute,
    so the others see its last map.
12. **A batch project is not such a folder.** `preprocess` leaves its micrographs in a project's micrograph
    segment, without sets and without a marker.

## 3. The design

### 3.1 One stage, run two ways

The analysis is one stage type beside the others in `src/main/stream/stages/`, with `new`, `iterate`,
`finished`, `finalize` and `kill`, and a commander that only normalises the command line and loops. It reads a
preprocessing folder and writes the picking references, with the box and the diameter, once and by a rename.

- **Fed.** The program is started on a folder. The marker of item 1 tells it whether the folder is complete or
  still growing, so a pre-collected data set is a folder that is finished from the start. This is the mode to
  develop the method in: it touches no control code.
- **Whole opening.** A controller starts preprocessing and optics assignment, hands the stage the folder, starts
  reference picking on the stage's references and ends when all is done (section 3.4). The stage is the same.

A project from the batch `preprocess` (item 12) is turned into such a folder by the program before the stage
starts: projects of its micrographs and the finished marker. The [opening policy](../../policies/stream/opening_policy.md) describes the source and the order of its rows.

### 3.2 The stage's steps

| Step | When | Does |
| --- | --- | --- |
| take in | every pass | imports the sets published since the last pass with their segmentation diameters: preprocessing's, or the stage's own where a micrograph has none |
| count | at every set, in the order of the sets' numbers | diameter bins and box from all diameters so far, and the candidates they accept whose window at that box lies inside the micrograph (`segdiam_bin_picker`); arithmetic on kept records, no image is read |
| close the chunk | once, by the rule below | bins and box are fixed on the chunk's own diameters and its box files written |
| extract | at the close, a job a set | extraction with that box, as the initial analysis runs it |
| solve | after extraction | `solve3D` with one to three states on those particles, limited to 12 Å (ruling 21), masked with the box's default diameter |
| write the states | when the solve ends | every state with its evidence; the first build ends here (ruling 17) |
| select | once there is a method (section 3.3) | the states to pick with |
| publish | once | reprojections of those states as one stack, renamed into place; then the stage is finished |

- The chunk of the maintainer's step 3 is the micrographs taken in until the solve starts. Particles that
  arrive later are not added and no second solve grows from the first (ruling 5).
- Between picking and the solve there is no `solve2D`, no class selection and no sieve (ruling 8). The three
  states have to absorb what segmentation picks on ice and carbon, the tool shows no class averages, and a
  selection by hand has nothing to select from.
- The solve is limited to 12 Å with `lpstop` and keeps its five stages (ruling 21). Its ladder is then
  short, from at most 15 Å, and under a mask of 144 Å its start is already finer than 12 Å (read, not
  run). At which stage the states separate is studied on the runs of O1r. This note's first proposal, a
  stop at the templates' low-pass of item 7, is withdrawn.
- When the chunk closes follows particle density (rulings 19 and 20). With m the eligible micrographs and p
  the candidates extraction will keep, of the sets taken in so far, it closes at the first set where p
  reaches 25000, or where m has reached 100 and p is at least 3000. A dense set therefore starts after a
  few tens of micrographs, a set of 30 to 250 picks a micrograph at 100 micrographs, and a sparser one when
  it has its 3000. p can fall when a set arrives, because the accepted bins are decided again, so the rule
  is applied set by set and the stage's forecast of the micrographs still needed is provisional. A finished
  folder in which no prefix met the rule is taken whole when p is positive.
- On 2027-01-02 the maintainer revised the counts. Use the smaller of three and the number
  of full thousands, with a minimum of one state. If a final state has fewer than 1000
  particles, retry with one fewer state on the same chunk until all states meet the
  threshold or there is just one. Keep each attempt. Below 144 Å set `lpstart=12`.
- The order of the sets is stated by the source, not found by the reader: a preprocessing folder has gaps
  in its numbers that never fill, and nothing says so. A source that records which numbers are resolved
  gives the same chunk however its sets arrive; the first build has two such sources and leaves
  preprocessing as it is ([its plan](stream_opening_stage.md), decision 4).
- No count of micrographs carries the box decision any more. The decision is arithmetic on pooled diameters
  (their median and spread, five fixed bins), and preprocessing hands the diameters over with each of its
  first 1000 micrographs, so the stage evaluates it at every set and fixes it at the close, on the chunk's
  own diameters. The cost is that extraction waits for the close; its seconds are reported.
- The three numbers are constants and start values; no key is added, as the stream has none for its counts.
  25000 is a guess about density and waiting, not a bound of the solver: of 25000 active particles
  `solve3D` draws 22500 an iteration for three states, of 40000 it draws 30000, and a larger chunk adds
  coverage (item 6; an earlier version of this note said the opposite, from the automatic sampling, which
  is off). 100 is the count at which the stream decides its box today; 3000 is the live floor. They
  are studied on a number of data sets before they are fixed (proposal 12).
- Every job takes its layout from its program's planner (`nparts=0`); the stage types in none. No step needs
  the card; a step that has a port takes it through its program's own key.
- Restart follows the initial analysis: published references are final, and a stage without them starts
  again.

### 3.3 The selection of volumes

There is no method for it yet (rulings 1 and 15), and this note supplies none. Today's rule of item 5 does
not carry over to a solve on particles:

- its first ordering key counts the projection directions of the class averages a state holds, and here
  there are no class averages;
- its resolution veto compares the states' FSC resolutions, and a solve limited to 12 Å can bring every
  state to the same limit (expected, not measured);
- what is left is one object and a tenth of the population, with constants the source marks provisional.

Finding the method is part of this work (ruling 17). The first build ends at the state volumes: the stage
stops after the solve and writes every state with its evidence (the volume, its FSC, its population, the
spread of its particles' projection directions). It is run on a number of data sets, and the selection is
worked out from those volumes. Reprojection and publication are built once there is a selection; every state
it passes then goes into the one stack (ruling 14). Reference picking shares its ten templates and its one box
between the volumes (item 7); whether ten templates carry two volumes is not known.

The batch `pick` with the segmentation picker does not give the same volumes: it writes each micrograph's
candidates without the pooled bins and box, and the pooled picker has one caller, the initial analysis.
Three leads for the selection, none tested:

- the segmentation measured the particle's diameter before the solve, so a state whose object has another
  size is suspect; this is the one piece of evidence that does not come from the solve;
- a state that two solves on disjoint halves of the chunk both produce is more likely a particle than one
  that only one produces;
- picking with a candidate's reprojections on held-out micrographs and scoring the picks against the
  segmentation's is a test of the references themselves.

What the stage does when no state passes is decided with the method.

### 3.4 Control: a runner, a GUI link and an end rule

The master does three things in one loop (item 9): it runs stages, it talks to the GUI, and it has no rule for
when a run is over. The design separates them.

- **A stage runner**, a type in `src/main/stream/master/`: start these stages with these command lines, watch
  them, stop them in the master's order (optics assignment first, the large ones one by one), restart one. It
  is the master's code moved, not rewritten, and the master keeps its behaviour by using it.
- **The GUI link**: the heartbeat, the commands and the metadata store. A run without a GUI has none.
- **An end rule** given to the runner. "Until stopped" is today's stream. "Until drained" ends the run when
  the source is finished and every stage after it is drained: preprocessing has written `STREAM_FINISHED`,
  the analysis has published or given up, and reference picking is idle. Then the runner stops the stages in
  its order.

The whole opening is the runner with four stages (preprocessing, optics assignment, the analysis, reference
picking), no GUI link and "until drained". On a stream it ends when preprocessing is stopped or reaches
`nmics`; on a pre-collected folder it ends by itself once preprocessing knows the folder is complete, which
needs the one change to a stage this design asks for: a key that says so, with which preprocessing sends the
last partial set at once and finishes when every movie is in a finished set (item 10).

The same runner is what [the headless benchmark](stream_headless_bench.md) lacked: its driver stops the
master from outside (its decision 3). Its feeder and its test that every movie is counted once are the test
rig of the opening's streaming side.

### 3.5 What is shared with today's initial analysis

The taking in, the picking, the extraction jobs, the watch of the folder's marker, the reprojection and the
publication are bound procedures of the initial analysis' stage type today. The new stage needs the same
steps, and a second copy is a defect. They move into one component type in `src/main/stream/shared/` that
holds their state and that both stages hold (ruling 9). The initial analysis' work does not change: its
tests stay, and its references on a fixture are identical before and after. This and the runner of section
3.4 are the two places where existing stream code moves.

### 3.6 What the review adds for the later builds

From [the review](stream_opening_review.md), sections 5 and 6, to be read again when each build is planned.
Checked in the source by this note's author: reference picking's wait for references, optics' last write
and preprocessing's end. The rest was not.

- **O1r, the study.** Compare the schedules as run, repeated seeds and disjoint subsets of the micrographs;
  match states by structure, not by number; keep micrographs unseen, and trusted picks or maps where a set
  has them. Agreement with the segmentation alone rewards the same contamination. A stage's map from a
  solve of five stages is not the result of a shorter solve, which spreads its ladder anew: a shorter
  schedule is run as such. The 3D policy's ruling of 2026-10-21 stands: no stage of a run of several states
  is cut short by a resolution rule.
- **O2, the references.** Judge them by the useful particles they recover on held-out micrographs. When two
  states pass, trace which state gave each of the ten templates: one stack does not keep both by itself.
- **O3, drain is not stop.** A finite input is done when its last partial set is sent, every item is
  accounted for and the jobs have drained. On insufficient input or no selected state reference picking is
  not started, or is stopped as skipped: it waits for references before it goes idle, so the end rule of
  section 3.4 would wait for ever. The last optics map must cover the import indices before the last write.
  A cancel and a failed job are kept apart from a result that is insufficient. The solve's cores are
  budgeted beside preprocessing, optics and resident workers, and the run measures the time to the first
  usable picked particles and preprocessing's backlog while the stages overlap.

## 4. Decisions and rulings

Ruled by the maintainer on 2027-01-01, in the words of section 1:

1. The opening is the five steps; step 4 is unsolved.
2. It runs on a pre-collected data set and on a streaming one.
3. It replaces nothing yet: the master and its seven stages stay as they are.
4. It works on micrographs as they become available, not on a planned number.
5. No growing 3D: one solve, started once a sufficient number of particles have arrived.
6. It is built now, with the steps that have no port on the CPU, on the test data sets that exist.

Proposed by this note's author on 2027-01-01; not ruled unless it says so:

7. Both modes from one stage (section 3.1). He asked how feasible both are; items 1, 2 and 10 are the answer.
8. No 2D, class selection or sieve between the segmentation picks and the solve. Ruled 2027-01-01, to the
   question whether the 3D runs straight on the segmentation's picks with no 2D in between: "Straight to 3D".
9. The steps shared with the initial analysis move into one component; its references stay identical. Ruled
   2027-01-01, against a copy of those steps in the new stage: "Move them".
10. Control as a runner, a GUI link and an end rule; "until drained" as the rule of a run without a GUI.
11. A key that tells preprocessing its movie folder is complete.
12. The numbers section 3.2 leaves open are measured on a number of data sets before they are fixed.
13. The selection's method gets its own note and host study; the stage starts with today's rule. The second
    half was withdrawn on 2027-01-01 after ruling 15.
14. (2027-01-01, maintainer) When two states pass the selection, both go into the one stack of picking
    references: "Both".
15. (2027-01-01, maintainer) Asked what the stage does when no state passes: "I am not convinced we have the
    method for selection in place atm. I don't think the references selection problem is solved yet".
16. (2027-01-01, author, not ruled) Until the study gives a method, the stage stops after the solve, writes
    every state with its evidence and makes references from the states named on its command line. Overtaken
    the same day by ruling 17: the first build ends at the state volumes and makes no references.
17. (2027-01-01, maintainer) Asked whether the states are named by hand until a method exists: "I think part
    of doing this is to address that problem, take the dev up to the point where we have state volumes for a
    bunch of data sets and then see if we can figure it out". The selection is therefore worked out inside
    this work, after the first build's runs; the separate note of proposal 13 is not needed before them.
18. (2027-01-01, maintainer) On where those runs are made: "We do not have sufficient data on the dell for
    this. We might have enough for an initial development but I need to organize up the data better on a
    machine at work". The stage is therefore developed on the Mac on what is there, and its runs on a number
    of data sets are made on a machine at work once he has organised the data. No session reaches that
    machine: he launches there from a pushed plan that stands on its own.
19. (2027-01-01, maintainer) On when the solve starts, after the author had proposed two keys ("Not sure why
    we need these two parameters") and then the solve's own sample of 30000 picks ("Another rule"): "There
    is no instance where it would make sense to start with less than 5000 particles and there is no instance
    we want to start any later than after 200 movies. The problem here is particle density. A sparse ribosome
    data set might not get started until 200 movies have been processed and data sets of small densely packed
    molecules should start as soon as 50k particles have been collected. This is a lot about timing, we want
    a process that is fast that provides an initial result as soon as the data is available." (spelling
    corrected). Read by the author, not ruled: where the two bounds meet, the 5000 holds, so a set with
    fewer picks at 200 micrographs goes on until it has them. The numbers 200 and 50000 are replaced by
    ruling 20.
20. (2027-01-01, maintainer) On those numbers: "I am not even sure my 200 is the right number... it was just
    an example. It would probably be better to start as soon as we have 25k particles and cap it at 100
    micrographs unless we have less than 5000 particles at that stage, then re-estimate how many additional
    micrographs we would need to reach 5000 and then start or something like that. You are the
    super-intelligence, figure it out". The rule of section 3.2 is the author's working-out of it: his three
    numbers, the box decided at the close so that no earlier count holds a dense set back, and the estimate
    as what the stage reports while a sparse set is short of 5000.
21. (2027-01-01, maintainer, as [the review](stream_opening_review.md) records it; his words are not in
    this note) The 3D step is limited to 12 Å with `lpstop`. The review reads it with the five stages kept,
    and with elapsed time reported and no gate on speed.

## 5. For the maintainer

In the order in which an answer is needed:

1. The data sets of the runs are his to organise on the machine at work (ruling 18). The plan of those runs
   needs from him, per set: its folder, the microscope's parameters, and whether the answer is known (a
   finished map, or picks that are trusted).
2. Which of the dell's data serves the development. Seen there on 2027-01-01, read only: 2072 micrographs of
   SAGA in `/data/SAGA-polii/intg` with the microscope's parameters in a README; the picking runs' fixtures of
   about 20 micrographs each (bgal, cistem_tut, RYPER, SAGA, SLC); the 24 tutorial movies of the headless
   benchmark. Twenty micrographs are few for a solve on three states.
3. The program's name.

## 6. Order of building

O1 and O1r have separate plans. The later builds are proposals.

| | Build | Needs | Touches |
| --- | --- | --- | --- |
| O1 | [The analysis stage](stream_opening_stage.md), fed mode, up to the state volumes, developed on the Mac | [local report](stream_opening_stage_report.md), narrower evidence table with unchanged solve3D | the new stage and program, the shared component, the picker's three steps, the record of resolved sets, the initial analysis (moved code only) |
| O1r | [Runs on several data sets](stream_opening_runs.md) | O1; the data organised on the machine at work (answer 1); a pushed plan that stands on its own, launched by the maintainer | no code |
| O2 | The selection, worked out from O1r's volumes; then selection, reprojection and publication in the stage | O1r | the stage |
| O3 | The runner and the whole opening | proposals 10, 11; O1 | the master's commander (moved code only), preprocessing's end, a new program |

O2 follows O1r (ruling 17). O3's runner, its end rule and preprocessing's end need nothing of O2 and can be
built beside it; its last stage, reference picking, joins when O2 gives references. O1 uses the local Mac under the revised decision of 2027-01-02. O1r is planned for the machine at work.

## 7. Not in this design

- A change of what the master starts: the opening becomes a fourth route to the references in
  `AI_notes/policies/stream/reference_generation_policy.md` only if the master is later given it.
- The GUI's view of the opening.
- Sieving, the pool and the stream's 3D: "once that is up and running".
- A port of any step to the card; [the stream and the card](stream_card_order.md) holds that order.
- A lower count of movies that preprocessing picks by segmentation (1000 today).

## 8. What this asks of other pages

Two pages are held by another session on 2027-01-01 and are not edited here.

- `AI_notes/notes/README.md`, the table "Features and investigations: open work by topic": a row for this
  note after the headless benchmark's.
- [The stream and the card](stream_card_order.md), row S1: the benchmark's driver and feeder are also the
  opening's test rig, and the runner of section 3.4 is what ends a run without a GUI.
