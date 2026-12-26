!@descr: the PCG master of a distributed reconstruct3D: the state of one assembly (rec3D_master), its steps and its entry
! The master reduces the parts' raw B and D artifacts in ascending part order, then folds, finalizes and solves
! here. For each even/odd pair, set-up, finalization and teardown stay serial; the two halves' raw reductions, and
! then their fully prepared PCG solves, run concurrently (the solves with disjoint thread budgets). The base solve
! starts from zero every iteration; the regularized half is the closed-form shrink of the base solution followed
! by maxits_ml coupled iterations from it.
module simple_rec3D_master
use, intrinsic :: iso_fortran_env, only: int64
use simple_builder,                only: builder
use simple_cmdline,                only: cmdline
use simple_compute_route,          only: compute_route
use simple_defs,                   only: dp, L_BENCH_GLOB, TINY
use simple_error,                  only: simple_exception
use simple_fileio,                 only: fclose
use simple_final_halfmaps,         only: final_measurement
use simple_frozen_accum,           only: frozen_accum
use simple_gpu_array_device,       only: gpu_array
use simple_gpu_budget,             only: gpu_budget
use simple_gpu_device,             only: gpu_session
use simple_gpu_traffic,            only: gpu_traffic
use simple_halfmap_diagnostics,    only: halfmap_diagnostics_result
use simple_image,                  only: image
use simple_image_msk,              only: image_msk
use simple_master_gpu_pass,        only: master_gpu_pass
use simple_nu_filter_device,       only: nu_filter_device
use simple_nu_state_filter,        only: nu_state_filter_timings
use simple_parameters,             only: parameters
use simple_part_exchange,          only: part_exchange
use simple_pcg_solver,             only: pcg_solver_outcome
use simple_rec3D_exec,             only: rec_state_outcome
use simple_rec_atomic_prior,       only: rec_atomic_prior
use simple_rec_device,             only: rec_device
use simple_rec_trail_store,        only: rec_trail_store
use simple_reconstructor,          only: reconstructor
use simple_state_weight_set,       only: state_weight_set
use simple_string,                 only: string
use simple_string_utils,           only: int2str
use simple_timer,                  only: timer_int_kind
use simple_volume_writer,          only: volume_writer
implicit none

public :: rec3D_master_exec, rec_assemble_bench, write_rec_assemble_bench, run_all_rec3D_master_tests
private
#include "simple_local_flags.inc"

! the steps of a state's assembly whose crossings to and from the master's devices are recorded apart: a pair's
! reduction and operator finalize, its solves with their finish, the nonuniform filter, and what is left
integer,          parameter :: REC_XFER_BASE_FINALIZE = 1, REC_XFER_BASE_SOLVE = 2, REC_XFER_ML_FINALIZE = 3
integer,          parameter :: REC_XFER_ML_SOLVE = 4, REC_XFER_NU = 5, REC_XFER_REST = 6, REC_NXFER = 6
character(len=*), parameter :: REC_XFER_NAMES(REC_NXFER) = [character(len=13) :: 'base finalize', 'base solve', &
    &'ml finalize', 'ml solve', 'nu filter', 'rest']

! wall-clock phases of one distributed PCG master assembly (BENCH/REC_ASSEMBLE_BENCH.txt); index
! 1 of the pairs is the base solve kind, 2 the regularized (ml); the caller times the handoff and total
type :: rec_assemble_bench
    real(dp)                       :: rt_init            = 0._dp, rt_support = 0._dp, rt_op_setup = 0._dp, rt_chain = 0._dp
    real(dp)                       :: rt_read            = 0._dp, rt_sum = 0._dp, rt_finalize(2) = 0._dp, rt_solve(2) = 0._dp
    real(dp)                       :: rt_prior_resolve   = 0._dp, rt_finish = 0._dp
    real(dp)                       :: rt_fsc             = 0._dp, rt_map_output = 0._dp, rt_nu_filter = 0._dp
    real(dp)                       :: rt_fsc_correct     = 0._dp ! the iteration's mask-corrected FSC: mask, draw, curves
    real(dp)                       :: rt_proj_write      = 0._dp, rt_cleanup = 0._dp, rt_nu_handoff = 0._dp, rt_tot = 0._dp
    real(dp)                       :: rt_chain_check     = 0._dp ! stale-chain check, chain lookup and blend weights
    real(dp)                       :: rt_display_clear   = 0._dp, rt_display = 0._dp, rt_support_write = 0._dp
    real(dp)                       :: rt_pair_avg        = 0._dp ! the half-map averages of the shipped and sphere maps
    real(dp)                       :: rt_refset          = 0._dp, rt_out_diag = 0._dp, rt_state_close = 0._dp
    real(dp)                       :: rt_refset_read     = 0._dp ! of the mask correction: the previous set's record and digests
    real(dp)                       :: rt_write_wait      = 0._dp ! waited for the maps handed to the writer, before their record
    real(dp)                       :: rt_final_measure   = 0._dp ! a final's mask, measurement and record staging
    real(dp)                       :: rt_final_snapshot  = 0._dp ! a final's full-box raw snapshot write
    real(dp)                       :: rt_half_solve(2,2) = 0._dp ! (even/odd, kind): each half's own solve time
    type(nu_state_filter_timings)  :: nu
    type(gpu_traffic)              :: traffic                    ! what the master's devices sent, fetched and took
    type(gpu_traffic), allocatable :: xfer(:,:)                  ! (step, state): the part of it each state's steps took
    integer(int64)                 :: final_pair_scratch_bytes = 0_int64
    integer                        :: final_replay_pairs       = 0
    integer(int64)                 :: raw_bytes                = 0_int64
    integer                        :: nraw = 0, niters(2,2) = 0, nstates_solved = 0, nthr_master = 0, nthr_half = 0
