!@descr: the 3D matcher's outputs: the range's orientations
submodule (simple_strategy3D_matcher) simple_strategy3D_matcher_output
implicit none
#include "simple_local_flags.inc"

contains

    ! An empty partition's outputs, which the master expects of every part: the unchanged sigma2 slice, the range's
    ! orientations, zero raw accumulators, a zero readout record and the part declared finished
    module subroutine finish_empty( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        ! An empty partition: no missing particle to update, or (in a
        ! distributed worker only) no active particle in the range or none
        ! of a sample drawn over the whole project. Partitions balance the
        ! active particles, so this is rare, but it is valid.
        ! The master still expects every partition's outputs, so emit the
        ! unchanged committed sigma2 slice (canonical consolidation needs
        ! one range per partition), the range's orientations
        ! (merge_algndocs), zero PCG raw accumulators when partial
        ! reconstructions are written (gridding partials may be absent),
        ! and JOB_FINISHED: an empty update is a valid transaction rather
        ! than a missing-file failure.
        if( self%params%l_update_missing )then
            write(logfhandle,'(A)') '>>> MATCH3D: no missing particles selected for update'
        else
            write(logfhandle,'(A)') '>>> MATCH3D: no particles of this partition selected for update'
        endif
        if( self%ctrl%do_emit_sigma )then
            call prep_sigmas_objfun(self%params, self%build)
            call self%build%esig%write_sigma2
        endif
        call self%maybe_write_orientations()
        if( self%ctrl%do_write_partial_recs ) call write_partial_recs(self%params, self%build, self%cline, self%pinds)
        ! the master merges every part's readout record: an empty part's is zero
        if( self%ctrl%do_pipeline .and. self%params%l_distr_worker ) call self%write_empty_readout()
        call self%build%cftc%kill
        if( self%params%l_distr_worker ) self%pass_sample = mem_span_end()
        call qsys_declare_part_finished(self%params, string('simple_strategy3D_matcher :: refine3D_exec'))
    end subroutine finish_empty

    ! The pass's end: its partial reconstructions, the buffer and the card released, its RESOURCES record, the part
    ! declared finished, its bench file
    module subroutine finish( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( self%ctrl%do_write_partial_recs )then
            if( self%ctrl%do_bench )then
                self%t_rec  = tic()
                self%reads0 = ptcl_read_counts_now()
            endif
            call write_partial_recs(self%params, self%build, self%cline, self%pinds, self%extra_poses, self%gpu_pass%ptcls)
            call self%gpu_pass%drop_particles
            self%gpu_resident = max(self%gpu_resident, self%gpu_pass%resident)
            if( self%ctrl%do_bench )then
                self%rt_rec_write = self%rt_rec_write + toc(self%t_rec)
                self%reads_rec    = ptcl_read_counts_since(self%reads0)
            endif
        endif
        call self%extra_poses%kill
        call release_pass_buffer
        call self%build%esig%kill
        ! the pass's last use of the card is over: its devices are killed, its particles' too, its session closed
        call self%gpu_pass%release
        ! a resident lane returns the library's cache when its part is done; a pass no lane runs returns it here
        if( .not. self%params%l_distr_worker .and. self%gpu_pass%on_gpu() ) call release_gpu_cache(self%gpu_cache_active, self%gpu_cache_left)
        call mem_report('match.rec.end', boundary=.true., sample=self%rec_sample)
        if( self%params%l_distr_worker )then
            self%pass_sample = mem_span_end()
            call self%write_part_resources
        endif
        if( self%ctrl%do_bench ) self%rss_after_reconstruction = get_current_rss_bytes()
        call qsys_declare_part_finished(self%params, string('simple_strategy3D_matcher :: refine3D_exec'))
        if( self%ctrl%do_bench )then
            self%rt_rec = self%rt_rec_accum + self%rt_rec_write
            self%rt_tot = toc(self%t_tot)
            self%peak_rss = get_peak_rss_bytes()
            self%peak_rss_gib = -1.0_real64
            if( self%peak_rss >= 0_int64 ) self%peak_rss_gib = real(self%peak_rss,real64) / real(GIB,real64)
            self%rss_after_teardown_gib = -1.0_real64
            if( self%rss_after_teardown >= 0_int64 )then
                self%rss_after_teardown_gib = real(self%rss_after_teardown,real64) / real(GIB,real64)
            endif
            self%rss_after_reconstruction_gib = -1.0_real64
            if( self%rss_after_reconstruction >= 0_int64 )then
                self%rss_after_reconstruction_gib = real(self%rss_after_reconstruction,real64) / real(GIB,real64)
            endif
            ! every partition writes its own collision-free record so worker time,
            ! load imbalance and memory can be aggregated
            call self%write_bench_file
        endif
        call self%gpu_pass%kill
    end subroutine finish

    ! the caller's objects are let go and the sample released; a pass ends by finish or finish_empty, not here
    module subroutine kill( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( allocated(self%pinds) ) deallocate(self%pinds)
        nullify(self%params, self%build, self%cline)
    end subroutine kill

    module subroutine maybe_write_orientations( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( .not. self%ctrl%do_write_oris ) return
        if( self%ctrl%do_bench ) self%t_projio = tic()
        if( self%params%top < self%params%fromp )then
            THROW_HARD('invalid output write range in refine3D_exec: TOP < FROMP')
        endif
        select case(self%ctrl%oritype)
            case('ptcl3D')
                call binwrite_oritab(self%params%outfile, self%build%spproj, self%build%spproj_field, &
                    [self%params%fromp,self%params%top], isegment=PTCL3D_SEG)
            case('cls3D')
                call binwrite_oritab(self%params%outfile, self%build%spproj, self%build%spproj_field, &
                    [self%params%fromp,self%params%top], isegment=CLS3D_SEG)
            case default
                THROW_HARD('unsupported oritype: '//trim(self%ctrl%oritype)//'; refine3D_exec')
        end select
        self%params%oritab = self%params%outfile
        if( self%ctrl%do_bench ) self%rt_projio = toc(self%t_projio)
    end subroutine maybe_write_orientations

    ! This part's partial reconstructions of the updated particles: by hard state labels, or with
    ! m_estimator=flex by the frozen weights of the project's state weight set
    subroutine write_partial_recs( params, build, cline, pinds, extra, ptcls )
        use simple_state_weight_set, only: state_weight_set
        class(parameters),                 intent(inout) :: params
        class(builder),                    intent(inout) :: build
        class(cmdline),                    intent(inout) :: cline
        integer,                           intent(in)    :: pinds(:)
        type(prob_insert_poses), optional, intent(in)    :: extra ! the weighted insertion's poses (topk > 1)
        class(gpu_ptcl_flow),    optional, intent(inout) :: ptcls ! present: the insertion runs on the card
        type(state_weight_set) :: wset
        if( params%l_m_estimator_flex )then
            call wset%new(build%spproj, build%spproj_field)
            call rec3D_worker_exec(params, build, cline, pinds, wset, extra=extra, ptcls=ptcls)
            call wset%kill
        else
            call rec3D_worker_exec(params, build, cline, pinds, extra=extra, ptcls=ptcls)
        endif
    end subroutine write_partial_recs

end submodule simple_strategy3D_matcher_output
