# Lost loop iterations on Apple silicon: what was exposed, and what was done

Status: closed 2026-12-31. Inventory on `9aa556727`; the one edit is in `src/utils/parallel/simple_omp_loop_start.c`.

## 1. The answer

GNU's OpenMP runtime (libgomp) on Apple silicon can skip the first iterations of a loop it schedules itself. SIMPLE has
been guarded against this since `ba6814dd7` (2026-12-15): `simple_omp_loop_start.c` takes the place of the three runtime
entries such loops start through, and a lock supplies the ordering the runtime lacks. No loop was converted. The maintainer's
Mac builds use Pixi alone, whose runtime lacks the defect; the guard stays for the Homebrew route of `docs/installation.md`.

XEMA had no such guard. It repaired the same defect by converting its ten loops (XEMA `fda65524`).

## 2. The defect

The first thread to reach a loop writes its bounds into a shared record and then publishes a pointer to the record. In
`libgomp/config/posix/ptrlock.h` the pointer is written and read without a barrier, so an ARM processor may show another
thread the pointer before the bounds. That thread works with the bounds of an earlier loop. GCC PR 40362, comments 17 and 18;
unchanged in GCC 16.2 and on trunk. Linux has the barrier, x86 keeps stores in order, and LLVM's runtime orders the bounds.

What happens depends on the stale bounds:

- The stale end is at or below the new first iteration: the thread takes the iteration and **drops it without a message**.
  Loops over consecutive blocks meet this most, since each starts where the last one ended.
- The stale end is above the new one: the thread runs **past the end of the loop**.
- The stale start is read: iterations are **repeated**.

The guard's commit describes the last two. The first was found in XEMA and is the silent one; the same lock prevents it.

## 3. What was checked

| Question | Evidence |
| --- | --- |
| Does the guard stop lost iterations? | XEMA's reproducer, Homebrew GCC 16.2.0, M2 Ultra, 6 threads, 4 runs of 30 s each, by turns. Without the guard 79 iterations lost in 4.2 million loops, in every run. With `simple_omp_loop_start.c` linked in, none in 12.8 million |
| Does any loop start another way? | The undefined symbols of all 1,112 objects of the Pixi build of 2026-12-31: dynamic, guided and ordered loops start only through the three guarded entries. gfortran 15.3 (Pixi) and 16.2 (Homebrew) choose the same entries for the forms SIMPLE uses, `collapse(2)` included |
| Is the guard in the programs? | Defined in `simple_exec`, `single_exec` and `simple_viewer` of that build |
| Are `parallel sections` exposed? | No. gfortran calls `GOMP_parallel_sections`, which fills the record before the team starts; in the installed library it does not call the racy hand-over. The same holds for the combined `GOMP_parallel_loop_*` that three testers use |
| And the recommended build on a Mac? | Pixi links LLVM's `libomp`, which does not have the defect; the guard steps aside there |
| Libraries beside SIMPLE | Homebrew's FFTW and OpenBLAS call none of the racy entries |

Not checked: a complete SIMPLE built with Homebrew's compilers (the guard was tested there with the reproducer alone; the
report of the Pixi work has the loop tests passing in such a build), and any real workload.

## 4. The places

99 directives have `schedule(dynamic)` or `schedule(guided)`: 69 in production code and 30 in tests and benchmarks. The
count of 104 that started this work was not reproduced. Not in that count, but started through the same hand-over, are the
three `ordered` loops of `simple_starfile.f90` (145, 247, 455).

All are guarded. The tables say what a lost iteration **would** do without the guard, read from the code, not provoked.
They show what is at stake if the guard is ever dropped, and what Mac runs from before `ba6814dd7` with GNU's runtime may
contain.

### Over consecutive blocks: the most exposed (13)

| Place | A lost iteration would mean | Noticed? |
| --- | --- | --- |
| `simple_eul_prob_tab_neigh.f90` 558, 864, 875, 1165, 1175 | a particle without candidates keeps its old orientation | no: counted with the particles that kept theirs for a good reason |
| `simple_eul_prob_tab2D.f90` 339, 481, 576, 586 | a particle without a row of scores | yes: "incomplete dense row" or "Failed sparse posterior particle assignment" stops the run |
| `simple_strategy_pose_student.f90` 1216, 1228 | a particle's predicted or aligned pose is undefined | partly: a missing reference stops the run if its memory happens to hold zero |
| `simple_strategy_class_student.f90` 897, 909 | a particle's predicted class or alignment is undefined | no |

### Per particle or per batch, from 1

