# Split the long refine3D and solve3D routines, and clear the style ledger

Status, 2026-12-22: planned, not launched. An unattended run on the M5 (`split_and_style`). Written against
`0360015ee`; the run takes master's head at launch and records it. Depends on: the state lanes (`86655d64e`) and the
focus mask (`6654aece7`), both on master. No other run edits these files.

Two runs since 2026-12-22 (decision 10): the first does Phases 0 to 2 only, in their fast form, so that the maintainer's
GPU work can start on the split code. Phases 3 to 8 are a later run with a Phase 0 of their own.

## 1. Why

Measured on `0360015ee`, contained procedures counted:

| Routine | Lines | Own body | Contained procedures |
| --- | --- | --- | --- |
| `rec3D_master_exec` | 2274 | 739 | 42 |
| `exec_solve3D` | 1666 | 631 | 31 |
| `refine3D_exec` | 971 | 408 | 16 |
| `exec_solve3D_cavgs` | 559 | 370 | 9 |
| `exec_refine3D_states_cavgs` | 444 | 129 | 12 |
| `exec_classify3D_refs` | 379 | 93 | 14 |
| `distr_execute_iteration` | 344 | 344 | 0 |

The contained procedures share their host's variables, so none can be tested alone or read without the whole.
`simple_solve3D_utils` calls commanders by `execute`, and the solve3D body sits in a commander module, where no other
workflow can run it.

The style ledger holds 2111 findings in about 590 files:

| Rule | Findings | Files | Where most are |
| --- | --- | --- | --- |
| `file_header` (lines beyond the sixth) | 1094 | 120 | stream 579, commanders 182, utils 106 |
| `use_only` | 807 | 484 | utils, commanders, strategies |
| `visibility` | 108 | 108 | commanders 37, ui 34 |
| `goto` | 34 | 1 | the L-BFGS-B solver |
| `public_attribute`, `block`, `char_constructor` | 68 | 26 | stream state, commanders, flex |

A quarter of the bare imports (202) take `simple_core_module_api` whole. Each makes a file rebuild when anything that
umbrella re-exports changes.

## 2. Contract

- No result changes on any route, and no program, key, default, printed line or output file changes.
- `refine3D` and `solve3D` are not slower than the base beyond the base's own spread.
- Every parallel region keeps its schedule, clauses and loop bodies. Only the initial thread calls mlx-fortran.
- A project file has the same bytes at the end of a run as the base's. Phase 5 may write it fewer times, never more.
- Every phase leaves a tree that builds and passes the gate.

## 3. Decisions

Proposed 2026-12-22, for the maintainer to confirm or change before launch.

1. One run, structure first, style last. The new modules then follow the rules from the start, and no file is styled
   and then cut up.
2. A split routine becomes one type that holds the run's state, with its steps as bound procedures in submodules by
   subject. A type is not made for a step without state. `params` and `build` stay the caller's, by pointer. No
   `parameters`, `cmdline` or stage is a plain component.
3. Homes: the PCG master stays in `strategies/parallelization`, the matcher in `strategies/search`, and the solve3D
   bodies go to `src/main/solve`. Commanders keep `execute` and call `run_solve3D`, `run_solve3D_cavgs` and
   `run_refine3D`; workflows call the same entries, not commanders.
