# Motion correction and CTF estimation in `prg=preprocess` with MLX

**2026-12-28 · Private prototype stopped. Benchmark and validation tools retained for redesign.**
Base SIMPLE `4a9be1fc1`, mlx-fortran `f3f95cd`, MLX 0.32.5. The shipping route remains CPU.
Extends the [stream profile](stream_preprocess_profile.md) and splits step 3 of the
[GPU work list](gpu_port_status.md) from deployment in p01. Supersedes no measurements.

## What the resident experiment showed

**The resident Metal worker took longer than the all-core CPU worker on all five lists.**
Phase 4 yielded one timed pair per list. The experiment stopped during Phase 5,
before repeated timings and held-out scientific comparisons. The original plan
below is retained as a record of the experiment.

### What ran

One local worker owned a bounded movie queue and one MLX session. The host decoded,
applied gain and repaired defects. The device held the spectra, shifted frames and
aligned patches, warped the movie and made both the plain and dose-weighted sums.
A two-dimensional bounded optimizer ran one workgroup per frame, reporting ten floats
per frame per continuous round. The host still decided patch order, retries and the
polynomial fit. Scalar ownership of each uploaded spectrum fixed an abort on release,
including the partial-upload path.

The plain average stayed on the device for CTF filtering, tile spectra, patch weights,
grid scores and objective reductions. The host controlled sequential refinement,
combined small reductions, computed ice and resolution and wrote results. The logical
CTF image name survived without creating the intermediate image. The audit covered
25 movies, 1,045 frames and 1,970 tiles. Each repaired frame went up once. There were
zero frame downloads or plain-sum transfers. Required images, diagnostics, model terms
and solver feedback still crossed the interface. Shared Metal/CUDA kernel bodies were
checked on the host. Only Metal ran on a GPU.

### Where the time went

Seconds per five-movie list, M2 Ultra, one resident worker, 24 host threads requested
and observed on both routes. Seed 1, one CPU-first pair per set, fresh workers,
same Release binary. Wall runs from launching preprocessing to master return including
merge, excluding project creation and import. The 110 BENCH records met the 95%
accounting check. These are preliminary observations. They cannot establish the
size of a repeatable effect or predict rates on a stream node.

| List | CPU wall | Metal wall | CPU after input | Metal after input | Device peak GB |
| --- | ---: | ---: | ---: | ---: | ---: |
| B | 23.88 | 54.77 | 20.06 | 51.40 | 4.89 |
| R | 95.13 | 282.29 | 63.65 | 250.59 | 20.00 |
| S20 | 39.67 | 57.86 | 34.46 | 54.29 | 5.26 |
| S40 | 20.85 | 35.23 | 17.84 | 32.07 | 4.10 |
| C | 10.11 | 11.04 | 9.57 | 10.73 | 1.86 |

Metal minus CPU, in seconds. Input covers setup, dimensions, allocation, reading,
EER decoding, gain and repair. Shift includes the inverse to real space. Sums include
the plain, dose and weighted stages because the two paths group work differently.
Other is the wall remainder, including global search, output and master work.
Rounding is independent in each cell. Wait times overlap these timers.

| List | Input | Transform and crop | Shift | Patch search | Sums | CTF | Other | Wall difference |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| B | −0.46 | +8.74 | +5.72 | +5.74 | +10.53 | +0.60 | +0.02 | +30.89 |
| R | +0.22 | +144.96 | +16.38 | −3.35 | +30.19 | +0.51 | −1.76 | +187.15 |
| S20 | −1.64 | +3.81 | +11.33 | +5.47 | −0.79 | +0.47 | −0.47 | +18.19 |
| S40 | +0.14 | +1.82 | +5.40 | +7.00 | −0.33 | +0.60 | −0.26 | +14.37 |
| C | −0.23 | +0.29 | +0.20 | +0.78 | +0.11 | −0.39 | +0.18 | +0.93 |

**Why it lost.** Retaining frames solved the large return transfers. The main costs
were getting large arrays into the right form, repeated full-frame transforms and
an ordered search with many points at which the host needed a result. The CPU was
already processing independent frames and patches in parallel. The resident worker
used 1.07–1.76 host cores on average against 12.85–16.96 on the CPU route. That freed
CPU capacity but the experiment gave it no next movie to process concurrently.

- R spent 163.29 seconds transforming and cropping against 18.34 on CPU. It sent
  101.82 GB of repaired float32 data through the API. This is logical traffic on
  unified memory. The extra 144.96 seconds explain 77% of the wall loss. Even a free
  transform-and-crop interval leaves 118.99 seconds against the CPU's 95.13.
  Shifts and both sums are independent obstacles. B lost most on the sums.
- On S40, shift plus inverse and patch search explain 12.40 of 14.37 extra seconds
  with the same 677 patches searched. S20 searched 749 on Metal and 713 on CPU,
  so those timings include different work. Both S groupings used the 2306 grid
  and omitted dose weighting. They remain timing-only.
- The resident optimizer removed per-trial host waits. With one thread the first
  C movie went from 57.51 to 7.15 seconds and S20 from 304.37 to 16.60 against
  the earlier GPU worker. These diagnostic pairs used file-based CPU CTF, different
  evaluation counts and some overlapping load. Phase 4 still recorded 6,753–38,020
  motion waits and 14,287–17,869 CTF waits per list. CTF score waits alone took
  2.63–3.43 seconds, yet the net CTF difference never exceeded 0.61 seconds.
  A wait includes the work being completed. Its whole duration cannot be counted as
  avoidable overhead.

**Unexplained cost.** Warm isolated movie probe versus production transform-and-crop
on movies 2–5, ms per frame at matching mathematical batch size. B 9.416 / 90.94,
R 67.504 / 603.95, S20 2.210 / 23.14, S40 2.360 / 24.31, C 0.216 / 2.36.
The roughly ninefold to elevenfold gap persists even for C with no downscaling.
The isolated probe reuses repaired inputs and queues work. Production also stages
frames, releases images, bounds each upload with an evaluation and prepares a preview.
The timings alone cannot assign that gap to FFT arithmetic, memory management or
synchronization. First replay identical data through both callers, separating staging,
import, centering, FFT, slicing, completion, concatenation and preview. Test two
bounded slots against one, then CPU FFTW cropping followed by transfer of only the
retained half spectra. For R this would reduce the logical input to about 9.89 GB.
Measure both warps and the dose round trip separately. Check patch scheduling on S40.
Changing the S calibration to get a cheaper FFT would change the scientific input.

