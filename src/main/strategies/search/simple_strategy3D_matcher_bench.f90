!@descr: the 3D matcher's records: a part's RESOURCES record and its REFINE3D bench file
submodule (simple_strategy3D_matcher) simple_strategy3D_matcher_bench
implicit none
#include "simple_local_flags.inc"

contains

    ! the demand of the pass in hand at the band of its parameters, with the MLX cache limit gpu_cache as a device term
    ! where it is above 0, the process holding held bytes when the pass starts
    module subroutine pass_demand( self, gpu_cache, held, d )
        use simple_refine3D_demand, only: refine3D_part_demand
        use simple_resource_demand, only: demand
        class(strategy3D_matcher), target, intent(inout) :: self
        integer(int64),                    intent(in)    :: gpu_cache, held
        class(demand),                     intent(inout) :: d
        logical :: l_neigh
        l_neigh = trim(self%ctrl%refine_mode) == 'prob_neigh'
        call refine3D_part_demand(self%params, self%nptcls2update, self%batchsz_max, self%nbatches, self%nthr_team, self%ctrl%do_pipeline .and. &
            &(.not. l_neigh .or. trim(self%params%prob_neigh_mode) == 'state'), matcher_map_rows(self%params, trim(self%ctrl%refine_mode)), self%ctrl%do_keep_spectra, &
            &self%gpu_pass%on_gpu(), gpu_cache, max(0_int64, held), self%gpu_pass%l_particles, d)
    end subroutine pass_demand

    ! the part's RESOURCES record: its iteration's demand beside its process's peak, before the master may go on
    module subroutine write_part_resources( self )
        use simple_resource_records, only: write_resources_record, measured_kind, write_resources_cores
        use simple_resource_demand,  only: demand
        use simple_defs_resources,   only: RES_SAFETY_PART
        class(strategy3D_matcher), target, intent(inout) :: self
        type(demand)   :: d
        integer(int64) :: cache, measured
        integer        :: band_cmd(2)
        character(len=:), allocatable :: kind
        ! the device terms are those the plan charges a GPU part (gpu_part_device), the measurement beside them;
        ! the cache is the one the part's budget set
        cache   = self%gpu_pass%budget%cache_bytes()
        ! the estimate at the band the pass allocated for, the command's band restored after
        band_cmd       = self%params%kfromto
        self%params%kfromto  = self%band_used
        call self%pass_demand(cache, self%held_start, d)
        self%params%kfromto = band_cmd
        ! the pass's interval peak where the system keeps one (Linux), else the monitor's lifetime peak
        if( self%pass_sample%kind /= 0 )then
            measured = self%pass_sample%interval
            kind     = measured_kind(self%pass_sample, .false.)
        else
            measured = self%rec_sample%lifetime
            kind     = measured_kind(self%rec_sample, .true.)
        endif
        if( .not. self%l_alloc )then
            call write_resources_record(d, self%params%which_iter, self%batchsz_max, self%nthr_team, &
                &trim(self%ctrl%refine_mode)//'/'//int2str(self%params%box_crop), measured, &
                &kind, RES_SAFETY_PART, self%gpu_pass%traffic%peak_bytes(), self%gpu_pass%traffic%cache_bytes(), &
                &part=self%params%part, numlen=self%params%numlen)
        else
            call write_resources_record(d, self%params%which_iter, self%batchsz_max, self%nthr_team, &
                &trim(self%ctrl%refine_mode)//'/'//int2str(self%params%box_crop), measured, &
                &kind, RES_SAFETY_PART, self%gpu_pass%traffic%peak_bytes(), self%gpu_pass%traffic%cache_bytes(), &
                &part=self%params%part, numlen=self%params%numlen, allocation=self%alloc%to_text())
            call write_resources_cores(self%params%which_iter, 'process at launch', self%launch_cores, part=self%params%part, &
                &numlen=self%params%numlen)
            call write_resources_cores(self%params%which_iter, 'threads', cpu_list(.true.), part=self%params%part, &
                &numlen=self%params%numlen)
        endif
        call d%kill
    end subroutine write_part_resources

    module subroutine write_bench_file( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        call open_bench_report(self%fnr, 'REFINE3D', iter=self%which_iter, part=self%params%part, numlen=self%params%numlen)
        write(self%fnr,'(a)') '*** BENCHMARK CONTEXT ***'
        write(self%fnr,'(a,a)')  'match3D refine mode                 : ', trim(self%ctrl%refine_mode)
        write(self%fnr,'(a,l1)') 'match3D write partial outputs       : ', self%ctrl%do_write_partial_recs
        write(self%fnr,'(a,i0)') 'match3D nspace                      : ', self%params%nspace
        write(self%fnr,'(a,i0)') 'match3D nstates                     : ', self%params%nstates
        write(self%fnr,'(a,i0)') 'match3D kfrom                       : ', self%params%kfromto(1)
        write(self%fnr,'(a,i0)') 'match3D kto                         : ', self%params%kfromto(2)
        write(self%fnr,'(a,i0)') 'match3D process partition           : ', self%params%part
        write(self%fnr,'(a,i0)') 'match3D process pid                 : ', self%params%pid
        write(self%fnr,'(a,i0)') 'match3D nparts                      : ', self%params%nparts
        write(self%fnr,'(a,i0)') 'match3D worker threads              : ', self%params%nthr
        write(self%fnr,'(a,i0)') 'match3D batches                     : ', self%nbatches
        write(self%fnr,'(a,i0)') 'match3D largest batch (particles)   : ', self%batchsz_max
        write(self%fnr,'(a,i0)') 'match3D box                         : ', self%params%box
        write(self%fnr,'(a,i0)') 'match3D box_crop                    : ', self%params%box_crop
        write(self%fnr,'(a,i0)') 'match3D maxits_rec                  : ', self%params%maxits_rec
        write(self%fnr,'(a,es12.4)') 'match3D rtol                        : ', self%params%rtol
        write(self%fnr,'(a,i0)') 'match3D peak RSS (bytes)            : ', self%peak_rss
        write(self%fnr,'(a,f0.3)') 'match3D peak RSS (GiB)              : ', self%peak_rss_gib
        write(self%fnr,'(a,i0)') 'match3D RSS after align teardown (bytes): ', self%rss_after_teardown
        write(self%fnr,'(a,f0.3)') 'match3D RSS after align teardown (GiB)  : ', self%rss_after_teardown_gib
        write(self%fnr,'(a,i0)') 'match3D RSS after reconstruction (bytes): ', self%rss_after_reconstruction
        write(self%fnr,'(a,f0.3)') 'match3D RSS after reconstruction (GiB)  : ', self%rss_after_reconstruction_gib
        write(self%fnr,'(a,i0)') 'match3D node memory in use (bytes)  : ', get_node_mem_in_use_bytes()
        if( trim(self%ctrl%refine_mode) == 'shc' )then
            write(self%fnr,'(a,i0)') 'match3D shc active references       : ', self%shc_nrefs_active
            write(self%fnr,'(a,i0)') 'match3D shc greedy scans            : ', self%shc_counts(1)
            write(self%fnr,'(a,i0)') 'match3D shc climbs                  : ', self%shc_counts(2)
            write(self%fnr,'(a,i0)') 'match3D shc climb references evaluated: ', self%shc_counts(3)
            write(self%fnr,'(a,i0)') 'match3D shc climbs without improvement: ', self%shc_counts(4)
            write(self%fnr,'(a,i0)') 'match3D shc scores from the GPU     : ', self%gpu_pass%rows_scored
            write(self%fnr,'(a,i0)') 'match3D shc scores the search read  : ', self%shc_counts(3) + self%shc_counts(1) * &
                &int(self%shc_nrefs_active, int64)
            write(self%fnr,'(a,f0.3)') 'match3D shc GPU scoring wall (s)    : ', self%gpu_pass%rows_secs
        endif
        if( self%gpu_pass%l_poses )then
            write(self%fnr,'(a,i0)') 'match3D greedy scores from the GPU  : ', self%gpu_pass%rows_scored
            write(self%fnr,'(a,f0.3)') 'match3D greedy GPU search wall (s)  : ', self%gpu_pass%rows_secs
        endif
        call write_sigma2_bench_context(self%fnr, 'match3D', self%nptcls2update)
        write(self%fnr,'(a,a)') 'match3D compute route               : ', self%gpu_pass%route%describe()
        if( self%gpu_pass%on_gpu() )then
            write(self%fnr,'(a,a)') 'match3D GPU budget                  : ', self%gpu_pass%budget%describe()
            write(self%fnr,'(a,i0)') 'match3D GPU share (bytes)           : ', self%gpu_pass%budget%share_bytes()
            ! what the memory rule reads: the peak less the resident references against the work share
            write(self%fnr,'(a,i0)') 'match3D GPU tile (bytes)            : ', self%gpu_pass%budget%tile_bytes()
            write(self%fnr,'(a,i0)') 'match3D GPU work share (bytes)      : ', self%gpu_pass%budget%work_bytes()
            write(self%fnr,'(a,i0)') 'match3D GPU resident (bytes)        : ', self%gpu_resident
            write(self%fnr,'(a,i0)') 'match3D GPU kept observations (bytes): ', self%gpu_pass%kept_bytes
            write(self%fnr,'(a,i0)') 'match3D GPU batches with kept observations: ', self%gpu_pass%kept_batches
            write(self%fnr,'(a,i0)') 'match3D GPU batches prepared again  : ', self%gpu_pass%kept_refused
        endif
        ! the wait is summed over the whole pass (references, matching, insertion): its busy fraction is of the
        ! pass's wall
        call self%gpu_pass%traffic%write_bench(self%fnr, 'match3D', wall=real(self%rt_tot, real64))
        write(self%fnr,'(a,i0)') 'match3D particle buffer budget (bytes): ', self%buffer_budget
        write(self%fnr,'(a,i0)') 'match3D particle buffer (bytes)     : ', self%buffer_bytes
        write(self%fnr,'(a,a)')  'match3D particle buffer             : ', pass_buffer_status_name(self%buffer_status)
        if( self%ctrl%do_keep_spectra )then
            write(self%fnr,'(a,i0)') 'match3D spectra kept from earlier    : ', pass_spectra%held()
            write(self%fnr,'(a,i0)') 'match3D spectra made in this pass    : ', self%nspectra_made
        endif
        call write_ptcl_read_bench_context(self%fnr, 'match3D buffer fill', self%reads_fill)
        call write_ptcl_read_bench_context(self%fnr, 'match3D search', self%reads_srch)
        call write_ptcl_read_bench_context(self%fnr, 'match3D reconstruction', self%reads_rec)
        if( self%params%l_cart_refine .or. self%params%l_cont_view ) &
            &write(self%fnr,'(a,i0)') 'match3D Cartesian reference bytes   : ', self%cart_ref_bytes
        if( self%params%l_cont_view )then
            write(self%fnr,'(a,a)')  'match3D continuous view solver      : ', trim(self%params%cont_view)
            write(self%fnr,'(a,f0.3)') 'match3D view pass wall seconds      : ', self%fill_prof%view_wall
            write(self%fnr,'(a,f0.3)') 'match3D view pass thread seconds    : ', self%fill_prof%view_thread_seconds
            write(self%fnr,'(a,f0.3)') 'match3D view solves per particle    : ', real(self%view_counts(1),dp)/max(1,self%nptcls2update)
            write(self%fnr,'(a,i0)') 'match3D view solves                 : ', self%view_counts(1)
            write(self%fnr,'(a,i0)') 'match3D view sections cut           : ', self%view_counts(2)
            write(self%fnr,'(a,i0)') 'match3D view cost evaluations       : ', self%view_counts(3)
            write(self%fnr,'(a,i0)') 'match3D view evaluations on the GPU : ', self%view_counts(4)
            write(self%fnr,'(a,i0)') 'match3D view evaluation rounds      : ', self%fill_prof%view_rounds
            write(self%fnr,'(a,f0.3)') 'match3D view evaluation wall seconds: ', self%fill_prof%view_eval_wall
            if( self%view_counts(1) > 0_int64 )then
                write(self%fnr,'(a,f0.3)') 'match3D view improved solve fraction: ', real(self%fill_prof%view_improved,dp) / &
                    &real(self%view_counts(1),dp)
                write(self%fnr,'(a,f0.3)') 'match3D view sections per solve     : ', real(self%view_counts(2),dp)/real(self%view_counts(1),dp)
                write(self%fnr,'(a,f0.3)') 'match3D view evaluations per solve  : ', real(self%view_counts(3),dp)/real(self%view_counts(1),dp)
            endif
        endif
        write(self%fnr,'(a)') ''
        write(self%fnr,'(a)') '*** TIMINGS (s) ***'
        write(self%fnr,'(a,1x,f0.3)') 'match3D startup/setup              :', self%rt_startup
        write(self%fnr,'(a,1x,f0.3)') 'match3D startup halves check       :', self%rt_halves
        write(self%fnr,'(a,1x,f0.3)') 'match3D startup sample             :', self%rt_sample
        write(self%fnr,'(a,1x,f0.3)') 'match3D startup batches            :', self%rt_batches
        write(self%fnr,'(a,1x,f0.3)') 'match3D particle buffer fill       :', self%rt_fill
        write(self%fnr,'(a,1x,f0.3)') 'match3D particle reading           :', self%reads_srch%rt_read
        write(self%fnr,'(a,1x,f0.3)') 'match3D particle preparation       :', &
            &self%rt_build_batch_ptcls + self%rt_alloc_ptcl_imgs - self%reads_srch%rt_read
        write(self%fnr,'(a,1x,f0.3)') 'match3D reference preparation      :', self%rt_prep_refs + self%rt_memoize_refs + self%rt_cart_refs
        if( self%ctrl%do_pipeline )then
            write(self%fnr,'(a,i0)') 'match3D pipeline context (bytes)    : ', self%pipeline_bytes
            write(self%fnr,'(a,i0)') 'match3D pipeline budget (bytes)     : ', self%pipeline_budget
            write(self%fnr,'(a,1x,f0.3)') 'match3D table fill                 :', self%rt_fill_tab
            write(self%fnr,'(a,1x,f0.3)') 'match3D assignment                 :', self%rt_assign
            call write_fill_profile_bench(self%fnr, 'match3D', self%fill_prof, self%params%nstates)
        endif
        write(self%fnr,'(a,1x,f0.3)') 'match3D orientation search         :', self%rt_prep_orisrch + self%rt_align
        write(self%fnr,'(a,1x,f0.3)') 'match3D project metadata I/O       :', self%rt_projio
        write(self%fnr,'(a,1x,f0.3)') 'match3D partial reconstruction     :', self%rt_rec
        write(self%fnr,'(a,1x,f0.3)') 'match3D partial rec particle reading:', self%reads_rec%rt_read
        write(self%fnr,'(a,1x,f0.3)') 'match3D partial reconstruction thread-s:', self%rt_rec * real(self%params%nthr, kind(self%rt_rec))
        call write_sigma2_bench_timings(self%fnr, 'match3D', self%rt_sigma2_write)
        write(self%fnr,'(a,1x,f0.3)') 'match3D total time                 :', self%rt_tot
        write(self%fnr,'(a,1x,f0.3)') 'match3D total thread-s             :', self%rt_tot * real(self%params%nthr, kind(self%rt_tot))
        write(self%fnr,'(a,1x,f0.3)') 'match3D % accounted for            :', &
            &((self%rt_startup + self%rt_fill + self%rt_build_batch_ptcls + self%rt_alloc_ptcl_imgs + self%rt_prep_refs + self%rt_cart_refs + &
            &  self%rt_memoize_refs + self%rt_prep_orisrch + self%rt_fill_tab + self%rt_assign + self%rt_align + self%rt_projio + self%rt_rec + &
            &  self%rt_sigma2_write) / self%rt_tot) * 100.
        if( self%l_setup )then
            write(self%fnr,'(a)') ''
            write(self%fnr,'(a)') '*** BEFORE THE PASS (s) ***'
            write(self%fnr,'(a,1x,f0.3)') 'match3D lane exchange adoption     :', self%setup_secs(1)
            write(self%fnr,'(a,1x,f0.3)') 'match3D lane command line          :', self%setup_secs(2)
            write(self%fnr,'(a,1x,f0.3)') 'match3D worker parameters          :', self%setup_secs(3)
            write(self%fnr,'(a,1x,f0.3)') 'match3D worker project read        :', self%setup_secs(4)
            write(self%fnr,'(a,1x,f0.3)') 'match3D worker general toolbox     :', self%setup_secs(5)
            write(self%fnr,'(a,1x,f0.3)') 'match3D worker 3D toolbox          :', self%setup_secs(6)
        endif
        write(self%fnr,'(a)') ''
        write(self%fnr,'(a)') '*** THREAD-SECONDS (summed over threads; not wall time) ***'
        write(self%fnr,'(a,1x,f0.3)') 'match3D search                     :', self%ts_search
        write(self%fnr,'(a,1x,f0.3)') 'match3D search region wall time    :', self%wall_search
        write(self%fnr,'(a,1x,i0)')   'match3D search threads             :', self%nthr_team
        if( self%wall_search > 0._dp )then
            write(self%fnr,'(a,1x,f0.3)') 'match3D search load balance        :', self%ts_search / (self%wall_search * real(self%nthr_team,dp))
        endif
        if( trim(self%ctrl%refine_mode) == 'shc' )then
            write(self%fnr,'(a,1x,f0.3)') 'match3D shc climb first shift search:', self%shc_secs(1)
            write(self%fnr,'(a,1x,f0.3)') 'match3D shc climb reference walk   :', self%shc_secs(2)
            write(self%fnr,'(a,1x,f0.3)') 'match3D shc climb in-plane and shift:', self%shc_secs(3)
        endif
        if( self%params%l_cart_refine )then
            write(self%fnr,'(a)') ''
            call self%cont_work_sum%write_bench(self%fnr, 'match3D', self%ts_search)
        endif
        call fclose(self%fnr)
    end subroutine write_bench_file

end submodule simple_strategy3D_matcher_bench
