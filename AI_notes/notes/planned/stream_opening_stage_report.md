# Opening stage implementation and local validation

Base `3cb119999`, 2027-01-02. See the [build plan](stream_opening_stage.md),
[policy](../../policies/stream/opening_policy.md) and [multi-specimen study](stream_opening_runs.md).
This is the standalone part of the opening. The stream master and `solve3D` are unchanged.

## What changed

The picker gathers candidate records, decides on each prefix and writes the frozen box files.
`stream_mic_intake` owns shared discovery and extraction. The existing initial analysis uses
its legacy picking sequence. The new developer command accepts a project or a preprocessing
folder and keeps its own job directories. A private publication records resolved set numbers.
The stage counts windows after the common box decision, limits outstanding extractions,
checks the merged rows and runs the existing particle solver.

The live thresholds are 25000 windows or 100 micrographs with 3000 windows. An exhausted
source with any usable particles proceeds. Start with one state per full thousand, bounded
to one through three. Count the last assignments, including empty states. Reduce by one and
reuse the same input when a multi-state assignment has a count below 1000. An unsuccessful
native reconstruction permits this only after complete assignment coverage. Retain the
stage products in each attempt directory. A failed solve cannot publish completion.

The stage table deliberately uses existing outputs. Single-state stages have no label file.
The final rows can give direction counts and native FSC evidence. The 12 Å limit is the
requested solve band. The actual emitted bands are recorded separately for each stage.
No class-average selection, reprojection or reference publication was added.

## Fixtures and timing

All three inputs are local. T and S cover the same 24 beta-galactosidase exposures.
C has 20 apoferritin exposures. The plan records the preprocessing, settings and stage
measurements at the base. Seed 1 was used throughout. Times below are observed seconds
under variable load, including other test jobs.

| Route | Usable counts after each set | Box in pixels | Close including polls | Box writing | Extraction | Merge and check |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| T, delayed hand-off | 805, 1610, 2370, 3192, 3902 | 288 | 16.08 | 1.08 | 10.11 | 3.10 |
| S, project with local segmentation | 725, 1466, 2360, 3265, 3707 | 200 | 44.31 | 0.06 | 6.28 | 0.99 |
| C, finished hand-off | 288, 712, 1026, 1312 | 180 | 3.52 | 0.44 | 7.25 | 0.30 |

Publishing S took 0.20 s. Its five gathers took 39.90 s together. C gathered in 0.38 s.
Decisions on these short prefixes were below 1 ms each. None of these inputs reaches the
live close. Extraction and solve times include job submission and polling where applicable.
Do not sum overlapping clocks or compare the time to volumes with time to references.

C completed in 504.39 s with one state. Its five stages took 86.71, 41.21, 64.81, 117.34
and 170.85 s. The attempt took 492.24 s and the table 0.64 s. Stage maps have 88 pixels
at 3.068 Å/pixel, the native display 180 at 1.5. The final project has 1312 labels and 671
distinct projection indices. The corrected 0.143 crossing is 12.27 Å. The display matched
the direct baseline solve byte for byte. The final section also shows a secondary feature.
A restart verified the six data rows in 0.48 s.

In the baseline S solve, state 2 lost its labels at stage 3. The stage 5 map for state 1
was retained for inspection. The first integrated S run overlapped the build and C.
The solver declined the next iteration with 2.5 GB of headroom. Opening stopped without a
retry or a table because no final assignment existed. The original input project digest
was unchanged. T was cancelled after the verified merge and solve submission. The native
memory estimate for T was 27.3 GB, above the local allowance.

A synthetic timing measured only pooled statistics and the repeated window decision.
Three eligible candidates per micrograph reached 3000 after 200 sets of five micrographs
in 21.49 ms cumulative. At 500 candidates per micrograph, 10 sets reached 25000 in
6.22 ms. The 80 Å candidates were all inside. This excludes record construction, file
access and arrival delays. Queue wait and native reconstruction were not separately
instrumented in the integrated runs.

## Beta-galactosidase retry

On the separate run of S, publication took 0.019 s, close 27.52 s including the five
gathers, box writing 0.04 s, extraction 4.07 s and merge 0.81 s. The same 3707 particles
were used for all three attempts. The complete run took 2396.63 s and returned failure.

| States | Stage times in seconds | Last assignment | Native demand / headroom (GB) |
| ---: | --- | --- | --- |
| 3 | 76.57, 20.79, 350.99, 271.36, 158.82 | 3241, 276, 190 | 9.5 / 4.3 |
| 2 | 56.22, 15.00, 268.48, 225.17, 123.91 | 3199, 508 | 6.9 / 3.6 |
| 1 | 85.86, 31.64, 253.96, 76.83, 318.83 | 3707 | 4.3 / 3.4 |

The stage 5 labels for three states were 3243/274/190. The retry log used the later
assignment at iteration 65. Two states reached their final pass at iteration 66.
Each pass covered all particles. Both multi-state attempts qualified for a retry.
All 30 stage displays survived. No successful native exit means no completion table.
The different split on the earlier seed-1 run is a reason to compare structures across
repeats and record execution conditions.

