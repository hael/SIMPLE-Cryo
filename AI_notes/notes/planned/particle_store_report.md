# Report: 2D takes the store of particle spectra

Report of the unattended run `particle_store_2d` (Blackwell host, 2026-12-26 to 27), which carried out Phase 2 of
[particle_store.md](particle_store.md) on `4a9be1fc1`. Nothing is committed: the change is the working tree, and its diff is
`review/phase_2.diff` in the run's directory, `~/agent_runs/particle_store_2d`. Paths below without a folder are under its
`scratch/`. The plan's Progress has the detail.

## The verdict

**Passed.** `solve2D mlx=yes` takes 23.6 % less wall time on PfCRT and 29.9 % less on EmbB (asked: 20 % on both), and gives
the base's results to the bit.

| Set, mean of seeds 1 to 3 | Base, s | With the store, s | Less | Matcher alone, s |
| --- | ---: | ---: | ---: | --- |
| PfCRT, the verdict (`b1_`, `n1_`) | 118.7 | 90.7 | 23.6 % | 84 to 57 |
| EmbB, the verdict | 271.2 | 190.1 | 29.9 % | 207 to 137 |
| PfCRT, on the build that finished the phase (`b2_`, `n2_`, `b3_`, `n3_`) | 119.2 | 86.8 | 27 % | 84 to 57 |
| EmbB, the same | 264.1 | 203.4 | 23 % | 207 to 137 |
| PfCRT, `mlx=no` | 148.6 | 134.2 | 9.7 % | 114 to 103 |
| FlhB, `mlx=yes`, seed 1, both with the file in memory | 717.7 | 464.0 | 35 % | 609 to 334 |

Three things to know when reading it:

1. **PfCRT's margin leans on noise.** One base run of the verdict lost about 10 s outside the matching. Against the earlier
   three runs of the base (113.6 s) the gain is 20.1 %. The matcher's own time does not vary: 33 and 34 % less.
2. **The second pairs were disturbed.** The machine's security scan slowed the disk during three runs: two of the new build on
   EmbB (393 and 264 s) and one of the base on PfCRT (197 s). As first run, those pairs say PfCRT 143.8 to 86.3 s and
   EmbB 266.3 to 287.9 s, no gain. The table has the three pairs run again, base and new in turn, whichever the scan had slowed.
3. **FlhB's first base run (1088 s) read 54 GB from a cold disk** and is not the comparison; the base ran again.

## What changed

- **A 2D pass on a resident lane reads its particles once.** `refine2D_exec` opens the store after its batch and budget are cut,
  `fill_pass_spectra` fills it, and `build_batch_particles2D` prepares from it, on the GPU and on the CPU. Raw images are read
  and sent in pass 1 and in pass 6, and in no other pass, on all three sets.
- **The store holds both noise regions of a particle where the pass centres.** Particles change region as their shifts settle:
  with one region 14,065 of 16,905 were made again in pass 7. Both come from one read and one upload.
- **It outlives a stage in 2D.** A lane dropped it at every stage's end, and in 3D still does.
- **The estimate of a 2D lane** now has what its process holds, the GPU library's host memory, the batch on its way to the card
  and the reader's window. The store itself is a spare term: no layout pays for it.
- `final_rec_layout` hands `ncunits` to the final reconstruction, with its test (from Phase 1).
- The policies on reading, resources, the GPU backend and `solve2D`, as the contracts landed.

## Decisions taken in the run

| Decision | Why | Where |
| --- | --- | --- |
| Both noise regions in 2D, one where both do not fit | the values stay the base's to the bit; one upload makes both | `simple_ptcl_spectra.f90`, `particle_read_path_policy.md` |
| Only `refine2D` runs keep their store over a REST | 3D's boxes change between stages, and its master needs the room for the final | `rest_kept_spectra`, `wake_kept_spectra` |
| The store is spare memory, not a charge that decides lanes | charged as fixed it refused a small node that runs without it; an existing test caught this | `resources_policy.md`, `part_charge_bytes` |
| One small-memory check sizes its node by the planner's own charge | the charge has new terms; its assertions are unchanged | `test_planned_refine2D` |
| `store1` got a warm-up of EmbB before the verdict | the base had one; `pairs.sh` warms PfCRT alone | plan, Progress |

Deviations from the plan's words: `refine2D_part_demand` lists the store but the layout is not charged for it, as above; and four
files were added to the plan's table (`simple_gpu_budget.f90`, `simple_resource_demand.f90`, the two notes), and the preparation
device's two files were given to this phase.

## Evidence

