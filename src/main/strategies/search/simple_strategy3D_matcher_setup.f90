!@descr: the 3D matcher's start: what a pass does by its mode, its sample, its batches, its references and their GPU form
submodule (simple_strategy3D_matcher) simple_strategy3D_matcher_setup
implicit none
#include "simple_local_flags.inc"

contains

    ! The pass's start on the caller's params, build and cline: what it does by its mode, its allocation record, the
    ! halves, the band its references travel with, and its sample
    module subroutine new( self, params, build, cline, which_iter, l_write_partial_recs )
        use simple_node, only: host_bytes_held
        class(strategy3D_matcher), target, intent(inout) :: self
        class(parameters),         target, intent(inout) :: params
        class(builder),            target, intent(inout) :: build
        class(cmdline),            target, intent(inout) :: cline
        integer,                           intent(in)    :: which_iter
        logical,                           intent(in)    :: l_write_partial_recs
        call self%kill
        self%params => params
        self%build  => build
        self%cline  => cline
        self%which_iter           = which_iter
        self%l_write_partial_recs = l_write_partial_recs
        call check_pass_team('refine3D_exec')
        ! the weighted insertion's cone bounds its rim displacement by the matching low-pass limit when the command
        ! line sets one (the stage entries); without one the pre-step's own parameters held the default limit, which
        ! never bound a cone, while the strategy's lp at a later iteration is the previous iteration's adopted band
        self%lp_cone = 0.
        if( self%cline%defined('lp') ) self%lp_cone = self%cline%get_rarg('lp')
        self%rss_after_teardown      = -1_int64
        self%rss_after_reconstruction = -1_int64
        self%rt_cart_refs   = 0.
        self%cart_ref_bytes = 0_int64
        ! what the process holds beside the spectra it kept, which the pass counts as its own buffer
        self%held_start = max(0_int64, get_current_footprint_bytes() - pass_spectra%bytes())
        self%held_host  = max(0_int64, host_bytes_held() - pass_spectra%bytes())
        ! a resident lane runs many passes: its part's peak is the pass's, not the process's
        if( self%params%l_distr_worker ) call mem_span_begin
        call self%init_ctrl()
        self%l_card_resid = .false.
        self%l_card_view_resid = .false.
        ! a part of a planned layout takes its budgets, threads and GPU share from its allocation record
        self%l_alloc = .false.
        if( self%params%l_distr_worker )then
            call self%alloc%read_part(self%alloc_status)
            self%l_alloc = self%alloc_status == 0
            if( self%l_alloc ) self%launch_cores = cpu_list(.false.)
        endif
        if( self%ctrl%do_bench )then
            self%t_startup = tic()
            self%t_tot     = self%t_startup
        endif
        call self%ensure_even_odd_partition()
        if( self%ctrl%do_bench ) self%rt_halves = toc(self%t_startup)
        self%has_been_searched = .not. self%build%spproj%is_virgin_field(self%params%oritype)
        ! the band limit of the pass travels with its references (6.6): a Cartesian pass reads
        ! its reference volumes here, before an empty partition's sigma2 output needs it
        if( self%params%l_cart_refine )then
            if( self%ctrl%do_bench ) self%t_cart_refs = tic()
            call read_cart_refvols(self%params, self%build)
            if( self%ctrl%do_bench )then
                self%rt_cart_refs   = toc(self%t_cart_refs)
                self%cart_ref_bytes = self%build%cftc%get_ref_bytes()
            endif
        else
            call adopt_reprojection_model_range(self%params, self%build)
        endif
        if( self%ctrl%do_bench ) self%t_step = tic()
        call self%sample_particles_for_update
        if( self%ctrl%do_bench ) self%rt_sample = toc(self%t_step)
    end subroutine new

    ! the batches, the references with their sigma2 and GPU form, the memoized terms and the search's per-thread state
    module subroutine prepare_references( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( self%ctrl%do_bench ) self%t_step = tic()
        call self%prepare_particles_batches
        if( self%ctrl%do_bench )then
            self%rt_batches = toc(self%t_step)
            ! the Cartesian reference read is reported as reference preparation
            self%rt_startup = toc(self%t_startup) - self%rt_cart_refs
            self%rt_build_batch_ptcls = 0.0
            self%rt_alloc_ptcl_imgs   = 0.0
            self%rt_prep_refs = 0.0
            self%rt_memoize_refs      = 0.0
            self%rt_prep_orisrch      = 0.0
            self%rt_align             = 0.0
            self%rt_projio            = 0.0
            self%rt_rec               = 0.0
            self%rt_rec_accum         = 0.0
            self%rt_rec_write         = 0.0
        endif
        call self%prepare_refs_sigmas_and_pftc()
        ! the band the pass allocates for: the reprojection model's, which a stage's first iteration may widen
        self%band_used = self%params%kfromto
        if( .not. self%params%l_cart_refine ) self%band_used = self%build%pftc%get_kfromto()
        if( self%ctrl%do_bench ) self%t_memoize_refs = tic()
        ! the memoized reference terms: the fill of the pipeline scores with them
        self%gpu_resident = 0_int64
        if( .not. self%params%l_cart_refine ) call self%build%pftc%memoize_refs(eulspace=self%build%eulspace)
        ! the view cost's device loaded its references when it was adopted; the matching device loads with the pipeline
        call self%gpu_pass%note_resident
        self%gpu_resident = self%gpu_pass%resident
        ! the phase peaks: references (with the device upload), alignment, partial reconstruction
        call mem_report('match.refs.end', boundary=.true.)
        if( self%ctrl%do_bench )then
            self%rt_memoize_refs = toc(self%t_memoize_refs)
            self%t_prep_orisrch  = tic()
        endif
        call prep_strategy3D(self%params, self%build)
        ! the classic climb's scores from the card: its references are loaded once the search knows which states exist
        call self%gpu_pass%load_rows(self%params, self%build%pftc, self%batchsz_max)
        ! where the card holds the climb's particles, their residuals come from there
        if( self%gpu_pass%l_rows ) self%l_card_resid = allocated(self%gpu_pass%ptcls)
        self%gpu_resident = max(self%gpu_resident, self%gpu_pass%resident)
        ! the polar shift map of the classic modes under the key
        self%l_map_classic = self%params%l_centring .and. self%params%l_doshift .and. .not. str_has_substr(self%params%refine, 'prob')
        if( self%l_map_classic .and. .not. self%gpu_pass%l_poses ) call setup_shiftmap_srch(self%params, self%build)
    end subroutine prepare_references

    module subroutine init_ctrl( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        self%ctrl%refine_mode   = trim(self%params%refine)
        self%ctrl%oritype       = trim(self%params%oritype)
        self%ctrl%do_prob_align = self%params%l_prob_align_mode
        self%ctrl%do_bench      = L_BENCH_GLOB
        self%ctrl%do_sigma_mode = (self%ctrl%refine_mode == 'sigma')
        self%ctrl%do_emit_sigma = self%params%cc_objfun == OBJFUN_EUCLID .or. trim(self%params%cc_emit_sigma) == 'yes'
        self%ctrl%do_write_oris = .not. self%ctrl%do_sigma_mode
        select case(self%ctrl%refine_mode)
            case('eval','sigma')
                self%ctrl%do_write_partial_recs = .false.
            case default
                self%ctrl%do_write_partial_recs = self%l_write_partial_recs
        end select
        ! a Cartesian pass prepares its particles from the raw images
        self%ctrl%do_keep_spectra = self%params%box_crop < self%params%box .and. .not. self%params%l_cart_refine
        ! the probabilistic pipeline runs on the caller's project, in shared memory and in every distributed part
        ! alike (the master draws the sample, a part reproduces its share and publishes its readouts)
        self%ctrl%do_pipeline = self%ctrl%do_prob_align
    end subroutine init_ctrl

    ! a worker stops without halves; shared memory makes the project's partition
    module subroutine ensure_even_odd_partition( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        call ensure_field_halves(self%build%spproj, self%params%oritype, self%params%projfile)
    end subroutine ensure_even_odd_partition

    module subroutine sample_particles_for_update( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( allocated(self%pinds) ) deallocate(self%pinds)
        if( self%params%l_cont_followup )then
            ! the continuous followup pass refines the particle sample of the discrete pass it follows
            call self%build%spproj_field%sample4update_reprod([self%params%fromp,self%params%top], self%nptcls2update, self%pinds, &
                &allow_empty=self%params%l_distr_worker)
        else if( self%ctrl%do_prob_align )then
            if( self%params%l_update_missing )then
                THROW_HARD('update_missing requires matcher-owned assignment; use a non-probabilistic refine mode')
            endif
            if( self%params%l_distr_worker )then
                ! the distributed master drew this iteration's sample over the whole project (keyed); the part
                ! reproduces its share (a partition may hold none of it) and notes its place in the sample for
                ! the n_eff readout's rows, chosen by global rank
                call self%build%spproj_field%sample4update_reprod([self%params%fromp,self%params%top], self%nptcls2update, self%pinds, &
                    &allow_empty=.true.)
                call self%build%spproj_field%sample4update_reprod([1,self%params%nptcls], self%neff_nglob, self%pinds_glob, &
                    &allow_empty=.true.)
                self%neff_rank0 = count(self%pinds_glob < self%params%fromp)
                deallocate(self%pinds_glob)
            else
                ! the project owner draws the iteration's sample (keyed) and prints the disk set
                call sample_ptcls4prob3D(self%params, self%build, self%nptcls2update, self%pinds)
                self%neff_nglob = self%nptcls2update
                self%neff_rank0 = 0
            endif
        else if( self%params%l_distr_worker .and. master_draws_sample3D(self%params) )then
            ! the distributed master drew this iteration's sample over the whole project
            call self%build%spproj_field%sample4update_reprod([self%params%fromp,self%params%top], self%nptcls2update, self%pinds, &
                &allow_empty=.true.)
        else
            call sample_ptcls4iter3D(self%params, self%build, [self%params%fromp,self%params%top], self%nptcls2update, self%pinds, &
                &allow_empty=self%params%l_distr_worker)
        endif
    end subroutine sample_particles_for_update

    ! The GPU form of this pass: the dense table's fill on the map path, the neighbourhood table's fill where it has
    ! one, its continuous view solves, the classic searches' scores
    module subroutine choose_gpu_steps( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        self%l_match_step = .false.
        self%l_view_step  = .false.
        if( self%ctrl%do_pipeline .and. self%params%cc_objfun == OBJFUN_EUCLID .and. .not. self%params%l_cart_refine )then
            self%l_match_step = trim(self%ctrl%refine_mode) == 'prob' .and. self%params%l_centring .and. self%params%l_doshift .and.&
                &.not. self%params%l_prob_post_diag
            self%l_view_step  = trim(self%ctrl%refine_mode) == 'prob_neigh' .and. self%params%l_cont_view
            if( trim(self%ctrl%refine_mode) == 'prob_neigh' ) self%l_match_step = neigh_match_form(self%params) /= NEIGH_MATCH_NONE
        endif
        ! the classic climb over several states scores every reference at the stored shift: those scores have a
        ! form on the card (one state may search a shift first and score at what it finds)
        self%l_rows_step = trim(self%ctrl%refine_mode) == 'shc' .and. self%params%nstates > 1 .and. self%params%cc_objfun == OBJFUN_EUCLID .and.&
            &.not. self%params%l_cart_refine .and. trim(self%ctrl%oritype) == 'ptcl3D'
        ! the exhaustive search with shifts under the shift maps: every step of it is the card's match, whose best
        ! pose each particle takes
        self%l_poses_step = trim(self%ctrl%refine_mode) == 'greedy' .and. self%params%l_centring .and. self%params%l_doshift .and.&
            &self%params%cc_objfun == OBJFUN_EUCLID .and. .not. self%params%l_cart_refine .and. trim(self%ctrl%oritype) == 'ptcl3D'
        self%l_rows_step  = self%l_rows_step .or. self%l_poses_step
    end subroutine choose_gpu_steps

    ! the batches, cut to what the matching device holds beside its work on the GPU route; the pipeline's capacity is
    ! planned from the parameters as they are here: the band is the command's (the model's, adopted in
    ! prepare_refs_sigmas_and_pftc, may differ) and the diagnostic's second model is assumed whenever it could be read,
    ! so the estimate is conservative, not exact
    module subroutine prepare_particles_batches( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        integer :: nrefs, nthreads, preferred
        logical :: l_form, l_lattices
        self%batchsz_max     = min(self%nptcls2update, self%params%nthr * BATCHTHRSZ)
        if( self%l_alloc )then
            self%pipeline_budget = ptcl_buffer_budget(self%params, self%build%spproj, self%alloc)
        else
            self%pipeline_budget = ptcl_buffer_budget(self%params, self%build%spproj)
        endif
        call self%choose_gpu_steps
        l_form = self%l_match_step .or. self%l_view_step .or. self%l_rows_step
        if( self%l_alloc )then
            call self%gpu_pass%open(self%params, l_form, self%alloc)
        else
            call self%gpu_pass%open(self%params, l_form)
        endif
        if( self%l_match_step .or. self%l_rows_step )then
            ! the climb's rows and the walk of the neighbourhood's come without lattices
            l_lattices = self%l_poses_step .or. self%l_match_step
            if( trim(self%ctrl%refine_mode) == 'prob_neigh' ) l_lattices = neigh_match_form(self%params) /= NEIGH_MATCH_WALK
            call self%gpu_pass%cut_batch(self%params, self%params%nspace, self%params%nstates, l_lattices, self%batchsz_max)
        endif
        if( self%ctrl%do_pipeline )then
            nrefs = self%params%nspace * self%params%nstates
            if( self%params%l_prob_post_diag .and. trim(self%params%mirr_proj) == 'no' ) nrefs = 2*nrefs
            nthreads = 1
            !$ nthreads = omp_get_max_threads()
            call matcher_memory_terms(self%params, nrefs, self%nptcls2update, nthreads, 0, self%fixed_bytes, self%particle_bytes)
            ! the dense table and the neighbourhood table's state mode (its representatives) score with the block
            ! kernel: its per-thread work
            if( trim(self%ctrl%refine_mode) /= 'prob_neigh' .or. trim(self%params%prob_neigh_mode) == 'state' )&
                &self%fixed_bytes = self%fixed_bytes + matcher_block_kernel_bytes(self%params, nthreads)
            ! a pass that centres: the shift maps, and the dense fill's rows of them
            self%fixed_bytes = self%fixed_bytes + matcher_shiftmap_bytes(self%params, nthreads,&
                &matcher_map_rows(self%params, trim(self%ctrl%refine_mode)))
            preferred   = self%batchsz_max
            self%batchsz_max = matcher_batch_capacity(self%nptcls2update, preferred, nthreads, self%pipeline_budget, &
                &self%fixed_bytes, self%particle_bytes)
            if( self%batchsz_max < preferred ) write(logfhandle,'(A,I0,A,I0,A,I0,A)') &
                &'>>> MEMORY BUDGET: alignment batch reduced from ', preferred, ' to ', self%batchsz_max, &
                &' particles (', self%pipeline_budget, ' bytes); refine3D_exec'
        endif
        self%nbatches    = 1 + (self%nptcls2update - 1) / self%batchsz_max
        self%batches     = split_nobjs_even(self%nptcls2update, self%nbatches)
        self%batchsz_max = maxval(self%batches(:,2)-self%batches(:,1)+1)
        if( self%ctrl%do_pipeline ) self%pipeline_bytes = self%fixed_bytes + int(self%batchsz_max,int64)*self%particle_bytes
    end subroutine prepare_particles_batches

    module subroutine prepare_refs_sigmas_and_pftc( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( self%ctrl%do_bench ) self%t_prep_refs = tic()
        ! a Cartesian pass read its references at entry (build%cftc) and builds no polar data
        if( .not. self%params%l_cart_refine )then
            if( self%ctrl%do_pipeline )then
                call read_reprojection_model(self%params, self%build, self%batchsz_max, diag_halves=self%params%l_prob_post_diag)
            else
                call read_reprojection_model(self%params, self%build, self%batchsz_max)
            endif
            ! the continuous view refinement cuts B-spline sections from the Cartesian references
            if( self%params%l_cont_view )then
                allocate(self%cftc_view)
                call read_cart_refvols_view(self%params, self%build, self%cftc_view)
                if( self%ctrl%do_bench ) self%cart_ref_bytes = self%cftc_view%get_ref_bytes()
            endif
        endif
        call prep_sigmas_objfun(self%params, self%build)
        call self%gpu_pass%new(self%params, self%build, self%l_match_step, self%l_view_step, self%l_rows_step, self%l_poses_step)
        ! particles prepared on the card keep their observations there for the pass's insertion
        if( allocated(self%gpu_pass%ptcls) ) call self%gpu_pass%ptcls%keep_obs(self%ctrl%do_write_partial_recs)
        if( self%ctrl%do_bench ) self%rt_prep_refs = toc(self%t_prep_refs)
        if( self%ctrl%do_bench ) self%t_alloc_ptcl_imgs = tic()
        call alloc_ptcl_imgs(self%params, self%build, self%ptcl_match_imgs, self%ptcl_match_imgs_pad, self%batchsz_max)
        ! the Cartesian particle slots are those of one batch
        if( self%params%l_cart_refine ) call self%build%cftc%new_ptcls(self%batchsz_max)
        if( self%ctrl%do_bench ) self%rt_alloc_ptcl_imgs = toc(self%t_alloc_ptcl_imgs)
        call self%build%vol%kill
        call self%build%vol_odd%kill
        call self%build%vol2%kill
    end subroutine prepare_refs_sigmas_and_pftc

end submodule simple_strategy3D_matcher_setup
