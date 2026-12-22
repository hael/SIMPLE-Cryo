# pick_positions

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Pick Tracking Positions.** Add or move boxes with left click/drag, pan with right drag and zoom with the wheel. Resize all boxes with the box-size slider; Delete removes the selected box. The middle frame is shown with fromf=0; positive fromf selects a one-based frame. Save positions and window close write zero-based lower-left x y width height rows to outfile (replacing an existing file). Use the output as boxfile for tseries_track_particles; needs a desktop session.

```text
simple_viewer prg=pick_positions \
  stk=<file>
```

## Required inputs

| Input | Description |
| --- | --- |
| `stk` | MRC image or stack. Image or stack containing the nanoparticle positions to pick. |

## Common options

| Input | Default | Description |
| --- | --- | --- |
| `outfile` | `positions_all.box` | Output tracking boxes. EMAN box file, written on Save and normal window close. |
| `fromf` | `0` | Frame to display. One-based frame index; zero selects the middle frame. |
