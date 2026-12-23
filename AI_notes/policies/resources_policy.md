# Resources policy

## Purpose and scope

The resources subsystem (`src/main/resources/`) is the one owner of every number about cores, threads, memory
shares and GPUs for distributed `refine3D` and the `refine3D` stages of `solve3D` on one node. It surveys the node,
estimates what each step needs from size functions owned beside the allocations they describe, records each
estimate beside the peak measured in the same process, and with `nparts=0` plans the run's lanes, threads, part
count and memory shares while the run goes. `refine3D` and `solve3D` are the template: the keys below mean the
same in every program that runs parts. The other programs (`refine2D`, `reconstruct3D` as a program of its own,
`make_cavgs`, the stream) already take the route and the threads from them, through the queue layer; they estimate
no part count until each has its own estimator here, one client at a time.

## The keys

Three keys lay a run out. Each is used as given, or estimated where it is left out.

- `mlx` names the route of every part of a run: `no` the CPU, `yes` the GPU, `auto` the GPU where the node has a
  usable one that holds the parts and the CPU otherwise. The default is `no` while the GPU route is developed. A
  run has parts of one kind only: they are of equal size and an iteration waits for the last one, so parts of two
  kinds run at the pace of the slower kind and cannot be balanced. The master decides the route once and hands
  every part `yes` or `no`, never `auto` (`parts_mlx_key`): under `auto` the plan's route, or without a plan one
  look of the master's own. Under `yes` a run without a usable GPU, or a part whose device refuses its pass, stops
  with the reason; a part handed `yes` by an `auto` master stops the same way.
- `nparts` above 0 is the number of parts and is used as given. `nparts=0` asks `refine3D` or `solve3D` to
  estimate it from memory, on either route; only the local backend takes it. Without `nparts` a program runs in
  shared memory.
- `nthr` above 0 is the number of threads of each part and is used as given. Absent or 0 on the local backend,
  the cores the run may use are divided evenly over the parts that run at once, and what the division leaves over
  stays unused: that every part has the same parallel performance matters more than that every core is busy. On a
  cluster backend the master does not know the nodes its parts run on, and `nthr` is what the queue is asked for.
- `ncunits` is how many of the given parts run at once, all of them when absent. With `nparts=0` the parts are
  estimated and all run at once, so the master refuses `ncunits` before it reads anything else (`check_plan_keys`).
- `ncpus` caps the cores of the whole run, master and parts together; absent or 0, every processor the process
  may run on.
- `ngpus` caps the GPUs; absent, every usable one; 0, none, so that `mlx=yes` stops and `mlx=auto` takes the CPU.
  Under `mlx=no` the GPU is never looked at.

Who applies them: the queue layer (`qsys_env`) makes the lanes of a run with `nparts` given, as many as its parts
run at once, each of `nthr` threads or of the divided cores, and writes the lane's threads and the run's `mlx` into
every part's command line. A program that fixes its parts' threads itself (the one thread of `scale_project`'s
parts, a caller that passes `qsys_nthr`) keeps them. A parent that writes a child's command line passes the
threads that were given, or `nthr=0` with its `ncpus` for a count that was left out, so that the child divides
the cores as its parent did (`final_rec_layout`, the final reconstruction). With `nparts=0` the planned layout
below makes the lanes instead. With `nparts` given the plan
decides nothing: the survey (without looking at the GPU), the estimates and the records run, and no estimate stops
or shrinks a layout the command line gave. The survey's record looks at the GPU only where the plan did.