4. Length: no commander routine of the table above over 150 lines, and no other routine of the split code over 200
   (guessed; 150 is the layering policy's figure). A longer one stays only with its reason in Progress.
5. A new check, `routine_length`, counts lines over 150 in production routines, contained procedures included, with
   ledger entries, so a count may only fall. The project settings bar an agent from `scripts/house_ledger.txt`: the
   run does not write it. The check comes as a patch of its own with its ledger lines, and the maintainer applies it and
   lowers the other counts with `python3 scripts/house/check.py --lower`.
6. An import names the module that declares the name, not an umbrella. Where an umbrella has no user left it is
   deleted. The umbrellas' own bare imports stay in the ledger as long as the umbrella lives.
7. Import lists are written by a tool from the compiler's module files and proved by the object code (section 5). The
   tool is a scratch program of the run, not a new script of the repository. The hand-over carries it, so that the lists
   are made again on master instead of being merged.
8. A header line beyond the sixth goes to the policy that owns the contract when it states one not written there, and
   is deleted otherwise. Each moved contract is listed in the report. Nothing goes into a skill.
9. The L-BFGS-B solver keeps its `goto`s: a transcription of a published code.

10. (2026-12-22, after Hans: "Can we rush through this mechanical refactor fast here on the M5 so I can proceed with my
   GPU optimization?") The first run splits the three files that hold the GPU route, `simple_rec3D_exec`,
   `simple_refine3D_strategy` and `simple_strategy3D_matcher`, and nothing else. It edits only
   `src/main/strategies/parallelization` and `src/main/strategies/search`, so work in `mlx`, `pftc` and `volume` goes on
   beside it. Its checks are section 5's fast form. Style findings of old code stay; new files have none.

Defaults taken without a question: the names `rec3D_master`, `solve3D_run` and `solve3D_cavgs_run` for the types.

## 4. Not in this plan

- The probability tables' long fills (`simple_eul_prob_tab*`): hot loops, kept fused on purpose.
- `exec_trajectory_solve3D` and the rest of SINGLE, the 2D workflows, the stream stages, the students: their style
  findings are cleared, their routines are not split.
- `simple_flex_tree_strategy.f90` and its folder, which another developer owns; `src/extlibs`.
- The preprocessing family's four patterns, the routers that set or choose by keys, and the front doors' project
  write (layering policy, section 8).
- `scripts/house`: shared with two other repositories.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 1 to 4 | identical | identity set at one thread, card records, suites |
| 5 | identical results, fewer project writes | as above, and the counted reads and writes |
| 6 | identical object code | object comparison, builds |
| 7 | comments and exports | code without comments unchanged, builds, suites |

**Identity set**, `mlx=no`, one thread, seed fixed, `test=identity` against the base: `simulated_workflow suite=6vxx`;
streptavidin `solve3D` in shared memory and with `nparts=2`; the three-state `refine3D` with `nparts=2`; one
`solve3D_cavgs`, one `solve3D_addon`, one `classify3D_refs` and one `refine3D_states_cavgs`. Three of them took 21, 56
and 3 minutes (6vxx, `nparts=2`, three states; measured 2026-12-22); the cases run side by side. Phase 0 runs the set
twice on the base; what the base does not repeat is excluded there and never later.

**The fast form** (Phases 0 to 2, decision 10). After each subject moved: build, fast gate, the three-state case. At a
phase's end: `6vxx` and the three builds. Once, on the final tree: streptavidin with `nparts=2`, the card records, and
three pairs of streptavidin on the card for the time. The base runs each case once: its repeats were byte-identical in
`gpu_whole_run_flow`; a difference is first checked by repeating the base. The shared-memory streptavidin case and the
four programs of the other commanders wait for the later run.

**Card records**, `mlx=yes`: two runs of one seed repeat every recorded number through stage 4 (measured in
`gpu_whole_run_flow`). The candidate has to equal the base there on beta-galactosidase and streptavidin.

**Time**: S1 (beta-galactosidase), S2 (streptavidin) and S6 (three states) of `gpu_whole_run_flow`, base and candidate
interleaved, three runs each. The bound is the base's own spread, from Phase 0, frozen before Phase 1.

**Object comparison** (untested, so Phase 0 tries it): base and candidate sources are compiled with the same flags and
with line markers that give the code after the imports its old line numbers. The objects have to be equal byte for byte.
A planted changed name and a planted overridden intrinsic have to be caught. If line markers do not give equal objects
on unchanged code, the comparison is made on the compiler's parse-tree dump instead.

## 6. Rules and stops

- Per edit: build, fast gate. Per phase: Release with MLX, Debug with MLX, Release without MLX, each with its gate, and
  the suites of the areas touched. A new submodule procedure is linked with gfortran 14 in mind (`submodule_linkage`).
- A new type gets its tester as a sub-suite of an existing area: at least the empty case, `kill` twice, and one step
  that could not be tested before.
- A step that cannot be made identical is put back as it was and recorded. A comparison is never rerun until it passes.
- A defect found in the base is recorded, not fixed, unless the split cannot be made without it.
- No comment cites this plan. No new key, environment variable or CTest entry.
- Stops: a result that differs and cannot be explained; a change that needs `mlx-fortran`; a decision of section 3 the
  code makes impossible; disk below the run's floor.
- No ruling may waive: the identity set in Phases 1 to 5, the object comparison in Phase 6, the three builds.

Before launch: about 40 GB free on the data volume, the floor of the last run here (32 GB on 2026-12-22).

## 7. Phases

- **Phase 0, the base, fast form.** The Release build with MLX and its gate; the base's `6vxx`, three-state and
  streptavidin `nparts=2` cases started in the background; section 1's table for the three files.
  Exit: the build passes, the cases run, the table is in Progress. Phase 1 does not wait for the cases.
- **Phase 0 of the later run.** The three builds with their gates; the identity set twice; the card records twice; the time
  block; the length and ledger tables again on this base; the reads and writes of the project counted per iteration;
  the import tool and the object comparison tried on ten files of different kinds, one of them with a renamed import and
  one with operators.
  Exit: the exclusions and time bounds are frozen, and the ten files give equal objects with both plants caught.
- **Phase 1, the PCG master.** `rec3D_master_exec` becomes `rec3D_master` with submodules for the trailing chain, the
  atomic prior, the half jobs, and the final and diagnostic products. `simple_trail_chain_manifest` and
  `simple_rec_trail_store` are looked at first: what they own already is called, not copied.
  Exit: decision 4 holds for the module; the fast form's checks, `unit_reconstruction` and `lib_reconstruction` pass.
- **Phase 2, the matcher and the iteration.** `refine3D_exec`, `distr_initialize`, `distr_execute_iteration` and
  `inmem_execute_iteration`. The benchmark writer leaves the matcher. What the two iterations share is written once.
  Exit: as Phase 1, with `unit_cart_align3D`, `unit_pftc_align2D3D` and `lib_polar_matching`; the fast form's final
  checks; the report, the diff against the base and a commit message.
- **Phase 3, solve3D.** The bodies of `exec_solve3D` and `exec_solve3D_cavgs` move to `src/main/solve`, the add-on's
  steps to a submodule of their own. `run_refine3D` and the entries for selection and reprojection are made, and
  `simple_solve3D_utils` stops calling commanders for them.
  Exit: as Phase 1; the frozen upward import of `simple_solve3d_utils` is gone; `solve3D_addon` passes.
- **Phase 4, the refine3D commanders.** `exec_refine3D_states_cavgs`, `exec_classify3D_refs`,
  `run_refine3D_state_sweep`, `exec_refine3D_workflow`. Bodies go to strategy routines; the upward import of
  `simple_refine3d_flex_init` goes if its commander body can move. `routine_length` is written, in a copy of the tree.
  Exit: as Phase 1; in the copy `routine_length` catches a planted long routine and passes with its ledger lines.
- **Phase 5, the project writes.** The PCG master's field write beyond the policy's count, and the add-on's three full
  rewrites. Each is removed only where no reader needs the file in between, shown by the readers' list.
  Exit: identity set; counts before and after in Progress; section 8 of the layering policy and `refine3D_policy.md`
  say what the code does.
- **Phase 6, the imports.** Folder by folder from the foundation up, the split code included. Then the umbrellas
  without users are deleted, and the time of a rebuild after touching `simple_defs` and `simple_image` is measured
  against the base.
  Exit: `use_only` finds only the umbrellas that remain; every object equal, or its file put back and listed.
- **Phase 7, the other rules.** `visibility`, `public_attribute`, `block` and `char_constructor` to zero;
  `file_header` to zero, with each long header read against its policy before a line goes.
  Exit: the checks find `goto` and the umbrellas of Phase 6 only; the code without comments is unchanged in the files
  edited for headers alone.
- **Phase 8, verification and hand-over.** Identity set, card records, time block and every suite on the final tree.
  The report `refine3D_solve3D_split_and_style_report.md`; two diffs, structure (Phases 1 to 5) and style (6 and 7);
  the patch of `routine_length`; the import tool with its command; what is not validated (Linux and CUDA unless seen); a
  commit message for each.
  Exit: the report and both diffs exist, and the style diff made again by the tool on the structure diff is the same.

### File table

A file the work needs beyond these rows gets a row first, with its reason in Progress.

| File | What | Phases |
| --- | --- | --- |
| `src/main/strategies/parallelization/` | the master, the refine3D strategy, new modules, style | 1 2 3 4 5 6 7 |
| `src/main/strategies/search/` | the matcher, style | 2 6 7 |
| `src/main/solve/` | the solve3D bodies, the utilities, style | 3 4 5 6 7 |
| `src/main/commanders/simple/` | thin commanders, style | 2 3 4 5 6 7 |
| `src/main/volume/` | the chain's owners, if needed; style | 1 5 6 7 |
| `src/main/refine3D/` | the flex start, if needed | 4 6 7 |
| `src/` | imports, exports, headers; testers of the split code | 1 2 3 4 5 6 7 |
| `production/` | imports, exports, headers | 6 7 |
| `scripts/house_profile.py` | frozen imports that are gone | 3 4 |
| `AI_notes/policies/` | contracts moved or corrected | 1 2 3 4 5 6 7 |
| `AI_notes/guides/how2port_to_gpu.md` | its link to the assembly, which moved | 1 2 |
| `AI_notes/specification/fortran-indexes/` | regenerated | 8 |
| `AI_notes/notes/` | this note, its report, the index | 0 1 2 3 4 5 6 7 8 |

## Progress

(one entry per phase, written by the run)

### Phase 0, the base, fast form (2026-12-22, the M5, run `split_and_style`)

Paths below are under the run directory `~/agent_runs/split_and_style` (ROOT); K is `ROOT/scratch/keep`.

**Base.** `27dd9feba` (master at launch) with the two launch differences, both notes
(`AI_notes/notes/README.md` and this plan; `K/launch_differences.diff`). The plan's dependencies `86655d64e` and
`6654aece7` are ancestors of it. mlx-fortran `ef1a105` (`K/src_mlxf`). gfortran 16.2.0 (Homebrew), CMake 4.5.1,
30 cores. Load at start 7.9, 9 to 12 while the cases ran beside other work on the machine. 97 GB free at start
(floor 40 GB). No other run's driver was alive.

**Rulings applied.** R1: decisions 1 to 9 are taken as written. R2: the base is the copy's HEAD, not pinned, and
master is not followed. R3: the file table guides. R4: every script of the run that starts a build, a test or a
program checks first that `split_and_style`'s driver is the only one alive (`K/tools/r1_check.sh`), and
`~/src/SIMPLE` is only read. R5: the thread variables of the identity cases are set by the run's scripts, none by
the repository. R6: Phases 0 to 2 in the fast form (decision 10).

**Build.** Release with MLX from `K/src_base` (`git archive HEAD` plus the launch differences), tree
`scratch/builds/base_rel_mlx`: configured in 10 s, built in 51 s, installed, fast gate 15 of 15 passed (exit 0).
Logs: `scratch/builds/base_rel_mlx.logs/` (`times.txt`, `configure.log`, `make.log`, `fast_gate_1.log`). The install
is frozen as `K/frozen/base` (`simple_private_exec` md5 `e771649ceb81d1747235085a5d4af898`).

**The table of section 1 on this base**, by `K/tools/routine_lengths.py` (lines from a routine's statement to its end
statement; own body: up to and including `contains`; interface blocks skipped). The whole list is
`K/p0_routine_lengths.tsv`. These numbers count from here on.

| Routine | File | Lines | Own body | Contained | Longest contained |
| --- | --- | --- | --- | --- | --- |
| `rec3D_master_exec` | `simple_rec3D_exec` | 2274 | 736 | 43 | `reduce_solve_state_pair` 140 |
| `refine3D_exec` | `simple_strategy3D_matcher` | 971 | 406 | 16 | `write_bench_file` 123 |
| `distr_execute_iteration` | `simple_refine3D_strategy` | 344 | 344 | 0 | |
| `distr_initialize` | `simple_refine3D_strategy` | 219 | 219 | 0 | |
| `rec3D_worker_exec` | `simple_rec3D_exec` | 176 | 104 | 2 | `accumulate_worker_state_half` 41 |
| `inmem_execute_iteration` | `simple_refine3D_strategy` | 160 | 160 | 0 | |

No other routine of the three files is over 150 lines (next: `stage_refine3D_local_references` 145). The three files
hold 3582, 2813 and 1062 lines. Since `0360015ee` only `simple_rec3D_exec.f90` changed, by three lines in
`rec3D_worker_exec`; the same tool on `0360015ee` gives 2274/736/43, 971/406/16 and 344 for section 1's first, third
and last rows, so the differences from section 1 (739 and 42; 408) are the counting method's, not master's.
`rec3D_worker_exec` is not named in Phase 1; whether it is split is Phase 1's decision under decision 4.

**The base's cases**, started 17:59 detached (`nohup`, a session of their own) by `K/tools/start_case.sh`, each
once, `mlx=no`, one thread a process, side by side:

| Case | Run folder | Command | PID file |
| --- | --- | --- | --- |
| three states | `K/runs/base_ms` | `K/tools/run_ms.sh base` (`SIMPLE_SEED=20260925`, `refine3D` with `nparts=2`) | `K/runs/base_ms.pid` |
| `6vxx` | `K/runs/base_6vxx` | `K/tools/run_id.sh base 6vxx` (`SIMPLE_SEED=1`) | `K/runs/base_6vxx.pid` |
| streptavidin, `nparts=2` | `K/runs/base_strep_np2` | `K/tools/run_id.sh base strep_np2` (`SIMPLE_SEED=1`) | `K/runs/base_strep_np2.pid` |

Each folder has `run_info.txt` (command, start, load, and at its end the status), `run.log` and `time.txt`;
`K/runs/<name>.out` ends with `exit <status>` when the case is over. Phase 1 looks at these first and starts a lost
case again with the same command on a new name.

**Comparisons from Phase 1 on** use `K/tools/identity_ms.sh`, `identity_strep.sh` and `identity_6vxx.sh`, taken from
`gpu_whole_run_flow` with their exclusions as they are and none added: MRC headers (the data after the header is
compared), the layout digest of `sigma2_state.bin` (bytes 121 to 128), timings and team sizes in the diagnostics
files, the run directory in provenance records and in the project's records (compared as `print_project_field`
prints `ptcl3D`, `cls3D` and `out`). The base's repeats were byte-identical under these in `gpu_whole_run_flow`;
this run did not repeat them (section 5, the fast form).

**Decisions taken.**
- The dependency cache of the base holds `~/src/SIMPLE/.deps/mlx/deps/{install,downloads}` besides `downloads`,
  `gtk` and `numerics`. The phase notes say to leave `mlx/` out, but since 2026-12-21 the build asks mlx-fortran
  for its own pinned MLX in that folder and would download and build it when it is missing; the run may not
  download. The clone `mlx/src` and the per-compiler builds were not copied.
- The object comparison and the import tool were not tried: the phase notes give them to the later run.

**Defect found in the base, not fixed.** One compiler warning in the Release build:
`src/main/ui/simple_ui_visibility_tester.f90:152`, `'input' is used uninitialized` (declared at line 148).

**Files changed.** This note.

**Exit.** The build passes: yes, with its gate. The cases run: yes; the three-state case ended with status 0
after 106 s (`K/runs/base_ms/run_info.txt`, `time.txt`), and `6vxx` and streptavidin were alive when the phase
ended, streptavidin at iteration 41. The table is in Progress: above. The static gate passes with 2111 findings
left in the ledger (`scratch/logs/p0_check_tree.log`).

### Phase 1, the PCG master (2026-12-22, the M5, run `split_and_style`)

Paths are under the run directory `~/agent_runs/split_and_style`; K is `scratch/keep`, D is
`src/main/strategies/parallelization`.

**What was done.** `rec3D_master_exec` (2274 lines, 43 contained procedures) is now a 36-line entry in the new
module `simple_rec3D_master`: it makes a `rec3D_master`, calls `new`, `assemble_state` for each state it is asked
for, `finish` and `kill`. The type holds what the routine's local variables held; `params`, `build`, `cline`, the
run's chain store and the master's GPU pass stay the caller's, by pointer. Its 53 bound procedures are in five
submodules:

| File | Lines | Holds |
| --- | --- | --- |
| `simple_rec3D_master.f90` | 661 | the type, the interfaces, the entry, the bench record and its writer |
| `simple_rec3D_master_assembly.f90` | 610 | `new`, `open_device`, `init_populations`, `assemble_state`, `begin_state`, `solve_base_pair`, `finish`, `kill`, the device loans and their traffic record |
| `simple_rec3D_master_chain.f90` | 281 | the trailing chain: the pair held or on disk, blend weights, halves, manifest |
| `simple_rec3D_master_atomic.f90` | 338 | the atomicity prior: the model beside `pdbfile`, the prior on a pair, its products |
| `simple_rec3D_master_halves.f90` | 776 | the half jobs: a pair's reduction, finalization, solves and finish; the frozen sets |
| `simple_rec3D_master_products.f90` | 674 | a state's curve, maps, NU filter, display and records; a final's pairs; the mask-corrected FSC |
| `simple_rec3D_master_tester.f90` | 102 | the new suite `PCG master` of `unit_reconstruction` |

`simple_rec3D_exec.f90` went from 3582 to 861 lines and keeps the worker, the accumulation, a state's support and
records and `commit_rec_states`. Section 1's first row is now 36 lines with no contained procedure; the longest
routine of the master's module is `reduce_solve_state_pair`, 142 lines, moved as it was (`K/p1_routine_lengths.tsv`).

**Which contained procedure touched which host variable** (`K/split/host_table.tsv`, by `K/split/analyse.py`).
Of the host's 123 local variables 62 were read or written by contained procedures, and the subjects share them:

| Subject | Procedures | Host variables they touch |
| --- | --- | --- |
| trailing chain | 9 | the store, the weight set and its identity, `chain_*`, the blend weights and scales, `rnrep`, `rnsmp`, `l_store`, `l_chain_in_store`, `l_has_updates`, the bench |
| atomicity prior | 8 (3 without state) | both half jobs, `atm_*`, the prior-free pair and `merged` |
| half jobs | 13 (1 without state) | both half jobs, the device, the pass, the thread counts, the support and its flags, the chain's weights and flags, the frozen sets, the provenances, `hm_diag`, `sphere_avg`, the kept pair, the bench |
| final and diagnostic products | 7 | `final_meas`, the support, the pairs, the file names, `hm_diag`, the FSC timers, `nu_device`, the bench |
| devices and empty states | 6 (1 without state) | the pass, `nu_device`, the kept pair, the traffic records, `l_frozen_rec` |
| the body alone | | 61: the outcome arrays, file names, flags of one step, timers |

`params` is touched by 30 of the 43, the bench by 14, the half jobs by the prior and the half jobs, the support by
the half jobs and the products, the chain's state by the chain and the half jobs. So the state is one type and the
cut is by subject in submodules, as decision 2 says; a type per subject would have passed the same variables around.

**How it was made, and the order.** By a scratch tool, not by hand (`K/split/`: `split_master.py`, `assemble1.py`,
`cut2.py`, `imports.py` with `modmap.py`, `verify_move.py`). Two edits, each with a build, the fast gate and the
three-state case:
1. The move: every contained procedure to its submodule with its text unchanged but for `self%` before a host
   name; the host's body stayed whole in the entry.
2. The cut: the body into `new`, the steps of a state and `finish` at statement boundaries; a `cycle` of the state
   loop became the step's `return` with `l_skip` set. Then by hand: the caller's `deliver_display` kept as state,
   `find_empty_states` writing its component, the chain pair's two flags and the NU window pointer as locals,
   four lines over 150 characters wrapped.

The phase notes ask for the four subjects one at a time. They went in one move because their procedures call each
other (`reduce_solve_state_pair` calls the prior, the corrected FSC and the diagnostics; the prior calls
`run_half_pair`), and a bound procedure cannot call one still contained in the host.

`simple_trail_chain_manifest` and `simple_rec_trail_store` were read first: the chain's procedures already call
their methods and copy nothing of theirs. `chain_manifest_valid` checks less than the manifest's own `compatible`
(no particle count, box or extent), so replacing it could discard a chain that is kept today: left as it is.

**Decisions taken.**
- Names: module `simple_rec3D_master`, submodules `_assembly`, `_chain`, `_atomic`, `_halves`, `_products`; steps
  `new`, `open_device`, `init_populations`, `assemble_state`, `begin_state`, `solve_base_pair`, `measure_state_fsc`,
  `write_state_maps`, `filter_state_maps`, `publish_state`, `close_state`, `finish`, `release_products`,
  `close_device`, `kill`. The entry keeps its name and arguments, so no caller's call changed, only three imports.
- `rec_assemble_bench`, `write_rec_assemble_bench` and the `REC_XFER_*` constants moved with the master, whose
  record they are; `distributed_half_job` too. `simple_rec3D_exec` now exports four helpers the master shares
  with it: `rec_raw_provenance`, `final_raw_file`, `build_rec_density_support`, `rec_density_support_enabled`.
- The entry's two argument checks (the sizes of `nu_align_lps` and `outcome`) now come before the device is
  opened instead of after: the order of two stops, no result.
- All 120 remaining variables are components, also those one step alone uses, so that the cut was a move of text.
  Making the single-step ones locals is a later, small edit.
- The half jobs and a pair's maps are still passed beside the master object, as they were passed beside the host.
  Each callee reaches them through its dummy alone (read for every one), which Fortran allows; the Fortran
  policy's trap against a component beside its object would need the jobs addressed by index. Not done here.
- Tester fixture: twelve particle rows with hand-counted populations; the empty object and `kill` twice;
  `full_state_half`, `count_full_state_half` and `count_first_time`, which no test could reach before. A planted
  wrong expectation fails with exit 1 (`scratch/p1_unit/pcg_master_plant.log`).
- Import lists of the new files were written by `imports.py` from the compiler's module files, each name from the
  module that declares it; `TINY` of `simple_defs`, which hides the intrinsic, is among them.

**Files changed** (23): the seven new files above; in D `simple_rec3D_exec.f90`, and the imports of
`simple_refine3D_strategy.f90`, `simple_rec3D_service.f90`, `simple_rec3D_service_tester.f90`; the suite in
`src/main/commanders/test/simple_commanders_test_class.f90` and `src/main/ui/simple_test/simple_test_ui_class.f90`;
eight policies that named the master's file (`3D/refine3D_policy.md`, `3D/reconstruct3D_policy.md`,
`3D/final_delivery_policy.md`, `3D/solve3D_addon_policy.md`, `3D/separate_alignment_...md`,
`NU/nonuniform_filtering_policy.md`, `importance_sampling_fractional_update_policy.md`, `fractionate_model_policy.md`);
`AI_notes/guides/how2port_to_gpu.md` (a new row of the file table: its link to the assembly, which the GPU work
follows); this note. Not edited, outside the run's folders: seven pages of `docs/algorithms/` and nine skill files
still name `simple_rec3D_exec.f90` for the master; the report lists them.

