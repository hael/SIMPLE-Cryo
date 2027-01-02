# The GPU port of SIMPLE: status and order of work

Status page, kept current. State of 2026-12-24, read on `b410ae525`. It covers the whole suite and says what comes next.
The detail of the 3D programs is on [their own page](../completed/solve3D_gpu_status.md), and the contracts are in the
[MLX backend policy](../../policies/mlx_backend_policy.md). A campaign has its own plan; its row here changes when it lands.

**In one paragraph.** Live stream throughput has priority (maintainer, 2026-12-24). The work is divided by data flow, not by
program: data that stays on the card between steps is what made `solve3D` fast. The 3D particle flow is on the card, 2D is in
a run on the M5, and nothing before the particles is. No stream stage uses the card: no source of the stream names the key
`mlx`. Next is the [profile of the stream's preprocessing](stream_preprocess_profile.md), then a decision on how stream jobs
share a card for deployment. The [standalone preprocessing plan](preprocess_on_card.md) of 2026-12-26
lets one worker test motion correction and CTF estimation independently of that placement decision.
The private M2 experiment stopped on 2026-12-28 after all five preliminary Metal lists lost to all-core CPU.
Existing CUDA qualification work still precedes integration of shared changes.

## 1. The flows

| Flow | Steps | State | Record |
| --- | --- | --- | --- |
| Particles, 3D | prepare, match, insert, solve, filter, reproject | On the card for default `solve3D` and `refine3D`; key `mlx`, default `no` | [status](../completed/solve3D_gpu_status.md) |
| Particles, 2D | prepare, match, class sums | On the card for `solve2D` and `refine2D` under the key `mlx` (`fcebbbd67`, 2026-12-25) | [plan](../completed/solve2D_on_card.md) |
| Particles, after a student's prediction | the alignment over the shift disk against the class student's candidate classes, or the pose student's cone | On the card under `mlx` in the run `students_card` (2026-12-26, on master as `703dfa05c`): both alignments through the matching device (the pose student's 40 to 50 times shorter, the class student's 6 to 21 times), and the pose student's teacher rows. The students' network has its device and a tested forward pass; prediction through it missed the 30 % rule (20 to 22 % on the pose student's forward pass) and stays on the host; both students train on it under `mlx` (the loss, the gradient and Adam on the card; a training 32 to 70 % shorter). The three-seed block: every map of the validators within one FSC shell of the host's or its range; outside the host's range, the device's alignment leaves streptavidin's in-plane median 0.6 deg and its direction median 0.35 deg higher. `prob_neigh_mode=hhcnn`, the shortlist as the search's neighbourhood, was built, read and removed on 2026-12-26 ([record](../rejected/pose_shortlist_neighbourhood.md)); which refinement follows the prediction is the [test plan](../completed/refine_after_prediction_test.md)'s question. Not verified: CUDA, Linux, parts on a cluster. Numbers and what is open in [the students on the card](../completed/students_on_card.md) and its [report](../completed/students_on_card_report.md) | [purpose](polar_student_future_directions.md#what-the-students-are-for), [after prediction](polar_student_future_directions.md#5-after-prediction-the-shortlist-as-the-neighbourhood-the-view-solve-as-the-refinement) |
| Heterogeneity | FLEX PCA fit | Shared-memory fit and distributed workers pass on Metal; master solve and full verdict open | [shared](../completed/flex_fit_gpu_report.md), [distributed](../completed/flex_distributed_gpu.md) |
| Micrographs | movie, motion, CTF, later pick and extract | Resident prototype stopped. Retain the benchmarks and keep preprocessing on CPU. | [profile](stream_preprocess_profile.md), [one preprocessing worker](preprocess_on_card.md) |
| Volumes and the rest | docking, symmetry search, class-average processing, student training, SINGLE | Not started; not profiled for this purpose | none |

## 2. The stream, stage by stage

Jobs and threads are the defaults of `simple_stream_master_resources.f90`. "Reaches" says which existing or running port the
stage's work would use.

| Stage | Heavy work | Jobs × threads | Reaches |
| --- | --- | --- | --- |
| p01 preprocessing | motion correction, CTF, first segmentation picks | 16 × 4 | nothing: the micrograph campaign |
| p03 initial analysis | picking in its own process, `solve2D`, `solve3D_cavgs`, 2D chunks | 32 threads; jobs of 16 | `solve2D`, once it passes the key; `solve3D_cavgs` not checked |
| p04 picking | template correlation, extraction | 8 × 8 | nothing: the micrograph campaign, second part |
| p05 sieve | 2D chunks | 4 × 16 | `solve2D`, once it passes the key |
| p06 pool | 2D iterations with the pool's own classic searches | 6 × 8 | not in the `solve2D` plan; its stage 1 rows are built to be reused |
| p07 multistate 3D | `solve2D`, `cls_expansion`, `solve3D_cavgs`, `refine3D` | 8 × 8 | `solve2D` and `refine3D`, once it passes the key; the other two not checked |

Two facts of the stream bind the design:

- *p01 and p04 are separate jobs, often far apart in time.* Picking waits for references that p03 makes from p01's
  micrographs. The micrograph therefore leaves the card after CTF estimation and p04 reads `intg` from disk. Motion and CTF
  are one chain on the card; picking and extraction are a second one.
- *A set of five movies is a new process.* On the Blackwell a new process pays 0.7 s for the card with a filled kernel cache
  and 10.4 s without a cache directory (measured on matching parts). A process that lasts over many sets avoids it.

## 3. Order of work

| | Step | Why here | Needs | Machine |
| --- | --- | --- | --- | --- |
| 1 | [Profile p01 and p04](stream_preprocess_profile.md) | No profile of preprocessing on real movies was found in the notes | nothing | the x86 node; its last phase the M5 and the Blackwell |
| 2 | The card in [cluster job placement](cluster_job_placement.md) | That plan places jobs by CPUs and memory and does not name the GPU. Sixteen independent jobs on one card need an owner of the card's memory | 1 for sizes; decision B | any |
| 3a | [Motion correction and CTF in `prg=preprocess`](preprocess_on_card.md) | One worker retained frames through both steps | The host code first: [preprocessing in batches](preprocess_batched.md), planned 2026-12-28. The card is tried again once it is accepted. No deployment | M2 measured, M5 and Blackwell untested |
| 3b | Enable the route in p01 | Concurrent workers need a budget and a card owner | 2, 3a | Stream node with a qualified GPU |
| 4 | The key through p03, p05 and p07 | The stages that start `solve2D` and `solve3D` jobs gain without new kernels. First check which passes over class averages have a form on the card | `solve2D` landed and qualified; 2 | M5, then Blackwell |
| 5 | The 2D pool (p06) | A search of its own | `solve2D` landed | M5 |
| 6 | Picking and extraction (p04) | Order against 5 set by step 1's numbers. The host code first: carried out by an unattended run on the dell on 2026-12-31 and on master as `8729c0b03` ([record](../completed/pick_extract_host_refactor_report.md)). The host's [second pass](pick_host_second_pass.md) took segmentation first, then the reference picker (ruled 2027-01-01: a first analysis fast is a stream's most critical step and waits for segmentation's picks). It was carried out the same day by an unattended run on the dell and waits for the maintainer's read; the card's plans, segmentation's first, start from section 7 of [its report](pick_host_second_pass_report.md); what each stage needs before it takes the card is in [the stream and the card](stream_card_order.md) | 1, 2 | M5 |
| 7 | Volumes and the rest, item by item | On demand | a profile of a workflow that needs it | |

Steps 1 and 2 can start while the `solve2D` run holds the M5: neither edits a file in that plan's table.

SINGLE's `refine3D_nano` sets `objfun=cc` and defaults to `refine=neigh`. Neither has a form on the card, so it gains nothing
from passing the key. It is a decision of its own, not a remainder of the 3D port.

## 4. Rules for every campaign

1. **Profile, then plan.** The [porting guide](../../guides/how2port_to_gpu.md) holds. A campaign starts from measured seconds
   on the critical path.
2. **CUDA before the next campaign.** A campaign is closed when the Blackwell has run its qualification and one production
   workflow. The open checks of section 5 come first.
3. **Done means `mlx=auto` by default for that program.** Until then users do not get the gain. The maintainer rules on each
   default after a read on real data.
4. **Share at the second use.** No general GPU image class is built in advance. A device is generalised when a second flow
   needs it.
5. **One campaign at a time edits the shared files:** `src/main/mlx/`, `simple_resource_plan.f90`,
   `simple_matcher_gpu_pass.f90`, `scripts/mlx_cuda_text.py` and the MLX policy.
6. **Stop when the host's remainder is what the user waits for.** Say so here and close the flow.

## 5. Open checks on CUDA

| What | State |
| --- | --- |
| Default `solve3D`, one state | thirty runs on the Blackwell, 2026-12-24 ([status](../completed/solve3D_gpu_status.md), section 3) |
| Several states; `refine3D_auto`'s registration pass; the Blackwell guide's acceptance steps | open |
| FLEX PCA | open |
| `solve2D` | after its run |

The x86 node `fwl-c142985` holds an RTX A4000 that SIMPLE cannot use today: `info_machine` finds no device that opens
(2026-12-24, driver 525.116). Whether a newer driver would make it a CUDA smoke host has not been tried.

## 6. Decisions of the maintainer

- **A. The rate to reach.** Ruled 2026-12-24: as fast as possible. No rate closes the micrograph campaign; rule 6 of section 4
  does.
- **B. Who owns the card in a stream.** Proposed, to be judged on step 1's numbers: a few lasting preprocessing processes,
  each with host threads that read and decode ahead, in place of sixteen short jobs that each open the card.
- **C. Pool or picking first** (steps 5 and 6). Default: whichever holds more core-seconds a movie in the profile.
- **D. Left out for now.** Ruled 2026-12-31: no time goes into `cls_expansion`, whose use in the new stream is not
  settled, nor into SINGLE, which follows the biological programs.

## 7. Not worth porting, on present evidence

| Work | Evidence |
| --- | --- |
| Restoration of class averages in `solve2D` | 1.4 s of 148 s ([plan](../completed/solve2D_on_card.md), section 1) |
| Cartesian poses of `refine=cont` | a mixed route was 32 % slower on the M2 ([note](../completed/continuous_pose_gpu.md)) |
| Label smoothing of the nonuniform filter | 0.083 s a call on the card, 0.030 on the host ([3D status](../completed/solve3D_gpu_status.md), section 1) |
| Particle extraction in p04 | at p04's eight threads its windows and normalisation take 0.14 s over five micrographs against picking's 5.2 s; its largest step is writing the stack ([record](../completed/pick_extract_host_refactor_report.md)) |

The 3D status page, section 7, lists the layouts and practices that were measured and rejected.