The master's layout has one owner on both paths, `simple_master_layout.f90`. A distributed master and its parts
compute in turn, so the master's team is every core of the allowance (`master_threads`: the processors the process
may run on, under `ncpus`), the number a plan gives its master; its reconstruction phase takes that team up to 32
threads (`rec3D_master_nthr`), and the view sampling before `solve3D`'s first stage takes it too. A process's
particle buffer is its lane's host share under a plan, otherwise half the memory a cluster queue grants each task
(`job_memory_per_task`), otherwise the node's physical memory over twice the processes it runs
(`ptcl_buffer_share`). Under a crop it holds the particles' spectra, on both routes, and a lane is charged them while
it assembles a state too, since it keeps them between its parts. No strategy, builder or commander decides the master's threads or a buffer by the queue's
name; the caps `flex_tree` puts on a whole run (`tree_cores`, `tree_memcap`) still read it.

A part's share of the device is one rule on both paths (`gpu_budget`): the device over the parts that run at once, less the runtime's reserve.

## The parts

| Type or module | What it owns |
| --- | --- |
| `node` (`simple_node.f90`) | the survey: processors, core kinds, physical memory, memory in use, the process's own footprint, what its waiting resident lanes hold, the cgroup v2 headroom on Linux, and the GPU when asked (`gpu_device`: usable, memory, largest buffer, whether it shares host memory) |
| `allowance` (`simple_node.f90`) | the node under `ncpus` and `ngpus`: host memory is the headroom (free memory, or less under a cgroup limit, plus the process's own footprint and its waiting lanes', which its next parts use again) less 10 % of physical memory |
| `demand` (`simple_resource_demand.f90`) | what one process of one role needs: named host and device terms, each fixed, per batch particle or per thread |
| `simple_refine3D_demand.f90` | the estimators of a part's iteration, the master's iteration and the native final; `plan_refine3D`, `admit_refine3D`, and `plan_children` (`solve3D`'s children, charged a reconstruction at the particles' box), `plan_refine3D_starts` (its stage-1 starts, whole runs side by side) |
| `resource_plan` (`simple_resource_plan.f90`) | the decisions, made by pure type-bound procedures from an allowance and demands |
| `allocation_record` (`simple_allocation_record.f90`) | a part's allocation as text, carried in its resident lane's JOB and read back by the part |
| `simple_resource_records.f90` | the `RESOURCES` bench records |
| `qsys_lanes` (`src/utils/qsys/simple_qsys_lanes.f90`) | the lane table: plain data the resident lanes start from and the controller sends parts to; it knows no GPU, matcher or memory |
| the process's pool (`src/utils/qsys/simple_qsys_process_pool.f90`) | the resident lanes themselves: one pool per process, borrowed by every `qsys_env` and stopped by the programs' ends. A lane keeps its process id from its start to that end; a layout with more lanes starts the missing ones, one with fewer leaves the others idle, and at a run's end (`rest`) each lane drops the particle spectra it kept and gives its freed heap back |

Constants are in `src/defs/simple_defs_resources.f90`: the reserve of 10 % of host memory, the safety factors
per role, the headroom of 1.05 on them, one part per lane, and the least threads of a lane's team where `nthr` is
not given (five). What a part's runtime takes of the device beside its arrays has one owner, `gpu_runtime_reserve`
in `simple_gpu_budget.f90`: 4 GiB where the device's memory is the host's, 1 GiB on a card with its own memory;
the plan and a part's budget both use it. No constant caps the GPU lanes: device memory does. A machine whose GPU
is measured to saturate at fewer lanes than its memory holds gets one cap on the GPU lanes, nothing else.

## Sizes stay beside their allocations

A step's estimate only adds sizes up. Every size is a function in the module that allocates what it describes
(`reconstructor_accum_bytes`, `polarft_refs_bytes`, `imgbatch_bytes`, `shiftmap_work_bytes`, ...), tested against
the bytes that module really allocates, at two sizes; where the allocation is a local or a buffer of another
language, the allocation uses the same function or the tester checks the closed form against the allocation
statement. A change of an allocation and of its size is one edit. A part whose particles are prepared and inserted
on the GPU (`refine3D_part_demand`, `l_card`) has no host walk, planes or records: the host term is the half
lattice that comes down, the device terms the insertion's work (`rec_insert_work_bytes`: three grids of the half lattice's blocks the planes' sphere reaches, `rec_insert_blocks`, the same blocks the device opens and the size its work share is tested against) and, inside the resident
bytes the part reports, the observations it kept. A new client adds its estimator next to
`simple_refine3D_demand.f90`, built from such functions, never from expressions of its own.

