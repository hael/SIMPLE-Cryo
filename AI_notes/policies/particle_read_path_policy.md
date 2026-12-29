# Particle Read Path Policy

How SIMPLE reads particle images from stack files: many small per-micrograph
stacks in a stream project, or a few large ones. The layout on disk is never
changed for reading's sake: reading rewrites no particle into another file.
`consolidate_particles` (`project_stack_indexing_policy.md`) is a separate product,
made on request; the 2D particle cache is retired (`2D/particle_cache_policy.md`).
The design and its measurements are in
`AI_notes/notes/completed/particle_io_few_particle_stacks.md`.

## Bit-exact

A consumer receives exactly the bytes and values it always received, in every
pixel mode. Only how the bytes are fetched changes. Any change to the read path
is tested image for image against a single read of each image
(`simple_stack_io_tester.f90`).

## The read session

Every pass that reads particles reads them through one read session
(`stack_read_session`, `src/main/image/simple_stack_read_session.f90`). A pass is a
search (with, under the probabilistic modes, the table fill and the draw of
each batch inside it), a reconstruction, power spectra, class sums or a FLEX
batch loop. Each wraps the session in `ptcl_read_session`
(`simple_matcher_ptcl_io.f90`). None of these passes opens a particle stack on
its own. Outside the session are the reads of the 2D particle cache
(`ptcl_cache_read_batch`) and the single-image utilities: `ctf_correct`
(`read_imgbatch`), `write_classes`, the random and time-series reference
selection of `cls_init=ptcl` (`simple_procimgstk.f90`), the project thumbnails,
and the byte copy of `consolidate_particles`. The session takes pairs of stack
name and image index; `ptcl_read_session` resolves a particle to them with
`sp_project%get_stkname_and_ind` (`project_stack_indexing_policy.md`, reader
policy).

- **One open per stack per pass.** The session decodes a stack's header once
  per open. The stack read last in a batch stays open for the next batch.
- **Plain read-only descriptors.** Each read stream opens, reads and closes its
  own stacks inside the parallel region. The opens run concurrently; there are
  no Fortran units and no existence checks before an open.
- **Coalesced spans.** The images needed from one stack are read in spans, one
  positioned request each. A span may bridge at most `SPAN_GAP_BUDGET` (2 MiB)
  of unneeded bytes between two needed images, holds no more unneeded images
  than needed ones, and stays within its stream's share of the scratch. The raw
  scratch of a session, over all streams, is capped at `SPAN_SCRATCH_CAP`
  (64 MiB).
- **The prefetch window.** Told the next batch, the session opens up to
  `PREFETCH_MAX_STACKS` (64) of its stacks. A producer thread then reads up to
  `PREFETCH_WINDOW_BYTES` (128 MiB) ahead while the caller computes.
  Prefetching changes no byte read.
- **The stream count** is a property of the storage, not of the CPU count
  (`io_read_nstreams`): it is probed per device, and the existing
  `SIMPLE_IO_NSTREAMS` overrides it.
- **Pixel modes.** The descriptor path decodes bytes, 16-bit integers, float32
  and float16. Any other mode is read through the image file reader
  (`dstack_io`), one image at a time.
- **Failures stop the run.** A missing or truncated stack, a short read, a box
  that differs from the pass's, an index outside the stack, or running out of
  descriptors each stop the run, naming the stack. Interrupted reads are
  retried.

Stack rows that share one file are grouped by file, so the file is opened once
for all of them (`project_stack_indexing_policy.md`, reader policy).

## The particle buffer

A 3D search fills a pass-sized buffer of decoded images before its batch loop.
The reconstruction of the same pass, which runs after the assignment barrier,
copies its images from that buffer instead of reading them again. The buffer
lives for one pass in one process
(`3D/separate_alignment_and_reconstruction_for_multistate_peak_mem_reduction.md`).

A polar pass at a cropped box (`box_crop < box`) keeps spectra instead of
decoded images (`ptcl_spectra`, `src/main/builder/simple_ptcl_spectra.f90`).
Before its batch loop the pass reads the particles it has no spectrum of,
normalises each in its noise region, transforms the full box and keeps the
unshifted Fourier crop (`fill_pass_spectra`; on the GPU route the card makes
the crops). The batches read nothing: each particle's alignment image is its
kept crop, shifted, and the reconstruction's observation, or in 2D the image the
class sums take, is the crop back in real space (`get_rec_observation`,
`build_batch_particles2D`). A 3D pass keeps spectra in any process; a 2D pass
keeps them on a resident lane, on either route, except in the stream's pool,
whose batches are full-size (`crop_particles2D`). The outputs are bit for bit those made from
the images, and the store is about `(box/box_crop)^2` smaller than the images.
One exception: the PCG reconstruction's own observation image transforms with
several threads when `box_crop` is 200 or more, and a kept one is transformed on
one thread, so there the two may differ by rounding. A pass that also holds
Cartesian references in its process (shared memory with `pose_cont=yes`) keeps
the raw images, from which its Cartesian slots are prepared.

