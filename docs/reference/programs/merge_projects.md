# merge_projects

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Merge Projects.** `merge_projects` is a program to merge a file table of SIMPLE projects with matching populated project fields.

```text
simple_exec prg=merge_projects \
  projtab=<file> \
  projfile_merged=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `projtab` | Project file table. Text file listing SIMPLE project files (\*.simple) to merge. |
| `projfile_merged` | Merged output project file. SIMPLE projectfile. |
