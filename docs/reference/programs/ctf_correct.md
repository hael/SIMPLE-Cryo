# ctf_correct

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Correct Particle CTF.** `ctf_correct` is a program for CTF phase flipping or Wiener correction of particle images in project.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=ctf_correct \
  smpd=<number> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outstk` | — | Output stack name. Output images stack name. |
| `ctf_correct_mode` | `phaseflip` | CTF correction mode. CTF correction operation. `phaseflip` or `wiener`. |
| `fsc` | `fsc_state01.bin` | FSC file. Optional merged FSC for shell-dependent Wiener regularization. |
