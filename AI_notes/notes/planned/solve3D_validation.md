# solve3D validation: a standing plan for an agent

Status, 2026-12-26: written at `f9984f42b`; the maintainer approved the copy and the qualification the same day.

A plan that is run again whenever `solve3D` has to be validated on real data. An agent runs it: it starts the
runs, reads each result, decides what to run next, finds and fixes defects, stops when the question is answered
and reports. There is no workflow program and none is to be written; small launch scripts in the run folder are
tools, not part of SIMPLE. One execution of the plan is a *campaign*.

Before a campaign, section 1 is filled in. The standing body (sections 2 to 10) changes only by a ruling of the
maintainer. Each campaign ends in a report beside this file (`solve3D_validation_report.md`; git keeps the
earlier ones) and one line in section 11.

## 1. This campaign

| item | value |
| --- | --- |
| Question | is `solve3D` robust on the dell, on both routes, at the head (`head1`, after the stopped baseline `base3`) |
| Kind (section 5) | routes, one seed: the maintainer ruled on 2026-12-28 that the dell is a test of robustness on a small and different machine, not a benchmark, and wants no long repeats there |
| Code | the head of `master` at the start (`fafbaf592`); the commit is recorded, not pinned |
| Machine | dell |
| Arms | `cpu`: `mlx=no`, defaults; `gpu`: `mlx=yes`; `cpu_nu` and `gpu_nu`: the same with `automsk=nu envfsc=yes` |
| Sets and seeds | the seven sets of section 2, seed 1 |
| Budget | 10 h of wall time (priced from `base3`) |

## 2. The sets

Seven packages written by `ptcl_consensus package_dir=`, on the drive BENCH under `auto_valid/` (162 GB). Each
holds the particles, a project with the 2D information and no 3D poses, `consensus_reference.txt`, the maps of
the consensus poses in `ground_truth/`, and a `README.txt` with its three commands.

| set | particles | box, Å per pixel | `pgrp` | `mskdiam` | poses in the reference | FSC 0.143 of `ground_truth` | seeds |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `streptav_valid` | 5,990 | 128, 1.072 | d2 | 80 | 5,395 (90 %) | 2.69 Å | 10 |
| `bgal_valid` | 4,747 | 256, 1.275 | d2 | 180 | 4,707 (99 %) | 3.47 Å | 10 |
| `PfCRT_valid` | 16,787 | 300, 1.035 | c1 | 160 | 9,058 (54 %) | 3.74 Å | 10 |
| `embb_valid` | 47,116 | 256, 1.000 | c1 | 150 | 37,131 (79 %) | 3.51 Å | 5 |
| `exp_gate_valid` | 97,943 | 288, 0.822 | c1 | 155 | 85,232 (87 %) | 3.48 Å | 5 |
| `msp1_valid` | 126,584 | 288, 1.073 | c1 | 160 | 97,106 (77 %) | 3.25 Å | 3 |
| `ApoF_valid` | 200,004 | 308, 0.693 | o | 160 | 196,360 (98 %) | 2.09 Å | 3 |

- The project of `msp1_valid` is `msp1.simple` and its old root is `/simple_dataset_package/msp1`; the other six
  carry the name of their folder.
- The maintainer's own runs of `PfCRT_valid` used `automsk=nu envfsc=yes`, which its README leaves out. Both act from
  stage 7. A run of this set with the defaults is not judged by a limit that comes from runs with them.
- The PfCRT reference comes from 20 runs, the others from 10.
- The reference is a consensus of SIMPLE's own runs on the same images: agreement with it shows that a run found
  the usual solution, not that the solution is true.
- `ground_truth` was reconstructed from the reference's poses only, without regularization. Its resolution is a
  landmark. A run is compared with other runs, never with that number.
- PfCRT is the hard set: the reference's own runs agree on about half of its particles.

## 3. Standing decisions

Of the maintainer, 2026-12-26:

1. The suites go onto the dell, and the agent carries out the validation there.
2. The agent interacts, decides, fixes bugs, decides when to stop and reports back. The validation is not
   implemented as a workflow in code.
3. The plan is re-usable, in the manner of the [nightly triage](nightly_suite_triage.md).
4. When the development is done, the same suites compare the CPU and the GPU code on the M5 for a publication.

