# PorF solve3D on the Blackwell host: where the time goes

Measured 2026-12-20 for the agent that runs the [GPU whole-run flow](../planned/gpu_whole_run_flow.md) on the M5
Ultra, as a discrete-card comparison point. One run of each kind; no repeats, so run-to-run noise is not known.
Sections 2, 4–8 and 10 were corrected, and sections 11–12 added, on 2026-12-20 from the code at `cc8a4341b` and
MLX v0.32.4's CUDA allocator, without a new run. Section 13 adds three reruns at `02f7d968` on 2026-12-22.

## 1. Run and machine

- Data: PorF, 37,502 particles, box 240 (1.3 Å), `pgrp=c1`, `mskdiam=170`. Command:
  `simple_exec prg=solve3D nparts=0 mlx=yes nstarts=3 automsk=nu envfsc=yes` (first restart of an
  `nrestarts=10` loop). `nsample=10000`, `update_frac=0.267`, eight stages, 151 iterations.
- Host: 2 × Xeon Gold 6258R (56 cores, 112 threads, 2 NUMA nodes), 251 GiB, local XFS run directory.
  Card: NVIDIA RTX PRO 5000 Blackwell (sm_120, 47.8 GiB, CUDA, custom kernels usable, no host-shared memory),
  MLX 0.32.4, mlx-fortran 0.1.0 (commit 4bc79cdf56af). No CUDA MPS, compute mode Default: the parts' contexts
  take turns on the card.
- Build: SIMPLE `c0b0a4299` plus the unstaged bench-record changes of 2026-12-20 (section 9). Lanes are not pinned
  (every part may run on CPUs 0-111).
- Records: `BENCH/` of `4_solve3D`. Steady values are medians over a stage's iterations after its first; stage 1
  pools its three starts.

## 2. Summary

1. **962 s in total**: workers 482 s (50 %), master assembly 257 s (27 %), reprojection model, sigma2 commit and
   sample draw 60 s (6 %), time between iterations and stages 101 s (10 %), final reconstruction 47 s (5 %).
2. **The master overtakes the workers at box 150–160** (master/workers 0.93 and 1.02), with NU filtering, its
   envelope and the masked FSC switched on. At box 88–120 the master is half the workers.
3. **The parts' device waits summed over a pass are 1.0–2.5 times its wall in every stage but stage 4.** This
   does not show the card full: without MPS a wait includes the time other processes hold the card, and under
   CUDA the migration of managed pages (sections 5, 11). Each part waits on the card for only 8–9 % of its time at
   box 88–120, 26–30 % at 140–160 and 52 % in the dense stage (box 130, `nspace=2500`). The rest of a part is host
   work.
4. **From box 108 on the lane count is set by the card's memory, and about half of a part's device charge is MLX's
   buffer cache by the planner's rule**: a part's cache is capped at its device demand (`gpu_cache_cap`). The cache
   fills to that cap in the late stages, which shows buffer churn, not that the charge equals the process's use.
   A smaller cache and a smaller runtime reserve are the levers for more lanes; neither is measured (section 7).
5. **Fixed costs**: about 0.2–0.3 s of every part's job lies outside its own timer (≈35 s over the run). Each new
   lane's first iteration takes 3.6–6.1 s against 1.6–5.3 s steady. The first run on this card paid a one-off
   30 s cold start (kernel cache), absent here.

## 3. Master against workers per stage

Same layout as section 1 of the whole-run plan. Master = reprojection model + assembly; workers = the matcher's
wall (the slowest part, plus scheduling); ms per iteration.

