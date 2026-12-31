# Nightly suite triage: a standing plan for an autonomous run

Status, 2026-12-29: standing plan, revised for its third run, whose target is
the entries that fail in CI and on a Linux machine with a GPU (section 1).
Written 2026-11-01 (base `eefc7e1a1`); the earlier runs are in "Previous runs".

A plan that is run again whenever the nightly suite needs attention. It runs the
suite and reports the status of every entry, looks for regressions in entries
that still pass, repairs what has an evident repair, speeds up what has an
evident speed-up, fuses entries that repeat each other's work, brings the
nightly test code to the style guides, describes with a proposal every failure
it cannot repair, and proposes tests for the code that changes most and is
tested least. A gate that fails on a difference that does not bear on what its
test claims is repaired as a defect of the test (decision 23).

The plan stays in `planned/`. Before a run, the launcher fills section 1; the
standing body (sections 2 to 10) changes only by a ruling. The run writes its
report beside the plan (`nightly_suite_triage_report.md`; git keeps the earlier
ones) and its Progress at the end; when it starts, it moves the previous run's
Progress into one line of "Previous runs". For `arun`: `PLAN=` this file
(`PLAN_DONE` unset: the plan stays in `planned/`), `ALLOW_TABLE="## 10. File
table"`, `PHASES=` the phases of section 1. A run may also be an interactive
session ([plan guide](../../guides/how2write_agent_plans.md), section 9), as
the first and the third are: section 1 says which, and the session keeps the
journal `arun` would keep.

## 1. This run

| item | value |
| --- | --- |
| Kind | an interactive session: an agent session on the maintainer's Mac drives the machines over ssh, keeps a journal in each run root and writes Progress here. No `arun`. Repairs are made in a copy of the export on the machine that shows the failure and come back as one patch against the base, which the maintainer applies |
| Base | the head of `origin/master` at launch, the same commit on every machine (`5e0e8d6dd`, 2026-12-29, when this was written; Progress records the commit launched). Each machine gets it as a `git archive` export in its run root, and the history is read in the Mac's checkout (decision 15) |
| Reference | none (decision 20). The gates of five entries changed on 2026-12-29 (Known 2), so an older commit is judged by other gates. The last green CI night is `46a14bde6` (2026-12-15); its reports have expired |
| Machines | the dell: Oracle Linux 8.10, 24 cores, 62 GiB, an NVIDIA RTX PRO 2000 (16 GB, CUDA 13.5), so MLX runs on a card there, which no CI runner has. A Mac laptop of the maintainer's, for the macOS failures: `macbook-triage` (ssh host `macbook` from the Mac), Apple M2, 8 cores (4 and 4), 8 GB, macOS 27.3.1, which is near the CI macOS runner's 7 GB |
| Run roots | `~/agent_runs/nightly_triage` on the dell (on `/data2`, 678 GB free on 2026-12-29); `~/agent_runs/nightly_triage` on the laptop (184 GB free on 2026-12-30). The scratch is each root's `scratch/` |
| Phases | 0 2 7 (1 left out: no reference; 3, 4 and 6 left out; 5 only if Phase 2 finds a cause in the workflow) |
| Target | the entries that fail: on macOS in CI since 2026-12-16 (Known 1), and on Linux with a card, where the `library` and `highlevel` labels have not been run on this code. It is also the first run of the pose gates of 2026-12-29 away from the machines they were profiled on, and the first run under decision 23: the gates that fail on differences without bearing on their claims (Known 1, 3 and 7) |
| Owners' tests | the test files of Known 2 are Ruben's while he changes them (decision 22) |
| Real data | none (decision 19) |

Known at writing (2026-12-29, against CI and the tree at `5e0e8d6dd`; Phase 0
checks each again):

