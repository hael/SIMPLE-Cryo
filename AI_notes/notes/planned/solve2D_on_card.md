# solve2D on the card

Planned 2026-12-23 for one unattended run on the M5 Ultra (`solve2d_card`). Not started.

Written against SIMPLE `d16115481` and mlx-fortran `bb8a7ce`. Nothing is pinned (decision 2): the run starts from the
heads as they are at launch, records the commits it built from, and Phase 0 reads every premise of this page again.
This departs from "Pin the base" in the [guide](../../guides/how2write_agent_plans.md), by the maintainer's ruling.

| Layout | Invocation and role |
| --- | --- |
| H1 | `nthr=30 mlx=no`, shared memory: what `solve2D` runs today |
| C3 | `nparts=3 ncunits=3 nthr=10 mlx=no`: the CPU-only quality reference, in the card's layout |
| G3 | C3 with `mlx=yes`: the layout this plan builds on |
| G1 | `nthr=30 mlx=yes`, shared memory: one process on the card |
| A0 | `nparts=0 mlx=yes` without `ncunits` or `nthr`: the planner's choice |

## 1. Why

`solve2D` has no step on the card: `mlx` is not a key of `solve2D` or `refine2D`, `refine2D_exec` makes no
`matcher_gpu_pass`, and the 2D table's fill is host code inside `eul_prob_tab2D`. `solve3D` went from 332 to 69 s on
streptavidin when its particle's work became one flow on the card (`gpu_particle_flow`, 2026-12-18).

One `solve2D` on streptavidin on 2026-12-23 (6,821 particles, box 128, `ncls=100 mskdiam=85 nthr=10`, shared memory,
seed 1, a frozen build of `f29d807ca`'s code; another job held the machine at a load of 11 to 14, so the seconds are
loaded and the shares are what to read): 148 s, 30 iterations in six stages.

| Step of the matcher | Seconds over the run | Share of the matcher's 143 s |
| --- | ---: | ---: |
| table fill (stages 2 to 6) | 111.8 | 78 % |
| class sums | 19.6 | 14 % |
| particle preparation | 6.8 | 5 % |
| particle reading, classic search, assignment | 2.2 | 2 % |

- Inside the fill, scoring every class at every rotation takes 1.3 to 2.5 thread-seconds a pass. The shift work on the
  best classes (ten a particle in `prob`, fewer in most `prob_neigh` passes: the coarse maps and the gradient
  searches) takes 8 to 127. So the count of references is not what costs on the host: the shifts are.
- The master's side is small: class-average assembly 1.4 s over the run, the final class averages 1.0 s.
- By stage: 3.9, 54.6, 29.3, 17.0, 13.1 and 29.0 s. Stage 2 (`prob`, every particle on the disk at first) is the largest.

What this says for the maintainer's hunch of 2026-12-23 (decision 1): with fewer than 300 classes the rows of every
class are cheap on any route, and the pool that chooses which classes get a shift search exists to save host time. On
the card the shifts are a lattice screened in one call, so the pool may not be needed at all. Phase 1 measures that.

