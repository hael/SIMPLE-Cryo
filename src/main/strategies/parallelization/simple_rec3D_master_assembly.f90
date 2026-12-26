!@descr: the PCG master's assembly: the states without particles, its devices' loans and their traffic record
submodule (simple_rec3D_master) simple_rec3D_master_assembly
use simple_defs,               only: logfhandle, OSMPL_PAD_FAC
use simple_defs_fname,         only: MRC_EXT, PPROC_SUFFIX
use simple_gpu_open,           only: open_gpu_route
use simple_map_reduce,         only: runs_side_by_side
use simple_memory_monitor,     only: mem_monitor_is_enabled
use simple_nu_filter_device,   only: NU_DEVICE_LABELS
use simple_rec3D_exec,         only: build_rec_state_support, commit_rec_states, rec3D_master_nthr, rec_raw_provenance, &
    &validate_rec_common
use simple_rec_device_factory, only: allow_rec_hold, make_rec_device, release_rec_hold
use simple_reconstructor,      only: rec_part_contributes
use simple_refine3D_fnames,    only: refine3D_fsc_fname, refine3D_iter_vol_fname, refine3D_rec_raw_accum_fname, &
    &refine3D_state_halfvol_fname, refine3D_state_vol_fbody, refine3D_state_vol_fname
use simple_string_utils,       only: fmt_dec, log_item, real2str
use simple_syslib,             only: del_file, del_files_matching, file_exists
use simple_timer,              only: tic, toc
use simple_vol_pproc_policy,   only: remove_display_products
!$ use omp_lib,                only: omp_get_max_threads, omp_get_thread_limit, omp_set_num_threads
implicit none
#include "simple_local_flags.inc"

