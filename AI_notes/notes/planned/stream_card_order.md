# The stream and the card: what each stage needs first

Status, 2027-01-01: proposed, for the maintainer's rulings. It authorises no code: each step below becomes a
plan of its own when its entry condition holds. Written against `69ad2e5a0`. Supersedes: none. It takes
section 4 of the picking review (a note removed on 2027-01-01; its text:
`git show 1c05f6860:AI_notes/notes/planned/pick_extract_host_refactor_review.md`) and adds to sections 2, 3 and 6 of
[the port's status page](gpu_port_status.md), which stays the page for the whole suite. Two steps are
plans already: [the headless benchmark](stream_headless_bench.md) and
[picking on the host, second pass](../completed/pick_host_second_pass_report.md), carried out since.

## 1. What reading the code found

At `69ad2e5a0`. Each item was read in the source; none was run.

- **No stage names the key `mlx`.** Typed to the master it is copied onto preprocessing's command line,
  where no code acts on it.
- **Segmentation is a start-up cost.** p01 runs it for a set whose first movie has an import index up to
  1000 (`ninipick`, which only the master sets), and p03 picks at most 500 micrographs itself, reusing p01's
  products where they exist. After that the stream's picking is reference picking in p04, on every accepted
  micrograph. The first pass's record says in its section 8 that segmentation runs on every micrograph of
  p01: that is wrong. The order is ruled on another ground (section 4, point 1): the first analysis waits for
  these picks.
- **The 2D pool (p06) is shut out of the card in three places** and would not be on it if they were opened:
  the probability table and the greedy search both refuse `stream2d=yes`
  (`simple_strategy2D_matcher.f90`, `simple_matcher_gpu_pass.f90`), and the pool's particles are not
  cropped (`crop_particles2D`). After its fifth iteration the pool searches with shifts in a mode that has
  no form on the card. Each pool iteration is a new master process (`calc_pspec`, then `refine2D` with
  `maxits=1`), so nothing on a card outlives an iteration.
- **The chunks of p03 and p05 are `solve2D` jobs** started by the sieve (`simple_ptcl_sieve.f90`), four at a
  time, sixteen threads each. `solve2D` has its routes on the card. The sieve passes neither `mlx` nor
  `ncunits`, and it does not ask the owner of chunk admission (`chunks_side_by_side` and `chunks_allowed` in
  `simple_refine2D_demand.f90`, used by `solve2D_chunks`): four chunks given the key today would each plan
  for the whole card.
- **p07's local refinement is `refine3D refine=cont objfun=cc maxits=1`**: Cartesian poses, which have no
  solve on the card (a mixed route was measured slower).
- **The stream's resources are a table of constants** with a stage's environment variables as overrides
  (`simple_stream_master_resources.f90`). It does not read the node, and it has no memory and no card.
- **A set of five movies is a process and a project**: written in `spprojs/`, published by a rename into
  `spprojs_completed/`, submitted again after a restart if it is still in `spprojs/`.

## 2. Rules for a stage that takes the card

They hold for every step of section 3. Where the resources policy or the MLX policy already says it, the
policy is the text and this line is the stream's case.

1. **The set stays what is owned, published and recovered; the process may outlive it.** A lasting worker
   takes one set after another under one allowance. One writer a set, publication by a rename, a set in hand
   lost and done again when its worker dies, a partial last set after its quiet time, every movie counted
   once: all as today, and tested before the first such worker exists (the headless benchmark's Phase 2).
   How many micrographs a worker computes on at once is its own matter and is neither the set nor what a
   restart sees.
2. **The first cohort is set by import index, never by a batch.** Which micrographs get segmentation picks
   must not move when a worker's batch does.
3. **The integrated micrograph on disk stays the hand-off from p01 to p04.** The two are far apart in time;
   no worker holds an image for the other.
4. **Admission before the device opens.** A stage's job is given its allowance (cores, host memory, bytes of
   the card) by whoever plans the node; the worker opens the device, never the master before it starts
   workers. The allowance counts what stays on the card, the peak of the scratch and the allocator's cache.
   Stages on one node share one card through one owner, as `solve2D`'s chunks do today.
5. **One route an allocation.** The route is settled once, before the work is handed out, and is the same for
   all parts. `mlx=yes` that cannot be met stops; it never falls back for one micrograph or one chunk.
6. **Extraction, optics (p02) and the writes stay with the host.** Extraction's computing is 0.033 s a
   micrograph, and bringing windows back would move 17 to 122 MB where picks are a few kB.

## 3. Steps, each with what lets it start

| | Step | What it is | Starts when | Machine |
| --- | --- | --- | --- | --- |
| S1 | [The stream measured without the GUI](stream_headless_bench.md) | a test of the accounting of rule 1, events, a benchmark | ruled | the dell |
| S2 | [Picking on the host, second pass](../completed/pick_host_second_pass_report.md) | host refactoring, segmentation first (ruled 2027-01-01), then the reference picker | done: on master since 2027-01-02 | the dell |
| S3 | The stream's resources from the node | the table's rows from the node's survey and each stage's demand, with a card's bytes; the sieve asking the chunk admission's owner | decision B; the preprocessing port's report (its estimator of lanes from memory); [job placement](cluster_job_placement.md) for the worker's side | any |
| S4 | The key through the chunks of p03 and p05 | a few lines in the sieve once S3 gives an allowance: `mlx` and `ncunits` on the chunk's command line | S3; `solve2D` qualified on CUDA (an open check of the status page) | M5, then Blackwell |
| S5 | Reference picking on the card (p04) | a port plan from S2's last phase and the preprocessing port's recipe: a lasting worker that keeps banks and a geometry's state, the micrograph up once, picks back | S2 done; the preprocessing port reported; S1 shows picking among what the stream waits for (decision C) | M5, then Blackwell |
| S6 | The 2D pool (p06) | a host plan first: batches of one kind (fresh, searched) scattered back to their rows; what its search after iteration 5 needs on a card without a change of algorithm; a process that lasts over iterations | S1 shows the pool's iteration bounds the classes' delay | the dell, then M5 |
| S7 | Segmentation on the card | a port plan from S2's last phase: non-local means by offset and the carbon clustering on matrices are its kernels; before S5 (point 1) | S2 done; the preprocessing port reported | M5, then Blackwell |
| S8 | The 3D stage (p07) | a profile of each of its calls; the local refinement gains nothing from the key | on demand; `cls_expansion` is out (decision D) | |

What must stay the same in S4 and S6 is the sieve's and the pool's populations: a class's share of the
particles on the card follows the host's (the maintainer's rule for `solve2D`).

