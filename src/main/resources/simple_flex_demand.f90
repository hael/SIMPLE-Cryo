!@descr: distributed FLEX host and device demand over a fit round and the master's successive intervals
module simple_flex_demand
use, intrinsic :: iso_fortran_env, only: int64, real64
use simple_defs,                   only: MAXIMGBATCHSZ, logfhandle
use simple_defs_resources,         only: RES_SAFETY_FLEX_PART, RES_SAFETY_FLEX_MASTER
use simple_node,                   only: allowance
use simple_resource_plan,          only: resource_plan, most_lanes, PLAN_NO_MEMORY
use simple_flex_pca_stages,        only: flex_half_counts, FLEX_HALF_MIN, FLEX_SHARD_HALF_MIN
use simple_parameters,             only: parameters
use simple_timer,                  only: clock_count, tdiff
use simple_syslib,                 only: get_current_footprint_bytes, get_current_rss_bytes
use simple_memory_monitor,         only: memory_sample, mem_report, mem_span_begin, mem_span_end
use simple_qsys_resident_lane,     only: resident_job_allocation
use simple_qsys_process_pool,      only: process_pool_footprint
use simple_resource_records,       only: write_resources_record, measured_kind
use simple_resource_demand,        only: demand, DEMAND_FIXED, DEMAND_PER_THREAD, DEMAND_PER_PTCL, DEMAND_SPARE, byte_sum, &
    &byte_product, byte_charge
use simple_refine3D_demand,        only: add_assembly, add_rec_part, plan_allowed
use simple_gpu_device,             only: gpu_memory_now
use simple_gpu_budget,             only: gpu_share_bytes, gpu_cache_cap
use simple_matcher_ptcl_io,        only: imgbatch_bytes
use simple_flex_pca_rounds,        only: flex_pca_rounds, flex_round_shape
use simple_flex_lattice_volume,    only: flex_prepare_bytes
use simple_flex_pca_polar,         only: flex_bank_bytes
use simple_flex_pca_planes,        only: plane_window_bytes
use simple_flex_pca_fit_types,     only: flex_fit_bytes, flex_host_storage
use simple_flex_pca_coupled_op,    only: flex_solve_host_bytes, flex_tile_bytes
use simple_flex_pca_embed,         only: flex_latent_bytes, flex_embed_bytes
use simple_flex_pca_deconv,        only: flex_deconv_bytes
use simple_flex_insert_device,     only: flex_insert_lattice_fit
use simple_flex_estep_device,      only: flex_estep_fit
use simple_flex_gpu_pass,          only: flex_solve_room
use simple_flex_solve_device,      only: flex_solve_fit
implicit none
private

public :: plan_flex, flex_partition_valid, admit_flex
public :: flex_current_bytes
public :: build_flex_demand, flex_device_fits, start_flex_records, finish_flex_records

