# detect_calpha

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Detect Alpha Carbons.** `detect_calpha` searches a cryo-EM map with an analytic local N-C-alpha-C backbone density target using weighted normalized correlation. All translations are evaluated by 3D FFT for each coarse sampled orientation.

```text
simple_exec prg=detect_calpha \
  vol1=<file> \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Search volume. Cryo-EM volume in which candidate alpha carbons will be detected. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | `calpha_scores.mrc` | Score volume. Output volume containing the best normalized target score at each voxel. |
| `pdbout` | `calpha_candidates.pdb` | Candidate PDB. Output candidate C-alpha coordinates; a CSV with scores and rotations is also written. |
| `angstep` | `45` degrees | Angular spacing. Approximate spacing of the coarse SO(3) orientation grid in degrees. |
| `npeaks` | `100` | Maximum candidates. Maximum number of non-overlapping C-alpha candidates to write. |
| `thres` | `0.25` | Minimum score. Minimum weighted normalized correlation score accepted as a candidate. |
