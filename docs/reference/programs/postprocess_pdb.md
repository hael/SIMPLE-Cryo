# postprocess_pdb

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Post-process with Atomic-Model Envelope.** `postprocess_pdb` docks PDB-derived density to the input map over 100-20 Angstroms and builds a soft envelope with a six-pixel cosine edge, inside which the global B-factor is fitted. The display is the input map with half-map FSC weighting, B-factor sharpening and low-pass filtering at the FSC=0.143 cutoff. No mask is applied: the map keeps the window of its reconstruction, and a map reconstructed on a density or explicit window is refused. Requires matching &lt;map&gt;_even and &lt;map&gt;_odd half-maps beside the input volume; their unmasked FSC determines the filter and the cutoff. Writes &lt;map&gt;_lp, &lt;map&gt;_pproc, the simulated and docked model densities, and a binary FSC curve.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=postprocess_pdb \
  vol1=<file> \
  pdbfile=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `vol1` | Volume. Input density map with matching _even and _odd half-maps in the same directory. |
| `pdbfile` | Atomic model. PDB coordinates docked to the map; the B-factor is fitted inside their envelope. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `fsc` | `fsc_state01.bin` | FSC output. Output binary FSC curve, recalculated from the half-maps; overwrites this path when supplied. Otherwise writes &lt;map&gt;_fsc.bin in the execution directory. |
| `smpd` | `1.3` Å | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `center_pdb` | `no` | Whether to move the PDB atomic center to the center of the box. `yes` or `no`. |
| `mirr` | `x` | Perform mirroring. Write an additional x-mirrored postprocessed map; mirr=no disables this output. One of `no`, `x`, `y`. |
| `bfac` | `200` Å² | B-factor for sharpening. B-factor in Angstroms^2; when omitted, estimated by a Guinier fit inside the docked model envelope if the FSC cutoff is better than 5 Angstroms, otherwise zero. |
| `mskdiam` | `0` Å | Mask diameter (in A) for application of a soft-edged circular mask to remove background noise. |
