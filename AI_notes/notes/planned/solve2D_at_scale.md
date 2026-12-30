# 2D analysis at scale: seed, spread, refine locally, expand

Status, 2026-12-25: planned, not scheduled (Hans, 2026-12-25: a good plan, not for now). The decisions marked
proposed are not yet ruled; check the base and the premises again before starting. Base: `f45f2bf2a`, which
holds the solve2D-on-the-card work ([plan](../completed/solve2D_on_card.md)). Supersedes: section 1 of
[polar_student_future_directions.md](polar_student_future_directions.md) (embeddings, not pursued). Depends on:
- `solve2D` and `refine2D` (validated: yes, in production);
- the class student, `learn_class_student`, `predict_classes`, the candidate artifact and the sparse 2D table
  (`docs/algorithms/class_student.md`; validated: yes on bgal, trpv1 and streptavidin up to 35,645 particles; at
  scale: no);
- `cls_expansion` (in production as the source of sub-class averages for 3D; as the input of a further 2D search:
  no);
- the controller pattern of `particle_sieving_2` (`src/main/sieve/simple_ptcl_sieve2.f90`; validated: it runs and
  is reproducible; its selection quality: no);
- a data set of a million particles or more (not on the Mac or the Dell: Hans's, Phase 2).

## 1. Why

2D analysis of a data set of millions is the class student's second target (decision 2 of
`completed/class_student_2D.md`) and has never been measured. What is measured, all at 35,645 trpv1 particles or
fewer, 24 threads:

- `solve2D` on every particle costs 13 ms per particle. Above `nsample` (200,000) particles it samples each
  iteration, keeps its last stages iterating until every particle has a class, and ends with one dense greedy pass
  over every particle (`AI_notes/policies/2D/solve2D_policy.md`). Its cost at a million is not known.
- Sorting an unseen particle into frozen classes costs 0.54 to 1.16 ms with the student and its alignment, and 0.5
  to 0.7 ms by one `refine2D` pass at the working box (reference matching), with equal class averages
  (`completed/class_student_vs_reference_matching.md`).
- A seed of 10,000, the student on the rest and five sparse iterations tied with `solve2D` on all (450 to 477 s
  against 453 to 468 s).

Every piece exists as a program. Three of them are already chained by `particle_sieving_2`, for rejection. No
program feeds `cls_expansion`'s sub-classes back into a 2D search, and that is the step where a class holding
thousands of aligned particles can come apart into the views and conformations a sample could not separate.

## 2. Contract

- **Stages are whole programs**, each run through its commander on a copy of the work project, as
  `particle_sieving_2` runs them. One owner holds the work project and writes it once
  (`AI_notes/policies/layering_and_project_ownership_policy.md`).
- **The search does not change.** No stage alters how `refine2D` scores, draws or balances its classes.
- **Class populations are a result to report**, against `solve2D` on every particle, at every phase.
- **Off state:** Phases 0 to 2 change no source file. `solve2D`, `refine2D`, `predict_classes`, `cls_expansion`,
  `particle_sieving` and `particle_sieving_2` are byte for byte the base's.
- **Nothing is a default, and there is no new key,** before Hans's ruling on Phase 2.

## 3. Decisions and rulings

1. (2026-12-25, Hans) No embeddings and no per-particle feature export. The clustering already mapped onto the
   particles (`class` and `cluster` in `ptcl2D`) is the representation.
2. (2026-12-25, Hans) The work is how to join `solve2D`, the class student, class expansion and local 2D
   refinement for 2D analysis at scale.

Proposed, awaiting Hans:

3. **The chain.** Seed (`solve2D` on a sample), learn (`learn_class_student`), spread (every other particle into
   the seed's classes), local refinement (`refine2D refine=prob_neigh`), expand (`cls_expansion`), local refinement
   again against the sub-class averages.
4. **The spread has two arms, reported side by side:** `predict_classes` with its alignment, and reference
   matching (one `refine2D refine=prob` pass at the working box). Reference matching stays the comparison beside
   the student (Hans, 2026-11-15).
5. **The seed is 200,000 particles** (`NSAMPLE_DEFAULT_2D`, what a `solve2D` iteration sees today; guessed as the
   right size). Phase 1 runs half of each small set instead.
6. **Local refinement is three iterations** (guessed), with the candidate artifact where it is valid.
7. **The expansion's budget is three times the seed's `ncls`** (guessed), `minpop` and `neigs` at their defaults.
8. **After the expansion the artifact is not used.** `cls_expansion` writes each particle's sub-class as `class`
   and its parent as `cluster`; the artifact is refused on the changed class count and the sparse table runs as
   without it. Mapping candidates from parents to children is new code and is written only if this step's cost
   decides Phase 2.
9. **Particles without a shortlist** (`route` 2) are counted and left in the class the alignment gave them. A
   second seed on them alone is a later question, asked only if Phase 2 shows views missing.
10. **Integration is decided after Phase 2.** Proposed: no new program. An adopted chain becomes a route of
    `solve2D`'s controller for sampled runs, where the spread replaces the iterations that cover every particle
    and the terminal dense pass.

Defaults taken without a question: the run's name `scale2d`; scripts and outputs under its own scratch folder.

## 4. Not in this plan

- Embeddings, self-supervision and generative models (decision 1).
- Any change to `refine2D`'s search, its class balancing or the student's network.
- The stream's pool ([class_student_stream.md](class_student_stream.md)) and rejection
  (`particle_sieving_2`; the [selection student](../rejected/selection_student.md) was given up on 2026-12-26).
- GPU work. The stages take `mlx` as their programs offer it.

## 5. Change types and gates

| Phase | Kind | Gate |
| --- | --- | --- |
| 0 | measurement on the base | none |
| 1 | script over existing programs, no source change | the tree's diff is empty outside this note |
| 2 | the same script at scale | as Phase 1 |
| 3 | result-changing, opt-in, only on Hans's ruling | static gate, fast gate, both paths of the key tested |

## 6. Acceptance

- **Cost.** Wall time per particle of each stage and of each route, on one machine and one layout. The keep rule
  is the repository's: a second route for the same computation needs a measured gain above 30% (`AGENTS.md`),
  here against `solve2D` on every particle at a million particles or more.
- **Class populations.** The sorted population curve and the number of classes holding at least 25 particles
  (`cls_expansion`'s `minpop`), each route against `solve2D` on all. The tolerance is the difference between two seeds of `solve2D`
  on all, measured in Phase 0 and frozen there.
- **Class averages.** The FRC 0.5 crossing interpolated between shells and the mean FRC to 15 Å, on one common
  class set, as the reference-matching record computes them; the number of classes `model_cavgs_rejection`
  accepts. Reported, not gated.
- **The expansion.** Per sub-class `pop`, `sep` and `repro` from `cls2D` after `cls_expansion`, and after the
  refinement that follows: how many sub-classes still hold `minpop` particles, and how many particles left their
  parent. Reported, not gated.
- **Reserved for Hans:** the class-average montages of every route, and the verdict.
- One run per route at scale is a lead, not a finding.

## 7. Common rules and stop conditions

- A stage that cannot start from its predecessor's project is handled in the script as `particle_sieving_2`
  handles it, and recorded. Its report names two such cases: carried class sums at another box than the
  references, and unseen particles without sigma2 records or even/odd halves. If a case needs a source change,
  stop.
- Stop if the base's two `solve2D` seeds differ by more in class populations than the routes can be told apart by.
- Stop before Phase 2 if no data set of a million particles is named.
- Code comments cite no plan, decision or note.

## 8. Phases

- **Phase 0, baseline** (the Mac: bgal, 5,513 particles, and streptavidin; trpv1 is on the Dell). Release build
  and the static gate. `solve2D` on every particle at seeds 1 and 2, with the time of each stage. Every command
  line of the chain checked against the UI's required keys.
  Exit: the table of times, the population and FRC reads of both seeds, the frozen tolerance.
- **Phase 1, the chain by hand.** Both arms of decision 4 on each set, the seed being half the particles. These
  sets show that the chain runs and what each stage costs; with about a hundred particles per class they cannot
  judge the expansion.
  Exit: every stage ran from its predecessor's project; the reads of section 6; every case of section 7 recorded.
- **Phase 2, at scale** (Hans's machine and data, from this note pushed with the script). Three routes: `solve2D`
  on all, the chain with the student, the chain with reference matching.
  Exit: the reads of section 6, the montages, Hans's verdict and his ruling on decision 10.
- **Phase 3, integration,** only on that ruling. Its file table is written with the ruling; `solve2D_policy.md`
  and `docs/algorithms/class_student.md` change in the same phase.

### File table

| File | What | Phases |
| --- | --- | --- |
| `AI_notes/notes/planned/solve2D_at_scale.md` | Progress entries | 0 to 2 |
| none in the tree | the script and its outputs stay in the run's scratch folder | 0 to 2 |

## Progress

(one entry per phase, written by the run)
