!@descr: refine3D execution strategies: shared memory and distributed master
module simple_refine3D_strategy
use, intrinsic :: iso_fortran_env, only: int32, int64, real64
use simple_core_module_api
use simple_refine3D_fnames
use simple_matcher_refvol_utils
use simple_builder,             only: builder
use simple_parameters,          only: parameters
use simple_cmdline,             only: cmdline
use simple_sp_project,          only: sp_project
use simple_eo_partition,        only: ensure_field_halves
use simple_qsys_env,            only: qsys_env
use simple_qsys_lanes,          only: qsys_lanes
use simple_resource_plan,       only: resource_plan
use simple_convergence,         only: convergence
use simple_decay_funs,          only: inv_cos_decay, cos_decay
use simple_cluster_seed,        only: gen_labelling
use simple_strategy_sigma2,     only: prepare_canonical_sigma_update, prepare_canonical_sigma_anchor, &
    &report_sigma2_anchor, read_sigma2_bench_counts, commit_sigma2_exec
use simple_rec3D_exec,          only: rec3D_master_nthr, begin_rec_parts, rec_state_outcome, commit_rec_states, &
    &write_rec_state_record, read_rec_state_record, filter_rec_nonuniform_maps
use simple_part_exchange,       only: part_exchange
use simple_rec3D_master,        only: rec3D_master_exec, rec_assemble_bench, write_rec_assemble_bench
use simple_rec_trail_store,     only: rec_trail_store
use simple_halfmap_diagnostics, only: rename_support_provenance, spherical_fsc_valid, iteration_fsc_convention, &
    &fsc_conventions_match
use simple_syslib,              only: get_peak_rss_bytes
use simple_strategy3D_cont,     only: check_cont_seeds
use simple_refine3D_startup,    only: refine3D_startup
use simple_string_utils,        only: log_item
use simple_gpu_open,            only: parts_mlx_key
use simple_map_reduce,          only: runs_side_by_side
use simple_gpu_device,          only: gpu_session
use simple_gpu_traffic,         only: gpu_traffic
use simple_projector_device,    only: projector_device
use simple_master_gpu_pass,     only: master_gpu_pass
use simple_volume_writer,       only: volume_writer
implicit none

public :: refine3D_strategy, refine3D_inmem_strategy, refine3D_distr_strategy
public :: create_refine3D_strategy
public :: ensure_spherical_startup, strip_refine3D_search_only_args
public :: stage_refine3D_local_references, stage_refine3D_local_chain, stage_refine3D_local_sigma2
public :: select_refine3D_state_rows
public :: run_all_refine3D_staging_tests
public :: adopt_refine3D_reference, stage_reference_derivatives
public :: run_refine3D_state_assembly, run_refine3D_lane_close

private
#include "simple_local_flags.inc"

integer, parameter :: PROB_MULTISTATE_MIN_POP = 5
real,    parameter :: SHC_FULL_SCAN_FRAC      = 99.999 ! a search that evaluated every active reference, in %
integer, parameter :: POSE_RECORD_NCOLS       = 16     ! the numbers of a sampled particle's row in an iteration's pose record

! Minimal strategy interface - only divergent operations
type, abstract :: refine3D_strategy
    type(refine3D_startup), private              :: startup
    type(rec_trail_store),  allocatable, private :: trail_store ! the run's trailing chain, written by finalize_run
    type(part_exchange),    private              :: rec_parts   ! the iteration's pass of the parts' raw contributions
  contains
    procedure(init_interface),          deferred :: initialize
    procedure(exec_iter_interface),     deferred :: execute_iteration
    procedure(finalize_iter_interface), deferred :: finalize_iteration
    procedure(finalize_run_interface),  deferred :: finalize_run
    procedure(cleanup_interface),       deferred :: cleanup
    procedure(prep_tail_interface),     deferred :: prep_anneal_tail
end type refine3D_strategy

type :: refine3D_bench_state
    integer(timer_int_kind)    :: t_init        = 0
    integer(timer_int_kind)    :: t_model       = 0
    integer(timer_int_kind)    :: t_sigma       = 0
    integer(timer_int_kind)    :: t_sigma_prep  = 0
    integer(timer_int_kind)    :: t_prob        = 0
    integer(timer_int_kind)    :: t_sched       = 0
    integer(timer_int_kind)    :: t_assemble    = 0
    integer(timer_int_kind)    :: t_tot         = 0
    real(dp)                   :: rt_init       = 0.
    real(dp)                   :: rt_model      = 0.
    real(dp)                   :: rt_sigma      = 0.
    real(dp)                   :: rt_sigma_prep = 0.
    real(dp)                   :: rt_prob       = 0.
    real(dp)                   :: rt_sched      = 0.
    real(dp)                   :: rt_assemble   = 0.
    real(dp)                   :: rt_tot        = 0.
    ! the distributed master's rows beside those: a scratch timer, the scheduler's and the assembly's steps, the
    ! particle field's write and the join of the map writer, which ends the iteration
    integer(timer_int_kind)    :: t_step        = 0
    real(dp)                   :: rt_wait       = 0.
    real(dp)                   :: rt_merge      = 0.
    real(dp)                   :: rt_states     = 0.
    real(dp)                   :: rt_heatmaps   = 0.
    real(dp)                   :: rt_volumes    = 0.
    real(dp)                   :: rt_exch_end   = 0.
    real(dp)                   :: rt_register   = 0.
    real(dp)                   :: rt_fsc_plot   = 0.
    real(dp)                   :: rt_resfields  = 0.
    real(dp)                   :: rt_conv       = 0.
    real(dp)                   :: rt_lp_refresh = 0.
    real(dp)                   :: rt_field      = 0.
    real(dp)                   :: rt_join       = 0.
    type(reproj_model_timings) :: model ! the reprojection model's steps
    ! the canonical sigma2 store this iteration updated, and the rows its update replaced
    integer                    :: sigma2_nptcls        = 0
    integer                    :: sigma2_nshells       = 0
    integer(int64)             :: sigma2_nbytes        = 0_int64
    integer                    :: sigma2_nrows_updated = 0
    ! mean % of the search space scanned, as the convergence check reports it; negative without a check
    real                       :: frac_srch            = -1.
    ! what the reprojection model's device sent, fetched and took
    type(gpu_traffic)          :: model_traffic
    ! refine=shc, by assigned state, over the particles this iteration searched: their number, the median and the
    ! 90th percentile of the % of the active references a search evaluated, the searches that evaluated them all,
    ! and the evaluated fractions summed (whole scans)
    integer,  allocatable      :: shc_nptcls(:), shc_nfull(:)
    real,     allocatable      :: shc_median(:), shc_p90(:)
    real(dp), allocatable      :: shc_scans(:)
end type refine3D_bench_state

