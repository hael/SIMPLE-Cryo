---
name: simple-main-solve
description: Use when working on SIMPLE's solve2D and solve3D stage controllers, chunk plans, run manifest, add-on report, or multistate class-average assignment in src/main/solve.
---

# Solve controllers

`src/main/solve/` owns the stage schedules for solve2D and solve3D. The solve3D controller is
a submodule of `simple_solve3D_utils`. The folder also owns the solve2D chunk type, the solve3D
run manifest and add-on report, and the state assignment used by stream stage p07.

- Compose stage command lines in `set_cline_refine3D` and `set_cline_refine2D_stage`.
  The next stage begins at the preceding stage's `endit + 1`.
- Initialize run state at every entry. `exec_solve3D_addon` runs solve3D in process, so the
  command lines, `lpinfo`, `update_frac` and override flags in `simple_solve3D_utils` survive
  between calls. Keep new run state on the owning instance.
- With `nstarts > 1` each start of stage 1 is one job on one resident lane, a shared-memory `refine3D` in its own
  directory `stage1_start<k>` (`simple_solve3D_starts.f90`, `simple_refine3D_starts.f90`). The master draws every
  start's orientations and noise before any runs and alone writes the run's project. The matching score over the
  shared particles picks the start that continues; the others count as far as their poses agree with it. No map is
  docked.
- Record a key that shapes the solution in `MANIFEST_INPUT_KEYS`. Include it in `MANIFEST_REPLAY_KEYS`
  when the add-on must replay it.

[The stage guide](references/solve_controllers.md) covers the ordering, handoffs and registered
suites. The workflow policies are `AI_notes/policies/2D/solve2D_policy.md` and
`AI_notes/policies/3D/solve3D_policy.md`.
