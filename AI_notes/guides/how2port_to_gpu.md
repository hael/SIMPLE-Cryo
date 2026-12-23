# How to port a SIMPLE computation to Metal and CUDA with MLX

For the agent adding a GPU route to an existing SIMPLE operation. Start at the production caller. Measure the run,
choose the operation that sets the wall time, prove its arithmetic on the CPU, port it, then follow its data into the
next operation. Stop extending the chain when the next move cannot save appreciable time in the run.

**Work directly in SIMPLE.** The first polar port used [models in mlx-fortran](../notes/completed/mlx_fortran_division_of_work.md)
to discover how to express the calculation. That phase is over. Do not build another toy or transcribe one.
Use the production devices below, small fixtures in SIMPLE's test suites and a measured production workload.
mlx-fortran owns the general binding and runtime. A missing general operation belongs there. SIMPLE owns the
scientific method, its device implementations, their kernel source and their acceptance tests.

For a first port, read the [projector](../../src/main/image/mlx/simple_projector_device_mlx.f90) for one
custom kernel, [particle preparation](../../src/main/image/mlx/simple_ptcl_prep_device_mlx.f90) for a chain
of kernels and FFTs, and [the PCG solve](../../src/main/volume/mlx/simple_rec_device_mlx.f90) for a
workspace that stays on the card across iterations. The [MLX backend policy](../policies/mlx_backend_policy.md)
governs the build, the key, the seam, the budget and the tests. Older plans explain the experiments that led to it.

## 1. Find the work that sets the wall time

Profile the requested workload on the CPU route before choosing what to port. Save the revisions, build, inputs,
seeds, part and thread counts, box, band, states and number of iterations. Use the same layout for paired
measurements. Read the master, assembly and part records in `BENCH/` and the resource records. Separate launch, I/O,
preparation, compute and waits. In a distributed iteration measure the time to the last part, including scheduling.
Summing the workers' seconds counts concurrent work several times.

For each candidate write down how often it runs, its seconds on that critical path, bytes in and out, and
which result the host actually needs next. Even an infinitely fast kernel can save at most the time it
replaces. Measure missing splits before choosing. Repeat at small and large boxes, after the precision change of
section 2 and after each improvement.

For example, the [first profile](../notes/planned/next_release/apple_silicon_gpu_port.md) put 46% of a ribosome
run in the search step **including** launches and file traffic: enough to split the timer and target matching
first, no estimate of the kernel speedup. In a later [Blackwell run](../notes/completed/blackwell_porf_solve3D_bench_report.md)
the master caught up with the workers near boxes 150–160, which an early dense iteration alone would have missed.

## 2. Establish the numerical contract on the CPU

Trace the chosen result all the way to its consumer. For `solve3D`, start at `set_cline_refine3D` in the
[stage controller](../../src/main/solve/simple_solve3D_controller.f90), follow the
[iteration strategy](../../src/main/strategies/parallelization/simple_refine3D_strategy.f90) into the
[matcher](../../src/main/strategies/search/simple_strategy3D_matcher.f90) or the
[assembly](../../src/main/strategies/parallelization/simple_rec3D_master.f90), then find the class doing the maths.
Record the modes that reach it, array bounds and units, half and state, normalization, tie order, random keys
and the decision that depends on the result. Freeze a baseline before changing arithmetic.

Apply the [precision policy](../policies/precision_validation_policy.md) in full before introducing MLX. A GPU port
adds three points to it.

1. The double-precision reference recomputes coordinates, weights and sums from the stored inputs. Reusing the
   production interpolation, gather or FFT can hide the error you want to measure.
2. Exercise the proposed device boundary on the CPU first: float32 for bulk work and bounded partial sums,
   partials combined and sensitive final decisions made in host double precision, quantities centred before
   rounding. Validate any decision later moved onto the card again at device precision.
3. Profile the CPU route again after the change (section 1). It is the control the GPU route is judged against.

Example from `54ce3e098`. At high temperature, two log masses near −10⁷ separated by 0.03 round to the same
float32 value. Subtract the common offset first. Shift every score by the same constant and check the mode and
probability mass again. A small relative error in the original scores would have passed a broken implementation.
See the [diagnosis](../notes/completed/float32_precision_diagnosis.md) and the
[CPU kernel report](../notes/completed/float32_kernels_and_pcg_precond_report.md) (`df7810e2f`).

