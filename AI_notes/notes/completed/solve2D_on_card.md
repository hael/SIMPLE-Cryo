# solve2D on the card

Delivered, 2026-12-25: the run carried the plan out ([report](solve2D_on_card_report.md)) and its work is on master
(`fcebbbd67`). What the report leaves open stays a limit of the record. The status below is the plan's own, as written.

Planned 2026-12-23 for one unattended run on the M5 Ultra (`solve2d_card`). Carried out on 2026-12-24: Progress has
one entry a phase, and [the report](solve2D_on_card_report.md) is what to read first; its section 9 is the refit onto
`0667b3482`.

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
  greedy pass (`shift_sigma=0`; with shifts on the card since 2026-12-28, the last section), a fill that keeps the
  students' in-plane marginals, a time series.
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

Rulings of the run (`~/agent_runs/solve2d_card/spec/rulings.md`), each recorded when it was first applied. R2, R4, R5
and R6 are decisions 2, 6 and 8 to 10 above. Applied in Phase 0:

- R1. The run works on the M5 Ultra beside the maintainer: never his checkout or its build trees, `uptime` with every
  real-data run, and no build, test or program while another run's driver is alive (`engine/host_probe.sh` must name
  `solve2d_card` alone; checked before every block of Phase 0).
- R2. Nothing is pinned: the base is the launch copy's HEAD, `949232b38`, with no launch difference; mlx-fortran is
  Phase 0's export of `bb8a7ce`.
- R3. Control and candidate of a comparison are frozen installs made by one script (`tools/build_tree.sh`,
  `tools/freeze.sh`) from the same mlx-fortran copy, run in turn; a number judges only runs of its own block.
- R7. No environment variable for MLX or OpenMP is set by the repository's code, scripts or job files; every run
  starts with `env -u MLX_ENABLE_TF32 -u MallocNanoZone`, with `OMP_NUM_THREADS`, `OMP_PROC_BIND` and `OMP_PLACES`
  unset.

Applied in Phase 1:

