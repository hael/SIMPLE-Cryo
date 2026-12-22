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
It checks the largest single GPU buffer and reserves 128 bytes per padded voxel for the live FFT and solve working set.
The device's sizes are the port's (`rec_device_peak_bytes`, `rec_device_resident_bytes`, `rec_device_cache_bytes` in
`simple_rec_device.f90`): the factory budgets the device by them and the resource plan charges the master's
assembly the same peak, resident vectors and cache. One test decides the fit in both places (`rec_device_fit`, on the
padded side, the share and the largest buffer): one complex padded volume within the largest buffer, the padded peak
and the resident vectors within the share, a size whose working set would overflow the byte counter refused; a
negative limit is unknown and refuses nothing. When the fit fails, the factory's setup (`plan_rec_fft`) takes the
CPU route with the bytes needed and available (`compute_route%no_room`), under `mlx=yes` as under `mlx=auto`: the
master's step alone solves on the host, the plan charges it its host PCG memory, and the parts keep the route of the
key. The fit refuses no run; a device the library refuses at its start-up trial does, under `mlx=yes`.
Before selecting the GPU it evaluates a forward and inverse transform at the requested size.

The cache holds reusable allocations. Its target is twice the live estimate. The shared budget accounts for eight native float32 volumes
and two padded real half-spectrum diagonals for one half. The cap also fits in the room the fit test leaves in the share after the peak and the resident vectors.
An exact fit permits zero cache. If capacity is unknown, the shared 256 MiB cache floor bounds the target.
At native boxes 128 and 256 with twofold padding, the targets are 4 and 32 GiB. The master logs the padded side and chosen cap in bytes; the cap is set through the master's GPU session, which puts the previous cap and default device back when it closes after the half solves. The distributed refine3D master's PCG device is its pass's (`master_gpu_pass`, the [MLX backend policy](mlx_backend_policy.md)): made once a step at the first state, lent to the assembly and kept with its session until the next iteration's reprojection model has run, then killed before the parts are dispatched.

What of the operator's finalize runs on the card: the right-hand side's inverse transform (`fold_rhs`: the packed half lattice up, the cropped volume back) and the kernel's deposition correction (`finalize_kernel`: the kernel up, its transform pair, the corrected kernel back). The packing, the deapodization and mask, the density's shell passes, the reciprocal and kernel pack, the calibration, the ML prior and the regularized half's finalize run on the host, and the solve's `load` uploads the right-hand side and kernel again. Measured on beta-galactosidase (G3, a run): the card's two steps 1.6 and 2.4 s with their transfers, the host's parts of a base half about 1.2 s, the regularized halves about 1.4 s. Moving every host part and keeping the vectors on the card until the solve could save at most about 40 % of the finalize; moving the base half alone about 26 %. Neither the finalize's host parts, a half-map device nor a holder for the solution is on the card: on the M5 a volume's transform on the host takes about 1.75 ms, so the half maps' transforms and shell sums gain nothing once their arrays cross. The solution comes back to the host after each solve (`finish`) for the writes, the checks and the diagnostics.

## Execution and diagnostics

The master drives the GPU half-maps sequentially. It offloads the RHS inverse FFT, kernel deapodization and FFTs, ML shrink, the normal operator, preconditioner and PCG vector updates.
The host retains the finalized spectra and RHS for diagnostics and replays. The shared scalar driver combines float32 x-line reductions in host double precision.
Each half's diagnostics records its actual compute route, pair scheduling and thread count.

## Validation

`simple_test_exec test=gpu_route suite=pcg_reconstruction mlx=yes` requires GPU hardware.
It checks cache bounds, FFT and operator parity, a manufactured PCG solution and production half-maps from two simulated conformers.
On the M2 Ultra with Metal, the largest relative map L2 difference across ten outputs was `1.8964e-6`.
The phantom acceptance limit is `6e-6`, about three times that measurement. The reported Blackwell run on the PCG commit measured `1.5717e-6` with the required GPU route. [Workstation handoff](../guides/blackwell_test_handoff.md)

The phantom forwards its requested `mlx` key to reconstruction and checks the recorded route for both halves of both states in the base solve and ML replay. On the M2 Ultra, `mlx=auto` selected Metal and reproduced the required route’s maximum error of `1.8964e-6`. With MLX compiled out, the same auto arm selected the CPU and all ten maps matched the CPU control exactly.

## Insertion on the device

`simple_test_exec test=gpu_route mlx=yes`, suites `insertion device` and `particle preparation`, compare the device with the reference in double precision (2.5e-5 on the right-hand side, 1.7e-5 on the weights, relative) and, where the group has no operator on the lattice, with the host's walk (6e-6 and 4e-6); with planted errors (an operator dropped, a slot off by one) that must fail. The phantom of the suite `PCG reconstruction` runs `reconstruct3D` with the insertion on the device under `mlx=yes` and holds the same `6e-6` against the CPU maps; `test_obs_without_room` holds a pass that kept one batch's observations of four against one that kept all (`2.2e-6`, measured `7.2e-7` on the M5 Ultra, with batches of two chunks).