The host takes the kept spectra of either route, a card only those in its own form
(`ptcl_spectra%serves`, which `take_records` asks). The two put a transform's
phase origin at different places, the host at the box's centre and the card at its
first pixel, so the sign alternates with h + k: `get` and `put` turn it where the
store is in the card's form. A pass of the host keeps such a store, and what it adds
gets the card's form. So a pass of the host after passes of the card, such as a terminal
`greedy` pass of `solve2D` that has no form there (`shift_sigma=0`), reads no image again
that the passes before it kept. Its particles are then
those the card cropped, equal to the host's within float32 rounding, not to the bit.
The other way there is no exchange, and a pass can prepare on the host and insert on
the card: a classic
`shc` pass over several states that searches shifts, with `mlx=yes`, prepares on
the host and inserts on the card. There the reconstruction reads its images
again, once. Without shifts, as in the first two stages of `solve3D`, such a pass
prepares on the card too.

A resident lane keeps its spectra for its next pass. A spectrum is taken again
only if nothing it was made from has changed: the two boxes, the two noise
masks and the store's form, which the host takes either way; the particle's stack, place in it and noise
region, and the stack file's name, inode, size and time of change for the
particle. Anything else is made again, alone.

A 2D pass that centres (`l_centring`) moves particles between the two noise
regions from pass to pass, as their shifts settle. Its store keeps each
particle's spectrum of both regions (`ptcl_spectra_key%l_both`), made from one
read and one upload, so a particle that changes its region is held. Where both
do not fit the budget it keeps one, as 3D does. The first pass that centres fills
the store again: the passes before it kept one region.

The lane gives the store back when a pass cannot use it and, after any run but
one of `refine2D`, when its run rests (REST). Each stage of `solve2D` is a run,
and the next takes the same particles at the same boxes, so a lane of `refine2D`
keeps its store over the REST. It gives it back when the first part of the next
run is another program's, or at a second REST without a part between, when the
layout has left the lane out (`rest_kept_spectra`, `wake_kept_spectra`). A process
that is no lane gives the store back at the pass's end; the end of a lane's
process, by STOP or by an error, ends its store. The store has slots to spare, four times the
square root of the particles it is made for, since a part's count varies between
samples.

A 2D pass on a sample asks for room for all the selected particles of its part
(`nroom`), since the next sample prefers those this one left out. Where the budget holds
them, a spectrum stays while its particle sits passes out, and a part reads each
particle once while its lane, stack, boxes and route stand. A stack seen to have
changed takes all its spectra along, those of particles out of the pass too. A
lane that runs several parts takes the slots of particles that sit out only when
a pass has no other. Where the budget does not hold the part, the store is that
of the pass alone, or of the first of its particles that fit. 3D asks for no such room, and its plan charges the pass's
spectra: what it reuses depends on the draw, every particle of a sticky sample
(stages 1 and 2 of `solve3D`), nearly every one while the noise regions settle
(stages 3 and 4), and after that only what two draws share.

The buffer's hand-over between a 2D probability-table pass and the search pass
of the same iteration (the table filling the buffer, the matcher copying its
batches from it) was retired on 2026-11-05 with the table pass: the 2D batch
pipeline reads and prepares each batch once for the fill, the draw and the
search (`prob_align_batch_pipeline.md`), so a 2D iteration reads each particle
once without the buffer.
The buffer's budget is half the task memory a queue system grants; otherwise
it is the node's physical memory (`MemTotal` on Linux, `hw.memsize` on macOS)
divided by twice the number of processes the node runs (`ptcl_buffer_budget`).
The probabilistic pipeline first reserves its estimated alignment context
(references, thread scratch, assignment state and the chosen batch's arrays)
from this budget; the buffer or the kept spectra get the remainder. A planned
part, in 2D as in 3D, takes the smaller of its plan's grant and what its share
has beyond all that its pass is charged (`resources_policy.md`, "The particle
store"). The
capacity planner reduces the preferred batch before allocation when necessary.
The estimates cover dominant arrays; the other half of task memory remains
available to project state, plans and the separate reconstruction/restoration phase.
A share above the budget, or an allocation that fails, leaves the buffer empty,
and the batches are read from the stacks as before. The outputs are the same
either way.

## Benchmarks

With `L_BENCH_GLOB`, every file of a reading pass reports the following for
that pass: particle reading time, apart from preparation; stacks opened; read
requests; bytes requested, read, prefetched and advised to the kernel;
prefetched bytes used; and images copied from the buffer. The search files of
refine3D and refine2D also report the buffer's budget, its size and its outcome, and how many
spectra were kept from an earlier pass and how many were made.

A gain is claimed only from the same case measured before and after.