| Lanes × threads | Box | Mode, nspace | Master | Workers | Slowest part's largest item | Iteration | Master/workers |
| --- | ---: | --- | ---: | ---: | --- | ---: | ---: |
| 22 × 5 | 88 | prob_neigh, 500 | 950 | 1,940 | particle preparation, 32 % | 3,110 | 0.49 |
| 22 × 5 | 100 | prob_neigh, 1000 | 1,170 | 2,250 | particle preparation, 25 % | 3,610 | 0.52 |
| 12 × 9 | 108 | prob, 1000 | 1,320 | 2,350 | partial reconstruction, 28 % | 3,880 | 0.56 |
| 10 × 11 | 120 | prob, 1000 | 1,580 | 2,490 | partial reconstruction, 29 % | 4,310 | 0.63 |
| 5 × 22 | 130 | prob, 2500 | 2,480 | 6,850 | table fill on the card, 59 % | 9,620 | 0.36 |
| 7 × 16 | 140 | prob_neigh, 1000 | 2,900 | 4,480 | table fill on the card, 22 % | 7,660 | 0.65 |
| 6 × 18 | 150 | prob_neigh, 1000 | 4,880 | 5,240 | table fill on the card, 26 % | 10,350 | 0.93 |
| 5 × 22 | 160 | prob_neigh, 1000 | 5,940 | 5,800 | table fill on the card, 24 % | 11,960 | 1.02 |

## 4. Workers

Steady medians over the parts, seconds per iteration:

| Box | Buffer fill | Particle prep | Reference prep | Table fill | Assignment | Orientation search | Partial rec | Total | Device wait | Busy fraction |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 88 | 0.20 | 0.46 | 0.04 | 0.29 | 0.00 | 0.14 | 0.33 | 1.56 | 0.13 | 0.08 |
| 100 | 0.20 | 0.46 | 0.08 | 0.34 | 0.00 | 0.19 | 0.45 | 1.82 | 0.13 | 0.07 |
| 108 | 0.23 | 0.55 | 0.08 | 0.34 | 0.02 | 0.13 | 0.54 | 1.98 | 0.18 | 0.09 |
| 120 | 0.25 | 0.59 | 0.09 | 0.34 | 0.02 | 0.15 | 0.57 | 2.12 | 0.19 | 0.09 |
| 130 | 0.41 | 0.79 | 0.31 | 3.67 | 0.09 | 0.38 | 0.54 | 6.29 | 3.24 | 0.52 |
| 140 | 0.31 | 0.71 | 0.76 | 0.86 | 0.36 | 0.22 | 0.70 | 4.05 | 1.05 | 0.26 |
| 150 | 0.35 | 0.75 | 0.90 | 1.26 | 0.43 | 0.25 | 0.81 | 4.82 | 1.48 | 0.30 |
| 160 | 0.40 | 0.85 | 1.01 | 1.23 | 0.45 | 0.26 | 0.97 | 5.30 | 1.48 | 0.28 |

- Reference preparation jumps from 0.09–0.31 s to 0.76–1.01 s at box 140, and assignment from 0.02 to 0.45 s.
  Both jumps come with the continuous view solver, which `solve3D` turns on in its late `prob_neigh` stages
  (`cont_view=lm` when the key is not given, `simple_commanders_solve3D.f90`), and both timers hold its work (from
  the code; the record does not split reference preparation):
  - Reference preparation: besides the polar model, every part reads the Cartesian reference volumes
    (`read_cart_refvols_view`), builds the view calculator and uploads its reference cube to the view device
    (`polarft_cont_calc%adopt_device`). The cube holds 8 × (lw+1)(2lw+1)² bytes for each state and half, with
    lw = padf × kmax + 1. At padf 2 and kmax 79 that is the 248 MiB of volumes each part sends at box 160 (below).
    Five parts upload the same 1.2 GiB every iteration.
  - Assignment: `assign_batch_neigh` runs the batch's view solves (`fill_batch_views`, the device's rounds) before
    the draw, and the matcher times both as assignment. The part's record splits them out
    (`match3D view pass wall seconds`, `thread seconds`).