Earlier evidence from the toy (`mlxf_match2d`, 2026-11-30, toy numbers, not SIMPLE's): on the card the dense fill
beats a particle's own list above 12 to 18 % of a 2D bank of classes, and three parts gain 2.2 times on one.

## 2. Contract

- With `mlx=no` no MLX call is made and every output is the base's byte for byte at one thread (section 6).
- Under `mlx=yes` every active class is scored at every rotation for every particle of a batch. A mode's rule then
  selects among the rows as it does on the host: the keyed neighbourhood order with the previous class last, the
  class student's candidates, the disk rule, the population filter. No rule changes its meaning with the route.
- Every draw of the card route is a keyed draw of the host's schema (`rnd_draw_key`, `prob_rnd_scope`): a pass's
  result depends on no batch size, part count or thread count.
- A particle goes up once, as its raw image, in a pass whose search is on the card. Its preparation, rows, shift
  screen and fit, sigma2 residual, the committed class's in-plane row and its class sums are made there. Rows, refined
  pairs, a power a shell, residuals, in-plane rows and, at the pass's end, the class sums come back. A pass whose
  search is on the host prepares and sums on the host: no mixed pairing is built.
- A pass without a card form runs on the host under `mlx=yes` and says so in the log: `objfun=cc`, the terminal
  greedy pass (`shift_sigma=0`), a fill that keeps the students' in-plane marginals, a time series.
- One implementation and one kernel text for Metal and CUDA. Each device sits behind a port in host terms with a
  factory, and passes `scripts/house/check.py mlx_seam`. Only the program's initial thread calls mlx-fortran.
- The memory rule of the [MLX policy](../../policies/mlx_backend_policy.md) holds in every GPU record of every run.
- The project keeps one owner. A part writes its orientations, sigma2 records, readout record and class-sum
  contribution as today, in the same formats; `cavgassemble_exec` reads them unchanged.

## 3. Decisions and rulings

1. (2026-12-23, Hans) "Take everything we learned from porting solve3D to the gpu with mlx and apply it to solve2D."
   His hunch, to be measured and not assumed: with typically fewer than 300 references "we would benefit from just
   searching all of them on the card and deal with the search logic afterwards".
2. (2026-12-08 and 2026-12-13, Hans) No pinned commit and no frozen baseline. A number judges only the block it was
   measured in, with old and new built by one script and run in turn.
3. (2026-12-17, Hans) The CPU-only code (`mlx=no`) is the quality reference, never an earlier GPU route.
4. (2026-12-19, Hans) Tuned on the M5; CUDA is the maintainer's check after the run. No vendor-specific variant.
5. (2026-12-19, Hans) Getting the code in and into his hands comes before careful benchmarking: one seed-1 smoke a
   set and phase, the full seed block once, on the final tree.
6. (2026-12-11, Hans) The run does not stop on a bound it can measure. It measures, freezes at about three times
   the measurement, records it, and goes on. The file table guides: a file the change needs gets a row first.
7. (2026-12-17 and 2026-12-21, Hans) A step with equal results stays if it is faster and no point is slower beyond
   noise. No share of the run and no percentage at one point is a condition.
8. (2026-12-23, Hans) The card's shift search is the 3D device's: a screen on a lattice of shifts,
   then a quadratic fit. It differs from the host's map and gradient search, as Hans allowed for the 3D dense stages
   on 2026-12-16. Its quality is judged by section 6.
9. (2026-12-23, Hans) The stochastic neighbourhood stays under `mlx=yes` (section 2): stage 1's,
   and `prob_neigh`'s while its neighbourhood fraction is above zero (stages 3 and 4 as the stage rules read;
   Phase 0 confirms it from the records). It is part of the method, not only a saving. What a run without it gives is measured once as an
   experiment outside the tree (Phase 4) and reported; no default changes here.
10. (2026-12-23, Hans) The stream's 2D pool is not in this run (section 4). `solve2D_chunks` is: it runs `solve2D`
    jobs, so it gets the route with them. Its chunks' command line is built key by key, so the program takes `mlx`
    and sets it there. How many chunks share the card at once is held by the memory rule (Phase 3).
11. (2026-12-23) The form of the search is chosen by measurement in Phase 1, between two forms that need no new
    kernel. *Pool*: the device's pool, as in 3D (rows, the pool by posterior mass, the screen of the pool, the fit).
    *All*: every active class screened on the lattice, no pool. *All* is taken if on every 2D point its whole run is
    no slower than *pool*'s beyond the noise of two runs an arm in turn; it searches more and removes a rule.
    Otherwise *pool*, with *all*'s numbers in the report.
12. (2026-12-23) Stage 1 (`snhc_smpl`, no shifts) reads each class's least loss and its rotation from the card's
    rows, as the 3D climb does; the host keeps its neighbourhood order, its class sampling and its fallbacks. The
    host samples the rotation among the best few; the card route takes the best. If stage 1's exit falls outside the
    quality rule's range, the run fetches whole in-plane rows instead and the host samples as today.
13. (2026-12-23) The class averages' restoration stays on the host: 1.4 s of 148 s. Phase 0 reports it at every
    point and nothing is built for it.

Defaults taken without a question:

- `mlx` is a key of `solve2D` and `refine2D` at the Developer level, default `no`, as on `solve3D`.
- The shift lattices, their caps and the fit take the 3D device's constants; a 2D value that must differ is set by
  the run and recorded (decision 6).
- A new device's port, factory and device are named after their owner and live in its folder
  (`class/simple_cavg_sum_device.f90`, `class/mlx/`), as `rec_insert_device` does in `volume/`.

## 4. Not in this plan

- The stream's 2D pool (`stream2d=yes`) and the sieve's 2D chunks: they keep the host's routes and do not take the
  key. The other programs that start `solve2D` jobs with a command line of their own (the stream's initial analysis,
  the class-average state assignment, the class student, validation) hold the new code and run it with `mlx=no`
  until they pass the key on, a line each, outside this run. Stage 1's rows on the card are built so that the pool's classic routes can use them later.
