!@descr: the PCG master's half jobs: a pair's reduction, finalization, solves and finish, even and odd
submodule (simple_rec3D_master) simple_rec3D_master_halves
use simple_defs,            only: logfhandle
use simple_final_halfmaps,  only: fsc_curve_digest
use simple_math_ft,         only: get_find_at_crit
use simple_memory_monitor,  only: mem_report
use simple_rec3D_exec,      only: calculate_rec_state_diagnostics, final_raw_file, set_rec_solve_support
use simple_reconstructor,   only: handle_cold_restart_outcome, measure_closed_form_agreement, REC_LAMBDA, &
    &REC_OP_KERNEL, report_closed_form_agreement, validate_solved_map
use simple_refine3D_fnames, only: refine3D_rec_raw_accum_fname, refine3D_rec_trail_accum_fname
use simple_string_utils,    only: fmt_dec, log_item
use simple_syslib,          only: file_exists
use simple_timer,           only: clock_count, clock_seconds_since, tic, toc
!$ use omp_lib,             only: omp_get_max_active_levels, omp_set_max_active_levels, omp_set_num_threads
implicit none
#include "simple_local_flags.inc"

! atomicity prior: fitted B/occupancy/posterior intensity with a species table; otherwise free amplitudes
integer, parameter :: ATM_AMP_MAXITS = 30
real,    parameter :: ATM_AMP_RTOL   = 1.0e-3

! Each task borrows one prepared job until the master joins both halves.
type :: half_task
    type(distributed_half_job), pointer     :: job
    type(parameters),           pointer     :: params
    type(rec_atomic_prior),     pointer     :: fit_prior => null()
    real(dp),                   allocatable :: amplitudes(:)
    integer                                 :: fit_niters, nthr
    real                                    :: fit_resid
    logical                                 :: refinement
end type half_task