- Spread inside a pass, (slowest − fastest)/slowest: 25–33 % with 22 lanes, 10–13 % with 10–12, 6–8 % with 5–7.
  Parts hold equal particle counts. Unpinned threads on two NUMA nodes and hyperthread siblings are a likely cause;
  not tested. Lanes cannot be pinned without code: the launcher gives no lane its own CPU set, and an inherited
  OpenMP binding would put every lane's threads on the same places (`inherited_omp_binding` warns).
- The queue adds nothing measurable: dispatch takes milliseconds, and a pass's wall equals its slowest part.
- Bytes crossing per part at box 160 (iteration 108, 5 parts, about 2,060 particles each): sent 454 MiB raw
  images, 248 MiB volumes, 171 MiB reference terms; fetched 377 MiB accumulators, 18 MiB dense results, 13 MiB view
  cost sums.

## 5. The card's fullness

The MLX policy reads the parts' waits summed over one pass, divided by the pass's wall, as how full the card is:

| Box | 88 | 100 | 108 | 120 | 130 | 140 | 150 | 160 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Σ wait / wall | 1.7 | 1.5 | 1.0 | 0.9 | 2.5 | 1.8 | 1.8 | 1.4 |

Above 1, parts queue behind each other on the card. Without MPS, CUDA runs one context at a time, so with 22
processes this partly measures taking turns, not only work. Under CUDA a wait also holds the migration of the
managed pages a kernel touches first (section 11). A ratio above 1 therefore fits a full card and a card idle
between switches alike; how much of the wall the card computes needs `utilization.gpu` sampled beside the run, or a
run under MPS (section 12). For the plan's one-process routes (I1, I3) the turns are what they remove: one context,
no turns between processes. Whether Metal on the M5 serialises processes the same way was not tested here.

## 6. Master assembly

Steady medians, seconds per iteration:

| Box | Features | Total | NU filter (envelope) | Base solve (both halves) | Operator finalize | Trailing chain | Host-device copies | Busy fraction |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 88 | — | 0.67 | — | 0.06 (0.06) | 0.09 | — | 0.08 | 0.05 |
| 120 | ML | 1.22 | — | 0.13 (0.13) | 0.28 | — | 0.22 | 0.07 |
| 130 | NU, ML, trailing | 1.81 | 0.29 (—) | 0.17 (0.17) | 0.36 | 0.22 | 0.28 | 0.06 |
| 140 | NU, ML, trailing | 2.29 | 0.41 (—) | 0.21 (0.21) | 0.44 | 0.26 | 0.35 | 0.06 |
| 150 | + envelope, mask FSC | 4.21 | 1.37 (0.85) | 0.62 (0.25) | 0.54 | 0.29 | 0.58 | 0.06 |
| 160 | + envelope, mask FSC | 5.18 | 1.72 (1.07) | 0.74 (0.31) | 0.65 | 0.38 | 0.70 | 0.06 |

- The doubling at box 150 is the envelope stage: the NU envelope (its growth and edge step alone 0.57–0.71 s, the
  automask 0.25–0.31 s), solve support (0.24–0.30 s), the masked FSC correction (0.16–0.17 s) and 0.37–0.43 s of
  the base solve spent outside the two half solves. That last part is, from the code, mostly a second pair solve:
  once the support is constrained, `reduce_solve_state_pair` solves the base pair on the sphere first (the
  iteration's FSC and the display's source) and then on the density window, and only the second pair's halves are
  timed as half solves. The two are not recorded apart.
- The card is busy 5–6 % of the assembly. At box 160 the assembly sends 1.39 GiB of volumes and fetches 0.32 GiB
  per iteration over PCIe (0.70 s of copies, about 2.6 GB/s; section 11), and reads 1.0 GiB of part files.
- The reprojection model at box 160 takes 0.55 s: project 0.14, Cartesian write 0.13, polar write 0.08, read and
  filter 0.07.

## 7. Memory

All records now carry a measured peak (section 9). Medians over a stage's records, GiB; ratio = measured
resident peak / host estimate, whose `held at start` term is the process's footprint when the pass begins:

| Role, box | Host estimate (held at start) | Measured | Ratio median (max) | Device estimate | MLX peak + cache (max) | Lanes × threads |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| part 88 | 1.54 (1.07) | 1.44 | 0.93 (1.75) | 0.43 | 0.40 + 0.27 | 22 × 5 |
| part 130 | 4.43 (1.12) | 3.85 | 0.87 (1.08) | 7.93 | 3.05 + 4.03 | 5 × 22 |
| part 160 | 4.61 (1.17) | 3.42 | 0.74 (0.82) | 7.73 | 2.36 + 3.99 | 5 × 22 |
| master 160 | 4.15 (2.22) | 2.73 | 0.66 (0.72) | 11.96 | 3.33 + 4.82 | — |
| final 240 | 5.55 (1.81) | 4.87 | 0.88 | 40.38 | not recorded | 14 lanes |

- Ratios above the 1.1 safety factor occur only in the first iteration of each newly started lane (up to 1.75 at
  box 88), when `held at start` is still small and the CUDA runtime's host memory arrives during the pass: a
  start-up term is missing. It limits nothing here (host plans use 14.5–19.5 of 229 GB); on the M5's shared memory
  it would count against the card too.
- On the device side, the MLX cache fills to its limit in the late stages (4.0 GiB a part, 4.8 GiB the master).
  A part's peak plus cache is 82–89 % of its device estimate at box 130–160, the master's 68 %. The agreement is
  partly by construction: the plan caps a part's cache at its device demand (`gpu_cache_cap`), so the charge is
  about twice the demand. The process's own use on the card also holds its CUDA context and what the driver's pool
  keeps, which MLX does not count; `nvidia-smi --query-compute-apps` gives it (section 12).
- Two levers would admit more lanes at box 108–160, neither measured: a smaller cache, and a smaller runtime
  reserve (1 GiB a lane, against 0.4–0.7 GiB measured for a context; at 12 lanes it holds 12 GiB of the card).
  More lanes pay only if a part's host work scales poorly over its threads: at box 130–160 the 5–7 lanes already
  use 110 threads. Without MPS more processes also take more turns on the card, and under CUDA a buffer evicted
  from MLX's cache is freed to the driver, a managed one with `cudaFree`, which waits for the device. The
  one-process route has one context, one cache and one reserve.
- Every stage from box 108 on is bound by the card's memory: 12 and 10 lanes book 36.6 and 37.7 of 51.3 GB and
  one more lane, with its 1 GiB runtime reserve, would not fit; five to seven lanes book 41.2–44.8 GB. Stages 1–2
  run 22 lanes on 10.6–17.4 GB, capped by cores, not memory. The earlier reading that the device estimate was three
  to four times too high was wrong: it compared the estimate with the allocator peak alone.

## 8. Fixed costs

- **A part's job outside its timer**: the lane's job time minus the part's `match3D total time` is 0.20 s
  (22 lanes) to 0.29 s (5 lanes) per iteration, every iteration, ≈35 s over the run. It covers the part's command
  parsing, `params%new` and project reading before `refine3D_exec`, and what follows it. No record breaks it down.
- **New lanes**: lanes are relaunched at every stage, start and reconstruct3D pass (about 13 launches). A part's
  first iteration takes 3.6–6.1 s (mean over the parts) against 1.6–5.3 s steady; the iterations' excess is about
  20–25 s over the run.
- **Between stages**: 101 s outside the strategy's iterations, of which 31 s are the reconstruct3D passes at
  stage starts and 12 s the final's reconstruct3D pass. The other 58 s (6 % of the run) have no record.
- **Final reconstruction**: 47.5 s, against 31.5 s in the first run on this card. Its raw read took 16.6 s for
  11.4 GB (0.69 GB/s) against 1.1 s before, which means the earlier read came from the page cache. Cause unknown
  from one sample of each.
