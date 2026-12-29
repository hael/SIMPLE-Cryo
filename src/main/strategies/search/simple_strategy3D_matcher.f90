!@descr: high-level particle matching and partial-reconstruction orchestration for refine3D workers
module simple_strategy3D_matcher
use, intrinsic :: iso_fortran_env, only: int64, real64
use simple_pftc_srch_api
use simple_matcher_refvol_utils
use simple_matcher_ptcl_batch
use simple_strategy3D_alloc,        only: clean_strategy3D, prep_strategy3D, closest_direction, s3D
use simple_matcher_gpu_ptcls,       only: gpu_ptcl_flow
use simple_gpu_array_device,        only: gpu_array
use simple_gpu_device,              only: release_gpu_cache
use simple_binoris_io,              only: binwrite_oritab
use simple_builder,                 only: builder
use simple_eo_partition,            only: ensure_field_halves
use simple_eul_prob_tab,            only: eul_prob_tab
use simple_eul_prob_tab_neigh,      only: eul_prob_tab_neigh, neigh_match_form, NEIGH_MATCH_NONE, NEIGH_MATCH_WALK
use simple_eul_prob_tab_utils,      only: prob_insert_poses, insert_cone_from_fsc, prob_readout, prob_readout_fname, &
    &prob_fill_profile, write_fill_profile_bench, &
    &write_prob_readout, PROB_READOUT_3D_DENSE, PROB_READOUT_3D_NEIGH
use simple_rec3D_exec,              only: rec3D_worker_exec
use simple_matcher_smpl_and_lplims, only: sample_ptcls4iter3D, master_draws_sample3D, sample_ptcls4prob3D
use simple_qsys_funs,               only: qsys_declare_part_finished
use simple_bench_io,                only: open_bench_report
use simple_matcher_gpu_pass,        only: matcher_gpu_pass
use simple_syslib,                  only: get_peak_rss_bytes, get_current_rss_bytes, get_node_mem_in_use_bytes, &
    &memory_sample, cpu_list, get_current_footprint_bytes
use simple_matcher_ptcl_io,         only: ptcl_read_counts, ptcl_read_counts_now, ptcl_read_counts_since, &
    &write_ptcl_read_bench_context, ptcl_read_session, fill_pass_buffer, release_pass_buffer, &
    &pass_buffer_status_name, pass_buffer_bytes, pass_spectra
use simple_strategy3D_eval,         only: strategy3D_eval
use simple_master_layout,           only: ptcl_buffer_budget
use simple_allocation_record,       only: allocation_record
use simple_strategy3D_greedy_sub,   only: strategy3D_greedy_sub
use simple_strategy3D_greedy,       only: strategy3D_greedy
use simple_strategy3D_greedy_inpl,  only: strategy3D_greedy_inpl
use simple_strategy3D_prob,         only: strategy3D_prob
use simple_strategy3D_cont,         only: strategy3D_cont
use simple_cartft_pose_opt,         only: cartft_pose_work
use simple_strategy3D_shc,          only: strategy3D_shc
use simple_strategy3D_srch,         only: strategy3D_spec, view_solve
use simple_shiftmap_srch,           only: setup_shiftmap_srch
use simple_matcher_2Dprep,          only: ptcl_on_disk
use simple_strategy3D,              only: strategy3D
use simple_type_defs,               only: OBJFUN_EUCLID
use simple_matcher_memory,          only: matcher_memory_terms, matcher_batch_capacity, matcher_block_kernel_bytes,&
    &matcher_shiftmap_bytes, matcher_map_rows, matcher_block_work
use simple_cartft_calc,             only: cartft_calc
use simple_memory_monitor,          only: mem_report, mem_span_begin, mem_span_end
implicit none

public :: refine3D_exec, run_all_strategy3D_matcher_tests
private
#include "simple_local_flags.inc"