- R4. Two files beyond the table's rows for that phase got their place first: `simple_refine2D_strategy.f90` (the
  master hands every part `yes` or `no`) and `ui/simple_test/simple_test_ui_class.f90` (the new suites' names).
- R5. The one-pass gate's bound was set by the run: 0.35 nats a particle, three times the 0.116 nats measured on
  streptavidin's first centring pass, frozen before it judged anything.
- R6. Decision 8 as built: the card's shift search is the 3D device's, unchanged. Decision 9: the sparse table's
  neighbourhood rule is kept on the card. Decision 10: `solve2D_chunks` carries the key to its chunks; the stream's
  pool takes no card form.

Applied in Phase 2:

- R4. Files beyond the table's rows for that phase: the shared window module `mlx/mlx/simple_gpu_kb_window.f90`
  with `simple_gpu_kernel_text.f90`, `mlx/mlx/mlx.inf` and the insertion device it was moved out of; the white-box
  tester `class/simple_classaverager_device_tester.f90` and the reference fixture; and the search-state files of
  the 2D strategies, whose row now names Phase 2 (that row was extended after the edits, not before them).
- R5. The class sums' bound against the host's from the same poses was set by the run: a relative root mean square
  over a part's classes of 6e-6 for the weighted values and 2e-6 for the squared transfer's sums (a single class
  1e-5 and 3e-6), three times streptavidin's first `prob` pass, frozen before it judged another pass or set.

Applied in Phase 3:

- R4. Files beyond the table's rows for that phase got their place first: the class sums' port and its tester (the
  sizes of the sums and of a plane, for the demand), the matching device's port (the in-plane rows' size) and
  `docs/installation.md` (the users' sentence on which programs plan their parts).
- Decision 10 as built: `solve2D_chunks` runs on the card no more chunks at once than have a share of the device
  that holds a chunk; each counts the others in its share; chunks of several parts take the device in turn.

Applied in Phase 4:

- R4. Files beyond the table's rows for that phase: the policies' index and the test environment policy (what they
  list of this run's additions), two more pages for users, and the generated Fortran indexes.
- R6, decision 9: the run without the stochastic neighbourhood was measured as an experiment outside the tree and
  changed no default; its numbers are in Progress and in the report.

## 4. Not in this plan

- The stream's 2D pool (`stream2d=yes`) and the sieve's 2D chunks: they keep the host's routes and do not take the
  key. The other programs that start `solve2D` jobs with a command line of their own (the stream's initial analysis,
  the class-average state assignment, the class student, validation) hold the new code and run it with `mlx=no`
  until they pass the key on, a line each, outside this run. Stage 1's rows on the card are built so that the pool's classic routes can use them later.
- Restoration, class FRCs, centring, class-average rejection and ranking, `make_cavgs` and `cavgassemble` as programs.
- `objfun=cc`, time series, the terminal greedy pass (added on 2026-12-28, the last section), the class student and its
  teacher marginals: host as today.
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
| `strategies/search/simple_strategy2D_alloc.f90`, `strategies/search/simple_strategy2D_srch.f90`, `strategies/search/simple_strategy2D_snhc_smpl.f90`, `strategies/search/simple_strategy2D_snhc.f90`, `strategies/search/simple_strategy2D_greedy.f90` | Stage 1 on the card's rows; a held particle's start score and in-plane row in the search state (Phase 2, under ruling R4) | 1, 2 |
| `pftc/simple_pftc_device.f90`, `pftc/simple_polarft_calc.f90`, `pftc/simple_polarft_match.f90`, `pftc/mlx/simple_pftc_match_device_mlx.f90` | The match for classes, the in-plane row; a kernel only if needed; the in-plane rows' size for the demand (Phase 3, under ruling R4) | 1, 2, 3 |
| `strategies/search/simple_matcher_gpu_ptcls.f90`, `strategies/search/simple_matcher_ptcl_batch.f90`, `strategies/search/simple_matcher_2Dprep.f90`, `image/simple_ptcl_prep_device.f90`, `image/mlx/simple_ptcl_prep_device_mlx.f90` | The 2D particle on the card | 2 |
| `class/simple_cavg_sum_device.f90`, `class/simple_cavg_sum_device_factory.f90`, `class/simple_cavg_sum_device_tester.f90`, `class/mlx/simple_cavg_sum_device_mlx.f90`, `class/mlx/mlx.inf` | The class-sum device, new; its sizes a plane and a batch for the demand (Phase 3, under ruling R4) | 2, 3 |
| `mlx/mlx/simple_gpu_kb_window.f90` (new), `mlx/mlx/simple_gpu_kernel_text.f90` (the fused product's name), `mlx/mlx/mlx.inf`, `volume/mlx/simple_rec_insert_device_mlx.f90` | The three-tap window's fit and kernel text, one copy for the insertion and the class sums (rows added under ruling R4) | 2 |
| `class/simple_classaverager_device_tester.f90` (new), `commanders/test/simple_test_pftc_ref_fixture.f90` | The class-sum device against `cavger_update_sums` on one batch; the reference sums in double precision (rows added under ruling R4) | 2 |
| `class/simple_classaverager.f90`, `class/simple_classaverager_restore.f90`, `class/simple_classaverager_core.f90` | Taking a pass's sums from the device | 2 |
| `mlx/simple_gpu_budget.f90`, `mlx/simple_gpu_traffic.f90` | Accounting of the new holds and crossings | 1, 2, 3 |
| `resources/simple_refine2D_demand.f90`, `resources/simple_resource_plan.f90`, `resources/simple_resource_plan_tester.f90` | A 2D part's demand and the planned layout | 3 |
| `docs/installation.md`, `docs/guides/project_workflows.md`, `docs/tutorials/betagal/index.md` | The sentences for users on which programs take `mlx` and plan their parts (rows added under ruling R4) | 3, 4 |
| `AI_notes/policies/README.md`, `AI_notes/policies/test_environment_policy.md` | The policies' index rows and the lists of suites, where they name what this run added (Phase 4, rows added under ruling R4) | 4 |
| `AI_notes/specification/fortran-indexes/` | Generated by `scripts/tools/gen_fortran_indexes.pl` after the new modules (Phase 4, a row added under ruling R4) | 4 |
| `strategies/parallelization/simple_refine2D_strategy.f90` | The master hands every part `yes` or `no` (Phase 1, a row added under ruling R4); the planned layout | 1, 3 |
| `strategies/search/probabilistic/simple_eul_prob_tab2D_tester.f90`, `pftc/simple_polarft_mlx_tester.f90`, `commanders/test/simple_polar_matching_bench.f90`, `commanders/test/simple_commanders_test_class.f90`, `commanders/test/simple_commanders_test_highlevel_workflow.f90`, `ui/simple_test/simple_test_ui_highlevel.f90`, `ui/simple_test/simple_test_ui_class.f90` (the new suites' names; added under ruling R4) | Tests, the bench's 2D routes, the key for the workflow entry | 1, 2, 3 |
| `scripts/mlx_cuda_text.py` | New kernels' cases and plants | 1, 2 |
| `src/CMakeLists.txt` | Only if the new device folder is not found by the existing rule | 2 |
| `AI_notes/policies/2D/solve2D_policy.md`, `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/resources_policy.md`, `AI_notes/notes/README.md`, `AI_notes/notes/planned/solve2D_on_card.md`, `AI_notes/notes/planned/solve2D_on_card_report.md`, `docs/reference/programs/` | Contracts, the generated reference, Progress and the report | 0, 1, 2, 3, 4 |

## Progress

(one entry a phase, written by the run)

### Phase 0, the base (2026-12-24, M5 Ultra, 00:47 to 03:10; done)

Evidence paths are under `~/agent_runs/solve2d_card/scratch/keep/` (`runs/`, `builds/`, `tools/`, `frozen/`, `inputs/`).
No production code was edited: the phase changes this page alone.

**In short.** The base builds and passes its gates on the three trees, and every identity case repeats byte for byte.
On a quiet machine `solve2D` takes 54 s on streptavidin, 248 s and 289 s on TRPV1 with 200 and 300 classes and 16 s
on beta-galactosidase in the card's layout (C3), which is faster than shared memory at 30 threads on every point. The
table fill is 63 to 71 % of the matcher on the three larger points, the class sums 14 to 16 %, the preparation 7 to
13 %. The lanes start once a run and no terminal pass runs on these points. Three things differ from what the plan
assumed and matter to the phases that follow: the stochastic neighbourhood is still on in stage 5, with 200 and 300
classes the host's score loop is as large as its shift work in the late stages, and **the quality rule's statistic is
noisy on the base**: over ten seeds the last stage's line spans shells 19 to 31 on streptavidin, and the base's seeds
1 to 5 lie five shells below its seeds 6 to 10 in the median (p 0.083, not flagged). The earlier stages' lines are
tight (stage 4: 17 to 20, stage 5: 18 to 21), so section 6's rule for the early stages is the sharper instrument.

**Base, machine, builds.**

- SIMPLE `949232b38`, the launch copy's HEAD, working tree clean: no launch difference. The plan was written
  against `d16115481`, ten commits earlier; of those, `d13adb096` (`refine3D_auto` plans with `nparts=0`), `2fbc0f2fe`
  (the master's GPU memory charged once: `simple_resource_plan.f90`, `simple_refine3D_demand.f90`,
  `simple_gpu_device.f90`) and `81f73b9bc` (FLEX on resident MLX workers) touch code this plan builds on. The
  uncommitted work section 4 names is committed in them.
- mlx-fortran `bb8a7ce`, exported from `~/src/SIMPLE/.deps/mlx/src` to `src_mlxf`. It builds its own pinned MLX
  0.32.5 and mlx-c 0.8.0 into the source tree's `.deps/mlx/deps`; Homebrew's `mlx 0.32.4` and `mlx-c 0.8.0` are
  installed and not used.
- Homebrew GCC 16.2.0 (`gfortran`), Apple clang 21.0.0, CMake 4.5.1, macOS 27.2.1; Apple M5 Ultra, 30 cores (10 and
  20), 96 GB. Load at the start 3.9. **Disk: 59 GB free of 926 at the start** (the run's brief says 840 free; about that much is in use). The hook's floor is 40 GB, so the run has 15 to 19 GB to work in: build trees are removed once
  their gates have run and runs are cut to what they keep (`tools/clean_run.sh`). 55 GB free at the end.
- No other run's driver was alive at any block's start.
- `simple_exec prg=info_machine` of the base (`runs/info/info_machine.log`): GPU usable, custom kernels included;
  Metal, 77.8 GiB recommended working set, shared with the host.

| Tree of the base (`builds/<tree>.logs/`) | Build | Fast gate |
| --- | --- | --- |
| Release with MLX (`base_rel_mlx`) | configure 98 s (MLX built), make 48 s; 1 compiler warning | 15 of 15, 40 s |
| Debug with MLX (`base_dbg_mlx`) | no warning | 15 of 15; the budget's warning alone (152 s of entries against 60 s) |
| Release without MLX (`base_rel_nomlx`) | 1 compiler warning | 15 of 15 |

The warning is the base's known one (`simple_ui_visibility_tester.f90:152`, `input` used uninitialized). The Release
tree with MLX is frozen as `frozen/base` (its `bin`, `lib`, `scripts`) and serves every run of the base.

The 3D suites on the base, the counts later phases must leave unchanged (`runs/suites_base/summary.txt`; the two
unit suites at one thread, the other two at eight): `unit_pftc_align2D3D` 10,107 assertions passed,
`unit_reconstruction` 3,079, `gpu_route mlx=yes` 2,713, `lib_polar_matching` 1,800; none failed. Their logs hold 12,
3, 4 and 0 `ERROR STOP` lines, the suites' refusal cases.

**The premises, read again on this base.** Where a row says "differs", the later phases follow the row.

| Premise | On `949232b38` |
| --- | --- |
| `solve2D` and `refine2D` take no `mlx` key | Holds for their UI (`simple_ui_refine2D.f90` names none). The command line checks a key against every parameter's name, not the program's, so `mlx=no` is accepted and unused today, as is `ncunits`. The base's runs leave `mlx` out. |
| `refine2D_exec` makes no `matcher_gpu_pass` | Holds: its users are the 3D matcher and one 3D tester. The object imports `s3D` and the 3D tables, so the 2D pass needs a load path of its own. |
| The stages' modes | By the records: 1 `snhc_smpl`, 2 `prob` (the dense table, under the shift map's key), 3 to 5 `prob_neigh`, 6 `prob`. Stage 1's first iteration is greedy over every class (a fresh start); its others score the first 50, 53, 60 and 66 % of a random class order with the previous class last (drawn from the process's stream in `prep_strategy2D_batch`, not keyed) and search no shift. |
| Decision 9: the neighbourhood is on in stages 3 and 4 | **Differs: stages 3, 4 and 5.** The sparse fill takes `extremal_decay2D` without the matcher's guard for `extr_iter > extr_lim`, so in stage 5 a particle off the disk scores 98 to 99 of 100 classes from the first pass to the last (195 to 198 of 200, 293 to 296 of 300, 49 of 50). The records' means a particle are in the table below. |
| The dense table's pool | Every class scored, 10 refined a particle (a tenth of the classes, capped by `npeaks_inpl`; 5 with 50 classes). The coarse maps go to 57 of 100 classes a particle in stage 2 on streptavidin and to 23 of 200 and 24 of 300 on TRPV1; 20 to 21 in stage 6 on all three. |
| The population filter | The table keeps every class active (`class_exists` is all true: a class must be able to recover). "As on the host" in Phase 1 means every class. |
| The matching device takes classes as the directions of one state | Holds by reading: the port is in host terms (`nspace` directions by `nstates` states, both halves' references), and `load_matcher` reads only the band, the box, the mask's radius and `trs`. Phase 1 proves it by running. |
| `gpu_ptcl_flow` returns for any `oritype` but `ptcl3D` | Holds, in `matcher_gpu_pass%load_particles` and in `simple_matcher_gpu_ptcls.f90`. |
| The local queue's lanes outlive a stage | Holds: one `RESIDENT LANES 3 started` line in each of the 19 C3 runs, and one in each two-part identity run. Phase 3 has no lane starts to save. |
| The terminal greedy pass | Does not run on T1 to T4: no stage samples (200,000 a pass against at most 35,504 particles). **Section 2's `shift_sigma=0` differs:** under the key its command line carries the key's `shift_sigma` (since `22703d0ec`; the solve2D policy still says zero). With `nsample=3400` on T1 it runs as one pass over the 6,821 particles in 0.7 s of a 36 s run (`runs/p0_T1_C3_s1_nsample`). |
| Section 1: the shifts cost, not the count of references | Holds on streptavidin and in the dense stages everywhere. **Differs in the late sparse stages of TRPV1:** stage 5 with 300 classes spends 54.6 thread-seconds a pass in the score loop against 42.9 in the shift work; with 200 classes 36.1 against 41.2. |
| T3: about 5,500 particles | **Differs: 2,756 active** of the project's 5,513 (a selection); box 256 cropped to 120. T2 and T4: 35,504 active of 35,645, box 256 cropped to 120. T1: 6,821 of 11,402, box 128 cropped to 88. |
| The inputs' earlier results | `solve2D` starts afresh: every run's first record is stage 1 from iteration 1 in `snhc_smpl` on random references, and stage 1 ends at the starting limit's shells whatever the project held (7 on T1 and 14 on T2 at every seed, 11 or 12 on T3). |
| Section 6: T1's identity through `nstages=3` | With three stages the modes are `snhc_smpl`, `prob`, `prob`: **no sparse table.** A case through `nstages=4` (its stage 3 is `prob_neigh`) is added beside the plan's. |
| Layout A0 | On the base `solve2D nparts=0` stops for a missing `nthr`, a required key of its UI; with `nthr` it stops in the sigma2 bootstrap's assembly, since nothing plans the parts. Phase 3 owns both. |
| The notes to read | `gpu_whole_run_flow_report.md`, `greedy_search_on_card.md` and `persistent_lanes_and_starts_report.md` are in `completed/` on this base. |

**The points at seed 1, on a quiet machine** (load at most 3 before each run; `mediaanalysisd` and Spotlight held
it up around 01:05, load from outside the run). The matcher's steps are the slowest part of each pass, summed over
the run, with their share of the matcher; `runs/p0_seed1_steps.txt` has every stage of every run, from
`tools/steps2d.py`.

| Point | Layout | Whole run (s) | Stages 1 to 6 (s) | Matcher (s) | Table fill | Class sums | Preparation | Reading | Classic search | Assignment | Assembly (master) | Final class averages |
| --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| T1 | H1 | 58.0 | 3.0, 17.1, 9.4, 6.7, 6.5, 14.1 | 51.5 | 33.8 (66 %) | 8.2 (16 %) | 3.7 (7 %) | 0.7 (1 %) | 0.5 (1 %) | 0.4 (1 %) | 1.3 | 0.8 |
| T1 | C3 | 53.7 | 2.8, 16.6, 9.0, 6.3, 6.0, 12.1 | 46.8 | 33.1 (71 %) | 7.7 (16 %) | 3.3 (7 %) | 0.3 (1 %) | 0.5 (1 %) | 0.2 (0 %) | 1.5 | 0.5 |
| T2 | H1 | 287.1 | 20.9, 63.4, 46.5, 37.1, 35.6, 76.7 | 269.4 | 151.2 (56 %) | 37.2 (14 %) | 32.1 (12 %) | 30.2 (11 %) | 7.1 (3 %) | 4.0 (1 %) | 3.7 | 5.0 |
| T2 | C3 | 247.8 | 15.9, 57.0, 40.2, 31.3, 29.5, 66.8 | 228.4 | 143.2 (63 %) | 36.5 (16 %) | 29.2 (13 %) | 9.1 (4 %) | 5.3 (2 %) | 1.5 (1 %) | 4.3 | 4.5 |
| T3 | H1 | 20.1 | 2.4, 3.8, 3.1, 3.0, 3.1, 3.6 | 16.5 | 3.8 (23 %) | 2.8 (17 %) | 2.6 (16 %) | 3.0 (18 %) | 0.3 (2 %) | 0.0 (0 %) | 0.9 | 0.6 |
| T3 | C3 | 15.7 | 1.8, 3.1, 2.3, 2.3, 2.4, 2.9 | 11.9 | 3.7 (31 %) | 2.5 (21 %) | 2.5 (21 %) | 0.9 (8 %) | 0.3 (3 %) | 0.0 (0 %) | 1.0 | 0.5 |
| T4 | H1 | 323.9 | 23.9, 67.7, 60.4, 45.7, 40.7, 78.4 | 301.9 | 178.5 (59 %) | 37.1 (12 %) | 32.2 (11 %) | 30.4 (10 %) | 8.6 (3 %) | 6.4 (2 %) | 5.5 | 5.1 |
| T4 | C3 | 288.6 | 18.4, 61.5, 53.1, 39.4, 34.2, 75.0 | 264.7 | 176.0 (66 %) | 36.4 (14 %) | 29.2 (11 %) | 9.1 (3 %) | 6.8 (3 %) | 2.4 (1 %) | 6.3 | 4.7 |

C3 is faster than H1 on every point: the shared-memory run reads the particles three times slower on the one-stack
sets and gains nothing from its larger team in the fill. Decision 13's step stays small: the master's class-average
assembly is 1.5, 4.3, 1.0 and 6.3 s of the C3 runs and the final class averages 0.5, 4.5, 0.5 and 4.7 s. The parts'
peak resident set is 0.7 GB (T1), 1.2 GB (T2), 1.1 GB (T3) and 1.3 GB (T4); a shared-memory run's 1.6 to 3.0 GB.

By stage, from the C3 run's records (classes and maps as means a particle; thread-seconds a pass over the three
parts), with each stage's line on both layouts:

| Point | Stage | Mode | Classes scored a particle | Refined a particle | Coarse maps a particle | Fills on the disk | Score loop (thread-s a pass) | Shift work (thread-s a pass) | Class sums (thread-s a pass) | Stage FRC=0.5, H1 / C3 (A) | As shells, H1 / C3 |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| T1 | 1 | `snhc_smpl` | its neighbourhood | 0.0 | 0.0 | 0 % | 0.0 | 0.0 | 2.4 | 19.6 / 19.6 | 7 / 7 |
| T1 | 2 | `prob` | 100.0 | 10.0 | 57.0 | 77 % | 1.7 | 68.2 | 13.9 | 15.2 / 15.2 | 9 / 9 |
| T1 | 3 | `prob_neigh` | 95.4 | 3.0 | 19.1 | 47 % | 1.8 | 27.8 | 9.3 | 8.1 / 8.6 | 17 / 16 |
| T1 | 4 | `prob_neigh` | 97.3 | 2.0 | 8.7 | 31 % | 1.9 | 14.3 | 7.3 | 7.2 / 7.2 | 19 / 19 |
| T1 | 5 | `prob_neigh` | 98.7 | 2.0 | 4.8 | 16 % | 2.0 | 12.7 | 6.5 | 6.5 / 5.5 | 21 / 25 |
| T1 | 6 | `prob` | 100.0 | 10.0 | 20.6 | 4 % | 2.7 | 49.4 | 3.7 | 6.9 / 6.0 | 20 / 23 |
| T2 | 1 | `snhc_smpl` | its neighbourhood | 0.0 | 0.0 | 0 % | 0.0 | 0.0 | 21.7 | 22.2 / 22.2 | 14 / 14 |
| T2 | 2 | `prob` | 200.0 | 10.0 | 23.2 | 34 % | 28.9 | 202.2 | 47.6 | 15.6 / 15.6 | 20 / 20 |
| T2 | 3 | `prob_neigh` | 184.6 | 6.0 | 7.3 | 17 % | 30.8 | 104.3 | 41.6 | 9.4 / 8.9 | 33 / 35 |
| T2 | 4 | `prob_neigh` | 193.5 | 2.8 | 3.5 | 17 % | 33.4 | 52.8 | 37.6 | 8.6 / 8.6 | 36 / 36 |
| T2 | 5 | `prob_neigh` | 197.1 | 2.0 | 2.5 | 15 % | 36.1 | 41.2 | 36.1 | 8.2 / 8.2 | 38 / 38 |
| T2 | 6 | `prob` | 200.0 | 10.0 | 20.1 | 4 % | 46.2 | 258.4 | 26.5 | 8.4 / 8.2 | 37 / 38 |
| T3 | 1 | `snhc_smpl` | its neighbourhood | 0.0 | 0.0 | 0 % | 0.0 | 0.0 | 1.7 | 27.2 / 27.2 | 12 / 12 |
| T3 | 2 | `prob` | 50.0 | 5.0 | 10.1 | 35 % | 0.5 | 6.1 | 3.0 | 13.6 / 14.8 | 24 / 22 |
| T3 | 3 | `prob_neigh` | 46.4 | 2.0 | 2.4 | 18 % | 0.5 | 2.0 | 2.9 | 20.4 / 19.2 | 16 / 17 |
| T3 | 4 | `prob_neigh` | 48.3 | 2.0 | 2.3 | 16 % | 0.6 | 2.1 | 2.5 | 20.4 / 20.4 | 16 / 16 |
| T3 | 5 | `prob_neigh` | 49.1 | 2.0 | 2.2 | 12 % | 0.6 | 2.2 | 2.5 | 19.2 / 19.2 | 17 / 17 |
| T3 | 6 | `prob` | 50.0 | 5.0 | 10.0 | 3 % | 0.7 | 6.0 | 1.8 | 14.8 / 19.2 | 22 / 17 |
| T4 | 1 | `snhc_smpl` | its neighbourhood | 0.0 | 0.0 | 0 % | 0.0 | 0.0 | 21.8 | 22.2 / 22.2 | 14 / 14 |
| T4 | 2 | `prob` | 300.0 | 10.0 | 24.4 | 34 % | 44.0 | 207.1 | 47.2 | 18.3 / 18.3 | 17 / 17 |
| T4 | 3 | `prob_neigh` | 277.2 | 9.0 | 10.9 | 17 % | 46.6 | 155.8 | 41.9 | 9.4 / 9.2 | 33 / 34 |
| T4 | 4 | `prob_neigh` | 290.1 | 4.0 | 5.0 | 17 % | 50.5 | 75.4 | 37.5 | 8.6 / 8.6 | 36 / 36 |
| T4 | 5 | `prob_neigh` | 295.6 | 2.0 | 2.7 | 15 % | 54.6 | 42.9 | 36.1 | 8.2 / 8.2 | 38 / 38 |
| T4 | 6 | `prob` | 300.0 | 10.0 | 20.1 | 4 % | 71.1 | 275.5 | 26.0 | 8.2 / 8.4 | 38 / 37 |

Stage 1 costs 2.8, 15.9, 1.8 and 18.4 s of the C3 runs; its search is 0.15, 3.0, 0.05 and 4.4 s of that
(decision 12's step).

**Identity on the base, each case run twice** (`mlx` left out, seed 1; `runs/idcmp_base_*/verdict.txt`).

| Case | Runs | Result |
| --- | --- | --- |
| W: `simple_test_exec test=simulated_workflow suite=6vxx` at one thread, 1,202 s a run | `id_base_6vxx_a`, `_b` | `test=identity`: 189 files the same, none differing |
| T1 in shared memory, `nthr=1 nstages=3`, 771.5 s | `id_base_T1S1_a`, `_b` | 69 payloads, none differing |
| T1 over two parts, `nparts=2 ncunits=2 nthr=1 ncpus=1 nstages=3`, 411 s | `id_base_T1P2_a`, `_b` | 69 payloads, none differing |
| The same through `nstages=4` (added), 413 s | `id_base_T1P2n4_a`, `_b` | 89 payloads, none differing |

- T1's payloads (`tools/identity_t1.sh`): every iteration's class averages (merged, even, odd), `cavg_state.bin`,
  `frcs.bin`, `sigma2_state.bin` and its anchor, the class document and the star files, and the project's `ptcl2D`,
  `cls2D` and `out` records with the run's directory removed.
- **Exclusions, declared here and not added to later:** `input.simple` as a file (absolute paths; its records are
  compared), `metadata.json` (process id, paths, times), the lanes' logs `RESIDENT_PART_<n>.log`, the run's log and
  `BENCH/`; bytes 121 to 128 of `sigma2_state.bin` (the layout digest) where two runs read other stack paths. W has
  none beyond the test's own declared fields.
- The two-part case needs `ncpus=1`: with `nthr=1` alone the master's own steps ran on 30 threads. The four runs
  started so were stopped before anything was compared and are not counted (`runs/aborted/`).
- The first run of each case is kept for the later phases' comparisons.

**The C3 block, the CPU arm of the final block** (`runs/p0_block_table.tsv`, `runs/p0_block_summary.txt`). The
statistic is the last stage's line as a shell of the final box (137.2 A for T1, 311.2 A for T2, 326.4 A for T3).

| Point | Seeds | Final shell by seed | Median (least to most) | Stages 1 to 6, median shell (least to most) | Wall, median (s) | Populated classes |
| --- | --- | --- | --- | --- | ---: | --- |
| T1 | 1 to 10 | 23 19 24 21 21 31 26 27 20 20 | 22 (19 to 31) | 7 (7 to 7); 9 (8 to 9); 16.5 (14 to 17); 19 (17 to 20); 20 (18 to 21); 22 (19 to 31) | 53.2 (52.4 to 53.7) | 82 to 89 of 100 |
| T2 | 1 to 3 | 38 38 37 | 38 (37 to 38) | 14; 21 (20 to 21); 35 (34 to 35); 36; 38; 38 (37 to 38) | 250.3 (247.8 to 251.0) | 170 to 174 of 200 |
| T3 | 1 to 3 | 17 22 21 | 21 (17 to 22) | 12 (11 to 12); 21 (21 to 22); 17 (16 to 21); 16 (16 to 22); 22 (17 to 22); 21 (17 to 22) | 15.7 | 44 to 46 of 50 |

- T1's ten seeds are a block of their own, run in turn; the first look's C3 run at seed 1 is a repeat of its seed 1
  and ended at the same shell (23) through other stages (16, 19, 25 against 17, 19, 21): a run at ten threads does not
  repeat stage by stage, since stage 1 draws by thread. T2's and T3's seed 1 are the seed-1 runs above.
- The median population of a populated class is 14 to 19 particles on T1 (the largest class 576 to 722), 39 to 46 on
  T2 and 59 to 63 on T3.
- **The quality rule on the base** (`tools/r9_rule.py runs/p0_T1_split.tsv T1 base C3a base C3b`, the reading fixed
  before seeds 8 to 10 were in): seeds 1 to 5 in the candidate's place, median 21, against seeds 6 to 10, median 26.
  A difference of 5 shells, one-sided permutation p 0.083 over 252 splits: **no loss flagged.** The reverse reading
  (p 0.98) flags nothing either.
- What that says of the rule: on T1 the last stage's line moves by twelve shells with the seed and by five between
  two halves of one arm, so at ten seeds an arm the rule will not see a loss of a few shells, and a chance split
  comes near its threshold. The run does not change the rule (section 6 is fixed). It reads the stages before the
  last with it, as section 6's early-stage clause asks: more than two shells below C3's median is outside the base's
  range at stages 1, 2, 4 and 5 on T1 and at every stage on T2.
- The walls' spread is the noise a speed claim has to clear: a range of 2.4 % of the median on T1 over ten runs
  (52.4 to 53.7 s) and of 1.3 % on T2 over three.

**Tools** (`tools/`): `env.sh`, `build_tree.sh`, `freeze.sh`, `wait_load.sh`; the launcher
`run_2d.sh <run> <install> <point> <layout> [keys]`; `steps2d.py` (the step table from the `BENCH` records) and
`table2d.py` (the stage lines as shells, in the columns `r9_rule.py` reads; the rule's script is the master flow's,
unchanged); `block_summary.py`; `ptcl_dump.sh` with `onepass.py` (one pass on two routes, particle by particle:
classes, angles, shifts, scores; tried on a project against itself); `identity_t1.sh`, `identity_6vxx.sh`,
`run_6vxx.sh`; `suites3d.sh`; `gpu_records.py` (the memory rule over a run's records, adapted to the 2D records and
not yet run on one); `clean_run.sh`. `onepass.py` compares the project's scores; a loss in nats needs the particle's
temperature, which the project does not hold, so Phase 1 takes it from the pass.

**Decisions taken under delegation.**

- The base's runs leave the `mlx` key out, which is what `mlx=no` means on it.
- The two-part identity layout is `nparts=2 ncunits=2 nthr=1 ncpus=1`, the smallest reading of "two parts of one
  thread" that makes every process of the case single-threaded.
- One identity case is added (`nstages=4`), so that the sparse table over parts has a byte-for-byte base.
- The rule's two halves are read as worded, 1 to 5 against 6 to 10, fixed before the last three seeds.
- The base's three build trees were removed after their gates, and the workflow's identity run was cut to the 189
  files the test compares, for disk. Their logs and the frozen install stay.
- No record was added to the matcher: the existing `fill` lines, the strategy's record and the log give every number
  of this entry. The file table's Phase 0 on the matcher's files was not used.
- `scratch/.metadata_never_index` keeps Spotlight off the run's files.

**Exit.** Every item of the phase has its row above: the three trees and their gates; commits, compilers, load and
disk; the premises and the file table's owners (every file of the table exists but the new ones of Phases 2 and 3 and
Phase 4's report);
the inputs frozen (`inputs/`, with checksums) and the command lines checked against the UI (`ncls`, `mskdiam`,
`nparts`, `nthr`, `nsample` and `nstages` are inputs of `solve2D`; `ncunits` and `ncpus` are parameters the command
line accepts); W's and T1's
identity twice; T1 to T4 at seed 1 on H1 and C3 with the step table by stage, one lane start a run and the terminal
pass's cost; the C3 block; the tools. The quality rule ran on the base's seeds 1 to 5 against 6 to 10 and flagged
nothing. `scripts/check_tree.sh` passes on the tree.

### Phase 1, the search on the card (2026-12-24, M5 Ultra, 03:10 to 06:05; done)

Evidence paths are under `~/agent_runs/solve2d_card/scratch/keep/` as before. Nothing is committed or staged.

**In short.** `mlx` is a key of `solve2D`, `refine2D` and `solve2D_chunks`, and under `mlx=yes` every pass of a
`solve2D` run takes the card for its search: stage 1's class scores and both tables' fill run on the calculator's
matching device, unchanged from 3D, with the classes as the directions of one state. The whole run in the card's
layout (G3) takes 22 s on streptavidin against 54 s on the host (C3), 109 s against 248 s on TRPV1 with 200 classes,
117 s against 289 s with 300, and 13 s against 16 s on beta-galactosidase; the table fill went from 143 s to 9 s of
the matcher on TRPV1. With `mlx=no` every identity case is the base's byte for byte. Decision 11's rule gives
**pool**: every class screened is slower by 5, 10 and 14 % on three of the four points. Three things for the
maintainer's eye: (1) **the card route leaves fewer classes populated** (72 against 82 to 89 of 100 on
streptavidin, 149 against 170 to 174 of 200 and 174 against 214 of 300 on TRPV1), with the stage lines equal or
better; (2) **on the first centring pass every class screened finds far better poses than either pool**, the host's
or the card's (4.8 nats a particle below the host's loss on TRPV1, a better least loss for 46 % of the particles),
which decision 11's rule does not weigh; (3) **the early stages' lines are noisier than Phase 0's seeds showed**: beta-galactosidase's
statistic takes two values on every route and TRPV1's stage 2 moves by three shells from seed to seed on the host
too, so two flags of section 6's early-stage rule were the base's own spread (diagnosed below with more seeds).
What is left of the matcher on the card's route is the class sums and the preparation (36 s and 29 s of 90 s on
TRPV1), Phase 2's subject in Phase 2's order.

**What was built** (the working tree's diff against `949232b38`: fifteen source files, the three generated
reference pages, two policies, the notes' index and this page).

| File | Change |
| --- | --- |
| `ui/simple/simple_ui_refine2D.f90` | `mlx` on `refine2D`, `solve2D` and `solve2D_chunks`, Developer level, the compute group |
| `commanders/simple/simple_commanders_solve2D.f90` | `solve2D_chunks` sets a given `mlx` on its chunks' command line |
| `strategies/parallelization/simple_refine2D_strategy.f90` | the distributed master hands every part `yes` or `no` (`parts_mlx_key`) where the key is given |
| `strategies/search/simple_matcher_gpu_pass.f90` | `load_match2D` (the 2D table's load, its tail shared with the 3D one), `load_rows2D` and `score_rows2D` (stage 1's rows into the 2D search state) |
| `strategies/search/simple_strategy2D_matcher.f90` | the pass object in `refine2D_exec`: its route, the rows' load and a batch's scores, the table's load, the release, the bench record's GPU lines |
| `strategies/search/probabilistic/simple_eul_prob_tab2D.f90` | `load_match` and `fill_tab_match_range`: both tables' fill on the device; `sparse_neighbourhood` shared with the host's sparse fill |
| `strategies/search/simple_strategy2D_alloc.f90`, `_srch.f90`, `_greedy.f90`, `_snhc_smpl.f90` | a batch's rows in the search state (`row_corrs`, `row_inpls`, `row_n`), `card_row`, and the two strategies of stage 1 reading a class's score and rotation from it |
| `commanders/test/simple_polar_matching_bench.f90` | routes `2D_dense_card` and `2D_sparse_card` (in `suite=fills` by their number), a class left out of a fill, `get_toolbox` |
| `strategies/search/probabilistic/simple_eul_prob_tab2D_tester.f90`, `commanders/test/simple_commanders_test_class.f90`, `ui/simple_test/simple_test_ui_class.f90` | the suites `2D table on the device` (fast gate, 29 assertions) and `2D table on the device matrix` (nightly, 42) |
| `commanders/test/simple_commanders_test_highlevel_workflow.f90` | `simulated_workflow` passes `mlx` to its `solve2D` |
| `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/2D/solve2D_policy.md`, `AI_notes/notes/README.md` | the contract: what takes the route in 2D, the key's chain, the tests' row; the index's status |
| `docs/reference/programs/refine2D.md`, `solve2D.md`, `solve2D_chunks.md` | regenerated (`scripts/command_reference.py`) |

Not touched, though the file table offered them: the port, the calculator and the MLX device (`pftc/`): the match
for classes needed no change and no kernel; `simple_eul_prob_fill_flow.f90` (its `flow_batch` is used as it is);
`simple_strategy2D_prob.f90`; `simple_strategy2D_snhc.f90` (plain `snhc` samples among whole rows and no stage runs
it: it stays on the host); the controller and the chunk object (a stage's command line is a copy of the run's);
`simple_gpu_budget.f90` and `simple_gpu_traffic.f90` (the pass's existing accounting serves). Two files got a place
in the file table first (ruling R4): `simple_refine2D_strategy.f90` for this phase (the master's hand-over of the
route is its job, as in 3D), and `ui/simple_test/simple_test_ui_class.f90` (the `test_registry` check wants a new
suite's name in the test UI's list).

**How the 2D fill uses the device.**

- The load: the active classes as `nact` directions of one state; the pairs fitted a particle are the classes the
  host's fill refines (the dense table's neighbourhood, a tenth of the classes capped by `npeaks_inpl`; the sparse
  table's `smpl_ncls` of the iteration); the pool's floor is twice that, as the host's candidate pool. A pass has
  the form when it is a `prob` or `prob_neigh` pass with shifts on the map path under `objfun=euclid`, outside the
  stream's pool and `tseries`, and not the students' teacher. Anything else runs on the host and logs
  `COMPUTE ROUTE CPU (mlx=yes: this pass has no GPU route)`.
- A particle's lattice is chosen as the host chooses its map (`shift_needs_disk`, the prior for a particle not yet
  centred). On streptavidin's first centring pass the device made no centring lattice and a particle not yet
  centred searched the disk under the prior; where the device makes one, such a particle takes its centre first and
  then the window about it, as in 3D.
- The dense table takes every active class's drawn row and replaces a class's entry by its fitted pair where the
  pair's loss is below the drawn one. **A reading of section 2 for the sparse table:** section 2 says every active
  class is scored; the sparse table's rule (the first classes of the keyed order up to the iteration's bound, every
  class for a particle on the disk, a seeded particle's candidates alone) is applied through the port's mark for an
  unscored pair, so the excluded classes get no row and the pool and the fits stay inside the rule's classes. A
  pool over classes the rule excludes would spend the fits on them. On every pass compared, both routes hold the
  same candidates for every particle.
- Stage 1 (decision 12): a pass of rows alone; `strategy2D_greedy` and `strategy2D_snhc_smpl` take a class's best
  score and its rotation from the batch's row and score on the host where there is none. Stage 1 ends at the host's
  shell or one above it (T1 7; T2 15 at seed 1 and 14 at seeds 2 to 5, against 14; T3 12; T4 14), so the fallback
  to whole in-plane rows is not taken.
- This phase keeps the particle on the host: a tile's terms are gathered from the host's transforms.

**Decision 11** (`runs/p1_forms_rows.tsv`, `tools/forms_table.py`; the prototype is the tree's fill with one load
argument changed, `src_proto1.patch`; G3, seed 1, two runs an arm in turn on a quiet machine, 03:39 to 04:27).

| Point | Form | Wall, two runs (s) | Stage shells, run 1 | run 2 | Populated classes | Median population |
| --- | --- | --- | --- | --- | --- | --- |
| T1 | pool | 21.1, 21.3 | 7 10 18 20 23 32 | 7 10 16 22 26 31 | 67, 66 | 15, 15 |
| T1 | all | 22.1, 22.3 | 7 12 19 20 26 26 | 7 10 18 20 23 28 | 58, 61 | 18, 16 |
| T2 | pool | 109.7, 109.2 | 15 23 35 37 38 38 | 15 23 35 36 38 38 | 147, 139 | 40, 48 |
| T2 | all | 119.6, 120.3 | 15 19 36 36 38 38 | 15 23 36 36 38 37 | 118, 112 | 130, 159 |
| T3 | pool | 13.2, 12.8 | 12 16 16 21 18 17 | 12 16 17 21 21 17 | 43, 44 | 66, 62 |
| T3 | all | 12.8, 12.8 | 12 22 16 21 21 22 | 12 22 16 21 21 22 | 42, 42 | 70, 70 |
| T4 | pool | 117.1, 116.7 | 14 16 35 36 38 38 | 14 17 34 36 38 38 | 170, 165 | 31, 33 |
| T4 | all | 134.3, 133.3 | 14 17 34 36 38 38 | 14 18 35 36 38 38 | 132, 133 | 125, 103 |

*All* less *pool*: +1.0 s on T1 (+4.7 %), +10.5 s on T2 (+9.6 %), +16.9 s on T4 (+14.5 %), -0.2 s on T3; an arm's two
runs differ by 0.0 to 1.0 s. *All* is slower beyond the noise on three points, so **pool is taken**, as the rule
says; the tree held it already and nothing of the prototype entered. *All*'s other numbers, which the rule does not
weigh: it finds better poses on the first centring pass (next table), it is never on beta-galactosidase's low side
at stage 2 or at the end (ten seeds, below), and it leaves the fewest classes populated, with three times the
median population on TRPV1.

**One pass against the host** (the same start: a C3 run of the base stopped before the stage by an instrument,
`src_inst.patch`; the host's pass and the card's from copies of it; every assigned row dumped by the prototype;
`runs/op1_<point>_s<stage>.cmp.txt`). Card less host, a loss times the particle's temperature in nats; the score is
the negative.

| Point, stage | Committed loss, pool | *all* | Least loss worse / better by a nat, pool | *all* | Same class, pool | Fill a part, host / pool (s) |
| --- | ---: | ---: | --- | --- | ---: | --- |
| T1, 2 (dense, every particle on the disk) | +0.116 | -0.373 | 19.3 / 15.3 % | 18.3 / 26.5 % | 36 % | 3.2 / 0.06 |
| T1, 3 (sparse) | -0.948 | -1.184 | 9.7 / 28.4 % | 10.0 / 32.3 % | 28 % | 1.6 / 0.2 |
| T1, 6 (dense) | -0.229 | -0.654 | 0.5 / 7.0 % | 0.4 / 12.3 % | 92 % | 2.3 / 0.1 |
| T2, 2 (dense, every particle on the disk) | -0.078 | -4.842 | 9.4 / 10.8 % | 10.7 / 45.7 % | 72 % | 14.5 / 0.3 |
| T2, 3 (sparse) | -0.608 | -0.947 | 1.4 / 13.6 % | 1.4 / 18.0 % | 59 % | 5.3 / 0.3 |
| T2, 6 (dense) | -0.231 | -0.431 | 0.8 / 6.5 % | 0.7 / 8.3 % | 96 % | 14.5 / 0.7 |
| T3, 2 (dense, every particle on the disk) | -0.255 | -2.666 | 7.5 / 14.7 % | 10.0 / 31.2 % | 87 % | 0.4 / 0.03 |

- The gate's bound (*measured*, ruling R5): the card's mean committed loss may exceed the host's by at most
  **0.35 nats** a particle, three times the 0.116 of T1's first centring pass, frozen at 03:46 before T2 was run.
  T2 and T3 hold it at every stage looked at, as do T1's stages 3 and 6: the card's mean score is above the host's
  everywhere but on the measurement the bound comes from.
- An entry no search touched is the host's: the median difference is at most 1.2e-3 nats on every pass, and 0.004
  to 0.12 % of them differ by more than 0.01 nat (a changed draw). Both routes hold the same candidates for every
  particle.
- The arms are the prototype's: the tree's fill of 03:31 plus the dump. The tree's fill has not changed since
  but for comments and one refusal (`set_inpl_marginal` after a load), so the pool arm is the final tree's search.
- The posterior width of a committed shift is narrower on the card: a median of 1.56 against 2.32 px after T1's
  first centring pass, 0.03 against 0.75 px on T2 and 0.01 against 0.67 px on T3. Fewer particles return to the disk.

**Smoke on the final tree** (`frozen/p1`, G3 against Phase 0's C3 run at seed 1, a quiet machine, 05:24 to 05:33;
`runs/p1t_rows.tsv`, `p1t_cmp.txt`, `p1t_<point>_G3_s1.steps.txt`). The matcher's steps are the slowest part of each
pass summed over the run; C3's stage shells are the medians of its seeds (ten on T1 and T3, three on T2, one on T4).

| Point | Layout | Whole run (s) | Matcher (s) | Table fill | Class sums | Preparation | Reading | Classic search | Assignment | Stage shells | Populated classes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| T1 | C3 | 53.7 | 46.8 | 33.1 | 7.7 | 3.3 | 0.3 | 0.5 | 0.2 | 7 9 16.5 19 20 22 | 82 to 89 |
| T1 | G3 | 21.5 | 14.7 | 1.6 | 7.0 | 3.2 | 0.3 | 0.4 | 0.0 | 7 11 18 20 26 32 | 72 |
| T2 | C3 | 247.8 | 228.4 | 143.2 | 36.5 | 29.2 | 9.1 | 5.3 | 1.5 | 14 21 35 36 38 38 | 170 to 174 |
| T2 | G3 | 109.2 | 90.1 | 8.9 | 35.8 | 28.8 | 9.0 | 3.2 | 1.1 | 15 18 34 36 38 38 | 149 |
| T3 | C3 | 15.7 | 11.9 | 3.7 | 2.5 | 2.5 | 0.9 | 0.3 | 0.0 | 12 17.5 17 21 21 21 | 43 to 47 |
| T3 | G3 | 12.9 | 9.1 | 0.7 | 2.5 | 2.4 | 1.0 | 0.3 | 0.0 | 12 16 17 17 21 17 | 42 |
| T4 | C3 | 288.6 | 264.7 | 176.0 | 36.4 | 29.2 | 9.1 | 6.8 | 2.4 | 14 17 34 36 38 37 | 214 |
| T4 | G3 | 116.9 | 93.2 | 10.3 | 35.7 | 28.9 | 9.0 | 3.2 | 1.9 | 14 17 35 36 38 37 | 174 |

- The whole run is 2.5, 2.3, 1.2 and 2.5 times faster. The fill's step by its own timer: 33.1 to 1.6 s, 143.2 to
  8.9 s, 3.7 to 0.7 s, 176.0 to 10.3 s. Stage 1's search: 0.15 to 0.10 s, 3.0 to 0.8 s, 0.05 to 0.05 s and 4.4 to
  0.9 s; an earlier smoke of the same code (`runs/p1s_*`, before two guards were added) had 0.26 s and 0.14 s on
  T1 and T3, so on the two small points that step is within its own noise of the host's.
- **Early stages.** No stage of T1 or T4 is more than two shells below C3's median. Two are flagged and diagnosed
  below: T2's stage 2 (18 against 21) and T3's stages 4 and 6 (17 against 21).
- **The profile does not contradict Phase 2's order.** On TRPV1 the class sums are 36 s and the preparation 29 s of
  the matcher's 90 s, the fill 9 s, the reading 9 s. The sums are the larger, and they need the particle on the
  card first, which is Phase 2's first step.
- Memory rule: 90 GPU records a run (30 `prob`, 45 `prob_neigh`, 15 `snhc_smpl`); MLX's peak less the resident
  bytes is at most 0.14 of the work share on the four smoke runs and 0.17 over every other card run of the phase
  (decision 11's 16, the first smoke's four, the layout checks, the diagnosis runs); no breach, T4 included
  (`runs/p1t_records.txt`, `p1_forms_records.txt`, `p1s_records.txt`, `d2_records.txt`).

**Fewer populated classes** (reported, not gated). The final ranking holds fewer populated classes on the card's
route at every point: T1 66 to 72 (C3 82 to 89), T2 139 to 152 (170 to 174), T4 161 to 174 (214), T3 39 to 46
(43 to 47, ten seeds on each route); *all* fewer still (58 to 61, 112 to 118, 132 to 133, 36 to 42). One pass from the
same start does not show it (89 populated on all three arms after T1's stage 2 and 3, 88 or 89 after stage 6): it
builds up over the iterations. What the passes show: the card's fitted pairs have lower losses than the host's
refined entries (the table above), the particles' posteriors over classes are sharper from stage 3 on, and the
shift widths narrower. A refined entry's loss on the card is the host's own kernel's at that pose to 1.2e-7 (the
new tests), so the lower losses are better poses of the same objective, not another score. Whether fewer, fuller
classes are wanted is the maintainer's call; the quality rule's statistic rises with a class's population, so it
cannot judge it. Phase 4's block reports the count beside every line.

**Diagnosis of beta-galactosidase's early stages** (section 6; `runs/d3_rows.tsv`, `tools/d3_table.py`: seeds 1 to
10, C3 on the base, G3 with the pool and G3 with every class on the prototype, 30 runs, not timed). The first card
run on T3 ended stage 2 at shell 16 against C3's 21, 21, 22.

| Arm | Stage 2 shells, seeds 1 to 10 | On the low side (below 19) | Final shells | On the low side | Stage 5 on the low side | Populated |
| --- | --- | ---: | --- | ---: | ---: | --- |
| C3 (base) | 22 21 21 16 18 16 21 16 17 17 | 6 | 17 22 21 21 21 21 18 22 22 17 | 3 | 2 | 43 to 47 |
| G3, pool | 16 22 16 22 16 17 21 22 20 22 | 4 | 17 22 21 19 21 21 18 16 17 22 | 4 | 7 | 39 to 46 |
| G3, *all* | 23 21 22 22 22 22 22 21 23 22 | 0 | 22 21 22 22 22 22 22 21 24 22 | 0 | 2 | 36 to 42 |

The statistic takes two values on this set, about 15 A or about 20 A, on every route; Phase 0's three C3 seeds were
all on the high side at stage 2, while six of ten are on the low side. The pool is not below the host at stage 2
(a median of 20.5 against 17.5) nor at the end (20 against 21, four low against three). It is on the low side more
often at stage 5 (seven against two; Fisher's two-sided p about 0.07, one stage of five looked at): a lead for
Phase 4's seeds, not a finding. From here on T3's stages are read against these ten seeds' medians
(`tools/smoke_cmp.py`); against them the final smoke's T3 run is two shells or less below at every stage but 4 and
6 (17 against 21), where C3's own seeds span 16 to 23 and 17 to 22.

**Diagnosis of TRPV1's stage 2** (`runs/d2_lines.txt`, `d2_rows.tsv`; G3 on the final tree at seeds 2 to 5, C3 on
the base at seeds 4 and 5 through stage 2, not timed). The final smoke's T2 run ended stage 2 at shell 18 against
C3's 20, 21, 21.

| Arm | Stage 2 shells, seeds 1 to 5 | Median | Later stages |
| --- | --- | ---: | --- |
| C3 (base) | 20 21 21 18 21 | 21 | seeds 1 to 3: 35 36 38 38, 34 36 38 38, 35 36 38 37 |
| G3 (final tree) | 18 22 25 21 19 | 21 | 34 36 38 38, 34 36 38 38, 35 37 38 38, 34 36 38 38, 35 37 38 38 |

The host's own seed 4 is at shell 18. At seed 1 the four card runs of this search (two of the prototype's pool arm
and both smokes) gave 23, 23, 22 and 18: the line moves from run to run at one seed, as Phase 0 found for a run at
ten threads. In the low run the iteration lines of stage 2 are those of the high runs: the share of particles at
their best class within a point, the effective classes a particle within 0.1, the particles on the disk within a
few percent. The card's median
over five seeds is the host's, and its later stages are the host's. The card's runs end at shell 38 at all five
seeds, with 142 to 152 classes populated.

