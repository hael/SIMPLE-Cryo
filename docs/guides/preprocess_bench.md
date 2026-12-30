# Benchmark and compare preprocessing runs

Use a fresh directory for each standalone `prg=preprocess` list. Keep the imported movie
order, gain, EER grouping, dose, sampling and options the same between runs. Use `nparts=1`
with local execution so the worker's peak memory belongs to one list. The tools below read
saved files and leave them untouched.

## Time a movie list

Time the complete command after import, including the master merging the results.
For example, from a directory with an imported project, set `cores` to the number
of physical CPU cores available to the job.

```bash
export SIMPLE_QSYS=local SIMPLE_SEED=1
time simple_exec prg=preprocess projfile=1_import_movies/gallery.simple nparts=1 nthr="$cores"
```

After installation, with SIMPLE's scripts directory on the path, pass the actual
`BENCH` directories to the reader. The Python tools use the standard library.

```bash
preprocess_bench.py run-a/2_preprocess/BENCH run-b/2_preprocess/BENCH > lists.csv
preprocess_bench.py --movies run-a/2_preprocess/BENCH > movies.csv
```

The reader checks the record counts, worker PID, thread count, input order, grids and
at least 95% time accounting in each record. It rejects incomplete and mixed lists
before emitting CSV. Use movie rows to distinguish first-movie setup from later work.

- `worker_s` comes from the worker. Keep the command time separately. Worker peak
  RSS is the high-water mark of that process and includes earlier movies in the list.
- `motion_s` includes input, crop, shifts, patch search and sums. `input_s` includes
  setup, allocation, reading, EER decoding, gain and repair. `shift_and_real_s` and
  `combined_sums_s` group operations whose timing boundaries can move. Adding
  grouped and individual columns would count work twice.
- `ctf_grid_scores` counts defocus and phase combinations. `ctf_de_scores` counts
  differential-evolution proposals that reached spectrum scoring. `ctf_continuous_evaluations`
  includes global refinement and every fitted patch. A change in elapsed time can
  reflect a different number of evaluations.
- The CTF fit searches in batches and counts their rounds. `ctf_de_rounds` is the
  number of times the six defocus bins had their trial solutions scored together, and
  `ctf_de_bins_on_the_budget` counts the bins that used their whole budget of trials.
  `ctf_continuous_rounds` counts the rounds of the continuous fits, in which every fit
  that has not stopped takes one trial point. `ctf_continuous_fits_on_the_bound` counts
  the fits that used all the rounds a fit may take without meeting their stop.
- The alignment counts its work for the whole frames, in the columns that start with
  `global_`, and for the patches, in those that start with `patch_`. The search on the
  pixel grid has `discrete_iterations`, `discrete_rounds`, `discrete_trials` and
  `discrete_rows_on_the_bound`. The sub-pixel solves have `continuous_iterations`,
  `continuous_rounds`, `continuous_trials`, `continuous_solves_on_the_bound` and
  `continuous_rows_on_the_bound`. The patches' continuous iterations are in
  `patch_cont_iterations`, which older logs have too. An iteration rebuilds the
  references a frame is compared with. A round scores every frame that is still
  searching, and a trial is one position of one frame scored. A row is one frame of
  one patch. A row on the bound used all its iterations, and a solve on the bound all
  its rounds, without meeting the stop. These counts should be equal in two runs of a
  list and at two thread counts.
- `native_transforms` and `scaled_transforms` count the full-frame Fourier transforms
  of a list at the movie's size and at the scaled size. A movie takes one transform a
  frame at its own size. `frames_a_batch` is the smallest number of frames that were
  reduced to the scaled size together. The reader refuses a record whose transforms at
  the movie's size differ from its frames.
- Logs written before a count existed leave its column blank.
- Optional device columns report recorded calls, transfers, waits and peaks when
  present. A blank is an unmeasured value. Wait time overlaps the stage timers.

