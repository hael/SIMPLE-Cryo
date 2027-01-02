# Measuring the opening on several specimens

Use the revision containing `simple_exec prg=opening`. Record the Git revision, processor,
available memory, disk space, CPU budget and compiler. Build Release with tests using
`./compile_clean.sh` on a fresh checkout. In an existing Release build run
`./recompile.sh --with-tests`. Use the matching executables and scripts in PATH and set
SIMPLE_PATH to the build folder. Run `simple_exec test=unit_stream suite=opening` first.

## Prepare and run one specimen

Use a separate folder per specimen and per subset. Keep the source micrographs, CTF,
optics, sampling, any diameter files and their project paths readable for the whole run.
Use either a SIMPLE project of active integrated micrographs with CTF or a preprocessing
directory with `spprojs/`, `spprojs_completed/`, numbered set projects and a producer-written
`STREAM_FINISHED` when done. Retain any `RESOLVED_SETS` record. Do not pool alternate
processing routes to the same exposures. Allow space for three copies of the stacks
(12 bytes times the particle count times the square of the pixel box) plus maps and retries.
Use at least four CPUs. Run locally in a fresh directory, for example

```sh
export SIMPLE_QSYS=local
simple_exec prg=opening projfile="$PWD/specimen.simple" outdir=run1 mlx=auto > run1.log 2>&1
```

For a preprocessing folder replace the project argument with `dir_target="$PWD/1_preproc"`.
Opening passes `nparts=0` to each solve. Use `mlx=auto` to allow CPU fallback or `mlx=yes`
to require GPU execution for eligible steps. The default is `mlx=no`. Record the requested
mode, any `ngpus` limit and the routes actually taken in each attempt's `simple_log_solve3D`.
Check the native reconstruction separately, since its grid can have a higher memory cost.

Keep the exit code, log and directory together. Fresh runs seed automatically. For controlled
repeats set `SIMPLE_SEED` explicitly to 1, 2 and 3 in separate output directories.
Keep a manifest of the source micrographs and their order. For independent
replicates split by exposure into disjoint subsets before preparing the inputs. Balance
collection conditions where possible. Never count overlapping prefixes as independent.

## Return for each run

Keep `opening_states.txt`, `opening_run/chunk.txt`, `attempts.txt`, `files`, `seal`, all
attempts' logs, manifests, stage maps and labels, final projects, maps, half maps and FSC
reports in their original layout. Include the paths to the stacks. Provide central sections
at the same physical scale, and a row of observations per attempt and stage.

| Field group | Observations |
| --- | --- |
| Input | specimen, subset, seed, acquisition order, segmentation route, eligible micrographs, windows, frozen box and mask |
| Timing | source availability, first and last set, settling, picking, decisions, box writing, extraction, merge, stages, final assignment, reconstruction, reporting |
| Solve | requested states, stage, planned and emitted bands, actual crop and sampling, population and map path for each state |
| Outcome | retry reason and counts, shape, final direction counts and FSC status, wall time, peak memory, failure or missing products |

## Comparisons

1. Tabulate the observed prefix counts at each set. Identify which of 25000 windows,
   100 micrographs with 3000 windows, or settled finish closed the run. Measure how long
   sparse and dense sources waited. Use separately prepared prefixes to study earlier
   decisions. A later prefix can lose a previously accepted diameter bin.
2. Compare actual five-stage schedules from the manifests. Use the logs for incomplete
   attempts and mark missing evidence. Match maps by structural alignment at a common
   sampling, hand and low-pass before comparing state numbers across seeds and subsets.
   Record ambiguous matches and collapsed states. Review the earliest stage with repeatable
   structure across independent exposures.
3. Report how often small inputs lead to one, two or three states, the final counts and
   retry costs. Report the 1000-particle rule separately from the live close thresholds.
   Do not infer stage FSCs or update counts. Treat a final crossing at the band limit as
   censored. Report timing and visual assessments separately from implementation checks.
