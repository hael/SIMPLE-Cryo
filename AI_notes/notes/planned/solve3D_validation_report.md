# solve3D validation: report of campaigns `base3` and `head1`

Status, 2026-12-29: both campaigns are closed. The runs are rows of `../data/solve3D_validation_results.tsv`
(columns `commit`, `machine`, then the run folder's own); the run folders and the journal are on the dell in
`~/agent_runs/solve3D_validation/`.

## Answer

`solve3D` at `fafbaf592` is robust on the dell (24 cores, one RTX PRO 2000 with 16 GB, Linux, CUDA): 28 of 28
runs completed and were registered against their consensus, on all seven sets, on the CPU and on the GPU, with
the defaults and with `automsk=nu envfsc=yes`. No run crashed, none ran out of host or device memory. The two
routes agree within 0.006 in agreement and one shell in resolution, except on `streptav_valid` and on
`PfCRT_valid` with the defaults, and the GPU runs take 50 to 60 % of the CPU's wall time.

Three observations are open; none is a defect with a repair (section "Open").

## What the maintainer ruled, 2026-12-28

The dell is a test of robustness on a small and different machine, not a performance benchmark: no long
repeats. `base3`, a baseline of 120 runs, was stopped at 37; `head1` is one seed per set and arm on the head.
With one seed there is no spread, so no limits of section 4 are set, and section 5's verdicts are not made.

## `head1`: `fafbaf592`, seed 1, 2026-12-28

Agreement (share of reference poses within 10 degrees) / corrected FSC 0.143 in Å / wall time in s. The last
column is the card's peak memory over both GPU arms, in MiB.

| set | particles | `cpu` | `gpu` | `cpu_nu` | `gpu_nu` | card |
| --- | --- | --- | --- | --- | --- | --- |
| `streptav_valid` | 5,990 | .934 / 2.92 / 628 | .897 / 2.74 / 331 | .931 / 2.74 / 647 | .895 / 2.74 / 317 | 4,487 |
| `bgal_valid` | 4,747 | .997 / 3.47 / 647 | .995 / 3.47 / 373 | .996 / 3.40 / 649 | .996 / 3.40 / 368 | 12,573 |
| `PfCRT_valid` | 16,787 | .855 / 3.98 / 2450 | .814 / 4.03 / 1116 | .876 / 3.83 / 2330 | .875 / 3.79 / 1324 | 13,535 |
| `embb_valid` | 47,116 | .927 / 3.51 / 1860 | .927 / 3.51 / 964 | .930 / 3.51 / 1763 | .928 / 3.46 / 944 | 12,729 |
| `exp_gate_valid` | 97,943 | .940 / 3.43 / 1895 | .935 / 3.48 / 1131 | .940 / 3.48 / 1941 | .935 / 3.48 / 1144 | 13,571 |
| `msp1_valid` | 126,584 | .968 / 3.36 / 2441 | .967 / 3.36 / 1462 | .967 / 3.36 / 2507 | .966 / 3.36 / 1526 | 13,017 |
| `ApoF_valid` | 200,004 | .957 / 2.11 / 1910 | .956 / 2.11 / 1122 | .957 / 2.16 / 1929 | .955 / 2.16 / 1140 | 14,435 |

The host's peak was 17.7 GB (`ApoF_valid`, `cpu`). The 28 runs took 10.2 h. The CPU rows repeat `base3`'s seed 1
to the last digit: the commits between the two builds do not change the host's route.

The machine's specification and this table laid out for a paper's supplementary information, with the speed-up
of the GPU route, are in `../data/solve3D_validation_dell_supplement.md` (and `.tsv`).

Build and gate of `fafbaf592` on the dell (gfortran 15.3 of Pixi), Release and Debug: static gate passes, fast
gate 15 of 15, `unit_reconstruction`, `unit_cart_align3D`, `unit_core`, `unit_pftc_align2D3D`, `unit_project`,
`unit_heterogeneity` and `unit_parallel` pass. `gpu_route mlx=yes` fails one assertion of 3574 in both ("volume:
the kernels', gate biases' and readout map's gradients are the host's"), as it did before the commits this
campaign followed.

## `base3`: `bcd70d72b`, 2026-12-27 to 28, stopped

All 37 runs completed and were registered. Agreement / corrected FSC 0.143 in Å, the seeds in order.

| set | seeds | `cpu` | `cpu_nu` |
| --- | --- | --- | --- |
| `streptav_valid` | 1-3 | .934 .918 .921 / 2.92 2.92 2.86 | .931 .916 .922 / 2.74 2.98 2.80 |
| `bgal_valid` | 1-3 | .997 .999 .996 / 3.47 3.47 3.44 | .996 .998 .996 / 3.40 3.40 3.44 |
| `PfCRT_valid` | 1-3, 1-2 | .855 .727 .847 / 3.98 4.93 3.93 | .876 .831 / 3.83 3.88 |
| `embb_valid` | 1-2 | .927 .926 / 3.51 3.51 | .930 .928 / 3.51 3.51 |
| `exp_gate_valid` | 1-2 | .940 .942 / 3.43 3.48 | .940 .943 / 3.48 3.48 |
| `msp1_valid` | 1-2 | .968 .965 / 3.36 3.40 | .967 .963 / 3.36 3.40 |
| `ApoF_valid` | 1-2 | .957 .966 / 2.11 2.13 | .957 .966 / 2.16 2.16 |

`PfCRT_valid` on the GPU: `gpu` .850 .835 / 3.98 4.03, `gpu_nu` .875 .870 / 3.83 3.88.

Against the qualification at `f9984f42b` (seed 1, `cpu`): `ApoF_valid` .893 to .957, `PfCRT_valid` .779 to .855,
`msp1_valid` .952 to .968, `exp_gate_valid` .933 to .940, `embb_valid` .924 to .927, `bgal_valid` .995 to .997.
The CPU/GPU congruence change, the repeatable symmetry axis search and the planner and store commits lie between.

## Open

- **`streptav_valid`, `cpu`: two to three shells coarser than before.** `59461bd98`, seeds 1 to 5: 2.74, 2.74,
  2.74, 2.80, 2.69 Å (agreement .937 .931 .931 .930 .926). `bcd70d72b`, seeds 1 to 3: 2.92, 2.92, 2.86 Å (.934
  .918 .921). Every seed is worse; by section 5 three seeds are a lead. Not attributed to one commit. `cpu_nu` at
  seed 1 gives 2.74 Å on `bcd70d72b` and on `fafbaf592`.
- **`streptav_valid` on the GPU agrees less than on the CPU**: .897 and .895 against .934 and .931, at 2.74 Å.
  One seed. The other six sets do not show it.
- **`PfCRT_valid`, `cpu`, seed 2 is weak and repeats**: .727 and 4.93 Å on `bcd70d72b`, the same numbers on the
  patched tree before it; .575 on `59461bd98`. The same seed is normal on the GPU and with `automsk=nu envfsc=yes`.
  Cause unknown. `gpu` at seed 1 is .814 on `fafbaf592` against .850 on `bcd70d72b`; on `59461bd98` four seeds
  gave .821 to .844, so this is inside what the route has shown.

## Repairs

- `qsys_resident%rest` and `await_ready` cut the remaining wait to whole milliseconds and could end up to 1 ms
  early; Linux `poll` is exact and showed it (`unit_parallel`, "it waits its time for lanes that do not", 5 of
  5 on `bcd70d72b`). The maintainer's fix is `54f2ea026` and `a173f0d70` (`ms_until`); the check passes on the
  dell at `fafbaf592`. No patch comes with this report.

## Decisions taken, and what was not run

- Four runs of `59461bd98` (`streptav_valid`, `cpu`, seeds 2 to 5) were added to pair the resolution lead.
- `head1` has the GPU arms on every set, where `base3` had them on `PfCRT_valid` only: the card is what differs
  on this machine.
- Not run: more than one seed at `fafbaf592`; the control that has to fail (it needs limits); several states;
  the leads above were not followed with more seeds, by the ruling above.