- **Cold start**: the very first run on the card (same day, before section 9's changes) took 39 s for its first
  iteration; this run 8.6 s. It was a one-off fill of the CUDA kernel cache (`build/mlx_kernels`).

## 9. What changed in the records for this run

The first run's records lacked three things, fixed (unstaged) before this run:

- Measured peaks: the RESOURCES records measured only under `memreport=yes`. On Linux the part's pass, the
  master's iteration and the final are now each measured over a span (`mem_span_begin`, `mem_span_end`), kind
  `interval_rss_hwm`; the spans nest.
- `match3D GPU device busy fraction` divides the pass's summed device wait by the pass's wall. It had divided by
  the table fill's wall and read up to 1.28.
- The survey record looks at the GPU where the plan did, so it names the card and its memory.

Steady iteration times match the first run's within 1–4 % (stage medians 3.11 against 3.0 s at box 88, 11.96
against 11.85 s at box 160). Without repeats, the measurement's own cost cannot be told from noise.

## 10. For the M5 plan

- The whole-run plan's premise holds on a discrete card: at the largest stage box the master's step equals the
  workers', and the master's step is host work (card busy 6 %) plus PCIe crossings of about 1.7 GiB an iteration.
  The envelope stage alone doubles the assembly.
- On the M5 the crossings are not PCIe copies, but the same steps (NU envelope growth and edge, the second pair
  solve on the sphere, solve support) stay in the master's step. They will show in the M5's master as they do here.
- The per-part fixed cost outside the timer (0.2–0.3 s) and the repeated reference preparation (up to 1 s a part)
  are what a one-process route (I1) avoids, besides the contexts' turns on the card. In the late stages that
  preparation also holds the view solver's: the Cartesian read, the calculator and the cube upload (section 4).
  The plan's Phase 3 names the view cube beside the polar model, or I1 would still read and upload it every pass.
  S1 (beta-galactosidase `solve3D`) runs `cont_view` in its late stages too.
- The envelope stage's doubling has two causes for the Phase 5 and 6 ledgers: the envelope itself and the second
  pair solve on the sphere (section 6).
- Memory: plan the MLX cache as a real tenant. Here it is 4 GiB a part and nearly half of a lane's device charge.
- Crossings cost more on this host than their bytes say (section 11), so Phases 3–5 should gain more on a discrete
  card than on the M5.
- Not measured here: a smaller MLX cache limit, pinned lanes, MPS, `refine3D` at the particles' box, and more than
  one state.

## 11. Reading the records under CUDA

From MLX v0.32.4's CUDA allocator (`mlx/backend/cuda/allocator.cpp`) and mlx-fortran's transfers at `4bc79cd`:

- An array made from host data (`mlx_from`, through `mlx_array_new_data`) is allocated without a stream, which
  MLX places in managed memory (`cudaMallocManaged`), with no prefetch. Its pages cross the link when a kernel
  first touches them, inside the evaluation: the time counts as device wait, not as a copy.
- A fetch (`mlx_to`) evaluates, then reads the array's data pointer. For a buffer in device memory that allocates a
  new managed buffer, copies into it synchronously (`move_to_unified_memory`) and frees the device buffer;
  mlx-fortran then copies the data out on the host.
- So under CUDA `host-device copies` holds host copies and the synchronous device-to-managed copy, and device wait
  holds the managed pages' migration besides the kernels and the other processes' turns. The records cannot tell
  these apart.
- The host's Xeon Gold 6258R is a Cascade Lake part, whose PCIe is generation 3: the card's link probably runs at
  Gen3 x16, about 12 GB/s usable, a quarter of the card's own. The master's crossings at box 160 run at about
  2.6 GB/s (1.71 GiB in 0.70 s). The link's generation and width are not recorded (section 12).
- Each of the five parts at box 160 crosses about 1.25 GiB an iteration (section 4), the master 1.7 GiB.

All of this belongs to MLX and mlx-fortran, outside the whole-run plan (its decision 2 keeps one code path); the
plan's reductions in crossings are what this host gains from.

