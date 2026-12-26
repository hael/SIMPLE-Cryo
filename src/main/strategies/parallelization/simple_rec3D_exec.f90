!@descr: kernel PCG reconstruct3D: a part's accumulation, a state's support and records, and what the worker and the master share
module simple_rec3D_exec
use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
use simple_core_module_api
use simple_string_utils,        only: log_item, fmt_dec
use simple_builder,             only: builder
use simple_cmdline,             only: cmdline
use simple_parameters,          only: parameters
use simple_reconstructor,       only: reconstructor, REC_LAMBDA
use simple_matcher_ptcl_io,     only: prepimgbatch, ptcl_read_session, killimgbatch, &
    &ptcl_read_counts, ptcl_read_counts_now, ptcl_read_counts_since, rec_state_half, rec_obs_arrays, &
    &read_rec_obs_batch, write_ptcl_read_bench_context, write_mem_bench_context
use simple_matcher_gpu_ptcls,   only: gpu_ptcl_flow
use simple_gpu_device,          only: release_gpu_cache
use simple_matcher_3Drec,       only: count_inserted_poses
use simple_image,               only: image
use simple_imgarr_utils,        only: alloc_imgarr, dealloc_imgarr
use simple_halfmap_diagnostics, only: halfmap_diagnostics_result, evaluate_halfmap_pair
use simple_image_msk,           only: image_msk
use simple_nu_state_filter,     only: soften_envelope
use simple_refine3D_fnames,     only: refine3D_state_halfvol_fname, refine3D_state_vol_fname, &
    &refine3D_state_vol_fbody, refine3D_fsc_fname, refine3D_rec_raw_accum_fname, refine3D_rec_state_record_fname
use simple_state_weight_set,    only: state_weight_set, STATE_WEIGHT_FLOOR
use simple_eul_prob_tab_utils,  only: prob_insert_poses
!$ use omp_lib,                 only: omp_get_max_threads
implicit none

public :: rec3D_worker_exec
public :: rec_state_outcome, commit_rec_states, write_rec_state_record, read_rec_state_record
public :: rec3D_master_nthr, validate_rec_common, rec_obs_batch_bytes, rec_raw_provenance, final_raw_file
public :: build_rec_state_support, build_rec_density_support, rec_density_support_enabled, set_rec_solve_support
public :: calculate_rec_state_diagnostics, accumulate_rec_state_half
public :: rec_extra_entries, accumulate_rec_extras
public :: begin_rec_parts, rec_parts_bytes, filter_rec_nonuniform_maps
private
#include "simple_local_flags.inc"

integer, parameter :: REC_MASTER_NTHR_CAP = 32 ! master-phase thread-boost ceiling
logical, parameter :: DEBUG               = .false.

! what the assembly made of one state: the record a lane leaves for the master, which commits it to the project
type :: rec_state_outcome
    real    :: res0143   = 0., res05 = 0., cfar = 0.
    real    :: align_lp  = 0.      ! the nonuniform filter's matching low-pass limit (A), 0 without one
    integer :: npop(2)   = 0       ! the particles of the even and odd reductions
    logical :: l_written = .false. ! its maps were made in this assembly
    logical :: l_carried = .false. ! its previous maps stand
end type rec_state_outcome

! one reconstruction pass of a part (BENCH/REC3D_BENCH_PART*.txt)
type :: rec_worker_bench
    integer                :: nptcls = 0, nimgs = 0, largest_batch = 0
    integer(int64)         :: nposes = 0
    type(ptcl_read_counts) :: reads
    real(dp)               :: rt_init = 0., rt_prep = 0., rt_setup = 0., rt_accum = 0., rt_write = 0., rt_tot = 0.
  contains
    procedure :: write => write_rec3D_bench
end type rec_worker_bench

