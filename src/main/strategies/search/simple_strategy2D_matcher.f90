!@descr: high-level search routines for the refine2D and solve2D applications
module simple_strategy2D_matcher
use, intrinsic :: iso_fortran_env, only: int64
use simple_pftc_srch_api
use simple_classaverager
use simple_binoris_io,                only: binwrite_oritab
use simple_eo_partition,              only: ensure_field_halves
use simple_strategy2D_alloc,          only: clean_strategy2D, prep_strategy2D_batch, prep_strategy2D_glob, &
    s2D, set_strategy2D_stoch_bound, is_fresh_2D_start, prep_strategy2D_inpl_bank
use simple_builder,                   only: builder
use simple_qsys_funs,                 only: qsys_declare_part_finished
use simple_syslib,                    only: get_peak_rss_bytes, get_node_mem_in_use_bytes, memory_sample, get_current_footprint_bytes
use simple_memory_monitor,            only: mem_span_begin, mem_span_end
use simple_matcher_ptcl_io,           only: ptcl_read_counts, ptcl_read_counts_now, ptcl_read_counts_since, &
    &write_ptcl_read_bench_context, ptcl_read_session, release_pass_buffer, drop_kept_spectra, &
    &pass_buffer_status_name, pass_buffer_bytes, pass_spectra, BUFFER_OFF
use simple_master_layout,             only: ptcl_buffer_budget, ptcl_store_budget
use simple_allocation_record,         only: allocation_record
use simple_eul_prob_tab_utils,        only: prob_readout, prob_readout_fname, write_prob_readout, PROB_READOUT_2D_DENSE, &
    &prob_fill_profile, write_fill_profile_bench, &
    &PROB_READOUT_2D_SPARSE, prob_insert_inpl
use simple_matcher_memory,            only: matcher_memory_terms, matcher_batch_capacity
use simple_strategy2D,                only: strategy2D_per_ptcl
use simple_matcher_pftc_prep,         only: prep_pftc4align2D
use simple_matcher_smpl_and_lplims,   only: set_bp_range2d, sample_ptcls4update2D, refine2D_requires_full_assignment, &
    refine2D_blends_carryover, master_draws_sample2D, sample_ptcls4prob2D
use simple_matcher_ptcl_batch,        only: alloc_ptcl_imgs, build_batch_particles2D, clean_batch_particles2D, &
    &write_sigma2_bench_context, write_sigma2_bench_timings, crop_particles2D, check_pass_team, fill_pass_spectra
use simple_imgarr_utils,              only: alloc_imgarr
use simple_strategy2D_greedy,         only: strategy2D_greedy
use simple_strategy2D_greedy_smpl,    only: strategy2D_greedy_smpl
use simple_strategy2D_inpl,           only: strategy2D_inpl
use simple_strategy2D_inpl_smpl,      only: strategy2D_inpl_smpl
use simple_strategy2D_snhc,           only: strategy2D_snhc
use simple_strategy2D_snhc_smpl,      only: strategy2D_snhc_smpl
use simple_strategy2D_snhc_smpl_many, only: strategy2D_snhc_smpl_many
use simple_strategy2D_prob,           only: strategy2D_prob
use simple_strategy2D_srch,           only: strategy2D_spec
use simple_strategy2D_tseries,        only: strategy2D_tseries
use simple_eul_prob_tab2D,            only: eul_prob_tab2D
use simple_shiftmap_srch,             only: setup_shiftmap_srch
use simple_matcher_2Dprep,            only: ptcl_on_disk
use simple_matcher_gpu_pass,          only: matcher_gpu_pass, poses2D_form
use simple_strategy3D_alloc,          only: clean_strategy3D
use simple_gpu_array_device,          only: gpu_array
use simple_cavg_sum_device,           only: cavg_sum_setup
use simple_gpu_device,                only: release_gpu_cache
use simple_part_exchange,             only: part_exchange
use simple_qsys_resident_lane,        only: resident_job_exchange, in_resident_lane
implicit none

public :: refine2D_exec
private
#include "simple_local_flags.inc"

type :: refine2D_ctrl
    character(len=:), allocatable :: refine_flag
    logical                       :: l_sample_updates
    logical                       :: l_frac_restore
    logical                       :: l_ctf
    logical                       :: l_snhc
    logical                       :: l_stream
    logical                       :: l_greedy
    logical                       :: l_np_cls_defined
    logical                       :: l_prob_align
    logical                       :: l_restore_cavgs
    logical                       :: l_require_full_assignment
    logical                       :: l_crop_sums
    logical                       :: l_pipeline ! the probabilistic pipeline: the fill, the class draw and the in-plane insertion per batch
    logical                       :: do_bench
end type refine2D_ctrl