1. CI, read with `gh` on the dell. The last night every job passed is 12-15, at
   `46a14bde6`. Every night from 12-16 to 12-29 is red in `library
   (macos-latest)`; 12-23 also in `rest (macos-latest)`. On 12-28 the three
   Ubuntu groups failed in the build step's fast gate (`unit_parallel`, "qsys
   resident: it waits its time for lanes that do not", 1 of 111 checks); the
   waits were repaired the same day (`54f2ea026`, `c5d0e4480`) and Ubuntu passed
   on 12-29. On 12-29 (`ee2cdf922`) the macOS `library` job fails two entries:
   `lib_polar_matching`, 2 of 351 checks of "matching device matrix" ("the GPU
   matching device takes the pass expected=0 actual=1", and "fit: its rotation,
   loss and shift are the reference's within their bounds; 172. px mask, box 368
   crop 352, a large ring"); and `mlx`, ended by its 300 s deadline at 302 s.
   Only that night's log was read: whether the nights from 12-16 failed the same
   checks is Phase 0's.
2. The pose gates. `58f97eedf`, `7258c9b01`, `e99f2f46b` and `5e0e8d6dd`
   (2026-12-29) judge `simulated_workflow_6vxx`, `solve3D_addon`,
   `multistate_assignment`, `flex_pca_blobs`, the Cartesian 1JYX suite of
   `lib_cart_align3D` and the routes of the unregistered `multistate_workflows`
   by the particles' poses registered against the planted ones. Maps are no
   longer docked or gated on their FSC against the truth, and 6vxx picks with
   the program's `moldiam_max`. The limits come from profiles on
   a Mac (6vxx, 10 seeds) and on csb (the others, 40 seed offsets,
   each worst value at about 70 % of its limit). None is profiled on the dell
   or on a card. The files: `simple_commanders_test_highlevel_addon.f90`,
   `_flex.f90`, `_msworkflows.f90` and `_workflow.f90`,
   `simple_test_truth_metrics.f90` and its tester, and
   `simple_strategy3D_cont_1jyx_tester.f90`. The first CI night on them is
   2026-12-30.
3. On the dell at `fafbaf592` (2026-12-28; the Release and Debug builds of the
   solve3D validation) the static gate, the fast gate (15/15) and seven area
   suites pass. `simple_exec test=gpu_route mlx=yes` fails one check of 3 574
   on CUDA in both builds: "volume: the kernels', gate biases' and readout
   map's gradients are the host's" (the students' network). The `library` and
   `highlevel` labels were not run.
4. CI keeps the test reports 14 days: those of 12-16 expire on 12-30, and one
   night's more each day. Phase 0 downloads the oldest first.
5. `gh` is logged in on the dell and not on the Mac. The repository is
   `hael/SIMPLE-Cryo`; `hael/SIMPLE` still answers for it.
6. The dell's own checkout (`~/src/SIMPLE`, at `eef3c5a92` on 2026-12-29) is
   the maintainer's and is not used or changed.
7. Candidates for decision 23, from reading only. A map is still compared with
   a truth (`compare_to_truth`, `dock_both_hands`,
   `validate_reconstructed_volume`) in
   `simple_commanders_test_highlevel_cont.f90` (`cont_refine3D_1jxy`),
   `_flex.f90` (`flex_pca_blobs`), `_msworkflows.f90` (not registered),
   `simple_commanders_test_single.f90` (the `single_workflow` entries: one
   docking, then the poses), `simple_flex_pca_application_tester.f90`,
   `simple_rec3D_service_tester.f90` and the stream chain tester (decision 11).
   Which of these calls feed a gate and which a reported value, and how far
   each gate sits from its limit, is Phase 0's (step 5). The failing checks of
   Known 1 and 3 bound a difference between a device and the host: whether
   those differences bear on a result is Phase 2's first question about them.

## 2. The suite

The nightly is `.github/workflows/ci_test.yml`: Ubuntu and macOS jobs in three
groups (`library`: the `platform` and `library` labels; `workflows`: the
high-level `simulated_workflow_` entries; `rest`: every
other high-level entry). Each job builds Release under Pixi with
`./compile_clean.sh`, the fast gate included (a failed build runs no test),
then runs its CTest selection with explicit timeouts and uploads its reports,
kept 14 days. `ci_build.yml` checks the Debug and GUI builds the same night.
Re-read the workflow and the registry at the start of every run; group
membership and the process budget change. The contracts are in
`AI_notes/policies/test_environment_policy.md` (the workflows in its section
6.3, the test cards in 6.5), the registry rows in
`src/main/commanders/test/simple_test_registry.f90`, the CTest registrations in
`production/CMakeLists.txt`.

The platform entry `mlx` is `simple_exec test=gpu_route`. Without a usable GPU
it checks that `mlx=auto` takes the CPU route and says why. `simple_exec
test=gpu_route mlx=yes` demands the GPU and is no CTest entry: a run on a
machine with one runs it by hand (Phase 0). GitHub's Linux runners have no GPU;
the macOS jobs build MLX with Metal.

Ruben owns runner closeout in
[the consolidated testing plan](testing_and_benchmarking_plan.md#6-consolidated-test-and-ci-work);
Hans reviews floors and CTest entries.

GitHub's standard runners are small (Linux 4 cores and 16 GB, macOS 3 cores and
7 GB) and end a job at 6 hours. A local run finds what is broken; only the CI
logs show what fails on those runners.

## 3. Decisions and rulings

Standing (Hans, 2026-11-01):

1. The run reads the CI logs and test reports itself with `gh` (logged in on
   the machine; read access to `hael/SIMPLE-Cryo` is enough).
2. A production fix that makes a failing entry pass is applied in the working
   tree, verified, and listed apart from the test fixes in the report.
3. `.github/workflows/ci_test.yml` and `ci_push.yml` may be changed in the
   working tree.
4. Entries that should be fused are fused, and nightly test code that does not
   follow the style guides is brought to them.
5. Hot areas (code that changes a lot) with poor coverage get proposed tests in
   the report; Hans decides which are written. The run writes none of them.

Rulings of 2026-11-02 on the first run's report (carried out in `4f3fed7e5`):

6. The `multistate_assignment` of 2026-11 is retired and not restored. The
   entry that carries the name since `07afabbbf` (2026-11-24) is another test,
   which replaced `multistate_workflows` in the suite, and is in scope.
7. The `species_discovery` floors were re-derived by the floor rule; the
   `lib_cart_align3D` perturbation lies inside the rotation bound.
8. (Without a subject since `07afabbbf`, 2026-11-24: `multistate_workflows`
   left the suite and is run by hand. It had a 4 h deadline and ran on Linux
   only in CI.)
9. `ci_push.yml` builds and runs the fast gate on every push to `master` that
   touches code.
10. `classify3D_refs` and the probability-table fill stay proposals: a workflow
    and a library-tier fixture, not quick tests.
11. The maintainer retired the stream chains and the three SINGLE trajectory
    workflows on 2026-12-31. Earlier run records below retain their results.

Rulings of 2026-11-19:

12. Fast entries that fail in CI are in scope and triaged as nightly entries: a
    failed fast gate stops its CI group before any nightly entry runs.
13. Regressions in entries that still pass are in scope (Phase 1).
14. Real data stays outside the suite (test policy, section 6.6).
15. The run stays on its base: `master` is not pulled during the run.
16. (Withdrawn by decision 19.)
17. A comparison of one entry across commits holds its test fixed (Phase 1,
    step 2): the test commanders run production in process, so a test change
    between two commits is a change in what is measured.
18. (Withdrawn by decision 19.)

Drafted on 2026-12-29 for this revision; Hans reads them before the launch, and
they hold once he commits this file:

19. Real-data `solve3D` is validated by the standing
    [solve3D validation plan](solve3D_validation.md) on its consensus packages.
    The triage runs no real data: the real-data cases, their failure criterion
    and the real-data steps of Phases 0 and 1 are withdrawn (their text of
    2026-11-19 is in this file at `b2aa3e04e`).
20. A run may have no reference (section 1). It leaves Phase 1 out, and Phase 2
    judges a failure on the base alone.
21. A run may use one machine per platform. Each has its own run root, builds
    and baseline, and timings are never compared between them. A failure seen
    on one machine only is classed by platform once the other machine passes
    the same entry at the same base.
22. A failure in a test that its owner is changing (section 1 names the files)
    is reported to the owner with its evidence. Where decision 23 applies,
    include the proposed gate. Leave the file to its owner.

Ruling of 2026-12-29 (Hans):

23. A test that fails on a small numerical difference without significance for
    what it claims is a defect of the test, and the run repairs it: such
    failures cost the suite the developers' trust. Where a more robust way to
    test the same claim exists, it replaces the brittle one. The model is the
    work of 2026-12 that replaced gates on docked maps and their FSC against a
    truth by the recovered angles compared directly with the planted ones
    (Known 2). The conditions a replacement meets are in Phase 2, step 4; they
    are the drafter's reading of this ruling and are read with decisions 19 to
    22. A replacement that meets them is not a loosened test (section 7).

Defaults taken without a question (2026-12-29; vetoed by editing section 1
before launch):

- No reference, and Phases 0, 2 and 7.
- The base is the head of `origin/master` at launch, sent to the machines as
  an archive. Their own checkouts are not used.
- The dell for Linux with a card, the laptop for macOS. dell2, which has the CI
  runner's Ubuntu release and no card, is not used.
- An entry that passes and fails on the same code gets 20 seeds
  (`test=profile`), as Phase 2 says.
- Repairs come back as one patch against the base, for the maintainer to
  apply; nothing is edited in his checkout during the run.
- A gate replacement in a tester outside `src/main/commanders/test/` adds its
  file to the file table first, as any repair does.

## 4. Not in this plan

- Writing the proposed tests (decision 5); new CTest entries; restoring
  `simulated_workflow_1jxy` in the working tree.
- Real data (decision 19): the solve3D validation plan runs it. The dataset
  layer (test policy, section 6.6; testing plan, section 5) and real-data CTest
  entries stay outside too.
- Stream chain repairs (decision 11).
- Any write on GitHub (section 7).
- Files outside the file table.

## 5. Terms

- **Entry**: a CTest registration (`ctest -N` lists them). **Nightly entries**:
  the `platform`, `library` and `highlevel` labels; fast entries that fail in
  CI count as nightly entries (decision 12).
- **Base**, **reference**: the commits of section 1; a run without a reference
  compares no two commits (decision 20). **Export build**: a Release build
  with the tests of a `git archive` export, in its own directory under the
  scratch, made under Pixi with the CMake options of
  `scripts/simple_build.sh`; never a checkout's `build/`.
- **Regression**: a gate metric of an entry worse at the base than at the
  reference by the rule of Phase 1, step 4. **Lead**: a difference the screen or the rule points at but
  does not decide.
- **Evident repair**: the cause is shown (a log line, a diff, a commit) and the
  repair restores what the test was written to check, without changing what it
  asserts.
- **Brittle gate**: a gate that can fail while what its test claims holds. It
  judges a result through a derived quantity whose own steps vary (a docking,
  the choice of hand, the shell where an FSC curve crosses its threshold), or
  it bounds a numerical difference more tightly than the arithmetic keeps on
  another platform, device, compiler or thread count. **Gate replacement**: a
  brittle gate exchanged for a robust one (decision 23; Phase 2, step 4).
- **Triage class** of a failure or a regression, one of:
  1. *stale test*: a renamed program or key, a moved or renamed output, a
     registry or CMake row out of step;
  2. *environment*: runner memory, cores or deadline, platform, the workflow;
  3. *deliberate divergence*: production changed on purpose and the test does
     not know;
  4. *regression*: production is broken;
  5. *unstable*: the entry passes and fails on the same code (seeds, threads);
  6. *brittle gate*: the entry fails, or passes and fails, on a difference that
     does not bear on its claim. An unstable entry whose cause is its gate is
     of this class.

## 6. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0, 1, 6 | measurement; no edit but this plan's section 1 and Progress | none |
| 2 | test repairs: tests only. Gate replacements: tests only. Production repairs: identical or result-changing | gate replacement: the conditions of Phase 2, step 4. Identical: `test=identity` at one thread, base export against the repaired build. Result-changing: the rule of Phase 1, step 4: the repaired build no worse than the reference, and its repaired metric better than the base |
| 3, 4 | identical | `test=identity` at one thread; the other entries' gate rows at seed offset 0 equal, or inside the base profile where Phase 1 measured one |
| 5 | the CI workflow | parsed, and `actionlint` if present; proven only by its first run on GitHub |
| 7 | verification | the full nightly; the Phase 1 rule for every repaired regression |

## 7. Rules

- Never lower a floor, widen a tolerance, weaken or remove an assertion, skip a
  check, or raise a deadline to make an entry pass. Such a change, when the
  evidence supports it, is a proposal in the report with that evidence. The
  test policy treats a widened tolerance as a finding.
- A gate replacement (decision 23) is the one way a limit or an assertion
  changes in a run. It meets every condition of Phase 2, step 4, and the
  report lists it apart from the other repairs, with its profiles. A limit
  moved on the gate it already had is not a replacement.
- A failure at seed offset 0 is a failure. Runs at other seeds or thread counts
  (`test=profile`) characterise it and never overturn it.
- Shrinking a test (fewer particles, iterations or seeds, a smaller box)
  changes what it can detect: a proposal with the measured saving, not a
  change.
- A fusion or style refactoring keeps every check and the result (section 6).
  `test=identity` between the baseline and the final run is the cheapest proof
  that test edits changed no result; in the first run it found the one
  production defect.
- No new CTest entries. A fusion lowers `SIMPLE_CTEST_BUDGET` and updates, in
  one change, the registry row, the CTest registration, the test UI and router,
  `scripts/simple_check.py test_registry` if needed, and the policy's tables.
- A repair adds the files it changes to the file table, with the reason, before
  editing them.
- Git is read-only; nothing is committed. Older commits are built from
  `git archive` exports, never by checking them out. A bisection is done by
  hand over `git rev-list`, since `git bisect` writes repository state.
- `gh` is read-only too: `gh run list`, `gh run view`, `gh run download` and
  GET requests of `gh api`. The run never pushes, dispatches, re-runs, comments
  or changes a setting on GitHub, whatever the token would allow.
- Fortran: the `simple-modern-fortran` skill, the compile-time policy and the
  test policy (sections 2 and 5). New or changed OpenMP code gets a tester that
  forces a team and compares it with one thread bit for bit, and a stress run
  by hand at the machine's full thread count (16 on dell2, 24 on the dell).
  THROW macros are never continued with `//&`; no `.and.` short-circuit on
  allocatable arrays.
- Run outputs go to the scratch, on a disk with at least 60 GB free (the
  high-level entries alone grow to about 37 GB). `build/test_runs`, where CTest
  works, may be a link to it. Bulky outputs are deleted once their numbers are
  in the journal; reports, `metrics.tsv`, `executions.tsv` and `run.log` files
  are kept. On dell2 both drives are QLC and slow down under long sustained
  writes; delete bulky outputs as soon as their numbers are read.
- Timings: nothing else heavy runs on the machine while timings are measured.
  On dell2 the four low-power cores make thread timings noisy: a timing records
  the cores it ran on, and a before/after pair runs pinned to the same cores
  (`taskset`). Timings are compared only within one machine.
- Journal times come from `date`, never estimated.

## 8. Stop conditions

Stop and report when:

- the base build or the reference export build breaks (an export at a bisection
  step that does not build is skipped and recorded, not a stop);
- the run's repository differs at launch from its HEAD by more than this plan
  and what the spec's rulings name (`state/launch_status.txt`);
- a disk falls under 20 GB free;
- a repair would need a floor, tolerance, assertion or deadline to move, other
  than by a gate replacement that meets its conditions. (A replacement that
  cannot meet them is a proposal in the report, not a stop.)

Not a stop: Phase 1 reaching its budget (what is left is reported as leads).

Gates no ruling may waive: the fast gate after every edit; `test=identity` for
every change claimed identical; Phase 7's full nightly; the Phase 1 rule for
every result-changing production repair.

## 9. Phases

### Phase 0: evidence and baseline

1. Record the base (`state/base_head`) and the launch differences
   (`state/launch_status.txt`) in section 1, then the reference, compiler,
   CMake cache (build type, flags), machine, load and disks.
2. CI history of every `ci_test.yml` run since the previous run, as far as the
   reports' 14 days reach, the oldest night first: `gh run list -R
   hael/SIMPLE-Cryo -w ci_test.yml`, for each run `gh run view <id> --log` and,
   while it exists, `gh run download <id>` into the scratch. Per night,
   platform and group: the build step's result and, for a failed fast gate,
   the failing check; each entry's verdict and time; each gate metric's value
   from `metrics.tsv`; *not run* for a group whose build step failed,
   *cancelled* for a job the matrix cancelled.
3. Build the run's repository in its `build/` (Release), the fast gate,
   install.
   Build the base and the reference again as export builds
   (`<scratch>/keep/build_base`, `<scratch>/keep/build_ref`), with each one's
   fast gate.
   They stay untouched until Phase 7. A run without a reference builds none,
   and an interactive run that works from an export builds the base once and
   makes its repairs in a second copy.
4. The baseline at the base, one tier after the other on the otherwise idle
   machine: `ctest -L platform` and `ctest -L library` (with
   `--output-junit`), then `simple_exec test=nightly ncunits=<cores>
   dir=<scratch>/nightly_base` (the same command lines and environment as
   `ctest -L highlevel`, plus each gate's value and floor, wall time, peak CPU
   and memory in `nightly_report.tsv`). Then `test=nightly` of the reference
   export build (`dir=<scratch>/nightly_ref`), when there is one. On a machine
   with a GPU, `simple_exec test=gpu_route mlx=yes` too (section 2).
5. The gates of decision 23, from the tests and the baseline's `metrics.tsv`:
   every gate that judges by a docked map, by an FSC or a correlation against
   a truth, or by a typed bound on a difference between platforms, devices or
   thread counts. For each: its value, its limit, and the distance between
   them in units of the spread its test card records. A gate nearer than three
   spreads to its limit is a lead for Phase 2, also when its entry passes.

Exit: the status table, one row per nightly entry: local verdict at base and
reference, wall time and peak memory, the CI verdict and time per platform
since the previous run, and for every failure its triage class with the
evidence; the entries removed since the last run, and what nothing gates
since; the table of step 5; the export builds and their nightly reports.

### Phase 1: regressions in entries that pass

Left out by a run without a reference (decision 20). A run that has the phase
gives its budget of wall time in section 1.

The question is whether a change between the reference and the base made an
entry worse while it still passes. One run cannot show a rate of 1 in 10. So
verdicts come from paired profiles, and attribution comes from deterministic
runs.

1. Screen every entry from Phase 0: per gate metric, its seed-0 value at
   reference and base, its CI series, and the profile median and spread
   written beside its floor, where there is one. A metric worse at the
   base by more than its spread `s`, or, without a recorded spread, any change
   in a one-thread entry, is flagged. The screen only chooses what is
   profiled; its threshold is guessed.
2. Hold the test fixed. Before comparing one entry across commits, list the
   commits that change its test: `git log <ref>..<base>` on its test commander
   and fixtures. If there are any, the older export takes the base's versions
   of those files, as a patch. If they do not compile there, the comparison's
   older end moves forward to the first commit where they do, and the report
   says so. The pose gates of 2026-12-29 (`58f97eedf` to `5e0e8d6dd`) rewrote
   the gates of five entries: a comparison across them takes the base's tests,
   or starts after them.
3. Profile on the reference and base export builds, at the entry's CTest
   thread count, with `test=profile target=<entry> nseeds=20 keep_outputs=no
   dir=<scratch>/profiles/<build>_<entry>`. Compare with `test=profile dir1=
   dir2=`, and read the values per seed from each `executions.tsv`. Profiled
   whatever the screen says: the target entries section 1 names. Then every
   flagged entry, while the budget lasts.
4. The verdict rule, frozen here before any profile is run:
   - Executions are paired by seed offset. A seed *fails* a gate metric as
     `test=profile` counts it: a failing row, no row, or a failed or timed-out
     execution.
   - Failure count: `b` seeds fail at the base and pass at the reference, `c`
     the reverse. A regression is a one-sided exact sign test on `b` against
     `c` at p ≤ 0.05 (for example 5 against 0, 7 against 1, 9 against 2).
   - Value: the per-seed difference in the metric's good direction, ties
     dropped. A regression is a median difference worse than one `s` (the
     larger robust spread of the two profiles) together with a one-sided sign
     test at p ≤ 0.05 (for example 15 of 20 seeds worse).
   - A lead (`b > c`, or a median worse by more than half an `s`, without the
     test) is profiled once more: 100 seeds per arm on a target entry, 50 on
     any other. The first 20 seeds of a one-thread entry must repeat their
     gate rows exactly, a check of the export builds. The same rule then decides; what it
     does not decide stays a lead, not a finding.
   - Power, stated before the run: a rise from 0 to 1 failure in 10 reaches
     `b` ≥ 5 at `c` = 0 with 20 seeds about 4 % of the time, with 50 about
     57 %, with 100 about 98 %. A rate like 1jxy's (13 in 40) shows at 20.
   - Control: a threaded entry gets a second base profile at the same seeds.
     The rule applied base against base must find nothing; otherwise that
     entry's verdicts are leads only. A one-thread entry's control is the
     repetition above.
   - The report lists every entry and metric tested beside the findings: at
     p ≤ 0.05 about one test in twenty finds a difference by chance.
5. Attribute each regression of a one-thread entry. The commits are `git
   rev-list --first-parent --reverse <ref>..<base>`.
   - For each of up to three seeds that fail at the base and pass at the
     reference, search by bisection for the first commit where the seed fails:
     one run per step, from an export build with the test held fixed. A commit
     that does not build is replaced by its neighbour and recorded. The range
     is not monotone where a behaviour was switched on and later removed
     (section 1 names such spans). A bisection that lands inside a span runs
     the seed at the span's end as well; when it passes there, the search
     continues from the span's end to the base.
   - When the seeds agree on a commit C, profile C and its parent with the
     regression's number of seeds; the rule of step 4 confirms C or not.
   - When the seeds point to different commits and none is confirmed, any
     result-changing commit can flip a seed's trajectory. The report gives the
     commits and the profiles as a lead.
   - A regression of a threaded entry is not bisected by seed. Its commit range
     and the `solve3D` commits in it are reported; a profile per bisection step
     needs a ruling.
6. Classify each regression (class 3 or 4, from its commit's message and the
   policy notes of the area) and hand it to Phase 2 with its evidence.

Exit: for every target entry and every flagged metric, the reference and base
profiles and the verdict of step 4 (regression, lead or none) with `b`, `c`,
the median shift, the seeds and the control. For every regression, its
confirmed commit, its commit range, or its spread over several commits. The
test-fixed comparisons and their moved older ends. The budget used.

### Phase 2: repairs

For each failure, each Phase 1 regression and each lead of Phase 0, step 5, in
this order: failures on every platform, fast-gate failures that stop CI
groups, failures on one platform, regressions, then the leads:

1. Read the entry's `run.log`, report and `metrics.tsv`, the test, and the
   history of the test and of the production code it drives since the entry
   last passed (`git log -p` on both). When the history does not decide it,
   build the older commit from a `git archive` export and run the entry there.
2. Classes 1 and 2: repair. Class 4: repair when the defect and its repair are
   evident, otherwise describe it. Class 3: describe what production does now,
   what the test expects, and the proposal (adapt the test, or restore the
   behaviour). Adapt the test only when the commit that changed production
   says the change is intended and the test's guarantee survives it. Class 5:
   `test=profile target=<entry> nseeds=20` (5 at least when time is short,
   reported as a lead), the failure rate, and a proposal: a profile entry, a
   stronger signal, or a fix of the instability's cause. Class 6: replace the
   gate (step 4). A failure seen only in
   CI is reproduced under the runner's conditions: the fast label on four
   pinned cores, its entries in parallel as `compile_clean.sh` runs them, at
   least 20 times. Its local failure rate is reported beside the CI one.
3. After each repair: build, the fast gate, the entry rerun alone in its own
   scratch directory. A production repair also reruns the fast suite of its
   area and every nightly entry that drives the changed code, and a
   result-changing one passes its gate (section 6).
4. Gate replacement (decision 23). First show that the gate is brittle: the
   failing value beside the spread of the same quantity over 20 seeds, or over
   the run's machines, with the result the test claims (the poses, the labels,
   the class or state chosen) unchanged. When the cause is in production (an
   order of summation that need not vary, a value read before it is set), that
   is repaired, as class 4. Otherwise the gate is replaced by the first of
   these that tests the card's claim:
   - the planted truth compared directly: recovered poses registered against
     the planted ones (`registered_poses`, `pair_pose_error` of
     `simple_test_truth_metrics`), labels against planted labels, positions
     against placed ones, in place of a map docked and compared;
   - the outcome a numerical difference would have to change (the pose, class
     or state chosen, the loss at the solution), in place of a bound on every
     intermediate number;
   - a bound derived from the arithmetic, written beside the check with its
     derivation, in place of a typed one.

   The replacement holds when all of these do:
   - the card's claim is the same or stronger, and an existing helper is used
     before a new one is written;
   - the new gate fails its negative control (test policy, section 6.2);
   - its limits follow the floor rule from a profile of 20 seeds on every
     machine of the run, with one limit for all platforms;
   - the card records the old gate's values over the same profile, and in how
     many of its runs the old gate failed;
   - the card and the policy's tables change in the same patch.

   One that cannot meet them is a proposal in the report, and the gate stays.
5. A failure in a test its owner is changing (decision 22) is described, not
   repaired; a replacement for one of its gates is a proposal to the owner.
6. Outside a gate replacement the run moves no limit (section 7). Where a
   failing entry's limit was profiled on another platform only, the run
   profiles the entry on its own machine (`test=profile`, 20 seeds) and
   reports the values beside the test card's, for Hans and the test's owner.

Exit: every failure, regression and lead repaired and verified, or described
with a proposal.

### Phase 3: speed

1. Rank the entries by core-hours (wall time times peak CPU) from the
   baseline, and estimate each one's time on the CI runners from the CI logs
   where they hold it.
2. Profile the slow entries' stages (their `BENCH` files, logs, `perf` where it
   helps). Evident speed-ups are made: the same fixture built several times,
   threads reserved but idle, work whose result nothing reads. Each is measured
   before and after under the timing rule (section 7) and keeps the entry's
   results (section 6).
3. Anything else that would shorten the suite is a proposal with its saving.

Exit: every change measured, every proposal priced.

### Phase 4: fusion and style

1. Fusion candidates: entries or sub-suites that build the same fixture or run
   the same pipeline prefix, or one entry that splits what one process could
   do without losing isolation that matters (a crash in one part hiding the
   others, memory, CI packing). A candidate is fused when it removes repeated
   work or setup, keeps every check, keeps each part runnable alone
   (`suite=`), and does not lengthen the CI wall time. Otherwise it is listed
   with the reason it stays.
2. Style: the nightly test code (the high-level test commanders, the library
   suites' testers, the registry and the runner) against the
   `simple-modern-fortran` skill and the test policy: `use ..., only:`, large
   objects `class(T), allocatable` in testers, `new`/`kill` symmetry,
   assertions through `simple_test_utils`, tolerances named and derived, draws
   from `set_fixed_seed`, gate rows through `simple_test_gate`
   (`metrics.tsv`), one `!@descr:` per file. Changes are verified as identical
   (section 6).

Exit: fusions done and verified, with the budget, registry, CMake, UI and
policy in step; style changes verified; what was left, with the reason.

### Phase 5: the CI workflow

Bring `ci_test.yml` to what the phases found:
- both platforms always finish (`fail-fast: false`);
- the test reports, `metrics.tsv` files and CTest logs are uploaded as
  artifacts, also on failure;
- explicit job timeouts;
- groups of entries run as parallel jobs, each under its own 6-hour limit,
  where the baseline shows it pays;
- entries the macOS runner cannot hold (registry `mem_gb` against 7 GB) are
  handled explicitly, never silently skipped;
- whether a failed fast gate must keep a group's nightly entries from running.
  A change keeps the job red when the fast gate fails.

The report's retention (14 days) against the history a triage needs is
Ruben's (testing plan, section 6): a proposal, not a change.

The YAML is checked locally (parsed, and with `actionlint` if present). A
workflow is only proven by its first run on GitHub; the report says so.

Exit: the workflow changed and checked, or the reasons it was left.

### Phase 6: hot areas and their coverage

1. Churn: over the last eight weeks (`git log --since='8 weeks ago'
   --no-merges --numstat`, renames followed), per file and per subsystem under
   `src/`, testers excluded: commits, lines changed, and commits whose message
   names a fix. Bulk renames and moves are not churn. The hot areas are the top
   twenty files, and the subsystems they belong to.
2. Coverage: a scratch build directory configured with the coverage flags on
   the CMake command line (`--coverage` for Fortran, C and C++, Release
   otherwise; nothing in the repository's CMake changes). Instrument the hot
   files only: with every file instrumented, the threaded entries of the first
   run were 13 to 39 times slower. Run the fast gate, `ctest -L library` and
   `test=nightly` from it; summarise `gcov --json-format` per file and per
   tier (fast alone, and all tiers). The run's timings are not baseline
   timings.
3. For each hot area: its line coverage per tier, which entries reach it, and
   whether a test asserts its behaviour or a workflow only executes it. A hot
   area that only the high-level workflows execute, or that nothing executes,
   is poorly covered.
4. For each poorly covered hot area, a proposed test: the guarantee it pins,
   its tier and suite (a sub-suite of an existing area suite before a new
   entry), how its expected values are derived independently of the code (test
   policy, section 2.1), its negative control, and its cost in run time,
   priced from the code it must run (a whole workflow, a fixture with noise
   spectra) before it is offered as a quick test.

Exit: the churn and coverage table of the hot areas, and the proposed tests.

### Phase 7: verification and report

1. Build from a clean configure in a scratch build directory, the fast gate,
   then the full nightly again (`platform`, `library`, `test=nightly`);
   `test=identity` of every one-thread entry against the Phase 0 baseline,
   except the entries a result-changing repair changes, which pass the Phase 1
   rule instead.
2. The report `nightly_suite_triage_report.md`, in the order of the
   [plan guide](../../guides/how2write_agent_plans.md) (section 8): what was
   learned, Phase 1's verdicts first; what changed, phase by phase, the gate
   replacements apart with their profiles; decisions
   taken under delegation; deviations, and every file changed outside the
   table; the evidence (the status table before and after, profiles, identity
   comparisons); what is left open, as reported-not-gated items,
   data-dependent items (real data) and follow-up runs; a commit message.
   It also says what is not verified (macOS, the CI runners) and how to verify
   it, and resolves each item of Known at writing.
3. Add the run as evidence to section 6 of
   [the consolidated testing plan](testing_and_benchmarking_plan.md#6-consolidated-test-and-ci-work).
4. End with `git status`.

Exit: the second nightly passes, or every failure in it is in the report with
its class and proposal; every Phase 1 verdict is in the report.

## 10. File table

| file | why | phases |
| --- | --- | --- |
| `AI_notes/notes/planned/nightly_suite_triage.md` | this plan: section 1 and Progress | each |
| `AI_notes/notes/planned/nightly_suite_triage_report.md` | the run's report | 7 |
| `AI_notes/notes/planned/testing_and_benchmarking_plan.md` | the run as nightly evidence | 7 |
| `AI_notes/policies/test_environment_policy.md` | entries, fusions, budget, timings, the test cards' profiles | 2 3 4 |
| `src/main/commanders/test/` | high-level tests, fixtures, registry, runner | 2 3 4 |
| `src/main/exec/simple_test_exec_highlevel.f90`, `src/main/apis/simple_test_exec_api.f90` | routers of the test programs | 2 4 |
| `src/main/ui/simple_test/` | test UI programs and `suite=` help | 2 4 |
| `production/CMakeLists.txt` | CTest registrations, deadlines, budget | 2 3 4 |
| `scripts/simple_check.py test_registry`, `scripts/simple_check.py ctest_budget`, `scripts/run_fast_gate.sh` | the registry lint and the gate | 2 4 |
| `scripts/simple_args_generator.pl` | keys of the test front door | 2 4 |
| `.github/workflows/ci_test.yml`, `.github/workflows/ci_push.yml` | the nightly and push workflows | 5 |

A repair, speed-up or fusion that touches other files adds them below, with the
reason, before editing them.

Added by this run:

| file | why | phases |
| --- | --- | --- |

## Previous runs

- 2026-11-01/02 on the dell, interactive, base `eefc7e1a1`: every red entry
  classified; CI split into four parallel groups and `ci_push.yml` added; one
  production repair (measured FFTW plans only without a fixed seed, for
  one-thread reproducibility); the test-code style review; nine proposed tests.
  Ruled and committed as `4f3fed7e5`. Its Progress is in this file at
  `cfbad5a26` and its report at `4f3fed7e5`
  (`AI_notes/notes/planned/nightly_suite_triage_report.md`). Its
  rulings are decisions 6 to 11; its lessons are in sections 7 and 9.
- 2026-11-19/20 on dell2, `arun`, base `7e88a551e`, reference `603c44490`,
  target real-data `solve3D` on three sets: Phase 0 done (the base's nightly
  22/22, the reference's 22/23, real-data runs replayable at 16 threads).
  Phase 1's journal ends on 2026-11-20 at 17:18, during the base's TRPV1 runs,
  with two seeds that fail at the base only (beta-galactosidase seed 2,
  streptavidin seed 9) attributed to `11f832a8e`. It wrote no report and its
  Progress never reached the repository: the journals and the kept artefacts
  are on dell2 under `/data2/agent_runs/nightly_triage` (24 GB;
  `state/journal_phase_0.md`, `state/journal_phase_1.md`, `scratch/keep/`).
  Its section 1 is in this file at `b2aa3e04e`.

## Progress

(written by the run, one entry per phase)

Third run, launched 2026-12-29 22:30 EST on the dell at the maintainer's word
("Start the dell"). Base `b4e9eb4c5` (the head of `origin/master` at launch,
checked on the server), as an archive in
`/data2/agent_runs_home/nightly_triage/scratch/keep/base`. The laptop is not
started. The journal is `state/journal_phase_0.md` in the run root.

Phase 0, done on the dell 2026-12-29 23:34 (the laptop's half is at the end):

- Steps 1 and 3. The export builds as CI builds it (`compile_clean.sh` in its
  own Pixi environment `cuda`, gfortran 15.3, mlx-fortran for CUDA 13.5): the
  static gate passes, the fast gate 15/15 in 16 s, 49 entries registered.
- Step 2. The 15 `ci_test.yml` runs since 2026-12-16 are on the dell with
  their jobs, failed logs and reports (`scratch/ci`; none had expired). It
  corrects Known 1, which had read one night:
  - Ubuntu passed every entry on every night but 12-28 (the fast gate's
    `unit_parallel`, repaired since).
  - macOS `forked_process` failed on 12-16 and 12-17 ("a hang-up does not end
    the lanes") and passes since.
  - macOS `lib_polar_matching` fails every night from 12-18: first the fill
    flow's 2e-6 bound and two aborts, then from 12-20 "the GPU matching device
    takes the pass", where the log says the device was refused because its
    rows need 826 MB and the runner's work share is 358 MB. The "fit" check of
    Known 1 failed on 12-29 only.
  - macOS `mlx` fails every night from 12-20 with changing checks: the
    projector device's cube against the double-precision reference (12-20 to
    12-22), shares and charges of the device memory that the runner's budget
    does not hold (12-23, 12-27, 12-28), and its 300 s deadline on four
    nights.
  - Once each on macOS: `solve3D_addon` ended in a segmentation fault (the
    dispatch of 12-21, `0e5d81669`), and `stream_chains` reached its 3 h
    deadline (12-23).
  - No gate row of any report failed: every failure is an assertion of a
    library or platform suite, a crash or a deadline. Two gates lie within
    three spreads of their limit over the nights on Ubuntu:
    `single_workflow_wurtzite`'s map FSC against the truth (worst 4.77 A,
    limit 5) and `single_workflow_fcc`'s rotation error after `refine_cont`
    (worst 6.889 degrees, limit 6.916).
- Step 4. The baseline, 22:39 to 23:34; 31 of 34 entries pass. The status
  table, one row per entry with the CI nights beside it, is
  `state/status_table.md` in the run root. The three failures:
  - `mlx` (and `test=gpu_route mlx=yes`, 1 of 3 575): "volume: the kernels',
    gate biases' and readout map's gradients are the host's", 3.2e-2 against
    the host, while all 11 916 voxels of a clear gradient step as the host's
    and all 42 rotations are the host's. Class 6, to be shown in Phase 2.
  - `lib_polar_matching`, 1 of 1 982: "fit: its rotation, loss and shift are
    the reference's within their bounds; 172 px mask, box 368 crop 352, a
    large ring" (shift 3.1e-5 px, no other rotation). The check that failed on
    macOS in CI on 12-29. Class 6, to be shown in Phase 2.
  - `single_workflow_alloy`: the map's FSC=0.143 against the truth at 5.73 A,
    ceiling 5.0; its correlation with the truth 0.9731 (floor 0.9). CI gave
    4.41 A and 0.9745 on both platforms on all 15 nights. The test stops
    there, so its pose gates did not run. Class 6 if the poses are the same,
    class 4 or 2 if not: Phase 2's first question, with the CI night of 12-30
    on the same code.
  The pose gates of 2026-12-29 pass on the dell (Known 2):
  `simulated_workflow_6vxx`, `solve3D_addon`, `multistate_assignment`,
  `flex_pca_blobs` and `lib_cart_align3D`.
- The classes of the CI failures: the macOS runner's device memory for "the
  GPU matching device takes the pass" and the shares and charges of `mlx`
  (class 2, with tests that assume a larger budget); `mlx`'s deadline (class
  2: it takes 205 to 298 s of its 300 s when it ends); `forked_process` and
  the Ubuntu fast gate repaired since (class 4, closed); `solve3D_addon`'s one
  segmentation fault not reproduced (a lead); `stream_chains`' deadline is its
  owners' (decision 11).
- Step 5, the gates of decision 23 (resolves Known 7). Of 289 gates with a
  limit, those that judge a map or an image against a truth are in the three
  `single_workflow` entries, `solve3D_addon` (the report's union map, 0.9997
  against 0.9), `single_atoms_stats`, `stream_preproc` and `state_fixture`.
  Only the `single_workflow` FSC ceilings are near their limit, and their
  value moves in whole shells on unchanged tests: wurtzite 4.77 or 3.18 A
  between Ubuntu nights, fcc 3.58 or 3.82 A on macOS, alloy 4.41 A in CI and
  5.73 A on the dell. The map comparisons of `cont_refine3D_1jxy` and
  `flex_pca_blobs` feed no gate with a limit. `single_workflow_fcc`'s two
  rotation ceilings lie 1.6 and 2.4 spreads from their values.

Phase 2 for the three failures of the baseline, done on the dell 2026-12-30
03:35 at the maintainer's word ("All three failures"). The work copy is
`scratch/keep/work` in the run root, the journal `state/journal_phase_2.md`,
the patch against the base `state/nightly_triage_phase2.patch` (seven files;
it applies to `091519a5f` and is not applied to the checkout). All three are
class 6, and each gate is replaced, not moved:

- `single_workflow_alloy` (and the two other suites of the test). The alloy's
  poses are right: against the planted poses, in the frame fitted to the
  poses themselves, the median error at the nightly seed is 6.6 degrees, as
  the fcc's. The docked measures misread it. The FSC of the map docked to 5 A
  moves in whole shells (3.58, 3.82, 4.41, 5.73 A) and crosses the ceiling of
  5 A at 2 of 20 alloy seeds and 2 of 20 wurtzite seeds; the wurtzite's
  ranges from 1.0 to 5.7 A over maps whose poses stay within 1.3 to 1.5
  degrees. The docking to 2 A that framed the poses put the alloy at 44.4 to
  44.7 degrees on every CI night, so its two stage gates compared 44.5 with
  44.6. The replacement (preference 1, the planted truth): the median
  rotation error in the fitted frame, with no map docked, held for
  `autorefine3D_nano` to a ceiling a suite, with the same error against the
  planted poses half a trajectory on as the control row; the stage gates in
  the same measure; the FSC a report row. The correlation floor stays.
  Profiles of 20 seed offsets on the dell set the limits by the floor rule:
  ceilings 11, 14 and 7 degrees (fcc, alloy, wurtzite; errors worst 4.1, 6.7
  and 1.5, controls least 27.1, 28.9 and 33.6), stage limits 0.75, 1.5 and
  0.5 degrees (the alloy's continuous stages do not improve its poses:
  median +0.07, worst +0.81). The card has the numbers.
- `mlx`, the network device. The absolute error of the device's gradient is
  1e-4 to 2.4e-3 in every block of every network, whatever the block's own
  gradient: the failing block (the volume network's third gate biases) has a
  largest gradient of 3.7e-2 where the network's is 0.129. The old measure
  divided by each block's own largest. The replacement divides by the largest
  among the kernels, gate biases and map (1.0e-3 to 9.2e-3 over the six
  networks, bound 2e-2 unchanged) and adds a control: the device's gradient
  with the wrong sign is 0.51 to 0.83 in the block that shows it least.
- `lib_polar_matching`, the fit. The fitted shift is two passes of a step
  that does not converge, so the distance in pixels between a single and a
  double precision result follows the pair's curvature: 1e-7 to 1e-5 px in
  30 cases, 3.1e-5 in the failing one, against a typed 2e-5 with no control.
  The replacement (preference 2, the outcome): what the device's shift costs
  in the reference's own loss, at most 1e-2 nat (one percent of the pose's
  probability). It is 0 to 8.9e-5 nat over the matrix and 3.8 nat for the
  planted shift scale, which is now asserted.

Run on the work build: `test=gpu_route mlx=yes` (3 582 checks, none failed),
`lib_polar_matching` (1 982, none failed), the three `single_workflow`
entries with the final limits (pass), the static gate and the fast gate (15
of 15). On the head
with the patch applied (`scratch/keep/head`): the static gate, the fast gate
15 of 15, the network device and polar matching device suites and the three
`single_workflow` entries (pass, the values of the base).

On the M5, 12-30, in a scratch export of `091519a5f` with the patch
(`~/agent_runs/nightly_triage_m5`; Release, Pixi's gfortran 15.3, MLX with
mlx-fortran `eaed9b333d`): the fast gate 15 of 15; `test=gpu_route mlx=yes`
passes in 144 s (19 suites; the network device's gradients 2.4e-3 to 7.1e-3
of the group's largest, with the wrong sign 0.50 to 0.83);
`test=lib_polar_matching` passes in 346 s (10 suites; the fitted shift's cost
at most 1.3e-4 nat over 32 cases, its distance at most 1.1e-5 px, the planted
scale 3.82 nat); the three `single_workflow` entries pass at the nightly
seed, side by side:

| Suite | Pose error, control (deg) | Continuous, follow-up stage (deg) | Correlation | FSC (A) |
| --- | --- | --- | --- | --- |
| fcc | 3.99, 28.5 | 3.83 (limit 4.74), 3.75 (4.64) | 0.987 | 3.82 |
| alloy | 5.34, 30.3 | 5.71 (6.84), 6.68 (7.87) | 0.975 | 4.41 |
| wurtzite | 1.52, 38.1 | 1.24 (2.02), 1.21 (2.04) | 0.970 | 4.77 |

Not run: the CI runners, whose values of the new measures are unknown (the
old shift distance was 2.4e-5 px on the macOS runner; their docked pose
errors, 6.4 and 8.5 degrees for fcc, are upper bounds), and no profile over
seeds on macOS.

Found on the way, not repaired:

- `single_workflow_fcc` passes at 8 of 20 seed offsets, on the base as well:
  11 lose 7 to 21 percent of the frames at `trajectory_solve3D`'s gates
  (ceiling 5 percent) and offset 18 stops in `measure_transfer` ("the atoms
  carry no power", after a NaN). The nightly seed loses none.
  Looked at on 12-30 (dell, the 20 runs of `scratch/profile1`, tools
  `class_views.py`, `group_low.py`, `view_fringes.py`, `lost_by_view.py`,
  `gate_try.sh`): the frames go at the model gate, and by the view. The
  planted trajectory is the same at every offset, 30 views of ten frames 22
  to 40 degrees apart. Eight of them (7, 11, 17, 18, 21, 23, 25, 29) are more
  than 9 degrees from every {111} and 5.5 degrees from every {200} fringe
  condition, so their frames show no 2.3 or 2.0 A fringes; the gate's search
  correlates between 3 and 1 A, where their class averages hold little. At
  every offset 2 to 5 of the 12 to 14 classes correlate 0.2 to 0.62 with the
  start model, against 0.7 to 0.92 for the rest, and 434 of the 450 frames
  lost over the 20 offsets are of those eight views (16 of views with
  fringes: 11 at offset 6, 5 at offset 8, a class whose view the search did
  not find; the same search run again found it). Whether the low classes are
  cut is decided by the robust spread: with four of them among 13 the MAD
  widens and none is cut (offsets 0, 5, 15, 18, the nightly seed among them);
  with two or three the cut rises above them. The final poses and map do not
  show it (pose error 3.2 degrees with frames lost, 3.4 without; correlation
  0.986 to 0.989 either way). So the ceiling of 5 percent holds at the nightly
  seed by the rule's chance, not as a property of a clean trajectory. Not
  changed: a gate on the frames lost among the views with fringes (0 at 18
  offsets, at most 5 percent) would state what the trajectory can claim; the
  rule's behaviour on two modes is the maintainer's. Offset 18 stops later, in
  autorefine3D_nano's atom detection: 77 weak atoms pruned, "too few strong
  atoms for the profiles", then NaN in `measure_transfer`; not read further.
  The test's gate replaced on 12-30, as a patch
  (`.codex/review/nightly_triage/fcc_fringe_gate.patch`, on top of the Phase 2
  patch, applied unstaged to the checkout the same day; the skill's line
  beside it in `fcc_fringe_gate_skill.patch`, not applied). The fraction of all frames lost is a report. The gate is the
  fraction lost of the frames that show fringes: a frame counts when its
  planted beam is within atan(d/D) of a {111} or a {200} family, D the
  planted 20 A, which is 6.5 and 5.6 degrees and gives 220 of the 300 frames
  (the eight views above are the 80 others). The control is the same fraction
  had the gates also removed the kept class that holds most of those frames.
  Profile on the dell (`scratch/profile3`, 20 offsets, head with the patch):
  lost 0 at 11 offsets, at most 0.045 (offset 6, the class whose view the
  search missed); control 0.145 to 0.255; ceiling 0.08, the geometric mean of
  0.045 and 0.145. 19 of 20 pass, offset 18 stops as before. The static gate
  and the fast gate (15 of 15) pass on that tree, and at the nightly seed the
  three entries pass (fcc 0 lost, control 0.145, pose 3.97 degrees). On the
  M5 (scratch tree, Release with MLX) the fast gate passes and the fcc entry
  passes: 0 lost, control 0.145, pose 3.99 degrees. Not run: CI. The model
  gate's rule is untouched.
- `single_workflow_wurtzite` fails the map correlation floor at seed offset
  15 (0.887 against 0.90) with poses at 1.49 degrees and an FSC of 2.5 A: the
  same kind of gate as the FSC ceiling, left in place.
- The CI night of 12-30 on `091519a5f`: the three Ubuntu jobs stop in the
  fast gate, `unit_motion` suite `movie_stack`, on "and so are its shifts"
  (three times) and "the folder of a movie does not reach its draws": the
  shifts of a movie aligned a second time in the process are not the bits of
  the first, at one thread too. The test came with the batched preprocessing
  (`75149262f`). Not reproduced on the dell: the head passes with and
  without MLX, in Debug with traps on that suite, with every allocation
  scribbled, and at any team. The runner differs in its processor and its C
  library (2.43 against 2.28). macOS that night as before: `lib_polar_matching`
  on the fit and the device's memory, `mlx` on its deadline.
  Later on 12-30: the CI log prints the two calls' frame weights equal to four
  digits, so the shifts differ by rounding, not by another alignment. A build
  of the head on the dell tuned as an EPYC 7763 (`-march=znver3`,
  `scratch/keep/head_zn3`) passes the fast gate as well, also with every
  allocation taken from the heap. A diagnostic for one CI night is written
  (`.codex/review/nightly_triage/movie_stack_diag.patch`, the tester only, no
  assertion changed, not applied): it prints the processor, and for every
  alignment of `test_repair_draws` where the movie's arrays lie in memory, the
  aligner's counts and the bits of the weights and shifts; it repeats the
  alignment at one thread over a held block, and runs the aligner alone on the
  spectra copied 0, 8, 16 and 24 bytes into a block. With it the suite passes
  on the M5 and on the dell's tuned build, every repeat bit for bit. Reading:
  other counts mean another path (a decision or unset memory); equal counts
  and differences near 1e-6 px that follow the addresses mean compiled loops
  whose rounding depends on where an array starts, and then the claim of
  identical bits across calls is the gate to replace.
- A Debug build with traps stops four other fast suites on the dell
  (`unit_reconstruction`, `unit_numerics`, `unit_project`,
  `unit_pftc_align2D3D`), the first in `electron_wavelength_dp`. Not read
  further.

The laptop's half, launched 2026-12-30 10:05 EST at the maintainer's word
("It's awake now"). Base `1c171c17a`, the head of `origin/master` then: not
the dell's `b4e9eb4c5`, since the gates of Phase 2, the diagnostic and the
flex planner's fix went in between; the dell is not rebuilt. An archive in
`~/agent_runs/nightly_triage/scratch/keep/base` with the dependencies
clone-copied from the laptop's own checkout (`.deps`, MLX for Metal built
there), built by `compile_clean.sh --jobs 4` in its own Pixi environment.
The laptop's checkout is not touched. Scripts in the root's `tools/`
(`build_base.sh`, `baseline.sh`, `run_base.sh`); a `caffeinate` holds the
machine awake for two days.

Phase 0 on the laptop, done 2026-12-30 12:11 (build 10:05 to 10:16, baseline
10:16 to 12:11, on battery throughout): the static gate passes, the fast gate
15/15; 31 of 34 entries pass.

- `test=nightly ncunits=8`: 23 of 23 entries pass in 89 min, none left out
  for memory (largest peak `flex_pca_blobs` 3.97 GiB, `cont_refine3D_1jxy`
  3.46 GiB). The gates of Phase 2 on their first M2 run: fcc 0 of 220 frames
  with fringes lost (control 0.145), rotation errors fcc 3.99, 3.83 and 3.75
  degrees, alloy 5.34, 5.71 and 6.68, wurtzite 1.52, 1.24 and 1.21, each
  under its limit; map correlations 0.987, 0.975, 0.970.
- `lib_reconstruction`, 12 of 6 171: every one "fraction cFAR: default plot
  retained". The laptop has no ghostscript, gnuplot or ImageMagick. Class 2,
  the machine; CI installs them.
- `lib_polar_matching`, 1 of 1 973: "the GPU matching device takes the pass"
  in "rows of 4200 references". The device is refused by size: the rows and
  one chunk take 826 MB, the node's work share is 716 MB. The failure of the
  macOS runner (358 MB there), reproduced.
- `mlx` (196 s under CTest, deadline 300 s) and `test=gpu_route mlx=yes`, 3 of
  3 541:
  - "a small share (mlx=yes|auto): 1 sharers leave a share that holds a solve
    at a padded box of 216" (`simple_gpu_lifetime_tester.f90`): the test
    divides the node's device until a share falls under 448 MiB and needs
    three sharers or more; here the device is under two such shares.
  - "hhcnn: the charge recorded is the step's"
    (`simple_hhcnn_device_tester.f90`): the test expects the charge of a
    step on its whole batch; the device tiled the step, as it is written to
    when the batch does not fit, and recorded the tile's charge. The volume
    network's step fits and passes.
- The class of the three device failures: each fixture takes its budget from
  the node (`gpu%memory_bytes()`) and asserts what holds only on a larger
  one, while the code does what it is written to do on a small one (refuses
  by size, tiles, reports one share). A defect of the tests, of decision
  23's kind: the result follows the machine, not the code. The repair is a
  budget the test plants from the case's own need, as the fit test beside
  "rows of 4200 references" does, with the small node as a case of its own.
  Not started.
- Not run on the laptop: the 20-seed profiles, Debug, `mlx=no`.

The three device tests, 2026-12-30 (patch
`.codex/review/nightly_triage/device_tests_budget.patch`, applied to the
checkout 2026-12-31, unstaged, at head `d20a54a3e`): three testers and one
line of the test policy's section 2.1. The runs below are of base
`1c171c17a`. At the head with the patch (M5 scratch tree, Release, MLX,
2026-12-31): static gate and fast gate 15/15, `gpu_route mlx=yes` 3600 of
3600, `matching device matrix` 360 of 360, on the M5's own device; the
planted laptop device was not repeated at the head.

- `run_gpu_match` (`simple_polarft_mlx_tester.f90`) and `test_memory`
  (`simple_hhcnn_device_tester.f90`) take the node's device or, where that is
  smaller, one whose work share is the case's need: the planner's estimate
  of the pass (`match_work_bytes`), and the charge of a step on the whole
  batch with the weights. `test_memory` now also asserts that the step ran
  as one tile.
- `test_master_pass_small_share` (`simple_gpu_lifetime_tester.f90`) opens the
  real device through the pass and cannot plant one: where the device holds
  fewer than three shares of the planted size it says so and returns. The
  check that such a share holds a solve at a padded box of 104 stays.
- Shown on the M5 scratch tree (Release, MLX on Metal), the laptop not
  answering: the laptop's device, 5 726 633 984 bytes, written in place of
  the node's in the three tests.
  | Tests | Node | `gpu_route mlx=yes` | `matching device matrix` |
  |---|---|---|---|
  | patched | the M5's | 3584 of 3584 | 360 of 360 |
  | patched | the laptop's, planted | 3541 of 3541 | 360 of 360 |
  | unpatched | the laptop's, planted | 3538 of 3541 | 350 of 351 |
  The unpatched row gives the laptop's four failures with its numbers (826 MB
  against 716 MB, one sharer at 216, the step's peak 319 MB). With the patch
  and the laptop's device the step is one tile (peak 631 MB of 851 MB
  charged) and the 4200 references run with a peak of 0.30 of the work
  share. A planted share of 16 MiB fails the check that stays ("19 sharers
  leave a share that holds a solve at a padded box of 88").
- The static gate passes and the fast gate is 15/15 on the scratch tree.
  Not run: the laptop itself, Linux, CUDA, the CI runner (358 MB work
  share there; the planted device is the same arithmetic).

### CI follow-up, 2026-12-31

- The Ubuntu push at `711f43590` and the nightly and GUI builds at
  `fea01481d` stopped at the same CTF negative control. The two ways of
  grouping a spectrum can round to identical bits. Both still have to agree
  with the blocked sum to the original tolerance. A separate row with
  unit model values puts −1 and 2⁻⁵⁶ on opposite sides of the midpoint.
  Two chunks cancel the leading 1 against −1 first. Three lose the small
  term in the middle chunk. The serial and forced-team bit checks stand.
- The macOS nightly at `fea01481d` predates the matching matrix repair in
  `3056f3c42`. Its other failure was the `mlx` deadline during the large
  projector case. The planted polar calculator left both thread counts at
  one. Its destructor now restores both, so the projector can use the eight
  threads CTest gives it. The projector also reuses one bank and one
  reference transform, and releases the cubes before projecting the volume.
  The maintainer approved 600 seconds for `mlx` on macOS. Other platforms
  keep 300 seconds. All cases and numerical limits stand.
- Local macOS Release verification passed the static gate, all 15 fast
  suites and the CTF and polar reference suites at 1, 2, 4 and 8 threads.
  Before the repair, both thread restoration checks failed. Removing the
  small term failed the new CTF check. The matching matrix on `711f43590`
  passed 360 checks. With the changes, CTest `mlx` passed in 124 s.
  In paired `mlx=yes` runs the projector went from 55.16 to 15.61 s
  (136 checks) and the full suite from 172 to 120 s (3,600 checks).
  Linux and the hosted runners remain unverified.