**Tests and their plants.**

- `unit_pftc_align2D3D`, suite `2D table on the device` (29 assertions, 1.3 s, the stand-in): both tables against
  the host's fill (the same classes a particle; an entry no search touched has the host's drawn rotation and its
  loss within 2e-6; more than one fitted pair a particle taken), a class left out, a refined entry's loss against
  the host's kernel at its class, rotation and shift, stage 1's rows against the host's scores.
- `lib_polar_matching`, suite `2D table on the device matrix` (42 assertions, 9 s): the stand-in at 90 classes and
  48 particles with the counts judged (the best entry on the window worse by a nat for no more particles than
  better, the planted class found no less often than by the host), the GPU's tables against the stand-in's and the
  same bytes at one thread, again and at a team, stage 1's rows from the GPU.
- Bounds: the 3D ones throughout (2e-6 relative, 2e-5 px, 3e-3 px for a width, ten changed draws in 10,000 plus
  two, 4e-4 nats for a least loss). Seen: 1.2e-7, 3.2e-6 px, 4.9e-4 px, one changed draw in 3,644 and in 2,257, and
  5.3e-5 nats. No new bound but the one-pass gate's.
- `polar_matching_bench suite=fills nthr=8` on the final install: exit 0 in 453 s, 120 of 120 configurations give
  their reference's entries (ten routes, one and two states, six configurations of threads, batches and parts
  each), the two card routes among them (`runs/p1_fills/`). On the device's stand-in a card route takes the
  bench's small harness: at the full one the stand-in, the double-precision reference on one thread, did not
  finish a fill in four minutes.
