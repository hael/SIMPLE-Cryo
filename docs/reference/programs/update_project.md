# update_project

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Update Project Settings.** `update_project` updates project identity/computer settings or writes a new project with relocated dataset paths.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

For explanations and worked examples, see [update_project](../update_project.md).

```text
simple_exec prg=update_project \
  projfile=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projfile` | Project file. SIMPLE projectfile. |

## Advanced options

### Files

| Input | Default | Description |
| --- | --- | --- |
| `projfile_out` | — | Output project file. New relocated project; defaults to &lt;project&gt;_remapped.simple. |

### Parameters

| Input | Default | Description |
| --- | --- | --- |
| `user_email` | — | Your e-mail address. |
| `old_root` | — | Old dataset root. Existing path prefix stored in the project. |
| `new_root` | — | New dataset root. Existing directory containing the relocated dataset. |
| `mic_old_root` | — | Old micrograph root. Override old_root for movie, integrated-micrograph, and box paths. |
| `mic_new_root` | — | New micrograph root. Override new_root for movie, integrated-micrograph, and box paths. |
| `ptcl_old_root` | — | Old particle root. Override old_root for particle-stack and box paths. |
| `ptcl_new_root` | — | New particle root. Override new_root for particle-stack and box paths. |
| `cavg_old_root` | — | Old class-average root. Override old_root for class-average stack, FRC, and sigma paths. |
| `cavg_new_root` | — | New class-average root. Override new_root for class-average stack, FRC, and sigma paths. |
| `vol_old_root` | — | Old volume root. Override old_root for volume, FSC, and 3D FRC paths. |
| `vol_new_root` | — | New volume root. Override new_root for volume, FSC, and 3D FRC paths. |

### Computing

| Input | Default | Description |
| --- | --- | --- |
| `time_per_image` | `100` seconds | Time per image. Estimated time per image in seconds for forecasting total execution time. |
| `user_account` | — | User account name in SLURM/PBS/LSF system. |
| `user_project` | — | User project name in SLURM/PBS/LSF system. |
| `qsys_partition` | — | Name of SLURM/PBS/LSF partition. Name of target partition of distributed computer system (SLURM/PBS/LSF). |
| `qsys_qos` | — | Schedule priority. Job scheduling priority (SLURM/PBS/LSF). |
| `qsys_reservation` | — | Name of reserved partition. Name of reserved target partition of distributed computer system (SLURM/PBS/LSF). |
| `job_memory_per_task` | `16000` | Memory per computing node. Memory in MB per part/computing node in distributed execution. |
| `qsys_name` | `local` | Queue system kind. One of `local`, `slurm`, `pbs`, `lsf`, `sge`. |
| `walltime` | `172740` seconds | Walltime. Maximum execution time for job scheduling and management. |