Earlier rulings that apply: `mlx=no` is the quality reference for GPU work and the corrected FSC is the
resolution that is quoted; neither SIMPLE nor mlx-fortran is pinned, so numbers are compared within one block of
runs; `balance` keeps its default; a wrong threshold of the agent's own is corrected, rerun and reported.

Answers of the maintainer, 2026-12-26, to the questions of the first draft:

- **A1.** The references are a consensus over ten CPU runs, inspected and judged to be of high quality. (The file
  of PfCRT records 20 projects.)
- **A2.** The agent measures its own spread; the projects behind the references are not used for it.
- **A3.** A campaign may judge poses, as agreement with a consensus solution. Section 6.6 of the
  [test policy](../../policies/test_environment_policy.md) says so.

Defaults taken without a question (veto by editing):

5. The suites go to `/data/auto_valid` on the dell and are read only. `/data` had 610 GB free on 2026-12-26, so
   no older folder has to go. `/data/bgal` and `/data/10335-streptav` are read by the tools of the run
   `part_exchange`, and no second copy of the FlhB stack was found on the dell or dell2.
6. The command of a run is its README's `solve3D` line plus the seed, the layout and the route:

   ```text
   SIMPLE_SEED=<seed> simple_exec prg=solve3D pgrp=<..> mskdiam=<..> nparts=0 mlx=<no|yes>
   ```

   Everything else is the program's default (three starts, 10,000 particles an iteration). Another option is an
   arm of its own.
7. Both routes run from one build with the GPU code in it, so that the compiler and the flags are the same.
8. The seeds of section 2, the limits of section 4 and the budget.

## 4. What is measured, and what a failed run is

Every run adds one row to `results.tsv`:

| measure | source | role |
| --- | --- | --- |
| completed | exit status, `SIMPLE_SOLVE3D NORMAL STOP` | gate |
| **agreement**: share of the reference's poses within 10° | `within_10_deg_fraction` of state 0 in `consensus_agreement.csv` | gate, first measure |
| **resolution**: corrected FSC 0.143, with its shell | the log's last `FINAL FSC CHECK` | gate, second measure |
| median angle to the reference | `median_deg`, same file | reported |
| cFAR of the final | the log's last `cFAR` | reported |
| wall time, iterations, peak memory, load | `/usr/bin/time`, the log, `uptime` | reported; judged only in a timing block |
| stage table | per stage: iterations, overlap, resolution, `STAGE PLATEAU EXIT` | for the diagnosis |

The report scores rotations and not shifts. A run with right angles and wrong shifts shows in the resolution
only, which is why both are gates.

**A run fails** when one of these holds:

1. it does not complete;
2. the report cannot register it (`Unresolved candidate registration`, `Halves disagree on relative hand`). This
   is a result, not a fault of the tool. A refusal of the *file* (another image digest, box or count) is a
   fault of the set-up;
3. its agreement is below the set's floor;
4. its resolution is coarser than the set's ceiling.

**Floor and ceiling** come from the last baseline campaign and are written in section 11 before another run of
that set is judged. The floor is the median agreement less the larger of `3s` and 0.05. The ceiling is the median
resolution plus the larger of `3s` and one Fourier shell. `s` is 1.4826 times the median absolute deviation.
The rule is guessed, its inputs are measured. The agent looks at the sorted values first: where they form two
groups, the limit goes between the groups, and the report says so. The limits tell a wrong solution from the
usual one. They do not measure small losses; arms do that (section 5).

Chance does not reach a floor: a random pose lies within 10° of its reference in 0.03 % of cases for c1, 0.1 %
for d2 and 0.7 % for o.

## 5. Kinds of campaign

| kind | arms | answers |
| --- | --- | --- |
| baseline | one build, `mlx=no` | the spread of each set, and the limits of section 4 |
| health | the head, one route | how often does `solve3D` fail today |
| comparison | two builds, or two command lines, in one block | did a change make it worse or better |
| routes | one build, `mlx=no` and `mlx=yes` | is the GPU code as good as the CPU code |
| publication | routes, on the M5, frozen (section 9) | the figures of the paper |

**What the seeds can show.** With a true failure rate of 1 in 10, at least one failure appears in 3 seeds with
27 % probability, in 5 with 41 %, in 10 with 65 % and in 30 with 96 %. "No failure in ten" is therefore not
"it does not fail". The report states the seeds beside every rate.