## Kinds of measurement and the records

Every estimate is written beside its measured value, and every measured value names its kind:

- a part: on Linux the resident-set peak of its pass (a resident lane runs many passes), measured over a span
  (`mem_span_begin`, `mem_span_end`) with `memreport` on or off; elsewhere the lifetime footprint high-water mark
  of its process under `memreport=yes`;
- the master: on Linux the resident-set peak over its iteration's span; elsewhere the largest interval peak of its
  iteration's phases under `memreport=yes`, each phase closed by a boundary marker;
- the native final: its interval peak, the same way;
- the GPU: MLX's allocator peak and the size of its cache of freed buffers, as the devices note them; for the
  master, the larger peak of the iteration's reprojection model and assembly (each device resets the peak when it
  is made) and the assembly's cache. The native final's record keeps -1: its assembly runs behind a commander and
  its own `REC_ASSEMBLE` record holds the peak.

A value that was not measured is -1 with the kind `missing`; a gate that needs it is unverified, never passed. On
macOS the footprint counts MLX's buffers and keeps freed memory, so a footprint is compared with the host and
device terms together, and a later phase's peak includes what an earlier phase freed. The records are
`BENCH/RESOURCES_BENCH.txt` (the survey, the plan of each iteration, the master and the native final),
`BENCH/RESOURCES_BENCH_PART<n>.txt` (each part, with the allocation it read) and
`BENCH/RESOURCES_STATE_BENCH_PART<s>.txt` (state s as a lane assembled it: the state's demand beside the
assembly's interval peak and its pass's MLX peak and cache; the master's record of such an iteration charges no
assembly). Each holds the terms, the estimate,
the safety factor, the charged estimate, the measured value and its kind, their ratio and the largest term.

## The safety factor

S of a role is the largest measured/estimated ratio over a measurement block's verified records, times 1.05,
at least 1.0. The plan charges S times the estimate. An S above 1.5 means a missing term: find it, give it a size
function beside its allocation, and remeasure; never raise S instead.

## The planned layout

- The route comes first, from `mlx`. `no`: CPU lanes. `yes`: GPU lanes, and no plan where the allowance has no
  usable GPU or the device does not hold one part. `auto`: GPU lanes where the allowance has a GPU that holds at
  least one part, CPU lanes otherwise. Every lane of a plan is of that one kind.
- The lanes are as many as the charged memory holds: at most one per `nthr` cores where `nthr` is given, one per
  five cores otherwise (one lane on a smaller node). `plan_refine3D` tries that many first and one fewer while the
  charged estimates exceed the headroom or the device, with the demands made anew at each count's team and
  particles per part.
- Every lane has the same team: `nthr` where given, the cores divided evenly over the lanes otherwise, the
  remainder unused. No lane is pinned: the lanes start unmasked and the operating system spreads their threads, so
  that no lane runs on shared physical cores while another has cores to itself (consecutive CPU blocks did that
  where the hyperthread siblings are numbered after all physical cores; measured 2026-12-16,
  `AI_notes/notes/planned/local_backend_resident.md`).
- The master reserves no cores. It and the lanes compute in turn (reprojection and assembly on the master, the
  matching and the gridding in the parts), so each has every core of the allowance; the master's memory stays
  charged while the parts run.
