# print_dose_weights

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Print Dose Weights.** `print_dose_weights` is a program for printing the dose weights used in motion correction.

```text
simple_exec prg=print_dose_weights \
  smpd=<number> \
  box=<number> \
  nframes=<number> \
  total_dose=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `box` | Particle box size(in pixels), even. |
| `nframes` | Number of frames. Number of movie frames. |
| `total_dose` | Total exposure dose (e/Ang^2). |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `kv` | `300` kV | Acceleration voltage in kV. |
