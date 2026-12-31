!@descr: module defining the user interfaces for heterogeneity-analysis programs in the simple_exec suite
module simple_ui_heterogeneity
use simple_ui_modules
use simple_defs_flex,      only: COV_LP_DEFAULT
use simple_defs_consensus, only: DEFAULT_CONSENSUS
implicit none

type(category_descriptor), parameter :: UI_CATEGORY = &
    category_descriptor('heterogeneity', 'Heterogeneity Analysis', 65)
type(ui_program),          target    :: flex_pca
type(ui_program),          target    :: refine3D_states
type(ui_program),          target    :: refine3D_states_cavgs
type(ui_program),          target    :: classify3D_refs
type(ui_program),          target    :: ptcl_consensus
type(ui_program),          target    :: ptcl_consensus_report

contains

    subroutine construct_heterogeneity_programs(prgtab)
        class(ui_hash), intent(inout) :: prgtab
        call new_flex_pca(prgtab)
        call new_refine3D_states(prgtab)
        call new_refine3D_states_cavgs(prgtab)
        call new_classify3D_refs(prgtab)
        call new_ptcl_consensus(prgtab)
        call new_ptcl_consensus_report(prgtab)
    end subroutine construct_heterogeneity_programs

    subroutine new_flex_pca( prgtab )
        class(ui_hash), intent(inout) :: prgtab
        call flex_pca%new(&
            &'flex_pca',&
            &'Projection-aware covariance heterogeneity states',&
            &'fits a sigma-whitened low-rank 3D covariance factor directly from fixed-pose particles, performs MAP latent inference, and reconstructs combined/even/odd kernel states without a diffusion graph',&
            &'simple_exec',&
            &.true., &
            &visibility=UI_VIS_STANDARD, display_name='Covariance Heterogeneity States')
        call flex_pca%add_input(UI_IMG, 'vol1', 'file', &
            'Consensus mean volume', 'Fixed mean subtracted from every particle; when omitted, the &
            &project consensus map (out segment, state 1) at native sampling is used', &
            'e.g. vol1.mrc (consensus mean)', .false., '', &
            &visibility=UI_VIS_STANDARD)
        call flex_pca%add_input(UI_FILT, 'neigs', 'num', &
            'Covariance components (default 10)', 'Number of fitted low-rank covariance factors; capped at 48. &
            &Over-ranking dilutes cross-half reproducibility (cnga1: 9 of 10 reproducible at 10, 3 of 32 at 32; &
            &TRPM4 kept 10 of 10 at 10 and 2 of 20 at 20) and the fit cost grows as the square of the rank', &
            '# components', .false., 10.0, &
            &visibility=UI_VIS_STANDARD)
        call flex_pca%add_input(UI_FILT, 'npreimages', 'num', &
            'Max state volumes (default 4)', &
            'Upper bound on the number of delivered states; states left without particles are dropped, so the &
            &delivered count can be lower', &
            'max # states 3-32', .false., 4.0, &
            &visibility=UI_VIS_STANDARD, preserve_default=.true.)
        call flex_pca%add_input(UI_FILT, 'rec_states', 'binary', &
            'Reconstruct the state volumes (default yes)', &
            'no delivers the latent embedding, the state labels and the tables in seconds, without &
            &reconstructing any map -- the maps are the dominant cost of a run(yes|no){yes}', &
            '', .false., 'yes', &
            &choices=ui_choices([character(len=3) :: 'yes', 'no']), &
            &visibility=UI_VIS_STANDARD)
        call flex_pca%add_input(UI_FILT, 'rec_states_box', 'num', 'Box of the delivered state maps (default 0 = particle box)', &
            'Box the final state maps are reconstructed at; 0 keeps the particle box', 'box{0}', .false., 0., &
            &visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_FILT, 'state_axis', 'num', &
            'Latent axis the states are clustered along (default 0 = all components)', &
            'With 0 the states are the clusters of the deconvolution mixture over all retained components. &
            &A positive value clusters the particles along that single component with a Gaussian mixture of &
            &npreimages components, whose responsibilities are the state weights', &
            'component index', .false., 0.0, &
            &visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_FILT, 'nkern', 'num', &
            'Latent components entering the state stage (default 0 = all)', &
            'Decouples the state stage from neigs. neigs sets how many eigenvolumes are estimated; &
            &nkern sets how many of them define "nearby" for target placement and the state weights. &
            &Components past the first few are usually dominated by fitting noise, and each one still &
            &contributes to the latent distance, so leaving them in lets noise directions decide &
            &which particles pool at a target and drives every state map toward the consensus. Rank &
            &components by observed spread over posterior variance and keep those above ~1.5', &
            'leading components, 0=all', .false., 0.0, &
            &visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_PARM, 'infile', 'file', &
            'Cached embedding to resume from', &
            'Path to a flex_pca_embedding.bin written by an earlier run. Skips the covariance &
            &basis fit and the per-particle embedding (~77% of the runtime) and re-enters at the &
            &state-weighting stage, so a different npreimages/min_neff/state_axis can be tried &
            &without refitting. The cache is tied to the particle selection it was built from', &
            'e.g. flex_pca_embedding.bin', .false., '', &
            &visibility=UI_VIS_ADVANCED)
        ! min_neff is not a flex_pca UI input; params%min_neff (default 2000) still sets the state-pruning
        ! and GMM-island floors of run_flex_pca.
        call flex_pca%add_input(UI_FILT, 'column_separation', 'num', &
            'Minimum grid separation between columns (default 2)', &
            'Selected frequencies closer than this are suppressed; also decorrelates the column noise', &
            'grid units', .false., 2.0, &
            &visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_SRCH, 'n_probe_iters', 'num', &
            'Half-set EM iterations (default 4)', &
            'EM iterations refining the covariance basis. Two fits on disjoint particle halves each run &
            &this many iterations; after their merge, one joint EM iteration over all particles follows, &
            &which this count does not include. More iterations raise the likelihood but lowered cross-half &
            &reproducibility on low-SNR data. At least 2, as the half-set merge needs', &
            '# iterations >= 2', .false., 4.0, &
            &visibility=UI_VIS_ADVANCED, preserve_default=.true.)
        ! lp/smpd_target/box_crop are derived from the project (derive_flex_pca_sampling); preserve_default
        ! keeps the declared values
        call flex_pca%add_input(UI_FILT, 'lp', 'num', &
            'Variance resolution limit (default 16 A)', &
            'Resolution to which the variability is resolved. It sets the working sampling to lp/2.5 and the &
            &working box from it (magic-box autoscale, never finer than the data, floor 64). With an explicit &
            &box_crop, lp instead defaults to 2.5*smpd_crop', &
            'low-pass limit in Angstroms', .false., COV_LP_DEFAULT, &
            &group="regularization", visibility=UI_VIS_STANDARD, preserve_default=.true.)
        call flex_pca%add_input(UI_PARM, smpd_target, required_override=.false., &
            label_override='Working sampling distance (expert alias of lp; default lp/2.5)', &
            help_override='Sampling distance of the covariance lattice in Angstroms. Ignored when lp is given; &
            &the default is lp/2.5 = 6.4 A', &
            group="regularization", visibility=UI_VIS_DEVELOPER, preserve_default=.true.)
        call flex_pca%add_input(UI_PARM, 'box_crop', 'num', &
            'Working box size (override; default from lp)', 'Even box used for covariance fitting and &
            &the latent embedding. Normally derived from lp (sampling lp/2.5) through the magic-box autoscale (never finer &
            &than the data, floor 64); set it only to pin a box for tests', &
            'pixels', .false., 0.0, &
            &visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_PARM, 'oritype', 'str', &
            'Particle orientation segment', 'Fixed to ptcl3D', 'ptcl3D', .false., 'ptcl3D', &
            &visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_PARM, 'umap', 'binary', &
            'UMAP plot of the final embedding', &
            'Write flex_pca_umap.txt: 2-D UMAP coordinates of a bounded subsample of the final all-N latent &
            &embedding, for plotting. Serial and not part of state placement', &
            '(yes|no){yes}', .false., 'yes', &
            &choices=ui_choices([character(len=3) :: 'yes', 'no']), &
            &visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_MASK, mskdiam, required_override=.false., &
            group="mask", visibility=UI_VIS_STANDARD)
        call flex_pca%add_input(UI_FILT, 'maxits_rec', 'num', 'PCG maximum iterations', &
            &'Iterations of each PCG basis solve from zero (every M-step and the merge''s joint solve)', &
            &'iterations{2}', .false., 2., visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_FILT, 'rtol', 'num', 'PCG relative residual tolerance', &
            &'Stop at this true L2 relative residual (a diminishing-returns stop on the update applies too); &
        &<=0, the default, runs exactly maxits_rec iterations', 'tolerance{0}', &
            &.false., 0., visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_FILT, 'mskfile', 'file', 'PCG support-constraint mask volume', &
            &'Real-space [0,1] mask volume at the project box installed as the hard support of every PCG solve &
        &(state maps and basis); spherical mskdiam support when absent; with mode=tree it also multiplies the variance &
        &mask of every node', &
            &'e.g. automask3D_state01.mrc', .false., '', group="mask", visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_COMP, 'nparts', 'num', 'Fit partitions', &
            &'Omit or use 1 for shared memory. Use 0 to plan local workers for a fresh single fit, &
            &or give a fixed number of parts above 1', 'parts', .false., 1., group="compute", visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_COMP, 'ncunits', 'num', 'Concurrent parts', &
            &'Limit the number of fixed parts running together. Leave out with nparts=0', &
            &'parts', .false., 0., group="compute", visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_COMP, ncpus, group="compute", visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_COMP, ngpus, group="compute", visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_COMP, mlx, label_override='GPU acceleration of fitting and state maps', &
            &help_override='Use no for CPU, auto for eligible GPU stages, or yes to require the GPU. '//&
            &'Distributed GPU fits require local workers. State-map reconstruction checks GPU capacity separately.', &
            &group="compute", visibility=UI_VIS_ADVANCED)
        call flex_pca%add_input(UI_COMP, nthr, label_override='Threads per fit or worker', &
            &help_override='Omit or use 0 to divide the available cores among local workers. Specify a positive count '//&
            &'per worker for distributed cluster jobs and scripts.', required_override=.false., group="compute", &
            &visibility=UI_VIS_STANDARD, preserve_default=.true.)
        call flex_pca%add_input(UI_FILT, 'min_state_frac', 'num', &
                    'Minimum state population fraction (default 0 = off)', &
                    'Population floor: every delivered state must hold at least this fraction of the embedded &
            &particles. Under-populated clusters are dropped, the targets re-placed on the retained &
            &particles with the count raised by the deficit until npreimages states qualify, and the &
            &dropped or unassigned particles receive a random label among the delivered states, which &
            &are then reconstructed from their hard labels', &
                    'fraction of particles 0-1', .false., 0.0, &
                &visibility=UI_VIS_STANDARD)
        call flex_pca%add_input(UI_PARM, 'mode', 'multi', 'One fit or the state tree (default single)', &
            &'single runs one flex_pca fit; tree splits the particles recursively: at every node flex_pca, refine3D of its &
        &states and a split by occupied state, the root fit focused by a variance mask from its whole-map states&
        &(single|tree){single}', '', .false., 'single', &
            &choices=ui_choices([character(len=6) :: 'single', 'tree']), visibility=UI_VIS_STANDARD)
        call flex_pca%add_input(UI_PARM, 'maxdepth', 'num', 'Deepest tree level split further (default 0 = no cap)', &
            &'mode=tree: nodes below this depth are leaves without a fit; the root is depth 1', 'depth{0}', .false., 0., visibility=UI_VIS_ADVANCED)
        call add_ui_program('flex_pca', flex_pca, prgtab, UI_CATEGORY)
    end subroutine new_flex_pca

    subroutine new_refine3D_states( prgtab )
        class(ui_hash), intent(inout) :: prgtab
        call refine3D_states%new(&
            &'refine3D_states',&
            &'Refine conformational states from a same-lineage particle orientation scaffold',&
            &'refines conformational states from existing particle poses. Input without state labels is split into states by flex PCA; the pose policy searches a local neighborhood or permits global matching',&
            &'simple_exec',&
            &.true.,&
            &visibility=UI_VIS_STANDARD, display_name='Conformational State Refinement')
        call refine3D_states%add_input(UI_SRCH, maxits, required_override=.false., group='search', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_SRCH, nstates, required_override=.false., group='search', visibility=UI_VIS_STANDARD)
        call refine3D_states%add_input(UI_SRCH, mirr_proj, group='search', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_SRCH, 'sigma2_anneal', 'binary', 'Anneal smoothed noise for matching', &
            &'Score against the starting noise spectra, log-smoothed, over the frequency march and reach model-based '//&
            &'noise over its last three iterations. Reconstruction retains measured spectra(yes|no){yes}', &
            &'', .false., 'yes', group='search', choices=ui_choices([character(len=3) :: 'yes', 'no']), &
            &visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_SRCH, 'min_state_frac', 'num', 'Minimum flex state population fraction', &
            &'For state=0/1 input, initialized by flex PCA (nstates>=3), every initial state must hold at least this fraction of the particles; under-populated &
        &flex clusters are dropped and their particles randomized over the delivered states. By default 0.1', &
            &'fraction of particles', .false., 0.1, group='search', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_SRCH, 'nsample', 'num', 'Particle sample target', &
            &'Particles sampled per iteration; set 0 to derive the automatic target from the number of states', &
            &'particles (0=automatic)', .false., 0., group='search', visibility=UI_VIS_DEVELOPER, preserve_default=.true.)
        call refine3D_states%add_input(UI_SRCH, 'nspace', 'num', 'Continuous view bank size', &
            &'Directions per state when cont_view is active', '# projections', .false., 1000., group='search', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_SRCH, cont_view, group='search', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_SRCH, 'pose_policy', 'multi', 'Pose-search policy', &
            &'Pose-search policy(local|global){global}. Local uses the current geometric neighborhood; global permits full probabilistic matching', &
            &'local or global', .false., 'global', group='search', &
            &choices=ui_choices([character(len=6) :: 'local', 'global']), visibility=UI_VIS_STANDARD)
        call refine3D_states%add_input(UI_SRCH, 'local_ang_bound', 'num', 'Local projection-angle bound', &
            &'Advanced override for the automatically derived local projection-direction neighborhood in degrees', &
            &'degrees (-1=automatic)', .false., -1., group='search', visibility=UI_VIS_DEVELOPER)
        call refine3D_states%add_input(UI_SRCH, 'local_shift_bound', 'num', 'Local shift bound', &
            &'Advanced override for the automatically derived local translational half-width in pixels', &
            &'pixels (-1=automatic)', .false., -1., group='search', visibility=UI_VIS_DEVELOPER)
        call refine3D_states%add_input(UI_SRCH, pgrp, group='search', visibility=UI_VIS_STANDARD)
        call refine3D_states%add_input(UI_SRCH, 'center', 'binary', 'Center reference volume(s)', &
            &'Center reference volume(s) by their center of gravity and map shifts back to the particles(yes|no){no}', '', &
            &.false., 'no', group='search', choices=ui_choices([character(len=3) :: 'yes', 'no']), visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_SRCH, 'continue', 'binary', 'Continue previous refinement', &
            &'Continue previous refinement(yes|no){no}', '', .false., 'no', group='search', &
            &choices=ui_choices([character(len=3) :: 'yes', 'no']), visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_SRCH, 'overlap', 'num', 'State-overlap convergence target', &
            &'Required overlap of state assignments for convergence during frequency marching', 'overlap fraction', &
            &.false., .99, group='search', visibility=UI_VIS_DEVELOPER)
        call refine3D_states%add_input(UI_FILT, 'filt_mode', 'multi', 'Filtering mode', &
            &'Filtering mode(fsc|nonuniform_lpset|none){nonuniform_lpset}', '', .false., 'nonuniform_lpset', group='filter', &
            &choices=ui_choices([character(len=16) :: 'fsc', 'nonuniform_lpset', 'none']), visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_FILT, 'lpstart', 'num', 'Starting low-pass limit', &
            &'Starting low-pass limit for the common frequency schedule across states', 'low-pass limit in Angstroms', &
            &.false., 10., group='filter', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_FILT, 'lpstop', 'num', 'Final low-pass limit', &
            &'Final low-pass limit for the common frequency schedule across states', 'low-pass limit in Angstroms', &
            &.false., 6., group='filter', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_FILT, ml_reg, group='filter', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_FILT, envmsklp, group='filter', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_MASK, mskdiam, group='mask', visibility=UI_VIS_STANDARD)
        call refine3D_states%add_input(UI_MASK, automsk_refine3D, group='mask', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_MASK, 'mskfile', 'file', 'Focus mask', &
            &'Real-space [0,1] weights at the particles'' box, in the reference''s frame: the region whose detail drives '//&
            &'alignment. Sets automsk=file, which needs a nonuniform filt_mode: the NU filter keeps its local cutoff inside '//&
            &'the mask and takes its coarsest outside; the PCG support and every FSC mask stay the density envelope', &
            &'e.g. focusmask.mrc', .false., '', group='mask', &
            &visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_MASK, nu_evidence_lp, group='mask', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_MASK, nu_msk_sig, group='mask', visibility=UI_VIS_ADVANCED)
        call refine3D_states%add_input(UI_MASK, envfsc, group='mask', visibility=UI_VIS_ADVANCED)
        call add_3D_layout_inputs(refine3D_states, require_parts=.true.)
        call add_ui_program('refine3D_states', refine3D_states, prgtab, UI_CATEGORY)
    end subroutine new_refine3D_states

    subroutine new_refine3D_states_cavgs( prgtab )
        class(ui_hash), intent(inout) :: prgtab
        call refine3D_states_cavgs%new(&
            &'refine3D_states_cavgs',&
            &'Refine conformational states of class-expansion sub-class averages',&
            &'sorts the sub-class averages of cls_expansion into conformational states: flex PCA initializes the states on the even and odd class averages, the refine3D_states frequency march refines them with PCG reconstruction, and the states are handed back to the particles',&
            &'simple_exec',&
            &.true.,&
            &visibility=UI_VIS_DEVELOPER, display_name='Class-Average State Refinement')
        call refine3D_states_cavgs%add_input(UI_SRCH, maxits, required_override=.false., group='search', visibility=UI_VIS_ADVANCED)
        call refine3D_states_cavgs%add_input(UI_SRCH, nstates, required_override=.false., group='search', visibility=UI_VIS_STANDARD)
        call refine3D_states_cavgs%add_input(UI_SRCH, mirr_proj, group='search', visibility=UI_VIS_ADVANCED)
        call refine3D_states_cavgs%add_input(UI_SRCH, 'min_state_frac', 'num', 'Minimum flex state population fraction', &
            &'For class averages without multi-state labels, initialized by flex PCA (nstates>=3), every initial state must hold &
        &at least this fraction of the class-average rows{0.1}', &
            &'fraction of rows', .false., 0.1, group='search', visibility=UI_VIS_ADVANCED)
        call refine3D_states_cavgs%add_input(UI_SRCH, 'pose_policy', 'multi', 'Pose-search policy', &
            &'Pose-search policy(local|global){global}. Local uses the current geometric neighborhood; global permits full probabilistic matching', &
            &'local or global', .false., 'global', group='search', &
            &choices=ui_choices([character(len=6) :: 'local', 'global']), visibility=UI_VIS_STANDARD)
        call refine3D_states_cavgs%add_input(UI_SRCH, pgrp, group='search', visibility=UI_VIS_STANDARD)
        call refine3D_states_cavgs%add_input(UI_SRCH, 'overlap', 'num', 'State-overlap convergence target', &
            &'Required overlap of state assignments for convergence during frequency marching', 'overlap fraction', &
            &.false., .99, group='search', visibility=UI_VIS_DEVELOPER)
        call refine3D_states_cavgs%add_input(UI_FILT, 'lpstart', 'num', 'Starting low-pass limit', &
            &'Starting low-pass limit of the frequency march, also the covariance band of the flex PCA initialization', &
            &'low-pass limit in Angstroms', .false., 10., group='filter', visibility=UI_VIS_ADVANCED)
        call refine3D_states_cavgs%add_input(UI_FILT, 'lpstop', 'num', 'Final low-pass limit', &
            &'Final low-pass limit of the frequency march', 'low-pass limit in Angstroms', &
            &.false., 6., group='filter', visibility=UI_VIS_ADVANCED)
        call refine3D_states_cavgs%add_input(UI_FILT, ml_reg, group='filter', visibility=UI_VIS_ADVANCED)
        call refine3D_states_cavgs%add_input(UI_MASK, mskdiam, group='mask', visibility=UI_VIS_STANDARD)
        call add_3D_layout_inputs(refine3D_states_cavgs, require_parts=.true.)
        call add_ui_program('refine3D_states_cavgs', refine3D_states_cavgs, prgtab, UI_CATEGORY)
    end subroutine new_refine3D_states_cavgs

    subroutine new_classify3D_refs( prgtab )
        class(ui_hash), intent(inout) :: prgtab
        type(ui_param) :: reference_states
        call classify3D_refs%new(&
            &'classify3D_refs',&
            &'Classify particles against supplied references and reconstruct the resulting state maps',&
            &'competitively classifies particles against a complete set of references that may have independent provenance, then reconstructs maps from the resulting hard assignments',&
            &'simple_exec',&
            &.true.,&
            &visibility=UI_VIS_STANDARD, display_name='Reference-guided 3D Classification')
        call classify3D_refs%add_input(UI_IMG, 'vol1', 'file', 'Reference volume', &
            &'First member of the complete vol1..volN fixed-reference set', 'input volume e.g. vol1.mrc', .false., 'vol1.mrc', &
            &visibility=UI_VIS_STANDARD)
        call classify3D_refs%add_input(UI_SRCH, 'maxits', 'num', 'Maximum iterations', &
            &'Total number of frequency-marched classification iterations; must be >= 1', 'iterations{50}', &
            &.false., 50., group='search', visibility=UI_VIS_ADVANCED, preserve_default=.true.)
        call reference_states%set_param('nstates', 'num', 'Number of states', &
            &'By default the number of supplied references; at least 2, with every reference vol1..volN given', '', .false., 0.)
        reference_states%has_default = .false.
        call reference_states%set_placeholder('', '3')
        call classify3D_refs%add_input(UI_SRCH, reference_states, preserve_default=.true., group='search', &
            &visibility=UI_VIS_STANDARD)
        call classify3D_refs%add_input(UI_SRCH, 'nsample', 'num', 'Particle sample target per state', &
            &'Particles sampled per iteration per state', 'particles{10000}', .false., 10000., group='search', &
            &visibility=UI_VIS_DEVELOPER, preserve_default=.true.)
        call classify3D_refs%add_input(UI_SRCH, 'nspace', 'num', 'Continuous view bank size', &
            &'Directions per state when cont_view is active', '# projections', .false., 1000., group='search', &
            &visibility=UI_VIS_ADVANCED, preserve_default=.true.)
        call classify3D_refs%add_input(UI_SRCH, cont_view, group='search', visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_SRCH, pgrp, group='search', visibility=UI_VIS_STANDARD)
        call classify3D_refs%add_input(UI_SRCH, 'center', 'binary', 'Center reference volume(s)', &
            &'Center reference volume(s) and map shifts back to particles(yes|no){no}', '', .false., 'no', group='search', &
            &choices=ui_choices([character(len=3) :: 'yes', 'no']), visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_FILT, 'filt_mode', 'multi', 'Filtering mode', &
            &'Filtering mode(nonuniform_lpset|none){nonuniform_lpset}', '', .false., 'nonuniform_lpset', group='filter', &
            &choices=ui_choices([character(len=16) :: 'nonuniform_lpset', 'none']), visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_FILT, 'lpstart', 'num', 'Starting low-pass limit', &
            &'Starting low-pass limit for frequency-marched classification', 'low-pass limit in Angstroms', .false., 10., &
            &group='filter', visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_FILT, 'lpstop', 'num', 'Final low-pass limit', &
            &'Final low-pass limit for frequency-marched classification', 'low-pass limit in Angstroms', .false., 6., &
            &group='filter', visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_FILT, ml_reg, group='filter', visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_FILT, envmsklp, group='filter', visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_MASK, mskdiam, group='mask', visibility=UI_VIS_STANDARD)
        call classify3D_refs%add_input(UI_MASK, automsk_refine3D, group='mask', visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_MASK, 'mskfile', 'file', 'Focus mask', &
            &'Real-space [0,1] weights at the particles'' box, in the reference''s frame: the region whose detail drives '//&
            &'alignment. Sets automsk=file, which needs a nonuniform filt_mode: the NU filter keeps its local cutoff inside '//&
            &'the mask and takes its coarsest outside; the PCG support and every FSC mask stay the density envelope', &
            &'e.g. focusmask.mrc', .false., '', group='mask', &
            &visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_MASK, nu_evidence_lp, group='mask', visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_MASK, nu_msk_sig, group='mask', visibility=UI_VIS_ADVANCED)
        call classify3D_refs%add_input(UI_MASK, envfsc, group='mask', visibility=UI_VIS_ADVANCED)
        call add_3D_layout_inputs(classify3D_refs, require_parts=.true.)
        call add_ui_program('classify3D_refs', classify3D_refs, prgtab, UI_CATEGORY)
    end subroutine new_classify3D_refs

    subroutine new_ptcl_consensus( prgtab )
        class(ui_hash), intent(inout) :: prgtab
        type(ui_param) :: inferred_states
        ! PROGRAM SPECIFICATION
        call ptcl_consensus%new('ptcl_consensus', 'Combine corresponding particle solutions', &
            &'Match labels and register orientations and shifts from projects with the same particles and halves. &
            &Use the first project as frame and hand reference. Fallback poses remain active for search.', &
            &'simple_exec', .true., visibility=UI_VIS_DEVELOPER, display_name='Particle consensus')
        call ptcl_consensus%add_input(UI_FILE, projtab, required_override=.true., &
            &help_override='Ordered table of SIMPLE projects. Relative paths start at the table directory.', &
            &group='data', visibility=UI_VIS_STANDARD)
        call ptcl_consensus%add_input(UI_FILE, projfile, required_override=.false., &
            &label_override='Target project (defaults to first entry in projtab)', &
            &help_override='Copy the first listed project or specify another target. An in-place run needs a separate target.', &
            &group='data', visibility=UI_VIS_STANDARD)
        call ptcl_consensus%add_input(UI_PARM, 'consensus', 'multi', 'Consensus quantity', &
            &'3D state vote, fixed-label poses or joint labels and poses', '', .false., DEFAULT_CONSENSUS, &
            &choices=ui_choices([character(len=5) :: 'state','pose','joint']), group='data', visibility=UI_VIS_STANDARD)
        call ptcl_consensus%add_input(UI_PARM, 'oritype', 'multi', 'Particle field', &
            &'Particle orientations(ptcl2D|ptcl3D){ptcl3D}', '', .false., 'ptcl3D', &
            &choices=ui_choices([character(len=6) :: 'ptcl2D','ptcl3D']), group='data', visibility=UI_VIS_STANDARD)
        call inferred_states%set_param('nstates', 'num', 'Number of 3D states (inferred from particle labels if omitted)', &
            &'Omit to use the highest active state label. Up to eight states are supported.', '', .false., 0.)
        inferred_states%has_default = .false.
        call inferred_states%set_placeholder('', '2')
        call ptcl_consensus%add_input(UI_SRCH, inferred_states, preserve_default=.true., &
            &group='state', visibility=UI_VIS_STANDARD, activation=ui_activation_equals_any('oritype', ['ptcl3D']))
        call ptcl_consensus%add_input(UI_SRCH, pgrp, required_override=.false., preserve_default=.true., &
            &label_override='Point-group symmetry (required for 3D poses)', &
            &help_override='For 3D poses specify the group shared by all runs and states. Use c1 for no symmetry. Leave blank for 2D.', &
            &group='state', visibility=UI_VIS_STANDARD, activation=ui_activation_equals_any('consensus', [character(len=5) :: 'pose','joint']))
        call ptcl_consensus%add_input(UI_PARM, prune, group='data', visibility=UI_VIS_ADVANCED)
        call ptcl_consensus%add_input(UI_FILE, 'package_dir', 'dir', 'Dataset package folder', &
            &'New folder for the dataset package of a 3D pose or joint consensus: the target''s selected particles, &
            &a relocatable project of them with their 2D solution, the consensus reference and the maps of the consensus poses', &
            &'e.g. bgal', .false., '', group='data', visibility=UI_VIS_ADVANCED, &
            &activation=ui_activation_equals_any('consensus', [character(len=5) :: 'pose','joint']))
        call ptcl_consensus%add_input(UI_MASK, mskdiam, required_override=.false., &
            &help_override='Mask diameter of the package''s reconstruction and of the solve3D its README names. &
            &Required with package_dir', group='mask', visibility=UI_VIS_ADVANCED, &
            &activation=ui_activation_equals_any('consensus', [character(len=5) :: 'pose','joint']))
        call ptcl_consensus%add_input(UI_COMP, nthr, group='compute', visibility=UI_VIS_STANDARD)
        call add_ui_program('ptcl_consensus', ptcl_consensus, prgtab, UI_CATEGORY)
    end subroutine new_ptcl_consensus

    subroutine new_ptcl_consensus_report( prgtab )
        class(ui_hash), intent(inout) :: prgtab
        ! PROGRAM SPECIFICATION
        call ptcl_consensus_report%new('ptcl_consensus_report', 'Score a project against a particle consensus reference', &
            &'Register the 3D poses of a project on the same images to the consensus_reference.txt of a 3D pose or &
            &joint ptcl_consensus run. Report coverage and full rotation angles to the consensus. The project is &
            &not changed.', 'simple_exec', .false., visibility=UI_VIS_DEVELOPER, display_name='Particle consensus report')
        call ptcl_consensus_report%add_input(UI_FILE, projfile, &
            &help_override='Project with the same ordered particle images, halves and point group as the consensus', &
            &group='data', visibility=UI_VIS_STANDARD)
        call ptcl_consensus_report%add_input(UI_FILE, 'infile', 'file', 'Consensus reference', &
            &'consensus_reference.txt written by ptcl_consensus with consensus=pose or joint', &
            &'e.g. consensus_reference.txt', .true., '', group='data', visibility=UI_VIS_STANDARD)
        call ptcl_consensus_report%add_input(UI_COMP, nthr, required_override=.false., group='compute', &
            &visibility=UI_VIS_ADVANCED)
        call add_ui_program('ptcl_consensus_report', ptcl_consensus_report, prgtab, UI_CATEGORY)
    end subroutine new_ptcl_consensus_report

end module simple_ui_heterogeneity