Before S7 the host takes a gain that needs no card, in S2: non-local means one offset at a time was measured
three times faster on the filter, which is 0.924 of segmentation's 1.918 s a micrograph, and the carbon
histograms are normalised once. Both were ruled in on 2027-01-01 (the picking plan's decision 6).

## 4. For the maintainer

1. **Segmentation before reference picking.** Ruled 2027-01-01, against this note's proposal: "The most
   critical step is to get a first analysis fast. It determines the quality of the downstream steps." It
   orders S2's phases. That it also puts S7 before S5 on the card is this note's reading of the ruling, to be
   confirmed when the first of the two port plans is written.
2. **Decision C stays**, pool or picking by core-seconds a movie, but it needs S1: nobody has the number.
3. **Decision B, extended to p04**: one lasting picking worker an allowance, as proposed for preprocessing.
   S2 gives the host code the lifetimes such a worker keeps.
4. **Who plans a node's card in a stream** (S3): the master's table filled from the survey, or the placement
   plan's worker. The preprocessing port's ruling that the stream hands a preprocessing job a node points to
   the second; it is the maintainer's design and this note only lists what the stages need from it (rule 4).
5. **The key**: whether `mlx` typed to the master becomes what every stage inherits, default `no` as
   elsewhere, each stage resolving it once (rule 5).

## 5. Corrections this note asks of other pages

- The status page: its row for step 6 names the first pass's commit by its hash before the rebase
  (`d01b18bc9`; it is `8729c0b03` on origin) and says the card's plan starts from the record's section on
  the card; after ruling 1 it starts from S2's last phase. Section 2's row for p06 can say that the pool is
  refused in code, not only missing from a plan.
- The first pass's record: section 8's sentence on how often segmentation runs; the same hash in section 16.
