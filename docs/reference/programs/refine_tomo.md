# refine_tomo

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Refine Tilt Series.** `refine_tomo` is a workflow that reconstructs on the sphere, masks the density, reconstructs on that mask and refines every projection's rotation and shift continuously in a short pass at a fixed low-pass limit.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=refine_tomo \
  mskdiam=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `mskdiam` | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `trs` | `3` pixels | Shift bound. Largest total shift a projection may move from its imported shift. |
| `athres_cont` | `5` degrees | Rotation bound. Largest total rotation a projection may move from its imported pose. |
| `maxits` | `2` | Max iterations per stage. Maximum number of refinement iterations in each low-pass stage. |
| `minits` | `0` | Min iterations per stage. Minimum number of refinement iterations in each low-pass stage. |
| `cont_conv_rot` | `0.5` degrees | Convergence rotation. A projection is stable when it moved by at most this rotation since its last pose. |
| `cont_conv_shift` | `1` Å | Convergence shift. A projection is stable when it moved by at most this shift since its last pose. |
| `cont_conv_frac` | `0.9` | Convergence fraction. A stage converges when this fraction of the projections is stable. |
| `lpstart` | `2` Å | Starting low-pass limit. Low-pass limit of the first refinement stage. |
| `lpstop` | `2` Å | Final low-pass limit. Low-pass limit of the last refinement stage; no stage goes beyond the half-map FSC 0.143 resolution. |
| `nstages` | `1` | Number of stages. Number of low-pass stages, geometrically spaced from lpstart to lpstop. |
| `maxits_rec` | `5` | PCG iterations. Iterations of every masked PCG reconstruction. |
| `amsklp` | `6` Å | Envelope low-pass limit. Low-pass limit of the map the density envelope (the PCG support) is drawn from. |