For a throughput comparison repeat in both orders, including an all-core CPU run.
Record work counts and compare wall savings against repeat variation. A single local
worker cannot establish the rate of a stream with competing jobs.

A timing counts only when the machine was quiet. Put `preprocess_bench.py quiet` in
front of the command to measure that.

```bash
preprocess_bench.py quiet --wait 1800 --report quiet.txt -- \
    simple_exec prg=preprocess projfile=1_import_movies/gallery.simple nparts=1 nthr="$cores"
```

Every 5 seconds, from 60 seconds before the command starts until it ends, it samples
the CPU time of every process that does not descend from the command, the swap-outs,
the memory pressure and the load average. The machine was quiet when those other
processes used at most 1.5 cores in the 60 seconds before the start and on average
during the run, and nothing was swapped out during it. With `--wait` it waits up to
that many seconds for a quiet minute and then starts in any case. A command that
fails returns its own status. Otherwise the status is 0 for a quiet run and 75 for
one that was not, whose seconds judge nothing. The report holds the verdict, its three
numbers and the samples. The memory pressure and the load average are recorded and
decide nothing, because an all-core run raises the load by itself.

The measure has limits that follow from sampling. What a process uses after its last
sample is not counted, and a process that starts and ends between two samples is not
seen, so many short jobs beside a run, such as a parallel build, read lower than
they are. The command's processes are followed from parent to child. A process that
the command detaches before a sample has seen it under its parent counts as outside
work, which can refuse a run but never pass one.

## Compare movie products

Use the same seed for each run. The thread count is free: a list gives the same
products at any count. Use the default SIMPLE motion convention and
enable patch CTF fitting so the CTF document is present. Pass the two output directories.

```bash
preprocess_compare.py reference/2_preprocess candidate/2_preprocess > differences.csv
preprocess_compare.py --identity reference/2_preprocess repeat/2_preprocess > repeat.csv
```

The comparison expects matching movie and gain paths, identical movie order, the little-endian motion file
version 1 with model version 0, and float32 integrated MRC images. It checks the
stored polynomial against a fit referenced to the first frame, then refits the offsets
at the motion model's fixed frame. `raw_patch_px` reports the largest local offset
difference on matching accepted grids. `local_px` measures the fitted displacement
difference on a 5 by 5 grid over all frames. A rejected local fit contributes no local
motion. The refit residual columns report differences between independent estimates.

The mean defocus and the defoci of the patch polynomial use microns. Astigmatism is
compared as the difference of the two defoci times the cosine and the sine of twice
its angle. These two numbers are the same for both orders of the defocus axes, and an
angle at no astigmatism weighs nothing in them. Phase uses radians modulo a full turn.
`ctfres` is given in Fourier shells of the spectrum's box, the box size times the
sampling over the resolution. `weights` are the frame weights over their mean. The
columns ending in `rms_px` give the RMS of a shift difference beside its largest value.
`intg_rms` is the RMS pixel difference over the standard deviation of the first
run's micrograph, and `intg_max` is the largest pixel difference in the micrograph's
own units. Inspect both. A small RMS can hide a single large edge error.

A change in patch decisions returns status 1. With `--identity`, changes to the model,
STAR, integrated image, CTF document, CTF diagnostic or thumbnail also return 1.
Malformed or incompatible inputs return 2, in every mode. Numerical differences are measurements.
Use independent controls to decide scientific acceptability. Check the project
rows and any other outputs separately.

### The same bytes at two thread counts

`--thread-identity` checks that the thread count does not reach the products. Give it
two runs of one build and one seed. It returns 1 unless the six products of every
movie are the same bytes, and it refuses two runs with the same thread count.

```bash
preprocess_compare.py --thread-identity one-thread/2_preprocess all-cores/2_preprocess > threads.csv
```

A pass shows that the thread count does not matter. It does not show that a result is
right, since an error that both runs share leaves the bytes equal.

### A candidate against the base's own spread