- Plants, each shown to fail on the final tree and restored (`runs/p1_plants.txt`, `tools/p1_plants.py`; the
  restored tree passes 29 of 29 and 42 of 42): an inactive class scored (a class left out has 6 and 4 entries); a
  shift of the wrong sign (the pose's loss, dense and sparse); the first fitted pair alone (the count of pairs); the tiles' order taken as the batch's (7 assertions; and stage 1's rows:
  score and rotation, stand-in and GPU); the sparse rule ignored (60 and 1,080 entries of the device's alone);
  the rows' rotation ignored. Halves swapped has no plant of its own in this phase's code, which chooses no half
  (`flow_batch%cut` and the device do, with their plants in the 3D suites); the tile-order plant shows that the
  cases are sensitive to which particle a row belongs to.

**The key's chain** (`runs/p1_chain.txt`, `runs/ch_*`, `tools/p1_chain.sh`; T1, seed 1, the final installs):
`solve2D_chunks nchunks=2 mlx=yes`: each chunk's command line holds `mlx=yes` and the chunks' 180 part records are
on the GPU. `mlx=auto` over three parts: `PARTS COMPUTE ROUTE mlx=yes (the master's look: GPU (mlx=auto))` at every
stage, 90 of 90 records on the GPU. Shared memory, `nthr=30 mlx=yes`: 30 of 30, 26.5 s, shells 7 13 19 21 21 21.
A `refine2D refine=snhc mlx=yes` pass: on the host, `COMPUTE ROUTE CPU (mlx=yes: this pass has no GPU route)`. On
the build without MLX: `mlx=yes` is refused at the parameters' check with the reason, and `mlx=auto` runs on the
host: `PARTS COMPUTE ROUTE mlx=no (the master's look: CPU (mlx=auto: built without MLX))`.

**Exit.**

| Item | Result |
| --- | --- |
| `unit_pftc_align2D3D`, `gpu_route`, `lib_polar_matching` with and without the key | On `frozen/p1` (`runs/suites_p1_rel_mlx/summary.txt`): 10,136 assertions without the key and 10,136 with `mlx=yes`; 2,710 and 2,713; 1,842 and 1,842; `unit_reconstruction` 3,079; none failed. The base had 10,107, 2,713 (`mlx=yes`), 1,800 and 3,079: **the 3D suites are unchanged**, the differences are the 29 and 42 new assertions. On the build without MLX (`runs/suites_p1_rel_nomlx/`): 9,782, 1,768, 1,190, 3,079; none failed. |
| The new checks with their plants | above: seven plants, each failing its assertion |
| Identity, `mlx=no`, one thread, against the base's first run (`runs/p1_identity.txt`, `idcmp_p1_*`) | **Identical.** W (`simulated_workflow suite=6vxx`): 189 files the same, none differing or missing. T1 in shared memory through stage 3: 69 payloads compared, 0 differing; over two parts through stage 3: 69, 0; over two parts through stage 4 (the `prob_neigh` stage): 89, 0. The files that differ are no payloads (the project file, whose records are compared; `metadata.json`; the lanes' logs), as between the base's own two runs. |
| The one-pass gate, T1 and T2 | holds: the table above; the bound 0.35 nats |
| The smoke on T1 to T4 against C3 by stage | above; two flags, both diagnosed as the base's own spread |
| The memory rule | no breach in any GPU record of any run of the phase; T4 in both smokes and in decision 11's block |
| Decision 11's table | above: pool |
| Release with MLX | built (no warning in the increments; a full build has the base's one, `simple_ui_visibility_tester.f90:152`); fast gate 15 of 15 (`builds/wt_rel_mlx.logs/re_fast_gate.log`); its install is `frozen/p1` |
| Debug with MLX | built, no warning; fast gate 15 of 15 (`builds/wt_dbg_mlx.logs/`); the gate's budget warning alone (165 s of entries against 60 s; 152 s on the base) |
| Release without MLX | built, the base's one warning; fast gate 15 of 15 (`builds/wt_rel_nomlx.logs/`); its install is `frozen/p1_nomlx` |
| `scripts/check_tree.sh`; the declarations' layout of every touched file; `check.py mlx_seam` | passed, exit 0 (`runs/p1_check_tree.log`) |

Two guards and five procedure headers changed after the first round of these checks (the review below), so the
plants, the smoke, identity, the suites, the fills suite, the key's chain and the builds were all run again on the
tree as it stands. The first round's records are kept (`p1pre`, `p1s`, `chain_pre`): the same identity verdicts,
suite counts and plant failures; the first smoke's lines are in the diagnoses above. No other run's driver was
alive at a block's start (`engine/host_probe.sh`), and every timed run waited for a load of at most 3.

**An independent reading of the production diff** (a second agent, read-only, nothing built by it) found no
crash, bounds or data-sharing defect and read the index conventions, the lifetimes, the `mlx=no` paths and the
passes' eligibility as correct. What it raised: stage 1 on the card takes a class's best rotation where the host
draws among the best few (decision 12 as written; now said in both policies); `card_row` could read rows for a
search object without a batch position (not reachable; guarded); `set_inpl_marginal` after a load would leave the
marginals unmade (no caller; refused); the 2D policy's list of passes without a form was too wide (corrected);
five procedure headers of mine were over the policy's three lines (trimmed); and one limit left as it is, for
Phase 3: **`solve2D_chunks` with `nchunks_in_parallel` above 1** (the default is one chunk at a time) runs several
`solve2D` runs at once, and each run's parts take their share of the device as if their run were alone. The
memory rule's largest record is 0.17 of a work share, so nothing is near a limit on these points, but the
accounting is one run's.

**Decisions and readings of this phase**, beyond those above.

- The device, its port and the calculator are unchanged, so the 3D suites cannot have moved for that reason; the
  3D load's tail in `matcher_gpu_pass` is now two private routines the 2D load shares.
- `mlx` goes to the parts only where the command line has it: a run without the key writes the job description
  it wrote before.
- The log line `COMPUTE ROUTE` is printed as in 3D: by the load of a pass with a form, and by the pass itself
  where the key asks for the card and the pass has none.
- Rulings first applied here: R4 (the two rows above), R5 (the 0.35 nats), R6 (decision 8: the device's lattice
  screen and quadratic fit, nothing of the host's gradient search; decision 9: the neighbourhood rule kept;
  decision 10: `solve2D_chunks` in, the stream's pool out by `l_stream`).
- The house check's closing line offers to lower the ledger's `file_header` entry of the 2D table's tester (its
  header went from over six lines to six). The ledger is not among this phase's files: left for the maintainer
  (`scripts/house/check.py --lower`).
- Tools added under `tools/`: `onepass_run.sh`, `p1_onepass.sh`, `rows_cmp.py`, `p1_forms.sh`, `forms_table.py`,
  `p1_smoke.sh`, `smoke_cmp.py`, `p1_t3diag.sh`, `d3_table.py`, `p1_t2diag.sh`, `p1_plants.py`, `t2d.sh`,
  `run_prg.sh`, `p1_identity.sh`, `p1_suites.sh`.
- Disk: 41 to 51 GB free through the phase, against the hook's floor of 40. Removed for space once their numbers
  were written: every build tree (the installs `frozen/p1`, `frozen/p1_nomlx`, `frozen/base` and
  `frozen/inst_base` stay; a tree is rebuilt in a minute or two), the prototype's and the instrument's source
  trees (their patches stay), the saved starts of T1 before stage 6 and of T2 before stages 3 and 6 (those before
  stage 2 of T1, T2 and T3 and before stage 3 of T1 stay), the identity candidates' data, and the even, odd and
  merged final stacks of every kept run but the final smoke's and Phase 0's C3 seed 1 of each point (ranked stack,
  JPEG, checksums, logs, `BENCH` and FRC files stay).

### Phase 2, the particle stays on the card (2026-12-24, M5 Ultra, 06:06 to 08:05; done)

Evidence paths are under `~/agent_runs/solve2d_card/scratch/keep/` as before. Nothing is committed or staged.

**In short.** On a pass whose search is on the card the particle now goes up once, as its raw image, and nothing of
its transform comes back: its preparation (the 3D preparation device, unchanged), its sigma2 residual, the committed
class's in-plane row and its class sums are made there, and the sums come down once a pass to the class averager,
which writes the part's contribution as before. A pass is whole on one route; no record of any run of the phase
pairs a preparation on one route with sums on the other. The whole run in G3 takes 14.0 s on streptavidin (Phase 1:
21.5 s; the host's C3: 53 s), 57.5 s on TRPV1 with 200 classes (109 s; 250 s), 65.3 s with 300 (117 s; 289 s) and
9.6 s on beta-galactosidase (12.9 s; 16 s). The class sums went from 35.8 s to 1.2 s of the matcher on TRPV1 and the
preparation from 28.8 s to 11.2 s. The card's sums are the host's from the same poses to 1.4e-6 to 1.7e-6 (weighted
values) and 3e-7 to 8e-7 (squared transfer) on every pass looked at, and one pass of this tree commits the same
class as Phase 1's card pass for 99.8 to 100 % of the particles. With `mlx=no` every identity case is the base's
byte for byte. Three things for the maintainer's eye: (1) **a rounding tie in the host's accumulation decides a
window**, and the device follows the M5's compiled code by a fused product (below; not validated on a host that
does not fuse); (2) **the device memory of a 2D batch is checked at the open but is in no demand yet** (Phase 3's
item); (3) TRPV1's run at seed 1 ends with 139 populated classes, three below the lowest of Phase 1's six card runs
(142 to 152): one run, a lead for Phase 4's seeds.

**What was built.**

| Files | What |
| --- | --- |
| `class/simple_cavg_sum_device.f90`, `_factory.f90`, `class/mlx/simple_cavg_sum_device_mlx.f90`, `class/mlx/mlx.inf` (new) | The class sums' port, factory and device: `open` (the classes, the box, a table a sample and half, the most planes a batch hands), `add` (host planes), `add_held` (observations held on the device), `fetch` (both halves of every class, once). Three kernels: the edge's mean from the transform, the planes (transfer function, shift, the edge's term at the origin), and a gather: a thread a stored point of a class's half takes the samples whose window reaches it, its mate or its aliases, so no thread adds to another's sum. No stand-in: the port has no host form, as the insertion's has none |
| `mlx/mlx/simple_gpu_kb_window.f90` (new), `mlx/mlx/simple_gpu_kernel_text.f90`, `volume/mlx/simple_rec_insert_device_mlx.f90` | The three-tap window's fit and its kernel text moved out of the insertion device, one copy for both; `K_FMA` in the kernels' shared text |
| `class/simple_classaverager.f90`, `_restore.f90` | `cavger_device_setup` (the table from the plane grid, the sigma2 weights under `ml_reg`), `cavger_device_poses` (a batch's records as planes and poses, the populations counted), `cavger_take_device_sums` |
| `pftc/simple_pftc_device.f90`, `simple_polarft_calc.f90`, `simple_polarft_match.f90`, `pftc/mlx/simple_pftc_match_device_mlx.f90` | `match_inplane_rows`: for pairs of a held particle and a class, the loss at every rotation at a shift (two kernels: the shifted particle, the rows) |
| `strategies/search/simple_matcher_gpu_ptcls.f90`, `simple_matcher_gpu_pass.f90`, `simple_matcher_ptcl_batch.f90`, `simple_strategy2D_matcher.f90` | The flow takes a class-sum device for a 2D pass and keeps the batch's observations in hand; `load_particles` for `ptcl2D`, `open_class_sums`, `score_inpl_rows2D`, `score_start_poses2D`; `refine2D_exec`: the batch read and sent raw, residuals in one call a batch, the sums' poses a batch, the sums taken once; the record's line `particles and class sums on the GPU` |
| `strategies/search/simple_strategy2D_alloc.f90`, `_srch.f90`, `_greedy.f90`, `_snhc_smpl.f90`, `probabilistic/simple_strategy2D_prob.f90` | The search state of a held batch (`inpl_rows`, `prev_corrs`, `prev_classes`); `prep4srch`, the two classic searches and `insert_inplane` read no host transform where the particles are held; `keyed_populated_class`, the keyed pick's one owner |
| `mlx/simple_gpu_traffic.f90` | Two crossings: class sums, in-plane rows |
| `class/simple_cavg_sum_device_tester.f90`, `class/simple_classaverager_device_tester.f90` (new), `pftc/simple_polarft_mlx_tester.f90`, `commanders/test/simple_test_pftc_ref_fixture.f90`, `simple_commanders_test_class.f90`, `ui/simple_test/simple_test_ui_class.f90`, `scripts/mlx_cuda_text.py` | Tests, below |
| `AI_notes/policies/mlx_backend_policy.md` (sections 1, 6, 8, 11), `AI_notes/policies/2D/solve2D_policy.md` (the GPU route) | The contracts as built |

The preparation device and its port needed no change (`image/simple_ptcl_prep_device.f90`,
`image/mlx/simple_ptcl_prep_device_mlx.f90`, `simple_matcher_2Dprep.f90`, `simple_classaverager_core.f90`,
`simple_gpu_budget.f90`, `src/CMakeLists.txt` are untouched): the 2D pass hands it the masks the builder chose for
each particle and takes its observation, which is the plane the host's class sums are made from before the
transfer function and the shift.

**The devices against the reference and the host** (section 6; each with its plants, which fail their assertions).

- `test=gpu_route suite=class_sum_device` (62 assertions): the device's sums against the spreading in double
  precision from the numbers the device was given (`reference_class_sum`, the host's window and wraps): 6.3e-6 for
  the weighted values and 1.8e-6 for the weights, within the insertion's bounds (2.5e-5, 1.7e-5); no new bound.
  Plants: a plane off by one (1.52 and 0.52), a shift's sign (1.42), the halves' weights swapped (0.45 and 0.18),
  a weight ignored (0.50 and 0.37). Held observations against the same handed over as host planes, their edges'
  means by direct sums on the host: 5.1e-9 and 2.0e-9 (bound 1e-6). A batch past the work share and one of more
  planes than the open's are refused by status. `lib_polar_matching suite=class_sum_device_matrix` (34): three more
  sizes to 30 classes, 200 planes and 9 rotations a plane, and a held batch at box 64.
- `test=gpu_route suite=class_sums_against_the_host` (42; the tester is a submodule of the class averager's
  restoration, which holds the records and the sums): one batch of 24 raw images with shifts, both transfer forms,
  four classes, both halves and every fourth particle at three in-plane entries, through `cavger_update_sums` and
  through the preparation device, `cavger_device_setup`, `cavger_device_poses`, `add_held`, `fetch` and
  `cavger_take_device_sums`: 3.2e-7 and 1.9e-7 cropped (box 48 to 32), 5.0e-7 and 4.9e-7 not cropped; the
  populations equal. Bound: the frozen one below. Plants: the halves swapped (1.41, 1.41), an entry's weight
  ignored (5.6e-2, 1.7e-2), a shift's sign (0.40). **Not in this suite: `ml_reg`** (the table's sigma2 weights);
  the real passes below ran with it on.
- `test=gpu_route suite=polar_matching_device` (97, was 89): the in-plane rows against the host's row of the
  shifted particle, largest difference 2.4e-7 (bound 2e-6, the 3D one); a shift of the wrong sign planted
  (1.7e-2, 1.9e-2).
- `scripts/mlx_cuda_text.py`: the new folder and kernel family, five unit cases, the guard plant extended to two of
  the new kernels. `check --plant`: 49 kernels, `run --plant`: 72 cases, all as expected
  (`runs/p2_tests/cuda_check_2.log`, `cuda_run_2.log`).

**Class sums of one pass from the same poses on both routes** (an instrument outside the tree,
`src_proto2.patch`: a card pass also prepares its batches on the host and runs `cavger_update_sums` on the same
poses and entries; both sets of sums dumped; `tools/p2_sums.sh`, `sums_cmp.py`; `runs/q2b_<point>_s<stage>.cmp.txt`,
made again from the final tree). Relative root mean square over a part's classes, the three parts' range.

| Pass | Weighted values | Worst class | Squared transfer | Worst class |
| --- | --- | ---: | --- | ---: |
| T1, stage 2 (`prob`, `ml_reg`, eight in-plane entries a particle; the measurement) | 1.55e-6 to 1.60e-6 | 3.1e-6 | 5.6e-7 to 6.0e-7 | 8.8e-7 |
| T1, stage 3 (`prob_neigh`) | 1.63e-6 to 1.72e-6 | 5.1e-6 | 7.2e-7 to 8.4e-7 | 1.2e-6 |
| T1, stage 1 (rows, a fresh start, no entries) | 7.8e-7 | 8.9e-7 | 3.7e-7 to 4.5e-7 | 5.7e-7 |
| T2, stage 2 | 1.42e-6 to 1.45e-6 | 3.2e-6 | 6.7e-7 to 6.9e-7 | 1.1e-6 |
| T3, stage 2 | 1.45e-6 to 1.52e-6 | 2.7e-6 | 3.0e-7 to 3.4e-7 | 4.5e-7 |
| T1, `autoscale=no`, the last pass of a whole run (sums from uncropped particles, box 128) | 1.45e-6 to 1.52e-6 | 5.3e-6 | 5.9e-7 to 6.6e-7 | 9.0e-7 |

- The bound (*measured*, ruling R5): **6e-6 and 2e-6, a single class 1e-5 and 3e-6**, three times T1's stage-2 pass
  as first measured (1.86e-6 and 6.1e-7, worst class 3.24e-6 and 8.8e-7), frozen at 06:41 before any other pass
  was compared. Every pass holds it.
- **T3 did not hold it at first** (1.8e-5 to 3.7e-5, a class at 2.7e-4), and the cause is worth knowing. The
  difference sat at single lattice points in pairs three apart with opposite signs. The window's centre is the
  nearest lattice point of a sample's turned coordinate; on T3's grid (200 rotations, 60 shells) 24 rotations have
  a sample within 2e-6 of a half-integer (at 333 degrees the sample (32, 22) lies at 38.4999998), on T1's (176,
  44) none. The host's compiled accumulation fuses the second product into the sum and gets 38.5, hence 39; the
  kernel as first written did not, and took 38: 0.7 % of that sample's weight three points over, for every
  particle at that rotation. The gather now computes the coordinate as the host's code does (`K_FMA`), and T3
  holds the bound at 1.5e-6 (`runs/q2b_T3_s2_diag`, `q2b_T3_s2_fma`, `q2b_pre/`). The comparison was not rerun
  until it passed: the failure was diagnosed to the sample, the fix follows from it, and the bound was not moved.
  **A host whose compiler does not fuse that product takes the other window**; nothing here ran on one.
- The uncropped pairing is reachable (`autoscale=no`) though no point runs it: a whole run of 30 passes, its 90
  records with particles and sums on the card and `class sums from cropped particles : F`, status 0
  (`runs/q2b_T1_noscale2`; before the review's fixes `runs/q2b_T1_noscale`, 1.47e-6 to 1.49e-6).

**One pass from the same start, particle by particle** (`tools/p2_onepass.sh`, `runs/op2_<point>_s<stage>.cmp.txt`;
the starts of Phase 1; three arms: the host and the card on `frozen/p2`, and the card on `frozen/p1`, the same
search from particles prepared on the host).

| Point, stage | Same class, this card pass against Phase 1's | Mean score apart | Same class against the host (Phase 1) | Mean score, card less host | Parts' wall: host, Phase 1's card, this (s) |
| --- | ---: | ---: | ---: | ---: | --- |
| T1, 2 | 99.78 % | 4e-6 | 36.3 % (36 %) | -1.4e-4 | 4.5, 0.9, 0.3 |
| T1, 3 | 99.91 % | 2e-6 | 27.9 % (28 %) | +1.1e-3 | 2.7, 1.7, 0.4 |
| T2, 2 | 99.98 % | below 1e-6 | 72.3 % (72 %) | +1.4e-5 | 20.2, 3.9, 2.3 |
| T3, 2 | 100.00 % | below 1e-6 | 87.0 % (87 %) | +5.0e-5 | 0.9, 0.4, 0.4 |

The search is Phase 1's: the particles that change class between the two card arms (15 of 6,821, 6, 8 of 35,504,
none) are changed draws from the preparation's rounding. The score here is the project's (`exp(-loss)` of the
normalised loss); Phase 1's gate in nats needs the prototype's dump of the rows and was not run again, since the
fill is unchanged. A stage-1 pass of rows from a start with classes commits the same class for 87.25 % of the
particles against Phase 1's card pass, and Phase 1's card pass against itself a second time for 87.26 %: that
stage's class draw is the intrinsic stream's (`runs/op2_T1_s1b_*`).

**Smoke on the final tree** (`frozen/p2`, G3 at seed 1 against Phase 0's C3, a quiet machine, 07:28 to 07:34, loads
2.2 to 3.0 at the starts; `runs/p2t_rows.tsv`, `p2t_cmp.txt`, `p2t_records.txt`, `p2t_<point>_G3_s1.steps.txt`).
Phase 1's G3 run of the same seed beside it; the matcher's steps as in Phase 1's table.

| Point | Tree | Whole run (s) | Matcher (s) | Table fill | Class sums | Preparation | Reading | Classic search | Assignment | Stage shells | Populated classes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| T1 | Phase 1 | 21.5 | 14.7 | 1.6 | 7.0 | 3.2 | 0.3 | 0.4 | 0.0 | 7 11 18 20 26 32 | 72 |
| T1 | Phase 2 | 14.0 | 7.2 | 1.5 | 0.45 | 1.8 | 0.3 | 0.5 | 0.0 | 7 11 19 19 20 21 | 73 |
| T2 | Phase 1 | 109.2 | 90.1 | 8.9 | 35.8 | 28.8 | 9.0 | 3.2 | 1.1 | 15 18 34 36 38 38 | 149 |
| T2 | Phase 2 | 57.5 | 38.2 | 7.2 | 1.2 | 11.2 | 9.3 | 2.1 | 1.1 | 14 23 36 36 39 38 | 139 |
| T3 | Phase 1 | 12.9 | 9.1 | 0.7 | 2.5 | 2.4 | 1.0 | 0.3 | 0.0 | 12 16 17 17 21 17 | 42 |
| T3 | Phase 2 | 9.6 | 5.7 | 0.6 | 0.21 | 1.5 | 0.9 | 0.1 | 0.0 | 12 17 17 17 21 21 | 44 |
| T4 | Phase 1 | 116.9 | 93.2 | 10.3 | 35.7 | 28.9 | 9.0 | 3.2 | 1.9 | 14 17 35 36 38 37 | 174 |
| T4 | Phase 2 | 65.3 | 41.1 | 7.9 | 1.2 | 11.5 | 9.4 | 2.1 | 1.8 | 14 17 35 36 38 37 | 173 |

- Against C3 (53.2, 250.3, 16.4 and 288.6 s) the whole run is 3.8, 4.4, 1.7 and 4.4 times faster. The class sums'
  step by its own timer is 12 to 30 times shorter than on the host route, the preparation 1.6 to 2.6 times; what
  the preparation's remaining time holds (the hand-over of the raw images, the device's work, the powers back)
  was not split further.
  On TRPV1 the matcher is now reading 9.3 s, preparation 11.2 s, fill 7.2 s, searches and assignment 3.1 s, sums
  1.2 s of 38 s.
- **Early stages.** No stage of T1, T2 or T4 is more than two shells below C3's median. One flag: T3's stage 4
  at 17 against 21. It is the flag of Phase 1's final smoke at the same seed (17 at stages 4 and 6; here 17 at
  stage 4 and 21 at stage 6), where C3's ten seeds span 16 to 23; Phase 1's diagnosis of this set (the line takes
  two values, about 15 A or about 20 A, on every route) stands, and the one-pass table says the search has not
  changed. Nothing new was diagnosed.
