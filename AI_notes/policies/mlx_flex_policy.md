# MLX for the FLEX fit

This contract covers fresh `flex_pca mode=single` fits. The
[MLX backend policy](mlx_backend_policy.md) owns device selection, the session,
the budget and the boundary between host code and the library. The
[reconstruction policy](mlx_reconstruction_policy.md) covers the separate PCG
reconstruction of maps.

## Shared-memory routing

| Key | Behaviour during the fit |
| --- | --- |
| `mlx=no` (default) | Use the CPU throughout. The fit makes no MLX calls. |
| `mlx=auto` | Try the GPU. If the session is unavailable, use the CPU. If a stage is refused, log the reason and keep the other admitted stages. |
| `mlx=yes` | Require the device stages. Stop on refusal before accumulating the affected iteration. |

A build without MLX follows the same refusal rules. A device error after work
starts stops the run under either GPU key. Replaying a partially accumulated
batch on the CPU could count it twice.

The fit accelerates the E-step, M-step insertion and coupled solve. Plane
preparation, posterior decisions, contrast embedding and state inference stay
on the host. A cached embedding (`infile=`) bypasses fitting. Tree orchestration does
not open this pass.

## State-map delivery

`deliver_state_maps` runs `reconstruct3D m_estimator=flex` with the run's `mlx` after the fit's session has closed.
The reconstruction owns its route, admission and fallback
([reconstruction policy](mlx_reconstruction_policy.md)). `auto` on a queue that is not local becomes
`no`, since this node's GPU says nothing of a cluster's. A run with `nparts=0` plans delivery's own lanes at the
requested reconstruction box (`rec_states_box`, native by default) once the fit's memory is back.
The state refinement workflows request the first frequency stage's box. On the GPU it asks for at most `DELIVERY_NPARTS` lanes
of larger teams: every part writes its raw sums of all states to disk, which costs more than further lanes gain. The
CPU route takes every lane. Under `yes` a card that cannot insert
at the delivery box stops the run in the plan, before the fit. The log names delivery's route and layout on lines of their own.
When delivery changes, replay identical published weights at the same box and layout, and verify worker
insertion, master PCG, memory, maps and FSC separately.

## Local resident workers

Omit `nparts` or use one for a shared fit. Explicit zero plans a fresh local single
fit. Fixed counts above one keep their partition. On local workers, omitted or
zero `nthr` divides the capped cores evenly. Require positive `nthr` for cluster jobs and scripts.
Use `project_queue` before startup. The saved queue precedes the parameter (default
`local`), then `SIMPLE_QSYS`. Confirm `runs_resident()` before dispatch. Size master scratch for its team.

Plan both halves, the joint pass, post-fit work and the reconstruction at the delivery box.
Require at least 100 particles per global mod-4 half, two per shard half and both
project even/odd labels per shard. Reduce a planned count on invalid shards and
reject a fixed invalid split. Keep contiguous lists in part order across every
round, even for one lane. Check headroom before each planned dispatch. Fewer
lanes may finish the same lists in waves. Stop before dispatch if none fit.
Try GPU counts down to one before CPU. Account for individual buffers and both
fit peaks including cache on unified memory. Keep the original device share
and cache ceiling in waves. Check the actual lattice against both that share
and current room. The [resource policy](resources_policy.md) defines the JOB.

For a fresh local single fit with explicit zero or multiple parts, the master resolves
`auto` once through `parts_mlx_key`. Use the [resource plan](resources_policy.md)
for zero and the custom-kernel probe for a fixed layout. Respect `ngpus=0`.
With `no` skip the probe. Scripts and nonlocal workers stay on CPU. Local `yes`
requires GPU workers and master. Under `auto`, keep admitted GPU workers if
the master needs CPU PCG. Check the full lattice before dispatch. The master
borrows only the solver, after the ordered fold for each half, merge and joint fit.
Release its cache before the next round. Charge the larger successive device
peak on unified memory. Release the session before embedding.

A worker given `yes` opens one strict pass per particle job, using the
admitted GPU count and the cache and device limits from the JOB. Fixed layouts
use the concurrent part count. Rebuild the paired or joint models from the
current round. Require both E-step and insertion, with no solver. Fetch each
fit once and return after publishing the part: one slot holding its one or two
fits, in the round's exchange (shared memory on resident lanes when the fit
runs more than one round and the room holds it, else a part file, under
`cache_dir` where it is given). The master seals the round, folds each fit's parts in part order
and finishes it. Drop all borrowed handles and release the session before
DONE, even when the next job runs in the same process. A failed job aborts the
round. Never retry a partial accumulation or fold an incomplete round. Mean
preparation and embedding stay on CPU.

## Held planes

Preparing the planes is the longest host step of a GPU fit, and no pass changes them. `flex_plane_store` holds
the window of each prepared plane that a fit or the embedding can read, the band edge and one tap, and hands back
the prepared bytes there, so that `mlx=no` keeps its output bytes. It holds the whole selection or nothing.

- A shared run fills it in the first pass. A worker fills it in its first round and leaves its rows
  in a part file for the workers of later rounds and the master's embedding. The master deletes the files
  before the first round and after reading them.
- A key of what the preparation depends on heads each file. A file with another key, cut short or missing is
  not read, and the planes are prepared again.
- A planned part's planes are a spare host term: its JOB grants them what the lanes leave, and no lane is given
  up for them. A given layout has half the particle buffer, and the master a quarter of the free memory. The
  plan charges the master's planes to the embedding.
- `FLEX_FIT` records count each preparation (`prepared (cumulative particles)`): once a particle in a run.

## Shared pass and admission

