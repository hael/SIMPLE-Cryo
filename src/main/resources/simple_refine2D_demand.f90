!@descr: the demands of refine2D's roles and the planned layout of a 2D run: a part's pass, the master beside it, chunks side by side
! Every term is a size owned by the module that allocates it; these estimators only name and add them.
module simple_refine2D_demand
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: logfhandle
use simple_error,                  only: simple_exception
use simple_string_utils,           only: int2str, bytes2str
use simple_parameters,             only: parameters
use simple_resource_demand,        only: demand, lane_held_bytes, DEMAND_FIXED, DEMAND_PER_PTCL, DEMAND_SPARE
implicit none
#include "simple_local_flags.inc"

public :: refine2D_part_demand, refine2D_master_demand
public :: plan_refine2D, plan_refine2D_allowed, admit_refine2D, adopt_refine2D_layout, refine2D_exchange_room
public :: chunks_side_by_side, chunks_allowed, hand_chunk_layout
private

contains

    ! A part's pass over nptcls particles at nthr threads: the matcher's context with the classes' sums, its batch,
    ! the block kernel of a table, the shift maps of a pass that centres and the slot it publishes the classes' sums
    ! from (a private one on files); held: what the process holds when the pass starts, without the spectra it keeps
    ! between its passes: those of a cropped pass are a spare term, for without room it reads its particles again and
    ! no layout is given up for them. nstore: the particles the store has room for, where they are more than the pass's.
    ! On the GPU route (l_gpu) the particles are prepared, scored and summed on the device: its references and work, a
    ! batch held there with its in-plane rows, the class sums resident and a batch's work in them, and on the host the
    ! sums as they come back; gpu_cache: the MLX cache limit, where one is set
    subroutine refine2D_part_demand( params, nptcls, nthr, l_gpu, gpu_cache, held, d, nstore )
        use simple_matcher_memory,     only: matcher_memory_terms, matcher_block_kernel_bytes, matcher_shiftmap_bytes
        use simple_defs,               only: BATCHTHRSZ
        use simple_matcher_ptcl_batch, only: crop_particles2D
        use simple_ptcl_spectra,       only: ptcl_spectra_bytes
        use simple_stack_read_session, only: prefetch_held_bytes
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: nptcls, nthr
        logical,           intent(in)    :: l_gpu
        integer(int64),    intent(in)    :: gpu_cache, held
        class(demand),     intent(inout) :: d
        integer, optional, intent(in)    :: nstore
        integer(int64) :: fixed, per_ptcl
        integer        :: box_sums, batch, nkept
        logical        :: l_dense
        call d%new('part')
        if( held > 0_int64 ) call d%add_host('held at start', held, DEMAND_FIXED)
        box_sums = merge(params%box_crop, params%box, crop_particles2D(params))
        call matcher_memory_terms(params, params%ncls, nptcls, nthr, box_sums, fixed, per_ptcl)
        call d%add_host('matcher context and class sums', fixed, DEMAND_FIXED)
        call d%add_host('matcher batch', per_ptcl, DEMAND_PER_PTCL)
        ! a pass of several batches reads ahead of the one in hand
        batch = min(nptcls, nthr * BATCHTHRSZ)
        if( nptcls > batch ) call d%add_host('prefetch window', &
            &prefetch_held_bytes(2_int64 * int(batch, int64) * 4_int64 * int(params%box, int64)**2), DEMAND_FIXED)
        nkept = nptcls
        if( present(nstore) ) nkept = max(nptcls, nstore)
        ! Only the matcher keeps spectra between passes. make_cavgs reads each batch once.
        if( crop_particles2D(params) .and. params%prg /= 'make_cavgs' ) call d%add_host('particle buffer', &
            &ptcl_spectra_bytes(params%box_crop, nkept, nkept, params%l_centring), DEMAND_SPARE)
        if( trim(params%restore_cavgs) == 'yes' ) call d%add_host('class-sum contribution slot', &
            &contribution_slot_bytes(params%ncls, params%box_crop), DEMAND_FIXED)
        if( params%l_prob_align_mode )then
            l_dense = trim(params%refine) /= 'prob_neigh'
            if( l_dense ) call d%add_host('block kernel work', matcher_block_kernel_bytes(params, nthr), DEMAND_FIXED)
            call d%add_host('shift maps', matcher_shiftmap_bytes(params, nthr, l_dense), DEMAND_FIXED)
        endif
        if( l_gpu ) call gpu_part_device(params, box_sums, d)
        if( gpu_cache > 0_int64 ) call d%add_device('MLX cache limit', gpu_cache, DEMAND_FIXED)
    end subroutine refine2D_part_demand

    ! A GPU part's terms, on the widest band of a pass (from params%kfromto(1) to the cropped box's edge): the
    ! matching device's references resident and its work in flight within the most it takes, a batch's particles
    ! held there with the in-plane rows of their classes, the class sums of box_sums pixels resident and a batch's
    ! planes in them; on the host a batch as it goes up, and the sums as the device hands them over and as the
    ! averager takes them
    subroutine gpu_part_device( params, box_sums, d )
        use simple_math_ft,            only: fdim
        use simple_polarft_calc,       only: match_resident_bytes, match_work_bytes
        use simple_pftc_device,        only: pftc_match_flight_bytes, pftc_inpl_rows_bytes
        use simple_ptcl_prep_device,   only: ptcl_prep_held_bytes
        use simple_cavg_sum_device,    only: cavg_sum_resident_bytes, cavg_sum_grid_bytes, cavg_sum_plane_bytes
        use simple_eul_prob_tab_utils, only: disk_radius_px
        use simple_gpu_budget,         only: gpu_work_charge
        use simple_matcher_gpu_ptcls,  only: ptcl_upload_host_bytes
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: box_sums
        class(demand),     intent(inout) :: d
        integer :: band(2), nk
        real    :: radius_disk
        band        = [max(1, params%kfromto(1)), fdim(params%box_crop) - 1]
        nk          = band(2) - band(1) + 1
        radius_disk = disk_radius_px(params%shift_sigma, params%smpd, params%box)
        call d%add_device('GPU references', match_resident_bytes(params%pftsz, band, params%box, params%box_crop, &
            &params%msk_crop, params%trs, radius_disk, params%ncls, 1), DEMAND_FIXED)
        call d%add_device('GPU work', gpu_work_charge(match_work_bytes(params%pftsz, band, params%box, params%box_crop, &
            &params%msk_crop, params%trs, radius_disk, params%ncls, 1)), DEMAND_FIXED)
        call d%add_device('GPU held batch', pftc_match_flight_bytes(0_int64, 0_int64, 0, &
            &ptcl_prep_held_bytes(params%pftsz, nk, 1)), DEMAND_PER_PTCL)
        call d%add_device('GPU in-plane rows', pftc_inpl_rows_bytes(params%pftsz, nk, 1), DEMAND_PER_PTCL)
        call d%add_device('GPU class sums', cavg_sum_resident_bytes(params%ncls, box_sums) + &
            &cavg_sum_grid_bytes(params%ncls, box_sums), DEMAND_FIXED)
        call d%add_device('GPU class sums'' batch', cavg_sum_plane_bytes(box_sums), DEMAND_PER_PTCL)
        call d%add_host('batch to the GPU', ptcl_upload_host_bytes(params%box, params%box_crop, params%l_centring), &
            &DEMAND_PER_PTCL)
        call d%add_host('class sums from the GPU', 2_int64 * cavg_sum_grid_bytes(params%ncls, box_sums), DEMAND_FIXED)
    end subroutine gpu_part_device

    ! The master of a 2D run beside its parts: what the process holds (held bytes), the sigma2 commit over the
    ! particles and the classes' sums and references of its assembly at nthr threads, which reads the parts' sums one
    ! slot at a time (a private one on files). It has no step on the device
    subroutine refine2D_master_demand( params, nthr, held, d )
        use simple_matcher_memory,     only: matcher_memory_terms
        use simple_matcher_ptcl_batch, only: crop_particles2D
        use simple_sigma2_state,       only: sigma2_commit_bytes
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: nthr
        integer(int64),    intent(in)    :: held
        class(demand),     intent(inout) :: d
        integer(int64) :: fixed, per_ptcl
        call d%new('master')
        call d%add_host('held at start', held, DEMAND_FIXED)
        call d%add_host('sigma2 commit', sigma2_commit_bytes(params%box / 2, max(1, params%box_crop / 2), params%nptcls, &
            &params%nptcls), DEMAND_FIXED)
        call matcher_memory_terms(params, params%ncls, 0, nthr, merge(params%box_crop, params%box, crop_particles2D(params)), &
            &fixed, per_ptcl)
        call d%add_host('class sums and references', fixed, DEMAND_FIXED)
        if( trim(params%restore_cavgs) == 'yes' ) call d%add_host('class-sum contribution slot', &
            &contribution_slot_bytes(params%ncls, params%box_crop), DEMAND_FIXED)
    end subroutine refine2D_master_demand

    ! the bytes of a slot of a part's class-sum contribution of ncls classes at box_crop
    integer(int64) function contribution_slot_bytes( ncls, box_crop )
        use simple_part_layout, only: part_layout
        use simple_cavg_sums,   only: cavg_contrib_layout
        integer, intent(in) :: ncls, box_crop
        type(part_layout) :: layout
        layout = cavg_contrib_layout(ncls, box_crop)
        contribution_slot_bytes = layout%slot_bytes()
        call layout%kill
    end function contribution_slot_bytes

    ! the plan of a 2D run of nactive selected particles on this node under the caps ncpus and ngpus of params, on the
    ! route its mlx key names
    subroutine plan_refine2D( params, nactive, plan )
        use simple_node,            only: node, allowance
        use simple_resource_plan,   only: resource_plan
        use simple_refine3D_demand, only: looks_at_gpu
        class(parameters),    intent(in)    :: params
        integer,              intent(in)    :: nactive
        class(resource_plan), intent(inout) :: plan
        type(node)      :: survey
        type(allowance) :: allowed
        call survey%new(look_gpu=looks_at_gpu(params))
        call allowed%new(survey, params%ncpus, params%ngpus)
        call plan_refine2D_allowed(params, allowed, survey%own_host_bytes(), nactive, plan, survey%gpu_why_not())
        call allowed%kill
        call survey%kill
    end subroutine plan_refine2D

    ! The plan under an allowance whose master holds held bytes, for a run of nactive selected particles: a record that
    ! is not selected is never read. The route is the mlx key's, for every lane: no the
    ! CPU; yes the GPU, and no plan where the allowance has none (why_no_gpu says why) or it holds no part; auto the
    ! GPU where the allowance has one that holds a part, the CPU otherwise. A lane's team is nthr where the command
    ! line gives it, the cores divided evenly over the lanes otherwise. The lanes are the most that fit, from one
    ! per team down, each charged a pass over its part of the particles at its team; on the GPU a lane's work share
    ! holds a batch of its class sums (lanes_sums_fit)
    subroutine plan_refine2D_allowed( params, allowed, held, nactive, plan, why_no_gpu )
        use simple_node,           only: allowance
        use simple_resource_plan,  only: resource_plan, most_lanes, PLAN_NO_GPU, PLAN_NO_MEMORY
        use simple_defs_resources, only: RES_SAFETY_PART, RES_SAFETY_MASTER, RES_PARTS_PER_LANE
        class(parameters),          intent(in)    :: params
        class(allowance),           intent(in)    :: allowed
        integer(int64),             intent(in)    :: held
        integer,                    intent(in)    :: nactive
        class(resource_plan),       intent(inout) :: plan
        character(len=*), optional, intent(in)    :: why_no_gpu
        type(demand) :: part_cpu, part_gpu, master
        character(len=:), allocatable :: why_sums
        integer :: nptcls_part, nlanes, nparts, team, lane_team, batch
        logical :: l_gpu, l_required, l_tried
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
        team = 0
        if( .not. params%l_nthr_absent ) team = params%nthr
        nptcls_part = max(1, nactive)
        why_sums    = ''
        ! an allowance without a core
        if( most_lanes(allowed, team) < 1 ) call plan%new(allowed, 0, part_cpu, part_gpu, master, 1., 1., nptcls_part, l_gpu)
        do
            l_tried = .false.
            do nlanes = most_lanes(allowed, team), 1, -1
                nparts      = RES_PARTS_PER_LANE * nlanes
                nptcls_part = max(1, (max(1, nactive) + nparts - 1) / nparts)
                lane_team   = allowed%team(nlanes)
                if( team > 0 ) lane_team = team
                batch = huge(batch)
                if( l_gpu )then
                    batch = lane_batch(params, allowed, nlanes, nptcls_part, lane_team)
                    if( .not. lanes_sums_fit(params, allowed, nlanes, batch, why_sums) ) cycle
                endif
                l_tried = .true.
                call planned_demands(params, nptcls_part, lane_team, l_gpu, allowed%shares_host(), allowed%cores(), held, &
                    &part_cpu, part_gpu, master)
                call plan%new(allowed, nlanes, part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER, nptcls_part, &
                    &l_gpu, team, batch_most=batch)
                if( plan%fits() ) exit
            end do
            ! no lane count's work share holds a batch of the class sums: no plan on the GPU, with its bytes
            if( .not. l_tried ) call plan%refuse(PLAN_NO_MEMORY, why_sums)
            if( plan%fits() .or. .not. l_gpu .or. l_required ) exit
            ! mlx=auto and the GPU holds no part
            l_gpu = .false.
        end do
        call part_cpu%kill
        call part_gpu%kill
        call master%kill
    end subroutine plan_refine2D_allowed

    ! The most particles a batch has in one of nlanes GPU parts of nptcls_part particles and team threads: fifty a thread,
    ! cut to the work share its budget makes as the part cuts it (matcher_gpu_pass%cut_batch), wherever its band ends
    integer function lane_batch( params, allowed, nlanes, nptcls_part, team ) result( batch )
        use simple_defs,               only: BATCHTHRSZ
        use simple_node,               only: allowance
        use simple_gpu_budget,         only: gpu_budget
        use simple_cavg_sum_device,    only: cavg_sum_batch_room
        use simple_matcher_memory,     only: matcher_card_most, matcher_cut_batch
        use simple_matcher_ptcl_batch, only: crop_particles2D
        class(parameters), intent(in) :: params
        class(allowance),  intent(in) :: allowed
        integer,           intent(in) :: nlanes, nptcls_part, team
        type(gpu_budget) :: budget
        integer          :: room
        call budget%new(allowed%device_bytes(), allowed%largest_buffer_bytes(), nlanes, allowed%shares_host())
        room  = min(matcher_card_most(params, budget%work_bytes()), cavg_sum_batch_room(params%ncls, &
            &merge(params%box_crop, params%box, crop_particles2D(params)), budget%work_bytes()))
        batch = matcher_cut_batch(max(1, min(nptcls_part, team * BATCHTHRSZ)), team, room)
        call budget%kill
    end function lane_batch

    ! Each of nlanes GPU lanes holds a batch of its class sums in its work share, as its budget makes it and as the
    ! device's open judges it (cavg_sum_fit), at the part's batch (lane_batch); why names the bytes when it does not fit
    logical function lanes_sums_fit( params, allowed, nlanes, batch, why ) result( l_fits )
        use simple_node,               only: allowance
        use simple_gpu_budget,         only: gpu_budget
        use simple_cavg_sum_device,    only: cavg_sum_fit
        use simple_matcher_ptcl_batch, only: crop_particles2D
        class(parameters),             intent(in)    :: params
        class(allowance),              intent(in)    :: allowed
        integer,                       intent(in)    :: nlanes, batch
        character(len=:), allocatable, intent(inout) :: why
        type(gpu_budget) :: budget
        integer(int64)   :: need
        call budget%new(allowed%device_bytes(), allowed%largest_buffer_bytes(), nlanes, allowed%shares_host())
        call cavg_sum_fit(params%ncls, merge(params%box_crop, params%box, crop_particles2D(params)), batch, &
            &budget%work_bytes(), l_fits, need)
        if( .not. l_fits ) why = 'mlx=yes: a batch of '//int2str(batch)//' particles in the class sums needs '//bytes2str(need)//&
            &' of the GPU against a work share of '//bytes2str(budget%work_bytes())//' at '//int2str(nlanes)//' at once'
        call budget%kill
    end function lanes_sums_fit

    ! the lanes an iteration over nactive selected particles admits against the node's headroom now, at the iteration's
    ! demands; 0 when none fits, with why naming the charged estimates, the headroom and the largest term
    integer function admit_refine2D( params, nactive, plan, why ) result( nadmitted )
        use simple_node,           only: node, allowance
        use simple_resource_plan,  only: resource_plan
        use simple_defs_resources, only: RES_SAFETY_PART, RES_SAFETY_MASTER
        class(parameters),             intent(in)    :: params
        integer,                       intent(in)    :: nactive
        class(resource_plan),          intent(inout) :: plan
        character(len=:), allocatable, intent(out)   :: why
        type(node)      :: survey
        type(allowance) :: allowed
        type(demand)    :: part_cpu, part_gpu, master
        integer         :: nptcls_part
        call survey%new(look_gpu=.false.)
        call allowed%new(survey, params%ncpus, 0)
        nptcls_part = max(1, (max(1, nactive) + plan%parts() - 1) / max(1, plan%parts()))
        call planned_demands(params, nptcls_part, plan%lane_threads(), plan%on_gpu(), plan%shares_host(), &
            &plan%master_threads(), survey%own_host_bytes(), part_cpu, part_gpu, master)
        nadmitted = plan%admit(allowed%host_bytes(), part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER, &
            &waiting=survey%waiting_bytes())
        why = ''
        if( nadmitted < 1 ) why = 'no lane fits the headroom of '//bytes2str(plan%headroom_bytes())//': a part needs '// &
            &bytes2str(part_cpu%host_bytes(plan%batch_size(), plan%lane_threads()))//' ('// &
            &part_cpu%largest_term(plan%batch_size(), plan%lane_threads())//' the largest term), the master '// &
            &bytes2str(master%host_bytes(0, plan%master_threads()))
        call part_cpu%kill
        call part_gpu%kill
        call master%kill
        call allowed%kill
        call survey%kill
    end function admit_refine2D

    ! The host bytes a shared exchange of the parts' class sums may take without displacing a lane: the room of a
    ! planned layout; else the room beside the given layout (nparts on ncunits lanes of nthr threads, nactive selected
    ! particles, the master at nthr_master) on the headroom now, its lanes charged the GPU route's host terms, which
    ! hold the CPU route's
    integer(int64) function refine2D_exchange_room( params, nactive, nthr_master, plan ) result( room )
        use simple_node,           only: node, allowance
        use simple_resource_plan,  only: resource_plan
        use simple_defs_resources, only: RES_SAFETY_PART, RES_SAFETY_MASTER
        class(parameters),              intent(in) :: params
        integer,                        intent(in) :: nactive, nthr_master
        class(resource_plan), optional, intent(in) :: plan
        type(node)          :: survey
        type(allowance)     :: allowed
        type(resource_plan) :: given
        type(demand)        :: part_cpu, part_gpu, master
        integer             :: nlanes, nptcls_part, team
        if( present(plan) )then
            room = plan%exchange_room()
            return
        endif
        call survey%new(look_gpu=.false.)
        call allowed%new(survey, params%ncpus, 0)
        nlanes      = max(1, min(params%ncunits, params%nparts))
        nptcls_part = max(1, (max(1, nactive) + params%nparts - 1) / max(1, params%nparts))
        team        = max(1, params%nthr)
        ! the device is not looked at: as one with its own memory, whose library takes more of the host's
        call planned_demands(params, nptcls_part, team, trim(params%mlx) /= 'no', .false., max(1, nthr_master), &
            &survey%own_host_bytes(), part_cpu, part_gpu, master)
        call given%new(allowed, nlanes, part_gpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER, nptcls_part, &
            &.false., team)
        room = 0_int64
        if( given%fits() ) room = given%exchange_room()
        call given%kill
        call part_cpu%kill
        call part_gpu%kill
        call master%kill
        call allowed%kill
        call survey%kill
    end function refine2D_exchange_room

    ! a part's demand on a CPU lane and on a GPU lane (the CPU lane's again where the run has no GPU, l_gpu false) at
    ! nptcls_part particles and team threads, each with what its lane holds, and the master's at nthr_master threads
    ! with its own held bytes, for the plan; shares_host: the device's memory is the host's
    subroutine planned_demands( params, nptcls_part, team, l_gpu, shares_host, nthr_master, held, part_cpu, part_gpu, master )
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: nptcls_part, team, nthr_master
        logical,           intent(in)    :: l_gpu, shares_host
        integer(int64),    intent(in)    :: held
        class(demand),     intent(inout) :: part_cpu, part_gpu, master
        call refine2D_part_demand(params, nptcls_part, team, .false., 0_int64, &
            &lane_held_bytes(params%nptcls, .false., shares_host), part_cpu)
        call refine2D_part_demand(params, nptcls_part, team, l_gpu, 0_int64, &
            &lane_held_bytes(params%nptcls, l_gpu, shares_host), part_gpu)
        call refine2D_master_demand(params, nthr_master, held, master)
    end subroutine planned_demands

    ! make_cavgs has no GPU step. Charge its master and workers a CPU pass over all records at this
    ! command's working box, including the derived padded box and sampling.
    subroutine adopt_refine2D_layout( params, lanes )
        use simple_resource_plan, only: resource_plan
        use simple_qsys_lanes,    only: qsys_lanes
        class(parameters), intent(inout) :: params
        type(qsys_lanes),  intent(inout) :: lanes
        character(len=:), allocatable :: why
        type(resource_plan) :: plan
        params%mlx = 'no'
        call plan_refine2D(params, params%nptcls, plan)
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
        call plan%fill_lanes(lanes)
        write(logfhandle,'(A,I0,A)') '>>> MAKE_CAVGS BOX ', params%box_crop, ' '//plan%describe()
        call plan%kill
    end subroutine adopt_refine2D_layout

    ! How many of nasked whole 2D runs (the chunks of solve2D_chunks) run side by side on the GPU of this node, each
    ! a run of nptcls_run particles at nthr_run threads a process (0: the cores divided evenly over the processes at
    ! once) in the classes and boxes params describes: the most, at most nasked, whose share of the device holds a run's
    ! device demand (chunks_allowed). nparts_run: the parts of a run, which share the device among themselves alone, so
    ! one such run takes it at a time. 0 with why: not one fits, or the caps and the build leave no usable GPU
    subroutine chunks_side_by_side( params, nptcls_run, nthr_run, nasked, nparts_run, nruns, why )
        use simple_node,            only: node, allowance
        use simple_refine3D_demand, only: looks_at_gpu
        class(parameters),             intent(in)  :: params
        integer,                       intent(in)  :: nptcls_run, nthr_run, nasked, nparts_run
        integer,                       intent(out) :: nruns
        character(len=:), allocatable, intent(out) :: why
        type(node)      :: survey
        type(allowance) :: allowed
        call survey%new(look_gpu=looks_at_gpu(params))
        call allowed%new(survey, params%ncpus, params%ngpus)
        if( allowed%gpus() < 1 )then
            nruns = 0
            why   = 'no GPU the run can use: '//survey%gpu_why_not()
        else
            call chunks_allowed(params, allowed, nptcls_run, nthr_run, nasked, nparts_run, nruns, why)
        endif
        call allowed%kill
        call survey%kill
    end subroutine chunks_side_by_side

    ! chunks_side_by_side under an allowance: the most runs, from nasked down (from one where a run has parts), with
    ! a share of the device for each of their processes (the device over them, less the runtime's reserve) that
    ! holds what a part is charged there with its cache, and a work share that holds a batch of its class sums
    subroutine chunks_allowed( params, allowed, nptcls_run, nthr_run, nasked, nparts_run, nruns, why )
        use simple_node,            only: allowance
        use simple_gpu_budget,      only: gpu_cache_cap, gpu_share_bytes
        use simple_resource_demand, only: byte_charge, byte_sum
        use simple_defs_resources,  only: RES_SAFETY_PART
        class(parameters),             intent(in)  :: params
        class(allowance),              intent(in)  :: allowed
        integer,                       intent(in)  :: nptcls_run, nthr_run, nasked, nparts_run
        integer,                       intent(out) :: nruns
        character(len=:), allocatable, intent(out) :: why
        type(demand)   :: part
        integer(int64) :: need, share
        integer        :: n, batch, nthr, nprocs, nptcls_part
        nruns = 0
        why   = ''
        ! a device that does not report its memory refuses nothing, as a part's budget on it
        if( allowed%device_bytes() <= 0_int64 )then
            nruns = merge(1, max(1, nasked), nparts_run > 1)
            return
        endif
        nptcls_part = max(1, (max(1, nptcls_run) + max(1, nparts_run) - 1) / max(1, nparts_run))
        do n = merge(1, max(1, nasked), nparts_run > 1), 1, -1
            nprocs = n * max(1, nparts_run)
            nthr   = nthr_run
            if( nthr < 1 ) nthr = allowed%team(nprocs)
            call refine2D_part_demand(params, nptcls_part, nthr, .true., 0_int64, 0_int64, part)
            share  = gpu_share_bytes(allowed%device_bytes(), nprocs, allowed%shares_host())
            batch  = lane_batch(params, allowed, nprocs, nptcls_part, nthr)
            need   = byte_sum(byte_charge(RES_SAFETY_PART, part%device_bytes(batch)), gpu_cache_cap(part%device_bytes(batch)))
            if( share >= need )then
                if( lanes_sums_fit(params, allowed, nprocs, batch, why) )then
                    nruns = n
                    why   = ''
                    exit
                endif
            else
                why = 'a part of a chunk''s run is charged '//bytes2str(need)//' of the GPU against a share of '//&
                    &bytes2str(share)//' at '//int2str(nprocs)//' at once'
            endif
        end do
        call part%kill
    end subroutine chunks_allowed

    ! The parts and threads of a chunk's solve2D on its command line child, nruns chunks at once on ncores cores. The
    ! parts are those of params (none for one part, 0 for a chunk that plans them). A team already on child stays.
    ! Without one the cores are divided evenly over the chunks: the share is the team of a chunk without parts and
    ! the cap (ncpus) of one that divides it over its own parts
    subroutine hand_chunk_layout( params, ncores, nruns, child )
        use simple_cmdline,    only: cmdline
        use simple_map_reduce, only: even_team
        class(parameters), intent(in)    :: params
        integer,           intent(in)    :: ncores, nruns
        class(cmdline),    intent(inout) :: child
        integer :: share
        logical :: l_team
        share  = even_team(ncores, nruns)
        l_team = child%get_iarg('nthr') > 0
        if( params%nparts /= 1 ) call child%set('nparts', params%nparts)
        if( .not. l_team ) call child%set('nthr', merge(share, 0, params%nparts == 1))
        if( .not. l_team .or. params%ncpus > 0 ) call child%set('ncpus', share)
    end subroutine hand_chunk_layout

end module simple_refine2D_demand