## 12. Tests on this host without code

Each is a measurement for one reading above; none was run.

- The card's occupancy and its link, sampled beside a run:
  `nvidia-smi --query-gpu=timestamp,utilization.gpu,memory.used,pcie.link.gen.current,pcie.link.width.current --format=csv -l 1`.
- Each process's use of the card, context and pool included:
  `nvidia-smi --query-compute-apps=pid,used_memory --format=csv -l 5`.
- Which socket the card hangs on: `nvidia-smi topo -m`. Lanes and the master on the other socket cross the
  interconnect for every transfer.
- One run under MPS (`nvidia-cuda-mps-control -d`), compared stage by stage, above all the dense stage at box 130
  (summed waits 2.5 times the wall). Check first that MLX starts under MPS: it allocates managed memory.
- One `nsys` trace of a part's iteration with the managed-memory page-fault options on, to split device wait into
  kernels, page migration and turns.
- Before the final reconstruction, whether the particle stacks are in the page cache (`fincore`), for the raw
  read of section 8.

## 13. Reruns at `02f7d968` (2026-12-22)

The same command with `memreport=yes` and `nvidia-smi` sampled every second beside it. The baseline is the run of
sections 1–12 (`4_solve3D`).

| Run | Run directory | Seed | MLX | Iterations | Total | Final |
| --- | --- | ---: | --- | ---: | ---: | ---: |
| baseline | HDD | 9143640536829632130 | 0.32.4 | 151 | 962.2 s | 47.5 s |
| 14 | HDD | 907573822251977163 | 0.32.5 | 156 | 1107.8 s | 82.9 s |
| 15 | HDD | 1 | 0.32.5 | 163 | 1010.8 s | 48.9 s |
| NVMe | NVMe | 1 | 0.32.5 | 163 | 1088.9 s | 30.8 s |

HDD is `/usr/local/data1`, one rotational disk under dm-crypt that also holds the particle stack; NVMe is the home
volume. The NVMe run's stage 1 overlapped ten `simple_test_exec` processes of another user (about 74 of the 112
cores), which added about 85 s to its stage-1 iterations; its other stages are clean.

- **Totals do not compare across seeds.** The seed sets how long the stages take to converge (stage 8 ran 13
  iterations at box 160 in run 14, 20 in run 15). With `SIMPLE_SEED=1` both runs 15 and NVMe ran 163 iterations.
  The log does not print the seed; the `seed` field of `QSYS_RESIDENT_BENCH.txt` holds it. Compare cost per
  iteration by box: the REC_ASSEMBLE record's `box_crop` gives the box of each REFINE3D_STRATEGY record.
- **Run-to-run noise is 10–20 %.** Runs 14 and 15 differ that much in assembly at box 88–140 on the same build;
  one run per configuration does not separate effects smaller than that.

### Cost per iteration

Medians, s per iteration; the iteration is the REFINE3D_STRATEGY total, the assembly the REC_ASSEMBLE total:

| Box | Iteration, baseline | Iteration, run 15 | Assembly, baseline | Assembly, run 14 | Assembly, run 15 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 88 | 3.11 | 2.97 | 0.67 | 0.68 | 0.53 |
| 100 | 3.62 | 3.39 | 0.85 | 0.79 | 0.65 |
| 108 | 3.89 | 3.69 | 1.01 | 0.99 | 0.83 |
| 120 | 4.32 | 4.10 | 1.21 | 1.17 | 1.04 |
| 130 | 9.57 | 9.10 | 1.80 | 1.69 | 1.59 |
| 140 | 7.69 | 7.17 | 2.29 | 2.16 | 2.02 |
| 150 | 11.95 | 10.36 | 4.21 | 3.28 | 3.24 |
| 160 | 11.96 | 10.17 | 5.17 | 3.85 | 3.70 |