contains

    ! Validate the very slices qsys will send. Reconstruction eo and the mod-4
    ! covariance split are independent. Selection order is the reduction order.
    logical function flex_partition_valid( pinds, eo, nparts, rows, why ) result( valid )
        use simple_map_reduce,   only: split_nobjs_even
        use simple_string_utils, only: int2str
        integer,                       intent(in)  :: pinds(:), eo(:), nparts
        integer,                       intent(out) :: rows(2)
        character(len=:), allocatable, intent(out) :: why
        integer, allocatable :: parts(:,:)
        integer :: i, first, last, halves(2)
        valid = .false.
        rows = 0
        why = 'invalid FLEX selection or part count'
        if( size(pinds) /= size(eo) .or. nparts < 1 .or. nparts > size(pinds) ) return
        why = 'a global mod-4 half has fewer than 100 particles'
        if( minval(flex_half_counts(pinds)) < FLEX_HALF_MIN ) return
        parts = split_nobjs_even(size(pinds),nparts)
        do i = 1, nparts
            first = parts(i,1)
            last = parts(i,2)
            halves = flex_half_counts(pinds(first:last))
            if( minval(halves) < FLEX_SHARD_HALF_MIN )then
                why = 'part '//int2str(i)//' needs at least two particles in each mod-4 half'
                return
            endif
            if( .not. any(eo(first:last)==0) .or. .not. any(eo(first:last)==1) )then
                why = 'part '//int2str(i)//' needs both project even and odd rows'
                return
            endif
            rows = max(rows,halves)
        end do
        valid = .true.
        why = ''
    end function flex_partition_valid

    ! One part per lane. A rank can decrease during the fit. Size at the
    ! requested rank and the full fitting band, including the final joint pass.
    ! nlanes: a given layout's lanes, the only count tried, sized on the route the
    ! allowance offers whatever mlx requires (the host room beside them is the question)
    subroutine plan_flex( params, allowed, pinds, eo, rank, states, request, plan, worker, master, nsym, nlanes )
        use simple_flex_pca_coupled_op,           only: flex_lattice_shape
        use simple_flex_pca_polar,                only: polar_split, polar_samples, polar_exact_samples
        use simple_flex_probe_fit,                only: COV_EM_MIX, cov_polar_ndir
        use simple_flex_pca_plane_cache,          only: plane_cache_applicable, plane_cache_bytes
        use simple_flex_reconstructor_latent_ops, only: projected_model_kfromto
        class(parameters),   intent(in)    :: params
        class(allowance),    intent(in)    :: allowed
        integer,             intent(in)    :: pinds(:), eo(:), rank, states, request
        type(resource_plan), intent(inout) :: plan
        type(demand),        intent(inout) :: worker, master
        integer, optional,   intent(in)    :: nsym, nlanes
        type(flex_round_shape) :: shape, base
        type(demand)           :: d
        integer                :: n, team, halves(2), rows(2), band(2), split, i, box, nrows, nfirst, nlast
        integer(int64)         :: largest, paired, device_peak, buffer_peak, solve_peak, solve_room, solve_fits_in, charge
        real                   :: smpd
        logical                :: ok, gpu, solve_ok, strict
        character(len=:), allocatable :: why
        character(len=160) :: detail
        call plan%refuse(PLAN_NO_MEMORY,'invalid FLEX working box')
        if( params%box_crop < 2 .or. params%box_crop > 1024 .or. mod(params%box_crop,2) /= 0 ) return
        if( params%box > 65535 .or. params%box < params%box_crop ) return
        if( .not. flex_partition_valid(pinds,eo,1,rows,why) )then
            call plan%refuse(PLAN_NO_MEMORY,why)
            return
        endif
        halves = rows
        base = flex_round_shape(box=params%box,crop=params%box_crop,held=flex_current_bytes(),iter=2)
        ! Complex observation and transfer and real CTF square on the native half-plane.
        base%plane = 20_int64*(params%box+1)*(params%box/2+1)
        if( plane_cache_applicable(params) ) base%cache = plane_cache_bytes(base%crop)
        band = projected_model_kfromto(base%crop,params%smpd_crop,params%lp)
        split = polar_split(band(2))
        associate( a=>base%fit(1) )
            a%rank = rank
            a%mixture = COV_EM_MIX
            a%polar = polar_samples(split+1,band(2))
            a%band = band(2)-split
            call flex_lattice_shape(base%crop,params%smpd_crop,band(2),rank,a%slots,a%expanded,a%lattice)
        end associate
        ! Full disc with a tap beyond the outer ring. Plane clipping can only reduce it.
        base%fit(1)%rings = band(2)+1
        base%fit(1)%area = (2*band(2)+3)*(band(2)+2)
        base%fit(1)%low = polar_exact_samples(split)
        if( present(nsym) ) base%sym = nsym
        base%fit(2) = base%fit(1)
        box = params%box
        if( params%rec_states_box > 0 ) box = params%rec_states_box
        smpd = params%smpd*params%box/box
        if( params%rec_states /= 'no' )then
            base%states = states
            base%delivery = assembly_bytes(params,box)
        endif
        ! Only an allowance surveyed for the requested route can offer a GPU.
        strict = params%mlx == 'yes' .and. .not. present(nlanes)
        gpu = allowed%gpus() > 0
        if( strict .and. .not.gpu )then
            call plan%refuse(PLAN_NO_MEMORY,'mlx=yes requires a usable GPU with custom kernels')
            return
        endif
        ! The state maps come last, on lanes of their own: a GPU that holds none of them stops the run here.
        if( strict .and. base%states > 0 )then
            call plan_allowed(params,allowed,base%held,size(pinds),.true.,.false.,plan,box=box)
            if( .not. plan%fits() )then
                why = 'state maps: '//plan%why_not()
                call plan%refuse(PLAN_NO_MEMORY,why)
                return
            endif
        endif
        solve_ok = .false.
        if( gpu )then
            ! The same full-band bound covers both halves, the merge and the joint fit.
            solve_room = gpu_share_bytes(allowed%device_bytes(),1,allowed%shares_host())
            solve_fits_in = flex_solve_room(max(0_int64,solve_room-gpu_cache_cap(0_int64)))
            call flex_solve_fit(base%crop,rank,base%fit(1)%slots,solve_fits_in,allowed%largest_buffer_bytes(), &
                &solve_ok,solve_peak,buffer=largest)
            charge = solve_charge(solve_peak,solve_room)
            if( solve_peak == 0 )then
                detail = 'exceeds the index limit'
            else if( charge > solve_room )then
                write(detail,'(2(a,f0.1),a)') 'needs ',real(charge)/1.e9,' GB of the device with its transforms &
                    &in the smallest batches, which offers ',real(solve_room)/1.e9,' GB'
            else
                write(detail,'(a,f0.1,a)') 'exceeds the buffer limit of the device with ',real(largest)/1.e9,' GB'
            endif
            solve_ok = solve_ok .and. charge <= solve_room
            ! the plan applies the master's safety factor to its device demand again
            solve_peak = max(solve_peak,int(real(charge,real64)/RES_SAFETY_FLEX_MASTER,int64))
            if( strict .and. .not.solve_ok )then
                why = 'mlx=yes master solve '//trim(detail)
                call plan%refuse(PLAN_NO_MEMORY,why)
                return
            endif
            call try_layouts
            if( plan%fits() .or. strict ) return
        endif
        gpu = .false.
        call try_layouts
      contains
        subroutine try_layouts
            call plan%refuse(PLAN_NO_MEMORY,'no FLEX lane fits the core allowance')
            nfirst = min(most_lanes(allowed,request),size(pinds))
            nlast  = 1
            if( present(nlanes) )then
                nfirst = nlanes
                nlast  = nlanes
            endif
            do n = nfirst, nlast, -1
                if( .not. flex_partition_valid(pinds,eo,n,rows,why) ) cycle
                team = allowed%team(n)
                if( request > 0 ) team = request
                nrows = (size(pinds)+n-1)/n
                call worker%new('flex worker')
                call master%new('flex master')
                ok = .true.
                paired = 0
                device_peak = 0
                buffer_peak = 0
                do i = 2, 1, -1
                    shape = base
                    shape%nfits = i
                    shape%team = allowed%cores()
                    shape%carry = paired
                    shape%fit%rows = halves
                    if( i == 1 ) shape%fit(1)%rows = size(pinds)
                    shape%fit(1)%dirs = cov_polar_ndir(shape%fit(1)%rows)
                    shape%fit(2)%dirs = cov_polar_ndir(halves(2))
                    call consider('setup',master)
                    call consider('fold',master)
                    call consider('solve',master)
                    if( i == 2 )then
                        call consider('merge',master)
                        ! Reserve the paired objects that can live through the joint solve.
                        ! Exclude the process and cache, already charged to the joint fit.
                        call consider('barrier',master)
                        paired = max(0_int64,d%host_bytes(MAXIMGBATCHSZ,shape%team)-base%held-base%cache*MAXIMGBATCHSZ)
                    else
                        call consider('embedding',master)
                        call consider('states',master)
                        call consider('publication',master)
                    endif
                    shape%carry = 0
                    shape%part = 1
                    shape%team = team
                    shape%fit%rows = rows
                    if( i == 1 ) shape%fit(1)%rows = nrows
                    call consider('worker',worker)
                    call consider('write',worker)
                    if( gpu .and. ok )then
                        device_peak = max(device_peak,d%device_bytes(MAXIMGBATCHSZ))
                        buffer_peak = max(buffer_peak,largest)
                    endif
                end do
                if( .not. ok )then
                    call plan%refuse(PLAN_NO_MEMORY,'invalid FLEX demand dimensions')
                    return
                endif
                ! Delivery is successive. Reserve the larger per-lane peak, never
                ! a reconstruction at the cropped fitting lattice.
                if( base%states > 0 )then
                    call d%new('flex delivery')
                    call d%add_host('project and process',base%held,DEMAND_FIXED)
                    ! The child divides project rows before filtering. A contiguous
                    ! subset can land entirely on one reconstruction worker.
                    nrows = min(size(pinds),max(nrows,1+(params%nptcls-1)/n))
                    call add_rec_part(params,box,smpd,nrows,team,.false.,d)
                    if( d%host_bytes(0,team) > worker%host_bytes(MAXIMGBATCHSZ,team) ) worker = d
                endif
                call add_held_planes(shape,worker)
                ! Successive intervals can set different host and device maxima.
                if( gpu )then
                    if( device_peak > worker%device_bytes(MAXIMGBATCHSZ) ) call worker%add_device('other worker interval', &
                        &device_peak-worker%device_bytes(MAXIMGBATCHSZ),DEMAND_FIXED)
                    if( .not.flex_device_fits(worker,buffer_peak,allowed%device_bytes(),allowed%largest_buffer_bytes(), &
                        &n,allowed%shares_host()) )then
                        call plan%refuse(PLAN_NO_MEMORY,'FLEX worker exceeds device or single buffer limit')
                        cycle
                    endif
                    ! Keep the host solve estimate for an auto fallback. Try the same
                    ! workers with CPU PCG before reducing their concurrency.
                    if( solve_ok )then
                        d = master
                        call d%add_device('serial solve and cache',solve_peak,DEMAND_FIXED)
                        call plan%new(allowed,n,worker,worker,d,RES_SAFETY_FLEX_PART,RES_SAFETY_FLEX_MASTER,nrows, &
                            &gpu,team=request,batch_capacity=MAXIMGBATCHSZ,serial_device=.true.)
                        if( plan%fits() )then
                            master = d
                            return
                        endif
                        if( strict ) cycle
                    endif
                endif
                call plan%new(allowed,n,worker,worker,master,RES_SAFETY_FLEX_PART,RES_SAFETY_FLEX_MASTER,nrows, &
                    &gpu,team=request,batch_capacity=MAXIMGBATCHSZ)
                if( plan%fits() ) return
            end do
        end subroutine try_layouts

        subroutine consider( interval, peak )
            character(len=*), intent(in)    :: interval
            type(demand),     intent(inout) :: peak
            if( .not. ok ) return
            call build_flex_demand(shape,interval,gpu .and. shape%part>0,d,largest,ok)
            if( d%host_bytes(MAXIMGBATCHSZ,shape%team) > peak%host_bytes(MAXIMGBATCHSZ,shape%team) ) peak = d
        end subroutine consider
    end subroutine plan_flex

    ! The prepared planes' windows of a part's rows: held where the plan has room for them, at the cost of no lane
    subroutine add_held_planes( shape, worker )
        type(flex_round_shape), intent(in)    :: shape
        type(demand),           intent(inout) :: worker
        call worker%add_host('held planes',plane_window_bytes(shape%fit(1)%area,sum(shape%fit(:shape%nfits)%rows)),DEMAND_SPARE)
    end subroutine add_held_planes

    ! The device bytes a master solve of need bytes is charged: the solve under its safety factor, and its cache one
    ! more working set where the room has it, less where it has not, as the pass caps it (flex_gpu_pass lend), never
    ! below the cache's floor. A charge above room is a solve the device does not hold
    pure integer(int64) function solve_charge( need, room )
        integer(int64), intent(in) :: need, room
        solve_charge = byte_charge(RES_SAFETY_FLEX_MASTER,need)
        solve_charge = byte_sum(solve_charge,max(gpu_cache_cap(0_int64),min(gpu_cache_cap(need),room-min(room,solve_charge))))
    end function solve_charge

    integer function admit_flex( plan, headroom, worker, master, live, waiting ) result( n )
        type(resource_plan), intent(inout) :: plan
        integer(int64),      intent(in)    :: headroom
        type(demand),        intent(in)    :: worker, master
        integer(int64),      intent(in)    :: live, waiting
        integer(int64) :: room, held
        ! The survey credits the master's footprint and the waiting pool as reusable.
        ! Reserve any excess over the master estimate. Admission handles the pool credit.
        held = master%host_bytes(MAXIMGBATCHSZ,plan%master_threads())
        room = max(0_int64,headroom-max(0_int64,max(0_int64,live)-held))
        n = plan%admit(room,worker,worker,master,RES_SAFETY_FLEX_PART,RES_SAFETY_FLEX_MASTER,waiting=waiting)
    end function admit_flex

    integer(int64) function assembly_bytes( params, box )
        class(parameters), intent(in) :: params
        integer,           intent(in) :: box
        type(demand) :: delivery
        call delivery%new('state')
        call add_assembly(params,box,params%smpd*params%box/box,1,1,.false.,.false.,delivery)
        assembly_bytes = delivery%host_bytes(0,params%nthr)
        call delivery%kill
    end function assembly_bytes

    ! One limit per process and one per allocation. A negative allocation limit is none (CUDA reports
    ! none): the process's share, which holds its largest buffer, then bounds the lanes alone.
    logical function flex_device_fits( d, largest, device, buffer, lanes, unified )
        type(demand),   intent(in) :: d
        integer(int64), intent(in) :: largest, device, buffer
        integer,        intent(in) :: lanes
        logical,        intent(in) :: unified
        integer(int64) :: n
        flex_device_fits = .false.
        if( lanes < 1 .or. min(largest,device) < 1 ) return
        if( buffer >= 0 .and. largest > buffer ) return
        n = d%device_bytes(MAXIMGBATCHSZ)
        if( n < largest ) return
        flex_device_fits = byte_sum(n,gpu_cache_cap(n)) <= gpu_share_bytes(device,lanes,unified)
    end function flex_device_fits

    ! The caller supplies the actual lattice, team and bank dimensions. The master has no
    ! E-step. The worker has no solver. Fold, solve, pair merge and delivery are successive.
    subroutine build_flex_demand( shape, interval, gpu, d, largest, ok )
        type(flex_round_shape), intent(in)    :: shape
        character(len=*),       intent(in)    :: interval
        logical,                intent(in)    :: gpu
        type(demand),           intent(inout) :: d
        integer(int64),         intent(out)   :: largest
        logical,                intent(out)   :: ok
        type(flex_host_storage) :: b
        integer(int64)          :: tables, pool, work, transient, need, buffer, insertion, resident, scratch, tile
        integer(int64)          :: bank, bank_thread, retained
        integer(int64)          :: upload, rows, model_peak, row_peak, fetch
        integer                 :: i, box
        logical                 :: worker, fits, post, solve
        character(len=2)        :: tag
        worker = shape%part > 0
        call d%new(merge('flex worker','flex master',worker))
        largest = 0
        ok = .false.
        if( shape%part < 0 .or. shape%states < 0 ) return
        if( shape%nfits < 1 .or. shape%nfits > 2 .or. shape%team < 1 .or. shape%sym < 1 ) return
        if( shape%crop < 2 .or. shape%crop > 1024 .or. mod(shape%crop,2) /= 0 ) return
        if( shape%box < shape%crop .or. shape%box > 65535 ) return
        if( min(shape%held,shape%carry,shape%plane,shape%cache,shape%idle,shape%entry,shape%delivery,shape%device_held) < 0 ) return
        select case(interval)
            case('worker','write')
                if( .not. worker ) return
            case('setup','barrier','fold','solve','merge','embedding','states','publication')
                if( worker ) return
            case('cleanup')
            case default
                return
        end select
        post = interval == 'embedding' .or. interval == 'states' .or. interval == 'publication'
        solve = interval == 'solve' .or. interval == 'merge'
        call d%add_host('project and process',shape%held,DEMAND_FIXED)
        if( .not. post ) call d%add_host('paired retention',shape%carry,DEMAND_FIXED)
        if( shape%device_held > 0 ) call d%add_device('retained device and runtime',shape%device_held,DEMAND_FIXED)
        ! the prepared planes' windows of every particle
        if( interval == 'embedding' ) call d%add_host('held planes', &
            &plane_window_bytes(shape%fit(1)%area,shape%fit(1)%rows),DEMAND_FIXED)
        if( interval == 'publication' ) call d%add_host('state assembly', &
            &byte_product(shape%delivery,int(shape%states,int64)),DEMAND_FIXED)
        call d%add_host('plane cache',shape%cache,DEMAND_PER_PTCL)
        if( worker .or. interval == 'embedding' )then
            box = merge(shape%crop,shape%box,shape%cache > 0)
            call d%add_host('image batch',imgbatch_bytes(box,1),DEMAND_PER_PTCL)
            call d%add_host('prepared planes',shape%plane,DEMAND_PER_PTCL)
            call d%add_host('image FFT scratch',imgbatch_bytes(2*box,1),DEMAND_PER_THREAD)
        endif
        transient = 0
        insertion = 0
        resident = 0
        scratch = 0
        tile = 0
        model_peak = 0
        row_peak = 0
        fetch = 0
        do i = 1, shape%nfits
            write(tag,'(i1,a)') i,' '
            associate( s=>shape%fit(i) )
                ! Bounds before forming any owner products, including rank squared times all rows.
                if( s%rank < 1 .or. s%rank > 1024 .or. s%mixture < 0 .or. s%mixture > 1024 ) return
                if( min(s%slots,s%expanded,s%rows) < 1 .or. min(s%lattice,s%bank,s%bank_thread,s%packed,s%accum) < 0 ) return
                b = flex_fit_bytes(shape%crop,s%rank,s%rows,s%mixture,s%slots,s%expanded)
                if( s%packed > 0 .and. s%packed /= b%packed ) return
                if( s%accum > 0 .and. s%accum /= b%accum ) return
                call d%add_host(tag//'model and history',b%model,DEMAND_FIXED)
                call d%add_host(tag//'selection',b%selection,DEMAND_FIXED)
                if( post )then
                    call d%add_host(tag//'latents',flex_latent_bytes(s%rows,s%rank),DEMAND_FIXED)
                    if( interval == 'embedding' ) call d%add_host(tag//'embedding',flex_embed_bytes(s%rows,s%rank),DEMAND_FIXED)
                    if( interval == 'states' ) call d%add_host(tag//'clustering',flex_deconv_bytes(s%rows,s%rank),DEMAND_FIXED)
                    cycle
                endif
                call d%add_host(tag//'lattice',s%lattice,DEMAND_FIXED)
                call d%add_host(tag//'packed sums',b%packed,DEMAND_FIXED)
                call d%add_host(tag//'warm rows',b%warm,DEMAND_FIXED)
                call d%add_host(tag//'mixture and fit sums',b%statistics,DEMAND_FIXED)
                call d%add_host(tag//'thread moments',b%thread,DEMAND_PER_THREAD)
                call d%add_host(tag//'batch moments',b%batch,DEMAND_PER_PTCL)
                if( worker )then
                    if( min(s%dirs,s%polar,s%band) < 1 .or. s%dirs > 1000000 .or. s%polar > 10000000 .or. &
                        &s%band > shape%crop ) return
                    if( gpu )then
                        call flex_insert_lattice_fit(shape%crop,s%rank,s%slots,-1_int64,-1_int64,fits,need,buffer)
                        if( .not. fits ) return
                        insertion = max(insertion,need)
                        largest = max(largest,buffer)
                        call flex_estep_fit(shape%crop,s%rank+1,s%dirs,s%polar,s%rings,s%area,s%low,MAXIMGBATCHSZ, &
                            &resident,scratch,largest,fits,upload,rows)
                        if( .not. fits ) return
                        model_peak = max(model_peak,upload)
                        row_peak = max(row_peak,rows)
                        fetch = max(fetch,b%packed)
                        tile = max(tile,flex_tile_bytes(s%rank,s%slots,shape%team,MAXIMGBATCHSZ,shape%sym))
                        call d%add_host(tag//'fold slots',b%fold_slots,DEMAND_FIXED)
                    else
                        call d%add_host(tag//'expanded sums',b%accum,DEMAND_FIXED)
                        call flex_bank_bytes(s%rank,s%dirs,s%polar,s%band,bank,bank_thread)
                        if( s%bank > 0 .and. s%bank /= bank ) return
                        if( s%bank_thread > 0 .and. s%bank_thread /= bank_thread ) return
                        call d%add_host(tag//'polar bank',bank,DEMAND_FIXED)
                        call d%add_host(tag//'polar scratch',bank_thread,DEMAND_PER_THREAD)
                    endif
                else
                    if( shape%nfits == 2 .and. (solve .or. shape%iter > 1) ) &
                        &call d%add_host(tag//'merge stash',b%packed,DEMAND_FIXED)
                    if( .not. solve ) cycle
                    if( gpu )then
                        call flex_solve_fit(shape%crop,s%rank,s%slots,shape%solve_room,-1_int64,fits,need,buffer)
                        if( .not. fits ) return
                        largest = max(largest,buffer)
                        scratch = max(scratch,need)
                    endif
                    call flex_solve_host_bytes(shape%crop,s%rank,s%slots,gpu,tables,pool,work)
                    call d%add_host(tag//'solver tables',tables,DEMAND_FIXED)
                    if( pool > 0 ) call d%add_host(tag//'FFT pool',pool,DEMAND_PER_THREAD)
                    transient = max(transient,work,b%cluster)
                    if( interval == 'merge' ) transient = max(transient,b%packed)
                endif
            end associate
        end do
        if( interval == 'setup' ) transient = flex_prepare_bytes(shape%crop)
        ! the slot of a part's fits: a worker's while it publishes, one part's at a time while the master folds (a private
        ! copy on files)
        if( interval == 'write' ) call d%add_host('part slot',part_slot_bytes(shape),DEMAND_FIXED)
        if( interval == 'fold' ) transient = max(transient,part_slot_bytes(shape))
        if( gpu .and. worker )then
            call d%add_host('lists and transfer workspace',max(model_peak,byte_sum(row_peak,max(tile,fetch))),DEMAND_FIXED)
            call d%add_device('two insertion slots',insertion,DEMAND_FIXED)
            call d%add_device('banks and held residuals',resident,DEMAND_FIXED)
        endif
        if( scratch > 0 ) call d%add_device('serial device workspace',scratch,DEMAND_FIXED)
        ! A later phase can inherit more than its own arrays, e.g. at the first
        ! setup after PCG. Charge only the excess over arrays already counted.
        retained = max(0_int64,shape%entry-d%host_bytes(MAXIMGBATCHSZ,shape%team))
        if( retained > 0 ) call d%add_host('retained at entry',retained,DEMAND_FIXED)
        if( transient > 0 ) call d%add_host('serial workspace',transient,DEMAND_FIXED)
        if( shape%idle > 0 ) call d%add_host('idle pool',shape%idle,DEMAND_FIXED)
        ok = max(d%host_bytes(MAXIMGBATCHSZ,shape%team),d%device_bytes(MAXIMGBATCHSZ)) < huge(0_int64)
    end subroutine build_flex_demand

    ! the bytes of a slot of a part of shape's fits, at their rows, with the warm-up latents where a fit has a mixture
    integer(int64) function part_slot_bytes( shape )
        use simple_part_layout,        only: part_layout
        use simple_flex_pca_fit_types, only: add_probe_fit_fields, PROBE_PART_FAMILY
        type(flex_round_shape), intent(in) :: shape
        type(part_layout) :: layout
        integer           :: i, npairs
        call layout%new(PROBE_PART_FAMILY)
        do i = 1, shape%nfits
            associate( s=>shape%fit(i) )
                npairs = s%rank * (s%rank + 1) / 2
                call add_probe_fit_fields(layout, i, s%rank, s%rows, s%mixture, s%mixture > 0, [npairs,s%slots], &
                    &[s%rank,s%slots])
            end associate
        end do
        part_slot_bytes = max(0_int64, layout%slot_bytes())
        call layout%kill
    end function part_slot_bytes

    integer(int64) function flex_current_bytes()
        flex_current_bytes = get_current_footprint_bytes()
        if( flex_current_bytes < 0 ) flex_current_bytes = max(0_int64,get_current_rss_bytes())
    end function flex_current_bytes

    subroutine start_flex_records( rounds, params )
        class(flex_pca_rounds), intent(inout) :: rounds
        class(parameters),      intent(in)    :: params
        type(memory_sample) :: initial
        integer             :: box
        rounds%sizes = flex_round_shape(box=params%box,crop=params%box_crop,team=params%nthr, &
            &part=merge(params%part,0,rounds%is_worker()),numlen=params%numlen,held=flex_current_bytes())
        rounds%sizes%entry = rounds%sizes%held
        if( .not. rounds%is_worker() )then
            ! The CPU assembly estimator scales linearly with the number of delivered states.
            box = params%box
            if( params%rec_states_box > 0 ) box = params%rec_states_box
            rounds%sizes%delivery = assembly_bytes(params,box)
        endif
        rounds%report => report_interval
        call mem_report('flex.start',boundary=.true.,sample=initial)
        ! On a reused Mac lane the process high-water mark cannot fall on the shorter joint pass.
        if( rounds%is_worker() .and. initial%kind == 1 ) rounds%sizes%entry = max(rounds%sizes%entry,initial%lifetime)
        call mem_span_begin
        rounds%sizes%last = clock_count()
    end subroutine start_flex_records

    subroutine finish_flex_records( rounds )
        class(flex_pca_rounds), intent(inout) :: rounds
        if( .not. associated(rounds%report) ) return
        call rounds%report(rounds%sizes,'cleanup')
        nullify(rounds%report)
    end subroutine finish_flex_records

    subroutine report_interval( shape, interval )
        type(flex_round_shape), intent(inout) :: shape
        character(len=*),       intent(in)    :: interval
        type(memory_sample) :: sample, reading
        type(demand)        :: d
        integer(int64)      :: largest, measured, peak, active, cache
        real(real64)        :: elapsed
        logical             :: ok
        character(len=:), allocatable :: kind
        elapsed = tdiff(clock_count(),shape%last)
        sample = mem_span_end()
        call mem_report('flex.'//interval,boundary=.true.,sample=reading)
        measured = sample%interval
        kind = measured_kind(sample,.false.)
        if( measured < 0 )then
            measured = merge(reading%lifetime,reading%interval,shape%part > 0)
            kind = measured_kind(reading,shape%part > 0)
        endif
        peak = -1
        cache = -1
        if( shape%gpu_worker .or. shape%gpu_master ) call gpu_memory_now(peak,active,cache)
        if( shape%gpu_master .and. interval /= 'merge' .and. interval /= 'solve' )then
            ! Only a point sample is available outside the solve. Do not report it as a peak.
            peak = -1
            shape%device_held = max(0_int64,active)
        else
            shape%device_held = 0
        endif
        call build_flex_demand(shape,interval,shape%gpu_worker .or. shape%gpu_master,d,largest,ok)
        if( ok )then
            if( shape%part > 0 )then
                call add_held_planes(shape,d)
                call write_resources_record(d,shape%iter,MAXIMGBATCHSZ,shape%team,trim(shape%stage),measured,kind, &
                    &RES_SAFETY_FLEX_PART,peak,cache,part=shape%part,numlen=shape%numlen, &
                    &allocation=resident_job_allocation(),interval=interval,seconds=elapsed)
            else
                call write_resources_record(d,shape%iter,MAXIMGBATCHSZ,shape%team,trim(shape%stage),measured,kind, &
                    &RES_SAFETY_FLEX_MASTER,peak,cache,interval=interval,seconds=elapsed,idle=process_pool_footprint())
            endif
        else
            write(logfhandle,'(a,a)') '>>> FLEX_PCA resource estimate unavailable for ',interval
        endif
        call d%kill
        if( shape%part == 0 ) shape%entry = flex_current_bytes()
        if( interval == 'merge' ) shape%carry = max(0_int64,shape%entry-shape%held-shape%cache*MAXIMGBATCHSZ)
        if( interval == 'solve' .and. shape%nfits == 1 ) shape%carry = 0
        if( interval /= 'cleanup' )then
            call mem_span_begin
            shape%last = clock_count()
        endif
    end subroutine report_interval

end module simple_flex_demand
