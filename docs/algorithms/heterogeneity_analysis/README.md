# Heterogeneity Analysis

Heterogeneity analysis extends the single-map model when one consensus density
cannot explain the particles. SIMPLE provides one continuous model and three
discrete-state workflows, selected by the provenance of the starting model and
particle poses:

- [`flex_pca`](flex_pca.md) estimates continuous variability with a fixed-pose,
  low-rank latent volume model and derives discrete state maps from that latent
  space.
- [`refine3D_states`](refine3d_states.md) refines same-lineage conformational
  states from an existing particle and reference scaffold.
- [`refine3D_states_cavgs`](refine3d_states_cavgs.md) sorts the sub-class
  averages of `cls_expansion` into states, refines them on the class averages
  and hands the labels to particle-level `refine3D_states`.
- [`classify3D_refs`](classify3d_refs.md) classifies particles against a complete
  external reference set, then reconstructs data-derived state maps before
  continuing refinement.
- [`ptcl_consensus`](#particle-consensus) combines state assignments or particle
  poses from repeated runs on the same images, and `ptcl_consensus_report`
  scores a later run against the saved consensus.

## Particle consensus

Put one project path per line in `runs.txt`. Relative paths start in the
table's directory. List the reference run first. Every project must have
the same ordered images, sampling and box. Pose fits also require matching
even/odd assignments and matching active selections in both target fields.

By default SIMPLE copies the **first project in `projtab`** into a new
run directory and writes the consensus there. Use `projfile=target.simple`
to select a different target. Its selection determines which rows are
eligible. Only runs in the table contribute observations. With `mkdir=no`
supply a separate target outside the table for the in-place update.
An in-place run replaces the reports in the working directory and removes
consensus reports that no longer apply. For example, a state-only vote removes
the earlier pose CSVs. Keep separate run directories to retain both sets.

~~~sh
simple_exec prg=ptcl_consensus projtab=runs.txt pgrp=d2 nthr=4
~~~

The default `consensus=joint` votes on 3D states or 2D classes and combines
the corresponding poses. Use `consensus=state` for a 3D state vote alone.

| Desired result | Options |
| --- | --- |
| Vote on 3D states only | `consensus=state` |
| Combine 3D poses within existing states | `consensus=pose pgrp=d2` |
| Vote and combine poses in two independently oriented states | `consensus=joint nstates=2 pgrp=c4` |
| Combine in-plane angles and shifts within existing classes | `oritype=ptcl2D consensus=pose` |
| Vote on classes and combine in-plane poses | `oritype=ptcl2D consensus=joint` |

**The default 3D run requires `projtab`, `nthr` and `pgrp`.** For joint or
pose consensus, specify the point group used in every run and state. Use
`pgrp=c1` for asymmetric particles. Cyclic orders range from 1 to 99 and
dihedral orders from 2 to 99. State-only voting needs no point group.
For 2D consensus, leave the point-group field blank or omit `pgrp` on the
command line.
For example, `pgrp=d2` gives four equivalent orientations per pose. SIMPLE
uses the nearest symmetry mate when fitting, averaging and reporting angular
differences. The group also determines which frame rotations and origin
corrections preserve symmetry.

Omit `nstates` to infer the number of 3D states from the highest active
particle label. For example, labels 1, 2 and 3 give three states. An explicit
`nstates=1` stops the run if any eligible label exceeds 1. SIMPLE supports up
to eight states and fits each state's rotation, hand and origin independently
in every project. The first listed run anchors each state, even when you
supply a different target.

Each half is fitted independently. Inconsistent label mappings or
hands, insufficient 3D overlap with the first run and missing 3D coverage
stop the fit. Each 3D frame needs at least six shared rows per half. The
maximum median frame error depends on symmetry, from 30° for C1 and D2
down to 14.35° for I.
Two subsets of the shared rows must agree on the hand and frame choice.
The continuous rotation is then fitted to all shared rows in that half
before testing individual particles for agreement.

Several 3D runs can inherit a single 2D solution. SIMPLE reports shared
class-average stacks and shared `solve3D` run identifiers. It rejects two
3D contributions when the matched states, rotations and shifts coincide on
every common usable particle, even if the files or state numbers differ.
List each independently estimated solution once. For a 2D consensus,
list each independently estimated alignment once. If two runs have identical
classes, angles and shifts on all their common usable rows, the 2D fit stops.
Different stack names alone cannot establish independence.

The state vote replaces `ptcl3D_state_consensus`. It copies the winning
state to both particle fields and retains zero for unanimous rejection.
State-only voting accepts different target selections and uses the 3D
selection. It always matches labels on the full table, regardless of half
assignments. If the match is tied or weak, SIMPLE logs a warning and uses
the first permutation with the highest overlap. Pose and joint fits still
require unambiguous mappings that agree across halves.
Keep the default `prune=no` to preserve particle row numbers. State-only
voting also accepts `prune=yes` to remove deselected rows from the output
project after voting. The image stacks remain intact. The vote report
`ptcl3D_state_consensus.txt` uses the original row numbers.

In 2D, several source classes can map to the same reference class. Class-zero rows stay active and keep their angles
and shifts. If one half lacks a class or its registration fails, both halves
retain the target poses for that class. **The retained class will be
absent from the initial `make_cavgs` averages.** Its particles stay active
for `refine2D`. Run a fresh alignment before rebuilding averages if you
need those classes. See `consensus_classes.csv` for counts and reasons. A conflict between two resolved class mappings still
stops the run. At least one supported pose is required for publication.

Inspect `consensus_frames.csv` for each half's registration. The
`changed_sets` count gives the number of particles whose supporting runs
changed on the last pass with fixed frames and origins. The same count is
repeated on each frame of the fit. See
`consensus_particles.csv` for pose support. Status 1 means at least two
observations supported the pose. A strict majority must agree within 10°
(tighter for high-order symmetry) and 2 pixels. Status 2 selects an
observed pose, 3 flags an uncertain shift, 4 supplies a search seed and
5 retains the target pose of an unresolved class.
These fallback rows remain active with `updatecnt=0` and are excluded from
the initial reconstruction or class sums. Rebuild maps or averages before
using the new solution. Runs on the same images can share errors even when
their poses agree.

### Finding inconsistent orientations

For a 3D pose or joint fit, open **`consensus_consistency.csv`**. The first
row has the largest RMS angle across distinct pairs of runs. Sort by
`rank_consistent` ascending, ignoring zero, to find the most reproducible
particles. Use `particle` for the project row or `stkind` and `indstk` for the
stack and image. `project_a` and `project_b` identify the most discrepant
pair by position in the input list. Check `n_poses` and `n_pairs` when
comparing particles. Rows with fewer than two observations have rank zero.

Angles measure the full rotation in degrees after frame, hand and symmetry
registration. Each pair uses actual poses assigned to the selected state,
including outliers and available measurements on fallback rows. A small
majority can support a pose even if the other runs disagree sharply.

### Comparing projects with the fitted consensus

In **`consensus_projects.csv`**, compare each run's `consensus_mean_deg`,
`consensus_median_deg` and `consensus_p95_deg` with the pooled `ALL` row
(project zero). A large median suggests widespread disagreement. A large
RMS with a small median can come from a few severe outliers. Check
`consensus_n_gt_10_deg` against `consensus_n` to see how often the deviation
exceeds 10°. This count is diagnostic and does not change the fit.

Each run, including the medoid, contributes its measured poses in the
selected state wherever the particle has an accepted consensus. This includes
measurements outside the agreeing set. Project zero pools those individual
angles, so runs with greater coverage contribute more measurements. The
angles measure reproducibility against a fit that can include the run itself.
Shared errors can make all runs agree on an incorrect orientation.

To identify individual discrepancies, **`consensus_angles.csv`** gives the
same summary per particle and an angle for each run in `consensus_project_N_deg`.
Fallback rows have zero fitted comparisons. Blank fields indicate unavailable
values. The separate `medoid_project_N_deg` columns compare measured poses
with the medoid, including on fallback rows, and omit self-comparisons.

The medoid minimizes `mean_to_other_projects_deg` over the `common_n`
accepted particles with measurements in every project. Each run is compared
with all other runs. Two runs always tie. Ties within 0.00001° favour the
first listed run. A medoid of zero means there were no common supported
rows. The fitted statistics remain available even in this case.

### Scoring a later run against a saved consensus

A 3D pose or joint fit also writes **`consensus_reference.txt`**, a small text
file that holds the consensus without the project. It lists one line per
particle with a supported pose: the project row, half, state, Euler angles in
degrees and shift in pixels. Fallback rows are left out. The header gives the
point group, box, pixel size and a checksum of the particle images, computed
from the stack file names without their directories and the image index in
each stack. The file stays valid when the data move to another directory or
machine, so it can be kept beside test data and reused.

To ask how far another run on the same particles is from that consensus, run
`ptcl_consensus_report` on its project:

~~~shell
simple_exec prg=ptcl_consensus_report projfile=run6.simple infile=consensus_reference.txt
~~~

The project must hold the same images in the same order, with the same halves,
box and pixel size, and must have been solved with the reference's point group.
A project of other images is refused. The command reads the project and changes
nothing in it. It registers the run to the reference separately for each state
and half, allowing a different state numbering, frame and hand, as the
consensus fit does. It then measures the full rotation angle of every particle
modulo the point group. Shifts are not compared.

The results go to two files in the run directory. **`consensus_agreement.csv`**
has one row per reference state and a final row with state zero for all states.
`candidate_state` and `hand` give the run's label for that state and whether
the state is mirrored. `reference_n` counts the reference poses. Of these,
`unmeasured_n` have no pose in the run, `relabelled_n` are in another state and
`rejected_n` are deselected. The angle columns `n`, `mean_deg`, `median_deg`,
`rms_deg`, `p95_deg`, `max_deg` and `n_gt_10_deg` summarize the scored
particles. `within_10_deg_fraction` divides the scored particles within 10° by
all reference poses, so a run cannot improve it by dropping difficult particles.
**`consensus_agreement_particles.csv`** gives each reference particle's half,
state, the run's state in the reference numbering, the outcome and the angle.

Agreement with a consensus measures reproducibility, not accuracy: runs on the
same images can share errors. Build the reference from baseline runs and keep
the run being judged out of its table. In Fortran tests,
`simple_ptcl_consensus_reference::read_consensus_reference` reads the file into
a reference field for a project, and
`simple_ptcl_consensus::compare_orientations` registers the project's `ptcl3D`
field against it without changing either. Compare the same particle rows across
candidates and check coverage along with the angles.

### Sharing a dataset with its consensus

A 3D pose or joint fit can also write a folder that someone else can download,
run SIMPLE on and score against the consensus. Give the folder's name and the
mask diameter:

~~~shell
simple_exec prg=ptcl_consensus projtab=runs.txt pgrp=d2 package_dir=bgal mskdiam=180 nthr=4
~~~

The folder holds the selected particles in one stack and a SIMPLE project of
them. That project keeps the 2D classes, in-plane angles, shifts, halves, CTF
and class FRCs that the runs started from, so `solve3D` samples the particles as
it did in those runs. It holds no 3D orientations and no class averages. The
folder also holds the consensus reference written against the project and a
`README.txt`. Its `ground_truth` folder holds the final reconstruction of the
consensus poses, as `solve3D` delivers one: the map and its two half maps, a
sharpened display, the density mask and the FSC table. The resolution is
measured in that mask and corrected by phase randomization, which removes the
correlation the mask itself adds. The README gives three commands to run from
an empty directory: `update_project` points the project at the folder, wherever
it was copied, then `solve3D` runs, and `ptcl_consensus_report` scores the
result. The project cannot be used before `update_project` has run. The
consensus reference in the folder also scores a run on the original data, as
long as that run kept the same particle selection. The maps
and the consensus come from the same images and from SIMPLE's own runs, so they
are a reference for reproducibility, not independent truth.

## Shared discrete-state model

For `S` discrete conformations, particle `i` carries a state label $s_i$ in
addition to its pose, and each state has a map $x_s$. This is the
[refine3D](../refine3d.md) alternation with the reference index extended to
`(state, direction)` pairs: compare the particle with projections of every map,
commit $(s_i,R_i,\theta_i,\mathrm{shift}_i)$, then [reconstruct](../reconstruction.md)
each map from its members.

Every state is compared with the same whitened Euclidean loss at the same
bandwidth, so the state decision is a likelihood-ratio test:

$$
s_i=\operatorname*{arg\,min}_{s}\min_{R,\theta,\mathrm{shift}} L_i(s,R,\theta,\mathrm{shift}).
$$

In the probabilistic table the state is chosen by a deterministic argmin over
the heads of the balanced assignment loop
([sampling](../sampling_and_fractional_updates.md)). The projection within
the chosen state is then drawn
stochastically as usual. A shift seed from one state is never reused to rank
another state.

## Shared frequency and coverage schedule

The discrete workflows split the iteration budget into blocks of three and
march the bandwidth linearly in Fourier index:

$$
\begin{aligned}
k_{\mathrm{start}} &= \max(5,\operatorname{index}(\mathrm{lpstart})),\\
k_{\mathrm{stop}} &= \min(\mathrm{box}/2-2,\operatorname{index}(\mathrm{lpstop})),\\
n_{\mathrm{blocks}} &= \left\lceil n_{\mathrm{iterations}}/3\right\rceil,\\
k_b &= k_{\mathrm{start}}
  + \frac{(b-1)(k_{\mathrm{stop}}-k_{\mathrm{start}})}{n_{\mathrm{blocks}}-2},\\
\mathrm{lp}_b &= \max\bigl(\operatorname{resolution}(k_b),\mathrm{lpstop}\bigr).
\end{aligned}
$$

With defaults $\mathrm{lpstart}=10\,\text{Å}$ and $\mathrm{lpstop}=6\,\text{Å}$, the last two blocks run at
`lpstop`. A common band keeps state likelihoods comparable. Without an explicit
`maxits`, the cap is
$\operatorname{clamp}(\lceil 4N_{\mathrm{active}}/N_{\mathrm{per\ iteration}}\rceil,10,50)$, approximately four
expected updates per particle.

Fractional updates are balanced over projection-direction bins. A final pass
assigns any active particle with `updatecnt = 0` without changing the last
staged maps. A fresh all-particle reconstruction at native sampling then writes
state maps, half maps, FSCs, and orthogonal reprojections. Single-state
`combine_eo` finalization is not used because merging the half pair would break
the independence required for per-state FSCs.

The common bandwidth and balanced assignment keep the competing maps on equal
statistical footing; the workflow-specific initialization determines whether
that competition begins from a same-lineage scaffold or external references.
