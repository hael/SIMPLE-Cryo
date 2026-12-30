# `ptcl_consensus` — particle consensus across SIMPLE projects

**Implemented, 2026-12-20.** Base `c0b0a4299`. Publication and estimator review incorporated.
[Library placement](#6-library-placement-and-publication) and
[Review findings and remaining risks](#9-critical-review-before-implementation).
See [implementation and validation](#implementation-and-validation) for the delivered scope, checks and remaining experiments. The design below records the original acceptance targets.
The [stage comparison plan](#planned-validation-of-orientation-search-across-solve3d-stages) describes future tester work.
The [stored reference and `ptcl_consensus_report`](#stored-reference-and-ptcl_consensus_report) (2026-12-21) score a later run against a saved consensus.
The [dataset package](#dataset-package-package_dir) (built 2026-12-22) writes a downloadable folder per dataset from the consensus run.

## 1. Goal

Combine SIMPLE solutions of the **same particle images** into labels, orientations and
in-plane shifts in a common frame per state or class. Fit from metadata alone. Measure
whether this improves noisy solutions without losing minority states. Volume docking is
a possible timing comparator. The estimator reads neither maps nor images.

## 2. Decisions and interface

1. Rename the existing entry to `simple_exec prg=ptcl_consensus` (“Particle consensus”),
   with `consensus=state|pose|joint`. One route, no alias. Reuse `oritype`, `projtab`,
   `projfile`, `nstates`, `pgrp` and `nthr`. Omitted selectors mean `ptcl3D` and `joint`.
2. **Preserve the state vote.** Keep one-source use, exact permutation matching,
   plurality, ties and zero votes → state 0. Validate row identity and copy votes to
   both particle fields. State-only pools labels regardless of partition. Keep the first
   maximizing permutation and log ties or weak overlap. The 3D selection governs
   eligibility even if the 2D selection differs. Pose modes require half agreement.
3. Require at least two distinct listed runs for poses. Project 1 anchors each half's
   axes, hand and origin. Each retained observation has unit weight. The target defines the
   selected rows and receives the result in a run-directory copy. It votes only if listed.
   Default the target to the first table entry. Resolve paths relative to the
   table before project discovery or directory creation. For `mkdir=no` require
   an explicit target that aliases no input.
4. Use a fixed 3D state namespace, one to eight states (existing exact matcher limit).
   Use explicit `nstates` or infer the highest eligible source label, including the
   target labels for fixed-state poses. For 3D pose and joint fits require both
   halves to reach that inferred bound. Reject out-of-range positive labels and
   gaps in the required output states.
5. Fit a rotation, hand and origin correction per project and state in each half.
   Require direct anchor overlap for every participating frame.
6. Use symmetry-aware alternating Kabsch with a fixed-size Horn projection, circular
   fits in 2D and an explicit agreement test before averaging. Freeze the radius in
   Phase 0. No optimizer stage. Test determinacy and uncertainty of each **written shift**.
7. **Compute independently, publish only on agreement.** Require the same state
   permutation, relative hand and class map from both halves where applicable.
   Keep Q, t and particle estimates separate. Preserve particle identity, CTF and
   half membership. A unanimous 3D rejection stays rejected in voting modes.
   Poor pose agreement never deactivates a selected row. Assign a pose to each
   remaining active row. Only supported poses contribute to the initial map or
   class averages. Allow `prune=yes` only after state-only voting. Sources are read-only.
8. One shared-memory process owns I/O. Use fixed-order particle blocks with OpenMP.
   Gate compute speedup and total wall-time non-regression separately.
9. Require a single explicit `pgrp` across **all** 3D pose inputs and states. Verify
   its setting and use right mates from the first fit. One observation still has one vote.
10. Constrain frame and origin changes to preserve imposed symmetry. Both components of
    each particle shift remain free. The recovered hand is relative to the anchor.
11. Start numerical and production tests with cyclic and dihedral symmetry. Use C1
    later as a control. Judge accuracy on different-seed SIMPLE runs on a frozen stack
    per scenario. Independent matrix perturbations test algebra only.
12. Propose one new orientation module, `simple_ptcl_consensus`, for packed label
    operations and the coupled pose fit. Keep `simple_oris` unchanged. Add a
    double-precision full-pose scan to `simple_sym`. Leave probabilistic search alone.
    Use the existing update counters for pose coverage as specified in §6.

### What the user selects

Omitting `consensus` selects `joint` for both particle fields. The default
3D invocation therefore requires `pgrp`. State-only voting is explicit.

```sh
simple_exec prg=ptcl_consensus projtab=runs.txt \
    oritype=ptcl3D consensus=joint nstates=3 pgrp=c4 nthr=8
```

| Result | Arguments in addition to the table | Scientific fields to write |
|---|---|---|
| 3D state vote | `consensus=state` | Same `state` in `ptcl3D` and corresponding `ptcl2D`, including zero |
| Single-state 3D | `consensus=pose nstates=1 pgrp=c3` | `e1,e2,e3,x,y` |
| Multi-state 3D with target labels | `consensus=pose nstates=3 pgrp=c4` | Same, within target state |
| Multi-state 3D with voting | `consensus=joint nstates=3 pgrp=d2` | Same state writes as `state`, plus matching 3D pose |
| 2D with target classes | `oritype=ptcl2D consensus=pose` | `e3,x,y` |
| 2D with class voting | `oritype=ptcl2D consensus=joint` | `class,e3,x,y` |

All pose writes also replace `updatecnt` and clear `sampled` on the fitted field (§6).
For 2D, `state` selects particles and `class` names the reference. One populated class
is valid. Reject `consensus=state`, `nstates` and 3D symmetry options for 2D.
Check explicit keys before `params%new`. For 3D pose and joint modes require and validate
an explicit `pgrp`, including C1. Only `projtab` and `nthr` are unconditionally
required. The UI activates `pgrp` for `pose` and `joint` with no preset value.
Activation accepts a single controlling key, so the field also appears for 2D
poses. Leave it blank there. The strategy checks the mode and particle field
together, requires symmetry for 3D poses and rejects symmetry for planar fits.
Validate data-derived conditions before publishing.

## 3. What the code review established

- At the pinned base the production chain is `simple_ui_heterogeneity:new_ptcl3D_state_consensus` →
  `simple_exec_project` → `simple_commanders_project_core:exec_ptcl3D_state_consensus`
  (history `534887feb`, `c234cdce2`). It matches label permutations to project 1 by overlap,
  votes by plurality, prefers project 1 on a tie, otherwise the lowest tied label, and
  writes zero for no votes. It checks row counts only. Its normal write also copies states
  to equal-sized `ptcl2D`. It does **no docking**. Docking is a comparator for the new task.
- `simple_commanders_atoms` calls `simple_nanoparticle_utils:atoms_register`. It searches
  triplets because atom correspondence is unknown. Its `Kabsch_algo` also hard-codes
  `N=3`, centres positions and returns translation (history `cfa584e93`, `cb962eb62`).
  Here the image supplies correspondence. A single 3×3 cross-product sum accepts any number
  of pairs. Use the [constrained Procrustes solution](https://pmc.ncbi.nlm.nih.gov/articles/PMC7340555/).
  Leave atom matching, centring and its SVD path in nano unchanged.
- `ori%mirror3d` conjugates by a z reflection. `simple_test_truth_metrics:carry_pose`
  instead describes a physical x-flip of a voxel array, including an even-box displacement.
  The two orientation conventions differ by a fixed proper rotation. Use the metadata convention
  and fit the offset. Never add an array-flip pixel correction to metadata automatically.
  The [cryo-EM hand ambiguity](https://pmc.ncbi.nlm.nih.gov/articles/PMC3868463/) leaves absolute
  hand unresolved without an external reference.
- `simple_commanders_volops` and `simple_matcher_2Dprep` apply negative centre corrections
  through `map3dshift22d` and `add_shift2class`. `simple_strategy2D_srch:assign_ori` records
  the angle with `e3set`. The stored shift is in particle axes and native stack pixels.
- `simple_sym` owns `sym%get_nsym`, `get_sym_rmat`, `apply` and `rot_to_asym`. Operator 1 is
  identity. `simple_reconstructor` inserts at R G. `insert_cone_within_poses` in
  `simple_eul_prob_tab_utils` maximizes the full relative rotation trace over right mates.
  `sym%sym_dists` minimizes viewing-direction distance first and breaks ties by in-plane
  distance. The consensus objective needs the full pose.
- `simple_matcher_refvol_utils:calcrefvolshift_and_mapshifts2ptcls` permits only axial map
  centring for cyclic groups above C1 and skips noncyclic centring. This matches the
  invariant displacement derived below. Its additional run-specific gates stay local.
- `simple_parameters_phases:derive_parallel_settings` sets the OpenMP thread count.
  `simple_linalg:jacobi_dp` calls LAPACK `dsyev` and allocates work
  (`src/utils/math/simple_linalg.f90:349–369`). It cannot serve as the pure fixed-size
  per-particle kernel. Leave existing linear algebra wrappers unchanged.
- No competing particle consensus plan was found in the open index. The test named
  `multistate_workflows suite=consensus` runs a single-state start followed by state refinement.
  It does not exercise this command. Source ownership is verified. Usable real project
  ensembles, performance and the new estimator in SIMPLE remain unverified.

## 4. Algorithm

### Establish correspondence and isolate halves

Resolve project paths relative to the table and stack paths relative to their project.
Check counts, physical stack identity through `stkind`, `indstk` bounds, uniqueness, box,
sampling and extraction geometry using `simple_ptcl_layout` and `sp_project%ptcl_rows_match`
on the identity row list. Validate both particle fields when present. Reject reordered,
missing or duplicated images and aliases of the same project in the table. Equal counts
and the project-dependent layout digest are insufficient. Flag duplicate solutions.

Use `eo_partition_status` read-only and compare effective `eo` by image across target
and sources. `oris%partition_eo` alternates rows, but projects can use micrograph groups
or carry incomplete metadata (`src/main/project/simple_eo_partition.f90:171–180,355–383,449`).
For pose and joint modes reject missing, partial or conflicting assignments and
require compatible active masks between the target fields. Never repartition.
State voting alone can operate without these conditions as in decision 2. Sources may lack active observations.

For pose and joint modes compute each half independently in a compatible anchor convention.
Fit correspondence, hands, Q, t, support, votes, convergence and fallbacks using
only that half. Use each particle's own observations for its final mean.

**Publication check.** Compare the two independently completed decisions for
each run. Require identical mappings of occupied 3D labels, the same relative hand
in each state and the same raw-to-reference class mapping in 2D, including
unmatched status. Ignore permutations of labels empty in both halves. Conflicting
resolved mappings or hands stop publication. Missing evidence for a required 3D
fit is fatal. An unmatched 2D class supplies no evidence. If only one half has a
mapping, withhold that reference class in both halves. Never pick the better half, pool support
or retry until they agree. Compare discrete decisions only. Keep continuous
transforms, shifts and per-observation mates local. The check can veto publication
but cannot modify either estimate.

### Map labels before fitting

Use the target namespace for `pose` and project 1 for `state` and `joint`. State-only
uses the full table. For 3D pose and joint fits solve the exact overlap permutation
separately in each half. Ignore ties that differ
only on empty labels. Require direct evidence in both directions and a margin over
competing assignments for occupied states. A missing source state contributes nothing.
An unidentifiable required correspondence stops publication. A poor individual particle
never causes this group-level decision by itself.

For `state` and 3D `joint` use the **same** eligible labels irrespective of pose validity.
Choose the plurality, preferring project 1 among tied winners, then the lowest tied
label. If **all** sources report state 0 for a target-active row, write 0 to both
particle fields. This is a selection decision and takes precedence over assigning
an orientation. Do not send this row to fallback. Preserve target exclusions.
Reject invalid positive labels and unresolved required mappings upstream. Neither
is evidence of unanimous rejection. A positive vote with no usable rotation stays
active. Fixed-label `pose` preserves the target selection. A missing or ambiguous
2D class vote is distinct from a 3D state rejection.

Freeze labels before pose fitting. A 2–1 vote can supply at most two poses. Use only
valid observations mapped to the selected label. Distinguish an ambiguous particle vote
from an unresolved state correspondence. Check provenance and finite values per pose
(§9). Keep previously excluded rows excluded.

### Register 3D frames, including mirrors

Let Rᵢⱼ be SIMPLE's passive object-to-particle matrix from `euler2m` for particle i in run j,
and Cᵢ the unknown common pose within matched state s. Within each half define frame index f after label matching.
Throughout, wᵢⱼ is a binary inclusion mask. Included observations count equally.

For each frame (j,s) include only run j observations mapped to state s and
retained in s. Each state has its own coordinate system. Its first-project pose scaffold
fixes the output hand and orientation. Distinct states can therefore retain unrelated hands
in the output. Aligning *different conformations to each other* would require extra evidence.
Within a state, a project can be mirrored even when the same project's other states are direct.

Start with the group-aware fit below. The following identities explain the unrestricted
Kabsch subproblem when the selected mate is identity. For a symmetric project include
the mate and constrain Q from the first pass. Work in double precision.
Try both branches per free frame f on identical shared rows,
with J = diag(1,1,−1). Let I(f) be the eligible (particle, run) pairs for that frame.

```text
Aᵢⱼ = Rᵢⱼ if hand(f) is direct, J Rᵢⱼ J if mirrored
Bᵢⱼ = Aᵢⱼ Q(f)
H(f) = Σ over (i,j) in I(f) of wᵢⱼ Aᵢⱼᵀ Cᵢ
Q(f) = proper(H(f))
proper(U diag(σ) Vᵀ) = U diag(1,1,det(U Vᵀ)) Vᵀ    (σ descending)
```

This minimizes Σ w ‖A Q − C‖²_F at fixed C. All three axes count, including the in-plane
angle. No centroid subtraction on rotation matrices. Fix Q = I and hand = direct for every
anchor frame. Seed C from its shared rows. Compare hands by median full-angle error on common
validation rows with identical support. Require a resolved margin and
agreement on independent subsets. Refit the selected branch on all eligible observations.

Fit each participating frame **directly** against project 1 on shared, same-state rows.
Identical image lists do not guarantee usable overlap after voting. Stop on inadequate
direct overlap, weak angular support, missing required anchor state, unresolved hand or
incompatible frame. No indirect alignment through another run. Then refine against the ensemble. Keep the anchor
frame fixed throughout. Every stored rotation has determinant +1.

### Fit a 3D pose modulo its point group

For a C4 example, one run can report R and another R followed by a 90° turn about the
object's z axis. They can be identical observations. Averaging them directly can produce
a spurious 45° rotation. Even moving both to the asymmetric unit first fails near its
boundary. Fit on the [space of equivalent orientations](https://onlinelibrary.wiley.com/doi/full/10.1107/S1600576723003187)
and choose a representative for storage only at the end.

**Group contract.** Interpret `pgrp` as the exact symmetry imposed in the input solutions.
Use `is_valid_pointgroup` before `sym%new`, verify the constructed order against the requested
one and cache the operators once. Guard the two-digit cyclic/dihedral order read in `sym%new`.
Use SIMPLE's setting throughout, including the SPIDER fivefold z axis for I. Cross-check
available source provenance and record when the group rests on the caller's declaration.
Reject known mismatches. A C1 refinement of a nearly symmetric molecule can contain real
symmetry breaking. Never infer a higher group by trying to minimize residuals.

**Three distinct decisions.** Match labels by membership as before. For each allowed frame
and hand, define A as above and let G be the anchor's proper point-group rotations. For
each eligible observation choose the operator g from G that best aligns the *whole* pose.

```text
gᵢⱼ  = argmax over g in G of trace(Cᵢᵀ Aᵢⱼ Q(f) g)
Bᵢⱼ  = Aᵢⱼ Q(f) gᵢⱼ
angle = acos(clamp((best_trace − 1)/2, −1, 1))
H(f) = Σ over I(f) of wᵢⱼ Aᵢⱼᵀ Cᵢ gᵢⱼᵀ
```

The same g minimizes chordal and angular distance. Use this distance for seeding, both
hand scores, support selection, stopping and validation. Recompute the rotated
mean from B and refit Q with the updated H subject to the constraints below. Keep a
previous mate on a numerical tie, otherwise use stable operator order. Flag nearly equal
inequivalent choices and test sensitivity to perturbations. Compare the best two *hands*
after optimizing mates separately. A different mate is free per observation. Changing hand
requires changing the whole frame. C1 reduces to the earlier equations with g = I.

**Allowed frame changes.** For the direct branch let G' be the source group. For the mirrored
branch use G' = J G_source J. Require Qᵀ G' Q = G as sets. This follows by transporting
each source-equivalent pose through A Q. If Q works, Q g also works. Deduplicate those
solutions. Distinguish genuinely
different solutions with indistinguishable support from these harmless duplicates.

| Imposed group in SIMPLE coordinates | Search for Q within each hand | Free change of origin |
|---|---|---|
| C1 | Unrestricted Kabsch | Three coordinates |
| Cn, n ≥ 2 | Both senses of the z axis, continuous twist modulo 360°/n | Along z only |
| Dn, n ≥ 2 | Finite compatible axis mappings, including axis permutations for D2 | None |
| T, O, I | Finite compatible axis mappings in SIMPLE's setting | None |

For Cn seed the twist from matched relative rotations, pooling their n-fold circular
phases for each axis sense. Include separated deterministic starts if the resultant is weak.
At fixed mates and axis sense maximize trace(Qᵀ H) by the 2D sine/cosine fit about z.
For D and the platonic groups choose two nonparallel source rotation axes. Enumerate
ordered target axes with matching orders and angle, trying both axis signs. Construct
proper frame maps, verify conjugacy against the full operator set, and retain one candidate
per equivalence class. Do this once per group and hand. Score the candidates on common
rows. This avoids averaging incompatible raw representatives into a singular first H.
For a quick unconstrained diagnostic, each matched Aᵀ C is a frame seed up to a right
mate. Never admit a diagnostic frame that violates the imposed setting.

Alternate mate assignment, constrained frame update and consensus until stable.
The rotation mean for each particle still uses the proper-rotation projection even when
the frame itself has only discrete choices. A raw unconstrained Kabsch pass is unsuitable
as the starting estimate on the symmetric fixtures.
Convert a converged C to a single representative with `sym%rot_to_asym` on output. Confirm
that rereading gives the same pose modulo G, including at poles and boundaries.

**Limits.** Independent state frames need not share a hand or an allowed axis mapping.
Mixed point
groups are outside the contract. A common group does not establish that every run uses
SIMPLE's axis setting and symmetry centre. Reject evidence of an incompatible setting.
Never infer missing provenance from a low residual or silently fall back to C1.
This design does not assign 3D point groups to 2D class averages.

### Proper rotation projection

Use [Horn's quaternion solution](https://web.stanford.edu/class/cs273/refs/Absolute-OPT.pdf)
for `proper(H)` wherever the fit is unrestricted, including each particle mean. The
SVD expression above defines an independent test oracle. For scalar-first q = (w,v)
and Q = (w² − vᵀv) I + 2 vvᵀ + 2 w [v]×, maximize trace(Qᵀ H) = qᵀ K q.

```text
z = (H32 − H23, H13 − H31, H21 − H12)
K = [ trace(H)             zᵀ         ]
    [    z        H + Hᵀ − trace(H) I ]
```

Use the eigenvector of the **largest algebraic** eigenvalue. Normalize, canonicalize
its sign and check eigen residual, leading gap and properness. Use scaled double
precision and a fixed number of cyclic Jacobi sweeps on local 4×4 arrays. Eight sweeps
are a trial from §5. Freeze count and tolerances against independent controls. Return
status for zero, nonfinite, unresolved or inaccurate fits. No allocation or LAPACK in
this kernel. A nonunique particle mean goes to fallback. A numerical failure in a
required frame is an error. Test nonsymmetric H to catch an accidental transpose.

### Estimate the shifts that reach the project

Within each half and matched state, let yᵢⱼ be the observed shift in Å, P select
the first two rows and tⱼₛ be an origin correction in **raw source object axes**.
Each symmetry mate must give the same correction, hence g t = t. Let U span the
range of the average of the source operators. Write t = U aⱼₛ. Stack the free
coordinates in a. Dᵢⱼ has block P Rᵢⱼ U at j and zero elsewhere. The anchor block
is zero because t₁ₛ = 0. D/T/O/I need no free origin parameters.

```text
yᵢⱼ = uᵢ + Dᵢⱼ a + noise
Lᵢⱼ = Dᵢⱼ − D̄ᵢ                   bᵢⱼ = yᵢⱼ − ȳᵢ
a₀ = L⁺ b                        N = basis for null(L)
uᵢ = ȳᵢ − D̄ᵢ a₀                   δuᵢ = −D̄ᵢ N c
```

Stack only included observations. Bars are arithmetic means over the retained
runs for particle i. Eliminate u by within-particle centring and use the compact
rank-revealing factorization. Do not count all pairs as independent.
The origin is a nuisance parameter. **Accept a rank-deficient fit whenever the
requested shift is estimable.** For any null displacement, Dᵢⱼ N is constant over
the retained observations of i. A retained anchor observation makes that constant
zero. For other rows check D̄ᵢ N directly, including rows withheld from the fit.
For a withheld single observation use its own D. Never write a value dependent on
the arbitrary minimum-norm convention.

For an estimable u and fixed support use the equal-weight least-squares model
with common per-coordinate variance σ². Let nᵢ be the number of retained observations
(the effective sample size under this model).

```text
cov(a)  = σ² (Lᵀ L)⁺
cov(uᵢ) = (σ² / nᵢ) I₂ + D̄ᵢ cov(a) D̄ᵢᵀ
seᵢ     = sqrt(λmax(cov(uᵢ))) / target pixel size
```

Under independent isotropic errors, the particle mean and the centred contrasts
are uncorrelated. Compute the pseudoinverse action using retained right singular
vectors and inverse squared singular values. Never invert normal equations. A
zero-dimensional origin leaves only the first term. Check the null test **first**.
Use a frozen σ in Å from separate pilots and one Phase 0 limit on seᵢ in pixels.
Recheck on final support. This is a conditional precision estimate. Shared image
errors and data-dependent selection can make it optimistic. Check it against
same-stack truth in Phase 6. No cross-run covariance fitting or resampling.
An uncertain shift goes to fallback. A systematically incompatible symmetry
centre remains a separate model failure.

Apply the correction once using raw R. In C1 the equivalent displacement using B
is P B Qᵀ t for direct and P B Qᵀ J t for mirrored since P J = P. Check against
`ori%map3dshift22d(-t)` in pixel units. Keep shifts in detector axes through a hand
change. Convert back to target pixels once. A source offset (0,0,3) contributes
zero along z and three pixels along x for a first matrix row (0,0,1).

### Alternate and decide which observations agree

1. Seed with the direct frame fits. Fit origins to angularly agreeing anchor
   pairs. For each frame and state discard detector residuals exceeding the larger
   of two pixels and twice the median, then repeat the origin solve. Estimate
   hand and frame quality against independent rows as in §9. For each eligible pose
   form the registered rotation and corrected detector shift.
2. **Proposed Phase 0 radius.** Use d = max(θ/θ₀, ‖Δshift‖/s₀) and require d ≤ 1
   between **every pair** to be averaged. θ is the full minimum angle modulo G or
   the wrapped 2D difference. Start calibration with θ₀ = 10° and s₀ = 2 native
   pixels, capping θ₀ at 0.45 times the shortest nonidentity group rotation.
   These are trial values. Freeze the actual numbers on
   separate same-stack pilots before judged runs. Test just below, at and above each
   boundary. Use only estimable differences and require a reliable absolute output shift.
3. Two observations have equal residuals about their equal-weight mean. Average with
   equal weights only when they pass both bounds. Otherwise select an observed pair.
   For three or more, consider each observation's radius-one neighbourhood, deduplicate
   identical sets and accept only a unique largest set with a strict majority and all
   pairs inside the radius. Reject a chain, a tie or competing inequivalent means.
   This conservative rule can forgo a smaller valid cluster. A singleton never counts
   as agreement. A tied label goes to fallback.
4. Use the equal-weight proper mean Cᵢ = proper(Σⱼ Bᵢⱼ) on the agreeing set,
   including eligible anchor observations. Refit free frames and origins on that
   support, update mates and u, then recheck support and shift precision. Refit the
   anchor frame with the others and turn every frame back by it, so the anchor stays
   the identity; unless it has fewer than six supporting rows, when the frames keep
   their registration to it. Freeze when maximum component changes in Q and t
   fall below 1e−5 and 0.001 pixel respectively. In a planar class of n particles,
   from sweep two, if exactly one row changes membership, use the larger of each
   tolerance and the agreement radius divided by the smallest frame support of the
   sweep (radians, the rotation component bound) or by n (pixels, the origin). Allow 40 updates. Re-evaluate all
   particles once without refitting. Report changed supporting sets relative to the
   previous pass, counting each row once per fit. Membership changes do not veto
   convergence. Stop a required 3D fit if it loses support or fails to converge.
5. **Always fill active rows.** For conflicting or singleton evidence take the observed
   medoid among registered poses of the selected label (minimum sum of d), keeping
   its corrected shift. Break ties by eligible anchor, then project order. If shifts
   are unreliable choose by angle, preferring a reliable measured pair. Keep a usable
   rotation even if only the shift needs initialization. Prefer a valid anchor shift,
   then an estimable registered shift for that label, otherwise zero. Never copy
   an unregistered target pose. With no usable rotation, initialize reproducibly
   from a keyed uniform rotation (uniform in-plane angle in 2D), reduced modulo G,
   using stable row identity, half and a fixed seed. These rows require alignment.
   Every fallback, including a measured singleton, gets `updatecnt=0` (§6).
   Report observed, shift-only and synthetic fallbacks separately. Exclude all from
   subsequent fitting, consensus coverage numerators and quality estimates. Count
   every active row in the denominator and in a separate downstream assessment.

### 2D classes

In each half map each raw source class to the reference class containing the most
shared particles (project 1 for joint, target for fixed labels). Allow several raw
classes to map to one reference. Report ties and weak or merged assignments as
unmatched when dominance fails the frozen margin. Never force a bijection. Vote
within this namespace and use only mapped observations supporting the selected class.
Require one unambiguous anchor frame per requested output class. For fixed labels
with several project 1 subclasses, require a pre-existing reference subclass common
to both halves. Never choose different raw anchors by half population.
Validate direct overlap for every fitted offset. A missing class, fewer than
six shared observations, a failed registration or an unconverged 2D fit retains
the target poses of that class in both halves. Record one reason per class.
Disjoint split subsets without a common anchor cannot determine their relative angle.

If no mapped class vote survives in 2D joint mode, mark the class unassigned
(`class=0`) and keep its target pose active for search. Never substitute the largest class.
In fixed-label mode keep the target class. Keep a separate angular offset and centre
for **each (half, project, raw class)**, including splits. Fit equal-weight circular
means of angle differences and particle angles. Replace P R U by the raw 2×2 passive
`e3` rotation in the corresponding block.
Use the same shift estimability, radius and fallback rules. Test 359°/1°, zero
resultants and antipodes. Write via `e3set`. Reflected 2D images require parity
metadata and cannot be represented by the angle alone. Refuse known reflected inputs.

## 5. Geometry checks only

These calculations cannot establish a gain on repeated alignments of the same images.
An in-memory NumPy 1.26.4 calculation on 2026-12-20 used seed 20261220, 128 random proper
rotations from SVD projection of normal matrices, a common rotation and an aligned-frame
origin of (3, −2, 1.5) pixels. Both hands recovered that offset to within 2 × 10⁻¹⁵ pixels
per component. Reversing the sign left 6.25 pixels RMS. Transposing Q gave 129.7° median
error. **The wrong hand still fitted shifts to roundoff** with a different origin, despite
111.4° median rotation error. Parallel z views gave rank two and indistinguishable hands.

In one additional five-run C1 draw with two mirrored runs, independent matrix noise
(SD 0.05 before projection), per-run source offsets (SD 3 pixels, first zero) and shift
noise (SD 0.25 pixels per axis), 12 unweighted sweeps recovered both mirrors. Median error
went from 3.16° and 0.334 pixels in the first run to 1.52° and 0.156 pixels. One sweep
already gave 1.52° and 0.157 pixels. This checks algebra only. These figures set no
acceptance threshold and do not establish that extra refinement or speedup will pay off.

A second noiseless check (NumPy 1.26.4, seed 20261220) split 128 random poses into states of
96 and 32, swapped their labels in the second run, gave them independent rotations, mirrored
only the smaller state and planted source origins (3, −2, 1.5) and (−1, 2, −0.5) pixels.
After undoing the permutation, fit alternating rows and score the rest. Separate fits
recovered both hands, with maximum held-out rotation error below 4 × 10⁻¹⁴ degrees and
maximum origin component error below 5 × 10⁻¹⁶ pixels. The better pooled least-squares
hand gave a median of 3.6° but RMS of 63.8°. This illustrates why every state needs its own
check. It did not exercise the production matcher or measure OpenMP performance.

**Symmetry check, 2026-12-20.** An independent NumPy/SciPy calculation (seed 20261220)
used 240 noiseless rotations per group, independent random right mates in each of two
projects and a mirrored second project. Fit alternating rows from 12 matched-pose seeds
with four mate/Kabsch passes and score the other 120 rows modulo the group. Compare to
one Kabsch fit on raw representatives given the correct hand, scored modulo the same group.

| Group | Raw fit median error | Best mirrored fit maximum error | Direct branch median error after mate selection |
|---|---:|---:|---:|
| C4 | 5.19° | < 10⁻¹⁰° | 64.80° |
| D2 | 0.00° | < 10⁻¹⁰° | 60.53° |
| D7 | 6.43° | < 10⁻¹⁰° | 52.90° |
| T | 37.14° | < 10⁻¹⁰° | 45.29° |
| O | 41.02° | < 10⁻¹⁰° | 41.54° |
| I | 36.42° | < 10⁻¹⁰° | 30.50° |

The raw fit happened to work for D2 in this draw. The mean operator had rank one for C4
and zero for the other five groups. The seed and pass counts are experiment details.

Repeating the same draw with the constrained search recovered all six mirrored solutions
to below 10⁻¹⁰° maximum held-out error. C4 used the fourth circular moment for each axis
sense. Enumerating compatible axis pairs and removing equivalent frames left **6, 2, 2,
1 and 1** candidates per hand for D2, D7, T, O and I respectively. These are measured
counts in SciPy settings. For O and I the remaining work was hand and particle mate
selection. Check the enumeration independently in SIMPLE's settings. Neither calculation
tests SIMPLE's implementation, noisy symmetry fits or runtime.

**Second review, 2026-12-20.** NumPy 1.26.4, seed 20261220, 1,024 standard-normal
3×3 matrices in draw order, including 535 with negative determinant. Eight cyclic
Jacobi sweeps on K (lexicographic pairs, skip below 10⁻¹⁶ ‖K‖_F) gave a maximum
Frobenius difference of 2.69 × 10⁻¹⁴ from determinant-corrected SVD and a maximum
eigen residual of 3.04 × 10⁻¹⁵. For diag(1,1,−1) the leading gap was zero.
This checks the sign convention and supplies a degeneracy control.

For one anchored parallel pair and two unanchored source singletons (parallel,
sideways), the reduced design had rank zero for axial-only shifts and two for
unrestricted shifts. In both cases ‖D̄ᵢ N‖ was respectively 0, 0 and 1. Only the last
row needed shift fallback. Reproduce both checks in compiled tests.

**Placement review, 2026-12-20.** For C4 take SIMPLE Euler angles (0°,5°,0°)
and (0°,5°,90°). An independent SciPy matrix check using passive rotations
gave identical viewing directions and a full rotation error of 90° for the
identity mate. Right multiplication of the second pose by a passive −90° z turn
gave a 7.0666° direction error and the minimum full rotation error of 7.0699°.
Test that `sym_dists` retains the former choice and the full-pose scan selects
the latter. This is a geometry control, independent of the agreement cutoff.

**Shift precision check.** With NumPy 1.26.4, seed 20261220, 12 particles, three
runs and unit noise variance, cycle the observed run sets {1,2,3}, {1,2}, {2,3},
{3}. Use anchor block zero and draw each observed non-anchor axial block uniformly
in [−0.5,0.5] per coordinate. Repeat with the last origin column zero. At ranks
two and one, the maximum absolute difference between the formula in §4 and
the particle covariance blocks from the full joint design pseudoinverse was
1.34 × 10⁻¹⁵ or less. This checks algebra on fixed support only.

## 6. Library placement and publication

### Placement review before implementation

**Recommendation.** Add one `main/ori/simple_ptcl_consensus.f90` module for
stateless numerical operations and one strategy for the command. Paths below are
under `src/`. No new particle type, library target or import tier.

### Existing owners

**`ori` and `oris`** already provide `get_mat`, `get_2Dshift`, `get_all_asint`,
`set_euler`, `e3set` and `set_shift`. Pack observations once and stay in double
precision during iteration. Use `mirror3d` and `map3dshift22d` as convention checks.
They mutate a record. Avoid round trips through Euler angles inside the fit
(`main/ori/simple_ori.f90:364–380,791–796,1536–1565,1584–1598`).

- Preserve `oris%overlap`. It intersects sets via `ow` and loses row correspondence
  (`simple_oris_neig.f90:134–175`). Swapping two labels preserves both sets but
  exchanges the diagonal and off-diagonal counts. `remap_cls` compacts a single
  field and can deactivate rows (`simple_oris_reshape.f90:83–118`).
- `calc_avg_offset2D/3D` describe one collection. The 3D method bins projections
  and estimates one centre (`simple_oris_transform.f90:142–231`, history `13ce7a034`,
  caller `main/commanders/simple/simple_commanders_volops.f90:139`). It cannot
  eliminate a shared uᵢ across runs or report its uncertainty. Keep that solve in
  the joint estimator. No change to existing centring semantics.
- Use `get_mat(i)` and `get_2Dshift(i)` to fill the packed observation layout.
  `get_all_rmats` allocates a default-real `(n,3,3)` result. Avoid materializing
  it just to transpose and promote it (`simple_oris_getters.f90:212–230,692–702`).

**`sym` owns group geometry.** Reuse construction, `get_sym_rmat`, `apply` and
`rot_to_asym`. Extend `sym` for group-dependent frame constraints and the invariant
displacement basis. Compute these once per declared setting and hand. Keep fitting
and hand selection in the estimator. For repeated scoring use a pure module procedure
in `simple_sym` on the packed operator table returning the best index, trace and
runner-up. It needs no record creation, Euler conversion or mutable cache.

Keep `sym_dists` unchanged. It minimizes direction first and breaks ties by in-plane
distance (`simple_sym.f90:375–456`, caller
`main/refine3D/simple_refine3D_states_controller.f90:900`). The new routine returns
the operator and both leading scores in double precision. The existing insertion
cone computes a single-precision maximum for a Boolean decision. Keep its loop
and callers unchanged. The C4 control in §5 tests the new operation directly.

### Boundaries of the consensus module

Use a small label entry point in `simple_ptcl_consensus` for both state-only and
pose-bearing modes. Extract the nested matcher from
`main/commanders/simple/simple_commanders_project_core.f90:500–596` once.
The inputs are integer label arrays, masks and the reference choice. Compute the
contingency counts, exact state permutation or many-to-one class mapping and
plurality with ties. Return support, mapping, votes and ambiguity. Keep the
no-vote action and half-agreement check in the strategy. The label call requires
no pose data, group construction or fit allocation. Unlike `class_sample_quotas`,
these operations have only a consensus caller today. Keep them off the widely
imported `simple_oris` parent.

The same module offers 3D and 2D fits over one half's packed observations and
fixed label decisions. Keep raw and mapped labels distinct. Return proposed poses,
support, fallback choices, hand, frame and convergence diagnostics. Keep frame and
particle updates private. Their input masks, mates and origin corrections change
together. A separate registration API would expose partially updated results
without a caller that needs them. A one-pass control uses the same estimator with
a sweep limit. No retained scratch or per-thread cache.

The dependency already runs from `simple_sym` to `simple_oris` to `simple_ori`.
A `sym` dummy in the `simple_oris` parent interface would create a cycle. A local
import in a submodule with a numeric interface could avoid that cycle. The stronger
reason for keeping the fit separate is that its inputs span several fields and its
convergence depends on the entire ensemble. The new module can import `simple_sym`
and `simple_linalg` directly. No lower-level owner imports the estimator.

| Phase | Owner | Change |
|---|---|---|
| 1–5 | New `main/ori/simple_ptcl_consensus.f90` | Array-based label comparison, mapping and voting in Phase 1. Add coupled fits and deterministic parallel passes in Phases 2–5. |
| 2–5 | `utils/math/simple_linalg.f90` | Pure `proper_rotation_3x3(H,Q,gap,status)`, private fixed-size quaternion and Jacobi work. Keep generic triangular factor operations here. |
| 2–5 | `main/ori/simple_sym.f90`, `simple_ori_utils.f90` | Group geometry and a double-precision best-mate scan. Reuse single-pose conventions. |
| 5 | `main/class/simple_classaverager_restore.f90`, `main/strategies/parallelization/simple_make_cavgs_strategy.f90` | Protect class sums and class-document populations on marked 2D consensus outputs only. See publication check below. |
| 1–5 | `main/project/simple_ptcl_layout.f90`, `simple_eo_partition.f90`, `simple_sp_project_{core,ptcl,out,io}.f90`, `simple_state_weight_set.f90` | Reuse row and half checks, artifact invalidation and publication. Own the 2D coverage marker and its lifetime. |
| 1–5 | `main/project/simple_binoris.f90`, `simple_sp_project_io.f90` | Optional read-only open for all full project reads. Full reads close the file. Update opens keep write access. |
| 2–5 | `utils/math/simple_rnd.f90` | Dedicated consensus program and fallback draw family, keyed by run seed, half, row, field and ordinal. |
| 5 | `main/strategies/parallelization/simple_refine2D_strategy.f90`, `main/commanders/simple/simple_commanders_solve2D.f90`, `main/project/simple_sp_project{,_core}.f90` | Retire the marker at fresh initialization and replacement. Preserve existing sampling schedules. |
| 1–5 | New `main/strategies/parallelization/simple_ptcl_consensus_strategy.f90` | On the caller's `(params, build)` own project reads, packing, half partition, label decisions, per-state fit calls, validity checks, initialization, reports and single publication. Call the fit outside a team. |
| 1–5 | `main/params/simple_parameters{,_parse,_phases}.f90`, `main/ui/simple/simple_ui_heterogeneity.f90`, `main/exec/simple_exec_project.f90`, `main/commanders/simple/simple_commanders_project_core.f90` | Typed selectors, UI, dispatch and thin entry. Normalize and validate before `params%new` once. No estimator in the commander. Put calibrated workflow constants in `defs/simple_defs_consensus.f90`. |
| 0–6 | Adjacent testers, `main/commanders/test/`, this note and the notes index | Test primitives, integrated workflow and actual command at their respective boundaries. Maintain one evidence record. |
| 1–6 | `docs/algorithms/heterogeneity_analysis/` and `AI_notes/policies/heterogeneity/` from repository root | Rename the user entry with Phase 1. Record scientific behavior, compatibility changes and limitations as each mode ships. |

**Placement gates.** Before implementation verify the caller list and imports.
Run `scripts/simple_check.py import_tiers` and check module cycles. Test label
operations and fits in an adjacent `simple_ptcl_consensus_tester` through the existing
orientation suite. Test geometry in `simple_sym_tester`.
Require a swapped-label control, a case where the direction and full-rotation
criteria select different mates, unchanged existing callers and a fit on arrays
without project files, parameters or a builder. No new umbrella or frozen exception.

`qr_solve` returns only x (`utils/math/simple_linalg.f90:831–861`). Use existing
`svdcmp` on the compact origin factor outside the team for the right null basis.
Check the reduction against a dense oracle. Reuse `simple_map_reduce` for blocks
and `simple_rnd:rnd_keyed` for initialization. If needed, factor the rotation from
three uniforms out of `simple_ori_utils:rnd_romat` while preserving draw order
and fixed-seed identity. Leave the nanoparticle search and generic SVD untouched.

### Publication

Probe entity users before renaming, search literal spellings across scripts, NICE,
help and docs and update routing, diagnostics and normal stop together. Keep
Heterogeneity Analysis membership. Preserve the legacy state report filename
`ptcl3D_state_consensus.txt`. Publish one agreed mapping and relative hand per
state and project, with separate half support, margins, Q and t diagnostics.
On disagreement identify the run, label or frame and the conflicting decisions
in the failure diagnostic only.

**Selection and pose coverage.** Apply the following rules before the single write.

| Case | Active after voting | Pose coverage and immediate contribution |
|---|---|---|
| Target excluded or unanimously rejected in 3D voting | No | No contribution. Write both states as zero. `prune=yes` in state-only may remove these rows. |
| State-only with positive votes | Yes | Labels only. Preserve pose history. No new claim of pose coverage. |
| Accepted orientation and shift in a pose mode | Yes | `updatecnt=1`, contributes to the initial reconstruction or class sum. |
| Any fallback, including an observed medoid, singleton, uncertain shift or synthetic seed | Yes | `updatecnt=0`, available to search and excluded from initial sums. |

For pose modes clear `sampled` on the fitted field and call
`oris%set_updatecnt(1, consensus_indices)` once. This resets all other counts to zero
(`main/ori/simple_oris_sampling.f90:828–840`). Count the accepted consensus as one
pose update. Carry no previous sampling round, iteration count or correlation into
this new solution. Keep the other field's pose history unchanged. On reuse as a
source, a fallback may supply an active state vote but never pose evidence until
updated. Require positive accepted support in each required 3D state and half.
Unsupported 2D classes retain poses but contribute no initial class sum. In particular, an all-fallback project must fail.

**3D.** `sample4rec` uses positive counts only when at least one active row in
the complete project has a positive count. Otherwise it includes all active rows.
Clearing `sampled` prevents replay of a stale fractional sample. Test ordinary
`reconstruct3D` on the reread target, including partitions with only fallbacks.
Also test state-only voting on an already partially updated target. If removing
the last covered active row would admit remaining uncovered rows through the
all-zero rule, refuse that output. Never convert a rejection into a positive vote.

**2D.** `make_cavgs` currently selects by state and passes no `updated_only` flag.
`cavger_gen2Dclassdoc` also counts active rows regardless of coverage
(`main/class/simple_classaverager_restore.f90:60–109,145–156,459–474`).
An update counter alone cannot protect this path. The Phase 5 proposal records
this coverage convention through the project owner's `projinfo`
on pose output. For that field only, use the existing `updated_only` mechanism
and the same eligibility rule for the class document in shared and distributed
restoration, including `simple_cavgassemble_strategy.f90:97`. Preserve target
classes in fixed-label mode. Retire the marker when
that solution is replaced or a fresh search resets its history. Verify the marker
survives a project copy, and unaffected projects retain their current behavior.
Do not release 2D output until reconstruction of the class sums proves exclusion.

One owner reads each input and updates the target once. Audit stale registrations
even in state-only mode (§9). Stage reports and use the project owner's replacement
operation. Check collisions before `params%new` can copy a project. Test actual job
history writes and report failures. No source changes or success marker on failure.
A project rename alone cannot commit multiple files atomically.

Use `ptcl_consensus` for new report names. Include group setting and order,
origin convention and rank, uncertainty, residual quantiles and convergence. For each
particle include original and applied labels, votes, support, pose, spread, shift
estimability and fallback reason. Report coverage by half and state/class.
Use existing particle slots. The proposed 2D marker belongs to project metadata.

Follow the [layering policy](../../policies/layering_and_project_ownership_policy.md),
[stack policy](../../policies/project_stack_indexing_policy.md) and
[test policy](../../policies/test_environment_policy.md). No changes to solve/refine
schedules, docking, image formats, generated files by hand or CTest process count.

## 7. OpenMP and performance

Use one team. Split stable row lists into contiguous blocks with `split_nobjs_even`,
independent of `nthr`. Interleave blocks of large groups deterministically. Use
`schedule(static)`, explicit private locals and one writer per row. A single large state
can occupy the team. Within a half, perform the following passes.

- Read serially and pack numeric observations in project order. Cache group operators
  once per invocation. Count overlap in parallel, merge integer counts, resolve maps
  once and vote per row.
- Score both hands and frame candidates on common rows. Form Cᵀ A Q once per candidate
  and observation, scan nine-term traces, form only the winning B. At fixed frames this
  is O(observations × group order). Time the pairwise agreement check separately,
  up to O(runs² × group order) per particle for pair distances. Avoid expanded mate
  tables and a particle-by-run-by-run store.
- Accumulate cross-products and centred origin factors in fixed
  blocks. Merge in ascending block order using bounded batches. Reduce the least-squares
  design to a small triangular factor without forming ill-conditioned normal equations.
  Solve outside the team. Budget quadratic factor storage in the number of free
  coordinates per group. Do not retain buffers between calls.
- Freeze transforms for the particle pass. Update mates, support, means, shifts and
  residuals. Barrier before refitting. Collect status by block, report the first error
  in stable order outside the region. No logging, project I/O, nested teams, LAPACK
  calls or per-particle allocation in the team. Keep reductions independent of team size.

At 1 and forced 2 and 4 threads verify observed team size and bitwise agreement of
scientific fields, flags, transforms, diagnostics and iterations on one machine/build.
Exclude timing and job metadata. Include tails, a dominant state, many small classes,
more than five runs and failed fit status.

**Small benchmark.** Proposed budget is one representative symmetric five-run case
near 100,000 particles, one thread versus one production team, six interleaved repeats
each. Freeze the workload, team size and noise bands from a Phase 0 repeatability
pilot. Record environment, observed threads, peak memory and times for I/O, packing,
mapping, candidate search, origin solve, particle sweeps, reporting and total.
Require combined compute time to improve beyond repeat variation and total elapsed
time to show **no slowdown beyond that variation**. Report serial I/O fraction.
An optional million-particle I stress test checks memory and operator scans.
No extrapolation to whole-command speed from kernel timings.

## 8. Implementation phases and acceptance

| Phase | Deliverable | Checkable exit |
|---|---|---|
| 0 | Before-profile, interfaces and calibration | Verify §6 ownership and dependencies. Record Release/Debug builds and fast gate. Run `prg=ptcl3D_state_consensus` twice on copies at one thread, including ties, no votes, exclusions, explicit/inferred bounds, permutations and both prune paths. Dry-run base against itself. Freeze dataset manifests, seeds, folds, tolerances, agreement radius, σ, the shift precision limit, support and coverage floors, fallback criteria, performance margins and artifact matrix. |
| 1 | Command rename and shared label path | Help and dispatch work. Old spelling fails. Require byte-identical state arrays and legacy report after volatile exclusions, including zero votes and both prune paths. Warn on ambiguous pooled matches. Refuse bad rows and invalid labels. Check stale outputs, both fields and unchanged sources. |
| 2 | Symmetry-first primitives | Begin with C4 and D2. Verify angles, proper projection and degeneracies against external oracles, mirrored frames, right mates, axial offsets, rank-deficient and ill-conditioned but usable shifts. Check distinct C4 mate choices (§5) and fixed-support covariance against a dense design. Plant transposition, sign and left-mate faults. |
| 3 | Single-state CLI and parallel passes | C3 and D2 projects, two and five runs, no maps. Check radius boundaries, equal means, reread counters, exact reconstruction contributors, fallback search eligibility and all-fallback refusal. Test projection round trips and half/thread isolation. Cover C2, D7, T, O and I, then C1 as a regression control before enabling those groups. |
| 4 | Symmetric multi-state only | Common C4 and D2 ensembles separately. Swap labels, flip only the minority hand and vary allowed frames by state. Recover independent fits. Stop for an opposite hand in one half or weak direct overlap. Require identical 3D state votes and `ptcl2D` copies for `state` and `joint`. Repeat half and thread checks. |
| 5 | 2D only | Check splits, ambiguous merges, conflicting half maps, wrap, shifts and stale classes. Verify fallback exclusion from actual sums and class counts, marker retirement, unchanged unmarked projects and half/thread isolation. |
| 6 | Scientific and scaling report | Compare anchor, typical input, one symmetry-aware pass and alternating fits on held-out rows of actual different-seed runs. Report every state and half, fallback fractions, downstream accuracy, timings and peak memory. |

### What can establish a gain

For each scenario generate **one** simulated stack with fixed truth, particle noise
and half assignments. Use actual SIMPLE optimizations with distinct, recorded,
verified effective seeds on those very images. Start with `simulated_workflow
suite=6vxx` (C3) and `suite=1jxy` (D2), see
`src/main/commanders/test/simple_commanders_test_highlevel_workflow.f90:155–169`.
For multi-state extend `state_fixture` with distinguishable volumes of the same group.
The compositional fixture mixes D2, C1 and C2 and identical D2 states cannot test
discrimination (`src/main/commanders/test/simple_test_state_fixture.f90:365–391`).
Use matched seeded 2D solutions for the class test. Missing full runs leave the gain
unverified. Neither transformed copies nor independent matrix noise qualify.

- Use disjoint calibration and judged seed sets. Proposed budget is 20 paired ensembles
  per judged noisy scenario. Use nonoverlapping run sets for independent seed repeats,
  nesting two-run comparisons within the same ensemble when applicable. Treat the seed
  ensemble as the comparison unit. Conclusions are conditional on the stack. Measure
  cross-run error correlations, common failures and rates of wrong views, 180° in-plane
  flips, near-symmetry confusion and state swaps. Include targeted fault injections
  separately. Two-run evaluation tests the radius and fallback.
- Use deterministic particle folds within each half. Learn correspondence and frames on
  training rows. Score candidate hands on separate common validation rows against the
  anchor or a reference excluding the candidate. Apply frozen fits to untouched test
  rows, using only each row's observations. Align to truth on training rows by half
  and state. Repeat with a different anchor, removing the common coordinate change.
- Freeze primary endpoints, practical margins and a paired uncertainty rule from
  pilot variability before evaluation. Compare median and tail full-angle errors
  modulo G and corrected shift errors, state accuracy, minority recall and map
  agreement with truth. Report consensus-only metrics at identical coverage and the
  separate all-active-row outcome, including initialized rows. Record unanimous
  rejections against truth separately so selection loss remains visible. Require a gain beyond
  paired variation over the anchor and typical input without material regression in
  any state, coverage or downstream endpoints. Report smaller studies as exploratory.
  Claim an advantage over one pass or both-hand docking only if measured separately
  on matched inputs, including separate map generation and I/O costs.

### Gates

Check operator order and conjugacy in SIMPLE precision. Replace any R by R g and
require invariant labels, hand, support, shifts and reconstructed projections. Use
`unit_ori suite=symmetry`, `sym_pair_pose_error`, `carry_pose` and rendered projections
as independent controls. Test poles, asymmetric-unit boundaries, axis reversals,
D2 permutations, wrong group, incompatible centres, true asymmetric features and
ambiguous hand. Release only groups that pass. Perturb either half while preserving the
discrete decisions. Require byte-identical estimates in the untouched half including
votes, frames, support, stopping, fallbacks and half maps under fixed reconstruction.
Then change only one half's permutation, hand or class map and require refusal before
publication, with no alteration of either local fit.

Run `scripts/check_tree.sh`, `./recompile.sh`, affected Debug and Release suites
(`unit_numerics`, `unit_ori`, `unit_project`, `unit_single`, `unit_ui`, class restoration
and truth suites), the named simulations, `state_fixture` and `multistate_workflows
suite=states` as applicable. Exercise the command itself. Extend existing suites.
Show planted faults fail. Stop for review if the baseline fails its own rule, a
threshold needs changing or a scope or ownership boundary changes. Keep half isolation,
source integrity, forced-team, truth and failure-path gates mandatory. Collect real
symmetric project examples and 2D repeats for maintainer review before any default
change. Keep local paths in the checkout note.

## 9. Critical review before implementation

**2026-12-20.** The release decisions are incorporated in §2. The remaining risks
require tests. Locations below refer to `src/main/` at `c0b0a4299`.

**Compatibility.** `commanders/simple/simple_commanders_project_core.f90:449–469,487–497,573–605`
currently checks counts, masks out-of-range labels and writes zero on no votes.
`apply_consensus` copies to an equally sized 2D field. Retain the shared copy and
tie policy and preserve zero on unanimous rejection. Require identical `state` and
3D `joint` labels even when positive votes lack poses. State-only may leave target
poses inconsistent with changed states. Report that it supplies labels alone.

**Independence.** The agreement check is a joint publication decision. Neither
half contributes parameters or selects the other's estimates. A pass cannot certify
that upstream inputs used independent references. Test independent fits and the
veto separately (§8). Record refusal rates alongside accuracy to expose selection
effects. Never use the opposite half to resolve a margin failure.

**Downstream row integrity.** For three active rows with a fallback in the middle,
require `updatecnt=[1,0,1]` and `sampled=0` after reread. Verify rows 1 and 3
alone enter the initial 3D map. On independent copies verify the missing-update
sampler selects row 2 and a full search selects all three. Perturb the fallback
rotation and shift and require an unchanged initial map. Test all updates zero,
a partition with no updates, a stale positive `sampled` round, class sums and
populations, state filtering and 3D consensus reused as a source.

The 3D consumer is `strategies/parallelization/simple_rec3D_strategy.f90:223–247`.
See `ori/simple_oris_sampling.f90:13–43,105–138,583–605` and the existing
`simple_oris_tester:test_sample4rec_global_coverage` (history `4a2f58483`).
This is initial coverage. The counters also drive subsequent sampling.
`strategies/search/simple_matcher_smpl_and_lplims.f90:398–439` can reset history
at fresh search startup. Verify actual recovery by a full search without promising
every fractional or local search will recover a synthetic seed. Test the fresh
2D and 3D paths and distinguish sampling from a completed update. Do not fabricate
a correlation. The existing delete helpers in `ori/simple_ori.f90:253–311` alone
leave other history intact.

Before wiring publication, freeze a per-mode field and artifact table with keep, clear or
regenerate for each item. Gate it on a project read back through the production consumers.

- Verify exact contributor indices per state and half, including the mixed-count fixture.
  Verify `sample4rec` and actual hard-label reconstruction. Do not infer coverage from
  `sp_project%count_state_gt_zero`, which counts 2D selection
  (`project/simple_sp_project_ptcl.f90:774–803`). Refuse conflicting selection masks until
  the intended output rows can be represented consistently.
- Clear obsolete maps and FSCs for **all prior states**, including dropped ones, and remove
  invalid state weight registrations separately (`project/simple_sp_project_out.f90:105–122,
  262–270`). Audit shared masks, priors, sigma and restart references independently.
  `refine3D/simple_refine3D_states_controller.f90:400–424,577–637` requires contiguous
  populated labels and can reuse existing volumes based on file and geometry checks.
  Verify reconstruction is selected when the old maps have compatible dimensions.
- For 2D check the class namespace, inactive rows, class records and average/FRC references.
  `ori/simple_oris_getters.f90:360–369` includes inactive labels in the maximum used by
  `strategies/parallelization/simple_make_cavgs_strategy.f90:193–215,286–296`.
  Require fresh `make_cavgs` to restore the intended class populations without stale classes.
  Never pass a changed `ptcl2D` class assignment through old `cls3D` poses
  (`project/simple_sp_project_ptcl.f90:168–209`).

**Observation validity and correspondence.** The row owner already exists in
`project/simple_sp_project_ptcl.f90:694–737` (history `d416d2898`, production caller
`commanders/simple/simple_commanders_refine3D.f90:710`). It compares stack strings and
indices. Add count, uniqueness, geometry and half checks around it. Reject the same file
listed through aliases and flag identical copies as correlated evidence. Independent
optimization runs on the same images do not constitute independent image data.

A non-virgin field proves only that *some* row passed the angle/correlation heuristic
(`project/simple_sp_project_ptcl.f90:660–692`, `ori/simple_ori.f90:1041–1053`).
Treat partially updated search runs separately from completed or imported poses with reset
counters. Require positive update coverage for partial runs. For reset counters require
credible field provenance and valid assigned labels. Test a legitimate identity pose, a
never-searched active row, an imported alignment and a completely blank field. If provenance
cannot distinguish missing poses from valid zeros, report that limitation explicitly.

**A label match can be unique and still wrong.** For overlap counts
`[[980,10],[10,0]]` a maximum-agreement permutation scores 980/1000 and assigns the
minority state with zero shared images. Require positive support, overlap in both directions
and a margin against competing assignments for each occupied label. Ignore permutations
that differ only on empty labels. Test sparse labels, a missing state, split/merged 2D
classes and a poor first run. Freeze a deterministic assignment and unmatched-class rule
in Phase 0. Reject a collapsed or gapped requested state set before publication.
Require direct label evidence to the chosen label reference before fitting poses.

**Self-scoring and ambiguous means.** Independent NumPy 1.26.4 and SciPy 1.16.3
checks (seed 20261220) give negative controls. For 4,096 unrelated random poses,
including a candidate in its own two-pose reference cut the apparent median error
from 133.73° to 66.87°. Require agreement beyond a shuffled-row control. C4 poses
at 0° and 45° admit inequivalent means at ±22.5° with equal squared chordal loss
0.608964. A well-conditioned local mean cannot establish unique agreement.

**Preferred views.** For 96 nearly parallel views with rotation-vector components
of SD 0.1° and independent shift-difference noise of SD 0.25 pixels the full-rank
design still gave a linearized depth SD of 11.13 pixels. This alone says little about
the written shift. Test the uncertainty propagation and null examples in §§4–5,
including loss of the last anchor observation after the agreement test.

**Publication.** `params/simple_parameters_phases.f90:125–155` can copy before data
validation. `project/simple_sp_project_io.f90:1065–1103` replaces one project file.
`production/simple_exec.f90:71` at repository root then invokes
`strategies/parallelization/simple_exec_helpers.f90:183–199` for job metadata.
Test reused directories, failed validation, report-write failure and unchanged inputs.

## Progress

2026-12-20 — Source, production callers and history reviewed. Algebra checked in memory.
Implementation and Phase 0 have not started. Append dated evidence and any changed decisions
here. Close with findings, changes, delegated choices, deviations, baseline comparisons and
remaining evidence in this record.

2026-12-20 — Decisions 1 and 5 revised and decision 8 added following maintainer review.
`ptcl_consensus` replaces the earlier naming proposal. Independent frames are part of the
first multi-state release. Added the mixed-hand calculation and OpenMP design. No Fortran
implementation, production rename or scaling measurement yet.

2026-12-20 — Added decisions 9–10 and replaced the symmetry outline with frame constraints,
mate selection throughout the fit, allowed origin shifts and group-specific gates. The
synthetic check above is independent of SIMPLE. The common-group input contract is proposed.

2026-12-20 — Common `pgrp` confirmed for all projects and states, superseding the provisional
wording above. Critical review recorded in section 9. Checked the row owner, reconstruction
selection, map reuse, class restoration and project writer. Added in-memory counterexamples
and corrected the mirror composition rule. The three release decisions were open at that review.

2026-12-20 — Decision 11 and revised decision 6 follow the maintainer's ruling. Symmetric
projects lead the numerical, end-to-end and multi-state gates. C1 moves to regression
coverage. Gradient refinement is outside this implementation run.

2026-12-20 — Second review supersedes earlier pooled fitting and deferred optimizer
proposals. Adopted separate halves, direct anchor fits, a radius before averaging,
per-shift uncertainty, fixed-size Horn projection, split-aware 2D mapping and a
compute scaling gate. Under delegation chose stricter state validation with shared
state writes and explicit fallback for every active row. Added the library placement
review in §6. Only the in-memory checks in §5 and source review have run. No production
implementation, benchmark, FSC validation or accuracy claim.

2026-12-20 — Library placement reviewed against the classes, submodules and callers.
The previous three-module proposal was reduced to one estimator. Collection
comparisons were the proposed home of the label code at this review. Keep the coupled fit together
and expose only the complete estimator to the strategy. Recorded a C4 counterexample
to reusing the direction-first metric. No production changes.

2026-12-20 — Publication review supersedes the earlier no-vote fallback and
collection placement. Preserve unanimous rejection. Encode coverage for positive
rows and verify initial reconstruction excludes every fallback. Added a proposed
2D restoration safeguard because the current offline reader ignores those counts.
Require independent halves to agree on discrete decisions. Keep the trace scan
local to symmetry, use equal weights and a conditional shift error, and place plain
label operations alongside the estimator. Verified the consumers in source and
checked the precision formula in memory. That review preceded implementation.

2026-12-20 — Implemented the command, strategy, estimator, symmetry and Horn
primitives, coverage tracking, shared-average detection and user documentation.
Added post-fit project and particle comparisons. Exercised all modes, including five real D2 solutions. The review corrections cover
frozen convergence, partial 2D failures, symmetry limits, robust origin seeding,
retained class-zero poses, scoped draws and compatibility without common halves.
See the evidence below for the independent checks and remaining work.

The CLI now uses project 1 as the default target. The strategy resolves
the table once and passes its paths to the fit.

**Delegated choice on frame registration.** After the maintainer asked to
remove `frame_scope`, Codex removed the shared-frame option and retained
independent rotation, hand and origin fits for each 3D state. The command
test mirrors only the second state.

The follow-up review moved the real command fixture from the fast project
suite to the high-level multi-state assignment test. State-only matching uses
the same pooled permutation with and without halves. A one-row change in a
small planar class can use a class-size-dependent convergence tolerance.
The project medoid now uses distances to other projects to avoid self-scoring.

**Maintainer ruling on the default.** The maintainer explicitly selected
`consensus=joint`. The parameter declaration, strategy and UI use
`DEFAULT_CONSENSUS` in `simple_defs_consensus`. The command test inferred two states
and rejected an explicit count of one. On the five D2 projects, omitting
`consensus` and selecting `joint` produced identical CSV files and the same
vote report apart from the output path.

The follow-up UI review removed the program-specific parser exception.
The strategy enforces the 3D symmetry requirement. State-only voting hides
the point group in the UI and needs no symmetry on the command line.

The maintainer selected fitted-consensus deviations as the primary run
and pooled statistics and deferred leave-one-out fitting. The project and
particle reports label the reference explicitly and leave unavailable
measurements blank. The original pairwise medoid selection is unchanged.
The maintainer also requested an independent comparison routine so test
cases can reuse an established consensus across candidate developments.

2026-12-21 — At the maintainer's request, 3D pose fits publish a stored
reference and `ptcl_consensus_report` scores a later run against it. See
[stored reference](#stored-reference-and-ptcl_consensus_report).

2026-12-21 — Twenty C1 runs stopped with "Particle consensus did not converge".
Each sweep now refits the anchor frame too and the planar one-row tolerance divides
by the frame support. See [convergence with many projects](#convergence-with-many-projects).

## Implementation and validation

2026-12-20. The production entry is `simple_exec prg=ptcl_consensus`. The standard
command path and the single estimator described in §6 are in place. The registered
`unit_ori` suite includes `suite=ptcl_consensus`. The details below supersede
the provisional settings in the design.

- Solve each half against the first project. Compare the label decisions and hands
  before publication. A frame needs six common observations, median error at most
  the group limit below and a 1° advantage on each of two alternating subsets. Discrete symmetry
  groups select among the allowed frame representatives. C1, axial twist and
  in-plane frames also refit continuously. Once the two subsets agree, fit the
  winning branch again on all shared measurements of that half before seeding
  origins, applying the agreement gate or scoring a fixed reference. The two
  branch scores in the frame report are still validation scores. For hand 1 the reported matrix acts on
  the right of `diag(-1,-1,1) R`, absorbing the constant proper factor in §4.
- Use a unique, strict-majority neighbourhood with at least two observations and
  check every pair in it. Use equal weights. The angular radius is the smaller
  of 10° and 45% of the shortest nonidentity turn, with 2 pixels for shifts.
  The conditional error model uses 0.25 pixel per observation and a 1 pixel
  bound on the worst principal standard error. Check null directions after
  projection onto the written shift. The compact QR factor uses a serial SVD.
  The rotation projection uses fixed-size Horn and Jacobi operations.
- The 2D match needs a strict majority of coassigned images. Report a shared
  registered class stack in any mode. In 2D reject pairs whose classes, rotation
  matrices and shifts coincide on every common usable row (absolute tolerance
  1e-7 on matrix and shift components). This detects an inherited solution even
  across renamed stacks or different selections. A shared stack by itself cannot
  establish that the fitted poses coincide. In 3D compare the same measured
  components after mapping state labels, before registration. Reject duplicate
  solutions even under a state permutation. Log shared solve3D run identifiers
  without inferring identity from provenance alone. This check cannot establish that two
  slightly different solutions came from independent searches.
- Particle status 1 is a supported mean, 2 a measured fallback, 3 an uncertain
  translation, 4 a search seed and 5 a retained target pose after class failure.
  Only status 1 receives update count one. Publish only when some pose is supported.
  The 2D marker protects initial class sums and populations. Fresh solve2D and
  refine2D resets retire it. Class-zero rows keep e3 and shifts and have no fit row. Inputs
  with no update history use the existing per-row search heuristic, so an identity
  pose with no score or update cannot be distinguished from an untouched row.
  A project with positive counts can support a true identity pose.
- The state-only and 3D joint modes share the same
  vote and the original report layout. Only 3D state voting permits pruning.
  Full project reads now use a read-only file handle.
- The stored point group has three characters. Reject orders exceeding two
  digits in validation and prevent truncation on direct construction.
- Preflight all seven reserved report names against nonregular destinations
  and aliases of the projects or table. Stage the project beside its destination.
  Save earlier reports, check each replacement and retire obsolete names before
  replacing the project last. A failed replacement rolls back the report set.
  Each rename is atomic. A crash can still interrupt the sequence across files.

### Frame limits and Phase 0 check

For a uniformly random 3D rotation the angular CDF at θ radians is
(θ − sin θ)/π ≤ θ³/(6π). A union bound over the g symmetry operators gives
the frame limit min(π/6, (6π × 0.05 / g)^(1/3)). A separate
SciPy run with 100,000 random rotations, seed 3489, measured the following
fractions inside the frame limit. This checks random unrelated orientations
only. It does not calibrate fit accuracy or the probability of selecting a
wrong fitted frame. The planar fit retains its own 30° ceiling.

| Group | Limit in degrees | Fraction |
| --- | ---: | ---: |
| C1 | 30 | 0.00760 |
| C4 | 30 | 0.03008 |
| D7 | 23.31 | 0.04973 |
| T | 24.54 | 0.04919 |
| O | 19.47 | 0.04998 |
| I | 14.35 | 0.04912 |

### Post-fit comparisons

After both halves pass, register the measured same-state observations, including
disagreements. Compare full rotations modulo the common group. Use atan2 of
the skew magnitude and trace minus one at the closest mate for small angles.
The medoid minimizes mean angle to all other runs over supported rows
common to every run. The project score column is `mean_to_other_projects_deg`.
For each pair add the same distance to each endpoint and divide each project
sum by the common row count and the number of other runs. Two runs always tie.
The fitted pose never enters the pairwise distance. Its acceptance determines
eligibility. Break ties within 1e−5 degree in table order. Selection never
affects a fit. Without common rows the medoid is zero and its scores are blank.

Independently, score every registered, valid same-state observation against
the accepted fitted rotation, including the medoid and outliers. In
`consensus_projects.csv` row zero pools all such angles, weighted by observation.
In `consensus_angles.csv` the same summaries apply per particle. Both report
count, mean, median, RMS, 95th percentile, maximum and count above 10°.
The fixed reporting threshold does not affect the agreement radius.
Individual medoid deviations remain available even on fallback rows in
separate columns. Write unavailable angles as empty CSV fields. These are
in-sample residuals and can underestimate the error relative to truth.

`consensus_consistency.csv` orders positive rows by decreasing RMS over all
available unordered pairs, then row number. Rank zero means fewer than two
measured poses. Record the stack and image, half, state, pose status, counts,
mean, maximum and the worst project pair. Counts can vary between particles.
No artificial search seeds enter either comparison. Each particle computes
pair statistics locally with O(runs² × group order) work and no retained pair
matrix. These are repeatability measures on the same images.

### Fixed-reference comparisons for tests

Build the reference once with `ptcl_consensus` from baseline restarts and
keep the candidate out of that table. In the test harness, verify the two
projects describe the same images in the same order with `ptcl_rows_match`.
Pass the two `os_ptcl3D` fields and the common initialized `sym` to the
library. No command setup, project writes or consensus refit are needed.

```fortran
use simple_ptcl_consensus, only: compare_orientations
use simple_defs_consensus, only: orientation_comparison
type(orientation_comparison) :: comparison
character(len=256) :: msg
call compare_orientations(baseline%os_ptcl3D, candidate%os_ptcl3D, group, comparison, msg)
```

Require empty `msg` before using the result. The routine checks row counts,
stack and image indices and halves on jointly active particles. It solves
the state permutation separately in each half and registers the candidate
to the fixed reference for each state and half. Each comparison needs
six or more usable pairs per state and half. Missing overlap, unresolved
registration or inconsistent hands or permutations fail the comparison.
Both inputs are read-only. A candidate can change its own frame and hand,
but cannot change any reference pose. The comparison concerns full rotations
of corresponding particles, not a histogram of viewing directions.

`state_map` maps raw candidate labels to reference labels. `frames(half,state)`
stores each fitted transform. `angles` follows input row order, in degrees,
with negative entries for unscored rows. Use `summary%n` to check coverage
before comparing `mean`, `median`, `rms`, `p95`, `maximum` and `n_gt_10`.
Include measured outliers. Exclude rejected, missing, unupdated and
state-mismatched rows using the same measurement rules as the command.
For comparisons across candidates with different coverage, take the
intersection of nonnegative entries and call `deviation_stats` on each
packed vector. Never let dropping difficult rows count as an improvement.

### Stored reference and `ptcl_consensus_report`

2026-12-21, on `3f7c4ebcd`. Maintainer request: a minimal text file of the
consensus to keep in the repository for validation workflows, and a command
that tells how far a completed project on the same particles is from it.

**The file.** A 3D `pose` or `joint` fit publishes `consensus_reference.txt`
with the other reports (`REPORTS` in the strategy, so an in-place `state` or
2D run retires it and a failed publication restores it). Format 1:

```text
# ptcl_consensus reference
# format=1
# pgrp=d2
# consensus=joint
# nprojects=5
# nptcls=5513
# box=...
# smpd=...            6 decimals
# images=<int64>      ptcl_image_digest of the target's ptcl3D rows
# source_images=<int64>  a dataset package's only: the digest of the selected rows it was copied from
# active=4825         rows with a positive consensus state
# supported=4793      data rows that follow
particle,half,state,e1,e2,e3,x,y
```

One row per particle with `POSE_ACCEPTED` and a positive consensus state:
project row, `eo`, consensus state, the written Euler angles to 1e-4 degree
and the shift to 1e-3 pixel (`fmt_dec`). Fallback rows are omitted, as the
fixed-reference plan above asks; `active` keeps their number. About 45 bytes
per row. The writer and the reader are `simple_ptcl_consensus_reference`
(`src/main/project/`), the one owner of the format.

`ptcl_image_digest` (in `simple_ptcl_layout`, beside `ptcl_layout_digest`)
hashes, per row, the stack file name without its directory and `indstk`, under
a fixed lineage. Unlike the layout digest it has no project name or path, so
the file stays valid for a copied project or data moved to another machine.
It does not detect a renamed stack file holding the same images.

The reader binds the file to the project's rows when the counts and `images`
agree; otherwise, when the file has `source_images`, to the project's selected
rows (`ptcl2D` state > 0) in order, when their count is `nptcls` and their image
digest (`ptcl_image_digest(..., rows)`) is `source_images`: file row k is the
k-th selected project row, the deselected rows state 0. It refuses, with a
message and no partial field: an unknown format,
an incomplete header, neither binding (another particle count, another image
digest or a zero digest; with `source_images` one message for both), another box or a pixel size beyond `SAMPLING_TOL`, rows that do not
increase within the project, an invalid half or state, and a row count that
differs from `supported` (a truncated file). It returns a `ptcl3D`-like `oris`
over the project's rows: listed rows carry state, half, pose and `updatecnt=1`,
all others state 0; `stkind` and `indstk` are copied from the project after the
digest has matched.

**The comparison.** `compare_orientations` is unchanged in what it scores. It
now also returns `outcome(:)` per row: 0 outside the reference set (no
reference state or measured reference pose), `COMPARE_SCORED`,
`COMPARE_UNMEASURED` (same state, no measured candidate pose),
`COMPARE_RELABELLED` (the candidate's mapped state differs) and
`COMPARE_REJECTED` (candidate state 0). The four codes partition the reference
set, which is the coverage denominator of the plan above.

**The command.** `simple_exec prg=ptcl_consensus_report projfile=<run>
infile=<consensus_reference.txt>` (`run_ptcl_consensus_report` and
`consensus_report_exec` in `simple_ptcl_consensus_strategy`, the thin
`commander_ptcl_consensus_report`, Heterogeneity Analysis). It reads the file,
builds the group from its `pgrp`, calls `compare_orientations` with the
project's `ptcl3D` field and writes `consensus_agreement.csv` (one row per
reference state with the candidate's label and hand, then state 0 for all:
`reference_n`, `unmeasured_n`, `relabelled_n`, `rejected_n`,
`within_10_deg_n`, `within_10_deg_fraction` over all reference poses, and the
angle summary of the scored rows) and `consensus_agreement_particles.csv`.
The project is read only: the name holds `report`, so
`update_job_descriptions_in_project` appends no job description; the UI has
`sp_required=.false.`, so `mkdir=yes` (the run routine's default) makes a run
directory without copying the project.

**Choices made without a ruling.** A separate program rather than a fourth
`consensus=` mode (it reads one project and no table). The existing key
`infile` for the file, no new parameter. Rotations only: the shift error needs
an origin fit per state and half for Cn and C1 (`solve_origins` on a two-run
problem) and is left open. No reference for 2D fits, since the comparison is
3D. Euler angles to 1e-4 degree match the single precision of the project at
360 degrees.

**Evidence.** Linux (RHEL 8, gfortran 15.2.1), incremental Release build and
install: static gate 21 of 21 checks, 15 of 15 fast CTest entries. The tree
also held another session's uncommitted diagnostic edits to `fit_consensus`,
which these runs included.

- `unit_ori` (1,499 assertions, reverse order) with `suite=ptcl_consensus`
  checking the outcome of an excluded, an unmeasured, a relabelled and a
  rejected row, and that coverage keeps the last two.
- `unit_project` (3,347 assertions, reverse order) with the new
  `suite=consensus_reference` (19 checks): round trip within the written
  precision on 41 rows over two stacks, moved stack directories accepted,
  another stack file, two exchanged images and another pixel size refused, a
  truncated file refused, the source project scored at under 3e-4 degree.
  With the image comparison removed from the reader, the two image refusals
  failed.
- `multistate_workflows suite=ptcl_consensus nthr=1` passes. A planted 4 degree
  expectation failed only that check and printed the report of the second run:
  reference state 1 is its state 2 (direct), state 2 its state 1 (mirrored),
  48 of 48 reference poses scored, mean 2.99999 and maximum 3.00005 degrees, as
  the fixture's 6 degree split predicts. The target scores under 1e-3 degree, a
  project naming another stack file is refused, and the scored project is
  byte-identical afterwards. The fixture's rows are 43 bytes.
- Not run: the five D2 projects (not on this machine), macOS, a Debug build.

**Open.** Shift error against the reference after the origin fit. A report
over a `pgrp_start` stage that differs from the reference group (the
mixed-symmetry item above).

### Dataset package (`package_dir`)

**Built, 2026-12-22**, on `0e5d81669` (unstaged). Maintainer request: one folder
per dataset for a public validation set (a Zenodo record), from which anyone runs
`solve3D` on the particles and scores the run against the consensus with
`ptcl_consensus_report`. `ptcl_consensus` writes the folder when given
`package_dir=<folder>`; a script, not yet written, stitches the folders of
several datasets into the package (`MANIFEST.tsv`, `MD5SUMS`, one tar per
folder).

**The folder** (`simple_ptcl_consensus_package`).

| File | Holds |
| --- | --- |
| `particles.mrcs` | the target's selected particles (`ptcl2D` state > 0), copied byte for byte in row order (`consolidate_ptcl_stacks`) |
| `<folder>.simple` | the project of those particles: `ptcl2D` as the runs started from (class, in-plane angle, 2D shift, half, CTF, `corr`), `cls2D`, optics, the stack rows and the `frc2D` entry; `ptcl3D` is `ptcl2D` without angles. No micrographs, `cls3D`, maps, class averages, `projinfo` keys, `compenv` or `jobproc` |
| the `frc2D` file | the class FRCs, under the source's file name |
| `consensus_reference.txt` | format 1 against the package project's rows, with `source_images`: it also scores a run of the source data that kept the same selection |
| `ground_truth/` | the particle final of the supported consensus poses, eight files per state under SIMPLE's names: `rec_final_stateSS.mrc` (the half-map average), `_even.mrc`, `_odd.mrc`, `_pproc.mrc` (the display), `_mask.mrc` (the density mask of the FSC), `_fsc.tsv` (the record: unmasked, masked, randomized and corrected curves), `recvol_stateSS.mrc` (the working map) and `fsc_stateSS.bin` (the corrected curve). Left behind: the mirrored display, the `.provenance` sidecars (they name the scratch project by its path on the writing machine), the scratch project |
| `README.txt` | the contents and three commands: `update_project` (relocation), `solve3D` (`pgrp`, `mskdiam`, `nstates` when > 1), `ptcl_consensus_report` |

**Rulings (maintainer).**

1. (2026-12-21) Part of `ptcl_consensus`, not a separate program. `outdir` keeps
   its meaning (the execution directory); the key is `package_dir`, with
   `mskdiam` required alongside it.
2. (2026-12-21) The selection and the 2D information are those the runs started
   from; no 3D orientation in the folder; no class-average images.
3. (2026-12-22) A SIMPLE project, not a STAR file. The STAR export, then import,
   loses the `ptcl2D` `corr` scores (the sticky subset's best-first draw), the
   `cls2D` rows and the `frc2D` entry. Without the last two `solve3D` finds no 2D
   solution (`l_have2D`), runs `balance=none` and draws the subset at random, so
   it would not run as the consensus runs did. Replaces the STAR ruling of
   2026-12-21.
4. (2026-12-21) Maps of the consensus poses whenever `package_dir` is given.
5. (2026-12-22) The maps are a particle final (`final_halfmaps=yes`): the FSC in
   the density mask of the half-map average, corrected by phase randomization.
   The plain `reconstruct3D` measured in the sphere (on the maintainer's PfCRT:
   FSC=0.143 at 4.09 A, cFAR 0.21), coarser than the runs reported. The files go
   into `ground_truth/` under SIMPLE's names, so the record still binds them
   (`final_fsc_valid` on the shipped folder); the mirrored display, the
   unfiltered halves, the support text and the diagnostics are left out.
6. (2026-12-22) The package's reference also scores the runs of the source
   data: the maintainer's PfCRT run (16905 rows, 16787 selected) was refused
   against the package's 16787-row reference, and is the same particle set.
   The reference records the digest of the source's selected rows
   (`source_images`); the reader maps it onto a project whose selected rows
   carry that digest. A run with another selection stays refused.

**Relocation.** The project names its files under
`/simple_dataset_package/<folder>` (`CONSENSUS_PACKAGE_ROOT`), a path that exists
nowhere: the README's first command is always the same
`update_project old_root=... new_root=$D projfile_out=$PWD/<folder>.simple`, and
no path of the machine that wrote the package is published. `update_project`
refuses equal roots, which a real recorded path would hit for a package used
where it was written.

**How it runs.** `check_package_request` (before `params%new`) makes
`package_dir` absolute and refuses a state vote or 2D consensus, a missing or
non-positive `mskdiam`, an existing folder and a missing parent. After
`save_poses`, `write_consensus_package` builds the package from the target in
memory into `<parent>/.<folder>.pending.<pid>/<folder>`: the 2D segments copied,
the stacks consolidated, `boxfile` dropped, the consensus written against the
package rows, the particle final in a scratch folder (`reset_final_halfmaps`,
`run_rec3D` with `final_halfmaps=yes`, `filt_mode=none`, `objfun=cc ml_reg=no`,
`maxits_rec=FINAL_REC_MAXITS_FLOOR`, then `publish_final_fsc`; `objfun=cc`
because the Euclidean default needs sigma2 spectra a fresh project lacks), its
files moved into `ground_truth/` and their record validated there, the project
written with the placeholder root and read back (rows, paths, classes, no 3D
angle, the consensus binding). `FINAL_REC_MAXITS_FLOOR` moved from
`simple_solve3D_utils` to `simple_defs_solve3D` for this. After the target's publication `publish_consensus_package` renames the
folder into place. A failure leaves the hidden folder.

**Limits.**

- The target defines the package. By default it is the first project of
  `projtab`, a `solve3D` output whose `ptcl2D`, `cls2D` and `frc2D` are those of
  its start; `projfile=` outside the table names the start itself.
- `ground_truth/` comes from the same images and SIMPLE's own runs, not from
  independent truth; the README says so. Its resolution need not equal a run's
  final: the package reconstructs only the particles with a supported consensus
  pose, with `objfun=cc` and no ML regularization, where a run's final may use
  `euclid` with `ml_reg` on all its particles. Test policy section 6.6
  ([link](../../policies/test_environment_policy.md#66-real-data-the-dataset-layer-planned))
  still says a real-data case never judges poses; it needs a ruling before the
  nightly uses the package.
- `write_ptcl2D_star` returns without writing when the project has no
  micrograph records (found on the STAR route, not changed here).
- The project cannot be used before the README's `update_project`; the README
  says so and gives the `D=` line to edit.

**Validation.** `multistate_workflows suite=ptcl_consensus` (the
`ptcl_consensus_command` check, `check_package`) runs the package on the joint
fixture with a real stack, one deselected particle, class FRCs, `corr` and a
stack `boxfile`: the three refusals leave the target unchanged; the folder holds
the files above and no staging folder; `ground_truth/` holds the eight files of
each of the two states and nothing else, and `final_fsc_valid` accepts each
state's record there; no file in it names the directory it was written in; image k is the target row's image; the project holds the 47 selected
rows under the placeholder root, the classes, the scores, no 3D angle, no
`boxfile` and no `compenv`; the README's `update_project` line, run as written
from another directory, relocates the stack and the FRCs; the relocated project
with the published consensus scores under 1e-3 degree on all 47 rows against the
package's reference.

Evidence, 2026-12-22, Linux, Release build of `0e5d81669` plus this change:
`suite=ptcl_consensus nthr=4` PASS in 9 s. Planted, each failing only its own
assertion: the source's `boxfile` kept ("no box file of the source"); the
provenance sidecars shipped ("no file of the package names the directory it was
written in"). `unit_project`, `unit_ui`, `unit_core suite=parameters` PASS;
`simple_check.py cli_chain` consistent; the fast gate 15/15. `consolidate_particles` (its copy now
`consolidate_ptcl_stacks`), by hand on one stack with a deselected row: the 47
images byte-identical to the source rows.

The particle final (ruling 5), same day and build: `./recompile.sh --with-tests`
without warnings, `suite=ptcl_consensus nthr=4` PASS in 12 s, the fast gate
15/15, the static gate passed. Planted, each failing only its own check: the
mirrored displays shipped ("the map folder holds the eight files of each state
and nothing else"); the masks left behind (the package refuses: "The final
record of the package does not bind its maps, state 1"). The kept fixture
package's record reads `mask_origin=density_envelope`,
`correction=phase_randomization`; the fixture is noise, so its curves say
nothing. Not run: a two-stack consolidation, the README's `solve3D` on real
data, `ground_truth/` against a known map, the final on the maintainer's PfCRT
(the corrected resolution against the runs' finals).

The source binding (ruling 6), same day and build: `unit_project` PASS (new
`test_source_rows` in `suite=consensus_reference`: the copy and its source bind,
each pose lands on its source row, a selection of as many other rows is
refused), `suite=ptcl_consensus` PASS in 12 s (the target with row 5
deselected scores 47 of 47 under 1e-3 degree against the package reference;
`a.simple`, all 48 selected, is refused), the fast gate 15/15, the static gate
passed. Planted, each failing only its own check: the reader skipping the
digest comparison ("a source with another selection of as many rows is
refused"); the package writing no `source_images` ("score the source project
against the package consensus"). Not run: the PfCRT run against a regenerated
package (the package written before this change has no `source_images`).

### Planned validation of orientation search across solve3D stages

**Design only.** Reviewed at `cc8a4341b` with the working-tree consensus
implementation. The scientific question is when a changed search starts
recovering reproducible poses, which particles it loses again, and at
what computational cost. Agreement with a trusted estimate cannot establish
absolute accuracy. Preserve the independent simulated-truth tests in §8.

**Freeze the reference before comparing implementations.**

1. Choose trusted baseline restarts independently of the candidate. Record
   the ordered input list, versions, seeds where available, exact particle
   identities, halves, symmetry and solve settings. Preserve the fitted
   project, eligibility mask, state assignments, support and per-particle
   pair RMS from `consensus_consistency.csv`. Keep fallback rows out of the
   reference. Report the number excluded. Never include a judged run in
   the fit or feed the reference back into its search.
2. Optionally reconstruct from supported rows and do a prescribed local
   refinement on a copy, keeping halves, state identities and the original
   eligibility mask. Archive both versions and measure how far the local
   pass moved the poses. Choose the primary version before looking at the
   comparisons. Check whether conclusions change with the other version.
   Refinement with the search being evaluated can favour its own solutions.
3. Establish the normal spread with fresh unchanged runs against the frozen
   reference. The five related D2 runs have matching layout, stack and optics
   digests, 4,825 active particles, full sampling and eight stages. They give
   4,793 supported reference rows. Their 0.25516° in-sample mean is descriptive
   only. Use separate seeds for the baseline versus candidate comparison.
   Pair by seed, input and starting conditions. Treat runs as replicates.

**Capture the actual trajectory.** For particle `solve3D`, the master in
`simple_commanders_solve3D.f90` already rereads `ptcl3D` in the stage loop,
after optional `symmetrize` and before `gen_ortho_reprojs4viz`. A future
test-only observer can consume that read-only field once per completed
stage. Record the chosen start when there are several. Keep the last
stage separate from the result after `ensure_all_particle_assignments`,
which can run a missing-update or multi-state assignment pass. Keep an
optional final local refinement separate too. The stage display is saved
before symmetry processing. Neither it nor the orientation-distribution
image contains the corresponding particle poses. Repeated early-stop
runs need not reproduce the same trajectory.

Capture the actual stage and iteration bounds, emitted search mode and
neighbourhood, angular grid, low-pass, crop, symmetry before and after
the boundary, sampling policy, cumulative particle updates and elapsed
search time. Defer scoring until after the timed run. No new production
volumes, worker project writes, extra sampling or parameter initialization.
Test that observation leaves seeded poses, selected rows and stage
decisions unchanged. Keep the reference out of reach of the matcher.

**Two things must be resolved before interpreting early stages.**

- `compare_orientations` currently assumes the same imposed symmetry on
  both sides and restricts registration accordingly. When `pgrp_start`
  differs from `pgrp`, an early solution can have an arbitrary axis relative
  to the final map. A C1-to-D2 comparison needs freedom to rotate the early
  frame while scoring modulo D2. Simply supplying either group does not
  implement both requirements. Start with matched D2 throughout on a
  controlled run and mark unsupported stages explicitly. For a normal
  axis search, distinguish poses just before and after the stage-4 transform.
  Test mixed-symmetry registration on known rotated, mirrored, symmetry-related
  poses before claiming a full trajectory. Reject unidentifiable registration
  as an unregistered stage, record why and continue to later stages.
- Full sampling is the simplest initial control. With fractional sampling
  the single-state sticky subset can persist through stage 4.
  `release_sticky_subset` clears update counts before free sampling.
  `sampled` describes a round, and `updatecnt` alone cannot identify all
  particles searched during a stage. Record actual updates across the
  stage and retain a separate ever-searched mask. Distinguish carried,
  newly searched and revisited rows. Do not count random initial poses.

**Compare like with like.** Keep baselines and candidates on the same
reference and label convention. Fit the candidate frame per state and
half. Record changes of hand, permutation, frame and registration support.
An unresolved state or half can currently invalidate a whole comparison.
Report it explicitly. Show successful registrations and their denominators
alongside residuals. For multiple states score label disagreement separately
from pose disagreement conditional on matching labels.

Report coverage on the fixed eligible set, angles on the paired intersection,
and the fraction of all eligible rows with a usable matching-state pose
within 10°. A missing row cannot improve that fraction. Track median, 95th
percentile, RMS and the large-angle tail. Stratify by baseline consistency
fixed before testing. For particles measured on both sides of a transition,
count those entering and leaving the angular tolerance separately. Compare
at matched stage and at matched cumulative work, since stage budgets and
stopping times can differ. Report the first reliable registration, final
coverage and across-run failure rate. Calibrate any pass criterion against
baseline variation before judging a change.

### Evidence

- Release build and install on macOS. The static gate passed all 21 checks.
  All 15 fast CTest entries passed with local TCP access for the IPC test.
  The follow-up Debug build passed 1,467 orientation assertions including 329
  consensus checks. The project suite passed 3,328 assertions in process.
  The high-level `multistate_workflows` suite `ptcl_consensus` covers missing
  symmetry, a table-relative default target, inconsistent hands and duplicate 2D input with byte-preserved
  targets, artifact removal, unsupported classes, marker retirement and a
  golden vote report with and without a partition, mismatched selections and
  an ambiguous pooled vote whose half-specific mappings disagree.
  The frame tests cover D2, C4, D7, T, O, I, C1 and planar data.
- Five beta-galactosidase D2 runs in acquisition order, first run as reference,
  5,513 rows. The two halves found relative hands 0,1,0,0,1 in one update and a frozen pass with zero changed sets.
  Of 4,825 active rows, 4,724 had five-way support, 35 had four and 34 had
  three. The 32 observed fallbacks stayed active. The remaining 688 rows
  stayed excluded. All five CSV reports matched byte for byte at 1 and 4 threads. The five original project checksums were unchanged.
- A separate SciPy matrix calculation using the reported frames and a NumPy
  SVD mean on the 4,724 five-way rows agreed with the written Euler angles
  to 0.000071° and shifts to 0.0000017 pixel. A full D2 reconstruction
  inserted exactly 2,379 and 2,414 images. The spherical FSC crossed 0.143
  at 3.71 Å. The five complete 2D fields were identical and pointed to the
  same class averages. The 2D command rejected the duplicate evidence.
- Scratch copies with a 27° in-plane offset and a (2.2, −1.5) pixel centre
  shift recovered the transform. Shared-memory `make_cavgs` summed 4,822
  images and produced a total class population of 4,822 with three active
  rows lacking any usable pose. Both output counts excluded the three seeds.
- Scratch two-state labels with a swapped run and a mirrored minority fit
  in separate frames. Half-specific hand or label conflicts and permuted rows failed.
  Three unanimous rejections reached both particle fields as zeros. Pruning
  retained 4,822 rows. A two-view disagreement left three active fallbacks.
  Omitting the target reproduced the explicit first-project CSVs for D2,
  independent state hands and planar alignment. The default copied the first
  entry even with a relative path from a table in another directory. In-place
  requests without a distinct target failed before writing. On the same five
  runs, Release and Debug agreed on the medoid, status and support of every
  row. Pair RMS differences stayed below 0.000002°. Twenty-four near-tied
  rows changed rank by one place. Compare CSV bytes within a build.
  The legacy binary and replacement produced byte-identical vote reports and
  ptcl2D and ptcl3D records on five-run, unanimous-drop, conflicting half
  permutations and two-state inputs
  at identical output paths. Whole files differ in metadata and invalidated
  products.
- The first of five D2 runs was closest to the other runs at 0.38915° across 4,793 common
  accepted rows. For 19,172 comparisons to that run, median 0.05504°, mean
  0.38915°, RMS 4.34496°, 95th percentile 0.22037°. Of those, 101 exceeded
  10° across 53 rows. All 4,825 active rows had ten pairs. RMS ranged from
  0.01508° (2873) to 87.63255° (233). Independent SciPy checks of every
  individual medoid angle and of the three pair statistics agreed within
  0.000054°. Mean project scores agreed within 0.000001°. Both ends of the ranking agreed through the first five rows.
- Across the same five runs, 23,965 measurements against the fitted consensus
  gave mean 0.25516°, median 0.03737°, RMS 3.31839° and 95th percentile
  0.18997°. Of these, 78 exceeded 10°. Independent reconstruction of the
  angles from source poses, registered frames and exported consensus Euler
  angles agreed within 0.000074°. All five CSVs matched byte for byte at
  one and four threads. The new reports left fitted poses, frames and
  consistency ranks unchanged.
- A two-state D2 command fixture with a 6° displacement between runs
  measured 3° to the fitted consensus for both runs. The separate fixed
  reference test recovered the full 6° on ordinary rows with swapped labels
  and a mirrored state, retained a 30° fault, excluded two missing poses,
  and rejected a half conflict without leaving an earlier result available.

### Precommit regression checks

The added tests failed against the earlier implementation on all five review
findings. The Debug build on macOS passed all 15 fast entries, all 1,493
orientation assertions including 355 consensus checks, and the focused command
suite. The full `multistate_assignment` CTest passed in 685 seconds, including
the shared-memory and two-worker state agreement checks. The planar frozen-pass
fixture balances the initial fit with an opposing
outlier. Its crossing and sweep assertions are unchanged.

- A C4 control gave alternate shared rows opposite 6° twists. The earlier
  implementation accepted 2,413 of 4,825 in one ordering and 4,825 after
  permuting both fields together. Both now accept 4,825, with 6° mean pair
  deviation and 3° mean fitted deviation. The in-process case also checks fixed
  reference errors row by row.
- C99 and D99 completed. C100 and D100 failed validation. The real D2 input
  copies with a common run identifier were rejected. The five separate D2
  restarts produced identical CSVs to the previous build at one and four
  threads and preserved the five source checksums.
- The command suite exercises a blocked report path, duplicate poses with
  swapped labels, distinct poses with common provenance and in-place switches
  between joint, pose, state and 2D modes. Additional manual fault injections
  removed a staged report during a joint fit and the staged project during
  a state vote. Both returned failure, restored the prior files byte for byte
  and left no pending publication files.

### OpenMP timing

Before adding the post-fit comparisons, repeated the metadata of each of the five D2 runs 19 times with new image
indices in a synthetic stack, giving 104,747 rows and 91,675 active rows.
No image data were used. Six interleaved runs at each requested thread
count gave these medians on the local macOS release build.

| Threads | Read, validate and pack | Fit | Whole process |
| --- | --- | --- | --- |
| 1 | 4.847 s | 1.036 s | 6.485 s |
| 4 | 4.839 s | 0.387 s | 5.796 s |

The two CSV reports were byte-identical across all twelve runs. The fit was
2.67 times faster. Project handling dominated the elapsed time. On the
original five projects one four-thread invocation took 0.3 s including
0.025 s fitting. These measurements compare thread counts on the same
algorithm. They do not compare with volume docking.

### Convergence with many projects

2026-12-21, on `3f7c4ebcd` with the uncommitted reference work in the tree. Twenty
C1 `solve3D` runs of PfCRT (16,787 particles, one state, `nthr=20`) stopped in label 1,
half 1 with "Particle consensus did not converge". A trace of every sweep showed that
membership had settled by sweep 4, after which every frame turned by the same rotation
in each sweep. The step shrank by 0.951 a sweep, which is (nf−1)/nf for 20 projects.
The anchor, held at the identity, has weight 1/nf in each consensus mean, so the
frames' common offset from their direct registrations decayed slowly. Outlier rows of
the anchor bias all those registrations alike. Half 0 froze at sweep 39 and half 1
needed about 70. D groups have no free frame rotation, so the five-run D2 validation
never iterated frames, and with two frames the offset halves every sweep.

Each sweep now also refits the anchor to the consensus means and turns every frame
back by it. This step is skipped when the anchor has fewer than six supporting rows.
The fixed point is unchanged, and the common rotation goes in one sweep. On PfCRT,
half 0 froze at sweep 4 and half 1 at sweep 5. The fit took 7 s and the run 11 s.
The old scheme run to 400 permitted sweeps converged at 39 and 70 and was compared
with the new one:

- The same 9,058 rows were accepted, no row changed status and the origins were identical.
- Frames differed by at most 1.9e−4 per matrix component. That is the old scheme's
  residual, about 19 times its last step.
- Accepted poses differed by a median of 0.0122° and at most 0.0135°.
- Ten observed fallbacks with near-tied medoid costs chose another source; one moved 9.4°.

With two frames the old scheme moved each frame half-way per sweep, and the planar
one-row tolerance of radius/n relied on that. A full step can move a frame by the
radius over its support, which is below n, so that tolerance now divides by the
smallest frame support of the sweep. The origin bound is unchanged. The planar
frozen-pass fixture was retuned to the full step (row 4 at 0.015° and row 8 at
−10.015°, then 5° and −15°) and keeps its assertions. A new check in the same
suite has twenty exactly agreeing projects and the anchor 30° off on four of 48 rows.
It fails with "did not converge" when the anchor refit is disabled. With the refit it
converges in at most five sweeps to the true frames.

Checked on the Linux Release build: the fast gate (15 of 15),
`unit_ori suite=ptcl_consensus` (366 assertions) and
`multistate_workflows suite=ptcl_consensus nthr=1`.

### Remaining evidence

The five related runs test registration and publication. They do not measure
improvement against truth. The repeated-seed simulation study in §8, independent
real 2D searches, multi-state truth data, distributed restoration and cross-platform
validation remain open. The thresholds above are engineering settings pending
that study. No gradient stage or volume docking was introduced.