| Place | A lost iteration would mean | Noticed? |
| --- | --- | --- |
| `simple_strategy3D_matcher_search.f90` 113, `simple_strategy2D_matcher.f90` 245 | a particle is not searched: old orientation, no new noise estimate; in 2D also the shift of another particle of the batch before | no |
| `simple_eul_prob_fill_blocks.f90` 56, `simple_eul_prob_tab_neigh.f90` 1156 | a whole block of particles without scores, which keep their poses | no, or only in the count of kept poses |
| `simple_classaverager_restore.f90` 324 | the particles of one half of a class missing from its sums | no |
| `simple_reconstructor.f90` 2329 | a particle's plane undefined in the reconstruction | no |
| `simple_polarft_cont_calc.f90` 363 | an undefined score and gradient for one pose | no |
| `simple_stack_read_session.f90` 202, 365 | 202: the images of one stack are never read, and its status stays "OK"; 365: a stack is not opened ahead | 202: no |
| `simple_sp_project_ptcl.f90` 506 | pruning writes a stack, its micrograph and its particles as empty records | no |
| `simple_commanders_project_core.f90` 899 | a range of particles keeps its old state instead of 0 or 1 | no |
| `simple_pickref_corr_batch.f90` 129 | a batch of picking positions without scores | no |
| `simple_strategy_pose_student.f90` 403, 686; `simple_strategy_class_student.f90` 539 | a wrong calibration value for a held-out particle | no |

### Images, movies and volumes

| Place | A lost iteration would mean | Noticed? |
| --- | --- | --- |
| `simple_particle_extractor.f90` 326, 572; `simple_movie_stack.f90` 230 | a frame or image is not allocated before use | probably, by a crash |
| `simple_particle_extractor.f90` 395, 581, 623, 668, 692 | a frame left untransformed, or particle images empty, incomplete or not normalised | no |
| `simple_volinterp.f90` 123, `simple_image_freq_anal.f90` 348 | a line of Fourier components zero in a rotated volume; a direction missing from the conical FSC | no |
| `simple_reconstructor.f90` 2361, 2885 | 2361: only the balance of the threads; 2885: a layer's sums undefined | 2885: no |
| `simple_nano_density.f90` 939 | a column of atoms not fitted in that sweep | no |
| `simple_dose_series.f90` 331, 490, 1085 | a resolution shell without its sums, fit or comparison | no |

### Matrices, networks, heterogeneity, files

| Place | A lost iteration would mean | Noticed? |
| --- | --- | --- |
| `simple_pspecs.f90` 102, 117; `simple_strategy2D_utils.f90` 345, 440 | distances of 0, so a class looks identical to others when clustered | no |
| `simple_hhcnn.f90` 1469, 1699, 1771, 1815, 1864; `simple_cavg_cnn.f90` 129; `simple_cavg_cnn_predict.f90` 135 | a gradient, weight slice or prediction stale or undefined | no |
| `simple_flex_pca_basis.f90` 523; `simple_flex_pca_embed.f90` 177; `simple_flex_probe_fit_estep.f90` 23, 374; `simple_flex_cls_expansion.f90` 547, 846; `simple_flex_cls_kernel.f90` 149, 515, 665; `simple_flex_traj_denoise.f90` 120, 507, 621, 695 | a particle, direction or block of coefficients missing from the heterogeneity analysis | no |
| `simple_file_digest.f90` 102 | a file's digest stays 0 | only where digests are compared |
| `simple_starfile.f90` 145, 247, 455 (`ordered`) | rows missing from, or repeated in, a STAR file | no |

### `parallel sections` (3): not exposed

`simple_rec3D_master_halves.f90` 263 and 612 and `simple_reconstructor_tester.f90` 1245. Line 612 is not compiled on macOS.

### Tests and benchmarks (30)

`simple_polar_matching_bench.f90` has 15, the other 15 are in ten `*_tester.f90` modules. A loss would fail a test or skew
a timing. Two of them are the guard's own test.

## 5. What was done, and why

The guard dropped its lock when LLVM's runtime was found anywhere in the process. In a program that loads both runtimes and
runs its loops on GNU's, that left the loops exposed. It now asks the library that holds the loop entry (`is_libomp`). No
build of SIMPLE is known to load both.

| Reproducer, 6 threads, M2 Ultra | Guard before | Guard after |
| --- | --- | --- |
| both runtimes, GNU's first | lock off, 44 iterations lost in 1.8 million loops | lock on, none in 3.9 million |
| GNU's alone | lock on, none lost | the same |
| Pixi's `libomp` alone | lock off, none lost | the same |

Verified on macOS with the incremental Pixi Release build: static gate, fast gate 15 of 15, `unit_parallel` with its OpenMP
loop suite. Not run: a complete SIMPLE built with Homebrew's compilers, and Linux, where the file is not compiled.

Rejected:

- Converting the loops to a counter of their own: 69 production loops in 32 files, for what one file does already.
- `schedule(static)`: the searches are dynamic because particles differ in cost.
- A rebuilt runtime on Macs: each Homebrew user would have to install it, and the next `brew upgrade` undoes it.
- A static check for OpenMP forms the guard does not cover (`schedule(runtime)`, `schedule(auto)`, `schedule(monotonic:...)`,
  `sections` outside `parallel sections`, `copyprivate`, `ordered` with a dynamic schedule): SIMPLE has none, and the
  maintainer's builds no longer meet the defect.
- Repeating results made on a Mac with GNU's runtime before `ba6814dd7` (maintainer, 2026-12-31).

The guard can go when the Homebrew route goes, or when GCC repairs PR 40362 and the oldest supported compiler has the repair.