Keep the CPU path as the workflow control. If the GPU method itself changes, settle that separately with the
maintainer. For instance, the GPU's hexagonal shift screen and quadratic fit have their own double reference.
The comparison with CPU gradient searches concerns the quality of the chosen poses and maps. Section 1 of the
[MLX backend policy](../policies/mlx_backend_policy.md) gives the two distinct tests.

## 3. Put the operation behind its domain's interface

Start with the [reprojection policy](../policies/mlx_reprojection_policy.md). Follow
[`fproject_polar_batch_device`](../../src/main/pftc/simple_projector_pft_batch.f90) to `device%project_volume`.
The caller asks for polar sections. It knows the volume, directions and bank. It needs no knowledge of
kernel grids, streams or MLX handles. Give a new operation the same separation.

| Under `src/main/<domain>/` | Projector example | Responsibility |
| --- | --- | --- |
| `simple_<x>_device.f90` | [port](../../src/main/image/simple_projector_device.f90) | Abstract type `<x>_device`, deferred operations in host terms, shapes, status and output guarantees. Keep shared byte counts and fit tests here. |
| `simple_<x>_device_factory.f90` | [factory](../../src/main/image/simple_projector_device_factory.f90) | `make_<x>_device` constructs the concrete type, transfers ownership with `move_alloc` on success and cleans up on refusal. Return an unallocated device, status and reason on failure. Take the owner's `gpu_traffic` as a target that outlives the device. |
| `mlx/simple_<x>_device_mlx.f90` | [implementation](../../src/main/image/mlx/simple_projector_device_mlx.f90) | Type `<x>_device_mlx` extends the port. Own the handles, kernels, resident data, checked construction and idempotent `kill`. Count every library call, byte sent or fetched and wait on the owner's `gpu_traffic` (`called`, `add_sent`, `add_fetched`, `add_wait`), adding a category to `simple_gpu_traffic` if none fits. |
| `simple_<x>_device_tester.f90` | [tests](../../src/main/image/simple_projector_device_tester.f90) | Compare with the reference, exercise refusal and repeat with a different tile size. Add a sub-suite to `test=gpu_route` (`add_suite` in `exec_test_gpu_route`) and name it in that program's `suite=` help. |

The `test_registry` check holds the sub-suite and the help together. The GPU qualification runs
`test=gpu_route mlx=yes` whole; a suite outside it runs on a card only where the runner names it. A new device
folder needs its `mlx.inf` (the `descr` check), a fresh CMake configure (sources are globbed, and every
`src/main/<domain>/mlx/` folder is left out under `USE_MLX=OFF`) and an entry in `DEVICE_GLOBS` of
[the CUDA text checker](../../scripts/mlx_cuda_text.py).

