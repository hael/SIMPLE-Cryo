# import_particles

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Import Particle Images.** `import_particles` is a program for importing extracted particle images to the project.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=import_particles \
  smpd=<number> \
  kv=<number> \
  cs=<number> \
  fraca=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `kv` | Acceleration voltage in kV. |
| `cs` | Spherical aberration constant(in mm). |
| `fraca` | Amplitude contrast fraction. Fraction of amplitude contrast used for fitting CTF. |

**Particle data.** Supply one particle stack source or a STAR metadata file. Give exactly 1 of `stktab`, `stk`, `starfile`.

| Input | Description |
| --- | --- |
| `stk` | Stack of particles. Stack of particle images to import. |
| `stktab` | List of per-micrograph particle stacks. List of per-micrograph particle image stacks to import. |
| `starfile` | Particles Metadata starfile. Path to starfile containing particle metadata. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `oritab` | `oritab.simple` | Orientation and CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format. |
| `deftab` | `deftab.simple` | CTF parameter file in plain text (.txt) or SIMPLE project (\*.simple) format with dfx, dfy and angast values. |
| `plaintexttab` | — | Plain text file of input parameters. Plain text file of tabulated per-particle input parameters: dfx, dfy, angast, phshift. |
| `ctf` | `yes` | CTF status. Contrast Transfer Function status; flip indicates that images have been phase-flipped prior. One of `yes`, `no`, `flip`. |
| `dfunit` | `microns` | Underfocus unit. `A` or `microns`. |
| `angastunit` | `degrees` | Angle of astigmatism unit. `radians` or `degrees`. |
| `phshiftunit` | `radians` | Phase-shift unit. `radians` or `degrees`. |
