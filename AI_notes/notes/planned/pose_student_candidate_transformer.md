# Which viewing directions merit a shift search? Cheaper rules first, a candidate transformer last

Planned 2026-12-21 against SIMPLE `263ecdec8`, rewritten the same day after a critical review (section 9). No
implementation or new particle measurement yet. Supersedes no plan. Depends on: the shared-volume pose student (validated:
bgal only), [alignment pruning](student_align_pruning.md) (never run) and the [two-band plan](pose_student_spectral_band_reduced.md)
(not on master).

## 1. Why

On one beta-galactosidase (bgal) split, the shared Fourier feature volume put the stored reference pair in the top 16
mirror pairs 4.35 percentage points more often than independent radial templates. After alignment the gain was 1.46
points within 6°. Searching 13 pairs instead of 16 cut prediction plus alignment from 22.59 to 19.50 s on 2,757
particles, with the same 4.03 Å crossing against the teacher on all three seeds
([measurements](polar_student_future_directions.md#75-three-steps-tune-within-a-data-set-pretrain-then-solve)).

Question: of the best 32 mirror pairs the student proposes, which **eight** should the physical alignment search so
that the committed pose and the map match what 16 give today, and does a learned rule that lets each candidate
look at its competitors (a transformer: attention) beat simple rules that use the same evidence?

Words used: a *pair* is a viewing direction and its mirror partner; the *pool* is the 32 best pairs by student mass;
the *screen* is each reference's best correlation at the stored shift, one scan with no shift search; the *winner* of
a particle is the pair whose refined alignment score is highest.

## 2. Contract

- Keep the [volume student](../../../docs/algorithms/pose_student.md) and freeze its weights. Its posterior stays the
  proposal. The pool is M = 32 pairs at a single state and the stored solve2D shift. Encode the pool once, select K
  distinct pairs and pass both members of each to the existing physical alignment. Only that alignment commits a direction,
  in-plane angle and shift. No reference pose is visible while ranking.
- New scores are conditional on the pool. Never write them into `pconf`, add them to the physical objective or read
  them as mass on the sphere. `mode`, `pmax`, `k99`, confidence, radius and route keep the original prediction.
- Isolated development build of the `vol1` route with `student_arch=volume` and fixed positive `student_k`. With the
  experiment off: no extra scoring, allocation, lookup or output, old checkpoints and tables unchanged, no-map route
  and class student untouched. Reject unsupported combinations explicitly. No new command-line key.
- A simpler winner is a useful result. If nothing beats the current top-K by mass at lower cost, keep the current
  path and record the negative result here.

## 3. What the review changed

1. Exactly one pair wins under the tie rule. The probability of retaining that winner is additive over the list.
   Several pairs may give equally useful alignments. For that question, selecting another pair that succeeds on
   the same particles as one already selected buys nothing. Measure the chance of **at least one** acceptable
   alignment and train on the additional success each choice can buy.
2. Run cheap rules first. A better blend of mass and score can explain an improvement without any evidence
   that reducing redundancy helps. Require a direct test of coverage before building the network.
3. The Mac bgal timings suggest a tight budget. A line through the two measurements in section 1 gives
   1.03 s per pair and 6.11 s fixed, hence about 14.35 s for V8. Screening 32 pairs instead of eight adds
   **48 reference scans** (64 instead of 16) before any ranking cost. On those timings the 30% thresholds
   would be 13.65 s against V13 and 15.81 s against V16. This two-point extrapolation motivates the timing
   split. Only measured Dell runs against the fastest qualifying alternative decide deployment.
4. Keep the Phase 1 identity checks, zero-initialised residual and reference-scramble test. Separate
   particle-level development from the evaluation of reconstructed maps.

## 4. Decisions (proposed 2026-12-21; thresholds are design choices, freeze before panel evaluation)

### 1. Selection seam (kept from the first version)

- In `predict_poses_exec` ([strategy](../../../src/main/strategies/parallelization/simple_strategy_pose_student.f90)),
  ask `cone_of` ([learn](../../../src/main/learn/simple_pose_student.f90)) for M = 32 once. Keep ordered pair
  representatives and masses (original order at ties). Preserve `pose_of` before the diagnostic shift check reuses the
  thread's readout. Carry pool records by batch slot; no pointer to thread scratch.
- Split [`align`](../../../src/main/strategies/parallelization/simple_pose_student_align.f90) at the call to `smap%srch`.
  For arms using the screen, expand M with its duplicate check. Call `gen_objfun_vals` once per reference
  (64), keeping best rotation, score and the scan summaries in decision 4. Mass-only selectors may select
  before scanning. Restore proposal order, compact `refs`, `irots0`, `corrs0` together and call `srch`
  with `nbest` equal to the compact length and matching `best0`. Keep `get_result`, its stored-shift fallback and the
  strict best-score comparison. Lowering `nbest` on the full pool is a different experiment
  (`shiftmap_srch%srch` picks its own pool of at least 2 × `nbest` and the caller can still take a stored-shift winner).
- List diagnostics (inclusion, distance, `ncone`) are computed on the final K pairs. An audit table keeps M, pool
  inclusion, original and new ranks, selected IDs, screen and refinement counts. With `vol1` every selected particle is
  aligned even when the route says dense.

### 2. Measure regret in log-likelihood units

Log each reference's score, rotation, shift and validity **after** the stored-shift fallback in
[`align`](../../../src/main/strategies/parallelization/simple_pose_student_align.f90#L88). Keep the original
validity flag to distinguish fallback. Use the better final score of the two members for each pair.
For one particle let $P$ denote its pool, $c_i$ the score of pair $i$ and $T$ the full-band `temp_i` from
[`shiftmap_srch%prep`](../../../src/main/strategies/search/simple_shiftmap_srch.f90#L109). Add a read-only
accessor in the development build. The [prediction commander](../../../src/main/commanders/simple/simple_commanders_pose_student.f90#L70)
sets the Euclidean objective and `prob_beta=1`. As in [the existing pool weights](../../../src/main/pftc/simple_eul_prob_tab_utils.f90#L2680),
$T$ **multiplies** a distance difference. Use `eulprob_dist_switch`, including its small-score guard.

$$
d_i=-\log c_i,\qquad d_*=\min_{i\in P}d_i,\qquad
r_i=T(d_i-d_*),\qquad R(L)=\min_{i\in L}r_i .
$$

Use double precision for differences and products. A guarded invalid distance cannot qualify. Stop and
diagnose a pool with no valid score, a nonfinite input or a nonpositive $T$. Never subtract raw correlations
or divide by $T$. At $\delta=1$, success $R(L)\leq\delta$ retains at least $e^{-1}$ of the best relative
weight in this scoring convention. Report 0.5 and 2 as sensitivity checks. The primary threshold is inclusive.

Define $G=\{i:r_i\leq\delta\}$ using the logged V32 scores. This gives the training labels and an offline
estimate for any subset. Judge each list by $R_{\mathrm{live}}(L)=T(d_{\mathrm{best,live}}(L)-d_*)$
from its **own alignment**, retaining the same V32 reference and $T$. Log any negative regret and investigate
differences from replay. Count near ties, exact V32 winner retention and pool misses separately. Include
hard particles and never insert a missing reference. These labels need no stored reference pose.

**What the label does and does not reward.** Success needs **one** pair of G, so the objective rewards
covering several hypotheses only where the observable inputs cannot tell which of them will qualify. If two
distant peaks both lie within $\delta$ of the best, one suffices and the label gives no credit for both. If the
screen resolves which peak qualifies, the best list is the screen's top K. Coverage is therefore a hedge against
predictive uncertainty, not a reward for spanning every physical peak. Three consequences are measured before any
network (Phase 1):

1. **Regime.** For $\delta\in\{0.25,0.5,1,2\}$ report the distribution of $|G|$, the number of components of G
   (pairs joined at 6°, sensitivity at 3° and 12°) and the fraction of particles with at least two components
   **and** a V8 miss. With $|G|=1$ nearly always the label is the exact winner and coverage cannot matter. With
   $G$ large V8 already succeeds. Coverage can matter only between the two.
2. **Label noise.** Which near-tied neighbours fall inside $\delta$ is partly decided by shift-refinement noise.
   Repeat the 32-pair alignment once with a perturbed starting shift (a different `maxits_sh` and a one-pixel
   offset, recorded) and report how often membership of G flips for each pair, by distance from the boundary. This
   test–retest agreement caps what any ranker can learn. Report any success rate beside it.
3. **Read versus pose.** Tolerance success is agreement in physical score, not a correct pose. Report per
   particle, for each list, whether it retains the V32 winner's component (pairs within 6° of the winner) and
   whether its committed direction lies within 6° of V32's committed direction and of the reference. A rule that
   wins on tolerance but loses these is not credited.

### 3. Rules to run first (no network)

Run the following rules on bgal. Use logged scores for development sweeps where possible.
P requires a live call because its screen changes with `nbest`.

| Arm | Rule | Question |
|---|---|---|
| V8, V13, V16 | Top K by student mass (today) | What does the current student buy per cost? |
| V32 | Whole pool, both members | Teacher and opportunity diagnostics |
| P | Existing `srch` on the pool with `nbest` = 16 | Does the solver's own pruning do the job? Count actual work |
| S | Top K by best member screen at the stored shift | Is an extra physical scan enough? |
| B | Rank by log mass minus $\alpha\,u_i$, where $u_i=T(d^{\mathrm{scr}}_i-\min_P d^{\mathrm{scr}})$ is the best member's screen distance in **temperature units**, as $r_i$ | Does weighting the two signals suffice? |
| C-m, C-s | Greedy angular suppression in descending mass or best member screen order | Does reducing redundancy improve V8 or S respectively? |

Break score ties by original proposal order. For C-m and C-s scan the order once. Keep a pair only if its
folded distance from every kept pair exceeds $r$. At K stop. If the scan ends early, append skipped pairs
in the same order without further suppression until K distinct pairs are present. Report the fraction of
particles needing backfill and the number restored. Test all suppressed after the first, none suppressed,
exactly $r$, ties and symmetry-equivalent views. C-m needs only the selected pairs' rotation scans at
deployment. Charge each arm for the scans it actually needs.

Use temperature units so that $\alpha$ has a meaning (about 1: the screen counts as a log-likelihood) and carries
across data sets with different band and noise. Fit $\alpha$ from {0, 0.25, 0.5, 1, 2} with the same log floor as the network, and each radius separately
from {0°, 3°, 6°, 9°, 12°} on the bgal tuning groups. Use zero radius as suppression off. Maximise mean
tolerance success across seeds, breaking ties by smaller parameter. Freeze before the bgal gate. Rerun
**all** fixed rules through real alignment and reconstruction. Filtering V32 can miss changes in screening
and ties. Count P's screened and refined references and fallback winners separately from fixed-K selectors.

### 4. Network and training objective (conditional on section 6)

**One encoder pass.** One token per pair carries log folded mass (floor $10^{-12}$), gap from largest log
mass and original rank. For each member compute maximum, mean, standard deviation and peak above mean
over the stored-shift rotation scan. Take componentwise maxima and minima over the two members. The larger
maximum is S's screen score. Express every screen quantity in temperature units relative to the pool's best
screen ($u_i$ of section 3), never as a raw correlation, so that a ranker fitted on other data sets sees the scale
of its label. Add neighbour-screen aggregates over pairs within 6° and 12°, excluding self: their maximum and
mean $u$, the pair's own $u$ minus the neighbourhood minimum, and its rank by $u$ among them (zero and a clear
flag when there is no neighbour). These are in every learned arm's token, as part of L+ below. Include nearest-other and modal distances, local mass within 6° and 12°
excluding self, captured pool mass, full entropy, `k99` and radius. Use `grid_euler`, `angle_between` and
`mirror_of` for the folded pairwise distances modulo the point group. Exclude absolute direction IDs,
stored Euler angles, shifts, reference ranks, state labels, acquisition IDs and all post-search quantities.
Scrambling the diagnostic reference angles must leave features, selections and aligned poses unchanged.

Use a shared affine embedding to 32 channels, two pre-layer-norm residual blocks, four heads of width 8,
learned per-head bias by distance bin (self, other [0°,6°], (6°,12°], (12°,24°], farther) and a 32 → 64 → 32
GELU feed-forward network. Cache the output $h_i$ of every token. Never rerun the encoder or physical
alignment between choices.

**Predict the gain from adding one pair.** For a selected prefix $S$ and remaining pair $i$, define

$$
F(S)=\mathbf{1}[S\cap G\ne\varnothing],\qquad
y_i(S)=F(S\cup\{i\})-F(S)=\mathbf{1}[S\cap G=\varnothing]\,\mathbf{1}[i\in G].
$$

Start with the empty prefix. Every acceptable first choice earns one. Once any acceptable pair has
been chosen, all remaining gains on that training example are zero. Keep these rows. At inference
the selector cannot observe whether it has succeeded. It estimates that uncertainty from the screen.

For each remaining pair form $b_i(S)$ from the fraction of slots filled, an empty-prefix flag, the
minimum folded distance to a selected pair (zero when empty), and the counts and summed student masses
of selected pairs in the four non-self distance bins relative to $i$. Add the content of the selection: the
minimum $u$ among selected pairs, the number of selected pairs with $u\le1$, and the mean of the selected tokens'
encoder outputs $c(S)$. These let a candidate tell a selection that already holds a screen-supported pair from one
that holds only high-mass pairs, which is what switches greedy selection from exploiting to hedging. Update these
features incrementally. Supply the **same** features to all learned arms; the one exception is A-X below. A shared hidden layer of width 32 with GELU and a
scalar output gives $f_\theta(h_i,b_i(S))$. With original mass $p_i$ set

$$
z_i(S)=\log\max(p_i,10^{-12})+f_\theta(h_i,b_i(S)),\qquad
\mathcal L={1\over K}\sum_{t=0}^{K-1}{1\over M-t}
\sum_{i\notin S_t}\left[\operatorname{softplus}(z_i(S_t))-y_i(S_t)z_i(S_t)\right].
$$

Here $M=32$ and $S_t$ contains the first $t$ choices. Use stable binary cross-entropy with logits. Its derivative before
averaging is $\sigma(z_i)-y_i$. Average particles equally within each dataset and datasets equally.
Do not normalise the labels across candidates. The sigmoid estimates the chance that adding this
pair rescues a miss, conditional on the observable inputs and prefix. Greedy selection optimises
one step at a time and carries no guarantee of the globally best list.

- Zero the last projection and bias. With that initialisation the first K choices reproduce V8 at K = 8,
  including ties and masses below the floor. Repeatedly take the largest remaining logit, breaking ties
  by proposal order. Mask selected indices, update $b_i$, and stop at exactly K. Restore proposal order
  before calling the solver. Time all K small scoring steps.
- Train using the same greedy prefixes as inference. Construct the entire trajectory without labels,
  then compute every remaining candidate's target at each step from the V32 log. Treat chosen indices
  as fixed for backpropagation, accumulate gradients through the shared encoder and refresh prefixes
  with the current weights each batch. Never feed $G$, $F(S)$ or a refined score to the network.
  Check derivatives with prefixes fixed and test discrete selection separately.
- **Check the hand-written backward pass against automatic differentiation.** A generator outside SIMPLE's build writes
  the forward pass and the loss once more with mlx-fortran and takes every parameter's gradient from
  `mlx_value_and_grad` in float64 on the CPU device. Its inputs, weights, loss and gradients become a small committed
  fixture, and the tester in `learn` compares the Fortran path with it. The tester itself never imports mlx-fortran: the
  [backend policy](../../policies/mlx_backend_policy.md) keeps `use mlxf` in the device folders, and the check must
  also run in a build without MLX.
  - *Cases.* Every fitted network arm, with four heads of width above one, an empty and a nonempty prefix, and random
    weights in **every** layer: the zero-initialised last projection would make all gradients before it zero.
  - *Tolerance.* Ten times the largest difference between the generator's own float32 and float64 gradients, per
    parameter group, stored in the fixture (the rule of the `cavg_cnn` fixture).
  - *Planted faults, each shown to fail.* Heads split along one axis order and joined along another in the backward
    pass only; one sample's gradient overwriting the batch's sum instead of adding to it; one parameter group left
    out of the Adam update. For the last two compare a batch of two samples and the weights after two steps.
  - Finite differences stay as the check of the generator, not of the Fortran path alone.
- Run the **encoder × policy grid**. Encoders: L, L+, D, A (table below). Policies: (i) one-pass top K by the
  exact tie-broken V32 winner (softmax cross-entropy), (ii) one-pass top K against the soft target
  $q_i\propto\exp(-r_i)$ (softmax cross-entropy), (iii) greedy gain above. Use the empty-prefix head for (i)
  and (ii). The policy effect (does coverage help) is the difference between (iii) and (ii) at a fixed encoder.
  The attention effect is the difference between encoders at a fixed policy. Neither can be read from one cell.

**Planted tasks to calibrate the pipeline (before any real data).** Each is a synthetic pool of 32 tokens with
known generative structure, trained with the real code, optimiser, sample size (about 11,000 particles, mostly
zero targets as in the real rows) and selection head.

1. *Two-peak coverage.* Give identical observable pools two possible outcomes. In 60% of examples only
   the eight pairs in peak A qualify, in 40% only the eight in B qualify. The other 16 never qualify.
   Taking eight from A succeeds 60% of the time. After one choice from A, the mean gain of another A is
   zero and that of B is 0.4. A list covering both succeeds 100% of the time. Assert these labels and the
   greedy choices from the known mean gains. Fit the case with distinguishable peak geometry and verify
   coverage on held-out replicas. Geometry alone suffices here, so D must also solve it. This tests the
   objective and optimiser, not attention.
2. *Pointwise null.* G is a fixed function of each token's own features plus noise. A, L+ and D must tie
   within noise. This measures the false-positive rate of the comparison rule of section 6.
3. *Content-dependent interaction.* G is the set of pairs whose screen exceeds the minimum over their 6°
   neighbours by a planted margin, with the neighbour aggregates withheld from the tokens (L without them
   is the negative control). A must solve it, L and D must not. If A cannot win here at the real sample
   size, the panel cannot settle the attention question and the note says so before any real run.
4. *Selection-dependent coverage.* Whether a second pick is redundant depends on a selected pair's screen,
   not only its distance. A-X (below) must beat A with pooled $c(S)$ here.

The arithmetic of case 1 alone does not establish that fitting works. No real network run starts until
cases 2 and 3 have a recorded verdict.

**Controls.** Train each row below on the same gain definition with the same selection head and tuning budget.
L+ is the control for attention: every handcrafted quantity the transformer could learn from neighbours is given
to a pointwise model.

| Arm | Description |
|---|---|
| L | Shared per-token residual MLP on the token and prefix features, without the neighbour-screen aggregates |
| L+ | L with the neighbour-screen aggregates and $c(S)$ (the strongest handcrafted, non-attention model) |
| G | L+ plus a shared mean-pooled context concatenated before each MLP |
| D | Transformer with the query–key term deleted (distance bias only). Restore the missing projection count by widening the feed-forward layer from twice to three times the embedding width. No extra gated value term |
| A | Full transformer over the pool; the selection enters through the prefix features and $c(S)$ |
| A-X | A whose remaining candidates also cross-attend to the selected tokens' encoder outputs in place of the mean $c(S)$. Run only if A beats L+ in the grid, or on planted case 4 |
| A0 | A without distance bias (mechanism only) |
| T | Gradient-boosted trees (or regularised logistic regression) on L+'s features and greedy selection. A ceiling that is not a neural network |

If T matches A, the interaction is simple. If T matches C-m, little remains to be gained at all. Report both.

Report actual parameter counts and inference costs. Test A with dot products zeroed at inference and
permute tokens with their distance matrix and original ranks. Only comparisons of retrained models
support the attention claim. Add one retrained ablation, A with its attention weights replaced by their
average per distance bin from the fitted model, to test content dependence directly. Use one host Fortran forward/backward path in `learn` and fixed reduction
order. Share Adam with `simple_hhcnn` and byte-check the original training. Use batches of 64 particles,
learning rates {0.0003, 0.001}, encoder widths {16, 32} with four heads, and epochs 1–40. Select each
arm's settings by mean bgal validation success at K = 8 across the three seeds. Break ties by fewer
epochs, smaller width then lower rate. No further tuning on the panel. Fit **three ranker seeds** (batch order and
initialisation) per student seed and report ranker-seed spread apart from the student-seed spread. Report
success against the number of training particles (25%, 50% and 100% of the sources) for L+, D, A and T. What a
model gains only at full data is a different finding from a gain throughout. About 11,000 rows are available
from eight sources, one example per particle and not independent across seeds, for about 18,000 parameters,
so a null result for A shows only that simpler models suffice at this size.

Store a separate versioned file with schema, scaling, architecture, thresholds and source model hashes.
Check feature compatibility on load. Record the target grid, symmetry and student hashes in its own
prediction manifest. A transferred ranker must accept a different compatible target grid and student.
Reject stale caches, a missing requested ranker or a mismatched manifest.

### 5. Data and folds

- Follow the [panel split](polar_student_future_directions.md#nine-dataset-evaluation-plan). Each dataset
  has a teacher pool T and disjoint prediction pool U, about half each. Group by acquisition or micrograph,
  keep duplicate extractions and symmetry copies together and preserve original even/odd assignments.
  Build the map, spectra, dense rows and volume student on T. Use stored poses only for that map and
  evaluation. Keep solve2D starting shifts, volume width 16, nominal 15 Å, 500 pairs, seeds 20260923,
  20260924 and 20260925, M = 32 and primary K = 8. Record actual geometry. Freeze K before panel results.
- **Development only.** On bgal split U by micrograph into 60% fitting, 20% tuning and 20% gate groups
  before looking at scores. Fit cheap-rule parameters on the tuning groups, judge the cheap rules on
  the gate groups. If the gate opens, train rankers on the fitting groups and select settings on the
  tuning groups. The gate groups have already influenced the design. Report bgal separately.
  Optional two-way grouped cross-fitting within bgal U can estimate particle-level performance.
  Keep the reciprocal predictions out of confirmatory reconstructions. A weight fitted on one half
  and used to align the other passes information between the two.
- **Primary test.** Run nine leave-one-dataset-out folds, one per [panel target](../data/pose_student_panel_manifest.tsv).
  For each seed fit the ranker on V32-labelled U particles from the other eight datasets using their
  own frozen students. Sample sources equally. Fit feature scaling on those sources alone. Exclude the
  target's entire acquisition, related states and duplicates from the source set. Keep the target's
  student fitted on its T. Freeze and hash every ranker and all settings before inspecting target metrics.
  No target-specific ranker fitting, calibration or choice of epoch. Freeze the panel protocol on bgal.
- Align the target U once per locked arm and seed with **one externally trained ranker for both halves**.
  Generate target V32 outcomes for evaluation in a separate pass. Enforce per-fold access by manifest,
  since a target's log can be a source in another fold. Test that removing its own log leaves a fold's
  weights and selections unchanged. Never copy results or fitted normalisation across folds. Keep
  half-specific inputs separate and disclose the common T model, prior centring and provenance of
  stored poses. Report FSC between U halves separately from FSC against T. Neither is independent truth.
  Missing targets leave the panel verdict open.

## 5a. Sequencing

Before Phase 1, resolve or explicitly set aside the alignment-pruning run, the two-band plan and the
panel's 13-pair verdict. They affect costs, winners or the comparator. Record the frozen settings and
rerun the baseline if the screen, band, teacher or solver changes. Prior V13 results may set the
comparator but may not tune the ranker. Identify previously examined cohorts in the report.

## 6. Acceptance

**Phase 0, unchanged executable.** Record V8, V13, V16 and V32 timings and alignments on bgal.
Use `in_cone` on each actual run for inclusion. `rank_ref` counts strictly larger probabilities and
cannot break a tie at the cutoff. Report V8 failures V32 fixes and V8 successes V32 loses within 6°.
Keep the existing prediction, alignment and total timers. No per-reference breakdown is available yet.

**Phase 1, instrumented replay.** Split rotation scans, shift maps and cell refinement. Report V32 winners
with original rank greater than eight, reference pairs outside the pool, and the fraction with any of the
64 directions within 6° of the reference modulo symmetry. The last fraction bounds discrete direction
agreement. Stop for proposal failure if even that fraction falls below V16 agreement minus 0.5 percentage
points. V32 itself is a teacher, not an accuracy bound.

For each threshold ($\delta\in\{0.25,0.5,1,2\}$) report the distribution of $N_\delta=|G|$ and the number of connected components of
the acceptable pairs. Connect pairs at folded distance at most 6° and report sensitivity at 3° and 12°.
Count singletons, particles with multiple acceptable groups and V8 misses by group count. Components
describe geometry and can join peaks through chains. They never supply labels to the selector.
**Regime and noise gate.** Report the fraction of particles with two or more components and a V8 miss, and the
test–retest flip rate of G (decision 2). Proposed thresholds, frozen before the gate groups are read: at least
3% of particles with two or more components and a V8 miss at $\delta=1$, and a test–retest agreement of G membership
of at least 90% for pairs more than 0.5 temperature from the boundary. If either fails, record that the label
leaves nothing for coverage to learn at this budget and close the ranking question before any rule is judged.
An oracle that sees the refined scores always includes a qualifying pair. Instead measure **disagreement**
on held-out bgal groups. For the best fixed eight-pair rule, count misses rescued by at least one other
fixed eight-pair rule on the same particle, and the reverse losses. This measures variation among feasible
choices. It does not establish that those rescues are predictable.

**Phase 2, one network gate.** On tuning groups choose the best of V8, S, B, C-m and C-s by mean
live tolerance success, breaking ties in that order. Freeze it. On the bgal gate groups require both

1. C-m beats V8 or C-s beats S in live tolerance success. Use the lower 2.5th percentile of the paired
   micrograph bootstrap for each difference, with at least one strictly positive (two one-sided tests).
2. At least 20 distinct gate micrographs contain a miss of the frozen rule rescued by another rule,
   and the rescue count covers at least 10% of its misses. Compute the fraction on pooled particle-seed
   rows and count each micrograph once. Zero misses closes the gate.

These proposed thresholds require both a spread across acquisitions and rescues on a material share
of failures. Report both counts even when the gate closes. If only B improves, report the benefit of blending and
stop before the transformer. If neither coverage comparison clears the gate, record insufficient evidence
at this budget. If the gate closes, still judge the frozen cheap rules on the staged panel before
recommending any deployment. Use the same bootstrap seed and draw count as below.

**Panel verdicts.** Pair by particle and seed. Average the three seeds within each target and weight
targets equally. Use 10,000 paired bootstrap draws with seed 20261221, resampling targets and then
acquisition groups with common draws across arms and seeds. For individual target bounds resample only
its groups. Report per-target counts, differences, seed ranges and worst regression. Intervals describe
the locked fits conditional on their training data. The nine folds share source datasets.

1. **Ranking.** Judge live tolerance success at K = 8. Report exact-winner retention, retention of the V32
   winner's component and agreement with V32's committed direction secondarily. **One primary test:** A against
   the best of L, L+, G, D and the frozen cheap rule, the best chosen on the bgal tuning groups before the panel,
   with one lower 2.5th percentile bound above zero. All other comparisons (V8, S, B, C-m, C-s, each control
   alone, A-X, T) are secondary: report them with their intervals and no multiplicity claim. Report the
   fraction of each control's misses removed net of new failures, the ranker-seed spread and the learning
   curves of decision 4. Outcomes: A beats the best control, so attention helps at this size; A ties D, so geometry
   mixing suffices and attention is unproven; A ties L+, so handcrafted neighbour summaries suffice; A beats V8
   only, so the credit goes to the extra evidence until the controls separate it. If planted case 3 was not
   solved by A at the real sample size, no real result is read as evidence against attention. Never state that
   attention is necessary. At most, state that no simpler model tested matched it at this data size.
2. **Alignment.** Report committed direction agreement within 6°, median and 90th percentile error,
   shift error and FSC 0.143 against the training map and between unseen halves. Include all pool misses.
   A ranking gain alone cannot establish better poses or maps.
3. **Use.** Against V16 and V13 require a lower paired 95% bound on within-6° difference of at least
   −0.5 percentage points per target and at most one shell coarser at either FSC crossing per paired
   reconstruction. Keep masks and shell grids fixed. Both above threshold at Nyquist is a tie,
   an uninterpretable crossing leaves the verdict open. Compare deployment timing only among
   quality-passing methods.

**Judge timing independently on the x86 Dell.** Run one-thread identity checks and six interleaved
eight-thread Release rounds after warm-up on an idle machine. Compare the baseline against itself for
the noise floor. Record load, compiler, build, threads and hardware. Measure particle preparation, volume forward, features and actual rotation scans,
encoder and K choices, maps screened, cells refined, alignment total and the full command. Use the actual solver,
never cached features. Compare with the fastest quality-passing alternative among the tested arms (P, S, B, C-m, C-s, L, L+, G, D, T and the unchanged
V8/V13/V16). A second production path needs **over 30% less** prediction-plus-alignment time than that alternative
beyond the noise floor, with no full-command slowdown. Report a ranking gain even if the timing gate fails. If a cheaper rule passes at lower cost, recommend it and close the transformer experiment. Report source labelling and fitting costs and the
particle count needed to amortise them. No V32 label pass is required on a new target for transfer. No automatic default change.

## 7. Common rules and stop conditions

One isolated source copy per variant from the same verified snapshot, fresh run directory per run, record base, patch,
executable, inputs, masks, commands, seeds and checksums, check disk space first. Follow the
[ownership](../../policies/layering_and_project_ownership_policy.md), [reprojection](../../policies/mlx_reprojection_policy.md) and
[test](../../policies/test_environment_policy.md) policies: the master owns the project, workers only read inputs and
emit part records, one ranker per process with read-only weights, no I/O in the particle loop. Select arms with named
constants in isolated builds; reject M below K or above the workspace limit, no silent shortening.
Stop for: missing data, split overlap, broken identity, nonfinite fit, incompatible artifact, unverifiable map frame, an
unmeasurable gate or a change outside the file table. Never relax a margin after opening U. A revised hypothesis needs
fresh unseen data. Do not waive base identity, leakage checks, physical replay or the map gate. Record negative results
here.

## 8. Phases

| Phase | Kind | Content and exit |
|---|---|---|
| 0 | Measurement only | Build Debug and Release, static and fast gates. Run `simple_test_exec test=pose_student student_arch=volume student_width=4 student_k=16 nthr=3` as a smoke test. Replay `validate_pose_student` twice per bgal baseline on the same frozen inputs. Exit with deterministic identity, the Phase 0 tables and a decision on section 5a. |
| 1 | Identical, instrumentation | M = K = 32 and selection by proposal order at 8, 13 and 16 reproduce base poses, shifts, shift state and maps byte for byte at one thread, including ties. Log V32 members once per seed, and once more with a perturbed starting shift for the test–retest of G. Exit with identity, score-unit and fallback checks, group counts, timing split and proposal verdict. |
| 2 | Result-changing, development | Tune rules on bgal, replay all live, test suppression and backfill. Exit with the paired gate and frozen cheap rules. If closed, skip fitted arms and complete the cheap-rule panel. |
| 3 | Conditional network, panel evaluation | First the planted tasks of decision 4 (null and content-dependent cases need a recorded verdict). Check gradients against the automatic-differentiation fixture of decision 4 (its planted faults must fail) and finite differences, then permutation, mirror, symmetry, extreme logits, checkpoint reload, planted leakage and reference scrambling. Fit the encoder × policy grid with L, L+, D, A and T on bgal, then A-X if its condition holds. Run locked panel comparisons. Exit with all target rows and separate ranking, alignment and cost verdicts or a named incomplete verdict. |
| 4 | Conditional integration | Check off-state identity, deployment cost, regressions and documentation through the existing learn, predict and validation owners. Close without enabling if the gates fail. |

Each source phase: `scripts/check_tree.sh`, Debug and Release fast gates, `test=unit_numerics`, `test=pose_student`
(and `test=class_student` when shared code is touched), `test=identity` where the registry provides targets. Extend
existing tests; add no CTest process.

### File table (proposals; recheck owners at the pinned revision)

| File or owner | Responsibility | Phases |
|---|---|---|
| `src/main/commanders/simple/simple_commanders_pose_student.f90` | Grouped folds and membership checks, validation and reconstruction reports | 1–4 |
| `src/main/strategies/parallelization/simple_strategy_pose_student.f90` | Batch pool, diagnostics, timings, the actual list | 1–4 |
| `src/main/strategies/parallelization/simple_pose_student_align.f90` | Screen once, compact both members, log member results | 1–4 |
| `src/main/strategies/search/simple_shiftmap_srch.f90` | Read-only accessor for `temp_i` and separate map and cell timers in the isolated build | 1 |
| `src/main/learn/simple_pose_student.f90` | Reuse folding, order, distances | 1–4 |
| `src/main/learn/simple_pose_candidate.f90` (new if the gate opens) | Tokens, encoder, prefix gains, controls, derivatives, fit, checkpoint | 3–4 |
| `src/main/learn/simple_hhcnn.f90` and shared optimiser module if needed | Share Adam with an identity check | 3–4 |
| `src/defs/simple_defs_hhcnn.f90`, existing testers | Constants, schema version, tests | 1–4 |
| Gradient fixture under `testdata/` (new if the gate opens) | Inputs, weights, loss, gradients and tolerances from the mlx-fortran generator, whose source is kept beside them and not built by SIMPLE | 3 |
| Run directory outside production sources | Manifest, masks, analysis, bootstrap, logs | 0–4 |
| `docs/algorithms/pose_student.md` | Adopted behaviour | 4 |
| This note and [index](../README.md) | Decisions and evidence | 0–4 |

## 9. Review record

2026-12-21 reviews against `263ecdec8`. First design review: stored-shift screen, independent calibration fields, the
diagnostic reference angles in the prediction project, and the difference between shortening a list and lowering
`nbest`. Critical review (Hans, same day): the exact-winner label values no coverage; coverage and blend rules were
missing as controls; the distance-only control was confounded by a gated value term; one learning rate for all arms;
about 2,750 rows per target is thin for about 18k parameters; the four inner folds are replaceable by cross-fitting
inside U; the 30% gate is closed by bgal arithmetic wherever V13 passes; alignment pruning, the two-band plan and the
panel 13-pair verdict change the baseline; Mac timing contradicts the x86 rule.

Follow-up review, 2026-12-21. Decisions 2 and 4 define score units and incremental coverage. Decision 5
limits reciprocal fits to development and makes transfer primary. Decision 3 specifies backfill.
Section 6 unifies the coverage gate, replaces the trivial oracle with multiplicity and rescue counts
and moves instrumented measurements to Phase 1. Section 3 qualifies the Mac extrapolation and counts
the extra scans. These decisions supersede the corresponding premises in the review history above.

Third review (Hans, 2026-12-21, on the greedy gain objective). Findings adopted: the label rewards hedging over
uncertain membership of G, not coverage of every peak, and only in the regime between $|G|=1$ and a broad G
(regime and noise gate in Phase 1); G's boundary is noisy (test–retest); tolerance success is score agreement, not a
correct pose (component and direction reads); the prefix features dropped the selected pairs' screen and
embeddings (added $u$-based and $c(S)$ features, A-X arm); L lacked neighbour-screen information and a
non-attention ceiling was missing (L+, T); the policy and the encoder were confounded (encoder × policy grid);
screens and the blend weight were in raw units (temperature units); eight-way Bonferroni replaced by one primary
test; planted null and content-dependent tasks calibrate the pipeline; ranker-seed spread and learning curves added;
the note claims sufficiency of simpler models, never necessity of attention. The units were checked in code:
`eulprob_dist_switch` returns −log(corr) for the Euclidean objective and `posterior_temperature` is
π·wsqsum/(2·pftsz), consistent with section 4 decision 2.

## Progress

2026-12-21. Design checks only. A standalone arithmetic check enumerated 333,169 candidate additions
for nonempty acceptable sets on pools of size one through eight. The gain indicator matched the change
in coverage in every case. The two-peak example gave 0.6 versus 1.0 under the known mean gains.
The binary cross-entropy derivative passed a scalar finite-difference check. Score scaling and
backfill examples also passed.
No SIMPLE implementation, network training, alignment or new timings yet. The third review's edits
(2026-12-21) are text only; the unit check against `eulprob_dist_switch` and `posterior_temperature` was a read of the code. Append date, machine, revision,
changed files, commands, evidence paths, exit checks, decisions and interpretation at each phase.

2026-12-22. Gradient check added to decision 4 and Phase 3 at Hans's request. Its feasibility was tried on the Mac with
mlx-fortran `ef1a105`: one pre-norm block (32 tokens of width 32, four heads, the learned bias per distance bin, a GELU
feed-forward layer) with the masked softplus loss, float64 on the CPU device. `mlx_value_and_grad` agreed with central
differences (step 1e-5) within 1.7e-11 on all 299 entries sampled over the nine parameter groups, whose largest
gradients were 2.6e-3 to 0.34. The prefix features, the greedy trajectory and the float32 tolerance were not tried.
Program: `~/agent_runs/pose_candidate_gradcheck/attn.f90` on the Mac. The planted faults are ones found the same day in
the public library neural-fortran (`17d01b5`), whose own tests pass with them. Still no SIMPLE code.