- **Populated classes** (reported): 73, 139, 44, 173. T2's 139 is three below the lowest of Phase 1's six G3 runs
  over seeds 1 to 5 (142 to 152; C3 170 to 174); T4's 173 is inside Phase 1's two (161, 174). One run a point.
- **Memory rule and traffic:** in each of the four runs 90 of 90 records are on the GPU with particles and class
  sums there; MLX's peak less the resident bytes is at most 0.144, 0.195, 0.194 and 0.195 of the work share
  (T4: a peak of 0.92 GB against a work share of 4 GiB); no breach. `GPU bytes fetched, particle transforms` is 0
  in every record of every run of the phase. On T4 a pass sends 3.1 GB of raw images a part and fetches 52.7 MB
  of class sums, 10.2 MB of in-plane rows and 0.9 to 1.8 MB of residuals.

**A pass on the host and passes on the card in one `solve2D`** (`runs/x2_T1_G3_s1_nsample`: T1, G3,
`nsample=3400`, so the stages sample and the terminal greedy pass runs): status 0; 90 records on the GPU
(15 `snhc_smpl`, 30 `prob`, 45 `prob_neigh`) with particles and sums there, the terminal pass's 3 on the CPU
(`this pass has no GPU route`) with neither; no record with another pairing; stage lines 19.6, 15.2, 9.1, 6.9, 6.0
and 4.9 A, the run's fractional update with its carried sums included. The same on the Debug build: no runtime
error.

**The key's chain on the final tree** (`runs/p2_chain.txt`, T1, seed 1): `solve2D_chunks mlx=yes`: both chunks'
command lines carry it, 180 of 180 records on the GPU; `mlx=auto` over three parts: the master hands `yes`, 90 of
90; shared memory (`nthr=30 mlx=yes`): 30 of 30, shells 7 10 17 21 24 23, 79 classes; `refine2D refine=snhc
mlx=yes`: on the host, said in the log; the build without MLX refuses `mlx=yes` with its reason and runs `mlx=auto`
on the host.

**Exit.**

| Item | Result |
| --- | --- |
| The class-sum tester against `cavger_update_sums` and the reference, with its plants | above: 62 and 42 assertions on Release and on Debug, seven plants, each failing its assertion |
| Class averages of one pass from the same poses on both routes within the frozen bound | holds on six passes of three sets, cropped and not; the bound 6e-6 and 2e-6 |
| No particle transform in the traffic record | 0 bytes in every record of every card run (`tools/gpu_records.py` now reads the line and the pairing) |
| A pass on the host and a pass on the card each whole in one `solve2D` | above, Release and Debug |
| Identity, `mlx=no`, one thread, against the base's first run (`runs/p2_identity.txt`, `idcmp_p2_*`) | **Identical.** W (`simulated_workflow suite=6vxx`): 189 files the same, none differing or missing. T1 in shared memory through stage 3: 69 payloads compared, 0 differing; over two parts through stage 3: 69, 0; over two parts through stage 4: 89, 0 |
| Smoke | above |
| The memory rule at T4 | 0.195 of the work share at most in 90 records; no breach in any run of the phase |
| The 3D suites unchanged (`runs/suites_p2_rel_mlx/`, `suites_p2_rel_nomlx/`) | `unit_pftc_align2D3D` 10,136 with and without the key and `unit_reconstruction` 3,079, as Phase 1. `gpu_route` 2,822 and 2,825 with `mlx=yes` (2,710 and 2,713): the 112 more are the in-plane rows' 8, the class-sum device's 62 and the 42 against the host; every other suite's count is Phase 1's. `lib_polar_matching` 1,876 (1,842): the matrix suite's 34. None failed. Without MLX: 9,782, 3,079, 1,768 and 1,190, Phase 1's counts (the new suites skip) |
| Release with MLX | built, no warning in the increments; fast gate 15 of 15 (`runs/p2_tests/gate_wt_4.log`); its install is `frozen/p2` |
| Debug with MLX | built from scratch, no warning; fast gate 15 of 15 (`runs/p2_builds.nohup`, `p2_rebuilds.nohup`); the device suites and a whole run under its runtime checks, above |
| Release without MLX | built from scratch, the base's one warning; fast gate 15 of 15; its install is `frozen/p2_nomlx` |
| `scripts/check_tree.sh`; the declarations' layout of every touched file; `check.py mlx_seam` | passed, exit 0 (`runs/p2_check_tree.log`) |

**An independent reading of the production diff** (a second agent, read-only, nothing built by it) found no
mixed pairing that can be reached, no GPU call inside a parallel region, no index or size error, and no difference
from the host's sums on the paths it traced (states, halves, transfer forms, `ml_reg`, the origin's sample, shifts,
wraps, cropped and not, the short last batch, the populations). What it raised, and what was done before the exit
checks above were run:

- *A batch's device work in the class sums was not bounded or checked* (the open judged one plane). Now the setup
  carries the most planes a batch hands, one predicate (`cavg_sum_fit`) judges a batch's work against the work
  share at the open, as many batches wait as fit there (three at most), and a larger batch is refused by status;
  a refusal at the open stops under `mlx=yes` and runs the pass on the host under `mlx=auto`, before the first
  batch. **Left for Phase 3's demand**, which has the held batch and the card route's batch size as its items:
  the batch's transforms and observations in hand and the in-plane rows' work are in no resident count and no
  estimate; the sums hold their resident bytes without lowering the cache's cap (10 to 53 MB against a cap of
  20.9 GiB here).