end type rec_assemble_bench

type :: distributed_half_job
    type(reconstructor),      allocatable :: recop
    type(pcg_solver_outcome), allocatable :: result
    real,                     allocatable :: x(:,:,:), x_cf(:,:,:), rel_res_hist(:)
    ! the base operator kept for the regularized pair, with its raw density and the count and mass it represents
    real,                     allocatable :: d_raw(:,:,:)
    integer                               :: nptcls_raw = 0
    real(dp)                              :: mass_raw   = 0.0_dp
    logical                               :: l_keep_op  = .false.
    integer                               :: state              = 0, eo = 0, nptcls = 0, niters = 0
    real(dp)                              :: mass            = 0.0_dp     ! applied weight mass of the reduction (nptcls under hard labels)
    integer                               :: nfrozen         = 0          ! solve3D_addon: contributors of the frozen term added
    real(dp)                              :: mass_frozen     = 0.0_dp     ! solve3D_addon: applied mass of the frozen term added
    integer                               :: band_shell      = 0          ! the pair's FSC=0.143 shell (regularized solve; agreement diagnostic)
    integer                               :: prior_npositive = 0
    character(len=8)                      :: half               = '', solve_kind = ''
    real(dp)                              :: time_reduce        = 0.0_dp, time_finalize = 0.0_dp, time_solve = 0.0_dp
    real(dp)                              :: time_sum  = 0.0_dp           ! the reduction's slice summation; the rest is read I/O
    integer(int64)                        :: raw_bytes = 0_int64          ! bench: the raw bytes the reduction read
    integer                               :: nraw      = 0                ! bench: the raw files the reduction read
    real                                  :: prior_positive_min = 0.0, prior_positive_max = 0.0
    real                                  :: prior_to_khat_l1   = 0.0, prior_to_khat_rms = 0.0
    integer(int64)                        :: prior_digest       = 0_int64 ! the digest of the curve the ML prior took
    logical                               :: l_ml_solve         = .false., ready = .false., l_concurrent = .false.
    logical                               :: used_device = .false.
    logical                               :: l_nonzero   = .false.        ! nonzero initial guess: eligible for the cold restart
    logical                               :: l_atm_solve = .false.        ! the atomicity-prior re-solve: maxits_atm/rtol_atm budget
    ! the solved map left on the GPU device for the state's next device, when l_keep_map asks for it
    class(gpu_array),         allocatable :: kept
    logical                               :: l_keep_map = .false.
end type distributed_half_job

