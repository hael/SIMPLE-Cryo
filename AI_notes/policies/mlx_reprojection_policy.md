# MLX reprojection policy

This policy covers the GPU route of the polar projection in the reprojection model that `refine3D` and `solve3D`
make once an iteration (the *model*: the polar sections of every reference direction, both halves, written for
the matching parts). The [MLX backend policy](mlx_backend_policy.md) describes the shared build, the key, the seam
and polar matching; the [MLX reconstruction policy](mlx_reconstruction_policy.md) the PCG master.

## Route selection

`mlx=no` (default) projects with the host's loop and makes no call of the GPU library. `mlx=auto` tries the GPU
and logs the reason for a CPU fallback. `mlx=yes` requires the GPU: a build without MLX, a node without a usable
GPU or custom kernels, or a device that cannot be made stops the run. After the route is selected, a failure of
the device stops the run under either GPU key.

The refine3D strategy selects the route once a model: shared memory through `open_model_projector` in
`simple_refine3D_strategy.f90`, the distributed master through its pass (`master_gpu_pass%lend_projector`, the
[MLX backend policy](mlx_backend_policy.md)). Shared memory logs `>>> REPROJECTION COMPUTE ROUTE <route and reason>`
and, on the GPU route, `>>> REPROJECTION DEVICE <banks, bytes and seconds>` after the model. The distributed
master's iteration log has the key in its SETTINGS block (`MLX GPU ROUTE`) and a route line only where a step fell
back to the host (`master_gpu_pass%log_fallback`, once a pass); its devices' transfers are in the assembly's record.
Only these two entries hand a device down.
The pose students and the testers that make a model project on the host under any key, and a Cartesian pass
makes no polar model.

## What runs where

The host reads and filters each reference volume and brings it back to real space. On the host route it pads,
transforms and expands it (`pad_fft`, `expand_cmat`) and interpolates. Handed a device, the model sends the real
volume instead (`vol2ref_pfts_device`, `fproject_polar_batch_device`, `device%project_volume`): the device embeds it
centred in the twice padded box and shifts its centre to the origin (`mlx_pad`, `mlx_fftshift`), transforms it with
the forward norm (the host's scale by the padded box's voxel count), and gathers the expanded cube from the full
complex spectrum (`mlx_fftn`, `mlx_take`). The first axis wraps over -padded/2:padded/2 and the others over
-padded/2:padded/2-1. On this symmetric expanded grid reversing all three axes gives the Friedel mate, even
at the rim. The device averages each value with its mate's conjugate before interpolation. This preserves
the exact transform of a real volume and reduces the asymmetric part of the float32 rounding error.
The earlier M5 Ultra measurements were 5.0e-7 to 5.9e-7 with the half transform.
The tests hold the cube to the transform's rounding
bound (`ref_cube_rounding_bound`: one unit roundoff for each of the log2 levels of the padded box's points, 1.3e-6 to
1.5e-6 at padded boxes of 176 to 324), which no measurement of the device sets. `project`, from a cube the host made, stays for the
host's tests and the device's trial. The host then fills
the mirrored half of the directions and writes the model. The host loop is the definition. The device's kernel is
its arithmetic in float32: the window's polynomial from the same fifteen literals, rounding of a coordinate as
`nint` does, each axis normalized by its own sum, the 27 terms added in the host's order. Only the default
interpolation window has a device form; the factory refuses another.

