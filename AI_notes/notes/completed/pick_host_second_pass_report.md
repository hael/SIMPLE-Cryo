# Picking on the host, second pass: the report

The report of the unattended run of 2027-01-01 to 02 on the dell that carried out the plan (deleted at the close:
section 14) in nine phases against the base `f550073a8f35` (master `be56d1c7b` with the plan). The run committed
nothing; section 14 has the commit. This page reads without the plan, whose Progress holds every phase's detail.
Paths under `scratch/` and `review/` are in the run's folder, `~/agent_runs/pick_host_second_pass/` on the dell.

## 1. The result

- **Segmentation is 2.1 times faster**: 1.921 to 0.907 s a micrograph at p01's four threads, the mean of the five sets. At
  one thread it is 3.3 times faster, 6.113 to 1.831 s. Non-local means gives 0.73 s of the gain at four threads and the
  carbon flags 0.27 s.
- **Reference picking is 1.35 times faster**: 0.931 to 0.689 s a micrograph at p04's eight threads, and 4.460 to 3.322 s
  at one.
- **The picks are the base's.** On the whole of the five sets (125 micrographs) no pick of either picker is without its
  match in the base's. Of 30,620 segmentation picks one changes, its diameter by 0.2 Å; of 42,141 reference picks
  five move, by at most 3.6 pixels of the micrograph; 244 of the 250 box files are the same bytes.
- **State has three lifetimes.** A picker builds what depends on the micrographs' size once and reuses it: one build over
  a job of one size, where the base built everything for every micrograph. The price is memory held between
  micrographs (section 2).
- **Four things wait for your ruling** (section 9): two steps that are slower than their timing floor by the letter of
  the plan and were kept, the memory a picker now holds, and the new row key `mic_ndiam`.

## 2. The design as it reads now

**A segmentation pick** (`picksegdiam%pick(mic, outcome, thumbfname, denfname, binfname)`) reads from top to bottom: the
last pick's values go; an empty micrograph ends here; the micrograph is resampled to 4 Å; `fit` makes sure of the
geometry's state; the carbon is flagged, and over 98 % of it ends the pick; the filter cascade; the threshold, erosion
and background component; the labels; the components in the diameter range become the picks; the products are
written. `outcome` is one of `SEGPICK_EMPTY`, `SEGPICK_CARBON`, `SEGPICK_NO_COMPONENT`, `SEGPICK_NONE_ACCEPTED`,
`SEGPICK_PICKS` (`simple_defs_pick.f90`).

**A reference pick** (`pickref%pick(mic, bank, bank_fine)`): the last pick's values go; the micrograph is resampled for
the two grids, low-passed on its spectrum; `fit`; the region of interest (ice, carbon); the coarse grid's positions,
scores and peaks; `refine_peaks`, which lists the candidates around each peak, scores them and keeps a winner a peak;
`separate_picks`, the separation rule and the cap. It is one picker with two grids; no array of the fine grid's size
is left but its image.

**The public interfaces that changed**

| Type or procedure | Interface now |
| --- | --- |
| `picksegdiam` | `new(moldiam_max)`, `pick`, `get_nboxes`, `get_centres`, `get_diameters`, `write_pos_and_diams`, `write_bench`, `kill`; beside it `write_diams_file`, `read_diams_file`, `diams_as_written`: the one writer and the one reader of a diameters' file |
| `pickref` | `new(pdensity, roi, nboxes_max, thres)`, `pick(mic, bank, bank_fine)`, `report_boxfile`, `report_thumb_den`, `bytes`, `free_storage`, `kill` |
| `pick_mic` | `new(pcontrast, backgr)`, `load(fname, smpd)` or `load(img, fname)`, `resample(smpd, img, lp)`, `flag_ice(mask)`, `kill` |
| `pickref_corr_batch` | `new(box, nrefs)`, `score_positions(mic, bank, positions, scores)`, `kill` |
| `cascade_filter` | `new(ldim)`, `denoise(mic)`, `apply(mic, mic_den)`, `kill` |
| `carbon_flags`, `ice_flags` (new modules) | `new` for a size, `flag`, `bytes`, `kill`; they replace `flag_amorphous_carbon` and `flag_ice` of `simple_micproc` |
| `segdiam_bin_picker` | beside it `prepicked` and `take_prepicks`: how p03 and `mini_stream` take p01's picks from a row |
| `local_maxima` (`simple_segmentation`) | the separation rule on a list of positions, for both grids; replaces `local_max_on_grid` |
| `nlmean2D_kernel` (`simple_image`) | its work arrays come from the caller |

**Three lifetimes.** `new` takes a job's settings. The first micrograph of a size and sampling builds the geometry's
state in the private `fit`; another size or sampling, or references of another box or number, builds it anew. The
p04 job refuses a second size.

| MB | beta-galactosidase | SAGA |
| --- | --- | --- |
| **process**: the references on both grids (reference picking) | 7.7 | 18.9 |
| **geometry**, segmentation at 4 threads: the spectrum, the images at 4 Å, the flags, the cascade's kernels and work arrays | 72.4 | 173.5 |
| **geometry**, reference picking at 8 threads: the spectrum, both grids' images, the flags, the coarse scores, the correlation's windows and products | 181.9 | 440.1 |
| **micrograph**, segmentation: the label image | 2.8 | 7.1 |
| **micrograph**, reference picking: the picks | 0.004 | 0.003 |