- A GPU lane's device share (the device over the lanes, less the runtime's reserve) must hold its charged device
  demand and its MLX cache limit (`gpu_cache_cap`: one more working set of its device demand); on shared memory both
  are charged to the host as well. The device demand (`gpu_part_device`) is what the matching device holds
  resident (`match_resident_bytes`), the work a match puts in flight with every chunk of the screen in flight
  (`match_work_bytes`) and, with the particles on the device, a held batch per particle (`ptcl_prep_held_bytes`
  through `pftc_match_flight_bytes`), each from the parameters through the size functions the devices size
  themselves by. The match's work is charged up to the work share's cap and no further (`gpu_work_charge`): the
  device takes chunks out of flight until the work is within its share. The cap is a bound on that charge, never
  its estimate: a match below it is charged its own work. A part's `RESOURCES` record charges the same routine beside
  its measurement. The master's PCG device is charged its peak, its resident vectors, a state's kept operators and the
  cache it may keep until released, by the port's functions (`rec_device_peak_bytes`, `rec_device_resident_bytes`,
  `rec_device_held_bytes`, `rec_device_cache_bytes`).
  Where the device or the headroom does not hold them, the plan has fewer lanes with larger teams.
- Where the lanes may assemble the run's states (several states, none selected, resident lanes; the
  [refine3D policy](3D/refine3D_policy.md), "The states on their lanes"; `plan_refine3D(params, l_lanes, plan)`), a
  lane is charged the larger of its part and a state's assembly (`refine3D_state_demand`: one state's accumulators,
  halves and solutions, the trailing chains of the states the lane keeps, which its part's charge holds too, and on
  the GPU the PCG's device terms and the filter's bank). The master stays charged its own assembly: an iteration
  with a handshake of the assembly is still the master's. The lanes that assemble at once are the count of
  `rec_device_sharers` on the allowance's device, and every lane with a state on the host. On shared memory a lane's
  assembly is charged its device demand up to its share among that count, spread evenly over the lanes
  (`resource_plan%charges`). Admission charges the same, and the plan's line ends with who assembles
  (`assembly by the master`, `assembly on <k> lane(s) at once`).
