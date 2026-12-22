# enhance

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Enhance Half-maps.** `enhance` is a deterministic, model-free half-map postprocessor. It estimates outer-shell noise and a conservative molecular envelope, derives local FSC support in overlapping tapered windows, applies FSC-derived Wiener suppression and bounded local Guinier sharpening, and overlap-adds the windows. It writes outvol plus matching _confidence, _locres and _envelope maps. All outputs are interpretation products; only the input half-maps retain resolution authority.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=enhance \
  vol_even=<file> \
  vol_odd=<file> \
  outvol=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol_even` | Even half-map. Unprocessed even half-map with independent noise. |
| `vol_odd` | Odd half-map. Unprocessed odd half-map with independent noise. |
| `outvol` | Output volume name. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `smpd` | `1.3` Å | Sampling distance. Distance between neighbouring pixels in Angstroms. |