**Evidence.**
- The three-state case against the base (`K/tools/ms_check.sh`, compared by `identity_ms.sh`): the move, the cut
  and the final text each IDENTICAL, 113 payloads compared, none differing (`K/runs/s1_ms.cmp`, `s2_ms.cmp`,
  `p1_ms.cmp`, each with `verdict.txt` and `payload.txt`).
- That case runs neither the atomicity prior, a final, a frozen set nor a weight set. For those,
  `K/split/verify_move.py` compares every statement with the phase-start text, prefix off
  (`K/split/verify_move.out`): the 43 procedures are the same but for three result declarations, one local and
  `find_empty_states`; the body's 535 statements are in the steps but for the six `cycle` and one call.
- Builds of the final text, each with its fast gate, 15 of 15: Release with MLX, Debug with MLX, Release without
  MLX (`scratch/builds/wt_rel_mlx.logs`, `wt_dbg_mlx.logs`, `wt_rel_cpu.logs`). No warning but the base's own.
- `scripts/check_tree.sh` passes: 21 checks, 2111 findings left in the ledger as before, none in a new file.
- `6vxx` on the final text against the base, each at one thread (`K/runs/base_6vxx`, `K/runs/p1_6vxx`, compared by
  `simple_test_exec test=identity target=simulated_workflow_6vxx`): 189 declared files the same, none differing,
  IDENTICAL (`K/runs/p1_6vxx.cmp/verdict.txt`, `identity_report.txt`). The two executables differ (`cmp`).
