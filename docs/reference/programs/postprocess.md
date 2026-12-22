# postprocess

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Post-process Density Map.** Writes _pproc and _lp from the state's prior-free average on the spherical support: FSC weight, B-factor, low-pass at the FSC=0.143 resolution. No mask is applied: the average keeps the window of its reconstruction, and a map reconstructed on a density or explicit window is displayed from the spherical average its reconstruction recorded. Without bfac the B-factor is a Guinier fit inside the state's density envelope, zero at 5 A or coarser. A particle final uses its recorded corrected FSC. At a corrected FSC=0.143 resolution finer than 5 A, it fits B from 10 A through the last nonzero FSC weight and applies half the fitted value. An explicit bfac is applied in full. The final display uses one soft sphere of mskdiam. A class-average volume is only low-passed (_lp), at lp or its FSC=0.143 resolution.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=postprocess \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `vol1` | — | State 1 volume override. Use vol1 for state 1, vol2 for state 2, and so on. |
| `state` | `1` | State to postprocess. |
| `imgkind` | — | Volume kind. Project output volume kind, by default vol. |
| `lp` | `20` Å | Low-pass limit for map filtering. |
| `fsc` | `fsc_state01.bin` | FSC file. Binary FSC curve to use for weighting and the FSC=0.143 cutoff. |
| `bfac` | `200` Å² | B-factor for sharpening in Angstroms^2. |
| `mirr` | `no` | Perform mirroring. Whether to mirror and along which axis. One of `no`, `x`, `y`. |
