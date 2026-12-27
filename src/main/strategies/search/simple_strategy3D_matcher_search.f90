!@descr: the 3D matcher's search: a batch's particles, one strategy object a particle, the residuals of a batch on the card
submodule (simple_strategy3D_matcher) simple_strategy3D_matcher_search
implicit none
#include "simple_local_flags.inc"

contains

    ! what the batches' loop needs: the strategy slots, the pipeline's context, the counters, the read session and the
    ! particle buffer or the kept spectra
    module subroutine prepare_search( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        allocate(self%strategy3Dspecs(self%batchsz_max), self%strategy3Dsrch(self%batchsz_max))
        if( self%ctrl%do_pipeline ) call self%begin_pipeline()
        if( self%ctrl%do_bench )then
            self%rt_prep_orisrch     = toc(self%t_prep_orisrch)
            self%rt_build_batch_ptcls= 0.0
            self%rt_align            = 0.0
            self%rt_fill_tab         = 0.0
            self%rt_assign           = 0.0
        endif
        ! per-thread counters of the team the search runs on
        self%nthr_team = omp_get_max_threads()
        allocate(self%cnt_greedy(self%nthr_team), self%cnt_all(self%nthr_team), source=0)
        allocate(self%cont_work(self%nthr_team), self%ts_thr(self%nthr_team))
        self%ts_thr      = 0._dp
        self%wall_search = 0._dp
        if( .not. self%params%l_cart_refine )then
            call self%build%spproj_field%set_all2single('cont_inpl_attempted', 0.)
            call self%build%spproj_field%set_all2single('cont_inpl_improved',  0.)
        endif
        allocate(self%incr_shifts(2,self%batchsz_max), source=0.0)
        allocate(self%view_sol(self%batchsz_max))
        allocate(self%disk_njoint_b(self%batchsz_max), source=0)
        self%disk_njoint     = 0_int64
        self%view_counts     = 0_int64
        call self%reads%new(self%params)
        call self%reads%expect(self%pinds(1:self%nptcls2update))
        ! the share read once into the particle buffer, for the batches and the reconstruction below; a cropped polar
        ! pass keeps the particles' spectra instead and reads only those it has none of
        if( self%ctrl%do_bench )then
            self%t_fill     = tic()
            self%reads_fill = ptcl_read_counts_now()
        endif
        self%nspectra_made = 0
        ! Cartesian references in the process have their slots prepared from the raw images beside the polar particles
        if( self%build%cftc%has_refs() ) self%ctrl%do_keep_spectra = .false.
        call set_store_budget
        if( self%ctrl%do_keep_spectra )then
            self%buffer_status = fill_pass_spectra(self%params, self%build, self%reads, self%nptcls2update, self%pinds, &
                &self%buffer_budget, self%nspectra_made, self%gpu_pass%ptcls)
        else
            self%buffer_status = fill_pass_buffer(self%params, self%build, self%reads, self%nptcls2update, self%pinds, self%buffer_budget)
        endif
        self%buffer_bytes  = pass_buffer_bytes()
        if( self%ctrl%do_bench )then
            self%rt_fill    = toc(self%t_fill)
            self%reads_fill = ptcl_read_counts_since(self%reads_fill)
            self%reads0     = ptcl_read_counts_now()
        endif

    contains

        ! the alignment context takes its estimated share of the budget first and the store the remainder; a planned
        ! part's store takes no more than its plan grants it and leaves what the pass is charged as it stands
        subroutine set_store_budget
            use simple_master_layout,   only: ptcl_store_budget
            use simple_resource_demand, only: demand, lane_held_bytes
            use simple_resource_plan,   only: part_charge_bytes
            use simple_defs_resources,  only: RES_SAFETY_PART
            type(demand)   :: d
            integer(int64) :: needed, charged, held
            logical        :: l_shared
            needed = 0_int64
            if( self%ctrl%do_pipeline ) needed = self%pipeline_bytes
            if( .not. self%l_alloc )then
                self%buffer_budget = ptcl_store_budget(self%pipeline_budget, needed)
                return
            endif
            l_shared = .false.
            if( self%gpu_pass%on_gpu() ) l_shared = self%gpu_pass%budget%shares_host()
            ! a process whose first pass this is has not loaded all it holds from then on
            held = max(self%held_host, lane_held_bytes(self%build%spproj_field%get_noris(), self%gpu_pass%on_gpu(), l_shared))
            call self%pass_demand(0_int64, held, d)
            charged = part_charge_bytes(d, self%batchsz_max, self%nthr_team, RES_SAFETY_PART, l_shared, self%alloc%cache_bytes())
            call d%kill
            self%buffer_budget = ptcl_store_budget(self%pipeline_budget, needed, self%alloc, charged)
        end subroutine set_store_budget

    end subroutine prepare_search

    ! The batches: each prepared, its rows filled and drawn from under the pipeline, then one strategy object a
    ! particle on the team; the loop's private variables are this procedure's own
    module subroutine search_batches( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        type(ori) :: orientation
        real(dp)  :: t_ptcl
        integer   :: iptcl, ithr, iptcl_batch, iptcl_map, ibatch
        do ibatch = 1, self%nbatches
            self%batch_start = self%batches(ibatch,1)
            self%batch_end   = self%batches(ibatch,2)
            self%batchsz     = self%batch_end - self%batch_start + 1
            self%incr_shifts(:,1:self%batchsz) = 0.0
            call self%build_batch_particles_local()
            if( self%ctrl%do_pipeline ) call self%pipeline_batch()
            if( self%ctrl%do_bench ) self%t_align = tic()
            call self%gpu_pass%score_rows(self%params, self%build%pftc, self%build%spproj_field, &
                &self%pinds(self%batch_start:self%batch_end), self%batch_start)
            self%t_region = omp_get_wtime()
            ! a particle's cost varies, so the schedule is dynamic: a particle is searched whole by one thread, so the
            ! order changes only which thread, and so which random draws, it meets
            self%disk_njoint_b = 0
            !$omp parallel do default(shared) private(iptcl,iptcl_batch,iptcl_map,ithr,t_ptcl) firstprivate(orientation) &
            !$omp schedule(dynamic) proc_bind(close)
            do iptcl_batch = 1, self%batchsz
                t_ptcl        = omp_get_wtime()
                iptcl_map     = self%batch_start + iptcl_batch - 1
                iptcl         = self%pinds(iptcl_map)
                ithr          = omp_get_thread_num() + 1
                self%cnt_all(ithr) = self%cnt_all(ithr) + 1
                self%strategy3Dspecs(iptcl_batch)%iptcl     = iptcl
                self%strategy3Dspecs(iptcl_batch)%iptcl_map = iptcl_map
                if( self%ctrl%do_prob_align )then
                    self%strategy3Dspecs(iptcl_batch)%eulprob_obj_part => self%eulprob_obj_part
                    if( self%extra_poses%nptcls > 0 ) self%strategy3Dspecs(iptcl_batch)%extra_poses => self%extra_poses
                endif
                call choose_and_run_strategy(self, iptcl, iptcl_batch, ithr, self%has_been_searched)
                if( self%ctrl%do_emit_sigma .and. .not. self%params%l_cart_refine )then
                    if( self%view_sol(iptcl_batch)%evaluated )then
                        ! a valid view solve: the residual at its point on its own section (the seed when it did not improve);
                        ! where the view device holds the batch, after the loop in one call
                        if( .not. self%l_card_view_resid )then
                            call self%build%esig%calc_sigma2(self%build%pcont, iptcl, self%view_sol(iptcl_batch)%state, &
                                &self%build%pftc%ptcl_iseven(iptcl), self%view_sol(iptcl_batch)%rref, self%view_sol(iptcl_batch)%x)
                        endif
                    else if( .not. self%l_card_resid )then
                        call self%build%spproj_field%get_ori(iptcl, orientation)
                        call orientation%set_shift(self%incr_shifts(:,iptcl_batch))
                        call self%build%esig%calc_sigma2(self%build%pftc, iptcl, orientation, 'proj', eulspace=self%build%eulspace)
                    endif
                endif
                self%ts_thr(ithr) = self%ts_thr(ithr) + (omp_get_wtime() - t_ptcl)
            enddo
            !$omp end parallel do
            if( self%l_card_resid .and. self%ctrl%do_emit_sigma ) call self%batch_residuals_on_card()
            if( self%l_card_view_resid .and. self%ctrl%do_emit_sigma ) call self%batch_view_residuals_on_card()
            self%disk_njoint = self%disk_njoint + int(sum(self%disk_njoint_b(1:self%batchsz)),int64)
            self%wall_search = self%wall_search + (omp_get_wtime() - self%t_region)
            if( self%ctrl%do_bench ) self%rt_align = self%rt_align + toc(self%t_align)
        enddo
        call orientation%kill
    end subroutine search_batches

    ! After the batches: the assignment closed and its readout handed over, the counts of the search, the sigma2
    ! records and the range's orientations written, the loop's arrays released
    module subroutine close_search( self, readout )
        class(strategy3D_matcher), target,   intent(inout) :: self
        type(prob_readout),        optional, intent(out)   :: readout
        integer :: ithr, iptcl_batch
        self%ts_search = sum(self%ts_thr)
        do ithr = 1, self%nthr_team
            call self%cont_work_sum%add(self%cont_work(ithr))
        enddo
        if( self%ctrl%do_pipeline )then
            call self%eulprob_obj_part%set_disk_readout(self%disk_njoint)
            call self%eulprob_obj_part%close_assignment
            if( present(readout) ) readout = self%eulprob_obj_part%get_readout()
            if( self%ctrl%do_bench ) self%fill_prof = self%eulprob_obj_part%get_fill_profile()
        endif
        call self%reads%kill
        if( self%ctrl%do_bench ) self%reads_srch = ptcl_read_counts_since(self%reads0)
        self%frac_greedy = 0.0
        if( any(self%cnt_greedy > 0) .and. any(self%cnt_all > 0) )then
            self%frac_greedy = real(sum(self%cnt_greedy)) / real(sum(self%cnt_all))
        endif
        self%shc_counts = 0_int64
        self%shc_secs   = 0._dp
        self%shc_nrefs_active = 0
        if( allocated(s3D%shc_walks) )then
            self%shc_counts = [int(sum(self%cnt_greedy), int64), sum(s3D%shc_walks), sum(s3D%shc_refs_eval), sum(s3D%shc_full)]
            self%shc_secs   = sum(s3D%shc_secs, dim=2)
            self%shc_nrefs_active = self%params%nspace * count(s3D%state_exists)
        endif
        ! a continuous followup pass leaves the greedy fraction of the discrete search it follows
        if( .not. self%params%l_cont_followup ) call self%build%spproj_field%set_all2single('frac_greedy', self%frac_greedy)
        self%rt_sigma2_write = 0.0
        if( self%ctrl%do_emit_sigma )then
            if( self%ctrl%do_bench ) self%t_sigma2_write = tic()
            call self%build%esig%write_sigma2
            if( self%ctrl%do_bench ) self%rt_sigma2_write = toc(self%t_sigma2_write)
        endif
        call self%maybe_write_orientations()
        do iptcl_batch = 1, self%batchsz_max
            nullify(self%strategy3Dsrch(iptcl_batch)%ptr)
        enddo
        deallocate(self%strategy3Dsrch, self%strategy3Dspecs, self%batches)
        deallocate(self%cnt_greedy, self%cnt_all, self%incr_shifts, self%cont_work, self%ts_thr)
    end subroutine close_search

    ! the alignment's objects go before the first state reconstruction: the table, the search's state, the references
    ! and the polar calculator
    module subroutine release_alignment( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( allocated(self%eulprob_obj_part) )then
            call self%eulprob_obj_part%kill
            deallocate(self%eulprob_obj_part)
        endif
        call clean_strategy3D
        call self%build%kill_strategy3D_tbox
        call self%build%vol%kill
        call clean_batch_particles3D(self%build, self%ptcl_match_imgs, self%ptcl_match_imgs_pad)
        if( allocated(self%build%pcont) )then
            call self%build%pcont%get_counts(self%view_counts(1), self%view_counts(2), self%view_counts(3), self%view_counts(4))
            if( self%build%pcont%on_device() ) write(logfhandle,'(A)') '>>> GPU DEVICE       '//self%build%pcont%describe_device()
            call self%build%pcont%kill
            deallocate(self%build%pcont)
        endif
        if( allocated(self%cftc_view) )then
            call self%cftc_view%kill
            deallocate(self%cftc_view)
        endif
        call self%build%cftc%kill
        call mem_report('match.align.end', boundary=.true.)
        ! Registration is complete.  Release the all-state reprojection model,
        ! particle PFTs, memoized correlations, and PFTC thread workspaces
        ! before constructing the first state reconstruction.
        call self%build%pftc%kill
        if( self%build%pftc%exists() ) THROW_HARD('PFTC still allocated at reconstruction phase boundary')
        if( self%params%l_distr_worker ) call mem_report('worker.alignment.end', boundary=.true.)
        if( self%ctrl%do_bench ) self%rss_after_teardown = get_current_rss_bytes()
    end subroutine release_alignment

    ! The residuals of the batch's particles without a view solve, at their committed grid poses, in one call of
    ! the matching device on the particles the card holds; a pose whose reference the loaded table lacks is the host's
    module subroutine batch_residuals_on_card( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        class(gpu_array), pointer :: hpft, hctf
        type(ori) :: o
        integer, allocatable :: slots(:), ips(:), irefs(:), irots(:)
        real,    allocatable :: shifts(:,:), resid(:,:)
        integer :: ib, ip, n, nheld, nkh, iref, irot
        real    :: shvec(2)
        call self%gpu_pass%ptcls%batch_in_hand(hpft, hctf, nheld, nkh)
        if( .not. associated(hpft) .or. nheld /= self%batchsz ) THROW_HARD('the card holds another batch; batch_residuals_on_card')
        allocate(slots(self%batchsz), ips(self%batchsz), irefs(self%batchsz), irots(self%batchsz), shifts(2,self%batchsz))
        n = 0
        do ib = 1, self%batchsz
            if( self%view_sol(ib)%evaluated ) cycle
            ip = self%pinds(self%batch_start + ib - 1)
            call self%build%spproj_field%get_ori(ip, o)
            if( o%isstatezero() ) cycle
            call o%set_shift(self%incr_shifts(:,ib))
            call self%build%esig%residual_pose(self%build%pftc, o, 'proj', iref, irot, shvec, self%build%eulspace)
            if( .not. self%build%pftc%match_has_ref(iref) )then
                call self%build%esig%calc_sigma2(self%build%pftc, ip, o, 'proj', eulspace=self%build%eulspace)
                cycle
            endif
            n           = n + 1
            slots(n)    = ib
            ips(n)      = ip
            irefs(n)    = iref
            irots(n)    = irot
            shifts(:,n) = shvec
        enddo
        call o%kill
        if( n < 1 ) return
        allocate(resid(self%band_used(1):self%band_used(2),n))
        call self%build%pftc%match_residuals(hpft, hctf, nkh, n, slots(1:n), ips(1:n), irefs(1:n), irots(1:n), shifts(:,1:n), resid)
        do ib = 1, n
            call self%build%esig%take_residual(ips(ib), resid(:,ib))
        enddo
    end subroutine batch_residuals_on_card

    ! The residuals of the batch's view-solved particles at their committed poses, in one call of the view device;
    ! the host's where the device no longer holds the batch
    module subroutine batch_view_residuals_on_card( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        integer,  allocatable :: ips(:), states(:), ibs(:)
        real(dp), allocatable :: rrefs(:,:,:), xs(:,:)
        real,     allocatable :: resid(:,:)
        integer :: ib, n
        logical :: l_done
        n = count(self%view_sol(1:self%batchsz)%evaluated)
        if( n < 1 ) return
        allocate(ips(n), states(n), ibs(n), rrefs(3,3,n), xs(5,n), resid(self%band_used(1):self%band_used(2),n))
        n = 0
        do ib = 1, self%batchsz
            if( .not. self%view_sol(ib)%evaluated ) cycle
            n            = n + 1
            ibs(n)       = ib
            ips(n)       = self%pinds(self%batch_start + ib - 1)
            states(n)    = self%view_sol(ib)%state
            rrefs(:,:,n) = self%view_sol(ib)%rref
            xs(:,n)      = self%view_sol(ib)%x
        enddo
        call self%build%pcont%residuals_many(n, ips, states, rrefs, xs, resid, l_done)
        do ib = 1, n
            if( l_done )then
                call self%build%esig%take_residual(ips(ib), resid(:,ib))
            else
                call self%build%esig%calc_sigma2(self%build%pcont, ips(ib), states(ib), self%build%pftc%ptcl_iseven(ips(ib)), rrefs(:,:,ib), xs(:,ib))
            endif
        enddo
    end subroutine batch_view_residuals_on_card

    module subroutine build_batch_particles_local( self )
        class(strategy3D_matcher), target, intent(inout) :: self
        if( self%ctrl%do_bench ) self%t_build_batch_ptcls = tic()
        ! one read prepares the particles of the pass's representation(s)
        call build_batch_particles3D(self%params, self%build, self%batchsz, self%pinds(self%batch_start:self%batch_end), &
            self%ptcl_match_imgs, self%ptcl_match_imgs_pad, self%reads, self%gpu_pass%ptcls)
        ! a Cartesian strategy finds its particle's slot by particle index
        if( self%params%l_cart_refine ) call self%build%cftc%set_ptcl_inds(self%pinds(self%batch_start:self%batch_end))
        if( self%ctrl%do_bench ) self%rt_build_batch_ptcls = self%rt_build_batch_ptcls + toc(self%t_build_batch_ptcls)
    end subroutine build_batch_particles_local

    module subroutine choose_and_run_strategy( self, iptcl, iptcl_batch, ithr, has_been_searched)
        class(strategy3D_matcher), target, intent(inout) :: self
        integer,                           intent(in)    :: iptcl, iptcl_batch, ithr
        logical,                           intent(in)    :: has_been_searched
        type(ori) :: o_sigma ! procedure-local: thread-safe, unlike the host's orientation
        real      :: shift_before(2)
        ! a Cartesian pass refines continuously; the discrete modes search the polar grid
        if( self%params%l_cart_refine )then
            allocate(strategy3D_cont :: self%strategy3Dsrch(iptcl_batch)%ptr)
        else
            select case(self%ctrl%refine_mode)
                case('shc')
                    ! under the key a particle that needs the disk scores every reference
                    if( .not. has_been_searched .or. on_disk_classic(self, iptcl) )then
                        allocate(strategy3D_greedy :: self%strategy3Dsrch(iptcl_batch)%ptr)
                        self%cnt_greedy(ithr) = self%cnt_greedy(ithr) + 1
                    else
                        if( ran3() < GREEDY_FREQ )then
                            allocate(strategy3D_greedy :: self%strategy3Dsrch(iptcl_batch)%ptr)
                            self%cnt_greedy(ithr) = self%cnt_greedy(ithr) + 1
                        else
                            allocate(strategy3D_shc :: self%strategy3Dsrch(iptcl_batch)%ptr)
                        endif
                    endif
                case('eval')
                    allocate(strategy3D_eval               :: self%strategy3Dsrch(iptcl_batch)%ptr)
                case('neigh')
                    allocate(strategy3D_greedy_sub         :: self%strategy3Dsrch(iptcl_batch)%ptr)
                case('greedy')
                    allocate(strategy3D_greedy             :: self%strategy3Dsrch(iptcl_batch)%ptr)
                case('greedy_inpl','shift')
                    allocate(strategy3D_greedy_inpl        :: self%strategy3Dsrch(iptcl_batch)%ptr)
                case('prob','prob_neigh')
                    allocate(strategy3D_prob               :: self%strategy3Dsrch(iptcl_batch)%ptr)
                case('sigma')
                    ! residual-only pass: no search, the particle's projection
                    ! direction is the closest one to its stored orientation.
                    ! A contained procedure reaches the HOST's orientation, not
                    ! the caller's OpenMP-private copy, so a procedure-local
                    ! ori is mandatory here (a shared ori is double-freed)
                    call self%build%spproj_field%get_ori(iptcl, o_sigma)
                    call self%build%spproj_field%set(iptcl, 'proj', closest_direction(self%build%eulspace, o_sigma))
                    call o_sigma%kill
                case default
                    THROW_HARD('refinement mode: '//trim(self%ctrl%refine_mode)//' unsupported')
            end select
        endif
        if( associated(self%strategy3Dsrch(iptcl_batch)%ptr) )then
            call self%strategy3Dsrch(iptcl_batch)%ptr%new(self%params, self%strategy3Dspecs(iptcl_batch), self%build)
            ! the shift stored before the search: the origin of the increment the sigma2
            ! update needs (the shift the polar search object records as its previous shift)
            shift_before = self%build%spproj_field%get_2Dshift(iptcl)
            call self%strategy3Dsrch(iptcl_batch)%ptr%srch(self%build%spproj_field, ithr)
            ! the committed pose's view solve (cont_view): its point for the sigma2 residual
            self%view_sol(iptcl_batch)     = view_solve()
            select type( prob_srch => self%strategy3Dsrch(iptcl_batch)%ptr )
                type is( strategy3D_prob )
                    self%disk_njoint_b(iptcl_batch) = prob_srch%s%get_disk_rejects()
            end select
            if( self%params%l_cont_view )then
                select type( prob_srch => self%strategy3Dsrch(iptcl_batch)%ptr )
                    type is( strategy3D_prob )
                        call prob_srch%s%get_view_solution(self%view_sol(iptcl_batch))
                end select
            endif
            if( self%params%l_cart_refine )then
                select type( cont_srch => self%strategy3Dsrch(iptcl_batch)%ptr )
                    type is( strategy3D_cont )
                        call cont_srch%add_work(self%cont_work(ithr))
                end select
            else
                self%incr_shifts(:,iptcl_batch) = self%build%spproj_field%get_2Dshift(iptcl) - shift_before
            endif
            call self%strategy3Dsrch(iptcl_batch)%ptr%kill
            deallocate(self%strategy3Dsrch(iptcl_batch)%ptr)
            nullify(self%strategy3Dsrch(iptcl_batch)%ptr)
        endif
    end subroutine choose_and_run_strategy

    module function on_disk_classic( self, iptcl ) result( l_on_disk )
        class(strategy3D_matcher), target, intent(inout) :: self
        integer,                           intent(in)    :: iptcl
        logical :: l_on_disk
        l_on_disk = .false.
        if( self%l_map_classic ) l_on_disk = ptcl_on_disk(self%params, self%build, iptcl)
    end function on_disk_classic

end submodule simple_strategy3D_matcher_search
