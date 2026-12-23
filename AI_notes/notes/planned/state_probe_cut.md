# A first search for every state, the rest for the states not far behind

2026-12-23. The dense probability table over several states (`refine=prob`, `nstates > 1`), on the CPU and the GPU
route. On by default, without a key (the maintainer's decision of 2026-12-23).

## Contract

- Every active state's references are scored as before; the row and its draws do not change.
- Each state's *probe*, its best references of the pool at the stored shift, is searched over shift and rotation
  first: `pftc_state_probe`, 16 a state for two states, 10 for three, 8 from four on.
- A state whose probe's least loss lies more than `PFTC_STATE_CUT_NATS` (1000) nats at the physical temperature of the
  screen's band behind the best state's gets no more of the search (`pftc_states_behind`). It keeps its row and its
  refined pairs come from the probe. Every other state gets the rest of its share of the pool.
- Nothing is carried from one iteration to the next. One state is byte for byte what it was. The neighbourhood table
  (`prob_neigh`) is not changed.
- This relaxes the ruling of 2026-11-04 (every state the same number of attempts,
  [the state draw](../completed/multistate_posterior_state_draw.md), section 4.2) to the same first search.

## Why

On the three-state set P2_05 (80,000 particles, box 128, M5, three lanes) the search over shift and rotation takes 71
to 73 % of the table's time on the card in stages 4 and 5. The first scoring cannot replace it for choosing the state:
the search changes the winning state of 7.8 % of the particles in iterations 41 to 48 and of 0.2 to 1.2 % later.
A probe can. With 8 pairs a state and the margin above (recorded as 320 nats at the draw's `beta` of 0.3), the share of
particles whose final winner would have been cut, by blocks of eight iterations from 41 on:

| Iterations | 41-48 | 49-56 | 57-64 | 65-72 | 73-80 | 81-end |
| --- | --- | --- | --- | --- | --- | --- |
| Winner cut (%) | 0.048 | 0.002 | 0.002 | 0 | 0.006 | 0.055 |
| States searched further, of 3 | 1.65 | 1.32 | 1.24 | 1.21 | 1.12 | 1.02 |

Two identical runs differ in the state of 14 to 16 % of the particles. These numbers are of one run, measured with a
margin in the draw's nats; the code's margin is in physical nats, so in the last iterations, where `beta` is 1, it is
about three times wider than the one measured.

## As built

- The rule and its two constants: `simple_pftc_device.f90`, `simple_defs_pftc.f90`; the margin a component of the table
  (`eul_prob_tab%state_cut`), read by both routes.
- CPU: `joint_inpl_screen` (`simple_eul_prob_fill.f90`), in the last screen of a particle.
- GPU: `simple_pftc_match_device_mlx.f90`. One graph a chunk: the probes' screen, `CUT_SRC`, the second screen, the best
  pairs and the fits on the joined records. Nothing waits for the host. The planned memory of a three-state match with
  every chunk in flight rises by a tenth (8.77 to 9.68 GB in the planner's case; what a part is charged is capped at
  4 GiB as before).

## Validation

Tests: `unit_pftc_align2D3D` (the rule's arithmetic; the CPU fill with the count of screened pairs under a vanishing
margin, one state unchanged), `gpu_route` suite `polar_matching_device` (three states against the double-precision
reference under a margin that cuts some states; a device that cuts none fails the comparison).

`scripts/mlx_cuda_text.py` has a unit case of the new kernel and of the changed ones, and one of `simple_prep_gather`,
which had stopped the front-end check since it was added.

Whole `solve3D mlx=yes` runs of P2_05 (`nstates=3 nparts=3 ncunits=3 nthr=10`, M5 Ultra alone, base `8bad7e45c` and this
change in turn, one seed after the other). The labels are the last iteration's against the known states:

| Seed | Seconds, before | after | Accuracy, before | after | ARI, before | after |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 416.4 | 376.2 | 0.863 | 0.849 | 0.687 | 0.658 |
| 2 | 452.8 | 393.9 | 0.858 | 0.853 | 0.676 | 0.669 |
| 3 | 414.5 | 390.1 | 0.824 | 0.843 | 0.607 | 0.646 |
| Mean | 427.9 | 386.7 | 0.848 | 0.848 | 0.656 | 0.658 |

A run is 10 % shorter; the table in the last block of iterations 29 and 34 % (seeds 1 and 2). The states' final
resolutions (FSC 0.143) are 6.0 to 6.2 A on both sides. Three seeds do not resolve a change of the labels below about
0.02.

The CPU route, one pair (`mlx=no`, the same keys, seed 1): 5614 s before and 4370 s after, 22 % shorter with one
iteration less in the last block (12 for 13); the table takes 12, 13 and 25 % less an iteration in the three blocks of
`refine=prob`. Accuracy 0.856 and 0.875, ARI 0.673 and 0.709; one seed, so no gain in the labels is claimed.

One state: `solve3D` on streptavidin (two parts, one thread, 400 particles a sample) is the base's to the byte on the
CPU route (143 payloads) and on the card (142). The CPU, card and Debug suites of the area pass. Not run: Linux and an
NVIDIA card.
