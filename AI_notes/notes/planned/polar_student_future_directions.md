# Polar students: directions beyond the supervised assignment

Status, 2026-12-25. Section 7.5 records the bgal experiments and the proposed nine-dataset evaluation.
Section 8, added 2026-12-24, turns to the student inside solve3D.
Sections 1, 3 and 4 were closed on 2026-12-25, and sections 5 and 6 were merged into section 5.
On the same day every proposal on transformers and on generalization across data sets was removed (Hans), with the
records of the routes set aside (in 7.7 and 8.2). The text as it stood before is `git show aba3dc8bb:AI_notes/notes/planned/polar_student_future_directions.md`.
The other open ideas remain exploratory. Base: `5c9de89d7` (first written 2026-11-12 on
`f2e907c24`). The supervised 2D student is `completed/class_student_2D.md`; the 3D student is
`docs/algorithms/pose_student.md`. Each open idea lists what it would give, what it needs, the pitfalls, and the
first measurement that would decide whether to pursue it. Settled ideas keep their section number, cut to a short
record, because completed and rejected notes cite them by number.

## What the students are for

(Hans, 2026-12-25.) The CNN students exist to cut the exhaustive search when a solution is extended to particles it
has not seen: new particles sorted into the classes of a 2D solution, or given poses against a 3D one. The network
does not give the answer. It gives each particle a short list of classes or directions, and an alignment over the
shift disk against that list alone gives the class or pose and the shift. Every idea below is judged by that use:
whether the list holds the search's answer, how short it is, and what the alignment over it costs.

That alignment is the route's main cost: 0.5 to 1.2 ms per particle for the class student and 3.2 to 5.0 ms for the
pose student, against 0.1 to 0.3 ms for the class student's prediction. It is the polar shift search of the classic
modes and runs on the host. The 2D and 3D searches score on the card under `mlx=yes`; the students' alignment does
not yet. Moving it there is expected to remove most of the cost. That is not built and not measured. For the pose
student the decided route is a mode of the search itself (section 5).

**The direction for the pose student (Hans, 2026-12-25).**

1. Make it as robust as possible when it is trained within one data set.
2. Accelerate it as far as MLX allows.
3. Follow the inference with a fast and accurate continuous refinement (section 5).
4. Use it as an acceleration tool. It removes the need for exhaustive polar matching, and it extends orientation
   assignment from a small, carefully sampled set, on which the network is trained or tuned, to all the particles.

Not the direction, and not to be proposed again in this note: transformers, and a student or an encoder that
generalizes across data sets. A student is trained on the data set it serves.

