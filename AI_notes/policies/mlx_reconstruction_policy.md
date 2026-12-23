# MLX reconstruction policy

This policy covers the kernel PCG route in the reconstruction master for `reconstruct3D`, `refine3D` and `solve3D`.
The [MLX backend policy](mlx_backend_policy.md) describes the shared build, code boundaries and polar matching.
The [reconstruct3D policy](3D/reconstruct3D_policy.md) defines the reconstruction operator and scheduling.

## Route selection

`mlx=no` (default) runs on the CPU and skips the GPU probe. `mlx=auto` tries the GPU and logs the reason for a CPU
fallback if the build, device, memory budget or startup trial cannot support the step. `mlx=yes` requires the
MLX build and a successful GPU preflight. One check is not a reason to stop under `mlx=yes`: a card whose memory
cannot hold the master's PCG (below) leaves that solve to the host under either GPU key, so a card too small for the
final reconstruction still runs the parts. After the route is selected, an execution failure stops the run under
either GPU key. The reconstruction master opens its route with the same routine as the matching parts
(`open_gpu_route`; a budget of one part, as the master solves alone) and selects it for its own workload; the parts
of a distributed run receive the route their master chose (`yes` or `no`, the
[MLX backend policy](mlx_backend_policy.md), section 3). Atomicity-prior fits and re-solves always use the CPU.

## Kernel PCG reconstruction

Workers write raw accumulators. On the CPU route they scatter on the host; on the GPU route a worker's particles are prepared and inserted on the device and each half comes down once (the [MLX backend policy](mlx_backend_policy.md), section 11: a matcher pass's own flow, or the flow a `reconstruct3D` part, a stage start or a final reconstruction makes for itself). The master reduces them in order and computes shell statistics, support and prior coefficients.
It checks the largest single GPU buffer and reserves 128 bytes per padded voxel for the live FFT and solve working set
beside the resident vectors and, where the device keeps them, a state's operators. The allowance is held to the
library's measured peaks by a test: with the operators kept the peak lies within the peak allowance, the resident
vectors and the kept operators, without them within the allowance and the resident vectors; a lane's assembly of
one state with the nonuniform filter, whose pass peaks higher than the solve alone at some boxes, stays within
nine tenths of its charge. The peaks in the test are Metal's, 73 to 76 bytes a padded voxel without kept operators;
on CUDA the master's peak was 91 to 118 bytes, so the allowance stays at 128 (`test_pcg_measured_peaks`, `simple_resource_plan_tester.f90`; a new measurement above
a charge corrects the allowance and the test's bytes together).
The device's sizes are the port's (`rec_device_peak_bytes`, `rec_device_resident_bytes`, `rec_device_held_bytes`,
`rec_device_cache_bytes` in `simple_rec_device.f90`): the factory budgets the device by them and the resource plan
charges an assembly the same peak, resident vectors, kept operators and cache. The operators are kept by one
predicate as well (`rec_device_hold_fit`: the kept operators and the larger of the peak and what another device
takes meanwhile within the share less the resident vectors), which the device's owner (`allow_rec_hold`) and the
count of lanes that assemble at once (`rec_device_sharers`, `simple_rec_device_factory.f90`) both take. One test decides the fit in both places (`rec_device_fit`, on the
padded side, the share and the largest buffer): one complex padded volume within the largest buffer, the padded peak
and the resident vectors within the share, a size whose working set would overflow the byte counter refused; a
negative limit is unknown and refuses nothing. When the fit fails, the factory's setup (`plan_rec_fft`) takes the
CPU route with the bytes needed and available (`compute_route%no_room`), under `mlx=yes` as under `mlx=auto`: the
master's step alone solves on the host, the plan charges it its host PCG memory, and the parts keep the route of the
key. The fit refuses no run; a device the library refuses at its start-up trial does, under `mlx=yes`.
Before selecting the GPU it evaluates a forward and inverse transform at the requested size.
A distributed `refine3D`'s master makes the device anew every iteration. Once one opened at a size, the pass starts the
next trial at that size without waiting for it (`rec_proven` of `master_gpu_pass`): it still fills the buffers, but a
failure then stops the run as one of any later step does.

The cache holds reusable allocations. Its target is twice the live estimate. The shared budget accounts for eight native float32 volumes
and two padded real half-spectrum diagonals for one half. The cap also fits in the room the fit test leaves in the share after the peak and the resident vectors. A larger cap is no gain: on memory shared with the host it was measured to slow the master's step (box 364: 39 GB instead of 27 GB, 3.8 s an iteration).
An exact fit permits zero cache. If capacity is unknown, the shared 256 MiB cache floor bounds the target.
At native boxes 128 and 256 with twofold padding, the targets are 4 and 32 GiB. The master logs the padded side and chosen cap in bytes; the cap is set through the master's GPU session, which puts the previous cap and default device back when it closes after the half solves. The distributed refine3D master's PCG device is its pass's (`master_gpu_pass`, the [MLX backend policy](mlx_backend_policy.md)): made once a step at the first state, lent to the assembly and kept with its session until the next iteration's reprojection model has run, then killed before the parts are dispatched.