Extend an existing port when the same class owns the work. Name the module after the concept and give it
one owner. Keep the calculation out of commanders and the project out of devices. The strategy owns the
pass and supplies a `class(<x>_device), allocatable` or lends the device for the call. Preserve the
[project owner's](../policies/layering_and_project_ownership_policy.md) reads, writes and handoffs.

The [seam check](../../scripts/checks/mlx_seam.py) is the exact import contract. Only factories and
`simple_gpu_device` test `USE_MLX`, with both branches. Only device folders and `simple_gpu_device` may import
`mlxf`, with explicit only-lists. Keep concrete `_mlx` names out of host code and ports. A device imports its
port, its own constants, permitted infrastructure and its own device modules. It cannot import a host class
or another domain's implementation. The shared device helpers live under `src/main/mlx/mlx/`.

For a larger interface follow [the matching port](../../src/main/pftc/simple_pftc_device.f90).
`pftc_match_source` supplies labels and terms and takes back rows and pairs. Implementing the port with a
[test stand-in](../../src/main/commanders/test/simple_test_pftc_match_fixture.f90) backed by the
[double reference](../../src/main/commanders/test/simple_test_pftc_ref_fixture.f90) exercises the real fill
in a build without MLX. This is where to test the host's orchestration before writing a kernel.

## 4. Open the route and fit the work before starting

Reuse [`matcher_gpu_pass`](../../src/main/strategies/search/simple_matcher_gpu_pass.f90) for a matching pass or
[`master_gpu_pass`](../../src/main/strategies/parallelization/simple_master_gpu_pass.f90) for the distributed
master. For a standalone step follow `open_model_projector` and `close_model_projector`. The shared classes
in [`src/main/mlx/`](../../src/main/mlx/) compile in both builds.

- Call `open_gpu_route` once per step. It combines `compute_route`, the look at the node (`gpu_device`), the
  budget and traffic accounting. Distinguish an ineligible mode (`no_form`, CPU under any key) from a supported
  operation whose device cannot be constructed or loaded. Log the result as `>>> <STEP> COMPUTE ROUTE ` followed
  by `route%describe()`, as the matcher's pass, the PCG master and `master_gpu_pass` do. The qualification
  runner reads those lines.
- Section 3 of the MLX backend policy tabulates the key. `mlx=no` (default) makes zero MLX calls, `auto` logs a
  startup refusal and uses the CPU, `yes` stops with the reason. A distributed master resolves its parts' key
  once through `parts_mlx_key`, so every part receives `yes` or `no`. After the load nothing changes the route:
  a later device failure stops the work, under `auto` too.
- One `gpu_session` spans the step's devices. Open it before construction. Keep the budget and `gpu_traffic`
  alive for all borrowers. Finish pending work, return borrowed devices, release owned handles and close
  the session last, including on early exits. Only the session changes and restores the process default
  device and cache limit. Follow the pass owner's cache release points. Test two kills and a second job
  in the same process.
- Draw the lifetime of each allocation. Count resident data, held inputs, outputs, FFT temporaries,
  queued tiles and cache against the part's share. Check the largest single buffer separately. Use checked
  64-bit byte arithmetic. Share the port's size functions between admission and the
  [resource planner](../../src/main/resources/simple_refine3D_demand.f90). Metal shares host memory and uses
  the recommended working set. CUDA has a separate device budget and per-process context cost.

Exercise exact fit, one byte short, the last partial tile, the largest shape and several states. Shrink
the number of outstanding chunks before refusing a load. In matching, when only one chunk fits, wait for
its release before queuing the next. [The multi-state failure](../notes/completed/gpu_particle_flow_report.md)
surfaced only when both lattices, a held batch and late buffer release overlapped. Check measured peak
against the estimate on real passes too.

## 5. Implement one operation on both backends

Read `docs/reference/binding_contract.md` in the mlx-fortran revision actually built (normally
`.deps/mlx/src/`, or `SIMPLE_MLXF_SOURCE_DIR`). Use existing array operations where they express the work
efficiently. The [PCG device](../../src/main/volume/mlx/simple_rec_device_mlx.f90) shows FFTs, resident vectors
and small reductions returned for double-precision combination. SIMPLE's seam excludes MLX matrix products
whose precision can depend on the environment. Do not set an environment variable to make a kernel pass.

For custom work, read `kernel_for` and `project_cube` in the projector implementation in that order.

1. Write the shape and element offset for one output. The binding presents Fortran dimensions and
   one-based positions. Custom source sees reversed dimensions, zero-based, row-major. The projector's
   real and imaginary components in `[2, pftsz, nk, tn]` are adjacent. For zero-based component, rotation,
   shell and direction `c,i,k,d`, the offset is `c + 2*(i + pftsz*(k + nk*d))`. Test asymmetric dimensions
   and a known impulse. For FFTs check centre, sign, scaling, conjugate mates and Nyquist planes explicitly.
2. Fill `mlx_custom_kernel_spec` with ordered inputs, output names, shapes, ranks and dtypes, grid and
   threadgroup. The projector launches over `[pftsz*nk, tn, 1]`. Use one body for `source` and `cuda_source`
   and the [shared header](../../src/main/mlx/mlx/simple_gpu_kernel_text.f90) for backend spellings and precise
   functions. Guard tail indices and make every participating thread reach each group barrier.
3. Construct and reuse the kernel. The projector caches the full and short tiles separately. Check statuses
   at construction, upload, `apply`, evaluation and fetch. Preserve the library's reason before cleanup.
   Test a single tile against the reference and plant an indexing or normalization error the test must catch.
4. Keep all MLX calls and live handle assignment, release and finalization on the program's initial thread
   (thread zero at every enclosing OpenMP level). A `single` region can select another thread. Give workers
   plain host data. Use named handles in constructors, e.g. `b = mlx_from(x)` then `[a,b]`. Keep handle
   components plain or fixed-size. On a `USE_MLX=ON` build `scripts/run_fast_gate.sh` runs mlx-fortran's
   installed `check_consumer.py` over every source in an `mlx/` folder for the compiler's lifetime traps.

## 6. Keep intermediate arrays on the card

Draw the producer, next consumer and last use of every large array. Mark each upload, host read and wait.
MLX builds a lazy graph. `mlx_to` evaluates and copies, and even a host view (`mlx_view`) forces evaluation.
Submit dependent work with the live handle. Evaluate at a real host dependency or to bound the graph's lifetime.
Time through completion. Timing `apply` alone measures submission.

For a concrete example, trace `prepare` in the particle preparation device. After uploading the images
and scalars it chains the following operations, passing each output directly to the next call.

```text
normalize → rfft2 → crop, shift and apply CTF sign → irfft2 → mask and pad → rfft2 → polar rings → shell powers
```

The host needs the powers. Matching needs the rings and CTFs. Fetching all three because they leave the
same procedure would introduce a download and a second upload of the largest results.

Follow one batch through [`gpu_ptcl_flow`](../../src/main/strategies/search/simple_matcher_gpu_ptcls.f90)
and the [matching device](../../src/main/pftc/mlx/simple_pftc_match_device_mlx.f90).

| Boundary | What crosses | What stays on the GPU |
| --- | --- | --- |
| Load and prepare | Reference data once per pass, raw images and particle parameters per batch | Reference spectra, polar transforms, CTFs and observations |
| Match | Host supplies keyed variates and weights, receives drawn rows and fitted pairs | Spectra, shifted copies, screen and fit intermediates |
| Assign and insert | Host commits poses and sends pose data. Powers and residuals return for statistics, accumulators once per half | Observations retained for insertion while room permits |

The host moves a `class(gpu_array), allocatable` with a count and byte size between devices. Only device code
calls [`hold_array` and `held_array`](../../src/main/mlx/mlx/simple_gpu_array_mlx.f90). Charge retained
observations to the budget and release them after their last use. If a batch does not fit, prepare it again
from raw images at insertion. Test this against the all-kept case. On the production particle flow, look for
**zero bytes fetched for particle transforms and observations**, then check kept and re-prepared batch counts.

Use the current flow as the template, not the [tile pipeline](../notes/completed/mlx_backend_tile_pipeline_report.md)
it replaced. That made the shifted copies on the card, cutting a beta-galactosidase part's particle uploads from
754 to 49 MB a dense iteration, but searched on the CPU; `3a1a91f19` and `5a218c85d` replaced it. Keep a host
boundary where crossing costs more than the card saves: the [reconstruction policy](../policies/mlx_reconstruction_policy.md)
keeps the PCG finalize's host parts and the half maps on the host for that reason.

## 7. Optimize the measured limit

Change one thing at a time. Keep inputs and work counts fixed for kernel timings. Recheck the reference,
transfer counts, peak memory and whole-run wall after each change. A second implementation of the same
computation needs a measured gain above 30% under the [working rules](../../AGENTS.md).

| Symptom | What to try and where to read it |
| --- | --- |
| The same term is formed for every shift | Factor out the invariant. In the matching device, `simple_match_psum` computes power once per pooled pair. Only the cross term varies across copies. |
| Threads compete to update an accumulator | Reverse the traversal. [Insertion](../../src/main/volume/mlx/simple_rec_insert_device_mlx.f90) gives a thread an output voxel and gathers the samples whose windows reach it. Check boundaries and symmetry mates against direct sums. |
| A host decision stalls every iteration of a short solve | Move the bounded loop with its state. [`simple_view_solve`](../../src/main/pftc/mlx/simple_pftc_view_device_mlx.f90) replaced a round trip per LM trial. Check acceptance, stopping and the committed pose. The view pass sped up, while whole `solve3D` moved only a few percent (`7446cea62`). |
| Many small launches leave gaps | Queue the next tile's independent rows before fetching this tile's pools, and keep a bounded ring of chunks in flight. Follow `submit_rows`, `submit_chunks` and `collect` in the matching device's `match`. Measure the extra live bytes before increasing concurrency. |
| Wide rings fail on a smaller Mac | Bound the group and loop over strips. Matching uses at most eight groups of 32 threads per threadgroup (`NSG_MAX`). Hold all strip sums until every reader finishes before overwriting shared input. The pipeline's register use can lower its limit below the device maximum (`1777c55f3`). |

Compare cold startup and steady execution separately. On CUDA check the compiled-kernel cache in
`simple_exec prg=info_machine` and the part log. Distinguish that disk cache from MLX's in-memory buffer
cache. GPU wait includes time queued behind other processes, so busy fractions summed across parts can
exceed one. Recheck which stage now dominates before tuning further.

## 8. Qualify the change and hand it over

From the SIMPLE root, check the seam and the kernel sources before booking a GPU.

```bash
scripts/check_tree.sh
python3 -I scripts/mlx_cuda_text.py list
python3 -I scripts/mlx_cuda_text.py check --plant
python3 -I scripts/mlx_cuda_text.py run --plant
```

Find the new kernel by name in the listing and check the input types. Extend the dtype tables and `CASES` in
[the checker](../../scripts/mlx_cuda_text.py) as needed. `check` runs clang's CUDA front end. `run` compares the
two readings on the host for registered cases only. Look for `no unit case` even on success. A missing case gives
no comparison. Neither command executes a GPU. The qualification runner repeats both where clang is on the path.

Build and install the same sources with tests on each target as the [qualification guide](blackwell_test_handoff.md)
and the [verification skill](../../.github/skills/verify/SKILL.md) say, configuring MLX builds of one checkout one
at a time (they share `.deps/mlx`). Record the mlx-fortran revision linked. Run per installed build:

| Build | Command |
| --- | --- |
| CPU, `USE_MLX=OFF` (`--exclude-mlx`) | `bash scripts/run_mlx_qualification.sh cpu build` |
| Apple silicon Mac, `USE_MLX=ON` | `bash scripts/run_mlx_qualification.sh metal build` |
| Linux with NVIDIA GPU, `USE_MLX=ON` | `bash scripts/run_mlx_qualification.sh cuda build` |

Read the runner's `status.tsv` and logs. Confirm the backend, custom kernel capability and actual route.
For a focused rerun in a fresh test directory use `simple_test_exec test=gpu_route suite=projector_device mlx=yes`.
Use `test=gpu_route suite=list` to find the affected suite. This test program accepts `auto` and `yes`.
Use `mlx=no` on the **workflow** for the CPU control. Check refusal where capability or room is missing,
including the reason under `auto` and the failure under `yes`.

Run the affected area, library and high-level tests. For precision changes include `SIMPLE_UNIT_ORDER=reverse`,
the truth check (`test=simulated_workflow suite=1jxy`) and the other gates in the precision policy.
Compare untouched paths with the frozen baseline at one thread using `test=identity`. For numerical changes
judge the declared decisions and tolerances. For reconstruction check both halves and states against the
[PCG and insertion criteria](../policies/mlx_reconstruction_policy.md).

Finally run the production workflow on each GPU and its matched CPU control. Start with one pair to prove
coverage, then repeat across the agreed seeds. Compare like stages and the whole run, including startup,
iteration counts and final reconstruction. For `solve3D` report the FSC 0.143 crossing per seed and any
stalled runs. A median can hide failures. Preserve the measured spread and flag inconclusive comparisons.

In the [work note](how2write_agent_plans.md) leave the caller and contract, reference and negative control,
revisions and commands, and one row per machine and route. Include wall time, work counts, bytes by direction,
peak versus budget, scientific outcome and log location. Mark missing hardware runs unverified and give the
exact command to finish them. Record which optimization was kept or dropped and why.