- Restoration, class FRCs, centring, class-average rejection and ranking, `make_cavgs` and `cavgassemble` as programs.
- `objfun=cc`, time series, the terminal greedy pass, the class student and its teacher marginals: host as today.
- The method: stage schedule, band limits, sampling, annealing, convergence, the eligibility rules (decision 9).
- mlx-fortran, MLX and mlx-c: a change needed there is a stop.
- `solve3D` and `refine3D`: the matching, preparation and insertion devices keep their 3D behaviour bit for bit
  (their suites are a gate of every phase). The maintainer has uncommitted work in `simple_refine3D_demand.f90`,
  `simple_resource_plan_tester.f90` and `resources_policy.md` on 2026-12-23: Phase 3 builds on what the launch copies
  and edits no line of it that it does not need.

## 5. Change types and gates

The 2D points, each from a fresh copy of its input, `solve2D` with `SIMPLE_SEED` set:

| Point | Data | Keys | Role |
| --- | --- | --- | --- |
| T1 | streptavidin, 6,821 particles, box 128 | `ncls=100 mskdiam=85` | the first look, the seed block |
| T2 | TRPV1, about 35,500 particles | `ncls=200 mskdiam=175` | many particles |
| T3 | beta-galactosidase, about 5,500 particles, box 256 | `ncls=50 mskdiam=180` | a large box |
| T4 | TRPV1 | `ncls=300 mskdiam=175` | the most classes: the memory rule's point |
| W | `simulated_workflow suite=6vxx` | as registered | identity |

Phase 0 verifies each point's particles, boxes, stages and routes from its records before it judges anything.

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | tests-only, records | builds, fast gate, identity cases twice on the base |
| 1 | `mlx=no` identical; `mlx=yes` result-changing | identity; device tests against the reference; one pass against the host; seed-1 smoke on T1 to T4 |
| 2 | `mlx=no` identical; `mlx=yes` result-changing | identity; the class-sum device against the host's sums; no particle transform fetched; smoke |
| 3 | `mlx=no` identical where `nparts` is given; planner new | identity; the plan's tester; A0 against G3 |
| 4 | documents | the final block, every gate once more |

## 6. Acceptance

*Identity* (`mlx=no`, one thread, old and new built by the same script): `simple_test_exec test=identity` on W, and
T1 by hand through stage 3 (`nstages=3`), in shared memory at `nthr=1` and over two parts of one thread
(`nparts=2`): orientations, class averages, class sums, sigma2 and FRC files byte for byte. Exclusions are declared in Phase 0 from two base runs and never added later.

*Devices.* Each stage of a device is judged against the double-precision reference
(`simple_test_pftc_ref_fixture`) and against the host, with the 3D bounds where the stage is the 3D one. A new bound
is measured, frozen at about three times the measurement before it judges, and recorded in Progress (*measured*).
Each test has a plant shown to fail: a shift of the wrong sign, the first fitted pair taken, halves swapped, an
in-plane weight ignored, an inactive class scored.

*One pass against the host* (T1 and T2, the same start, `mlx=no` against `mlx=yes`, a `prob` pass with shifts):
scores in nats, the share of particles in the same class, rotations, shifts more than half a pixel apart. Reported;
the gate is that the card's mean score is not below the host's by more than the frozen bound (*measured* in Phase 1).