What of a half's operator is on the card. Its finalize runs there in two steps: the right-hand side's inverse
transform (the packed half lattice up, cropped) and the kernel's deposition correction (the kernel up, its transform
pair). The packing, the density's shell passes, the reciprocal and kernel pack, the ML prior and the regularized
half's finalize run on the host.

When the kept operators fit, the device keeps both halves' operators of a state from their finalize to their last
solve, each in a slot (`REC_HELD_SLOTS`, even and odd): the right-hand side before its support, already times the
inverse envelope (`fold_rhs_held`), the calibrated kernel (`finalize_kernel_held`), the preconditioner and the solve's
envelope (`hold_weights`). `fold_rhs_held` and `finalize_kernel_held` start their work and return, so the host's density
passes and packing run beside the card; each first waits for the one before (`settle`), and a load waits for the last,
so no two steps' big transients are live. Nothing of them comes back, and the host keeps no copy of a kept right-hand side or kernel:
the reconstructor's host routines that would read one stop (`l_dev_op`). A solve's load (`load_held`) then sends only
the soft output window, from which the device makes the support, the prior of a coupled solve and a warm start; a cold
start is made on the card. A preconditioner the host rebuilds (the prior attached, the ridges folded) goes up again
before the next load (`pre_gen`), and the ML diagnostic's two kernel sums come back as line sums
(`held_kernel_sums`). A slot is named by the token it gets with its right-hand side; a step under another token stops
the run. The fit is decided once an assembly by the owner of the budget (`allow_rec_hold`; the master's pass calls it
in `hold_rec_operators`): the kept bytes (`rec_device_held_bytes`) beside the solve's peak and, under the nonuniform
filter, beside its bank, within the room the budget has; they are on the budget while they live and are released with
the assembly, before the model's projector is fitted. A device without the room, and every assembly under the
atomicity prior (its fits and re-solves read the host's arrays), takes the stepwise route (`fold_rhs`,
`finalize_kernel`, `load`, `set_weights`), which uploads the operator at every solve; the assembly logs which it took.

An iteration's base pair under the nonuniform filter also stays on the card as the host ships it, the window times
the solution (`finish_kept`, an array holder the assembly owns), and the filter's device takes it instead of an
upload (`kept_even`, `kept_odd` of its `bank`) after three checks: the holder is this library's, of the pair's box,
and equal to the host's copy to the bit on the line through the box's centre, which is fetched for it. A holder that
fails one stops the run. The assembly releases the pair after the filter.

What comes back to the host, and why: every solution once (`finish`), for the writes, the display, the validation
and the host's diagnostics; the scalar driver's line sums; the kernel sums; from the filter the labels, the costs on
the support and the composed pair. The half maps' FSC, cFAR and mask correction are the host's, on those copies, and
the reprojection model reads the written maps: no half-map device and no model fed from the card exist.

## Execution and diagnostics

The master drives the GPU half-maps sequentially. It offloads the RHS inverse FFT, kernel deapodization and FFTs, ML shrink, the normal operator, preconditioner and PCG vector updates.
On the stepwise route the host retains the finalized spectra and RHS for diagnostics and replays; with the operators kept they stay on the card. The shared scalar driver combines float32 x-line reductions in host double precision.
Each half's diagnostics records its actual compute route, pair scheduling and thread count.

## Validation

`simple_test_exec test=gpu_route suite=pcg_reconstruction mlx=yes` requires GPU hardware.
It checks cache bounds, FFT and operator parity, a manufactured PCG solution and production half-maps from two simulated conformers.
It also solves from kept operators against the same operators loaded (the base solve, another support, the regularized solve: equal to the bit in both slots) and feeds the nonuniform filter's device the kept pair against the uploaded one (labels and costs equal to the bit; the halves swapped, one half alone and another box refused).
On the M2 Ultra with Metal, the largest relative map L2 difference across ten outputs was `1.8964e-6`.
The phantom acceptance limit is `6e-6`, about three times that measurement. The reported Blackwell run on the PCG commit measured `1.5717e-6` with the required GPU route. [Workstation handoff](../guides/blackwell_test_handoff.md)

The phantom forwards its requested `mlx` key to reconstruction and checks the recorded route for both halves of both states in the base solve and ML replay. On the M2 Ultra, `mlx=auto` selected Metal and reproduced the required route’s maximum error of `1.8964e-6`. With MLX compiled out, the same auto arm selected the CPU and all ten maps matched the CPU control exactly.

## Insertion on the device

`simple_test_exec test=gpu_route mlx=yes`, suites `insertion device` and `particle preparation`, compare the device with the reference in double precision (2.5e-5 on the right-hand side, 1.7e-5 on the weights, relative) and, where the group has no operator on the lattice, with the host's walk (6e-6 and 4e-6); with planted errors (an operator dropped, a slot off by one) that must fail. The phantom of the suite `PCG reconstruction` runs `reconstruct3D` with the insertion on the device under `mlx=yes` and holds the same `6e-6` against the CPU maps; `test_obs_without_room` holds a pass that kept one batch's observations of four against one that kept all (`2.2e-6`, measured `7.2e-7` on the M5 Ultra, with batches of two chunks).