The base held nothing between micrographs. The counts do not compare with its records, which left out the flags' and
filters' own arrays; the resident peak of a process was not measured on either side.

## 3. The items

Each was compared with the tree before it. "Identical" means the same bytes in every box file, thumbnail, stack and
project row at one thread, on lists forwards, reversed and of mixed sizes where the item concerns state.

| Phase | Item | Kind | Gate and numbers | Decision |
| --- | --- | --- | --- | --- |
| 1 | a segmentation pick returns arrays and an outcome | identical | 15 of 15 cases the same bytes; 18 planted faults fail | in |
| 1 | `mic_ndiam` says that p01 picked | a new row key | every other key unchanged; projects without it are read as before | in |
| 1 | `mini_stream` reads diameters as p03 does | a defect repaired | with p01's picks the box falls from 264 to 910 pixels to 128 to 336, what its own picks give | in |
| 2 | non-local means one offset at a time | moves results (your ruling) | shares 1.000000; within its frozen tolerance; the same bits at 1, 4, 8 threads; 4.60 to 0.98 s at 4 threads | in |
| 3 | carbon clustering on matrices | moves results (your ruling) | the old bits after all: 250 of 250 masks the same; 1.87 to 0.56 s at 4 threads | in |
| 4 | segmentation's state by lifetime | identical | the same bytes; 1 build of 5; the step `labels` over its floor | in, marked |
| 5 | the fine search as a list | identical | the same bytes; 12 planted faults fail | in |
| 6 | the score's statistics from the window | rounding | shares 1.000000; 1.606 to 1.432 s at 8 threads for both grids | in, tables gone on both grids |
| 6 | the low-pass on the spectrum | rounding | shares 1.000000; the three steps it touches 0.255 to 0.163 s at 8 threads | in |
| 7 | the reference picker's state by lifetime | identical | the same bytes; 1 build of 5, 6 of 6 on mixed sizes; `coarse peaks` over its floor at one thread | in, marked |
| 8 | the building of segmentation's geometry has a line in its record | record only | the same bytes on every set's five and a list of three sizes | in |

Seconds in this table are summed over one micrograph of each of the five sets. No item was restored.

**The two items you ruled in, by the plan's R1.** Both are faster, every planted test holds, and no micrograph changes
between picked and rejected for carbon. Both matched shares are 1.000000 on every set (segmentation for non-local
means, both pickers for the carbon), so no cell is marked and there is no unmatched pick to list. Non-local means
changes one diameter on SAGA (55.8 to 56.0 Å). The carbon clustering changes nothing, because every patch counts 4096
pixels and dividing by a power of two is exact. Carbon shares: none on beta-galactosidase and cisTEM, 3 of SAGA's 41
micrographs (at most 2.5 %), 1 of RYPER's 20 (8.7 %), 4 of SLC's 20 (18.5 %). Picks are drawn on two micrographs a
set in `scratch/keep/review/review_p2_nlm/` and `review_p3f_carbon/`.

## 4. Seconds a micrograph, before and after

The base and the final code were timed interleaved, three repeats each, on five micrographs a set, held to the
performance cores, alone among this run's jobs, the one-minute load 1.0 to 2.0 at every start: 210 runs, all with exit
status 0. Every cell reads base to final. The steps of every set at every team are in
`scratch/keep/tables/p8_steps.md`, the floors in `p8_timing_compare.md`.

**Segmentation**, the total by set:

| Set | 1 thread | 4 threads (p01) | 8 threads |
| --- | --- | --- | --- |
| bgal | 5.001 to 1.419 | 1.558 to 0.727 | 0.997 to 0.626 |
| SAGA | 13.134 to 4.117 | 4.033 to 1.951 | 2.524 to 1.486 |
| RYPER | 6.771 to 2.005 | 2.189 to 0.986 | 1.415 to 0.877 |
| SLC | 4.137 to 1.192 | 1.320 to 0.632 | 0.859 to 0.572 |
| cisTEM | 1.522 to 0.423 | 0.502 to 0.238 | 0.325 to 0.200 |
| **mean** | **6.113 to 1.831** (3.34 x) | **1.921 to 0.907** (2.12 x) | **1.224 to 0.752** (1.63 x) |

By set at p01's four threads (steps under 0.003 s left out):

