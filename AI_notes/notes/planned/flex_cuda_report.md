# flex_pca on a CUDA card: report

Run of 2026-12-29 and 30 on `new-box1`: RTX PRO 5000 Blackwell (47.8 GiB), 112 logical cores, 251 GiB. Base
`0b318d32b`; the code is commit `994339c7c`, the same work rebased on `289fe26bf`. The deconvolution (below) is a follow-on, commit
`8f25cc495`, tested on `1c171c17a`. The contract, the phases and what each measured are in the
[plan](flex_cuda.md); this page is the verdict.

## What changed

- **State maps on the card.** The delivery follows the run's `mlx` key and, with `nparts=0`, plans its own lanes: at most
  four on the GPU, since every part writes its raw sums of all states to disk.
- **Held planes.** A particle's plane is prepared once a run, not in every pass; workers pass theirs on in part files.
- **Insertion lists on the card.** The gather's lists are counted, summed and filled there instead of by the host's threads.
- **The plan's charges.** A master solve's cache takes what the card has left, so that K = 20 at box 128 is admitted on a
  141 GB card; held planes are granted only what the lanes leave.

Taken out: the wider gather (step 1 of Phase 2) gained nothing. Tiles in flight (step 3) cut R2's insertion from 2.37 to 1.33 s a
part in three of three rounds. By the plan's 30 % rule it could stay, but that is one second of a 666 s run, for .9 GB more
of the card a lane and the code that keeps the tiles apart. It is left out; the maintainer confirmed that on 2026-12-30.
Phase 5 (the paired setup and solve) was skipped on its own condition.

## Verdict

Medians of three interleaved runs in seconds, spread in brackets. R1 is the program as it plans itself on this box (K = 10), R2
the heavier fit on 24 cores (K = 20, box 64):

| Stage | R1 base | R1 now | R2 base | R2 now |
| --- | ---: | ---: | ---: | ---: |
| paired iterations | 57.4 (3.4) | 35.2 (2.9) | 93.9 (4.5) | 47.2 (.8) |
| joint fit | 12.8 (.9) | 5.1 (2.3) | 19.6 (.3) | 5.4 (.0) |
| contrast embedding | 36.4 (6.9) | 6.3 (6.6) | 28.8 (1.7) | 9.4 (.0) |
| reliability, deconvolution | 16.2 (3.9) | 17.4 (1.2) | 481.4 (2.7) | 507.5 (10.1) |
| state map delivery | 187.1 (75.6) | 60.5 (1.8) | 365.9 (7.8) | 68.4 (3.4) |
| **whole run** | **411.0** (79.6) | **222.2** (16.6) | **1014.9** (11.1) | **666.3** (13.5) |

R1 takes 54 % and R2 66 % of the base's time. The deconvolution was not touched in these builds.

*Science.* Against the base on the same route nothing moves: R1's labels, ARI, subspace and map correlations are 1.0000; R2's
ARI is .9999 with maps at 1.0000, and two runs of the new build differ by as much. Between `mlx=yes` and `mlx=no` R1 keeps the base's own distance
(labels .9994, ARI .9981, maps 1.0000). R2's stays as large as it was in the base (labels .415): its state placement is ill-conditioned.

The delivered maps are `recvol_stateNN.mrc` in `/usr/local/data2/hans/flex_cuda/runs/<run>/1_flex_pca`: `v_r1_base_3` and `e_r1_new_4` for R1,
`v_r2_base_3` and `e_r2_new_4` for R2.

*Memory.* The card's peak is 17.5 of 47.8 GiB in R1 and 11.0 in R2, every device interval within its charge (at most .80 of it).
On the host some intervals pass theirs, as in the base: the master's by up to 1.23 times (base 1.54), a worker's by up to
1.14 (base 1.16). The gate "within the charge" is therefore met on the device and not on the host.