- `unit_reconstruction` passes in every gate above; its new suite alone: 29 checks, PASS
  (`scratch/p1_unit/pcg_master.log`).
- `lib_reconstruction`, base beside candidate (`scratch/p1_lib/base_lib_rec/run.log`, `p1_lib_rec/run.log`): the
  same in both, 16 suites, 14 pass, 6167 assertions of which 12 fail. The two failing suites (`fraction dose
  export`, `dose filter3D`) fail on the base as well, on the assertion that a plot was rendered, which needs
  ghostscript, gnuplot or ImageMagick; this machine has none. No suite that reaches the master fails.

**Exit.** Decision 4 holds for the module: no routine of it is over 150 lines (the longest is 142). The fast
form's checks: the three-state case after each edit and on the final text, `6vxx` and the three builds at the
end, all as above. `unit_reconstruction` passes; `lib_reconstruction` passes but for the two suites that fail on
the base for the missing plot tools.

**Not validated here.** Linux and gfortran before 16 (the submodule calls only bound procedures, its own, or
public ones, which is what `submodule_linkage` asks). The atomicity prior, a final, `solve3D_addon`'s frozen
sets and a state weight set were not run: for them the evidence is the statement comparison. The card records
and the time pairs are Phase 2's.

The base's streptavidin case of Phase 0 (`K/runs/base_strep_np2`) was at stage 5 when this phase ended and was
left running for Phase 2's comparison.

