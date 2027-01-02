# opening

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Opening state volumes.** Pick and extract the first sufficient sets from a project or preprocessing folder and run solve3D.

This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.

```text
simple_exec prg=opening
```

## Developer options

| Input | Default | Description |
| --- | --- | --- |
| `projfile` | — | Project file. SIMPLE projectfile. |
| `dir_target` | — | Preprocessing folder. Use completed micrograph projects from this folder. |
| `outdir` | — | Run directory. Output directory to create or resume. |
| `pcontrast` | `black` | Input particle contrast. `black` or `white`. |
| `ncpus` | `0` | CPU threads of the run. The CPU threads the whole run may use, its master and its parts together; 0 or absent: every processor of the node. |
| `ngpus` | `-1` | GPUs of the run. The GPUs the run may use; absent: every usable one; 0: none, so that mlx=yes stops and mlx=auto takes the CPU route. |
| `mlx` | `no` | GPU route through MLX. Dense polar matching and kernel PCG reconstruction. no = CPU, yes = require GPU for each eligible step, auto = use GPU for steps that pass their device and memory checks. One of `no`, `yes`, `auto`. |
