# PorF solve3D on the Blackwell host: where the time goes

Measured 2026-12-20 for the agent that runs the [GPU whole-run flow](../planned/gpu_whole_run_flow.md) on the M5
Ultra, as a discrete-card comparison point. One run of each kind; no repeats, so run-to-run noise is not known.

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
3. **The card is shared to saturation in every stage but stage 4**: the parts' device waits summed over a pass
   are 1.0–2.5 times its wall. But each part waits on the card for only 8–9 % of its time at box 88–120, 26–30 %
   at 140–160 and 52 % in the dense stage (box 130, `nspace=2500`). The rest of a part is host work.
4. **From box 108 on the lane count is set by the card's memory, and in the late stages about half of a part's
   charge is MLX's buffer cache.** Each part's cache fills to its 4.0 GiB limit, so the planner's device charge is
   close to real use. Shrinking the cache limit is the lever for more lanes. Whether a smaller cache costs time is
   not measured.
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

- Reference preparation jumps from 0.09–0.31 s to 0.76–1.01 s at box 140 (the late `prob_neigh` stages) and is
  repeated by every part. Assignment grows from 0.02 to 0.45 s in the same stages. Neither cause was traced.
- Spread inside a pass, (slowest − fastest)/slowest: 25–33 % with 22 lanes, 10–13 % with 10–12, 6–8 % with 5–7.
  Parts hold equal particle counts. Unpinned threads on two NUMA nodes and hyperthread siblings are a likely cause;
  not tested.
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
processes this partly measures taking turns, not only work. For the plan's one-process routes (I1, I3) this is the
quantity they remove: one context, no turns between processes. Whether Metal on the M5 serialises processes the
same way was not tested here.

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
  the base solve spent outside the two half solves.
- The card is busy 5–6 % of the assembly. At box 160 the assembly sends 1.39 GiB of volumes and fetches 0.32 GiB
  per iteration over PCIe (0.70 s of copies), and reads 1.0 GiB of part files.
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
  A part's peak plus cache is 82–89 % of its device estimate at box 130–160, the master's 68 %.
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
  stage starts and 12 s the final's reconstruct3D pass.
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
- On the M5 the crossings are not PCIe copies, but the same steps (NU envelope growth and edge, the base solve
  outside its halves, solve support) remain host work. They will show in the M5's master as they do here.
- The per-part fixed cost outside the timer (0.2–0.3 s) and the repeated reference preparation (up to 1 s a part)
  are what a one-process route (I1) avoids, besides the contexts' turns on the card.
- Memory: plan the MLX cache as a real tenant. Here it is 4 GiB a part and nearly half of a lane's device charge.
- Not measured here: a smaller MLX cache limit, pinned lanes, MPS, `refine3D` at the particles' box, and more than
  one state.