! one assembly of the distributed PCG master: what it was asked, its devices, the pair being solved and its products
type :: rec3D_master
    private
    logical                              :: l_live      = .false.     ! started and not yet finished: the device and the products are held
    ! the caller's, for the assembly's time
    type(parameters),        pointer     :: params      => null()
    type(builder),           pointer     :: build       => null()
    class(cmdline),          pointer     :: cline       => null()
    class(rec_trail_store),  pointer     :: trail_store => null()     ! a refine3D run's chain, held for the run
    class(master_gpu_pass),  pointer     :: gpu_pass    => null()     ! the refine3D master's: it lends the PCG's device
    class(part_exchange),    pointer     :: exch        => null()     ! the parts' sealed pass of raw contributions
    class(nu_filter_device), allocatable :: nu_device
    type(rec_state_outcome), allocatable :: made(:)                   ! what this assembly makes of each state, committed or handed to the caller
    real,                    allocatable :: fsc(:), fsc_base(:), res0143s(:), res05s(:), cfars(:), align_lps(:)
    real,                    allocatable :: realized_fractions(:), update_weights(:), chain_weights(:), current_scales(:)
    integer,                 allocatable :: nrep(:), nsmp(:)
    real,                    allocatable :: rnrep(:), rnsmp(:)        ! N(s), n(s) of the population rule: applied masses
    logical,                 allocatable :: state_written(:), state_carried(:), state_empty(:)
    class(rec_device),       allocatable :: device
    type(gpu_traffic)                    :: rec_traffic
    type(gpu_session)                    :: rec_session
    type(compute_route)                  :: rec_route
    type(gpu_budget)                     :: rec_budget
    type(distributed_half_job)           :: even_job, odd_job
    ! prior_free_*: the pair without a prior on the reference's window; regularized_*: its ML replay;
    ! sphere_avg: the prior-free average on the sphere, the source of the display
    type(image)                          :: prior_free_even, prior_free_odd, regularized_even, regularized_odd, merged, atm_even, atm_odd
    type(image)                          :: sphere_avg
    type(string)                         :: fname_even, fname_odd, fname_even_unfil, fname_odd_unfil, fname_vol, fname_fsc, raw_fname
    type(string)                         :: fname_restxt, fname_sphere_avg, eonames(2)
    logical                              :: l_display
    logical                              :: deliver_display           ! the caller asked for the display
    type(string)                         :: display_stem
    type(halfmap_diagnostics_result)     :: hm_diag
    type(final_measurement)              :: final_meas
    type(state_weight_set)               :: wset
    integer(int64)                       :: wset_id(2)
    real(dp)                             :: chain_mass(2)
    integer                              :: chain_contrib(2), chain_gen_prev
    logical                              :: chain_written(2), l_weighted
    character(len=256)                   :: provenance, chain_provenance, frozen_provenance
    type(frozen_accum)                   :: frozen_ctx, carry_ctx
    logical                              :: l_frozen_rec, l_frozen_seed, l_frozen_carry
    integer                              :: state, n_even, n_odd
    real                                 :: n_active_state, n_sampled_state
    integer                              :: rec_master_nthreads, rec_half_nthreads
    type(image_msk)                      :: state_support_msk
    type(image_msk)                      :: density_mask
    logical                              :: iteration_fsc, startup_fsc, sphere_replay, certify_curve, l_correct_fsc
    logical                              :: l_final_snapshot
    logical                              :: l_state_support, l_base_support_constrained
    logical                              :: l_has_updates, l_sample_seed, l_chain_carry
    logical                              :: l_store, l_chain_in_store ! the run's store is in use; it holds this state's pair
    logical                              :: l_shipped_support_constrained, l_final_halfmaps
    ! atm_prior=yes: the prior shared by both half operators, its strength and the products of the current state
    type(rec_atomic_prior)               :: atm_prior
    real(dp),                allocatable :: atm_c(:,:)                ! (natoms,2) amplitudes fitted per half
    type(image)                          :: atm_res
    real                                 :: atm_lambda_rel, atm_lambda_abs(2), atm_amp_rres(2), atm_resid(2), atm_mres(2)
    integer                              :: atm_amp_nits(2), atm_nits(2)
    logical                              :: l_atm_resolved, l_refinement
    character(len=16)                    :: state_support_kind, base_support_kind, shipped_support_kind
    integer(timer_int_kind)              :: t_state_phase, t_bench, t_extra
    real(dp)                             :: time_map_output, time_fsc_output, time_nu_filter
    type(rec_assemble_bench)             :: bt                        ! this assembly's phases, handed to bench
    integer(int64)                       :: ops_held                  ! the bytes of the operators the device keeps, on this assembly's own budget
    logical                              :: l_hold_ops                ! a state's operators stay on the device from their finalize to their last solve
    ! the base pair as shipped, left on the GPU by the PCG's device for the nonuniform filter's
    class(gpu_array),        allocatable :: kept_even, kept_odd
    ! the state's maps and display are written beside the filter's and the next state's work
    class(volume_writer),    pointer     :: writer       => null()    ! the caller's, or this assembly's own
    logical                              :: l_own_writer = .false.
    type(gpu_traffic)                    :: xfer_last                 ! the devices' record at the last step boundary
    ! the iteration's mask-corrected FSC: its time in this state, the part of it inside the FSC phase, the raw crossing
    real(dp)                             :: time_fsc_correct, time_fsc_excluded, time_last_correct
    real                                 :: raw_res0143_here
    character(len=8)                     :: fsc_mask_here
  contains
    procedure          :: new
    procedure          :: assemble_state
    procedure          :: finish
    procedure          :: kill
    procedure, private :: open_device
    procedure, private :: init_populations
    procedure, private :: begin_state
    procedure, private :: solve_base_pair
    procedure, private :: measure_state_fsc
    procedure, private :: write_state_maps
    procedure, private :: filter_state_maps
    procedure, private :: publish_state
    procedure, private :: close_state
    procedure, private :: release_products
    procedure, private :: close_device
    procedure, private :: write_final_state_displays
    procedure, private :: solve_final_pairs
    procedure, private :: remove_iteration_nu_products
    procedure, private :: find_chain_pair
    procedure, private :: set_chain_blend_weights
    procedure, private :: count_first_time
    procedure, private :: discard_stale_trail_chain_pair
    procedure, private :: find_empty_states
    procedure, private :: count_full_state_half
    procedure, private :: full_state_half
    procedure, private :: write_chain_half
    procedure, private :: write_chain_manifest
    procedure, private :: chain_manifest_valid
    procedure, private :: prepare_atomic_prior_on_pair
    procedure, private :: read_species_prior_fields
    procedure, private :: read_model_transfer
    procedure, private :: write_atomic_prior_products
    procedure, private :: atomic_prior_provenance
    procedure, private :: lend_passes_device
    procedure, private :: bootstrap_replay_window
    procedure, private :: correct_pair_fsc
    procedure, private :: iteration_nu_envelope
    procedure, private :: reduce_solve_state_pair
    procedure, private :: drop_kept_pair
    procedure, private :: devices_record
    procedure, private :: mark_transfers
    procedure, private :: prepare_distributed_half_job
    procedure, private :: take_spherical_half
    procedure, private :: reduce_distributed_half_pair
    procedure, private :: reduce_distributed_half_job
    procedure, private :: close_distributed_half_job
    procedure, private :: restore_final_half
    procedure, private :: finalize_cold_half
    procedure, private :: prepare_regularized_half_job
    procedure, private :: check_final_prior_window
    procedure, private :: run_half_pair
    procedure, private :: finish_distributed_half_job
    procedure, private :: write_distributed_diagnostics
