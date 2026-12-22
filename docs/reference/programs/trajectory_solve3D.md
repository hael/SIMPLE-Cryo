# trajectory_solve3D

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Solve a Nanoparticle Trajectory.** `trajectory_solve3D` is a shared-memory workflow from the graphene-subtracted frames of one tracked particle to its time-integrated map. On the raw frames: import, center2D_nano on ten time-chunk averages, the diameter on the centred averages, the start model simulated from it, refine2D_nano from the centering's shifts, then two coupled gates on its class averages (the lattice gate, and the model gate: the class averages aligned to the start model, the ones far below the median correlation rejected) and the prune. Only the kept frames are then denoised (flex) and refined in 3D by autorefine3D_nano. One numbered subdirectory per stage; trajectory_solve3D.txt records each stage. Rerun with mkdir=no in the execution directory to resume after the last finished stage.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=trajectory_solve3D \
  stk=<file> \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Graphene-subtracted frames of the tracked particle. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `lp` | `1.5` Å | Initial 3D low-pass limit. Initial low-pass limit of autorefine3D_nano. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `element` | `Pt` | Atom element or crystal selector. Atom kind of the simulated start model. |
| `moldiam` | — | Particle diameter of the start model. Particle diameter (A) of the simulated start model; default the smallest diameter estimated on the centred time-chunk averages. |
| `thres` | — | Lattice-peak threshold of the lattice gate. Class averages whose lattice_peak (log10 of the strongest Fourier peak over its ring mean) is below this are rejected by the lattice gate; the default is the grade set for averages of raw frames, 0.52. |
| `model_gate_nsd` | — | Model-gate cut in robust spreads. The model gate rejects a class average whose correlation to its best reprojection of the start model lies more than this many robust spreads (1.4826 x MAD) below the median of the lattice gate's survivors, by default 3. |
| `nspace` | `2500` | Number of projection directions used. |
| `maxits` | `100` | Max 3D refinement rounds. Rounds of refinement and atom detection of autorefine3D_nano. |
| `maxits_between` | `30` | Max iterations per 3D round. Refinement iterations between two atom detections of autorefine3D_nano. |
| `halfwin` | — | Denoising window half-width in frames. Frames pool only within this many frames of their block; 0 =&gt; the whole trajectory (default 0). |
| `neigs` | — | Denoising components. The largest latent rank the denoiser's cross-validation may choose (default 32). |
| `eo_pool` | `yes` | Denoise by row parity. A frame pools only frames of its own row parity. `yes` or `no`. |
| `mskdiam` | — | Mask diameter in A of every stage after the centering; default 1.5 x the largest diameter estimated on the centred time-chunk averages. |