**Limits.** The last private edits cropped X frequencies before transforming Y and
delayed completion of small patch banks. The first R movie went from 5,962 to 3,106
motion waits at the same 384,987 evaluations. Four one-movie pilots matched prior
primary products. No tuned five-list result exists. The 25 single-thread patch decisions
agreed, yet S20 movie 4 differed by 6.991 pixels on a raw displacement and 0.260 pixel
on the fitted field. Changing only double-precision summation order changed a line-search
branch. Earlier CPU spread controls failed on B, C and S20, and both routes missed the
weak 355-degree phase criterion. Held-out science, M5 and Blackwell remain unverified.
Local evidence is in the private run's phase reports, Phase 4 per-movie counters and
Phase 5 stop record. The frozen reference experiment precedes the integrated one.

### What moved into SIMPLE

The [benchmark guide](../../../docs/guides/preprocess_bench.md) describes the reusable
parts. The timings in `44175b203` remain the source of stage wall times. Standalone
preprocessing now records the phase/defocus grid size, the scored lattice of starts
and joint continuous evaluations (until 2026-12-30 the scored proposals of a differential
evolution, which the gallery measurements below still count). Both continuous solvers already count joint calls. Each patch contributes
its own count through an integer OpenMP reduction.

The installed Python readers check list accounting, output correspondence, patch decisions,
two motion reference frames, fitted CTF surfaces and integrated pixels. The optional
FFTW probe compares a centred crop and inverse with an independent double transform and
can check saved candidate arrays. No private run paths, data, limits, job launcher, GPU
route, binding changes, kernels or CTF file bypass were imported. Keep the CPU path and
the stream's existing output contract.

### Verification of the retained code

On the M2, the Release fast gate passed 15/15. The image and motion suites passed
1,034 and 768 checks respectively. The simulated stream kept its existing CTF records.
Two one-thread C movies produced 14 byte-identical files before and after adding the
counters. Each reported 200 grid scores. A four-thread run with three trial phases
reported 600 each. A global-only run excluded patch refinement from the totals.

The readers replayed 66 archived lists and all 25 one-thread movie pairs, including
the S20 discrepancy above. The transform probe checked 180 saved frames across 15
configurations. Maximum relative inverse errors were 6.53 × 10⁻⁷ for FFTW and
3.74 × 10⁻⁶ for saved Metal results, rounded up. These are offline checks of the
measurement tools. They do not qualify a device route for production.

## Original experiment design

### What would make this worth doing?

How much sooner can one worker deliver a list of corrected micrographs with fitted CTFs, at the same
scientific quality and within a measured memory budget? On one RYPER movie on a shared x86 node,
reading took about 13 of 44 s and transform and crop 12 s at eight threads. Even a free transform
would give only 44/32 ≈ 1.38×. With serial reading, free computation would give at most 44/13 ≈ 3.38×
for that timing interval. On the M2 smoke test at four threads the free-transform bound for R
is 32.045/(32.045−11.452) ≈ 1.56×. Neither run predicts throughput. Measure EER separately. The potential
gain is in retaining the cropped frames through repeated searches, both sums and the CTF fit.
On the 24-core M2, patch search took 19.2–20.5 s of 35.5–36.8 s on five S20 movies. The FFT
probes omit the searches and the fit. Only a timed production route can answer the question.

## Contract and decisions

1. Live stream throughput has priority (maintainer, 2026-12-24). The [x86 profile](stream_preprocess_profile.md)
   owns sustained movies/hour, layout, cold and warm storage, and competition between stages. Keep its
   D0–D3 definitions and timed runs. A local list gives seconds per movie and memory per worker.
2. Use one movie-processing process, one movie at a time, in `prg=preprocess` (maintainer, 2026-12-26).
   Use the existing local `nparts=1` invocation. The master dispatches and merges. Its one resident worker
   owns the computation. No GPU work in the master beyond route selection. No stream, queue, placement,
   sieve, pool, picking, extraction, read-ahead or multi-worker changes. Hold p01's 16 × 4 layout and
   GPU ownership for the [placement work](cluster_job_placement.md).