- *One fit test from the plan to the device.* Where a device tests a size at its setup, the plan calls the same
  predicate on the same plain numbers: the PCG's (`rec_device_fit`: the padded peak and the resident vectors within
  the share, one complex padded volume within the largest buffer, the room left for the cache, zero at an exact
  fit; a limit below zero is unknown and refuses nothing; a working set the byte counter cannot hold is refused
  before it wraps), which `plan_rec_fft` takes at the device's setup and the plan takes for the master's step on
  the device alone (the device less the runtime's reserve, the allowance's largest buffer); and the insertion's
  (`rec_insert_fit`: the lattice of planes of the needed radius within the work share), which the insertion device
  takes at its radius and the plan at the full band of the part's box, each lane count's work share as its budget
  makes it; and the reprojection model's cube on the card (`projector_volume_fit`: one cube within the largest
  buffer, its working set within the share less the PCG's resident vectors, which live on in the master's pass),
  which the pass takes before it makes the projector and the plan takes for a refine3D master after the PCG's. The
  master's device charge adds the cube only beyond the PCG's peak (`model cube beyond the PCG peak`): the two peaks
  follow each other while the resident vectors and the kept cache stay. The nonuniform filter's bank on the card
  (`nu_filter_device_fit`: one complex half spectrum within the largest buffer, four volumes a label and fourteen
  working volumes within the share less the PCG's resident vectors) is fitted by the pass and charged the same way
  (`NU bank beyond the PCG peak`). A master whose PCG does not fit solves on the host under either key and is
  charged its host vectors, while its parts keep the GPU: a card too small for the native final still runs them.
  Under `yes` a plan whose refine3D master's model cube does not fit beside the PCG, or whose lanes' insertion
  fails, is refused before any part starts, with the role and the requested and available bytes; under `auto` that
  master solves on the host, and lanes whose insertion does not fit at any count take the CPU route.
  The charges of a plan and of each admission are one evaluation (`resource_plan%charges`): a lane's host bytes, on
  the GPU with its device demand and cache limit where the memory is shared, and the master's host bytes with its
  device steps where the memory is shared, at the start and at every admission.
- The part count is one per lane admitted at the start, fixed for the run (a `solve3D` stage is one run). More
  parts than lanes, handed out as lanes free, wait for lanes that stay resident
  (`AI_notes/notes/completed/qsys_resident_lanes.md`).
- Before each iteration's sigma2 preparation the plan re-estimates the iteration against the node's headroom
  now and admits as many lanes as fit, never more than at the start; the controller starts parts only on admitted
  lanes. An iteration that admits none stops with the charged estimates, the headroom and the largest term.
- When the controller sends a part to a lane, the part's JOB carries the run's allocation record as text (every
  lane has the same): whether the run is on the GPU, threads, host and device shares, GPU lanes admitted, batch and
  MLX cache limit. The part reads it
  from its JOB: its particle buffer budget is the host share, its GPU
  budget divides the card by the GPU lanes admitted and caps MLX's cache at the limit, and its `RESOURCES` record
  echoes the record. A part's route is the `mlx` of its job description, which the master sets for the run: `yes`
  where the plan is on the GPU, `no` where it is on the CPU.
- `solve3D` with `nparts=0` gives each `refine3D` stage `nparts=0` with the caller's `nthr`, `mlx` and caps, so
  each stage plans itself. The children that do not plan (symmetry search, reconstructions, reprojection, the
  native final) take one layout on the route of `mlx` under the caps, made when the master starts
  (`plan_children`): a part is charged a reconstruction of its particles at the particles' box (its image batch,
  the half accumulator, and on the GPU the half lattice that comes down and the insertion's work), the master the
  native final's assembly. Not a `refine3D` iteration at the native box, which would refuse a large set that a
  layout given by hand runs. Charging nothing gave one lane per team: on a card of 47.8 GiB, 22 parts whose work
  shares could not hold the insertion at box 240.
- The stage-1 starts of `solve3D` (`nstarts > 1`) are whole runs without parts, one a lane
  (`plan_refine3D_starts`). They share the cores the stage's layout would take (`nthr` for each part at once, every
  core with `nparts=0`), under `ncpus`: as many at once as end in the fewest rounds, and the fewest such lanes, each
  with an even team of at least five threads or the given `nthr`. A lane is charged an iteration over all updated
  particles and the assembly. On the GPU its share of the card must hold the PCG, the model cube and the insertion;
  a count whose shares do not is passed over for a smaller one. Under two at once there is no such plan and the
  starts run in turn. A run without parts takes `ncunits` as the number of runs beside it, for its share of the card
  and of the particle buffer's memory (`runs_side_by_side`).

## Tests

- `simple_test_exec test=unit_parallel suite=resource_plan`: the survey, the even division of the cores, the
  demand, the planner on synthetic nodes (the M5, a 96-core workstation with a 47.8 GiB card and with one of 16
  GiB, a 16-core Linux box without GPU, each also capped to eight cores, without the GPU and with half its memory
  in use), a team given by `nthr`, each value of `mlx` on a workstation with a card that holds parts, one that
  holds none and no card, admission, the lane table and the allocation records its lanes carry, and the master's
  layout (`master_threads` under `ncpus`, `ptcl_buffer_share` on each of its three paths). `suite=qsys_environment` checks the threads of the command line's lanes
  with and without `nthr`, `suite=gpu_traffic` a part's share of the device under both reserves, and
  `suite=qsys_resident` a record carried in a JOB frame and the command line's even table; `test=forked_process`
  runs real lanes. The thread count a final reconstruction is handed is checked with the `solve3D` stage rules
  (`test=unit_reconstruction`).
- `suite=particle_memory`, and the exact size tests beside their owners (`unit_reconstruction`,
  `unit_pftc_align2D3D`).
- On a real run, every part's echoed allocation equals its lane's record in the master's table, no verified record is above its
  charged estimate, and each iteration's master team plus its admitted lanes' threads stays within `ncpus`.
