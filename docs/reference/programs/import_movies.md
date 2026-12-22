# import_movies

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Import Movie Data.** `import_movies` is a program for importing DDD movies to the project. The movies can be located in any read-only location accessible to the project. If the movies contain only a single frame, they will be interpreted as motion-corrected and integrated. Box files (in EMAN format) can be imported along with the movies.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=import_movies \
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

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `filetab` | — | List of movie files (\*.mrcs) to import. |
| `dir_movies` | `preprocess/` | Input movies directory. Where the movies to process are located or will squentially appear. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `boxtab` | — | List of box files. List of per-micrograph box files (\*.box) to import. |
| `deftab` | — | Pre-determined per-micrograph CTF parameters. List of CTF parmeters for micrographs import only. |
| `ctf` | `yes` | CTF status. Contrast Transfer Function status; flip indicates that images have been phase-flipped prior. One of `yes`, `no`, `flip`. |