3. The maintainer requested a whole-chain implementation on M2 with NVIDIA support on 2026-12-27.
   The local profile and transform reference allow that experiment now. Keep it isolated from other
   campaigns. The [campaign rules](gpu_port_status.md#4-rules-for-every-campaign) on shared files,
   outstanding CUDA checks, qualification and promotion still apply before integration.
4. Use the existing `mlx` key for the prototype. Only standalone
   local single-part movie lists qualify initially. Keep `no` as default, zero MLX calls and identical
   CPU results. Unsupported forms including stream jobs, other layouts and mixed movie/micrograph lists
   keep the host path with a reason under the [no-form rule](../../policies/mlx_backend_policy.md).
   Leave standalone `motion_correct`, `ctf_estimate` and time series alone. No new keys or scientific modes.
5. Keep the sampling blocks, seeds and decision rules below. Require a measured saving **above 30%**
   on the replaced chain including transfers and waits before retaining a second implementation.
   Use **one CPU worker on all available physical cores** for both that test and complete list wall.
   Four threads model one p01 job. A slow FFT, file replay or partial route cannot decide the
   integrated result. Preserve negative experiments in the private copy for review.
6. Implement one scientific method for Metal and CUDA from the first kernel, following the
   [GPU guide](../../guides/how2port_to_gpu.md) and [backend policy](../../policies/mlx_backend_policy.md).
   Deliver the CUDA source with the Metal implementation. Only NVIDIA hardware can qualify CUDA.
   No remote launch, publication, change of default or deployment in the local run.

## What the source changes about the plan

At the base, `new_preprocess` → `simple_exec_preproc` → `exec_preprocess` → `create_preprocess_strategy`.
Giving `nparts` without a range selects the master even for one part. Omitting it is insufficient for
a non-stream list. The worker needs `fromp` and `top` and writes a part file. In `inmem_execute` the two
iterators share `ctfvars` and the movie row. Preserve `binwrite_oritab` and the master's
`merge_algndocs` under the [project ownership rules](../../policies/layering_and_project_ownership_policy.md).
The worker also serves stream calls. Test eligibility explicitly before opening a device.

* **The first upload comes after defect repair.** `motion_correct_init` reads or decodes, applies gain
  and calls `cure_outliers`. The mask needs the native sum over all selected frames. Preserve the host
  mask and repair rules, including the existing EER limitations. Preserve random draws at
  `nthr=1`. The OpenMP frame loop may call `gasdev` for sparse valid neighbourhoods. Gain defects
  alone do not establish that this branch ran. Initially hold the native frames on the host,
  upload each repaired frame once in bounded batches, release it when safe and
  retain only cropped transforms on the card. This still costs at least 20.36 GB for RYPER's native
  float32 frames alone. Reducing that peak requires a separately measured storage or decoding design.
* **The timer includes more than an FFT.** It covers allocation, centred forward transform, Fourier
  clip, native release and the display sum with inverse transform. Compare that same work. Account
  for the before/after spectra in the iterator too. The global and patch searches reuse the movie.
* **The CTF handoff is a file today.** Motion writes and kills `forctf`. The strategy gets its name,
  CTF checks the file, reads, band-passes and back-transforms it, and the strategy removes the file
  and row key. The name also determines diagnostic names and appears inside `write_doc`. Retain that
  logical name. In the resident route bypass the file checks, write, read and deletion together.
  Preserve the effective filter, file precision and diagnostics. Keep the file path
  for other callers. The `mic` branch reads `intg` directly and must never delete it.

## Gallery and reproducible runs

Use `preproc_mlx_project` read-only. One scratch project per set and arm. Header census of all 244
movies on 2026-12-26, with verified working grids from `round2even` at 1.3 Å or native if coarser.
Check the grids against each record. The tar lists the same tutorial paths. Exclude it and all gains
from file tables. Here and below doses are in electrons/Å² and optics are Å/pixel, kV, mm, amplitude fraction.

| List and glob | Count and native data | Working grid | Optics and treatment |
| --- | --- | --- | --- |
| B `relion30_tutorial/Movies/*.tiff` | 24 Deflate, 16 bit, 3710 × 3838 × 24 | 2526 × 2612 | 0.885, 200, 1.4, 0.1. Adjacent `gain.mrc`, dose 30.648 from NOTES and the [tutorial](../../../docs/tutorials/betagal/index.md). |
| R `RYPER/movies/*.tiff` | 100 LZW, 8 bit, 11520 × 8184 × 54 | 3588 × 2550 | 0.405, 200, 2.7, 0.1 per readme. `RYPER/gain/gainref_05_23_2022_flipy.mrc` as given, `flipgain=no`. Use the profile's 40.5 estimate as a fixed workload. |
| S `SLC/movies/*.eer` | 100 EER, 4096 × 4096 × 1080 raw | 2306 × 2306 | 0.732, 300, 2.7, 0.1 per readme. Upsampling 1. Explicit `eer_fraction=20` and 40 give 54 and 27 fractions. Use the supplied EER gain and omit dose weighting for the timing controls. |
| C `cistem_tut/Movies/*.mrc` | 20 mode 2, 1240 × 1200 × 50 | 1240 × 1200 | 1.5, 300, 0.0 from info.txt, assumed SIMPLE default 0.1, dose 100 from 50 × 2. No gain. Native MRC control distinct from x86 D3. |

For S pass `gainref="$GALLERY/SLC/gain/20231208_160118_EER_GainReference.gain"` without a manual flip.
All 100 EER headers name this 4096 × 4096 float32 gain. The decoder handles the orientation of
`.gain` itself. The headers report 0.704843336 Å, different from the gallery readme.
Their total doses span 22.608–30.038 electrons/pixel. The x86 D2 setup used 0.693 Å, a gain and 55.2
electrons/Å². Keep the local controls labelled separately. Do not infer a common dose from one movie.
Before using S for science, verify calibrated sampling, pin the dose convention and rerun both
arms with matching metadata. The timing controls can proceed independently.
C has no x86 counterpart. D3 is FlipQR with different dimensions, frame count and storage.
Do not compare MRC read rates across these machines.

For example, in an empty scratch directory with `GALLERY` set to the gallery root and the installed
`simple_exec` on PATH, use the following CPU smoke test.

```bash
export SIMPLE_QSYS=local SIMPLE_SEED=1 LC_ALL=C
printf '%s\n' "$GALLERY"/cistem_tut/Movies/*.mrc | head -n 2 > movies.txt
simple_exec prg=new_project projname=gallery dir=.
simple_exec prg=import_movies projfile=gallery.simple filetab="$PWD/movies.txt" smpd=1.5 kv=300 cs=0.0 fraca=0.1
simple_exec prg=preprocess projfile=1_import_movies/gallery.simple total_dose=100 nparts=1 nthr=4
```

For B, R and S set `smpd_downscale=1.3` and use the corresponding import, gain and dose options above.
Keep ordered absolute paths, input sizes, revisions, build options, machine report, command lines, logs,
project rows, products and `BENCH/` together in scratch. Fix movie order and process boundaries.
Only `nthr=1` supports identity, calibration and paired scientific tests. As `seed_rnd` documents,
OpenMP calls take seed offsets in no fixed order. At higher thread counts even a fixed seed leaves
run-to-run variation in both work and time. Measure it with CPU–CPU repeats at each thread count.

## Autonomous execution

These are the original run instructions. The local implementation run has stopped.
Checkpoint each list and implementation milestone. Keep the run outside SIMPLE as in the
[autonomous run guide](../../guides/how2run_autonomous_agents.md).

| Run | What it may do | What ends the run |
| --- | --- | --- |
| `preprocess_m2` | Use the frozen Release install for Phase 0's local timing and one-thread repeatability. Then do Phase 1 in scratch with the installed binding. | Report the ranking, error, memory and transfer tables, failures and next decision. Stop before production edits even on success. |
| `stream_profile` | Continue the existing quiet x86 campaign on its own node, with its own fixtures and driver. | Attach the cost, layout, host ceiling and contention results to the decision. No extrapolation from the Mac. |
| `preprocess_base` | Fold the remaining Phase 0 controls into Phase 2. Preserve the unchanged executable and CPU results separately. | Freeze thresholds, verify controls and seal judgment data before scientific comparisons. |
| `preprocess_port` | In a private M2 tree implement Phases 2–4, then run Phase 5 locally. Deliver both backends and a Blackwell test handoff. | Require in-scope diffs and verified milestones. Report all incomplete gates, including on a negative performance result. |
| `preprocess_m5`, `preprocess_cuda` | Repeat Phase 5 on the same reviewed source snapshot on each target. | Return paired results and qualification logs. Deployment and defaults remain separate decisions. |

### Instructions for `preprocess_m2`

1. Read the supplied plan, AGENTS.md, the verification skill and the GPU porting guide. Compare the
   source revision, Release binary's reported revision, MLX binding and gallery with the record.
   Save their identities, host configuration and input manifest. Run only in the assigned scratch
   directory. Treat the gallery, checkout, installed dependencies and tools as read-only. No remote
   jobs, package installation, source changes, Git writes, other agents or publication.
2. Execute the Phase 0 M2 matrix below, then the mandatory Phase 1 measurements. No rebuilds,
   seed calibration or production edits here. Keep the gain on S and use 0.732 Å for timing only.
   Report alternative grid timings separately. Leave scientific acceptance of S pending.
3. Before GPU results, record the reference implementation, comparison metrics, limits and the source
   of each limit. Where limits depend on pending calibration, report errors and mark acceptance
   pending. Check `prg=info_machine` in the execution context. If Metal is hidden, request automatic
   review for the specific device check and local probe commands. On refusal record the reason.
   Complete independent CPU work. Never substitute an MLX CPU run for a GPU measurement.
4. Keep `manifest.json`, an append-only `runs.tsv` and raw evidence per attempt. Include case ID,
   list or shape, flags, seed, threads, start/end, exit code, product counts, checks and artifact
   directory. Atomically replace `progress.md` after each case with completed IDs, running PID and
   next action. Check for `STOP` and the profile's 200 GB free-space floor before each case. Drain the
   active case and write the report on a stop. Never clean up another run to free space.
5. On restart read the last report and any `rulings.md`, inspect active processes and verify the
   manifest against the frozen inputs. Reuse only completed cases with intact evidence. Quarantine
   interrupted output and use a new attempt directory. Stop on drift, unresolved ownership, repeated
   failure, or any required change outside scratch. Record exact commands and diagnostics. Do not
   repeat a benchmark simply because its result was disappointing.
6. Write `report.md` even for a partial run when possible. Give observed versus expected counts,
   step times, spread, work, memory, accuracy, evidence paths, deviations, pending gates and the
   exact next action. Finish with `MEASURED`, `PARTIAL` or `BLOCKED`. A successful CLI exit alone
   proves no phase passed. No automatic retries after a usage limit or authentication error.

### Handoff to implementation

The M2 implementation uses Codex CLI with the `arun` snapshot, path check and diff tools.
The driver checks the frozen table between sessions. It does not install a pre-edit hook.
Read the allowed paths before each edit. A path violation stops advancement for review.
The current `arun` excludes untracked files. Before the first phase, verify the plan in the private
copy or copy just the missing note from the pinned local checkout and verify its digest. This
bootstrap copy must appear in the review diff if the note was untracked. Pin the
base, freeze the list of permitted paths for that phase from the file table, and save a starting
snapshot including new files. Afterward compare actual changes including untracked files against it.
Keep the per-phase and cumulative diffs, test logs and report outside the copy. If master advances,
review changed owners and repeat affected controls before carrying the work forward. Never merge,
commit, push or overwrite the maintainer's tree. A stop report names the failed gate, evidence and
smallest decision needed. A ruling cannot waive a scientific, identity, memory or build gate.

## Phases and exits

### 0. Measure the unchanged CPU route

**Local timing — `preprocess_m2`.** Use the frozen Release install. An arm is one set, one
`nthr` and, for S, one grouping. Use bytewise filename order. Block 1 takes the first five B and C
and positions 1, 6, 11, 16, 21 of R and S. Later blocks continue the same selection without overlap.
Use `SIMPLE_SEED=1` and a fresh local `prg=preprocess nparts=1` command per list.

* Loop over 4, 8, all cores (24 on this M2 Ultra), 1. Within each run B, R, S20, S40, C in order.
  S20 and S40 mean raw frames per fraction. Repeat the entire sequence in reverse arm order,
  retaining movie order within each list. That is 20 arms × 2 passes × 5 movies, **40 lists and
  200 observations**. Verify the available physical cores from `info_machine` and actual worker
  threads in `PREPROCESS`. Record the core mix, cache conditions and load. Run serially.
* Compare the one-thread duplicates for identity. For every arm report absolute CPU–CPU differences
  in list wall, exclusive step times and work counts. Separate first movie from steady state.
  If the largest exclusive step changes between repeats, extend that arm to all four blocks.
* Match `MOTION_CORRECT` and `CTF_ESTIMATE` by movie and worker. Require one of each per movie,
  all rows merged and ≥95% accounting in each record (profile rule). Rank exclusive wall steps.
  Separate thread-seconds. Reconcile with `PREPROCESS` and elapsed command time through merge.
  Report bytes at each boundary, host remainder and T/(T−P) for removable time P.
* Take list peak RSS from the worker's **`PREPROCESS` → `peak RSS (bytes)`**. It is the lifetime
  high-water mark of that PID (`getrusage(RUSAGE_SELF)`) at report time. Check PID and lane launch
  per list. A lane reused across jobs contaminates the peak. Flag it and repeat in a fresh worker.
  Do not subtract high-water marks or use the master's peak. Record MLX allocation peaks separately.
* For the optional `forctf` change, screen with motion's `micrograph writing` plus CTF's
  `reading and filter`. The first includes `intg` and the second includes required filtering.
  R's temporary image payload is 36.6 MB. If even that combined time cannot exceed CPU repeat
  spread on the list, retain the file. Otherwise isolate write/read/delete cost on the same
  storage and cache state with scratch replay, excluding filtering and persistent writes.
  That screen decides whether to pursue a standalone CPU file change. The CPU keeps the file.
  The GPU experiment includes the resident handoff for every eligible set under decision 3.

**Scientific baseline — `preprocess_base`.** In a private copy build Release and Debug and run
the [verification gates](../../../.github/skills/verify/SKILL.md). Match the measured Release
revision and reproduce the controls. At `nthr=1` freeze the thresholds and CPU data for seeds
101–115 as specified below. Use the five selected movies per set in block 1 and S20 only for S.
Count S as provisional until its metadata is confirmed. Keep seed outputs 111–115 sealed from
calibration. Frozen CPU jobs may run during independent coding. Never measure a performance pair
under that load. Reconcile x86 cost and layout separately when available.

**Scheduling estimates.** These estimates use the smoke timings, not a measured scaling curve.
One movie per arm type at four threads totals 61.3 s. Allowing four times that for one thread
and the four-thread time for eight and all cores gives 10 × 61.3 × (4+1+1+1) ≈ 1.2 h of worker
time in block 1, including about 21 min for ten one-thread R movies. Budget 2–5 h for local
lists including launches and possible extensions, plus time for writing and running the FFT probe.
Allow 12 h per M2 attempt and checkpoint each case. Start winding down after 11 h.
Base calibration, controls and reserved CPU
pairs are separate work. At the same assumed one-thread cost, 15 seeds × 5 movies × 54.7 s × 4
≈ 4.6 h for 300 observations before builds and tests. Reserve a day and use a 48 h session timeout
for `preprocess_base`. Reforecast from the first measured one-thread lists and report overruns.

**Exit.** Keep the local baseline, independent scientific controls and stream profile as separate
records. Report disk, decoding and layout constraints. Missing stream measurements block stream claims.

### 1. Test the transforms on M2 without production kernels

Use the installed mlx-fortran binding in scratch following the profile's Phase 5. **Every grid in
this table is mandatory**, including the two alternative S grids. There are ten distinct shapes.

| Case | Native | Working or alternative | Reason |
| --- | --- | --- | --- |
| B | 3710 × 3838 | 2526 × 2612 | 3838 = 2·19·101, 2526 = 2·3·421, 2612 = 4·653 |
| R | 11520 × 8184 | 3588 × 2550 | Largest native frame and memory demand |
| S | 4096 × 4096 | 2306 × 2306 | 0.732 Å gives 2306 = 2·1153 |
| S sensitivity | same | 2220 × 2220 and 2184 × 2184 | Header 0.704843336 Å and x86 0.693 Å respectively at 1.3 Å. 2220 = 4·3·5·37 |
| C | 1240 × 1200 | same | No crop |
| CTF tile | 512 × 512 | same | Spectrum box |

For each shape time forward and inverse separately on **CPU FFTW float32 and GPU MLX**, batches
1, 2 and 4 plus short tails. Report FFTW planning separately, worker and FFTW thread counts,
seconds per frame at one, four and all cores, and the GPU's host threads. Mirror SIMPLE's parallel
frame loop with single-thread plans and its actual threading for single images. Use repeated
completed timings, with first evaluation separate. No padding to a convenient size.

Time each native-to-working chain including all three S crops. Count actual transforms by branch.
The patch search needs real frames. Accepted patches sum warped real frames and, with dose, take
a forward/inverse round trip. The global fallback calls forward on the frames and inverse on both
sums. An already transformed frame can skip the forward work. Include the display sum and CTF
filter. Report upload, crop, readback, waits, live and temporary peaks and largest allocation.
Time the complete chain separately without intermediate waits, and include an immediate fetch
control. Use repaired frames, asymmetric impulses, DC, edge sinusoids, noise and adjacent strong,
weak and zero frames.

Recompute from the same stored samples using an independent FP64 FFT and explicit frequency mapping,
cross-checked with direct double DFTs on small rectangles. Match `fwd_ft`'s origin shift and 1/(Nx Ny),
first-axis half spectrum, signed second-axis mapping in `clip`, Nyquist planes and unscaled inverse.
Use explicit real sizes and the forward normalization convention in MLX. Check both the clipped
complex spectrum and inverse image. Report max absolute and relative L2 error by frame, absolute
leakage on zero input, high-frequency error and the recovered shift. Use the public inverse in `f3f95cd`, which
isolates images in a batched real inverse. Compare every batch member to its isolated
result. Reject a bad batch size even if the aggregate error passes.

**Exit.** Require all ten shapes, both directions and both backends at every batch size, with
explicit failures for missing or refused cells. Report times, memory fit and accuracy against the frozen
reference tests. Use timings to choose initial batches and bounds. Judge performance on the
integrated list after Phase 4. Record unsupported sizes and stop for review if a required grid
fails. Do not hide a failure by changing sampling or the method.

### 2. Establish the CPU contract and route

Freeze the input manifest and CPU controls. Trace the production caller and use host test
doubles to exercise the two domain ports, including the held sum and failure cleanup.
Keep the original file route for CPU and as a comparison. Follow the
[porting guide](../../guides/how2port_to_gpu.md). Use `parts_mlx_key` before dispatch, then
`open_gpu_route` and one `gpu_session` in the worker for its list. A master resolves `auto` once.
A worker handed `yes` must stop with the reason on refusal. A direct `auto` may fall back with a log
at startup only. No mid-list switch after load. Record route, waits, bytes and calls in the existing
records. Keep MLX handles on the initial thread. Drain, release movie data and reset state on all
exits. Close the session last.

Size the overlapping host and device allocations with checked 64-bit counts, including FFT workspace,
queued frames, real and Fourier copies, patches, both sums, CTF tiles and cache. Count shared memory
once on Metal. Limit the queue before refusing a load. Include a second movie of another shape,
exact fit, one byte short, partial batches, two kills and a new job in the same process.

Follow `simple_master_gpu_pass` for the lifetime of a step, `simple_ptcl_prep_device_mlx` for
FFT chains, `simple_projector_device_mlx` for custom kernels and `simple_rec_device_mlx` for
resident iterative work. Use separate motion and CTF abstract ports, factories and concrete
implementations in their own `mlx/` folders. Keep orchestration in the strategy. Only device code
sees handles or kernel grids. Pass the plain sum through `class(gpu_array), allocatable` with
`hold_array` and `held_array` in the respective devices. Record producer, last consumer, lifetime,
dtype, shape and bytes for each large array. Charge the held sum once during overlap.

Use portable MLX operations or a single custom body assigned to `source` and `cuda_source` with
the existing `simple_gpu_kernel_text` headers. No private backend dialect, MLX matrix products,
Metal-only fast path or CPU substitution for CUDA. Check for reversed storage order, bounded
indices, subgroup width, shared memory, tails, uniform barriers and finite reductions. Check
statuses through completion. Include every new kernel, dtype and asymmetric unit case in
`scripts/mlx_cuda_text.py`. Inspect the listing and treat a missing case as unfinished.

**Exit.** Stand-in and unchanged CPU tests pass in both builds. Verify absent, `no`, `yes`, `auto`,
invalid key, no device, refusal and unsupported jobs at the route boundary. Repeat through the
production entry once the concrete devices exist. Publish the UI entry only with a working route.
Assert that stream and multiple parts cannot open the GPU.

### 3. Keep motion data on the card

Start with the first C movie for rapid iteration, then S20 for patch cost. Cover B, S40 and R
before drawing conclusions. Start at one frame per transform, trying four on C. Batch independent
search work even when the FFT batch is one. Bound native queues before evaluation and release
native buffers promptly. Never repeat the unbounded R batch-four graph. Use the centred FFT and crop.
Keep scaled frames through the global
leave-one-out discrete and continuous searches, corrective shifts, patch searches and warps. Batch
independent patch or candidate evaluations. Keep solver decisions, random starts, polynomial fitting,
retry and acceptance on the host initially. Return small scores, gradients, shifts and diagnostics.
Preserve the scaled sampling passed to CTF, the reference frame and the two sets of coordinate units.
Make the plain `forctf` average before dose weighting. Form `intg` with the alignment weights and the
optional dose weights. Fetch persistent products for the existing writers. Account for preview spectra.
Do not fetch a movie stack for each search or sum.

**Exit.** Known-motion, model, weighting and real-movie comparisons pass for global, accepted patch,
retry and fallback. Show per-movie transfers and measured peaks within the admitted budget. Retime
the list after each extension. A file between motion and CTF is an intermediate checkpoint only.
Continue to the resident fit even if motion alone loses time. Identify any residual host bulk work.

### 4. Fit the plain sum on the card

Consume the held plain sum directly, at the same precision and origin as the file round trip.
Pass the logical name, scaled dimensions and sampling through the strategy. Move the effective
filter and back-transform onto the device. Preserve `gen_tiles` geometry, normalization,
edge subtraction, tile FFTs, mean and patch spectra. Reuse the fit's grid search, lattice of starts and continuous refinement
([record](../completed/ctf_fit_without_evolution.md); the fit draws no random numbers).
Measure batched candidate costs, gradients and waits before moving optimizer control. Preserve
limits, tie order, phase branch, patch polynomial, resolution,
ice statistics, diagnostics and row fields. Report exactly which work runs on each side.

Keep the plain sum, tiles, spectra and bulk objective data live through their last consumers.
Only small solver records, reference decisions, diagnostics and permanent outputs may return.
Preserve host file behaviour for all other callers. Compare the same fit across a deliberate
file boundary in a test build or fixture without introducing a second user key. Isolate the
effect of residence and avoid counting the filter or persistent writes as avoided work.

**Exit.** Require evidence from a real `prg=preprocess mlx=yes` list. Assert zero spill or
fetch/re-upload of movie stacks, zero temporary plain-sum file traffic and zero host round trip
of that sum for fitting. Trace calls, transfer bytes by category, bounded waits, peaks and output
counts on each movie. Verify fit tests, motion products, the CTF document name, row cleanup,
persistent diagnostics and unchanged CPU paths. A partial port remains a checkpoint.

### 5. Tune and qualify

**Science.** Pair CPU and GPU at `nthr=1` only, seeds 111–115, same list and order. Apply the
frozen acceptance tests below. Run the one-thread identity checks separately.

**Performance.** Measure on M2 before handoff. Tune admitted batches on M5. On each machine record available physical cores and
the GPU route's requested and observed host team size, CPU time and utilization. Keep four threads
as the p01 proxy and eight as a scaling point. Measure CPU–CPU spread at every tested thread
count, including the GPU's host count. Use matched workloads and fixed grouping. Interleave
CPU–GPU then GPU–CPU for each block on both Macs and Blackwell, recording CUDA cache state.
Report all four blocks, work counts, list wall, step times, peak bytes and waits. Multi-thread
differences include stochastic variation and cannot decide scientific equivalence.

**Decision 5.** Before timing, freeze the same work interval from the first repaired frame
through completed fitting and required host returns. Include device setup, necessary host work,
transfers, waits, cleanup and persistent output costs exactly once. Reconcile with full command
wall through merge, including input, gain, repair and startup. Report cold and warm times,
frame and candidate counts and iteration differences. Do not add projected component savings.
Compare the GPU configuration against the fresh **all-core CPU** lists on the same
machine. Require (CPU − GPU)/CPU > 30% on the replaced computation including transfers and waits.
Both paired whole-list savings must exceed the absolute all-core CPU–CPU wall difference for
each claimed workload. Disclose any faster CPU layout and also beat it before claiming the
standalone route wins. Report regressions and withhold unsupported claims.

**Blackwell handoff.** Supply a portable patch, base and binding revisions, source checksums,
ordered input manifest, driver commands and acceptance checklist following the
[Blackwell guide](../../guides/blackwell_test_handoff.md). In a private Linux tree build the same
code with CUDA MLX and the fixed binding. Verify `prg=info_machine`, custom kernels and cache,
run `bash scripts/run_mlx_qualification.sh cuda build`, inspect its status and repeat cold and
warm production lists with actual GPU route logs. Check budgets against separate VRAM, largest
buffer and context overhead. Record GPU, driver, toolkit and runtime versions. Mark this pending
on M2. A host parse or emulation cannot establish NVIDIA correctness or speed.

**Exit.** Record results, failed attempts, deviations and untested cases here, update the GPU list and
index. Give placement the peak per worker, thread demand, startup cost, residual reading/decoding
time and whether a bounded read-ahead experiment is warranted. Actual p01 deployment, its rate test
and any default change require separate decisions.

## Checks that apply across phases

| Change | Required evidence |
| --- | --- |
| 0–1, measurement | Repeat the base. Fix controls and thresholds before scoring a device. No production edits. |
| 2, identical wiring, and every unaffected path | At one thread and seed 1 compare against the frozen base bytewise for `intg`, models, STAR, CTF documents, thumbnails and diagnostics, and compare printed rows after normalizing run roots. Use the profile's Phase 0 exclusions. Check the merged project, movie order and missing-input cleanup. |
| 3–5, numerical changes | Independent reference, truth fixtures, held-out movie comparisons, measured traffic, peak and speed. Show a planted sign, indexing, weighting and phase error each fails its own assertion. |
| Every production change | Static and fast gates, MLX off and on, the affected units normally and reversed, platform qualification and production entries below. |

Follow the [precision policy](../../policies/precision_validation_policy.md). Test float32 work and
bounded partials on CPU first, with sensitive combinations and final decisions in double. Require
agreement where the reference resolves a choice and error below a tenth of the smallest applicable
consumer threshold. The base run records all cutoffs and units before device scoring. Run all
calibration, controls, identity and scientific comparisons with `nthr=1`. For continuous
real-data metrics without a threshold, propose twice the largest within-movie absolute CPU difference
over calibration seeds 101–105, per metric and set. Check this rule first on independent CPU seeds
106–110, then compare paired results on seeds 111–115 on the same five movies. A zero spread requires
identity. Block scientific acceptance on a failed control or an unphysical tolerance.
Keep independently testable prototype work moving and report the affected comparisons unscored. Never tune a limit on device results.
Keep precision stress tests and statistical workflow variation separate.

* Apply the [motion validation list](../../policies/motion_correction_policy.md#validation-and-change-control).
  Include zero motion, signed subpixel shifts, known local fields on a rectangle, EER leftovers, gain
  orientation and defects, dose endpoints, contrast scaling and reference changes. Compare trajectories
  and evaluated local shifts in scaled pixels, patch decisions, both sum images and downstream model
  reads. For uniform constant frames check plain mean and, with dose, constant divided by √N.
* Test synthetic spectra with known defocus, astigmatism and phase, including Cs zero, phase wrap,
  weak signal and patches. Compare defocus axes up to swap and 90° rotation, canonical phase modulo
  2π, fit score, resolution, ice and defocus at particle centres. Respect the
  [phase](../../policies/phase_shift_ctf_policy.md) and [microscope](../../policies/microscope_parameters_policy.md)
  contracts. Exercise the simulated movies directly through both preprocess routes. Keep the
  `stream_preproc` truth limit of 0.20 µm on its fixture. Its unchanged stream run checks CPU compatibility.
* Run `simple_exec test=` entries `unit_motion`, `unit_image`, `unit_numerics`, `unit_project`, `unit_ui`,
  `unit_stream`, `stream_preproc`, `simulated_workflow suite=1jxy` and `suite=6vxx`. Register device
  cases in `gpu_route mlx=yes`. Run `scripts/mlx_cuda_text.py` list, check and run with planted failures
  where supported and `scripts/run_mlx_qualification.sh` for cpu, metal and cuda. Text checks alone
  cannot qualify CUDA. No gates waived, no weakened tolerances and no promotion on a single seed.

## File table

Use the following settings for `preprocess_port` in `arun`. Freeze this section including its
heading in the run's `file_table.md`. Check `fence.py list` for 2, 3, 4 and 5 before launch. Phase 5 runs locally first.
A new file needs a reviewed change in the frozen table before use. There are no source edits in 0 or 1. Plans and the review report are permitted separately by the driver.

```bash
PLAN=AI_notes/notes/planned/preprocess_on_card.md
PLAN_DONE=
ALLOW_TABLE="## File table"
PATH_BASE=
COMPANION=
PHASES="2 3 4 5"
CONTINUE_SESSION=0
PHASE_TIMEOUT=48h
```

Each path starts at the repository root. Proposed files are listed individually. The fence reads
phase numbers literally. Phase 5 may tune the listed device work on M2 and M5. CUDA qualification uses
that exact snapshot and reports deviations before any fix.

| File | Work | Phases |
| --- | --- | --- |
| `src/main/strategies/parallelization/simple_preprocess_gpu_pass.f90`, `src/main/strategies/parallelization/simple_preprocess_gpu_pass_tester.f90` | Worker session, admission and integration tests | 2, 3, 4, 5 |
| `src/main/commanders/test/simple_test_preprocess_fixture.f90`, `src/main/commanders/test/simple_test_motion_device_fixture.f90`, `src/main/commanders/test/simple_test_ctf_device_fixture.f90` | Independent controls and doubles | 2, 3, 4, 5 |
| `src/main/motion/mlx/simple_motion_frames_mlx.f90`, `src/main/motion/mlx/simple_motion_search_mlx.f90`, `src/main/motion/mlx/simple_motion_sum_mlx.f90` | Frame, search and sum kernels if split | 3, 4, 5 |
| `src/main/ctf/mlx/simple_ctf_tiles_mlx.f90`, `src/main/ctf/mlx/simple_ctf_cost_mlx.f90` | Tile and objective kernels if split | 4, 5 |
| `src/defs/simple_defs_motion.f90`, `src/defs/simple_defs_ctf.f90` | Domain constants where shared | 2, 3, 4, 5 |
| `scripts/mlx_cuda_shim.cpp` | Host checks for newly used portable primitives only | 3, 4, 5 |
| `src/main/strategies/parallelization/simple_preprocess_strategy.f90` | Route, session, measurement and resident handoff | 2, 3, 4, 5 |
| `src/main/ui/simple/simple_ui_preproc.f90`, `src/main/commanders/simple/simple_commanders_preprocess.f90` | Scope and existing key | 2, 3, 4, 5 |
| `src/main/motion/simple_motion_correct.f90`, `src/main/motion/simple_motion_correct_iter.f90` | Frame preparation, sums, products and resident handoff | 2, 3, 4, 5 |
| `src/main/motion/simple_motion_align_hybrid.f90`, `src/main/motion/simple_motion_patched.f90`, `src/main/motion/simple_motion_correct_utils.f90` | Alignment, weights and polynomial evaluation | 2, 3, 4, 5 |
| `src/main/image/simple_ft_expanded.f90`, `src/main/image/simple_ftexp_shsrch.f90` | Expanded Fourier cost and shift search if needed | 2, 3, 4, 5 |
| `src/main/image/simple_image_ops.f90`, `src/main/image/simple_image_geom.f90`, `src/main/image/simple_image.f90` | Dose weighting, warp and sum, and declarations if needed | 2, 3, 4, 5 |
| `src/main/ctf/simple_ctf_estimate_iter.f90`, `src/main/ctf/simple_ctf_estimate_fit.f90`, `src/main/ctf/simple_ctf_estimate_cost.f90` | CTF input, spectra and costs | 2, 4, 5 |
| `src/main/motion/simple_motion_device.f90`, `src/main/motion/simple_motion_device_factory.f90`, `src/main/motion/simple_motion_device_tester.f90` | New motion port, factory and tests | 2, 3, 4, 5 |
| `src/main/motion/mlx/mlx.inf`, `src/main/motion/mlx/simple_motion_device_mlx.f90` | New motion implementation and folder description | 3, 4, 5 |
| `src/main/ctf/simple_ctf_estimate_device.f90`, `src/main/ctf/simple_ctf_estimate_device_factory.f90`, `src/main/ctf/simple_ctf_estimate_device_tester.f90` | New CTF port, factory and tests | 2, 4, 5 |
| `src/main/ctf/mlx/mlx.inf`, `src/main/ctf/mlx/simple_ctf_estimate_device_mlx.f90` | New CTF implementation and folder description | 4, 5 |
| `src/main/mlx/simple_gpu_traffic.f90`, `src/main/mlx/simple_gpu_traffic_tester.f90` | Traffic counters if needed | 2, 3, 4, 5 |
| `scripts/mlx_cuda_text.py` | Device globs and planted cases | 3, 4, 5 |
| `src/main/commanders/test/simple_commanders_test_class.f90`, `src/main/ui/simple_test/simple_test_ui_class.f90` | Suite registration and help | 2, 3, 4, 5 |
| `src/main/motion/simple_motion_align_hybrid_tester.f90`, `src/main/motion/simple_motion_model_tester.f90`, `src/main/image/simple_ftexp_shsrch_tester.f90` | Motion controls | 2, 3, 4, 5 |
| `src/main/ctf/simple_ctf_estimate_cost_tester.f90`, `src/main/ctf/simple_ctf_tester.f90` | Fit controls | 2, 4, 5 |
| `AI_notes/policies/mlx_backend_policy.md`, `AI_notes/policies/motion_correction_policy.md` | Delivered contracts only | 3, 4, 5 |
| `docs/algorithms/motion_correction.md`, `docs/algorithms/ctf_estimation.md`, `docs/reference/programs/preprocess.md` | User guidance and regenerated command page | 3, 4, 5 |
| `AI_notes/specification/fortran-indexes/api_index.md`, `AI_notes/specification/fortran-indexes/module_graph.dot`, `AI_notes/specification/fortran-indexes/module_index.md`, `AI_notes/specification/fortran-indexes/modules.md`, `AI_notes/specification/fortran-indexes/symbol_index.csv` | Regenerate only | 2, 3, 4, 5 |
| `AI_notes/notes/README.md`, `AI_notes/notes/planned/gpu_port_status.md` | Status and evidence links | 4, 5 |

## Progress

**2026-12-27 · completed M2 measurement and new ruling.** The corrected binding passed 68/68
Metal groups, up from 47/68, and FFTW passed 68/68. All 2,508 resident inverse comparisons
passed, with identical output across batch sizes. All 52 CPU lists (260 movie observations)
passed accounting. The 184 one-thread repeat checks and 368 cross-run checks matched. Of 28
file replays only S40 cleared its paired all-core spread. This is insufficient evidence for
a standalone file optimization. The resident prototype tests a different question, including
reuse throughout search, alignment, summation and CTF.

| Five movies | 24-core wall pair (s) | Patch or reading leader | Warm resident frame inverse at batch 1 / 4 (ms) |
| --- | --- | --- | --- |
| B | 23.587 / 22.978 | Patch | 6.327 / 6.597 |
| R | 97.140 / 95.949 | Reading / patch | 8.189 / 9.699 |
| S20 | 35.522 / 36.775 | Patch | 5.594 / 5.770 |
| S40 | 20.943 / 20.908 | Patch | 5.595 / 5.792 |
| C | 9.766 / 9.683 | Patch | 0.520 / 0.260 |

C alone gained from inverse batching. Its projected crop saving at batch four cleared this
run's 0.083 s repeat spread and missed the previous 0.215 s. S20 and S40 favoured one frame.
The earlier unbounded R movie at batch four used 233.27 GB. The rerun omitted only that case,
retaining short transforms and the bounded inverse. This initial measurement did not time a production GPU list.
Evidence in the local run `preprocess_m2_f3f95cd`, files `report.md`, `comparison.tsv`,
`supplementary/summary.tsv` and `evidence/final_check.log`. The maintainer authorized the
integrated experiment and shared NVIDIA implementation after reviewing these results.

**Review, 2026-12-26.** The initial matrix missed the all-core comparison and singled out one
native FFT. The revised matrix covers every working grid and separates serial science from
threaded timing. The source check found that accepted patches sum in real space, and that both
file timers include work a resident handoff must still do. The handoff now has its own cost test.
The `arun` table uses literal paths, including the owners of the shift cost, polynomial, dose and warp.

**2026-12-26, preparation only.** Existing install `4a9be1fc`, M2 Ultra, 192 GiB, mlx-fortran
`bb8a7ce`, MLX 0.32.5. `prg=info_machine` opened Metal with custom kernels outside the sandbox.
Four threads and seed 1, one pass on the first movie of B and R and the first two of C. The first S
movie ran initially without gain, then with the supplied gain at both groupings. All runs
produced `intg`, model, STAR, CTF document and diagnostic, with no
`forctf` image left. C had two merged records. All working grids matched. These are worker seconds
from a smoke test with uncontrolled load and cache. C gives totals over two movies. Peak RSS is decimal GB.
RSS comes from each list's worker `PREPROCESS` record. Both S runs with gain reported eight
defect locations including gain defects. The project row retained
1080 raw frames in both. Use the motion record for the number of fractions actually transformed.

| List | Read | EER decode | Transform and crop | Patch search | Global CTF refinement | Worker total | Peak RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| B | 0.551 | — | 1.484 | 1.707 | 0.836 | 8.469 | 3.10 |
| R | 5.060 | — | 11.452 | 4.505 | 0.760 | 32.045 | 24.80 |
| S, 54 without gain | 0.089 | 0.562 | 1.372 | 4.017 | 0.781 | 10.584 | 7.94 |
| S, 54 with gain | 0.088 | 0.528 | 1.361 | 3.942 | 0.799 | 10.559 | 7.91 |
| S, 27 with gain | 0.088 | 0.397 | 0.707 | 1.863 | 0.902 | 6.600 | 4.49 |
| C × 2 | 0.137 | — | 0.301 | 1.945 | 1.933 | 7.264 | 1.99 |

The selected columns omit other work, including gain correction (0.243 and 0.198 s on S).
Changing fraction count changes the scientific input. Compare CPU and GPU at fixed grouping.
Accounting across the full records was at least 99.90%.
R makes the native transform worth testing. S makes patch search worth timing alongside it.
These smoke timings preceded the controlled M2 record above.