end type rec3D_master

interface
    ! white-box tests (submodule simple_rec3D_master_tester, built only with BUILD_TESTS=ON)
    module subroutine run_all_rec3D_master_tests()
    end subroutine run_all_rec3D_master_tests
    module subroutine new( self, params, build, cline, deliver_display, refinement, trail_store, gpu_pass, nthr, writer, &
        &exchange )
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
    end subroutine new
    module subroutine open_device( self, nthr )
        class(rec3D_master), target,   intent(inout) :: self
        integer,             optional, intent(in)    :: nthr
    end subroutine open_device
    module subroutine init_populations( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine init_populations
    module subroutine assemble_state( self, state )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state
    end subroutine assemble_state
    module subroutine begin_state( self, l_skip )
        class(rec3D_master), target, intent(inout) :: self
        logical,                     intent(out)   :: l_skip
    end subroutine begin_state
    module subroutine solve_base_pair( self, l_skip )
        class(rec3D_master), target, intent(inout) :: self
        logical,                     intent(out)   :: l_skip
    end subroutine solve_base_pair
    module subroutine finish( self, bench, nu_align_lps, outcome )
        class(rec3D_master),     target,   intent(inout) :: self
        type(rec_assemble_bench),          intent(inout) :: bench
        real,                    optional, intent(out)   :: nu_align_lps(:)
        type(rec_state_outcome), optional, intent(out)   :: outcome(:)
    end subroutine finish
    module subroutine release_products( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine release_products
    module subroutine close_device( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine close_device
    module subroutine kill( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine kill
    module subroutine measure_state_fsc( self, l_skip )
        class(rec3D_master), target, intent(inout) :: self
        logical,                     intent(out)   :: l_skip
    end subroutine measure_state_fsc
    module subroutine write_state_maps( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine write_state_maps
    module subroutine filter_state_maps( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine filter_state_maps
    module subroutine publish_state( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine publish_state
    module subroutine close_state( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine close_state
    module subroutine find_empty_states( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine find_empty_states
    module subroutine lend_passes_device( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine lend_passes_device
    module subroutine drop_kept_pair( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine drop_kept_pair
    module function devices_record( self ) result( now )
        class(rec3D_master), target, intent(inout) :: self
        type(gpu_traffic) :: now
    end function devices_record
    module subroutine mark_transfers( self, state_here, step )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here, step
    end subroutine mark_transfers
    module subroutine find_chain_pair( self, state_here, l_even_here, l_odd_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        logical,                     intent(out)   :: l_even_here, l_odd_here
    end subroutine find_chain_pair
    module subroutine set_chain_blend_weights( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
    end subroutine set_chain_blend_weights
    module function count_first_time( self, state_here ) result( nnew )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        integer :: nnew
    end function count_first_time
    module subroutine discard_stale_trail_chain_pair( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
    end subroutine discard_stale_trail_chain_pair
    module function count_full_state_half( self, state_here, eo_here ) result(n)
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here, eo_here
        integer :: n
    end function count_full_state_half
    module subroutine full_state_half( self, state_here, eo_here, n, mass )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here, eo_here
        integer,                     intent(out)   :: n
        real(dp),                    intent(out)   :: mass
    end subroutine full_state_half
    module subroutine write_chain_half( self, recop, fname, state_here, eo_here )
        class(rec3D_master), target, intent(inout) :: self
        class(reconstructor),        intent(inout) :: recop
        class(string),               intent(in)    :: fname
        integer,                     intent(in)    :: state_here, eo_here
    end subroutine write_chain_half
    module subroutine write_chain_manifest( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
    end subroutine write_chain_manifest
    module function chain_manifest_valid( self, state_here ) result( l_valid )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        logical :: l_valid
    end function chain_manifest_valid
    module subroutine prepare_atomic_prior_on_pair( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
    end subroutine prepare_atomic_prior_on_pair
    module subroutine read_species_prior_fields( self, natoms, bfacs, occupancies, prior_intensities, found_widths, found_model )
        class(rec3D_master), target,      intent(inout) :: self
        integer,                          intent(in)    :: natoms
        real,                allocatable, intent(out)   :: bfacs(:), occupancies(:), prior_intensities(:)
        logical,                          intent(out)   :: found_widths, found_model
    end subroutine read_species_prior_fields
    module subroutine read_model_transfer( self, ds, t )
        class(rec3D_master), target,      intent(inout) :: self
        real,                             intent(out)   :: ds
        real,                allocatable, intent(out)   :: t(:)
    end subroutine read_model_transfer
    module subroutine write_atomic_prior_products( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
    end subroutine write_atomic_prior_products
    module function atomic_prior_provenance( self ) result( prov )
        class(rec3D_master), target, intent(inout) :: self
        character(len=:), allocatable :: prov
    end function atomic_prior_provenance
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
    end subroutine reduce_solve_state_pair
    module subroutine prepare_distributed_half_job( self, state_here, eo_here, half, solve_kind, job, &
        &fsc_prior, warm_start )
        class(rec3D_master), target,   intent(inout) :: self
        integer,                       intent(in)    :: state_here, eo_here
        character(len=*),              intent(in)    :: half, solve_kind
        type(distributed_half_job),    intent(inout) :: job
        real,                optional, intent(in)    :: fsc_prior(:)
        type(image),         optional, intent(in)    :: warm_start
    end subroutine prepare_distributed_half_job
    module subroutine take_spherical_half( self, job, volume)
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        type(image),                 intent(inout) :: volume
    end subroutine take_spherical_half
    module subroutine reduce_distributed_half_pair( self, even, odd )
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: even, odd
    end subroutine reduce_distributed_half_pair
    module subroutine reduce_distributed_half_job( self, job )
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
    end subroutine reduce_distributed_half_job
    module subroutine close_distributed_half_job( self, job )
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
    end subroutine close_distributed_half_job
    module subroutine restore_final_half( self, job, keep_for_ml)
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        logical,                     intent(in)    :: keep_for_ml
    end subroutine restore_final_half
    module subroutine finalize_cold_half( self, job,keep_for_ml)
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        logical,                     intent(in)    :: keep_for_ml
    end subroutine finalize_cold_half
    module subroutine prepare_regularized_half_job( self, job, fsc_prior, warm_start )
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
        real,                        intent(in)    :: fsc_prior(:)
        type(image),                 intent(in)    :: warm_start
    end subroutine prepare_regularized_half_job
    module subroutine check_final_prior_window( self, job )
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(inout) :: job
    end subroutine check_final_prior_window
    module subroutine run_half_pair( self, fit_prior )
        class(rec3D_master),    target,           intent(inout) :: self
        type(rec_atomic_prior), optional, target, intent(in)    :: fit_prior
    end subroutine run_half_pair
    module subroutine finish_distributed_half_job( self, job, volume, warm_start )
        class(rec3D_master), target,   intent(inout) :: self
        type(distributed_half_job),    intent(inout) :: job
        type(image),                   intent(inout) :: volume
        type(image),         optional, intent(in)    :: warm_start
    end subroutine finish_distributed_half_job
    module subroutine write_final_state_displays( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine write_final_state_displays
    module subroutine solve_final_pairs( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine solve_final_pairs
    module subroutine remove_iteration_nu_products( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine remove_iteration_nu_products
    module subroutine bootstrap_replay_window( self )
        class(rec3D_master), target, intent(inout) :: self
    end subroutine bootstrap_replay_window
    module subroutine correct_pair_fsc( self, even, odd )
        class(rec3D_master), target, intent(inout) :: self
        type(image),                 intent(in)    :: even, odd
    end subroutine correct_pair_fsc
    module subroutine iteration_nu_envelope( self, envelope, l_have, source )
        class(rec3D_master), target, intent(inout) :: self
        type(image),                 intent(inout) :: envelope
        logical,                     intent(out)   :: l_have
        type(string),                intent(inout) :: source
    end subroutine iteration_nu_envelope
    module subroutine write_distributed_diagnostics( self, job)
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(in)    :: job
    end subroutine write_distributed_diagnostics
end interface

contains

    ! refinement: a solve at fixed iterations skips the exit iteration's preconditioner application, which only serves
    ! MRES; states: the states to assemble, where a lane takes its own (absent: all); nthr: its team (absent: the
    ! master's); outcome (one a state): the caller commits the assembly (commit_rec_states), nothing is written here
    subroutine rec3D_master_exec( params, build, cline, bench, deliver_display, nu_align_lps, refinement, trail_store, &
        &gpu_pass, states, outcome, nthr, writer, exchange )
        type(parameters),        target,           intent(inout) :: params
        type(builder),           target,           intent(inout) :: build
        class(cmdline),          target,           intent(inout) :: cline
        type(rec_assemble_bench),                  intent(inout) :: bench
        logical,                                   intent(in)    :: deliver_display
        real,                    optional,         intent(out)   :: nu_align_lps(:)
        logical,                 optional,         intent(in)    :: refinement
        class(rec_trail_store),  optional, target, intent(inout) :: trail_store ! a refine3D run's chain, held for the run
        class(master_gpu_pass),  optional, target, intent(inout) :: gpu_pass    ! the refine3D master's: it lends the PCG's device
        integer,                 optional,         intent(in)    :: states(:)
        type(rec_state_outcome), optional,         intent(out)   :: outcome(:)
        integer,                 optional,         intent(in)    :: nthr
        class(volume_writer),    optional, target, intent(inout) :: writer      ! the caller joins the display's volumes
        class(part_exchange),    optional, target, intent(inout) :: exchange    ! the parts' sealed pass; the JOB's without it
        type(rec3D_master), target :: master
        integer :: state
        if( present(nu_align_lps) )then
            if( size(nu_align_lps) /= params%nstates ) THROW_HARD('PCG NU matching low-pass output has invalid size')
            nu_align_lps = 0.0
        endif
        if( present(outcome) )then
            if( size(outcome) /= params%nstates ) THROW_HARD('one outcome a state; PCG master')
        endif
        call master%new(params, build, cline, deliver_display, refinement, trail_store, gpu_pass, nthr, writer, exchange)
        do state = 1, params%nstates
            ! state= reconstructs that state alone: the other states' parts are empty by construction
            if( params%l_state_defined .and. state /= params%state ) cycle
            ! a lane assembles the states it was dealt
            if( present(states) )then
                if( .not. any(states == state) ) cycle
            endif
            call master%assemble_state(state)
        enddo
        call master%finish(bench, nu_align_lps, outcome)
        call master%kill
    end subroutine rec3D_master_exec

    ! one record per distributed PCG master assembly in BENCH/REC_ASSEMBLE_BENCH.txt: the phases are
    ! wall-clock and disjoint, the split timings are parts of them
    ! state: the record of one state's assembly on a lane, in the state's own file (absent: the master's)
    subroutine write_rec_assemble_bench( params, bench, state )
        use simple_bench_io, only: open_bench_report, write_rec3D_assembly_common
        type(parameters),         intent(in) :: params
        type(rec_assemble_bench), intent(in) :: bench
        integer, optional,        intent(in) :: state
        real(dp) :: rt_accounted
        integer  :: fnr
        if( .not. L_BENCH_GLOB ) return
        rt_accounted = 0._dp
        if( bench%rt_tot > TINY ) rt_accounted = 100._dp * (bench%rt_init + bench%rt_support + bench%rt_op_setup + &
            &bench%rt_read + bench%rt_sum + bench%rt_chain + sum(bench%rt_finalize) + sum(bench%rt_solve) + &
            &bench%rt_prior_resolve + bench%rt_finish + bench%rt_fsc + bench%rt_fsc_correct + bench%rt_map_output + &
            &bench%rt_nu_filter + bench%rt_proj_write + bench%rt_cleanup + bench%rt_nu_handoff + &
            &bench%rt_chain_check + bench%rt_display_clear + bench%rt_display + bench%rt_support_write + &
            &bench%rt_pair_avg + bench%rt_refset + bench%rt_out_diag + bench%rt_state_close + &
            &bench%rt_final_measure + bench%rt_final_snapshot + bench%rt_write_wait) / bench%rt_tot
        if( present(state) )then
            call open_bench_report(fnr, 'REC_ASSEMBLE', iter=params%which_iter, part=state)
            write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
            write(fnr,'(a)')    'rec_assemble execution mode             : distributed, a state on a lane'
            write(fnr,'(a,i0)') 'rec_assemble state                      : ', state
        else
            call open_bench_report(fnr, 'REC_ASSEMBLE', iter=params%which_iter)
            write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
            write(fnr,'(a)')    'rec_assemble execution mode             : distributed'
        endif
        write(fnr,'(a,i0)') 'rec_assemble box_crop                   : ', params%box_crop
        write(fnr,'(a,i0)') 'rec_assemble nstates                    : ', params%nstates
        call bench%traffic%write_bench(fnr, 'rec_assemble', wall=bench%rt_tot)
        call write_state_transfers
        write(fnr,'(a,i0)') 'rec_assemble states solved              : ', bench%nstates_solved
        write(fnr,'(a,i0)') 'rec_assemble nparts                     : ', params%nparts
        write(fnr,'(a,i0)') 'rec_assemble master threads             : ', bench%nthr_master
        write(fnr,'(a,i0)') 'rec_assemble threads per half           : ', bench%nthr_half
        write(fnr,'(a,a)')  'rec_assemble ml_reg                     : ', trim(merge('yes','no ',params%l_ml_reg))
        write(fnr,'(a,a)')  'rec_assemble trail_rec                  : ', trim(merge('yes','no ',params%l_trail_rec))
        write(fnr,'(a,a)')  'rec_assemble nonuniform                 : ', trim(merge('yes','no ',params%l_nonuniform))
        write(fnr,'(a,i0)') 'rec_assemble maxits_rec                 : ', params%maxits_rec
        write(fnr,'(a,i0)') 'rec_assemble maxits_ml                  : ', params%maxits_ml
        write(fnr,'(a,i0)') 'rec_assemble raw files read             : ', bench%nraw
        write(fnr,'(a,i0)') 'rec_assemble raw bytes read             : ', bench%raw_bytes
        if( bench%final_replay_pairs > 0 )then
            write(fnr,'(a,i0)') 'rec_assemble final cold replay pairs    : ', bench%final_replay_pairs
            write(fnr,'(a,i0)') 'rec_assemble peak replay scratch bytes  : ', bench%final_pair_scratch_bytes
        endif
        write(fnr,'(a,i0)') 'rec_assemble base solve iters even      : ', bench%niters(1,1)
        write(fnr,'(a,i0)') 'rec_assemble base solve iters odd       : ', bench%niters(2,1)
        write(fnr,'(a,i0)') 'rec_assemble ml solve iters even        : ', bench%niters(1,2)
        write(fnr,'(a,i0)') 'rec_assemble ml solve iters odd         : ', bench%niters(2,2)
        write(fnr,'(a)') ''
        write(fnr,'(a)') '*** TIMINGS (s) ***'
        write(fnr,'(a,1x,f0.3)') 'rec_assemble init                       :', bench%rt_init
        write(fnr,'(a,1x,f0.3)') 'rec_assemble solve support              :', bench%rt_support
        write(fnr,'(a,1x,f0.3)') 'rec_assemble operator setup             :', bench%rt_op_setup
        write(fnr,'(a,1x,f0.3)') 'rec_assemble raw read                   :', bench%rt_read
        write(fnr,'(a,1x,f0.3)') 'rec_assemble raw summation              :', bench%rt_sum
        write(fnr,'(a,1x,f0.3)') 'rec_assemble trailing chain             :', bench%rt_chain
        write(fnr,'(a,1x,f0.3)') 'rec_assemble operator finalize          :', sum(bench%rt_finalize)
        write(fnr,'(a,1x,f0.3)') 'rec_assemble base solve                 :', bench%rt_solve(1)
        write(fnr,'(a,1x,f0.3)') 'rec_assemble prior re-solve             :', bench%rt_prior_resolve
        write(fnr,'(a,1x,f0.3)') 'rec_assemble ml solve                   :', bench%rt_solve(2)
        write(fnr,'(a,1x,f0.3)') 'rec_assemble solve finish               :', bench%rt_finish
        write(fnr,'(a,1x,f0.3)') 'rec_assemble fsc and cfar               :', bench%rt_fsc
        if( bench%rt_fsc_correct > 0._dp ) &
            &write(fnr,'(a,1x,f0.3)') 'rec_assemble fsc mask correction        :', bench%rt_fsc_correct
        write(fnr,'(a,1x,f0.3)') 'rec_assemble map output                 :', bench%rt_map_output
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nonuniform filter          :', bench%rt_nu_filter
        write(fnr,'(a,1x,f0.3)') 'rec_assemble project write              :', bench%rt_proj_write
        write(fnr,'(a,1x,f0.3)') 'rec_assemble cleanup                    :', bench%rt_cleanup
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu lp handoff              :', bench%rt_nu_handoff
        write(fnr,'(a,1x,f0.3)') 'rec_assemble trailing chain check       :', bench%rt_chain_check
        write(fnr,'(a,1x,f0.3)') 'rec_assemble display removal            :', bench%rt_display_clear
        write(fnr,'(a,1x,f0.3)') 'rec_assemble display                    :', bench%rt_display
        write(fnr,'(a,1x,f0.3)') 'rec_assemble support write              :', bench%rt_support_write
        write(fnr,'(a,1x,f0.3)') 'rec_assemble pair averages              :', bench%rt_pair_avg
        write(fnr,'(a,1x,f0.3)') 'rec_assemble map write wait             :', bench%rt_write_wait
        write(fnr,'(a,1x,f0.3)') 'rec_assemble reference set publish      :', bench%rt_refset
        write(fnr,'(a,1x,f0.3)') 'rec_assemble output diagnostics         :', bench%rt_out_diag
        write(fnr,'(a,1x,f0.3)') 'rec_assemble state teardown             :', bench%rt_state_close
        write(fnr,'(a,1x,f0.3)') 'rec_assemble final measurement          :', bench%rt_final_measure
        write(fnr,'(a,1x,f0.3)') 'rec_assemble final snapshot write       :', bench%rt_final_snapshot
        write(fnr,'(a,1x,f0.3)') 'rec_assemble total time                 :', bench%rt_tot
        write(fnr,'(a,1x,f0.2)') 'rec_assemble % accounted for            :', rt_accounted
        write(fnr,'(a)') ''
        write(fnr,'(a)') '*** SPLIT TIMINGS (S) ***'
        write(fnr,'(a,1x,f0.3)') 'rec_assemble base operator finalize     :', bench%rt_finalize(1)
        write(fnr,'(a,1x,f0.3)') 'rec_assemble ml operator finalize       :', bench%rt_finalize(2)
        write(fnr,'(a,1x,f0.3)') 'rec_assemble base solve even half       :', bench%rt_half_solve(1,1)
        write(fnr,'(a,1x,f0.3)') 'rec_assemble base solve odd half        :', bench%rt_half_solve(2,1)
        write(fnr,'(a,1x,f0.3)') 'rec_assemble ml solve even half         :', bench%rt_half_solve(1,2)
        write(fnr,'(a,1x,f0.3)') 'rec_assemble ml solve odd half          :', bench%rt_half_solve(2,2)
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu filter candidate filter :', bench%nu%filtering
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu filter objective        :', bench%nu%objective
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu filter optimisation     :', bench%nu%optimise
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu filter composition      :', bench%nu%compose
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu filter envelope         :', bench%nu%envmask
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu optimisation levels     :', bench%nu%opt_levels
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu optimisation potts      :', bench%nu%opt_potts
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu envelope automask       :', bench%nu%env_automask
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu envelope segmentation   :', bench%nu%env_segment
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu envelope growth & edge  :', bench%nu%env_grow
        write(fnr,'(a,1x,f0.3)') 'rec_assemble nu envelope write          :', bench%nu%env_write
        write(fnr,'(a,1x,f0.3)') 'rec_assemble reference set read         :', bench%rt_refset_read
        call write_rec3D_assembly_common(fnr, bench%rt_read + bench%rt_sum, bench%rt_chain + bench%rt_chain_check, &
            &bench%rt_support + bench%rt_op_setup + sum(bench%rt_finalize) + sum(bench%rt_solve) + &
            &bench%rt_prior_resolve + bench%rt_finish + bench%rt_fsc + bench%rt_map_output, &
            &bench%rt_nu_filter + bench%rt_nu_handoff, bench%rt_proj_write, bench%rt_tot)
        call fclose(fnr)

    contains

        ! each state's steps that crossed to or from a device: the bytes of every kind and the seconds
        subroutine write_state_transfers
            character(len=:), allocatable :: label
            integer :: istate, istep
            if( .not. allocated(bench%xfer) ) return
            do istate = 1, size(bench%xfer, 2)
                do istep = 1, REC_NXFER
                    if( bench%xfer(istep,istate)%calls() < 1_int64 ) cycle
                    label = 'rec_assemble state '//int2str(istate)//' '//trim(REC_XFER_NAMES(istep))
                    write(fnr,'(a,i0)')   label//' GPU bytes sent: ',    bench%xfer(istep,istate)%total_sent()
                    write(fnr,'(a,i0)')   label//' GPU bytes fetched: ', bench%xfer(istep,istate)%total_fetched()
                    write(fnr,'(a,f0.4)') label//' GPU device wait (s): ', bench%xfer(istep,istate)%wait_seconds()
                    write(fnr,'(a,f0.4)') label//' GPU host-device copies (s): ', bench%xfer(istep,istate)%copy_seconds()
                end do
            end do
        end subroutine write_state_transfers

    end subroutine write_rec_assemble_bench

end module simple_rec3D_master