To inspect the poses independently, a separate `reconstruct3D` ran on a project copy
with C1, the 252.2 Å mask and five PCG iterations. The 160-pixel grid worked at 1.625 Å
per pixel. With 4.7 GB available a four-CPU native run succeeded at 200 pixels and
1.30 Å per pixel in 12.1 s. Neither standalone reconstruction changes the opening
result. The diagnostic FSC of an independent reconstruction is outside the opening table.

## Validation

- The Release build with tests used the Pixi toolchain on macOS. The static checks, all
  15 fast tests, `unit_stream`, `lib_stream`, `stream_preproc` and both `mini_stream` suites
  ran at the intake, publication, integrated stage and final assignment milestones. The last stream unit run passed 1254 assertions. The opening tests share
  the existing stream process. No new CTest entry was added.
- The changed intake matched 150 fixed extraction products of `gen_pickrefs` on T. They
  include the initial project captured before classification, five collected projects and
  48 each of box files, picker thumbnails and stacks. Classification was cancelled after
  ingestion. A split gather matched pooled box files on T, S and a mixed hand-off.
- A delayed feeder delivered the tail first, idled, published an explicit gap, redelivered
  the first set and marked finish before the final files settled. For both S and T, all
  24 image rows and counts agreed and all 24 box files and stacks matched byte for byte.
  A two-set test held the first extraction until the second finished. The original and
  reversed runs produced identical frozen rows and stacks and passed both merge checks.
- The idle empty feed waited until finished. An altered box file triggered the count
  failure and an injected nonzero extraction exit triggered the worker failure. Termination
  during extraction and solve left no corresponding worker. Truncated and altered tables,
  a different source and a changed seed were set aside on restart.
- Scratch builds with runtime checks exercised the new tests. Planted defects broke the
  window and close boundaries, order and idle handling, rejected-row filter, mask cutoff,
  assignment coverage, invalid labels and retry tests. The 4920 to 2700 nonmonotonic
  decision, edge rounding and the 2999 inside windows from 3000 candidates are unit cases.

## Review checks

Moved the set-number comment to the function and removed the two imports from the
initial analysis after moving intake. The compiler accepted the change. The opening
uses `files_digest` on each set's source files and on the extracted stacks and boxes.
Results are recorded in source order. On restart, 128-file batches bound the concurrent
reader's duplicate-name search. The scalar path still handles individual records and a
name too long for the concurrent reader.

- The 128 existing records in a T replay matched in order and value on the same paths.
  The later check on the merged project adds one more record.
- Five alternating C restarts on six CPUs gave median verification times of 0.481 s
  before and 0.140 s after the change. These are warm local runs under variable load.
  Test records of 127, 128, 129, 256 and 257 files all verified. Modifying the last
  file invalidated each record.
- With `print_states=no`, the baseline and changed binaries completed C. They wrote
  the same five stage displays, six native MRC products and FSC table byte for byte.
  Neither wrote stage labels. An initial scratch assertion expected the stage displays
  to disappear. Checking the baseline corrected that expectation. This check used C
  because the three-state S native reconstruction exceeds memory on this machine.
- No Linux run was made. A full native table on S or T and the independent multi-specimen
  comparisons remain unverified. The Fortran indexes were regenerated from the whole
  source tree. They include line and symbol changes that predate this implementation.

## MLX follow-up

The opening at `5bc95311f` accepted `mlx=yes ngpus=1` but omitted both from the
queued solver command. A launch check on five C micrographs reproduced the omission.
The stage now passes the requested mode and any explicit GPU cap to every solve and
retains automatic planning with `nparts=0`. Segmentation and extraction stay on the CPU.
The solver and its memory checks are unchanged.

On this Mac, C ran twice with the same build, six CPUs, seed 1, identical frozen
rows and matching digests for all 20 particle stacks. Both attempts assigned all
1312 particles. Each wrote five stage rows and a final row and verified its restart.

| Mode | Refinement | Native reconstruction | Wall time (s) | Final 0.143 crossing |
| --- | --- | --- | ---: | --- |
| `mlx=no` | CPU | CPU | 325.69 | 12.27 Å |
| `mlx=auto` | GPU for all five stages | CPU | 112.16 | Band limited |

This pair measures total time to a table. The runs ended at iterations 70 and 65
respectively. Treat the 2.90-fold difference as one observation. With `mlx=yes`,
all five stages ran on the GPU, then the native grid required 9.5 GB against 5.0 GB
available and the solver correctly stopped. For mixed-size inputs use `mlx=auto`
when CPU fallback is acceptable. A three-state T launch with `mlx=auto ngpus=1`
planned two GPU workers and was cancelled after confirming the route.

All 15 fast tests and the UI, stream, stream library and GPU route suites passed.
Launch tests covered omitted and explicit CPU mode, invalid input, a required GPU
with a zero cap and automatic fallback with a zero cap. Restart checks reused a
previous CPU result and rejected changes of mode or a GPU cap on an automatic run.
Only the command construction test exercised all three state counts with MLX required.
No full multi-state GPU retry or Linux GPU run was measured here.

## Maintenance

Proposed additions to the skills, pending review. In `simple-main-stream`, point the
standalone opening to the opening policy and distinguish its finish fallback from live
thresholds. In `simple-main-pick`, record that the measured and written diameters can
straddle a bin edge. Keep `window_inside` as the common eligibility test.