contains

    ! Solve the prior-free base pair or the regularized replay.
    module subroutine reduce_solve_state_pair( self, state_here, even, odd, n_even_here, n_odd_here, solve_kind, &
        &fsc_prior, warm_even, warm_odd, atm_even, atm_odd )
        class(rec3D_master), target,   intent(inout) :: self
        integer,                       intent(in)    :: state_here
        character(len=*),              intent(in)    :: solve_kind
        type(image),                   intent(inout) :: even, odd
        integer,                       intent(out)   :: n_even_here, n_odd_here
        real,                optional, intent(in)    :: fsc_prior(:)
        type(image),         optional, intent(in)    :: warm_even, warm_odd
        type(image),         optional, intent(inout) :: atm_even, atm_odd ! atm_prior=yes: the prior'd pair
        type(image)             :: sphere_even, sphere_odd
        integer(timer_int_kind) :: t_pair
        real(dp)                :: rt_corr_pair
        integer                 :: ikind
        ikind = merge(2, 1, present(fsc_prior))
        rt_corr_pair = 0._dp
        call self%mark_transfers(state_here, REC_XFER_REST)
        if( present(fsc_prior) )then
            ! regularized pair: closed form of the base pair (warm_even/odd
            ! are the base solutions it is derived from)
            if( .not. present(warm_even) .or. .not. present(warm_odd) ) &
                &THROW_HARD('distributed PCG regularized pair requires both base half maps')
            call self%prepare_distributed_half_job(state_here, 0, 'even', solve_kind, self%even_job, &
                &fsc_prior, warm_even)
            call self%prepare_distributed_half_job(state_here, 1, 'odd', solve_kind, self%odd_job, &
                &fsc_prior, warm_odd)
        else
            if( present(warm_even) .or. present(warm_odd) ) &
                &THROW_HARD('distributed PCG base solve cannot take replay warm starts')
            call self%prepare_distributed_half_job(state_here, 0, 'even', solve_kind, self%even_job)
            call self%prepare_distributed_half_job(state_here, 1, 'odd', solve_kind, self%odd_job)
            if( solve_kind == 'fullbox' .or. (solve_kind == 'base' .and. self%l_final_snapshot) )then
                ! a final's pairs replay the base reduction's snapshot (solve_final_pairs)
                call self%restore_final_half(self%even_job, solve_kind == 'base' .and. self%params%l_ml_reg)
                call self%restore_final_half(self%odd_job,  solve_kind == 'base' .and. self%params%l_ml_reg)
                if( L_BENCH_GLOB )then
                    self%bt%final_replay_pairs = self%bt%final_replay_pairs + 1
                    self%bt%final_pair_scratch_bytes = max(self%bt%final_pair_scratch_bytes,self%even_job%raw_bytes+self%odd_job%raw_bytes)
                endif
            else
                call self%reduce_distributed_half_pair(self%even_job, self%odd_job)
                call mem_report('assembly.accumulators.live')
                call self%close_distributed_half_job(self%even_job)
                call self%close_distributed_half_job(self%odd_job)
                if( solve_kind == 'base' .and. self%l_frozen_seed .and. .not. self%params%l_trail_rec ) &
                    &call self%frozen_ctx%publish_set(state_here, self%params%box_crop, self%params%smpd_crop)
                if( solve_kind == 'base' .and. self%l_frozen_carry ) call self%carry_ctx%publish_set(state_here, &
                    &self%params%box_crop, self%params%smpd_crop)
                if( self%l_final_halfmaps .and. solve_kind == 'base' )then
                    ! a final's base reduction stops at its snapshot; its pairs are solved by solve_final_pairs
                    self%l_final_snapshot = .true.
                    n_even_here = self%even_job%nptcls + self%even_job%nfrozen
                    n_odd_here  = self%odd_job%nptcls  + self%odd_job%nfrozen
                    call self%mark_transfers(state_here, REC_XFER_BASE_FINALIZE)
                    return
                endif
            endif
        endif
        ! with a frozen term: the union's contributors
        n_even_here = self%even_job%nptcls + self%even_job%nfrozen
        n_odd_here  = self%odd_job%nptcls  + self%odd_job%nfrozen
        call self%mark_transfers(state_here, merge(REC_XFER_ML_FINALIZE, REC_XFER_BASE_FINALIZE, ikind == 2))
        if( L_BENCH_GLOB ) t_pair = tic()
        if( solve_kind == 'base' .and. self%sphere_replay .and. self%even_job%ready .and. self%odd_job%ready )then
            ! the same observations on the sphere first: the iteration's FSC and the display's source
            call self%run_half_pair()
            call self%take_spherical_half(self%even_job, sphere_even)
            call self%take_spherical_half(self%odd_job, sphere_odd)
            call calculate_rec_state_diagnostics(state_here, 'ITERATION', sphere_even, sphere_odd, self%hm_diag, 'sphere')
            ! corrected while the spherical pair exists: it is released below
            if( self%l_correct_fsc )then
                call self%correct_pair_fsc(sphere_even, sphere_odd)
                rt_corr_pair = self%time_last_correct
            endif
            call self%sphere_avg%copy(sphere_even)
            call self%sphere_avg%add(sphere_odd)
            call self%sphere_avg%mul(0.5)
            call sphere_even%kill
            call sphere_odd%kill
        endif
        call self%run_half_pair()
        if( L_BENCH_GLOB )then
            self%bt%rt_solve(ikind) = self%bt%rt_solve(ikind) + toc(t_pair) - rt_corr_pair
            if( self%even_job%ready ) self%bt%rt_half_solve(1,ikind) = self%bt%rt_half_solve(1,ikind) + self%even_job%time_solve
            if( self%odd_job%ready  ) self%bt%rt_half_solve(2,ikind) = self%bt%rt_half_solve(2,ikind) + self%odd_job%time_solve
            if( solve_kind == 'base' .or. solve_kind == 'ml' ) &
                &self%bt%niters(:,ikind) = self%bt%niters(:,ikind) + [self%even_job%niters, self%odd_job%niters]
            t_pair = tic()
        endif

        if( solve_kind == 'base' .and. self%params%l_atm_prior )then
            ! atm_prior=yes: the model on the prior-free pair, the prior on both operators, the cold solve
            ! again into the atm pair; the prior-free pair is the base pair (FSC, products under _base)
            if( self%even_job%ready .and. self%odd_job%ready )then
                if( .not.(present(atm_even) .and. present(atm_odd)) ) &
                    &THROW_HARD('the atomicity-prior re-solve needs its output pair; reduce_solve_state_pair')
                call validate_solved_map(self%even_job%x, 'distributed', state_here, 'even', 'base')
                call validate_solved_map(self%odd_job%x,  'distributed', state_here, 'odd',  'base')
                call self%write_distributed_diagnostics(self%even_job)
                call self%write_distributed_diagnostics(self%odd_job)
                call even%new([self%params%box_crop,self%params%box_crop,self%params%box_crop], self%params%smpd_crop)
                call odd%new( [self%params%box_crop,self%params%box_crop,self%params%box_crop], self%params%smpd_crop)
                call even%set_rmat(self%even_job%x, .false.)
                call odd%set_rmat( self%odd_job%x,  .false.)
                call self%prepare_atomic_prior_on_pair(state_here)
                self%even_job%x = 0.0
                self%odd_job%x  = 0.0
                self%even_job%l_nonzero  = .false.
                self%odd_job%l_nonzero   = .false.
                self%even_job%l_atm_solve = .true.
                self%odd_job%l_atm_solve  = .true.
                self%even_job%solve_kind = 'atm'
                self%odd_job%solve_kind  = 'atm'
                call self%run_half_pair()
                self%atm_nits  = [self%even_job%niters, self%odd_job%niters]
                self%atm_resid = [self%even_job%result%final_rel_residual, self%odd_job%result%final_rel_residual]
                self%atm_mres  = [self%even_job%result%final_rel_residual_m, self%odd_job%result%final_rel_residual_m]
                call self%finish_distributed_half_job(self%even_job, atm_even)
                call self%finish_distributed_half_job(self%odd_job, atm_odd)
                self%l_atm_resolved = .true.
                if( L_BENCH_GLOB ) self%bt%rt_prior_resolve = self%bt%rt_prior_resolve + toc(t_pair)
                call self%mark_transfers(state_here, REC_XFER_BASE_SOLVE)
                return
            endif
        endif
        if( L_BENCH_GLOB )then
            self%bt%rt_prior_resolve = self%bt%rt_prior_resolve + toc(t_pair)
            t_pair = tic()
        endif
        if( present(fsc_prior) )then
            call self%finish_distributed_half_job(self%even_job, even, warm_even)
            call self%finish_distributed_half_job(self%odd_job, odd, warm_odd)
        else
            call self%finish_distributed_half_job(self%even_job, even)
            call self%finish_distributed_half_job(self%odd_job, odd)
            call self%drop_kept_pair()
            if( allocated(self%even_job%kept) ) call move_alloc(self%even_job%kept, self%kept_even)
            if( allocated(self%odd_job%kept)  ) call move_alloc(self%odd_job%kept,  self%kept_odd)
        endif
        if( L_BENCH_GLOB ) self%bt%rt_finish = self%bt%rt_finish + toc(t_pair)
        call self%mark_transfers(state_here, merge(REC_XFER_ML_SOLVE, REC_XFER_BASE_SOLVE, ikind == 2))
    end subroutine reduce_solve_state_pair

    ! Set-up, trail writes, finalization, prior attachment and initial-guess construction are deliberately
    ! serial: they own mask memoization, FFTW planning and the log. Only the raw reduction of the base pair
    ! (reduce_distributed_half_pair) and fully prepared, half-owned operators cross an OpenMP sections
    ! boundary. The regularized pair is prepared whole here; the base pair is set up here, reduced, then
    ! closed by close_distributed_half_job.
    module subroutine prepare_distributed_half_job( self, state_here, eo_here, half, solve_kind, job, &
        &fsc_prior, warm_start )
        class(rec3D_master), target,   intent(inout) :: self
        integer,                       intent(in)    :: state_here, eo_here
        character(len=*),              intent(in)    :: half, solve_kind
        type(distributed_half_job),    intent(inout) :: job
        real,                optional, intent(in)    :: fsc_prior(:)
        type(image),         optional, intent(in)    :: warm_start
        integer(timer_int_kind) :: t_bench_half
        job%state = state_here
        job%eo = eo_here
        job%half = half
        job%solve_kind = solve_kind
        job%nptcls = 0
        job%mass = 0.0_dp
        job%nfrozen = 0
        job%mass_frozen = 0.0_dp
        job%niters = 0
        job%ready = .false.
        job%l_atm_solve = .false.
        job%l_ml_solve = present(fsc_prior)
        ! an iteration's base pair feeds the nonuniform filter's device, which the pass lends, from the PCG's
        job%l_keep_map = self%l_hold_ops .and. self%params%l_nonuniform .and. solve_kind == 'base' .and. .not. self%l_final_halfmaps
        if( .not. associated(self%gpu_pass) ) job%l_keep_map = .false.
        if( job%l_ml_solve .neqv. present(warm_start) ) &
            &THROW_HARD('distributed PCG regularized pair requires both FSC and base map')
        if( allocated(job%x) ) deallocate(job%x)
        if( allocated(job%rel_res_hist) ) deallocate(job%rel_res_hist)
        job%prior_npositive = 0
        job%prior_positive_min = 0.0
        job%prior_positive_max = 0.0
        job%prior_to_khat_l1 = 0.0
        job%prior_to_khat_rms = 0.0
        if( job%l_ml_solve )then
            call self%prepare_regularized_half_job(job, fsc_prior, warm_start)
            return
        endif
        ! an operator kept by a state without a regularized pair is stale (new kills it)
        if( allocated(job%d_raw) ) deallocate(job%d_raw)
        job%l_keep_op = .false.
        if( L_BENCH_GLOB ) t_bench_half = tic()
        call job%recop%new(self%params%box_crop, self%params%smpd_crop, REC_LAMBDA, &
            &fft_nthreads=self%rec_half_nthreads)
        ! serial: the spherical mask memoizes coordinates at module scope
        if( solve_kind == 'base' .and. self%sphere_replay )then
            call job%recop%set_window_sphere(self%params%msk_crop)
        else if( solve_kind == 'fullbox' )then
            call job%recop%set_window_sphere(0.)
        else
            call set_rec_solve_support(job%recop, self%params, self%state_support_msk, self%l_state_support)
        endif
        call job%recop%begin_reduction
        if( L_BENCH_GLOB ) self%bt%rt_op_setup = self%bt%rt_op_setup + toc(t_bench_half)
    end subroutine prepare_distributed_half_job

    ! Save the diagnostic half, then cold-start the ordinary map on its own support.
    module subroutine take_spherical_half( self, job, volume)
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        type(image),                 intent(inout) :: volume
        call handle_cold_restart_outcome(job%result, 'iteration', job%half, 'sphere')
        call validate_solved_map(job%x, 'iteration', job%state, job%half, 'sphere')
        call volume%new([self%params%box_crop,self%params%box_crop,self%params%box_crop], self%params%smpd_crop)
        call volume%set_rmat(job%x,.false.)
        call job%recop%set_window_volume(self%state_support_msk)
        call job%recop%project_finalized_rhs(self%params%l_ml_reg)
        job%x = 0.
        job%l_nonzero = .false.
    end subroutine take_spherical_half

    ! the base pair's raw reductions, the two halves concurrently when the master has the threads: each
    ! reads its own artifacts into its own accumulators in ascending part order, so the sums do not change
    module subroutine reduce_distributed_half_pair( self, even, odd )
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: even, odd
        integer(timer_int_kind) :: t_pair
        real(dp)                :: rt_pair, rt_busy
        if( L_BENCH_GLOB ) t_pair = tic()
        if( self%rec_master_nthreads >= 2 )then
            !$omp parallel sections num_threads(2) default(shared)
            !$omp section
            call self%reduce_distributed_half_job(even)
            !$omp section
            call self%reduce_distributed_half_job(odd)
            !$omp end parallel sections
        else
            call self%reduce_distributed_half_job(even)
            call self%reduce_distributed_half_job(odd)
        endif
        if( L_BENCH_GLOB )then
            rt_pair = real(toc(t_pair),dp)
            ! the pair's wall time, split between summation and read I/O as the halves spent theirs
            rt_busy = even%time_reduce + odd%time_reduce
            if( rt_busy > 0._dp )then
                self%bt%rt_sum  = self%bt%rt_sum  + rt_pair * (even%time_sum + odd%time_sum) / rt_busy
                self%bt%rt_read = self%bt%rt_read + rt_pair * max(0._dp, 1._dp - (even%time_sum + odd%time_sum) / rt_busy)
            endif
            self%bt%raw_bytes = self%bt%raw_bytes + even%raw_bytes + odd%raw_bytes
            self%bt%nraw      = self%bt%nraw      + even%nraw      + odd%nraw
        endif
    end subroutine reduce_distributed_half_pair

    ! One half's raw reduction (a carried chain, else the parts' contributions in the pass's slots). File lookup, unit
    ! changes and reads share a lock (the chain's reader's, the slots' own); each half sums on its own.
    module subroutine reduce_distributed_half_job( self, job )
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        type(string)            :: fname
        integer                 :: part_here, n_part
        real(dp)                :: part_mass, rt_sum_part
        integer(int64)          :: part_wset_id(2), part_bytes
        integer(timer_int_kind) :: t_phase
        ! the reduction's summation and scaling are timed apart from its read I/O
        job%time_sum  = 0._dp
        job%raw_bytes = 0_int64
        job%nraw      = 0
        t_phase = clock_count()
        if( self%params%l_trail_rec .and. self%l_chain_carry .and. self%l_chain_in_store )then
            ! a carried chain is the whole of this iteration's data
            call self%trail_store%add_half(job%state, job%eo, job%recop, 1.0, job%nptcls, mass=job%mass, rt_sum=job%time_sum)
        else if( self%params%l_trail_rec .and. self%l_chain_carry )then
            ! a carried chain is the whole of this iteration's data
            !$omp critical(rec_raw_file_access)
            fname = refine3D_rec_trail_accum_fname(job%state, job%half)
            if( L_BENCH_GLOB ) call add_raw_read_size(fname, job)
            !$omp end critical(rec_raw_file_access)
            call job%recop%add_raw_accum_weighted(fname, job%state, job%eo, 1, 1, &
                &self%chain_provenance, 1.0, job%nptcls, mass=job%mass, rt_sum=job%time_sum)
            call fname%kill
        else
            do part_here = 1, self%params%nparts
                ! the other half's thread builds its names here too, and a returned string's length is static
                !$omp critical(rec_raw_file_access)
                fname = refine3D_rec_raw_accum_fname(job%state, part_here, self%params%numlen, job%half)
                !$omp end critical(rec_raw_file_access)
                call job%recop%add_raw_part(self%exch, fname, job%state, job%eo, part_here, self%params%nparts, &
                    &self%provenance, n_part, part_mass, part_wset_id, rt_sum_part, part_bytes)
                if( any(part_wset_id /= self%wset_id) ) THROW_HARD('a raw PCG part belongs to another state weight set')
                ! the bench's raw files: what the reduction read from files
                if( .not. self%exch%is_shared() )then
                    job%raw_bytes = job%raw_bytes + part_bytes
                    job%nraw      = job%nraw + 1
                endif
                job%nptcls   = job%nptcls   + n_part
                job%mass     = job%mass     + part_mass
                job%time_sum = job%time_sum + rt_sum_part
                call fname%kill
            enddo
        endif
        job%time_reduce = clock_seconds_since(t_phase)
    end subroutine reduce_distributed_half_job

    ! the base half after its reduction: the trailing chain, finalization and the zero start
    module subroutine close_distributed_half_job( self, job )
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        type(string)            :: fname
        integer                 :: n_part, n_full_half, state_here, eo_here
        integer(timer_int_kind) :: t_bench_half
        real                    :: realized_fraction, update_weight, current_scale
        logical                 :: l_chain_exists, l_seed_chain
        state_here = job%state
        eo_here    = job%eo
        if( L_BENCH_GLOB ) t_bench_half = tic()
        ! an add-on half without cohort contributors is solved from its frozen term
        if( job%nptcls == 0 .and. .not. self%l_frozen_rec )then
            if( job%solve_kind == 'base' .and. self%l_frozen_seed .and. .not. self%params%l_trail_rec ) &
                &call self%frozen_ctx%write_set_half(state_here, self%params%box_crop, eo_here, job%recop, 0, 0.0_dp, self%frozen_provenance)
            call job%recop%kill
            return
        endif
        if( .not. self%l_chain_carry )then
            realized_fraction = self%realized_fractions(state_here)
            update_weight = self%update_weights(state_here)
            l_seed_chain = rec_trail_seed_requested(self%cline)
            ! the full population is what a chain represents: checked where a chain is written (a
            ! caller-owned weight table reconstructs without one, and the project cannot count it)
            if( self%params%l_trail_rec .or. l_seed_chain )then
                n_full_half = self%count_full_state_half(state_here, eo_here)
                if( n_full_half < job%nptcls ) &
                    &THROW_HARD('PCG current half population exceeds its full population')
            endif
            fname = refine3D_rec_trail_accum_fname(state_here, job%half)
            if( self%l_chain_in_store )then
                l_chain_exists = .true.
            else
                l_chain_exists = file_exists(fname)
            endif
            if( self%params%l_trail_rec )then
                if( realized_fraction <= 0.0 ) &
                    &THROW_HARD('PCG trailing update has zero realized state fraction')
                if( l_chain_exists .and. 1.0-update_weight > 0.01 )then
                    ! population rule: set_chain_blend_weights
                    current_scale = self%current_scales(state_here)
                    call job%recop%scale_raw_accum(current_scale)
                    if( self%l_chain_in_store )then
                        call self%trail_store%add_half(state_here, eo_here, job%recop, self%chain_weights(state_here), n_part)
                    else
                        call job%recop%add_raw_accum_weighted(fname, state_here, eo_here, 1, 1, &
                            &self%chain_provenance, self%chain_weights(state_here), n_part)
                    endif
                else
                    current_scale = 1.0 / realized_fraction
                    call job%recop%scale_raw_accum(current_scale)
                endif
                call self%write_chain_half(job%recop, fname, state_here, eo_here)
                if( .not. l_chain_exists .or. 1.0-update_weight <= 0.01 ) &
                    &call job%recop%scale_raw_accum(realized_fraction)
                write(logfhandle,'(A)') log_item('PCG TRAIL', 'state '//int2str(state_here)//' '//&
                    &(trim(job%half)//',')//repeat(' ', max(0, 4-len_trim(job%half)))//&
                    &' realized fraction '//fmt_dec(realized_fraction, 4)//', update weight '//fmt_dec(update_weight, 4))
            else if( l_seed_chain )then
                call self%write_chain_half(job%recop, fname, state_here, eo_here)
            endif
            call fname%kill
        endif
        if( L_BENCH_GLOB ) self%bt%rt_chain = self%bt%rt_chain + toc(t_bench_half)
        ! solve3D_addon: the producer publishes the frozen particles' reduction; a consumer adds the frozen
        ! term after the cohort chain is written and before any finalization or prior, so FSC,
        ! regularization and NU describe the union and the chain the cohort; a carrier publishes the union
        if( job%solve_kind == 'base' .and. self%l_frozen_seed .and. .not. self%params%l_trail_rec ) call self%frozen_ctx%write_set_half(state_here, &
            &self%params%box_crop, eo_here, job%recop, job%nptcls, job%mass, self%frozen_provenance)
        if( self%l_frozen_rec )then
            call self%frozen_ctx%add_set_half(state_here, self%params%box_crop, self%params%smpd_crop, eo_here, job%recop, &
                &self%frozen_provenance, job%nfrozen, job%mass_frozen)
            write(logfhandle,'(A)') log_item('PCG', 'state '//int2str(state_here)//' '//trim(job%half)//&
                &', frozen term added ('//int2str(job%nfrozen)//' frozen particles)')
            if( job%solve_kind == 'base' .and. self%l_frozen_carry ) call self%carry_ctx%write_set_half(state_here, &
                &self%params%box_crop, eo_here, job%recop, &
                &job%nptcls + job%nfrozen, job%mass + job%mass_frozen, self%frozen_provenance)
            if( job%nptcls + job%nfrozen == 0 )then
                call job%recop%kill
                return
            endif
        endif

        if( self%l_final_halfmaps .and. job%solve_kind == 'base' )then
            if( L_BENCH_GLOB ) t_bench_half = tic()
            call job%recop%write_raw_accum(final_raw_file(state_here,job%half),state_here,eo_here,1,1,&
                &job%nptcls + job%nfrozen,self%provenance,mass=job%mass + job%mass_frozen,wset_id=self%wset_id)
            call job%recop%kill
            if( L_BENCH_GLOB ) self%bt%rt_final_snapshot = self%bt%rt_final_snapshot + toc(t_bench_half)
            return
        endif
        call self%finalize_cold_half(job, self%params%l_ml_reg)
    end subroutine close_distributed_half_job

    module subroutine restore_final_half( self, job, keep_for_ml)
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        logical,                     intent(in)    :: keep_for_ml
        type(string)            :: fname
        integer(int64)          :: saved_id(2)
        integer(timer_int_kind) :: start
        start = clock_count()
        fname = final_raw_file(job%state,job%half)
        call job%recop%add_raw_accum(fname,job%state,job%eo,1,1,self%provenance,job%nptcls,&
            &mass=job%mass,wset_id=saved_id,rt_sum=job%time_sum)
        if( any(saved_id /= self%wset_id) ) THROW_HARD('final half belongs to another state weight set')
        job%time_reduce = clock_seconds_since(start)
        if( L_BENCH_GLOB )then
            job%raw_bytes = 0_int64
            job%nraw = 0
            call add_raw_read_size(fname,job)
            self%bt%nraw = self%bt%nraw + job%nraw
            self%bt%raw_bytes = self%bt%raw_bytes + job%raw_bytes
            self%bt%rt_sum = self%bt%rt_sum + job%time_sum
            self%bt%rt_read = self%bt%rt_read + max(0._dp,job%time_reduce-job%time_sum)
        endif
        call self%finalize_cold_half(job,keep_for_ml)
    end subroutine restore_final_half

    module subroutine finalize_cold_half( self, job,keep_for_ml)
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        logical,                     intent(in)    :: keep_for_ml
        integer(timer_int_kind) :: t_phase
        integer, allocatable :: slot_here ! the device's slot of this half; not allocated, the operator comes back
        integer :: eo_here
        eo_here = job%eo
        if( self%l_hold_ops ) slot_here = eo_here + 1
        t_phase = tic()
        if( keep_for_ml )then
            ! the regularized pair that follows is this operator, regularized (prepare_regularized_half_job)
            call job%recop%end_accum(.true., job%d_raw, device=self%device, slot=slot_here)
            job%l_keep_op = .true.
            ! what the reduction represents: the chain half written above, else the base reduction
            job%nptcls_raw = job%nptcls
            job%mass_raw   = job%mass
            if( self%params%l_trail_rec .and. self%chain_written(eo_here+1) )then
                job%nptcls_raw = self%chain_contrib(eo_here+1)
                job%mass_raw   = self%chain_mass(eo_here+1)
            endif
        else
            call job%recop%end_accum(.true., keep_rhs=self%sphere_replay .and. job%solve_kind == 'base', device=self%device, &
                &slot=slot_here)
        endif
        call job%recop%set_op_mode(REC_OP_KERNEL)
        job%time_finalize = real(toc(t_phase),dp)
        if( L_BENCH_GLOB ) self%bt%rt_finalize(1) = self%bt%rt_finalize(1) + job%time_finalize
        ! the base solve starts from zero
        allocate(job%x(self%params%box_crop,self%params%box_crop,self%params%box_crop), source=0.0)
        job%l_nonzero = .false.
        job%ready = .true.
    end subroutine finalize_cold_half

    ! The regularized pair is its base pair's operator, kept by finish_distributed_half_job and
    ! regularized: the support in force now, P_tau from the base pair's FSC, the preconditioner
    ! rebuilt from the base reduction's raw density. Neither the raw artifacts nor the trailing
    ! chain are read again, and the RHS fold and Khat are not rebuilt
    module subroutine prepare_regularized_half_job( self, job, fsc_prior, warm_start )
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        real,                        intent(in)    :: fsc_prior(:)
        type(image),                 intent(in)    :: warm_start
        integer(timer_int_kind) :: t_phase
        if( .not. job%l_keep_op .or. .not. allocated(job%d_raw) ) &
            &THROW_HARD('the regularized pair needs the finalized operator of its base pair')
        job%l_keep_op   = .false.
        job%nptcls      = job%nptcls_raw
        job%mass        = job%mass_raw
        job%time_reduce = 0.0_dp
        if( L_BENCH_GLOB ) t_phase = tic()
        call set_rec_solve_support(job%recop, self%params, self%state_support_msk, self%l_state_support)
        if( L_BENCH_GLOB ) self%bt%rt_op_setup = self%bt%rt_op_setup + toc(t_phase)
        if( self%l_final_halfmaps ) call self%check_final_prior_window(job)
        t_phase = tic()
        call job%recop%set_ml_prior(fsc_prior, self%params%tau, self%params%hp)
        job%prior_digest = fsc_curve_digest(fsc_prior)
        job%band_shell = get_find_at_crit(fsc_prior, 0.143)
        call job%recop%regularize_finalized(job%d_raw)
        call job%recop%set_op_mode(REC_OP_KERNEL)
        job%time_finalize = real(toc(t_phase),dp)
        if( L_BENCH_GLOB ) self%bt%rt_finalize(2) = self%bt%rt_finalize(2) + job%time_finalize
        call job%recop%get_ml_prior_stats(job%prior_npositive, job%prior_positive_min, &
            &job%prior_positive_max, job%prior_to_khat_l1, job%prior_to_khat_rms, device=self%device)
        ! the regularized map is the closed-form P_tau optimum of the
        ! current base solution (shrink_by_ml_prior); nothing is solved
        job%x = warm_start%get_rmat()
        job%l_nonzero = .false.
        job%ready = .true.
    end subroutine prepare_regularized_half_job

    ! A final's regularized pair takes the recorded curve on any window; the window must be its designated
    ! support (else the sphere), logged with the support's and the FSC mask's digests
    module subroutine check_final_prior_window( self, job )
        use simple_final_halfmaps, only: final_voxel_digest
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        real, allocatable :: window(:,:,:)
        type(image)       :: win
        character(len=24) :: wdigest
        window = job%recop%get_window()
        if( self%l_state_support )then
            if( .not. self%final_meas%window_is_support(window) ) &
                &THROW_HARD('a final regularized pair is solved on another window than its support')
        endif
        wdigest = 'none'
        if( allocated(window) )then
            call win%new([self%params%box_crop,self%params%box_crop,self%params%box_crop], self%params%smpd_crop)
            call win%set_rmat(window, .false.)
            write(wdigest,'(I0)') final_voxel_digest(win)
            call win%kill
        endif
        write(logfhandle,'(A)') log_item('FINAL ML PRIOR', 'state '//int2str(job%state)//' '//trim(job%half)// &
            &': recorded curve, '//trim(self%state_support_kind)//' window digest '//trim(wdigest)//', support digest '// &
            &trim(self%final_meas%support_digest_text())//', mask digest '//trim(self%final_meas%mask_digest_text()))
    end subroutine check_final_prior_window

    ! bench: one raw accumulator about to be read into job's reduction, and its size
    subroutine add_raw_read_size( fname, job )
        class(string),              intent(in)    :: fname
        type(distributed_half_job), intent(inout) :: job
        integer(int64) :: nbytes
        nbytes = -1_int64
        inquire(file=fname%to_char(), size=nbytes)
        job%raw_bytes = job%raw_bytes + max(0_int64, nbytes)
        job%nraw      = job%nraw + 1
    end subroutine add_raw_read_size

    ! Run the prepared half solves, or fit amplitudes against their common atomic prior.
    module subroutine run_half_pair( self, fit_prior )
#ifdef MACOSX
        use, intrinsic :: iso_c_binding, only: c_int, c_ptr, c_funptr, c_funloc, c_loc
#endif
        class(rec3D_master),    target,           intent(inout) :: self
        type(rec_atomic_prior), optional, target, intent(in)    :: fit_prior
        type(half_task), target :: tasks(2)
        integer :: h
#ifdef MACOSX
        interface
            function simple_run_thread_pair(work, first, second) bind(c) result(rc)
                import :: c_int, c_funptr, c_ptr
                type(c_funptr), value :: work
                type(c_ptr),    value :: first, second
                integer(c_int) :: rc
            end function
        end interface
        integer(c_int) :: rc
#else
        integer :: previous_max_active_levels
#endif
        logical :: concurrent, gpu_solve
        gpu_solve = allocated(self%device) .and. .not. present(fit_prior) .and. .not. self%even_job%l_atm_solve &
            &.and. .not. self%odd_job%l_atm_solve
        concurrent = .not. gpu_solve .and. self%even_job%ready .and. self%odd_job%ready .and. self%rec_master_nthreads >= 2
        if( allocated(self%device) .and. .not. gpu_solve ) write(logfhandle,'(A)') &
            &'>>> PCG COMPUTE ROUTE CPU (atomicity-prior operator)'
        self%even_job%l_concurrent = concurrent
        self%odd_job%l_concurrent  = concurrent
        tasks(1)%job => self%even_job
        tasks(2)%job => self%odd_job
        do h = 1, 2
            tasks(h)%params     => self%params
            tasks(h)%refinement = self%l_refinement
            tasks(h)%nthr       = merge(self%rec_half_nthreads, self%rec_master_nthreads, concurrent)
            if( present(fit_prior) ) tasks(h)%fit_prior => fit_prior
        enddo
        if( concurrent )then
#ifdef MACOSX
            ! Independent host threads give libgomp a top-level team per half. Nested team
            ! teardown can deadlock in the Darwin runtime during the parallel PCG kernels.
            rc = simple_run_thread_pair(c_funloc(run_half_thread), c_loc(tasks(1)), c_loc(tasks(2)))
            if( rc /= 0 ) THROW_HARD('could not run the half-map pair, pthread status '//int2str(rc))
#else
            previous_max_active_levels = 1
            !$ previous_max_active_levels = omp_get_max_active_levels()
            !$ call omp_set_max_active_levels(max(2, previous_max_active_levels))
            !$omp parallel sections num_threads(2) default(shared)
            !$omp section
            call run_half_task(tasks(1))
            !$omp section
            call run_half_task(tasks(2))
            !$omp end parallel sections
            !$ call omp_set_max_active_levels(previous_max_active_levels)
#endif
            !$ call omp_set_num_threads(self%rec_master_nthreads)
        else if( gpu_solve )then
            call run_half_task(tasks(1), self%device)
            call run_half_task(tasks(2), self%device)
        else
            call run_half_task(tasks(1))
            call run_half_task(tasks(2))
        endif
        if( present(fit_prior) )then
            do h = 1, 2
                self%atm_c(:,h)      = tasks(h)%amplitudes
                self%atm_amp_nits(h) = tasks(h)%fit_niters
                self%atm_amp_rres(h) = tasks(h)%fit_resid
            enddo
        endif
    end subroutine run_half_pair

    ! Finalization is serial for deterministic logging, diagnostics and
    ! image/FFTW lifecycle management.
    module subroutine finish_distributed_half_job( self, job, volume, warm_start )
        class(rec3D_master), target,   intent(inout) :: self
        type(distributed_half_job),    intent(inout) :: job
        type(image),                   intent(inout) :: volume
        type(image),         optional, intent(in)    :: warm_start
        if( .not. job%ready ) return
        call handle_cold_restart_outcome(job%result, 'distributed', job%half, job%solve_kind)
        call validate_solved_map(job%x, 'distributed', job%state, job%half, job%solve_kind)
        if( allocated(job%x_cf) )then
            call measure_closed_form_agreement(job%x_cf, job%x, self%params%box_crop, self%params%smpd_crop, &
                &job%band_shell, job%result)
            deallocate(job%x_cf)
        endif
        call volume%new([self%params%box_crop,self%params%box_crop,self%params%box_crop], self%params%smpd_crop)
        call volume%set_rmat(job%x, .false.)
        call report_beyond_band_excess(volume, self%params, job%state, job%half, job%solve_kind)
        call self%write_distributed_diagnostics(job)
        call report_closed_form_agreement('DISTRIBUTED', job%state, job%half, job%result)
        if( .not. job%l_keep_op ) call job%recop%kill
        if( allocated(job%x) ) deallocate(job%x)
        if( allocated(job%x_cf) ) deallocate(job%x_cf)
        if( allocated(job%rel_res_hist) ) deallocate(job%rel_res_hist)
        job%ready = .false.
    end subroutine finish_distributed_half_job
    logical function rec_trail_seed_requested( cline ) result(l_seed)
        class(cmdline), intent(in) :: cline
        type(string) :: value
        l_seed = .false.
        if( .not. cline%defined('trail_seed') ) return
        value = cline%get_carg('trail_seed')
        l_seed = trim(value%to_char()) == 'yes'
        call value%kill
    end function rec_trail_seed_requested

#ifdef MACOSX
    recursive function run_half_thread( arg ) bind(c, name='simple_rec3d_run_half') result(retval)
        use, intrinsic :: iso_c_binding, only: c_ptr, c_f_pointer, c_null_ptr
        type(c_ptr),     value   :: arg
        type(half_task), pointer :: task
        type(c_ptr) :: retval
        call c_f_pointer(arg, task)
        call run_half_task(task)
        retval = c_null_ptr
    end function run_half_thread
#endif

    recursive subroutine run_half_task( task, device )
        class(rec_device), optional, intent(inout) :: device
        type(half_task),             intent(inout) :: task
        integer(timer_int_kind) :: t_phase
        if( .not. task%job%ready ) return
        !$ call omp_set_num_threads(task%nthr)
        associate( job => task%job, params => task%params, refinement => task%refinement )
            if( associated(task%fit_prior) )then
                call job%recop%fit_atom_amplitudes(task%fit_prior, task%amplitudes, ATM_AMP_MAXITS, ATM_AMP_RTOL, &
                    &task%fit_niters, task%fit_resid)
                return
            endif
            job%used_device = present(device)
            t_phase = clock_count()
            if( job%l_ml_solve )then
                call job%recop%solve_regularized(job%x, params%maxits_ml, job%rel_res_hist, &
                    &job%niters, job%result, job%x_cf, mres_at_exit=.not. refinement, cf_residuals=.not. refinement, device=device)
            else if( job%l_atm_solve )then
                call job%recop%solve_with_cold_restart(job%x, job%l_nonzero, params%maxits_atm, params%rtol_atm, &
                    &job%rel_res_hist, job%niters, job%result, mres_at_exit=.not.(refinement .and. params%rtol_atm <= 0.))
            else if( job%l_keep_map .and. present(device) )then
                call job%recop%solve_with_cold_restart(job%x, job%l_nonzero, params%maxits_rec, params%rtol, &
                    &job%rel_res_hist, job%niters, job%result, mres_at_exit=.not.(refinement .and. params%rtol <= 0.), &
                    &device=device, kept=job%kept)
            else
                call job%recop%solve_with_cold_restart(job%x, job%l_nonzero, params%maxits_rec, params%rtol, &
                    &job%rel_res_hist, job%niters, job%result, mres_at_exit=.not.(refinement .and. params%rtol <= 0.), device=device)
            endif
            job%time_solve = clock_seconds_since(t_phase)
        end associate
    end subroutine run_half_task

    ! The current matching band in native crop-box shells (params%kfromto(2)),
    ! or 0 when it does not describe a usable band of this volume.
    integer function matched_band_kstop( params, volume ) result( kstop )
        type(parameters), intent(in) :: params
        type(image),      intent(in) :: volume
        kstop = params%kfromto(2)
        if( kstop < 1 .or. kstop >= volume%get_filtsz() ) kstop = 0
    end function matched_band_kstop

    ! Diagnostic only: report when the shells beyond the matching band carry
    ! more RMS amplitude than the band-edge shell, the regression signal of
    ! the fixed-iteration solve's beyond-band excess. Silent without a matching band.
    subroutine report_beyond_band_excess( volume, params, state, half, solve_kind )
        type(image),      intent(in) :: volume
        type(parameters), intent(in) :: params
        integer,          intent(in) :: state
        character(len=*), intent(in) :: half, solve_kind
        real, parameter :: EXCESS_REPORT_RATIO = 10.
        type(image) :: tmpvol
        complex     :: comp
        real(dp)    :: sumsq_edge, sumsq_beyond
        real        :: ratio
        integer     :: lims(3,2), phys(3), h, k, l, sh, n_edge, n_beyond, kstop
        kstop = matched_band_kstop(params, volume)
        if( kstop < 1 ) return
        call tmpvol%copy(volume)
        call tmpvol%fft()
        lims         = tmpvol%loop_lims(2)
        sumsq_edge   = 0.0_dp
        sumsq_beyond = 0.0_dp
        n_edge       = 0
        n_beyond     = 0
        !$omp parallel do collapse(3) default(shared) private(h,k,l,sh,phys,comp) &
        !$omp reduction(+:sumsq_edge,sumsq_beyond,n_edge,n_beyond) schedule(static) proc_bind(close)
        do h = lims(1,1),lims(1,2)
            do k = lims(2,1),lims(2,2)
                do l = lims(3,1),lims(3,2)
                    sh = nint(sqrt(real(h*h + k*k + l*l)))
                    if( sh < kstop ) cycle
                    phys = tmpvol%comp_addr_phys(h,k,l)
                    comp = tmpvol%get_cmat_at(phys(1),phys(2),phys(3))
                    if( sh == kstop )then
                        sumsq_edge = sumsq_edge + real(comp,dp)**2 + real(aimag(comp),dp)**2
                        n_edge     = n_edge + 1
                    else
                        sumsq_beyond = sumsq_beyond + real(comp,dp)**2 + real(aimag(comp),dp)**2
                        n_beyond     = n_beyond + 1
                    endif
                end do
            end do
        end do
        !$omp end parallel do
        call tmpvol%kill
        if( n_edge < 1 .or. n_beyond < 1 .or. sumsq_edge <= 0.0_dp ) return
        ratio = real(sqrt( (sumsq_beyond / real(n_beyond,dp)) / (sumsq_edge / real(n_edge,dp)) ))
        if( ratio >= EXCESS_REPORT_RATIO )then
            write(logfhandle,'(A)') log_item('PCG BAND EXCESS', 'state '//int2str(state)//' '//trim(half)//' '//trim(solve_kind)//&
                &', beyond/edge rms ratio '//fmt_dec(ratio, 1)//' at band edge k='//int2str(kstop))
        endif
    end subroutine report_beyond_band_excess

end submodule simple_rec3D_master_halves