### Phase 2, the matcher and the iteration (2026-12-22, the M5, run `split_and_style`)

Paths are under the run directory `~/agent_runs/split_and_style`; K is `scratch/keep`.

**The matcher.** `refine3D_exec` (971 lines, 16 contained procedures) is a 25-line entry of
`simple_strategy3D_matcher`, where every caller, policy and skill names it: it makes a `strategy3D_matcher`, calls
`new`, on an empty partition `finish_empty`, else `prepare_references`, `prepare_search`, `search_batches`,
`close_search`, `release_alignment` and `finish`, then `kill`. The type holds what the routine's locals held
(110 of them; `p_ptr` and `b_ptr` are now the components `params` and `build`); its 25 bound procedures are in
five submodules beside the parent (293 lines):

| File | Lines | Holds |
| --- | --- | --- |
| `simple_strategy3D_matcher_setup.f90` | 267 | `new`, the control flags, the sample, the batches, the references and their GPU form |
| `simple_strategy3D_matcher_pipeline.f90` | 66 | the probabilistic pipeline's start and a batch's fill and draws, an empty part's readout |
| `simple_strategy3D_matcher_search.f90` | 372 | `prepare_search`, `search_batches`, one strategy object a particle, the card's residuals, `close_search`, `release_alignment` |
| `simple_strategy3D_matcher_output.f90` | 141 | `finish_empty`, `finish`, `kill`, the orientations, the partial reconstructions |
| `simple_strategy3D_matcher_bench.f90` | 184 | the benchmark writer and the part's RESOURCES record: they left the matcher's body |
| `simple_strategy3D_matcher_tester.f90` | 107 | the new suite `refine3D pass` of `unit_pftc_align2D3D` |

