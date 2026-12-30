# Nonlinear FLEX from cached particle likelihoods

**Planned 2026-12-30.** Base `b2aa3e04e65e2d430fb62f300bcbb11388a4b046`. Design and source review only.
Revised after the maintainer's review. No SIMPLE decoder or ceiling study has run.
Keep the review evidence, implementation findings and verdict here.

## Scientific question

Can a one-dimensional curve or a two-dimensional surface in the FLEX eigenvolume span recover
continuous motion more faithfully than either an affine subspace or the current deconvolved
Gaussian mixture? How much of any gain needs a neural network? A hinge has one angle, yet the
density swept out by the moving domain can need many eigenvolumes. Learn the combinations of
eigenvolumes populated by the sample. Keep the experimental particles as the source of the maps.

There is a practical reason to start after embedding. The [VCRNAPOL Release record](../completed/flex_pca_vcrnapol_cpu_baseline.md#release-performance-reference)
reports 61.58 s for paired iterations and 6.98 s for reliability and deconvolution on 10,000
particles. On that discrete control the first coordinate separated the two populations by sign,
yet delivered assignments covered 87.18% with adjusted Rand index (ARI) 0.673492 on assigned rows.
These are historical measurements of different endpoints. They motivate scoring the representation
and the delivered states separately. They give no evidence yet for curvature or a speedup.

**First decision.** How much room is there above a well-tuned XD fit even if we know the
true motion and its population? Replay one real `flex_pca_embedding.bin` read-only, verify
the scorer against projected planes on a small fixture and measure the oracle advantage on
simulated hinges. Stop before fitting a curve if the advantage is too small to use. The cache
alone suffices for model fitting. Independent validation and map delivery require the images.

### What the review changed

The maintainer supplied single-seed toy results with one moving arm, ten eigenvolumes, known
poses, no CTF, 6,000 training and 2,000 test particles. These are motivation from an external
experiment. No runs or uncertainty estimates in this table have been reproduced here.

| Review experiment | Reported observation | Consequence for this plan |
|---|---|---|
| True curve and occupancy versus eight-component XD | High, medium and low noise gains of 0.013, 0.019 and 0.021 nats per particle. Mean angle errors 6.17° vs 6.31° at high noise and 1.71° vs 1.73° at low noise | Measure attainable gain first |
| Straight line with bimodal occupancy | Flexible model gained 0.553 ± 0.012 nats with fixed masses and 0.002 ± 0.002 with learned masses | Give every family flexible populations |
| Independent off-curve variation | Deficit against XD fell from 0.117 to 0.004 ± 0.005 nats with residual covariance. With larger variation, 90% coverage went from 73% to 93% and mean errors were 3.45° vs XD's 3.97° | Include thickness and check interval width |
| Low noise, three vs eight XD components | Oracle lead fell from 0.171 to 0.021 nats | Separate production XD from a development-tuned baseline |
| Eleven smooth functions | Within 0.003–0.02 nats of the oracle while quadratic trailed XD | Try a linear solve over smooth features before a network |

The meaning of the reported ± values is unspecified. Do not pool these results, use them
as acceptance limits or attribute them to experimental FLEX data.

## Decisions proposed on 2026-12-30

D1, D3 and D5 incorporate the review. Numerical budgets and the proposed stopping thresholds
remain experimental choices. Freeze them before their judged runs. No public default changes.

1. **D1.** Start with raw cached statistics, consensus, one full Gaussian, production XD and
   development-tuned XD. Gate the linear, quadratic and smooth-basis fits on an oracle study
   immediately after Phase 2. Reserve the requested neural comparison for remaining headroom.
2. **D2.** Freeze selection, mean, pose, CTF, whitening, contrast, basis and noise calibration
   within each comparison. Use the actual cached rank \(K\). Start at `neigs=10` (commander
   default), repeat at 20 (proposed sensitivity study) with a fresh fit. Try intrinsic dimension
   \(d=1,2\) where \(d<K\). Compare models within rank. Never splice different caches.
3. **D3.** Marginalize the intrinsic coordinate. Learn populations and a shared residual
   covariance in each decoder family. Fixed populations and zero thickness are controls.
   No encoder, external training data, per-particle fitted codes or Euclidean loss on MAP points.
4. **D4.** Start on CPU from the native reader. Keep the binary format and source projects
   unchanged. No new program, key, MLX route or distributed round for the study. Use scratch
   drivers in a local development worktree under the [test policy](../../policies/test_environment_policy.md#34-scratch-development).
   Keep the numerical owner portable to the production state stage.
5. **D5.** Treat one-cache validation as conditional. Require independent upstream fits, truth
   controls and an experimental read before proposing release. Choose the simplest useful
   model on development runs and confirm once on untouched simulations against tuned XD.
   A stop, an unresolved result and retention of XD are all legitimate outcomes.
6. **D6.** Keep ordinary `flex_pca`, cached resume, tree work, the hard population floor and
   refinement callers unchanged. Any production selector, metadata, supported combinations and
   defaults need a later maintainer decision. With the experiment absent or disabled, execute
   no decoder allocation, fitting, cache edit, diagnostic write or altered state decision.

## Source review and ownership

Verified at the pinned base against the FLEX code map, sources and production callers. Recheck
the base and local edits at execution. The [FLEX fit work](../completed/flex_distributed_gpu.md) concerns
upstream fitting. The approved [CUDA work](flex_cuda.md) also touches the embedding,
application, application tester and resource planning. Coordinate before touching those files,
recheck the arithmetic and cache format after it lands and keep scratch changes isolated. Leave
[tree work](flex_tree_strategy.md) to its owner. Neither GPU qualification nor tree changes are
dependencies. The model comparison, the availability of suitable caches and the independent
validation datasets are all unverified.

- `new_flex_pca` in `simple_ui_heterogeneity` routes through `simple_exec_denoise`,
  `simple_commanders_flex_pca` and `simple_flex_pca_strategy` to
  [the application](../../../src/main/flex/run/simple_flex_pca_application.f90).
  `obtain_embedding` fits or resumes, then calls `apply_latent_deconvolution` before
  `infer_states` and `publish`. The raw write in `embed_all` precedes deconvolution.
- The paired probe fit can use a mixture. The final [embedding solve](../../../src/main/flex/fit/simple_flex_pca_embed.f90)
  uses a diagonal prior. At this base its active full-row solve starts and stays at unit
  contrast despite the grid comment. Use the actual cached convention. Never refit contrast
  from compressed coordinates or import the probe prior.
- [Cache version 6](../../../src/main/flex/run/simple_flex_pca_embedding_io.f90) stores posterior
  precision. The optional trailing block can have a noise scale alone or also XD results.
  [The state service](../../../src/main/flex/run/simple_flex_pca_state_service.f90) can adopt
  those results on resume and overwrite the in-memory raw coordinates and precisions.
  Branch before adoption. `infile=` alone runs the established FLEX path.
- [XD](../../../src/main/flex/states/simple_flex_pca_deconv.f90) already models shrinkage and
  particle-dependent noise, selects mixture size by particle-half validation and refits on all
  supplied rows. The state stage can consume its responsibilities directly (history `039ae3788`).
  A full-cache XD posterior would leak the test rows. Refit XD on training rows for prediction.
- Follow [project ownership](../../policies/layering_and_project_ownership_policy.md).
  Arrays and likelihoods belong under `src/main/flex/states/`. Session, cache and state
  transitions belong under `run/`. Only the existing non-worker publisher may write project
  products. Keep the existing reconstruction service and `reconstruct3D m_estimator=flex`.

## What can be recovered from a cache

Let \(U\) collect the fitted eigenvolumes, \(x_i\) be the unknown physical coefficient vector,
\(V(x)=\mu+Ux\), \(T_i\) the whitened imaging operator and \(c_i\) the fixed contrast.
Write \(B_i=c_iT_iU\), \(r_i=y_i-c_iT_i\mu\). Use FLEX's Hermitian inner product with its
sampling multiplicities. For real coefficients the sufficient statistics of the fitted model are

\[
 D_i=\mathrm{Re}(B_i^*B_i)/\sigma^2,\qquad
 h_i=\mathrm{Re}(B_i^*r_i)/\sigma^2.
\]

The stored raw MAP solution \(\hat z_i\) and precision \(A_i\) obey the following equations
on a successful unmodified solve. \(P\) is the embedding prior precision.

\[
 P_{kk}=1/\max(\mathrm{eigval}_k,\mathrm{DTINY}),\quad
 A_i=D_i+P,\qquad
 \boxed{D_i=A_i-P,\qquad h_i=A_i\hat z_i.}
\]

For a candidate \(x\), score the log likelihood relative to \(x=0\),

\[
 q_i(x)=\big[h_i^{\mathsf T}x-\tfrac12 x^{\mathsf T}D_i x\big]/\alpha .
\]

Both terms already include `sig2_eff` through the original solve. The dimensionless \(\alpha\)
is the additional noise variance scale from `calibrate_noise_scale`. Under the XD observation
model \(\hat z_i\mid x\) has mean \(A_i^{-1}D_i x\) and covariance
\(\alpha A_i^{-1}D_i A_i^{-1}\). Expanding its Gaussian log ratio on the measured support
gives the same \(q_i\). Divide both terms once. Use \(\alpha=1\) to check the original plane
likelihood. Never include \(P\) again as evidence, invert \(D_i\), or penalize an unobserved
direction as though it had been measured at zero. A row with \(D_i=h_i=0\) contributes zero
log evidence and retains the population prior.

The identity holds within one fixed basis and observation model. The cache lacks planes,
basis volumes, independent coefficient halves, individual solve status and full acquisition
provenance. [The solver](../../../src/main/flex/fit/simple_flex_pca_posterior.f90) can add a
retry ridge or return zero after failure. Then the stored \(A_i\hat z_i\) need not equal the
original right-hand side. The cache stores the **initial** matrix reconstructed separately
by `posterior_precision`, before any retry ridge. Replaying the scaled factorization with
the producing arithmetic detects a failed first attempt. It cannot recover a discarded
right-hand side after all attempts fail. Phase 1 specifies the check.

### Common predictive score

Let \(s_j\) denote a quadrature node, \(\pi_j\) its normalized population and
\(m_j=f_\theta(s_j)\) its mean in coefficient space. The primary decoder has
\(x\mid j\sim\mathcal N(m_j,\Sigma)\), with one residual covariance shared by all nodes
of a fit. Denote its integrated log ratio by \(e_{ij}\). The zero-thickness limit gives
\(e_{ij}=q_i(m_j)\). For either case,

\[
 L_i=\operatorname{logsumexp}_j(\log\pi_j+e_{ij}),\qquad
 r_{ij}=\exp[\log\pi_j+e_{ij}-L_i].
\]

Here \(r_{ij}\) is a responsibility, distinct from the plane residual \(r_i\).
Report mean \(L_i\) in nats per held-out particle. The consensus scores zero. Constants cancel
only for the same data, reference mean, scale and observation operator. Compare paired differences
within a fold. Never subtract raw XD training log likelihood from a decoder score.

For an XD component \(x=m+Lu\), \(u\sim\mathcal N(0,I)\), use its fitted covariance factor
\(LL^{\mathsf T}\). Compute

\[
 H=I+L^{\mathsf T}D_iL/\alpha,\qquad v=L^{\mathsf T}(h_i-D_i m)/\alpha,
 \qquad L_{i,\mathrm{component}}=q_i(m)+
 \tfrac12(v^{\mathsf T}H^{-1}v-\log\det H).
\]

Use Cholesky solves and combine components by log-sum-exp with fitted mixture weights.
This integrates the same relative likelihood, including the determinant penalty, even for
rank-deficient observations. Check against direct Gaussian integration on small fixtures.
It also gives an oracle for a zero-thickness linear decoder under a Gaussian prior. A discrete grid generally
only approximates that integral.

### Shared residual covariance

Use the same Gaussian integral for every decoder with \(\Sigma=LL^{\mathsf T}\).
For a given particle \(H_i\) is independent of the node. Factor it once per particle per
covariance update. Define \(G_i=D_i/\alpha,\ b_i=h_i/\alpha,\ C_i=LH_i^{-1}L^{\mathsf T}\).
The conditional coefficient moments and the efficient node score are

\[
 \bar x_{ij}=m_j+C_i(b_i-G_i m_j),\qquad
 \operatorname{Cov}(x\mid i,j)=C_i,
\]
\[
 e_{ij}=\tfrac12(b_i^{\mathsf T}C_i b_i-\log\det H_i)
  +(b_i-G_iC_i b_i)^{\mathsf T}m_j
  -\tfrac12 m_j^{\mathsf T}(G_i-G_iC_iG_i)m_j .
\]

The constant cancels across nodes but is essential when comparing covariances or models.
Check this expansion against direct integration, especially when the two quadratic terms
nearly cancel. Retain a symmetric, numerically stable form using solves. Setting \(L=0\)
recovers the original likelihood. One node with free mean and full covariance checks the
single-Gaussian scorer. Shared residual variance can absorb a second motion or contrast error.
Report its spectrum, tangent and normal variance and the fraction of variation explained by
the node means. A good score with a collapsed curve supports a Gaussian explanation.

## Decoder experiment after the oracle gate

All numerical choices here are proposed pilot settings. Fix them on calibration data.
For a coefficient map with \(K\) outputs use the following families.

| Family | Mean map | Purpose |
|---|---|---|
| Linear | \(m+Ws\) | Test a line or plane with flexible occupancy and residual variation |
| Quadratic | \(m+Ws+Q\,\mathrm{vech}(ss^{\mathsf T}-I)\) | Test second-order curvature, each cross term once |
| Smooth basis | \(W\phi(s)\) | Primary flexible model with a linear M-step |
| Neural, conditional | Dense \(d\to32\to32\to K\), biases, SiLU hidden layers, linear output | Test residual lack of fit after the smooth basis |

Start in one dimension with 11 features comprising an intercept, the coordinate and nine
Gaussian radial functions evenly spaced over the node range. Try widths of one and two
centre spacings. The affine term makes an exact straight-line start possible. In two dimensions
use an intercept, both coordinates and a proposed \(5\times5\) centre grid. Check design
rank and condition before fitting. Use the same physical output units and coordinate grid
in every family. Scale coefficients by the training eigenvalue standard deviations for
conditioning and transform back for scoring.

**Population.** Start from a reference normal measure on 64 midpoint quantiles in 1D or
\(32\times32\) in 2D. Learn masses with the regularized update

\[
 \pi_j=(\sum_i r_{ij}+\eta p_j)/(N_{\rm train}+\eta),\qquad p_j=1/J.
\]

Screen \(\eta/N_{\rm train}\in\{0.01,0.1,1\}\) on development rows for every family. Keep the
reference prior fixed only for the occupancy ablation. A nonlinear map can redistribute
mass by varying speed even with learned populations. Report geometric deviation from the
best affine fit at matched occupied arc length, decoded distributions and neighbourhoods.
A predictive improvement alone cannot identify curvature, kinetics or a unique parameterization.

Double the nodes per axis, transfer learned **mass** by reference cell overlap and rescore.
Refit on the finer grid on calibration cases. Check tails against independent quadrature
and fixed normal affine predictions against the analytic Gaussian integral. Resolve changes
in the verdict, narrow missed modes or boundary pile-up before increasing capacity.

### One fitting loop

1. Initialize the linear coefficients from training eigenvalue scales, use the fitted line
   as the nested start of both polynomial and smooth models, and include perturbed and
   independent starts. Use three starts per setting. Record all of them. Initialize the
   residual covariance positive definite in standardized units. Compare initial scales
   on calibration simulations. Never initialize an EM covariance update at exactly zero.
2. Stream the E-step by particle batches. Compute log-sum-exp and posterior moments in
   the common scorer. At fixed old parameters accumulate \(n_j=\sum_i r_{ij}\),
   \(t_j=\sum_i r_{ij}\bar x_{ij}\) and
   \(S=\sum_{ij}r_{ij}(C_i+\bar x_{ij}\bar x_{ij}^{\mathsf T})\). These suffice for
   the mean and covariance updates. Accumulate centered scatter for numerical stability.
3. Update populations. For fixed features and old covariance, solve
   \(W\sum_j n_j\phi_j\phi_j^{\mathsf T}=\sum_j t_j\phi_j^{\mathsf T}\)
   for the unpenalized mean. Add the derivative of a common squared second-difference
   penalty on standardized mean outputs, including mixed differences in 2D and respecting
   nonuniform spacings. The penalized problem remains a linear system. With a general
   covariance retain the cross-output terms. Check against an independent dense solve.
   Screen penalty multipliers \(0,10^{-4},10^{-2}\) on the mean loss. An affine map has
   zero curvature penalty. No backpropagation is required for these three families.
4. With updated means form
   \(R=S-\sum_j(t_jm_j^{\mathsf T}+m_jt_j^{\mathsf T}-n_jm_jm_j^{\mathsf T})\).
   Estimate \(\Sigma=(R+\nu T)/(N_{\rm train}+\nu)\) with positive training-only
   target \(T\) and shrinkage weight \(\nu\). Start with \(T=0.1I\) in standardized units,
   \(\nu\in\{K,10K\}\). Use the corresponding log determinant and inverse-trace penalty
   in the objective. Check symmetry, spectrum and the penalized objective after each
   conditional update. For the zero-thickness ablation solve the weighted mean problem
   directly with \(G_i,b_i\). The latent-coefficient EM update degenerates at zero.
5. If Phase 3b admits a network, use the same E-step and covariance update. Optimize
   \(\sum_j(n_j m_j^{\mathsf T}\Sigma^{-1}m_j/2-t_j^{\mathsf T}\Sigma^{-1}m_j)\)
   plus the consistently scaled penalty at frozen moments. Start from the affine map
   using paired units since \(\mathrm{SiLU}(t)-\mathrm{SiLU}(-t)=t\), then perturb unused
   paths. Verify gradients and require an improving generalized EM step.
   In [L-BFGS-B](../../../src/main/opt/simple_opt_lbfgsb.f90) `maxits` limits function
   and gradient evaluations, checked at `NEW_X` with `isave(34) > spec%maxits`. Record
   actual evaluations, overshoot and accepted steps separately.
6. Pilot up to 150 outer iterations and, for the optional network, `maxits=20` per inner
   solve. Double the budgets on calibration cases to establish convergence. Give families
   equal development search budgets, log all trials, wall time and failure rates. Treat
   unresolved convergence as inconclusive. Use fixed seeds, train-only fitting and
   development likelihood for checkpoint selection.

### Memory and precision

Start with 1,024 rows per batch. At 200,000 rows and \(K=20\), one dense double matrix per
particle occupies 640 MB in total. A double responsibility table with 1,024 nodes would add
1.64 GB. These are size calculations. Stream both node scores and conditional moments, with
no persistent \(N J K\) tensor. Include copies, factors, workspaces and optimizer history in
the peak. Recompute summaries and weights in one final pass.

Use an independent double reference and the [precision policy](../../policies/precision_validation_policy.md).
Recover statistics in stored precision, center before narrowing, and check error in predictive
differences, posterior mass and state decisions. Defer device work until profiling justifies it.
Follow the [MLX FLEX contract](../../policies/mlx_flex_policy.md) and [resource policy](../../policies/resources_policy.md).

## Implementation phases and exits

### Phase 0. Freeze the base and inventory the caches

Start with existing version-6 caches and their producing commands. Hash the originals and work
on copies in separate run directories. Record project identity, ordered particle IDs, groups,
halves, sampling, box, band, mask, upstream model identity, rank, cache version, calibration,
seed, build and hardware. A passing ordered-ID check alone cannot establish pose or CTF identity.
Keep private paths in the local branch record. For each unavailable prerequisite mark exactly
which result remains open. A missing experimental set need not block the analytical checks.

Before source changes preserve Release and Debug builds, run the static and fast gates and the
heterogeneity suites. Verify the UI, then run a fresh fit and a standard resume twice each at
one thread on independent project copies with fixed seed. For the documented VCRNAPOL fixture
the following is a proposed reproduction command. Use the same original selection and sampling
for resume, adding `infile=<absolute-copy-of-cache>`. `rec_states=no` still publishes labels.

~~~bash
export SIMPLE_QSYS=local SIMPLE_SEED=20261221 OMP_THREAD_LIMIT=1
simple_exec prg=flex_pca mode=single projfile=vcrnapol.simple vol1=truth_mean.mrc \
  pgrp=c1 mskdiam=280 neigs=10 nthr=1 mlx=no mkdir=yes umap=no rec_states=no
~~~

Repeat with map delivery enabled for the map baseline. Record cache blocks, weights, coverage,
labels, volumes, FSC, timings and peak memory. Declare deterministic artifacts and exclusions
(paths, timing, timestamps) before changes. Profile repeated runs at production threads.
Collect an unchanged XD before-profile on calibration seeds only. Apply the proposed
comparison to two identical baseline arms. It must select no improvement.

**Exit.** An input manifest or a named data gap, base commands and failures, byte
comparisons, measured spreads and a frozen validation protocol. Keep every missing gate open.

### Phase 1. Prove that the compressed experiment measures the right quantity

- Use `read_embedding_cache` with the verified selection and lattice, then `read_noise_scale`.
  Check `SIMPLFXC`, version 6, dimensions, finite values, ordered IDs and stream completeness.
  Distinguish an absent scale from a corrupt trailer. Flag unit-scale exploratory fallback.
  Exclude uncalibrated caches from calibrated verdicts. Keep XD blocks untouched.
- Audit symmetry, positive definiteness of \(A_i\), positive semidefiniteness of \(D_i\),
  weakly measured axes and the component of \(h_i\) outside its range. Tabulate condition
  numbers and cancellation. Separate roundoff from inconsistent input using bounds from
  independent fixtures. Stop on material inconsistency. Do not silently clip eigenvalues.
- Replay `spd_solve_dp` on a copy of each raw \(A_i\) using the same `mean_abs_diag`
  scaling, [Cholesky](../../../src/utils/math/simple_linalg.f90) order and pivot test.
  Expose the attempt count in the scratch owner if needed. The right-hand side does not
  influence pivots. Flag retry and exhausted rows, verify with planted cases and regenerate
  their statistics or stop the verified comparison. Treat near-zero pivots across different
  builds as ambiguous. Do not silently remove difficult rows.
- On a small fixture capture the original \(D,h\) before the solve. Check replay status and
  recovered values against these and compare random score differences with independently
  projected whitened residuals. Include CTF zeros, missing directions, nonuniform priors,
  nonunit scale and both shared and distributed provenance where available.
- The coefficient-half solves fit separate contrasts, clipped to [0.1, 5], while the
  full-row solve uses unit contrast. The reviewer reported \(\alpha=0.76\) on the
  phantom. Verify this locally. Repeat fitting and evaluation at the recorded scale,
  unity and proposed multipliers 0.8 and 1.2 of the recorded scale, common to all arms.
  On fresh fixtures also calibrate from unit-contrast halves as a diagnostic. Never tune
  the scale by maximizing the relative score. Compare paired gains within each scale,
  interval calibration and changes in model choice. A reversal blocks a robust claim.
- Plant and detect an incorrect sign, a missing off-diagonal factor, double whitening, a retained
  prior, a swapped particle, a version-5 header, truncation and substitution of the XD block.
  Verify equivalent raw results with absent, scale-only and full trailers at matched scale.

**Exit.** An error table by condition range, zero unexplained discrepancies under frozen
oracle bounds, rejected plants and identical original hashes. No experimental ranking from an
unverified cache is promoted to an end-to-end result.

### Phase 2. Deliver the common scorer and fair XD references

Implement the streamed relative likelihood, Gaussian integral, conditional moments and
mixture aggregation. No decoder training is needed. Read the first experimental cache from
EMPIAR-10180 if available. The [CUDA record](flex_cuda.md) identifies a 46,783-particle FLEX
run at rank 20. Verify the selection, file version and provenance locally before use.
A second rank needs its own cache. Record an unavailable cache as a data gap.

| Reference | Estimation and role |
|---|---|
| Consensus | Zero log ratio, no variation |
| XD-1 | One full Gaussian in all \(K\) dimensions. Measures the benefit of a flexible population over a single Gaussian |
| Production XD | Run `deconvolve_latent` on training rows, including its internal selection. Preserve the deployed policy |
| Tuned XD | Primary reference. Fit candidate counts directly with [`simple_xd_gmm`](../../../src/utils/clustering/simple_xd_gmm.f90) in scratch and choose by common development likelihood |

At this base the production cap is `max(1,min(kmax_in,16,nptcls/2000))`. With 6,000 training
rows the cap is three. A win over that fit alone does not show an advantage over a flexible
mixture. For tuned XD include 1, 2, 3, 4, 6, 8, 12 and 16 components plus the production
choice. Reuse XD's noise and projection construction and full-precision getters. Use three
starts including the default, perturb training-only initial means, and give each decoder and
tuned XD the same maximum of 27 development candidates including starts. Preselect a balanced
subset of settings on calibration data if the grid is larger. Count the production candidate
as one trial. Check convergence with doubled iteration budgets. If the best count reaches
the boundary while development gains are material, expand the scratch study or report an
unresolved reference. Keep the production cap and internal stopping rule intact.

Test the scalar Gaussian, oblique rank loss, two modes, zero information, invariance to basis
changes, batched vs dense evaluation and an affine normal with analytic integral. Compare
direct quadrature with shared-covariance scores and posterior moments, including the determinant
and zero-thickness limit. Verify that a full-cache XD trailer never enters training.

**Exit.** Cached scores for all available references with identical splits, component ladders
and cost, reproduced production XD on unchanged inputs and frozen numerical bounds. Require
an adequate tuned reference before claiming headroom.

### Phase 2a. Measure the ceiling before implementing a decoder

1. Simulate a hinge at the smaller excursion, a larger hinge and a hinge with independent
   second motion. Proposed ranges for reproducibility are ±15°, ±45° and ±15° with a second
   domain at ±10°. Freeze the actual geometry, occupancies, noise law, poses, CTFs and
   sampling on calibration runs. Include uniform and bimodal angles. Also include a matched
   Gaussian off-curve residual of known covariance.
2. Measure basis loss here. Project each true deviation onto the frozen span using its Gram
   matrix on the comparison support. Record unexplained density and projected residual power
   by angle, view and rank. Generate a matched in-span control by passing the in-span
   truth through the imaging model with known noise. Keep the original moving-volume
   simulation alongside it.
3. With the scorer alone integrate true coefficients against **true population masses** on
   an independently refined angle grid. Integrate the joint distribution for two motions,
   marginalizing the nuisance motion for the hinge estimate. Use the Gaussian integral for
   known residual covariance. Never plug in a test particle's actual angle. Compare against
   tuned XD on the same particles. Also show production XD, XD-1 and the three- and
   eight-component fits. Quantify integration error by refining both axes.
4. Under the matched, correctly specified observation law the true marginal density maximizes
   expected log score. Its true posterior median minimizes expected absolute angular error.
   Use the true angle posterior for this bound and report the common library readout as
   a separate diagnostic. Finite samples can reverse an ordering. For out-of-span motion,
   pose errors, wrong scale or an approximate nuisance model call the result a reference,
   never a proof of impossibility. A large basis residual calls for a basis study.

**Exit and stop rule.** Apply the predeclared screening rule below to the oracle minus tuned
XD in nats per particle and XD minus oracle in mean absolute angle error. Retain the paired
data and bounds even on a stop. Advance only a condition with useful room on both measures.
If there is none, close with the baseline and ceiling report, or document unresolved precision
or basis loss. No fitted curve, network, maps or integration in that case.

### Phase 3a. Fit the linear, quadratic and smooth-basis models

Implement the common EM loop only after Phase 2a passes. Test exact affine starts, mixed
polynomial terms, smooth-feature rank, scatter updates, posterior calibration and objective
monotonicity. Verify that a one-node fit with identical regularization reproduces the Gaussian
control. Check all batch boundaries. Plant a missing covariance term and an incorrect mass update.

Run the learned-population, shared-covariance comparison first. Then cross learned and fixed
populations with fitted and zero residual covariance. On the straight bimodal fixture report
how much apparent bending remains with learned masses. On the second-motion fixture compare
calibration and reconstruction of the primary angle. Diagnose nuisance absorption before
calling residual covariance a structural discovery.

**Exit.** Development table for all three families and references, with oracle gap, precision,
sensitivity, wall time and memory. If a simple model qualifies, nominate the simplest such
model for confirmation and skip the network. If the smooth fit is unresolved, repair it first.

### Phase 3b. Conditional neural comparison

Proceed only if no simpler model qualifies on development runs, the smooth fit converged,
and the oracle still clears the required margins on the failed endpoints. Require evidence
of a mean-map limitation, such as systematic geometric residuals in populated regions.
Scale sensitivity, a missed basis direction, poor mass estimation or an uncalibrated
covariance is a reason to investigate that mechanism first.

Use the matched comparison and starts above. Check hidden derivatives, the full penalized
gradient by directional differences, affine initialization and a planted missing chain factor.
Report training and search costs including failed starts. A separate evaluation against the
smooth model would be required to claim neural superiority.

**Exit.** One locked candidate or a recorded stop. Preserve the reason for omitting a network
when the earlier stages suffice.

### Phase 4. Confirm motion recovery and generalization

For a strict prediction test split groups upstream. Estimate the mean, basis, noise, priors and
all decoder settings without test particles. Embed the untouched particles once against that frozen
model using the existing projector and solve, without updating either. Use the same train-only
scale for all arms. The present all-particle merged cache cannot do this alone. A scratch fixture
must retain the training basis and apply it to held-out rows. Document whether poses were known,
estimated against the training reference, or inherited from a shared consensus. Label shared
upstream estimates as conditional.

**Exit.** Independent prediction, recovery and negative-control tables, basis residuals, all
seed-level results and a recorded verdict under the frozen rule. If no decoder qualifies, finish
the report and retain XD. A promising conditional result alone warrants only further validation.

### Phase 5. Validate posterior weights and reconstructed maps

First isolate the decoder effect. For each training fold fit a common partition of physical
coefficient space using only training data, with fixed scaling and a matched state budget.
For example, freeze Voronoi cells around training XD targets. Integrate each model's posterior
over the same cells. For XD use deterministic integration checked for convergence. Report
the existing FLEX delivery separately, since a different partition changes the question.

Then test a native manifold readout. Divide an occupied 1D path into contiguous equal-mass bins.
For 2D use connected regions on the grid with edge costs measured between decoded neighbours.
Record the deterministic seeding, tie rule and treatment of low-mass bridges before scoring.
For region \(C_a\), set \(w_{ia}=\sum_{j\in C_a}r_{ij}\). For the common coefficient
partition, integrate the **conditional coefficient distribution** within each node as well.
Track raw posterior mass, post-pruning weights and weights actually applied to reconstruction.

[State membership](../../../src/main/project/simple_state_weight_set.f90) ranks a row's
weights down to 95% of its **squared** weight sum, includes cutoff ties and excludes weights
at or below 0.01. Surviving weights keep their values. A broad posterior over many narrow
bins can lose much more than 5% of its probability mass. Read back applied columns through
the existing owner. Test a concentrated row, cutoff ties, a broad tail and the absolute floor.
Report retained probability and energy, unassigned rows, view distribution and
\(n_{\rm eff}=(\sum_i w_{ia})^2/\sum_i w_{ia}^2\) at each stage. Compare support, maps and
loss of minor states at coarse and fine binning. Keep the membership contract unchanged.
Node count is independent of delivered state count. Use the same state ceiling, support, band,
population rules and reconstruction settings for all arms. Compare at matched effective support.

Use the existing state-weight and weighted PCG route on project copies. Reconstruct from particles.
Compare state differences from the consensus within the moving region and assess leakage into a
static region. For independent reproducibility split acquisition groups **before the upstream fit**
and refit both halves separately. Match states by predeclared low-resolution structural features,
freeze the match, then score disjoint higher shells. Record missing or unmatched states. Never
select the match by maximizing the FSC being reported. The paired probes followed by joint EM
and a shared decoder do not constitute two independent manifold fits.

**Exit.** Reproducible maps, state weights, matched change maps and half-set curves, truth scores
on simulations and a maintainer read of the experimental panels. Record failures from sparse
views, topology, support or selection. No change of production defaults follows automatically.

### Phase 6. Conditional integration review

Only after a positive verdict, present the winning family, cost, supported use cases and failure
examples for a maintainer ruling. Proposed insertion point is `obtain_embedding` before
`apply_latent_deconvolution`. Reuse the scale calibration on fresh rows and recorded scale
on resume. Preserve the raw cache. Keep decoder parameters, quadrature, normalization, masses,
rank, input fingerprint and version in a separately identified result if persistence is approved.
A resume must validate these or fit afresh. Never interpret an XD trailer as a manifold result.

Pass region weights to `infer_states` explicitly. Avoid running mixture discovery again over
posterior means or passing a low-rank posterior covariance off as a full precision. Reuse existing
pruning, publication and reconstruction. Require a compatibility ruling for `state_axis`,
`nkern`, `min_state_frac`, tree and refinement callers before exposure. Validate any future key
before constructing parameters, include both paths in CLI and UI tests, and update user docs and
the policy in the same change. A future joint basis update using posterior coefficient moments
is a separate scientific proposal.

**Exit.** A recorded accept, defer or reject decision. Integration is complete only after the
approved path builds, the off path passes identity, resource peaks are accounted for, and all
applicable gates below pass. This note authorizes no public interface change.

## Validation protocol and decision rule

### Splits, controls and endpoints

Proposed budget of 10,000 particles per simulation. Freeze a 60/20/20 train, development
and final test split by acquisition group, preserving linked particles and repeated observations
together. In simulation use independent noise and particle draws. Save split IDs by project
particle index. If grouping metadata is absent, label the weaker row split and restrict its claim.
Choose the family and structural settings on independent development simulations. Within each
replicate apply the locked tuning rule to its own development rows, including count selection
for tuned XD. Lock before opening test rows. Never choose a favourable seed from test results.
An all-row refit is for delivery only.

| Fixture | Controlled variation | Readout and failure it exposes |
|---|---|---|
| Analytic coefficients | Affine Gaussian, pure quadratic bend, asymmetric smooth curve, rank loss | Exact score or dense integral, posterior means, gradient and geometry bias |
| Static object | Random views, CTF and noise, then a 10% contrast standard deviation about unity, view bias and pose errors separately | False motion, view sorting and a spurious gain over consensus |
| Straight line | Bimodal occupancy with known straight geometry | Spurious curvature and gain from reparameterization |
| Continuous hinge | One rotating domain, known angle, uniform then unequal occupancy | Held-out angle error, calibrated intervals and moving-domain density |
| Two motions and a branch | Two independently varied domains, then a fork with an empty gap | Recovery of both motions, missing branches, false bridges and extrapolation |
| Discrete mixture | Two-state FLEX phantom and documented VCRNAPOL data | ARI, coverage, minority recall, invented intermediate density and map fidelity |
| Experimental | EMPIAR-10180 first, then a preselected predominantly discrete or rigid control | Independent change maps, reproducibility, view/defocus dependence and cost |

Generate truth by moving coordinates or rigid density domains before projection. Keep the truth
generator independent of the decoder and hold labels outside fitting. Include a noise-free
calibration and proposed SNRs 0.1 and 0.03 (first anchored to VCRNAPOL, second a stress setting).
Reproduce realistic pose, CTF and sampling distributions, then perturb one nuisance at a time.
Record the SNR definition and measured value. Compare known and estimated poses separately.

For the hinge, build an independent library of truth volumes at known angles on the training
range and project each into the training basis. Vary both angles for two motions and score
the primary angle. For each posterior coefficient draw, including within-node residuals, find
the nearest library point in the volume norm using the basis Gram matrix. Push its probability
mass to that angle. Use identical library spacing for XD and all decoders, refine until the
discretization error is below the frozen angular margin, and never feed these labels back to
the fit. Use the posterior median on the non-wrapping hinge range, with equal-tailed intervals.
This comparison allows reversal and axis relabelling. Report mean absolute angular error, its median as a diagnostic, and coverage
**with width** of nominal 90% posterior intervals. For a fork report branch recall and posterior
mass assigned to the known empty region. For maps use a common alignment, hand, mask, frequency
range and truth FSC at 0.143 per the [workflow policy](../../policies/test_environment_policy.md#62-how-a-workflow-gate-is-designed).
Include local change-map correlations and static-region residual power. A sharp consensus alone
can hide a failed heterogeneity estimate.

### Predeclared verdict

These numbers are proposed study choices. They are independent of production test floors
and of the reviewer's toy values. Keep pilot, screening, development and confirmation data
disjoint. Within each stage use paired simulations with the same draws for every method.

1. **Calibrate and lock.** Use seeds 41001–41010 to establish numerical uncertainty, repeat
   spread, quadrature error, library spacing and control limits. Before screening, record the
   smallest useful score gain \(\delta_L\) in nats per particle and angle improvement
   \(\delta_a\) in degrees. Derive the latter from the small displacement worth resolving at
   the moving arm's measured radius, using \(2R\sin(\pi\delta_a/360)\). Set the score margin from
   calibration panels at that displacement and record the rationale and maintainer decision.
   Each margin must also exceed twice the largest measured repeat difference and the numerical
   uncertainty in its own units. If usefulness remains undecided, report a sensitivity table
   over possible margins and leave the go decision open. Freeze non-regression limits for
   coverage, interval width, false motion, minority recall and map quality from the unchanged
   before-profile following the test policy.
2. **Screen.** For seeds 41101–41140 use the three matched hinge conditions in Phase 2a at
   rank 10, SNR 0.1 and uniform occupancy. Report each endpoint's median paired gain with
   the twelfth and twenty-ninth ordered gains as bounds. Under independent draws the exact
   binomial two-tail miss probability is at most 0.00643 per median, below 0.039 across
   six medians by the union bound. If either upper bound is below its margin, stop that
   condition for futility. Advance only when both lower bounds exceed their margins.
   A straddling bound is inconclusive. Check that the in-span control represents the physical
   simulation within the frozen basis and calibration tolerances. Otherwise restrict the
   conclusion to the control. If several conditions qualify, take the first in the listed
   order. Bimodality, the second SNR, covariance stress and rank 20 remain diagnostics.
3. **Nominate.** Use seeds 41201–41220 on the selected condition. Require both median gains
   over tuned XD to exceed the frozen margins, stable conclusions on a finer grid and noise
   checks, and no control regression. Prefer linear, then quadratic, then smooth basis.
   Apply Phase 3b only for a documented shortfall. Lock one family, the condition, the
   tuning rule and the primary readout before confirmation. Development comparisons among
   families are descriptive.
4. **Confirm.** Use 32 new independent simulations (42001–42032) for the sole nominated
   comparison against tuned XD. For each simulation compute the held-out mean log ratio
   difference and reduction in mean absolute angle error. Test each against its positive
   margin using a one-sided paired sign test at 0.05. Require **both** endpoints to pass.
   This intersection rule tests one joint claim. It does not authorize separate claims on
   whichever endpoint passes. No retesting another candidate on the same simulations.
   Ties and failed candidate fits count as no win. A failed reference leaves the comparison
   unresolved. Count simulations, never grid points, optimizer restarts or correlated rows.
5. **Power check.** The former twelve-test Holm plan required 17/20 wins at its first step,
   with probability 0.411 at a per-draw win probability of 0.8. For 32 draws the exact
   threshold is 22 wins (null tail 0.02505, tail at 0.8 of 0.95891). If both marginal win
   probabilities are 0.8, joint power is at least 0.9178 by the union bound for these two
   tests alone. Verify the binomial tails independently, including the next lower count.
   Check the verdict on ties, identical arms, one-endpoint gains and a planted joint gain.
6. **Deliver.** Only a confirmed gain with no failed controls advances to maps. Report
   all paired values, medians and uncertainty. For experimental data show differences by
   acquisition group with group-resampled intervals and independent-half reproducibility.
   A score gain with poorer maps fails delivery. A visual trajectory alone cannot validate
   a model. Unresolved outcomes keep XD in production.

## Files, change types and gates

Paths below are prospective, relative to the repository. Only this note and its index change
during planning. Add a row before widening scope. Reuse existing owners and check the FLEX DAG.

| Phase | Path or owner | Change and check |
|---|---|---|
| 0–5 | Local scratch worktree and isolated evidence directories | Experimental drivers, manifests, simulations and comparisons. No installed program or committed scratch driver |
| 1 | `src/main/flex/run/simple_flex_pca_embedding_io.f90`, `fit/simple_flex_pca_embed.f90` and `fit/simple_flex_pca_posterior.f90` under the same FLEX root | Reader and retry replay, small scratch audit only. Identity on raw outputs |
| 2–3b | Proposed `src/main/flex/states/simple_flex_pca_manifold.f90`, `src/defs/simple_defs_flex.f90`, `scripts/checks/flex_dag.py` | Result-changing experiment, one scorer and decoder implementations, register the module if retained |
| 2–3b | `src/main/flex/states/simple_flex_pca_deconv.f90`, `src/utils/clustering/simple_xd_gmm.f90`, `src/main/opt/simple_opt_lbfgsb.f90` | Reuse existing fit, getters and optimizer. If access needs extending, prove baseline identity |
| 1–5 | `src/main/flex/simple_flex_pca_tester.f90`, `src/main/flex/run/simple_flex_pca_application_tester.f90` | Tests only, extend current suites. Keep large studies outside the fast gate |
| 2a–5 | `src/main/commanders/test/simple_test_flex_phantom_fixture.f90`, `src/main/commanders/test/simple_commanders_test_highlevel_flex.f90` | Existing fixture and high-level entry if a durable case qualifies under the test policy |
| 5–6 | `src/main/flex/run/simple_flex_pca_application.f90`, `simple_flex_pca_state_service.f90` in that folder, `src/main/flex/states/simple_flex_pca_weights.f90` | Scratch map experiment, later approved integration only. Disabled identity and enabled workflow truth |
| 6 | `src/main/resources/simple_flex_demand.f90`, owning parameter, UI, commander, tests, policy and user pages to be enumerated after ruling | Conditional production work. No edits until the interface and memory contract are agreed |

**Non-waivable checks for code changes.** Follow the repository formatters and run
`scripts/check_tree.sh`, `./recompile.sh --with-tests`, `simple_exec test=unit_heterogeneity`
also with `SIMPLE_UNIT_ORDER=reverse`, `simple_exec test=lib_heterogeneity` and
`simple_exec test=flex_pca_blobs nthr=4`. Use Release and Debug, fixed-seed one-thread identity
on the declared artifacts, repeated forced teams and shared versus two-worker runs. If refinement
is affected include `simple_exec test=multistate_workflows suite=states`. Apply the full precision
policy for arithmetic changes. No new CTest process, lowered floor or second production evaluator.
Keep original data read-only, account for scratch disk and memory before each run, and clean up
test products. Record Linux and macOS evidence separately.

**Stop and record** a broken baseline gate, an unexplained identity failure, inconsistent cache
statistics, an unmet dependency, a changed evaluation rule after unblinding, or an interface
decision outside this plan. Diagnose before continuing the affected phase. Independent checks
can proceed. Preserve failed runs. Do not retry until a seed passes.

## Relation to existing methods

[Generative topographic mapping](https://www.microsoft.com/en-us/research/wp-content/uploads/1998/01/bishop-gtm-ncomp-98.pdf)
uses fixed smooth features and a linear M-step. [GTM has been used in cryo-EM clustering](https://pubmed.ncbi.nlm.nih.gov/28786986/).
[RECOVAR](https://pmc.ncbi.nlm.nih.gov/articles/PMC11892586/) already computes nonlinear
[paths through a deconvolved density in PCA space](https://ma-gilles.github.io/recovar/guide/conformational-density/).
The experiment here fits a generative distribution over coefficients directly to conditional
particle likelihoods and asks whether its predictive and angular gains justify the fit.
[cryoDRGN](https://pmc.ncbi.nlm.nih.gov/articles/PMC8183613/)
learns a neural representation of heterogeneous volumes. The specific hypothesis here is that
a small decoder over **fixed eigenvolume coefficients**, trained from cached particle-specific
likelihoods and judged through conventional weighted reconstruction, buys useful accuracy.
Establishing priority would require a separate literature review.

## Progress and final report

2026-12-30. Planning and review only. The revised sequence puts the oracle before the first
decoder, separates occupancy from the curvature controls and strengthens the XD comparison.
The solve replay, contrast mismatch, weight truncation and optimizer counter were checked
against the source. No SIMPLE cache replay, simulation or map study has run. The useful
margins and availability of EMPIAR-10180 remain open.

Design arithmetic check on 2026-12-30. In 120 small NumPy cases (seed 41140, coefficient
dimensions 2–6, including missing directions and zero thickness), direct Gaussian conditioning
in observation space agreed with the expanded score and both posterior moments to maximum
absolute errors of 1.07e-14 and 1.78e-15 respectively. Direct centered scatter agreed with
the moment expansion to 3.56e-15. The exact binomial tails and screening bounds were also
checked. These checks cover algebra only and set no implementation tolerances.

Append one dated entry per phase with machine, revision, changes, inputs, seeds, commands,
artifact locations and hashes, exit evidence, failures, deviations, decisions and remaining
work. End with a table by dataset, rank, dimension, decoder and prior showing predictive
gain, motion error, coverage and width, map quality, wall time and peak memory. State which
model, if any, earned integration, whether smooth features sufficed, which claims remain
conditional and what the maintainer must review before any release.