The real volume of a half (or, through `project`, the host's expanded volume) is sent once, the directions
are projected in tiles whose bank takes at most 256 MiB on the device, and each tile is fetched and copied into
the calculator's bank. Before the upload the host checks that every sample's window lies inside the expanded
volume, since the kernel has no bounds test; a cube above the device's largest buffer is refused, and both entries
fit the cube's working set. `projector_volume_bytes` charges the real input, padded box and
three centring rolls. It reserves seven complex FFT boxes for the cast, two intermediate transforms,
two stride-one copies, spectrum and normalization. It includes both partial gathers, two int32
selectors and seven expanded complex cubes for the gather, reversal, conjugation, sum, half-scaled
result, real and imaginary parts together and their stack. Count these without buffer reuse and
check the reservation against the measured peak after building the cube. `test_model_cube_fit` also retains the M5 Ultra
peaks measured with the earlier half-spectrum build as lower bounds. The distributed master
compares the estimate to the share less the PCG's resident vectors. The shared-memory run compares
it to the share (`projector_volume_fit` in `open_model_projector`). A cube without room causes
fallback under `auto` and a stop under `yes` before the model. The device is killed and MLX's cache cleared
after every model, so nothing of it is alive while the parts match or the PCG master solves. The model's GPU session (`open_model_projector` to `close_model_projector`) holds the GPU as the default
device while the device lives and puts the default in effect before it back after the device's kill.

## Code

| File | Role |
| --- | --- |
| `src/main/image/simple_projector_device.f90` | the port: `project`, `describe`, `kill` in plain arrays; the tile's bytes |
| `src/main/image/simple_projector_device_factory.f90` | makes the device or says why not; the one file of the class that tests `USE_MLX` |
| `src/main/image/mlx/simple_projector_device_mlx.f90` | the device: one kernel text with a short prefix a back end (Metal, CUDA) |
| `src/main/image/simple_projector_device_tester.f90` | the tests below |

The seam's rules are section 4 of the backend policy; `scripts/simple_check.py mlx_seam` holds them.

## Validation

`simple_test_exec test=gpu_route suite=projector_device mlx=yes` requires GPU hardware. On models of a
refinement's small, middle and large sizes (500 to 5,000 directions) it holds:

- a device's sample within 5.8e-5 of the host loop's, in units of eight times the sum of the sample's 27 absolute
  terms (measured on the M5 Ultra: 3.5e-7);
- at a *tie* (a rotated coordinate within 1e-4 of a half-integer, where float32 rounding may take either adjacent
  window) the same bound against the double-precision sum over the nearer window; ties are under 0.5 % of the
  samples (measured: 0.06 %);
- the same bits from a second projection and from tiles of other sizes; one state and two; mirrored and not;
- each refusal with its reason and the bank untouched: another window, a sample beyond the volume, a volume above
  the largest buffer, a bank too small;
- MLX's active memory zero after the device's kill.

Without MLX the suite checks the factory's refusal and the host loop against the double-precision sum. With the
key off the model is byte for byte the CPU route's.

## What was measured

On the M5 Ultra, beta-galactosidase (bgal) and streptavidin (strep), `solve3D` at seed 1 with 3 parts of 10
threads and `mlx=yes`, 2026-12-11. *Model seconds* are the master's record line `refine3D reprojection model`
summed over a run's iterations; the CPU projection's runs are of the commit before the device. The same record's
split lines (`refine3D model setup`, `read and filter`, `pad and transform`, `expand`, `project`, `polar write`,
`Cartesian write`) divide it by step.

| | bgal, CPU projection | bgal, device | strep, CPU projection | strep, device |
| --- | --- | --- | --- | --- |
| model seconds a run | 25.15 and 30.71 | 12.90 and 13.30 | 9.22 and 10.17 | 6.18 |
| models a run | 94 and 99 | 92 and 94 | 98 and 102 | 88 |
| of which the device's uploads and fetches, kernels, host copies | | 1.4, 0.7, 0.1 | | 0.6, 0.35, 0.07 |
| final resolution at FSC 0.143, Å | 4.03 twice | 4.03 and 3.93 | 3.12 and 3.05 | 3.12 |

Every model of the three device runs took the GPU route. The host loop's projection was 20.9 s of a bgal run and
3.9 s of a strep run; the device does it in 2.2 and 1.0 s. What remains of the model is the host's: reading and
filtering the volumes, the padded transform and its expansion, the mirrored half and the write. A bank of bgal's
largest model (5,000 directions, 448 MB) takes 0.07 s on the device against 0.42 s on thirty host threads; at the
smallest model the two cost the same.

## Not validated

The kernel's CUDA text is written by the polar device's rules and has not been run on a card.