type :: refine3D_ctrl
    character(len=:), allocatable :: refine_mode
    character(len=:), allocatable :: oritype
    logical                       :: do_write_partial_recs
    logical                       :: do_prob_align
    logical                       :: do_sigma_mode
    logical                       :: do_emit_sigma
    logical                       :: do_write_oris
    logical                       :: do_bench
    logical                       :: do_keep_spectra ! the particles' cropped spectra are prepared once and kept
    logical                       :: do_pipeline     ! the probabilistic pipeline: the fill and the selection per batch, in this process
  contains
end type refine3D_ctrl

type :: strategy3D_per_ptcl
    class(strategy3D), pointer :: ptr => null()
end type strategy3D_per_ptcl

! one pass over a partition's particles: what it was asked, its batches, its search state, its outputs and its record
type :: strategy3D_matcher
    private
    ! the caller's, for the pass's time
    class(parameters),         pointer     :: params => null()
    class(builder),            pointer     :: build  => null()
    class(cmdline),            pointer     :: cline  => null()
    integer                                :: which_iter
    logical                                :: l_write_partial_recs
    class(eul_prob_tab),       allocatable :: eulprob_obj_part ! the part's assignment (a neighbourhood table on the pipeline's prob_neigh route)
    type(prob_insert_poses)                :: extra_poses      ! the weighted insertion's poses of this part (topk > 1)
    type(matcher_gpu_pass)                 :: gpu_pass         ! the pass's route, budget and traffic, and its steps on the card
    logical                                :: l_match_step, l_view_step, l_rows_step, l_poses_step, l_card_resid, l_card_view_resid
    integer(int64)                         :: gpu_cache_active, gpu_cache_left
    type(strategy3D_per_ptcl), allocatable :: strategy3Dsrch(:)
    type(strategy3D_spec),     allocatable :: strategy3Dspecs(:)
    type(image),               allocatable :: ptcl_match_imgs(:), ptcl_match_imgs_pad(:)
    integer,                   allocatable :: batches(:,:), cnt_greedy(:), cnt_all(:), pinds(:)
    real,                      allocatable :: incr_shifts(:,:)
    ! the committed poses' view solves (cont_view): a valid solve's point gives the sigma2 residual on its own section;
    type(view_solve),          allocatable :: view_sol(:)
    integer,                   allocatable :: disk_njoint_b(:) ! per particle of the batch: continuous solves the disk demoted
    type(cartft_calc),         allocatable :: cftc_view        ! the B-spline references of the view refinement (cont_view)
    integer(int64)                         :: view_counts(4)   ! view solves, sections cut, cost evaluations, those on the device
    integer(int64)                         :: disk_njoint
    type(refine3D_ctrl)                    :: ctrl
    real                                   :: frac_greedy
    integer                                :: nbatches, batchsz_max, batch_start, batch_end, batchsz
    integer                                :: fnr, nptcls2update, alloc_status
    type(memory_sample)                    :: rec_sample
    type(memory_sample)                    :: pass_sample      ! a part's resident-set peak over its pass
    type(allocation_record)                :: alloc            ! a planned part's allocation
    character(len=:),          allocatable :: launch_cores     ! the cores the process may run on before its first region
    logical                                :: l_alloc
    integer                                :: band_used(2)
    integer(int64)                         :: held_start       ! the process's footprint when the pass starts
    integer(int64)                         :: held_host        ! what it holds of the host's memory then
    logical                                :: has_been_searched
    logical                                :: l_map_classic
    ! benchmarking
    integer(int64)                         :: peak_rss, rss_after_teardown, rss_after_reconstruction
    real(real64)                           :: peak_rss_gib, rss_after_teardown_gib, rss_after_reconstruction_gib
    integer(timer_int_kind)                :: t_startup, t_build_batch_ptcls, t_prep_orisrch, t_align, t_rec, t_tot, t_projio
    integer(timer_int_kind)                :: t_alloc_ptcl_imgs
    integer(timer_int_kind)                :: t_prep_refs, t_memoize_refs, t_sigma2_write
    real(dp)                               :: rt_startup, rt_build_batch_ptcls, rt_prep_orisrch, rt_align, rt_rec, rt_tot, rt_projio
    real(dp)                               :: rt_alloc_ptcl_imgs
    real(dp)                               :: rt_prep_refs, rt_memoize_refs, rt_rec_accum, rt_rec_write, rt_sigma2_write
    type(ptcl_read_counts)                 :: reads0, reads_srch, reads_rec, reads_fill
    type(ptcl_read_session)                :: reads
    integer(int64)                         :: buffer_budget, buffer_bytes
    integer(int64)                         :: gpu_resident     ! the device's resident bytes once the references are loaded
    integer                                :: buffer_status
    integer                                :: nspectra_made    ! the pass's spectra made from raw images
    integer(timer_int_kind)                :: t_fill, t_cart_refs
    real(dp)                               :: rt_fill, rt_cart_refs
    ! the start-up's halves check, sample and batches, and what the worker did before the pass
    integer(timer_int_kind)                :: t_step
    real(dp)                               :: rt_halves = 0., rt_sample = 0., rt_batches = 0.
    real(dp)                               :: setup_secs(6) = 0.
    logical                                :: l_setup       = .false.
    ! busy time of the search per thread, and the Cartesian solves' work per thread
    type(cartft_pose_work),    allocatable :: cont_work(:)
    real(dp),                  allocatable :: ts_thr(:)
    integer,                   allocatable :: pinds_glob(:)
    type(cartft_pose_work)                 :: cont_work_sum
    real(dp)                               :: ts_search, wall_search, t_region
    integer(int64)                         :: cart_ref_bytes, pipeline_bytes, pipeline_budget, fixed_bytes, particle_bytes
    integer                                :: nthr_team
    real(dp)                               :: rt_fill_tab, rt_assign
    type(prob_fill_profile)                :: fill_prof
    integer(timer_int_kind)                :: t_fill_tab, t_assign
    real                                   :: lp_cone
    integer                                :: neff_nglob, neff_rank0
    ! refine=shc: the greedy scans and the climbs of the pass, the references the climbs evaluated, the climbs that
    ! evaluated all, the active references of one search, and the climbs' thread-seconds by step
    integer(int64)                         :: shc_counts(4)
    integer                                :: shc_nrefs_active
    real(dp)                               :: shc_secs(3)
  contains
    procedure          :: new
    procedure          :: kill
    procedure, private :: finish_empty
    procedure, private :: prepare_references
    procedure, private :: prepare_search
    procedure, private :: search_batches
    procedure, private :: close_search
    procedure, private :: release_alignment
    procedure, private :: finish
    procedure, private :: pass_demand
    procedure, private :: write_part_resources
    procedure, private :: write_bench_file
    procedure, private :: init_ctrl
    procedure, private :: ensure_even_odd_partition
    procedure, private :: write_empty_readout
    procedure, private :: sample_particles_for_update
    procedure, private :: choose_gpu_steps
    procedure, private :: prepare_particles_batches
    procedure, private :: prepare_refs_sigmas_and_pftc
    procedure, private :: begin_pipeline
    procedure, private :: pipeline_batch
    procedure, private :: batch_residuals_on_card
    procedure, private :: batch_view_residuals_on_card
    procedure, private :: build_batch_particles_local
    procedure, private :: choose_and_run_strategy
    procedure, private :: on_disk_classic
    procedure, private :: maybe_write_orientations
