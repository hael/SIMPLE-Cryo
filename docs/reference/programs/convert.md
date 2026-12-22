# convert

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Convert Image Files.** `convert` is a program for converting between SPIDER and MRC formats.

```text
simple_exec prg=convert
```

## Required inputs

**Input data.** Supply either a volume or an image stack. Give exactly 1 of `vol1`, `stk`.

| Input | Description |
| --- | --- |
| `vol1` | Volume to convert. |
| `stk` | Stack to convert. |

## Advanced options

| Input | Default | Description |
| --- | --- | --- |
| `outvol` | — | Output volume name. |
| `outstk` | — | Output stack name. Output images stack name. |