| step | bgal | SAGA | RYPER | SLC | cisTEM | mean |
| --- | --- | --- | --- | --- | --- | --- |
| background | 0.212 to 0.205 | 0.589 to 0.582 | 0.266 to 0.264 | 0.163 to 0.163 | 0.049 to 0.048 | 0.256 to 0.252 |
| cascade non-local means | 0.772 to 0.187 | 1.956 to 0.393 | 1.065 to 0.172 | 0.617 to 0.147 | 0.210 to 0.050 | 0.924 to 0.190 |
| threshold | 0.074 to 0.071 | 0.283 to 0.277 | 0.152 to 0.149 | 0.085 to 0.083 | 0.031 to 0.030 | 0.125 to 0.122 |
| carbon | 0.317 to 0.089 | 0.689 to 0.198 | 0.418 to 0.123 | 0.302 to 0.089 | 0.144 to 0.043 | 0.374 to 0.108 |
| cascade ICM | 0.049 to 0.050 | 0.138 to 0.139 | 0.074 to 0.075 | 0.044 to 0.045 | 0.017 to 0.017 | 0.065 to 0.065 |
| cascade median | 0.030 to 0.029 | 0.104 to 0.102 | 0.055 to 0.055 | 0.032 to 0.032 | 0.015 to 0.014 | 0.047 to 0.046 |
| transform | 0.021 to 0.021 | 0.083 to 0.081 | 0.019 to 0.019 | 0.020 to 0.020 | 0.004 to 0.004 | 0.029 to 0.029 |
| background component | 0.020 to 0.020 | 0.050 to 0.050 | 0.028 to 0.028 | 0.016 to 0.016 | 0.006 to 0.006 | 0.024 to 0.024 |
| reading | 0.018 to 0.015 | 0.041 to 0.035 | 0.045 to 0.042 | 0.014 to 0.013 | 0.005 to 0.005 | 0.025 to 0.022 |
| writes | 0.014 to 0.014 | 0.019 to 0.019 | 0.019 to 0.018 | 0.011 to 0.011 | 0.011 to 0.011 | 0.015 to 0.015 |
| resampling | 0.007 to 0.006 | 0.034 to 0.033 | 0.011 to 0.009 | 0.003 to 0.003 | 0.003 to 0.003 | 0.011 to 0.011 |
| cascade fused filter | 0.014 to 0.009 | 0.022 to 0.015 | 0.023 to 0.016 | 0.006 to 0.004 | 0.004 to 0.003 | 0.014 to 0.009 |
| labels | 0.004 to 0.004 | 0.011 to 0.013 | 0.005 to 0.007 | 0.003 to 0.003 | 0.001 to 0.001 | 0.005 to 0.006 |
| total time | 1.558 to 0.727 | 4.033 to 1.951 | 2.189 to 0.986 | 1.320 to 0.632 | 0.502 to 0.238 | 1.921 to 0.907 |

The steps' mean over the five sets at each team:

| Step | 1 thread | 4 threads | 8 threads |
| --- | --- | --- | --- |
| background | 0.522 to 0.522 | 0.256 to 0.252 | 0.193 to 0.190 |
| cascade non-local means | 3.627 to 0.390 | 0.924 to 0.190 | 0.470 to 0.157 |
| threshold | 0.124 to 0.123 | 0.125 to 0.122 | 0.124 to 0.122 |
| carbon | 1.408 to 0.379 | 0.374 to 0.108 | 0.205 to 0.064 |
| cascade ICM | 0.083 to 0.083 | 0.065 to 0.065 | 0.062 to 0.063 |
| cascade median | 0.153 to 0.152 | 0.047 to 0.046 | 0.026 to 0.024 |
| transform | 0.083 to 0.082 | 0.029 to 0.029 | 0.028 to 0.027 |
| background component | 0.024 to 0.024 | 0.024 to 0.024 | 0.024 to 0.024 |
| reading | 0.020 to 0.018 | 0.025 to 0.022 | 0.028 to 0.025 |
| writes | 0.020 to 0.020 | 0.015 to 0.015 | 0.019 to 0.019 |
| resampling | 0.009 to 0.009 | 0.011 to 0.011 | 0.012 to 0.011 |
| cascade fused filter | 0.028 to 0.018 | 0.014 to 0.009 | 0.020 to 0.013 |
| labels | 0.005 to 0.005 | 0.005 to 0.006 | 0.005 to 0.005 |
| total time | 6.113 to 1.831 | 1.921 to 0.907 | 1.224 to 0.752 |

A job's first micrograph takes 1.032 s at four threads (the base 2.005), a later one 0.876 (1.900); the building of the
geometry is 2 to 8 ms of the first. A whole run of five
micrographs, start to exit, takes 23.8 s over the five sets where the base takes 49.1.

**Reference picking**, the total by set, and the p04 job's picking at its eight threads:

| Set | 1 thread | 4 threads | 8 threads (p04) |
| --- | --- | --- | --- |
| bgal | 3.558 to 2.598 | 1.123 to 0.822 | 0.749 to 0.557 |
| SAGA | 10.050 to 7.843 | 3.186 to 2.464 | 2.066 to 1.559 |
| RYPER | 4.634 to 3.401 | 1.499 to 1.102 | 0.974 to 0.711 |
| SLC | 2.859 to 1.979 | 0.907 to 0.623 | 0.599 to 0.429 |
| cisTEM | 1.197 to 0.791 | 0.388 to 0.271 | 0.265 to 0.191 |
| **mean** | **4.460 to 3.322** (1.34 x) | **1.421 to 1.056** (1.34 x) | **0.931 to 0.689** (1.35 x) |