Motion correction and the CTF fit start from random draws, so two runs of the same
build with different seeds differ. A changed method is judged against that spread.
Run the base with two or more seeds and write a baseline for each movie. Then compare
the candidate with the base run of the same seed.

```bash
preprocess_compare.py --spread baseline.json seed1/2_preprocess seed2/2_preprocess seed3/2_preprocess
preprocess_compare.py --within baseline.json seed1/2_preprocess candidate/2_preprocess > verdicts.csv
```

The baseline holds, for every movie, the largest difference of each field between
two seeds, the patch decisions the movie showed and its poorest `ctfres`. It also
holds a floor and a cap for each field. The floor is what two correct implementations
may differ by. Above the cap a tolerance says little.

| Fields | Floor | Cap |
| --- | --- | --- |
| `drift_px`, `local_px`, `export_px`, `total_px` with their RMS columns, `raw_patch_px` | 0.05 | 0.2 |
| `mean_um`, `astig_cos_um`, `astig_sin_um`, `major_grid_um`, `minor_grid_um` | 0.001 | 0.02 |
| `phase_rad` | 0.05 | 0.5 |
| `weights` | 0.05 | 0.5 |
| `intg_rms` | 0.13 | 0.5 |
| `ctfres` | 1 | 3 |
| `ctfcc`, `icefrac` | 0.01 | 0.1 |

`--within` writes one row for each movie and field. The tolerance of a field is the
larger of its floor and twice the movie's spread. It is written beside the value and
marked `wide` when it is above the cap. A field marked `wide` is still held to its
tolerance, but the movies at hand cannot show a change in it, so another control has
to. The status is 1 when a field is outside its tolerance, when the candidate's patch
decision is not one the baseline holds, when the baseline lacks the movie or the
field's spread, and when a movie of the baseline is not in the runs. A baseline
written with other floors or caps than the table's is refused as an incompatible
input. `intg_max` is listed for each movie and judges nothing.

Two fields are read in their own way. `ctfres` is held in one direction: the candidate
may not be poorer than the baseline's poorest value by more than the tolerance, and a
gain always passes. `raw_patch_px` reads `n/a` when the candidate took a patch grid
that the baseline holds but the base run did not take. The patches of two grids
cannot be paired, so the shifts on the comparison's own 5 by 5 grid, the drift, the
weights and the micrograph judge that movie.

## Isolate transform cost

An optional [offline FFT probe](https://github.com/hael/SIMPLE-Cryo/blob/master/scripts/tools/preprocess_fft.cpp)
times a single-threaded FFTW float32 forward transform, crop and inverse. Build it
from the source root with C++17, FFTW and the PocketFFT header supplied with an
MLX dependency build. Adjust the header path if the dependency is installed elsewhere.

```bash
c++ -std=c++17 -O3 -I.deps/mlx/deps/install/include scripts/tools/preprocess_fft.cpp \
    $(pkg-config --cflags --libs fftw3f) -o /tmp/preprocess_fft
python3 scripts/tests/check_preprocess_fft.py /tmp/preprocess_fft
/tmp/preprocess_fft 3710 3838 2526 2612 frames.f32 > fft.csv
/tmp/preprocess_fft 3710 3838 2526 2612 frames.f32 out.c64 out.f32 > replay.csv
```

The four dimensions are input width and height, then output width and height. All are
even. Supply one or more contiguous raw float32 frames with X varying fastest, without
an MRC header. The optional candidate files contain one complex64 half spectrum
of size `(width/2+1) × height` and one centred float32 inverse per frame at output size.
Use native byte order. The forward scale is the reciprocal input area.

The probe reports per-frame milliseconds, maximum absolute error and relative L2
error against a double-precision reference. It returns 1 if any relative error exceeds
`1e-5 × log2(input pixels)`, including any leakage on an all-zero reference. This is
a transform diagnostic. Planning, disk I/O and reference checks are outside the timings.
The crop timer includes normalization and a copy for the destructive inverse. A saved
candidate is checked for accuracy only. Its execution time must come from its own run.