*Quality rule* (the form of the master flow's R9). The statistic is the last stage's line `STAGE n FRC=0.5`, the
class FRC=0.5 resolution that half of the particles reach, as a Fourier shell of the final box. On T1, seeds 1 to
10, G3 on the final tree against C3: a loss is flagged when G3's median is more than one shell below C3's and a
one-sided permutation test of the median difference gives p < 0.05. On T2 and T3, seeds 1 to 3: reported, with every
stage's line, the count of populated classes and the particles a class. Three seeds are a lead, not a finding.

*Early stages.* The same line for every stage on both routes, seed by seed. A stage of the card route more than two
shells below C3's median at the same stage is diagnosed before the run goes on, whatever the final stage shows.

*Speed* (reported, not gated except by the repository's rule for a second code path, above 30 %): per point and
stage, the matcher's steps from the `BENCH` records, base C3 and H1 against final G3 and A0, seed 1, two runs an
arm in turn on a quiet machine. The 30 % is read from the step's own timer.

*Memory:* every GPU record of every run within the rule; T4 is in every phase's smoke.

*Reported, not gated, for the maintainer's eye:* the final class averages of T1 to T3 on both routes at seed 1
(the ranked stack and its JPEG), with the paths in the report.

## 7. Common rules and stop conditions

- No new key but `mlx` on the two programs, no environment variable, CMake target or per-file option. No floor or
  tolerance of an existing test moves. A comparison is never rerun until it passes; every run is kept.
- Prototypes and instruments are copies under the run's scratch with their patch beside them. Only the chosen form
  enters the tree.
- A failed keep rule restores the step and goes on (decision 6). An effect that does not occur is reported as such.
- Code comments are self-contained: none cites this plan, a decision, a phase, a date or a measurement.
- A new kernel gets a unit case in `scripts/mlx_cuda_text.py` with a plant in the same change; the static gate does
  not ask for it.
- Timed runs wait for a load of at most 3 (at most 30 minutes, then run and say so), old and new in turn:
  `mediaanalysisd` can slow a card run by a quarter.
- The run commits nothing and pushes nothing.

Stops: `mlx=no` is no longer byte for byte and cannot be made so; a gate cannot be made to pass; the quality rule
flags a loss on the final tree after its diagnosis; a change is needed outside SIMPLE; a point's data is missing.

Gates no ruling may waive: the `mlx=no` identity, the memory rule, the 3D suites unchanged, the fast gate on the
three trees (Release with MLX, Debug with MLX, Release without MLX).

## 8. Phases

- **Phase 0, the base.** The three trees and their fast gates; commits, compilers, load, disk; the premises of
  sections 1 and 2 and the owners of the file table read again, differences recorded. The points' inputs frozen and
  their command lines checked against the UI. W and T1's identity case twice on the base. T1 to T4 at seed 1 on H1
  and C3 with the step table of section 1 per stage, the count of lane starts and the terminal pass's cost. The CPU
  arm of the final block: C3 on T1 at seeds 1 to 10, on T2 and T3 at seeds 1 to 3. The tools: a launcher, the stage
  lines' reader, the quality rule, the one-pass comparison.
  Exit: every item above has its row in Progress; the quality rule runs on the base's seeds 1 to 5 against 6 to 10
  and flags nothing.
- **Phase 1, the search on the card.** The key's chain from the UI to the part, and from `solve2D_chunks` to its chunks' jobs. `matcher_gpu_pass` in
  `refine2D_exec`. The dense `prob` fill through the matching device, the classes as the directions of one state,
  the population filter and the halves as on the host. Decision 11's two forms, measured in copies; the chosen one
  taken in. `prob_neigh` on the same rows with its eligibility rule. Stage 1's rows (decision 12). The 2D routes in
  `polar_matching_bench suite=fills`.
  Exit: `unit_pftc_align2D3D`, `gpu_route` and `lib_polar_matching` pass with and without the key, the new checks
  with their plants; identity; the one-pass gate; the smoke on T1 to T4 against Phase 0's C3 by stage; the memory
  rule; decision 11's table in Progress. If the profile after this phase contradicts Phase 2's order, reorder it and
  say why.
- **Phase 2, the particle stays on the card.** The preparation's device for 2D (the box's mask for a particle on the
  disk, the crop). The residual and the committed class's in-plane row from the matching device. The class-sum
  device: both halves, the CTF sums, the in-plane entries with their weights, the sums fetched once a pass and handed
  to the class averager, which writes the part's contribution as today.
  Exit: the class-sum tester against `cavger_update_sums` and the reference, with its plants; class averages of one
  pass from the same poses on both routes within the frozen bound; no particle transform in the traffic record; a
  pass on the host and a pass on the card each run whole in one `solve2D` (stage 1 or the terminal pass beside a
  `prob` stage); identity; smoke; the memory rule at T4.
- **Phase 3, parts and the planner.** G1 against G3 on T1 and T2. A part's demand for `refine2D` (host and device
  bytes: the matching device, the held batch, the sums) so that `nparts=0` plans and admits a 2D run. The batch size
  of the card route. Lanes that last over the stages if Phase 0 counted more starts than one a run.
  `solve2D_chunks` on T2 with the key, two chunks at once: every chunk's stages on the card, the memory rule with
  both chunks' holds; a number of chunks at once that breaks the rule is refused or lowered by the program, not
  left to the user.
  Exit: the plan's tester rows; A0 no slower than the better of G1 and G3 beyond noise on T1 and T2; identity where
  `nparts` is given; the chunks' run whole on both routes, its class averages reported; the memory rule.