| Gate | Result |
| --- | --- |
| Static gate, fast gate (Release, Debug, without MLX) | pass, 15 of 15 each |
| Identity, `mlx=no nthr=1`, shared and two parts | 110 of 110 and 109 of 109 files |
| `unit_heterogeneity`, `lib_heterogeneity`, `resource_plan` (Release, Debug, without MLX) | 365, 83 and 824 assertions pass |
| `flex_pca_blobs nthr=4` with `mlx=no`, `auto`, `yes` | pass; without MLX `auto` passes on the CPU and `yes` stops |
| `flex_insert_device`, `flex_solve_device`, `flex_estep_device` (Release, Debug) | 65, 26 and 17 checks pass |
| Kernel texts on the host, bounds checked | 74 cases, 0 failed |
| `gpu_route mlx=yes` | **fails** in one assertion of `network device`, as the base does with the same number (3.20E-02 against 2.E-02) |

The maintainer accepted that failure as the base's own (2026-12-30). On `1c171c17a`, where upstream replaced that check, `gpu_route` passes in full.

## The delivery's box after the rebase

After the rebase the delivery was planned at the fit's crop, 64 instead of 192 pixels in R2. Upstream `1c171c17a` corrects that: the
planners take the delivery's box. On this card R2's delivery is again
planned at four lanes with 16.8 GB of the host and 6.2 GB of the card, and the maps come out at box 192.
A second form exists as a patch only: without `plan_delivery`, as `reconstruct3D nparts=0` plans itself at its own box. It is not proposed here.

## Deconvolution

The follow-on makes one EM step cheaper without changing what it computes; the [plan](flex_cuda.md#deconvolution) has the method and the tables. R2's
deconvolution takes 75 instead of 497 s and the whole of R2 248 instead of 687 s (medians of four rounds, one beside another user's build); R1's takes 5 instead of 15 s of
some 220. K and every label are unchanged on the saved embeddings. All gates pass on `1c171c17a` and on the
commit itself (`8f25cc495`), `gpu_route` in full.

- *The team of a fit* is sized by its work. The search over K fits 10,000 particles a half, few for 112 threads, so one core taken by another
  program held up every barrier. R1's replay takes 5.2 instead of 8.7 s, and 5.9 instead of 18.5 s beside one busy core, with the same labels; every gate passes with it.
- *Not proposed:* a rule that ends the search over K sooner. On planted mixtures it lost three of the components the old rule finds and gained none.
- *A GPU port* could still save at most 75 s of R2 and 5 s of R1. The delivery (70 s) and the paired iterations (48 s) now weigh as much in R2.
  Not for now (the maintainer, 2026-12-30).

## Open

- **The solve lap's stall.** One or two "solve and basis update" laps of R1 take 6 to 12 s now and then, on the host, the card
  idle, in the base and in the new builds. Not traced; a stack of the master taken during such a lap would name it.
- **R2's state placement** is ill-conditioned: the CPU and GPU routes choose other states (labels .4 to .8) in the base too.
- **`reconstruct3D` writes the project twice**, each time waiting for the disk behind the parts' sums.
- **A compiler defect.** The finalizer gfortran 15.3 makes for a type holding an array of slots with polymorphic
  allocatable components frees by the abstract type's offsets. `flex_gpu_pass` has that form and is safe only because its slots are
  emptied first: put no allocatable component into the abstract `flex_insert_device`.

## Not run here

Metal and Afan's cards. On the M2 Ultra, from a fresh scratch directory with the installed build on `PATH`:

```bash
simple_exec test=gpu_route mlx=yes
simple_exec test=flex_pca_blobs nthr=4 mlx=yes
```

and the R1 pair on the 100k set, each on its own copy of the project, `mlx=no` and `mlx=yes`:

```bash
SIMPLE_SEED=20261229 simple_exec prg=flex_pca mode=single projfile=<copy> mskdiam=<A> pgrp=<sym> nparts=0 mlx=yes memreport=yes
```

On H200, A100 and L40S the same two tests, then R2, the base and the new build in turn, three runs each:

```bash
SIMPLE_SEED=20261229 simple_exec prg=flex_pca mode=single projfile=<copy> mskdiam=<A> pgrp=<sym> nparts=0 ncpus=24 \
    neigs=20 lp=20 npreimages=5 umap=no box_crop=64 mlx=yes memreport=yes
```

Box 128 at K = 20 (`box_crop=128 neigs=20`) needs the 141 GB card. Compare `BENCH/FLEX_PCA_BENCH.txt` (the stages),
`BENCH/FLEX_FIT_BENCH_PART*.txt` (insertion, plane preparation) and `BENCH/RESOURCES_BENCH*.txt` (peaks against charges).