**The verdict between two arms**, per set, on seeds paired by number:

- *Failures.* `b` seeds fail only in the new arm, `c` only in the old. Worse: one-sided exact sign test at
  p ≤ 0.05 (5 against 0, 7 against 1).
- *Values.* Agreement and resolution of the runs that did not fail. Worse: the median of the paired differences
  is beyond one `s`, and the sign test holds. Five seeds suffice only if all five are worse.
- Anything short of that is a *lead*. A lead is followed with more seeds, up to 30 on the three small sets, or
  reported as a lead. Three seeds never give more than a lead.
- The planned number of runs is made before the verdict. Runs are not added until a test passes.
- A set that improves while another gets worse is reported as both. There is no average over the sets.

## 6. How a campaign goes

The order may change where the agent has a reason, which it writes in the journal.

**1. Set up.** Check the suites against `MD5SUMS` (made once from BENCH when they are copied). Export the head,
build Release with tests, pass the fast gate. Make the run's projects with each README's `update_project`. Record
commit, compiler, machine and GPU.

**2. Qualify**, on `streptav_valid` and `bgal_valid`, one seed:

- the three commands work end to end, and every column of `results.tsv` is filled from the real files;
- the same seed again, to learn whether a run repeats at this thread count. After a search for the symmetry axis
  it is not expected to;
- a control that has to fail: `PfCRT_valid` with `nstages=3`, the shortest c1 run that still writes final maps.
  It is not the first three stages of a normal run: the program spreads its resolution limits over three stages.
  If it passes the limits of section 4 once they are set, the limits are wrong;
- one seed of each larger set, for the wall time and the peak memory. The budget is priced again, and the seeds
  of the large sets are cut first.

**3. Run**, small sets first, one run at a time on the whole machine. Arms alternate seed by seed, so that load
and time of day fall on both alike. The agent reads every result when it arrives. When 3 of the first 5 seeds of
a set fail, the rest of that set waits and the diagnosis starts.

**4. Diagnose** every failed run, and every regression or lead (section 7).

**5. Close.** Verdicts, report, patch, the line of section 11.

Earlier times on the dell, as orientation: FlhB with 162,000 particles took 33 to 37 minutes on the CPU with three
parts of eight threads (three seeds, 2026-12-17); beta-galactosidase took about 5.5 minutes on its GPU
(2026-12-25). One CPU arm is 46 runs, so about a day (guessed).

## 7. Diagnosis and repair

Cheap and decisive first:

1. **The set-up.** Disk, memory, load, the right binaries (`SIMPLE_PATH`), the right project.
2. **The log.** In which stage does the failed run leave the good ones? Compare the stage table with a good
   seed's; read `stage1_starts.txt` for the agreement of the starts; look at the reprojections and orientation
   distributions of each stage.
3. **The same seed again.** A failure that does not repeat is a rate, not a case.
4. **The other route at the same seed.** Only on the GPU: the device code or its layout. On both: the method.
5. **An older commit**, from a `git archive` export, when a set used to pass.
6. **The code**, once there is a stage and a suspect.

Poses before the symmetry axis is found (stages 1 to 4 of the d2 and o sets) cannot be scored against the
reference. Questions about early stages go to the c1 sets, PfCRT and embb first.

**What is repaired.** A *defect*: code that does not do what its contract says, shown by a log line, a
failing check or a reading that others can follow. It is fixed in the campaign's own source tree, with a check
that fails without the fix, the static gate, the unit suites of the area and the fast gate. Then the set that
showed it runs again, on the seeds that failed and on as many fresh ones, together with one other set as a control.

**What is not repaired but proposed.** Any change of the method, a default or a constant that would raise a
score. These seven sets are for validation. Tuning on them would use them up, and an improvement on them would
prove nothing. The proposal goes into the report with its evidence.

## 8. Who decides

| the agent decides and reports | the maintainer decides |
| --- | --- |
| order, seeds, reruns, more seeds for a lead | a change of method, default or constant |
| which failure to follow, and when to give one up | a limit moved to make a run pass |
| repairs of defects, in the campaign's tree | what goes into `master` |
| limits from a baseline, by the rule of section 4 | a new reference or a new set |
| dropping seeds or a set to stay in the budget | deleting data the campaign did not make |
| ending early because the question is answered | whether a map is good, where the numbers do not say |