`simple_flex_pca_application` owns one `flex_gpu_pass` from paired setup through
embedding. It releases the devices, buffers and session before publication,
retaining traffic for the application record. The pass controls the cache
limit. Its devices borrow the session, budget and traffic. Only the initial
thread makes MLX calls or assigns live handles.

The three abstract devices and their factories live in `src/main/flex/`.
Only the implementations under `mlx/` use library arrays and custom kernels.
The paired fits borrow separate insertion slots. One E-step device holds both
models. The fits, merge and joint iteration take turns using one solver.
Borrowers clear their pointers on destruction. The pass owns device lifetimes.

Check factories independently at startup. Losing either insertion slot
disables the insertion pair. A refused solver leaves insertion available.
Before the first batch of each lattice, check the actual rank, packed slots,
box, batch and sampling extents. A stage refused for size can be reconsidered
on a later lattice. Use remaining resident room and the individual buffer limit.
A negative limit means unknown, as on every CUDA card: the memory share then
bounds the fit alone, in the plan as in the pass. An unknown device size admits
no lane. The matcher's batch cap does not bound the fit.

- `flex_insert_fit` accounts for both slots, their running sums and tiles.
- `flex_estep_fit` accounts for the resident models and scratch. Check sample
  addresses before conversion to float32. Admit the E-step alongside the
  admitted insertion allocation. If only insertion fits, retain it.
- Check the solve peak separately after insertion. `flex_solve_fit` charges
  one transform batch plus a calibrated margin. Finish a residual replacement
  before starting the preconditioner when a step requires both.
- A batch transforms all components where the room holds that solve under its
  safety factor (`flex_solve_room`). Otherwise `flex_solve_fit` splits them over
  the fewest batches that fit, and the solver finishes each batch before the
  next: the split changes memory and time, not the recurrence. The plan and the
  pass take the group from this one function. A solve is refused only when one
  component at a time does not fit, and the refusal names the limit.

## Data and precision

The CPU operator defines the geometry, band limits, support and update order.
Device kernels use float32, fixed-order gathers and explicit small products.
The host reduces partial sums in double precision. Preserve the no-atomic and
no-library-matrix-product rules of the MLX seam.

1. **E-step.** The host supplies the poses, ring and exact low-shell spans.
   The model transform evaluates the centred separable DFT of the nonzero
   native interval after deposition correction. Phases are rounded once from
   double and four float32 sums are combined per output. Its cost grows as
   O(K n⁴) for rank K and side n. Recheck model time when increasing the box.
   The factory checks padding, Kaiser–Bessel width and beta, and the zero
   threshold against SIMPLE's constants. Change the kernel and guard together.
   The bank and ring Grams stay resident. Only ring and shell partials return
   for the shared posterior, contrast, likelihood and Gamma updates.
2. **Handoff.** With both stages on the GPU, send contrast back to the held
   observations. The insertion tile uses the owning fit's compact row,
   plane origin, pitch and Friedel sign. Release residuals after insertion
   and models after the last batch. With CPU insertion, project and subtract
   the mean on the host. With only insertion on the GPU, upload host samples.
3. **Insertion.** A tile carries the geometry of its planes, each symmetry mate one, and the device builds
   the ordered list of every packed slot: a kernel counts the samples whose three-tap window holds the slot's lattice point,
   a prefix sum places them and the same kernel fills them, in the host's order (particle, operator, h, k),
   with disc limits and wrap. The host's lists serve the CPU tile consumer. Each device
   thread owns one output channel and slot, continuing the sum across tiles.
   Fetch and add both packed halves once per fit and iteration. Preserve these
   host sums for the merge stash before solving in place.
4. **Solve.** The host owns the band list and floored inverse on measured
   slots. The device finalizes kernels and right-hand sides, applies the
   coupled operator and preconditioner, and retains the Krylov vectors.
   The shared `pcg_iterate` recurrence starts from zero, reduces x-line dot
   sums on the host and honours `maxits_rec` and `rtol`. Return the solution
   to the host. Preserve Gram slab evaluation for the memory bound. Only
   attach intermediate timing waits to an active benchmark.

## Verification

- Check `test=gpu_route mlx=yes`, including `suite=flex_insert_device`,
  `flex_solve_device` and `flex_estep_device`. Keep the independent double
  references, planted faults, owner mapping, tile order and admission
  boundaries. Check both builds, including the CPU tile consumer,
  `test=unit_heterogeneity` and `test=flex_pca_blobs nthr=4`.
- With benchmarking enabled, `test=flex_pca_blobs nthr=4 mlx=yes` requires
  GPU workers and master solves against shared CPU truth. Inspect worker
  `FLEX_FIT` traffic and `RESOURCES` peaks by part, PID, stage and iteration.
- Verify one-thread `mlx=no` identity against reproducible baseline products.
  For GPU changes compare basis cosines, separation, coverage, adjusted Rand
  index and overlap-matched state maps. Do not compare raw cluster numbers.
- The route line describes the pass. Read each `FLEX_FIT` backend to detect
  partial fallback. Check `FLEX_PCA` traffic and `FLEX_MSTEP` bounds. A fully
  resident handoff has zero observation-plane uploads for insertion and zero
  bank and residual downloads. Count the paired loop once. Separate nested
  timings and thread-seconds from elapsed time. Recheck peak memory without
  benchmark waits whenever the solve graph changes.
- Run `scripts/check_tree.sh` and `scripts/run_mlx_qualification.sh` for each
  build. Require distributed `mlx=yes` jobs on the target backend, including
  the 100k science and memory checks. CUDA text checks alone cannot qualify a card.
