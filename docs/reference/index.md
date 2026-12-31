# Command reference

Look up a command's inputs, options, outputs, and limitations. For task-oriented
instructions, see the [Guides](../guides/index.md).

[Programs](programs/index.md) lists every program of SIMPLE and SINGLE, each with a
page of its inputs and their defaults. The pages below go further for a few of them,
with explanations and worked examples.

## Project management

- [update_project](update_project.md) — update project metadata and remap paths
  after relocating dataset files.

## Preprocessing

- [preprocess](preprocess.md) — correct the motion of a project's movies and
  fit the CTF of the micrographs.

## Image simulation

- [reproject](reproject.md) — generate projection images from a volume.
- [simulate_movie](simulate_movie.md) — generate a movie and its aligned average
  micrograph from a projection stack.
- [simulate_particles](simulate_particles.md) — generate boxed particle images
  and their simulation metadata from a volume.
- [simulate_scattering](simulate_scattering.md) — simulate detector intensities
  under projection, first Born, Rytov, or multislice wave models.

## Wave-model reconstruction

- [reconstruct3D_wave](reconstruct3D_wave.md) — reconstruct half maps from
  oriented particles under a wave model of the image.

## In the terminal

List the available programs and inspect a program's inputs with:

```shell
simple_exec prg=list
simple_exec prg=reproject usage=yes
```

Both mark what is not for everyday use: `[advanced]` is for experienced users or less common workflows, and
`[developer]` is experimental or diagnostic and may change or be removed. Anything without a mark belongs to the usual
workflow. The marks only inform: every program and input runs the same way whatever its mark.
