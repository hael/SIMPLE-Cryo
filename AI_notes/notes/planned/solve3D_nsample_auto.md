# solve3D: the particles per iteration from the stage and the data set (`nsample_auto`)

Status, 2026-12-29: implemented behind `nsample_auto=yes|no`, default `no`. Not validated on real data. Base:
`b2aa3e04e`. The contract is in [solve3D_policy.md](../../policies/3D/solve3D_policy.md), "Automatic sample".

## Decisions (maintainer, 2026-12-29)

1. One state: `min(target, max(10k, 0.3 N))` with targets 25k (stages 1-2), 50k (3-4) and 100k (5-8).
2. Several states: 10k per state in stages 1-2, as before; from stage 3 at most 100k in all, at least 10k per state.
3. The key is `nsample_auto`; an `nsample` on the command line overrides it.
4. The default is `no` until the rule has been tested, then `yes`, and `nsample` keeps overriding it.

## Choices made in the implementation

- The floor of 10k per state wins over the 100k cap, which matters above 10 states: the sample would otherwise be
  smaller than today's.
- The full-sampling switch keeps testing the default of 10,000 against the active particles, so it stays one decision
  for the run. Under the rule no larger set reaches 0.9 with one state.
- Stage 3 grows the sticky subset with a new internal mode, `sticky_sampling=grow`. Drawing it again with `best`
  would keep the rows only when the project has 2D scores; without them the draw takes the least updated particles
  first and drops the set stages 1-2 refined.
- The manifest records `nsample_auto` as what the run did. An add-on inherits it, may override it, and applies the
  rule to its cohort; the frozen run's `nsample` is then not replayed.

## Risks to look for

- Cost: the later stages search up to ten times today's particles. By iteration counts alone about 3 to 5 times the
  search work for 100,000 to 200,000 particles and about 8 times above 330,000 (an estimate, not a measurement;
  faster convergence is not in it).
- Rare views: with `balance=class` a larger sample caps more small classes at their population, so the sample's
  view imbalance moves toward the data set's. PorF needed the stronger correction to break its symmetry
  (6.8x against 5.0x, [gate runs of 2026-11-18](../completed/solve3D_small_membrane_regression.md)).
- Several states: a larger fraction of the particles relabelled together. On the 20,000-particle subset the labels
  were better at an update fraction of 0.375 than at 0.9.

## What was run (2026-12-30, macOS, Debug build with gfortran 16)

The fast gate (15 of 15 unit entries) and the entry `solve3D_addon` pass; the entry uses the fixed sample. The live
runs use 90,000 simulated particles of an asymmetric phantom (box 32, 5 A, SNR 0.1) without a 2D solution. They show
that the key does what it says, not that the maps are better:

- `nsample_auto=yes`, one state, `nstages=5`: 25,000 particles in stages 1-2 and 27,000 in stages 3-5. The particles
  updated stay at 30.000 % through stages 3-4, so stage 3 kept the 25,000 it was given. Run and manifest complete.
- `nsample_auto=yes`, two states: 20,000 in stages 1-2 and 27,000 at stage 3 (stopped by hand after its first three
  iterations there).
- `nsample_auto=yes nsample=4000`: 4,000, logged, and `nsample_auto no` in the manifest.
- `nsample_auto=no`: 10,000 in every iteration of its three stages (stopped by hand in the terminal missing-update pass).
- An add-on of 15,000 particles to the first run, without either key: it takes over `nsample_auto=yes` and samples
  10,000 of its cohort.
- `nsample_auto=maybe` is refused by name.

Not run: Linux, several parts, the GPU route, a project with 2D classes from end to end (the sampler's unit test covers
`class` and `cavg`), and any set where the caps of 50,000 and 100,000 are reached.

## Validation before the default changes

Compare `nsample_auto=yes` with the fixed 10,000 on the same commit, seeds and hardware:

1. The seven consensus packages of the [standing validation plan](solve3D_validation.md): completed runs, final
   resolution, pose consensus, wall time per stage.
2. PorF and FlhB over ten restarts each, as in those gate runs: the number that break the symmetry may not fall.
3. The three-state SNR 0.05 benchmark over five runs: label accuracy and the number of runs that separate the states.
4. A set above 330,000 particles, where every cap is reached: wall time and peak memory.

To change the default: `nsample_auto` in `simple_parameters.f90`, the two UI entries, the policy, the two pages under
`docs/algorithms/`, and the callers of `solve3D` that give no `nsample`.
