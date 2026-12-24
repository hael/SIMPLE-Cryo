# The climb's particles on the card for several states

2026-12-23. Stages 1 and 2 of `solve3D` with `nstates > 1` and `mlx=yes`: `refine=shc` without shifts.

## Contract

- A classic climb over several states whose scores come from the card (`l_rows`) and that searches no shifts
  (`trs=0`) prepares its particles on the card, makes their residuals there and inserts the observations it kept there.
- With shifts the particles are prepared on the host as before: the shift search reads their transforms there.
- Where the device refuses the references under `mlx=auto`, preparation and insertion go back to the host.
- One state, `mlx=no`, and the later stages are not changed.

## Why

The host prepared every particle for the search, and the reconstruction read and prepared it again on the card: 0.31
and 0.50 s of the 1.41 s of a part's iteration in stage 1. The climb reads nothing of a particle but its row.

## As built

`matcher_gpu_pass%new` loads the particles' devices for such a pass, `load_rows` drops them on a refusal, and
`prepare_references` sends the residuals to the card. The rest is the flow of the later stages
([MLX backend policy](../../policies/mlx_backend_policy.md), section 11).

## Validation

- `unit_pftc_align2D3D suite=refine3d_in_plane_state`: the rows of particles held on the card are those of the same
  particles handed over (1.7e-7 nats; a planted 1 % in their powers fails).
- To the byte the base's (`772e370e9`), one thread: one state on the card (142 payloads), a three-state climb with
  `mlx=no` (113) and one with `mlx=yes` and shifts (113).
- The fast gate in Release, Debug and without MLX, the area's suites, `gpu_route` and `lib_polar_matching` on the card.
- Three-state `solve3D` of P2_05 (`nparts=3 ncunits=3 nthr=10`, M5 Ultra), whole runs:

| Run | Stages 1 and 2 (s) | Stages 3 to 5 (s) | Whole run (s) | Labels right |
| --- | --- | --- | --- | --- |
| Base, seeds 1, 2, 3, morning | 100.9, 100.6, 97.3 | 251.9, 269.5, 264.7 | 376.2, 393.9, 390.1 | 0.849, 0.853, 0.843 |
| Base, seed 1 again, afternoon | 102.6 | 274.5 | 400.7 | 0.854 |
| This change, seeds 1, 2, 3, afternoon | 82.3, 90.1, 93.2 | 266.3, 284.8, 283.0 | 374.9, 399.8, 401.0 | 0.865, 0.852, 0.863 |

Stages 1 and 2 are 12 % shorter in the mean (100.4 to 88.5 s); every run of the change is below every run of the base.
The whole runs do not show it: in the afternoon the system's media analysis took about two cores, and stages 3 to 5,
whose code is the same, were slower in both builds. The one pair measured back to back is 400.7 and 374.9 s. A part's
iteration takes 0.99 to 1.07 s for 1.41 in stage 1 and 1.24 to 1.42 s for 1.73 in stage 2. The states' resolutions are
6.0 to 6.1 A.

Not run: Linux and an NVIDIA card.