**The hot loop.** The loop over the batches is one procedure, `search_batches` (58 lines), with the parallel
region as it was: the same `private` list, `firstprivate(orientation)`, `schedule(dynamic)` and `proc_bind(close)`
and the same loop body. The loop's private variables and `orientation` are that procedure's locals, since a clause
cannot name a component. Inside the loop `choose_and_run_strategy` and `on_disk_classic` are called by name, not
through the type, so the particle loop has no dispatch it did not have; nothing is copied that was not. The batch's
own steps (`build_batch_particles_local`, `pipeline_batch`, the card's residuals) are bound calls made once a batch.
They stay in the loop's body, where they were, because the region's shared state is the pass itself.

**The iteration.** In `simple_refine3D_strategy.f90` (2813 to 2933 lines), as module procedures called by name,
which is how that file already writes `apply_plan` and `admit_lanes`:

| Routine | Before | After | Its steps now |
| --- | --- | --- | --- |
| `distr_execute_iteration` | 344 | 125 | `draw_iteration_sample`, `update_iteration_job_descr`, `run_iteration_parts`, `assemble_distr_iteration` with `register_iteration_maps`, `begin_combined_eo_iteration`, `commit_iteration_sigma2` |
| `distr_initialize` | 219 | 93 | `continue_distr_refinement`, `start_distr_refinement` |
| `inmem_execute_iteration` | 160 | 104 | `run_inmem_followup`, `assemble_inmem_iteration` |

Written once for both iterations: `begin_iteration_bench`, `anneal_iteration_params` and `write_projdir_heatmaps`.
The convergence blocks and the sigma2 commits of the two differ in what they do (the order of the refresh, the
threads, the memory phases) and were left apart: merging them would be a rewrite, not a move.

**Section 1's table now**, by the same tool (`K/p2_routine_lengths.tsv`): `rec3D_master_exec` 2274 to 36 lines,
`refine3D_exec` 971 to 25, `distr_execute_iteration` 344 to 125, `distr_initialize` 219 to 93,
`inmem_execute_iteration` 160 to 104. The longest routines of the split code: `reduce_solve_state_pair` 142,
`write_rec_assemble_bench` 129, `write_bench_file` 126, each moved as it was. `rec3D_worker_exec` (176) was not in
the plan's phases and is under decision 4's 200.

**How it was made.** As Phase 1, by scratch tools in `K/split/` (`split_matcher.py`, `cut_matcher.py`,
`edit_iteration.py`), in three edits, each with a build, the fast gate and the three-state case: the matcher's
move, the matcher's cut, the iteration's cut.

**Decisions taken.**
- The type lives in the matcher's own module and is not exported: the entry keeps its place, name and arguments.
- Steps' names as above. All host locals are components, as in Phase 1; the loop's private variables are not.
- `sample_particles_for_update` and `prepare_particles_batches` lost their arguments and read and write the pass's
  own components: they took components beside their object.
- The submodules take their imports from the parent, whose import block is unchanged but for two imports that
  moved up from the routine. The parent's three bare imports are old findings and stay in the ledger; the new files
  have no import line of their own, so no finding. Phase 6's tool will write the lists.
- `converged` is set false by the entry before `new` (it was set a few statements later, before any read), and
  `orientation%kill` follows the batches' loop instead of the teardown: two statements moved, no result.
- `kill` lets the caller's objects go and frees the sample; it does not tear down an unfinished pass, which ends by
  `finish` or `finish_empty`.
- In the iteration the label `601 format` is gone (the format is written in the two `write` statements of
  `anneal_iteration_params`), and the local `fname_vol` of `distr_execute_iteration`, which was only killed, with it.
- No new type in the iteration, so no tester there. The matcher's tester: a pass never started, `kill` twice, and
  `init_ctrl`, the control flags by mode, which no test could reach; a planted wrong expectation fails with exit 1
  (`scratch/p2_unit/plant/plant.log`).
- The time bound, written into the journal before a candidate's time was in: with s the base's spread over its
  three runs, the candidate's median is at most the base's plus s, and its slowest at most the base's slowest plus s.
- The wait for a quiet machine before a timed run is capped at 240 s (the tool waited up to 30 minutes).
- The card records are read from the run's log by `K/tools/card_cmp.py`: every line that states a result, none that
  states time, memory, a process or a path, up to the map symmetrization that ends stage 4.

**Files changed** (13): the six new files above, `simple_strategy3D_matcher.f90`, `simple_refine3D_strategy.f90`, the
suite in `simple_commanders_test_class.f90` and `simple_test_ui_class.f90`; this note, its report and the notes'
index. No policy names a routine that moved in this phase. Phase 1's entry counts nine skill files that still name
`simple_rec3D_exec.f90` for the master: they are twelve, and the report lists them by skill.

**Evidence.**
- The three-state case against the base after each edit: IDENTICAL, 113 payloads compared, none differing
  (`K/runs/m1_ms.cmp`, `m2_ms.cmp`, `i1_ms.cmp`).
- Statement comparisons with the phase-start text (`K/split/verify_matcher.out`, `verify_iteration.out`): 12 of the
  matcher's 16 procedures are the same statement for statement, 4 differ by the rewrites named above; its body's
  281 statements are in the steps but for 4 calls. The iteration's 595 statements are in the new routines but for
  the bench start, the format label, the heat maps and the `if` wrappers that became one-line calls.
- Builds of the final text, each with its fast gate, 15 of 15, no warning: Release with MLX, Debug with MLX, Release
  without MLX (`scratch/builds/wt_rel_mlx.logs`, `wt_dbg_mlx.logs`, `wt_rel_cpu.logs`); frozen as `K/frozen/p2`.
- `unit_pftc_align2D3D` (10062 assertions), `unit_cart_align3D` (1769) and `unit_reconstruction` (3028) pass on the
  final install (`scratch/p2_unit/*/run.log`).
- `lib_polar_matching`, base beside candidate: both pass, 7 suites, 1769 assertions (`scratch/p2_lib/*/run.log`).
- `6vxx` on the final tree against the base, one thread: IDENTICAL, 189 declared files the same, none differing
  (`K/runs/p2_6vxx.cmp/verdict.txt`).
- Streptavidin `solve3D`, `nparts=2`, one thread, on the final tree against the base (`K/runs/base_strep_np2`,
  `K/runs/p2_strep_np2`, compared by `identity_strep.sh`): IDENTICAL, 144 payloads compared, none differing, over 107
  iterations and eight stages in both (`K/runs/p2_strep_np2.cmp/verdict.txt`, `payload.txt`). The project file is
  compared by its `ptcl3D`, `cls3D` and `out` records, since its header holds the run's directory.
- Card records, `mlx=yes`, layout G3, seed 1 (`K/runs/card_cmp.txt`, by `K/tools/card_cmp.py`): the candidate equals the
  base through stage 4 on beta-galactosidase (2440 records over 68 iterations) and on streptavidin (2568 records over
  72 iterations, in each of three pairs). From the reconstruction after the map symmetrization that ends stage 4 the
  two differ, and so does the base from itself: its three streptavidin runs differ from each other at that record
  (cFAR 0.1918, 0.1854, 0.2033) and its two beta-galactosidase runs do (0.4242, 0.2698). My first reading put the
  bound four records too late, at the stage's wall-time line, and showed a difference; the bound is the phase notes'.
  Every part record of the nine runs is on the GPU route, with no breach of the memory rule (`gpu_records.py`).
- Time pairs, streptavidin G3, base and candidate in turn, each after the load fell under 3
  (`K/runs/card_block.txt`): base 62.72, 59.25, 61.13 s (median 61.13, spread 3.47); candidate 65.39, 61.84, 64.19 s
  (median 64.19). The bound holds: 64.19 is at most 64.60, and the slowest 65.39 at most 66.19. The candidate's runs
  took 2 to 6 more iterations after stage 4 (109, 102, 106 against 103, 100, 100), where runs differ from each other;
  through stages 1 to 4, where base and candidate do the same work, the stage wall times are 35.33, 33.86, 35.24 s
  for the base and 34.63, 35.01, 35.00 s for the candidate.
- `scripts/check_tree.sh` passes: 21 checks, 2111 findings left in the ledger as before (`scratch/logs/p2_check_tree.log`).
- The whole change as one patch against the base: `K/split.patch`, which applies there in a dry run of `patch -p1`.
  The phase notes ask for git's apply check; the run's hook refuses that command, so `patch` did the same check.

**Exit.** As Phase 1: decision 4 holds (no routine made or cut by the split is over 142 lines); the three-state case
after each edit; `6vxx` and the three builds at the end; `unit_cart_align3D`, `unit_pftc_align2D3D` and
`lib_polar_matching` pass. The fast form's final checks: streptavidin with `nparts=2` identical, the card records
equal through stage 4, the three time pairs inside the bound. The report is
`refine3D_solve3D_split_and_style_report.md` beside this note, with the commit message; the diff against the base
is `K/split.patch`.

**Not validated here.** Linux, gfortran before 16, CUDA. `refine=shc`, `cont`, `sigma` and `eval`, the continuous
view solve, an empty partition, `continue=yes`, the combined even/odd last iteration and a start without input
volumes were run by no case: the statement comparisons are their evidence. The shared-memory streptavidin case
and the four programs of the other commanders are the later run's.
