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
  reflect a different number of evaluations. Older logs leave these columns blank.
- Optional device columns report recorded calls, transfers, waits and peaks when
  present. A blank is an unmeasured value. Wait time overlaps the stage timers.

For a throughput comparison repeat in both orders, including an all-core CPU run.
Record work counts and compare wall savings against repeat variation. A single local
worker cannot establish the rate of a stream with competing jobs.

## Compare movie products

Use the same seed and **one thread** for each run. Parallel outlier repair can assign
random draws in a different order. Use the default SIMPLE motion convention and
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

Defocus differences use microns, the astigmatism angle uses degrees modulo 180, and
phase uses radians modulo a full turn. The comparison accounts for swapped defocus
axes. Inspect both the maximum and RMS pixel errors. A small RMS can hide a single
large edge error.

A change in patch decisions returns status 1. With `--identity`, changes to the model,
STAR, integrated image, CTF document, CTF diagnostic or thumbnail also return 1.
Malformed or incompatible inputs return 2. Numerical differences are measurements.
Use independent controls to decide scientific acceptability. Check the project
rows and any other outputs separately.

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