contains

    ! is the prime2D algorithm: samples, searches, accumulates the class sums and writes the orientations
    ! and sigma2 rows; a distributed worker writes its class-sum contribution, shared memory returns with the sums in
    ! the class averager for the strategy to restore. l_frac: whether this iteration blends carried class sums
    subroutine refine2D_exec( params, build, cline, which_iter, l_frac )
        use simple_decay_funs, only: extremal_decay2D
        use simple_node,       only: host_bytes_held
        class(parameters), target, intent(inout) :: params
        class(builder),    target, intent(inout) :: build
        class(cmdline),            intent(inout) :: cline
        integer,                   intent(in)    :: which_iter
        logical,                   intent(out)   :: l_frac
        type(strategy2D_per_ptcl), allocatable :: strategy2Dsrch(:)
        real,                      allocatable :: incr_shifts(:,:)
        integer,                   allocatable :: pinds(:), batches(:,:)
        type(eul_prob_tab2D),      target      :: eulprob_obj_part
        type(prob_insert_inpl),    target      :: inpl_ins
        class(matcher_gpu_pass),   allocatable :: gpu_pass
        integer,                   allocatable :: pinds_glob(:)
        real(dp),                  allocatable :: ts_thr(:)
        type(image),               allocatable :: ptcl_imgs(:), ptcl_match_imgs(:), ptcl_match_imgs_pad(:)
        class(builder),            pointer     :: b_ptr
        class(parameters),         pointer     :: p_ptr
        type(refine2D_ctrl)     :: ctrl
        type(ori)               :: orientation
        type(strategy2D_spec)   :: strategy2Dspec
        real                    :: frac_srch_space, neigh_frac
        logical                 :: l_map_classic
        logical                 :: l_card      ! the pass's particles are prepared, scored and summed on the GPU
        type(allocation_record) :: alloc       ! a planned part's allocation
        logical                 :: l_alloc
        logical                 :: l_match_step, l_rows_step, l_poses_step ! the pass's steps with a form on the card
        type(memory_sample)     :: pass_sample ! a part's resident-set peak over its pass
        integer(int64)          :: held_start  ! what the process holds when its pass starts
        integer(int64)          :: held_host   ! and of the host's memory, without the GPU library's buffers
        integer                 :: iptcl, fnr, iptcl_map, iptcl_batch, ibatch, nptcls2update, inpl_mmax
        integer                 :: neff_nglob, neff_rank0
        integer                 :: batchsz_max, batchsz, nbatches, batch_start, batch_end, ithr, nthr_team
        real(dp)                :: t_region, t_ptcl
        type(ptcl_read_counts)  :: reads0, reads_srch, reads_fill
        type(ptcl_read_session) :: reads
        integer(int64)          :: pipeline_bytes, pipeline_budget, fixed_bytes, particle_bytes
        integer(int64)          :: buffer_budget, buffer_bytes
        integer                 :: buffer_status, nspectra_made, nspectra_kept
        real(dp)                :: rt_fill_spectra
        integer(int64)          :: gpu_cache_active, gpu_cache_left
        real(dp)                :: rt_startup, rt_alloc_ptcl_imgs2D, rt_prep_pftc_refs2D
        real(dp)                :: rt_build_batch_particles2D, rt_align, rt_cavg, rt_tot
        real(dp)                :: rt_cavg_interp_splat, rt_sigma2_write, rt_fill_tab, rt_assign
        real(dp)                :: rt_sums_fetch, rt_contrib_convert, rt_contrib_publish
        type(prob_fill_profile) :: fill_prof
        type(part_exchange), pointer :: exch
        real(dp)                :: ts_search, wall_search, ts_sums, wall_sums
        integer(timer_int_kind) :: t_startup, t_alloc_ptcl_imgs2D, t_prep_pftc_refs2D
        integer(timer_int_kind) :: t_build_batch_particles2D, t_align, t_cavg, t_tot, t_sigma2_write, t_fill_tab, t_assign
        integer(timer_int_kind) :: t_fill_spectra
        p_ptr => params
        b_ptr => build
        call check_pass_team('refine2D_exec')
        call init_ctrl()
        ! a resident lane runs many passes: its part's peak is the pass's, not the process's; the spectra it kept
        ! count as the pass's own
        held_start = max(0_int64, get_current_footprint_bytes() - pass_spectra%used_bytes())
        held_host  = max(0_int64, host_bytes_held() - pass_spectra%used_bytes())
        if( p_ptr%l_distr_worker ) call mem_span_begin
        if( ctrl%do_bench )then
            t_startup = tic()
            t_tot     = t_startup
        endif
        frac_srch_space = b_ptr%spproj_field%get_avg('frac')
        call sample_particles_for_update()
        call compute_neigh_frac( neigh_frac )
        if( file_exists(p_ptr%frcs) ) call b_ptr%clsfrcs%read(p_ptr%frcs)
        call ensure_even_odd_partition()
        call prepare_class_averages_and_restoration()
        call set_bp_range2D(p_ptr, b_ptr, cline, which_iter, frac_srch_space)
        call prepare_batches()
        call cavger_init_online(batchsz_max, cropped_ptcls=ctrl%l_crop_sums)
        if( ctrl%do_bench )then
            rt_startup                 = toc(t_startup)
            rt_build_batch_particles2D = 0.0
            t_alloc_ptcl_imgs2D        = tic()
        endif
        ! ptcl_imgs holds the images handed to class-average restoration; cropped (made in memory) they are at
        ! box_crop
        if( ctrl%l_crop_sums )then
            call alloc_ptcl_imgs(p_ptr, b_ptr, ptcl_match_imgs, ptcl_match_imgs_pad, batchsz_max)
            call alloc_imgarr(batchsz_max, [p_ptr%box_crop, p_ptr%box_crop, 1], p_ptr%smpd_crop, ptcl_imgs)
        else
            call alloc_ptcl_imgs(p_ptr, b_ptr, ptcl_match_imgs, ptcl_match_imgs_pad, batchsz_max)
            call alloc_imgarr(batchsz_max, [p_ptr%box, p_ptr%box, 1], p_ptr%smpd, ptcl_imgs)
        endif
        if( ctrl%do_bench )then
            rt_alloc_ptcl_imgs2D = toc(t_alloc_ptcl_imgs2D)
            t_prep_pftc_refs2D   = tic()
        endif
        call set_strategy2D_stoch_bound(params%ncls, neigh_frac)
        call prepare_alignment_references(batchsz_max)
        call open_gpu_pass()
        if( ctrl%do_bench ) rt_prep_pftc_refs2D = toc(t_prep_pftc_refs2D)
        call prep_strategy2D_glob(p_ptr, b_ptr%spproj, b_ptr%pftc%get_nrots(), neigh_frac)
        ! a classic stage without shifts reads its classes' scores from the card, loaded once the classes are known, and
        ! an exhaustive search with shifts its poses
        if( gpu_pass%l_poses )then
            call gpu_pass%load_poses2D(p_ptr, b_ptr%pftc, batchsz_max)
        else
            call gpu_pass%load_rows2D(p_ptr, b_ptr%pftc, batchsz_max)
        endif
        if( ctrl%l_pipeline ) call setup_inpl_insertion()
        ! the polar shift map of the classic modes under the key
        l_map_classic = p_ptr%l_centring .and. (.not. p_ptr%l_prob_align_mode) .and. trim(p_ptr%tseries) /= 'yes'
        if( l_map_classic .and. .not. gpu_pass%l_poses ) call setup_shiftmap_srch(p_ptr, b_ptr)
        if( L_VERBOSE_GLOB ) write(logfhandle,'(A)') '>>> STRATEGY2D OBJECTS ALLOCATED'
        if( ctrl%l_pipeline )then
            ! a partition without a sampled particle runs no batch, so no pipeline; a distributed part without one
            ! publishes a zero readout record (the master merges every part's)
            if( nptcls2update > 0 )then
                call begin_pipeline()
            else if( p_ptr%l_distr_worker )then
                call write_empty_readout()
            endif
        endif
        ! after the loads: a pass whose search is on the GPU holds its particles and its class sums there
        l_card = allocated(gpu_pass%ptcls)
        allocate(strategy2Dsrch(batchsz_max))
        call reads%new(p_ptr)
        call reads%expect(pinds(1:nptcls2update))
        call open_kept_spectra()
        if( ctrl%do_bench ) reads0 = ptcl_read_counts_now()
        rt_align = 0.0
        rt_cavg  = 0.0
        rt_cavg_interp_splat = 0.0
        rt_sums_fetch        = 0.0
        rt_contrib_convert   = 0.0
        rt_contrib_publish   = 0.0
        rt_fill_tab = 0.0
        fill_prof   = prob_fill_profile()
        rt_assign   = 0.0
        ! busy time per thread of the team the search runs on
        nthr_team = omp_get_max_threads()
        allocate(ts_thr(nthr_team), source=0.d0)
        ts_search   = 0.d0
        wall_search = 0.d0
        ts_sums     = 0.d0
        wall_sums   = 0.d0
        do ibatch = 1, nbatches
            batch_start = batches(ibatch,1)
            batch_end   = batches(ibatch,2)
            batchsz     = batch_end - batch_start + 1
            call build_batch_particles_local()
            if( ctrl%l_pipeline ) call pipeline_batch()
            if( ctrl%l_pipeline ) call inpl_ins%begin_batch()
            ! the committed classes' in-plane rows of particles held on the GPU, for the in-plane insertion
            if( ctrl%l_pipeline ) call gpu_pass%score_inpl_rows2D(p_ptr, b_ptr, eulprob_obj_part,&
                &pinds(batch_start:batch_end), batch_start)
            call prep_strategy2D_batch( p_ptr, b_ptr%spproj, which_iter, batchsz, pinds(batch_start:batch_end), &
                &l_order=.not. ctrl%l_prob_align )
            if( ctrl%do_bench ) t_align = tic()
            if( gpu_pass%l_poses )then
                call gpu_pass%score_poses2D(p_ptr, b_ptr%pftc, b_ptr%spproj_field, pinds(batch_start:batch_end), batch_start)
            else
                call gpu_pass%score_rows2D(b_ptr%pftc, pinds(batch_start:batch_end))
                ! on a pass of rows with its particles held on the GPU, the score each search starts from
                if( .not. ctrl%l_pipeline ) call gpu_pass%score_start_poses2D(p_ptr, b_ptr, pinds(batch_start:batch_end))
            endif
            t_region = omp_get_wtime()
            ! Preserve initialized lifecycle flags and pointers in each thread's working objects. A particle's cost
            ! varies, so the schedule is dynamic: a particle is searched whole by one thread, so the order changes
            ! only which thread, and so which random draws, it meets
            !$omp parallel do private(iptcl,iptcl_batch,iptcl_map,ithr,t_ptcl)&
            !$omp firstprivate(orientation,strategy2Dspec)&
            !$omp default(shared) schedule(dynamic) proc_bind(close)
            do iptcl_batch = 1, batchsz
                t_ptcl     = omp_get_wtime()
                iptcl_map  = batch_start + iptcl_batch - 1
                iptcl      = pinds(iptcl_map)
                call allocate_strategy_for_particle(iptcl, iptcl_batch)
                strategy2Dspec%iptcl       = iptcl
                strategy2Dspec%iptcl_batch = iptcl_batch
                strategy2Dspec%iptcl_map   = iptcl_map
                strategy2Dspec%stoch_bound = neigh_frac
                if( ctrl%l_prob_align ) strategy2Dspec%eulprob_obj_part2D => eulprob_obj_part
                if( ctrl%l_pipeline ) strategy2Dspec%inpl_ins => inpl_ins
                call strategy2Dsrch(iptcl_batch)%ptr%new(p_ptr, strategy2Dspec, b_ptr)
                call strategy2Dsrch(iptcl_batch)%ptr%srch(b_ptr%spproj_field)
                incr_shifts(:,iptcl_batch) = strategy2Dsrch(iptcl_batch)%ptr%s%best_shvec
                if( p_ptr%cc_objfun == OBJFUN_EUCLID .and. .not. l_card )then
                    call b_ptr%spproj_field%get_ori(iptcl, orientation)
                    call orientation%set_shift(incr_shifts(:,iptcl_batch))
                    call b_ptr%esig%calc_sigma2(b_ptr%pftc, iptcl, orientation, 'class')
                end if
                call strategy2Dsrch(iptcl_batch)%ptr%kill
                deallocate(strategy2Dsrch(iptcl_batch)%ptr)
                ithr = omp_get_thread_num() + 1
                ts_thr(ithr) = ts_thr(ithr) + (omp_get_wtime() - t_ptcl)
            enddo
            !$omp end parallel do
            if( ctrl%l_pipeline ) call inpl_ins%end_batch(batchsz)
            ! particles held on the GPU: the residuals at the committed poses are taken there
            if( l_card .and. p_ptr%cc_objfun == OBJFUN_EUCLID ) call batch_residuals_on_card()
            wall_search = wall_search + (omp_get_wtime() - t_region)
            if( ctrl%do_bench )then
                rt_align = rt_align + toc(t_align)
                t_cavg   = tic()
            endif
            call restore_class_averages_for_batch()
            if( ctrl%do_bench ) rt_cavg = rt_cavg + toc(t_cavg)
        enddo
        if( l_card )then
            if( ctrl%do_bench ) t_cavg = tic()
            call take_class_sums_from_card()
            if( ctrl%do_bench )then
                rt_sums_fetch = toc(t_cavg)
                rt_cavg       = rt_cavg + rt_sums_fetch
            endif
        endif
        if( ctrl%l_pipeline .and. nptcls2update > 0 )then
            if( ctrl%l_pipeline ) call report_inpl_counts()
            call eulprob_obj_part%close_assignment
            if( ctrl%do_bench ) fill_prof = eulprob_obj_part%get_fill_profile()
        endif
        call reads%kill
        call release_pass_buffer
        ts_search = sum(ts_thr)
        deallocate(ts_thr)
        if( ctrl%do_bench ) reads_srch = ptcl_read_counts_since(reads0)
        if( ctrl%l_pipeline ) call inpl_ins%kill
        call cleanup_search_state(strategy2Dsrch, pinds, batches, eulprob_obj_part, orientation)
        rt_sigma2_write = 0.0
        if( p_ptr%cc_objfun == OBJFUN_EUCLID )then
            if( ctrl%do_bench ) t_sigma2_write = tic()
            call b_ptr%esig%write_sigma2
            if( ctrl%do_bench ) rt_sigma2_write = toc(t_sigma2_write)
        endif
        call write_orientations()
        if( l_distr_worker_glob )then
            ! the sums go to the exchange of this part's JOB
            exch => resident_job_exchange()
            if( ctrl%l_restore_cavgs ) call cavger_write_contribution(ctrl%l_frac_restore, exch, rt_contrib_convert, &
                &rt_contrib_publish)
            call cavger_kill
        endif
        l_frac = ctrl%l_frac_restore
        call b_ptr%esig%kill
        call b_ptr%pftc%kill
        ! the pass's last use of the card is over: its session is closed; a resident lane returns the library's cache
        ! when its part is done, a pass no lane runs returns it here
        call gpu_pass%release
        gpu_cache_active = -1_int64
        gpu_cache_left   = -1_int64
        if( .not. p_ptr%l_distr_worker .and. gpu_pass%on_gpu() ) call release_gpu_cache(gpu_cache_active, gpu_cache_left)
        call qsys_declare_part_finished(p_ptr, string('simple_strategy2D_matcher :: refine2D_exec'))
        if( p_ptr%l_distr_worker ) pass_sample = mem_span_end()
        call maybe_write_bench(which_iter)
        call gpu_pass%kill
        deallocate(gpu_pass)

    contains

        subroutine init_ctrl()
            ctrl%refine_flag       = trim(p_ptr%refine)
            ctrl%l_snhc            = str_has_substr(ctrl%refine_flag, 'snhc')
            ctrl%l_greedy          = str_has_substr(ctrl%refine_flag, 'greedy')
            ctrl%l_stream          = (trim(p_ptr%stream2d) == 'yes')
            ctrl%l_sample_updates  = p_ptr%l_update_frac
            ctrl%l_frac_restore    = refine2D_blends_carryover(p_ptr, which_iter)
            ctrl%l_prob_align      = p_ptr%l_prob_align_mode
            ctrl%l_restore_cavgs   = (trim(p_ptr%restore_cavgs) == 'yes')
            ctrl%l_require_full_assignment = refine2D_requires_full_assignment(p_ptr)
            ctrl%l_np_cls_defined  = cline%defined('nptcls_per_cls')
            ctrl%do_bench          = L_BENCH_GLOB
            if( p_ptr%extr_iter == 1 )then
                ctrl%l_greedy       = .true.
                ctrl%l_snhc         = .false.
            else if( p_ptr%extr_iter > p_ptr%extr_lim )then
                if( trim(ctrl%refine_flag) == 'snhc_smpl' ) ctrl%refine_flag = 'snhc'
            endif
            if( ctrl%l_stream )then
                if( ctrl%l_frac_restore )then
                    p_ptr%l_update_frac   = .true.
                    ctrl%l_sample_updates = .true.
                else
                    p_ptr%update_frac     = 1.0
                    p_ptr%l_update_frac   = .false.
                    ctrl%l_sample_updates = .false.
                endif
                if( trim(ctrl%refine_flag) == 'snhc' ) ctrl%refine_flag = 'snhc_smpl'
            endif
            ctrl%l_ctf = b_ptr%spproj%get_ctfflag('ptcl2D',iptcl=p_ptr%fromp) .ne. 'no'
            ! The class averages live at box_crop, so their sums take the Fourier-cropped particles, made in
            ! memory from the full-size read; the stream's 2D pool keeps the full-size path
            ctrl%l_crop_sums = crop_particles2D(p_ptr)
            ! the probabilistic pipeline runs on the caller's project, in shared memory and in every distributed part
            ! alike (the master draws the sample, a part reproduces its share and publishes its readouts)
            ctrl%l_pipeline  = ctrl%l_prob_align
            if( ctrl%l_pipeline .and. ctrl%l_stream .and. p_ptr%l_distr_worker )then
                THROW_HARD('the stream''s pool runs the classic 2D routes; a probabilistic part of it has no master sample; refine2D_exec')
            endif
        end subroutine init_ctrl

        ! a part without a sampled particle publishes a zero readout record (the master merges every part's and takes
        ! the class count from the parts that assigned)
        subroutine write_empty_readout()
            type(prob_readout) :: rec
            rec%route = merge(PROB_READOUT_2D_SPARSE, PROB_READOUT_2D_DENSE, trim(p_ptr%refine) == 'prob_neigh')
            call write_prob_readout(rec, prob_readout_fname(p_ptr%part, p_ptr%numlen))
        end subroutine write_empty_readout

        subroutine sample_particles_for_update()
            if( allocated(pinds) ) deallocate(pinds)
            if( ctrl%l_pipeline )then
                if( p_ptr%l_distr_worker )then
                    ! the distributed master drew this iteration's sample over the whole project (keyed); the part
                    ! reproduces its share (a partition may hold none of it) and notes its place in the sample for
                    ! the n_eff readout's rows, chosen by global rank
                    call b_ptr%spproj_field%sample4update_reprod([p_ptr%fromp,p_ptr%top], nptcls2update, pinds, &
                        &allow_empty=.true.)
                    call b_ptr%spproj_field%sample4update_reprod([1,p_ptr%nptcls], neff_nglob, pinds_glob, &
                        &allow_empty=.true.)
                    neff_rank0 = count(pinds_glob < p_ptr%fromp)
                    deallocate(pinds_glob)
                else
                    ! the project owner draws the iteration's sample (keyed) and prints the disk set; the stream's
                    ! and the chunks' rule of the full update is the strategy's
                    call sample_ptcls4prob2D(p_ptr, b_ptr, p_ptr%l_update_frac, nptcls2update, pinds)
                    neff_nglob = nptcls2update
                    neff_rank0 = 0
                endif
            else if( p_ptr%l_distr_worker .and. master_draws_sample2D(p_ptr) )then
                ! the distributed master drew this iteration's sample over the whole project
                call b_ptr%spproj_field%sample4update_reprod([p_ptr%fromp,p_ptr%top], nptcls2update, pinds, &
                    &allow_empty=.true.)
            else
                call sample_ptcls4update2D(p_ptr, b_ptr, [p_ptr%fromp,p_ptr%top], ctrl%l_sample_updates, nptcls2update, pinds)
            endif
        end subroutine sample_particles_for_update

        subroutine compute_neigh_frac(neighfrac)
            real, intent(out) :: neighfrac
            neighfrac = 0.0
            if( p_ptr%extr_iter > p_ptr%extr_lim )then
                ! done
            else
                if( ctrl%l_snhc )then
                    neighfrac = extremal_decay2D( p_ptr%extr_iter, p_ptr%extr_lim )
                    if( L_VERBOSE_GLOB ) write(logfhandle,'(A,F8.2)') &
                        '>>> STOCHASTIC NEIGHBOURHOOD SIZE(%):', 100.0*(1.0-neighfrac)
                endif
            endif
        end subroutine compute_neigh_frac

        ! batches of the particles to update; a partition without any still runs the pass (no batch), which writes
        ! its orientations, sigma2 range and empty class sums with the references' centering offsets
        subroutine prepare_batches()
            integer :: nthreads, preferred, alloc_status
            pipeline_bytes = 0_int64
            ! a part of a planned layout takes its buffer's budget and its share of the GPU from its allocation record
            l_alloc = .false.
            if( p_ptr%l_distr_worker )then
                call alloc%read_part(alloc_status)
                l_alloc = alloc_status == 0
            endif
            if( l_alloc )then
                pipeline_budget = ptcl_buffer_budget(p_ptr, b_ptr%spproj, alloc)
            else
                pipeline_budget = ptcl_buffer_budget(p_ptr, b_ptr%spproj)
            endif
            call open_gpu_route2D()
            if( nptcls2update < 1 )then
                batchsz_max = 1
                nbatches    = 0
                allocate(batches(0,2))
            else
                batchsz_max = min(nptcls2update, p_ptr%nthr * BATCHTHRSZ)
                if( l_match_step .or. l_rows_step ) call gpu_pass%cut_batch(p_ptr, p_ptr%ncls, 1, l_match_step .or. l_poses_step, batchsz_max, &
                    &box_sums=merge(p_ptr%box_crop, p_ptr%box, ctrl%l_crop_sums))
                if( ctrl%l_pipeline )then
                    nthreads = 1
                    !$ nthreads = omp_get_max_threads()
                    call matcher_memory_terms(p_ptr, p_ptr%ncls, nptcls2update, nthreads, &
                        &merge(p_ptr%box_crop,p_ptr%box,ctrl%l_crop_sums), fixed_bytes, particle_bytes)
                    preferred   = batchsz_max
                    batchsz_max = matcher_batch_capacity(nptcls2update, preferred, nthreads, pipeline_budget, &
                        &fixed_bytes, particle_bytes)
                    if( batchsz_max < preferred ) write(logfhandle,'(A,I0,A,I0,A,I0,A)') &
                        &'>>> MEMORY BUDGET: alignment batch reduced from ', preferred, ' to ', batchsz_max, &
                        &' particles (', pipeline_budget, ' bytes); refine2D_exec'
                endif
                nbatches    = 1 + (nptcls2update - 1) / batchsz_max
                batches     = split_nobjs_even(nptcls2update, nbatches)
                batchsz_max = maxval(batches(:,2) - batches(:,1) + 1)
                if( ctrl%l_pipeline ) pipeline_bytes = fixed_bytes + int(batchsz_max,int64)*particle_bytes
            endif
            allocate(incr_shifts(2,batchsz_max), source=0.0)
        end subroutine prepare_batches

        ! a worker stops without halves; shared memory makes the project's partition
        subroutine ensure_even_odd_partition()
            call ensure_field_halves(b_ptr%spproj, p_ptr%oritype, p_ptr%projfile)
        end subroutine ensure_even_odd_partition

        subroutine prepare_class_averages_and_restoration()
            call cavger_new(p_ptr, b_ptr)
            if( .not. cline%defined('refs') )then
                THROW_HARD('need refs to be part of command line for refine2D execution')
            endif
            call cavger_read_all
        end subroutine prepare_class_averages_and_restoration

        subroutine prepare_alignment_references(batchsz_max)
            integer, intent(in) :: batchsz_max
            if( str_has_substr(ctrl%refine_flag, '_many') )then
                call prep_pftc4align2D(p_ptr, b_ptr, ptcl_match_imgs_pad, batchsz_max, which_iter, &
                                        &nmany_refs=s2D%snhc_nrefs_bound)
            else
                call prep_pftc4align2D(p_ptr, b_ptr, ptcl_match_imgs_pad, batchsz_max, which_iter)
            endif
        end subroutine prepare_alignment_references

        ! The pass's route, opened before the batches are cut to its share of the card, and its steps that have a form
        ! there: the tables' fill on the map path, the class scores of a classic stage without shifts, whose
        ! strategies read a class's best rotation, and the whole of a greedy search with shifts, whose strategy takes
        ! each particle's pose. Any other pass runs on the host
        subroutine open_gpu_route2D()
            l_match_step = .false.
            l_rows_step  = .false.
            l_poses_step = poses2D_form(p_ptr, which_iter)
            if( p_ptr%cc_objfun == OBJFUN_EUCLID .and. .not. ctrl%l_stream .and. trim(p_ptr%tseries) /= 'yes' )then
                l_match_step = ctrl%l_pipeline .and. p_ptr%l_doshift .and. p_ptr%l_centring
                l_rows_step  = .not. ctrl%l_prob_align .and. .not. p_ptr%l_doshift .and. trim(ctrl%refine_flag) == 'snhc_smpl'
            endif
            l_rows_step = l_rows_step .or. l_poses_step
            allocate(gpu_pass)
            if( l_alloc )then
                call gpu_pass%open(p_ptr, l_match_step .or. l_rows_step, alloc)
            else
                call gpu_pass%open(p_ptr, l_match_step .or. l_rows_step)
            endif
        end subroutine open_gpu_route2D

        ! On the opened route, the matching device and the class sums of the pass's steps on the card; a pass without
        ! one says so where the key asks for the card
        subroutine open_gpu_pass()
            type(cavg_sum_setup) :: csetup
            call gpu_pass%new(p_ptr, b_ptr, l_match_step, .false., l_rows_step, l_poses_step)
            ! a pass on the GPU keeps its particles there and sums its classes there: no mixed pairing
            if( gpu_pass%l_match .or. gpu_pass%l_rows )then
                call cavger_device_setup(csetup)
                call gpu_pass%open_class_sums(b_ptr, csetup)
            endif
            if( trim(p_ptr%mlx) /= 'no' .and. .not. (l_match_step .or. l_rows_step) )then
                write(logfhandle,'(A)') '>>> COMPUTE ROUTE    '//gpu_pass%route%describe()
            endif
        end subroutine open_gpu_pass

        ! the alignment context of the probabilistic pipeline: the part's table, the iteration's model from the
        ! complete incoming field, the assignment opened; the context's memory against the budget (bench file)
        subroutine begin_pipeline()
            call eulprob_obj_part%new_pipeline(p_ptr, b_ptr, pinds)
            call eulprob_obj_part%set_model_from_field
            ! the GPU route of the table: the pass loaded on the calculator's matching device, the fill the device's
            call gpu_pass%load_match2D(b_ptr, eulprob_obj_part)
            call eulprob_obj_part%open_assignment(nglob=neff_nglob, rank0=neff_rank0)
            if( pipeline_bytes > pipeline_budget )then
                write(logfhandle,'(A,I0,A,I0,A)') 'WARNING: the alignment context (', pipeline_bytes, &
                    &' bytes) exceeds the memory budget (', pipeline_budget, ' bytes); refine2D_exec'
            endif
        end subroutine begin_pipeline

        ! the batch's fill and selection: its rows filled on the prepared batch, each particle's class drawn from its row
        subroutine pipeline_batch()
            if( ctrl%do_bench ) t_fill_tab = tic()
            call eulprob_obj_part%fill_tab_range(batch_start, batch_end)
            if( ctrl%do_bench )then
                rt_fill_tab = rt_fill_tab + toc(t_fill_tab)
                t_assign    = tic()
            endif
            call eulprob_obj_part%assign_batch(batch_start, batch_end)
            if( ctrl%do_bench ) rt_assign = rt_assign + toc(t_assign)
        end subroutine pipeline_batch

        ! A cropped pass of a resident lane takes its particles' spectra from the store the lane keeps and reads only the
        ! particles it has none of. Any other pass gives the store back. The store gets what the alignment context leaves
        ! of the budget, after the batches are cut; a planned part's takes no more than its plan grants it and leaves
        ! what the pass is charged as it stands. A pass on a sample asks for room for all the particles of its part that
        ! a sample can take, since the next one prefers those this one left out
        subroutine open_kept_spectra()
            use simple_resource_demand, only: demand
            use simple_resource_plan,   only: part_charge_bytes
            use simple_defs_resources,  only: RES_SAFETY_PART
            type(demand)   :: d
            integer(int64) :: charged
            nspectra_made = 0
            nspectra_kept = 0
            buffer_status = BUFFER_OFF
            if( l_alloc )then
                ! the library's buffers are the device terms' where the memory is shared, not the process's
                call pass_demand(held_host, d)
                charged = part_charge_bytes(d, batchsz_max, p_ptr%nthr, RES_SAFETY_PART, card_shares_host(), alloc%cache_bytes())
                call d%kill
                buffer_budget = ptcl_store_budget(pipeline_budget, pipeline_bytes, alloc, charged)
            else
                buffer_budget = ptcl_store_budget(pipeline_budget, pipeline_bytes)
            endif
            if( ctrl%do_bench )then
                t_fill_spectra = tic()
                reads_fill     = ptcl_read_counts_now()
            endif
            if( ctrl%l_crop_sums .and. in_resident_lane() )then
                ! a pass that centres moves particles between the noise regions from one pass to the next
                buffer_status = fill_pass_spectra(p_ptr, b_ptr, reads, nptcls2update, pinds, buffer_budget, nspectra_made, &
                    &gpu_pass%ptcls, l_both=p_ptr%l_centring, nroom=nselected_of_part())
                nspectra_kept = pass_spectra%held()
            else
                call drop_kept_spectra
            endif
            buffer_bytes = pass_buffer_bytes()
            if( ctrl%do_bench )then
                rt_fill_spectra = toc(t_fill_spectra)
                reads_fill      = ptcl_read_counts_since(reads_fill)
            endif
        end subroutine open_kept_spectra

        ! the particles of the part that a sample can take, as the plan counts them
        integer function nselected_of_part()
            integer :: i
            nselected_of_part = 0
            do i = p_ptr%fromp, p_ptr%top
                if( b_ptr%spproj_field%get_state(i) > 0 ) nselected_of_part = nselected_of_part + 1
            enddo
        end function nselected_of_part

        subroutine build_batch_particles_local()
            if( ctrl%do_bench ) t_build_batch_particles2D = tic()
            ! particles of a pass on the GPU go there once (an unallocated flow is an absent argument)
            call build_batch_particles2D(p_ptr, b_ptr, batchsz, pinds(batch_start:batch_end), reads,&
                &ptcl_match_imgs, ptcl_match_imgs_pad, ptcl_imgs, crop_sums=ctrl%l_crop_sums, ptcls=gpu_pass%ptcls)
            if( ctrl%do_bench ) rt_build_batch_particles2D = rt_build_batch_particles2D + toc(t_build_batch_particles2D)
        end subroutine build_batch_particles_local

        subroutine allocate_strategy_for_particle(iptcl, iptcl_batch)
            integer, intent(in) :: iptcl, iptcl_batch
            logical :: first_or_unsearched, has_been_searched, l_fresh_start
            has_been_searched = b_ptr%spproj_field%has_been_searched(iptcl)
            l_fresh_start     = is_fresh_2D_start(p_ptr, p_ptr%which_iter, b_ptr%spproj_field%isthere(iptcl,'class'))
            first_or_unsearched = l_fresh_start .or. (.not. has_been_searched)
            ! under the key a particle that needs the disk scores every class, as the sparse table has it do
            if( l_map_classic .and. .not. first_or_unsearched )then
                if( s2D%do_inplsrch(iptcl_batch) ) first_or_unsearched = ptcl_on_disk(p_ptr, b_ptr, iptcl)
            endif
            if( ctrl%l_prob_align )then
                allocate(strategy2D_prob :: strategy2Dsrch(iptcl_batch)%ptr)
            else if( ctrl%l_stream )then
                if( first_or_unsearched )then
                    allocate(strategy2D_greedy :: strategy2Dsrch(iptcl_batch)%ptr)
                else
                    select case(trim(ctrl%refine_flag))
                        case('greedy')
                            allocate(strategy2D_greedy         :: strategy2Dsrch(iptcl_batch)%ptr)
                        case('greedy_smpl')
                            allocate(strategy2D_greedy_smpl    :: strategy2Dsrch(iptcl_batch)%ptr)
                        case('snhc_smpl')
                            allocate(strategy2D_snhc_smpl      :: strategy2Dsrch(iptcl_batch)%ptr)
                        case('snhc_smpl_many')
                            allocate(strategy2D_snhc_smpl_many :: strategy2Dsrch(iptcl_batch)%ptr)
                        case default
                            allocate(strategy2D_snhc           :: strategy2Dsrch(iptcl_batch)%ptr)
                    end select
                endif
            else
                if( str_has_substr(ctrl%refine_flag,'inpl') )then
                    if( ctrl%refine_flag == 'inpl' )then
                        allocate(strategy2D_inpl :: strategy2Dsrch(iptcl_batch)%ptr)
                    else if( ctrl%refine_flag == 'inpl_smpl' )then
                        allocate(strategy2D_inpl_smpl :: strategy2Dsrch(iptcl_batch)%ptr)
                    endif
                else if( ctrl%l_greedy .or. first_or_unsearched )then
                    if( trim(p_ptr%tseries) == 'yes' )then
                        if( ctrl%l_np_cls_defined )then
                            allocate(strategy2D_tseries :: strategy2Dsrch(iptcl_batch)%ptr)
                        else
                            allocate(strategy2D_greedy  :: strategy2Dsrch(iptcl_batch)%ptr)
                        endif
                    else
                        select case(trim(ctrl%refine_flag))
                            case('greedy_smpl')
                                allocate(strategy2D_greedy_smpl :: strategy2Dsrch(iptcl_batch)%ptr)
                            case default
                                allocate(strategy2D_greedy      :: strategy2Dsrch(iptcl_batch)%ptr)
                        end select
                    endif
                else
                    select case(trim(ctrl%refine_flag))
                        case('snhc_smpl')
                            allocate(strategy2D_snhc_smpl      :: strategy2Dsrch(iptcl_batch)%ptr)
                        case('snhc_smpl_many')
                            allocate(strategy2D_snhc_smpl_many :: strategy2Dsrch(iptcl_batch)%ptr)
                        case default
                            allocate(strategy2D_snhc           :: strategy2Dsrch(iptcl_batch)%ptr)
                    end select
                endif
            endif
        end subroutine allocate_strategy_for_particle

        ! the in-plane insertion's side channel and the shifted-particle banks of its row, sized by the batch and the
        ! team; mmax is the band's highest angular harmonic at the rim, printed beside the quadrature budget
        subroutine setup_inpl_insertion()
            integer :: kfromto(2)
            real    :: lp_band
            kfromto = b_ptr%pftc%get_kfromto()
            call inpl_ins%new(INPL_POSTERIOR_BUDGET, max(1,batchsz_max))
            call prep_strategy2D_inpl_bank(2 * (kfromto(2) - kfromto(1) + 1), b_ptr%pftc%get_pftsz() + 1)
            lp_band   = real(p_ptr%box_crop) * p_ptr%smpd_crop / real(max(1,kfromto(2)))
            inpl_mmax = 0
            if( p_ptr%mskdiam > 0. ) inpl_mmax = ceiling(PI * p_ptr%mskdiam / lp_band)
        end subroutine setup_inpl_insertion

        subroutine report_inpl_counts()
            integer(int64) :: nrows, npose, nsingle
            real(dp)       :: neff_sum
            call inpl_ins%get_counts(nrows, npose, nsingle, neff_sum)
            call eulprob_obj_part%set_inpl_counts(INPL_POSTERIOR_BUDGET, inpl_mmax, nrows, npose, nsingle, neff_sum)
        end subroutine report_inpl_counts

        subroutine restore_class_averages_for_batch()
            integer, pointer :: ent_n(:)
            real,    pointer :: ent_e3(:,:), ent_w(:,:)
            integer(timer_int_kind) :: t_update
            real, allocatable :: pl(:,:), ps(:,:)
            integer :: npose
            call cavger_transf_oridat(batchsz, pinds(batch_start:batch_end), updated_only=.true.)
            if( ctrl%do_bench ) t_update = tic()
            if( l_card )then
                ! the batch's observations are on the GPU: their poses go into the sums there
                if( ctrl%l_pipeline )then
                    call inpl_ins%get_view(ent_n, ent_e3, ent_w)
                    call cavger_device_poses(batchsz, pl, npose, ps, ent_n, ent_e3, ent_w)
                else
                    call cavger_device_poses(batchsz, pl, npose, ps)
                endif
                call gpu_pass%ptcls%add_sums(batchsz, pl, npose, ps)
            else if( ctrl%l_pipeline )then
                call inpl_ins%get_view(ent_n, ent_e3, ent_w)
                call cavger_update_sums(batchsz, ptcl_imgs(1:batchsz), ts_sums, wall_sums, ent_n, ent_e3, ent_w)
            else
                call cavger_update_sums(batchsz, ptcl_imgs(1:batchsz), ts_sums, wall_sums)
            endif
            if( ctrl%do_bench ) rt_cavg_interp_splat = rt_cavg_interp_splat + toc(t_update)
        end subroutine restore_class_averages_for_batch

        ! the residuals of the batch's committed poses from the matching device, where its particles are held:
        ! each particle's class at its grid rotation, the reference shifted by the search's increment
        subroutine batch_residuals_on_card()
            class(gpu_array), pointer     :: hpft, hctf
            integer,          allocatable :: slots(:), ips(:), irefs(:), irots(:)
            real,             allocatable :: shifts(:,:), resid(:,:)
            type(ori) :: o
            real      :: shvec(2)
            integer   :: ib, ip, n, nheld, nkh, iref, irot, kf(2)
            call gpu_pass%ptcls%batch_in_hand(hpft, hctf, nheld, nkh)
            if( nheld /= batchsz ) THROW_HARD('the GPU holds another batch; refine2D_exec')
            allocate(slots(batchsz), ips(batchsz), irefs(batchsz), irots(batchsz), shifts(2,batchsz))
            n = 0
            do ib = 1, batchsz
                ip = pinds(batch_start + ib - 1)
                if( b_ptr%spproj_field%get_state(ip) == 0 ) cycle
                call b_ptr%spproj_field%get_ori(ip, o)
                call o%set_shift(incr_shifts(:,ib))
                call b_ptr%esig%residual_pose(b_ptr%pftc, o, 'class', iref, irot, shvec)
                if( .not. b_ptr%pftc%match_has_ref(iref) ) THROW_HARD('a committed class is not on the matching device; refine2D_exec')
                n           = n + 1
                slots(n)    = ib
                ips(n)      = ip
                irefs(n)    = iref
                irots(n)    = irot
                shifts(:,n) = shvec
            enddo
            if( n > 0 )then
                kf = b_ptr%pftc%get_kfromto()
                allocate(resid(kf(1):kf(2),n))
                call b_ptr%pftc%match_residuals(hpft, hctf, nkh, n, slots(1:n), ips(1:n), irefs(1:n), irots(1:n), shifts(:,1:n), resid)
                do ib = 1, n
                    call b_ptr%esig%take_residual(ips(ib), resid(:,ib))
                enddo
            endif
            call o%kill
        end subroutine batch_residuals_on_card

        ! the pass's class sums come down from the GPU once and go into the class averager's
        subroutine take_class_sums_from_card()
            real, allocatable :: sums(:,:,:,:,:)
            allocate(sums(3,p_ptr%box_crop/2+1,p_ptr%box_crop,2,p_ptr%ncls))
            call gpu_pass%ptcls%fetch_sums(sums)
            call cavger_take_device_sums(sums)
        end subroutine take_class_sums_from_card

        subroutine cleanup_search_state(strategy2Dsrch, pinds, batches, eulprob_obj_part, orientation)
            type(strategy2D_per_ptcl), allocatable, intent(inout) :: strategy2Dsrch(:)
            integer,                   allocatable, intent(inout) :: pinds(:), batches(:,:)
            type(eul_prob_tab2D),                   intent(inout) :: eulprob_obj_part
            type(ori),                              intent(inout) :: orientation
            call clean_strategy2D
            ! the poses of a search on the card are in the 3D search's state
            if( gpu_pass%l_poses ) call clean_strategy3D
            call orientation%kill
            call clean_batch_particles2D(b_ptr, ptcl_imgs, ptcl_match_imgs, ptcl_match_imgs_pad)
            deallocate(strategy2Dsrch, pinds, batches)
            if( ctrl%l_prob_align ) call eulprob_obj_part%kill
            call cavger_dealloc_online
        end subroutine cleanup_search_state

        subroutine write_orientations()
            if( p_ptr%top < p_ptr%fromp )then
                THROW_HARD('invalid output write range in refine2D_exec: TOP < FROMP')
            endif
            call binwrite_oritab(p_ptr%outfile, b_ptr%spproj, b_ptr%spproj_field, &
                [p_ptr%fromp,p_ptr%top], isegment=PTCL2D_SEG)
            p_ptr%oritab = p_ptr%outfile
        end subroutine write_orientations

        subroutine maybe_write_bench(which_iter)
            use, intrinsic :: iso_fortran_env, only: int64, real64
            use simple_bench_io,               only: open_bench_report
            integer, intent(in) :: which_iter
            integer(int64) :: peak_rss
            real(real64)   :: peak_rss_gib
            if( .not. ctrl%do_bench ) return
            rt_tot = toc(t_tot)
            peak_rss = get_peak_rss_bytes()
            peak_rss_gib = -1.0_real64
            if( peak_rss >= 0_int64 ) peak_rss_gib = real(peak_rss,real64) / real(GIB,real64)
            ! every partition writes its own report, so worker time and load imbalance can be aggregated
            call open_bench_report(fnr, 'REFINE2D', iter=which_iter, part=p_ptr%part, numlen=p_ptr%numlen)
            write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
            write(fnr,'(a,a)')  'match2D refine mode                 : ', trim(ctrl%refine_flag)
            write(fnr,'(a,l1)') 'match2D probabilistic alignment     : ', ctrl%l_prob_align
            write(fnr,'(a,l1)') 'match2D sample updates              : ', ctrl%l_sample_updates
            write(fnr,'(a,l1)') 'match2D restore class averages      : ', ctrl%l_restore_cavgs
            write(fnr,'(a,l1)') 'match2D require full assignment     : ', ctrl%l_require_full_assignment
            write(fnr,'(a,i0)') 'match2D nclasses                    : ', p_ptr%ncls
            write(fnr,'(a,i0)') 'match2D kfrom                       : ', p_ptr%kfromto(1)
            write(fnr,'(a,i0)') 'match2D kto                         : ', p_ptr%kfromto(2)
            write(fnr,'(a,i0)') 'match2D process partition           : ', p_ptr%part
            write(fnr,'(a,i0)') 'match2D process pid                 : ', p_ptr%pid
            write(fnr,'(a,i0)') 'match2D peak RSS (bytes)            : ', peak_rss
            write(fnr,'(a,f0.3)') 'match2D peak RSS (GiB)              : ', peak_rss_gib
            write(fnr,'(a,i0)') 'match2D node memory in use (bytes)  : ', get_node_mem_in_use_bytes()
            write(fnr,'(a,l1)') 'match2D class sums from cropped particles : ', ctrl%l_crop_sums
            write(fnr,'(a,a)')  'match2D compute route               : ', gpu_pass%route%describe()
            write(fnr,'(a,l1)') 'match2D particles and class sums on the GPU : ', l_card
            if( gpu_pass%on_gpu() )then
                write(fnr,'(a,a)')  'match2D GPU budget                  : ', gpu_pass%budget%describe()
                write(fnr,'(a,i0)') 'match2D GPU share (bytes)           : ', gpu_pass%budget%share_bytes()
                write(fnr,'(a,i0)') 'match2D GPU tile (bytes)            : ', gpu_pass%budget%tile_bytes()
                write(fnr,'(a,i0)') 'match2D GPU work share (bytes)      : ', gpu_pass%budget%work_bytes()
                write(fnr,'(a,i0)') 'match2D GPU resident (bytes)        : ', gpu_pass%resident
                write(fnr,'(a,i0)') 'match2D GPU cache after the pass (bytes): ', gpu_cache_left
            endif
            if( gpu_pass%l_rows )then
                write(fnr,'(a,i0)')   'match2D class scores from the GPU   : ', gpu_pass%rows_scored
                write(fnr,'(a,f0.3)') 'match2D GPU scoring wall (s)        : ', gpu_pass%rows_secs
            endif
            call gpu_pass%traffic%write_bench(fnr, 'match2D', wall=real(rt_tot, real64))
            call write_sigma2_bench_context(fnr, 'match2D', nptcls2update)
            write(fnr,'(a,i0)') 'match2D particle buffer budget (bytes): ', buffer_budget
            write(fnr,'(a,i0)') 'match2D particle buffer (bytes)     : ', buffer_bytes
            write(fnr,'(a,a)')  'match2D particle buffer             : ', pass_buffer_status_name(buffer_status)
            write(fnr,'(a,i0)') 'match2D spectra kept from earlier    : ', nspectra_kept
            write(fnr,'(a,i0)') 'match2D spectra made in this pass    : ', nspectra_made
            call write_ptcl_read_bench_context(fnr, 'match2D buffer fill', reads_fill)
            call write_ptcl_read_bench_context(fnr, 'match2D search', reads_srch)
            write(fnr,'(a)') ''
            write(fnr,'(a)') '*** TIMINGS (s) ***'
            write(fnr,'(a,1x,f0.2)') 'match2D startup/setup               :', rt_startup
            write(fnr,'(a,1x,f0.2)') 'match2D particle allocation         :', rt_alloc_ptcl_imgs2D
            write(fnr,'(a,1x,f0.2)') 'match2D reference preparation       :', rt_prep_pftc_refs2D
            write(fnr,'(a,1x,f0.2)') 'match2D particle buffer fill        :', rt_fill_spectra
            write(fnr,'(a,1x,f0.2)') 'match2D particle reading            :', reads_srch%rt_read
            write(fnr,'(a,1x,f0.2)') 'match2D particle preparation        :', &
                &rt_build_batch_particles2D - reads_srch%rt_read
            if( ctrl%l_pipeline )then
                write(fnr,'(a,i0)') 'match2D pipeline context (bytes)    : ', pipeline_bytes
                write(fnr,'(a,i0)') 'match2D pipeline budget (bytes)     : ', pipeline_budget
                write(fnr,'(a,1x,f0.2)') 'match2D table fill                  :', rt_fill_tab
                write(fnr,'(a,1x,f0.2)') 'match2D assignment                  :', rt_assign
                call write_fill_profile_bench(fnr, 'match2D', fill_prof, 1)
            endif
            write(fnr,'(a,1x,f0.2)') 'match2D alignment search            :', rt_align
            write(fnr,'(a,1x,f0.2)') 'match2D class averaging             :', rt_cavg
            write(fnr,'(a,1x,f0.2)') 'match2D cavg FFT/CTF/interpolation  :', rt_cavg_interp_splat
            write(fnr,'(a,1x,f0.2)') 'match2D class sums from the GPU     :', rt_sums_fetch
            write(fnr,'(a,1x,f0.2)') 'match2D class-sum conversion        :', rt_contrib_convert
            write(fnr,'(a,1x,f0.2)') 'match2D class-sum publication       :', rt_contrib_publish
            call write_sigma2_bench_timings(fnr, 'match2D', rt_sigma2_write)
            write(fnr,'(a,1x,f0.2)') 'match2D total time                  :', rt_tot
            write(fnr,'(a,1x,f0.2)') 'match2D % accounted for             :', &
                ((rt_startup + rt_alloc_ptcl_imgs2D + rt_prep_pftc_refs2D + rt_fill_spectra + rt_build_batch_particles2D + &
                  rt_fill_tab + rt_assign + rt_align + rt_cavg + rt_contrib_convert + rt_contrib_publish + &
                  rt_sigma2_write) / rt_tot) * 100.
            write(fnr,'(a)') ''
            write(fnr,'(a)') '*** THREAD-SECONDS (summed over threads; not wall time) ***'
            write(fnr,'(a,1x,f0.2)') 'match2D search                      :', ts_search
            write(fnr,'(a,1x,f0.2)') 'match2D search region wall time     :', wall_search
            write(fnr,'(a,1x,i0)')   'match2D search threads              :', nthr_team
            if( wall_search > 0.d0 )then
                write(fnr,'(a,1x,f0.3)') 'match2D search load balance         :', ts_search / (wall_search * real(nthr_team,dp))
            endif
            if( ctrl%l_restore_cavgs ) call cavger_write_sums_load(fnr, 'match2D', ts_sums, wall_sums)

            call fclose(fnr)
            if( p_ptr%l_distr_worker ) call write_part_resources(which_iter)
        end subroutine maybe_write_bench

        ! is the pass on a card whose memory is the host's
        logical function card_shares_host()
            card_shares_host = .false.
            if( l_card ) card_shares_host = gpu_pass%budget%shares_host()
        end function card_shares_host

        ! the demand of the pass in hand, its process holding held bytes at its start, or what a lane holds from its
        ! first pass on where that is more: a process whose first pass this is has not loaded all of it
        subroutine pass_demand( held, d )
            use simple_refine2D_demand, only: refine2D_part_demand
            use simple_resource_demand, only: demand, lane_held_bytes
            integer(int64), intent(in)    :: held
            type(demand),   intent(inout) :: d
            call refine2D_part_demand(p_ptr, nptcls2update, p_ptr%nthr, l_card, 0_int64, &
                &max(held, lane_held_bytes(p_ptr%nptcls, l_card, card_shares_host())), d, nstore=pass_spectra%room())
        end subroutine pass_demand

        ! A part's RESOURCES record: the demand of its pass beside the pass's measured peak and MLX's, with the
        ! allocation a planned part read
        subroutine write_part_resources( which_iter )
            use simple_resource_demand,  only: demand
            use simple_resource_records, only: write_resources_record, measured_kind
            use simple_defs_resources,   only: RES_SAFETY_PART
            integer, intent(in) :: which_iter
            type(demand) :: d
            call pass_demand(held_start, d)
            if( l_alloc )then
                call write_resources_record(d, which_iter, batchsz_max, p_ptr%nthr, trim(ctrl%refine_flag)//'/'//&
                    &int2str(p_ptr%box_crop), pass_sample%interval, measured_kind(pass_sample, .false.), RES_SAFETY_PART,&
                    &gpu_pass%traffic%peak_bytes(), gpu_pass%traffic%cache_bytes(), part=p_ptr%part, numlen=p_ptr%numlen,&
                    &allocation=alloc%to_text())
            else
                call write_resources_record(d, which_iter, batchsz_max, p_ptr%nthr, trim(ctrl%refine_flag)//'/'//&
                    &int2str(p_ptr%box_crop), pass_sample%interval, measured_kind(pass_sample, .false.), RES_SAFETY_PART,&
                    &gpu_pass%traffic%peak_bytes(), gpu_pass%traffic%cache_bytes(), part=p_ptr%part, numlen=p_ptr%numlen)
            endif
            call d%kill
        end subroutine write_part_resources

    end subroutine refine2D_exec

end module simple_strategy2D_matcher