| Section | Idea | Where it stands |
|---|---|---|
| 1 | Rotation-invariant embeddings from the HHCNN | Not pursued 2026-12-25, nothing measured. Replaced by [2D analysis at scale](solve2D_at_scale.md). |
| 2 | A shift-robust front end | Settled 2026-11-18: no front end. Both students align after prediction; a learned centring network was rejected. |
| 3 | Generative models of the polar transform | Not pursued 2026-12-25, nothing measured. A related denoised-particle objective was removed from the code on 2026-10-01. |
| 4 | The angle cap in the polar machinery | Closed 2026-12-25 on a bgal measurement: larger rings gave nothing in `solve3D`, a smaller one lost little. A cap where the ring is oversampled is not measured. |
| 5 | After prediction: the shortlist as the neighbourhood, the view solve as the refinement | Both built: the shortlist is adopted by both students, the view solve of `refine3D_auto` runs on the card. Decided and not built: `prob_neigh_mode=hhcnn`, the shortlist as the neighbourhood of the view solve. One test open: which neighbourhood is sufficient after a student. |
| 6 | The candidate list as a neighbourhood | Merged into section 5 on 2026-12-25. |
| 7 | Common lines inside the network | Shared-volume templates improved bgal shortlists in three seeds. The [nine-dataset plan](#nine-dataset-evaluation-plan) tests repeatability and search cost, each set with a student trained on its own teacher. |
| 8 | Where learning pays; the student inside solve3D | Added 2026-12-24. Open, all within one data set: the rebuild test, the row-count curve and a warm start between stages. |

## 1. Rotation-invariant embeddings from the HHCNN — not pursued

**Not pursued (Hans, 2026-12-25); nothing was measured.** The idea was a per-particle vector unchanged by in-plane
rotation, taken from the network's angular harmonics (their powers or bispectrum triples) or from a trained
student's class scores, to cluster particles without alignment and to find views the classes lack. The reason it
is dropped: the clustering is already mapped onto the particles, and a set of features per particle for millions
of them has no consumer. The plan that replaces it looks for missing views on aligned particles, with
`cls_expansion` inside each class, and joins `solve2D`, the class student, class expansion and local 2D refinement:
[solve2D_at_scale.md](solve2D_at_scale.md).

Two facts for anyone who reopens it. The readout's invariants move with a shift, and the shift-invariant front ends
of section 2 learned almost nothing. The pose student's first head pooled rotation-invariant statistics and was
replaced because it lost the angular structure that tells views apart (`docs/algorithms/pose_student.md`).

## 2. A shift-robust front end — settled

**Settled 2026-11-18: no shift-robust front end.** The idea was a step before the student that would make it
tolerate the picking error, either a centring step or a learned equivariance to shifts. What was decided instead:
- **The class student** predicts on the raw picks, then aligns each particle over the shift disk against the class
  averages of its candidate list (adopted 2026-11-16, `completed/class_student_raw_picks.md`; section 5).
- **The pose student** takes the solve2D run's shifts as its centring and aligns over its cone after prediction
  (Hans's centring policy, 2026-11-18). Predicting on raw picks was measured and not adopted
  (`completed/pose_student_physical_raw_picks.md`, Phase 4).
- **The learned centre estimator**, the remaining candidate here, was rejected before launch on its measured
  ceiling (`rejected/center_student.md`, `rejected/center_student_ceiling.md`).
- **The shift-invariant front ends learned almost nothing:** a power-spectrum student, and the amplitude channel
  (rejected 2026-11-16).

The measurements behind it (2026-11-13): the real sets' picking error has a median of 8 to 10 Å and a 90th
percentile of 16 to 22 Å; classical centring brought 19% of trpv1's picks within 3 Å of the converged shift; the
full polar search reached 36% after three passes, against 69% between two converged solve2D runs.

**What this settles.** The shift is not cured before the network; it is searched after it, over the short list
alone. That is the intended use of the students ("What the students are for", above), not a workaround. The cost of
that search is what remains to cut: by refining fewer candidates
([student_align_pruning.md](student_align_pruning.md)) and by running it on the card.

## 3. Generative models of the polar transform — not pursued

**Not pursued (Hans, 2026-12-25); nothing was measured.** The idea was a network that predicts a particle's clean
polar Fourier transform at its read-out pose, for two uses. The reasons are arguments, not measurements:
- **Aligning a raw particle to its own generated clean copy** asks the network to see through the shift first.
  Section 2 settled that: the shift is searched after prediction, and the centre student's measured ceiling left
  nothing to gain from a better start.
- **Matching a denoised particle** adds no information where the noise model holds. Under the sigma2 whitening and
  the Euclidean objective, matching the raw particle is the matched filter, so a linear denoiser changes nothing. A
  nonlinear one adds only a prior, which here is the references: a clean copy rendered at the predicted pose is close
  to the reference itself, and aligning to it is reference bias.
- **It does not serve the students' use** ("What the students are for"): a decoder neither shortens the candidate
  list nor cheapens the alignment over it.

What exists in its place: `cls_expansion` gives each particle's pre-image from a CTF- and noise-weighted low-rank
model of its class, and the shared feature volume of section 7 generates the templates from one learned volume.

**Related history.** Alignment against denoised particles existed as `denoise_project` with the hybrid objective
`objfun_den`, removed from the code on 2026-10-01 (`rejected/denoise_project_flex3d_generative.md`; no measured
verdict is recorded there). ARCHER ([arXiv 2608.22029](https://arxiv.org/abs/2608.22029)) feeds a denoised copy of
each particle to its pose network; the measured gain was confined to fine precision (median error 5.07° against
5.22° on held-out simulated proteins, the fraction within 15° unchanged).

## 4. The angle cap in the polar machinery — measured, closed

**Closed 2026-12-25 on a measurement (Hans).** The worry was that the polar calculator's half ring is too small on
cropped stages. The calculator sizes it from the cropped mask radius alone (`magic_pftsz`, π times the radius), where
the student takes twice π k_max and lost accuracy at 1 π k_max. By that rule bgal's ring runs from about 76 angles
at stage 1 of `solve3D` (box 88, 1.7 π k_max) to about 138 at stage 8 (box 162, 0.54 π k_max, which is critical
sampling for an object of the mask's size).

Measured: whole bgal `solve3D` runs (5,513 particles, D2, `mlx=yes`, three parts of ten threads) on the M5 at
`f45f2bf2a`, with `pftsz` given on the command line and so held for every stage, three seeds per ring size. The
final FSC curve is read at the full box.

| Half ring (angles) | Wall time (s), mean | Mean FSC, 8 to 4 Å [range] | FSC 0.143 (Å), whole shell |
| --- | --- | --- | --- |
| 76 | 91 | 0.6948 [0.6939, 0.6955] | 4.08 |
| default (76 to 138) | 99 | 0.7003 [0.6980, 0.7019] | 4.08 |
| 216 | 109 | 0.7027 [0.6995, 0.7048] | 4.08 |
| 256 | 116 | 0.7007 [0.7004, 0.7011] | 4.08 |
| 384 | 126 | 0.7002 [0.6998, 0.7004] | 4.08 |

- **More angles give nothing.** The three larger rings lie inside or across the default's range and cost 10, 17 and
  27% more time.
- **Fewer angles lose a little.** At 76 angles the late stages have about half the default's ring, and all three
  runs fall below all three default runs, by 0.005 in mean FSC. The measurement can see a loss, and the default
  is on the right side of it.
- **Why the student's loss did not carry over.** The calculator's correlations are linear, and `solve3D` refines
  the in-plane angle continuously after the grid search (improved for 99.6% of particles in a last-stage iteration).
  The network applies a pointwise gate to each ring, which a critically sampled ring does not support.

Three seeds on one data set, one route: a lead. The resolution in whole shells does not separate any ring size,
the control included; only the curve's mean does. The runs, their launchers and the two collectors are on the M5 under
`~/agent_runs/pftsz_cap`.

**Not measured.** The other direction, a cap where the ring is oversampled: runs at the native box with a low-pass
limit far below Nyquist, and the students' alignment at the full box. In `solve3D` the crop follows the band, so
there is little to cap; the smaller ring was not faster there.

## 5. After prediction: the shortlist as the neighbourhood, the view solve as the refinement

Sections 5 and 6 were merged on 2026-12-25 (Hans): the candidate list and the continuous machinery are one route.

**The shortlist as a neighbourhood: adopted by both students (Hans, 2026-11-16).** Instead of trusting the
network's mode, each particle is aligned after prediction over the network's whole candidate set. The network
serves as a neighbourhood structure, not as an answer.

- **The class student** aligns over every class of its candidate list. On raw picks the list held the reference's
  class for about 90% of particles while the mode agreed for about a third, and aligning over the list beat
  aligning against the predicted class alone on all three sets (`completed/class_student_raw_picks.md`, Phases 0
  and 2). The list is also what `refine2D refine=prob_neigh` searches, on the card under `mlx=yes`
  ([plan](solve2D_on_card.md)).
- **The pose student** aligns over every direction of its shortlist with its mirror partner (at most 64 pairs,
  128 references). Aligning over the mode's mirror pair alone agreed with the reference far less often and was
  removed (`completed/pose_student_physical_raw_picks.md`, Phase 2; `docs/algorithms/pose_student.md`). The same
  route on raw picks, with no 2D shift, was measured and not adopted (section 2).

**The continuous machinery: built (Hans, 2026-12-25).** It is the continuous view solve on polar sections
(`cont_view=lm`) of `refine3D_auto`. Under `mlx=yes` the view solves run on the card with the rest of a
particle's pass ([3D status](solve3D_gpu_status.md), section 1).

**What `refine3D_auto` sets** (read in `exec_refine3D_auto` and the search's fill on `aba3dc8bb`):

- `refine=prob_neigh` is the default, and with it `cont_view=lm`; another value of `cont_view` is refused. Both
  neighbourhood modes therefore end in the view solve. The solve is not what separates them.
- `prob_neigh_mode=state` is the default. It ranks a bank of 1,000 directions by the image and draws the solve's
  seed among the best. It builds its starting references from the particles and downscales (`autoscale=yes`).
- `prob_neigh_mode=geom` is the other value. It scores nothing: the seed is drawn uniformly among the bank's
  directions inside the student's cone and its mirror, or within `athres_cont` (10 degrees) of the stored
  direction for a particle without a cone. It starts from the map the project or `vol1` names, which must have its
  even and odd halves on disk, and stays at the full box (`autoscale=no`).

**Built and read: `prob_neigh_mode=hhcnn` (decided by Hans, 2026-12-25; built and read on 2026-12-26 in the run
`students_card`, uncommitted; [plan](pose_shortlist_neighbourhood.md)).** A third mode of the same search: the
neighbourhood is the pose student's shortlist itself, and the view solve refines from it. What was built:

- *The shortlist is saved.* `predict_poses` publishes it beside the project (`pose_candidates`, the class
  student's `class_candidates` record with an image kind and the grid's size); `refine3D` and `refine3D_auto` read
  it, and `solve3D` refuses the mode.
- *One grid.* The student's grid and the search's bank are the same spiral of the point group, so a shortlisted
  direction has the same index in the bank; the bank's size comes from the record and nothing is mapped.
- *The seed is scored.* The shortlisted references and their mirror partners are scored by the image, on the host
  and on the card, and the view solve's seed is drawn among them, as `state` does over the bank.
- *The name.* `hhcnn` is also one of the three values of `student_arch`; the mode serves all three.

The scored seed and the name were the two points left open for Hans; the run took both as the plan proposed
(its decision 3 and the name as decided), and Hans has not ruled on them yet.

**The read (bgal, 1,756 unseen particles of a `volume` student, three seeds, `refine3D_auto` from the teacher's
map, 3 parts of 10 threads, `mlx=yes`).** The band is the shells from 4.29 to 3.75 A; the mode passes when its
mean corrected FSC there is 0.3126 or more (`state`'s 0.3193 less its three seeds' range).

| Neighbourhood | Before it | Wall (s) | Iterations, s each | Corrected FSC 0.5 / 0.143 (A) | Mean corrected FSC in the band (seeds; mean) | Direction within 6 / 12 deg of the reference | Within 12 deg, mirror-aware |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `geom` | prediction with its alignment (host) | 29 to 30 | 4, 5.5 | 4.60 to 6.53 / 3.89 to 4.03 | 0.182, 0.220, 0.218; 0.207 | 0.66 to 0.75 / 0.75 to 0.82 | 0.89 |
| `state` | prediction with its alignment (host) | 39 to 40 | 5, 5.0 | 4.29 / 3.75 | 0.323, 0.316, 0.319; 0.319 | 0.90 / 0.92 | 0.93 |
| `hhcnn` | prediction alone | 30 to 31 | 4, 5.7 to 5.9 | 4.35 / 3.75 | 0.297, 0.298, 0.308; 0.301 | 0.87 / 0.89 | 0.90 |
| `hhcnn` | prediction with its alignment (card) | 29 to 30 | 4, 5.4 to 5.6 | 4.29 / 3.63 to 3.75 | 0.316, 0.324, 0.324; 0.321 | 0.90 / 0.92 | 0.92 |

**Verdict.**

- *The mode does not replace the alignment inside `predict_poses`.* Started from the prediction alone it falls
  below the floor (0.301 against 0.3126), and its first pass costs 3.2 to 3.4 ms a particle where that alignment
  costs 2.7 ms on the host and 0.06 ms on the card: the rule asked for 30 % less. The alignment stays where it
  is; under `mlx` it is no longer the cost it was (on bgal 4.7 s on the host, 0.10 s on the card).
- *After that alignment the mode is a sufficient neighbourhood.* It passes the floor in every seed (0.321 against
  `state`'s 0.319) and ends ten seconds before `state` because it needs no registration pass over the bank; an
  iteration costs what `state`'s costs. `geom` is not sufficient: it leaves 7 to 14 % of the particles at the
  mirror of their direction.
- *As a tool* (a student learned on a sample, the rest predicted, one pass; `mlx=yes`, 24 threads, seed 1): on
  bgal one `hhcnn` pass with the view solve takes 5.9 s and a dense `prob` pass from the same start 5.8 s, with
  the corrected FSC at 0.143 at 4.35 and 4.41 A; on TRPV1 (23,504 predicted) 20.4 against 22.6 s, at 4.09 and
  4.04 A (and 5.76 against 4.51 A at 0.5). On these sets the dense table on the card costs the same as the
  shortlist: the mode buys no time over it.
- One set, one student architecture and three seeds: nothing here is general. The numbers and the logs are in the
  two plans' Progress ([the students on the card](students_on_card.md), Phase 5).

**Not the route.** The first version of this section proposed `refine3D_auto refine=cont`, the Cartesian solve
from stored poses. It has no form on the card: a mixed route was 32% slower on the M2
([note](continuous_pose_gpu.md)). A continuous in-plane solve after the class student is not built and not
planned.

## 6. The candidate list as a neighbourhood — merged into section 5

Merged on 2026-12-25. The record of the adoption by both students is the first block of section 5.

## 7. Common lines inside the network: a learned feature volume

Added 2026-12-15 from a discussion of representation learning. The supervised comparison has reached the bgal
pilot. The terms below are for readers coming from cryo-EM.

### Words used in this section

| Term | Meaning here |
|---|---|
| Features | The numbers a network computes from a particle before it decides anything (its representation). The polar Fourier transform is a fixed, hand-made representation; a network learns its own. Each kind of number computed per Fourier sample is a channel. |
| Encoder | The part of a network that computes the features. In the HHCNN, its three convolution blocks. |
| Training, loss | Adjusting the network's numbers (its weights) to make a score, the loss, smaller. The pose student's loss is the mismatch between its predicted posterior and the teacher's. |
| Gradient | How the loss changes when each weight changes. Training steps the weights downhill along it (the pose student uses the Adam rule). |
| Tuning | Continuing a trained student's training on further rows of the same data set, for example after its map has changed. |
| Warm start | Starting a network's training from weights learned earlier on the same data set instead of from random values. |

### 7.1 The question

Can the pose student give better shortlists if its templates share one 3D structure? Two clean, centred
projections of the same molecule sample the same Fourier values along the line where their planes intersect.
Locating that line from one noisy pair is difficult (7.7). A shared 3D volume lets many views constrain its values
at once. The first question is whether that constraint helps the supervised student on one data set, at a fixed
search budget.

### 7.2 How common lines enter reconstruction

Write the projection-matching objective of a data set as the sum, over particles i, of |y_i − S_i V|². Here y_i is
the particle's Fourier transform (CTF and whitening left out for clarity), V the volume's transform, and S_i the
operator that cuts the central section at particle i's pose.

For fixed poses, backproject the sections to form $b=\sum_i S_i^* y_i$, where the star denotes the adjoint.
The least-squares reconstruction solves $HV=b$ with $H=\sum_i S_i^* S_i$. Substituting that solution into
the loss gives $\sum_i \|y_i\|^2-\langle b,H^\dagger b\rangle$, where the dagger inverts the observed modes.
Expanding the last term pairs every backprojected section with every other one, including itself. SIMPLE's
reconstruction solves $(H+\Lambda)V=b$, with unit noise per shell and an optional shell prior $\Lambda$, so its
version of the last term has $(H+\Lambda)^{-1}$ in place of $H^\dagger$.

In the idealization where each sample lands on a voxel and $H$ is a diagonal count of observations, two
distinct, nonparallel sections contribute to their pair term at the voxels they share along their common line.
In SIMPLE, Kaiser–Bessel interpolation couples neighbouring voxels. The inverse normal operator can couple
samples beyond the intersection, and each particle's term with itself can change when the poses change.
Many projections still constrain the same Fourier values through one volume, without an explicit search over
particle pairs. [SIMPLE reconstruction and normal equations](../../../docs/algorithms/reconstruction.md#solve)

During ab initio reconstruction the poses are unknown and a particle can fit several orientations at low
signal. A probabilistic search can retain and weight several poses, and a coarse-to-fine search can defer
fine angular distinctions. In the first student experiment the teacher supplies those pose probabilities.

### 7.3 Where common lines are in today's HHCNN

The teacher scores particles against the training set's reconstructed map. Each of the student's 500
mirror-pair classes starts with the untrained network's response to a reprojection of that map. During training the
templates change independently, so nothing keeps two of them consistent along their common line.
[Current student and readout](../../../docs/algorithms/pose_student.md#model)

### 7.4 Putting them in: templates cut from one learned feature volume

Replace the free templates by polar sections of a learned 3D Fourier volume, with several Hermitian feature
channels per voxel. Cut each section in the frame of its mirror pair's representative, then apply the same
ring-band and angular-harmonic readout used for scoring. Two templates that sample the same 3D coordinate
share its value before that readout.

**Point group and starting values.** Keep the volume symmetric under the point group: put each gradient back at
every symmetry-related orientation, as the reconstruction inserts each particle (bgal and streptavidin are D2,
trpv1 C4). Start the volume where today's templates start: reconstruct it from the untrained encoder's responses
to reprojections of the teacher map, computed with a unit CTF.
[Reconstruction forward model](../../../docs/algorithms/reconstruction.md#forward-model)

**What the geometry guarantees.** On clean, centred projections with identical sampling and scaling, a radial
encoder receives identical values along a common line. Mixing radii or channels along that line, pooling radial
neighbours, and applying a pointwise modulus gate all preserve this equality. The HHCNN's angular convolution
also reads the adjacent lines, which generally lie in different planes for the two views. Giving up that angular
context may cost accuracy. Real weights and a modulus gate preserve conjugation on the half ring, so grid
rotations and reflections permute the encoded lines in the same way as the input.

**What the particle supplies.** Today's input uses a scale computed from the power in the whole image band.
Even two clean views can give a common line different amplitudes under this normalization. The input builder
also retains the ring mean of the squared CTF, which loses the angular profile of an astigmatic CTF. For both
radial models in 7.5, take the centred complex line from the calculator, apply a common fixed radial scale and
pass the calculator's CTF profile at the same radii and angle beside it. This gives the encoder a chance to
estimate clean features. Different CTF zeros and independent noise limit the agreement attainable on particles.
Keep the scaled line itself as one output channel, passed through unchanged, so the classical comparison stays
inside both radial models; the other channels are the learned ones.
[Current input construction](../../../src/main/learn/simple_polar_feats.f90)

**Two checks before training.** First, take two oblique, noiseless projections of a known volume, with unit CTF
and known centres. Locate their intersection from the poses and measure the mismatch on the raw and encoded
common line, allowing for polar sampling and interpolation; any encoder weights will do, since the equality does
not depend on training. Then vary defocus at fixed noise and noise at fixed CTF to measure how agreement degrades.
Second, check the gradient used to learn the volume. For the actual polar projector $P$, a test volume $U$ and
section residuals $g$, verify $\operatorname{Re}\langle PU,g\rangle=\operatorname{Re}\langle U,P^*g\rangle$ on
oblique sections. The backprojection used for training must match the interpolation weights, padding scale and
Hermitian half-ring convention of `fproject_polar_batch_opt`.
[Polar projector](../../../src/main/pftc/simple_projector_pft_batch.f90)

### 7.5 The supervised comparison within one data set

Train three students on the same frozen teacher rows, with the same
mirror-pair targets, particle splits, shift augmentation, channel width, training budget and paired seeds. Predict
on unseen particles at their solve2D shifts and use the same raw polar alignment over each shortlist.

| Student | Particle encoder | Direction templates |
|---|---|---|
| Current pose student | HHCNN with angular and radial convolutions | Independent |
| Radial control | Line-by-line encoder with the input of 7.4 | Independent |
| Proposed pose student | Same line-by-line encoder | Sections of one learned feature volume |

Start the two radial students with the same encoder weights and template values. The independent templates
are initialized by copying the shared volume's starting sections through the same readout. Their subsequent
difference measures the effect of sharing. Comparing the proposed student with today's measures the practical
effect of changing the whole model.

The student supplies a shortlist, so compare the models at the same number of searched directions. In the
previous validation, 44% of bgal cones, 90% of trpv1 cones and all streptavidin cones reached the cap of 64
mirror pairs. For each chosen shortlist length up to that cap, take exactly that many highest-ranked pairs per
particle and align both members over the same rotations and shift disk. Record the fraction of unseen particles
whose list contains the nearest grid pair to the true direction on simulations, or the dense reference's pair on
real data, with the direction folded into the point group's asymmetric unit.
[Measured cone sizes and costs](../completed/pose_student_physical_raw_picks_report.md)

Use the paired differences to judge whether sharing raises inclusion at a fixed number of searched pairs, or
reaches the same inclusion with fewer pairs: against the radial control to test sharing, and against today's
student to justify changing the model. The unseen maps should hold within a tolerance chosen before the unseen
particles are evaluated. Reconstruct them after identical alignment and compare them with the truth map on
simulations or the frozen teacher map on real data. On the simulated truth sets FSC 0.143 crosses at Nyquist in
every aligned run (6.00 Å at 3 Å per pixel), so read there the mean FSC over shells finer than 20 Å and the
orientation error against the truth. Retain the calibrated-cone recovery, seeded fraction and timings from
`validate_pose_student` to see how the fixed-budget result carries over to the usual prediction route.
[Validation protocol](../../../docs/algorithms/pose_student.md#validation-and-benchmarks)

**Running the supervised comparison.** Validation defaults to the shared-volume student. Select
`student_arch=hhcnn`, `radial` or `volume` explicitly on either `validate_pose_student` or
`learn_pose_student` to run a particular arm. Give all three runs the same positive `student_width` and
`SIMPLE_SEED`. Use separate execution directories. The first run writes the physical teacher rows beside
its model. On subsequent runs, `infile=/path/to/first/learn/pose_student.txt` reuses those loss vectors and
temperatures. Give validation the same `dir_refine`, including its `pose_reference.txt`, for the same map
and unseen reference. If the particle poses are already known, give `projfile_ref` the project with those
`ptcl3D` angles and shifts. The first run reconstructs the training particles at the supplied poses and
scores the unseen particles against theirs. Reuse that run's `teacher/` with `dir_refine` and its
`learn/pose_student.txt` with `infile` to compare students on the same map and training rows.
Keep the frozen teacher's `sigma2_state.bin` beside the model header when replaying validation.
Set `student_k` on validation or `predict_poses` to search a fixed number of pairs.
The prediction table records `ncone` and `in_cone` for the searched list. Its `k99`, confidence, radius
and route describe the calibrated cone. A zero `student_k` searches that cone.

For D2 and other nontrivial point groups, compare shortlist inclusion across runs that both assigned the
reference direction over the point group. An earlier lookup confined to the stored orientation can give a
different reference pair for a symmetry-equivalent pose.

Both radial students use the calculator's native angles. Channel one multiplies each complex observation
by its signed CTF before averaging over the same eight rings as the pooling layers. Reprojections use
a unit CTF. The seven learned channels take the observation and CTF as separate inputs and share
those output coordinates. Each section samples the centre of each pooled group on the twice-padded Fourier
lattice. The volume checkpoint stores the Hermitian coefficients and derives the direction templates on load.
The paired inclusion and unseen-map measurements above remain the criteria for adopting the volume student.

**Workflow check on the blob phantom.** The split-half blob fixture used 1,000 training particles (100 held out for
early stopping) and 1,000 unseen particles. All three runs read the same saved teacher rows, used seed
20260923, first-block width 4 and a budget of 30 epochs with the same early-stopping rule. The test searched
16 of 500 mirror pairs for every unseen particle and reconstructed the aligned particles without another search.

| Student | Unseen truth pair in top 16 | Mean aligned direction error | Mean map FSC against truth, shells finer than 20 Å |
|---|---:|---:|---:|
| HHCNN | 136/1,000 | 50.60° | 0.1975 |
| Radial control | 134/1,000 | 50.60° | 0.1956 |
| Shared volume | 143/1,000 | 49.80° | 0.2030 |

On the same particles, the shared volume gained 31 truth pairs missed by the radial control and lost 22
that the control included. All three maps crossed FSC 0.143 at 8.53 Å.

The dense physical posterior explains the large direction errors in this fixture. On the same 1,000 unseen
particles, a search over all 1,000 directions against the generating map at 8 Å gave a mean viewing-direction
error of 49.20° against the simulator and recovered 36 directions within 6°. The volume student's 16-pair
alignment also recovered 36 within 6° of the simulator, and **929 within 6° of the dense posterior's best
direction**. With its usual calibrated shortlist it recovered 37 and 927, respectively. The blob's smooth
views gave poor absolute pose recovery even in the original dense-search control.
[Original fixture measurements](../completed/learned_pose_state_assignment.md)

On real particles `validate_pose_student` measures agreement with that dense reference and compares the
unseen reconstructions with the frozen teacher map. The established molecular simulations also measure
agreement with generating poses. Those simulations and the frozen real-data teachers remain the tests
for judging the new architectures across seeds.
[Established validation results](../completed/pose_student_physical_raw_picks_report.md)

**Known-pose comparison on beta-galactosidase.** The `pft_io/10_solve3D` project supplied the reference
poses for 5,513 particles with D2 symmetry. We reconstructed the teacher from 2,756 of those particles
at their stored poses, used 275 of them for early stopping, and evaluated the other 2,757 particles at their
2D shifts. All three students used the same teacher rows, seed 20260923, first-block width 16, nominal
15 Å band and 180 Å mask. Each particle received exactly 16 of 500 mirror pairs. Both radial students
used the signed-CTF pass-through described above.

| Student | Stored reference pair in top 16 | Aligned direction within 6° | Mean direction error | Median direction error |
|---|---:|---:|---:|---:|
| HHCNN | 2,327 (84.4%) | 2,495 (90.5%) | 4.34° | 2.40° |
| Radial control | 2,341 (84.9%) | 2,480 (90.0%) | 4.35° | 2.42° |
| Shared volume | 2,463 (89.3%) | 2,520 (91.4%) | 3.94° | 2.36° |

Volume included 158 reference pairs missed by the radial control and lost 36, a net gain of 122.
All three aligned maps crossed FSC 0.143 at 4.03 Å against the training map. Reconstructing the
same unseen particles at their stored poses gave 3.63 Å. On this split, CTF weighting changed top-16
inclusion by −2 particles for radial and +7 for volume. These angular errors measure agreement with
the full-data solve3D solution.

The volume scatter assigns each absolute Fourier z plane and its Friedel partners to one worker.
Within a plane the contributions arrive in serial order. Each reprojection writes its own direction
template. On eight CPU threads, parallelizing these operations reduced the time for 340 reduction
and Adam steps from 114.42 s to 34.31 s (3.33×), and total volume training from 147.19 s to 68.26 s
(2.16×). Full validation took 164.32 s, down from 241.88 s (1.47×). Training on one, eight and
eleven threads, including a second eleven-thread run, reproduced every byte of the previous volume
checkpoint. All three eight-thread students also reproduced their previous per-particle predictions.

**Two more training seeds on bgal.** Each new run used the original teacher rows, 275 early-stopping particles,
2,757 unseen particles and 16-pair shortlist budget. The table counts unseen particles whose shortlist included
the stored reference pair. The last two columns give the paired net gain in particles.

| Training seed | HHCNN | Radial | Shared volume | Volume vs radial | Volume vs HHCNN |
|---|---:|---:|---:|---:|---:|
| 20260923 | 2,327 | 2,341 | 2,463 | +122 | +136 |
| 20260924 | 2,344 | 2,328 | 2,491 | +163 | +147 |
| 20260925 | 2,373 | 2,434 | 2,509 | +75 | +136 |

Volume led on all three seeds on this split. Its mean top-16 advantage was 4.35 percentage points over radial
and 5.07 over HHCNN. After alignment it also led within 6° on every seed, by 1.46 and 1.00 points on average,
respectively. The volume maps crossed FSC 0.143 against the teacher at 4.03 Å on every seed. Radial reached
4.03–4.08 Å and HHCNN reached 4.03–4.18 Å.

**Replaying bgal at 13 mirror pairs.** The saved reference ranks identified 13 as the shortest volume
list that matched or exceeded both 16-pair controls on reference-pair inclusion for every seed.
Replaying the three volume checkpoints at 13 pairs aligned 2,513, 2,525 and 2,528 of the same
2,757 unseen particles within 6° of their stored directions. These counts were 7, 2 and 6 below
volume at 16, and above both 16-pair controls on every seed. The aligned maps reached 4.03 Å at
FSC 0.143 against the frozen teacher in all six volume runs. Mean prediction-plus-alignment time
on eight CPU threads fell from 22.59 s to 19.50 s (13.7%). These times cover the particle loops.
The full prediction command averaged 26.39 s at 16 pairs and 23.41 s at 13, including setup and I/O.

#### Nine-dataset evaluation plan

The panel is **PorF, SLC, streptavidin, trpv1, PfCRT, ribosome, Tat, RAG and embb**. Bgal is the
development dataset that selected 13 pairs. Report it separately. The first experiment asks whether the
architecture and that search budget work on other molecules when trained on each molecule's own teacher.
No weights pass from one data set to another.

**1. Assemble the panel on one machine.** All nine entries are awaiting staging. Fill one row per
dataset in the [staging manifest](../data/pose_student_panel_manifest.tsv). Source and destination
locations, particle counts, geometry and state choices are deliberately open. On the source machine:

- Identify the input project carrying the particle selection and solve2D shifts, and the converged
  solve3D/refine3D project carrying reference angles and shifts. One project may supply both. Record
  the source run, acquisition, selected state, half-set convention, point group and mask diameter.
  For a multistate project, choose a named state with consistent poses or an established consensus
  before viewing student results. Keep other states as separately labelled follow-ups.
- Copy the project(s), all referenced particle stacks and the optics/CTF and per-particle metadata
  needed to read them. Keep the stable micrograph or acquisition IDs for splitting. Include any
  external mask or noise file used by the reference project and retain its final map and half-maps for
  provenance when available. List paths, sizes and checksums for the transfer and reserve working
  space for the teacher map, rows, checkpoints
  and unseen reconstructions. A final map alone cannot supply particle poses or centring.
- On the destination, keep an immutable copy of the inputs. Use `update_project` to remap the
  working projects to the staged stack paths. Verify stack checksums, image counts, box and sampling. Match each active
  row in both projects by stack identity and image index. Check finite reference poses, actual 2D shifts,
  CTFs, half-sets and state counts. Set the manifest status to `ready` only after those checks. If
  reliable poses are unavailable, record that fact and propose one frozen dense reference on the
  training map. Report that dataset's dense-reference agreement separately from stored-pose agreement.
  [Relocating SIMPLE projects](../../../docs/guides/relocating_project_data.md)

Stage the saved-checkpoint replay driver and its build recipe with the SIMPLE revision. On the first
ready dataset, replay one completed 16-pair validation at 16 and compare its per-particle predictions,
directions and map FSC before dispatching the other jobs. That validation counts in the panel.

**2. Freeze the comparison before fitting.** Use one build and a fixed CPU configuration across all
nine. Take one deterministic, disjoint teacher and unseen split per dataset. Target the bgal scale
of 2,756 teacher and 2,757 unseen particles. On smaller sets use approximately half for each. Select
across acquisition groups and views with the same rule for every arm. Keep duplicate extractions
and symmetry-expanded copies of a particle together. Split by micrograph where IDs permit, preserve
the existing even/odd labels, and record realized counts. If only particle IDs survive, record the
weaker split. Prepare the selected projects and ID lists explicitly for a grouped split.

Reconstruct each target's teacher from its teacher particles at the supplied poses. Reserve the
learner's approximately 10% early-stopping rows within that pool and save their IDs. Keep the unseen
particles out of gradient updates, calibration and epoch selection. Freeze the teacher directory,
physical rows, noise spectra, grid, starting 2D shifts and reference poses. Store hashes and the
identity of each particle alongside the run commands. Full-data solve3D poses are an agreement
reference; an unseen map reconstructed at those same stored poses gives a dataset-specific benchmark.

**3. Test the architecture and the 13-pair budget on all nine.** Keep the bgal settings of width 16,
nominal 15 Å band, 500 mirror pairs, the standard shift augmentation and early-stopping rule, eight
CPU threads, and seeds 20260923, 20260924 and 20260925. Use each target's verified symmetry, sampling
and mask. Record the actual band and grid. Reuse `dir_refine` and `infile` for the same teacher and
rows in every fit. Make one run per architecture and seed, then replay each saved volume checkpoint
at 13 pairs on the original unseen particles and their 2D shifts.

| Comparison | What changes | What it measures |
|---|---|---|
| Volume 16 vs radial 16 | Shared 3D coefficients vs independent direction templates, with the same radial encoder design | Contribution of template sharing at equal search cost in pairs |
| Volume 16 vs HHCNN 16 | Both encoder and template representation | Practical gain over the original student at the same shortlist length |
| Volume 13 vs volume 16 | Shortlist length only, same checkpoint | Pose and map quality traded for measured time |
| Volume 13 vs radial 16 and HHCNN 16 | Architecture and deployed search budget | Whether the cheaper volume search still matches the controls |

This is **81 fits and 27 shorter-list replays**, yielding 108 aligned evaluations. The three seeds
vary training on a fixed split. For the inclusion curves at 4, 8, 13, 16, 32 and 64 pairs, read the
stored reference ranks from all 81 prediction tables. Check ties at the cutoff against the chosen
pair order. Pose error, FSC and timing at a new shortlist length require actual alignment and
reconstruction. Keep the other lengths exploratory and 13 fixed for the panel.

**4. Score each target before summarizing the panel.** Report the denominator, reference-pair
inclusion, paired gains and losses, and the fraction of committed viewing directions within 6° of
the reference after symmetry correction. Report the median and 90th-percentile direction error.
For each aligned unseen map record the masked FSC curve and 0.143 crossing against the frozen
teacher, the unseen half-map crossing, and the reference-pose reconstruction's crossing. Keep the
mask, box and shell grid fixed within a target. Mark Nyquist-limited or absent crossings explicitly.
Report prediction plus alignment in ms/particle and seconds, full prediction-command wall time, and
one-time training cost separately. Interleave timed runs on the same idle hardware. Repeat paired
timings if their spread changes a speed conclusion.

Pair by particle and seed within each dataset. Average the three seed differences within a dataset
and give each of the nine datasets equal weight in the panel mean. Show all nine rows, seed ranges,
win/tie/loss counts and the largest regression. Estimate uncertainty in pose differences by resampling
matched micrographs with the same draws across models and seeds. Where grouping is unavailable, label
particle-level intervals accordingly. Report the spread across datasets separately.

Settle these proposed decision criteria before opening unseen results.

- **Sharing.** Compare volume 16 with radial 16 on top-16 inclusion. Report how many datasets improve
  and whether the equal-dataset mean is positive. Show the corresponding HHCNN comparison. Use each
  target's pose and map results to identify gains confined to ranking.
- **Shorter search.** A proposed practical margin against volume 16 is at most **0.5 percentage
  points** lost within 6° and at most **one Fourier shell** coarser at the map FSC 0.143 crossing.
  Use the lower end of a paired 95% interval for the volume 13 minus volume 16 pose difference.
  An interval spanning the margin makes the result inconclusive. Compare FSC crossings in shell
  units within each dataset. If both curves remain above 0.143 through Nyquist, record a tie at
  the measurable limit. An uninterpretable crossing leaves that target inconclusive. Target **at least 10% less**
  prediction-plus-alignment time on the equal-weight mean of per-dataset percentage savings. Publish
  the 13-pair comparisons against both controls as well. A panel-wide change of budget requires
  every target to meet the quality margins. A mixed result supports a dataset-specific decision.

**Likelihood feedback on particles without teacher rows.** The alignment after prediction already computes the
physical likelihood of every shortlisted direction, over every in-plane rotation and the shift disk: a teacher
row restricted to the shortlist, at no extra cost.
- A student could keep training on such restricted rows for particles outside the teacher's sample, in the
  stream or as solve3D updates new particles, leaving the directions off the list out of the loss.
- The risk is confirmation: a direction the student never lists is never corrected, so a fraction of the
  particles must keep receiving full dense rows.
- It does not widen a broad teacher, which is the same likelihood; it only adds rows. It would follow the
  supervised comparison.

### 7.6 What stays outside

- **The shift.** The supervised student relies on solve2D centring and the raw search over shifts after prediction
  (section 2). A translation gives different phases to different radii. Once a filter has mixed those radii, a
  single phase ramp on its output generally cannot reproduce a shift of its input.

### 7.7 Alternatives set aside

- **Pairs of particles.** For a 300 Å particle at a 15 Å band a line holds about 20 independent samples. At a
  per-sample signal-to-noise ratio near 0.05 the expected correlation of a true common-line pair is about 0.05,
  against noise of about 0.2, before the search over about 10⁴ candidate line pairs. Each pair is near chance; only
  a global fit gathers enough evidence.

**First measurement.** The comparison of 7.5. Shortlist inclusion at fixed lengths against the radial control tests
sharing a volume. Against today's HHCNN, with the unseen maps, it decides whether the proposed student earns a
trial in its place.

## 8. Where learning pays: the 2026-12-24 review, and the student inside solve3D

Added 2026-12-24 from a discussion between Hans and Claude. It reports no new measurement: every figure is quoted
from the note linked beside it, and the code was read at `9fcb51d3d`. The student's next use is inside the
stages of solve3D and on large sets (8.4); 8.3 asks what the encoder carries from one stage to the next.

### 8.1 Two problems, kept apart

- **Matching against a map.** Given a map, each particle is scored on its own. The physical likelihood is the best
  score, and the search computes it without training, so a network can only approach it at lower cost. The pose
  student does this, and its line encoder suits it.
- **Registering a set with no map.** A single image has no orientation: the answer is defined only up to a global
  rotation and the hand, so it is a property of the set. One pair of particles is near chance on its common line
  (7.7). The images exchange information through a shared volume, which is SIMPLE's probabilistic search with
  reconstruction. It solves this from random starts in a few minutes, with no training (Hans), and the students do
  not enter it.

**A learned prior on the volume.** Blush regularization (Kimanius et al., Nat. Methods 21, 1216–1221, 2024) trains a
denoiser on half-map pairs across EMDB entries and uses it in place of the smoothness prior. Hans: it has been run
within SIMPLE and gave nothing beyond what the NU machinery already gives. No figures are recorded here.

### 8.2 Learned registration of particle sets: removed

Removed on 2026-12-25 (Hans).

### 8.3 What the encoder carries from one stage to the next

Within one data set the map changes at every stage of solve3D. Whether a student must be retrained from nothing at
each stage depends on where its learning sits.

- **The encoder carries no geometry.** For `radial` and `volume` its weights are the three radial kernels, the gate
  biases and the channel map: 7,776 + 112 + 448 = 8,336 numbers at width 16, with no dependence on the ring count,
  the angles, the grid or the point group ([network](../../../src/main/learn/simple_hhcnn.f90), `new`).
- **Today nothing forces the learning into the encoder.** `init_radial_templates` builds the volume as the encoder
  applied to the reprojections, but `update_volume` then steps the voxels as free Adam parameters. After training
  the volume is no longer the encoder of the map, and what was learned may sit in it.

**The rebuild test.** Take a trained volume checkpoint, discard its voxels, rebuild the volume from the trained
encoder with `init_templates`, keep the trained logit scale, and replay top-16 inclusion on the unseen particles.
Read it against two numbers on the same particles: the untrained encoder with its initial volume, and the trained
checkpoint (89.3% on bgal at seed 20260923, 7.5). Near the trained value, the encoder carries the learning, and a
new stage needs little more than the rebuild from its map. Near the untrained value, the learning sits in the
volume; this is inconclusive for the encoder, which was never asked to be consistent with a rebuilt volume.

**Tied templates.** If the rebuild test is low, train with the volume rebuilt from the encoder every epoch in place
of `update_volume`, the templates taken as constants in the gradient. This needs no new backward code. Carrying
an encoder to a stage with another band needs a reader that takes the encoder alone: `read_weights` refuses any
difference in geometry or seed.

### 8.4 Fast within-data-set training, and the stages of solve3D

Raised by Hans: make the per-data-set training very fast, to accelerate the refinement of large sets and to bring
the student into the stages of solve3D.

**Where the time goes.** Training is no longer the slow part.

| Cost | Figure | Source |
|---|---|---|
| Training, HHCNN, 1,500 bgal rows, 24 threads | 34.7 s (200 rows: 8.5 s; 24,000 rows: 369.3 s, of which 56 s table fill) | [speed report](../completed/pose_student_training_speed_report.md) |
| Teacher (a fresh solve3D) against training, bgal end to end | 288 to 655 s against 36 to 51 s | same report |
| Training, volume student, bgal, eight threads | 68.26 s | 7.5 |
| Prediction plus alignment, 2,757 particles, eight threads | 22.59 s at 16 pairs, 19.50 s at 13: 8.2 and 7.1 ms per particle | 7.5 |

At 8.2 ms per particle a million particles take about 2.3 hours on eight threads, so on large sets the alignment
over the shortlist dominates, and inside a workflow the teacher does.

**What would bring it into solve3D.**

1. *Teacher rows at no extra cost.* Each iteration's outer sample is searched probabilistically, and its table fill
   holds the rows ([fractional update policy](../../policies/importance_sampling_fractional_update_policy.md)). The
   student trains on them and proposes for the particles outside the sample. This joins the likelihood feedback of
   7.5. To check: that the rows the table keeps are the dense rows the student's targets need.
2. *A warm start between stages.* The map changes at every stage. Carry the encoder over (8.3: it does not depend on
   the band or the grid), rebuild the templates from the new map with the existing initialisation, and train for an
   epoch or two. If the rebuild test of 8.3 is high, the cost per stage approaches the rebuild alone.
3. *Fewer rows.* The curve of shortlist inclusion against the number of rows gives the smallest sample that serves
   a stage.

**Where it pays.** On large sets, particles the search has not seen receive a seed without a dense pass. In late
stages the posteriors are sharp. In early stages they are broad: in the earlier validation 44% of bgal cones, 90% of
trpv1 cones and all streptavidin cones reached the cap of 64 pairs (7.5), and a shortlist then saves little.

**GPU order.** Port the alignment over the shortlist and the dense table fill first: both are polar matching and
both scale with the number of particles. The network is worth porting from about 10,000 rows, where its training
takes minutes.

### 8.5 First measurements, in order (proposed)

1. The rebuild test of 8.3 on the three bgal volume checkpoints of 7.5. No training.
2. Shortlist inclusion against the number of training rows on bgal, at fixed seed and width.
3. A warm start across two consecutive solve3D stages: encoder carried over, templates rebuilt, one or two epochs,
   against a student trained from scratch on the second stage's rows.
4. The time per particle of the alignment over the shortlist on the GPU against eight CPU threads.