- Identity with the base, files and project: `2d`, `2ds`, `3d`, each on CPU and GPU (`logs/s4_id.log`); the four 2D cases again on
  the final build (`logs/s5_queue.log`). A run of all 30 passes on the real PfCRT particles, one thread a part, `mlx=yes`, on the
  verdict's build: 154 files, all the same to the bit (`runs/det_*`).
- Fast gate 15 of 15, `test=gpu_route mlx=yes` 19 of 19 suites on the final build, the static gate.
- Lanes and batches are the base's: 19 then 13 on PfCRT, 19 then 14 on EmbB.
- Planted errors, each shown to fail its check: one region's crop returned for
  both by the device (8 checks); the wrong region's spectrum given; a region change that is not seen; a store of one region taken
  for one of both; a store kept after a run that is not `refine2D`, and by a run of another program; a lane's held memory left out
  of the plan (3 lanes for 2); the upload's and the reader's charge halved; `ncunits` not handed on
  (`logs/build_p1b.log`, `build_p2.log`, `build_p3.log`, `plant1_prep.log`; the script is `logs/plant.py`). The store charged as
  fixed memory failed two checks before it was corrected (`logs/build_s3.log`).
- Host memory of a GPU part, largest measured, base and new: PfCRT 1.75 and 1.85 GB, EmbB 1.71 and 2.00, FlhB 1.92 and 2.53. The
  measured part of the estimate falls from 1.03 to 1.21 (2.3 to 2.8 in the first pass) to 0.87 to 1.03. A CPU part measures at most 0.79 GB (base
  0.72), 0.82 to 1.00 of its estimate (base 1.17 to 1.30).

## What an upload still costs a pass

Passes 7 to 30, seconds a part, from the bench records:

| | PfCRT | EmbB | FlhB |
| --- | ---: | ---: | ---: |
| A pass, base | 2.61 | 6.64 | 20.09 |
| A pass, with the store | 1.57 | 4.03 | 9.98 |
| of it preparing from the kept spectra | 0.43 | 1.10 | 2.65 |
| spectra sent, GB, all parts | 0.99 | 2.37 | 5.15 |

So a quarter of a pass is still the kept spectra going up and being prepared. A faster upload or a tier on the card (Phases 4 and 5)
can gain at most that, about 11 s of 87 on PfCRT and 26 s of 200 on EmbB. The records do not split the upload from the kernels.

## Left open

- **Pass 6 fills again even where the lanes stay**, because the search starts to centre there and the store takes the second
  region. Keeping both from pass 1 would save that fill for a fixed `nparts`, for twice the memory in the first stage. Not done.
- A lane that the layout leaves out keeps its store until the next stage's end, and the plan counts a waiting lane's memory as
  free. The base does the same with all such a lane holds.
- The 3D plan leaves out the same three held terms that 2D was missing. Not touched: 3D's charge is not this phase's.
- With `nparts` given, the room for the parts' shared exchange is reckoned without a look at the device, so on a Mac too as if the
  GPU library took 0.8 GB of the host a lane. The exchange may go through files there a little sooner.
- **Not run: the Mac half.** Metal builds, the shared-memory charge on a real M5, and its timing. The plan on a described M5 keeps
  its lanes.
- No run of a stream's 2D pool, of `nparts` given by hand at scale, or on a cluster queue, where there are no resident lanes and
  so no store.

## Proposed skill texts (not edited)

- `simple-main-strategies-search`, line 65, for "A resident lane keeps the store between its jobs until REST.": "A resident lane
  keeps the store between its jobs, in 3D until REST, in 2D over it (`rest_kept_spectra`). A 2D pass that centres keeps both noise
  regions' spectra (`l_both`)."
- `simple-main-resources`, after line 70: "A 2D part's kept spectra are a spare host term: no layout pays for them, and the matcher
  opens the store with what the lane's share has beyond `part_charge_bytes`."

## Proposed commit message

    Keep 2D's particle spectra between passes and stages

    A resident lane of refine2D reads its particles once and prepares every
    later pass from their kept Fourier crops, of both noise regions once the
    search centres, on the GPU and the CPU. solve2D mlx=yes takes 24 % less
    time on PfCRT and 30 % less on EmbB with the same output to the bit. The
    estimate of a 2D lane has the host memory it left out, and the store is
    spare memory that costs no lane. The final reconstruction runs as many of
    its parts at once as the refinement.

    Review-before-push: the 2D store outlives a REST (simple_matcher_ptcl_io,
    simple_private_exec_driver) and is a spare term of the 2D plan
    (simple_resource_plan, resources_policy): both were decided in the run.
    Review-before-push: a check's node in test_planned_refine2D is sized anew.
    Review-before-push: not built or run on macOS and Metal.