At the baseline's iteration counts run 15's iterations take 758.7 s against 811.9 s. Time outside the iterations is
149 s in both runs, so the build would take about 908 s against 962 s with the run directory on the HDD, and
about 890 s with it on the NVMe (the final 18 s shorter, below). An estimate from two runs, not a measurement.

### One-off costs of run 14

- **Kernel compiles.** The kernel cache (`build/mlx_kernels`) keys its entries by MLX version; with 0.32.5, run 14
  compiled 11 match kernels, about 2 s each, on the first iteration of each new box size (matcher 11.7 s against
  5.2 s at iteration 1). The file times of the cache show which kernels a run compiled. Later runs compiled none.
- **Cold page cache.** Before each start's first iteration calc_pspec reads 25,000 particles from the HDD stack:
  45.6 and 40.9 s for starts 1 and 2 and 8.3 s for start 3, against about 15 s a start in the baseline and 14 s in
  run 15. Stage 1's time outside its iterations: 46.5 s baseline, 118.9 s run 14, 43.1 s run 15.

### The final's stall on the HDD

The final reconstruction's 14 parts returned in waves on the HDD (run 14: 12.1, 27.6 and 45.1 s; run 15: 7–11 s
for nine, 29.6 s for five) against 9–12 s in the baseline and 11.9 s in the NVMe run. Each part's own work took
the usual 7–19 s.

- Phase marks in the part's memory CSV (`rec.halves.done`, `rec.bench.written`, `rec.flow.killed`,
  `rec.worker.returned`, `rec.tbox.killed`, then `finish`; written only under `memreport=yes`) put the whole wait
  between `rec.halves.done` and `rec.bench.written`: the append of the part's REC3D bench record, which reads
  `/proc` and writes a few lines to `BENCH/`, with no call into the library. In run 15 five parts left it at the
  same instant, 29.2 s, after finishing their work at 9.9–11.4 s.
- Meanwhile the card sat idle with the stuck parts' 23.4 GB still held. Just before, the parts had written 18.7 GB
  of accumulators to the run directory.
- In the NVMe run the largest gap from a part's work to its exit was 0.15 s.
- Not explained: the global writeback limits (`dirty_ratio` 40, `dirty_background_ratio` 10, 251 GiB) are far
  above 18.7 GB, so global dirty-page throttling should not apply. Per-device writeback on the encrypted disk or
  the file system's own waits are candidates; a sample of the stuck processes' `/proc/<pid>/wchan` would tell.
- The final's master assembly took 16.0–16.3 s in runs 15 and NVMe, against 33–35 s in the baseline and run 14.
  Cause not measured.

### Disk of the run directory

With the same seed, stages 2–8 cost the same on both disks (iterations 761.6 s NVMe, 765.5 s run 15). The NVMe
gains the final (30.8 s against 48.9 s) and a little start set-up (9.7–12.9 s against about 14 s a start). For
timing runs on this host the run directory belongs on the NVMe.

### Stage-1 starts seed sigma2 once

Each start of stage 1 (`nstarts > 1`) restored the run directory from before stage 1, which holds no sigma2 store,
and its refine3D seeded the store again with calc_pspec, inside the master at the plan's lane threads (5 in stage
1). `exec_stage1_starts` now seeds the store once before it stashes the run directory, in process on all threads,
so every start restores the seeded store. With a fixed run seed the starts drew the same calc_pspec sample before
(identical first-iteration anneal lines), so the change saves time without changing the seed's sample; the shared
seed can differ from the per-start ones in the last bits (another partition layout).

Checked on PorF with the run directory on the NVMe, `SIMPLE_SEED=1`, through stage 1's second start (the run was
stopped there): one seed before stage 1, then `SIGMA2 INIT: reusing committed canonical state` in each start. The
time before a start's first iteration fell from 9.7–12.9 s to 7.3 s for start 1 (the shared seed included) and 2.2 s
for start 2, about 9 s for every start after the first. The whole run with the shared seed was not completed.
