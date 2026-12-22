# model_cavgs_rejection

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Reject Class Averages by Model.** `model_cavgs_rejection` is a program for automatic class-average rejection using normalized quality feature vectors.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=model_cavgs_rejection \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. Used with `quality_mode=apply` or `quality_mode=analyze` or `quality_mode=evaluate`. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. Used with `quality_mode=apply` or `quality_mode=analyze` or `quality_mode=learn` or `quality_mode=evaluate`. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `filetab` | — | Analysis file table. File table of canonical cavgs_quality_training.txt files for quality_mode=learn\|evaluate. Used with `quality_mode=learn` or `quality_mode=evaluate`. |
| `infile` | — | Quality model input. Optional learned quality model file for apply/analyze/evaluate or promotion-code generation. Used with `quality_mode=apply` or `quality_mode=analyze` or `quality_mode=evaluate` or `quality_mode=promote`. |
| `fname` | — | Quality model output. Output quality model file, evaluation report, or promotion-code snippet for quality_mode=learn\|evaluate\|promote. Used with `quality_mode=learn` or `quality_mode=evaluate` or `quality_mode=promote`. |
| `quality_mode` | `apply` | Class-average quality mode. Whether to apply selection, analyze it, learn, or emit promotion code. One of `apply`, `analyze`, `learn`, `evaluate`, `promote`. |
| `score_states` | `no` | Score cls3D state groups. Report quality-score statistics by cls3D state for every built-in model. `yes` or `no`. |
| `quality_model` | `chunk100mics` | Class-average quality model. Built-in class-average quality model preset. One of `chunk100mics`, `sieve`, `pool`, `nano`. Used with `quality_mode=apply` or `quality_mode=analyze` or `quality_mode=evaluate`. |
| `quality_context` | `chunk` | Class-average quality context. Required analysis hard-gate context for class-average quality rejection. One of `chunk`, `pool`, `sieve`, `nano`. Used with `quality_mode=analyze`. |
| `prune` | `no` | Automated particles pruning. Whether to prune deselected particles. `yes` or `no`. |
| `thres` | — | Lattice-peak threshold of the nano preset. Class averages whose lattice_peak (log10 of the strongest Fourier peak over its ring mean) is below this are rejected by quality_model=nano; by default the preset's own 0.65. Used with `quality_model=nano`. |
