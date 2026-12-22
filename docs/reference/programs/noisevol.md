# noisevol

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Generate Noise Volumes.** `noisevol` is a program for generating noise volume(s).

```text
simple_exec prg=noisevol \
  smpd=<number> \
  box=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `box` | Particle box size(in pixels), even. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `nstates` | `1` | Number states. |