By set at eight threads (the references' two steps and the coarse position grid, under 0.003 s, left out):

| step | bgal | SAGA | RYPER | SLC | cisTEM | mean |
| --- | --- | --- | --- | --- | --- | --- |
| fine correlation | 0.186 to 0.161 | 0.488 to 0.399 | 0.248 to 0.220 | 0.138 to 0.125 | 0.067 to 0.060 | 0.225 to 0.193 |
| background | 0.142 to 0.142 | 0.406 to 0.403 | 0.194 to 0.184 | 0.145 to 0.146 | 0.037 to 0.038 | 0.185 to 0.183 |
| coarse correlation | 0.055 to 0.053 | 0.323 to 0.315 | 0.060 to 0.056 | 0.027 to 0.025 | 0.016 to 0.018 | 0.096 to 0.093 |
| coarse carbon | 0.175 to 0.051 | 0.382 to 0.116 | 0.221 to 0.067 | 0.163 to 0.044 | 0.080 to 0.024 | 0.204 to 0.061 |
| coarse ice | 0.036 to 0.034 | 0.088 to 0.078 | 0.054 to 0.046 | 0.029 to 0.026 | 0.015 to 0.013 | 0.044 to 0.039 |
| transform | 0.044 to 0.050 | 0.076 to 0.078 | 0.027 to 0.026 | 0.013 to 0.012 | 0.002 to 0.002 | 0.032 to 0.034 |
| resampling | 0.015 to 0.018 | 0.072 to 0.073 | 0.029 to 0.033 | 0.011 to 0.013 | 0.007 to 0.008 | 0.027 to 0.029 |
| box file and thumbnail | 0.029 to 0.023 | 0.058 to 0.046 | 0.029 to 0.023 | 0.021 to 0.017 | 0.017 to 0.015 | 0.031 to 0.025 |
| reading | 0.018 to 0.016 | 0.041 to 0.035 | 0.050 to 0.048 | 0.015 to 0.013 | 0.006 to 0.005 | 0.026 to 0.023 |
| coarse peaks | 0.003 to 0.003 | 0.008 to 0.008 | 0.003 to 0.004 | 0.002 to 0.003 | 0.001 to 0.001 | 0.003 to 0.004 |
| coarse micrograph | 0.008 to 0.001 | 0.018 to 0.001 | 0.008 to 0.001 | 0.005 to 0.001 | 0.004 to 0.000 | 0.009 to 0.001 |
| fine micrograph | 0.014 to 0.000 | 0.045 to 0.000 | 0.020 to 0.000 | 0.013 to 0.000 | 0.005 to 0.000 | 0.019 to 0.000 |
| fine position grid | 0.015 to 0.000 | 0.042 to 0.000 | 0.020 to 0.000 | 0.011 to 0.000 | 0.003 to 0.000 | 0.018 to 0.000 |
| fine peaks | 0.005 to 0.000 | 0.011 to 0.000 | 0.006 to 0.000 | 0.004 to 0.000 | 0.001 to 0.000 | 0.005 to 0.000 |
| total time | 0.749 to 0.557 | 2.066 to 1.559 | 0.974 to 0.711 | 0.599 to 0.429 | 0.265 to 0.191 | 0.931 to 0.689 |

The steps' mean over the five sets at each team:

| Step | 1 thread | 4 threads | 8 threads |
| --- | --- | --- | --- |
| fine correlation | 1.333 to 1.326 | 0.384 to 0.356 | 0.225 to 0.193 |
| background | 0.521 to 0.522 | 0.244 to 0.245 | 0.185 to 0.183 |
| coarse correlation | 0.690 to 0.702 | 0.182 to 0.181 | 0.096 to 0.093 |
| coarse carbon | 1.403 to 0.389 | 0.374 to 0.104 | 0.204 to 0.061 |
| coarse ice | 0.167 to 0.161 | 0.063 to 0.057 | 0.044 to 0.039 |
| transform | 0.082 to 0.082 | 0.027 to 0.027 | 0.032 to 0.034 |
| resampling | 0.048 to 0.065 | 0.026 to 0.031 | 0.027 to 0.029 |
| box file and thumbnail | 0.053 to 0.041 | 0.030 to 0.023 | 0.031 to 0.025 |
| reading | 0.020 to 0.018 | 0.024 to 0.021 | 0.026 to 0.023 |
| coarse peaks | 0.005 to 0.004 | 0.004 to 0.004 | 0.003 to 0.004 |
| coarse micrograph | 0.016 to 0.000 | 0.008 to 0.001 | 0.009 to 0.001 |
| fine micrograph | 0.081 to 0.000 | 0.028 to 0.000 | 0.019 to 0.000 |
| fine position grid | 0.017 to 0.000 | 0.018 to 0.000 | 0.018 to 0.000 |
| fine peaks | 0.009 to 0.000 | 0.006 to 0.000 | 0.005 to 0.000 |
| total time | 4.460 to 3.322 | 1.421 to 1.056 | 0.931 to 0.689 |

The p04 job's own records give 0.952 to 0.705 s for its picking, and 0.109 to 0.110 for its extraction, which this run
did not touch. Against the base three steps are over their floors: `labels` in segmentation (at one and four threads)
and `coarse peaks` in reference picking (at four and eight), both in section 9, and `resampling` in reference picking
(at one and four), which took over the low-pass: with the two `micrograph` steps it replaces it falls from 0.055 to 0.030 s at eight.

## 5. Evidence on the final tree

- **Builds.** Release and Debug on the final tree, no compiler warning, the fast gate 15 of 15 on each
  (`scratch/logs/p8_release.log`, `p8_debug.log`). `scripts/check_tree.sh` passes (`scratch/logs/check_tree_p8.log`).
- **Suites**, on both trees (`scratch/suites/p8_release/`, `p8_debug/`): `test=unit_image`, `test=unit_stream`,
  `test=lib_stream` with `suite=pick_and_extract` and `suite=picking_references`, `test=stream_preproc`, and
  `test=mini_stream` with both suites. `test=simulated_workflow
  suite=6vxx`, from movies to a map with segmentation's picks, passes on Release (32 minutes); it was not run on Debug.
- **Picks against the base**, seed 1, every micrograph of every set (`scratch/keep/tables/p8_moved.txt`,
  `pickrule_p8_base_*.txt` with the counts of each micrograph):

| Set | Micrographs | Segmentation: picks, unmatched, changed | Reference picking: picks, unmatched, moved |
| --- | --- | --- | --- |
| beta-galactosidase | 24 | 5,222, 0, 0 | 7,793, 0, 3 (at most 3.6 pixels) |
| SAGA | 41 | 13,537, 0, 1 (a diameter, by 0.2 Å) | 10,659, 0, 2 (at most 2 pixels) |
| RYPER | 20 | 6,056, 0, 0 | 11,783, 0, 0 |
| SLC | 20 | 3,777, 0, 0 | 9,724, 0, 0 |
| cisTEM tutorial | 20 | 2,028, 0, 0 | 2,182, 0, 0 |

- **The same picks at any team.** Box files are the same bytes at 1, 4 and 8 threads, as in the base; RYPER's
  thumbnails differ at 8 threads, also as in the base.
- **Retired names.** The retired procedures are deleted, and both trees build with their tests, so nothing refers to
  them. In living text they remain only in the skill `simple-main-pick` (section 12) and in the generated map and
  indexes, which the run does not regenerate: `AI_notes/specification/code_base_map.md` and, in
  `fortran-indexes/`, `module_index.md`, `modules.md`, `api_index.md`, `symbol_index.csv` and `module_graph.dot`.
- **Not verified**: another compiler or BLAS (the Mac), and a live stream.

## 6. Phase by phase

Each phase's diff is `review/phase_N.diff`, the whole after it `review/full_after_N.diff`.

| Phase | What changed |
| --- | --- |
| 0 | the base, the two record lines (`geometry builds`, `bytes held`), the score's definition in two precisions with six cases, the p04 test with the region of interest on; the record reader no longer refuses part numbers with leading zeros |
| 1 | arrays and outcome, `mic_ndiam`, one reader of diameters |
| 2 | `nlmean2D_kernel` as passes over the image |
| 3 | the carbon clustering on matrices |
| 4 | `carbon_flags`; `pick_mic`, the cascade and `picksegdiam` keep their geometry |
| 5 | one reference picker, the fine search as lists, `local_maxima` |
| 6 | the window's statistics from the window; the low-pass on the spectrum |
| 7 | `ice_flags`; `pickref` and the correlation keep their geometry |
| 8 | the record's line `geometry`, a comment, the pages, this report |

## 7. For the card's two plans

**Segmentation first.** Up: the micrograph once (6 to 57 MB in single precision) and, if the host keeps the
background, after it. Back: the picks (centre and diameter, 1 to 7 kB), the carbon share, the outcome, and the denoised
image at 4 Å for the thumbnail (0.8 to 7.1 MB) unless the card makes the thumbnail. **Reference picking.** Up: the
banks once a process (7.7 to 18.9 MB) and the micrograph. Back: the picks with their scores (a few kB) and the 4 Å
image of the thumbnail. What a device would hold for a geometry is the table of section 2; a micrograph adds only values.

| Kernel as it stands | Its form | The test it inherits |
| --- | --- | --- |
| non-local means, `nlmean2D_kernel` | 441 offsets, each passes over the whole image: squared differences, patch sums, a gated weight, two sums | `nlmean2D_definition`, two patches, tolerances frozen |
| carbon, `carbon_flags%flag` | patches by 64 bins; 300 restarts of a five-cluster k-means, sums and distances over matrices | no plain definition; textures in two layouts, a carbon-free and an all-carbon micrograph, a team against one thread |
| ICM and median | as the first pass left them, work arrays from the caller | `icm2D_definition`, `median2D_definition` |
| the score, `score_positions` | 256 windows at a time: mean, deviations, variance, a matrix product with the bank, the best over the references | `pickref_score_definition` and its single-precision form `pickref_score_tiles`, six cases, among them the window whose variance is 6.1e-9 |
| the fine search, `fine_candidates`, `fine_winners` | a list in, a winner a peak out | `test_fine_neighbourhoods`: overlap, tie, edge, no valid window |
| separation, `local_maxima` | on a list of positions | `distance_filter_definition` |
| resampling with its low-pass, `pick_mic%resample` | a crop of the one spectrum, one inverse | the definition in `simple_pick_mic_tester` |
| ice, `ice_flags%flag` | tiles at 1.7 Å with a transform each | no plain definition; planted ice and a team against one thread |

- The single-precision score keeps the definition to 4e-7 when each window's mean comes off first and its sums run over
  tiles of 64 pixels. One pass for the variance fails the strong background and the flat halves.
- No fine candidate is scored twice on any set, so a card needs no lookup of positions.
- Two steps have no form for the card: the threshold's k-means over the pixels, and the flood fills of the labels and
  the background component.
- Against a card stands what is left: segmentation's 0.907 s at four threads, of which the background, non-local means,
  the carbon, ICM and the median are 0.66 s and the threshold 0.12 s; reference picking's 0.689 s at eight threads, of which
  the two correlations are 0.29 s and the background 0.18 s. A card that took the correlations alone would make a
  reference pick at most 1.7 times faster, so the plan's reason to move the whole flow stands.

## 8. The closing list

Seconds a micrograph, the mean of the five sets, at the stream's team (segmentation 4 threads, reference picking 8).

| Item | Segmentation | Reference picking | What is known |
| --- | --- | --- | --- |
| The background | 0.252 | 0.183 | the largest step of segmentation, second of reference picking; in `simple_image_ops.f90`, the card run's file |
| The correlation, fine and coarse | | 0.193, 0.093 | nine tenths is the matrix product with the bank |
| Non-local means | 0.190 | | 2.1 times faster from one thread to four: it sweeps the whole image for each of 441 offsets |
| The threshold | 0.122 | | uses one thread; its form from the histogram moved 10 to 25 % of the picks in the first pass and needs a ruling |
| The carbon flags | 0.108 | 0.061 | the restarts are most of it |
| ICM | 0.065 | | its quantization packs and copies the micrograph, on one thread |
| Writing the stack (extraction) | | 0.061 | the largest part of extraction's 0.110 s |
| The ice flags | | 0.039 | their tiles are at 1.7 times the micrograph's sampling, right only at 1 Å a pixel: a question of method |
| The coarse grid's two crops | | within 0.029 | one low-passed, one not: an inverse transform each |
| The background component and the labels | 0.024, 0.006 | | flood fills that make a label image, flags and a queue anew for every micrograph, in `simple_image_bin.f90` |

Measured and not needed: looking a fine candidate up before it is scored. None is scored twice on any set (your
threshold was 20 %). p03's own pass over p01's picks is under 2 % of a pick.

Defects and candidates, without seconds:

- A binarization that leaves no foreground stops the process (`simple_image_seg.f90`) where a pick without a component
  would do.
- The carbon flags decide by narrow margins on planted micrographs: several plausible layouts were not flagged at all.
  They have no plain definition in the tests.
- `segdiampick_mics` has no guard for a project without any pick, and does not read its `moldiam_max`.
- `test=lib_single` stops in its suite `prep4tracking` in a Debug build, also on the base: its tester copies a folder name
  that nothing has set.
- No test reads segmentation's count of geometry builds (the records show it). `test_first_picks_handed_on` and
  `test_mini_stream_selection` count matched pairs, so a line matched twice could hide a missing one.
- Candidates for deletion, by search and not proved by the compiler: `pickref%get_box`, `pickref%report_boxfile`'s branch
  behind a constant `.false.`, `sample_filetab` in `simple_micproc`, `segdiam_bin_picker%get_accepted_bins`, two
  constants in `simple_picker_utils`, and `hmode`, `add` and `variance` of `histogram`, whose last callers this run
  removed.
- `image_bytes` sits in `simple_imgarr_utils`; the image type is its owner once the card run hands `simple_image.f90`
  back.

## 9. Left open for you

1. **`labels` in segmentation is over its floor** (Phase 4): 0.005 to 0.006 s a micrograph at four threads, 3 ms more on a
   later micrograph of SAGA and RYPER. Its code did not change; most of it is the allocator, because `find_ccs` makes a
   new label image on a heap the base's frees had warmed. By the letter of the plan an identical item with a slower step is not kept. I kept it:
   the pick is faster. The remedy is `find_ccs` keeping its label image, in `simple_image_bin.f90`.
2. **`coarse peaks` in reference picking is over its floor**: in Phase 7 at one thread, 0.020 to 0.021 s over the five
   sets, on a job's first micrograph; against the base at four threads, 0.018 to 0.019 s, and at eight, 0.017 to 0.019.
   The floor is 0.001 s, the record's last digit. The cause was not traced. Kept: it is under half a millisecond a
   micrograph.
3. **Memory held between micrographs**: up to 440 MB a reference-picking process at eight threads on SAGA, so about
   3.5 GB for p04's eight jobs. Before a node runs close to its memory, measure the resident peak.
4. **Review before push.** The mic rows gain `mic_ndiam` and, for a micrograph rejected for carbon, lose the names of
   two files that were never written. `mini_stream` gives another box where p01 picked first. `pickref`, `pick_mic`,
   `pickref_corr_batch` and `cascade_filter` have new interfaces.

## 10. Decisions and deviations

Decided under delegation; the reasons are in Progress under the phase named.

- `new` takes the settings and the first micrograph builds the geometry, instead of `new` taking the geometry: callers
  learn a size from the micrograph (4, 7).
- One reference picker with two grids, not two instances (5). The banks are arguments of `pick`, not pointers held (7).
- Two classes got a module of their own, `simple_carbon_flags.f90` and `simple_ice_flags.f90`, because a class is named
  after its module (4, 7). Other files added to the plan's table: `simple_bench_io.f90`, `simple_imgarr_utils.f90` (0),
  `simple_defs_pick.f90` (1), `simple_pickref.f90` (4), `simple_segmentation.f90` (5), and two rows for Phase 8.
- The cascade calls the kernels of non-local means, ICM and the median with its own arrays; a test holds it to the
  image's methods bit for bit (2, 4).
- `resampling` is over its floor in Phase 6 because the low-pass moved into it; the item was judged by the sum of the
  three steps that share the work (6).

Deviations from the plan:

- Its plant "one of noise" for a pick without a component cannot be made: noise always leaves components. Partial carbon
  over every bright part is used instead (1).
- `mini_stream`'s own picks change by one or two particles a set. The base measured twice, the second time at a slightly
  other sampling, and dropped the pick that set its smallest diameter; a test shows it on the base's code (1).
- Phase 8 was to touch documents only. Its review found that since Phase 4 a segmentation record left out the seconds
  of building the geometry. The record has a line for it now (2 to 8 ms on a job's first micrograph at four
  threads, so the earlier phases' timings stand), and the timings of section 4 are made with it. The same edit corrects a
  comment in `simple_carbon_flags.f90`.

## 11. Files shared with the card run

`scratch/keep/merge_notes.md` lists every block. In short:

- `src/main/image/simple_image.f90`: the interface block of `nlmean2D_kernel`, its arguments, nothing else.
- `scripts/tools/preprocess_bench.py`: the constant `LIFETIMES`, the function `lifetime_cells`, one check in
  `pick_records` and one line in `pick_rows`; in its test, `Benchmark.test_picks` rewritten.
- `docs/guides/preprocess_bench.md`: inside `## Time picking and extraction` only.
- `AI_notes/notes/README.md`: this plan's row only.

`simple_image_ops.f90` and `simple_preprocess_strategy.f90` are untouched.

## 12. Lines proposed for the skills

The run edited no skill. At the hand-over these lines were checked against the applied code and written into the two
skills (section 14).

- `simple-main-pick`, the first paragraph: "the carbon and ice flags are classes, `carbon_flags` and `ice_flags`, in
  `image_processing/simple_carbon_flags.f90` and `simple_ice_flags.f90`". The rule on draws: `carbon_draw_scope` is in
  `simple_carbon_flags`.
- The same skill, for the rule on `pick_mic` and the banks: "A picker has three lifetimes. `new` takes the job's settings;
  the first micrograph of a size and sampling builds the geometry's state (`fit`), another builds it anew; `pick`
  replaces the last micrograph's values. `picker_iter` keeps both pickers, each with its `pick_mic`, and the two banks,
  which are given to each pick. State added to a picker is cleared at the start of `pick` or belongs to `fit`." The
  largest diameter is set in `pickref%fit`, not in `new`.
- The same skill, the `*_diams` file: "It has one writer, `write_diams_file`, and one reader, `read_diams_file`, in
  `picksegdiam`. It hands p01's picks to p03 and `mini_stream` through the mic keys `mic_ndiam` (the proof that the pick
  ran, 0 included), `mic_den`, `mic_bin` and `mic_diam`; `prepicked` and `take_prepicks` in `segdiam_bin_picker` read
  them, and a project without `mic_ndiam` is read as before."
- The same skill, tests: add `suite=segmentation_picker` (the five outcomes, a geometry reused) and
  `suite=reference_picking_correlation` (the score against its definition in both precisions).
- `simple-main-image`, on `image_processing/`: "no type" is no longer true; the cascade, the carbon flags and the ice
  flags are classes there.

## 13. The tree at the close

`scripts/check_tree.sh` passes (`scratch/logs/check_tree_p8_final.log`). Nothing is staged, committed or stashed; HEAD is
the base. The new files: this report, `simple_defs_pick.f90` (13 lines), `simple_carbon_flags.f90` (432),
`simple_ice_flags.f90` (200) and `simple_picksegdiam_tester.f90` (228). Most of the lines added to the plan are its
Progress.

`git status --porcelain`:

```text
 M AI_notes/notes/README.md
 M AI_notes/notes/planned/gpu_port_status.md
 M AI_notes/notes/planned/pick_host_second_pass.md
 M AI_notes/policies/segdiampick_mics_policy.md
 M docs/algorithms/particle_picking.md
 M docs/guides/preprocess_bench.md
 M scripts/tests/test_preprocess_bench.py
 M scripts/tools/preprocess_bench.py
 M src/fileio/simple_bench_io.f90
 M src/main/commanders/test/simple_commanders_test_class.f90
 M src/main/commanders/test/simple_test_pick_fixture.f90
 M src/main/image/simple_image.f90
 M src/main/image/simple_image_filt.f90
 M src/main/image_processing/simple_cascade_filter.f90
 M src/main/image_processing/simple_cascade_filter_tester.f90
 M src/main/image_processing/simple_imgarr_utils.f90
 M src/main/image_processing/simple_micproc.f90
 M src/main/image_processing/simple_segmentation.f90
 M src/main/image_processing/simple_segmentation_tester.f90
 M src/main/pick/simple_pick_mic.f90
 M src/main/pick/simple_pick_mic_tester.f90
 M src/main/pick/simple_picker_iter.f90
 M src/main/pick/simple_picker_utils.f90
 M src/main/pick/simple_pickref.f90
 M src/main/pick/simple_pickref_bank.f90
 M src/main/pick/simple_pickref_corr_batch.f90
 M src/main/pick/simple_pickref_corr_batch_tester.f90
 M src/main/pick/simple_pickref_tester.f90
 M src/main/pick/simple_picksegdiam.f90
 M src/main/pick/simple_segdiam_bin_picker.f90
 M src/main/stream/simple_mini_stream_utils.f90
 M src/main/stream/simple_stream_tester.f90
 M src/main/stream/stages/simple_stream_stage_refpick.f90
 M src/main/stream/stages/simple_stream_stage_refpick_tester.f90
 M src/main/ui/simple_test/simple_test_ui_class.f90
?? AI_notes/notes/planned/pick_host_second_pass_report.md
?? src/defs/simple_defs_pick.f90
?? src/main/image_processing/simple_carbon_flags.f90
?? src/main/image_processing/simple_ice_flags.f90
?? src/main/pick/simple_picksegdiam_tester.f90
```

`git diff --stat f550073a8f35` (new files are not in it):

```text
 AI_notes/notes/README.md                           |    2 +-
 AI_notes/notes/planned/gpu_port_status.md          |    2 +-
 AI_notes/notes/planned/pick_host_second_pass.md    | 1715 +++++++++++++++++++-
 AI_notes/policies/segdiampick_mics_policy.md       |   83 +-
 docs/algorithms/particle_picking.md                |   65 +-
 docs/guides/preprocess_bench.md                    |   28 +-
 scripts/tests/test_preprocess_bench.py             |   29 +-
 scripts/tools/preprocess_bench.py                  |   29 +-
 src/fileio/simple_bench_io.f90                     |   14 +-
 .../test/simple_commanders_test_class.f90          |    4 +-
 .../commanders/test/simple_test_pick_fixture.f90   |  148 +-
 src/main/image/simple_image.f90                    |   16 +-
 src/main/image/simple_image_filt.f90               |  170 +-
 .../image_processing/simple_cascade_filter.f90     |  148 +-
 .../simple_cascade_filter_tester.f90               |  109 +-
 src/main/image_processing/simple_imgarr_utils.f90  |    7 +
 src/main/image_processing/simple_micproc.f90       |  480 +-----
 src/main/image_processing/simple_segmentation.f90  |   86 +-
 .../simple_segmentation_tester.f90                 |  106 +-
 src/main/pick/simple_pick_mic.f90                  |  182 ++-
 src/main/pick/simple_pick_mic_tester.f90           |  113 +-
 src/main/pick/simple_picker_iter.f90               |   50 +-
 src/main/pick/simple_picker_utils.f90              |  167 +-
 src/main/pick/simple_pickref.f90                   | 1097 +++++++------
 src/main/pick/simple_pickref_bank.f90              |   23 +-
 src/main/pick/simple_pickref_corr_batch.f90        |  278 ++--
 src/main/pick/simple_pickref_corr_batch_tester.f90 |  334 +++-
 src/main/pick/simple_pickref_tester.f90            |  381 ++++-
 src/main/pick/simple_picksegdiam.f90               |  396 +++--
 src/main/pick/simple_segdiam_bin_picker.f90        |  227 ++-
 src/main/stream/simple_mini_stream_utils.f90       |  150 +-
 src/main/stream/simple_stream_tester.f90           |  312 +++-
 .../stream/stages/simple_stream_stage_refpick.f90  |    2 +-
 .../stages/simple_stream_stage_refpick_tester.f90  |   12 +-
 src/main/ui/simple_test/simple_test_ui_class.f90   |    2 +-
 35 files changed, 4887 insertions(+), 2080 deletions(-)
```

## 14. The hand-over (2027-01-02)

- **Applied to master** `ceb450c7a` on the M5 at the maintainer's word ("Apply with the skill"): the run's diff with
  `git apply`; its row of the notes' index and the plan by hand, because the checkout held newer rows of other work
  and an edit of the plan's opening. The three commits then on origin touched none of the run's files.
- **The skills.** The lines of section 12 are in `simple-main-pick` and `simple-main-image`; the rule on the three
  lifetimes also says what state outside `pick` and `fit` does to the next micrograph's picks.
- **Built and tested on macOS** (the M5, Release with MLX, gfortran 15.3 from Pixi): `./recompile.sh --with-tests`
  without a compiler warning, the static gate, the fast gate 15 of 15. `test=unit_image` (1230 assertions, the
  suites `segmentation picker` and `reference picking correlation` among them), `test=unit_stream`,
  `test=lib_stream` with `suite=pick_and_extract` and `suite=picking_references`, `test=stream_preproc` and
  `test=mini_stream` with both suites pass.
- **Not run on macOS**: a Debug build, `test=simulated_workflow`, and the run's comparisons of picks, bytes and
  seconds, which stay the dell's of sections 4 and 5. No live stream on any machine.
- **Committed and closed**, 2027-01-02, at the maintainer's word ("Close and commit"), without a separate ruling on
  the four points of section 9, which stand as the run left them. The change is the commit "Make both pickers
  faster on the host and keep their state by lifetime" (`80406567f` as committed; a rebase gives it another hash),
  with the plan and its Progress as the run left them. The close moved this report to `completed/` as the record
  and deleted the plan. The plan is restored by the commit's subject:

```bash
git show "$(git log -1 --format=%h --grep='^Make both pickers faster on the host')":AI_notes/notes/planned/pick_host_second_pass.md
```

- **For the card run** `preprocess_card_owner`, under way on the M5 at the close: the files of section 11 are on
  master with this change, and that run merges them at its hand-over.
