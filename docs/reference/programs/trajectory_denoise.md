# trajectory_denoise

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Denoise Particle Trajectories.** `trajectory_denoise` is a program for denoising a particle trajectory: every frame becomes the kernel pre-image of the frames that look like it, without alignment.

```text
single_exec prg=trajectory_denoise \
  stk=<file> \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | Stack to denoise. Stack of images to denoise. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outstk` | — | Output stack name. Output images stack name. |
| `neigs` | — | Largest latent rank (0 =&gt; 32; default 32). The largest latent rank the cross-validation may choose (0 =&gt; 32; default 32). |
| `halfwin` | — | Window half-width in frames (0 =&gt; the whole trajectory). Frames pool only within this many frames of their block; 0 =&gt; every frame may pool with every frame (default 0). |
| `eo_pool` | `yes` | Pool by row parity. A frame pools only frames of its own row parity, so the even/odd halves stay independent. `yes` or `no`. |
| `lp` | `20` Å | Low-pass limit. Low-pass resolution limit. |
| `mskdiam` | — | Mask diameter in A (shapes the frame similarity only, the output is unmasked; default the inscribed circle). |
