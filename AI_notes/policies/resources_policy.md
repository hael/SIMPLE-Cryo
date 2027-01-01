# Resources policy

## Purpose and scope

`src/main/resources/` owns cores, teams, memory shares and GPU allowances for one node.
Distributed `refine3D` and the refinement stages of `solve3D` are the template. Add a new client's
estimator beside `simple_refine3D_demand`: `refine2D`, `solve2D` and the chunks of `solve2D_chunks` have theirs in
`simple_refine2D_demand`. Programs without one use the queue's route and team rules.
The [FLEX policy](mlx_flex_policy.md#local-resident-workers) covers worker and master GPU admission, teams and state delivery.

## The keys

- `mlx=no` (default) never probes the GPU. `yes` requires GPU parts. `auto` chooses GPU if a usable
  device holds a part, otherwise CPU. The master decides once with `parts_mlx_key`, using the plan
  or its own probe. Every part gets the same `yes` or `no`. A part handed `yes` stops on refusal
  with the reason, including under a parent `auto`. A barrier waits for the slowest part.
- Omit `nparts` for shared memory. A positive count fixes the partition. Explicit zero requests a plan
  on the local resident backend where supported (`reconstruct3D`, `refine3D`, `refine3D_auto`,
  `refine3D_states`, `refine3D_states_cavgs`, `classify3D_refs`, `refine3D_nano`, `solve3D`, `solve3D_cavgs`,
  `solve3D_addon`, `solve3D_nano`, `refine2D`, `solve2D`,
  and where a program's own policy says so). Reject `ncunits` with zero before pickup (`check_plan_keys`).
  `make_cavgs` also accepts `nparts=0` and plans a CPU pass at the working box size.
  For a fixed layout `ncunits` limits concurrency, otherwise all parts can run together.
- Positive `nthr` fixes each part's team. Omitted or zero on local divides cores evenly among concurrent
  parts, leaving the remainder unused. A cluster scheduler needs the requested team per task.
- `ncpus` caps cores across the run. Zero or omission allows all available processors. `ngpus` caps
  usable GPUs. Omission allows all, zero stops `yes` and sends `auto` to CPU.

For fixed layouts `qsys_env` creates lanes and writes their threads and route into the part commands.
A caller specifying `qsys_nthr` keeps its requested team. Children inherit the caller's thread intent
or `nthr=0` with `ncpus` for even division (`final_rec_layout`). Never forward the resolved master team.
Estimates on fixed layouts only report. The survey probes the GPU only when planning for it.

`simple_master_layout` sizes the master on either path. The master and parts compute in turn.
`master_threads` gives the master all allowed cores, including view sampling before the first
`solve3D` stage. Reconstruction uses up to 32 (`rec3D_master_nthr`). `ptcl_buffer_share` takes the
lane's host share under a plan, otherwise half the cluster memory per task when given, otherwise
physical memory divided by twice the process count. A part's particle store takes its bytes of that
share (`ptcl_store_budget`, "The particle store" below). Only the whole-run caps of `flex_tree`
(`tree_cores`, `tree_memcap`) still depend on the queue name.

## The parts

| Owner | Responsibility |
| --- | --- |
| `node` | Survey processors and core kinds, physical memory, current use, own footprint, waiting lanes, Linux cgroup v2 headroom and, on request, GPU usability, memory, largest buffer and host sharing. |
| `allowance` | Apply caps. Take free memory limited by cgroup headroom, add reusable process and waiting lane footprints, subtract 10% of physical memory. |
| `demand` | Name host and device terms per process and role, fixed, per batch particle or per thread. |
| `simple_refine3D_demand` | Size part, master and native final for `plan_refine3D`, `admit_refine3D` and `plan_children`. Size concurrent starts for `plan_refine3D_starts`. |
| `simple_refine2D_demand` | Size a 2D part and its master for `plan_refine2D`, `admit_refine2D` and `adopt_refine2D_layout`. Count the chunks that share the GPU for `chunks_side_by_side`. |
| `resource_plan` | Decide the layout and admission from the allowance and demands with pure methods. |
| `allocation_record` | Carry the allocation as text in the resident lane's JOB. |
| `simple_resource_records` | Write the `RESOURCES` bench records. |
| `qsys_lanes` | Describe the controller's lanes as data independent of the GPU and workload. |
| `simple_qsys_process_pool` | Lend the process's resident lanes to each queue until program end. Grow by missing lanes, leave surplus lanes idle, then have the lanes rest: they return freed heap and drop retained particle spectra, except those of a `refine2D` run (`particle_read_path_policy.md`), and answer when they have. The pool waits for the answers, at most 10 s, so the next survey reads settled memory. PIDs persist. |

`simple_defs_resources` owns host reserve, safety factors, headroom, parts per lane and minimum team.
`gpu_runtime_reserve` in `simple_gpu_budget` owns the per-process reserve of 4 GiB on shared memory
or 1 GiB on discrete cards. Divide memory among concurrent device users, then subtract this reserve.
On a discrete card divide what is free at the survey plus what this process gives back before its parts
start (`gpu_plan_bytes`), never the card's whole memory: a desktop, other programs, the master's context
and the lanes the layout leaves idle keep theirs (354 MiB a waiting lane on the Blackwell card). A planned
part's budget takes the plan's share from its record, not its own even part of the card.
Memory limits the lane count unless measurements justify a lower saturation cap on that machine.

## Sizes stay beside their allocations

Estimate by adding the allocator's size functions. Test each against actual bytes at two sizes.
For local or foreign buffers allocate from that function or test against the allocation statement.
Change the allocation and its size together. For GPU preparation and insertion (`l_card`), remove the
host walk, planes and records. Charge the host the downloaded half lattice and the device the held
observations and insertion work. `rec_insert_work_bytes` counts two blocked grids using the device's
`rec_insert_blocks` and the dense padded output of the fold. Use `rec_insert_fold_bytes` for that output
on both host and device. Before each half, a standalone reconstruction applies the worker's cache
reservation through its own session, allowing for the fold buffer on release. A matcher's insertion does
the same through the pass's session: its cache is what the share leaves beside the kept observations and
the lattice (`gpu_budget%cache_beside`), and the limit falls with each batch whose observations are kept.

## Kinds of measurement and the records

Record terms, estimate, safety factor, charge, measurement and kind, ratio and largest term together.
Use -1 and `missing` when unmeasured. A gate needing such a value remains unverified.

- On Linux use resident-set spans (`mem_span_begin`, `mem_span_end`) for a part's pass, the master's
  iteration and the native final with or without `memreport`. Elsewhere use `memreport=yes`, a part's
  lifetime high-water mark and the largest phase interval peak between boundary markers for the master
  and final. macOS footprint retains freed memory and counts MLX buffers. Compare host and device together.
- Record MLX allocator peak and cache separately. The master takes the larger reprojection or assembly
  peak and the assembly cache. Each device resets the peak. The native final records -1 for GPU memory
  because the separate assembly reports it in `REC_ASSEMBLE`.
- In `BENCH/`, `RESOURCES_BENCH.txt` covers survey, plan per iteration, master and final.
  `RESOURCES_BENCH_PART<n>.txt` echoes each part's allocation. `RESOURCES_STATE_BENCH_PART<s>.txt`
  pairs lane assembly demand with interval and MLX peaks and cache. Omit that assembly from the
  master's measured work for that iteration.

## The safety factor

Charge each role its estimate times the larger of 1 and 1.05 times the maximum verified measured/estimated
ratio in the measurement block. Above 1.5, find the missing term, size it beside its allocation and remeasure.

## The planned layout

Start with at most one lane per requested team or per five cores when unspecified, at least one on
a small node. Reduce by one and recompute teams, particles and demands until both host and device
fit. Try all GPU counts before CPU under `auto`. Keep teams equal and unpinned so the OS can distribute
physical cores. Charge the master's host memory while lanes work. Reserve no concurrent master cores.

`resource_plan%charges` applies at initial planning and every admission. On unified memory charge host
and device together, including the cache. Each GPU share must hold the device charge and reservation
(`gpu_cache_cap`, one more working set subject to its floor). The [session](mlx_backend_policy.md#5-the-budget-and-what-a-part-logs)
sets the lower allocator threshold. Reuse the same fit predicates at planning and setup.

On unified memory the master's device steps and the lanes' parts take the device in turn. The master
closes its pass before the parts start and a lane releases its buffers after its part. Charge the larger
of the two, never their sum (`charge_master`: the master's device bytes count only beyond the lanes').
The PCG's cache is a spare term (`DEMAND_SPARE`): it refuses no layout and is granted what the headroom
leaves, up to `rec_device_cache_bytes`. The master's pass takes the grant as its limit
(`master_cache_bytes`, `master_gpu_pass%cap_cache`) at the start and at every admission. The native final
and the startup reconstructions run passes of their own, limited by the device's share alone. A card
with its own memory gets no such limit. Charge as held at the start only what the process holds beside
the GPU library's buffers (`host_bytes_held`), since the unified footprint contains them. A FLEX master
solves on the host and has no device terms. Its plan charges the whole footprint.

A lane, in 2D as in 3D, is charged what its process holds when a pass starts (`lane_held_bytes`): the
process with its project, and on a card with its own memory the GPU library's host memory
(`gpu_library_host_bytes`). A GPU part that prepares its particles on the card is also charged the
batch on its way there (`ptcl_upload_host_bytes`). Both charge the reader's window
(`prefetch_held_bytes`). A `solve3D` start is one process, whose held bytes its master's demand has.

| Device | Admission and charge |
| --- | --- |
| Match | `gpu_part_device` charges resident references, work in flight and held batches (`ptcl_prep_held_bytes` through `pftc_match_flight_bytes`). The 3D plan charges the band to the shell of `lpstop`, which every rule of the band ends with, or to the cropped box's edge before it; a held particle keeps its shells to the edge. `gpu_work_charge` caps work at the maximum the matcher accepts. It reduces concurrent chunks to fit. Use the same charge in part records. The part cuts its batch to the work share (`matcher_gpu_pass%cut_batch`), which holds the work and the held batch together: the 3D plan charges the two as one term under the cap. The 2D plan charges them apart, at the cut batch (`lane_batch`). With `cont_view` the 3D plan adds what the view solve keeps on the device: both halves of every state's reference (`view_refs_bytes`) and its copy of the batch (`view_ptcls_bytes`). |
| Insertion | `rec_insert_fit` tests the plane lattice against each lane's work share, using the full band in the plan and actual radius on the device. |
| Class sums (2D) | `cavg_sum_fit` tests one batch's work (the sums once more, a plane's values and its observation a particle) against each lane's work share, in the plan and where the sums open. Charge the sums resident and once more, a batch's planes, the held batch and its in-plane rows (`pftc_inpl_rows_bytes`) on the device, and the fetched sums twice on the host. |
| PCG | `rec_device_fit` checks counter overflow, one complex padded volume against the buffer limit and peak plus resident vectors against the share. Negative limits are unknown. At an exact fit leave zero cache. `plan_rec_fft` uses this predicate. Charge peak, vectors, held state operators and cache from `rec_device` size functions. |
| Reprojection | `projector_volume_fit` checks one cube and working storage beside live PCG vectors. Keep the cache and charge only the excess above the sequential PCG peak. |
| Nonuniform filter | `nu_filter_device_fit` checks one complex half spectrum and four volumes per label plus fourteen work volumes beside PCG vectors. Charge the excess above the PCG peak. |

Test the master's PCG with one device share. If it cannot fit, solve and charge on the host under
either GPU key while keeping GPU parts. If a refine3D model cube cannot fit beside an admitted PCG,
`yes` refuses and `auto` uses the host master. If no insertion layout fits, `yes` refuses and `auto`
uses CPU lanes. Refuse before dispatch with the role and requested and available bytes.

For [state assembly on resident lanes](3D/refine3D_policy.md) with several states and none selected,
charge each lane the larger of its part and `refine3D_state_demand`. Include accumulators, halves,
solutions, retained trailing chains, PCG and filter bank. Keep the master's assembly reservation for
handshakes. Keep state ownership on the original lanes. Limit concurrent assemblies to the admitted
count and, for GPU assembly, the limit from `rec_device_sharers`. On unified memory recompute the
device share for each candidate count and spread the concurrent assemblies' device charge over the admitted lanes.
Report whether the master assembles or how many lanes assemble together.

### The particle store

One store serves 2D and 3D, on the CPU and GPU routes alike: a part keeps its particles in host
memory, as cropped spectra under a crop and as raw images without one, and reads from the stacks what
it does not keep. The store changes where a particle comes from, never its value.

- It is spare memory (`DEMAND_SPARE`). A demand's host bytes include it and a part's charge leaves it
  out (`part_charge_bytes`), so no layout loses a lane to it and no node is refused for it. No particle
  count refuses a plan or stops an iteration.
- A plan counts the selected particles (state above 0), in 2D as in 3D: an unselected record is never
  read. What a lane's process holds of the project counts every record (`lane_held_bytes`, the one
  size both plans charge a lane at a pass's start).
- The plan sizes the store and the JOB carries the grant: each lane gets what the headroom leaves
  beside every charged term and the master without its cache, up to all of its part's particles
  (`grant_spare`, `store_bytes`). The lanes are the most that fit; the stores take what is left.
- The matcher takes the smaller of the grant and what its share has beyond its pass as it stands
  (`ptcl_store_budget`): its charge at the demand of the pass in hand, with what the process held at
  the pass's start and, on unified memory, the cache limit of its JOB. A part without a plan takes what
  its share has beyond its alignment context.
- A 2D pass on a sample (`nsample`) asks for room for all the selected particles of its part (`nroom`),
  the count the plan sizes the store for. Where the budget holds them, the spectra of those that sit a
  pass out stay for the next, and the part's record names them all (`nstore`). Where it does not, the
  store is that of the pass. 3D asks for no such room.
- A store too small for the pass holds the first particles that fit and the pass reads the others a
  batch at a time (`BUFFER_PART`); a batch is served from the store only when it holds every particle
  of it.
- A 2D pass that centres keeps both noise regions when both fit, and a 2D lane keeps its store over a
  stage's end; a 3D lane's store is dropped when its lanes rest.

On unified memory a lane's MLX cache is granted before its store, and both before the master's cache.
Starts of `solve3D` run side by side only where each holds all of its particles, in turn otherwise.

A refine3D part is a pass: between its parts a lane holds its particle store and nothing else of it
(`released`), which the survey's reading of the waiting lanes shows. On unified memory the master's
device steps are therefore charged beside the lanes' stores, not beside their host bytes, and its cache
takes that room. A lane that assembles keeps its host bytes, as do the lanes of the 2D and FLEX plans.
A refine3D lane's MLX cache above its floor is spare on unified memory: the plan keeps a lane with at
least `RES_CACHE_PLAN_FRAC` of its cap, an admission down to the floor, and the lane takes the limit
from its JOB. A card with
its own memory charges the cap whole. What the master holds at a survey is never above its resident
set (`host_bytes_held`): the footprint counts device memory the library gave back until the system
takes it.

Fix one part per initial lane for the run. Before each refinement iteration's sigma2 preparation,
re-estimate against current headroom. Admit at most the initial count and feed remaining parts to
free lanes. The full layout can reuse the waiting pool's memory. For a reduced wave, withhold
the survey's entire waiting pool credit once. The survey reports an aggregate, so it cannot
identify the bytes held by the inactive lanes. Use this reduced headroom for the fit, master
cache, exchange and lane shares. An admission keeps every lane that fits without its store and, for
refine3D on unified memory, with its cache at the floor, and shrinks both to the room. If one lane with an empty store does not fit, report the headroom
tested, what the lane and the master were charged and the largest term, and stop before dispatch.
Each JOB carries the route, team, host and device shares, the store's grant, admitted GPU count, batch
and cache ceiling. Parts read their store and device budgets from it and echo the allocation in their
records.

Parts hand their sums to the master through one exchange a producing pass (`simple_part_exchange`): a shared backing
the process pool keeps, or files. After the admission `choose_exchange_carrier` takes the carrier from the layout's
bytes (`exchange_bytes`). Shared memory needs resident lanes, a pass the run repeats (more than one iteration of
refine3D or refine2D, more than one round of a FLEX fit) and bytes within the room: the headroom less the master's and
the admitted lanes' charges (`exchange_room`). A planned layout can reuse a backing of the same size while the
current room holds it. Files carry the rest. A given layout uses a plan of its lanes at current headroom
(`refine3D_exchange_room`, `refine2D_exchange_room`, FLEX's plan of the given lanes without the GPU probe).
A planned layout holds the backing
once for the node (`hold_exchange`). Divide the remaining room equally among the currently admitted lanes,
round down to whole bytes and add each lane's current charge. Every admission recomputes the room from the
current headroom. The pool's backing counts as reusable, so it never displaces a lane. A pass on files gives
it back. One `PART EXCHANGE` line logs the carrier, the bytes, the room and whether the lanes are resident
and the pass repeats. A part's demand holds the slot it publishes
from (`raw_part_slot_bytes`, `contribution_slot_bytes`, FLEX's `part slot`); the 3D master's holds the two it reads,
the 2D and FLEX masters' one. On files a slot is a private mapping of the same size. What the process holds at the
survey, which the master's demand charges, leaves the backing out (`process_pool_exchange_resident`).

`reconstruct3D` with `nparts=0` plans at dispatch, after the project and command line resolve
`box_crop` and `smpd_crop`. Charge the input image batch at the stack box. Charge insertion,
accumulators, exchange slots, assembly and PCG at the reconstruction grid, including the GPU
fit checks. The service takes the layout and the lanes before partitioning, sends each worker
its allocation and resolved route, and runs even a one-part plan on the local queue. Omitted
`nparts` or an explicit one keeps the reconstruction in process.

Under `nparts=0`, `solve3D` (including the add-on and nanoparticle wrappers), `solve3D_cavgs`,
`refine3D_auto`, `refine3D_states`, `refine3D_states_cavgs` and `classify3D_refs`
preserve the original team request (including an omitted `nthr`), `mlx` and
caps for each refinement and reconstruction. Each plans independently. A cropped stage can
use the GPU even when native insertion would exceed the device share. The final reconstruction
plans at native sampling and its resource record uses the native grid. Shared-memory steps
(symmetry search, reprojection and startup power spectra) take one partition on their own
command lines and use the given team or the master's allowed cores (`plan_in_process`).
The shared-memory FLEX fit in `refine3D_states_cavgs` takes that team before dropping `nparts`.
Explicit `nparts=1` keeps the `calc_pspec` master responsible for establishing the particle halves.

`refine2D` with `nparts=0` plans as `refine3D` does (`plan_refine2D`, `apply_plan` in its distributed master,
before the sigma2 bootstrap, which takes the layout) and admits its lanes before every iteration
(`admit_refine2D`). A part is charged a pass over its share of all particles: the matcher's context with the
classes' sums, its batch, the block kernel and the shift maps of a table, and on the GPU the device terms of the
table above. The master has no step on the device. The batch on both routes is fifty particles a thread within the
buffer's budget, on the GPU also within its lane's work share. Each `solve2D` stage gets `nparts=0` with the team, route and caps as given and replans at its
box. The startup sigma2 bootstrap takes one partition (`plan_in_process`). Each `make_cavgs` master plans a CPU
pass after resolving the class count and image dimensions (`adopt_refine2D_layout`, `hand_children_layout`).
The seed averages use the working `box_crop`, including automatic scaling. Only the final averages use the
particles' native box. The estimates retain native input buffers and power spectra. A one-pass `make_cavgs`
worker needs no spare space for the matcher's particle cache. A part of a
planned 2D run reads its buffer's budget and its share of the device from its JOB as a 3D part does, and writes its
`RESOURCES` record. The master's team is every core of the allowance once the references and the bootstrap are made.

`solve2D_chunks` runs whole `solve2D` jobs side by side. On the GPU route (`chunks_side_by_side`) it runs as many
at once, of those `nchunks_in_parallel` asks for, as have a share of the device (the device over them, less the
reserve) that holds a chunk's charge with its cache and a work share that holds a batch of its class sums, and says
so where that is fewer. Each such chunk gets `ncunits`, the chunks at once, so that its share of the device and of
the host's memory count the others (`runs_side_by_side`). Chunks of several parts cannot be told of each other:
they take the GPU one at a time. Where the device holds no chunk, or `ngpus=0` or the build leaves none,
`mlx=yes` stops before a chunk starts and `mlx=auto` runs the chunks on the host. A device that does not report
its memory refuses no chunk. With `mlx=no` the GPU is not looked at.
With `nparts=0` each chunk's `solve2D` plans its own parts. A plan takes the whole node, so the chunks run one at a
time on either route, whatever `nchunks_in_parallel` asks for, and a project of another queue is refused before a
chunk starts. `hand_chunk_layout` writes the layout keys of a chunk: a given `nthr` as it is; without one the
allowed cores are divided evenly over the chunks at once, and the share is the team of a chunk without parts and the
`ncpus` of one with parts, which divides it itself. A chunk without parts on a cluster queue has its node to itself.

For stage one of `solve3D` with `nstarts>1`, `plan_refine3D_starts` puts a whole run on each lane.
Share the stage's concurrent cores under `ncpus`, using all allowed cores for `nparts=0`. Choose
the fewest lanes that finish in the fewest rounds. Divide cores evenly with at least five threads
per lane or the smaller requested `nthr`. Charge an iteration over all updated particles and assembly.
On GPU, reduce concurrency until each share holds PCG, the model cube and insertion. Run serially
if fewer than two lanes fit. For runs without parts, `ncunits` counts simultaneous runs for both
device and particle buffer shares (`runs_side_by_side`).

## Tests

- `simple_exec test=unit_parallel suite=resource_plan` covers synthetic unified and discrete
  nodes, CPU-only nodes, caps, pressure, teams, routes, admission, allocation records and master layout, and
  for 2D the device sizes, the planned layout under each key, a given team, memory pressure, admission and the
  chunks side by side.
  Run `qsys_environment` for team selection, `gpu_traffic` for device shares and cache thresholds,
  `qsys_resident` for JOB transport and `test=forked_process` for live lanes.
- Check `suite=particle_memory`, exact sizes in `unit_reconstruction` and `unit_pftc_align2D3D`,
  and final reconstruction threads in the `solve3D` stage rules of `unit_reconstruction`.
- On real runs verify every JOB echo, every measured peak against its charge, and simultaneous
  master and lane thread use against `ncpus`.