contains

    ! Report diagnostics of the pair on the support used for its solve.
    subroutine calculate_rec_state_diagnostics( state_here, context, even, odd, diagnostics, support_kind )
        integer,                          intent(in)  :: state_here
        character(len=*),                 intent(in)  :: context, support_kind
        class(image),                     intent(in)  :: even, odd
        type(halfmap_diagnostics_result), intent(out) :: diagnostics
        call evaluate_halfmap_pair(state_here, even, odd, diagnostics, support_kind)
        write(logfhandle,'(A)') log_item('PCG '//trim(context), 'state '//int2str(state_here)//', resolution '//&
            &fmt_dec(diagnostics%res_fsc05, 2)//' A at FSC=0.5, '//fmt_dec(diagnostics%res_fsc0143, 2)//' A at FSC=0.143')
    end subroutine calculate_rec_state_diagnostics

    ! Install the support selected for the state on a half-map operator.
    subroutine set_rec_solve_support( recop, params, state_support, l_state_support )
        class(reconstructor), intent(inout) :: recop
        class(parameters),    intent(in)    :: params
        class(image),         intent(in)    :: state_support
        logical,              intent(in)    :: l_state_support
        if( l_state_support )then
            call recop%set_window_volume(state_support)
        else
            call recop%set_window_sphere(params%msk_crop)
        endif
    end subroutine set_rec_solve_support

    ! Active automasking (density, nu or file) uses the lagged density envelope and bootstraps on the sphere.
    subroutine build_rec_state_support( params, state_here, support, l_have, support_kind, device )
        use simple_nu_filter_device, only: nu_filter_device
        class(parameters),                 intent(in)    :: params
        integer,                           intent(in)    :: state_here
        type(image_msk),                   intent(inout) :: support
        logical,                           intent(out)   :: l_have
        character(len=*),                  intent(out)   :: support_kind
        class(nu_filter_device), optional, intent(inout) :: device ! the envelope's growth and edge on the GPU
        type(image)  :: vol_prev
        type(string) :: source
        l_have = .false.
        support_kind = 'sphere'
        call support%kill_bimg
        if( .not. rec_density_support_enabled(params) )then
            write(logfhandle,'(A)') log_item('PCG SUPPORT', 'state '//int2str(state_here)//&
                &', spherical support for base and replay (automsk=no; density envelope disabled)')
            return
        endif
        if( state_here < 1 .or. state_here > size(params%vols) ) then
            call handle_missing_reference('no reference volume slot')
            return
        endif
        if( len_trim(params%vols(state_here)%to_char()) == 0 )then
            call handle_missing_reference('no reference volume recorded')
            return
        endif
        if( .not. file_exists(params%vols(state_here)) )then
            call handle_missing_reference('missing reference volume')
            return
        endif
        call read_support_source(params, state_here, vol_prev, source)
        call build_rec_density_support(params, state_here, vol_prev, support, source%to_char(), device)
        call vol_prev%kill
        call source%kill
        l_have = .true.
        support_kind = 'density'

    contains

        subroutine handle_missing_reference( why )
            character(len=*), intent(in) :: why
            write(logfhandle,'(A)') log_item('PCG SUPPORT', 'state '//int2str(state_here)//&
                &' has '//trim(why)//'; bootstrap base uses the sphere and replay support derives from its density fallback')
        end subroutine handle_missing_reference

    end subroutine build_rec_state_support

    ! The density source of the lag-one support, prior-free and on the sphere so that no earlier support or prior
    ! carries its removals into the next one: the _sphere average beside a reference solved on another window, else
    ! the prior-free pair (_unfil under ml_reg, _base under atm_prior, else the halves), else the reference volume
    subroutine read_support_source( params, state_here, vol, source )
        use simple_refine3D_fnames, only: SPHERE_AVG_SUFFIX
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: state_here
        type(image),       intent(inout) :: vol
        type(string),      intent(inout) :: source
        type(image)  :: odd
        type(string) :: fe, fo
        fe = add2fbody(params%vols(state_here), MRC_EXT, SPHERE_AVG_SUFFIX)
        if( file_exists(fe) )then
            call vol%read_and_crop(fe, params%smpd, params%box_crop, params%smpd_crop)
            source = 'lag-one prior-free average on the sphere '//fe%to_char()
            call fe%kill
            return
        endif
        fe = add2fbody(params%vols(state_here), MRC_EXT, '_even')
        fo = add2fbody(params%vols(state_here), MRC_EXT, '_odd')
        if( params%l_ml_reg )then
            fe = add2fbody(fe, MRC_EXT, '_unfil')
            fo = add2fbody(fo, MRC_EXT, '_unfil')
        else if( params%l_atm_prior )then
            fe = add2fbody(fe, MRC_EXT, '_base')
            fo = add2fbody(fo, MRC_EXT, '_base')
        endif
        if( file_exists(fe) .and. file_exists(fo) )then
            call vol%read_and_crop(fe, params%smpd, params%box_crop, params%smpd_crop)
            call odd%read_and_crop(fo, params%smpd, params%box_crop, params%smpd_crop)
            call vol%add(odd)
            call vol%mul(0.5)
            call odd%kill
            source = 'lag-one prior-free pair '//fe%to_char()//' + odd'
        else
            call vol%read_and_crop(params%vols(state_here), params%smpd, params%box_crop, params%smpd_crop)
            source = 'lag-one reference (no prior-free pair '//fe%to_char()//')'
        endif
        call fe%kill
        call fo%kill
    end subroutine read_support_source

    ! Both density and NU evidence modes constrain the global solve to the lag-one density envelope.
    logical function rec_density_support_enabled( params ) result( l_enabled )
        class(parameters), intent(in) :: params
        l_enabled = trim(params%automsk) .ne. 'no'
    end function rec_density_support_enabled

    ! The conservative density support from a volume: the lag-one reference,
    ! or the completed base pair when no reference exists yet.
    subroutine build_rec_density_support( params, state_here, volume, support, source, device )
        use simple_nu_filter_device, only: nu_filter_device
        class(parameters),                 intent(in)    :: params
        integer,                           intent(in)    :: state_here
        class(image),                      intent(in)    :: volume
        type(image_msk),                   intent(inout) :: support
        character(len=*),                  intent(in)    :: source
        class(nu_filter_device), optional, intent(inout) :: device ! the envelope's growth and edge on the GPU
        integer :: binwidth, edge
        call support%automask3D_field(params, volume, .false., binwidth, edge, lp_override=params%envmsklp, l_report=.false.)
        call soften_envelope(support, .false., binwidth, edge, device)
        write(logfhandle,'(A)') log_item('PCG SUPPORT', 'state '//int2str(state_here)//&
            &', conservative density envelope at '//fmt_dec(params%envmsklp, 1)//' A from '//trim(source)//&
            &' (replaces the spherical support)')
    end subroutine build_rec_density_support

    ! The master phase's threads: a distributed master's team (master_threads) while its parts are idle, at most
    ! REC_MASTER_NTHR_CAP and never fewer than nthr; nthr in shared memory
    integer function rec3D_master_nthr( params ) result( nthr )
        use simple_master_layout, only: master_threads
        class(parameters), intent(in) :: params
        nthr = params%nthr
        if( params%nparts > 1 ) nthr = max(params%nthr, min(REC_MASTER_NTHR_CAP, master_threads(params%ncpus)))
    end function rec3D_master_nthr

    ! the bytes accumulate_rec_state_half allocates for its batches at the cropped box: the batch's Fourier planes
    ! and one observation image per thread
    integer(int64) function rec_obs_batch_bytes( box_crop, nthr )
        integer, intent(in) :: box_crop, nthr
        rec_obs_batch_bytes = 8_int64 * int(2 * (box_crop / 2) + 1, int64)**2 * int(MAXIMGBATCHSZ, int64) + &
            &8_int64 * int(max(1, nthr), int64) * int(box_crop / 2 + 1, int64) * int(box_crop, int64)
    end function rec_obs_batch_bytes

    ! Distributed worker: accumulate and atomically publish raw full-range B
    ! and real D for every local (state,half). Workers never call end_accum;
    ! folding and every nonlinear finalization step belong to the master.
    ! With a state weight set, a particle enters every state the set makes it a member of
    ! (a caller's table: every weight above STATE_WEIGHT_FLOOR), weighted by w.
    subroutine rec3D_worker_exec( params, build, cline, selected_pinds, wset, wtab, extra, ptcls )
        use simple_memory_monitor,     only: mem_report
        use simple_part_exchange,      only: part_exchange
        use simple_qsys_resident_lane, only: resident_job_exchange
        type(parameters),                          intent(inout) :: params
        type(builder),                             intent(inout) :: build
        class(cmdline),                            intent(inout) :: cline
        integer,                                   intent(in)    :: selected_pinds(:)
        class(state_weight_set), optional,         intent(inout) :: wset
        real,                    optional,         intent(in)    :: wtab(:,:) ! caller's weight table, rows of selected_pinds
        type(prob_insert_poses), optional,         intent(in)    :: extra     ! the weighted insertion's poses (topk > 1)
        class(gpu_ptcl_flow),    optional, target, intent(inout) :: ptcls     ! present: the pass's particles on the card insert there
        class(gpu_ptcl_flow), allocatable, target :: own_flow
        class(gpu_ptcl_flow), pointer             :: flow
        type(part_exchange),  pointer             :: exch
        character(len=:),     allocatable         :: flow_message
        integer        :: flow_status
        integer(int64) :: flow_cache_active, flow_cache_left
        integer, allocatable :: half_pinds(:)
        real,    allocatable :: half_w(:)
        logical                 :: l_weighted
        character(len=256)      :: provenance
        integer(int64)          :: wset_id(2)
        integer                 :: state, eo, n_half
        type(rec_worker_bench)  :: bench
        type(ptcl_read_counts)  :: reads0
        type(ptcl_read_session) :: rsess
        integer(timer_int_kind) :: t0, t_ph

        if( L_BENCH_GLOB )then
            t0       = tic()
            reads0   = ptcl_read_counts_now()
        endif
        call validate_rec_common(params, check_solver=.false.)
        provenance = rec_raw_provenance(params)
        if( size(selected_pinds) > 0 )then
            call prepimgbatch(params, build, MAXIMGBATCHSZ)
        endif
        call rsess%new(params)
        ! the insertion's flow on the card: the pass's, or one of this reconstruction's own where the key asks
        flow => null()
        if( present(ptcls) )then
            flow => ptcls
        else
            allocate(gpu_ptcl_flow :: own_flow)
            call own_flow%new_alone(params, build, flow_status, flow_message)
            if( flow_status == 0 )then
                flow => own_flow
            else
                if( len(flow_message) > 0 ) write(logfhandle,'(A)') '>>> RECONSTRUCTION ON THE HOST: '//flow_message
                deallocate(own_flow)
            endif
        endif
        wset_id = 0_int64
        if( present(wset) )then
            if( wset%get_nstates() /= params%nstates ) THROW_HARD('nstates differs from the state weight set; PCG worker')
            wset_id = [wset%get_generation(), wset%get_layout_digest()]
        endif
        if( present(wtab) )then
            if( size(wtab,1) /= size(selected_pinds) .or. size(wtab,2) /= params%nstates ) THROW_HARD('weight table shape; PCG worker')
        endif
        l_weighted = present(wset) .or. present(wtab)
        ! the exchange of this part's JOB: shared memory where its master chose it for a resident lane, else files
        exch => resident_job_exchange()
        if( L_BENCH_GLOB ) bench%rt_init = toc(t0)
        do state = 1, params%nstates
            do eo = 0, 1
                if( l_weighted )then
                    call collect_weighted_state_half(state, eo, selected_pinds, half_pinds, half_w)
                else
                    call rec_state_half(build, state, eo, selected_pinds, half_pinds)
                endif
                n_half = size(half_pinds)
                bench%largest_batch = max(bench%largest_batch, min(n_half, MAXIMGBATCHSZ))
                bench%nimgs  = bench%nimgs + n_half
                bench%nposes = bench%nposes + count_inserted_poses(half_pinds, extra)
                call accumulate_worker_state_half(state, eo, half_pinds, provenance)
                deallocate(half_pinds)
                if( allocated(half_w) ) deallocate(half_w)
                if( DEBUG )then
                    write(logfhandle,'(A)') log_item('PCG RAW WORKER', 'part '//int2str(params%part)//' state '//&
                        &int2str(state)//' half '//int2str(eo)//', '//int2str(n_half)//' particles')
                endif
            enddo
        enddo
        call rsess%kill
        if( size(selected_pinds) > 0 ) call killimgbatch(build)
        call mem_report('rec.halves.done')
        ! the record reads the flow's budget and traffic: written before the flow goes
        if( L_BENCH_GLOB )then
            bench%reads  = ptcl_read_counts_since(reads0)
            bench%nptcls = size(selected_pinds)
            bench%rt_tot = toc(t0)
            if( allocated(own_flow) )then
                call bench%write(params, own_flow)
            else
                call bench%write(params)
            endif
            call mem_report('rec.bench.written')
        endif
        if( allocated(own_flow) )then
            call own_flow%kill
            call mem_report('rec.flow.killed')
            deallocate(own_flow)
            ! a resident lane returns the library's cache when its part is done; elsewhere it goes back here
            if( .not. params%l_distr_worker ) call release_gpu_cache(flow_cache_active, flow_cache_left)
        endif

    contains

        ! the state's weighted members of one half (only params%state when state= was given)
        subroutine collect_weighted_state_half( state_here, eo_here, pinds, selected, weights )
            integer,              intent(in)  :: state_here, eo_here, pinds(:)
            integer, allocatable, intent(out) :: selected(:)
            real,    allocatable, intent(out) :: weights(:)
            integer, allocatable :: members(:)
            real,    allocatable :: wmem(:)
            logical, allocatable :: l_half(:)
            integer :: i
            if( params%l_state_defined .and. state_here /= params%state )then
                allocate(selected(0), weights(0))
                return
            endif
            if( present(wset) )then
                call wset%get_members(state_here, pinds, members, wmem)
            else
                members = pack(pinds,              wtab(:,state_here) > STATE_WEIGHT_FLOOR)
                wmem    = pack(wtab(:,state_here), wtab(:,state_here) > STATE_WEIGHT_FLOOR)
            endif
            allocate(l_half(size(members)))
            do i = 1, size(members)
                l_half(i) = build%spproj_field%get_half(members(i)) == eo_here
            enddo
            selected = pack(members, l_half)
            weights  = pack(wmem,    l_half)
            deallocate(members, wmem, l_half)
        end subroutine collect_weighted_state_half

        subroutine accumulate_worker_state_half( state_here, eo_here, pinds, provenance_here )
            integer,          intent(in) :: state_here, eo_here, pinds(:)
            character(len=*), intent(in) :: provenance_here
            type(reconstructor) :: recop
            type(string)        :: fname
            real(dp)            :: mass
            if( L_BENCH_GLOB ) t_ph = tic()
            call recop%new(params%box_crop, params%smpd_crop, REC_LAMBDA)
            if( L_BENCH_GLOB ) bench%rt_setup = bench%rt_setup + toc(t_ph)
            fname = refine3D_rec_raw_accum_fname(state_here, params%part, params%numlen, &
                &merge('odd ', 'even', eo_here == 1))
            if( size(pinds) > 0 )then
                if( l_weighted )then
                    call accumulate_rec_state_half(params, build, rsess, pinds, recop, bench%rt_prep, half_w, &
                        &extra=extra, rt_setup=bench%rt_setup, rt_accum=bench%rt_accum, ptcls=flow)
                else
                    call accumulate_rec_state_half(params, build, rsess, pinds, recop, bench%rt_prep, &
                        &extra=extra, rt_setup=bench%rt_setup, rt_accum=bench%rt_accum, ptcls=flow)
                endif
            endif
            ! the half's peak: its accumulators beside the batch's planes and images
            call mem_report('rec.half.accumulated')
            if( L_BENCH_GLOB ) t_ph = tic()
            ! the applied mass: the contributors under hard labels, their weights under a weight set or table
            mass = real(size(pinds), dp)
            if( l_weighted ) mass = sum(real(half_w, dp))
            call recop%publish_raw_part(exch, fname, state_here, eo_here, params%part, params%nparts, size(pinds), &
                &provenance_here, mass, wset_id)
            if( L_BENCH_GLOB )then
                bench%rt_write = bench%rt_write + toc(t_ph)
                t_ph     = tic()
            endif
            call recop%kill
            call mem_report('rec.half.released', boundary=.true.)
            if( L_BENCH_GLOB ) bench%rt_setup = bench%rt_setup + toc(t_ph)
            call fname%kill
        end subroutine accumulate_worker_state_half

    end subroutine rec3D_worker_exec

    ! The accumulation of the particles pinds of one half into recop (made by the caller): the point group,
    ! the particles' orientations and CTF at the cropped box, and one pass over their observation batches
    ! through rsess, with no shell weights. The frame the
    ! PCG worker publishes and reconstruct3D_wave's start finalizes. weights: the state weights, an inverse
    ! noise scale that multiplies the B term and |T|^2 alike. extra (the weighted insertion, topk > 1): a particle
    ! with an entry enters at its committed pose with its committed weight and at each extra pose as one more
    ! entry from the same observation (rec_extra_entries). rt_setup, rt_accum
    ! (L_BENCH_GLOB): the wall time before the first batch and of the insertions (less the plane values: rt_prep)
    subroutine accumulate_rec_state_half( params, build, rsess, pinds, recop, rt_prep, weights, extra, &
        &rt_setup, rt_accum, ptcls )
        class(parameters),                 intent(in)    :: params
        class(builder),                    intent(inout) :: build
        class(ptcl_read_session),          intent(inout) :: rsess
        integer,                           intent(in)    :: pinds(:)
        class(reconstructor),              intent(inout) :: recop
        real(dp),                          intent(inout) :: rt_prep
        real,                    optional, intent(in)    :: weights(:)
        type(prob_insert_poses), optional, intent(in)    :: extra
        real(dp),                optional, intent(inout) :: rt_setup, rt_accum
        class(gpu_ptcl_flow),    optional, intent(inout) :: ptcls ! present: the insertion runs on the card
        type(image),     allocatable :: obs(:)
        complex,         allocatable :: y_batch(:,:,:), y_x(:,:,:)
        real,            allocatable :: wbase(:), wts(:), rotmats(:,:,:), shifts(:,:)
        integer,         allocatable :: xptcl(:), xfirst(:), pose_ptcl(:)
        type(ctfparams), allocatable :: ctfparms(:)
        integer                 :: lims2(2,2), R, batchlims(2), batchsz, ibatch, nthr, n, nxmax
        integer(timer_int_kind) :: t_ph
        real(dp)                :: rt_pv
        logical                 :: l_extra, l_time
        l_time = L_BENCH_GLOB .and. present(rt_setup) .and. present(rt_accum)
        if( l_time ) t_ph = tic()
        ! a plane goes in once a coset of the operators that map the lattice onto itself, which close the accumulation;
        ! a device divides the group itself
        if( present(ptcls) )then
            call recop%set_sym(build%pgrpsyms)
        else
            call recop%set_sym(build%pgrpsyms, .true.)
        endif
        lims2 = recop%get_lims2()
        R     = lims2(1,2)
        n     = size(pinds)
        allocate(rotmats(3,3,n), shifts(2,n), ctfparms(n))
        call rec_obs_arrays(params, build, pinds, rotmats, ctfparms, shifts)
        l_extra = .false.
        if( present(extra) ) l_extra = extra%nptcls > 0
        if( l_extra )then
            allocate(wbase(n), source=1.)
            if( present(weights) ) wbase = weights
            call rec_extra_entries(pinds, wbase, extra, real(params%box_crop) / real(params%box), rotmats, ctfparms, &
                &shifts, wts, xptcl, xfirst)
            call recop%set_particles(rotmats, ctfparms, shifts, .true., weights=wts)
            ! the extra entries of a batch's particles, at most
            nxmax = 1
            do ibatch = 1, n, MAXIMGBATCHSZ
                nxmax = max(nxmax, xfirst(min(n, ibatch+MAXIMGBATCHSZ-1)+1) - xfirst(ibatch))
            enddo
            allocate(y_x(lims2(1,1):lims2(1,2), lims2(2,1):lims2(2,2), nxmax))
        else if( present(weights) )then
            call recop%set_particles(rotmats, ctfparms, shifts, .true., weights=weights)
        else
            call recop%set_particles(rotmats, ctfparms, shifts, .true.)
        endif
        deallocate(rotmats, shifts, ctfparms)
        if( present(ptcls) )then
            ! every pose's particle: the committed ones in order, then the extra entries'
            if( l_extra )then
                pose_ptcl = [[(ibatch, ibatch=1,n)], xptcl]
            else
                pose_ptcl = [(ibatch, ibatch=1,n)]
            endif
            call recop%begin_accum
            if( l_time )then
                rt_setup = rt_setup + toc(t_ph)
                t_ph     = tic()
            endif
            call ptcls%insert_half(params, build, rsess, pinds, pose_ptcl, recop)
            if( l_time ) rt_accum = rt_accum + toc(t_ph)
            if( allocated(y_x) ) deallocate(y_x, wbase, wts, xptcl, xfirst)
            return
        endif
        allocate(y_batch(lims2(1,1):lims2(1,2), lims2(2,1):lims2(2,2), MAXIMGBATCHSZ))
        call recop%begin_accum
        ! one observation work image per thread of the batch preparation
        nthr = 1
        !$ nthr = omp_get_max_threads()
        call alloc_imgarr(nthr, [params%box_crop,params%box_crop,1], params%smpd_crop, obs)
        if( l_time ) rt_setup = rt_setup + toc(t_ph)
        do ibatch = 1, size(pinds), MAXIMGBATCHSZ
            batchlims = [ibatch, min(size(pinds),ibatch+MAXIMGBATCHSZ-1)]
            batchsz   = batchlims(2) - batchlims(1) + 1
            ! a cropped pass's kept spectra give the batch's observations, else the batch is read
            call read_rec_obs_batch(params, build, rsess, pinds, batchlims, obs, lims2, R*R, y_batch, rt_prep)
            if( l_time ) t_ph = tic()
            call recop%accumulate_batch(y_batch, batchsz, batchlims(1))
            if( l_extra ) call accumulate_rec_extras(recop, y_batch, batchlims, n, xptcl, xfirst, y_x)
            if( l_time ) rt_accum = rt_accum + toc(t_ph)
        enddo
        if( l_time ) t_ph = tic()
        call recop%apply_lattice_ops
        if( l_time ) rt_accum = rt_accum + toc(t_ph)
        if( l_time )then
            ! the plane-value step is particle preparation in the bench record
            rt_pv    = real(recop%get_plane_value_seconds(), dp)
            rt_prep  = rt_prep  + rt_pv
            rt_accum = rt_accum - rt_pv
        endif
        call dealloc_imgarr(obs)
        deallocate(y_batch)
        if( allocated(y_x) ) deallocate(y_x, wbase, wts, xptcl, xfirst)
    end subroutine accumulate_rec_state_half

    ! The PCG entries of the weighted insertion (topk > 1) for the particles pinds: rotmats, ctfparms and shifts hold
    ! the n committed poses at the cropped box on entry; on return each extra pose of positive weight follows in
    ! particle order, with its particle's CTF, its Euler triplet as an ori stores it and its absolute stored shift times
    ! crop_factor. wts: wbase times the committed weight for a particle with an insertion entry, then wbase times each
    ! extra pose's weight. xptcl: each extra entry's particle; xfirst(i): the first extra entry of particle i
    ! (xfirst(n+1) one past the last), both counted within the extras
    subroutine rec_extra_entries( pinds, wbase, extra, crop_factor, rotmats, ctfparms, shifts, wts, xptcl, xfirst )
        use simple_ori_utils, only: euler2m, m2euler
        integer,                      intent(in)    :: pinds(:)
        real,                         intent(in)    :: wbase(:), crop_factor
        type(prob_insert_poses),      intent(in)    :: extra
        real,            allocatable, intent(inout) :: rotmats(:,:,:), shifts(:,:)
        type(ctfparams), allocatable, intent(inout) :: ctfparms(:)
        real,            allocatable, intent(out)   :: wts(:)
        integer,         allocatable, intent(out)   :: xptcl(:), xfirst(:)
        real,            allocatable :: xrot(:,:,:), xsh(:,:)
        type(ctfparams), allocatable :: xctf(:)
        integer :: n, nx, i, k, iloc, ipose, ix
        n = size(pinds)
        if( size(rotmats,3) /= n .or. size(wbase) /= n ) THROW_HARD('one committed pose and weight per particle; rec_extra_entries')
        allocate(xfirst(n+1))
        nx = 0
        do i = 1, n
            xfirst(i) = nx + 1
            if( .not. extra%has(pinds(i)) ) cycle
            iloc = extra%loc(pinds(i))
            do k = 1, extra%nextra(iloc)
                if( extra%w(extra%first(iloc) + k - 1) > 0. ) nx = nx + 1
            enddo
        enddo
        xfirst(n+1) = nx + 1
        allocate(wts(n+nx), xptcl(nx), xrot(3,3,n+nx), xsh(2,n+nx), xctf(n+nx))
        xrot(:,:,1:n) = rotmats
        xsh(:,1:n)    = shifts
        xctf(1:n)     = ctfparms
        ix = 0
        do i = 1, n
            wts(i) = wbase(i)
            if( .not. extra%has(pinds(i)) ) cycle
            iloc   = extra%loc(pinds(i))
            wts(i) = wbase(i) * extra%wc(iloc)
            do k = 1, extra%nextra(iloc)
                ipose = extra%first(iloc) + k - 1
                if( .not. (extra%w(ipose) > 0.) ) cycle
                ix = ix + 1
                ! an ori stores the triplet of the triplet's rotation matrix
                xrot(:,:,n+ix) = euler2m(m2euler(euler2m(extra%euler(:,ipose))))
                xsh(:,n+ix)    = extra%shift(:,ipose) * crop_factor
                xctf(n+ix)     = ctfparms(i)
                wts(n+ix)      = wbase(i) * extra%w(ipose)
                xptcl(ix)      = i
            enddo
        enddo
        call move_alloc(xrot, rotmats)
        call move_alloc(xsh,  shifts)
        call move_alloc(xctf, ctfparms)
    end subroutine rec_extra_entries

    ! the extra entries of the particles batchlims(1):batchlims(2) (rec_extra_entries' layout after the n committed
    ! ones), each from its particle's observation in y_batch; y_x the scratch planes
    subroutine accumulate_rec_extras( recop, y_batch, batchlims, n, xptcl, xfirst, y_x )
        class(reconstructor), intent(inout) :: recop
        complex,              intent(in)    :: y_batch(:,:,:)
        integer,              intent(in)    :: batchlims(2), n, xptcl(:), xfirst(:)
        complex,              intent(inout) :: y_x(:,:,:)
        integer :: e1, e2, e
        e1 = xfirst(batchlims(1))
        e2 = xfirst(batchlims(2) + 1) - 1
        if( e2 < e1 ) return
        if( e2 - e1 + 1 > size(y_x,3) ) THROW_HARD('the scratch planes are fewer than the batch''s extra poses; accumulate_rec_extras')
        do e = e1, e2
            y_x(:,:,e - e1 + 1) = y_batch(:,:,xptcl(e) - batchlims(1) + 1)
        enddo
        call recop%accumulate_batch(y_x(:,:,1:e2-e1+1), e2 - e1 + 1, n + e1)
    end subroutine accumulate_rec_extras

    ! a final's full-box raw snapshot of one state half
    function final_raw_file( s, half ) result( fname )
        integer,          intent(in) :: s
        character(len=*), intent(in) :: half
        type(string) :: fname
        fname = refine3D_state_vol_fbody(s)//'_final_'//trim(half)//'.raw'
    end function final_raw_file

    ! The owner's close of an assembly, its own or its lanes' (made, one a state): some state was written or carried;
    ! every particle takes res, res05 and cfar of its written state; write: the field goes to the project file; a
    ! final's raw snapshots go (the parts' contributions are their pass's). rt_proj_write: the field's seconds
    subroutine commit_rec_states( params, build, made, l_final_halfmaps, write, rt_proj_write )
        type(parameters),        intent(in)    :: params
        type(builder),           intent(inout) :: build
        type(rec_state_outcome), intent(in)    :: made(:)
        logical,                 intent(in)    :: l_final_halfmaps, write
        real(dp),                intent(inout) :: rt_proj_write
        integer(timer_int_kind) :: t_bench
        integer                 :: state, eo, iptcl, istate
        if( size(made) /= params%nstates ) THROW_HARD('one outcome a state; commit_rec_states')
        if( .not. any(made(:)%l_written .or. made(:)%l_carried) ) THROW_HARD('distributed PCG produced no populated states')
        if( L_BENCH_GLOB ) t_bench = tic()
        if( params%nstates == 1 )then
            call build%spproj_field%set_all2single('res',   made(1)%res0143)
            call build%spproj_field%set_all2single('res05', made(1)%res05)
            call build%spproj_field%set_all2single('cfar',  made(1)%cfar)
        else
            do iptcl = 1, build%spproj_field%get_noris()
                istate = build%spproj_field%get_state(iptcl)
                if( istate > 0 .and. istate <= params%nstates )then
                    if( made(istate)%l_written )then
                        call build%spproj_field%set(iptcl, 'res',   made(istate)%res0143)
                        call build%spproj_field%set(iptcl, 'res05', made(istate)%res05)
                        call build%spproj_field%set(iptcl, 'cfar',  made(istate)%cfar)
                    endif
                endif
            enddo
        endif
        if( write ) call build%spproj%write_segment_inside(params%oritype, params%projfile)
        if( L_BENCH_GLOB ) rt_proj_write = toc(t_bench)
        if( l_final_halfmaps )then
            do state = 1, params%nstates
                do eo = 0, 1
                    call del_file(final_raw_file(state,merge('odd ', 'even', eo == 1)))
                enddo
            enddo
        endif
    end subroutine commit_rec_states

    ! A lane's record of the state it assembled in iteration which_iter, complete before the lane is done: the
    ! values the owner commits, each real with its bits beside it, and the files it made
    subroutine write_rec_state_record( state, which_iter, made )
        integer,                 intent(in) :: state, which_iter
        type(rec_state_outcome), intent(in) :: made
        type(string) :: fname, tmp
        integer      :: funit, io_stat
        fname = refine3D_rec_state_record_fname(state)
        tmp   = fname//'.tmp'
        call fopen(funit, file=tmp, status='REPLACE', action='WRITE', iostat=io_stat)
        call fileiochk('write_rec_state_record: '//tmp%to_char(), io_stat)
        write(funit,'(A,I0)')         'state      ', state
        write(funit,'(A,I0)')         'iteration  ', which_iter
        write(funit,'(A,L1)')         'written    ', made%l_written
        write(funit,'(A,L1)')         'carried    ', made%l_carried
        write(funit,'(A,I0,1X,I0)')   'particles  ', made%npop
        write(funit,'(A,I0,1X,F9.3)') 'res0143    ', transfer(made%res0143,  1), made%res0143
        write(funit,'(A,I0,1X,F9.3)') 'res05      ', transfer(made%res05,    1), made%res05
        write(funit,'(A,I0,1X,F9.4)') 'cfar       ', transfer(made%cfar,     1), made%cfar
        write(funit,'(A,I0,1X,F9.3)') 'align_lp   ', transfer(made%align_lp, 1), made%align_lp
        fname = refine3D_state_vol_fname(state)
        write(funit,'(A,A)')          'volume     ', fname%to_char()
        fname = refine3D_state_halfvol_fname(state, 'even')
        write(funit,'(A,A)')          'even       ', fname%to_char()
        fname = refine3D_state_halfvol_fname(state, 'odd')
        write(funit,'(A,A)')          'odd        ', fname%to_char()
        fname = refine3D_fsc_fname(state)
        write(funit,'(A,A)')          'fsc        ', fname%to_char()
        call fclose(funit)
        fname = refine3D_rec_state_record_fname(state)
        call simple_rename(tmp, fname, overwrite=.true.)
        call fname%kill
        call tmp%kill
    end subroutine write_rec_state_record

    ! The record of state for iteration which_iter, read by the owner and deleted; a missing record, or one of
    ! another state or iteration, stops: a lane that was done left it
    subroutine read_rec_state_record( state, which_iter, made )
        integer,                 intent(in)  :: state, which_iter
        type(rec_state_outcome), intent(out) :: made
        character(len=11) :: key
        type(string)      :: fname
        integer           :: funit, io_stat, state_rec, iter_rec, bits(4)
        fname = refine3D_rec_state_record_fname(state)
        if( .not. file_exists(fname) ) THROW_HARD('no record of the assembly of state '//int2str(state)//': '//fname%to_char())
        call fopen(funit, file=fname, status='OLD', action='READ', iostat=io_stat)
        call fileiochk('read_rec_state_record: '//fname%to_char(), io_stat)
        read(funit,'(A11,I12)',iostat=io_stat) key, state_rec
        if( io_stat == 0 ) read(funit,'(A11,I12)',iostat=io_stat) key, iter_rec
        if( io_stat == 0 ) read(funit,'(A11,L1)',iostat=io_stat)  key, made%l_written
        if( io_stat == 0 ) read(funit,'(A11,L1)',iostat=io_stat)  key, made%l_carried
        if( io_stat == 0 ) read(funit,'(A11)',advance='no',iostat=io_stat) key
        if( io_stat == 0 ) read(funit,*,iostat=io_stat) made%npop
        if( io_stat == 0 ) read(funit,'(A11)',advance='no',iostat=io_stat) key
        if( io_stat == 0 ) read(funit,*,iostat=io_stat) bits(1)
        if( io_stat == 0 ) read(funit,'(A11)',advance='no',iostat=io_stat) key
        if( io_stat == 0 ) read(funit,*,iostat=io_stat) bits(2)
        if( io_stat == 0 ) read(funit,'(A11)',advance='no',iostat=io_stat) key
        if( io_stat == 0 ) read(funit,*,iostat=io_stat) bits(3)
        if( io_stat == 0 ) read(funit,'(A11)',advance='no',iostat=io_stat) key
        if( io_stat == 0 ) read(funit,*,iostat=io_stat) bits(4)
        call fclose(funit)
        if( io_stat /= 0 ) THROW_HARD('unreadable record of the assembly of state '//int2str(state)//': '//fname%to_char())
        if( state_rec /= state .or. iter_rec /= which_iter )then
            THROW_HARD('the record '//fname%to_char()//' is of state '//int2str(state_rec)//', iteration '//int2str(iter_rec))
        endif
        made%res0143  = transfer(bits(1), 1.)
        made%res05    = transfer(bits(2), 1.)
        made%cfar     = transfer(bits(3), 1.)
        made%align_lp = transfer(bits(4), 1.)
        call del_file(fname)
        call fname%kill
    end subroutine read_rec_state_record

    ! Appends one reconstruction pass to the partition's REC3D bench file:
    ! reading, preparation, the accumulators' set-up and tear-down, the insertion alone (accumulation) and the
    ! write of the part's accumulators, with the pass's read counts
    subroutine write_rec3D_bench( self, params, flow )
        use simple_bench_io, only: open_bench_report
        class(rec_worker_bench),        intent(in) :: self
        class(parameters),              intent(in) :: params
        class(gpu_ptcl_flow), optional, intent(in) :: flow ! a reconstruction's own flow on the card
        integer :: fnr
        call open_bench_report(fnr, 'REC3D', iter=params%which_iter, part=params%part, numlen=params%numlen)
        write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
        write(fnr,'(a,a)')  'rec3D program                       : ', params%prg%to_char()
        write(fnr,'(a,i0)') 'rec3D process partition             : ', params%part
        write(fnr,'(a,i0)') 'rec3D process pid                   : ', params%pid
        write(fnr,'(a,i0)') 'rec3D worker threads                : ', params%nthr
        write(fnr,'(a,i0)') 'rec3D nparts                        : ', params%nparts
        write(fnr,'(a,a)')  'rec3D requested mlx                 : ', trim(params%mlx)
        write(fnr,'(a,i0)') 'rec3D largest batch (particles)     : ', self%largest_batch
        write(fnr,'(a,i0)') 'rec3D nstates                       : ', params%nstates
        write(fnr,'(a,i0)') 'rec3D box                           : ', params%box
        write(fnr,'(a,i0)') 'rec3D box_crop                      : ', params%box_crop
        write(fnr,'(a,i0)') 'rec3D particles                     : ', self%nptcls
        write(fnr,'(a,i0)') 'rec3D particle images inserted      : ', self%nimgs
        write(fnr,'(a,i0)') 'rec3D poses inserted                : ', self%nposes
        if( present(flow) ) call flow%write_bench(fnr, 'rec3D')
        call write_mem_bench_context(fnr, 'rec3D')
        call write_ptcl_read_bench_context(fnr, 'rec3D', self%reads)
        write(fnr,'(a)') ''
        write(fnr,'(a)') '*** TIMINGS (s) ***'
        write(fnr,'(a,1x,f0.3)') 'rec3D initialisation                :', self%rt_init
        write(fnr,'(a,1x,f0.3)') 'rec3D particle reading              :', self%reads%rt_read
        write(fnr,'(a,1x,f0.3)') 'rec3D particle preparation          :', self%rt_prep
        write(fnr,'(a,1x,f0.3)') 'rec3D accumulator set-up            :', self%rt_setup
        write(fnr,'(a,1x,f0.3)') 'rec3D accumulation                  :', self%rt_accum
        write(fnr,'(a,1x,f0.3)') 'rec3D partial write                 :', self%rt_write
        write(fnr,'(a,1x,f0.3)') 'rec3D total time                    :', self%rt_tot
        if( self%rt_tot > 0. )then
            write(fnr,'(a,1x,f0.2)') 'rec3D % accounted for               :', &
                &((self%rt_init + self%reads%rt_read + self%rt_prep + self%rt_setup + self%rt_accum + self%rt_write) / self%rt_tot) * 100.
        endif
        call fclose(fnr)
    end subroutine write_rec3D_bench

    subroutine validate_rec_common( params, check_solver )
        type(parameters),  intent(in) :: params
        logical, optional, intent(in) :: check_solver
        logical :: l_check_solver
        l_check_solver = .true.
        if( present(check_solver) ) l_check_solver = check_solver
        if( l_check_solver )then
            if( params%maxits_rec < 1 .or. params%maxits_rec > 100 ) &
                &THROW_HARD('PCG requires 1<=maxits_rec<=100')
            if( params%maxits_ml < 0 .or. params%maxits_ml > 100 ) &
                &THROW_HARD('PCG requires 0<=maxits_ml<=100 (0: closed-form regularized pair only)')
            if( params%maxits_rec > 8 )then
                THROW_WARN('maxits_rec exceeds the production refinement budget (8); appropriate for offline converged solves only')
            endif
        endif
        if( params%automsk == 'tight' ) THROW_HARD('PCG automsk must be no, density, nu or file')
        if( abs(real(params%box)*params%smpd - real(params%box_crop)*params%smpd_crop) > &
            &1.0e-5*real(params%box)*params%smpd )then
            THROW_HARD('PCG crop must preserve the native physical box extent')
        endif
        if( params%msk <= 0.5 .or. params%msk_crop <= 0.5 ) THROW_HARD('reconstruction requires mskdiam')
        if( .not. ieee_is_finite(params%rtol) ) THROW_HARD('PCG rtol must be finite')
    end subroutine validate_rec_common

    function rec_raw_provenance( params ) result(provenance)
        type(parameters), intent(in) :: params
        character(len=256) :: provenance
        provenance = 'recraw-v2|pgrp='//trim(params%pgrp)//'|objfun='//trim(params%objfun)// &
            &'|iter='//trim(int2str(params%which_iter))// &
            &'|box='//trim(int2str(params%box))//'|smpd='//trim(real2str(params%smpd))// &
            &'|box_crop='//trim(int2str(params%box_crop))// &
            &'|smpd_crop='//trim(real2str(params%smpd_crop))// &
            &'|msk='//trim(real2str(params%msk))//'|ctf='//trim(params%ctf)
    end function rec_raw_provenance

    ! Project handoff of the NU matching low-pass; the _nu_filt products themselves are written by
    ! nonuniform_filter_state inside the master.
    subroutine filter_rec_nonuniform_maps( params, build, nu_align_lps, write )
        type(parameters),  intent(in)    :: params
        type(builder),     intent(inout) :: build
        real,    optional, intent(in)    :: nu_align_lps(:)
        logical, optional, intent(in)    :: write ! write the particle field to the project file{.true.}
        integer, allocatable :: state_pops(:), rep_rows(:), smp_rows(:), rec_rows(:)
        logical, allocatable :: l_included(:)
        type(state_weight_set) :: wset
        integer                :: state
        real                   :: align_lp
        logical                :: l_write
        if( .not. params%l_nonuniform ) return
        l_write = .true.
        if( present(write) ) l_write = write
        if( .not. present(nu_align_lps) ) &
            &THROW_HARD('NU requires the matching low-pass handoff from the NU filter')
        if( size(nu_align_lps) /= params%nstates ) &
            &THROW_HARD('NU matching low-pass handoff has invalid size')
        allocate(state_pops(params%nstates), l_included(params%nstates))
        if( params%l_m_estimator_flex )then
            ! weighted: a state is populated by the effective sample size of its members
            call wset%new(build%spproj, build%spproj_field)
            call build%spproj_field%get_update_rows(rep_rows, smp_rows, rec_rows)
            do state = 1, params%nstates
                state_pops(state) = nint(wset%applied_ess(state, rec_rows))
            enddo
            call wset%kill
        else
            do state = 1, params%nstates
                state_pops(state) = build%spproj_field%get_pop(state, 'state')
            enddo
        endif
        l_included = state_pops > 0 .and. nu_align_lps > TINY
        if( any(l_included) )then
            align_lp = minval(nu_align_lps, mask=l_included)
            ! one state's limit is its NU HANDOFF line; several states match at the finest of theirs
            if( count(l_included) > 1 ) &
                &write(logfhandle,'(A,F8.3,A)') '>>> NU filter project matching low-pass limit: ', align_lp, ' A'
            call build%spproj_field%set_all2single('lp',     align_lp)
            call build%spproj_field%set_all2single('lp_est', align_lp)
            if( l_write ) call build%spproj%write_segment_inside(params%oritype, params%projfile)
        else
            write(logfhandle,'(A)') '>>> WARNING: no populated state has a valid NU filter matching low-pass limit'
        endif
        deallocate(state_pops, l_included)
    end subroutine filter_rec_nonuniform_maps

    ! The pass of the parts' raw contributions of params: a slot for each state and half of every part at the cropped
    ! box under the parts' raw names, begun on backing; without one (or a null one) on files, whose names and
    ! temporaries are deleted first, so that a stale contribution never passes for one of this launch
    subroutine begin_rec_parts( params, exch, backing )
        use simple_part_exchange, only: part_exchange
        use simple_part_layout,   only: part_layout
        use simple_shared_memory, only: shared_memory
        class(parameters),                      intent(in)    :: params
        class(part_exchange),                   intent(inout) :: exch
        type(shared_memory), pointer, optional, intent(in)    :: backing
        type(part_layout),   allocatable :: layouts(:,:)
        type(string),        allocatable :: fnames(:,:)
        type(shared_memory), pointer     :: files
        call rec_parts_set(params, layouts, fnames)
        if( present(backing) )then
            call exch%begin_pass(layouts, fnames, backing)
        else
            files => null()
            call exch%begin_pass(layouts, fnames, files)
        endif
    end subroutine begin_rec_parts

    ! the bytes of a shared backing of begin_rec_parts' pass
    integer(int64) function rec_parts_bytes( params )
        use simple_part_exchange, only: exchange_bytes
        use simple_part_layout,   only: part_layout
        class(parameters), intent(in) :: params
        type(part_layout), allocatable :: layouts(:,:)
        type(string),      allocatable :: fnames(:,:)
        call rec_parts_set(params, layouts, fnames)
        rec_parts_bytes = exchange_bytes(layouts)
    end function rec_parts_bytes

    ! the layouts and names (item, part) of the parts' raw contributions of params, item rec_part_item(state, half)
    subroutine rec_parts_set( params, layouts, fnames )
        use simple_part_layout,   only: part_layout
        use simple_reconstructor, only: rec_part_layout, rec_part_item
        class(parameters),              intent(in)  :: params
        type(part_layout), allocatable, intent(out) :: layouts(:,:)
        type(string),      allocatable, intent(out) :: fnames(:,:)
        type(part_layout) :: layout
        integer           :: state, part, eo, item
        layout = rec_part_layout(params%box_crop)
        allocate(layouts(2 * params%nstates, params%nparts), fnames(2 * params%nstates, params%nparts))
        do part = 1, params%nparts
            do state = 1, params%nstates
                do eo = 0, 1
                    item = rec_part_item(state, eo)
                    layouts(item,part) = layout
                    fnames(item,part)  = refine3D_rec_raw_accum_fname(state, part, params%numlen, merge('odd ', 'even', eo == 1))
                enddo
            enddo
        enddo
        call layout%kill
    end subroutine rec_parts_set

end module simple_rec3D_exec