! a distributed run's start (distr_initialize), written with its first iteration's record, and its end (finalize_run
! and the lanes' rest at cleanup), written with its last
type :: refine3D_run_bench
    real(dp) :: rt_params = 0.      ! parameters and the whole project read
    real(dp) :: rt_plan   = 0.      ! the planned layout and the node's survey
    real(dp) :: rt_cut    = 0.      ! the partition of the particles and the lanes
    real(dp) :: rt_halves = 0.      ! the even/odd halves check
    real(dp) :: rt_refs   = 0.      ! the start or continuation of the references and sigma2
    real(dp) :: rt_sphere = 0.      ! the spherical start-up
    real(dp) :: rt_start  = 0.      ! all of distr_initialize
    real(dp) :: rt_trail  = 0.      ! the trailing chains' store
    real(dp) :: rt_close  = 0.      ! the assembly lanes' close
    real(dp) :: rt_write  = 0.      ! the whole project's write
    real(dp) :: rt_rest   = 0.      ! the queue's cleanup and the lanes' rest
    logical  :: l_rebuilt = .false. ! the spherical start-up reconstructed
    logical  :: l_first   = .false. ! the run's start is still to be written
    logical  :: l_last    = .false. ! the last iteration's record waits for the run's end
end type refine3D_run_bench

! ======================================================================
! SHARED-MEMORY IMPLEMENTATION
! ======================================================================

type, extends(refine3D_strategy) :: refine3D_inmem_strategy
    type(refine3D_bench_state), private     :: bench
    type(convergence)                       :: conv
    type(parameters),           allocatable :: params_followup ! the parameters of the continuous followup pass (pose_cont=yes)
    real,                       private     :: requested_trs     = 0.
    logical,                    private     :: requested_doshift = .false.
    logical                                 :: l_sigma
  contains
    procedure :: initialize         => inmem_initialize
    procedure :: execute_iteration  => inmem_execute_iteration
    procedure :: finalize_iteration => inmem_finalize_iteration
    procedure :: finalize_run       => inmem_finalize_run
    procedure :: cleanup            => inmem_cleanup
    procedure :: prep_anneal_tail   => inmem_prep_anneal_tail
end type refine3D_inmem_strategy

! ======================================================================
! DISTRIBUTED MASTER IMPLEMENTATION
! ======================================================================

type, extends(refine3D_strategy) :: refine3D_distr_strategy
    type(refine3D_bench_state), private     :: bench
    type(refine3D_run_bench),   private     :: run_bench
    type(qsys_env)                          :: qenv
    type(chash)                             :: job_descr
    integer                                 :: nthr_master
    type(resource_plan),        allocatable :: plan            ! a planned layout's plan (nparts=0)
    type(qsys_lanes),           pointer     :: lanes => null() ! its lane table, which the controller submits to
    logical                                 :: l_multistates
    logical                                 :: l_combine_eo
    ! Prototypes / persistent command lines
    type(cmdline)                           :: cline_rec3D
    type(cmdline)                           :: cline_commit_sigma2
    type(convergence)                       :: conv
    ! the master's general toolbox, made on its builder at the first iteration's reprojection model
    logical                                 :: l_master_tbox = .false.
    ! the master's GPU devices, from the assembly to the next iteration's model; made at the first model
    type(master_gpu_pass),      allocatable :: gpu_pass
    ! the assembly's maps, written beside the iteration's work and whole when the iteration ends
    type(volume_writer),        allocatable :: map_writer
    ! the lanes assembled an iteration of this run: they hold the trailing chains of their states
    logical                                 :: l_lanes_assembled = .false.
    ! the lanes whose assemblies the card holds at once, from the model step's look at the node
    integer                                 :: nassemble_at_once = huge(1)
  contains
    procedure :: initialize         => distr_initialize
    procedure :: execute_iteration  => distr_execute_iteration
    procedure :: finalize_iteration => distr_finalize_iteration
    procedure :: finalize_run       => distr_finalize_run
    procedure :: cleanup            => distr_cleanup
    procedure :: prep_anneal_tail   => distr_prep_anneal_tail
end type refine3D_distr_strategy

! What a resident lane keeps between the JOBs of one refine3D run, which no object of a JOB outlives: the trailing
! chains of the states it assembles, the states it was dealt and the iteration of its first assembly
type :: lane_assembly_hold
    type(rec_trail_store), allocatable :: trail_store
    logical,               allocatable :: l_dealt(:)
    integer                            :: first_iter = 0
end type lane_assembly_hold

type(lane_assembly_hold) :: lane_hold

abstract interface
    subroutine init_interface(self, params, build, cline)
        import :: refine3D_strategy, parameters, builder, cmdline
        class(refine3D_strategy), intent(inout) :: self
        type(parameters),         intent(inout) :: params
        type(builder),            intent(inout) :: build
        type(cmdline),            intent(inout) :: cline
    end subroutine init_interface

    subroutine exec_iter_interface(self, params, build, cline, converged)
        import :: refine3D_strategy, parameters, builder, cmdline
        class(refine3D_strategy), intent(inout) :: self
        type(parameters),         intent(inout) :: params
        type(builder),            intent(inout) :: build
        type(cmdline),            intent(inout) :: cline
        logical,                  intent(out)   :: converged
    end subroutine exec_iter_interface

    subroutine finalize_iter_interface(self, params, build)
        import :: refine3D_strategy, parameters, builder
        class(refine3D_strategy), intent(inout) :: self
        type(parameters),         intent(in)    :: params
        type(builder),            intent(inout) :: build
    end subroutine finalize_iter_interface

    subroutine finalize_run_interface(self, params, build, cline)
        import :: refine3D_strategy, parameters, builder, cmdline
        class(refine3D_strategy), intent(inout) :: self
        type(parameters),         intent(in)    :: params
        type(builder),            intent(inout) :: build
        type(cmdline),            intent(inout) :: cline
    end subroutine finalize_run_interface

    ! before the draws of iteration which_iter: the budget's start of the probability tables' annealing tail
    ! (convergence%start_budget_tail), then the tail's first iteration into it (0: none yet)
    subroutine prep_tail_interface(self, params, it)
        import :: refine3D_strategy, parameters
        class(refine3D_strategy), intent(inout) :: self
        type(parameters),         intent(in)    :: params
        integer,                  intent(out)   :: it
    end subroutine prep_tail_interface

    subroutine cleanup_interface(self, params)
        import :: refine3D_strategy, parameters
        class(refine3D_strategy), intent(inout) :: self
        type(parameters),         intent(in)    :: params
    end subroutine cleanup_interface
end interface

interface
    ! white-box tests (submodule simple_refine3D_strategy_tester, built only with BUILD_TESTS=ON)
    module subroutine run_all_refine3D_staging_tests()
    end subroutine run_all_refine3D_staging_tests
end interface

contains

    ! Adopt an assembled reference triplet; no project or map files are written.
    subroutine adopt_refine3D_reference( params, cline, state, volume )
        class(parameters), intent(inout) :: params
        class(cmdline),    intent(inout) :: cline
        integer,           intent(in)    :: state
        class(string),     intent(in)    :: volume
        type(string) :: even, odd
        even = add2fbody(volume, MRC_EXT, '_even')
        odd  = add2fbody(volume, MRC_EXT, '_odd')
        if( .not. file_exists(volume) .or. .not. file_exists(even) .or. .not. file_exists(odd) )then
            THROW_HARD('assembled reference triplet is incomplete')
        endif
        ! The master prepares the next model from parameters without reparsing cline.
        params%vols(state)      = volume
        params%vols_even(state) = even
        params%vols_odd(state)  = odd
        call cline%delete('vol_even')
        call cline%delete('vol_odd')
        call cline%set('vol'//int2str(state), volume)
    end subroutine adopt_refine3D_reference

    ! Select rows by hard labels or, with use_flex, the members the frozen state weight set gives the state
    ! (the rows alignment refines and both reconstruction backends insert); no project-file writes.
    subroutine select_refine3D_state_rows( project, state, use_flex, selected, weights )
        use, intrinsic :: iso_fortran_env, only: real32
        use simple_state_weight_set,       only: state_weight_set
        use simple_sp_project,             only: sp_project
        use simple_error,                  only: simple_exception
        class(sp_project),       intent(in)    :: project
        integer,                 intent(in)    :: state
        logical,                 intent(in)    :: use_flex
        logical, allocatable,    intent(out)   :: selected(:)
        class(state_weight_set), intent(inout) :: weights
        real(real32), allocatable :: column(:)
        integer :: i
        allocate(selected(project%os_ptcl3D%get_noris()))
        if( use_flex )then
            call weights%new(project, project%os_ptcl3D)
            if( state > weights%get_nstates() ) THROW_HARD('Requested state is outside the frozen weight set')
            call weights%get_applied_weights(state, column)
            selected = column > 0._real32
        else
            do i = 1, size(selected)
                selected(i) = project%os_ptcl3D%get_state(i) == state
            enddo
        endif
        if( .not. any(selected) ) THROW_HARD('No particle is selected for the requested state')
    end subroutine select_refine3D_state_rows

    ! Stage only a committed store validated against the selected work-project rows.
    ! The controller publishes the updated projinfo.
    subroutine stage_refine3D_local_sigma2( params, project, source_sigma_state )
        use simple_syslib,              only: simple_abspath, file_exists, del_file
        use simple_fileio,              only: basename, simple_copy_file
        use simple_oris,                only: oris
        use simple_sigma2_files,        only: canonical_sigma2_consumable
        use simple_refine3D_provenance, only: reuse_provenance_matches, provenance_file, provenance_pending_file
        class(parameters), intent(in)    :: params
        class(string),     intent(in)    :: source_sigma_state
        class(sp_project), intent(inout) :: project
        class(oris), pointer :: os
        type(string)          :: state_path, staged_path, source_record, staged_record
        logical               :: valid
        character(len=STDLEN) :: message

        ! Remove inherited registration so a rejected store cannot bypass the bootstrap gate.
        call project%projinfo%delete_entry(1, 'sigma2_state')
        if( .not. source_sigma_state%is_allocated() )then
            write(logfhandle,'(A)') '>>> REFINE3D_AUTO HAS NO COMPATIBLE SOURCE SIGMA2; PARTICLE-POWER BOOTSTRAP WILL RUN'
            return
        endif
        ! Keep the array-constructor element nonpolymorphic for compiler lowering.
        state_path = source_sigma_state
        call project%set_sigma2_state_path(source_sigma_state)
        call project%ptr2oritype('ptcl3D', os)
        valid = canonical_sigma2_consumable(project, os, params%box, params%smpd, message)
        if( valid ) valid = reuse_provenance_matches(params, project, os, 'sigma', &
            &source_sigma_state, [state_path], message)
        if( valid )then
            staged_path = basename(state_path)
            if( simple_abspath(state_path) /= simple_abspath(staged_path, check_exists=.false.) ) &
                &call simple_copy_file(state_path, staged_path)
            source_record = provenance_file(state_path)
            staged_record = provenance_file(staged_path)
            if( simple_abspath(source_record) /= simple_abspath(staged_record, check_exists=.false.) ) &
                &call simple_copy_file(source_record, staged_record)
            staged_record = provenance_pending_file(staged_path)
            if( file_exists(staged_record) ) call del_file(staged_record)
            call project%set_sigma2_state_path(staged_path)
            valid = canonical_sigma2_consumable(project, os, params%box, params%smpd, message)
            if( valid ) valid = reuse_provenance_matches(params, project, os, 'sigma', &
                &staged_path, [staged_path], message)
        endif
        if( valid )then
            write(logfhandle,'(A)') '>>> REFINE3D_AUTO REUSING A STAGED COMMITTED SIGMA2 STATE'
        else
            call project%projinfo%delete_entry(1, 'sigma2_state')
            write(logfhandle,'(A)') '>>> REFINE3D_AUTO SIGMA2 REUSE REJECTED: '//trim(message)
            write(logfhandle,'(A)') '>>> REFINE3D_AUTO PARTICLE-POWER BOOTSTRAP WILL RUN'
        endif
        nullify(os)
        call state_path%kill
        call staged_path%kill
    end subroutine stage_refine3D_local_sigma2

    ! Stages reference files and updates the caller's out/particle fields; no project-file I/O.
    subroutine stage_refine3D_local_references( params, project, reference, source_fsc_fname, &
        &support_verified, staged_vol, reused_derivatives )
        use simple_refine3D_fnames,     only: refine3D_startvol_fname, SPHERE_AVG_SUFFIX
        use simple_imghead,             only: find_ldim_nptcls, find_img_smpd
        use simple_halfmap_diagnostics, only: copy_support_provenance, remove_support_provenance
        use simple_refine3D_provenance, only: provenance_file, provenance_pending_file, local_import_marker, refine3D_provenance
        class(parameters),          intent(in)    :: params
        class(sp_project),          intent(inout) :: project
        class(refine3D_provenance), intent(in)    :: reference
        class(string),              intent(in)    :: source_fsc_fname
        logical,                    intent(in)    :: support_verified
        type(string),               intent(out)   :: staged_vol
        logical,                    intent(out)   :: reused_derivatives
        character(len=6), parameter :: PRIOR_FREE_SUFFIXES(2) = ['_unfil', '_base ']
        type(string)          :: source_vol, source_even, source_odd, staged_even, staged_odd
        type(string)          :: staged_fsc, stale, bases(3), source_sphere, staged_sphere
        real                  :: source_smpd, align_lp
        character(len=STDLEN) :: message
        character(len=8)      :: recorded, requested
        integer               :: n, dims(3), i
        logical               :: l_fsc
        source_vol = reference%get_anchor()
        source_even = add2fbody(source_vol, MRC_EXT, '_even')
        source_odd  = add2fbody(source_vol, MRC_EXT, '_odd')
        staged_vol  = refine3D_startvol_fname(1)
        if( simple_abspath(source_vol) == simple_abspath(staged_vol, check_exists=.false.) ) &
            &staged_vol = add2fbody(staged_vol, MRC_EXT, '_local')
        staged_even = add2fbody(staged_vol, MRC_EXT, '_even')
        staged_odd  = add2fbody(staged_vol, MRC_EXT, '_odd')
        if( .not. file_exists(source_even) .or. .not. file_exists(source_odd) ) &
            &THROW_HARD('REFINE3D_AUTO cannot stage an incomplete half-map pair')
        if( simple_abspath(source_vol) /= simple_abspath(staged_vol, check_exists=.false.) )then
            call simple_copy_file(source_vol, staged_vol)
            call simple_copy_file(source_even, staged_even)
            call simple_copy_file(source_odd, staged_odd)
            if( support_verified )then
                call copy_support_provenance(source_vol, staged_vol)
            else
                call remove_support_provenance(staged_vol)
            endif
            ! the prior-free pair travels with the halves: the PCG solve support is built from it
            do i = 1,size(PRIOR_FREE_SUFFIXES)
                call stage_pair_variant(trim(PRIOR_FREE_SUFFIXES(i)))
            enddo
            ! and the average on the sphere beside a reference on another window, the support's first source
            source_sphere = add2fbody(source_vol, MRC_EXT, SPHERE_AVG_SUFFIX)
            staged_sphere = add2fbody(staged_vol, MRC_EXT, SPHERE_AVG_SUFFIX)
            if( file_exists(source_sphere) )then
                call simple_copy_file(source_sphere, staged_sphere)
            else if( file_exists(staged_sphere) )then
                call del_file(staged_sphere)
            endif
        endif
        ! Clear run-owned derivatives before choosing verified reuse or the base-half fallback.
        bases = [staged_vol, staged_even, staged_odd]
        do i = 1,3
            stale = add2fbody(bases(i), MRC_EXT, NUFILT_SUFFIX)
            if( file_exists(stale) ) call del_file(stale)
        enddo
        stale = add2fbody(staged_vol, MRC_EXT, NULOCRES_SUFFIX)
        if( file_exists(stale) ) call del_file(stale)
        stale = provenance_file(staged_vol)
        if( file_exists(stale) ) call del_file(stale)
        stale = provenance_pending_file(staged_vol)
        if( file_exists(stale) ) call del_file(stale)
        stale = local_import_marker(staged_vol)
        if( file_exists(stale) ) call del_file(stale)
        call find_ldim_nptcls(source_vol, dims, n)
        source_smpd = find_img_smpd(source_vol)
        reused_derivatives = .false.
        staged_fsc = refine3D_fsc_fname(1)
        requested  = iteration_fsc_convention(params%l_envfsc, params%automsk)
        l_fsc = spherical_fsc_valid(source_fsc_fname,1,dims(1),source_smpd,params%mskdiam,fsc_mask=recorded)
        ! a completed measurement serves only a run on its own mask convention
        if( l_fsc ) l_fsc = fsc_conventions_match(recorded, requested, .false.)
        if( l_fsc )then
            if( simple_abspath(source_fsc_fname) /= simple_abspath(staged_fsc,check_exists=.false.) )then
                call simple_copy_file(source_fsc_fname,staged_fsc)
                call simple_copy_file(source_fsc_fname//'.sphere',staged_fsc//'.sphere')
            endif
            call project%add_fsc2os_out(staged_fsc,1,dims(1))
            reused_derivatives = stage_reference_derivatives(params, reference, staged_vol, align_lp, message)
        else
            call del_file(staged_fsc//'.sphere')
            call project%remove_entry_from_osout('fsc',1)
            message = 'startup requires a spherical particle solve'
            if( len_trim(recorded) > 0 ) message = 'the saved FSC convention ('//trim(recorded)// &
                &') is not this run''s ('//trim(requested)//')'
        endif
        ! the producer's verified nu envelope is the first iteration's FSC mask, with or without its NU bundle
        if( params%l_envfsc .and. params%automsk == 'nu' .and. .not. reused_derivatives ) call stage_nu_envelope()
        if( reused_derivatives )then
            call project%os_ptcl3D%set_all2single('lp', align_lp)
            call project%os_ptcl3D%set_all2single('lp_est', align_lp)
            write(logfhandle,'(A,F8.3)') '>>> REFINE3D_AUTO STAGED VERIFIED NU REFERENCES; MATCHING LP: ', align_lp
        else
            call simple_touch(local_import_marker(staged_vol))
            write(logfhandle,'(A)') '>>> REFINE3D_AUTO BASE-HALF FALLBACK: '//trim(message)
        endif
        call project%add_vol2os_out(staged_vol, source_smpd, 1, 'vol', box=dims(1))
        call source_even%kill
        call source_odd%kill
        call staged_even%kill
        call staged_odd%kill
        call staged_fsc%kill

    contains

        ! a variant of the half pair (<half><suffix>) copied beside the staged halves when the source has both,
        ! else a stale staged copy removed
        subroutine stage_pair_variant( suffix )
            character(len=*), intent(in) :: suffix
            type(string) :: src(2), dst(2)
            integer      :: j
            src(1) = add2fbody(source_even, MRC_EXT, suffix)
            src(2) = add2fbody(source_odd,  MRC_EXT, suffix)
            dst(1) = add2fbody(staged_even, MRC_EXT, suffix)
            dst(2) = add2fbody(staged_odd,  MRC_EXT, suffix)
            do j = 1,2
                if( file_exists(src(1)) .and. file_exists(src(2)) )then
                    call simple_copy_file(src(j), dst(j))
                else if( file_exists(dst(j)) )then
                    call del_file(dst(j))
                endif
            enddo
        end subroutine stage_pair_variant

        ! the envelope the producer's verified reference set records, beside the staged volume; else none there
        subroutine stage_nu_envelope()
            type(string) :: dir, src, dst
            integer      :: s
            dst = refine3D_nu_envmask_fname(1)
            dir = get_fpath(source_vol)
            if( .not. dir%is_allocated() ) dir = './'
            do s = 1,size(params%vols)
                if( .not. reference%contains_file(refine3D_nu_envmask_fname(s)) ) cycle
                src = dir//refine3D_nu_envmask_fname(s)
                if( simple_abspath(src) /= simple_abspath(dst, check_exists=.false.) ) call simple_copy_file(src, dst)
                write(logfhandle,'(A)') '>>> REFINE3D_AUTO STAGED THE VERIFIED NU ENVELOPE '//src%to_char()
                return
            enddo
            if( file_exists(dst) ) call del_file(dst)
        end subroutine stage_nu_envelope

    end subroutine stage_refine3D_local_references

    ! Only recorded, compatible derivatives travel; embedded NU support needs no matcher remasking.
    logical function stage_reference_derivatives( params, reference, staged, align_lp, message ) result(reused)
        use simple_refine3D_provenance, only: refine3D_provenance
        use simple_parameters,          only: parameters
        use simple_string,              only: string
        use simple_refine3D_fnames,     only: refine3D_nu_envmask_fname
        use simple_defs_fname,          only: MRC_EXT, NUFILT_SUFFIX, NULOCRES_SUFFIX, AUTOMASK_FBODY
        use simple_fileio,              only: add2fbody, get_fpath, simple_copy_file
        use simple_syslib,              only: file_exists, del_file, simple_abspath
        class(parameters),          intent(in)  :: params
        class(refine3D_provenance), intent(in)  :: reference
        class(string),              intent(in)  :: staged
        real,                       intent(out) :: align_lp
        character(len=*),           intent(out) :: message
        type(string) :: volume, sources(6), destinations(6), bases(3), targets(3), name, dir
        integer      :: producer_state, i, n
        logical      :: valid
        reused = .false.
        align_lp = 0.
        message = 'NU reference bundle is not requested'
        if( .not. params%l_nonuniform ) return
        valid = reference%reference_derivatives_match(params, producer_state, align_lp, message)
        if( .not. valid ) return
        volume = reference%get_anchor()
        bases(1) = volume
        bases(2) = add2fbody(volume, MRC_EXT, '_even')
        bases(3) = add2fbody(volume, MRC_EXT, '_odd')
        targets(1) = staged
        targets(2) = add2fbody(staged, MRC_EXT, '_even')
        targets(3) = add2fbody(staged, MRC_EXT, '_odd')
        n = 4
        do i = 1,3
            sources(i) = add2fbody(bases(i), MRC_EXT, NUFILT_SUFFIX)
            destinations(i) = add2fbody(targets(i), MRC_EXT, NUFILT_SUFFIX)
        enddo
        sources(4) = add2fbody(volume, MRC_EXT, NULOCRES_SUFFIX)
        destinations(4) = add2fbody(staged, MRC_EXT, NULOCRES_SUFFIX)
        message = 'NU reference constituents are not recorded'
        do i = 1,n
            if( .not. reference%contains_file(sources(i)) ) return
        enddo
        dir = get_fpath(volume)
        if( .not. dir%is_allocated() ) dir = './'
        name = dir//AUTOMASK_FBODY//int2str_pad(producer_state,2)//MRC_EXT
        if( (params%automsk == 'density' .or. params%automsk == 'file') .and. .not. reference%contains_file(name) ) return
        if( params%automsk == 'nu' )then
            n = n + 1
            sources(n) = dir//refine3D_nu_envmask_fname(producer_state)
            destinations(n) = refine3D_nu_envmask_fname(1)
            if( .not. reference%contains_file(sources(n)) ) return
        else
            call del_file(refine3D_nu_envmask_fname(1))
        endif
        if( reference%contains_file(name) )then
            n = n + 1
            sources(n) = name
            destinations(n) = AUTOMASK_FBODY//'01'//MRC_EXT
        else
            name = AUTOMASK_FBODY//'01'//MRC_EXT
            if( file_exists(name) ) call del_file(name)
        endif
        do i = 1,n
            if( simple_abspath(sources(i)) /= simple_abspath(destinations(i), check_exists=.false.) ) &
                &call simple_copy_file(sources(i), destinations(i))
        enddo
        message = ''
        reused = .true.
    end function stage_reference_derivatives

    ! Validates/stages accumulator files using the caller's project; no project-file I/O.
    logical function stage_refine3D_local_chain( params, project, source_vol, box_crop, smpd_crop ) result(valid)
        use simple_refine3D_fnames,        only: refine3D_rec_trail_accum_fname, refine3D_rec_trail_manifest_fname
        use simple_trail_chain_manifest,   only: trail_chain_manifest, TRAIL_MANIFEST_OK
        use simple_state_weight_set,       only: state_weight_set
        use simple_refine3D_provenance,    only: reuse_provenance_matches, provenance_file, provenance_pending_file
        use, intrinsic :: iso_fortran_env, only: int64
        class(parameters),         intent(in)    :: params
        class(sp_project), target, intent(inout) :: project
        type(string),              intent(in)    :: source_vol
        integer,                   intent(in)    :: box_crop
        real,                      intent(in)    :: smpd_crop
        class(oris),             pointer     :: os
        class(state_weight_set), allocatable :: weights
        type(trail_chain_manifest) :: manifest
        type(string)               :: source_dir, src_manifest, dst_manifest, source_file
        type(string)               :: components(2), files(3), src_record, dst_record
        integer(int64)             :: actual_sizes(2), actual_size
        integer(int64)             :: wset_id(2)
        integer                    :: ncomponents, i, status
        character(len=STDLEN)      :: message
        valid = .false.
        if( .not. params%l_update_frac .or. .not. params%l_trail_rec ) return
        call project%ptr2oritype('ptcl3D', os)
        wset_id = 0_int64
        if( params%l_m_estimator_flex )then
            allocate(weights)
            call weights%new(project, os)
            wset_id = [weights%get_generation(), weights%get_layout_digest()]
        endif
        source_dir = get_fpath(source_vol)
        if( .not. source_dir%is_allocated() ) source_dir = './'
        components(1) = refine3D_rec_trail_accum_fname(1, 'even')
        components(2) = refine3D_rec_trail_accum_fname(1, 'odd')
        ncomponents = 2
        dst_manifest = refine3D_rec_trail_manifest_fname(1)
        src_manifest = source_dir//basename(dst_manifest)
        valid = file_exists(src_manifest)
        do i = 1, ncomponents
            source_file = source_dir//basename(components(i))
            if( .not. file_exists(source_file) ) valid = .false.
        enddo
        if( valid )then
            call manifest%read(src_manifest, status)
            valid = status == TRAIL_MANIFEST_OK
        endif
        if( valid )then
            actual_sizes = 0_int64
            do i = 1,ncomponents
                source_file = source_dir//basename(components(i))
                actual_size = -1_int64
                if( file_exists(source_file) ) inquire(file=source_file%to_char(), size=actual_size)
                actual_sizes(i) = actual_size
            enddo
            valid = manifest%compatible(project%os_ptcl3D%get_noris(), 1, 1, box_crop, smpd_crop, &
                &actual_sizes(:ncomponents), wset_id, message)
        endif
        if( valid )then
            files(1) = src_manifest
            do i = 1,ncomponents
                files(i+1) = source_dir//basename(components(i))
            enddo
            valid = reuse_provenance_matches(params, project, os, 'chain', src_manifest, files(:ncomponents+1), message)
            if( .not. valid ) write(logfhandle,'(A)') '>>> REFINE3D_AUTO CHAIN REUSE REJECTED: '//trim(message)
        endif
        if( valid )then
            do i = 1, ncomponents
                source_file = source_dir//basename(components(i))
                if( simple_abspath(source_file) /= simple_abspath(components(i), check_exists=.false.) ) &
                    &call simple_copy_file(source_file, components(i))
            enddo
            src_record = provenance_file(src_manifest)
            dst_record = provenance_file(dst_manifest)
            if( simple_abspath(src_record) /= simple_abspath(dst_record, check_exists=.false.) ) &
                &call simple_copy_file(src_record, dst_record)
            if( simple_abspath(src_manifest) /= simple_abspath(dst_manifest, check_exists=.false.) ) &
                &call simple_copy_file(src_manifest, dst_manifest)
            dst_record = provenance_pending_file(dst_manifest)
            if( file_exists(dst_record) ) call del_file(dst_record)
            files(1) = dst_manifest
            files(2:ncomponents+1) = components(:ncomponents)
            valid = reuse_provenance_matches(params, project, os, 'chain', dst_manifest, files(:ncomponents+1), message)
        endif
        nullify(os)
        if( allocated(weights) ) call weights%kill
        call manifest%kill
        call source_dir%kill
        call src_manifest%kill
        call dst_manifest%kill
        do i = 1, ncomponents
            call components(i)%kill
        enddo
    end function stage_refine3D_local_chain

    ! The continuous pass (pose_cont=yes) is a refine=cont pass this strategy schedules
    ! after every discrete pass over the same particle sample: refine=cont with pose_cont=yes
    ! on the command line of refine3D names that internal pass.
    subroutine check_followup_request( params )
        type(parameters), intent(in) :: params
        if( params%l_cont_followup ) &
            &THROW_HARD('pose_cont=yes follows a discrete refine mode with a continuous pass; refine=cont runs the continuous pass alone')
    end subroutine check_followup_request

    ! Whether a continuous followup pass follows the discrete pass of this iteration: pose_cont=yes in a
    ! mode that searches (a residual-only sigma pass and an evaluation search nothing).
    logical function continuous_pass_follows( params )
        type(parameters), intent(in) :: params
        continuous_pass_follows = trim(params%pose_cont) == 'yes' .and. .not. params%l_cart_refine
        select case(trim(params%refine))
            case('eval','sigma')
                continuous_pass_follows = .false.
        end select
    end function continuous_pass_follows

    ! Remove refine3D matcher-only options before invoking child workflows.
    ! The parent and distributed matcher workers retain these options.
    subroutine strip_refine3D_search_only_args( cline )
        use simple_default_clines, only: strip_sigma2_anneal_args
        type(cmdline), intent(inout) :: cline
        ! A non-matching child would otherwise build the discrete neighbourhood table.
        if( cline%defined('refine') )then
            if( cline%get_carg('refine') == 'prob_neigh' ) call cline%delete('refine')
        endif
        call cline%delete('pose_cont')
        call cline%delete('cont_view')
        call cline%delete('prob_neigh_mode')
        call cline%delete('cont_prior')
        call cline%delete('cont_prior_rot_sigma')
        call cline%delete('cont_prior_shift_sigma')
        call strip_sigma2_anneal_args(cline)
    end subroutine strip_refine3D_search_only_args

    ! Resolve the operational FSC before a master or worker can use one. A legacy
    ! or final curve is rebuilt with particle weights and a cold spherical PCG solve.
    ! rebuilt: whether it reconstructed
    subroutine ensure_spherical_startup(params,cline,project,box,smpd,require_curve,rebuilt)
        use simple_magic_boxes,      only: cropped_mask_radius
        use simple_rec3D_strategy,   only: run_rec3D
        use simple_sigma2_bootstrap, only: ensure_sigma2_for_iteration
        class(parameters), intent(in)    :: params
        class(cmdline),    intent(in)    :: cline
        class(sp_project), intent(inout) :: project
        integer,           intent(in)    :: box
        real,              intent(in)    :: smpd
        logical, optional, intent(in)    :: require_curve
        logical, optional, intent(out)   :: rebuilt
        type(cmdline)    :: child
        integer          :: s
        real             :: radius
        logical          :: rebuild,rebuilt_sigma,need_curve
        type(string)     :: curve
        character(len=8) :: recorded, requested
        if( present(rebuilt) ) rebuilt = .false.
        if( params%oritype /= 'ptcl3D' ) return
        need_curve = .not. cline%defined('lp') .or. params%continue == 'yes'
        if( present(require_curve) ) need_curve = need_curve .or. require_curve
        ! The auto wrapper chooses its working grid after constructing params.
        radius = params%msk_crop
        if( box /= params%box_crop .and. .not. cline%defined('msk_crop') ) &
            &radius = cropped_mask_radius(params%msk,params%box,box)
        rebuild = .false.
        requested = iteration_fsc_convention(params%l_envfsc, params%automsk)
        do s = 1,params%nstates
            curve = refine3D_fsc_fname(s)
            ! a curve on another mask convention is no seed; the run's own direct seed is
            if( spherical_fsc_valid(curve,s,box,smpd,params%mskdiam,radius,fsc_mask=recorded) )then
                if( fsc_conventions_match(recorded, requested, .true.) ) cycle
            endif
            if( .not. need_curve .and. .not. file_exists(curve) ) cycle
            if( project%os_ptcl3D%get_pop(s,'state') == 0 .and. .not. params%l_m_estimator_flex ) cycle
            rebuild = .true.
        enddo
        if( .not. rebuild ) return
        if( present(rebuilt) ) rebuilt = .true.
        write(logfhandle,'(A)') '>>> STARTUP FSC: rebuilding from particles with spherical PCG support'
        child = cline
        call strip_refine3D_search_only_args(child)
        call child%set('prg','reconstruct3D')
        call child%set('sphere_fsc','startup')
        call child%set('mkdir','no')
        call child%set('automsk','no')
        call child%set('envfsc','no')
        call child%set('objfun',trim(params%objfun))
        call child%set('ml_reg','no')
        call child%set('atm_prior','no')
        call child%set('filt_mode','none')
        call child%set('postprocess','no')
        call child%set('box_crop',box)
        call child%set('smpd_crop',smpd)
        call child%set('maxits_rec',params%maxits_rec)
        call child%set('rtol',params%rtol)
        call child%delete('mskfile')
        call child%delete('continue')
        call child%delete('trail_rec')
        call child%delete('trail_seed')
        call child%delete('frozen_seed')
        call child%delete('frozen_carry')
        call child%delete('update_frac')
        call child%delete('part')
        if( params%cc_objfun == OBJFUN_EUCLID )then
            call ensure_sigma2_for_iteration(child,params%projfile,params%oritype,max(1,params%which_iter), &
                &params%box,params%smpd,'SPHERICAL STARTUP',rebuilt_sigma)
            if( rebuilt_sigma ) call project%read_segment('projinfo',params%projfile)
        endif
        call run_rec3D(child)
        call project%read_segment('ptcl3D',params%projfile)
        do s = 1,params%nstates
            curve = refine3D_fsc_fname(s)
            if( spherical_fsc_valid(curve,s,box,smpd,params%mskdiam,radius) )then
                call project%add_fsc2os_out(curve,s,box)
            else if( project%os_ptcl3D%get_pop(s,'state') > 0 )then
                THROW_HARD('missing spherical startup FSC for state '//int2str(s))
            endif
        enddo
        call project%write_segment_inside('out',params%projfile)
        call child%kill
    end subroutine ensure_spherical_startup

    ! Strategy selection based on command-line shape.
    function create_refine3D_strategy(cline) result(strategy)
        class(cmdline), intent(inout) :: cline
        class(refine3D_strategy), allocatable :: strategy
        if( cline%defined('nparts') .and. (.not. cline%defined('part')) )then
            allocate(refine3D_distr_strategy :: strategy)
            if( L_VERBOSE_GLOB ) write(logfhandle,'(A)') '>>> DISTRIBUTED EXECUTION'
        else
            allocate(refine3D_inmem_strategy :: strategy)
            if( L_VERBOSE_GLOB ) write(logfhandle,'(A)') '>>> SHARED-MEMORY EXECUTION'
        endif
        call strategy%startup%read_cline(cline)
    end function create_refine3D_strategy

    ! write: the NU matching low-pass handoff goes to the project file as well{.true.}; trail_store: the run's
    ! trailing chain, blended in memory
    ! dev_peak, dev_cache: the PCG device's MLX peak and cache bytes, -1 without a device
    subroutine assemble_refine3D_rec( cline, params, build, exchange, write, trail_store, dev_peak, dev_cache, gpu_pass, &
        &writer )
        type(cmdline),                    intent(inout) :: cline
        type(parameters),                 intent(inout) :: params
        type(builder),                    intent(inout) :: build
        type(part_exchange),              intent(inout) :: exchange ! the parts' sealed pass
        logical,                optional, intent(in)    :: write
        class(rec_trail_store), optional, intent(inout) :: trail_store
        integer(int64),         optional, intent(out)   :: dev_peak, dev_cache
        class(master_gpu_pass), optional, intent(inout) :: gpu_pass
        class(volume_writer),   optional, intent(inout) :: writer   ! the caller joins the displays' volumes
        type(rec_assemble_bench) :: bench
        integer(timer_int_kind)  :: t_tot, t_handoff
        real                     :: nu_align_lps(params%nstates)
        if( L_BENCH_GLOB ) t_tot = tic()
        ! the PCG master runs the assembly-owned NU competition and hands off the matching low-pass
        call rec3D_master_exec(params, build, cline, bench, .true., nu_align_lps=nu_align_lps, &
            &refinement=.true., trail_store=trail_store, gpu_pass=gpu_pass, writer=writer, exchange=exchange)
        if( L_BENCH_GLOB ) t_handoff = tic()
        call filter_rec_nonuniform_maps(params, build, nu_align_lps, write=write)
        if( present(dev_peak) )  dev_peak  = bench%traffic%peak_bytes()
        if( present(dev_cache) ) dev_cache = bench%traffic%cache_bytes()
        if( L_BENCH_GLOB )then
            bench%rt_nu_handoff = toc(t_handoff)
            bench%rt_tot        = toc(t_tot)
            call write_rec_assemble_bench(params, bench)
        endif
    end subroutine assemble_refine3D_rec

    ! Whether the states of this iteration are assembled on the lanes, each state on its own: the parts run on
    ! resident lanes, the run's states can be dealt in this iteration (states_dealt), and a planned layout's plan
    ! charged its lanes the assembly
    logical function lanes_assemble( self, params, cline )
        class(refine3D_distr_strategy), intent(in) :: self
        type(parameters),               intent(in) :: params
        type(cmdline),                  intent(in) :: cline
        lanes_assemble = .false.
        if( .not. self%qenv%runs_resident() ) return
        if( allocated(self%plan) )then
            if( self%plan%assembling() < 1 ) return
        endif
        lanes_assemble = states_dealt(params, cline)
    end function lanes_assemble

    ! Whether a run's states can be dealt to lanes: it has several states and selects none, and no handshake of the
    ! assembly that a job description cannot carry is on the master's command line
    logical function states_dealt( params, cline )
        type(parameters), intent(in) :: params
        class(cmdline),   intent(in) :: cline
        character(len=*), parameter :: HANDSHAKES(6) = [character(len=14) :: 'trail_seed', 'frozen_seed', 'frozen_rec', &
            &'frozen_carry', 'final_halfmaps', 'sphere_fsc']
        integer :: i
        states_dealt = .false.
        if( params%nstates < 2 .or. params%l_state_defined ) return
        do i = 1, size(HANDSHAKES)
            if( cline%defined(trim(HANDSHAKES(i))) ) return
        enddo
        states_dealt = .true.
    end function states_dealt

    ! The iteration's assembly with every state on its lane, as many lanes at once as the card holds and the others
    ! in turn: each lane leaves its state's files and record; the owner commits the records to its field and hands
    ! off the one matching low-pass of the project. The field reaches the file again with the iteration's last write
    subroutine assemble_refine3D_on_lanes( self, params, build, cline )
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        type(rec_state_outcome), allocatable :: made(:)
        type(chash),             allocatable :: descrs(:)
        real,                    allocatable :: nu_align_lps(:)
        real(dp) :: rt_commit
        integer  :: state, nlanes, at_once
        ! the lanes read the merged field from the project file
        call build%spproj%write_segment_inside(params%oritype, params%projfile)
        nlanes  = self%qenv%dealt_lanes(params%nstates)
        at_once = max(1, min(nlanes, self%nassemble_at_once))
        if( allocated(self%plan) ) at_once = min(at_once, self%plan%assembling(), self%plan%admitted())
        if( at_once < nlanes ) write(logfhandle,'(A)') '>>> STATE ASSEMBLY resources allow '//int2str(at_once)//' of '//&
            &int2str(nlanes)//' lanes'' assemblies at once: the lanes take it in turn'
        allocate(made(params%nstates), descrs(params%nstates), nu_align_lps(params%nstates))
        do state = 1, params%nstates
            descrs(state) = self%job_descr
            call descrs(state)%set('state', int2str(state))
            ! the assembly decides its route as the master's does: under auto a step without room runs on the host
            call descrs(state)%set('mlx', trim(params%mlx))
            ! a lane's share of the card is the device over the lanes that assemble at once
            call descrs(state)%set('ncunits', int2str(at_once))
        enddo
        call self%qenv%schedule_dealt_jobs(descrs, 'state assembly', at_once, exchange=self%rec_parts)
        do state = 1, params%nstates
            call read_rec_state_record(state, params%which_iter, made(state))
            nu_align_lps(state) = made(state)%align_lp
            if( made(state)%l_written )then
                params%vols(state)      = refine3D_state_vol_fname(state)
                params%vols_even(state) = refine3D_state_halfvol_fname(state, 'even')
                params%vols_odd(state)  = refine3D_state_halfvol_fname(state, 'odd')
                call cline%set('vol'//int2str(state), params%vols(state))
            endif
            call descrs(state)%kill
        enddo
        rt_commit = 0._dp
        call commit_rec_states(params, build, made, .false., .false., rt_commit)
        call filter_rec_nonuniform_maps(params, build, nu_align_lps, write=.false.)
        self%l_lanes_assembled = .true.
        deallocate(made, descrs, nu_align_lps)
    end subroutine assemble_refine3D_on_lanes

    ! The stage's end for the lanes that assembled states: each writes the trailing chains it holds, as the
    ! master's store does for the states it assembled, and forgets the states it was dealt: it outlives the run
    subroutine close_assembly_lanes( self, params )
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(chash), allocatable :: descrs(:)
        integer :: nlanes, i
        if( .not. self%l_lanes_assembled ) return
        nlanes = self%qenv%dealt_lanes(params%nstates)
        if( nlanes < 1 ) return
        allocate(descrs(nlanes))
        do i = 1, nlanes
            descrs(i) = self%job_descr
        enddo
        call self%qenv%schedule_dealt_jobs(descrs, 'lane close', nlanes)
        do i = 1, nlanes
            call descrs(i)%kill
        enddo
        deallocate(descrs)
        self%l_lanes_assembled = .false.
    end subroutine close_assembly_lanes

    ! A resident lane's JOB for one state of the run (state on the command line, which is the master's otherwise):
    ! the assembly of that state alone on the lane's team and its share of the card, from the project file as the
    ! master wrote it, with the chain the lane holds; the state's record is written last, before the lane is done
    subroutine run_refine3D_state_assembly( cline )
        use simple_qsys_funs,      only: qsys_declare_part_finished
        use simple_gpu_budget,     only: gpu_share_count
        use simple_memory_monitor, only: mem_report, memory_sample, mem_span_begin, mem_span_end
        use simple_node,           only: host_bytes_held
        class(cmdline), intent(inout) :: cline
        type(rec_state_outcome), allocatable :: made(:)
        real,                    allocatable :: nu_align_lps(:)
        type(parameters)         :: params
        type(builder)            :: build
        type(master_gpu_pass)    :: pass
        type(rec_assemble_bench) :: bench
        type(memory_sample)      :: smp, span
        integer(timer_int_kind)  :: t_tot
        integer(int64)           :: held
        integer                  :: state, header(4), nchains
        if( .not. cline%defined('state') ) THROW_HARD('a state''s assembly needs its state; run_refine3D_state_assembly')
        state = cline%get_iarg('state')
        ! the dealt state is this JOB's: the run itself selects no state
        call cline%delete('state')
        call build%init_params_and_build_spproj(cline, params)
        if( state < 1 .or. state > params%nstates ) THROW_HARD('the dealt state is not one of the run''s')
        if( params%which_iter < 1 ) params%which_iter = max(1, params%startit)
        ! the band the parts matched in, from the iteration's model
        if( .not. params%l_cart_refine )then
            call read_reprojection_model_header(header)
            params%kfromto = header(2:3)
        endif
        ! a state the lane assembled before left its chain in what the process holds
        nchains = 1
        if( allocated(lane_hold%l_dealt) )then
            if( lane_hold%l_dealt(state) ) nchains = 0
        endif
        call take_dealt_state(params, state)
        if( L_BENCH_GLOB ) t_tot = tic()
        held = host_bytes_held()
        call mem_span_begin
        call mem_report('state.assembly.begin', boundary=.true.)
        ! the lanes that assemble at once share the card
        call pass%open(params%mlx, min(gpu_share_count(params%nparts, params%ncunits), params%nstates))
        allocate(made(params%nstates), nu_align_lps(params%nstates))
        call rec3D_master_exec(params, build, cline, bench, .true., nu_align_lps=nu_align_lps, refinement=.true., &
            &trail_store=lane_hold%trail_store, gpu_pass=pass, states=[state], outcome=made, nthr=params%nthr)
        call pass%close
        call mem_report('state.assembly.end', boundary=.true., sample=smp)
        span = mem_span_end()
        ! the assembly's interval peak where the system keeps one, else the monitor's; the device's figures as the
        ! assembly read them at its end, before the pass's close released them
        if( span%kind /= 0 ) smp = span
        call write_state_resources(params, state, nchains, held, smp, bench%traffic%peak_bytes(), bench%traffic%cache_bytes())
        if( L_BENCH_GLOB )then
            bench%rt_tot = toc(t_tot)
            call write_rec_assemble_bench(params, bench, state)
        endif
        call write_rec_state_record(state, params%which_iter, made(state))
        deallocate(made, nu_align_lps)
        call build%spproj%kill
        call qsys_declare_part_finished(params, string('simple_refine3D_strategy :: run_refine3D_state_assembly'))
    end subroutine run_refine3D_state_assembly

    ! A lane's RESOURCES record of a state's assembly: its demand (the device's terms where the PCG's device ran, a
    ! peak dev_peak that is not negative; the chain of a state it assembles for the first time, nchains) beside the
    ! assembly's interval peak, under the state's number
    subroutine write_state_resources( params, state, nchains, held, sample, dev_peak, dev_cache )
        use simple_refine3D_demand,  only: refine3D_state_demand
        use simple_resource_records, only: write_resources_record, measured_kind
        use simple_resource_demand,  only: demand
        use simple_defs_resources,   only: RES_SAFETY_MASTER
        use simple_memory_monitor,   only: memory_sample
        type(parameters),    intent(in) :: params
        integer,             intent(in) :: state, nchains
        integer(int64),      intent(in) :: held, dev_peak, dev_cache
        type(memory_sample), intent(in) :: sample
        type(demand) :: d
        call refine3D_state_demand(params, nchains, dev_peak >= 0_int64, params%l_trail_rec, max(0_int64, held), d)
        call write_resources_record(d, params%which_iter, params%nptcls, params%nthr, &
            &trim(params%refine)//'/'//int2str(params%box_crop), sample%interval, measured_kind(sample, .false.), &
            &RES_SAFETY_MASTER, dev_peak, dev_cache, state=state)
        call d%kill
    end subroutine write_state_resources

    ! The lane keeps the states of its first assembly: a state it did not have then was another lane's, whose chain
    ! this lane does not hold. Its store starts with the first trailing assembly
    subroutine take_dealt_state( params, state )
        type(parameters), intent(in) :: params
        integer,          intent(in) :: state
        if( .not. allocated(lane_hold%l_dealt) )then
            allocate(lane_hold%l_dealt(params%nstates), source=.false.)
            lane_hold%first_iter = params%which_iter
        endif
        if( size(lane_hold%l_dealt) /= params%nstates ) THROW_HARD('the lane holds another run''s states')
        if( params%which_iter /= lane_hold%first_iter .and. .not. lane_hold%l_dealt(state) )then
            THROW_HARD('state '//int2str(state)//' was dealt to another lane before: this lane does not hold what its assembly left')
        endif
        lane_hold%l_dealt(state) = .true.
        if( params%l_trail_rec .and. .not. allocated(lane_hold%trail_store) )then
            allocate(lane_hold%trail_store)
            call lane_hold%trail_store%new(params%nstates)
        endif
    end subroutine take_dealt_state

    ! A resident lane's JOB at the stage's end: the chains it holds are written, and its hold is released
    subroutine run_refine3D_lane_close( cline )
        use simple_qsys_funs, only: qsys_declare_part_finished
        class(cmdline), intent(inout) :: cline
        type(parameters) :: params
        call params%new(cline)
        if( allocated(lane_hold%trail_store) )then
            call lane_hold%trail_store%write
            call lane_hold%trail_store%kill
            deallocate(lane_hold%trail_store)
        endif
        if( allocated(lane_hold%l_dealt) ) deallocate(lane_hold%l_dealt)
        lane_hold%first_iter = 0
        call qsys_declare_part_finished(params, string('simple_refine3D_strategy :: run_refine3D_lane_close'))
    end subroutine run_refine3D_lane_close

    subroutine invalidate_fresh_start_refs_from_volumes( params, cline, startit )
        type(parameters), intent(in) :: params
        type(cmdline),    intent(in) :: cline
        integer,          intent(in) :: startit
        if( trim(params%continue) == 'yes' ) return
        if( startit /= 1 ) return
        if( complete_volume_source_defined(cline, params%nstates) )then
            call remove_ref_section_files
        endif
    end subroutine invalidate_fresh_start_refs_from_volumes

    ! Project I/O: none; read assembled FSCs and write per-state iteration plots.
    subroutine plot_refine3D_state_fsc( params, state, iter )
        use simple_fsc, only: plot_fsc
        type(parameters), intent(in) :: params
        integer,          intent(in) :: state, iter
        real, allocatable :: res(:), fsc(:)
        type(string) :: fsc_file, fsc_templ
        fsc_file = refine3D_fsc_fname(state)
        if( .not. file_exists(fsc_file) ) return
        if( params%oritype == 'ptcl3D' )then
            if( .not. spherical_fsc_valid(fsc_file,state,params%box_crop,params%smpd_crop,params%mskdiam,params%msk_crop) ) return
        endif
        res = get_resarr(params%box_crop, params%smpd_crop)
        fsc = file2rarr(fsc_file)
        if( size(fsc) == 0 .or. size(fsc) > size(res) )then
            THROW_WARN('FSC plot skipped: incompatible shell count for state '//int2str(state))
            return
        endif
        fsc_templ = refine3D_fsc_plot_fbody(state, iter)
        call plot_fsc(size(fsc), fsc, res, params%smpd_crop, fsc_templ%to_char())
    end subroutine plot_refine3D_state_fsc

    subroutine refresh_resolution_fields_from_fsc( params, build )
        type(parameters), intent(in)    :: params
        type(builder),    intent(inout) :: build
        real,    allocatable :: fsc(:), res(:), res0143s(:), res05s(:)
        logical, allocatable :: has_fsc(:)
        type(string) :: fsc_file
        real         :: fsc05, fsc0143
        integer      :: state, iptcl, istate
        allocate(res0143s(params%nstates), source=0.)
        allocate(res05s(params%nstates),   source=0.)
        allocate(has_fsc(params%nstates), source=.false.)
        res = get_resarr(params%box_crop, params%smpd_crop)
        do state = 1, params%nstates
            fsc_file = refine3D_fsc_fname(state)
            if( .not. file_exists(fsc_file) ) cycle
            if( params%oritype == 'ptcl3D' )then
                if( .not. spherical_fsc_valid(fsc_file,state,params%box_crop,params%smpd_crop,params%mskdiam,params%msk_crop) ) cycle
            endif
            fsc = file2rarr(fsc_file)
            call get_resolution(fsc, res, fsc05, fsc0143)
            res0143s(state) = fsc0143
            res05s(state)   = fsc05
            has_fsc(state)  = .true.
            deallocate(fsc)
        end do
        if( any(has_fsc) )then
            if( params%nstates == 1 )then
                if( has_fsc(1) )then
                    call build%spproj_field%set_all2single('res',   res0143s(1))
                    call build%spproj_field%set_all2single('res05', res05s(1))
                endif
            else
                do iptcl = 1, build%spproj_field%get_noris()
                    istate = build%spproj_field%get_state(iptcl)
                    if( istate > 0 .and. istate <= params%nstates )then
                        if( has_fsc(istate) )then
                            call build%spproj_field%set(iptcl, 'res',   res0143s(istate))
                            call build%spproj_field%set(iptcl, 'res05', res05s(istate))
                        endif
                    endif
                end do
            endif
        endif
        call fsc_file%kill
        if( allocated(fsc)      ) deallocate(fsc)
        if( allocated(res)      ) deallocate(res)
        if( allocated(res0143s) ) deallocate(res0143s)
        if( allocated(res05s)   ) deallocate(res05s)
        if( allocated(has_fsc)  ) deallocate(has_fsc)
    end subroutine refresh_resolution_fields_from_fsc

    ! l_memory: the builder's project holds what volume assembly wrote (its own), read instead of the file
    subroutine refresh_matching_lp_from_project( params, build, cline, l_memory )
        type(parameters),  intent(inout) :: params
        type(builder),     intent(inout) :: build
        type(cmdline),     intent(inout) :: cline
        logical, optional, intent(in)    :: l_memory
        type(sp_project) :: lp_project
        type(binoris)    :: bos
        type(oris)       :: os_rec
        real             :: project_lp, promoted_lp
        integer          :: project_find, lpstop_find
        logical          :: l_has_lp, l_log_promotion, l_mem
        if( .not. params%l_nonuniform ) return
        if( .not. file_exists(params%projfile) ) return
        project_lp = 0.
        l_has_lp   = .false.
        l_mem      = .false.
        if( present(l_memory) ) l_mem = l_memory
        if( l_mem )then
            select case(trim(params%oritype))
                case('cls3D')
                    if( build%spproj%os_cls3D%get_noris() >= params%fromp )then
                        l_has_lp = build%spproj%os_cls3D%isthere(params%fromp, 'lp')
                        if( l_has_lp ) project_lp = build%spproj%os_cls3D%get(params%fromp, 'lp')
                    endif
                case DEFAULT
                    if( build%spproj%os_ptcl3D%get_noris() >= params%fromp )then
                        l_has_lp = build%spproj%os_ptcl3D%isthere(params%fromp, 'lp')
                        if( l_has_lp ) project_lp = build%spproj%os_ptcl3D%get(params%fromp, 'lp')
                    endif
            end select
        else
            select case(trim(params%oritype))
                case('cls3D')
                    call lp_project%read_segment(params%oritype, params%projfile)
                    if( lp_project%os_cls3D%get_noris() >= params%fromp )then
                        l_has_lp = lp_project%os_cls3D%isthere(params%fromp, 'lp')
                        if( l_has_lp ) project_lp = lp_project%os_cls3D%get(params%fromp, 'lp')
                    endif
                case('ptcl3D')
                    ! the particle record fromp alone: the whole segment of a large project would be read for it
                    call bos%open(params%projfile)
                    if( bos%get_n_records(PTCL3D_SEG) >= params%fromp )then
                        call os_rec%new(params%fromp, is_ptcl=.true.)
                        call bos%read_segment(PTCL3D_SEG, os_rec, fromto=[params%fromp,params%fromp])
                        l_has_lp = os_rec%isthere(params%fromp, 'lp')
                        if( l_has_lp ) project_lp = os_rec%get(params%fromp, 'lp')
                        call os_rec%kill
                    endif
                    call bos%close
                case DEFAULT
                    call lp_project%read_segment(params%oritype, params%projfile)
                    if( lp_project%os_ptcl3D%get_noris() >= params%fromp )then
                        l_has_lp = lp_project%os_ptcl3D%isthere(params%fromp, 'lp')
                        if( l_has_lp ) project_lp = lp_project%os_ptcl3D%get(params%fromp, 'lp')
                    endif
            end select
        endif
        if( l_has_lp .and. project_lp > TINY )then
            call build%spproj_field%set_all2single('lp', project_lp)
            if( params%l_nonuniform_lpset )then
                project_find = calc_fourier_index(project_lp, params%box, params%smpd)
                if( cline%defined('lpstop') )then
                    lpstop_find  = calc_fourier_index(params%lpstop, params%box, params%smpd)
                    project_find = min(project_find, lpstop_find)
                endif
                promoted_lp     = calc_lowpass_lim(project_find, params%box, params%smpd)
                l_log_promotion = (.not. cline%defined('lp')) .or. abs(params%lp - promoted_lp) > 1.e-3
                params%kfromto(2) = project_find
                params%lp         = promoted_lp
                params%l_lpset    = .true.
                call cline%set('lp', params%lp)
                ! Persist the effective value after applying lpstop, not the
                ! potentially finer raw NU handoff read from the project.
                call build%spproj_field%set_all2single('lp', params%lp)
                if( l_log_promotion )then
                    write(logfhandle,'(A,F8.3,A)') &
                        &'>>> NU filter promoted matching low-pass to command line: ', params%lp, ' A'
                endif
            endif
        endif
        call lp_project%kill
    end subroutine refresh_matching_lp_from_project

    ! Copy a previous run's trailing accumulator chains into the current directory as complete artifact sets
    ! only: the paired raw (B,D) artifacts, since a halfmap cannot reconstruct those sufficient statistics
    subroutine carry_over_trail_rec_chains( params, prev_refine_path )
        use simple_refine3D_provenance, only: provenance_file
        type(parameters), intent(in) :: params
        class(string),    intent(in) :: prev_refine_path
        type(string) :: chain_files(2), manifest, record
        integer      :: state, ifile
        logical      :: l_complete
        do state = 1, params%nstates
            chain_files(1) = refine3D_rec_trail_accum_fname(state, 'even')
            chain_files(2) = refine3D_rec_trail_accum_fname(state, 'odd')
            manifest = refine3D_rec_trail_manifest_fname(state)
            if( simple_abspath(prev_refine_path//manifest, check_exists=.false.) == &
                &simple_abspath(manifest, check_exists=.false.) ) cycle
            record = provenance_file(manifest)
            if( file_exists(manifest) ) call del_file(manifest)
            if( file_exists(record) ) call del_file(record)
            do ifile = 1, 2
                if( file_exists(chain_files(ifile)) ) call del_file(chain_files(ifile))
            enddo
            l_complete = file_exists(prev_refine_path//chain_files(1)) .and. &
                &file_exists(prev_refine_path//chain_files(2)) .and. file_exists(prev_refine_path//manifest)
            if( .not. l_complete )then
                ! a run that ended before writing its chain leaves no manifest: re-seeded from the first sample
                write(logfhandle,'(A)') log_item('PCG TRAIL', 'state '//int2str(state)//&
                    &', no complete trailing chain to continue from; it is re-seeded')
                cycle
            endif
            call simple_copy_file(prev_refine_path//chain_files(1), chain_files(1))
            call simple_copy_file(prev_refine_path//chain_files(2), chain_files(2))
            if( file_exists(prev_refine_path//record) ) call simple_copy_file(prev_refine_path//record, record)
            call simple_copy_file(prev_refine_path//manifest, manifest)
            call chain_files(1)%kill
            call chain_files(2)%kill
        enddo
    end subroutine carry_over_trail_rec_chains

    subroutine activate_ptcl3D_states_from_selection( build, params )
        type(builder),    intent(inout) :: build
        type(parameters), intent(in)    :: params
        integer :: iptcl, nptcls2D, nptcls3D, nactive
        if( trim(params%oritype) /= 'ptcl3D' ) return
        if( build%spproj_field%count_state_gt_zero() > 0 ) return
        nptcls3D = build%spproj_field%get_noris()
        nptcls2D = build%spproj%os_ptcl2D%get_noris()
        nactive  = 0
        if( nptcls2D == nptcls3D .and. nptcls2D > 0 .and. build%spproj%os_ptcl2D%isthere('state') )then
            do iptcl = 1,nptcls3D
                if( build%spproj%os_ptcl2D%get_state(iptcl) > 0 )then
                    call build%spproj_field%set_state(iptcl, 1)
                    nactive = nactive + 1
                else
                    call build%spproj_field%set_state(iptcl, 0)
                endif
            end do
        endif
        if( nactive == 0 )then
            call build%spproj_field%set_all2single('state', 1.0)
        endif
    end subroutine activate_ptcl3D_states_from_selection

    subroutine seed_multistate_startup_labels( build, params, cline )
        type(builder),    intent(inout) :: build
        type(parameters), intent(in)    :: params
        type(cmdline),    intent(in)    :: cline
        logical :: l_any_vols, l_complete_vols
        integer :: n_state_bins
        if( params%nstates <= 1 ) return
        ! a pass that searches no state (refine=sigma, eval, cont) leaves the particle field as it
        ! is: a collapsed multi-state project, all in one state, must not be relabelled at random
        if( .not. labels_may_change(params) ) return
        l_any_vols      = any_volume_source_defined(cline, params%nstates)
        l_complete_vols = complete_volume_source_defined(cline, params%nstates)
        if( l_any_vols .and. .not.l_complete_vols )then
            THROW_HARD('multi-state refine3D requires either all vol1..volN inputs or none')
        endif
        n_state_bins = build%spproj_field%get_n('state')
        if( n_state_bins == params%nstates ) return
        if( n_state_bins > 1 )then
            write(logfhandle,*) 'nstates requested, state bins found: ', params%nstates, n_state_bins
            THROW_HARD('multi-state refine3D found inconsistent existing state assignments')
        endif
        call activate_ptcl3D_states_from_selection(build, params)
        call gen_labelling(build%spproj_field, params%nstates, 'uniform')
    end subroutine seed_multistate_startup_labels

    ! .false. for a refine3D pass that searches no state (refine=sigma, eval, cont): it neither
    ! seeds nor writes state labels, and leaves the particles' states as it found them (refine=cont
    ! refines each pose against its own state, so an empty state is no inconsistency).
    pure logical function labels_may_change( params ) result( l_may )
        type(parameters), intent(in) :: params
        select case(trim(params%refine))
            case('sigma','eval','cont','shift')
                l_may = .false.
            case DEFAULT
                l_may = .true.
        end select
    end function labels_may_change

    subroutine assert_multistate_populations( build, params )
        type(builder),    intent(inout) :: build
        type(parameters), intent(in)    :: params
        integer :: state, pop
        if( params%nstates <= 1 ) return
        if( .not. params%l_prob_align_mode ) return
        do state = 1,params%nstates
            pop = build%spproj_field%get_pop(state, 'state')
            if( pop <= PROB_MULTISTATE_MIN_POP )then
                write(logfhandle,*) 'state, population, required minimum: ', state, pop, PROB_MULTISTATE_MIN_POP + 1
                THROW_HARD('refine3D refine=prob multi-state startup has an insufficient state population')
            endif
        end do
    end subroutine assert_multistate_populations

    ! shared memory's reprojection model, its steps timed and its device's crossings handed back
    subroutine materialize_reprojection_model( params, cline, build, timings, model_traffic )
        use simple_matcher_smpl_and_lplims, only: set_bp_range3D
        type(parameters),           intent(inout) :: params
        type(cmdline),              intent(inout) :: cline
        type(builder),              intent(inout) :: build
        type(reproj_model_timings), intent(inout) :: timings
        type(gpu_traffic),          intent(out)   :: model_traffic
        class(projector_device), allocatable :: device
        type(gpu_traffic),       target      :: traffic
        type(gpu_session) :: session
        call set_bp_range3D(params, build, cline)
        call open_model_projector(params, session, traffic, device)
        ! a device that was not made is an absent argument: the host's loop projects
        call materialize_reprojection_model_from_volumes(params, build, cline, cleanup_pftc=.true., device=device, &
            &timings=timings)
        model_traffic = traffic
        call close_model_projector(session, traffic, device)
    end subroutine materialize_reprojection_model

    ! The device that interpolates an iteration's polar model, made when the key mlx asks for the GPU and this node
    ! has one, inside the model's session; none on the CPU route, where no call of the GPU library is made. A
    ! required route that cannot be had stops. session and traffic must live until close_model_projector.
    subroutine open_model_projector( params, session, traffic, device )
        use simple_compute_route,            only: compute_route
        use simple_gpu_budget,               only: gpu_budget
        use simple_gpu_open,                 only: open_gpu_route
        use simple_projector_device,         only: PROJECTOR_DEVICE_TILE_BYTES, projector_volume_fit, projector_fit_refusal, &
            &PROJ_FIT_OK
        use simple_projector_device_factory, only: make_projector_device
        type(parameters),                     intent(in)    :: params
        type(gpu_session),                    intent(inout) :: session
        type(gpu_traffic),       target,      intent(inout) :: traffic
        class(projector_device), allocatable, intent(out)   :: device
        character(len=:), allocatable :: message
        type(compute_route) :: route
        type(gpu_budget)    :: budget
        integer(int64)      :: room, need
        integer             :: status, fit, nshare
        call traffic%new
        ! no part shares the device then, the whole runs beside this one do; the projection is one custom kernel
        nshare = runs_side_by_side(params%nparts, params%ncunits)
        if( params%l_cart_refine )then
            call open_gpu_route(params%mlx, .true., nshare, route, budget, traffic, no_form='a Cartesian pass''s model')
        else
            call open_gpu_route(params%mlx, .true., nshare, route, budget, traffic)
        endif
        if( route%on_gpu() )then
            call session%new(status, message)
            if( status == 0 )then
                ! the cube is built on the card: its working set is fitted to the share where the route is chosen
                room = budget%room_bytes()
                call projector_volume_fit(params%box_crop, params%box_croppd, KBWINSZ, room, budget%largest_buffer(), &
                    &fit, need)
                status  = merge(0, 1, fit == PROJ_FIT_OK)
                message = projector_fit_refusal(fit, need, room)
            endif
            if( status == 0 ) call make_projector_device(KBWINSZ, KBALPHA, PROJECTOR_DEVICE_TILE_BYTES, &
                &budget%largest_buffer(), traffic, device, status, message)
            if( status /= 0 )then
                call session%kill
                call route%fall_back(message)
            endif
        endif
        if( route%refused() ) THROW_HARD(route%why())
        write(logfhandle,'(A)') '>>> REPROJECTION COMPUTE ROUTE '//route%describe()
        call budget%kill
        call route%kill
    end subroutine open_model_projector

    ! Logs what the model's device did and releases it and its memory on the GPU, then closes the model's session.
    subroutine close_model_projector( session, traffic, device )
        type(gpu_session),                    intent(inout) :: session
        type(gpu_traffic),                    intent(inout) :: traffic
        class(projector_device), allocatable, intent(inout) :: device
        if( allocated(device) )then
            write(logfhandle,'(A)') '>>> REPROJECTION DEVICE '//device%describe()
            call device%kill
            deallocate(device)
        endif
        call session%kill
        call traffic%kill
    end subroutine close_model_projector

    ! The distributed master's reprojection model on its own builder: the general toolbox is made at the first
    ! iteration (crop, directions and masks are fixed for one refine3D run), its volumes made again on later ones;
    ! the search toolbox, the band and the model every iteration. The first iteration reads the segments the model uses
    ! as the file holds them (the start reconstruction may have written them); the master then holds its project and
    ! writes the particle field before the workers start and at the end of every iteration.
    subroutine materialize_reprojection_model_master( self, params, cline, build, dev_peak, dev_cache )
        use simple_matcher_smpl_and_lplims, only: set_bp_range3D
        use simple_nu_filter_device,        only: NU_DEVICE_LABELS
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(cmdline),                  intent(inout) :: cline
        type(builder),                  intent(inout) :: build
        integer(int64),                 intent(out)   :: dev_peak, dev_cache
        class(projector_device), allocatable :: device
        type(gpu_traffic) :: before, after
        type(cmdline)     :: cline_ref
        cline_ref = cline
        call cline_ref%set('nthr', self%nthr_master)
        if( self%l_master_tbox )then
            ! the previous model's clean-up released the volumes the general toolbox makes
            call build%new_vols(params)
        else
            call build%spproj%read_non_data_segments(params%projfile)
            call build%spproj%read_segment('out',    params%projfile)
            call build%spproj%read_segment('optics', params%projfile)
            call build%spproj%read_segment(params%oritype, params%projfile)
            ! projinfo names this file, as a full read leaves it (a project copied from another directory names its
            ! source)
            call build%spproj%update_projinfo(params%projfile)
            call build%build_general_tbox(params, cline_ref, do3d=.true.)
            self%l_master_tbox = .true.
        endif
        call build%build_strategy3D_tbox(params)
        call set_bp_range3D(params, build, cline_ref)
        if( params%l_nonuniform_lpset .and. params%l_lpset .and. cline_ref%defined('lp') )then
            call cline%set('lp', params%lp)
        endif
        ! the pass the assembly opened, or a new one; closed after the model, before the parts start
        if( .not. allocated(self%gpu_pass) ) allocate(self%gpu_pass)
        ! the pass's record holds the assembly before it: the model's part is what is added from here, the look of
        ! a pass the model opens included
        before = self%gpu_pass%tally()
        call self%gpu_pass%open(params%mlx)
        ! the assembly's PCG device decides the master's route: where it cannot fit, the first model is the host's too
        ! (the lanes that assemble the states make their own)
        if( trim(params%volrec) == 'yes' .and. trim(params%refine) /= 'eval' )then
            if( lanes_assemble(self, params, cline) )then
                ! the lanes whose assemblies the card holds at once, from the node this pass looked at
                self%nassemble_at_once = self%gpu_pass%assemble_at_once(params%box_crop, &
                    &merge(NU_DEVICE_LABELS, 0, params%l_nonuniform), params%nstates)
            else
                call self%gpu_pass%expect_rec_device(OSMPL_PAD_FAC * params%box_crop)
            endif
        endif
        if( params%l_cart_refine )then
            call self%gpu_pass%lend_projector(params%box_crop, params%box_croppd, device, no_form='a Cartesian pass''s model')
        else
            call self%gpu_pass%lend_projector(params%box_crop, params%box_croppd, device)
        endif
        ! a device that was not made is an absent argument: the host's loop projects
        call materialize_reprojection_model_from_volumes(params, build, cline_ref, cleanup_pftc=.true., device=device, &
            &timings=self%bench%model)
        call self%gpu_pass%return_projector(device)
        after = self%gpu_pass%tally()
        self%bench%model_traffic = after%since(before)
        call self%gpu_pass%close(dev_peak, dev_cache)
        call cline_ref%kill
    end subroutine materialize_reprojection_model_master

    subroutine reset_refine3D_bench( bench )
        type(refine3D_bench_state), intent(inout) :: bench
        bench%t_init      = 0
        bench%t_model     = 0
        bench%t_sigma     = 0
        bench%t_sigma_prep = 0
        bench%t_prob      = 0
        bench%t_sched     = 0
        bench%t_assemble  = 0
        bench%t_tot       = 0
        bench%rt_init     = 0.
        bench%rt_model    = 0.
        bench%rt_sigma    = 0.
        bench%rt_sigma_prep = 0.
        bench%rt_prob     = 0.
        bench%rt_sched    = 0.
        bench%rt_assemble = 0.
        bench%rt_tot      = 0.
        bench%t_step        = 0
        bench%rt_wait       = 0.
        bench%rt_merge      = 0.
        bench%rt_states     = 0.
        bench%rt_heatmaps   = 0.
        bench%rt_volumes    = 0.
        bench%rt_exch_end   = 0.
        bench%rt_register   = 0.
        bench%rt_fsc_plot   = 0.
        bench%rt_resfields  = 0.
        bench%rt_conv       = 0.
        bench%rt_lp_refresh = 0.
        bench%rt_field      = 0.
        bench%rt_join       = 0.
        bench%model       = reproj_model_timings()
        bench%sigma2_nptcls  = 0
        bench%sigma2_nshells = 0
        bench%sigma2_nbytes  = 0_int64
        bench%sigma2_nrows_updated = 0
        bench%frac_srch      = -1.
        call bench%model_traffic%new
        if( allocated(bench%shc_nptcls) ) deallocate(bench%shc_nptcls, bench%shc_nfull, bench%shc_median, bench%shc_p90, &
            &bench%shc_scans)
    end subroutine reset_refine3D_bench

    ! Context of the sigma2 transaction for the strategy bench file: the committed store's
    ! dimensions and the active rows carrying the current sampling marker (updated this iteration)

    ! run: a distributed run's start, written with its first iteration, and its end, written with its last
    subroutine write_strategy_bench_report( params, bench, execution_mode, run )
        use simple_matcher_ptcl_io, only: write_mem_bench_context
        use simple_bench_io,        only: open_bench_report
        type(parameters),                   intent(in) :: params
        type(refine3D_bench_state),         intent(in) :: bench
        character(len=*),                   intent(in) :: execution_mode
        type(refine3D_run_bench), optional, intent(in) :: run
        character(len=:), allocatable :: label
        integer  :: fnr, state
        real(dp) :: rt_accounted
        if( .not. L_BENCH_GLOB ) return
        rt_accounted = 0.
        if( bench%rt_tot > TINY )then
            rt_accounted = 100. * (bench%rt_init + bench%rt_prob + bench%rt_sched + bench%rt_assemble + bench%rt_sigma +&
                &bench%rt_field + bench%rt_join) / bench%rt_tot
        endif
        call open_bench_report(fnr, 'REFINE3D_STRATEGY', iter=params%which_iter)
        write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
        write(fnr,'(a,a)')  'refine3D execution mode             : ', trim(execution_mode)
        write(fnr,'(a,a)')  'refine3D refine mode                : ', trim(params%refine)
        write(fnr,'(a,i0)') 'refine3D nspace                     : ', params%nspace
        write(fnr,'(a,i0)') 'refine3D nstates                    : ', params%nstates
        write(fnr,'(a,i0)') 'refine3D kfrom                      : ', params%kfromto(1)
        write(fnr,'(a,i0)') 'refine3D kto                        : ', params%kfromto(2)
        write(fnr,'(a,i0)') 'refine3D box_crop                   : ', params%box_crop
        write(fnr,'(a,i0)') 'refine3D startit                    : ', params%startit
        write(fnr,'(a,i0)') 'refine3D sigma2 store particles     : ', bench%sigma2_nptcls
        write(fnr,'(a,i0)') 'refine3D sigma2 store shells        : ', bench%sigma2_nshells
        write(fnr,'(a,i0)') 'refine3D sigma2 store bytes         : ', bench%sigma2_nbytes
        write(fnr,'(a,i0)') 'refine3D sigma2 rows updated        : ', bench%sigma2_nrows_updated
        if( bench%frac_srch >= 0. ) write(fnr,'(a,f0.3)') 'refine3D % search space scanned     : ', bench%frac_srch
        if( allocated(bench%shc_nptcls) )then
            do state = 1, size(bench%shc_nptcls)
                label = 'refine3D shc state '//int2str(state)
                write(fnr,'(a,i0)')   label//' searched particles: ', bench%shc_nptcls(state)
                write(fnr,'(a,f0.3)') label//' % scanned median: ',   bench%shc_median(state)
                write(fnr,'(a,f0.3)') label//' % scanned p90: ',      bench%shc_p90(state)
                write(fnr,'(a,i0)')   label//' full scans: ',         bench%shc_nfull(state)
                write(fnr,'(a,f0.3)') label//' scans summed: ',       bench%shc_scans(state)
            end do
        endif
        call bench%model_traffic%write_bench(fnr, 'refine3D model')
        call write_mem_bench_context(fnr, 'refine3D')
        write(fnr,'(a)') ''
        write(fnr,'(a)') '*** TIMINGS (s) ***'
        write(fnr,'(a,1x,f0.3)') 'refine3D strategy setup/init        :', bench%rt_init
        write(fnr,'(a,1x,f0.3)') 'refine3D reprojection model         :', bench%rt_model
        write(fnr,'(a,1x,f0.3)') 'refine3D sigma2 candidate prep      :', bench%rt_sigma_prep
        write(fnr,'(a,1x,f0.3)') 'refine3D sigma2 commit              :', bench%rt_sigma
        write(fnr,'(a,1x,f0.3)') 'refine3D sample draw                :', bench%rt_prob
        write(fnr,'(a,1x,f0.3)') 'refine3D matcher/scheduler          :', bench%rt_sched
        write(fnr,'(a,1x,f0.3)') 'refine3D assembly/postprocess       :', bench%rt_assemble
        if( trim(execution_mode) == 'distributed' )then
            write(fnr,'(a,1x,f0.3)') 'refine3D particle field write       :', bench%rt_field
            write(fnr,'(a,1x,f0.3)') 'refine3D map writer join            :', bench%rt_join
        endif
        write(fnr,'(a,1x,f0.3)') 'refine3D total time                 :', bench%rt_tot
        write(fnr,'(a,1x,f0.3)') 'refine3D % accounted for            :', rt_accounted
        write(fnr,'(a)') ''
        write(fnr,'(a)') '*** SPLIT TIMINGS (s) ***'
        write(fnr,'(a,1x,f0.3)') 'refine3D model setup                :', bench%model%setup
        write(fnr,'(a,1x,f0.3)') 'refine3D model read and filter      :', bench%model%read_filter
        write(fnr,'(a,1x,f0.3)') 'refine3D model pad and transform    :', bench%model%pad
        write(fnr,'(a,1x,f0.3)') 'refine3D model expand               :', bench%model%expand
        write(fnr,'(a,1x,f0.3)') 'refine3D model project              :', bench%model%project
        write(fnr,'(a,1x,f0.3)') 'refine3D model polar write          :', bench%model%polar_write
        write(fnr,'(a,1x,f0.3)') 'refine3D model Cartesian write      :', bench%model%cart_write
        if( trim(execution_mode) == 'distributed' )then
            write(fnr,'(a,1x,f0.3)') 'refine3D scheduler parts wait       :', bench%rt_wait
            write(fnr,'(a,1x,f0.3)') 'refine3D scheduler merges           :', bench%rt_merge
            write(fnr,'(a,1x,f0.3)') 'refine3D scheduler states write     :', bench%rt_states
            write(fnr,'(a,1x,f0.3)') 'refine3D scheduler heat maps        :', bench%rt_heatmaps
            write(fnr,'(a,1x,f0.3)') 'refine3D assembly volumes           :', bench%rt_volumes
            write(fnr,'(a,1x,f0.3)') 'refine3D assembly exchange finish   :', bench%rt_exch_end
            write(fnr,'(a,1x,f0.3)') 'refine3D assembly map registration  :', bench%rt_register
            write(fnr,'(a,1x,f0.3)') 'refine3D assembly FSC plot          :', bench%rt_fsc_plot
            write(fnr,'(a,1x,f0.3)') 'refine3D assembly resolution fields :', bench%rt_resfields
            write(fnr,'(a,1x,f0.3)') 'refine3D assembly convergence report:', bench%rt_conv
            write(fnr,'(a,1x,f0.3)') 'refine3D assembly matching limit    :', bench%rt_lp_refresh
        endif
        if( present(run) )then
            if( run%l_first )then
                write(fnr,'(a)') ''
                write(fnr,'(a)') '*** RUN START TIMINGS (s) ***'
                write(fnr,'(a,1x,f0.3)') 'refine3D run start parameters and project:', run%rt_params
                write(fnr,'(a,1x,f0.3)') 'refine3D run start plan and survey  :', run%rt_plan
                write(fnr,'(a,1x,f0.3)') 'refine3D run start partition        :', run%rt_cut
                write(fnr,'(a,1x,f0.3)') 'refine3D run start halves check     :', run%rt_halves
                write(fnr,'(a,1x,f0.3)') 'refine3D run start references       :', run%rt_refs
                write(fnr,'(a,1x,f0.3)') 'refine3D run start spherical start-up:', run%rt_sphere
                write(fnr,'(a,1x,i0)')   'refine3D run start spherical start-up rebuilt:', merge(1, 0, run%l_rebuilt)
                write(fnr,'(a,1x,f0.3)') 'refine3D run start total            :', run%rt_start
            endif
            if( run%l_last )then
                write(fnr,'(a)') ''
                write(fnr,'(a)') '*** RUN END TIMINGS (s) ***'
                write(fnr,'(a,1x,f0.3)') 'refine3D run end trailing store     :', run%rt_trail
                write(fnr,'(a,1x,f0.3)') 'refine3D run end assembly lanes close:', run%rt_close
                write(fnr,'(a,1x,f0.3)') 'refine3D run end project write      :', run%rt_write
                write(fnr,'(a,1x,f0.3)') 'refine3D run end lanes rest         :', run%rt_rest
                write(fnr,'(a,1x,f0.3)') 'refine3D run end total              :', run%rt_trail + run%rt_close + run%rt_write +&
                    &run%rt_rest
            endif
        endif
        call fclose(fnr)
    end subroutine write_strategy_bench_report

    ! the probabilistic assignment's state readout (more than one state drawn) on the convergence object, for the
    ! statistics file of this iteration's check_conv3D; from as many rows as the log line needs
    subroutine store_state_readout( conv, rec )
        use simple_eul_prob_tab_utils, only: prob_readout, PROB_NEFF_MIN_ROWS
        type(convergence),  intent(inout) :: conv
        type(prob_readout), intent(in)    :: rec
        real, allocatable :: share(:)
        integer :: s
        if( rec%states%nstates < 2 .or. rec%states%nrows < PROB_NEFF_MIN_ROWS ) return
        allocate(share(rec%states%nstates))
        do s = 1, rec%states%nstates
            share(s) = rec%states%unref_share(s)
        enddo
        call conv%set_state_readout(rec%states%neff_draw(), rec%states%neff_phys(), rec%states%mode_frac(), share)
        deallocate(share)
    end subroutine store_state_readout

    ! print_states=yes: every particle's state after this iteration (text), and what the search gave the iteration's
    ! sample (binary: the numbers of rows and columns as 4-byte integers, then POSE_RECORD_NCOLS 4-byte reals a row
    ! in particle order: project row, pind, state, updatecnt, eo, proj, inpl, e1 to e3, x, y, corr, dist, dist_inpl, frac)
    subroutine write_iteration_states( params, build )
        type(parameters), intent(in)    :: params
        type(builder),    intent(inout) :: build
        integer, allocatable :: rep_rows(:), smp_rows(:), rec_rows(:)
        real,    allocatable :: records(:,:)
        type(string) :: fname
        integer      :: fnr, iptcl, i
        if( params%print_states /= 'yes' ) return
        fname = 'states_iter'//int2str_pad(params%which_iter, 3)//'.txt'
        call fopen(fnr, file=fname, status='replace', action='write')
        write(fnr,'(a)') '# pind state updatecnt'
        do iptcl = 1, build%spproj_field%get_noris()
            write(fnr,'(i0,1x,i0,1x,i0)') build%spproj_field%get_int(iptcl, 'pind'), &
                &build%spproj_field%get_state(iptcl), &
                &build%spproj_field%get_updatecnt(iptcl)
        enddo
        call fclose(fnr)
        ! the rows of the latest sample
        call build%spproj_field%get_update_rows(rep_rows, smp_rows, rec_rows)
        allocate(records(POSE_RECORD_NCOLS,size(smp_rows)))
        do i = 1, size(smp_rows)
            iptcl = smp_rows(i)
            records(1:7,i)   = real([iptcl, build%spproj_field%get_int(iptcl, 'pind'), build%spproj_field%get_state(iptcl), &
                &build%spproj_field%get_updatecnt(iptcl), build%spproj_field%get_eo(iptcl), &
                &build%spproj_field%get_int(iptcl, 'proj'), build%spproj_field%get_int(iptcl, 'inpl')])
            records(8:10,i)  = build%spproj_field%get_euler(iptcl)
            records(11:12,i) = build%spproj_field%get_2Dshift(iptcl)
            records(13:16,i) = [build%spproj_field%get(iptcl, 'corr'), build%spproj_field%get(iptcl, 'dist'), &
                &build%spproj_field%get(iptcl, 'dist_inpl'), build%spproj_field%get(iptcl, 'frac')]
        enddo
        fname = 'poses_iter'//int2str_pad(params%which_iter, 3)//'.bin'
        call fopen(fnr, file=fname, status='replace', action='write', access='stream', form='unformatted')
        write(fnr) int(size(smp_rows), int32), int(POSE_RECORD_NCOLS, int32)
        write(fnr) records
        call fclose(fnr)
        deallocate(rep_rows, smp_rows, rec_rows, records)
        call fname%kill
    end subroutine write_iteration_states

    ! refine=shc: how much of the search space the particles of this iteration's sample scanned, by the state the
    ! search assigned, from the % of the active references each search evaluated (frac)
    subroutine collect_shc_coverage( params, build, bench )
        type(parameters),           intent(in)    :: params
        type(builder),              intent(inout) :: build
        type(refine3D_bench_state), intent(inout) :: bench
        integer, allocatable :: rep_rows(:), smp_rows(:), rec_rows(:)
        real,    allocatable :: fracs(:), fracs_state(:)
        integer, allocatable :: states(:)
        integer :: state, i, n
        if( .not. L_BENCH_GLOB ) return
        if( trim(params%refine) /= 'shc' ) return
        call build%spproj_field%get_update_rows(rep_rows, smp_rows, rec_rows)
        n = size(smp_rows)
        allocate(fracs(n), states(n))
        do i = 1, n
            fracs(i)  = build%spproj_field%get(smp_rows(i), 'frac')
            states(i) = build%spproj_field%get_state(smp_rows(i))
        end do
        allocate(bench%shc_nptcls(params%nstates), bench%shc_nfull(params%nstates), source=0)
        allocate(bench%shc_median(params%nstates), bench%shc_p90(params%nstates), source=0.)
        allocate(bench%shc_scans(params%nstates), source=0._dp)
        do state = 1, params%nstates
            fracs_state = pack(fracs, states == state)
            n = size(fracs_state)
            bench%shc_nptcls(state) = n
            if( n < 1 ) cycle
            call hpsort(fracs_state)
            ! the middle and the nearest rank at nine tenths of the sorted fractions
            bench%shc_median(state) = 0.5 * (fracs_state((n + 1) / 2) + fracs_state(n / 2 + 1))
            bench%shc_p90(state)    = fracs_state(max(1, ceiling(0.9 * real(n))))
            bench%shc_nfull(state)  = count(fracs_state >= SHC_FULL_SCAN_FRAC)
            bench%shc_scans(state)  = sum(real(fracs_state, dp)) / 100._dp
        end do
        deallocate(rep_rows, smp_rows, rec_rows, fracs, states)
    end subroutine collect_shc_coverage

    ! ======================================================================
    ! SHARED-MEMORY STRATEGY METHODS
    ! ======================================================================

    ! oritype=cls3D refines the class-average field: it must hold one entry per class average registered in out
    subroutine check_cls3D_field( params, build )
        type(parameters), intent(in) :: params
        type(builder),    intent(in) :: build
        type(string) :: errmsg
        if( trim(params%oritype) /= 'cls3D' ) return
        if( build%spproj%os_cls3D%get_noris() == params%nptcls ) return
        errmsg = 'refine3D oritype=cls3D: the cls3D field holds '//int2str(build%spproj%os_cls3D%get_noris())//&
            &' entries for '//int2str(params%nptcls)//' class averages in '//params%projfile%to_char()
        THROW_HARD(errmsg%to_char())
    end subroutine check_cls3D_field

    subroutine inmem_initialize(self, params, build, cline)
        use simple_matcher_smpl_and_lplims, only: adopt_run_seed
        use simple_eul_prob_tab_utils,      only: start_shift_state
        class(refine3D_inmem_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        integer :: startit
        logical :: l_proj_dirty
        ! Full in-memory toolbox build (required for refine3D_exec)
        call build%init_params_and_build_strategy3D_tbox(cline, params)
        self%requested_trs = params%trs
        self%requested_doshift = params%l_doshift
        ! Child command lines stay in the execution directory owned by this run.
        call cline%set('mkdir', 'no')
        call check_followup_request(params)
        call check_cls3D_field(params, build)
        ! startit
        startit = 1
        if( cline%defined('startit') ) startit = params%startit
        l_proj_dirty = .false.
        ! Some refine modes manage sampling/updatecnt internally
        if( params%l_prob_align_mode )then
            ! the sample and updatecnt are the master's draw's (sample_ptcls4prob3D)
        else if( trim(params%refine) == 'sigma' )then
            ! a residual-only sigma2 pass leaves the update history as it is
        else
            if( startit == 1 .and. .not. self%startup%preserves_history() )then
                call build%spproj_field%clean_entry('updatecnt', 'sampled')
                l_proj_dirty = .true.
            endif
        endif
        if( trim(params%continue) == 'yes' )then
            THROW_HARD('shared-memory implementation of refine3D does not support continue=yes')
        endif
        ! the run's seed of the keyed draws (the probabilistic routes), before any draw of the run
        if( params%l_prob_align_mode ) call adopt_run_seed(params, build)
        ! Input reference validation
        if( .not. file_exists(params%vols(1)) ) then
            THROW_HARD('shared-memory implementation of refine3D needs starting volume input')
        endif
        call invalidate_fresh_start_refs_from_volumes(params, cline, startit)
        ! the dynamic centring's state (shift_sigma > 0): a workflow's first run marks every particle as not yet
        ! centred (the sentinel), whatever the key's state in this run; a search about the stored poses, or
        ! keep_centring=yes (refine3D_auto on a native project), keeps the widths the workflow before left
        if( startit == 1 )then
            call start_shift_state(build%spproj_field, keeps_shift_state(params))
            l_proj_dirty = .true.
        endif
        ! STATE LABEL INIT, as the distributed master: a fresh multi-state start (the first
        ! iteration) on a project whose particles are all in one state draws uniform labels (none in
        ! a pass that searches no state). A later stage of a workflow, whose states may have emptied,
        ! continues from its labels as before
        if( params%nstates > 1 .and. startit == 1 .and. labels_may_change(params) .and. &
            &build%spproj_field%get_n('state') <= 1 )then
            call seed_multistate_startup_labels(build, params, cline)
            call assert_multistate_populations(build, params)
            l_proj_dirty = .true.
        endif
        ! Initial orientation parameters; a Cartesian pass continues from existing poses (C11)
        if( params%l_cart_refine ) call check_cont_seeds(build%spproj_field)
        if( build%spproj%is_virgin_field(params%oritype) )then
            if( trim(params%refine) == 'shift' ) THROW_HARD('refine=shift requires stored orientations')
            call build%spproj_field%rnd_oris
            l_proj_dirty = .true.
        endif
        if( l_proj_dirty ) call build%spproj%write_segment_inside(params%oritype)
        ! objfun=euclid initialisation
        self%l_sigma = sigma_update_enabled(params)
        if( self%l_sigma )then
            ! Ensure e/o partitioning prior to calc_pspec
            call ensure_field_halves(build%spproj, params%oritype, params%projfile)
            call ensure_canonical_sigma2(params, build, cline, startit)
        endif
        call ensure_spherical_startup(params,cline,build%spproj,params%box_crop,params%smpd_crop)
        ! Keep run-time counters consistent with the new high-level loop
        params%startit    = startit
        params%which_iter = params%startit
        if( .not.cline%defined('extr_iter') ) params%extr_iter = params%startit
        params%outfile    = 'algndoc'//METADATA_EXT
        call start_trail_store(self, params)
    end subroutine inmem_initialize

    ! an iteration's bench record starts: every phase reset, the timers of the whole and of its start running
    subroutine begin_iteration_bench( bench )
        type(refine3D_bench_state), intent(inout) :: bench
        if( .not. L_BENCH_GLOB ) return
        call reset_refine3D_bench(bench)
        bench%t_init = tic()
        bench%t_tot  = bench%t_init
    end subroutine begin_iteration_bench

    ! the parameters annealed over the iterations: the white-noise regularization and the map connectivity weight
    subroutine anneal_iteration_params( params )
        type(parameters), intent(inout) :: params
        if( params%l_noise_reg )then
            params%eps = inv_cos_decay(params%which_iter, params%maxits_glob, params%eps_bounds)
            write(logfhandle,'(A,1X,F12.3)') '>>> SNR, WHITE NOISE REGULARIZATION           ', params%eps
        endif
        if( params%l_lam_anneal )then
            params%lambda = cos_decay(params%which_iter, params%maxits_glob, params%lam_bounds)
            write(logfhandle,'(A,1X,F12.3)') '>>> LAMBDA, MAP CONNECTIVITY ANNEALING        ', params%lambda
        endif
    end subroutine anneal_iteration_params

    ! every state's heat map of the projection directions; a residual-only sigma pass owns no orientation artifacts
    subroutine write_projdir_heatmaps( params, build )
        type(parameters), intent(in)    :: params
        type(builder),    intent(inout) :: build
        integer :: state
        if( trim(params%refine) == 'sigma' ) return
        do state = 1, params%nstates
            call build%spproj_field%write_projdir_heatmap(state, params%nspace, refine3D_oris_heatmap_fname(state))
        enddo
    end subroutine write_projdir_heatmaps

    subroutine inmem_execute_iteration(self, params, build, cline, converged)
        use simple_strategy3D_matcher, only: refine3D_exec
        use simple_rnd,                only: seed_rnd
        use simple_eul_prob_tab_utils, only: prob_readout
        class(refine3D_inmem_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        logical,                        intent(out)   :: converged
        type(prob_readout) :: readout
        integer            :: iter, extr_iter
        logical            :: l_write_partial_recs, l_followup, l_force_full_first
        call begin_iteration_bench(self%bench)
        iter      = params%which_iter
        extr_iter = params%extr_iter
        l_force_full_first = self%startup%begin_iteration(params, cline)
        call self%conv%print_iteration(params%which_iter)
        ! Geometry and the authoritative project live for the command; model payloads live for a pass.
        ! Keep the shared-memory alignment phase's intrinsic random stream explicit.
        call seed_rnd
        !$ call omp_set_num_threads(params%nthr)
        nthr_glob = params%nthr
        ! The run's requested bounds are separate from convergence's next-step proposal.
        params%trs = self%requested_trs
        params%l_doshift = self%requested_doshift
        call build%new_vols(params)
        call build%build_strategy3D_tbox(params)
        params%outfile    = 'algndoc'//METADATA_EXT
        ! communicate iteration counters
        call cline%set('startit',    params%startit)
        call cline%set('which_iter', params%which_iter)
        call cline%set('extr_iter',  params%extr_iter)
        call anneal_iteration_params(params)
        if( L_BENCH_GLOB ) self%bench%t_model = tic()
        call materialize_reprojection_model(params, cline, build, self%bench%model, self%bench%model_traffic)
        if( L_BENCH_GLOB ) self%bench%rt_model = toc(self%bench%t_model)
        ! the probabilistic modes run their pipeline inside refine3D_exec on this project (the sample, the fill, the
        ! draws, the continuous pass); the matching low-pass limit the matcher starts from is the command line's, as it was
        ! when the pre-step ran on its own parameters
        if( L_BENCH_GLOB )then
            self%bench%rt_init = toc(self%bench%t_init)
            self%bench%t_prob  = tic()
        endif
        if( params%l_prob_align_mode )then
            if( cline%defined('lp') ) params%lp = cline%get_rarg('lp')
        endif
        if( L_BENCH_GLOB )then
            self%bench%rt_prob = toc(self%bench%t_prob)
            self%bench%t_sched = tic()
        endif
        ! main refinement step; its parts' raw contributions go to files, which this process reads back
        l_write_partial_recs = trim(params%volrec) .eq. 'yes'
        if( l_write_partial_recs ) call begin_rec_parts(params, self%rec_parts)
        if( self%l_sigma )then
            if( L_BENCH_GLOB ) self%bench%t_sigma_prep = tic()
            call prepare_canonical_sigma_update(params, build)
            if( L_BENCH_GLOB ) self%bench%rt_sigma_prep = toc(self%bench%t_sigma_prep)
        endif
        ! with the continuous pass (pose_cont=yes) one reconstruction per iteration comes from the refined
        ! poses: the discrete pass writes no partial reconstructions
        l_followup = continuous_pass_follows(params)
        call refine3D_exec(params, build, cline, params%which_iter, converged, l_write_partial_recs .and. .not. l_followup, &
            &readout=readout)
        call store_state_readout(self%conv, readout)
        call report_sigma2_anchor(params, build, params%kfromto)
        if( l_followup ) call run_inmem_followup(self, params, build, cline, iter, extr_iter, l_write_partial_recs, converged)
        if( l_write_partial_recs ) call self%rec_parts%seal()

        call write_iteration_states(params, build)
        call collect_shc_coverage(params, build, self%bench)
        if( L_BENCH_GLOB )then
            self%bench%rt_sched   = toc(self%bench%t_sched)
            self%bench%t_assemble = tic()
        endif
        call write_projdir_heatmaps(params, build)
        if( l_write_partial_recs ) call assemble_inmem_iteration(self, params, build, cline, iter)
        if( l_write_partial_recs ) call refresh_resolution_fields_from_fsc(params, build)
        converged = .false.
        select case(trim(params%refine))
            case('sigma')
                ! no convergence report for sigma-only updates
            case default
                converged = self%conv%check_conv3D(params, cline, build%spproj_field, params%msk)
                if( L_BENCH_GLOB ) self%bench%frac_srch = self%conv%get('frac_srch')
        end select
        ! after the report: under nonuniform_lpset the refresh replaces params%lp, the band this iteration matched
        if( l_write_partial_recs ) call refresh_matching_lp_from_project(params, build, cline, l_memory=.true.)
        if( L_BENCH_GLOB ) self%bench%rt_assemble = toc(self%bench%t_assemble)
        if( self%l_sigma )then
            if( canonical_sigma_commit_deferred(params, converged) )then
                write(logfhandle,'(A)') '>>> SIGMA2 UPDATE: deferring final canonical commit to the stage owner'
            else
                if( L_BENCH_GLOB ) self%bench%t_sigma = tic()
                call seed_rnd
                call commit_sigma2_exec(params, build, params%which_iter, params%nthr)
                if( L_BENCH_GLOB ) self%bench%rt_sigma = toc(self%bench%t_sigma)
            endif
            if( L_BENCH_GLOB ) call read_sigma2_bench_counts(build, self%bench%sigma2_nptcls, self%bench%sigma2_nshells,&
                &self%bench%sigma2_nbytes, self%bench%sigma2_nrows_updated)
        endif
        if( l_force_full_first ) call self%startup%finish_iteration(params, cline)
        if( L_BENCH_GLOB ) self%bench%rt_tot = toc(self%bench%t_tot)
    end subroutine inmem_execute_iteration

    ! The continuous follow-up pass (pose_cont=yes) on the poses and the sample the discrete pass committed to this
    ! project: refine=cont on its own parameters, which opens no new sigma2 transaction
    subroutine run_inmem_followup( self, params, build, cline, iter, extr_iter, l_write_partial_recs, converged )
        use simple_strategy3D_matcher, only: refine3D_exec
        use simple_rnd,                only: seed_rnd
        class(refine3D_inmem_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(in)    :: cline
        integer,                        intent(in)    :: iter, extr_iter
        logical,                        intent(in)    :: l_write_partial_recs
        logical,                        intent(inout) :: converged
        type(cmdline) :: cline_followup
        ! The continuous pass consumes the committed poses and sample on this same project.
        cline_followup = cline
        call cline_followup%set('refine',    'cont')
        call cline_followup%set('pose_cont', 'yes')
        call cline_followup%set('shift_sigma', 0.) ! the map does not run in the Cartesian pass
        if( .not. allocated(self%params_followup) )then
            allocate(self%params_followup)
            call self%params_followup%new(cline_followup)
        else
            call seed_rnd
        endif
        self%params_followup%which_iter    = iter
        self%params_followup%extr_iter     = extr_iter
        self%params_followup%outfile       = params%outfile
        self%params_followup%update_frac   = params%update_frac
        self%params_followup%l_update_frac = params%l_update_frac
        self%params_followup%l_trail_rec   = params%l_trail_rec
        self%params_followup%sigma2_weight = params%sigma2_weight
        call build%build_strategy3D_tbox(self%params_followup)
        ! no new sigma2 transaction: the continuous pass rewrites the discrete pass's ranges from them
        call refine3D_exec(self%params_followup, build, cline_followup, iter, converged, l_write_partial_recs)
        call cline_followup%kill
    end subroutine run_inmem_followup

    ! the shared-memory iteration's volumes, assembled by the PCG master, each state's curve plotted and its map adopted
    subroutine assemble_inmem_iteration( self, params, build, cline, iter )
        class(refine3D_inmem_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        integer,                        intent(in)    :: iter
        integer(timer_int_kind) :: t_recphase
        type(string)            :: volname
        integer                 :: state
        t_recphase = tic()
        call assemble_refine3D_rec(cline, params, build, self%rec_parts, trail_store=self%trail_store)
        call self%rec_parts%finish_pass()
        call report_rec_master_phase(params, t_recphase, params%nthr)
        if( trim(params%volrec) .eq. 'yes' )then
            do state = 1, params%nstates
                volname = refine3D_state_vol_fname(state)
                if( .not. file_exists(volname) ) cycle
                call plot_refine3D_state_fsc(params, state, iter)
                call adopt_refine3D_reference(params, cline, state, volname)
            end do
        endif
    end subroutine assemble_inmem_iteration

    subroutine inmem_finalize_iteration(self, params, build)
        class(refine3D_inmem_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(builder),                  intent(inout) :: build
        ! Publish the completed iteration; the next iteration consumes this same project in memory.
        if( trim(params%refine) /= 'sigma' ) call build%spproj%write_segment_inside(params%oritype)
        call write_strategy_bench_report(params, self%bench, 'shared-memory')
    end subroutine inmem_finalize_iteration

    subroutine inmem_finalize_run(self, params, build, cline)
        class(refine3D_inmem_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        integer, allocatable :: state_pops(:)
        type(string) :: fsc_file, vol, vol_iter
        integer      :: state
        call write_trail_store(self)
        ! report last iteration
        call cline%delete( 'startit' )
        call cline%set('endit', real(params%which_iter))
        ! update project with new orientations; a residual-only sigma2 pass
        ! (refine=sigma) has none: its sampling bookkeeping (updatecnt,
        ! sampled, cleared search statistics) is not an update and is not kept
        if( trim(params%refine) /= 'sigma' ) call build%spproj%write_segment_inside(params%oritype)
        call del_file(params%outfile)
        if( trim(params%volrec) .eq. 'yes' )then
            call get_state_pops(params, build, state_pops)
            do state = 1, params%nstates
                if( state_pops(state) == 0 )then
                    ! cleanup empty state
                    if( trim(params%oritype).eq.'cls3D' )then
                        call build%spproj%remove_entry_from_osout('vol_cavg', state)
                    else
                        call build%spproj%remove_entry_from_osout('vol', state)
                    endif
                    call build%spproj%remove_entry_from_osout('fsc', state)
                else
                    ! add state volume, fsc to os_out; a state that holds particles but was
                    ! never reconstructed has no map to register
                    fsc_file  = refine3D_fsc_fname(state)
                    vol       = refine3D_state_vol_fname(state)
                    if( file_exists(vol) .and. file_exists(fsc_file) )then
                        call build%spproj%add_fsc2os_out(fsc_file, state, params%box_crop)
                        vol_iter  = vol
                        if( trim(params%oritype).eq.'cls3D' )then
                            call build%spproj%add_vol2os_out(vol_iter, params%smpd_crop, state, 'vol_cavg')
                        else
                            call build%spproj%add_vol2os_out(vol_iter, params%smpd_crop, state, 'vol')
                        endif
                    endif
                endif
            end do
            call build%spproj%write_segment_inside('out')
        endif
        call simple_touch(JOB_FINISHED_FBODY)
        call fsc_file%kill
        call vol%kill
        call vol_iter%kill
    end subroutine inmem_finalize_run

    ! Per-state populations that decide whether a state's map is registered or carried forward: the
    ! hard labels, or with m_estimator=flex whether the state's frozen weights have applied mass (the
    ! states the reconstruction assembled); a weighted populated state reports its rounded effective
    ! sample size, at least 1
    subroutine get_state_pops( params, build, state_pops )
        use simple_state_weight_set, only: state_weight_set
        class(parameters),    intent(in)    :: params
        class(builder),       intent(inout) :: build
        integer, allocatable, intent(inout) :: state_pops(:)
        type(state_weight_set) :: wset
        integer                :: state
        if( allocated(state_pops) ) deallocate(state_pops)
        allocate(state_pops(params%nstates), source=0)
        if( params%l_m_estimator_flex )then
            call wset%new(build%spproj, build%spproj_field)
            if( wset%get_nstates() /= params%nstates ) THROW_HARD('state weight set and nstates disagree; get_state_pops')
            do state = 1, params%nstates
                if( wset%get_mass(state) > 0.d0 ) state_pops(state) = max(1, nint(wset%get_ess(state)))
            enddo
            call wset%kill
        else
            do state = 1, params%nstates
                state_pops(state) = build%spproj_field%get_pop(state, 'state')
            enddo
        endif
    end subroutine get_state_pops

    subroutine inmem_cleanup(self, params)
        class(refine3D_inmem_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        if( allocated(self%params_followup) ) deallocate(self%params_followup)
        call self%rec_parts%kill()
        call self%startup%kill
        call kill_trail_store(self)
    end subroutine inmem_cleanup

    ! the run's trailing chain is held from its first trailing assembly to finalize_run
    subroutine start_trail_store( self, params )
        class(refine3D_strategy), intent(inout) :: self
        class(parameters),        intent(in)    :: params
        call kill_trail_store(self)
        if( .not. params%l_trail_rec ) return
        allocate(self%trail_store)
        call self%trail_store%new(params%nstates)
    end subroutine start_trail_store

    ! the chain pairs the run holds, written as the iteration that last published each would have left it
    subroutine write_trail_store( self )
        class(refine3D_strategy), intent(inout) :: self
        if( allocated(self%trail_store) ) call self%trail_store%write
    end subroutine write_trail_store

    subroutine kill_trail_store( self )
        class(refine3D_strategy), intent(inout) :: self
        if( .not. allocated(self%trail_store) ) return
        call self%trail_store%kill
        deallocate(self%trail_store)
    end subroutine kill_trail_store

    ! ======================================================================
    ! DISTRIBUTED STRATEGY METHODS
    ! ======================================================================

    subroutine distr_initialize(self, params, build, cline)
        use simple_master_layout,           only: set_master_threads
        use simple_matcher_smpl_and_lplims, only: adopt_run_seed
        use simple_eul_prob_tab_utils,      only: start_shift_state
        use simple_resource_records,        only: write_resources_survey
        use simple_refine3D_demand,         only: looks_at_gpu
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        integer(timer_int_kind) :: t_start, t_step
        logical                 :: fall_over, l_survey_gpu
        self%run_bench = refine3D_run_bench()
        if( L_BENCH_GLOB )then
            t_start = tic()
            t_step  = t_start
        endif
        ! deal with #threads for the master process
        call set_master_threads(cline, 'REFINE3D', self%nthr_master)
        ! Local options / flags
        self%l_multistates = cline%defined('nstates')
        ! init project
        call build%init_params_and_build_spproj(cline, params)
        if( L_BENCH_GLOB )then
            self%run_bench%rt_params = toc(t_step)
            t_step = tic()
        endif
        ! a planned layout resolves the run's parts, units, threads and route before anything reads them
        if( params%nparts == 0 ) call apply_plan(self, params, build, cline)
        call check_followup_request(params)
        ! sanity check
        fall_over = .false.
        select case(trim(params%oritype))
            case('ptcl3D')
                fall_over = build%spproj%get_nptcls() == 0
            case('cls3D')
                fall_over = build%spproj%os_out%get_noris() == 0
            case DEFAULT
                write(logfhandle,*)'Unsupported ORITYPE; simple_refine3D_strategy :: distr_initialize'
        end select
        if( fall_over ) THROW_HARD('no particles found! refine3D distributed master')
        call check_cls3D_field(params, build)
        ! the node and the run's allowance, once, beside the iterations' records; with the GPU only where the plan
        ! looked at it (a layout of the command line never opens the device)
        l_survey_gpu = .false.
        if( allocated(self%plan) ) l_survey_gpu = looks_at_gpu(params)
        call write_resources_survey(params%ncpus, params%ngpus, l_survey_gpu)
        if( L_BENCH_GLOB ) self%run_bench%rt_plan = toc(t_step)
        ! the run's seed of the keyed draws (the probabilistic routes), before any part is scheduled: continue=yes
        ! reuses the recorded one
        if( params%l_prob_align_mode ) call adopt_run_seed(params, build)
        if( .not. self%l_multistates .and. params%nstates > 1 )then
            THROW_HARD('nstates > 1 but refine mode is single')
        endif
        ! final iteration with combined e/o
        self%l_combine_eo = .false.
        if( trim(params%combine_eo).eq.'yes' )then
            self%l_combine_eo = .true.
            call cline%set('combine_eo','no')
            params%combine_eo = 'no'
        endif
        ! set mkdir to no (to avoid nested directory structure in scheduled parts)
        call cline%set('mkdir', 'no')
        ! distributed environment: partitions balance the particles with state > 0
        if( L_BENCH_GLOB ) t_step = tic()
        call self%qenv%new(params, params%nparts, l_active=build%spproj_field%included())
        ! a planned layout's lanes take the parts
        if( allocated(self%plan) ) call self%qenv%qscripts%set_lanes(self%lanes)
        if( L_BENCH_GLOB ) self%run_bench%rt_cut = toc(t_step)
        ! prepare prototype command lines
        self%cline_rec3D = cline
        self%cline_commit_sigma2   = cline
        call strip_refine3D_search_only_args(self%cline_rec3D)
        call strip_refine3D_search_only_args(self%cline_commit_sigma2)
        call self%cline_rec3D%set('sphere_fsc','yes')
        call self%cline_rec3D%set( 'prg', 'reconstruct3D' )
        call self%cline_commit_sigma2%set(   'prg', 'commit_sigma2' )
        ! E/O PARTITIONING (required for consistent e/o reconstructions)
        if( L_BENCH_GLOB ) t_step = tic()
        call ensure_field_halves(build%spproj, params%oritype, params%projfile)
        if( L_BENCH_GLOB )then
            self%run_bench%rt_halves = toc(t_step)
            t_step = tic()
        endif
        ! CONTINUE / STARTUP
        if( params%continue .eq. 'yes' )then
            call continue_distr_refinement(params, build, cline)
        else
            call start_distr_refinement(self, params, build, cline)
        endif
        ! the dynamic centring's state (shift_sigma > 0): a workflow's first run marks every particle as not yet
        ! centred (the sentinel), which the workers read from the project; a search about the stored poses, or
        ! keep_centring=yes, keeps the widths the workflow before left
        if( params%startit == 1 )then
            call start_shift_state(build%spproj_field, keeps_shift_state(params))
            call build%spproj%write_segment_inside(params%oritype)
        endif
        if( L_BENCH_GLOB )then
            self%run_bench%rt_refs = toc(t_step)
            t_step = tic()
        endif
        call ensure_spherical_startup(params,cline,build%spproj,params%box_crop,params%smpd_crop,&
            &rebuilt=self%run_bench%l_rebuilt)
        if( L_BENCH_GLOB ) self%run_bench%rt_sphere = toc(t_step)
        ! prepare job description
        call cline%gen_job_descr(self%job_descr)
        call self%job_descr%set('prg', 'refine3D')
        ! one route for every part, decided here: a part receives yes or no, never auto
        if( allocated(self%plan) )then
            call self%job_descr%set('mlx', parts_mlx_key(params%mlx, planned_gpu=self%plan%on_gpu()))
        else
            call self%job_descr%set('mlx', parts_mlx_key(params%mlx))
        endif
        ! Keep consistent iteration counters
        if( .not.cline%defined('extr_iter') ) params%extr_iter = params%startit
        call start_trail_store(self, params)
        if( L_BENCH_GLOB ) self%run_bench%rt_start = toc(t_start)
        self%run_bench%l_first = .true.
    end subroutine distr_initialize

    ! continue=yes: the previous round's volumes are the references; from another directory its curves and trailing
    ! chains are carried over, in this one a missing chain is re-seeded; the canonical sigma2 state is ensured
    subroutine continue_distr_refinement( params, build, cline )
        type(parameters), intent(inout) :: params
        type(builder),    intent(inout) :: build
        type(cmdline),    intent(inout) :: cline
        type(string)     :: prev_refine_path, fname_vol, vol, fsc_file, chain_files(2), manifest
        real             :: smpd
        integer          :: state, box
        character(len=8) :: recorded
        ! Continuing from previous refinement round
        do state=1,params%nstates
            vol = 'vol' // int2str(state)
            if( trim(params%oritype).eq.'cls3D' )then
                call build%spproj%get_vol('vol_cavg', state, fname_vol, smpd, box)
            else
                call build%spproj%get_vol('vol', state, fname_vol, smpd, box)
            endif
            call cline%set(vol%to_char(), fname_vol)
            params%vols(state) = fname_vol
        end do
        prev_refine_path = get_fpath(fname_vol)
        if( simple_abspath(prev_refine_path,check_exists=.false.) .eq. CWD_GLOB )then
            do state=1,params%nstates
                fsc_file  = refine3D_fsc_fname(state)
                if( params%oritype == 'ptcl3D' ) cycle
                if( .not.file_exists(fsc_file)) THROW_HARD('Missing file: '//fsc_file%to_char())
            end do
            if( params%l_trail_rec )then
                do state = 1, params%nstates
                    chain_files(1) = refine3D_rec_trail_accum_fname(state, 'even')
                    chain_files(2) = refine3D_rec_trail_accum_fname(state, 'odd')
                    ! a run that ended before writing its chain left none, or no manifest: re-seeded from the first sample
                    manifest = refine3D_rec_trail_manifest_fname(state)
                    if( .not. file_exists(chain_files(1)) .or. .not. file_exists(chain_files(2)) .or. &
                        &.not. file_exists(manifest) )then
                        write(logfhandle,'(A)') log_item('PCG TRAIL', 'state '//int2str(state)//&
                            &', no complete trailing chain to continue from; it is re-seeded')
                    endif
                    call chain_files(1)%kill
                    call chain_files(2)%kill
                enddo
            endif
        else
            ! carry over FSCs
            do state=1,params%nstates
                fsc_file  = refine3D_fsc_fname(state)
                if( params%oritype == 'ptcl3D' )then
                    call del_file(fsc_file//'.sphere')
                    if( .not. spherical_fsc_valid(prev_refine_path//fsc_file,state,params%box_crop, &
                        &params%smpd_crop,params%mskdiam,params%msk_crop,fsc_mask=recorded) ) cycle
                    ! a measurement on another mask convention is not continued
                    if( .not. fsc_conventions_match(recorded, iteration_fsc_convention(params%l_envfsc, &
                        &params%automsk), .false.) ) cycle
                    call simple_copy_file(prev_refine_path//fsc_file//'.sphere',fsc_file//'.sphere')
                endif
                call simple_copy_file(prev_refine_path//fsc_file, fsc_file)
            end do
            ! carry over the trailing accumulator chains when present, so a
            ! continued run keeps its trailed statistics instead of
            ! re-seeding from the previous halfmaps
            if( params%l_trail_rec ) call carry_over_trail_rec_chains(params, prev_refine_path)
        endif
        if( sigma_update_enabled(params) )then
            call ensure_canonical_sigma2(params, build, cline, params%startit)
        endif
        call prev_refine_path%kill
        call fname_vol%kill
        call vol%kill
        call fsc_file%kill
    end subroutine continue_distr_refinement

    ! A fresh start: the multi-state labels, the canonical sigma2 state, random orientations on a virgin field and the
    ! start reconstructions where the command line gives no volume
    subroutine start_distr_refinement( self, params, build, cline )
        use simple_rec3D_strategy, only: run_rec3D
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        type(cmdline) :: cline_tmp
        type(string)  :: vol
        integer       :: state
        logical       :: vol_defined
        ! STATE LABEL INIT at a fresh multi-state start (the first iteration; none in a pass that searches no state),
        ! as the shared-memory strategy: a later stage or pass, whose states may have emptied, continues from its labels
        if( self%l_multistates .and. params%startit == 1 .and. labels_may_change(params) )then
            call seed_multistate_startup_labels(build, params, cline)
            call assert_multistate_populations(build, params)
            call build%spproj%write_segment_inside(params%oritype)
        endif
        ! Base objfun=cc never reads sigmas. Wrapper-owned external-reference
        ! transitions bootstrap before entering this strategy.
        if( sigma_update_enabled(params) )then
            call ensure_canonical_sigma2(params, build, cline, params%startit)
        endif
        ! check if we have input volume(s) and/or 3D orientations
        vol_defined = .true.
        do state = 1,params%nstates
            if( .not. cline%defined('vol'//int2str(state)) ) vol_defined = .false.
        enddo
        ! a Cartesian pass continues from existing poses (C11)
        if( params%l_cart_refine ) call check_cont_seeds(build%spproj_field)
        if( build%spproj%is_virgin_field(params%oritype) )then
            if( trim(params%refine) == 'shift' ) THROW_HARD('refine=shift requires stored orientations')
            call build%spproj_field%rnd_oris
            call build%spproj%write_segment_inside(params%oritype)
        endif
        if( .not. build%spproj_field%isthere('proj') )then
            call build%spproj_field%set_projs(build%eulspace)
            call build%spproj%write_segment_inside(params%oritype)
        endif
        if( .not. vol_defined )then
            ! reconstructions needed
            cline_tmp = self%cline_rec3D
            call cline_tmp%delete('trail_rec')
            if( params%l_trail_rec .and. params%cc_objfun == OBJFUN_CC ) call cline_tmp%set('trail_seed', 'yes')
            call cline_tmp%delete('objfun')
            call cline_tmp%set('objfun', 'cc')
            call run_rec3D( cline_tmp )
            do state = 1,params%nstates
                ! rename volumes and update cline/params
                call simple_rename(refine3D_state_vol_fname(state), refine3D_startvol_fname(state))
                call rename_support_provenance(refine3D_state_vol_fname(state), refine3D_startvol_fname(state))
                params%vols(state) = refine3D_startvol_fname(state)
                vol = 'vol'//int2str(state)
                call cline%set(vol%to_char(), params%vols(state))
                ! keep unfiltered copies
                call simple_copy_file(refine3D_state_halfvol_fname(state, 'even'), &
                    &refine3D_startvol_half_fname(state, 'even', unfil=.true.))
                call simple_rename(refine3D_state_halfvol_fname(state, 'even'), &
                    &refine3D_startvol_half_fname(state, 'even'))
                call simple_copy_file(refine3D_state_halfvol_fname(state, 'odd'), &
                    &refine3D_startvol_half_fname(state, 'odd', unfil=.true.))
                call simple_rename(refine3D_state_halfvol_fname(state, 'odd'), &
                    &refine3D_startvol_half_fname(state, 'odd'))
            enddo
            call remove_ref_section_files
            vol_defined = .true.
        endif
        call invalidate_fresh_start_refs_from_volumes(params, cline, params%startit)
        ! euclid first-sigmas
        if( sigma_update_enabled(params) )then
            call self%cline_commit_sigma2%set('nthr', self%nthr_master)
        endif
        call vol%kill
    end subroutine start_distr_refinement

    ! a planned layout (nparts=0): the plan on this node under the caps sets the run's parts, units (one per lane),
    ! the lanes' threads (nthr where given) and the route of its mlx key on params and on the command line the parts
    ! and children inherit; the master takes every core of the allowance: it computes only while no lane does
    subroutine apply_plan( self, params, build, cline )
        use simple_refine3D_demand,  only: plan_refine3D
        use simple_resource_records, only: write_resources_plan
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(in)    :: build
        class(cmdline),                 intent(inout) :: cline
        character(len=:), allocatable :: why
        allocate(self%plan)
        ! the plan charges its lanes a state's assembly where they may make one: several states, none selected, on
        ! lanes that are resident (no script=yes); an iteration's handshake can still leave the assembly to the master
        call plan_refine3D(params, build%spproj_field%count_state_gt_zero(), params%nstates > 1 .and. &
            &.not. params%l_state_defined .and. trim(params%script) /= 'yes', self%plan)
        if( .not. self%plan%fits() )then
            why = self%plan%why_not()
            THROW_HARD(why)
        endif
        params%nparts  = self%plan%parts()
        params%ncunits = self%plan%lanes()
        params%numlen  = len(int2str(params%nparts))
        params%nthr    = self%plan%lane_threads()
        ! the team decided here is the thread count from now on
        params%l_nthr_absent = .false.
        ! a plan without a GPU lane is the CPU route for the master and its children too; the parts' key is set with
        ! their job description
        if( .not. self%plan%on_gpu() ) params%mlx = 'no'
        call cline%set('nparts',  params%nparts)
        call cline%set('ncunits', params%ncunits)
        call cline%set('nthr',    params%nthr)
        call cline%set('mlx',     trim(params%mlx))
        self%nthr_master = self%plan%master_threads()
        !$ call omp_set_num_threads(self%nthr_master)
        nthr_glob = self%nthr_master
        allocate(self%lanes)
        call self%plan%fill_lanes(self%lanes)
        ! the master's device steps keep the cache the plan leaves them
        if( .not. allocated(self%gpu_pass) ) allocate(self%gpu_pass)
        call self%gpu_pass%cap_cache(self%plan%master_cache_bytes())
        write(logfhandle,'(A)') log_item('RESOURCES', self%plan%describe())
        call write_resources_plan(params%startit, self%plan%describe(), self%plan%master_threads())
    end subroutine apply_plan

    ! the lanes of an iteration: as many as its demands fit in the node's headroom now, never more than at the
    ! start, their particle stores holding what the room leaves; where one lane with an empty store does not fit, the
    ! run stops with the estimates, the headroom and the largest term
    subroutine admit_lanes( self, params, build )
        use simple_refine3D_demand, only: admit_refine3D
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(builder),                  intent(in)    :: build
        character(len=:), allocatable :: why
        if( admit_refine3D(params, build%spproj_field%count_state_gt_zero(), self%plan, self%plan%assembling() > 0, &
            &why) < 1 )then
            THROW_HARD(why)
        endif
    end subroutine admit_lanes

    ! iteration iter's admitted lanes, beside the exchange the plan holds, into the lane table the parts read their
    ! share from; the plan logged and recorded
    subroutine fill_planned_lanes( self, iter )
        use simple_resource_records, only: write_resources_plan
        class(refine3D_distr_strategy), intent(inout) :: self
        integer,                        intent(in)    :: iter
        call self%plan%fill_lanes(self%lanes)
        ! the master's device steps keep the cache the plan leaves them
        if( .not. allocated(self%gpu_pass) ) allocate(self%gpu_pass)
        call self%gpu_pass%cap_cache(self%plan%master_cache_bytes())
        write(logfhandle,'(A)') log_item('RESOURCES', self%plan%describe())
        call write_resources_plan(iter, self%plan%describe(), self%plan%master_threads())
    end subroutine fill_planned_lanes

    ! The iteration's pass of the parts' raw contributions, after the admission: in shared memory where the parts run on
    ! resident lanes, the run repeats the pass (more than one iteration) and its backing fits the room beside the lanes
    ! and the master, or the pool holds it from an earlier pass; on files otherwise, under the parts' raw names
    subroutine begin_iteration_parts( self, params, build )
        use simple_refine3D_demand, only: refine3D_exchange_room
        use simple_resource_plan,   only: choose_exchange_carrier
        use simple_shared_memory,   only: shared_memory
        use simple_rec3D_exec,      only: rec_parts_bytes
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(builder),                  intent(in)    :: build
        type(shared_memory), pointer :: backing
        call choose_exchange_carrier(self%qenv, rec_parts_bytes(params), refine3D_exchange_room(params, &
            &build%spproj_field%count_state_gt_zero(), self%plan), params%maxits > 1, backing, self%plan)
        call begin_rec_parts(params, self%rec_parts, backing)
    end subroutine begin_iteration_parts

    ! whether the iteration's parts publish raw contributions that its master assembles
    pure logical function iteration_reconstructs( params )
        class(parameters), intent(in) :: params
        iteration_reconstructs = trim(params%volrec) == 'yes' .and. trim(params%refine) /= 'eval'
    end function iteration_reconstructs

    ! The canonical sigma2 state at refinement entry, through the one rebuild entry; a rebuild
    ! registers the state in the project file, so projinfo is re-read
    subroutine ensure_canonical_sigma2(params, build, cline, iter)
        use simple_sigma2_bootstrap, only: ensure_sigma2_for_iteration
        type(parameters), intent(in)    :: params
        type(builder),    intent(inout) :: build
        type(cmdline),    intent(in)    :: cline
        integer,          intent(in)    :: iter
        logical :: l_rebuilt
        if( trim(params%oritype) /= 'ptcl3D' ) &
            &THROW_HARD('canonical sigma2 currently requires oritype=ptcl3D')
        call ensure_sigma2_for_iteration(cline, params%projfile, params%oritype, iter, params%box, params%smpd, &
            &'SIGMA2 INIT', l_rebuilt)
        if( l_rebuilt )then
            call build%spproj%read_segment('projinfo', params%projfile)
        else
            write(logfhandle,'(A)') '>>> SIGMA2 INIT: reusing committed canonical state'
        endif
        call prepare_canonical_sigma_anchor(params, build)
    end subroutine ensure_canonical_sigma2

    subroutine distr_execute_iteration(self, params, build, cline, converged)
        use simple_memory_monitor,   only: mem_report, mem_monitor_is_enabled, memory_sample, mem_span_begin, mem_span_end
        use simple_resource_records, only: measured_kind
        use simple_node,             only: host_bytes_held
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        logical,                        intent(out)   :: converged
        type(string)        :: str
        integer             :: iter
        logical             :: l_followup, l_force_full_first
        type(memory_sample) :: smp, iter_span
        integer(int64)      :: iter_peak, iter_held
        integer(int64)      :: dev_peak, dev_cache
        logical, allocatable :: l_sample(:)
        call begin_iteration_bench(self%bench)
        iter     = params%which_iter
        l_force_full_first = self%startup%begin_iteration(params, cline)
        if( l_force_full_first ) call self%job_descr%set('update_frac', real2str(params%update_frac))
        call self%conv%print_iteration(iter)
        call anneal_iteration_params(params)
        if( L_BENCH_GLOB ) self%bench%t_model = tic()
        if( mem_monitor_is_enabled() ) call mem_report('iter.'//int2str(iter)//'.reprojection.begin', boundary=.true.)
        iter_peak = -1_int64
        iter_held = host_bytes_held()
        call mem_span_begin
        call materialize_reprojection_model_master(self, params, cline, build, dev_peak, dev_cache)
        if( L_BENCH_GLOB ) self%bench%rt_model = toc(self%bench%t_model)
        call mem_report('reprojection.end.sample.begin', boundary=.true., sample=smp)
        iter_peak = max(iter_peak, smp%interval)
        ! the iteration's sample
        if( L_BENCH_GLOB )then
            self%bench%rt_init = toc(self%bench%t_init)
            self%bench%t_prob  = tic()
        endif
        call draw_iteration_sample(params, build, cline, l_sample)
        ! the parts are cut again over the sample: each searches an even share of it, its ranges fixed for the iteration
        if( allocated(l_sample) ) call self%qenv%cut_parts(l_sample)
        call mem_report('sample.end', boundary=.true., sample=smp)
        iter_peak = max(iter_peak, smp%interval)
        if( L_BENCH_GLOB )then
            self%bench%rt_prob = toc(self%bench%t_prob)
            self%bench%t_sched = tic()
        endif
        call update_iteration_job_descr(self, params, cline, iter)
        ! a planned layout admits the lanes this iteration's demands fit in the headroom now; the carrier of the parts'
        ! raw contributions follows the admission, and the lanes' shares follow both
        if( allocated(self%plan) ) call admit_lanes(self, params, build)
        if( iteration_reconstructs(params) ) call begin_iteration_parts(self, params, build)
        if( allocated(self%plan) ) call fill_planned_lanes(self, iter)
        if( sigma_update_enabled(params) )then
            if( L_BENCH_GLOB ) self%bench%t_sigma_prep = tic()
            call mem_report('sigma.prepare.begin', boundary=.true., sample=smp)
            iter_peak = max(iter_peak, smp%interval)
            call prepare_canonical_sigma_update(params, build)
            call mem_report('sigma.prepare.end', boundary=.true., sample=smp)
            iter_peak = max(iter_peak, smp%interval)
            if( L_BENCH_GLOB ) self%bench%rt_sigma_prep = toc(self%bench%t_sigma_prep)
        endif
        ! schedule distributed jobs; with the continuous pass (pose_cont=yes) one reconstruction per
        ! iteration comes from the refined poses, so the discrete pass writes no partial
        ! reconstructions
        l_followup     = continuous_pass_follows(params)
        call run_iteration_parts(self, params, build, l_followup, smp, iter_peak)
        if( L_BENCH_GLOB ) self%bench%t_step = tic()
        call write_projdir_heatmaps(params, build)
        if( L_BENCH_GLOB ) self%bench%rt_heatmaps = toc(self%bench%t_step)
        call mem_report('merge.end', boundary=.true., sample=smp)
        iter_peak = max(iter_peak, smp%interval)
        ! assemble volumes, postprocess, automask
        if( L_BENCH_GLOB )then
            self%bench%rt_sched   = toc(self%bench%t_sched)
            self%bench%t_assemble = tic()
        endif
        call assemble_distr_iteration(self, params, build, cline, iter, smp, iter_peak, dev_peak, dev_cache)
        ! convergence
        ! For strict same-iteration metrics, evaluate convergence after assembly
        ! and refresh the FSC-derived resolution fields in the active table.
        converged = .false.
        select case(trim(params%refine))
            case('eval')
                ! nothing
            case('sigma')
                ! no convergence report for a residual-only pass: it merges
                ! no alignment documents, so the master's field would be
                ! reported against itself (stale sampled flags, zero pose update)
            case DEFAULT
                if( L_BENCH_GLOB ) self%bench%t_step = tic()
                if( trim(params%volrec).eq.'yes' ) call refresh_resolution_fields_from_fsc(params, build)
                if( L_BENCH_GLOB )then
                    self%bench%rt_resfields = toc(self%bench%t_step)
                    self%bench%t_step       = tic()
                endif
                converged = self%conv%check_conv3D(params, cline, build%spproj_field, params%msk)
                if( L_BENCH_GLOB )then
                    self%bench%rt_conv   = toc(self%bench%t_step)
                    self%bench%frac_srch = self%conv%get('frac_srch')
                endif
                converged = converged .and. (iter >= params%startit + 2)
        end select
        ! after the report: under nonuniform_lpset the refresh replaces params%lp, the band this iteration matched
        if( trim(params%volrec).eq.'yes' )then
            if( L_BENCH_GLOB ) self%bench%t_step = tic()
            call refresh_matching_lp_from_project(params, build, cline, l_memory=.true.)
            if( params%l_nonuniform_lpset .and. params%l_lpset ) call self%job_descr%set('lp', real2str(params%lp))
            if( L_BENCH_GLOB ) self%bench%rt_lp_refresh = toc(self%bench%t_step)
        endif
        ! Force termination at requested number of iterations (maxits is run-length)
        if( (iter - params%startit + 1) >= params%maxits ) converged = .true.
        if( L_BENCH_GLOB ) self%bench%rt_assemble = toc(self%bench%t_assemble)
        ! combine even/odd final iteration
        if( self%l_combine_eo .and. converged ) call begin_combined_eo_iteration(self, params, cline, iter, converged)
        call commit_iteration_sigma2(self, params, build, converged, smp, iter_peak)
        ! iteration-dependent updates
        if( params%l_doshift .and. .not.self%job_descr%isthere('trs') )then
            str = real2str(params%trs)
            call self%job_descr%set( 'trs', str )
            call cline%set( 'trs', params%trs )
        endif
        call str%kill
        ! the iteration's particle field, once (its out segment went to the file before postprocessing)
        if( L_BENCH_GLOB ) self%bench%t_step = tic()
        call build%spproj%write_segment_inside(params%oritype)
        if( L_BENCH_GLOB ) self%bench%rt_field = toc(self%bench%t_step)
        if( l_force_full_first )then
            call self%startup%finish_iteration(params, cline)
            call self%job_descr%set('update_frac', real2str(params%update_frac))
        endif
        call mem_report('iteration.end', boundary=.true., sample=smp)
        iter_peak = max(iter_peak, smp%interval)
        iter_span = mem_span_end()
        ! the iteration's interval peak where the system keeps one (Linux), else the largest of the monitor's phases
        if( iter_span%kind /= 0 )then
            call write_master_resources(params, self%l_lanes_assembled, iter_held, iter_span%interval, &
                &measured_kind(iter_span, .false.), dev_peak, dev_cache)
        else
            call write_master_resources(params, self%l_lanes_assembled, iter_held, iter_peak, measured_kind(smp, .false.), &
                &dev_peak, dev_cache)
        endif
        if( L_BENCH_GLOB ) self%bench%rt_tot = toc(self%bench%t_tot)
        ! a converged iteration is the run's last: its record waits for the run's end
        self%run_bench%l_last = converged
    end subroutine distr_execute_iteration

    ! The iteration's sample, drawn by the master in its particle field and written before any part is scheduled: keyed
    ! in the probabilistic modes, one fractional-update sample otherwise, else the field as the model left it
    ! l_sample: in the probabilistic modes the sample's rows with a state, as the parts reproduce it; else unallocated
    subroutine draw_iteration_sample( params, build, cline, l_sample )
        use simple_eul_prob_tab_utils,      only: prob_insert_cone, insert_cone_from_fsc
        use simple_matcher_smpl_and_lplims, only: sample_ptcls4iter3D, master_draws_sample3D, sample_ptcls4prob3D
        type(parameters),     intent(inout) :: params
        type(builder),        intent(inout) :: build
        type(cmdline),        intent(inout) :: cline
        logical, allocatable, intent(out)   :: l_sample(:)
        logical, allocatable :: l_drawn(:)
        integer, allocatable :: pinds_smpl(:)
        type(prob_insert_cone) :: insert_cone
        real                   :: lp_cone
        integer                :: nptcls_smpl
        if( params%l_prob_align_mode )then
            ! the probabilistic modes: the master draws the iteration's sample (keyed) in its particle field and
            ! prints the disk set; the parts reproduce their share and run the pipeline (one scheduling phase)
            call sample_ptcls4prob3D(params, build, nptcls_smpl, pinds_smpl)
            call build%spproj%write_segment_inside(params%oritype)
            if( allocated(pinds_smpl) ) deallocate(pinds_smpl)
            call build%spproj_field%sample4update_reprod([1,params%nptcls], nptcls_smpl, pinds_smpl, allow_empty=.true.)
            if( nptcls_smpl > 0 )then
                allocate(l_drawn(params%nptcls), source=.false.)
                l_drawn(pinds_smpl(:nptcls_smpl)) = .true.
                l_sample = build%spproj_field%included()
                l_sample = l_sample .and. l_drawn
            endif
            if( allocated(pinds_smpl) ) deallocate(pinds_smpl)
            if( params%topk > 1 .and. .not. params%l_cont_view )then
                ! the weighted insertion's cone of the iteration, reported here: the parts open the same cone from
                ! the same FSC files, bounded by the command line's limit, into logs the next schedule wipes; the
                ! continuous view solve inserts one pose and opens none
                lp_cone = 0.
                if( cline%defined('lp') ) lp_cone = cline%get_rarg('lp')
                insert_cone = insert_cone_from_fsc(params, lp_cone)
                call insert_cone%kill
            endif
        else if( master_draws_sample3D(params) )then
            ! one fractional-update sample over the whole project; the workers reproduce it
            call sample_ptcls4iter3D(params, build, [1,params%nptcls], nptcls_smpl, pinds_smpl)
            call build%spproj%write_segment_inside(params%oritype)
            if( allocated(pinds_smpl) ) deallocate(pinds_smpl)
        else
            ! the particle field the workers read, as the model left it
            call build%spproj%write_segment_inside(params%oritype)
        endif
    end subroutine draw_iteration_sample

    ! the parts' job description and the command line take the iteration's counters and what the draws and the band need
    subroutine update_iteration_job_descr( self, params, cline, iter )
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(cmdline),                  intent(inout) :: cline
        integer,                        intent(in)    :: iter
        call self%job_descr%set( 'which_iter', int2str(iter))
        call cline%set(          'which_iter', iter)
        call self%job_descr%set( 'extr_iter',  int2str(params%extr_iter))
        call cline%set(          'extr_iter',  params%extr_iter)
        call self%job_descr%set( 'startit',    int2str(params%startit))
        call cline%set(          'startit',    params%startit)
        if( params%l_prob_align_mode ) call self%job_descr%set('prob_beta', real2str(params%prob_beta))
        if( params%sigma2_anneal == 'yes' ) &
            &call self%job_descr%set('sigma2_weight', real2str(params%sigma2_weight))
        if( params%l_nonuniform_lpset .and. params%l_lpset ) call self%job_descr%set('lp', real2str(params%lp))
    end subroutine update_iteration_job_descr

    ! The parts' pass and what the master merges of it: the readout records, the alignment documents, the continuous
    ! follow-up pass where one follows, the iteration's state and pose records; smp, iter_peak: the memory phases
    subroutine run_iteration_parts( self, params, build, l_followup, smp, iter_peak )
        use simple_memory_monitor,     only: mem_report, memory_sample
        use simple_eul_prob_tab_utils, only: merge_prob_readouts, prob_readout
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        logical,                        intent(in)    :: l_followup
        type(memory_sample),            intent(inout) :: smp
        integer(int64),                 intent(inout) :: iter_peak
        type(chash)        :: job_descr_pass
        type(prob_readout) :: readout
        job_descr_pass = self%job_descr
        if( l_followup ) call job_descr_pass%set('volrec', 'no')
        call mem_report('wait.begin', boundary=.true., sample=smp)
        iter_peak = max(iter_peak, smp%interval)
        if( L_BENCH_GLOB ) self%bench%t_step = tic()
        ! the parts' raw contributions come from the pass that reconstructs: the continuous follow-up where one follows
        if( l_followup )then
            call self%qenv%gen_scripts_and_schedule_jobs( job_descr_pass, algnfbody=string(ALGN_FBODY), extra_params=params)
        else
            call self%qenv%gen_scripts_and_schedule_jobs( job_descr_pass, algnfbody=string(ALGN_FBODY), extra_params=params,&
                &exchange=self%rec_parts)
        endif
        if( L_BENCH_GLOB )then
            self%bench%rt_wait = toc(self%bench%t_step)
            self%bench%t_step  = tic()
        endif
        call mem_report('wait.end.merge.begin', boundary=.true., sample=smp)
        iter_peak = max(iter_peak, smp%interval)
        ! the parts' readouts of the probabilistic assignment, merged in part order and reported as the owner's
        if( params%l_prob_align_mode )then
            call merge_prob_readouts(params%nparts, params%numlen, params%prob_beta, merged=readout)
            call store_state_readout(self%conv, readout)
        endif
        ! merge alignment docs (a residual-only sigma pass, refine=sigma,
        ! searches nothing and writes none)
        if( trim(params%refine) /= 'sigma' ) call build%spproj%merge_algndocs(params%nptcls, params%nparts, &
            &params%oritype, ALGN_FBODY, write=l_followup)
        ! the spectra this iteration scored against, before its residual commit
        call report_sigma2_anchor(params, build, params%kfromto)
        if( L_BENCH_GLOB ) self%bench%rt_merge = toc(self%bench%t_step)
        if( l_followup )then
            ! the continuous followup pass (C8, C19): refine=cont over the discrete pass's particle sample (the
            ! workers reproduce it from the merged project), from the poses it committed, against
            ! the Cartesian references this iteration materialized; it writes the partial
            ! reconstructions and, under euclid, rewrites the discrete pass's sigma2 ranges of the
            ! open transaction from them (no new transaction)
            job_descr_pass = self%job_descr
            call job_descr_pass%set('refine',    'cont')
            call job_descr_pass%set('pose_cont', 'yes')
            call job_descr_pass%set('shift_sigma', '0')
            call mem_report('followup.wait.begin', boundary=.true., sample=smp)
            iter_peak = max(iter_peak, smp%interval)
            if( L_BENCH_GLOB ) self%bench%t_step = tic()
            call self%qenv%gen_scripts_and_schedule_jobs( job_descr_pass, algnfbody=string(ALGN_FBODY), &
                &extra_params=params, exchange=self%rec_parts)
            if( L_BENCH_GLOB )then
                self%bench%rt_wait = self%bench%rt_wait + toc(self%bench%t_step)
                self%bench%t_step  = tic()
            endif
            call mem_report('followup.wait.end.merge.begin', boundary=.true., sample=smp)
            iter_peak = max(iter_peak, smp%interval)
            call build%spproj%merge_algndocs(params%nptcls, params%nparts, params%oritype, ALGN_FBODY, write=.false.)
            if( L_BENCH_GLOB ) self%bench%rt_merge = self%bench%rt_merge + toc(self%bench%t_step)
        endif
        ! every part published every state and half before anything reads them
        if( iteration_reconstructs(params) ) call self%rec_parts%seal()
        if( L_BENCH_GLOB ) self%bench%t_step = tic()
        call write_iteration_states(params, build)
        if( L_BENCH_GLOB ) self%bench%rt_states = toc(self%bench%t_step)
        call collect_shc_coverage(params, build, self%bench)
        call job_descr_pass%kill
    end subroutine run_iteration_parts

    ! The iteration's volumes: assembled on the lanes or by the master's own PCG, then registered in the project;
    ! dev_peak, dev_cache: the devices' peak and cache, raised by the master's assembly
    subroutine assemble_distr_iteration( self, params, build, cline, iter, smp, iter_peak, dev_peak, dev_cache )
        use simple_memory_monitor, only: mem_report, memory_sample
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        integer,                        intent(in)    :: iter
        type(memory_sample),            intent(inout) :: smp
        integer(int64),                 intent(inout) :: iter_peak, dev_peak, dev_cache
        integer(timer_int_kind) :: t_recphase
        integer(int64)          :: rec_peak, rec_cache
        if( trim(params%volrec).eq.'yes' )then
            select case(trim(params%refine))
                case('eval')
                    ! nothing
                case DEFAULT
                    ! one wall-clock line per iteration for the master-side reconstruction phase
                    t_recphase = tic()
                    call mem_report('assembly.begin', boundary=.true., sample=smp)
                    iter_peak = max(iter_peak, smp%interval)
                    if( L_BENCH_GLOB ) self%bench%t_step = tic()
                    if( lanes_assemble(self, params, cline) )then
                        ! the lanes' devices are theirs: the master's pass records the model alone
                        rec_peak  = -1_int64
                        rec_cache = -1_int64
                        call assemble_refine3D_on_lanes(self, params, build, cline)
                    else
                        if( self%l_lanes_assembled .and. params%l_trail_rec )then
                            THROW_HARD('the lanes hold this run''s trailing chains: its master cannot assemble an iteration')
                        endif
                        if( .not. allocated(self%map_writer) )then
                            allocate(self%map_writer)
                            call self%map_writer%new
                        endif
                        call assemble_refine3D_rec(cline, params, build, self%rec_parts, write=.false., &
                            &trail_store=self%trail_store, dev_peak=rec_peak, dev_cache=rec_cache, gpu_pass=self%gpu_pass,&
                            &writer=self%map_writer)
                    endif
                    dev_peak = max(dev_peak, rec_peak)
                    if( rec_cache >= 0_int64 ) dev_cache = rec_cache
                    if( L_BENCH_GLOB )then
                        self%bench%rt_volumes = toc(self%bench%t_step)
                        self%bench%t_step     = tic()
                    endif
                    ! the parts' contributions are read and the states committed: the pass ends
                    call self%rec_parts%finish_pass()
                    if( L_BENCH_GLOB ) self%bench%rt_exch_end = toc(self%bench%t_step)
                    call mem_report('assembly.end', boundary=.true., sample=smp)
                    iter_peak = max(iter_peak, smp%interval)
                    ! the lanes' assembly has its own line, from the scheduler
                    if( .not. self%l_lanes_assembled ) call report_rec_master_phase(params, t_recphase, rec3D_master_nthr(params))
                    if( trim(params%volrec).eq.'yes' )then
                        if( L_BENCH_GLOB ) self%bench%t_step = tic()
                        call register_iteration_maps(self, params, build, cline, iter)
                        if( L_BENCH_GLOB ) self%bench%rt_register = toc(self%bench%t_step)
                    endif
            end select
        endif
    end subroutine assemble_distr_iteration

    ! each state's new map and curve registered in the project's out segment and adopted as the next reference; a
    ! state without a new map keeps its carried or input volume
    subroutine register_iteration_maps( self, params, build, cline, iter )
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        integer,                        intent(in)    :: iter
        integer, allocatable :: state_pops(:)
        logical, allocatable :: l_no_new_map(:)
        type(string)            :: vol, vol_iter, fsc_file
        integer                 :: state
        integer(timer_int_kind) :: t_plot
        ! rename & add volumes to project & update job_descr
        call get_state_pops(params, build, state_pops)
        allocate(l_no_new_map(params%nstates), source=.false.)
        do state = 1,params%nstates
            if( state_pops(state) == 0 )then
                vol_iter = refine3D_state_vol_fname(state)
                if( .not. file_exists(vol_iter) ) &
                    &THROW_HARD('carried-forward state volume is missing for state '//int2str(state))
            else
                vol_iter  = refine3D_state_vol_fname(state)
                fsc_file  = refine3D_fsc_fname(state)
                if( .not. file_exists(vol_iter) .or. .not. file_exists(fsc_file) )then
                    ! The project holds particles in this state (those not sampled this
                    ! iteration keep their labels) but the assembly reconstructed none of
                    ! them, and no earlier map exists to carry forward (iteration 1 of a
                    ! run started from input volumes). The input volume stays the
                    ! reference: vol<state> in the command line and the job description
                    ! is left as it is, and no FSC, plot or postprocessing is made.
                    l_no_new_map(state) = .true.
                    write(logfhandle,'(A,I0,A)') '>>> STATE ', state, &
                        &' HAS NO RECONSTRUCTION AND NO EARLIER MAP; KEEPING ITS INPUT VOLUME AS REFERENCE'
                    cycle
                endif
                call build%spproj%add_fsc2os_out(fsc_file, state, params%box_crop)
                if( L_BENCH_GLOB ) t_plot = tic()
                call plot_refine3D_state_fsc(params, state, iter)
                if( L_BENCH_GLOB ) self%bench%rt_fsc_plot = self%bench%rt_fsc_plot + toc(t_plot)
                if( trim(params%oritype).eq.'cls3D' )then
                    call build%spproj%add_vol2os_out(vol_iter, params%smpd_crop, state, 'vol_cavg')
                else
                    call build%spproj%add_vol2os_out(vol_iter, params%smpd_crop, state, 'vol')
                endif
            endif
            call adopt_refine3D_reference(params, cline, state, vol_iter)
            vol = 'vol'//int2str(state)
            call self%job_descr%delete('vol_even')
            call self%job_descr%delete('vol_odd')
            call self%job_descr%set(vol, vol_iter)
        enddo
        call build%spproj%write_segment_inside('out')
        call vol%kill
        call vol_iter%kill
        call fsc_file%kill
        if( allocated(state_pops) ) deallocate(state_pops)
        if( allocated(l_no_new_map) ) deallocate(l_no_new_map)
    end subroutine register_iteration_maps

    ! a converged run that asked for it runs one more iteration on the combined even/odd volumes, at full update
    subroutine begin_combined_eo_iteration( self, params, cline, iter, converged )
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(cmdline),                  intent(inout) :: cline
        integer,                        intent(in)    :: iter
        logical,                        intent(inout) :: converged
        converged            = .false.
        self%l_combine_eo    = .false.
        params%maxits = (iter - params%startit + 1) + 1
        call cline%set("maxits", params%maxits)
        call self%job_descr%set("maxits", int2str(params%maxits))
        params%combine_eo    = 'yes'
        params%l_update_frac = .false.
        params%update_frac   = 1.0
        params%lplim_crit    = min(0.143,params%lplim_crit)
        call cline%set('combine_eo',  'yes')
        call cline%set('lplim_crit',  params%lplim_crit)
        call cline%set('update_frac', 1.0)
        call self%job_descr%set('combine_eo',  'yes')
        call self%job_descr%set('lplim_crit',  real2str(params%lplim_crit))
        call self%job_descr%set('update_frac', real2str(1.0))
        write(logfhandle,'(A)')'>>>'
        write(logfhandle,'(A)')'>>> PERFORMING FINAL ITERATION WITH COMBINED EVEN/ODD VOLUMES'
    end subroutine begin_combined_eo_iteration

    ! the iteration's residuals committed to the canonical sigma2 state on the master's parameters and builder, unless
    ! the last commit is left to the stage's owner; smp, iter_peak: the memory phases
    subroutine commit_iteration_sigma2( self, params, build, converged, smp, iter_peak )
        use simple_memory_monitor, only: mem_report, memory_sample
        !$ use omp_lib,            only: omp_get_max_threads, omp_set_num_threads
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        logical,                        intent(in)    :: converged
        type(memory_sample),            intent(inout) :: smp
        integer(int64),                 intent(inout) :: iter_peak
        integer :: nthr_here, nthr_glob_here, nthr_commit
        if( sigma_update_enabled(params) )then
            if( canonical_sigma_commit_deferred(params, converged) )then
                write(logfhandle,'(A)') '>>> SIGMA2 UPDATE: deferring final canonical commit to the stage owner'
            else
                call self%cline_commit_sigma2%set('which_iter', params%which_iter)
                if( L_BENCH_GLOB ) self%bench%t_sigma = tic()
                ! on the master's parameters and builder: the commit reads the particles' states and halves and the
                ! sigma2 path, which volume assembly leaves as they are; it runs on the thread count its command line
                ! gives and the master's own is restored after
                nthr_here      = params%nthr
                !$ nthr_here   = omp_get_max_threads()
                nthr_glob_here = nthr_glob
                nthr_commit    = nthr_here
                if( self%cline_commit_sigma2%defined('nthr') ) nthr_commit = self%cline_commit_sigma2%get_iarg('nthr')
                call mem_report('sigma.commit.begin', boundary=.true., sample=smp)
                iter_peak = max(iter_peak, smp%interval)
                call commit_sigma2_exec(params, build, params%which_iter, nthr_commit)
                call mem_report('sigma.commit.end', boundary=.true., sample=smp)
                iter_peak = max(iter_peak, smp%interval)
                !$ call omp_set_num_threads(nthr_here)
                nthr_glob = nthr_glob_here
                if( L_BENCH_GLOB ) self%bench%rt_sigma = toc(self%bench%t_sigma)
            endif
            if( L_BENCH_GLOB ) call read_sigma2_bench_counts(build, self%bench%sigma2_nptcls, self%bench%sigma2_nshells,&
                &self%bench%sigma2_nbytes, self%bench%sigma2_nrows_updated)
        endif
    end subroutine commit_iteration_sigma2

    ! the master's RESOURCES record of an iteration: its demand (without the assembly where the lanes made it,
    ! l_lanes) beside the largest interval peak of its phases. dev_peak, dev_cache: the larger of the MLX peaks of
    ! the iteration's model and assembly, and the assembly's cache (the model's without one); -1 where no device ran
    subroutine write_master_resources( params, l_lanes, held, peak, kind, dev_peak, dev_cache )
        use simple_refine3D_demand,  only: refine3D_master_demand
        use simple_resource_records, only: write_resources_record
        use simple_resource_demand,  only: demand
        use simple_defs_resources,   only: RES_SAFETY_MASTER
        use simple_compute_route,    only: gpu_route_built
        type(parameters), intent(in) :: params
        logical,          intent(in) :: l_lanes
        integer(int64),   intent(in) :: held, peak
        character(len=*), intent(in) :: kind
        integer(int64),   intent(in) :: dev_peak, dev_cache
        type(demand) :: d
        logical      :: l_gpu
        l_gpu = trim(params%mlx) /= 'no' .and. gpu_route_built()
        call refine3D_master_demand(params, params%nptcls, l_gpu, params%l_trail_rec, l_lanes, max(0_int64, held), d)
        call write_resources_record(d, params%which_iter, params%nptcls, rec3D_master_nthr(params), &
            &trim(params%refine)//'/'//int2str(params%box_crop), peak, kind, RES_SAFETY_MASTER, dev_peak, dev_cache)
        call d%kill
    end subroutine write_master_resources

    pure logical function sigma_update_enabled(params) result(enabled)
        type(parameters), intent(in) :: params
        enabled = params%cc_objfun == OBJFUN_EUCLID .or. trim(params%cc_emit_sigma) == 'yes'
    end function sigma_update_enabled

    pure logical function canonical_sigma_commit_deferred(params, converged) result(deferred)
        type(parameters), intent(in) :: params
        logical,          intent(in) :: converged
        logical :: final_iteration
        final_iteration = converged .or. (params%which_iter - params%startit + 1 >= params%maxits)
        deferred = trim(params%sigma_commit_deferred) == 'yes' .and. final_iteration
    end function canonical_sigma_commit_deferred

    ! the iteration's maps are on disk; its record is written now, the last one at the run's end (distr_cleanup)
    subroutine distr_finalize_iteration(self, params, build)
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(builder),                  intent(inout) :: build
        if( L_BENCH_GLOB ) self%bench%t_step = tic()
        if( allocated(self%map_writer) ) call self%map_writer%join
        if( L_BENCH_GLOB )then
            self%bench%rt_join = toc(self%bench%t_step)
            self%bench%rt_tot  = toc(self%bench%t_tot)
        endif
        if( self%run_bench%l_last ) return
        call write_strategy_bench_report(params, self%bench, 'distributed', self%run_bench)
        self%run_bench%l_first = .false.
    end subroutine distr_finalize_iteration

    subroutine distr_finalize_run(self, params, build, cline)
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(builder),                  intent(inout) :: build
        type(cmdline),                  intent(inout) :: cline
        integer(timer_int_kind) :: t_step
        if( L_BENCH_GLOB ) t_step = tic()
        call write_trail_store(self)
        if( L_BENCH_GLOB )then
            self%run_bench%rt_trail = toc(t_step)
            t_step = tic()
        endif
        call close_assembly_lanes(self, params)
        if( L_BENCH_GLOB )then
            self%run_bench%rt_close = toc(t_step)
            t_step = tic()
        endif
        if( trim(params%refine) == 'sigma' )then
            ! a residual-only sigma2 pass (refine=sigma) leaves the orientation
            ! field as it found it: the field on disk replaces the master's
            ! copy before the whole project is written
            call build%spproj%read_segment(params%oritype, params%projfile)
        else if( trim(params%oritype).eq.'cls3D' )then
            call build%spproj%map2ptcls
        endif
        ! safest to write the whole thing here as multiple fields updated
        call build%spproj%write
        if( L_BENCH_GLOB ) self%run_bench%rt_write = toc(t_step)
        ! report last iteration on exit
        call cline%delete( 'startit' )
        call cline%set('endit', real(params%which_iter))
    end subroutine distr_finalize_run

    subroutine distr_cleanup(self, params)
        use simple_qsys_funs, only: qsys_cleanup
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        type(qsys_lanes), pointer :: lanes_none
        integer(timer_int_kind) :: t_rest
        if( L_BENCH_GLOB ) t_rest = tic()
        call qsys_cleanup(params)
        call self%rec_parts%kill()
        ! gives the resident lanes back to the process, which keeps them for its next run
        call self%qenv%kill
        if( L_BENCH_GLOB ) self%run_bench%rt_rest = toc(t_rest)
        if( self%run_bench%l_last )then
            call write_strategy_bench_report(params, self%bench, 'distributed', self%run_bench)
            self%run_bench = refine3D_run_bench()
        endif
        call self%job_descr%kill
        if( allocated(self%gpu_pass) )then
            call self%gpu_pass%kill
            deallocate(self%gpu_pass)
        endif
        if( allocated(self%map_writer) )then
            call self%map_writer%kill
            deallocate(self%map_writer)
        endif
        self%l_master_tbox = .false.
        call self%startup%kill
        call kill_trail_store(self)
        if( associated(self%lanes) )then
            nullify(lanes_none)
            call self%qenv%qscripts%set_lanes(lanes_none)
            call self%lanes%kill
            deallocate(self%lanes)
        endif
        if( allocated(self%plan) )then
            call self%plan%kill
            deallocate(self%plan)
        endif
    end subroutine distr_cleanup

    ! one line per iteration with the master reconstruction wall time, its
    ! thread budget, the thread-seconds product and the master's peak RSS, so
    ! wall time, compute cost and memory read as separate quantities on both
    ! backends
    ! a search about the stored poses (prob_neigh_mode=geom), or keep_centring=yes, trusts their shifts: a run's first
    ! iteration keeps the centring widths the workflow before left
    pure logical function keeps_shift_state( params )
        class(parameters), intent(in) :: params
        keeps_shift_state = trim(params%keep_centring) == 'yes' .or. &
            &(trim(params%refine) == 'prob_neigh' .and. trim(params%prob_neigh_mode) == 'geom')
    end function keeps_shift_state

    subroutine report_rec_master_phase( params, t_start, nthr )
        class(parameters),       intent(in) :: params
        integer(timer_int_kind), intent(in) :: t_start
        integer,                 intent(in) :: nthr
        real              :: secs
        integer(int64)    :: peak_rss
        real(real64)      :: peak_gib
        character(len=32) :: elapsed, rss
        secs     = real(toc(t_start))
        peak_rss = get_peak_rss_bytes()
        peak_gib = -1.0_real64
        if( peak_rss >= 0_int64 ) peak_gib = real(peak_rss,real64) / real(GIB,real64)
        write(elapsed,'(F32.1)') secs
        write(rss,'(F32.2)') peak_gib
        write(logfhandle,'(A)') log_item('MASTER PHASE', trim(adjustl(elapsed))//' s on '//int2str(nthr)//&
            &trim(merge(' thread ', ' threads', nthr == 1))//', peak RSS '//trim(adjustl(rss))//' GiB')
    end subroutine report_rec_master_phase

    subroutine inmem_prep_anneal_tail(self, params, it)
        class(refine3D_inmem_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        integer,                        intent(out)   :: it
        call self%conv%start_budget_tail(params)
        it = self%conv%anneal_tail_start()
    end subroutine inmem_prep_anneal_tail

    subroutine distr_prep_anneal_tail(self, params, it)
        class(refine3D_distr_strategy), intent(inout) :: self
        type(parameters),               intent(in)    :: params
        integer,                        intent(out)   :: it
        call self%conv%start_budget_tail(params)
        it = self%conv%anneal_tail_start()
    end subroutine distr_prep_anneal_tail

end module simple_refine3D_strategy