**Stop and ask** when a suite does not match its checksum; when a result can only be explained by a wrong
reference; when a repair needs a change outside SIMPLE; when a disk falls under 50 GB free.

**Stop and report** when the question of section 1 is answered, when the budget is used, or when a defect makes
the remaining runs meaningless and its repair is not evident.

**Not a stop:** a failed run, a missed limit, a wrong guess of this plan. They are diagnosed, corrected or
recorded, and the campaign goes on.

The agent reports to the maintainer after the qualification, when a failure has been explained or given up, and
at the end. In between it does not ask for permission to continue.

**How it runs.** A session on the Mac drives the dell over `ssh`. Runs are detached there and outlive the
session. Everything needed to continue is on the dell, in `~/agent_runs/solve3D_validation/`:

- `journal.md`: what was decided and why, with times from `date`; the next step is always its last line;
- `queue.txt` and `results.tsv`: what is to run and what has run;
- `src/`, `build/`: the campaign's source and build; `inputs/`: the relocated projects;
- `runs/<campaign>/<set>/<arm>_s<seed>/`: command, log, times, project, report.

A new session reads this plan and the journal and goes on. Kept: logs, reports, `results.tsv`, `BENCH/`, the
stage images, and the final maps and projects of seed 1 and of every failed run. The rest is deleted once its
numbers are in. The maintainer's checkout `~/src/SIMPLE` on the dell is never touched, and his work on that
machine has priority; the load is recorded with every time. Repairs come back as a patch, handed over unstaged.

## 9. The publication campaign on the M5

It starts when the maintainer calls the development finished, and it differs from the others:

- **Frozen.** One commit of SIMPLE and one of mlx-fortran, recorded in the paper. A defect found on the way
  ends the campaign. It is fixed, and *all* runs are made again.
- **Written down first.** Command, seeds, measures and tests are fixed in section 1 before the first run, and the
  seeds are ones no earlier campaign used. Failed runs are reported, not replaced.
- **A reference that favours neither route.** Ten seeds per route on a set are split into two halves of five.
  `ptcl_consensus` makes one reference from each half, four in all. Each run is scored against the other half of
  its own route and against both halves of the other. If agreement *between* the routes is as high as agreement
  *within* a route, the routes find the same poses. The packages' own references are quoted beside it.
- **Time is measured by itself.** An idle machine, plugged in, the particles on the internal disk, one warm-up
  run not counted, arms alternating. Quoted: wall time per run and per iteration, since the number of iterations
  differs between runs; the median and the range over the seeds; the CPU arm on all cores at its best layout.
- **The dell's GPU is a check**, not a second benchmark. It has 16 GB, and whether the larger boxes fit is not
  known.

Whether the large sets get ten seeds is decided from the times of the earlier campaigns.

## 10. Files a campaign may change

| file | why |
| --- | --- |
| `AI_notes/notes/planned/solve3D_validation.md` | sections 1 and 11 |
| `AI_notes/notes/planned/solve3D_validation_report.md` | the report |
| `AI_notes/notes/data/solve3D_validation_results.tsv` | one row per run, all campaigns |
| `src/`, with the testers beside the code | repairs of defects; each file is named in the report |

The report: the answer first; one table per set with the seeds, the failures, the median and range of each
measure and the verdict; every failure with its cause or what was ruled out; the repairs with their checks;
proposals; decisions the agent took; what was not run; the commit message for the patch.

## 11. Campaigns and limits

Limits in force (from the last baseline campaign): none yet. No baseline has been completed: `base3` was stopped
at two seeds a set, and one seed gives no spread.

| campaign | commit, machine | question | answer | report |
| --- | --- | --- | --- | --- |
| `base3`, 2026-12-27 | `bcd70d72b`, dell | the spread of each set on the CPU | stopped by the maintainer at 37 of 120 runs, all completed and registered; `streptav_valid` on the CPU is two to three shells coarser than on `59461bd98` (a lead) | `solve3D_validation_report.md` |
| `head1`, 2026-12-28 | `fafbaf592`, dell | is `solve3D` robust on both routes | 28 of 28 runs completed and registered, seven sets, four arms, one seed; the routes agree except on `streptav_valid` and on `PfCRT_valid` with the defaults | `solve3D_validation_report.md` |