- *The score written for a particle that falls back* was 0 where its stored class was none or emptied and the
  table gave it no populated class (the host scores the class `prep4srch` picks), and on a pass of rows it was
  the previous class's best over the rotations, not its score at the previous rotation. Now the pass scores the
  pose each search starts from on the device (`score_start_poses2D`), with the probabilistic routes' keyed pick
  from its one owner; class, rotation and shift were the host's already. A class the classic routes' stream picks
  keeps its row's best score, which only the search knows: said in the policy.
- *Plausible, not confirmed:* the tie above on a host that does not fuse. In the policy's limits.

**Decisions and readings of this phase**, beyond those above.

- Decision 12 is unchanged: stage 1 on the card takes a class's best rotation.
- The host's residual pass (`calc_sigma2`) does not run on a card pass: the residual comes from the matching
  device at the committed pose in one call a batch, as in 3D.
- The class averager's tester for the device is a submodule of the restoration submodule, not an addition to the
  insertion tester: the records and the sums it must drive are that submodule's.
- `polar_matching_bench suite=fills` was not run again: the fill, its tables and the bench are untouched by this
  phase.
- The house check's closing line offers to lower ledger entries (`file_header`, `block`, `use_only`,
  `visibility`, `public_attribute`). The ledger is not among this phase's files: left for the maintainer.
- Not verified: the hand-over's sigma2 weights under `ml_reg` in a suite (the real passes hold them); CUDA; a host
  without fused products; Linux.
- For the instructions, proposed and not applied: the class folder's skill should name the device's hand-over
  (`cavger_device_setup`, `cavger_device_poses`, `cavger_take_device_sums`) and that a card pass never calls
  `cavger_update_sums`; the modern-Fortran skill's vectorisation notes could say that a window's centre taken by
  `nint` of a compiled sum of products depends on whether the compiler fuses them.
- Tools added under `tools/`: `p2_sums.sh`, `sums_cmp.py`, `proto2_sync.sh`, `suite.sh`, `p2_builds.sh`,
  `p2_rebuilds.sh`, `p2_onepass.sh`, `p2_identity.sh`, `p2_chain.sh`, `p2_exit_chain.sh`; `gpu_records.py` reads
  the pairing and the particle-transform bytes. The instrument's tree and build stay (`src_proto2`,
  `builds/proto2_rel_mlx`, its patch beside them), as do the three build trees of the final tree.
- Disk: 95 to 104 GB free through the phase. Removed once their numbers were written: the identity candidates'
  data and the stacks of the instrument's and the checks' runs (logs, `BENCH`, comparisons and verdicts stay).

### Phase 3, parts and the planner (2026-12-24, M5 Ultra, 08:04 to 09:57; done)

Evidence paths are under `~/agent_runs/solve2d_card/scratch/keep/` as before. Nothing is committed or staged.

**In short.** `solve2D` and `refine2D` take `nparts=0` as `solve3D` and `refine3D` do: the program surveys the node,
estimates what a 2D part needs on the host and on the device, and chooses the lanes, their threads and their route
from `mlx`; `nthr` is optional on `solve2D`. On the M5 the plan is six lanes of five threads, and that is also the
fast layout measured: the planned run takes 13.5 s on streptavidin against 13.3 s for three parts of ten and 17.3 s
for one process of thirty threads, and 52.4 s on TRPV1 against 57.4 s and 104.9 s. One keyed pass commits the same
class for every particle on the planned layout, on the same layout given by hand and on three parts.
`solve2D_chunks` no longer leaves the card to the user: it runs as many chunks at once as have a share of the
device that holds one, each counting the others; two chunks of a hundred classes at once take 25 s on the card
against 100 s on the host. With `nparts` given or left out nothing is planned and every identity case is the
base's byte for byte. Three things for the maintainer's eye: (1) **the chunks' smoke ran on streptavidin, not on
TRPV1 as the phase note says**: TRPV1's and beta-galactosidase's inputs are single stacks, which
`solve2D_chunks` cannot divide; (2) **the queue's refusal of `nparts=0` off the local backend is never reached**,
here as in 3D (below); (3) the chunks populate fewer classes on the card (44 to 60 of about 100) than on the host
(71), Phase 1's observation on small classes.

**G1 against G3, and what the lanes should be** (`frozen/p2`, the phase's start tree, seed 1, each run after a load
of at most 3; `runs/p3l_rows.tsv`, `p3l_*.steps.txt`). Whole run and the matcher's pass summed, in seconds.

| Point | G1, one process of 30 threads | G2, 2 parts of 15 | G3, 3 of 10 | G6, 6 of 5 |
| --- | ---: | ---: | ---: | ---: |
| T1 | 17.3 / 11.0 | 14.4 / 7.7 | 13.6 / 7.0 | 13.7 / 7.0 |
| T2 | 108.0 / 89.9 | 67.8 / 49.1 | 57.2 / 38.0 | 52.2 / 31.8 |

G3 beats G1 on both points: one process reads and prepares its batches serially (T2's reading is 31 s in G1,
9 s over three parts, 5 s over six). More parts are faster up to the cores' six lanes, so the planner's rule of 3D
(a lane for five cores, as many as the memory holds) needs no cap for 2D on this machine.

**The batch of the card route** (a prototype outside the tree, `src_proto3.patch`: an environment variable sets a
pass's batch; T2, seed 1, each run after a load of at most 3, `mediaanalysisd` busy at about two cores during one
run; `runs/p3b_rows.tsv`, `p3b_*.steps.txt`). Whole run / matcher's pass, seconds.

| Layout | 250 a batch | 500 | 1000 | 2000 | 4000 |
| --- | ---: | ---: | ---: | ---: | ---: |
| G3 (the rule gives 500) | 59.1 / 40.0 | 57.4 / 38.2 | 58.3 / 39.3 | 63.1 / 43.8 | 69.1 / 49.6 |
| G6 (the rule gives 250) | 52.6 / 32.4 | | 53.0 / 33.0 | 56.7 / 36.8 | |

The card route keeps the host's batch, fifty particles a thread within the buffer's budget: a smaller batch is no
faster and a larger one is slower, since the reading and the pass grow. A batch's device work is judged where the
sums open and in the plan (`cavg_sum_fit`). Nothing of the prototype is in the tree.

**What was built.**

| Files | What |
| --- | --- |
| `resources/simple_refine2D_demand.f90` (new) | A 2D part's demand (host: the matcher's context with the classes' sums, its batch, the block kernel and shift maps of a table; device: the references, the work in flight, the held batch and its in-plane rows, the class sums resident and once more, a batch's planes; the fetched sums twice on the host) and the master's; `plan_refine2D`, `plan_refine2D_allowed` (the route from `mlx`, the team from `nthr`, the lanes from the most down, a lane's work share holding a batch of its class sums), `admit_refine2D`, `adopt_refine2D_layout` (the children's layout, on the host), `chunks_side_by_side` and `chunks_allowed` |
| `class/simple_cavg_sum_device.f90`, `pftc/simple_pftc_device.f90` | The sizes the demand adds, beside their arrays: `cavg_sum_grid_bytes`, `cavg_sum_plane_bytes` (the two existing size functions are now sums of them), `pftc_inpl_rows_bytes` |
| `strategies/parallelization/simple_refine2D_strategy.f90` | The distributed master under `nparts=0`: `apply_plan` right after the project is built, before the references and the sigma2 bootstrap, which take the layout; the plan's lanes handed to the queue; `admit_lanes` before every iteration; the plan's and the survey's `RESOURCES` records; the lanes given back at the end |
| `commanders/simple/simple_commanders_refine2D.f90` | `check_plan_keys` (`ncunits` refused with `nparts=0`); after a planned run the command line is given back as it came, so that the next stage plans again |
| `commanders/simple/simple_commanders_solve2D.f90` | `solve2D`: the same check; one layout for the children that do not plan (the sigma2 bootstrap, the class averages of a seeded start and of the end), the stages keep `nparts=0`. `solve2D_chunks`: `share_gpu_among_chunks` |
| `strategies/search/simple_strategy2D_matcher.f90` | A planned part reads its allocation record (its buffer's budget, its share of the device, its cache's cap); a distributed part writes its `RESOURCES` record, its pass's demand beside MLX's peak |
| `ui/simple/simple_ui_refine2D.f90`, `docs/reference/programs/` (regenerated by `scripts/command_reference.py`), `docs/installation.md` | `nthr` optional on `solve2D`; the help of `nchunks_in_parallel`; the users' sentence |
| `resources/simple_resource_plan_tester.f90`, `class/simple_cavg_sum_device_tester.f90` | Tests, below |
| `AI_notes/policies/resources_policy.md`, `2D/solve2D_policy.md`, `mlx_backend_policy.md` | The contracts as built |

`resources/simple_resource_plan.f90`, `mlx/simple_gpu_budget.f90`, `mlx/simple_gpu_traffic.f90`,
`matcher_gpu_pass`, the controller and the chunk object needed no change: the plan, the lanes, the allocation
record and the share's rule are 3D's, used as they are. Lanes: Phase 0 counted one start a run, and a planned run
has one too (`RESIDENT LANES 6 started, 5 threads each`, once): nothing was built for them.

**The planned layout as it runs** (`solve2D nparts=0` on `frozen/p3`, seed 1).

- T1 to T4 with `mlx=yes`: `SOLVE2D CHILDREN 6x5 CPU` (the bootstrap and the final class averages have no step on
  the card), every stage `6x5 GPU, parts 6, admitted 6` with an admission before each of its iterations, one start
  of six lanes, 180 of 180 records on the GPU with particles and sums there.
- The chain on T1 (`runs/x3_plan_chain.txt`): `mlx=no`: `6x5 CPU` throughout, 180 records on the host; with
  `ncunits`: refused before anything runs, with the reason; `nthr=10`: `3x10 GPU`; `mlx=auto`: `6x5 GPU`; with a
  fractional update the terminal greedy pass plans too and runs on the host as it has no card form. On the build
  without MLX: `mlx=auto` plans `6x5 CPU` and runs; `mlx=yes` is refused at the parameters' check.
- A part's `RESOURCES` record of a `prob` pass on T1: a device estimate of 1.16 GB (the match's work the largest
  term) beside an MLX peak of 0.38 GB. The host's measured peak is `missing` on macOS without `memreport`, as in
  3D: the host estimate is not verified here.
- One keyed pass from the same start on three layouts (`runs/op3_T1_s2.cmp.txt`): planned, six parts of five by
  hand, three of ten: the same class for 6,821 of 6,821 particles in every pair, no rotation or shift apart.

**The timed block** (`frozen/p3`, seed 1, 09:12 to 09:30, every run after a load of at most 3 (1.65 to 2.98 at the
starts); `runs/p3t_rows.tsv`, `p3u_rows.tsv`, `p3t_cmp.txt`, `p3t_records.txt`, `p3u_records.txt`, `*.steps.txt`).

| Point | Layout | Whole run (s), the two runs | Matcher's pass (s) | Stage shells | Populated classes | Memory rule's largest |
| --- | --- | --- | --- | --- | --- | ---: |
| T1 | A0 | 14.0, 12.9 | 7.0, 6.1 | 7 10 16 20 22 22; 7 13 19 20 25 24 | 63, 64 | 0.141 |
| T1 | G3 | 13.2, 13.4 | 6.6, 6.7 | 7 12 18 20 21 22; 7 10 18 20 23 26 | 77, 72 | 0.145 |
| T1 | G1 | 17.3 | 10.9 | 7 10 19 21 26 27 | 68 | 0.171 |
| T2 | A0 | 52.6, 52.2 | 32.3, 32.1 | 14 23 36 37 38 38; 14 23 34 36 38 37 | 146, 143 | 0.182 |
| T2 | G3 | 56.7, 58.1 | 37.8, 38.7 | 14 22 35 36 38 38; 15 24 35 36 38 38 | 151, 143 | 0.195 |
| T2 | G1 | 104.9 | 87.7 | 14 22 36 37 38 38 | 142 | 0.264 |
| T3 | A0 | 9.3 | 5.1 | 13 17 16 22 22 21 | 44 | 0.181 |
| T4 | A0 | 60.2 | 34.3 | 14 17 34 36 38 37 | 162 | 0.182 |

- **A0 against the better of G1 and G3.** T1: 13.5 s against G3's 13.3 s, inside A0's own spread of 1.1 s between
  its two runs. T2: 52.4 s against G3's 57.4 s, 9 % faster. T3 and T4 against Phase 2's G3 at the same seed: 9.3
  against 9.6 s and 60.2 against 65.3 s; against C3: 16.4 and 288.6 s.
