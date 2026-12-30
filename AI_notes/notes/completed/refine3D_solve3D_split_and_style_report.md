# Report: the first run of the split (Phases 0 to 2)

Run `split_and_style`, unattended on the M5, 2026-12-22, on `27dd9feba` with mlx-fortran `ef1a105`. Nothing is
committed: the change is the working tree, and the driver's diffs are `review/phase_0.diff` to `phase_2.diff` under
`~/agent_runs/split_and_style`. The whole change against the base is `scratch/keep/split.patch` there. The
[plan](refine3D_solve3D_split_and_style.md)'s Progress section has the detail and the log paths.

**In one paragraph.** Every identity comparison held. At one thread with `mlx=no` the three-state `refine3D` over two parts, `simulated_workflow suite=6vxx` and the distributed streptavidin `solve3D` (eight stages, 107 iterations) are byte-identical to the base in every compared payload. On the card the candidate repeats every recorded result of the base through stage 4 on beta-galactosidase and streptavidin; beyond the map symmetrization the base does not repeat itself, so nothing can be asked there. The split took `rec3D_master_exec` from 2274 lines to 36, `refine3D_exec` from 971 to 25, `distr_execute_iteration` from 344 to 125, `distr_initialize` from 219 to 93 and `inmem_execute_iteration` from 160 to 104; the longest routine it made is 142 lines. The three streptavidin time pairs on the card hold the bound set from the base's spread, by a small margin (candidate median 64.19 s against 61.13 + 3.47 s), and through stages 1 to 4, where both do the same work, the candidate takes the base's time (34.88 against 34.81 s). Not validated: Linux, gfortran before 16, CUDA, and the paths no case ran (the atomicity prior, a state weight set, the add-on's frozen sets, the classic and continuous search modes, an empty partition), for which the evidence is a statement-by-statement comparison with the original text.

## What changed, by phase

| Phase | Diff | Files | What |
| --- | --- | --- | --- |
| 0 | `review/phase_0.diff` | 1 | the plan's Progress entry: the base's build, section 1's table measured again, the base's cases started |
| 1 | `review/phase_1.diff` | 23 (7 new) | `rec3D_master_exec` becomes the type `rec3D_master` in the new module `simple_rec3D_master` with five submodules and a tester; `simple_rec3D_exec.f90` keeps the worker; three importers, two suite files, eight policies, one guide |
| 2 | `review/phase_2.diff` | 13 (7 new, this report among them) | `refine3D_exec` becomes the type `strategy3D_matcher` in its own module with five submodules and a tester; the three iteration routines of `simple_refine3D_strategy.f90` are cut into steps; two suite files; the notes' index |

The lengths of section 1's rows, lines with contained procedures counted, by one tool before and after:

| Routine | Before | After | Where its text went |
| --- | --- | --- | --- |
| `rec3D_master_exec` | 2274 (43 contained) | 36 | 53 bound procedures of `rec3D_master`, the longest 142 lines |
| `refine3D_exec` | 971 (16 contained) | 25 | 25 bound procedures of `strategy3D_matcher`, the longest 126 lines (the benchmark writer) |
| `distr_execute_iteration` | 344 | 125 | seven steps in the same file |
| `distr_initialize` | 219 | 93 | two steps |
| `inmem_execute_iteration` | 160 | 104 | two steps; three helpers shared with the distributed iteration |

The other four rows of section 1 (`exec_solve3D`, `exec_solve3D_cavgs`, `exec_refine3D_states_cavgs`,
`exec_classify3D_refs`) are the later run's and were not touched.

## Evidence against the base

All comparisons are base (`scratch/keep/frozen/base`) against the final tree (`scratch/keep/frozen/p2`), whose
executables differ. Log paths are under `~/agent_runs/split_and_style/scratch`.

| Check | Result | Where |
| --- | --- | --- |
| Three-state `refine3D`, `nparts=2`, one thread, after each of the five edits and on Phase 1's end | identical each time: 113 payloads compared, none differing | `keep/runs/{s1,s2,p1,m1,m2,i1}_ms.cmp/verdict.txt` |
| `simulated_workflow suite=6vxx`, one thread | identical at Phase 1's end and on the final tree: 189 declared files the same, none differing | `keep/runs/p1_6vxx.cmp`, `keep/runs/p2_6vxx.cmp` |
| Streptavidin `solve3D`, `nparts=2`, one thread | identical on the final tree: 144 payloads compared (31 maps, the FSC files, the sigma2 state, the project's `ptcl3D`, `cls3D` and `out` records), none differing | `keep/runs/p2_strep_np2.cmp` |
| Card records, `mlx=yes`, layout G3 | the candidate repeats every recorded result of the base through stage 4's iterations: beta-galactosidase 2440 records over 68 iterations, streptavidin 2568 records over 72 iterations in each of three pairs | `keep/runs/card_*`, `keep/runs/time_*`, `keep/runs/card_cmp.txt` |
| Statement comparison with the original text, prefix removed | only the declared differences | `keep/split/verify_move.out`, `verify_matcher.out`, `verify_iteration.out` |
| Builds: Release with MLX, Debug with MLX, Release without MLX, each with the fast gate | pass, 15 of 15, no warning | `builds/wt_rel_mlx.logs`, `wt_dbg_mlx.logs`, `wt_rel_cpu.logs` |
| `unit_reconstruction`, `unit_pftc_align2D3D`, `unit_cart_align3D` | pass | `p2_unit/*/run.log` |
| `lib_reconstruction` (Phase 1's tree), `lib_polar_matching` (final) | `lib_polar_matching` passes on base and candidate alike (7 suites, 1769 assertions); `lib_reconstruction` is the same on both, 14 of 16 suites, the two failures being the plot assertion that fails here at any commit | `p1_lib/`, `p2_lib/` |
| `scripts/check_tree.sh` | passes; 2111 findings left in the ledger as at the start, none in a new file | `logs/p2_check_tree.log` |

**The card records beyond stage 4.** From the reconstruction that follows the map symmetrization at the end of
stage 4, the candidate's records differ from the base's. So do the base's own: its three streptavidin runs differ
from each other at that same record (cFAR 0.1918, 0.1854, 0.2033), and its two beta-galactosidase runs do
(0.4242, 0.2698). This is what the phase notes say of the base and is not the split's. The one-thread CPU cases
above run the same stages, symmetrization included, and are identical to their end.

**Time.** Streptavidin on the card, layout G3, base and candidate in turn, each run after the machine's load fell
under 3 (`keep/runs/card_block.txt`):

| | Run 1 | Run 2 | Run 3 | Median |
| --- | --- | --- | --- | --- |
| Base, wall (s) | 62.72 | 59.25 | 61.13 | 61.13 |
| Candidate, wall (s) | 65.39 | 61.84 | 64.19 | 64.19 |
| Base, stages 1 to 4 (s) | 35.33 | 33.86 | 35.24 | 35.24 |
| Candidate, stages 1 to 4 (s) | 34.63 | 35.01 | 35.00 | 35.00 |
| Iterations, base / candidate | 103 / 109 | 100 / 102 | 100 / 106 | |

The bound was written down before a candidate's time was in: with s the base's spread (3.47 s), the candidate's
median at most the base's plus s (64.60) and its slowest at most the base's slowest plus s (66.19). Both hold, by
0.4 and 0.8 s. The candidate's whole runs are 2.6 to 3.1 s longer because they ran 2 to 6 more iterations after
stage 4, where no two runs do the same work. Through stages 1 to 4, where they do, the candidate takes the base's
time (mean 34.88 against 34.81 s). Beta-galactosidase, one pair: 99.78 s (109 iterations) against 92.40 s (105).
Whether the candidate's iteration counts after stage 4 sit above the base's by chance cannot be told from three
runs; the one-thread comparisons say the logic there is unchanged.

**Not validated.** Linux, and gfortran before 16 (the code is written for its submodule linkage, not linked with
it). CUDA. The paths no case ran: the atomicity prior, a state weight set (`m_estimator=flex`),
`solve3D_addon`'s frozen sets, `refine=shc`, `cont` and `sigma`, an empty partition; for these the evidence is the
statement comparison. The shared-memory streptavidin case and the four programs of the other commanders are the
later run's. Phase 0 of this run did not repeat the base's cases (fast form).

## Decisions taken under delegation

Decisions 1 to 9 were built as written (ruling R1); of them this run exercised 2, 3 (for the master and the matcher),
4 and 10. They are listed in the plan's section 3; none needed changing. Set by the run, each with its reason in
the plan's Progress:

1. **Homes and names.** `simple_rec3D_master` is a new module (type `rec3D_master`, submodules `_assembly`,
   `_chain`, `_atomic`, `_halves`, `_products`). The matcher's type `strategy3D_matcher` stays in
   `simple_strategy3D_matcher` (submodules `_setup`, `_pipeline`, `_search`, `_output`, `_bench`). Both entries
   keep their names and arguments.
2. **State.** Every local variable of the two hosts became a component, also those one step alone uses, so that
   each cut was a move of text. Making the single-step ones locals is a small later edit.
3. **One move for the master's four subjects** instead of four, because their procedures call each other.
4. **What moved with the master:** its bench record and writer, the transfer-step constants, the half-job type.
   `simple_rec3D_exec` exports four helpers it now shares with the master.
5. **The hot loop** stays one procedure with its region unchanged; the per-particle calls are by name, not bound.
6. **Imports.** The master's new files have import lists written from the compiler's module files, each name from
   its declaring module. The matcher's submodules take the parent's unchanged imports, so its three bare imports
   stay in the ledger for Phase 6.
7. **Testers.** `PCG master` in `unit_reconstruction` (29 checks) and `refine3D pass` in `unit_pftc_align2D3D`
   (21 checks); each fails on a planted wrong expectation.
8. **The time bound and the card records' reading**, as above; the wait for a quiet machine capped at 240 s.

## Deviations from the plan and the phase notes

- The base's dependency cache holds the pinned MLX install: the build would otherwise have downloaded it.
- Phase 1's four subjects in one move (decision 3 above).
- The master's two argument-size checks run before the device opens; in the matcher `converged` is set and
  `orientation` killed a few statements earlier or later than before. Order only; no result.
- The card records' bound: my first reading cut four records too late, after the post-symmetrization
  reconstruction, and showed a difference. The bound was moved to the symmetrization line, where the phase notes
  put it, and the base was shown to differ from itself from there on. Nothing was rerun to pass.
- The base's streptavidin case of Phase 0 was left running across Phase 1's end, as the phase notes arrange.
- No step was put back.

## Header contracts

No header line went to a policy. The nine-line contract above `rec3D_master_exec` and the four-line solve contract
of the old file are the six-line file header of `simple_rec3D_master.f90` and the entry's three-line header.
Moved procedures keep their comments, some longer than three lines; those are old text and Phase 7's.

## Defects found in the base, not fixed

- `src/main/ui/simple_ui_visibility_tester.f90:152`: `'input' is used uninitialized`, the only compiler warning.
- On the card a build does not repeat itself from the reconstruction after stage 4's map symmetrization (above).
- `distr_execute_iteration` held a local, `fname_vol`, that was only killed; it went with the cut.

## Left open for the maintainer

- **A component beside its object.** The master's half jobs and a pair's maps are passed beside the master
  object, as they were passed beside the host routine. Each callee reaches them through its dummy alone, which
  Fortran allows, but the Fortran policy lists the form as a trap. Removing it means addressing the two jobs by
  index: a rewrite of the half jobs' signatures, not done in the fast form.
- **Pages and skills that still name `simple_rec3D_exec.f90` for the master**, outside this run's folders:
  `docs/algorithms/` `automasking.md`, `sampling_and_fractional_updates.md`, `nonuniform_filtering.md`,
  `postprocessing.md`, `reconstruction.md`, `refine3d.md`, `single/atomicity_prior.md`; and the skills below.
- **The generated indexes** under `AI_notes/specification/` were not regenerated (the plan's Phase 8).
- **The patch check.** `split.patch` was checked against the base with `patch -p1 --dry-run`: the run's hook
  refuses git's apply command, also with its check flag.
- **The ledger** is untouched; `scripts/house/check.py --lower` is the maintainer's.

## Proposed skill edits, not applied

- `simple-main-strategies-parallelization`: the PCG master is `rec3D_master_exec` in `simple_rec3D_master.f90`,
  on the type `rec3D_master` with submodules by subject; "Where to start" names `simple_rec3D_exec.f90` for the
  worker and `simple_rec3D_master*.f90` for the master; the iteration's order paragraph can name the steps
  (`draw_iteration_sample`, `run_iteration_parts`, `assemble_distr_iteration`, `commit_iteration_sigma2`); under
  Tests, `unit_reconstruction suite=pcg_master` tests the master's population counts, still no test runs an assembly.
- `simple-main-strategies-search`: `refine3D_exec` is the entry of the pass object `strategy3D_matcher`, whose
  steps are in `simple_strategy3D_matcher_{setup,pipeline,search,output,bench}.f90`. The rule on the particle loop
  becomes: the loop's private variables are locals of `search_batches`; `choose_and_run_strategy` is called by name
  and reaches the pass through `self`, which the team shares, so a per-particle object is its local. Tests:
  `unit_pftc_align2D3D suite=refine3d_pass`.
- `simple-main-strategies`: the probability table is a component of the 3D pass object, which is a local of
  `refine3D_exec`.
- `simple-refine3d` (and its `refine3d-code-map.md`, `volume-postprocessing.md`), `simple-main-volume`,
  `simple-frac-update-trailing` (and `frac-update-contract.md`), `simple-nonuniform-regularization` (and its map),
  `simple-solve3d-importance-sampling` (and `coupling-map.md`), `simple-main-nano`: the master's file is
  `simple_rec3D_master.f90`.
- `simple-modern-fortran`, a trap worth a line: a variable named in an OpenMP clause cannot be a component, so
  when a routine's state becomes a type the loop's private variables stay locals of the procedure that holds the
  region.

## Commit message

```
Split the PCG master, the 3D matcher and the refine3D iteration into steps

rec3D_master_exec (2274 lines, 43 contained procedures) is now a 36-line
entry of the new module simple_rec3D_master: the assembly's state is the
type rec3D_master, its steps bound procedures in submodules for the
assembly, the trailing chain, the atomicity prior, the half jobs and the
products. refine3D_exec (971 lines, 16 contained) is a 25-line entry on
the type strategy3D_matcher, with submodules for the setup, the pipeline,
the search, the outputs and the bench records; the batch loop's parallel
region is unchanged and its per-particle calls are by name.
distr_execute_iteration, distr_initialize and inmem_execute_iteration are
cut into steps, with what the two iterations share written once.

No result changes: the three-state refine3D, 6vxx and the distributed
streptavidin solve3D are byte-identical to the base at one thread, and the
card records equal the base's through stage 4. New suites: unit_reconstruction
suite=pcg_master, unit_pftc_align2D3D suite=refine3d_pass.

Review-before-push: the entry points moved between modules (rec3D_master_exec,
rec_assemble_bench and its writer now come from simple_rec3D_master), and
simple_rec3D_exec exports four more helpers; the half jobs are still passed
beside the master object, which the Fortran policy lists as a trap; seven
docs/ pages and twelve skill files still name simple_rec3D_exec.f90 for the
master; not built on Linux or with gfortran before 16.
```
