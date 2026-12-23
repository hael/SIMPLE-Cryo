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
| `AI_notes/specification/fortran-indexes/` | regenerated | 8 |
| `AI_notes/notes/` | this note, its report, the index | 0 1 2 3 4 5 6 7 8 |

## Progress

(one entry per phase, written by the run)