- **Phase 4, verification and the report.** The final block of section 6 on the final tree; every gate once more;
  the experiment of decision 9 on T1 and T2 at seeds 1 to 3 (a patch outside the tree). The
  [solve2D policy](../../policies/2D/solve2D_policy.md), the MLX and the resources policies brought up to date; the
  command reference regenerated by its script; the index row; proposed skill edits, not applied.
  Exit: the report `solve2D_on_card_report.md` beside this plan. Its first paragraph says whether the quality rule
  passed, the whole run per point before and after, decision 11's choice, and what is not validated (CUDA, Linux,
  the stream). Then: changes by phase; decisions taken; restores and deviations; evidence by block; the steps for
  the Blackwell host; a commit message.

### File table

Paths are relative to `src/main/` unless they start with a repository-level folder.

| File | Work | Phases |
| --- | --- | --- |
| `ui/simple/simple_ui_refine2D.f90`, `commanders/simple/simple_commanders_solve2D.f90`, `commanders/simple/simple_commanders_refine2D.f90`, `solve/simple_solve2D_controller.f90`, `solve/simple_solve2D_chunk.f90` | The key on the two programs, through the stages and to the chunks' jobs | 1, 3 |
| `strategies/search/simple_strategy2D_matcher.f90`, `strategies/search/simple_matcher_gpu_pass.f90` | The pass's route, devices and record | 0, 1, 2, 3 |
| `strategies/search/probabilistic/simple_eul_prob_tab2D.f90`, `strategies/search/probabilistic/simple_eul_prob_fill_flow.f90`, `strategies/search/probabilistic/simple_strategy2D_prob.f90` | The table's fill on the matching device, the rules on its rows | 1, 2 |
| `strategies/search/simple_strategy2D_alloc.f90`, `strategies/search/simple_strategy2D_srch.f90`, `strategies/search/simple_strategy2D_snhc_smpl.f90`, `strategies/search/simple_strategy2D_snhc.f90`, `strategies/search/simple_strategy2D_greedy.f90` | Stage 1 on the card's rows | 1 |
| `pftc/simple_pftc_device.f90`, `pftc/simple_polarft_calc.f90`, `pftc/simple_polarft_match.f90`, `pftc/mlx/simple_pftc_match_device_mlx.f90` | The match for classes, the in-plane row; a kernel only if needed | 1, 2 |
| `strategies/search/simple_matcher_gpu_ptcls.f90`, `strategies/search/simple_matcher_ptcl_batch.f90`, `strategies/search/simple_matcher_2Dprep.f90`, `image/simple_ptcl_prep_device.f90`, `image/mlx/simple_ptcl_prep_device_mlx.f90` | The 2D particle on the card | 2 |
| `class/simple_cavg_sum_device.f90`, `class/simple_cavg_sum_device_factory.f90`, `class/simple_cavg_sum_device_tester.f90`, `class/mlx/simple_cavg_sum_device_mlx.f90`, `class/mlx/mlx.inf` | The class-sum device, new | 2 |
| `class/simple_classaverager.f90`, `class/simple_classaverager_restore.f90`, `class/simple_classaverager_core.f90` | Taking a pass's sums from the device | 2 |
| `mlx/simple_gpu_budget.f90`, `mlx/simple_gpu_traffic.f90` | Accounting of the new holds and crossings | 1, 2, 3 |
| `resources/simple_refine2D_demand.f90`, `resources/simple_resource_plan.f90`, `resources/simple_resource_plan_tester.f90`, `strategies/parallelization/simple_refine2D_strategy.f90` | A 2D part's demand and the planned layout | 3 |
| `strategies/search/probabilistic/simple_eul_prob_tab2D_tester.f90`, `pftc/simple_polarft_mlx_tester.f90`, `commanders/test/simple_polar_matching_bench.f90`, `commanders/test/simple_commanders_test_class.f90`, `commanders/test/simple_commanders_test_highlevel_workflow.f90`, `ui/simple_test/simple_test_ui_highlevel.f90` | Tests, the bench's 2D routes, the key for the workflow entry | 1, 2, 3 |
| `scripts/mlx_cuda_text.py` | New kernels' cases and plants | 1, 2 |
| `src/CMakeLists.txt` | Only if the new device folder is not found by the existing rule | 2 |
| `AI_notes/policies/2D/solve2D_policy.md`, `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/resources_policy.md`, `AI_notes/notes/README.md`, `AI_notes/notes/planned/solve2D_on_card.md`, `AI_notes/notes/planned/solve2D_on_card_report.md`, `docs/reference/programs/` | Contracts, the generated reference, Progress and the report | 0, 1, 2, 3, 4 |

## Progress

(one entry a phase, written by the run)
