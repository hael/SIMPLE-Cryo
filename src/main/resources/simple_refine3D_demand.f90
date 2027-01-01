!@descr: the demands of refine3D's roles: a part's iteration and the master's iteration and native final reconstruction
! Every term is a size owned by the module that allocates it; these estimators only name and add them.
module simple_refine3D_demand
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: logfhandle
use simple_error,                  only: simple_exception
use simple_string_utils,           only: int2str
use simple_cmdline,                only: cmdline
use simple_parameters,             only: parameters
use simple_resource_demand,        only: demand, lane_held_bytes, DEMAND_FIXED, DEMAND_PER_PTCL, DEMAND_SPARE
implicit none
#include "simple_local_flags.inc"

public :: refine3D_part_demand, refine3D_master_demand, refine3D_state_demand, refine3D_final_demand
public :: add_assembly, add_rec_part
public :: plan_refine3D, admit_refine3D, plan_children, plan_allowed, looks_at_gpu, refine3D_exchange_room
public :: plan_refine3D_starts, plan_starts_allowed, adopt_children_layout, hand_children_layout
private

contains

    ! a part's iteration: its matcher at a batch of batchsz over nptcls particles in nbatches batches at nthr threads,
    ! its half of the reconstruction, and with l_gpu the matching device's terms and the MLX cache limit (gpu_cache);
    ! l_card: prepared and inserted there. Its particle store (kept spectra when l_spectra) is spare, taken as granted
    subroutine refine3D_part_demand( params, nptcls, batchsz, nbatches, nthr, l_block, l_rows, l_spectra, &
        &l_gpu, gpu_cache, held, l_card, d )
        use simple_defs,               only: MAXIMGBATCHSZ
        use simple_matcher_memory,     only: matcher_memory_terms, matcher_block_kernel_bytes, matcher_shiftmap_bytes
        use simple_matcher_ptcl_io,    only: imgbatch_bytes, pass_buffer_need_bytes
        use simple_ptcl_spectra,       only: ptcl_spectra_bytes
        use simple_stack_read_session, only: prefetch_held_bytes
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: nptcls, batchsz, nbatches, nthr
        logical,           intent(in)    :: l_block, l_rows, l_spectra
        logical,           intent(in)    :: l_gpu  ! the part matches on the GPU
        integer(int64),    intent(in)    :: gpu_cache
        integer(int64),    intent(in)    :: held   ! what the process holds when its pass starts (project, builder)
        logical,           intent(in)    :: l_card ! the part's particles are prepared and inserted on the GPU
        class(demand),     intent(inout) :: d
        integer(int64) :: fixed, per_ptcl
        call d%new('part')
        if( held > 0_int64 ) call d%add_host('held at start', held, DEMAND_FIXED)
        call matcher_memory_terms(params, params%nspace * params%nstates, nptcls, nthr, 0, fixed, per_ptcl)
        call d%add_host('matcher context', fixed, DEMAND_FIXED)
        if( l_block ) call d%add_host('block kernel work', matcher_block_kernel_bytes(params, nthr), DEMAND_FIXED)
        call d%add_host('shift maps', matcher_shiftmap_bytes(params, nthr, l_rows), DEMAND_FIXED)
        call d%add_host('matcher batch', per_ptcl, DEMAND_PER_PTCL)
        if( l_spectra )then
            call d%add_host('particle store', ptcl_spectra_bytes(params%box_crop, nptcls, nptcls), DEMAND_SPARE)
        else
            call d%add_host('particle store', pass_buffer_need_bytes(params%box, nptcls, nptcls), DEMAND_SPARE)
        endif
        if( nbatches > 1 )then
            call d%add_host('prefetch window', &
                &prefetch_held_bytes(2_int64 * int(batchsz, int64) * 4_int64 * int(params%box, int64)**2), DEMAND_FIXED)
        endif
        call add_rec_part(params, params%box_crop, params%smpd_crop, nptcls, nthr, l_card, d)
        if( l_gpu ) call gpu_part_device(params, batchsz, l_card, d)
        if( gpu_cache > 0_int64 ) call d%add_device('MLX cache limit', gpu_cache, DEMAND_FIXED)
    end subroutine refine3D_part_demand

    ! a part's reconstruction of nptcls particles at box pixels of smpd with nthr threads, one half at a time, and the
    ! slot it publishes a half from (a private one on files); with l_card the insertion runs on the device: the host
    ! takes the finished half lattice, the device the lattice's work
    subroutine add_rec_part( params, box, smpd, nptcls, nthr, l_card, d )
        use simple_defs,              only: MAXIMGBATCHSZ, OSMPL_PAD_FAC
        use simple_matcher_ptcl_io,   only: imgbatch_bytes
        use simple_rec_insert_device, only: rec_insert_work_bytes, rec_insert_fold_bytes
        use simple_reconstructor,     only: reconstructor_accum_bytes, reconstructor_walk_bytes
        use simple_rec3D_exec,        only: rec_obs_batch_bytes
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: box, nptcls, nthr
        real,              intent(in)    :: smpd
        logical,           intent(in)    :: l_card
        class(demand),     intent(inout) :: d
        integer :: nhalf, nsym
        nhalf = (nptcls + 1) / 2
        nsym  = pgrp_nsym(trim(params%pgrp))
        call d%add_host('reconstruction image batch', imgbatch_bytes(params%box, MAXIMGBATCHSZ), DEMAND_FIXED)
        call d%add_host('reconstruction half', reconstructor_accum_bytes(box, smpd, nsym, nhalf), DEMAND_FIXED)
        call d%add_host('raw contribution slot', raw_part_slot_bytes(box), DEMAND_FIXED)
        if( l_card )then
            call d%add_host('device half lattice', rec_insert_fold_bytes(OSMPL_PAD_FAC * box), DEMAND_FIXED)
            call d%add_device('GPU insertion', rec_insert_work_bytes(box), DEMAND_FIXED)
        else
            call d%add_host('reconstruction walk', reconstructor_walk_bytes(box, min(nhalf, MAXIMGBATCHSZ)), DEMAND_FIXED)
            call d%add_host('reconstruction planes', rec_obs_batch_bytes(box, nthr), DEMAND_FIXED)
        endif
    end subroutine add_rec_part

    ! a reconstruct3D part: nptcls particles at the reconstruction grid (box, smpd) with
    ! nthr threads, the insertion on the device with l_card
    subroutine children_part_demand( params, box, smpd, nptcls, nthr, l_card, d )
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: box, nptcls, nthr
        real,              intent(in)    :: smpd
        logical,           intent(in)    :: l_card
        class(demand),     intent(inout) :: d
        call d%new('part')
        call add_rec_part(params, box, smpd, nptcls, nthr, l_card, d)
    end subroutine children_part_demand

    ! A GPU part's terms on the matching device, on the widest band of the pass (from params%kfromto(1) to the shell of
    ! params%lpstop, which every rule of the band ends with, or the cropped box's edge before it): its references resident and its work in flight, as the device's load counts them and within
    ! the most it takes. With l_card that work has a batch of batchsz particles held on the device in it: the load
    ! takes them within the one work share, to which the part cuts its batch (matcher_gpu_pass%cut_batch). The solve of
    ! continuous views keeps both halves of every state's reference and its own copy of the batch beside them
    subroutine gpu_part_device( params, batchsz, l_card, d )
        use simple_defs,               only: OSMPL_PAD_FAC
        use simple_math_ft,            only: calc_fourier_index, fdim
        use simple_polarft_calc,       only: match_resident_bytes, match_work_bytes
        use simple_pftc_device,        only: pftc_match_flight_bytes
        use simple_pftc_view_device,   only: view_ref_window, view_refs_bytes, view_ptcls_bytes
        use simple_ptcl_prep_device,   only: ptcl_prep_held_bytes
        use simple_eul_prob_tab_utils, only: disk_radius_px
        use simple_gpu_budget,         only: gpu_work_charge
        use simple_matcher_gpu_ptcls,  only: ptcl_upload_host_bytes
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: batchsz
        logical,           intent(in)    :: l_card
        class(demand),     intent(inout) :: d
        integer(int64) :: work
        integer        :: band(2), edge
        real           :: radius_disk
        edge        = fdim(params%box_crop) - 1
        band(1)     = max(1, params%kfromto(1))
        band(2)     = min(edge, max(params%kfromto(2), calc_fourier_index(params%lpstop, params%box, params%smpd)))
        radius_disk = disk_radius_px(params%shift_sigma, params%smpd, params%box)
        call d%add_device('GPU references', match_resident_bytes(params%pftsz, band, params%box, params%box_crop, &
            &params%msk_crop, params%trs, radius_disk, params%nspace, params%nstates), DEMAND_FIXED)
        work = match_work_bytes(params%pftsz, band, params%box, params%box_crop, params%msk_crop, params%trs, radius_disk, &
            &params%nspace, params%nstates)
        ! a held particle has the shells to the edge, whatever the band
        if( l_card ) work = work + pftc_match_flight_bytes(0_int64, 0_int64, 0, &
            &int(batchsz, int64) * ptcl_prep_held_bytes(params%pftsz, edge - band(1) + 1, 1))
        call d%add_device('GPU work', gpu_work_charge(work), DEMAND_FIXED)
        if( params%l_cont_view )then
            call d%add_device('GPU view references', view_refs_bytes(view_ref_window(OSMPL_PAD_FAC, band(2)), &
                &2 * max(1, params%nstates)), DEMAND_FIXED)
            call d%add_device('GPU view particles', view_ptcls_bytes(params%pftsz, band(2) - band(1) + 1, 1), DEMAND_PER_PTCL)
        endif
        if( l_card ) call d%add_host('batch to the GPU', ptcl_upload_host_bytes(params%box, params%box_crop, .false.), &
            &DEMAND_PER_PTCL)
    end subroutine gpu_part_device

    ! the master's iteration at the cropped box: what the process already holds (held bytes: its project, builder and
    ! what earlier steps left), the reprojection model, the sigma2 commit of nptcls rows and the assembly of every
    ! state's halves; on the GPU route (l_gpu) the PCG device's allowance and cache instead of the host work vectors;
    ! trailing chains when l_trail. With l_lanes the lanes assemble the states: the master keeps the model alone
    subroutine refine3D_master_demand( params, nptcls, l_gpu, l_trail, l_lanes, held, d )
        use simple_defs,             only: OSMPL_PAD_FAC, KBWINSZ
        use simple_projector_device, only: projector_volume_bytes
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: nptcls
        logical,           intent(in)    :: l_gpu, l_trail, l_lanes
        integer(int64),    intent(in)    :: held
        class(demand),     intent(inout) :: d
        call d%new('master')
        call d%add_host('held at start', held, DEMAND_FIXED)
        call add_reprojection(params, d)
        call add_sigma2(params, nptcls, d)
        if( l_lanes )then
            if( l_gpu ) call d%add_device('model cube', projector_volume_bytes(params%box_crop, &
                &OSMPL_PAD_FAC * params%box_crop, KBWINSZ), DEMAND_FIXED)
            return
        endif
        call add_assembly(params, params%box_crop, params%smpd_crop, max(1, params%nstates), max(1, params%nstates), &
            &l_gpu, l_trail, d)
        if( l_gpu ) call add_model_cube(params%box_crop, d)
        if( l_gpu .and. params%l_nonuniform ) call add_nu_bank(params%box_crop, d)
    end subroutine refine3D_master_demand

    ! A lane's assembly of one state at the cropped box, beside what the process holds when it starts (held bytes): the
    ! state's halves as the master's assembly counts them, the trailing chains of the nchains states the lane keeps
    ! between iterations, and on the GPU route the PCG device with the filter's bank after it
    subroutine refine3D_state_demand( params, nchains, l_gpu, l_trail, held, d )
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: nchains
        logical,           intent(in)    :: l_gpu, l_trail
        integer(int64),    intent(in)    :: held
        class(demand),     intent(inout) :: d
        call d%new('state assembly')
        if( held > 0_int64 ) call d%add_host('held at start', held, DEMAND_FIXED)
        call add_assembly(params, params%box_crop, params%smpd_crop, 1, nchains, l_gpu, l_trail, d)
        if( l_gpu .and. params%l_nonuniform ) call add_nu_bank(params%box_crop, d)
    end subroutine refine3D_state_demand

    ! The nonuniform filter's bank on the card after the PCG's solves, beside its resident vectors and cache: the two
    ! peaks follow each other, so the bank counts only beyond the PCG's
    subroutine add_nu_bank( box, d )
        use simple_defs,             only: OSMPL_PAD_FAC
        use simple_rec_device,       only: rec_device_peak_bytes
        use simple_nu_filter_device, only: nu_filter_device_bytes, NU_DEVICE_LABELS
        integer,       intent(in)    :: box
        class(demand), intent(inout) :: d
        call d%add_device('NU bank beyond the PCG peak', max(0_int64, nu_filter_device_bytes(box, NU_DEVICE_LABELS) - &
            &rec_device_peak_bytes(OSMPL_PAD_FAC * box)), DEMAND_FIXED)
    end subroutine add_nu_bank

    ! The reprojection model's cube built on the card after the assembly, beside the PCG's resident vectors and
    ! cache: the two peaks follow each other, so the cube counts only beyond the PCG's
    subroutine add_model_cube( box, d )
        use simple_defs,             only: OSMPL_PAD_FAC, KBWINSZ
        use simple_rec_device,       only: rec_device_peak_bytes
        use simple_projector_device, only: projector_volume_bytes
        integer,       intent(in)    :: box
        class(demand), intent(inout) :: d
        call d%add_device('model cube beyond the PCG peak', max(0_int64, projector_volume_bytes(box, OSMPL_PAD_FAC * box, &
            &KBWINSZ) - rec_device_peak_bytes(OSMPL_PAD_FAC * box)), DEMAND_FIXED)
    end subroutine add_model_cube

    ! A standalone or workflow reconstruction at its solve grid, beside what the process holds (held bytes).
    subroutine refine3D_final_demand( params, box, smpd, l_gpu, held, d )
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: box
        real,              intent(in)    :: smpd
        logical,           intent(in)    :: l_gpu
        integer(int64),    intent(in)    :: held
        class(demand),     intent(inout) :: d
        call d%new('final')
        call d%add_host('held at start', held, DEMAND_FIXED)
        call add_assembly(params, box, smpd, max(1, params%nstates), max(1, params%nstates), l_gpu, &
            &.false., d)
    end subroutine refine3D_final_demand

    ! the plan of a refine3D run of nactive selected particles on this node under the caps ncpus and ngpus of params,
    ! on the route its mlx key names; l_lanes: the run's lanes assemble its states, each state on its own
    subroutine plan_refine3D( params, nactive, l_lanes, plan )
        use simple_node,          only: node, allowance
        use simple_resource_plan, only: resource_plan
        class(parameters),    intent(in)    :: params
        integer,              intent(in)    :: nactive
        logical,              intent(in)    :: l_lanes
        class(resource_plan), intent(inout) :: plan
        type(node)      :: survey
        type(allowance) :: allowed
        call survey%new(look_gpu=looks_at_gpu(params))
        call allowed%new(survey, params%ncpus, params%ngpus)
        call plan_allowed(params, allowed, survey%own_host_bytes(), nactive, .false., l_lanes, plan, &
            &survey%gpu_why_not())
        call allowed%kill
        call survey%kill
    end subroutine plan_refine3D

    ! Plan reconstruct3D after its command line has resolved the grid, including inside a workflow. A caller that
    ! plans before that command line exists gives the reconstruction's box
    subroutine plan_children( params, plan, box )
        use simple_node,          only: node, allowance
        use simple_resource_plan, only: resource_plan
        class(parameters),    intent(in)    :: params
        class(resource_plan), intent(inout) :: plan
        integer, optional,    intent(in)    :: box
        type(node)      :: survey
        type(allowance) :: allowed
        ! A reconstruction worker needs custom kernels for particle preparation and insertion.
        call survey%new(look_gpu=looks_at_gpu(params), needs_kernels=.true.)
        call allowed%new(survey, params%ncpus, params%ngpus)
        call plan_allowed(params, allowed, survey%own_host_bytes(), params%nptcls, .true., .false., plan, &
            &survey%gpu_why_not(), box)
        call allowed%kill
        call survey%kill
    end subroutine plan_children

    ! Adopt a reconstruction's layout and the allocation records for its workers.
    subroutine adopt_children_layout( params, label, lanes )
        use simple_qsys_lanes,    only: qsys_lanes
        use simple_resource_plan, only: resource_plan
        class(parameters), intent(inout) :: params
        character(len=*),  intent(in)    :: label
        type(qsys_lanes),  intent(inout) :: lanes
        character(len=:), allocatable :: why
        type(resource_plan) :: plan
        call plan_children(params, plan)
        if( .not. plan%fits() )then
            why = plan%why_not()
            THROW_HARD(why)
        endif
        params%nparts  = plan%parts()
        params%ncunits = plan%lanes()
        params%numlen  = len(int2str(params%nparts))
        params%nthr    = plan%lane_threads()
        ! the team decided here is the thread count from now on
        params%l_nthr_absent = .false.
        if( .not. plan%on_gpu() ) params%mlx = 'no'
        call plan%fill_lanes(lanes)
        write(logfhandle,'(A)') '>>> '//label//' '//plan%describe()
        call plan%kill
    end subroutine adopt_children_layout

    ! the layout params adopted (adopt_children_layout), on the command line of a child that does not plan itself
    subroutine hand_children_layout( params, child )
        class(parameters), intent(in)    :: params
        class(cmdline),    intent(inout) :: child
        call child%set('nparts',  params%nparts)
        call child%set('ncunits', params%ncunits)
        call child%set('nthr',    params%nthr)
        call child%set('mlx',     trim(params%mlx))
    end subroutine hand_children_layout

    ! The plan of nstarts whole runs of the refine3D that params describes, each over nactive selected particles, side by
    ! side on this node: the cores its layout would take (nthr for each part at once, every core where no team is given
    ! or the layout is planned), under ncpus. The plan does not fit where fewer than two would run at once
    subroutine plan_refine3D_starts( params, nactive, nstarts, plan )
        use simple_node,          only: node, allowance
        use simple_resource_plan, only: resource_plan
        class(parameters),    intent(in)    :: params
        integer,              intent(in)    :: nactive, nstarts
        class(resource_plan), intent(inout) :: plan
        type(node)      :: survey
        type(allowance) :: allowed
        integer         :: ncores
        ncores = params%ncpus
        if( params%nparts > 0 .and. .not. params%l_nthr_absent )then
            ncores = params%nthr * max(1, min(params%ncunits, params%nparts))
            if( params%ncpus > 0 ) ncores = min(ncores, params%ncpus)
        endif
        call survey%new(look_gpu=looks_at_gpu(params))
        call allowed%new(survey, ncores, params%ngpus)
        call plan_starts_allowed(params, allowed, survey%own_host_bytes(), nactive, nstarts, plan)
        call allowed%kill
        call survey%kill
    end subroutine plan_refine3D_starts

    ! The plan of nstarts whole runs under an allowance: as many at once as finish them in the fewest rounds, the fewest
    ! such lanes, each with an even part of the cores (RES_LANE_MIN_NTHR threads or the given team, if smaller). A run
    ! is charged its iteration and its assembly and holds what this process holds (held bytes); on the GPU its share of
    ! the device holds its PCG, its model cube and its insertion, as it would alone. Not fitting: fewer than two at once
    subroutine plan_starts_allowed( params, allowed, held, nactive, nstarts, plan )
        use simple_node,           only: allowance
        use simple_resource_plan,  only: resource_plan, PLAN_NO_CORES, PLAN_NO_MEMORY
        use simple_defs_resources, only: RES_SAFETY_PART, RES_SAFETY_MASTER, RES_LANE_MIN_NTHR
        class(parameters),    intent(in)    :: params
        class(allowance),     intent(in)    :: allowed
        integer(int64),       intent(in)    :: held
        integer,              intent(in)    :: nactive, nstarts
        class(resource_plan), intent(inout) :: plan
        type(demand) :: run_cpu, run_gpu, assembly, unused, waiting
        character(len=:), allocatable :: why
        integer :: least, nlanes, nupd
        logical :: l_gpu, l_pcg, l_fits
        call plan%refuse(PLAN_NO_CORES, 'the cores hold one run at a time')
        l_gpu = trim(params%mlx) /= 'no' .and. allowed%gpus() > 0
        least = RES_LANE_MIN_NTHR
        if( .not. params%l_nthr_absent ) least = max(1, min(least, params%nthr))
        nupd  = updated_ptcls(params, nactive)
        call run_cpu%new('run')
        call run_gpu%new('run')
        call waiting%new('master')
        do nlanes = min(nstarts, allowed%cores() / least), 2, -1
            if( rounds(nlanes - 1) == rounds(nlanes) ) cycle
            if( l_gpu )then
                call master_gpu_fit(allowed, params%box_crop, .true., l_pcg, l_fits, why, nsharers=nlanes)
                if( l_fits ) l_fits = lanes_insert_fit(allowed, nlanes, params%box_crop, why)
                if( .not. l_fits ) cycle
            endif
            ! a start is one process, whose held bytes its master's demand has
            call planned_demands(params, nupd, allowed%team(nlanes), l_gpu, l_gpu, .false., nlanes, .false., &
                &allowed%shares_host(), held, run_cpu, run_gpu, assembly, unused)
            call run_cpu%add_demand(assembly)
            call run_gpu%add_demand(assembly)
            call plan%new(allowed, nlanes, run_cpu, run_gpu, waiting, RES_SAFETY_PART, RES_SAFETY_MASTER, nupd, l_gpu)
            if( .not. plan%fits() ) cycle
            ! a run without parts sizes its own particle store: side by side only where each holds all of its particles
            if( plan%store_whole() ) exit
            call plan%refuse(PLAN_NO_MEMORY, 'the memory holds the particles of one run at a time')
        end do
        call run_cpu%kill
        call run_gpu%kill
        call assembly%kill
        call unused%kill
        call waiting%kill

    contains

        ! the most runs any of n lanes takes
        pure integer function rounds( n )
            integer, intent(in) :: n
            rounds = (nstarts + n - 1) / n
        end function rounds

    end subroutine plan_starts_allowed

    ! whether a plan looks at the node's GPU: the key asks for it, the caps leave one and the build has the route
    logical function looks_at_gpu( params )
        use simple_compute_route, only: gpu_route_built
        class(parameters), intent(in) :: params
        looks_at_gpu = trim(params%mlx) /= 'no' .and. params%ngpus /= 0 .and. gpu_route_built()
    end function looks_at_gpu

    ! The plan under an allowance whose master holds held bytes, for a run of nactive selected particles. The route is
    ! the mlx key's, for every lane: no the CPU; yes the GPU, and no plan where the allowance has none (why_no_gpu says
    ! why) or it holds no part; auto the GPU where the allowance has one that holds a part, the CPU otherwise. A lane's
    ! team is nthr where the command line gives it, the cores divided evenly over the lanes otherwise. The lanes are the
    ! most that fit, from one per team down, each particle store holding what the room leaves, and on shared memory
    ! each cache at least half its cap: no particle count refuses a plan. They are charged a
    ! refine3D iteration, or with l_children a reconstruction of every particle at the solve grid
    ! (children_part_demand), made anew at each lane count's team and particles per part. On the GPU the plan takes the
    ! devices' own fit tests: the PCG's on the device alone (master_gpu_fit: a PCG that does not fit solves on the host
    ! under any key, and is charged so; a model cube that does not fit beside it too, under auto) and each lane's
    ! insertion in its work share (lanes_insert_fit); under yes a cube or an insertion that fails refuses. With l_lanes
    ! the lanes assemble the states of a refine3D iteration: the same PCG fit is a lane's alone, and a lane is charged
    ! the larger of its part and a state's assembly, as many at once as rec_device_sharers. box: with l_children, the
    ! reconstruction's box where it is not the command line's box_crop (the state maps of a fit made at a crop)
    subroutine plan_allowed( params, allowed, held, nactive, l_children, l_lanes, plan, why_no_gpu, box )
        use simple_node,               only: allowance
        use simple_resource_plan,      only: resource_plan, most_lanes, PLAN_NO_GPU, PLAN_NO_MEMORY
        use simple_defs_resources,     only: RES_SAFETY_PART, RES_SAFETY_MASTER, RES_PARTS_PER_LANE, RES_CACHE_PLAN_FRAC
        use simple_defs,               only: OSMPL_PAD_FAC
        use simple_rec_device_factory, only: rec_device_sharers
        use simple_nu_filter_device,   only: nu_filter_device_bytes, NU_DEVICE_LABELS
        class(parameters),          intent(in)    :: params
        class(allowance),           intent(in)    :: allowed
        integer(int64),             intent(in)    :: held
        integer,                    intent(in)    :: nactive
        logical,                    intent(in)    :: l_children, l_lanes
        class(resource_plan),       intent(inout) :: plan
        character(len=*), optional, intent(in)    :: why_no_gpu
        integer,          optional, intent(in)    :: box
        type(demand) :: part_cpu, part_gpu, master, assembly
        character(len=:), allocatable :: why_master, why_insert
        integer :: nupd, nptcls_part, nlanes, team, box_rec
        real    :: smpd_rec
        logical :: l_gpu, l_required, l_master_gpu, l_pcg_room, l_tried, l_made
        box_rec  = params%box_crop
        smpd_rec = params%smpd_crop
        if( present(box) )then
            box_rec  = box
            smpd_rec = params%smpd * real(params%box) / real(box)
        endif
        l_required = trim(params%mlx) == 'yes'
        l_gpu      = trim(params%mlx) /= 'no' .and. allowed%gpus() > 0
        if( l_required .and. .not. l_gpu )then
            if( present(why_no_gpu) )then
                call plan%refuse(PLAN_NO_GPU, 'mlx=yes needs a GPU the run can use: '//why_no_gpu)
            else
                call plan%refuse(PLAN_NO_GPU, 'mlx=yes needs a GPU the run can use')
            endif
            return
        endif
        call part_cpu%new('part')
        call part_gpu%new('part')
        call master%new('master')
        call assembly%new('state assembly')
        team = 0
        if( .not. params%l_nthr_absent ) team = params%nthr
        nupd        = updated_ptcls(params, nactive)
        if( l_children ) nupd = max(1, nactive)
        nptcls_part = nupd
        why_insert = ''
        l_master_gpu = l_gpu
        if( l_gpu )then
            call master_gpu_fit(allowed, box_rec, .not. l_children, l_pcg_room, l_master_gpu, why_master)
            ! a PCG the card does not hold leaves the assembly on the host under any key, the parts on the GPU
            if( l_pcg_room .and. .not. l_master_gpu .and. l_required )then
                call plan%refuse(PLAN_NO_MEMORY, why_master)
                call part_cpu%kill
                call part_gpu%kill
                call master%kill
                call assembly%kill
                return
            endif
        endif
        ! an allowance without a core
        if( most_lanes(allowed, team) < 1 ) call plan%new(allowed, 0, part_cpu, part_gpu, master, 1., 1., nptcls_part, l_gpu)
        do
            l_tried  = .false.
            do nlanes = most_lanes(allowed, team), 1, -1
                call plan_lanes(nlanes, l_made)
                if( .not. l_made ) cycle
                l_tried = .true.
                if( plan%fits() ) exit
            end do
            ! no lane count's work share holds a part's insertion: no plan on the GPU, with its bytes
            if( .not. l_tried ) call plan%refuse(PLAN_NO_MEMORY, why_insert)
            if( plan%fits() .or. .not. l_gpu .or. l_required ) exit
            ! mlx=auto and the GPU holds no part
            l_gpu = .false.
        end do
        call part_cpu%kill
        call part_gpu%kill
        call master%kill
        call assembly%kill

    contains

        ! the plan of n lanes on the route in hand; not made where a GPU lane's work share holds no insertion
        subroutine plan_lanes( n, l_done )
            integer, intent(in)  :: n
            logical, intent(out) :: l_done
            integer :: nparts, lane_team, at_once
            l_done      = .false.
            nparts      = RES_PARTS_PER_LANE * n
            nptcls_part = max(1, (nupd + nparts - 1) / nparts)
            lane_team   = allowed%team(n)
            if( team > 0 ) lane_team = team
            if( l_gpu )then
                if( .not. lanes_insert_fit(allowed, n, box_rec, why_insert) ) return
            endif
            l_done = .true.
            if( l_children )then
                call children_part_demand(params, box_rec, smpd_rec, nptcls_part, lane_team, .false., part_cpu)
                call children_part_demand(params, box_rec, smpd_rec, nptcls_part, lane_team, l_gpu, part_gpu)
                call refine3D_final_demand(params, box_rec, smpd_rec, l_gpu .and. l_master_gpu, held, master)
            else
                call planned_demands(params, nptcls_part, lane_team, l_gpu, l_gpu .and. l_master_gpu, l_lanes, n, &
                    &.true., allowed%shares_host(), held, part_cpu, part_gpu, master, assembly)
            endif
            if( l_lanes .and. .not. l_children )then
                ! the lanes that assemble at once: every one that has a state on the host, the card's count on it
                at_once = min(n, max(1, params%nstates))
                if( l_gpu .and. l_master_gpu ) at_once = max(1, rec_device_sharers(allowed%device_bytes(), &
                    &allowed%largest_buffer_bytes(), allowed%shares_host(), OSMPL_PAD_FAC * params%box_crop, &
                    &nu_filter_device_bytes(params%box_crop, merge(NU_DEVICE_LABELS, 0, params%l_nonuniform)), at_once))
                call plan%new(allowed, n, part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER, &
                    &nptcls_part, l_gpu, team, assembly, at_once, cache_least=RES_CACHE_PLAN_FRAC, released=.true.)
            else
                call plan%new(allowed, n, part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER, &
                    &nptcls_part, l_gpu, team, cache_least=RES_CACHE_PLAN_FRAC, released=.true.)
            endif
        end subroutine plan_lanes

    end subroutine plan_allowed

    ! The PCG and the model on the device alone, as the master's steps run (no part shares the device then) or one lane's
    ! PCG at its turn: l_pcg, rec_device_fit of the twice padded box against the device less the runtime's reserve and
    ! the largest buffer; l_fits, that and, for refine3D (l_model), the model's cube beside the PCG's resident vectors
    ! (projector_volume_fit), why its bytes. nsharers: the share of one of that many whole runs at once instead
    subroutine master_gpu_fit( allowed, box, l_model, l_pcg, l_fits, why, nsharers )
        use simple_node,             only: allowance
        use simple_defs,             only: OSMPL_PAD_FAC, KBWINSZ
        use simple_gpu_budget,       only: gpu_budget
        use simple_rec_device,       only: rec_device_fit, rec_device_resident_bytes, REC_FIT_OK
        use simple_projector_device, only: projector_volume_fit, PROJ_FIT_OK, PROJ_FIT_BUFFER
        class(allowance),              intent(in)  :: allowed
        integer,                       intent(in)  :: box
        logical,                       intent(in)  :: l_model
        logical,                       intent(out) :: l_pcg, l_fits
        character(len=:), allocatable, intent(out) :: why
        integer,          optional,    intent(in)  :: nsharers
        type(gpu_budget) :: budget
        integer(int64)   :: share, need, room
        integer          :: status, nshare
        nshare = 1
        if( present(nsharers) ) nshare = nsharers
        call budget%new(allowed%device_bytes(), allowed%largest_buffer_bytes(), nshare, allowed%shares_host())
        ! as the master's pass fits them: a device that does not report its memory refuses nothing
        share = -1_int64
        if( budget%device_memory() > 0 ) share = budget%share_bytes()
        call rec_device_fit(OSMPL_PAD_FAC * box, share, budget%largest_buffer(), status, need, room)
        l_pcg  = status == REC_FIT_OK
        l_fits = l_pcg
        why    = ''
        if( l_pcg .and. l_model )then
            call budget%hold_resident(rec_device_resident_bytes(OSMPL_PAD_FAC * box))
            room = budget%room_bytes()
            call projector_volume_fit(box, OSMPL_PAD_FAC * box, KBWINSZ, room, budget%largest_buffer(), status, need)
            l_fits = status == PROJ_FIT_OK
            if( status == PROJ_FIT_BUFFER )then
                why = 'mlx=yes: the master''s model cube exceeds the GPU''s largest buffer'
            else if( .not. l_fits )then
                why = 'mlx=yes: the master''s model cube needs '//gb_str(need)//' GB of the GPU beside the PCG''s '// &
                    &'resident vectors, against the '//gb_str(room)//' GB left'
            endif
        endif
        call budget%kill
    end subroutine master_gpu_fit

    ! Each of nlanes GPU lanes inserts a part's planes of the box's full band (rec_insert_fits) in its work share, as
    ! its budget makes it; why names the role, the phase and the bytes when it does not fit
    logical function lanes_insert_fit( allowed, nlanes, box, why ) result( l_fits )
        use simple_node,              only: allowance
        use simple_gpu_budget,        only: gpu_budget
        use simple_rec_insert_device, only: rec_insert_fit
        use simple_string_utils,      only: int2str
        class(allowance),              intent(in)    :: allowed
        integer,                       intent(in)    :: nlanes, box
        character(len=:), allocatable, intent(inout) :: why
        type(gpu_budget) :: budget
        integer(int64)   :: need
        call budget%new(allowed%device_bytes(), allowed%largest_buffer_bytes(), nlanes, allowed%shares_host())
        call rec_insert_fit(box / 2, budget%work_bytes(), l_fits, need)
        if( .not. l_fits ) why = 'mlx=yes: a part''s insertion at the full band of its box '//int2str(box)//' needs '//&
            &gb_str(need)//' GB of the GPU against a work share of '//gb_str(budget%work_bytes())//' GB at '// &
            &int2str(nlanes)//' lane(s)'
        call budget%kill
    end function lanes_insert_fit

    ! the lanes an iteration over nactive selected particles admits against the node's headroom now (l_lanes: they
    ! assemble the states), their particle stores holding what the room leaves; 0 when one lane with an empty store
    ! does not fit, with why naming the charged estimates, the headroom and the largest term
    integer function admit_refine3D( params, nactive, plan, l_lanes, why ) result( nadmitted )
        use simple_node,           only: node, allowance
        use simple_resource_plan,  only: resource_plan
        use simple_defs_resources, only: RES_SAFETY_PART, RES_SAFETY_MASTER
        class(parameters),             intent(in)    :: params
        integer,                       intent(in)    :: nactive
        class(resource_plan),          intent(inout) :: plan
        logical,                       intent(in)    :: l_lanes
        character(len=:), allocatable, intent(out)   :: why
        type(node)      :: survey
        type(allowance) :: allowed
        type(demand)    :: part_cpu, part_gpu, master, assembly
        integer         :: nptcls_part
        call survey%new(look_gpu=.false.)
        call allowed%new(survey, params%ncpus, 0)
        nptcls_part = max(1, (updated_ptcls(params, nactive) + plan%parts() - 1) / max(1, plan%parts()))
        call planned_demands(params, nptcls_part, plan%lane_threads(), plan%on_gpu(), plan%on_gpu(), l_lanes, plan%lanes(), &
            &.true., plan%shares_host(), survey%own_host_bytes(), part_cpu, part_gpu, master, assembly)
        if( l_lanes )then
            nadmitted = plan%admit(allowed%host_bytes(), part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER, &
                &assembly, waiting=survey%waiting_bytes(), cache_least=0., released=.true.)
        else
            nadmitted = plan%admit(allowed%host_bytes(), part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER, &
                &waiting=survey%waiting_bytes(), cache_least=0., released=.true.)
        endif
        why = ''
        if( nadmitted < 1 ) why = plan%why_not()
        call part_cpu%kill
        call part_gpu%kill
        call master%kill
        call assembly%kill
        call allowed%kill
        call survey%kill
    end function admit_refine3D

    ! a part's demand on a CPU lane and on a GPU lane (the CPU lane's again where the run has no GPU, l_gpu false) at
    ! nptcls_part particles and team threads, each with what its lane holds, and the master's (its steps on the GPU
    ! with l_master_gpu), for the plan.
    ! With l_lanes each of nlanes lanes assembles its states one at a time (assembly, empty otherwise), its part's
    ! particle store kept meanwhile (the lane's grant, which the plan adds to the larger of the two), and keeps their
    ! trailing chains while it runs a part; the master stays charged its own assembly, which an iteration with a
    ! handshake of the assembly still makes
    subroutine planned_demands( params, nptcls_part, team, l_gpu, l_master_gpu, l_lanes, nlanes, l_process, shares_host, &
        &held, part_cpu, part_gpu, master, assembly )
        use simple_defs,            only: BATCHTHRSZ
        use simple_rec_trail_store, only: rec_trail_half_bytes
        use simple_matcher_memory,  only: matcher_block_work, matcher_map_rows
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: nptcls_part, team, nlanes
        logical,           intent(in)    :: l_gpu, l_master_gpu, l_lanes
        logical,           intent(in)    :: l_process   ! a part is a process of its own, which holds its project
        logical,           intent(in)    :: shares_host ! the device's memory is the host's
        integer(int64),    intent(in)    :: held
        class(demand),     intent(inout) :: part_cpu, part_gpu, master, assembly
        integer(int64) :: chains, held_cpu, held_gpu
        integer        :: batch, nbatches, nchains
        logical        :: l_block, l_rows
        batch    = max(1, min(nptcls_part, team * BATCHTHRSZ))
        nbatches = (nptcls_part + batch - 1) / batch
        l_block  = matcher_block_work(params, trim(params%refine))
        l_rows   = matcher_map_rows(params, trim(params%refine))
        held_cpu = 0_int64
        held_gpu = 0_int64
        if( l_process )then
            held_cpu = lane_held_bytes(params%nptcls, .false., shares_host)
            held_gpu = lane_held_bytes(params%nptcls, l_gpu, shares_host)
        endif
        call refine3D_part_demand(params, nptcls_part, batch, nbatches, team, l_block, l_rows, &
            &params%box_crop < params%box, .false., 0_int64, held_cpu, .false., part_cpu)
        ! a GPU part matches, prepares and inserts on the card, from the spectra its host memory keeps
        call refine3D_part_demand(params, nptcls_part, batch, nbatches, team, l_block, l_rows, &
            &params%box_crop < params%box, l_gpu, 0_int64, held_gpu, l_gpu, part_gpu)
        call refine3D_master_demand(params, params%nptcls, l_master_gpu, params%l_trail_rec, .false., held, master)
        call assembly%new('state assembly')
        if( .not. l_lanes ) return
        ! the states a lane is dealt: the most any lane takes
        nchains = (max(1, params%nstates) + max(1, nlanes) - 1) / max(1, nlanes)
        call refine3D_state_demand(params, nchains, l_master_gpu, params%l_trail_rec, 0_int64, assembly)
        if( params%l_trail_rec )then
            chains = 2_int64 * int(nchains, int64) * rec_trail_half_bytes(params%box_crop, params%smpd_crop)
            call part_cpu%add_host('trailing chains of its states', chains, DEMAND_FIXED)
            call part_gpu%add_host('trailing chains of its states', chains, DEMAND_FIXED)
        endif
    end subroutine planned_demands

    ! the particles an iteration updates of nactive selected ones: a record that is not selected is never read
    integer function updated_ptcls( params, nactive )
        class(parameters), intent(in) :: params
        integer,           intent(in) :: nactive
        updated_ptcls = max(1, nactive)
        if( params%l_update_frac ) updated_ptcls = max(1, nint(params%update_frac * real(nactive)))
    end function updated_ptcls

    ! bytes in GB of 10^9, one decimal
    function gb_str( nbytes ) result( str )
        integer(int64), intent(in) :: nbytes
        character(len=:), allocatable :: str
        character(len=16) :: buf
        write(buf,'(f0.1)') real(nbytes) / 1.e9
        str = trim(buf)
        if( str(1:1) == '.' ) str = '0'//str
    end function gb_str

    ! the reference bank of every state's projections and the even and odd reference volumes with one padded
    ! volume and its expanded transform while a state is projected
    subroutine add_reprojection( params, d )
        use simple_polarft_calc, only: polarft_refs_bytes
        use simple_defs,         only: OSMPL_PAD_FAC
        class(parameters), intent(in)    :: params
        class(demand),     intent(inout) :: d
        integer(int64) :: vol, pad
        call d%add_host('reference bank', polarft_refs_bytes(params%pftsz, params%kfromto(1), params%box_crop, &
            &params%nspace * params%nstates), DEMAND_FIXED)
        vol = volume_bytes(params%box_crop)
        pad = volume_bytes(OSMPL_PAD_FAC * params%box_crop)
        call d%add_host('reference volumes', 2_int64 * vol, DEMAND_FIXED)
        call d%add_host('padded reference volume', 2_int64 * pad, DEMAND_FIXED)
    end subroutine add_reprojection

    ! the sigma2 commit over the band's shells and nptcls rows
    subroutine add_sigma2( params, nptcls, d )
        use simple_sigma2_state, only: sigma2_commit_bytes
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: nptcls
        class(demand),     intent(inout) :: d
        call d%add_host('sigma2 commit', sigma2_commit_bytes(params%box / 2, params%kfromto(2) - params%kfromto(1) + 1, &
            &params%nptcls, nptcls), DEMAND_FIXED)
    end subroutine add_sigma2

    ! both halves of nstates states at the box: the reduced accumulators, the slots the two halves read the parts'
    ! contributions into (private ones on files), the finalized half (kernel, kept right-hand side), the solution and
    ! its closed form and on the host route the PCG work vectors; the chain's halves of the nchains states it keeps
    subroutine add_assembly( params, box, smpd, nstates, nchains, l_gpu, l_trail, d )
        use simple_reconstructor,   only: reconstructor_accum_bytes, reconstructor_finalized_bytes
        use simple_pcg_solver,      only: pcg_host_bytes
        use simple_rec_trail_store, only: rec_trail_half_bytes
        use simple_defs,            only: OSMPL_PAD_FAC
        use simple_rec_device,      only: rec_device_peak_bytes, rec_device_resident_bytes, rec_device_cache_bytes, &
            &rec_device_held_bytes
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: box, nstates, nchains
        real,              intent(in)    :: smpd
        logical,           intent(in)    :: l_gpu, l_trail
        class(demand),     intent(inout) :: d
        integer(int64) :: nhalves, nvox
        integer        :: nsym
        nhalves = 2_int64 * int(nstates, int64)
        nsym    = pgrp_nsym(trim(params%pgrp))
        nvox    = int(box, int64)**3
        call d%add_host('accumulators', nhalves * reconstructor_accum_bytes(box, smpd, nsym, 0), DEMAND_FIXED)
        call d%add_host('raw contribution slots', 2_int64 * raw_part_slot_bytes(box), DEMAND_FIXED)
        call d%add_host('finalized halves', nhalves * reconstructor_finalized_bytes(box, smpd, nsym, 0, .true., .true.), &
            &DEMAND_FIXED)
        call d%add_host('solutions', nhalves * 8_int64 * nvox, DEMAND_FIXED)
        if( l_trail ) call d%add_host('trailing chain', 2_int64 * int(nchains, int64) * rec_trail_half_bytes(box, smpd), &
            &DEMAND_FIXED)
        if( l_gpu )then
            ! the device solves the halves in turn: one padded working set, its resident vectors, a state's operators
            ! where it keeps them, and the cache of freed buffers it keeps (at most this: a plan on shared memory
            ! grants what is left, and the device's setup clips it to what the share leaves)
            call d%add_device('PCG device', rec_device_peak_bytes(OSMPL_PAD_FAC * box), DEMAND_FIXED)
            call d%add_device('PCG resident vectors', rec_device_resident_bytes(OSMPL_PAD_FAC * box), DEMAND_FIXED)
            call d%add_device('PCG kept operators', rec_device_held_bytes(OSMPL_PAD_FAC * box), DEMAND_FIXED)
            call d%add_device('PCG MLX cache', rec_device_cache_bytes(OSMPL_PAD_FAC * box), DEMAND_SPARE)
        else
            call d%add_host('PCG work vectors', nhalves * pcg_host_bytes(int(nvox)), DEMAND_FIXED)
        endif
    end subroutine add_assembly

    ! the bytes of a slot of a part's raw contribution to one state and half at the box
    integer(int64) function raw_part_slot_bytes( box )
        use simple_part_layout,   only: part_layout
        use simple_reconstructor, only: rec_part_layout
        integer, intent(in) :: box
        type(part_layout) :: layout
        layout = rec_part_layout(box)
        raw_part_slot_bytes = layout%slot_bytes()
        call layout%kill
    end function raw_part_slot_bytes

    ! The host bytes a shared exchange of the parts' contributions may take without displacing a lane: the room of a
    ! planned layout; else the room beside the given layout (nparts on ncunits lanes of nthr threads, nactive selected
    ! particles) on the headroom now, which the CPU lanes' demands bound from above
    integer(int64) function refine3D_exchange_room( params, nactive, plan ) result( room )
        use simple_node,           only: node, allowance
        use simple_resource_plan,  only: resource_plan
        use simple_defs_resources, only: RES_SAFETY_PART, RES_SAFETY_MASTER
        class(parameters),              intent(in) :: params
        integer,                        intent(in) :: nactive
        class(resource_plan), optional, intent(in) :: plan
        type(node)          :: survey
        type(allowance)     :: allowed
        type(resource_plan) :: given
        type(demand)        :: part_cpu, part_gpu, master, assembly
        integer             :: nlanes, nptcls_part, team
        logical             :: l_lanes
        if( present(plan) )then
            room = plan%exchange_room()
            return
        endif
        call survey%new(look_gpu=.false.)
        call allowed%new(survey, params%ncpus, 0)
        nlanes      = max(1, min(params%ncunits, params%nparts))
        nptcls_part = max(1, (updated_ptcls(params, nactive) + params%nparts - 1) / max(1, params%nparts))
        team        = max(1, params%nthr)
        l_lanes     = params%nstates > 1 .and. .not. params%l_state_defined
        call planned_demands(params, nptcls_part, team, .false., .false., l_lanes, nlanes, .true., .false., &
            &survey%own_host_bytes(), part_cpu, part_gpu, master, assembly)
        if( l_lanes )then
            call given%new(allowed, nlanes, part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER, nptcls_part, &
                &.false., team, assembly, min(nlanes, params%nstates))
        else
            call given%new(allowed, nlanes, part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER, nptcls_part, &
                &.false., team)
        endif
        room = 0_int64
        if( given%fits() ) room = given%exchange_room()
        call given%kill
        call part_cpu%kill
        call part_gpu%kill
        call master%kill
        call assembly%kill
        call allowed%kill
        call survey%kill
    end function refine3D_exchange_room

    ! the in-place transform buffer of a volume at the box
    integer(int64) function volume_bytes( box )
        integer, intent(in) :: box
        volume_bytes = 8_int64 * int(box / 2 + 1, int64) * int(box, int64)**2
    end function volume_bytes

    ! the point group's operators
    integer function pgrp_nsym( pgrp )
        use simple_sym, only: sym
        character(len=*), intent(in) :: pgrp
        type(sym) :: s
        call s%new(pgrp)
        pgrp_nsym = s%get_nsym()
        call s%kill
    end function pgrp_nsym

end module simple_refine3D_demand