- **Early stages** against C3's medians: no stage of any run is more than two shells below; nothing to diagnose.
- **Memory rule and traffic:** every record of every run on the GPU with particles and sums there, no other
  pairing, 0 particle-transform bytes fetched; MLX's peak less the resident bytes at most 0.264 of the work share
  (T2's one-process run), 0.182 at T4; no breach in any run of the phase.
- **Populated classes** (reported): T1's two A0 runs end with 63 and 64, below G3's 77 and 72 and the 72 of six
  parts given by hand; T2's 146 and 143 are inside G3's 151 and 143. The keyed pass above says the planned layout
  changes no result of a `prob` pass; stage 1 draws from the intrinsic stream and differs between two runs of one
  install (Phase 2). One seed: a lead for Phase 4's block, which should count the classes on A0 too.

**`solve2D_chunks`.** The phase note's premise did not hold: TRPV1's project is one stack of 35,645 images and
beta-galactosidase's one of 5,513, and the program splits by stack (`nchunks cannot exceed the number of active
stacks`, `runs/q3_chunks_trpv1_refused/`). The smoke therefore ran on streptavidin's project (379 active stacks):
`nchunks=2 nptcls_per_cls=34`, two chunks of 99 and 100 classes and about 3,400 particles, with
`nchunks_in_parallel=2`, on `frozen/p3` (`tools/p3_chunks.sh`; `runs/x3_chunks_*.line.txt`; each chunk's final
class averages in `chunk_<n>/final/` with a checksum, its JPEGs, logs and records kept).

| Keys | Result |
| --- | --- |
| `mlx=no nthr=15` | status 0, 100.4 s; two chunks at once; 30 host passes each; stage lines 22.9 17.2 11.4 8.6 8.1 6.9 and 22.9 19.6 12.5 9.1 6.5 6.9 A; 71 and 71 populated classes |
| `mlx=yes nthr=15` | status 0, 25.2 s; two chunk masters alive at once; `mlx=yes ncunits=2` on each chunk's line; 30 of 30 passes of each on the GPU with particles and sums there; each budget `share 34.9 GiB of 77.8 GiB over 2 part(s)`; rule's largest 0.190 in both; stage lines 22.9 17.2 8.6 7.2 6.5 6.9 and 19.6 17.2 9.1 6.9 6.5 6.9 A; 52 and 44 populated classes |
| `mlx=auto nthr=15` | as `yes`: 25.2 s, `mlx=auto ncunits=2` on the lines, every pass on the GPU; 60 and 47 populated classes |
| `mlx=yes nparts=3 nthr=5`, two asked | `CHUNKS ON THE GPU : 1 at once instead of 2 (chunks of several parts take the GPU in turn)`; status 0, 40.2 s; one chunk master at a time; 90 of 90 records a chunk on the GPU, a part's share 21.9 GiB over 3; largest 0.158; 54 and 48 populated classes |
| `mlx=yes ngpus=0` | stops before a chunk starts: `the GPU holds no chunk: no GPU the run can use` |
| build without MLX, `mlx=auto` | `CHUNKS ON THE HOST`, `mlx=no` on the chunks' lines, status 0, 95.4 s |

The rule: of the chunks asked for, as many at once as have a share of the device (the device over them, less the
reserve) that holds a part's charge with its cache, and a work share that holds a batch of its class sums; a chunk
without parts gets `ncunits`, the count, so that its share of the device and of the host's memory count the others
(the existing rule for runs side by side); chunks of several parts cannot be told of each other and take the card
one at a time; where none fits `mlx=yes` stops and `mlx=auto` puts the chunks on the host. On this machine the
device never limited two chunks of this size; the lowering and the refusal are held by the tester's described
cards. **The chunks populate fewer classes on the card** (44 to 60) than on the host (71 and 71): Phase 1's
observation, here on classes of 34 particles.

**The tester** (`test=unit_parallel suite=resource_plan`: 648 assertions, 560 on Phase 2's install; Release and Debug).

- `test_refine2D_sizes`: the device sizes at two sizes each against their arrays' counts; in the class sums'
  device suite the fetched array's bytes are the port's (`gpu_route`, 67 assertions, 62 before).
- `test_refine2D_terms`: a GPU part's 2D terms against numbers worked out by hand for 300 classes of 120 pixels
  (the sums 52,704,000 bytes, which is also what a T4 pass fetched; the samples' table 236,192; a plane with its
  observation 147,132; an in-plane row 48,032), and the device demand at a batch of 500 between the largest
  allocator peak measured on T4 (920,846,300 bytes) and eight times it; a CPU part has no device term.
- `test_planned_refine2D`: on a described unified node of 30 cores, `mlx=no` six CPU lanes of five, `auto` and
  `yes` six GPU lanes of five, the master every core, a batch of 250; a card that holds no part: `yes` refuses with
  the bytes, `auto` takes the host; no GPU: `yes` refuses; a card whose sixth share is below what the class sums
  alone charge by hand: fewer than six lanes; `nthr=10`: three lanes of ten; a headroom of the master and two and
  a half parts: two lanes; an admission against that headroom: two of three.
- `test_chunks_side_by_side`: four chunks on the unified node; one at a time where chunks have parts; two of four
  on a card of two shares; fewer than four on a card whose fourth share is below the class sums' charge by hand;
  none below one share, with the reason; a device of unknown memory refuses none.
- Plants, each in a copy of the tree, each failing (`runs/p3_plants.txt`, `p3_tests/plant_*.log`): the key's route
  ignored (1 assertion), a given team ignored (7), `auto` never falling back (3), a chunk's parts ignored (1), a
  chunk's share the whole device (2), a GPU part without device terms (12), a plane without its observation (3).
  The copy restored: 648 of 648.
- **Held by this phase's real runs, not by a suite:** `apply_plan` and the admission in the master,
  `adopt_refine2D_layout`, the commander's giving back of the command line, `share_gpu_among_chunks`, and the
  part's read of its allocation record.

**Exit.**

| Item | Result |
| --- | --- |
| The plan's tester rows | above: 648 assertions, seven plants |
| A0 no slower than the better of G1 and G3 beyond noise on T1 and T2 | holds: T1 13.5 against 13.3 s (A0's two runs 1.1 s apart), T2 52.4 against 57.4 s |
| Identity where `nparts` is given, `mlx=no`, one thread, against the base's first run (`runs/p3_identity.txt`, `idcmp_p3_*`) | **Identical.** T1 over two parts through stage 3: 69 payloads compared, 0 differing; over two parts through stage 4: 89, 0; in shared memory through stage 3: 69, 0; W (`simulated_workflow suite=6vxx`): 189 files the same, none differing or missing |
| The chunks' run whole on both routes, its class averages reported | above, on streptavidin's project; the stage lines, the populated classes and the kept stacks |
| The memory rule | no breach in any GPU record of any run of the phase; 0.182 at T4; 0.190 with two chunks at once, each with a share of half the device |
| The 3D suites unchanged (`runs/suites_p3_rel_mlx/`, `suites_p3_rel_nomlx/`) | `unit_pftc_align2D3D` 10,136 with and without the key, `unit_reconstruction` 3,079: Phase 2's. `gpu_route` 2,827 and 2,830 with `mlx=yes` (2,822 and 2,825): the class sums' five more. `lib_polar_matching` 1,879 (1,876): the matrix suite's three more. None failed. Without MLX: 9,782, 3,079, 1,768, 1,190: Phase 2's |
| Release with MLX | built, no warning; fast gate 15 of 15 (`runs/p3_tests/gate_wt_3.log`); its install is `frozen/p3` |
| Debug with MLX | built, no warning; fast gate 15 of 15 (`runs/p3_rebuilds_2.nohup`); the plan's suite, the class sums' suites and a planned `solve2D` with a fractional update under its runtime checks: no error (`runs/p3_debug.txt`) |
| Release without MLX | built, no warning in the increment; fast gate 15 of 15; its install is `frozen/p3_nomlx` |
| `scripts/check_tree.sh`; the declarations' layout of every touched file; `check.py mlx_seam`; `mlx_cuda_text.py check` (no kernel changed) | passed (`runs/p3_check_tree.log`, `p3_tests/cuda_check.log`) |

**An independent reading of the diff** (a second agent, read-only, nothing built by it) traced every edited line
that runs with `nparts` given or left out and found no way for such a run to change, but for one more bench file:
a distributed 2D part now writes a `RESOURCES` record, as a 3D part does. It read the per-stage replanning, a plan
of one part, the cleanup and the part's record as correct. What it raised, and what was done before the exit
checks above were run:

- *A planned master lost its team:* the references and the sigma2 bootstrap set the lane's threads again, and the
  planned path skipped the call that raises the master's. Now both paths raise it at the same place.
- *`solve2D`'s children were planned on the card they never use:* fewer lanes for nothing (T4: five lanes of six
  beside the stages' six of five) and, under `mlx=yes`, a stop on a card that holds the cropped stages but not a
  pass at the full box. Now their layout is the host's under any key.
- *`solve2D_chunks`:* `ngpus=0` skipped the rule while the chunks still took the card (now `yes` stops and `auto`
  takes the host); the chunks' own thread count is now what the rule reads; a device that does not report its
  memory refused every chunk (now none).
- *The tests could pass with a wrong estimator* (the layouts followed from the cores, the chunks' test rebuilt the
  charge with the code's own calls): the hand-derived and measured expectations above were added.
- **Left, and why.** (a) The queue's refusal of `nparts=0` off the local backend
  (`utils/qsys/simple_qsys_env.f90`) tests `params%nparts == 0` after `apply_plan` has replaced it, so it is never
  reached, in 2D as in 3D: a project whose computing environment names a cluster queue would plan on the submitting
  node. The queue layer is not this phase's; a line for the maintainer. (b) Under a plan the sigma2 bootstrap runs
  in the master at a lane's team (five threads), as in 3D: 2.2 s against 1.7 to 1.9 s in G3 on T2. (c) The host
  terms use the band the master's parameters hold, the device terms the widest: a minor share. (d) The chunks'
  rule pairs the mean chunk's class count with the largest chunk's particles: at most a class off.

**Decisions and readings of this phase**, beyond those above.

- The 2D plan charges every lane a pass over its share of all particles (a full update), whatever the stage
  samples: the largest pass a stage runs.
- The children's layout is made once, at the particles' box, and the stages plan at their own box: on these
  points all are six lanes of five, so the lanes start once.
- A planned 2D master has no step on the device and is charged none.
- `solve2D_chunks` itself takes no `nparts=0`: its chunks are whole `solve2D` jobs whose own `nparts` it forwards.
- `polar_matching_bench suite=fills` and the device suites' kernels are untouched by this phase.
- Not verified: the host estimate against a measured peak (macOS, no `memreport`); a node whose memory or card
  limits the 2D lanes (held by described nodes in the tester only); a cluster queue; CUDA; Linux.
- For the instructions, proposed and not applied: the resources skill should name `simple_refine2D_demand` and say
  that `refine2D`, `solve2D` and the chunks of `solve2D_chunks` have their estimator; the solve2D skill should say
  that `nparts=0` plans and that the chunks at once on the card are the program's count.
- Rulings first applied here: R4 (the rows above); decision 10 as built for the chunks.
- Tools added under `tools/`: `p3_layouts.sh`, `p3_batch.sh`, `p3_chunks.sh`, `p3_plan_chain.sh`, `p3_one.sh`,
  `p3_onepass.sh`, `p3_plants.py`, `p3_rebuilds.sh`, `p3_debug.sh`, `p3_timed.sh`, `p3_exit_chain.sh`,
  `p3_identity.sh`, `p3_chain.sh`; `run_2d.sh` has the layouts G2, G5, G6 and C6; `onepass_run.sh` drops a key
  given as `-name`; `gpu_records.py` reads a chunk's records. The batch prototype's tree and build stay
  (`src_proto3`, now the plants' copy, `builds/proto3_rel_mlx`, `src_proto3.patch`).
- Disk: 95 to 102 GB free through the phase. Removed once their numbers were written: the identity candidates'
  data and the stacks of the experiments', chains' and chunks' runs (logs, `BENCH`, rows, comparisons, the
  chunks' final class averages and the timed block's ranked stacks stay).

### Phase 4, verification and the report (2026-12-24, M5 Ultra, 09:57 to 13:53; done)

Evidence paths are under `~/agent_runs/solve2d_card/scratch/keep/` as before. Nothing is committed or staged. No
production code changed in this phase: the final tree is Phase 3's (`frozen/p3`, `frozen/p3_nomlx`), and the
phase's diff is documents, the generated Fortran indexes and the report.

**In short.** The quality rule passes: on streptavidin, seeds 1 to 10, the card route ends at a median shell of
23.5 against the host's 22.0 (p 0.79), the planned layout at 25.5. The whole run at seed 1, what `solve2D` runs today
(shared memory at 30 threads on the base, H1) against the final tree on the card (G3: three parts of ten
threads; A0: the planned layout, `nparts=0`), two runs an arm: streptavidin 57.4 s to 13.6 s and 12.9 s; TRPV1
with 200 classes 284.8 s to 57.3 s and 52.3 s, with 300 classes 327.6 s to 65.3 s and 59.7 s; beta-galactosidase
19.9 s to 9.7 s and 9.1 s. The base in the card's layout on the host (C3) takes 53.1, 248.6, 288.3 and 15.8 s.
TRPV1 ends at the host's shells on three seeds. **Beta-galactosidase ends on its low branch more often on the card
route** (6 of 10 seeds on each layout against the host's 3; not flagged by the rule's form, diagnosed below), and
**decision 9's experiment answers it**: without the stochastic neighbourhood the card route populates the classes
as the host does, streptavidin ends 7.5 shells higher and beta-galactosidase is back at the host's median, while
TRPV1 ends 0 to 4 shells lower. Every gate passed once more on the final tree. The report is
[solve2D_on_card_report.md](solve2D_on_card_report.md).

**The seed block** (`frozen/p3`, G3 and the planned layout A0, every run after a load of at most 3, 09:58 to
10:36; the base's C3 arm is Phase 0's; `runs/p4_block_rows.tsv`, `p4_quality_table.tsv`, `p4_block_summary.txt`,
`p4_block_records.txt`, `p4_<point>_<layout>_s<seed>.steps.txt`).

| Set, seeds | Arm | Final shells | Median | Stage medians | Populated classes | Wall, median (s) |
| --- | --- | --- | ---: | --- | --- | ---: |
| T1, 1 to 10 | C3 (base) | 23 19 24 21 21 31 26 27 20 20 | 22.0 | 7 9 16.5 19 20 22 | 82 to 89 | 53.2 |
| | G3 | 28 28 21 22 23 22 24 27 27 22 | 23.5 | 7 10 18.5 20 22 23.5 | 64 to 74 | 13.3 |
| | A0 | 29 29 29 28 28 21 21 23 20 23 | 25.5 | 7 10 18.5 20 23.5 25.5 | 65 to 73 | 13.0 |
| T2, 1 to 3 | C3 (base) | 38 38 37 | 38 | 14 21 35 36 38 38 | 170 to 174 | 250.3 |
| | G3 | 38 38 37 | 38 | 14 23 35 37 38 38 | 136 to 144 | 56.9 |
| | A0 | 38 37 38 | 38 | 14 22 35 36 38 38 | 141 to 149 | 52.1 |
| T3, 1 to 3 | C3 (base) | 17 22 21 | 21 | 12 21 17 16 22 21 | 44 to 46 | 15.7 |
| | G3 | 16 22 16 | 16 | 12 16 17 22 17 16 | 40 to 43 | 9.7 |
| | A0 | 21 16 22 | 21 | 12 17 16 21 21 21 | 42 to 44 | 9.2 |

- **The quality rule** (`tools/r9_rule.py`, T1): G3 against C3: the median 1.5 shells higher, one-sided permutation
  p 0.789 over 184,756 splits: **no loss flagged**. A0 against C3: 3.5 shells higher, p 0.884.
- **Early stages.** No stage of T1 or T2 is more than two shells below C3's median at the same stage. T3's G3 runs
  at seeds 1 and 3 end at shell 16: diagnosed next.
- **Populated classes.** Fewer on the card route on every set, as since Phase 1; the planned layout's are G3's
  (Phase 3's lead of two runs is not borne out by ten seeds).
- **Memory and traffic:** all 46 runs' records (the diagnosis' 14 below among them) on the GPU with particles and
  sums there, no other pairing, 0 particle-transform bytes fetched; MLX's peak less the resident bytes at most
  0.195 of the work share.

**Diagnosis of beta-galactosidase** (section 6's early-stage rule; seeds 4 to 10 run on both layouts, C3's ten
seeds are Phase 0's and Phase 1's; `runs/p4_t3_table.tsv`; these runs' walls are not timings).

| Arm, seeds 1 to 10 | Final shells | Median | Below shell 20 | Stage medians | Populated classes |
| --- | --- | ---: | ---: | --- | --- |
| C3 (base) | 17 22 21 21 21 21 18 22 22 17 | 21.0 | 3 | 12 17.5 17 21 21 21 | 43 to 47 |
| G3 | 16 22 16 16 17 22 17 22 21 16 | 17.0 | 6 | 12 16.5 17 21.5 21 17 | 40 to 46 |
| A0 | 21 16 22 16 21 16 16 19 22 16 | 17.5 | 6 | 12 17 16.5 17 21 17.5 | 39 to 47 |
| G3 without the stochastic neighbourhood (experiment) | 24 22 16 16 21 16 23 21 22 24 | 21.5 | 3 | 13 22 21 22 22 21.5 | 48 to 50 |
| G3 with every class screened (experiment) | 24 22 22 22 22 23 17 23 21 24 | 22.0 | 1 | 12 22 21 21 22.5 22 | 36 to 41 |

- The set's line takes two values on every route, about 15 A or about 20 A (Phase 1). The card route as built is
  on the low one in 6 of 10 seeds on each layout, the host in 3. The rule's form applied here (it is not the
  plan's gate, which is T1's): a median 4.0 shells below C3's for G3, p 0.105; 3.5 for A0, p 0.088. Not flagged;
  the counts alone, 6 against 3 of ten, give 0.37 by Fisher's test.
- It follows the search's form, not the particle's route or the layout: Phase 1's card route with particles
  prepared on the host had 4 low of 10, and the two experiment arms on the final tree bring the count to the
  host's 3 (no neighbourhood) and to 1 (every class screened).
- Nothing was changed for it: the neighbourhood and the pool are decisions 9 and 11, fixed for the run. It is the
  first thing the report asks the maintainer to read.

**Decision 9's experiment and decision 11's other form on the final tree** (outside the tree: a copy of the final
tree with `src_proto4.patch`, `builds/proto4_rel_mlx`; `S2C_NO_NEIGH` makes stage 1's bound and the sparse table's
neighbourhood every class, `S2C_POOL_ALL` has every class screened by the shift search; G3, every run after a
load of at most 3; `runs/p4_exp_rows.tsv`, `p4_exp_table.tsv`, `p4x_*.steps.txt`, `p4_exp_records.txt`; the plan
asked for T1 and T2 at seeds 1 to 3, the run added T3 and T1's seeds 4 to 10).

| Set, seeds | Arm | Final shells | Median | Stage medians | Populated classes | Median population | Wall, median (s) |
| --- | --- | --- | ---: | --- | --- | --- | ---: |
| T1, 1 to 10 | the tree (G3) | 28 28 21 22 23 22 24 27 27 22 | 23.5 | 7 10 18.5 20 22 23.5 | 64 to 74 | 13 to 19 | 13.3 |
| | no stochastic neighbourhood | 25 33 34 21 21 34 33 34 21 29 | 31.0 | 7 10 16.5 18.5 20.5 31 | 81 to 92 | 21 to 25 | 13.3 |
| T1, 1 to 3 | every class screened | 34 33 24 | 33 | 7 10 19 20 25 33 | 60 to 61 | 15 to 17 | 14.7 |
| T2, 1 to 3 | the tree (G3) | 38 38 37 | 38 | 14 23 35 37 38 38 | 136 to 144 | 36 to 46 | 56.9 |
| | no stochastic neighbourhood | 38 34 35 | 35 | 15 25 33 35 35 35 | 197 to 200 | 65 to 68 | 57.4 |
| | every class screened | 38 38 37 | 38 | 14 21 36 36 38 38 | 115 to 126 | 119 to 153 | 70.5 |

- **Without the stochastic neighbourhood** the card route populates the classes as the host does or more (the
  host: 82 to 89, 170 to 174, 43 to 47), at the same wall. T1's final line is 7.5 shells above the tree's G3 in
  the median and 9.0 above C3's (the rule's test against C3: p 0.993, no loss); its stages 3 to 5 are 1.5 to 2
  shells below G3's. T2's final line is 0 to 4 shells lower and its stages 3 to 5 two to three shells lower. T3:
  the table above. The switch took effect: the `prob_neigh` stages score 100.0 classes a particle on T1 where the
  tree scores 93 to 98.
- **With every class screened** T3's low branch nearly goes (1 of 10), T1 and T2 end where the tree does or
  higher, the classes populated are the fewest and the whole run is 10 % and 24 % slower on T1 and T2 (Phase 1,
  before the particle stayed on the card: 5 and 10 %).
- No default changes (decision 9) and the tree keeps pool (decision 11's rule). Both are the maintainer's to weigh.

**Speed** (section 6; seed 1; the base's C3 and H1 on `frozen/base` against the final tree's G3 and A0 on
`frozen/p3`, in turn, twice, 11:38 to 13:25, every run after a load of at most 3, nothing else of the run's beside
it; `runs/p4_speed_rows.tsv`, `p4s_*.steps.txt`, `p4_speed_records.txt`). Seconds; the matcher's steps are the
slowest part of each pass summed over the run, the mean of the two runs.

| Point | Arm | Whole run (s), two runs | Stages 1 to 6 (s), run 1 | Matcher pass | Table fill | Class sums | Preparation | Reading | Classic search | Assignment | sigma2 bootstrap | Final class averages |
| --- | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| T1 | base C3 | 53.2, 53.0 | 2.6 16.7 9.1 6.4 6.1 11.6 | 46.5 | 32.7 | 7.7 | 3.4 | 0.3 | 0.5 | 0.1 | 0.1 | 0.5 |
| T1 | base H1 | 57.5, 57.3 | 3.0 17.0 9.5 6.8 6.6 13.4 | 51.0 | 33.2 | 8.1 | 3.8 | 0.7 | 0.5 | 0.4 | 0.1 | 0.8 |
| T1 | final G3 | 13.8, 13.4 | 2.2 2.2 2.1 2.0 2.0 2.4 | 6.9 | 1.6 | 0.4 | 1.5 | 0.3 | 0.4 | 0.0 | 0.2 | 0.5 |
| T1 | final A0 | 12.9, 12.8 | 1.8 2.1 2.0 2.0 2.0 2.3 | 6.1 | 1.6 | 0.3 | 1.5 | 0.3 | 0.5 | 0.0 | 0.2 | 0.4 |
| T2 | base C3 | 248.6, 248.6 | 15.9 57.2 40.2 31.2 29.7 67.4 | 229.3 | 143.6 | 36.5 | 29.3 | 9.0 | 5.3 | 1.5 | 1.8 | 4.5 |
| T2 | base H1 | 285.3, 284.3 | 20.7 63.5 46.9 37.5 35.9 74.0 | 267.3 | 148.8 | 37.2 | 32.4 | 30.2 | 7.0 | 4.0 | 1.3 | 5.0 |
| T2 | final G3 | 57.1, 57.5 | 7.8 7.9 8.4 8.5 8.5 9.2 | 38.2 | 7.1 | 1.2 | 11.3 | 9.4 | 2.1 | 1.1 | 1.7 | 4.5 |
| T2 | final A0 | 52.2, 52.3 | 6.3 7.3 7.5 7.5 7.5 9.1 | 32.0 | 7.7 | 1.2 | 9.1 | 5.1 | 2.3 | 0.6 | 2.2 | 4.4 |
| T3 | base C3 | 15.9, 15.7 | 1.8 3.1 2.3 2.3 2.3 3.0 | 11.9 | 3.8 | 2.5 | 2.5 | 0.9 | 0.3 | 0.0 | 0.2 | 0.5 |
| T3 | base H1 | 19.8, 19.9 | 2.4 3.8 3.0 3.0 3.0 3.6 | 16.4 | 3.9 | 2.7 | 2.6 | 2.7 | 0.3 | 0.0 | 0.2 | 0.6 |
| T3 | final G3 | 9.6, 9.8 | 1.4 1.4 1.4 1.4 1.4 1.5 | 5.8 | 0.6 | 0.2 | 1.5 | 1.0 | 0.1 | 0.0 | 0.2 | 0.5 |
| T3 | final A0 | 9.0, 9.1 | 1.3 1.3 1.3 1.3 1.3 1.4 | 5.0 | 0.7 | 0.2 | 1.4 | 0.6 | 0.1 | 0.0 | 0.3 | 0.5 |
| T4 | base C3 | 286.9, 289.6 | 18.4 61.4 53.5 39.6 34.5 72.5 | 264.3 | 175.3 | 36.5 | 29.2 | 9.0 | 6.8 | 2.4 | 1.7 | 4.7 |
| T4 | base H1 | 327.0, 328.1 | 23.5 67.8 60.5 45.7 40.7 81.8 | 305.7 | 182.2 | 37.1 | 32.2 | 30.5 | 8.5 | 6.4 | 1.3 | 5.2 |
| T4 | final G3 | 65.4, 65.2 | 9.0 9.0 9.7 9.8 9.8 10.9 | 41.3 | 8.1 | 1.2 | 11.5 | 9.4 | 2.2 | 1.8 | 1.8 | 4.7 |
| T4 | final A0 | 59.7, 59.6 | 7.4 8.4 8.8 8.6 8.6 10.4 | 33.9 | 8.2 | 1.3 | 8.9 | 5.1 | 2.3 | 1.0 | 2.2 | 4.7 |

- Against what `solve2D` runs today (H1) the whole run is 4.2 and 4.5 times faster on streptavidin (G3 and A0),
  5.0 and 5.5 times on TRPV1 at both class counts, 2.0 and 2.2 times on beta-galactosidase; against the same layout
  on the host (C3) 3.9 to 4.8 times, and 1.6 and 1.7 times on beta-galactosidase.
- The steps by their own timers, C3 to G3: the table fill 32.7 to 1.6 s, 143.6 to 7.1 s, 3.8 to 0.6 s and 175.3 to
  8.1 s; the class sums 7.7 to 0.4 s, 36.5 to 1.2 s, 2.5 to 0.2 s and 36.5 to 1.2 s; the preparation 3.4 to 1.5 s,
  29.3 to 11.3 s, 2.5 to 1.5 s and 29.2 to 11.5 s. Each second code path gains well above 30 % on every point (the
  least is the preparation on beta-galactosidase, 40 %).
- What is left of the matcher on TRPV1 (G3, 38 s): the preparation 11.3 s, the reading 9.4 s, the fill
  7.1 s, the searches and the assignment 3.2 s, the sums 1.2 s. The planned layout's six parts read and prepare in
  5.1 and 9.1 s. Outside the matcher the final class averages take 4.5 s and the sigma2 bootstrap 1.7 to 2.2 s.
- The two runs of an arm differ by at most 0.4 s on the final tree and 2.7 s on the base (T4's C3).

**Every gate once more on the final tree** (`tools/p4_gates.sh`, `runs/p4_gates.txt`; `tools/p4_identity.sh`).

| Gate | Result |
| --- | --- |
| Identity, `mlx=no`, one thread, against the base's first run (`runs/p4_identity.txt`; the comparisons in `idcmp_p3_*`, Phase 3's kept as `idcmp_p3_phase3_*`) | **Identical.** W (`simulated_workflow suite=6vxx`): 189 files the same, none differing or missing. T1 in shared memory through stage 3: 69 payloads compared, 0 differing; over two parts through stage 3: 69, 0; over two parts through stage 4: 89, 0 |
| The fast gate on the three trees | 15 of 15 on Release with MLX, Release without MLX and Debug with MLX, nothing to rebuild (`builds/<tree>.logs/re_fast_gate.log`); the frozen installs are the trees' (the same checksums of `simple_private_exec`) |
| The 3D suites unchanged (`runs/suites_p4_rel_mlx/`, `suites_p4_rel_nomlx/`) | `unit_pftc_align2D3D` 10,136 with and without the key (the base 10,107: the 2D table's 29 of Phase 1); `unit_reconstruction` 3,079 (the base's); `gpu_route` 2,827 and 2,830 with `mlx=yes` (the base 2,713 with the key: the in-plane rows' 8, the class sums' 67 and 42); `lib_polar_matching` 1,879 (the base 1,800: 42, 34 and 3); none failed. Without MLX: 9,782, 3,079, 1,768, 1,190, as since Phase 1 |
| The devices | in the suites above; on the Debug build (`runs/p4_debug.txt`): the plan's suite 648 of 648, the class sums' device 67 of 67 and against the host 42 of 42, and a planned `solve2D` with a fractional update: status 0, no runtime error, 180 GPU records and the terminal pass's 6 on the host |
| One pass on three arms from the saved starts (`runs/op4_<point>_s<stage>.cmp.txt`) | this tree's card pass against Phase 1's: the same class for 99.78 % (T1, stage 2), 99.91 % (T1, 3), 99.98 % (T2, 2), 100.00 % (T3, 2); against the host: 36.3, 27.9, 72.3 and 87.0 %, as in Phases 1 and 2 |
| Class sums of one pass from the same poses on both routes (`runs/q2b_*.cmp.txt`, `p4_sums.out`) | within the frozen bound (6e-6, 2e-6): T1 stage 2 1.55e-6 to 1.60e-6 and 5.6e-7 to 6.0e-7; T1 stage 3 1.63e-6 to 1.72e-6 and 7.2e-7 to 8.4e-7; T3 1.45e-6 to 1.52e-6 and 3.0e-7 to 3.4e-7; T2 1.42e-6 to 1.45e-6 and 6.7e-7 to 6.9e-7. **The instrument's patch of Phase 2 no longer applied to the final tree** (Phase 3 added declarations to the matcher): its first run in this phase used the instrument's Phase 2 build (kept as `runs/q2b_phase2_instrument/`); the patch was ported (`src_proto2.patch`, the earlier one kept as `src_proto2_phase2.patch`), the instrument rebuilt from the final tree and the comparison made again, with the same numbers |
| The CUDA texts (`runs/p4_tests/cuda_check.log`, `cuda_run.log`) | `check --plant`: 49 kernels, `run --plant`: 72 unit cases, all as expected |
| The 2D plan's planted errors (`runs/p4_plants.out`) | seven, each failing (1, 7, 3, 1, 2, 12 and 3 assertions); the copy restored: 648 of 648 |
| The memory rule | no breach in any GPU record of the phase's 101 runs on the final tree and its two experiment copies; the largest 0.195 |
| `scripts/check_tree.sh`, `check.py mlx_seam`, the docs' checks | passed (`runs/p4_check_tree.log`) |

**Class averages for the maintainer's eye** (seed 1; the ranked stack `cavgs_iter030_ranked.mrc`, its JPEG
`cavgs_iter030.jpg` and `checksums.md5` in each run's `1_solve2D/`): the host's `runs/p0_T1b_C3_s1`,
`p0_T2_C3_s1`, `p0_T3_C3_s1`; the card's `runs/p4_T1_G3_s1`, `p4_T2_G3_s1`, `p4_T3_G3_s1`; the planned layout's
`runs/p4_T1_A0_s1`, `p4_T2_A0_s1`, `p4_T3_A0_s1`; the chunks' `runs/x3_chunks_c2_no` and `x3_chunks_c2_yes`
(`1_solve2D_chunks/chunk_<n>/final/`).

**Documents.**

- A second agent read the living documents against the change (read-only). In this phase's files: the MLX policy
  (its scope, the flow's devices, the 2D pass object, the 2D demand, the 2D record's lines), the solve2D policy (six
  sentences that hold on the host route only, now said so), the policies' index (three rows), the test
  environment policy (the new suites in its three lists), `docs/installation.md` (the programs that take `mlx`
  and what `yes` does), `docs/guides/project_workflows.md` and `docs/tutorials/betagal/index.md` (the programs
  that plan under `nparts=0`). Rows were added to the file table first (ruling R4).
- The Fortran indexes (`AI_notes/specification/fortran-indexes/`, five files) were regenerated by
  `scripts/tools/gen_fortran_indexes.pl` for the six new modules; most of their diff is line numbers. The code map
  and the test inventory are made by the build and are not tracked.
- The command reference by its script: no file changed since Phase 3. The index row of the notes says the run is
  done.
- Proposed skill edits are in the report's section 7, not applied.

**Exit.**

| Item | Result |
| --- | --- |
| The final block of section 6 on the final tree | above: the quality rule passes; the early stages, with T3 diagnosed; speed; memory; the class averages kept |
| Every gate once more | above |
| Decision 9's experiment on T1 and T2 at seeds 1 to 3, outside the tree | above, with T3 and T1's seeds 4 to 10 added |
| The policies up to date, the command reference, the index row | above |
| Proposed skill edits, not applied | the report's section 7 |
| The report | `AI_notes/notes/planned/solve2D_on_card_report.md`: the first paragraph as the plan asks, then the changes by phase, the decisions, the deviations, the evidence, what is open, the steps for the Blackwell host, the skill edits, a commit message |

**Decisions and readings of this phase.**

- The planned layout was added to the seed block as an arm (ten seeds on T1, three on T2 and T3): it is what
  `nparts=0` gives a user.
- T3's flag was diagnosed by more seeds and by the two experiment arms rather than by a change: the levers are
  fixed decisions.
- Decision 9's experiment was run on ten seeds of T1 and on T3 because three seeds showed a difference they could
  not judge.
- The speed arm was run as section 6 writes it, on all four points.
- Rulings first applied here: R4 (the document rows and the generated indexes).
- Tools added under `tools/`: `p4_block.sh`, `p4_arm.sh`, `p4_then.sh`, `p4_speed.sh`, `p4_speed_table.py`,
  `p4_gates.sh`, `p4_identity.sh`, `p4_onepass.sh`. The experiments' copy and build stay (`src_proto4`,
  `builds/proto4_rel_mlx`, `src_proto4.patch`).
- Disk: 97 GB free at the end. Removed once their numbers were written: the identity candidates' data and the
  stacks of every run but the seed-1 class averages named above.

## The terminal greedy pass on the card (2026-12-28 and 29)

**Built and measured on `1d87fd0f2`.** The last pass of a sampled `solve2D` was the
only one left on the host under `mlx=yes`.

*What changed.* `poses2D_form` lets a `greedy` pass with shifts past iteration 2 onto the card (`shift_sigma > 0`, `objfun=euclid`,
not the stream's pool). `load_poses2D` and `score_poses2D` search it, the classes without particles masked as the host skips them,
and `strategy2D_greedy%commit_batch_pose` writes the pose. Unlike 3D's commit it records the width of the shift, as the 2D tables and
the host's map do. The host refines the shift of its best class, the card those of the best few, so the results differ.

*Tests.* `test_poses_form` and `test_card_poses`, in the two suites `2D table on the device` and `2D table on the device matrix`. They
fail with the route closed, with the mask left out and with the pose not committed. Fast gate 15 of 15; `test=gpu_route mlx=yes` 3,574
of 3,575 (the gradients of the `volume` network, as before). `mlx=no`, `nthr=1`, PfCRT, seed 1, against `1d87fd0f2`: class averages,
particle and class records are the same to the bit.

*The pass alone,* from one start that a scratch build left just before it, on a dual Xeon Gold 6258R with an RTX PRO 5000 (48 GB). Each
route repeats itself exactly on TAT:

| | PfCRT, CPU | PfCRT, GPU | TAT, CPU | TAT, GPU |
| --- | ---: | ---: | ---: | ---: |
| Seconds, the lanes' store empty | 5.3 | 6.7 | 68 | 77 |
| Mean score | 0.394650 | 0.394757 | 0.378837 | 0.378898 |
| Class resolution, by population, A | 11.21 | 11.12 | 9.13 | 9.18 |

| GPU against CPU | PfCRT | TAT |
| --- | ---: | ---: |
| Same class | 92.8 % | 87.4 % |
| Better score, of the particles that change class | 98.4 % | 96.8 % |
| Same class: in-plane angles within 10 degrees | 99.8 % | 99.8 % |
| Same class: shift gap, median and 90 %, px | 0.002, 0.39 | 0.007, 0.16 |
| Classes finer, the same, coarser | 5, 13, 2 | 17, 111, 22 |

On TAT 49 % of the particles score lower on the card by more than 1e-6, 1 % by more than 7e-5; the cause was not looked for.

*Whole TAT runs,* `ncls=150 mskdiam=150 nparts=0`, seeds 1, 2 and 3, one at a time:

| | Whole run, s | Last pass, s | Class resolution, by population, A |
| --- | ---: | ---: | ---: |
| `mlx=no` | 1651, 1648, 1657 | 56.9, 58.1, 57.2 | 8.48, 8.39, 8.64 |
| `mlx=yes`, the build before | 759, 766, 773 | 54.2, 54.5, 53.3 | 8.54, 8.69, 9.00 |
| `mlx=yes`, this change | 734, 737, 740 | 41.6, 41.6, 41.6 | 8.56, 8.70, 8.71 |

The last pass takes 23 % less time and the run 4 % less; `mlx=yes` is 2.24 times as fast as `mlx=no`. The search gains little (25 s for
30): the lanes share one card. The class sums gain most (0.7 s for 9.8).

*The file cache and the memory nodes.* A first series with `mlx=yes` took 978, 743 and 1078 s: the 75 GB stack had been read by one
process, the runs swapped while 72 GB were free, and part of the stack left the cache. The table's `mlx=yes` rows are a second series
with a half of the stack read on each node's cores; the `mlx=no` rows are of the first, where they hardly swapped or read from the disk.

*Open.* Both builds are slower with `mlx=yes` than `a173f0d70` was on 2026-12-28 (670 to 687 s): passes 10 to 30 take 18 to 23 s for 15
to 18, in the wait for the card. This change is not the cause, since the build before it is as slow. Whether the machine or a commit in
between is, was not settled: the run of `a173f0d70` meant to show it was stopped after two passes.
