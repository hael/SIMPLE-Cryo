!@descr: the 3D matcher's probabilistic pipeline: the part's table and model, a batch's fill and draws, an empty part's readout
submodule (simple_strategy3D_matcher) simple_strategy3D_matcher_pipeline
implicit none
#include "simple_local_flags.inc"

contains

    ! a part without a sampled particle publishes a zero readout record (the master merges every part's and takes
    ! the reference count and topk from the parts that assigned)
    module subroutine write_empty_readout( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        type(prob_readout) :: rec
        rec%route = merge(PROB_READOUT_3D_NEIGH, PROB_READOUT_3D_DENSE, trim(self%ctrl%refine_mode) == 'prob_neigh')
        call write_prob_readout(rec, prob_readout_fname(self%params%part, self%params%numlen))
    end subroutine write_empty_readout

    ! the alignment context of the probabilistic pipeline: the part's table (dense or neighbourhood), the
    ! iteration's model from the complete incoming field, the weighted insertion's cone (topk > 1), the
    ! assignment opened; the context's memory against the budget, reported in the bench file
    module subroutine begin_pipeline( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( trim(self%ctrl%refine_mode) == 'prob_neigh' )then
            allocate(eul_prob_tab_neigh :: self%eulprob_obj_part)
            select type( tab => self%eulprob_obj_part )
                type is( eul_prob_tab_neigh )
                    call tab%new_neigh_pipeline(self%params, self%build, self%pinds)
            end select
        else
            allocate(eul_prob_tab :: self%eulprob_obj_part)
            call self%eulprob_obj_part%new_pipeline(self%params, self%build, self%pinds)
        endif
        call self%eulprob_obj_part%set_model_from_field
        ! the GPU route of the table: the pass loaded on the calculator's matching device, the fill the device's
        call self%gpu_pass%load_match(self%build, self%eulprob_obj_part)
        ! the residuals at grid poses come from the card where it holds the particles and the table's references
        ! a table left to the host reads the particles there: they are prepared and inserted on the host
        if( allocated(self%gpu_pass%ptcls) .and. .not. self%gpu_pass%l_match ) call self%gpu_pass%drop_particles
        self%l_card_resid      = allocated(self%gpu_pass%ptcls)
        self%l_card_view_resid = self%gpu_pass%l_view
        self%gpu_resident = self%gpu_pass%resident
        if( self%params%topk > 1 .and. .not. self%params%l_cont_view ) call self%eulprob_obj_part%set_insert_cone( &
            &insert_cone_from_fsc(self%params, self%lp_cone, l_report=.not. self%params%l_distr_worker))
        call self%eulprob_obj_part%open_assignment(nglob=self%neff_nglob, rank0=self%neff_rank0)
        if( self%pipeline_bytes > self%pipeline_budget )then
            write(logfhandle,'(A,I0,A,I0,A)') 'WARNING: the alignment context (', self%pipeline_bytes, &
                &' bytes) exceeds the memory budget (', self%pipeline_budget, ' bytes); refine3D_exec'
        endif
    end subroutine begin_pipeline

    ! the batch's fill and selection: its rows filled on the prepared batch, each particle's pose drawn from its
    ! row, the extras laid out for the search to resolve
    module subroutine pipeline_batch( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( self%ctrl%do_bench ) self%t_fill_tab = tic()
        call self%eulprob_obj_part%fill_tab_range(self%batch_start, self%batch_end)
        if( self%ctrl%do_bench )then
            self%rt_fill_tab = self%rt_fill_tab + toc(self%t_fill_tab)
            self%t_assign    = tic()
        endif
        call self%eulprob_obj_part%assign_batch(self%batch_start, self%batch_end)
        if( self%params%topk > 1 .and. .not. self%params%l_cont_view ) call self%extra_poses%setup_range( &
            &self%eulprob_obj_part%insert_tab, self%pinds, self%batch_start, self%batch_end)
        if( self%ctrl%do_bench ) self%rt_assign = self%rt_assign + toc(self%t_assign)
    end subroutine pipeline_batch

end submodule simple_strategy3D_matcher_pipeline