contains

    ! The assembly's start on the caller's params, build and cline: what was asked, the weight set and the frozen
    ! terms, the device, the populations and the states without particles
    module subroutine new( self, params, build, cline, deliver_display, refinement, trail_store, gpu_pass, nthr, writer, &
        &exchange )
        use simple_qsys_resident_lane, only: resident_job_exchange
        class(rec3D_master),    target,           intent(inout) :: self
        type(parameters),       target,           intent(inout) :: params
        type(builder),          target,           intent(inout) :: build
        class(cmdline),         target,           intent(inout) :: cline
        logical,                                  intent(in)    :: deliver_display
        logical,                optional,         intent(in)    :: refinement
        class(rec_trail_store), optional, target, intent(inout) :: trail_store ! a refine3D run's chain, held for the run
        class(master_gpu_pass), optional, target, intent(inout) :: gpu_pass    ! the refine3D master's: it lends the PCG's device
        integer,                optional,         intent(in)    :: nthr
        class(volume_writer),   optional, target, intent(inout) :: writer      ! the caller joins the display's volumes
        class(part_exchange),   optional, target, intent(inout) :: exchange    ! the parts' pass; the JOB's without it
        type(rec_assemble_bench) :: fresh
        call self%kill
        self%bt     = fresh
        self%params => params
        self%build  => build
        self%cline  => cline
        if( present(trail_store) ) self%trail_store => trail_store
        if( present(gpu_pass) ) self%gpu_pass => gpu_pass
        ! the pass the parts published to: the caller's, else the exchange of the JOB this process runs (files outside a
        ! resident lane's JOB that carries one)
        if( present(exchange) )then
            self%exch => exchange
        else
            self%exch => resident_job_exchange()
        endif
        if( L_BENCH_GLOB ) self%t_bench = tic()
        allocate(self%even_job%recop, self%odd_job%recop, self%even_job%result, self%odd_job%result)
        self%l_final_halfmaps = .false.
        if( self%cline%defined('final_halfmaps') ) self%l_final_halfmaps = self%cline%get_carg('final_halfmaps') == 'yes'
        self%l_refinement = .false.
        if( present(refinement) ) self%l_refinement = refinement
        self%startup_fsc = .false.
        if( self%cline%defined('sphere_fsc') ) self%startup_fsc = self%cline%get_carg('sphere_fsc') == 'startup'
        self%iteration_fsc = self%params%oritype == 'ptcl3D' .and. (self%l_refinement .or. self%cline%defined('sphere_fsc')) &
            &.and. .not. self%l_final_halfmaps
        self%sphere_replay = .false.
        ! the iteration's curve corrected in its mask; a startup seed and class averages keep the direct curve
        self%l_correct_fsc = self%iteration_fsc .and. .not. self%startup_fsc .and. self%params%l_envfsc .and. &
            &(self%params%automsk == 'density' .or. self%params%automsk == 'nu' .or. self%params%automsk == 'file')
        self%deliver_display = deliver_display
        self%l_display = deliver_display .and. self%params%postprocess == 'yes'
        call validate_rec_common(self%params)
        self%l_store = .false.
        if( associated(self%trail_store) ) self%l_store = self%params%l_trail_rec
        self%l_chain_in_store = .false.
        ! m_estimator=flex: masses come from the state weight set (its members)
        self%l_weighted = self%params%l_m_estimator_flex
        self%wset_id    = 0_int64
        if( self%l_weighted )then
            call self%wset%new(self%build%spproj, self%build%spproj_field)
            if( self%wset%get_nstates() /= self%params%nstates ) THROW_HARD('nstates differs from the state weight set; PCG master')
            self%wset_id = [self%wset%get_generation(), self%wset%get_layout_digest()]
        endif
        ! solve3D_addon handshakes (in-process only): consume or produce the frozen term named by the run context
        self%l_frozen_rec   = self%cline%defined('frozen_rec')
        self%l_frozen_seed  = self%cline%defined('frozen_seed')
        self%l_frozen_carry = self%cline%defined('frozen_carry')
        if( self%l_frozen_rec .and. self%l_frozen_seed ) THROW_HARD('a reconstruction cannot both produce and consume a frozen set')
        if( self%l_frozen_rec ) call self%frozen_ctx%load(self%cline%get_carg('frozen_rec'), &
            &self%params%nstates, self%build%spproj_field%get_noris(), self%params%cc_objfun, producer=.false., wset_id=self%wset_id)
        if( self%l_frozen_seed ) call self%frozen_ctx%load(self%cline%get_carg('frozen_seed'), &
            &self%params%nstates, self%build%spproj_field%get_noris(), self%params%cc_objfun, producer=.true., wset_id=self%wset_id)
        ! the carried sums are the union's full raw sums: written beside a consumed frozen term, never trailing
        if( self%l_frozen_carry )then
            if( .not. self%l_frozen_rec ) THROW_HARD('carried sums are written only beside a consumed frozen term')
            if( self%params%l_trail_rec ) THROW_HARD('carried sums are full raw sums: no trailing reconstruction')
            call self%carry_ctx%load(self%cline%get_carg('frozen_carry'), self%params%nstates, self%build%spproj_field%get_noris(), &
                &self%params%cc_objfun, producer=.false., wset_id=self%wset_id, carried=.true.)
        endif
        call self%open_device(nthr)
        call self%init_populations
        call self%find_empty_states
        if( L_BENCH_GLOB )then
            self%bt%rt_init     = toc(self%t_bench)
            self%bt%nthr_master = self%rec_master_nthreads
            self%bt%nthr_half   = self%rec_half_nthreads
            allocate(self%bt%xfer(REC_NXFER,self%params%nstates))
            ! what the devices took before the first state (their making) is no state's
            self%xfer_last = self%devices_record()
        endif
        self%l_own_writer = .not. present(writer)
        if( present(writer) )then
            self%writer => writer
        else
            allocate(self%writer)
            call self%writer%new
        endif
        self%l_live = .true.
    end subroutine new

    ! the master's team and the PCG's device: the pass's, lent, or this assembly's own with its session and budget
    module subroutine open_device( self, nthr )
        class(rec3D_master), target,   intent(inout) :: self
        integer,             optional, intent(in)    :: nthr
        character(len=:), allocatable :: rec_message
        integer :: rec_status
        ! master phase: the master's team while the workers are idle (rec3D_master_nthr), restored to nthr before
        ! returning
        if( present(nthr) )then
            !$ call omp_set_num_threads(max(1, nthr))
        else
            !$ call omp_set_num_threads(rec3D_master_nthr(self%params))
        endif
        self%rec_master_nthreads = 1
        !$ self%rec_master_nthreads = omp_get_max_threads()
#ifdef MACOSX
        ! The two independent OpenMP roots must share the process's thread budget.
        !$ self%rec_master_nthreads = min(self%rec_master_nthreads, omp_get_thread_limit())
