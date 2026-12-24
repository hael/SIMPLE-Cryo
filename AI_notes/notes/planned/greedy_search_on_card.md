# The exhaustive search with shifts on the card

2026-12-23. `refine=greedy` with shifts and `mlx=yes`: `refine3D_auto`'s registration pass over all particles, and the
passes that catch up particles no stage updated.

## Contract

- A `greedy` pass over particles with `objfun=euclid`, shifts on and `shift_sigma > 0` is searched on the card for any
  number of states; its particles are prepared, their residuals made and their observations inserted there.
- Each particle takes the pose of the least loss among every reference at the stored shift and the fitted pairs. Nothing
  is drawn, so the result depends on no seed, batch or part.
- The committed pose carries no prior width of its shift: a particle not yet centred stays so, and the next search takes
  it over the disk.
- `mlx=no`, `objfun=cc`, `shift_sigma=0`, class averages and the other classic searches are not changed. Where the device
  refuses the references under `mlx=auto`, the pass runs on the host.

## Why

The registration pass took 33.9 s of a 169 s `refine3D_auto` on TRPV1 (35,504 particles): 22 to 24 s of it the search on
the host, the particles prepared twice. The card already had every step of the search.

## As built

`matcher_gpu_pass` (`l_poses`): `load_rows` loads the references with the lattices of shifts, `score_rows` gives each
particle its lattice and matches the batch, `keep_poses` keeps the best pose a particle; `strategy3D_greedy` commits it.
No kernel changed. The [refine3D policy](../../policies/3D/refine3D_policy.md), section 8, has the contract.

## Validation

M5 Max, Release, base `772e370e9` with the climb's preparation on the card in both builds; 3 parts.

*Registration pass of `refine3D_auto`, TRPV1* (35,504 particles, 1,000 directions, 10 threads a part, one run a seed;
the seed 1 CPU run's later iterations were slower than its twin's, so its whole time is not a clean comparison):

| | seed 1, CPU search | seed 1, card | seed 2, CPU search | seed 2, card |
| --- | --- | --- | --- | --- |
| pass (s) | 33.9 | 9.5 | 33.0 | 9.4 |
| whole run (s) | 169.0 | 123.7 | 150.4 | 124.3 |
| first iteration at 4.51 A or better, FSC=0.143 | 4 | 3 | 4 | 3 |
| final corrected FSC=0.143 (A) | 4.09 | 4.09 | 4.09 | 4.09 |

*The centring state after the pass.* The first form recorded the card's posterior widths, as the tables do. Its runs fell
behind from iteration 3 and stayed there, although the pass itself gave the better map. Mean half-map FSC over the
shells between 4 and 8 A (iteration 1 is the pass), the variants made with switches in a scratch copy:

| | it. 1, seeds 1 / 2 | it. 3 | it. 9 |
| --- | --- | --- | --- |
| CPU search | 0.120 / 0.121 | 0.244 / 0.242 | 0.321 / 0.322 |
| card, widths recorded (the first form) | 0.135 / 0.135 | 0.228 / 0.230 | 0.303 / 0.310 |
| card, every particle left not yet centred | 0.135 / 0.135 | 0.248 / 0.248 | 0.316 / 0.321 |
| CPU search, no particle left so | 0.121 / 0.120 | 0.239 / 0.233 | 0.318 / 0.317 |
| CPU search, every particle left so | 0.121 / 0.120 | 0.248 / 0.239 | 0.318 / 0.318 |
| CPU search, ten fits a particle (seed 1) | 0.133 | 0.236 | 0.318 |
| card, pools at the physical temperature (seed 1) | 0.134 | 0.236 | 0.301 |
| **card, as built** | 0.135 / 0.135 | 0.252 / 0.250 | 0.312 / 0.320 |

The CPU search fits one cell; where that fit loses to the best score at the stored shift the particle keeps its shift and
stays not yet centred, which left 12,517 of the 25,000 particles of iteration 2 to the disk. The first form left 170. The
pass finds its shifts at 6.6 A and iteration 2 searches at 5.0 A, so a shift taken as settled by the pass holds the next
search in its window. Why the wider search under the prior gains as much as it does was not taken further.

The pools at the minimum of twice the refined count, against pools of 99 % of the posterior: the same scores to 1e-6 nats
in the mean and the same time over one pass on both proteins, so the kernel was left alone.

*Catch-up pass of `solve3D`, streptavidin* (`nsample=60`, so that about 4,000 of 6,821 particles are left; 5,000
directions, 5 threads a part, the two runs side by side): 54.9 s on the CPU for 3,797 particles, 0.94 s on the card for
4,049. Every particle is covered in both; final corrected FSC=0.143 at 4.29 A in both.

*One pass from the same start, CPU route (`mlx=no`) against the card*, scores as log values:

| | streptavidin (6,821) | TRPV1 (35,504) |
| --- | --- | --- |
| mean score, card minus CPU (nats) | 1.8e-4 | 2.4e-4 |
| card better by more than 1e-4 | 40.3 % | 43.4 % |
| card worse by more than 1e-4 | 4.1 % | 2.4 % |
| same direction | 93.2 % | 83.9 % |
| shifts more than 0.5 px apart | 2.7 % | 27.9 % |
| resolution of the pass, FSC=0.143 (A) | 3.12 both | 6.77 both |

*Unchanged:* a `greedy` pass with `mlx=no` on streptavidin at one thread a part is byte for byte the old build's
(orientations, maps, sigma2); so are the three-state climb with `mlx=no` and with shifts under `mlx=yes`
(101 payloads each).

*Tests:* `unit_pftc_align2D3D suite=refine3d_in_plane_state` holds the poses of the stand-in and the GPU to the host's
scores and to planted poses. A shift of the wrong sign and a search that takes the first fitted pair each fail it. On
the disk, whose screen reads half the band, 7 of 91 planted shifts are missed on the fixture; none of those poses
scores worse than its reference at the stored shift. `test_greedy_commits_card_pose` holds the committed pose and the
centring state it leaves; a recorded width of zero fails it. The fast gate passes in Release, Debug and
without MLX; `gpu_route` and `lib_polar_matching` pass with `mlx=yes`.

Not run: CUDA hardware, Linux.