end type strategy3D_matcher

interface
    ! white-box tests (submodule simple_strategy3D_matcher_tester, built only with BUILD_TESTS=ON)
    module subroutine run_all_strategy3D_matcher_tests()
    end subroutine run_all_strategy3D_matcher_tests
    module subroutine new( self, params, build, cline, which_iter, l_write_partial_recs )
        class(strategy3D_matcher), target, intent(inout) :: self
        class(parameters),         target, intent(inout) :: params
        class(builder),            target, intent(inout) :: build
        class(cmdline),            target, intent(inout) :: cline
        integer,                           intent(in)    :: which_iter
        logical,                           intent(in)    :: l_write_partial_recs
    end subroutine new
    module subroutine finish_empty( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine finish_empty
    module subroutine prepare_references( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine prepare_references
    module subroutine prepare_search( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine prepare_search
    module subroutine search_batches( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine search_batches
    module subroutine close_search( self, readout )
        class(strategy3D_matcher), target,   intent(inout) :: self
        type(prob_readout),        optional, intent(out)   :: readout
    end subroutine close_search
    module subroutine release_alignment( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine release_alignment
    module subroutine finish( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine finish
    module subroutine kill( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine kill
    module subroutine pass_demand( self, gpu_cache, held, d )
        use simple_resource_demand, only: demand
        class(strategy3D_matcher), target, intent(inout) :: self
        integer(int64),                    intent(in)    :: gpu_cache, held
        class(demand),                     intent(inout) :: d
    end subroutine pass_demand
    module subroutine write_part_resources( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine write_part_resources
    module subroutine write_bench_file( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine write_bench_file
    module subroutine init_ctrl( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine init_ctrl
    module subroutine ensure_even_odd_partition( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine ensure_even_odd_partition
    module subroutine write_empty_readout( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine write_empty_readout
    module subroutine sample_particles_for_update( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine sample_particles_for_update
    module subroutine choose_gpu_steps( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine choose_gpu_steps
    module subroutine prepare_particles_batches( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine prepare_particles_batches
    module subroutine prepare_refs_sigmas_and_pftc( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine prepare_refs_sigmas_and_pftc
    module subroutine begin_pipeline( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine begin_pipeline
    module subroutine pipeline_batch( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine pipeline_batch
    module subroutine batch_residuals_on_card( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine batch_residuals_on_card
    module subroutine batch_view_residuals_on_card( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine batch_view_residuals_on_card
    module subroutine build_batch_particles_local( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine build_batch_particles_local
    module subroutine choose_and_run_strategy( self, iptcl, iptcl_batch, ithr, has_been_searched)
        class(strategy3D_matcher), target, intent(inout) :: self
        integer,                           intent(in)    :: iptcl, iptcl_batch, ithr
        logical,                           intent(in)    :: has_been_searched
    end subroutine choose_and_run_strategy
    module function on_disk_classic( self, iptcl ) result( l_on_disk )
        class(strategy3D_matcher), target, intent(inout) :: self
        integer,                           intent(in)    :: iptcl
        logical :: l_on_disk
    end function on_disk_classic
    module subroutine maybe_write_orientations( self )
        class(strategy3D_matcher), target, intent(inout) :: self
    end subroutine maybe_write_orientations
end interface

contains

    ! readout: the probabilistic assignment's readout record (the caller stores the state readout for the statistics
    ! file); empty in the other modes. setup_secs: a distributed part's seconds before the pass, for its record: the
    ! JOB's exchange and command line on a resident lane, the worker's parameters, project read, general and 3D toolbox
    subroutine refine3D_exec( params, build, cline, which_iter, converged, l_write_partial_recs, readout, setup_secs )
        class(parameters),  target,   intent(inout) :: params
        class(builder),     target,   intent(inout) :: build
        class(cmdline),     target,   intent(inout) :: cline
        integer,                      intent(in)    :: which_iter
        logical,                      intent(inout) :: converged
        logical,                      intent(in)    :: l_write_partial_recs
        type(prob_readout), optional, intent(out)   :: readout
        real(dp),           optional, intent(in)    :: setup_secs(6)
        type(strategy3D_matcher), target :: pass
        converged = .false.
        call pass%new(params, build, cline, which_iter, l_write_partial_recs)
        if( present(setup_secs) )then
            pass%setup_secs = setup_secs
            pass%l_setup    = .true.
        endif
        if( pass%nptcls2update < 1 )then
            call pass%finish_empty
            converged = .true.
            call pass%kill
            return
        endif
        call pass%prepare_references
        call pass%prepare_search
        call pass%search_batches
        call pass%close_search(readout)
        call pass%release_alignment
        call pass%finish
        call pass%kill
    end subroutine refine3D_exec

end module simple_strategy3D_matcher