#endif
        if( associated(self%gpu_pass) )then
            ! the pass's session, budget and traffic; its device kept for the next iteration's model
            call self%gpu_pass%open(self%params%mlx)
            call self%gpu_pass%lend_rec_device(OSMPL_PAD_FAC*self%params%box_crop, self%device)
            ! the route after the device's setup: logged only when it fell back to the host
            call self%gpu_pass%log_fallback('PCG')
        else
            ! no part shares the device then, the whole runs beside this one do; the PCG device runs no custom kernel
            call open_gpu_route(self%params%mlx, .false., runs_side_by_side(self%params%nparts, self%params%ncunits), self%rec_route, self%rec_budget, self%rec_traffic)
            ! the session holds the GPU and the PCG's cache limit through the sequential half solves
            if( self%rec_route%on_gpu() )then
                call self%rec_session%new(rec_status, rec_message)
                if( rec_status /= 0 ) call self%rec_route%fall_back(rec_message)
            endif
            call make_rec_device(self%rec_session, self%rec_route, self%rec_budget, OSMPL_PAD_FAC*self%params%box_crop, self%rec_traffic, self%device)
            ! a device refused at its start-up trial leaves no hold on the GPU
            if( .not. allocated(self%device) ) call self%rec_session%kill
            if( self%rec_route%refused() ) THROW_HARD(self%rec_route%why())
            write(logfhandle,'(A)') '>>> PCG COMPUTE ROUTE '//self%rec_route%describe()
        endif
        self%rec_half_nthreads = max(1, self%rec_master_nthreads / 2)
        ! the atomicity prior's fits and re-solves are the host's and need the operator there
        self%ops_held   = 0_int64
        self%l_hold_ops = .false.
        if( allocated(self%device) .and. .not. self%params%l_atm_prior )then
            if( associated(self%gpu_pass) )then
                call self%gpu_pass%hold_rec_operators(OSMPL_PAD_FAC*self%params%box_crop, self%params%box_crop, &
                    &merge(NU_DEVICE_LABELS, 0, self%params%l_nonuniform), self%device)
            else
                call allow_rec_hold(self%device, self%rec_budget, OSMPL_PAD_FAC*self%params%box_crop, 0_int64, self%ops_held)
            endif
            self%l_hold_ops = self%device%holds()
            if( self%l_hold_ops )then
                write(logfhandle,'(A)') log_item('PCG GPU', 'each half''s operator stays on the GPU from its finalize to its last solve')
            else
                write(logfhandle,'(A)') log_item('PCG GPU', 'no room to keep the operators on the GPU: each solve loads its own')
            endif
        endif
        if( allocated(self%device) )then
            write(logfhandle,'(A)') log_item('PCG THREADS', 'GPU half-map solves run in sequence on the master')
        else if( self%rec_master_nthreads >= 2 )then
            write(logfhandle,'(A)') log_item('PCG THREADS', 'even and odd solves run concurrently, '//&
                &int2str(self%rec_half_nthreads)//' threads per half of '//int2str(self%rec_master_nthreads)//' master threads')
        endif
    end subroutine open_device

    ! what the states' populations give the assembly: the trailing update fractions and the arrays of its outcome
    module subroutine init_populations( self )
        class(rec3D_master), target, intent(inout) :: self
        integer, allocatable :: rep_rows(:), smp_rows(:), rec_rows(:)
        integer :: iptcl, istate
        allocate(self%align_lps(self%params%nstates), source=0.0)
        self%provenance = rec_raw_provenance(self%params)
        self%chain_provenance = rec_chain_provenance(self%params)
        self%frozen_provenance = rec_frozen_provenance(self%params)
        self%l_has_updates = .false.
        do iptcl = self%params%fromp, self%params%top
            if( self%build%spproj_field%get_updatecnt(iptcl) > 0 )then
                self%l_has_updates = .true.
                exit
            endif
        enddo
        allocate(self%realized_fractions(self%params%nstates), source=1.0)
        allocate(self%update_weights(self%params%nstates), source=1.0)
        allocate(self%chain_weights(self%params%nstates),  source=0.0)
        allocate(self%current_scales(self%params%nstates), source=1.0)
        allocate(self%rnrep(self%params%nstates), self%rnsmp(self%params%nstates), source=0.)
        if( self%params%l_trail_rec )then
            ! N(s) and n(s) of the population rule; f = n/N
            if( self%l_weighted )then
                call self%build%spproj%os_ptcl3D%get_update_rows(rep_rows, smp_rows, rec_rows)
                do istate = 1, self%params%nstates
                    self%rnrep(istate) = real(self%wset%applied_mass(istate, rep_rows))
                    self%rnsmp(istate) = real(self%wset%applied_mass(istate, smp_rows))
                    self%realized_fractions(istate) = 0.
                    if( self%rnrep(istate) > 0. ) self%realized_fractions(istate) = self%rnsmp(istate) / self%rnrep(istate)
                enddo
            else
                call self%build%spproj%os_ptcl3D%get_group_update_counts('state', self%params%nstates, self%nrep, self%nsmp)
                call self%build%spproj%os_ptcl3D%get_state_update_fracs(self%params%nstates, self%realized_fractions)
                self%rnrep = real(self%nrep)
                self%rnsmp = real(self%nsmp)
            endif
            self%update_weights = self%realized_fractions
            if( self%params%l_ufrac_trec_defined )then
                if( self%params%nstates == 1 )then
                    self%update_weights(1) = self%params%ufrac_trec
                else
                    THROW_WARN('ufrac_trec ignored for multi-state PCG; using realized state update fractions')
                endif
            endif
        endif
        allocate(self%res0143s(self%params%nstates), source=0.0)
        allocate(self%res05s(self%params%nstates),   source=0.0)
        allocate(self%cfars(self%params%nstates),    source=0.0)
        allocate(self%state_written(self%params%nstates), source=.false.)
        allocate(self%state_carried(self%params%nstates), source=.false.)
        allocate(self%made(self%params%nstates))
    end subroutine init_populations

    ! One state from its raw parts to its maps, curve, display and records; a state that is dropped, carried or
    ! without both halves ends at the step that finds it
    module subroutine assemble_state( self, state )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state
        logical :: l_skip
        self%state = state
        call self%begin_state(l_skip)
        if( l_skip ) return
        call self%solve_base_pair(l_skip)
        if( l_skip ) return
        call self%measure_state_fsc(l_skip)
        if( l_skip ) return
        call self%write_state_maps
        call self%filter_state_maps
        call self%publish_state
        call self%close_state
    end subroutine assemble_state

    ! The state's display stem, whether it is dropped or carried, and its trailing chain's part in this iteration;
    ! l_skip: the state is done
    module subroutine begin_state( self, l_skip )
        class(rec3D_master), target, intent(inout) :: self
        logical,                     intent(out)   :: l_skip
        character(len=:), allocatable :: errmsg
        logical :: l_even_chain, l_odd_chain
        l_skip = .true.
        ! A refinement iteration writes its display under its numbered stem (_iterNNN_pproc), a reconstruction
        ! on its own under the state map's.
        self%display_stem = refine3D_state_vol_fname(self%state)
        if( self%l_refinement ) self%display_stem = refine3D_iter_vol_fname(self%state,self%params%which_iter)
        ! dropped states: a state without particles, while
        ! another state has some, is dropped for this iteration and its previous maps are
        ! carried forward; a trailing chain it still has is carried by the chain path below
        if( self%startup_fsc .and. self%state_empty(self%state) ) return
        if( self%state_empty(self%state) )then
            l_even_chain = .false.
            if( self%params%l_trail_rec )then
                if( L_BENCH_GLOB ) self%t_extra = tic()
                call self%find_chain_pair(self%state, l_even_chain, l_odd_chain)
                if( L_BENCH_GLOB ) self%bt%rt_chain_check = self%bt%rt_chain_check + toc(self%t_extra)
            endif
            if( .not. l_even_chain )then
                if( .not. previous_state_maps_exist(self%state) )then
                    errmsg = 'state '//int2str(self%state)//' has no particles and no previous maps in this '//&
                        &'directory to carry forward; distributed PCG'
                    THROW_HARD(errmsg)
                endif
                write(logfhandle,'(A)') log_item('PCG', 'state '//int2str(self%state)//&
                    &' has no particles; dropped, previous volume carried forward')
                self%state_carried(self%state) = .true.
                return
            endif
        endif
        ! a rebuilt state gets a new display; a dropped state above keeps the one carried with its maps.
        ! keepvol=yes keeps the earlier iterations' displays.
        if( self%l_refinement )then
            if( L_BENCH_GLOB ) self%t_extra = tic()
            if( self%params%keepvol == 'no' ) call remove_iteration_displays(self%state)
            call remove_display_products(self%display_stem)
            if( L_BENCH_GLOB ) self%bt%rt_display_clear = self%bt%rt_display_clear + toc(self%t_extra)
        endif
        ! l_sample_seed: no chain yet, so the chain is seeded from the current
        ! sample at full mass and this iteration ships the current sample's map;
        ! l_chain_carry: a sample below 0.001 of the state, so the chain carries
        ! unchanged and this iteration is solved from it
        self%l_sample_seed = .false.
        self%l_chain_carry = .false.
        self%chain_gen_prev = 0
        if( self%params%l_trail_rec )then
            ! a chain pair of another identity is discarded and re-seeded
            if( L_BENCH_GLOB ) self%t_extra = tic()
            call self%find_chain_pair(self%state, l_even_chain, l_odd_chain)
            if( L_BENCH_GLOB ) self%bt%rt_chain_check = self%bt%rt_chain_check + toc(self%t_extra)
            if( l_even_chain .neqv. l_odd_chain ) THROW_HARD('PCG trailing chain pair is incomplete')
            self%l_sample_seed = .not. l_even_chain
            self%n_active_state  = self%rnrep(self%state)
            self%n_sampled_state = self%rnsmp(self%state)
            ! add-on mode never seeds from its cohort sample: the stage boundary seeds the cohort chain
            if( self%l_frozen_rec .and. self%l_sample_seed ) &
                &THROW_HARD('solve3D_addon trailing assembly requires a seeded cohort chain')
            if( (self%n_sampled_state > 0 .or. self%l_frozen_rec) .and. self%realized_fractions(self%state) < 0.001 )then
                if( .not. self%l_sample_seed )then
                    self%l_chain_carry = .true.
                    write(logfhandle,'(A)') log_item('PCG', 'state '//int2str(self%state)//&
                        &' has no sample; trailing chain carried unchanged')
                else if( previous_state_maps_exist(self%state) )then
                    ! nothing to restore: the previous maps stay as they are on disk
                    write(logfhandle,'(A)') log_item('PCG', 'state '//int2str(self%state)//&
                        &' has no sample and no trailing chain; previous volume carried forward')
                    self%state_carried(self%state) = .true.
                    return
                else
                    ! a map of the sample alone would be degenerate
                    errmsg = 'state '//int2str(self%state)//': realized update fraction below 0.001, no trailing '// &
                        &'chain and no previous volume in this directory; nothing to restore (raise update_frac)'
                    THROW_HARD(errmsg)
                endif
            else if( .not. self%l_sample_seed )then
                if( L_BENCH_GLOB ) self%t_extra = tic()
                call self%set_chain_blend_weights(self%state)
                if( L_BENCH_GLOB ) self%bt%rt_chain_check = self%bt%rt_chain_check + toc(self%t_extra)
            endif
            if( self%l_sample_seed .and. self%n_sampled_state > 0 )then
                write(logfhandle,'(A)') log_item('PCG', 'state '//int2str(self%state)//&
                    &', trailing chain seeded at full mass, represented population '//fmt_dec(self%rnrep(self%state), 2)//&
                    &'; this iteration uses the current sample only')
            endif
        endif
        l_skip = .false.
    end subroutine begin_state

    ! The state's support and its prior-free base pair, with the chain pair's manifest and the cohort's checks;
    ! l_skip: the state has no pair to go on with
    module subroutine solve_base_pair( self, l_skip )
        class(rec3D_master), target, intent(inout) :: self
        logical,                     intent(out)   :: l_skip
        l_skip = .true.
        self%chain_written = .false.
        self%chain_mass    = 0.0_dp
        self%chain_contrib = 0
        self%l_atm_resolved = .false.
        if( self%startup_fsc .or. self%l_final_halfmaps )then
            ! a final's window is chosen once the full-box pair exists (solve_final_pairs); its reduction is window-free
            self%l_state_support = .false.
            self%state_support_kind = 'sphere'
        else
            if( L_BENCH_GLOB ) self%t_bench = tic()
            call self%lend_passes_device()
            call build_rec_state_support(self%params, self%state, self%state_support_msk, self%l_state_support, &
                &self%state_support_kind, self%nu_device)
            if( associated(self%gpu_pass) ) call self%gpu_pass%return_nu_filter(self%nu_device)
            if( L_BENCH_GLOB ) self%bt%rt_support = self%bt%rt_support + toc(self%t_bench)
        endif
        self%l_base_support_constrained = self%l_state_support
        self%base_support_kind = self%state_support_kind
        self%l_final_snapshot = .false.
        self%sphere_replay = self%iteration_fsc .and. self%l_base_support_constrained
        self%time_fsc_correct  = 0._dp
        self%time_fsc_excluded = 0._dp
        call self%sphere_avg%kill
        call self%drop_kept_pair()
        call self%reduce_solve_state_pair(self%state, self%prior_free_even, self%prior_free_odd, self%n_even, self%n_odd, 'base', &
            &atm_even=self%atm_even, atm_odd=self%atm_odd)
        self%made(self%state)%npop = [self%n_even, self%n_odd]
        ! the chain pair written by the base reductions is published by its manifest, last
        if( all(self%chain_written) ) call self%write_chain_manifest(self%state)
        if( self%params%l_trail_rec .and. .not. self%l_chain_carry )then
            if( self%l_weighted )then
                if( abs(real(self%even_job%mass+self%odd_job%mass) - self%n_sampled_state) > 1.0e-3*max(1.,self%n_sampled_state) ) &
                    &THROW_HARD('PCG raw applied mass does not match the latest sampled cohort')
            else
                if( real(self%even_job%nptcls+self%odd_job%nptcls) /= self%n_sampled_state ) &
                    &THROW_HARD('PCG raw particles do not match the latest sampled cohort')
                if( self%n_active_state > 0. )then
                    if( abs(self%n_sampled_state/self%n_active_state-self%realized_fractions(self%state)) > 1.0e-6 )then
                        THROW_HARD('PCG realized fraction disagrees with the sampling bookkeeping')
                    endif
                endif
            endif
        endif
        if( self%n_even == 0 .and. self%n_odd == 0 )then
            write(logfhandle,'(A)') log_item('PCG', 'state '//int2str(self%state)//&
                &' has no selected particles; skipped')
            return
        endif
        if( self%n_even < 1 .or. self%n_odd < 1 )then
            ! a state left with members in one halfset only (the halves of class averages are
            ! assigned independently): its previous maps are carried forward, as for an empty
            ! state
            if( self%params%l_trail_rec .or. .not. previous_state_maps_exist(self%state) )&
                &THROW_HARD('distributed PCG requires both halfsets')
            write(logfhandle,'(A)') log_item('PCG', 'state '//int2str(self%state)//&
                &' has particles in one halfset only; previous volume carried forward')
            self%state_carried(self%state) = .true.
            return
        endif
        l_skip = .false.
    end subroutine solve_base_pair

    ! The assembly's end: its outcome handed over or committed, what it held released, its device given back and
    ! its phases handed to bench
    module subroutine finish( self, bench, nu_align_lps, outcome )
        class(rec3D_master),     target,   intent(inout) :: self
        type(rec_assemble_bench),          intent(inout) :: bench
        real,                    optional, intent(out)   :: nu_align_lps(:)
        type(rec_state_outcome), optional, intent(out)   :: outcome(:)
        if( present(nu_align_lps) ) nu_align_lps = self%align_lps
        self%made(:)%res0143   = self%res0143s
        self%made(:)%res05     = self%res05s
        self%made(:)%cfar      = self%cfars
        self%made(:)%align_lp  = self%align_lps
        self%made(:)%l_written = self%state_written
        self%made(:)%l_carried = self%state_carried
        if( present(outcome) )then
            outcome = self%made
        else
            call commit_rec_states(self%params, self%build, self%made, self%l_final_halfmaps, .true., self%bt%rt_proj_write)
        endif
        if( L_BENCH_GLOB ) self%t_bench = tic()
        call self%release_products
        !$ call omp_set_num_threads(self%params%nthr)
        if( L_BENCH_GLOB ) self%bt%rt_cleanup = toc(self%t_bench)
        call self%close_device
        if( mem_monitor_is_enabled() ) write(logfhandle,'(A,I0,A,I0,A,I0,A,I0)') &
            &'>>> PCG ALLOCATOR PEAK iter=', self%params%which_iter, ' box=', self%params%box_crop, &
            &' allocator_peak_bytes=', self%bt%traffic%peak_bytes(), ' cache_bytes=', self%bt%traffic%cache_bytes()
        bench = self%bt
        self%l_live = .false.
    end subroutine finish

    ! what the assembly held for its states: the weight set, the frozen terms, the operators, the writer, its arrays
    module subroutine release_products( self )
        class(rec3D_master), target, intent(inout) :: self
        ! the trailing chain pair outlives a reconstruction without trailing (the final one): a continuation
        ! reuses it, and its manifest discards it when it no longer matches
        call self%raw_fname%kill
        call self%state_support_msk%kill_bimg
        call self%wset%kill
        call self%frozen_ctx%kill
        call self%carry_ctx%kill
        ! operators a skipped state kept for its regularized pair
        call self%even_job%recop%kill
        call self%odd_job%recop%kill
        call self%drop_kept_pair()
        ! the displays' volumes are whole before this step returns, or before the caller's writer is joined
        if( self%l_own_writer )then
            call self%writer%kill
            deallocate(self%writer)
        endif
        nullify(self%writer)
        deallocate(self%res0143s, self%res05s, self%cfars, self%state_written, self%state_carried, self%state_empty, &
            &self%realized_fractions, self%update_weights, self%align_lps, self%made)
        deallocate(self%chain_weights, self%current_scales)
        if( allocated(self%nrep) ) deallocate(self%nrep, self%nsmp)
    end subroutine release_products

    ! the PCG's device goes back to the pass, or with this assembly's session and budget; the traffic is read first
    module subroutine close_device( self )
        class(rec3D_master), target, intent(inout) :: self
        if( associated(self%gpu_pass) )then
            call self%gpu_pass%release_rec_operators(self%device)
            call self%gpu_pass%return_rec_device(self%device)
            ! the pass's devices live on: the step's peak is read here, before the model's projector resets it
            self%bt%traffic = self%gpu_pass%tally()
        else
            if( allocated(self%device) )then
                call release_rec_hold(self%device, self%rec_budget, self%ops_held)
                call self%device%kill()
            endif
            call self%rec_session%kill
            call self%rec_budget%kill
            self%bt%traffic = self%rec_traffic
        endif
    end subroutine close_device

    ! What a started assembly still holds is released and the caller's objects are let go; nothing on an object
    ! never started or already finished
    module subroutine kill( self )
        class(rec3D_master), target, intent(inout) :: self
        if( self%l_live )then
            call self%release_products
            !$ call omp_set_num_threads(self%params%nthr)
            call self%close_device
            self%l_live = .false.
        endif
        if( allocated(self%even_job%recop)  ) deallocate(self%even_job%recop)
        if( allocated(self%odd_job%recop)   ) deallocate(self%odd_job%recop)
        if( allocated(self%even_job%result) ) deallocate(self%even_job%result)
        if( allocated(self%odd_job%result)  ) deallocate(self%odd_job%result)
        if( allocated(self%rnrep) ) deallocate(self%rnrep, self%rnsmp)
        nullify(self%params, self%build, self%cline, self%trail_store, self%gpu_pass, self%exch)
    end subroutine kill

    ! The states without particles in this iteration (no part published a contributor to either half) while another
    ! state has some; the parts' slots are checked as they are opened. None in a single-state run or a state= run.
    module subroutine find_empty_states( self )
        class(rec3D_master), target, intent(inout) :: self
        logical      :: l_any(self%params%nstates), l_ok
        integer      :: istate_here, part_here, eo_here
        type(string) :: fname
        allocate(self%state_empty(self%params%nstates), source=.false.)
        if( self%params%nstates <= 1 .or. self%params%l_state_defined ) return
        ! every inherited state of an add-on run carries its frozen term: never dropped
        if( self%l_frozen_rec ) return
        l_any = .false.
        do istate_here = 1, self%params%nstates
            do eo_here = 0, 1
                do part_here = 1, self%params%nparts
                    if( l_any(istate_here) ) exit
                    fname = refine3D_rec_raw_accum_fname(istate_here, part_here, self%params%numlen, &
                        &merge('odd ', 'even', eo_here == 1))
                    l_any(istate_here) = rec_part_contributes(self%exch, self%params%box_crop, istate_here, eo_here, &
                        &part_here, self%params%nparts, fname, l_ok)
                    if( .not. l_ok ) THROW_HARD('inconsistent raw PCG identity or row counts in '//fname%to_char())
                enddo
            enddo
        enddo
        call fname%kill
        if( .not. any(l_any) ) return
        self%state_empty = .not. l_any
    end subroutine find_empty_states

    ! the filter's device for a density envelope's growth and edge, when the filter runs and the pass lends one
    module subroutine lend_passes_device( self )
        class(rec3D_master), target, intent(inout) :: self
        if( .not. associated(self%gpu_pass) ) return
        if( self%params%l_nonuniform ) call self%gpu_pass%lend_nu_filter(self%params%box_crop, NU_DEVICE_LABELS, self%nu_device)
    end subroutine lend_passes_device

    ! the base pair's maps on the GPU are released; harmless when none is kept
    module subroutine drop_kept_pair( self )
        class(rec3D_master), target, intent(inout) :: self
        if( allocated(self%kept_even) )then
            call self%kept_even%kill
            deallocate(self%kept_even)
        endif
        if( allocated(self%kept_odd) )then
            call self%kept_odd%kill
            deallocate(self%kept_odd)
        endif
    end subroutine drop_kept_pair

    ! what the master's devices sent, fetched and took so far: the pass's record, or this assembly's own
    module function devices_record( self ) result( now )
        class(rec3D_master), target, intent(inout) :: self
        type(gpu_traffic) :: now
        if( associated(self%gpu_pass) )then
            now = self%gpu_pass%tally()
        else
            now = self%rec_traffic
        endif
    end function devices_record

    ! what crossed since the last boundary goes on the record of this state's step
    module subroutine mark_transfers( self, state_here, step )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here, step
        type(gpu_traffic) :: now
        if( .not. L_BENCH_GLOB ) return
        now = self%devices_record()
        call self%bt%xfer(step,state_here)%absorb(now%since(self%xfer_last))
        self%xfer_last = now
    end subroutine mark_transfers

    ! the shipped volume and half maps a carried-forward state keeps on disk
    logical function previous_state_maps_exist( state_here ) result( l_exists )
        integer, intent(in) :: state_here
        l_exists = file_exists(refine3D_state_vol_fname(state_here)) .and. &
            &file_exists(refine3D_state_halfvol_fname(state_here, 'even')) .and. &
            &file_exists(refine3D_state_halfvol_fname(state_here, 'odd')) .and. &
            &file_exists(refine3D_fsc_fname(state_here))
    end function previous_state_maps_exist

    ! every numbered iteration display of a state (_iterNNN_pproc*), before the current iteration writes its own
    subroutine remove_iteration_displays( state )
        integer, intent(in) :: state
        type(string) :: fbody
        fbody = refine3D_state_vol_fbody(state)
        call del_files_matching(fbody%to_char()//'_iter*'//PPROC_SUFFIX//'*'//MRC_EXT)
    end subroutine remove_iteration_displays

    ! Chain identity: native geometry and objective; neither
    ! the iteration nor the crop, so the chain survives stage transitions.
    ! The represented population M(s) of the population rule is in the pair's
    ! manifest; an older chain is discarded and re-seeded
    function rec_chain_provenance( params ) result(provenance)
        type(parameters), intent(in) :: params
        character(len=256) :: provenance
        provenance = 'rectrail-v3|pgrp='//trim(params%pgrp)//'|objfun='//trim(params%objfun)// &
            &'|box='//trim(int2str(params%box))// &
            &'|smpd='//trim(real2str(params%smpd))// &
            &'|msk='//trim(real2str(params%msk))//'|ctf='//trim(params%ctf)
    end function rec_chain_provenance

    ! Frozen-set identity: native geometry and objective, neither the crop (one set per box) nor the
    ! mask, which an add-on may override from its frozen run
    function rec_frozen_provenance( params ) result(provenance)
        type(parameters), intent(in) :: params
        character(len=256) :: provenance
        provenance = 'frozen|pgrp='//trim(params%pgrp)//'|objfun='//trim(params%objfun)// &
            &'|box='//trim(int2str(params%box))//'|smpd='//trim(real2str(params%smpd))//'|ctf='//trim(params%ctf)
    end function rec_frozen_provenance

end submodule simple_rec3D_master_assembly
