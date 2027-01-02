# Opening state volumes

`simple_exec prg=opening` runs independently of the stream master. It ends at the particle
volumes. The existing initial analysis owns reference generation. It shares micrograph intake
and extraction with opening and keeps its own decisions about when to pick and extract.

## Source and order

Supply exactly one of `projfile` and `dir_target`. A project contributes active micrographs
with integrated images. Resolve relative paths at the source. Publish copies in row order in
`opening_run/source` using `stream_job_sets`, including the last partial set. A preprocessing
folder supplies its own `spprojs` and `spprojs_completed`. Never finish an external source.

A producer that accounts for every set writes `RESOLVED_SETS` by rename. The first line is
zero. Subsequent lines hold consecutive set numbers, positive for a publication and negative
for a job given up. This prefix can only grow. Admit each publication once, in order, after
all lower numbers resolve. A gap adds no rows. A finished source must settle before the last
fallback or a missing publication can be diagnosed. Idle alone cannot close a sparse feed.

A legacy preprocessing folder has no such record. Sort the available sets at each pass.
If already finished, wait for settling and take the whole listing in number order. During
live acquisition a late set can arrive after a higher number was admitted. Only sources
with the record guarantee the same prefix across delivery orders.

## Counting and freezing

Gather accepted micrographs once. Keep handed-over diameters at file precision. For local
segmentation, decide the bins from measured diameters and assign picks at written precision.
Use the prefix's own box and the extractor's window test. The eligible micrograph count
includes rows with no picks. The usable particle count can decrease after a new set.

Check after every admitted set. Freeze at 25000 usable windows, or at least 100 micrographs
and 3000 usable windows. At settled finish take any positive count. Zero gives insufficient
input. Preserve the selected sets, images, expected counts, bins, box, mask and sampling in
`opening_run/chunk.txt`. Write boxes after the decision. Run at most one four-thread
extraction per four CPUs, with space for three copies of the stacks. Merge in the frozen
order and check the counts, coordinates, stack indices, CTF and sampling before solving.

## Assignment and retry

Start with one state below 2000 particles, two at 2000–2999 and three from 3000.
Use the unchanged particle `solve3D` with C1, five stages, `balance=none`, `lpstop=12`,
`print_states=yes`, the box's default mask and `nparts=0`. Supply `lpstart=12` only for
masks below 144 Å. Each attempt gets its own `opening_run/solve_N` directory.

Forward the requested `mlx` mode and any explicit `ngpus` limit to every solve, including
retries. Keep `nparts=0` so refinement and native reconstruction plan at their own grid
sizes. The existing solver controls eligible matching and reconstruction steps.
`mlx=no` is the CPU default, `mlx=yes` requires a usable GPU for eligible steps and
`mlx=auto` permits CPU fallback. Intake, local segmentation and extraction stay on the CPU.
See the [resource policy](../resources_policy.md) for device and memory checks.

Wait for exit. Count every state, including absent labels, in the last assignment of the
attempt's particle project. A multi-state result needs at least 1000 particles in **each**
state. Otherwise run one fewer state on the same merged particles. A one-state result has
no population floor. Intermediate labels never trigger a retry. If native reconstruction
failed, require the solver's final assignment, complete updated/active coverage and transition
to native reconstruction in order before using the project to reduce the state count.
An earlier failure, malformed labels or a failed reconstruction with sufficient populations
ends as failed. Keep previous products and record the verified populations in `attempts.txt`.

## Evidence and restart

Publish `opening_states.txt` by rename after a successful solve. Each completed stage has
one row per state with its emitted band, crop, map geometry, stage display, labels if emitted
and shape at 20 Å using the mask radius in map pixels. An empty state needs label evidence.
Single-state stage labels are unavailable. The final rows use the final project, native map
and available direction and FSC evidence. A crossing at or finer than 12 Å is band limited.
An unavailable quantity is `NA`. Neither label counts nor direction counts establish how
many particles contributed to reconstruction.

Digest the files of an admitted set and the extracted stacks and boxes concurrently.
Write the results in input order. On restart, recheck the recorded settings, chunk and
table and verify the files in bounded batches.
Include the requested MLX mode and GPU limit in the restart settings for `yes` and `auto`.
Keep the original CPU settings format for `no` so previous CPU results remain reusable.
A finish-based close also checks the completed set count. Set incomplete work aside.
Failure, cancellation and insufficient input cannot publish a completed table. Forward
termination to the stage's outstanding jobs. The solver's own resource checks remain in force.

## Known gaps

The test for completed assignment after a failed solve relies on the current solver's log
messages. A change in those messages must be reviewed with the opening tests. Native
reconstruction can require substantially more memory than the cropped stages.
