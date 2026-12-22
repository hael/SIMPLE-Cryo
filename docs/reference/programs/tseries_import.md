# tseries_import

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Import Nanoparticle Time Series.** `tseries_import` is a workflow for importing time-series data.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
single_exec prg=tseries_import \
  filetab=<file> \
  smpd=<number> \
  kv=<number> \
  cs=<number> \
  fraca=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `filetab` | List of individual movie frame files. List of frame files (\*.mrcs) to import. |
| `smpd` | Sampling distance. Distance between neighbouring pixels in Angstroms. |
| `kv` | Acceleration voltage in kV. |
| `cs` | Spherical aberration constant(in mm). |
| `fraca` | Amplitude contrast fraction. Fraction of amplitude contrast used for fitting CTF. |
