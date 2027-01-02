!@descr: tests of the survey, the demands, the resource plan on synthetic nodes, the lane table and the allocation records
submodule (simple_resource_plan) simple_resource_plan_tester
use simple_core_module_api
use simple_test_utils
use simple_node,            only: node
use simple_master_layout,   only: run_master_threads => master_threads, ptcl_buffer_share, ptcl_store_budget
use simple_syslib,          only: get_node_mem_total_bytes
use simple_resource_demand, only: lane_held_bytes, DEMAND_FIXED, DEMAND_PER_PTCL, DEMAND_PER_THREAD, DEMAND_SPARE
implicit none

integer(int64), parameter :: GB = 1000000000_int64

contains

    subroutine test_flex_cpu_plan
        use simple_flex_demand,         only: flex_partition_valid, plan_flex, admit_flex
        use simple_defs_resources,      only: RES_SAFETY_FLEX_MASTER, RES_SAFETY_FLEX_PART
        use simple_flex_pca_coupled_op, only: flex_lattice_shape
        use simple_flex_gpu_pass,       only: flex_solve_room
        use simple_flex_solve_device,   only: flex_solve_fit
        use simple_gpu_budget,          only: gpu_runtime_reserve, gpu_cache_cap, gpu_share_bytes
        use simple_parameters,          only: parameters
        class(parameters), allocatable :: params
        type(allowance)         :: allowed
        type(resource_plan)     :: plan
        type(demand)            :: worker, master
        type(allocation_record) :: rec
        type(node)              :: described
        integer                 :: i, rows(2), pinds(400), eo(400), slots, expanded
        integer(int64)          :: room, need, buffer
        character(len=:), allocatable :: why
        logical :: valid
        allocate(params)
        params%box = 180
        params%box_crop = 64
        params%smpd = 2.055
        params%smpd_crop = 5.78
        params%lp = 16.
        params%mlx = 'auto'
        params%nthr = 24
        params%rec_states = 'no'
        params%pgrp = 'c1'
        pinds = [(i,i=1,400)]
        eo = mod(pinds,2)
        valid = flex_partition_valid(pinds(1:199),eo(1:199),1,rows,why)
        call assert_true(.not. valid,'global half below 100')
        valid = flex_partition_valid(pinds,eo,100,rows,why)
        call assert_true(valid .and. all(rows==2),'two rows per half on a short shard')
        valid = flex_partition_valid(pinds,eo,101,rows,why)
        call assert_true(.not. valid,'near-empty mod-4 shard')
        call make_case(24,192*GB,0_int64,0,0_int64,.false.,0,0,allowed,worker,master)
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_true(plan%fits() .and. plan%lanes()==4 .and. plan%lane_threads()==6,'even FLEX team')
        ! the held planes: 5 values of 4 bytes at 47 x 24 samples of a part's 100 particles, in the room the lanes leave
        call assert_true(worker%spare_host_bytes() == 20_int64*1128*100,'a part''s held planes are its spare term')
        call assert_true(plan%store_whole(),'and the plan grants them whole')
        call plan%allocation(rec)
        call assert_true(rec%store_bytes() >= plan%store .and. rec%store_bytes() <= rec%host_bytes()- &
            &byte_charge(RES_SAFETY_FLEX_PART,worker%host_bytes(500,6)-worker%spare_host_bytes()), &
            &'the JOB grants the planes what the lane''s share has beyond its demand')
        room = plan%charged_master + 2*(plan%charged-plan%store)
        call assert_int(2,admit_flex(plan,room,worker,master,0_int64,0_int64),'four fixed lists on two lanes')
        call assert_true(plan%store == 0_int64,'the held planes give way before a lane does')
        call assert_int(1,admit_flex(plan,room,worker,master,0_int64,1_int64),'waiting pool is not all reusable')
        call assert_int(0,admit_flex(plan,room,worker,master,room,0_int64),'retained master exceeds its budget')
        call assert_int(4,plan%parts(),'readmission keeps all lists')
        call plan%allocation(rec)
        call assert_true(rec%host_bytes()==plan%lane_host_bytes() .and. rec%batch_size()==500,'planned FLEX JOB')
        call assert_int(0,admit_flex(plan,plan%charged_master,worker,master,0_int64,0_int64),'no room beside master')
        call assert_int(4,admit_flex(plan,192*GB,worker,master,0_int64,0_int64),'never grow past initial lanes')
        call described%new_described(24,192*GB,0_int64,1,128*GB,.true.,buffer=16*GB)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_true(plan%on_gpu() .and. plan%lanes()==4,'prefer GPU for four FLEX lanes')
        call assert_true(master%device_bytes(500)>0 .and. worker%device_bytes(500)>0,'FLEX solves and workers use GPU')
        ! The master's excess grows when fewer workers share its successive GPU peak.
        room = byte_charge(RES_SAFETY_FLEX_MASTER,master%host_bytes(500,24)) + &
            &2*byte_charge(RES_SAFETY_FLEX_PART,worker%host_bytes(500,6)-worker%spare_host_bytes()) + &
            &max(2*plan%charged_device,byte_charge(RES_SAFETY_FLEX_MASTER,master%device_bytes(500)))
        call assert_int(1,admit_flex(plan,room-1,worker,master,0_int64,0_int64),'one byte short for two lanes and master')
        call assert_int(2,admit_flex(plan,room,worker,master,0_int64,0_int64),'unified worker readmission')
        call assert_true(plan%charged_master+2*plan%charged == room,'report the readmitted host charge')
        call assert_true(plan%serial_peak == byte_charge(RES_SAFETY_FLEX_MASTER,master%device_bytes(500)) .and. &
            &plan%serial_peak > 2*plan%charged_device,'report the larger serial device peak')
        call plan%allocation(rec)
        call assert_true(rec%gpu_lanes()==2 .and. rec%cache_bytes()>0 .and. rec%device_bytes()==plan%lane_device_bytes(), &
            &'JOB preserves original device share on two lanes')
        ! A buffer that holds the worker's largest (176,592,000 bytes) and not the Gram bank (55 x 65 x 128 x 128 reals)
        room = gpu_runtime_reserve(.true.)+plan%charged_device
        call described%new_described(24,192*GB,0_int64,1,room,.true.,buffer=200000000_int64)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_true(plan%on_gpu() .and. plan%lanes()==1,'one GPU lane before CPU layout')
        call assert_true(master%device_bytes(500)==0,'auto keeps a GPU worker when the solve does not fit')
        params%mlx = 'yes'
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_false(plan%fits(),'strict FLEX refuses the same master limit')
        why = plan%why_not()
        call assert_true(index(why,'master solve exceeds the buffer limit')>0,'the refusal names the buffer limit')
        call described%new_described(24,192*GB,0_int64,1,128*GB,.false.,buffer=16*GB)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_true(plan%on_gpu() .and. master%device_bytes(500)>0,'strict FLEX master on discrete device')
        call described%new_described(24,192*GB,0_int64,1,24*GB,.false.,buffer=16*GB)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,20,4,0,plan,worker,master)
        call assert_true(plan%fits() .and. plan%on_gpu() .and. master%device_bytes(500)>0, &
            &'rank twenty FLEX workers and master fit a discrete 24 GB card')
        ! CUDA reports no buffer limit: the card's memory alone decides, as for a limit of the whole card
        call described%new_described(24,192*GB,0_int64,1,24*GB,.false.,buffer=24*GB)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        i = plan%lanes()
        call described%new_described(24,192*GB,0_int64,1,24*GB,.false.)
        call allowed%new(described,0,-1)
        call assert_true(allowed%largest_buffer_bytes()<0,'described card without a buffer limit')
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_true(plan%fits() .and. plan%on_gpu() .and. master%device_bytes(500)>0, &
            &'strict FLEX plans a card without a buffer limit')
        call assert_int(i,plan%lanes(),'an unknown buffer limit adds no lanes')
        call allowed%new(described,0,0)
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_false(plan%fits(),'strict FLEX refuses when ngpus is zero')
        ! Rank twenty at box 128 on a 141 GB card: the solve under its safety factor, its cache in what is left. A card
        ! one GB short of the solve and the least cache splits the transform batch, one short of the split solve is refused
        params%box       = 192
        params%box_crop  = 128
        params%smpd      = 1.41
        params%smpd_crop = 2.115
        params%lp        = 5.
        call described%new_described(24,900*GB,0_int64,1,141*GB,.false.)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,20,4,0,plan,worker,master)
        call assert_true(plan%fits() .and. plan%on_gpu() .and. master%device_bytes(500)>0,'rank twenty at box 128 on 141 GB')
        call flex_lattice_shape(128,2.115,53,20,slots,expanded,room)
        call flex_solve_fit(128,20,slots,-1_int64,-1_int64,valid,need,buffer)
        call assert_true(valid,'solve size at box 128')
        call assert_true(byte_charge(RES_SAFETY_FLEX_MASTER,master%device_bytes(500)) <= &
            &gpu_share_bytes(141*GB,1,.false.),'the charged solve and cache stay in the share')
        room = gpu_runtime_reserve(.false.)+byte_charge(RES_SAFETY_FLEX_MASTER,need)+gpu_cache_cap(0_int64)
        call described%new_described(24,900*GB,0_int64,1,room-GB,.false.)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,20,4,0,plan,worker,master)
        call assert_true(plan%fits() .and. master%device_bytes(500) > 0,'a card one GB short of the whole batch splits it')
        call flex_solve_fit(128,20,slots,need-1,-1_int64,valid,buffer,group=i)
        call assert_true(valid .and. i == 10 .and. buffer < need,'into two batches')
        call flex_solve_fit(128,20,slots,0_int64,-1_int64,valid,need,group=i)
        call assert_int(1,i,'the smallest solve transforms one component at a time')
        room = gpu_runtime_reserve(.false.)+byte_charge(RES_SAFETY_FLEX_MASTER,need)+gpu_cache_cap(0_int64)
        call described%new_described(24,900*GB,0_int64,1,room-1,.false.)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,20,4,0,plan,worker,master)
        call assert_false(plan%fits(),'a card that does not hold the smallest solve is refused')
        why = plan%why_not()
        call assert_true(index(why,'GB of the device')>0,'the refusal names the memory')
        ! refine3D_states of the ribosome (box 336, 1.464 A, ten components at the 150 box of lp 10) on a card with
        ! 47,627 MiB free: all ten components in one batch need more than it has
        params%box       = 336
        params%box_crop  = 150
        params%smpd      = 1.464
        params%smpd_crop = 3.27936
        params%lp        = 10.03886
        call described%new_described(112,234*GB,0_int64,1,47627_int64*1024_int64**2,.false.)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,10,3,0,plan,worker,master)
        call assert_true(plan%fits() .and. plan%on_gpu() .and. master%device_bytes(500)>0,'the ribosome''s fit on a 48 GB card')
        call flex_lattice_shape(150,3.27936,49,10,slots,expanded,room)
        call flex_solve_fit(150,10,slots,-1_int64,-1_int64,valid,need)
        room = gpu_share_bytes(47627_int64*1024_int64**2,1,.false.)
        call assert_true(byte_charge(RES_SAFETY_FLEX_MASTER,need) > room,'which does not hold its whole transform batch')
        call flex_solve_fit(150,10,slots,flex_solve_room(room-gpu_cache_cap(0_int64)),-1_int64,valid,buffer,group=i)
        write(*,'(a,3(a,f0.1),a,i0)') 'FLEX ribosome solve (GB)',': whole batch ',real(need)/1.e9,', split ',real(buffer)/1.e9, &
            &', room ',real(room)/1.e9,', components per batch ',i
        params%box       = 180
        params%box_crop  = 64
        params%smpd      = 2.055
        params%smpd_crop = 5.78
        params%lp        = 16.
        ! The state maps are reconstructed at the native box on lanes of their own, last: a card that holds the
        ! fit and none of their insertions stops a strict run before the fit, and nothing else
        params%box = 1024
        params%smpd = 0.36
        params%nptcls = 400
        call described%new_described(24,900*GB,0_int64,1,10*GB,.false.,buffer=10*GB)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,10,1,2,plan,worker,master)
        call assert_true(plan%fits() .and. plan%on_gpu(),'strict FLEX without state maps fits the small card')
        params%rec_states = 'yes'
        call plan_flex(params,allowed,pinds,eo,10,1,2,plan,worker,master)
        call assert_false(plan%fits(),'strict FLEX refuses state maps the card cannot insert')
        why = plan%why_not()
        call assert_int(1,index(why,'state maps: mlx=yes'),'the refusal names the state maps')
        params%mlx = 'auto'
        call plan_flex(params,allowed,pinds,eo,10,1,2,plan,worker,master)
        call assert_true(plan%fits() .and. plan%on_gpu(),'auto keeps the GPU fit and leaves the state maps to their own plan')
        call assert_true(worker%spare_host_bytes() > 0_int64,'a lane charged its delivery keeps the fit''s held planes')
        params%rec_states = 'no'
        params%box = 180
        params%smpd = 2.055
        call described%new_described(24,192*GB,0_int64,1,128*GB,.false.,buffer=1_int64)
        call allowed%new(described,0,-1)
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_true(.not.plan%on_gpu() .and. plan%lanes()==4,'single buffer refusal restores full CPU search')
        call described%kill
        eo(1:100) = 0
        valid = flex_partition_valid(pinds,eo,4,rows,why)
        call assert_true(.not. valid,'explicit degenerate eo shard')
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_true(plan%fits() .and. plan%lanes()==3 .and. plan%lane_threads()==8,'retry with fewer lanes')
        eo = mod(pinds,2)
        pinds(1:100) = [(4*i,i=1,100)]
        pinds(101:400) = [(400+i,i=1,300)]
        valid = flex_partition_valid(pinds,eo,4,rows,why)
        call assert_true(.not. valid,'skewed original indices even with balanced eo')
        call plan_flex(params,allowed,pinds,eo,10,4,6,plan,worker,master)
        call assert_true(plan%fits() .and. plan%lanes()==3 .and. plan%lane_threads()==6,'retry keeps explicit team')
        call make_case(24,192*GB,0_int64,0,0_int64,.false.,4,0,allowed,worker,master)
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_true(plan%fits() .and. plan%parts()==1 .and. plan%lane_threads()==4,'capped CPU lane')
        call make_case(24,GB,GB,0,0_int64,.false.,0,0,allowed,worker,master)
        call plan_flex(params,allowed,pinds,eo,10,4,0,plan,worker,master)
        call assert_true(.not. plan%fits(),'no host memory refuses FLEX')
        call plan%kill
        call worker%kill
        call master%kill
        call rec%kill
        call allowed%kill
    end subroutine test_flex_cpu_plan

    subroutine test_flex_rounds
        use simple_flex_pca_coupled_op, only: flex_lattice_shape
        use simple_flex_demand,         only: build_flex_demand, flex_device_fits
        use simple_flex_pca_rounds,     only: flex_round_shape, flex_fit_shape
        use simple_flex_pca_fit_types,  only: flex_host_storage, flex_fit_bytes
        use simple_flex_estep_device,   only: flex_estep_fit
        use simple_flex_insert_device,  only: flex_insert_lattice_fit
        use simple_flex_solve_device,   only: flex_solve_fit
        use simple_gpu_budget,          only: gpu_runtime_reserve, gpu_cache_cap
        type(flex_round_shape)  :: s
        type(flex_host_storage) :: b
        type(resource_plan)     :: plan
        type(allowance)         :: allowed
        type(demand)            :: cpu, gpu, master
        type(allocation_record) :: rec
        integer(int64)          :: card, dev, biggest, resident, scratch, insert, need, buffer, host, exact, bound
        integer                 :: i, j, slots, expanded
        logical                 :: unified, ok
        write(*,'(A)') 'test_flex_rounds'
        ! Shapes observed with the same 10k selection and two working boxes. Rows on
        ! a worker are local, the direction counts remain those of the full selections.
        do i = 1, 2
            s = flex_round_shape(nfits=2,part=1,team=12,box=180,crop=merge(64,96,i==1),plane=329420)
            if( i == 1 )then
                s%fit = flex_fit_shape(rank=10,rows=2500,slots=294320,expanded=580235,mixture=16,dirs=1000, &
                    &polar=368,rings=23,low=431,area=1128,band=6,lattice=28709332,packed=176592000, &
                    &accum=348141000,bank=37712000,bank_thread=35928)
            else
                s%fit = flex_fit_shape(rank=10,rows=2500,slots=1240596,expanded=2459167,mixture=16,dirs=1000, &
                    &polar=1140,rings=39,low=1189,area=3160,band=11,lattice=107701396,packed=744357600, &
                    &accum=1475500200,bank=110088000,bank_thread=110100)
            endif
            associate( a=>s%fit(1) )
                call flex_lattice_shape(s%crop,5.78,merge(22,38,i==1),10,slots,expanded,host)
                call assert_true(slots == a%slots .and. expanded == a%expanded .and. host == a%lattice, &
                    &'preflight agrees with recorded FLEX lattice')
                b = flex_fit_bytes(s%crop,a%rank,a%rows,a%mixture,a%slots,a%expanded)
                call assert_true(b%packed == a%packed .and. b%accum == a%accum,'both halves match allocated packed and expanded sums')
                call assert_true(b%warm == 200000 .and. b%thread == 20268 .and. b%batch == 892,'latent rows and moments')
                call build_flex_demand(s,'worker',.false.,cpu,biggest,ok)
                call assert_true(ok .and. cpu%device_bytes(500) == 0,'CPU FLEX has no device charge')
                host = cpu%host_bytes(500,12)
                call assert_true(host-cpu%host_bytes(499,12) == 131040+329420+2*892,'worker batch uses allocated images and planes')
                s%fit(2)%bank = 0
                call build_flex_demand(s,'worker',.false.,cpu,biggest,ok)
                call assert_true(ok .and. host == cpu%host_bytes(500,12),'polar size predicted before allocation')
                ! publishing, a worker holds its part's slot of both fits at its own rows beside the pass's arrays
                call build_flex_demand(s,'write',.false.,cpu,biggest,ok)
                exact = 896_int64+2_int64*(up64(40_int64)+up64(4_int64*2500)+up64(80_int64)+up64(8_int64)+ &
                    &up64(8_int64*16)+up64(8_int64*160)+up64(8_int64*1600)+up64(8_int64*100)+up64(8_int64*2500*10)+ &
                    &2_int64*up64(4_int64*55*a%slots)+2_int64*up64(8_int64*10*a%slots))
                call assert_true(ok .and. cpu%host_bytes(500,12)-host == exact,'a worker publishes from its part''s slot')
                s%fit(2)%bank = a%bank-1
                call build_flex_demand(s,'worker',.false.,cpu,biggest,ok)
                call assert_true(.not. ok,'wrong second polar bank size detected')
                s%fit(2)%bank = a%bank
                call build_flex_demand(s,'worker',.false.,cpu,biggest,ok)
                call build_flex_demand(s,'worker',.true.,gpu,biggest,ok)
                call assert_true(ok,'GPU worker shape')
                dev = gpu%device_bytes(500)
                call flex_insert_lattice_fit(s%crop,10,a%slots,-1_int64,-1_int64,ok,insert,buffer)
                resident = 0
                scratch = 0
                call flex_estep_fit(s%crop,11,1000,a%polar,a%rings,a%area,a%low,500,resident,scratch,buffer,ok)
                call assert_true(ok .and. dev == insert+2*resident+scratch .and. biggest == buffer, &
                    &'two insertion slots and two banks share one workspace')
                call flex_insert_lattice_fit(s%crop,10,a%slots,insert-1,buffer,ok,need,bound)
                call assert_true(.not. ok,'insertion one byte short at dispatch')
                s%nfits = 1
                call build_flex_demand(s,'worker',.true.,master,bound,ok)
                call assert_true(ok .and. master%device_bytes(500) == dev-resident,'joint releases exactly one model bank')
                s%nfits = 2
                s%part = 0
                s%team = 24
                s%fit%rows = 5000
                call build_flex_demand(s,'solve',.true.,master,bound,ok)
                call assert_true(ok,'master solver shape')
                call flex_solve_fit(s%crop,10,a%slots,-1_int64,-1_int64,ok,need,buffer)
                call assert_true(ok .and. bound == buffer .and. master%device_bytes(500) == need,'solves are serial')
                write(*,'(a,i0,3(a,i0))') 'FLEX crop ',s%crop,', paired worker device ',dev,', largest ',biggest,', solve ',need
                call build_flex_demand(s,'barrier',.false.,master,bound,ok)
                host = master%host_bytes(500,24)
                call build_flex_demand(s,'fold',.false.,master,bound,ok)
                ! one part's slot of both fits at the global rows: the header and table of 26 fields, then each field
                ! rounded up to 64 bytes (identity, rows, Gamma, likelihood, the mixture's four blocks, warm-up rows,
                ! the even and odd kernels of 55 pairs and right-hand sides of 10 components at every slot)
                exact = 896_int64+2_int64*(up64(40_int64)+up64(4_int64*5000)+up64(80_int64)+up64(8_int64)+ &
                    &up64(8_int64*16)+up64(8_int64*160)+up64(8_int64*1600)+up64(8_int64*100)+up64(8_int64*5000*10)+ &
                    &2_int64*up64(4_int64*55*a%slots)+2_int64*up64(8_int64*10*a%slots))
                call assert_true(master%host_bytes(500,24)-host == exact,'one part''s slot at a time, at the global rows')
                s%device_held = GB
                call build_flex_demand(s,'barrier',.false.,master,bound,ok)
                call assert_true(master%device_bytes(500)==GB,'master device retention is separate from its later solve')
                s%device_held = 0
                s%entry = 6*GB
                s%idle = GB
                call build_flex_demand(s,'barrier',.false.,master,bound,ok)
                call assert_true(master%host_bytes(500,24)==7*GB,'master retention and idle pool charged once')
            end associate
            do j = 1, 2
                unified = j == 1
                card = 2*(gpu_runtime_reserve(unified)+dev+gpu_cache_cap(dev))
                call assert_true(flex_device_fits(gpu,biggest,card,biggest,2,unified),'exact device and single buffer')
                call assert_true(.not. flex_device_fits(gpu,biggest,card-1,biggest,2,unified),'device one byte short')
                call assert_true(.not. flex_device_fits(gpu,biggest,card,biggest-1,2,unified),'buffer one byte short')
                call assert_true(.not. flex_device_fits(gpu,biggest,-1_int64,biggest,2,unified),'unknown device')
                call assert_true(flex_device_fits(gpu,biggest,card,-1_int64,2,unified),'no separate buffer limit')
                call assert_true(.not. flex_device_fits(gpu,biggest,card-1,-1_int64,2,unified),'device one byte short, no buffer limit')
                call make_case(24,192*GB,0_int64,1,card,unified,0,-1,allowed,cpu,master)
                call plan%new(allowed,2,cpu,gpu,master,1.,1.,7,.true.,team=12,batch_capacity=MAXIMGBATCHSZ)
                call assert_true(plan%fits(),'two FLEX lanes fit exactly')
                call plan%allocation(rec)
                call assert_int(500,rec%batch_size(),'short FLEX shard keeps full allocation in JOB')
                call assert_true(rec%cache_bytes()==gpu_cache_cap(dev),'cache charged once')
                host = gpu%host_bytes(500,12)+merge(dev+gpu_cache_cap(dev),0_int64,unified)
                call assert_true(plan%charged == host,'shared device charged to host only on unified nodes')
                exact = plan%charged_master+2*host
                call assert_int(2,plan%admit(exact,cpu,gpu,master,1.,1.),'exact host headroom')
                call assert_int(1,plan%admit(exact-1,cpu,gpu,master,1.,1.),'one byte short admits one lane')
                call make_case(24,192*GB,0_int64,1,card-1,unified,0,-1,allowed,cpu,master)
                call plan%new(allowed,2,cpu,gpu,master,1.,1.,7,.true.,team=12,batch_capacity=MAXIMGBATCHSZ)
                call assert_true(.not. plan%fits(),'plan rejects short device')
                call plan%new(allowed,2,cpu,gpu,master,1.,1.,7,.false.,team=12)
                call plan%allocation(rec)
                call assert_int(7,rec%batch_size(),'existing batch default')
                call plan%new(allowed,2,cpu,gpu,master,1.,1.,7,.false.,batch_capacity=0)
                call assert_true(.not. plan%fits(),'invalid capacity refused')
            end do
            s%part = 1
            s%held = huge(s%held)
            call build_flex_demand(s,'worker',.false.,cpu,biggest,ok)
            call assert_true(.not. ok,'overflowing worker total refused')
            s%held = 0
            s%fit(2)%packed = 0
            s%fit(2)%slots = huge(1)
            call build_flex_demand(s,'worker',.true.,gpu,biggest,ok)
            call assert_true(.not. ok,'bad second slot refuses whole worker')
            call flex_insert_lattice_fit(huge(1),huge(1),huge(1),GB,GB,ok,need,buffer)
            call assert_true(.not. ok,'overflow in tile dimensions refused')
            resident = huge(resident)
            call flex_estep_fit(64,11,1000,368,23,1128,431,500,resident,scratch,buffer,ok)
            call assert_true(.not. ok,'bank sum cannot wrap')
        end do
        call cpu%kill
        call gpu%kill
        call master%kill
        call plan%kill
        call allowed%kill

    contains

        ! n bytes rounded up to a multiple of 64
        pure integer(int64) function up64( n )
            integer(int64), intent(in) :: n
            up64 = ((n + 63_int64) / 64_int64) * 64_int64
        end function up64

    end subroutine test_flex_rounds

    subroutine test_capacity_overflow()
        type(demand) :: d
        call d%new('overflow')
        call d%add_host('large', 2_int64**62, DEMAND_PER_PTCL)
        call assert_true(d%host_bytes(2,1) == huge(0_int64), 'batch product overflow cannot make room')
        call d%add_host('more', huge(0_int64), DEMAND_FIXED)
        call assert_true(d%host_bytes(1,1) == huge(0_int64), 'demand sum saturates')
        call d%kill
    end subroutine test_capacity_overflow

    module subroutine run_all_resource_plan_tests()
        write(*,'(A)') '**** running all resource plan tests ****'
        call test_survey
        call test_demand
        call test_capacity_overflow
        call test_flex_cpu_plan
        call test_flex_rounds
        call test_sizes
        call test_plan_table
        call test_given_team
        call test_planned_iteration
        call test_planned_starts
        call test_planned_children
        call test_children_layout
        call test_admission
        call test_particle_store
        call test_store_budget
        call test_planned_particle_counts
        call test_exchange_room
        call test_pcg_fit_limits
        call test_model_cube_fit
        call test_nu_bank_fit
        call test_children_pcg_card
        call test_children_insert_band
        call test_admission_master_device
        call test_admission_released
        call test_pcg_fit_agreement
        call test_pcg_measured_peaks
        call test_sharers
        call test_state_demand
        call test_lane_assembly_charge
        call test_planned_states
        call test_match_work_cap
        call test_match_held_in_cap
        call test_admission_sequence
        call test_allocation_records
        call test_master_layout
        call test_refine2D_sizes
        call test_refine2D_terms
        call test_planned_refine2D
        call test_planned_cavgs
        call test_planned_large_refine2D
        call test_chunks_side_by_side
        call test_chunk_layout
    end subroutine run_all_resource_plan_tests

    ! the parameters of a 2D pass of 35,504 particles in 300 classes, cropped from 256 to 120 pixels, a dense table
    subroutine refine2D_case( params )
        use simple_parameters, only: parameters
        class(parameters), intent(inout) :: params
        params%nptcls      = 35504
        params%ncls        = 300
        params%box         = 256
        params%smpd        = 1.2156
        params%box_crop    = 120
        params%box_croppd  = 240
        params%smpd_crop   = 2.59328
        params%pftsz       = 100
        params%kfromto     = [2,40]
        params%msk_crop    = 33.7
        params%trs         = 5.
        params%shift_sigma = 10.
        params%fromp       = 1
        params%top         = params%nptcls
        params%oritype     = 'ptcl2D'
        params%stream2d    = 'no'
        params%refine      = 'prob'
        params%l_prob_align_mode = .true.
        params%l_centring  = .true.
        params%l_nthr_absent = .true.
    end subroutine refine2D_case

    ! the sizes the 2D demand adds on the device, each at two sizes against its arrays' counts
    subroutine test_refine2D_sizes()
        use simple_cavg_sum_device, only: cavg_sum_grid_bytes, cavg_sum_plane_bytes, cavg_sum_resident_bytes, cavg_sum_batch_bytes,&
            &cavg_sum_batch_room
        use simple_pftc_device,     only: pftc_inpl_rows_bytes
        write(*,'(A)') 'test_refine2D_sizes'
        ! three real32 a point of (box/2+1, box), two halves a class
        call assert_true(cavg_sum_grid_bytes(3, 16) == 12_int64*9*16*2*3, 'the class sums of 3 classes of 16 pixels')
        call assert_true(cavg_sum_grid_bytes(5, 32) == 12_int64*17*32*2*5, 'the class sums of 5 classes of 32 pixels')
        ! a plane's three values a sample of (box+1, box/2+1) and its observation, a complex a point of (box/2+1, box)
        call assert_true(cavg_sum_plane_bytes(16) == 12_int64*17*9 + 8_int64*9*16, 'a plane of 16 pixels and its observation')
        call assert_true(cavg_sum_plane_bytes(32) == 12_int64*33*17 + 8_int64*17*32, 'a plane of 32 pixels and its observation')
        ! the sums and the samples' table of four real32 a sample and half
        call assert_true(cavg_sum_resident_bytes(3, 16) == cavg_sum_grid_bytes(3, 16) + 16_int64*17*9*2, &
            &'the resident sums hold the samples'' table too')
        call assert_true(cavg_sum_batch_bytes(3, 16, 4) == cavg_sum_grid_bytes(3, 16) + 4_int64 * cavg_sum_plane_bytes(16), &
            &'a batch is the sums once more and its planes')
        call assert_true(cavg_sum_batch_bytes(5, 32, 0) == cavg_sum_grid_bytes(5, 32) + cavg_sum_plane_bytes(32), &
            &'a batch counts a plane at least')
        ! the sums of 3 classes of 16 pixels are 10368 bytes, a plane 2988: seven planes take 31284
        call assert_int(7, cavg_sum_batch_room(3, 16, 31284_int64), 'the room of exactly seven planes')
        call assert_int(6, cavg_sum_batch_room(3, 16, 31283_int64), 'one byte less holds six')
        call assert_int(0, cavg_sum_batch_room(3, 16, 10368_int64), 'a share the sums fill holds no plane')
        call assert_int(0, cavg_sum_batch_room(3, 16, 1_int64), 'nor does a share below the sums')
        ! a pair's shifted particle (complex, pftsz by nk), its losses at 2 pftsz rotations and eight numbers
        call assert_true(pftc_inpl_rows_bytes(10, 5, 3) == 3_int64*(8*10*5 + 4*20 + 32), 'the in-plane rows of 3 pairs')
        call assert_true(pftc_inpl_rows_bytes(20, 7, 2) == 2_int64*(8*20*7 + 4*40 + 32), 'the in-plane rows of 2 pairs')
    end subroutine test_refine2D_sizes

    ! A GPU part's 2D terms against numbers worked out by hand for 300 classes of 120 pixels, a particle on a
    ! band of 59 shells and rings of 100: the sums are 3 real32 a point of 61 by 120 in two halves a class
    ! (52,704,000 bytes, what a pass of that size fetches), resident, once more for a batch, and twice on the host
    ! when they come back; the samples' table is 4 real32 a sample of 121 by 61 in two halves; a plane is 3 real32
    ! a sample of 121 by 61 and a complex observation of 61 by 120; a pair's row is a complex particle of 100 by 59,
    ! 200 losses and eight numbers. The device demand at a batch of 500 holds the largest allocator peak measured in
    ! such a pass (920,846,300 bytes). With restoration a part publishes the sums from a slot, the master reads one
    ! at a time; without it neither has one
    subroutine test_refine2D_terms()
        use simple_parameters,      only: parameters
        use simple_refine2D_demand, only: refine2D_part_demand, refine2D_master_demand
        integer(int64),    parameter   :: SUMS = 52704000_int64, TABLE = 236192_int64, PLANE = 147132_int64, ROW = 48032_int64
        integer(int64),    parameter   :: MEASURED_PEAK = 920846300_int64
        class(parameters), allocatable :: params
        type(demand) :: part, master, sampled
        write(*,'(A)') 'test_refine2D_terms'
        allocate(params)
        call refine2D_case(params)
        call refine2D_part_demand(params, 5918, 5, .true., 0_int64, 0_int64, part)
        call assert_true(term_bytes(part, 'GPU class sums') == 2_int64 * SUMS + TABLE, &
            &'the class sums resident and once more for a batch, with the samples'' table')
        call assert_true(term_bytes(part, 'GPU class sums'' batch') == PLANE, 'a particle''s plane and observation')
        call assert_true(term_bytes(part, 'GPU in-plane rows') == ROW, 'a particle''s in-plane row')
        call assert_true(term_bytes(part, 'class sums from the GPU') == 2_int64 * SUMS, 'the fetched sums twice on the host')
        call assert_true(term_bytes(part, 'GPU references') > 0_int64, 'the references are resident on the device')
        ! a crop of 120 pixels is 61 by 120 complex, 58560 bytes: the pass centres and keeps two a particle, with slots
        ! to spare within two hundredths and the slots' and particles' numbers; a raw image goes up beside its two crops
        call assert_true(term_bytes(part, 'particle buffer') >= 2_int64 * 58560_int64 * 5918_int64, &
            &'the spectra kept of both noise regions')
        call assert_true(term_bytes(part, 'particle buffer') <= 2_int64 * 58560_int64 * 6300_int64, 'and little more')
        call assert_true(term_bytes(part, 'batch to the GPU') == 4_int64 * 256_int64**2 + 2_int64 * 58560_int64, &
            &'a particle on its way to the device')
        call assert_true(term_bytes(part, 'GPU work') > 0_int64, 'the match has work in flight')
        call assert_true(term_bytes(part, 'GPU held batch') >= 12_int64 * 100_int64 * 59_int64, &
            &'a held particle is at least its transform and transfer magnitudes')
        call assert_true(part%device_bytes(500) >= MEASURED_PEAK, 'the device demand holds the measured allocator peak')
        call assert_true(part%device_bytes(500) <= 8_int64 * MEASURED_PEAK, 'and is no more than eight times it')
        ! the slot a part publishes its sums from: the same 3 real32 a point (a complex numerator and a CTF^2 sum), a
        ! class's two offsets and two populations, its part, classes, box, mode and sampling, within the slot's
        ! header, field table and alignment of a few kB
        call assert_true(term_bytes(part, 'class-sum contribution slot') >= SUMS + 16_int64 * 300_int64 + 20_int64, &
            &'the contribution slot holds the sums, the offsets and populations and the slot''s identity')
        call assert_true(term_bytes(part, 'class-sum contribution slot') <= SUMS + 16_int64 * 300_int64 + 4116_int64, &
            &'and a few kB more')
        call part%kill
        call refine2D_master_demand(params, 30, 0_int64, master)
        call refine2D_part_demand(params, 5918, 5, .true., 0_int64, 0_int64, part)
        call assert_true(term_bytes(master, 'class-sum contribution slot') == term_bytes(part, 'class-sum contribution slot'), &
            &'the master reads one slot at a time')
        call part%kill
        call master%kill
        params%restore_cavgs = 'no'
        call refine2D_part_demand(params, 5918, 5, .true., 0_int64, 0_int64, part)
        call refine2D_master_demand(params, 30, 0_int64, master)
        call assert_true(term_bytes(part, 'class-sum contribution slot') + term_bytes(master, 'class-sum contribution slot') == &
            &0_int64, 'without restoration no slot')
        call part%kill
        call master%kill
        params%restore_cavgs = 'yes'
        ! a pass on a sample of its part: the store has room for the part's particles, the rest is the pass's
        call refine2D_part_demand(params, 5918, 5, .true., 0_int64, 0_int64, part)
        call refine2D_part_demand(params, 2500, 5, .true., 0_int64, 0_int64, sampled, nstore=5918)
        call assert_true(term_bytes(sampled, 'particle buffer') == term_bytes(part, 'particle buffer'), &
            &'a sample''s store is charged for all it has room for')
        call sampled%kill
        call refine2D_part_demand(params, 5918, 5, .true., 0_int64, 0_int64, sampled, nstore=2500)
        call assert_true(term_bytes(sampled, 'particle buffer') == term_bytes(part, 'particle buffer'), &
            &'and never for less than the pass')
        call sampled%kill
        call part%kill
        ! two batches of fifty particles a thread are read ahead, four bytes a pixel; a part of one batch reads none
        call refine2D_part_demand(params, 5918, 5, .true., 0_int64, 0_int64, part)
        call assert_true(term_bytes(part, 'prefetch window') == 500_int64 * 4_int64 * 256_int64**2, 'the reader''s window')
        call part%kill
        call refine2D_part_demand(params, 250, 5, .true., 0_int64, 0_int64, part)
        call assert_true(term_bytes(part, 'prefetch window') == 0_int64, 'no window beside a pass of one batch')
        call part%kill
        ! a pass that does not centre keeps one region's, an uncropped one or the stream's keeps none
        params%l_centring = .false.
        call refine2D_part_demand(params, 5918, 5, .true., 0_int64, 0_int64, part)
        call assert_true(term_bytes(part, 'particle buffer') <= 58560_int64 * 6300_int64, 'the spectra of one noise region')
        call part%kill
        params%l_centring = .true.
        params%stream2d   = 'yes'
        call refine2D_part_demand(params, 5918, 5, .true., 0_int64, 0_int64, part)
        call assert_true(term_bytes(part, 'particle buffer') == 0_int64, 'a pass on full-size particles keeps no spectra')
        call part%kill
        params%stream2d   = 'no'
        ! what a lane holds: the device's library only on a card with its own memory
        call assert_true(lane_held_bytes(57970, .false., .false.) >= 385000000_int64, &
            &'a process holds what was measured before its first pass')
        call assert_true(lane_held_bytes(57970, .true., .false.) >= 1130000000_int64, &
            &'and with a card''s library what was measured after it')
        call assert_true(lane_held_bytes(57970, .true., .true.) == lane_held_bytes(57970, .false., .true.), &
            &'where the device shares the host''s memory its reserve has the library')
        ! a CPU part has none of them
        call refine2D_part_demand(params, 5918, 5, .false., 0_int64, 0_int64, part)
        call assert_true(term_bytes(part, 'batch to the GPU') == 0_int64, 'a CPU part sends no batch')
        call assert_true(term_bytes(part, 'GPU class sums') == 0_int64, 'a CPU part has no class sums on the device')
        call assert_true(part%device_bytes(250) == 0_int64, 'nor any device demand')
        call part%kill
    end subroutine test_refine2D_terms

    ! The planned layout of a 2D run on described nodes under each value of mlx: as many lanes as the cores give at
    ! five threads where the memory holds them, every lane on the GPU or none; mlx=yes refuses where no card holds a
    ! part, mlx=auto takes the host there; a given nthr is every lane's team; less memory gives fewer lanes; an
    ! admission against less headroom admits fewer
    subroutine test_planned_refine2D()
        use simple_parameters,      only: parameters
        use simple_refine2D_demand, only: plan_refine2D_allowed, refine2D_part_demand, refine2D_master_demand
        use simple_defs_resources,  only: RES_SAFETY_PART, RES_SAFETY_MASTER
        integer(int64),    parameter   :: M5_MEM = 103079215104_int64, M5_GPU = 77800000000_int64, SMALL_CARD = 1200000000_int64
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: plan, half
        type(demand)        :: part_cpu, part_gpu, master
        integer(int64)      :: cards(3), tight
        character(len=4)    :: keys(3)
        logical             :: unified(3)
        integer             :: icard, ikey, nadmitted
        write(*,'(A)') 'test_planned_refine2D'
        allocate(params)
        call refine2D_case(params)
        cards   = [M5_GPU, SMALL_CARD, 0_int64]
        unified = [.true., .false., .false.]
        keys    = [character(len=4) :: 'no', 'auto', 'yes']
        do ikey = 1, 3
            params%mlx = keys(ikey)
            do icard = 1, 3
                call described%new_described(30, M5_MEM, 0_int64, merge(1, 0, cards(icard) > 0_int64), cards(icard), unified(icard))
                call allowed%new(described, 0, -1)
                call plan_refine2D_allowed(params, allowed, 2_int64 * GB, params%nptcls, plan, described%gpu_why_not())
                if( plan%fits() )then
                    write(*,'(A)') 'mlx='//trim(keys(ikey))//' '//plan%describe()
                else
                    write(*,'(A)') 'mlx='//trim(keys(ikey))//' no plan: '//plan%why_not()
                endif
                if( trim(keys(ikey)) == 'no' .or. (trim(keys(ikey)) == 'auto' .and. icard > 1) )then
                    call assert_true(plan%fits(), '2D mlx='//trim(keys(ikey))//': the node holds the pass')
                    call assert_int(0, plan%gpu_lanes(), '2D mlx='//trim(keys(ikey))//': no lane on the GPU')
                    call assert_int(6, plan%lanes(), '2D mlx='//trim(keys(ikey))//': CPU lanes are one per five processors')
                    call assert_int(5, plan%lane_threads(), '2D mlx='//trim(keys(ikey))//': of five threads each')
                    call assert_shares_fit(plan, allowed, '2D mlx='//trim(keys(ikey)))
                else if( icard == 1 )then
                    call assert_true(plan%fits(), '2D mlx='//trim(keys(ikey))//': the GPU holds the pass')
                    call assert_int(6, plan%lanes(), '2D mlx='//trim(keys(ikey))//': six lanes on thirty processors')
                    call assert_int(6, plan%gpu_lanes(), '2D mlx='//trim(keys(ikey))//': every lane is on the GPU')
                    call assert_int(5, plan%lane_threads(), '2D mlx='//trim(keys(ikey))//': of five threads each')
                    call assert_int(30, plan%master_threads(), '2D mlx='//trim(keys(ikey))//': the master has every processor')
                    call assert_int(250, plan%batch_size(), '2D mlx='//trim(keys(ikey))//': a batch of fifty a thread')
                    call assert_shares_fit(plan, allowed, '2D mlx='//trim(keys(ikey)))
                else
                    call assert_false(plan%fits(), '2D mlx=yes without a card that holds a part: no plan')
                    call assert_true(index(plan%why_not(), 'GPU') > 0, 'and the reason names the GPU: '//plan%why_not())
                endif
                call plan%kill
                call allowed%kill
                call described%kill
            end do
        end do
        ! A card of its own memory whose share at six lanes (300 MB beside the reserve of 1 GiB) is below what the class
        ! sums alone charge a lane by hand (1.1 times 154.4 MB and a cache of at least 0.25 GiB): fewer than six lanes
        params%mlx = 'yes'
        call described%new_described(30, M5_MEM, 0_int64, 1, 6_int64 * (1073741824_int64 + 300000000_int64), .false.)
        call allowed%new(described, 0, -1)
        call plan_refine2D_allowed(params, allowed, 2_int64 * GB, params%nptcls, plan)
        write(*,'(A)') 'tight card '//plan%describe()//' '//plan%why_not()
        call assert_true(plan%gpu_lanes() < 6, '2D: a card whose sixth share is below the class sums'' charge has fewer than six lanes')
        call plan%kill
        call allowed%kill
        call described%kill
        ! nthr on the command line is every lane's team: three lanes of ten
        params%mlx           = 'yes'
        params%nthr          = 10
        params%l_nthr_absent = .false.
        call described%new_described(30, M5_MEM, 0_int64, 1, M5_GPU, .true.)
        call allowed%new(described, 0, -1)
        call plan_refine2D_allowed(params, allowed, 2_int64 * GB, params%nptcls, plan)
        ! half the records selected: the same lanes, half the particles a part and a store of half the size
        call plan_refine2D_allowed(params, allowed, 2_int64 * GB, params%nptcls / 2, half)
        call plan_refine2D_allowed(params, allowed, 2_int64 * GB, params%nptcls, plan)
        call assert_int(plan%lanes(), half%lanes(), '2D: half the records selected plan the same lanes')
        call assert_true(10_int64 * half%store_need > 4_int64 * plan%store_need .and. &
            &10_int64 * half%store_need < 6_int64 * plan%store_need, '2D: whose stores are of the selected particles, half the size')
        call assert_true(half%charged - half%store < plan%charged - plan%store, '2D: and whose lanes are charged less')
        call half%kill
        write(*,'(A)') 'nthr=10 '//plan%describe()
        call assert_true(plan%fits(), '2D nthr=10: the node holds the pass')
        call assert_int(3, plan%lanes(), '2D nthr=10: three lanes')
        call assert_int(10, plan%lane_threads(), '2D nthr=10: of the ten threads given')
        call assert_int(3, plan%gpu_lanes(), '2D nthr=10: on the GPU')
        ! an iteration against a headroom that holds the master and two parts admits two lanes, never more than three
        call refine2D_part_demand(params, (params%nptcls + 2) / 3, 10, .false., 0_int64, 0_int64, part_cpu)
        call refine2D_part_demand(params, (params%nptcls + 2) / 3, 10, .true., 0_int64, 0_int64, part_gpu)
        call refine2D_master_demand(params, 30, 2_int64 * GB, master)
        nadmitted = plan%admit(allowed%host_bytes(), part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER)
        call assert_int(3, nadmitted, '2D: the whole headroom admits the three lanes')
        ! a part without the store it was granted
        tight = master%host_bytes(0, 30) + 5_int64 * (plan%charged - plan%store) / 2_int64
        nadmitted = plan%admit(tight, part_cpu, part_gpu, master, RES_SAFETY_PART, RES_SAFETY_MASTER)
        call assert_int(2, nadmitted, '2D: a headroom of the master and two and a half parts admits two lanes')
        call assert_true(part_gpu%device_bytes(500) > part_gpu%device_bytes(250), 'a GPU part''s device demand grows with its batch')
        call assert_true(part_cpu%device_bytes(500) == 0_int64, 'a CPU part has no device demand')
        call assert_true(part_gpu%host_bytes(500, 10) > part_cpu%host_bytes(500, 10), 'a GPU part holds the fetched sums on the host')
        call plan%kill
        call allowed%kill
        call described%kill
        ! a node whose headroom holds the master and two and a half CPU parts of ten threads: two lanes where the
        ! cores give three (the headroom is the memory less a tenth of it). The parts' kept spectra, 4 GB in all, have no
        ! room there and cost no lane
        params%mlx = 'no'
        call refine2D_part_demand(params, (params%nptcls + 2) / 3, 10, .false., 0_int64, &
            &lane_held_bytes(params%nptcls, .false., .false.), part_cpu)
        tight = master%host_bytes(0, 30) + 5_int64 * part_charge_bytes(part_cpu, 500, 10, RES_SAFETY_PART, .false.) / 2_int64
        call assert_true(part_cpu%spare_host_bytes() > part_charge_bytes(part_cpu, 500, 10, RES_SAFETY_PART, .false.) / 2_int64, &
            &'2D small memory: a lane''s spectra exceed what the node has left a lane')
        call described%new_described(30, 10_int64 * tight / 9_int64, 0_int64, 0, 0_int64, .false.)
        call allowed%new(described, 0, -1)
        call plan_refine2D_allowed(params, allowed, 2_int64 * GB, params%nptcls, plan)
        write(*,'(A)') 'small memory '//plan%describe()
        call assert_true(plan%fits(), '2D: a small node holds a pass')
        call assert_int(2, plan%lanes(), '2D: the memory holds two lanes where the cores give three')
        call assert_int(10, plan%lane_threads(), '2D: of the ten threads given')
        call assert_shares_fit(plan, allowed, '2D small memory')
        call plan%kill
        call allowed%kill
        call described%kill
        call part_cpu%kill
        call part_gpu%kill
        call master%kill
    end subroutine test_planned_refine2D

    ! solve2D sends two independent make_cavgs commands through the master, even on a one-lane node.
    subroutine test_planned_cavgs()
        use simple_cmdline,             only: cmdline
        use simple_parameters,          only: parameters
        use simple_refine2D_demand,     only: plan_refine2D_allowed
        use simple_make_cavgs_strategy, only: make_cavgs_strategy, make_cavgs_master_strategy, make_cavgs_hooks, &
            &create_make_cavgs_strategy
        class(make_cavgs_strategy), allocatable :: strategy
        class(cmdline),             allocatable :: child
        class(parameters),          allocatable :: params
        type(make_cavgs_hooks) :: hooks
        type(resource_plan)    :: seed, final
        type(node)             :: described
        type(allowance)        :: allowed
        logical                :: l_master
        write(*,'(A)') 'test_planned_cavgs'
        allocate(child, params)
        call child%set('nparts', 0)
        strategy = create_make_cavgs_strategy(child, hooks)
        l_master = .false.
        select type(strategy)
            type is(make_cavgs_master_strategy)
                l_master = .true.
        end select
        call assert_true(l_master, 'the class-average master resolves nparts=0')
        deallocate(strategy)
        call child%kill
        call refine2D_case(params)
        params%prg = 'make_cavgs'
        params%mlx = 'no'
        call described%new_described(5, 96 * GB, 0_int64, 0, 0_int64, .false.)
        call allowed%new(described, 0, 0)
        call plan_refine2D_allowed(params, allowed, 0_int64, params%nptcls, seed)
        params%box_crop = params%box
        params%box_croppd = 2 * params%box
        params%smpd_crop = params%smpd
        call plan_refine2D_allowed(params, allowed, 0_int64, params%nptcls, final)
        call assert_true(seed%fits() .and. final%fits(), 'both class-average passes fit')
        call assert_true(seed%store == 0_int64, 'offline class averages do not cache particle spectra')
        call assert_true(seed%charged < final%charged, 'a worker needs less memory for cropped seed averages')
        call assert_true(seed%charged_master < final%charged_master, 'the master assembles the smaller seed sums')
        call seed%kill
        call final%kill
        call allowed%kill
        call described%kill
        deallocate(params, child)
    end subroutine test_planned_cavgs

    ! Two hundred classes of a ribosome at a box of 336 on a card of 47.8 GiB with a team of 112: fifty particles a thread,
    ! 5600, were charged more than the card and refused at its 4 GiB of work. The part cuts its batch, and the plan
    ! charges the batch it cuts to
    subroutine test_planned_large_refine2D()
        use simple_parameters,      only: parameters
        use simple_refine2D_demand, only: plan_refine2D_allowed
        integer(int64),    parameter   :: NODE_MEM = 540000000000_int64, CARD = 51312000000_int64, WORK = 4294967296_int64
        integer(int64),    parameter   :: PTCL  = 12_int64 * 384_int64 * 166_int64           ! a held particle: shells 2 to 167
        integer(int64),    parameter   :: SUMS  = 12_int64 * 169 * 336 * 2 * 200             ! the class sums
        integer(int64),    parameter   :: PLANE = 12_int64 * 337 * 169 + 8_int64 * 169 * 336 ! a particle's plane there
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: plan
        integer(int64)      :: batch
        write(*,'(A)') 'test_planned_large_refine2D'
        allocate(params)
        call refine2D_case(params)
        params%nptcls        = 751729
        params%top           = params%nptcls
        params%ncls          = 200
        params%box           = 336
        params%smpd          = 1.464
        params%box_crop      = 336
        params%box_croppd    = 672
        params%smpd_crop     = 1.464
        params%pftsz         = 384
        params%kfromto       = [2,40]
        params%msk_crop      = 0.5 * 360. / 1.464
        params%nthr          = 112
        params%l_nthr_absent = .false.
        params%mlx           = 'yes'
        call described%new_described(112, NODE_MEM, 0_int64, 1, CARD, .false.)
        call allowed%new(described, 0, -1)
        call plan_refine2D_allowed(params, allowed, 2_int64 * GB, params%nptcls, plan)
        write(*,'(A)') 'large particles '//plan%describe()//' '//plan%why_not()
        call assert_true(plan%fits(), '2D: the card holds a part of large particles at its cut batch')
        call assert_int(1, plan%gpu_lanes(), '2D: one lane of the whole team')
        batch = int(plan%batch_size(), int64)
        write(*,'(A,I0)') '    particles a batch: ', batch
        call assert_true(batch >= 112_int64 .and. batch < 5600_int64, '2D: the batch is cut, to a particle a thread at least')
        call assert_true(3_int64 * batch * PTCL <= WORK, '2D: the held particles are within the match''s work share')
        call assert_true(SUMS + batch * PLANE <= WORK, '2D: the planes are within the class sums'' work share')
        call plan%kill
        call allowed%kill
        call described%kill
    end subroutine test_planned_large_refine2D

    ! Chunks side by side on the GPU: as many of those asked for as have a share that holds a part's charge; chunks of
    ! several parts one at a time; none on a card that holds no part, with the reason
    subroutine test_chunks_side_by_side()
        use simple_parameters,      only: parameters
        use simple_refine2D_demand, only: chunks_allowed, refine2D_part_demand
        use simple_gpu_budget,      only: gpu_cache_cap, gpu_runtime_reserve
        use simple_resource_demand, only: byte_charge, byte_sum
        use simple_defs_resources,  only: RES_SAFETY_PART
        integer(int64),    parameter   :: M5_MEM = 103079215104_int64, M5_GPU = 77800000000_int64
        class(parameters), allocatable :: params
        type(node)      :: described
        type(allowance) :: allowed
        type(demand)    :: part
        integer(int64)  :: need, reserve
        integer         :: nruns
        character(len=:), allocatable :: why
        write(*,'(A)') 'test_chunks_side_by_side'
        allocate(params)
        call refine2D_case(params)
        params%mlx           = 'yes'
        params%nthr          = 10
        params%l_nthr_absent = .false.
        ! the unified node holds four chunks at once; chunks of three parts take it one at a time
        call described%new_described(30, M5_MEM, 0_int64, 1, M5_GPU, .true.)
        call allowed%new(described, 0, -1)
        call chunks_allowed(params, allowed, 10000, 10, 4, 1, nruns, why)
        call assert_int(4, nruns, 'four chunks without parts share the unified GPU')
        call chunks_allowed(params, allowed, 10000, 0, 4, 1, nruns, why)
        call assert_int(4, nruns, 'and so they do where no team is given')
        call chunks_allowed(params, allowed, 10000, 10, 4, 3, nruns, why)
        call assert_int(1, nruns, 'chunks of three parts take the GPU one at a time')
        call allowed%kill
        call described%kill
        ! a card of its own memory that holds two shares of a chunk's charge beside the reserves, and not three
        call refine2D_part_demand(params, 10000, 10, .true., 0_int64, 0_int64, part)
        need    = byte_sum(byte_charge(RES_SAFETY_PART, part%device_bytes(500)), gpu_cache_cap(part%device_bytes(500)))
        reserve = gpu_runtime_reserve(.false.)
        call described%new_described(30, M5_MEM, 0_int64, 1, 2_int64 * (need + reserve) + 1000_int64, .false.)
        call allowed%new(described, 0, -1)
        call chunks_allowed(params, allowed, 10000, 10, 4, 1, nruns, why)
        call assert_int(2, nruns, 'a card that holds two shares runs two of four chunks at once')
        call allowed%kill
        call described%kill
        ! a card whose share at four chunks (300 MB beside the reserve) is below the class sums' charge worked out by
        ! hand (as in test_planned_refine2D): fewer than four at once
        call described%new_described(30, M5_MEM, 0_int64, 1, 4_int64 * (1073741824_int64 + 300000000_int64), .false.)
        call allowed%new(described, 0, -1)
        call chunks_allowed(params, allowed, 10000, 5, 4, 1, nruns, why)
        call assert_true(nruns < 4, 'a card whose fourth share is below the class sums'' charge runs fewer than four chunks at once')
        call allowed%kill
        call described%kill
        ! a device that does not report its memory refuses nothing
        call described%new_described(30, M5_MEM, 0_int64, 1, 0_int64, .false.)
        call allowed%new(described, 0, -1)
        call chunks_allowed(params, allowed, 10000, 10, 4, 1, nruns, why)
        call assert_int(4, nruns, 'a device of unknown memory refuses no chunk')
        call allowed%kill
        call described%kill
        ! a card below one share: none, and the reason has the bytes
        call described%new_described(30, M5_MEM, 0_int64, 1, need + reserve - 1000000_int64, .false.)
        call allowed%new(described, 0, -1)
        call chunks_allowed(params, allowed, 10000, 10, 4, 1, nruns, why)
        call assert_int(0, nruns, 'a card below a chunk''s charge holds none')
        call assert_true(index(why, 'GPU') > 0, 'and the reason names the GPU: '//why)
        call allowed%kill
        call described%kill
        call part%kill
    end subroutine test_chunks_side_by_side

    ! A chunk's command line: nparts=0 reaches the chunk, a given team stays, and without one the 30 cores are divided
    ! over the chunks at once
    subroutine test_chunk_layout()
        use simple_cmdline,         only: cmdline
        use simple_parameters,      only: parameters
        use simple_refine2D_demand, only: hand_chunk_layout
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: child
        write(*,'(A)') 'test_chunk_layout'
        allocate(params, child)
        params%nparts = 0
        call child%set('nthr', 0)
        call hand_chunk_layout(params, 30, 1, child)
        call assert_true(child%defined('nparts'), 'a chunk is told to plan its parts')
        call assert_int(0,  child%get_iarg('nparts'), 'with nparts=0')
        call assert_int(0,  child%get_iarg('nthr'),   'and divides the cores over them itself')
        call assert_int(30, child%get_iarg('ncpus'),  'under every core of the node')
        call child%kill
        params%nparts = 1
        call child%set('nthr', 0)
        call hand_chunk_layout(params, 30, 4, child)
        call assert_false(child%defined('nparts'), 'a chunk of one part runs in shared memory')
        call assert_int(7, child%get_iarg('nthr'), 'four chunks at once take seven of 30 cores each')
        call child%kill
        params%nparts = 3
        call child%set('nthr', 0)
        call hand_chunk_layout(params, 30, 2, child)
        call assert_int(3,  child%get_iarg('nparts'), 'a chunk of three parts keeps them')
        call assert_int(0,  child%get_iarg('nthr'),   'and divides its share over them itself')
        call assert_int(15, child%get_iarg('ncpus'),  'of half the cores beside another chunk')
        call child%kill
        call child%set('nthr', 8)
        call hand_chunk_layout(params, 30, 2, child)
        call assert_int(8, child%get_iarg('nthr'), 'a given team stays')
        call assert_false(child%defined('ncpus'), 'without a cap nobody asked for')
        call child%kill
    end subroutine test_chunk_layout

    ! the master's team is every core of the allowance under ncpus; a process's particle buffer is its lane's host
    ! share under a plan, half the task memory a cluster queue grants, or the node's memory over twice its processes
    subroutine test_master_layout()
        type(node)              :: survey
        type(allocation_record) :: alloc
        integer(int64)          :: mem
        integer                 :: nprocs
        write(*,'(A)') 'test_master_layout'
        call survey%new(look_gpu=.false.)
        nprocs = survey%ncpus()
        call survey%kill
        call assert_int(nprocs, run_master_threads(0), 'no ncpus: the master takes every processor')
        call assert_int(min(2, nprocs), run_master_threads(2), 'ncpus=2 caps the master''s team')
        call alloc%new(.false., 4, 3_int64 * GB, 3_int64 * GB, 0_int64, 0_int64, 0, 64)
        call assert_true(ptcl_buffer_share(4, 'slurm', 8192, alloc) == 3_int64 * GB, 'a planned part takes its lane''s share')
        call alloc%kill
        call assert_true(ptcl_buffer_share(4, 'slurm', 8192) == 4_int64 * 1024_int64**3, 'a cluster part half its task''s memory')
        mem = max(0_int64, get_node_mem_total_bytes())
        call assert_true(ptcl_buffer_share(4, 'local', 8192) == mem / 10_int64,&
            &'four local parts and their master: the node''s memory over ten')
        call assert_true(ptcl_buffer_share(4, 'slurm', 0) == mem / 10_int64, 'a cluster queue that grants no memory: the same')
        call assert_true(ptcl_buffer_share(1, 'local', 0) == mem / 2_int64, 'one process: half the node''s memory')
    end subroutine test_master_layout

    ! the survey of this machine without the GPU, and the caps of its allowance
    subroutine test_survey()
        type(node)      :: survey
        type(allowance) :: allowed
        write(*,'(A)') 'test_survey'
        call survey%new(look_gpu=.false.)
        call assert_true(survey%ncpus() >= 1, 'the survey counts at least one processor')
        call assert_true(.not. survey%looked_at_gpu(), 'a survey without the look makes no GPU device')
        call assert_int(0, survey%gpus_usable(), 'and counts no GPU')
        if( survey%mem_total_bytes() > 0_int64 .and. survey%headroom_bytes() >= 0_int64 )then
            call assert_true(survey%headroom_bytes() <= 2_int64 * survey%mem_total_bytes(), 'the headroom is of the node''s size')
        endif
        call allowed%new(survey, 1, -1)
        call assert_int(1, allowed%cores(), 'ncpus=1 caps the allowance at one core')
        call allowed%new(survey, 0, 0)
        call assert_int(survey%ncpus(), allowed%cores(), 'no ncpus: every processor')
        call assert_int(0, allowed%gpus(), 'ngpus=0: no GPU')
        call allowed%kill
        call survey%kill
        ! the cores divided evenly over the lanes: every lane the same team, the remainder unused, at least one thread
        call survey%new_described(30, 64_int64 * GB, 0_int64, 0, 0_int64, .false.)
        call allowed%new(survey, 0, -1)
        call assert_int(10, allowed%team(3), '30 cores over 3 lanes: 10 each')
        call assert_int(7, allowed%team(4), '30 cores over 4 lanes: 7 each, 2 unused')
        call assert_int(1, allowed%team(64), 'more lanes than cores: one thread each')
        call assert_true(survey%gpu_why_not() == 'the node has none', 'a node without a GPU says so')
        call allowed%kill
        call survey%kill
    end subroutine test_survey

    ! a demand adds its terms by their scaling; its largest term is named
    subroutine test_demand()
        type(demand) :: d
        character(len=:), allocatable :: name
        integer(int64) :: nbytes
        logical        :: l_device
        write(*,'(A)') 'test_demand'
        call d%new('part')
        call d%add_host('fixed', 1000_int64, DEMAND_FIXED)
        call d%add_host('per particle', 10_int64, DEMAND_PER_PTCL)
        call d%add_host('per thread', 100_int64, DEMAND_PER_THREAD)
        call d%add_device('device', 7_int64, DEMAND_PER_PTCL)
        call assert_true(d%host_bytes(50, 4) == 1000_int64 + 500_int64 + 400_int64, 'host bytes add each term by its scaling')
        call assert_true(d%device_bytes(50) == 350_int64, 'device bytes add only the device terms')
        call assert_true(d%largest_term(50, 4) == 'fixed', 'the largest term at 50 particles is the fixed one')
        call assert_true(d%largest_term(500, 4) == 'per particle', 'at 500 particles the per-particle term leads')
        call d%term(4, 50, 4, name, nbytes, l_device)
        call assert_true(l_device .and. nbytes == 350_int64 .and. name == 'device', 'a term reads back scaled')
        call d%kill
    end subroutine test_demand

    ! the sizes whose allocations are locals or buffers of another language, against their allocation statements
    subroutine test_sizes()
        use simple_sigma2_state,       only: sigma2_commit_bytes
        use simple_pcg_solver,         only: pcg_host_bytes
        use simple_stack_read_session, only: prefetch_held_bytes, PREFETCH_WINDOW_BYTES
        use simple_rec3D_exec,         only: rec_obs_batch_bytes
        write(*,'(A)') 'test_sizes'
        ! global(nshell,2) real32, rows and records(nband) per record, src and pos per row, sums(nband,2) real64
        call assert_true(sigma2_commit_bytes(64, 30, 1000, 400) == 8_int64*64 + 400_int64*(4 + 4*30) + 8_int64*1000 + &
            &16_int64*30, 'sigma2_commit_bytes adds the commit''s arrays')
        call assert_true(pcg_host_bytes(1000) == 16000_int64, 'a solve holds four real work vectors')
        call assert_true(prefetch_held_bytes(1000_int64) == 1000_int64, 'a small prefetch window is what it asks')
        call assert_true(prefetch_held_bytes(huge(1_int64)) == PREFETCH_WINDOW_BYTES, 'a large one stops at the cap')
        ! planes (2*(box/2)+1)^2 complex per batch image, one in-place image per thread
        call assert_true(rec_obs_batch_bytes(64, 4) == 8_int64*65*65*MAXIMGBATCHSZ + 8_int64*4*33*64, &
            &'rec_obs_batch_bytes is the batch planes and the threads'' images, box 64')
        call assert_true(rec_obs_batch_bytes(100, 1) == 8_int64*101*101*MAXIMGBATCHSZ + 8_int64*51*100, &
            &'rec_obs_batch_bytes, box 100')
    end subroutine test_sizes

    ! the lanes, their threads and whether they are GPU lanes on the three synthetic nodes, each also capped to eight
    ! cores, without the GPU and with half its memory in use, on the GPU route where the allowance has a GPU;
    ! expected values worked out by hand from the rule (a part is charged 20 GB and 1 MB per particle of its batch
    ! of 50 per thread, 2 GB more on a GPU lane's device, the master 4 GB, against the headroom less a tenth of the
    ! node)
    subroutine test_plan_table()
        integer(int64), parameter :: M5_MEM = 103079215104_int64, BW_MEM = 256_int64 * GB, LX_MEM = 64_int64 * GB
        integer(int64), parameter :: M5_GPU = 77800000000_int64, BW_GPU = 51324859187_int64
        integer(int64), parameter :: BW_SMALL = 17179869184_int64
        write(*,'(A)') 'test_plan_table'
        ! M5: 30 cores, unified memory. Four GPU lanes of 7 (89.4 GB) exceed 88.8 GB, three of 10 fit (67.5 GB); without
        ! the GPU four lanes of 7 do (81.4 GB)
        call check_case('M5',          30, M5_MEM, 0_int64,    1, M5_GPU, .true.,  0, -1,  3, 10, 3)
        call check_case('M5 ncpus=8',  30, M5_MEM, 0_int64,    1, M5_GPU, .true.,  8, -1,  1,  8, 1)
        call check_case('M5 ngpus=0',  30, M5_MEM, 0_int64,    1, M5_GPU, .true.,  0,  0,  4,  7, 0)
        call check_case('M5 half',     30, M5_MEM, M5_MEM / 2, 1, M5_GPU, .true.,  0, -1,  1, 30, 1)
        ! Blackwell workstation: 96 cores, a 47.8 GiB card of its own memory. The host fits eleven lanes of 8 in
        ! 226.4 GB (224.4 GB); the card would hold sixteen shares of 2 GB beside each one's 1 GiB reserve
        call check_case('BW',          96, BW_MEM, 0_int64,    1, BW_GPU, .false., 0, -1, 11,  8, 11)
        call check_case('BW ncpus=8',  96, BW_MEM, 0_int64,    1, BW_GPU, .false., 8, -1,  1,  8, 1)
        call check_case('BW ngpus=0',  96, BW_MEM, 0_int64,    1, BW_GPU, .false., 0,  0, 11,  8, 0)
        call check_case('BW half',     96, BW_MEM, BW_MEM / 2, 1, BW_GPU, .false., 0, -1,  4, 24, 4)
        ! the same with a card of 16 GiB: it holds five shares of 2 GB beside each one's 1 GiB reserve (two beside a
        ! reserve of 4 GiB): five lanes of 19, one core unused
        call check_case('BW 16 GiB',   96, BW_MEM, 0_int64,    1, BW_SMALL, .false., 0, -1,  5, 19, 5)
        ! Linux: 16 cores, no GPU. Three lanes of 5 exceed 53.6 GB; two of 8 fit
        call check_case('LX',          16, LX_MEM, 0_int64,    0, 0_int64, .false., 0, -1,  2,  8, 0)
        call check_case('LX ncpus=8',  16, LX_MEM, 0_int64,    0, 0_int64, .false., 8, -1,  1,  8, 0)
        call check_case('LX ngpus=0',  16, LX_MEM, 0_int64,    0, 0_int64, .false., 0,  0,  2,  8, 0)
        call check_case('LX half',     16, LX_MEM, LX_MEM / 2, 0, 0_int64, .false., 0, -1,  1, 16, 0)
    end subroutine test_plan_table

    ! the threads the command line gives are a lane's team, and the lanes are the most of that team that memory
    ! holds; without them the cores are divided evenly. On the M5's 30 cores and CPU lanes (a part 20 GB and 1 MB
    ! per particle of its batch of 50 per thread, the master 4 GB, against 88.8 GB): four lanes of 7 by division
    ! (81.4 GB); three lanes of the 10 given; four lanes of the 4 given (80.8 GB, five take 101 GB), 14 cores
    ! unused; one lane of the 64 given, more than the node has
    subroutine test_given_team()
        integer(int64), parameter :: M5_MEM = 103079215104_int64
        type(resource_plan)     :: plan
        type(allowance)         :: allowed
        type(demand)            :: part, master
        type(allocation_record) :: rec
        integer                 :: given(4), lanes(4), teams(4), i
        write(*,'(A)') 'test_given_team'
        given = [0, 10, 4, 64]
        lanes = [4,  3, 4,  1]
        teams = [7, 10, 4, 64]
        call make_case(30, M5_MEM, 0_int64, 0, 0_int64, .false., 0, -1, allowed, part, master)
        call assert_int(6, most_lanes(allowed), 'no team given: at most one lane per five cores')
        call assert_int(3, most_lanes(allowed, 10), 'a team of 10 given: at most three lanes on 30 cores')
        call assert_int(1, most_lanes(allowed, 64), 'a team above the cores: one lane')
        do i = 1, 4
            call plan_most(plan, allowed, part, master, .false., given(i))
            call assert_true(plan%fits(), 'a team of '//int2str(given(i))//' given: a plan')
            call assert_int(lanes(i), plan%lanes(), 'a team of '//int2str(given(i))//' given: lanes')
            call assert_int(teams(i), plan%lane_threads(), 'a team of '//int2str(given(i))//' given: threads of a lane')
            call assert_shares_fit(plan, allowed, 'a team of '//int2str(given(i))//' given')
            call plan%allocation(rec)
            call assert_true(index(rec%to_text(), 'threads: '//int2str(teams(i))//new_line('a')) > 0, &
                &'a team of '//int2str(given(i))//' given: the parts'' record names the team')
        end do
        ! the GPU route on a node without a GPU is no plan
        call plan%new(allowed, 2, part, part, master, 1.0, 1.0, 1000, .true.)
        call assert_false(plan%fits(), 'the GPU route without a GPU does not fit')
        call rec%kill
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
    end subroutine test_given_team

    ! A refine3D iteration at the sizes of a box of 300 on a described workstation of 112 processors with a card of
    ! 47.8 GiB, one of 8 GiB, too small for a part, and none. The mlx key names the route of every lane: no the CPU
    ! whatever the card; yes the GPU, and no plan without a card that holds a part; auto the GPU where the card holds
    ! a part and the CPU otherwise. CPU lanes are one per five processors; nthr, where given, is a lane's team
    subroutine test_planned_iteration()
        use simple_parameters,      only: parameters
        use simple_refine3D_demand, only: plan_allowed
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: plan
        integer(int64)      :: cards(3)
        character(len=4)    :: keys(3)
        integer             :: icard, ikey
        write(*,'(A)') 'test_planned_iteration'
        allocate(params)
        params%nptcls     = 16832
        params%nspace     = 5000
        params%box        = 300
        params%smpd       = 1.035
        params%box_crop   = 160
        params%box_croppd = 320
        params%smpd_crop  = 1.940625
        params%pftsz      = 132
        params%kfromto    = [2,78]
        params%msk_crop    = 41.2
        params%trs         = 8.
        params%shift_sigma = 3.
        params%fromp      = 1
        params%top        = params%nptcls
        params%pgrp       = 'c1'
        params%refine     = 'prob_neigh'
        ! no nthr on the command line
        params%l_nthr_absent = .true.
        cards = [51324859187_int64, 8589934592_int64, 0_int64]
        keys  = [character(len=4) :: 'no', 'auto', 'yes']
        do ikey = 1, 3
            params%mlx = keys(ikey)
            do icard = 1, 3
                call described%new_described(112, 256_int64 * GB, 0_int64, merge(1, 0, cards(icard) > 0_int64), cards(icard), .false.)
                call allowed%new(described, 0, -1)
                call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .false., .false., plan, described%gpu_why_not())
                if( plan%fits() )then
                    write(*,'(A)') 'mlx='//trim(keys(ikey))//' '//plan%describe()
                else
                    write(*,'(A)') 'mlx='//trim(keys(ikey))//' no plan: '//plan%why_not()
                endif
                if( trim(keys(ikey)) == 'no' .or. (trim(keys(ikey)) == 'auto' .and. icard > 1) )then
                    call assert_true(plan%fits(), 'mlx='//trim(keys(ikey))//': the workstation holds the iteration')
                    call assert_int(0, plan%gpu_lanes(), 'mlx='//trim(keys(ikey))//': no lane on the GPU')
                    call assert_int(22, plan%lanes(), 'mlx='//trim(keys(ikey))//': CPU lanes are one per five processors')
                    call assert_int(5, plan%lane_threads(), 'mlx='//trim(keys(ikey))//': of five threads each')
                else if( icard == 1 )then
                    call assert_true(plan%fits(), 'mlx='//trim(keys(ikey))//': the card holds the iteration')
                    call assert_true(plan%gpu_lanes() >= 2, 'mlx='//trim(keys(ikey))//': the card holds two parts or more')
                    call assert_int(plan%lanes(), plan%gpu_lanes(), 'mlx='//trim(keys(ikey))//': every lane is on the GPU')
                    call assert_int(112 / plan%lanes(), plan%lane_threads(), &
                        &'mlx='//trim(keys(ikey))//': the processors are divided evenly over the lanes')
                else
                    call assert_false(plan%fits(), 'mlx=yes without a card that holds a part: no plan')
                    call assert_true(index(plan%why_not(), 'GPU') > 0, 'and the reason names the GPU: '//plan%why_not())
                endif
                call plan%kill
                call allowed%kill
                call described%kill
            end do
        end do
        ! nthr on the command line is every lane's team: eleven CPU lanes of 10 on 112 processors, two unused
        params%mlx           = 'no'
        params%nthr          = 10
        params%l_nthr_absent = .false.
        call described%new_described(112, 256_int64 * GB, 0_int64, 0, 0_int64, .false.)
        call allowed%new(described, 0, -1)
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .false., .false., plan)
        write(*,'(A)') 'nthr=10 '//plan%describe()
        call assert_true(plan%fits(), 'nthr=10: the workstation holds the iteration')
        call assert_int(11, plan%lanes(), 'nthr=10: eleven lanes')
        call assert_int(10, plan%lane_threads(), 'nthr=10: of the ten threads given')
        call plan%kill
        call allowed%kill
        call described%kill
    end subroutine test_planned_iteration

    ! Whole runs side by side on a described node: as many at once as finish in the fewest rounds, on the fewest such
    ! lanes, with even teams; none side by side where the cores or the memory hold one, and no GPU lanes a small card
    ! cannot serve
    subroutine test_planned_starts()
        use simple_parameters,      only: parameters
        use simple_refine3D_demand, only: plan_starts_allowed
        class(parameters), allocatable :: params
        type(resource_plan) :: plan
        write(*,'(A)') 'test_planned_starts'
        allocate(params)
        params%nptcls        = 5000
        params%nspace        = 500
        params%box           = 256
        params%smpd          = 1.3
        params%box_crop      = 88
        params%box_croppd    = 176
        params%smpd_crop     = 3.78
        params%pftsz         = 72
        params%kfromto       = [2,20]
        params%msk_crop      = 24.
        params%trs           = 5.
        params%shift_sigma   = 3.
        params%fromp         = 1
        params%top           = params%nptcls
        params%pgrp          = 'c1'
        params%refine        = 'prob_neigh'
        params%mlx           = 'no'
        params%l_nthr_absent = .true.
        call expect(30, 128, 0, 3, 3, 10, 'three starts on 30 cores')
        call expect(30, 128, 0, 5, 5, 6,  'five starts on 30 cores')
        call expect(24, 128, 0, 5, 3, 8,  'five starts on 24 cores: four lanes would take two rounds as three do')
        call expect(12, 128, 0, 3, 2, 6,  'three starts on 12 cores')
        call expect(8,  128, 0, 3, 0, 0,  'eight cores hold one team of five')
        call expect(30, 2,   0, 3, 0, 0,  'memory for less than two')
        ! a given team smaller than the least makes lanes of its own size
        params%nthr          = 1
        params%l_nthr_absent = .false.
        call expect(3,  128, 0, 3, 3, 1,  'three lanes of one given thread')
        call expect(1,  128, 0, 3, 0, 0,  'one core')
        params%l_nthr_absent = .true.
        params%mlx           = 'yes'
        call expect(30, 128, 64, 3, 3, 10, 'three starts share a large card')
        call assert_int(3, plan%gpu_lanes(), 'on the GPU')
        call expect(30, 128, 1, 3, 0, 0,   'a card of 1 GB holds no two')
        call plan%kill

    contains

        subroutine expect( ncores, host_gb, card_gb, nstarts, nlanes, team, what )
            integer,          intent(in) :: ncores, host_gb, card_gb, nstarts, nlanes, team
            character(len=*), intent(in) :: what
            type(node)      :: described
            type(allowance) :: allowed
            call described%new_described(ncores, host_gb * GB, 0_int64, merge(1, 0, card_gb > 0), card_gb * GB, .false.)
            call allowed%new(described, 0, -1)
            call plan_starts_allowed(params, allowed, GB / 10_int64, params%nptcls, nstarts, plan)
            call assert_true(plan%fits() .eqv. (nlanes > 0), what//': side by side or not')
            if( nlanes < 1 .or. .not. plan%fits() ) return
            call assert_int(nlanes, plan%lanes(), what//': the lanes')
            call assert_int(team, plan%lane_threads(), what//': their threads')
        end subroutine expect

    end subroutine test_planned_starts

    ! solve3D's children on the GPU at a box of 240 on a described workstation of 112 processors with a card of
    ! 47.8 GiB: the insertion's work counts the blocks of its half lattice that the planes' sphere reaches (counted
    ! here voxel by voxel), and every planned part's work share, as its budget makes it, holds that work
    subroutine test_planned_children()
        use simple_parameters,        only: parameters
        use simple_refine3D_demand,   only: plan_allowed
        use simple_rec_insert_device, only: rec_insert_work_bytes
        use simple_gpu_budget,        only: gpu_budget
        integer(int64),    parameter   :: CARD = 51324859187_int64
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: plan
        type(gpu_budget)    :: budget
        integer             :: ir, r
        write(*,'(A)') 'test_planned_children'
        do ir = 1, 2
            r = merge(4, 13, ir == 1)
            call assert_true(rec_insert_work_bytes(2 * r) == 6144_int64 * reached_blocks(r) + &
                &12_int64 * (2*r + 1) * (4*r)**2, 'two blocked grids and a dense fold at radius '//int2str(r))
        end do
        allocate(params)
        params%nptcls        = 150000
        params%box           = 240
        params%smpd          = 1.3
        params%box_crop      = 240
        params%smpd_crop     = 1.3
        params%pgrp          = 'c1'
        params%mlx           = 'yes'
        params%l_nthr_absent = .true.
        call described%new_described(112, 256_int64 * GB, 0_int64, 1, CARD, .false.)
        call allowed%new(described, 0, -1)
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .true., .false., plan, described%gpu_why_not())
        write(*,'(A)') 'children '//plan%describe()
        call assert_true(plan%fits(), 'the card holds the children''s reconstruction')
        call assert_int(plan%lanes(), plan%gpu_lanes(), 'every child lane is on the GPU')
        call budget%new(CARD, -1_int64, plan%gpu_lanes(), .false.)
        call assert_true(budget%work_bytes() >= rec_insert_work_bytes(params%box), &
            &'a planned child part''s work share holds the insertion at the particles'' box')
        ! At box 300, 237158 blocks per grid and a 301 by 600 by 600 fold. Seven lanes fit on this card.
        params%box       = 300
        params%smpd      = 1.035
        params%box_crop  = 300
        params%smpd_crop = params%smpd * params%box / params%box_crop
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .true., .false., plan, described%gpu_why_not())
        call assert_true(rec_insert_work_bytes(300) == 2757418752_int64, 'native box 300 includes the full fold output')
        call assert_int(7, plan%gpu_lanes(), 'native box 300 on a 47.8 GiB card fits seven simultaneous insertions')
        ! at a box of 384 the full band's lattice is beyond the work share's cap, whatever the card
        call budget%new(103079215104_int64, -1_int64, 1, .false.)
        call assert_true(rec_insert_work_bytes(384) == 5733869568_int64, 'the insertion''s full band at 384 includes the dense fold')
        call assert_true(budget%work_bytes() == 4294967296_int64, 'the work share''s cap: 4 GiB')
        call assert_true(rec_insert_work_bytes(384) > budget%work_bytes(), 'so the full band at 384 exceeds any work share')
        call budget%kill
        call plan%kill
        call allowed%kill
        call described%kill

    contains

        ! the blocks of 8 by 8 by 4 voxels (x from 0, y and z from below the sphere) holding a voxel within 2r+2.7
        integer(int64) function reached_blocks( r ) result( n )
            integer, intent(in) :: r
            logical, allocatable :: hit(:,:,:)
            integer :: x, y, z, lo, hi
            lo = -(2*r + 8)
            hi = 2*r + 11
            allocate(hit(0:hi/8, floor(real(lo)/8.):hi/8, floor(real(lo)/4.):hi/4), source=.false.)
            do z = lo, hi
                do y = lo, hi
                    do x = 0, hi
                        if( real(x)**2 + real(y)**2 + real(z)**2 > (2. * r + 2.7)**2 ) cycle
                        hit(x/8, floor(real(y)/8.), floor(real(z)/4.)) = .true.
                    end do
                end do
            end do
            n = count(hit)
        end function reached_blocks

    end subroutine test_planned_children

    ! a planned workflow's layout on this node: its parts replace nparts=0 on the params and on a child's command line,
    ! all at once, with the team the plan decides or the one that was given
    subroutine test_children_layout()
        use simple_cmdline,         only: cmdline
        use simple_parameters,      only: parameters
        use simple_qsys_lanes,      only: qsys_lanes
        use simple_refine3D_demand, only: adopt_children_layout, hand_children_layout
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: child
        type(qsys_lanes) :: lanes
        integer          :: given
        write(*,'(A)') 'test_children_layout'
        do given = 0, 1
            allocate(params, child)
            params%nptcls        = 100
            params%box           = 64
            params%smpd          = 2.0
            params%box_crop      = 64
            params%smpd_crop     = 2.0
            params%pgrp          = 'c1'
            params%mlx           = 'no'
            params%nparts        = 0
            params%nthr          = 1
            params%l_nthr_absent = given == 0
            call child%set('nparts', 0)
            if( given == 0 )then
                params%mlx = 'auto'
                params%ngpus = 0
                params%ncpus = 1
            endif
            call adopt_children_layout(params, 'TEST', lanes)
            if( given == 0 )then
                call assert_int(1, lanes%admitted(), 'one CPU core admits one reconstruction part')
                call assert_int(1, lanes%threads(), 'the part uses the available core without nthr')
                call assert_true(len_trim(lanes%lane_record()) > 0, 'the reconstruction lane carries its allocation')
            endif
            call lanes%kill
            call assert_true(params%nparts > 0, 'the run''s children have parts')
            call assert_int(params%nparts, params%ncunits, 'which all run at once')
            call assert_true(params%nthr > 0, 'with threads')
            if( given == 1 ) call assert_int(1, params%nthr, 'the team that was given is kept')
            call assert_false(params%l_nthr_absent, 'and the thread count is decided')
            call hand_children_layout(params, child)
            call assert_int(params%nparts,  child%get_iarg('nparts'),  'the child''s parts are the plan''s')
            call assert_int(params%ncunits, child%get_iarg('ncunits'), 'the child''s lanes are the plan''s')
            call assert_int(params%nthr,    child%get_iarg('nthr'),    'the child''s threads are the plan''s')
            call assert_true(child%get_carg('mlx') == 'no', 'the child''s route is the plan''s')
            call child%kill
            deallocate(params, child)
        end do
    end subroutine test_children_layout

    ! an iteration admits as many lanes as its headroom holds, never more than at the start, none below one part
    subroutine test_admission()
        type(resource_plan) :: plan
        type(allowance)     :: allowed
        type(demand)        :: part, master
        integer             :: n
        write(*,'(A)') 'test_admission'
        call make_case(96, 256_int64 * GB, 0_int64, 0, 0_int64, .false., 0, -1, allowed, part, master)
        call plan_most(plan, allowed, part, master, .false.)
        call assert_int(11, plan%lanes(), 'eleven CPU lanes on 96 cores')
        ! a part is charged 20.4 GB at a batch of 400 and the master 4 GB
        n = plan%admit(100_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(4, n, '100 GB of headroom admits four lanes')
        call assert_int(4, plan%admitted(), 'and the plan holds four admitted')
        n = plan%admit(1000_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(11, n, 'more headroom admits no more than the plan''s lanes')
        n = plan%admit(10_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(0, n, 'a headroom below one part admits none')
        n = plan%admit(100_int64 * GB, part, part, master, 2.0, 1.0)
        call assert_int(2, n, 'twice the safety factor halves what fits')
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
        ! the M5's three GPU lanes (22.5 GB each on shared memory): 60 GB holds the master and two of them
        call make_case(30, 103079215104_int64, 0_int64, 1, 77800000000_int64, .true., 0, -1, allowed, part, master)
        call plan_most(plan, allowed, part, master, .true.)
        n = plan%admit(60_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(2, n, '60 GB of headroom admits two of the M5''s three lanes')
        ! with 20 GB of device work on the master: back to every lane of the start, none below one part
        call master%add_device('PCG device', 20_int64 * GB, DEMAND_FIXED)
        n = plan%admit(1000_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(plan%lanes(), n, 'the master''s device work: ample headroom recovers the plan''s lanes')
        n = plan%admit(10_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(0, n, 'the master''s device work: a headroom below one part admits none')
        call plan%kill
        ! a layout of cores alone (no bytes demanded) fits a headroom too small for any demand
        call part%kill
        call master%kill
        call allowed%kill
        call make_case(96, 2_int64 * GB, 0_int64, 0, 0_int64, .false., 0, -1, allowed, part, master)
        call part%kill
        call master%kill
        call part%new('part')
        call master%new('master')
        call plan%new(allowed, most_lanes(allowed), part, part, master, 1.0, 1.0, 1000, .false.)
        call assert_true(plan%fits(), 'a layout of cores alone fits 2 GB of headroom')
        call assert_int(19, plan%lanes(), 'and takes its lanes from the cores, one per five')
        call assert_int(5, plan%lane_threads(), 'each with a team of five')
        ! more lanes than cores fit nothing
        call plan%new(allowed, 97, part, part, master, 1.0, 1.0, 1000, .false.)
        call assert_false(plan%fits(), 'more lanes than cores do not fit')
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
    end subroutine test_admission

    ! A part's particle store is a spare host term: no lane is given up for it, it is granted what the headroom leaves
    ! each lane up to all of its particles, the part's record carries it, and an admission keeps the lanes and shrinks
    ! the stores; no lane only where one does not fit with an empty store
    subroutine test_particle_store()
        integer(int64), parameter :: STORE = 30_int64 * GB
        type(resource_plan)     :: plan
        type(allowance)         :: allowed
        type(demand)            :: part, master
        type(allocation_record) :: rec
        integer(int64)          :: without, bare
        integer                 :: n
        write(*,'(A)') 'test_particle_store'
        call make_case(96, 256_int64 * GB, 0_int64, 0, 0_int64, .false., 0, -1, allowed, part, master)
        without = part%host_bytes(400, 5)
        call part%add_host('particle store', STORE, DEMAND_SPARE)
        call assert_true(part%host_bytes(400, 5) == without + STORE, 'a spare host term is in the host bytes in full')
        call assert_true(part%spare_host_bytes() == STORE, 'it is the spare host bytes')
        call assert_true(part_charge_bytes(part, 400, 5, 1.0, .false.) == without, 'and in no part''s charge')
        call assert_true(part%largest_term(400, 5) /= 'particle store', 'and never the largest charged term')
        ! eleven lanes of 20.4 GB and a master of 4 GB in 230.4 GB: the stores share the 2 GB left
        call plan_most(plan, allowed, part, master, .false.)
        call assert_int(11, plan%lanes(), 'the store costs no lane: eleven as without it')
        bare = plan%charged - plan%store
        call assert_true(bare == without, 'a lane''s charge without its store is the part''s host bytes')
        call assert_true(plan%store == (allowed%host_bytes() - 4_int64 * GB) / 11_int64 - bare, &
            &'each store is granted an even part of what the headroom leaves')
        call assert_true(plan%store > 0_int64 .and. plan%store < STORE, 'here a part of the particles')
        call assert_false(plan%store_whole(), 'and the plan says its stores are not whole')
        call assert_true(plan%charged_master + 11_int64 * plan%charged <= allowed%host_bytes(), 'the charges stay in the headroom')
        call plan%allocation(rec)
        call assert_true(rec%store_bytes() == plan%lane_store_bytes(), 'the part''s record carries its store')
        call assert_true(rec%store_bytes() >= plan%store .and. rec%store_bytes() < STORE, 'the grant and its share of the room')
        call assert_true(index(plan%describe(), 'particle store') > 0, 'the plan''s line names the store: '//plan%describe())
        call rec%kill
        ! four lanes hold every particle of their parts
        call plan%new(allowed, 4, part, part, master, 1.0, 1.0, 1000, .false.)
        call assert_true(plan%fits() .and. plan%store_whole(), 'four lanes keep every particle')
        call assert_true(plan%store == STORE, 'each store is the whole one')
        ! their team of 24 has a batch of 1000: 21 GB a lane without its store
        bare = plan%charged - plan%store
        ! an admission keeps the lanes: (100 - 4) / 4 = 24 GB a lane, 3 GB of it the store
        n = plan%admit(100_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(4, n, '100 GB of headroom admits the four lanes with smaller stores')
        call assert_true(plan%store == 24_int64 * GB - bare, 'each store is what a lane''s even share leaves')
        call plan%allocation(rec)
        call assert_true(rec%store_bytes() == plan%store, 'and the record carries no more than the store')
        call rec%kill
        n = plan%admit(4_int64 * GB + 4_int64 * bare, part, part, master, 1.0, 1.0)
        call assert_int(4, n, 'a headroom of the bare charges admits the four lanes')
        call assert_true(plan%store == 0_int64, 'with empty stores')
        n = plan%admit(4_int64 * GB + 4_int64 * bare - 1_int64, part, part, master, 1.0, 1.0)
        call assert_int(3, n, 'one byte less admits three')
        n = plan%admit(10_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(0, n, 'a headroom below one bare part admits none')
        call assert_true(index(plan%why_not(), 'no lane fits the headroom of 10.0 GB') > 0 .and. &
            &index(plan%why_not(), 'charged 21.0 GB') > 0, 'and says what one lane was charged: '//plan%why_not())
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
    end subroutine test_particle_store

    ! A pass's store takes what its process's share has beyond the pass. A planned part's takes what its record grants
    ! when its demand is as planned, less by what its demand has grown, never more than the grant and never below zero;
    ! on shared memory its charge has the cache limit of its record, not the cap of its device demand
    subroutine test_store_budget()
        use simple_gpu_budget, only: gpu_cache_cap
        integer(int64), parameter :: STORE = 30_int64 * GB
        type(resource_plan)     :: plan
        type(allowance)         :: allowed
        type(demand)            :: part, master
        type(allocation_record) :: rec
        integer(int64)          :: real_charge, grown, dev, cap
        write(*,'(A)') 'test_store_budget'
        call assert_true(ptcl_store_budget(10_int64 * GB, 3_int64 * GB) == 7_int64 * GB, 'no plan: the share less the pass')
        call assert_true(ptcl_store_budget(3_int64 * GB, 10_int64 * GB) == 0_int64, 'no plan: nothing where the pass has it all')
        ! eleven lanes on the host, their stores a part of the particles
        call make_case(96, 256_int64 * GB, 0_int64, 0, 0_int64, .false., 0, -1, allowed, part, master)
        call part%add_host('particle store', STORE, DEMAND_SPARE)
        call plan_most(plan, allowed, part, master, .false.)
        call plan%allocation(rec)
        real_charge = part_charge_bytes(part, plan%batch, plan%team, 1.0, .false.)
        call assert_true(rec%store_bytes() > 0_int64 .and. rec%store_bytes() < STORE, 'the plan grants a part of the store')
        call assert_true(ptcl_store_budget(rec%host_bytes(), 0_int64, rec, real_charge) == rec%store_bytes(), &
            &'a part whose demand is the plan''s takes the store of its record')
        grown = rec%store_bytes() / 4_int64
        call assert_true(ptcl_store_budget(rec%host_bytes(), 0_int64, rec, real_charge + grown) == rec%store_bytes() - grown, &
            &'a demand that has grown leaves the store that much less')
        call assert_true(ptcl_store_budget(rec%host_bytes(), 0_int64, rec, real_charge - GB) == rec%store_bytes(), &
            &'a smaller demand gives it no more than its grant')
        call assert_true(ptcl_store_budget(rec%host_bytes(), real_charge + grown, rec, real_charge) == rec%store_bytes() - grown, &
            &'and so do the bytes its pass needs above its charge')
        call assert_true(ptcl_store_budget(rec%host_bytes(), 0_int64, rec, rec%host_bytes() + GB) == 0_int64, &
            &'a demand above the share leaves no store')
        call rec%kill
        call plan%kill
        call allowed%kill
        call part%kill
        call master%kill
        ! five GPU lanes on 64 GB of shared memory: the plan charges a lane's cache at a part of its cap
        call make_case(30, 64_int64 * GB, 0_int64, 1, 64_int64 * GB, .true., 0, -1, allowed, part, master)
        call part%add_device('work', 8_int64 * GB, DEMAND_FIXED)
        call part%add_host('particle store', STORE, DEMAND_SPARE)
        call plan_most(plan, allowed, part, master, .true.)
        call assert_true(plan%fits() .and. plan%gpu_lanes() > 0, 'shared memory: GPU lanes fit')
        call plan%allocation(rec)
        dev = part%device_bytes(plan%batch)
        cap = gpu_cache_cap(dev)
        write(*,'(A,3(1X,F0.2))') '    shared memory: cache cap, cache of the record, store of the record (GB)', &
            &real(cap) / 1.e9, real(rec%cache_bytes()) / 1.e9, real(rec%store_bytes()) / 1.e9
        call assert_true(part_charge_bytes(part, plan%batch, plan%team, 1.0, .true.) == &
            &part%host_bytes(plan%batch, plan%team) - STORE + dev + cap, 'shared memory: a charge has the cache at its cap')
        call assert_true(part_charge_bytes(part, plan%batch, plan%team, 1.0, .true., cap / 2_int64) == &
            &part%host_bytes(plan%batch, plan%team) - STORE + dev + cap / 2_int64, 'or at the limit it is given')
        call assert_true(part_charge_bytes(part, plan%batch, plan%team, 1.0, .true., 0_int64) == &
            &part_charge_bytes(part, plan%batch, plan%team, 1.0, .true.), 'a limit of zero is none')
        call assert_true(part_charge_bytes(part, plan%batch, plan%team, 1.0, .false., cap / 2_int64) == &
            &part%host_bytes(plan%batch, plan%team) - STORE, 'a device of its own memory charges the host none of it')
        call assert_true(rec%store_bytes() > 0_int64 .and. rec%cache_bytes() == cap, &
            &'shared memory: a store is granted beside a cache that is whole')
        real_charge = part_charge_bytes(part, plan%batch, plan%team, 1.0, .true., rec%cache_bytes())
        call assert_true(ptcl_store_budget(rec%host_bytes(), 0_int64, rec, real_charge) == rec%store_bytes(), &
            &'shared memory: a part whose demand is the plan''s takes the store of its record')
        ! a record whose cache is half the cap: the charge at the cap would take that half off its store
        grown = rec%store_bytes()
        call rec%kill
        call rec%new(.true., plan%team, real_charge - cap / 2_int64 + grown, grown, plan%device_share, cap / 2_int64, 1, plan%batch)
        real_charge = part_charge_bytes(part, plan%batch, plan%team, 1.0, .true., rec%cache_bytes())
        call assert_true(ptcl_store_budget(rec%host_bytes(), 0_int64, rec, real_charge) == grown, &
            &'shared memory: a part charged the cache of its record keeps its store')
        call assert_true(ptcl_store_budget(rec%host_bytes(), 0_int64, rec, part_charge_bytes(part, plan%batch, plan%team, &
            &1.0, .true.)) == grown - cap / 2_int64, 'which a charge at the cap would cut')
        call rec%kill
        call plan%kill
        call allowed%kill
        call part%kill
        call master%kill
    end subroutine test_store_budget

    ! A refine3D plan counts the selected particles, not the records, and no count of them refuses it: a workstation
    ! that holds every particle of 16,832 selected ones plans the same lanes for two million, their stores holding a
    ! part of them
    subroutine test_planned_particle_counts()
        use simple_parameters,      only: parameters
        use simple_refine3D_demand, only: plan_allowed
        integer,           parameter   :: NRECORDS = 2000000, NSELECTED = 16832
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: few, many
        integer(int64)      :: per_ptcl
        write(*,'(A)') 'test_planned_particle_counts'
        allocate(params)
        params%nptcls        = NRECORDS
        params%nspace        = 5000
        params%box           = 300
        params%smpd          = 1.035
        params%box_crop      = 160
        params%box_croppd    = 320
        params%smpd_crop     = 1.940625
        params%pftsz         = 132
        params%kfromto       = [2,78]
        params%msk_crop      = 41.2
        params%trs           = 8.
        params%shift_sigma   = 3.
        params%fromp         = 1
        params%top           = params%nptcls
        params%pgrp          = 'c1'
        params%refine        = 'prob_neigh'
        params%mlx           = 'no'
        params%l_nthr_absent = .true.
        call described%new_described(112, 256_int64 * GB, 0_int64, 0, 0_int64, .false.)
        call allowed%new(described, 0, -1)
        call plan_allowed(params, allowed, 2_int64 * GB, NSELECTED, .false., .false., few)
        write(*,'(A)') 'selected of two million records '//few%describe()
        call assert_true(few%fits() .and. few%store_whole(), 'the selected particles of a large project are all kept')
        call assert_true(few%store < GB, 'in a store of their size, not of the records''')
        call plan_allowed(params, allowed, 2_int64 * GB, NRECORDS, .false., .false., many)
        write(*,'(A)') 'two million selected            '//many%describe()//' '//many%why_not()
        call assert_true(many%fits(), 'two million selected particles have a plan')
        call assert_int(few%lanes(), many%lanes(), 'of the same lanes')
        call assert_false(many%store_whole(), 'whose stores hold a part of them')
        ! what a lane still holds for each particle of its part: its records, no image
        per_ptcl = ((many%charged - many%store) - (few%charged - few%store)) / &
            &int((NRECORDS - NSELECTED) / many%lanes(), int64)
        write(*,'(A,I0)') '    charged bytes a particle beside the store: ', per_ptcl
        call assert_true(per_ptcl >= 0_int64 .and. per_ptcl < 1024_int64, &
            &'and a lane''s charge without its store grows by less than a kilobyte a particle')
        call assert_true(many%charged_master + int(many%lanes(), int64) * many%charged <= allowed%host_bytes(), &
            &'within the headroom')
        ! a lane's process holds the project: the same selected particles of a project of their own size charge it less
        call many%kill
        params%nptcls = NSELECTED
        params%top    = NSELECTED
        call plan_allowed(params, allowed, 2_int64 * GB, NSELECTED, .false., .false., many)
        call assert_int(few%lanes(), many%lanes(), 'a project of the selected particles alone has the same lanes')
        call assert_true((few%charged - few%store) - (many%charged - many%store) >= &
            &lane_held_bytes(NRECORDS, .false., .false.) - lane_held_bytes(NSELECTED, .false., .false.), &
            &'and a lane is charged the records of two million less')
        call assert_true(many%charged - many%store >= lane_held_bytes(NSELECTED, .false., .false.), &
            &'a lane''s charge has what its process holds at a pass''s start')
        call few%kill
        call many%kill
        call allowed%kill
        call described%kill
        deallocate(params)
    end subroutine test_planned_particle_counts

    ! the room of a shared exchange beside the admitted lanes and the master: the carrier is shared memory for a
    ! backing that fits it exactly and files for one byte more, without lanes or without repetition; held, it comes
    ! off the lanes' shares, never off a lane, and a backing held instead of it takes its place
    subroutine test_exchange_room()
        type(resource_plan) :: plan
        type(allowance)     :: allowed
        type(demand)        :: part, master
        integer(int64)      :: room, share, expected
        write(*,'(A)') 'test_exchange_room'
        call make_case(96, 256_int64 * GB, 0_int64, 0, 0_int64, .false., 0, -1, allowed, part, master)
        call plan_most(plan, allowed, part, master, .false.)
        room     = plan%exchange_room()
        expected = plan%headroom - plan%charged_master - int(plan%admitted(), int64) * plan%charged
        call assert_true(room == expected .and. room > 0_int64, 'the room is what the admitted lanes and the master leave')
        call assert_true(exchange_in_memory(room, room, .true., .true.), 'a backing of exactly the room is shared')
        call assert_false(exchange_in_memory(room + 1_int64, room, .true., .true.), 'one byte more is on files')
        call assert_false(exchange_in_memory(room, room, .false., .true.), 'and so is any without resident lanes')
        call assert_false(exchange_in_memory(room, room, .true., .false.), 'or without a repeated operation')
        call assert_false(exchange_in_memory(0_int64, room, .true., .true.), 'or of no bytes')
        share = plan%lane_host_bytes()
        call assert_false(plan%hold_exchange(room + 1_int64), 'the plan holds no backing beyond its room')
        call assert_true(plan%hold_exchange(room / 2_int64), 'and holds one of half of it')
        call assert_true(plan%lane_host_bytes() == plan%charged + (room - room / 2_int64) / 11_int64,&
            &'off an even part of each lane''s share')
        call assert_true(plan%exchange_room() == room, 'the room is the same for the backing that replaces it')
        call assert_true(plan%hold_exchange(room / 2_int64), 'the same backing held again')
        call assert_true(plan%lane_host_bytes() == plan%charged + (room - room / 2_int64) / 11_int64,&
            &'is charged once')
        call assert_true(plan%hold_exchange(room), 'a backing of the whole room takes its place')
        call assert_true(plan%lane_host_bytes() == plan%charged,&
            &'and its share alone')
        call assert_true(plan%hold_exchange(0_int64), 'none held')
        call assert_true(plan%lane_host_bytes() == share, 'gives the lanes their shares back')
        call assert_true(plan%hold_exchange(room), 'a backing held again')
        call assert_int(11, plan%lanes(), 'every lane stays')
        call assert_true(plan%lane_host_bytes() >= plan%charged, 'with at least its charged estimate')
        call assert_true(index(plan%describe(), 'in shared memory') > 0, 'the plan says it holds the exchange')
        ! 100 GB left: four lanes of 20.4 GB and the master of 4 GB, so the lanes that are gone make no room
        call assert_int(4, plan%admit(100_int64 * GB, part, part, master, 1.0, 1.0), 'a smaller headroom admits four lanes')
        expected = 100_int64 * GB - plan%charged_master - 4_int64 * plan%charged
        call assert_true(plan%exchange_room() == expected, 'the room is that of the headroom now')
        call assert_false(plan%hold_exchange(expected + GB), 'which holds no backing beyond it')
        call assert_true(plan%hold_exchange(expected), 'but one of its size')
        call assert_int(4, plan%admit(87_int64 * GB, part, part, master, 1.0, 1.0), 'four lanes under tighter headroom')
        call assert_true(plan%hold_exchange(1400000000_int64), 'the exchange takes the remaining 1.4 GB')
        call assert_true(plan%lane_host_bytes() == 20400000000_int64, 'four shares and the exchange fit beside the master')
        call assert_true(plan%hold_exchange(0_int64), 'release that backing')
        call assert_true(plan%lane_host_bytes() == 20750000000_int64, 'only the four admitted lanes share the room')
        ! Of the 87 GB, 1 GB is the waiting pool's credit. The inactive lanes may hold it all.
        call assert_int(4, plan%admit(87_int64 * GB, part, part, master, 1.0, 1.0, waiting=GB), 'four lanes still fit')
        call assert_true(plan%exchange_room() == 400000000_int64, 'idle worker memory cannot fund the exchange')
        call assert_true(plan%lane_host_bytes() == 20500000000_int64, 'idle worker memory cannot fund the parts')
        call assert_false(plan%hold_exchange(1400000000_int64), 'the previously fitting backing is refused')
        call assert_int(3, plan%admit(87_int64 * GB, part, part, master, 1.0, 1.0, waiting=2_int64 * GB), &
            &'a larger idle pool costs one lane')
        call assert_true(plan%exchange_room() == 19800000000_int64, 'the credit comes off once across all candidates')
        call assert_int(0, plan%admit(25_int64 * GB, part, part, master, 1.0, 1.0, waiting=GB), &
            &'one part cannot use the waiting pool credit')
        call assert_true(plan%headroom_bytes() == 24_int64 * GB, 'a refusal reports the headroom that was tested')
        call assert_true(plan%exchange_room() == 0_int64, 'has no room')
        call assert_true(plan%lane_host_bytes() == 0_int64, 'no lane gets a share')
        call assert_int(11, plan%admit(256_int64 * GB, part, part, master, 1.0, 1.0, waiting=GB), 'all lanes fit again')
        call assert_true(plan%lane_host_bytes() == 22909090909_int64, 'shares recover with headroom')
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
    end subroutine test_exchange_room

    ! The PCG's setup on limits it cannot read and on sizes its byte counter cannot hold: a device and a largest
    ! buffer that are not reported refuse nothing, and a padded box whose working set overflows is refused before
    ! the count wraps
    subroutine test_pcg_fit_limits()
        use simple_rec_device_factory, only: plan_rec_fft
        use simple_gpu_budget,         only: gpu_budget
        use simple_compute_route,      only: compute_route
        type(gpu_budget)    :: budget
        type(compute_route) :: route
        integer(int64)      :: cache
        write(*,'(A)') 'test_pcg_fit_limits'
        call budget%new(-1_int64, -1_int64, 1, .true.)
        call route%new('yes', .true.)
        call route%look(.true., .true., .true., '')
        call plan_rec_fft(320, budget, route, cache)
        call assert_true(route%on_gpu(), 'unknown device memory and largest buffer: the PCG is not refused')
        call route%new('yes', .true.)
        call route%look(.true., .true., .true., '')
        call plan_rec_fft(2097152, budget, route, cache)
        call assert_false(route%on_gpu(), 'a padded box whose working set overflows the counter is refused')
        call assert_true(index(route%why(), 'byte counter') > 0, 'and says why: '//route%why())
        call route%kill
        call budget%kill
    end subroutine test_pcg_fit_limits

    ! The reprojection model's cube on the card at two boxes (strep's 88 and bgal's 162, padded twice): its bytes in
    ! closed form (volume, pad and shifts, FFT and its scratch, gathers, packing and selectors), and the fit
    ! one byte below, at and above the room and the largest buffer; unknown limits refuse nothing, a side beyond the
    ! counter is refused
    subroutine test_model_cube_fit()
        use simple_projector_device, only: projector_volume_bytes, projector_volume_fit, PROJ_FIT_OK, PROJ_FIT_ROOM, &
            &PROJ_FIT_BUFFER, PROJ_FIT_COUNTER
        use simple_defs,             only: KBWINSZ
        integer,        parameter :: BOXES(2) = [88, 162]
        integer(int64), parameter :: BYTES(2) = [818301440_int64, 5016978560_int64]
        integer(int64), parameter :: CUBE(2)  = [47437928_int64, 284890312_int64]
        ! M5 Ultra allocator peaks for the earlier half-spectrum model build and projection
        integer,        parameter :: MEASURED_BOXES(6) = [88, 100, 108, 120, 128, 160]
        integer(int64), parameter :: MEASURED(6) = [481368096_int64, 702618304_int64, 882564224_int64, 1206247200_int64, &
            &1460871436_int64, 2836146444_int64]
        integer(int64)   :: need
        integer          :: i, n, status
        character(len=8) :: tag
        write(*,'(A)') 'test_model_cube_fit'
        do i = 1, size(MEASURED_BOXES)
            n = MEASURED_BOXES(i)
            write(tag,'(I0)') n
            call assert_true(MEASURED(i) <= projector_volume_bytes(n, 2*n, KBWINSZ), 'box '//trim(tag)//&
                &': the measured peak of a model is within the cube''s working set')
        end do
        do i = 1, 2
            n = BOXES(i)
            write(tag,'(I0)') n
            call assert_true(projector_volume_bytes(n, 2*n, KBWINSZ) == BYTES(i), 'box '//trim(tag)//': the cube''s working set')
            call projector_volume_fit(n, 2*n, KBWINSZ, BYTES(i), CUBE(i), status, need)
            call assert_true(status == PROJ_FIT_OK .and. need == BYTES(i), 'box '//trim(tag)//': fits at the room and the buffer exactly')
            call projector_volume_fit(n, 2*n, KBWINSZ, BYTES(i) - 1_int64, CUBE(i), status, need)
            call assert_true(status == PROJ_FIT_ROOM, 'box '//trim(tag)//': a byte less room is refused')
            call projector_volume_fit(n, 2*n, KBWINSZ, BYTES(i) + 1_int64, CUBE(i), status, need)
            call assert_true(status == PROJ_FIT_OK, 'box '//trim(tag)//': a byte more room fits')
            call projector_volume_fit(n, 2*n, KBWINSZ, BYTES(i), CUBE(i) - 1_int64, status, need)
            call assert_true(status == PROJ_FIT_BUFFER, 'box '//trim(tag)//': a buffer a byte short of the cube is refused')
            call projector_volume_fit(n, 2*n, KBWINSZ, BYTES(i), CUBE(i) + 1_int64, status, need)
            call assert_true(status == PROJ_FIT_OK, 'box '//trim(tag)//': a byte more buffer fits')
            call projector_volume_fit(n, 2*n, KBWINSZ, -1_int64, -1_int64, status, need)
            call assert_true(status == PROJ_FIT_OK, 'box '//trim(tag)//': unknown limits refuse nothing')
        end do
        call projector_volume_fit(400000, 800000, KBWINSZ, -1_int64, -1_int64, status, need)
        call assert_true(status == PROJ_FIT_COUNTER .and. need == 0_int64, 'a side beyond the byte counter is refused')
    end subroutine test_model_cube_fit

    ! The nonuniform filter's bank on the card at the same two boxes with nine labels: its bytes in closed form (four
    ! volumes a label, fourteen working volumes), the fit one byte below, at and above the room and the largest buffer
    ! (one complex half spectrum); unknown limits refuse nothing, a side beyond the counter is refused
    subroutine test_nu_bank_fit()
        use simple_nu_filter_device, only: nu_filter_device_bytes, nu_filter_device_fit, NU_FIT_OK, NU_FIT_ROOM, &
            &NU_FIT_BUFFER, NU_FIT_COUNTER, NU_DEVICE_LABELS
        integer,        parameter :: BOXES(2) = [88, 162]
        integer(int64), parameter :: BYTES(2) = [136294400_int64, 850305600_int64]
        integer(int64), parameter :: SPEC(2)  = [2787840_int64, 17216064_int64]
        integer(int64)   :: need
        integer          :: i, n, status
        character(len=8) :: tag
        write(*,'(A)') 'test_nu_bank_fit'
        call assert_int(9, NU_DEVICE_LABELS, 'a bank holds the eight rungs and the auxiliary pair')
        do i = 1, 2
            n = BOXES(i)
            write(tag,'(I0)') n
            call assert_true(nu_filter_device_bytes(n, NU_DEVICE_LABELS) == BYTES(i), 'box '//trim(tag)//': the bank''s bytes')
            call nu_filter_device_fit(n, NU_DEVICE_LABELS, BYTES(i), SPEC(i), status, need)
            call assert_true(status == NU_FIT_OK .and. need == BYTES(i), 'box '//trim(tag)//': fits at the room and the buffer exactly')
            call nu_filter_device_fit(n, NU_DEVICE_LABELS, BYTES(i) - 1_int64, SPEC(i), status, need)
            call assert_true(status == NU_FIT_ROOM, 'box '//trim(tag)//': a byte less room is refused')
            call nu_filter_device_fit(n, NU_DEVICE_LABELS, BYTES(i) + 1_int64, SPEC(i), status, need)
            call assert_true(status == NU_FIT_OK, 'box '//trim(tag)//': a byte more room fits')
            call nu_filter_device_fit(n, NU_DEVICE_LABELS, BYTES(i), SPEC(i) - 1_int64, status, need)
            call assert_true(status == NU_FIT_BUFFER, 'box '//trim(tag)//': a buffer a byte short of the spectrum is refused')
            call nu_filter_device_fit(n, NU_DEVICE_LABELS, BYTES(i), SPEC(i) + 1_int64, status, need)
            call assert_true(status == NU_FIT_OK, 'box '//trim(tag)//': a byte more buffer fits')
            call nu_filter_device_fit(n, NU_DEVICE_LABELS, -1_int64, -1_int64, status, need)
            call assert_true(status == NU_FIT_OK, 'box '//trim(tag)//': unknown limits refuse nothing')
        end do
        call nu_filter_device_fit(200000, NU_DEVICE_LABELS, -1_int64, -1_int64, status, need)
        call assert_true(status == NU_FIT_COUNTER .and. need == 0_int64, 'a side beyond the byte counter is refused')
    end subroutine test_nu_bank_fit

    ! solve3D's children at a box of 240 on the 112-processor workstation with a card of 8 GiB: the native final's
    ! PCG needs 13.18 GiB (128 bytes a voxel of the twice padded box) against the 7 GiB the master has alone, so it
    ! solves on the host under any key: the plan of mlx=yes is mlx=auto's, its parts on the GPU
    subroutine test_children_pcg_card()
        use simple_parameters,      only: parameters
        use simple_refine3D_demand, only: plan_allowed
        use simple_rec_device,      only: rec_device_peak_bytes
        use simple_gpu_budget,      only: gpu_runtime_reserve
        integer(int64),    parameter   :: CARD = 8589934592_int64
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: plan
        character(len=:), allocatable :: plan_auto
        write(*,'(A)') 'test_children_pcg_card'
        call assert_true(rec_device_peak_bytes(480) == 14155776000_int64, 'the PCG at a padded box of 480: 13.18 GiB')
        call assert_true(rec_device_peak_bytes(480) > CARD - gpu_runtime_reserve(.false.), 'more than one lane''s 7 GiB')
        allocate(params)
        params%nptcls        = 150000
        params%box           = 240
        params%smpd          = 1.3
        params%box_crop      = 240
        params%smpd_crop     = 1.3
        params%pgrp          = 'c1'
        params%l_nthr_absent = .true.
        call described%new_described(112, 256_int64 * GB, 0_int64, 1, CARD, .false.)
        call allowed%new(described, 0, -1)
        params%mlx = 'auto'
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .true., .false., plan, described%gpu_why_not())
        call assert_true(plan%fits(), 'mlx=auto: the children plan beside a master on the host: '//plan%why_not())
        call assert_true(plan%gpu_lanes() >= 1 .and. plan%gpu_lanes() == plan%lanes(), 'mlx=auto: every lane is on the GPU')
        plan_auto = plan%describe()
        call plan%kill
        params%mlx = 'yes'
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .true., .false., plan, described%gpu_why_not())
        if( plan%fits() ) write(*,'(A)') 'children on 8 GiB '//plan%describe()
        call assert_true(plan%fits(), 'mlx=yes: a card whose share cannot hold the PCG still plans: '//plan%why_not())
        call assert_char(plan_auto, plan%describe(), 'mlx=yes: the plan of mlx=auto, the master charged its host PCG')
        call plan%kill
        call allowed%kill
        call described%kill
    end subroutine test_children_pcg_card

    ! the same children at a box and crop of 384 and the full band on a card of 96 GiB: the insertion's lattice at the
    ! full band exceeds the work share capped at 4 GiB, so the plan is refused
    subroutine test_children_insert_band()
        use simple_parameters,        only: parameters
        use simple_refine3D_demand,   only: plan_allowed
        use simple_rec_insert_device, only: rec_insert_work_bytes
        use simple_gpu_budget,        only: gpu_budget
        integer(int64),    parameter   :: CARD = 103079215104_int64
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: plan
        type(gpu_budget)    :: budget
        write(*,'(A)') 'test_children_insert_band'
        allocate(params)
        params%nptcls        = 150000
        params%box           = 384
        params%smpd          = 1.0
        params%box_crop      = 384
        params%smpd_crop     = 1.0
        params%pgrp          = 'c1'
        params%mlx           = 'yes'
        params%l_nthr_absent = .true.
        call described%new_described(112, 256_int64 * GB, 0_int64, 1, CARD, .false.)
        call allowed%new(described, 0, -1)
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .true., .false., plan, described%gpu_why_not())
        if( plan%fits() )then
            write(*,'(A)') 'children at 384 '//plan%describe()
            call budget%new(CARD, -1_int64, plan%gpu_lanes(), .false.)
            call assert_true(budget%work_bytes() >= rec_insert_work_bytes(params%box), &
                &'a planned part''s work share holds the insertion at the full band')
            call budget%kill
        endif
        call assert_false(plan%fits(), 'mlx=yes: an insertion beyond the work share at the full band gets no plan')
        params%box_crop  = 128
        params%smpd_crop = 3.0
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .true., .false., plan)
        call assert_true(plan%fits() .and. plan%on_gpu(), 'mlx=yes: the 128 crop of the same stack fits on the GPU')
        params%mlx = 'auto'
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .true., .false., plan)
        call assert_true(plan%fits() .and. plan%on_gpu(), 'mlx=auto: the crop keeps GPU insertion')
        call plan%kill
        call allowed%kill
        call described%kill
        ! At native sampling even the two 384-cubed solutions and assembly work
        ! exceed the available memory. The same stack is usable at 128 on the CPU.
        call described%new_described(8, 16_int64 * GB, 0_int64, 0, 0_int64, .false.)
        call allowed%new(described, 0, -1)
        params%mlx = 'no'
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .true., .false., plan)
        call assert_true(plan%fits(), 'the cropped CPU reconstruction fits in 16 GB')
        params%box_crop  = params%box
        params%smpd_crop = params%smpd
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .true., .false., plan)
        call assert_false(plan%fits(), 'the native CPU reconstruction still exceeds 16 GB')
        call plan%kill
        call allowed%kill
        call described%kill
    end subroutine test_children_insert_band

    ! Lanes whose parts are passes, on unified memory: 20.5 GB of host, 1 GB of device and 1 GB of cache each beside a
    ! master of 4 GB, 20 GB of device and 10 GB of spare cache. Between their parts they hold nothing, so the master's
    ! device steps count beside no lane; and a lane is kept with a smaller cache, down to the floor at an admission and
    ! to the part of it the caller names at the plan
    subroutine test_admission_released()
        use simple_gpu_budget, only: gpu_cache_cap
        integer(int64), parameter :: BARE = 21500000000_int64, MASTER_HOST = 4000000000_int64
        type(resource_plan)     :: plan
        type(allowance)         :: allowed
        type(demand)            :: part, master
        type(allocation_record) :: rec
        integer(int64)          :: floor_bytes, room
        integer                 :: n
        write(*,'(A)') 'test_admission_released'
        floor_bytes = gpu_cache_cap(0_int64)
        call make_case(30, 103079215104_int64, 0_int64, 1, 77800000000_int64, .true., 0, -1, allowed, part, master)
        call master%add_device('PCG device', 20_int64 * GB, DEMAND_FIXED)
        call master%add_device('PCG MLX cache', 10_int64 * GB, DEMAND_SPARE)
        call plan_most(plan, allowed, part, master, .true.)
        call assert_int(3, plan%lanes(), 'the M5 plans three lanes')
        ! the master's device steps beside lanes that hold nothing meanwhile
        n = plan%admit(49_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(1, n, 'lanes that keep their host bytes: 49 GB admits one beside the master''s device work')
        n = plan%admit(49_int64 * GB, part, part, master, 1.0, 1.0, released=.true.)
        call assert_int(2, n, 'lanes that give them back: 49 GB admits two, the master and both whole')
        call assert_true(plan%master_cache_bytes() == 10_int64 * GB, 'and the master''s cache is whole')
        n = plan%admit(49_int64 * GB - 1_int64, part, part, master, 1.0, 1.0, released=.true.)
        call assert_int(1, n, 'a byte less admits one')
        n = plan%admit(30_int64 * GB, part, part, master, 1.0, 1.0, released=.true.)
        call assert_int(1, n, '30 GB admits one lane')
        call assert_true(plan%master_cache_bytes() == 6_int64 * GB, 'and leaves the master 6 GB of cache beside its device work')
        ! a lane kept with a smaller cache at an admission
        n = plan%admit(70_int64 * GB, part, part, master, 1.0, 1.0, released=.true.)
        call assert_int(2, n, 'whole caches: 70 GB admits two of the three lanes')
        n = plan%admit(70_int64 * GB, part, part, master, 1.0, 1.0, cache_least=0., released=.true.)
        call assert_int(3, n, 'caches at what the room leaves: 70 GB admits the three')
        call plan%allocation(rec)
        call assert_true(rec%cache_bytes() == GB / 2_int64, 'each with half a GB of cache')
        call assert_true(plan%charged_master + 3_int64 * plan%charged == 70_int64 * GB, 'the charges are the headroom')
        room = MASTER_HOST + 3_int64 * (BARE + floor_bytes)
        n = plan%admit(room, part, part, master, 1.0, 1.0, cache_least=0., released=.true.)
        call assert_int(3, n, 'the three lanes are kept down to the cache''s floor')
        call plan%allocation(rec)
        call assert_true(rec%cache_bytes() == floor_bytes, 'each cache at its floor')
        n = plan%admit(room - 1_int64, part, part, master, 1.0, 1.0, cache_least=0., released=.true.)
        call assert_int(2, n, 'a byte less admits two')
        call plan%allocation(rec)
        call assert_true(rec%cache_bytes() == GB, 'whose caches are whole again')
        call rec%kill
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
        ! at the plan: three lanes miss a headroom half a GB short of their whole caches, and fit with the part of
        ! them the caller allows
        call make_case(30, 100_int64 * GB, 19_int64 * GB, 1, 77800000000_int64, .true., 0, -1, allowed, part, master)
        room = allowed%host_bytes()
        call assert_true(room < MASTER_HOST + 3_int64 * (BARE + GB) .and. room >= MASTER_HOST + 3_int64 * (BARE + GB / 2_int64), &
            &'the headroom is between three lanes with half and with whole caches')
        call plan%new(allowed, 3, part, part, master, 1.0, 1.0, 1000, .true.)
        call assert_false(plan%fits(), 'three lanes with whole caches do not fit')
        call plan%new(allowed, 3, part, part, master, 1.0, 1.0, 1000, .true., cache_least=0.5)
        call assert_true(plan%fits(), 'with at least half of each cache they do')
        call assert_true(plan%cache_limit == (room - MASTER_HOST) / 3_int64 - BARE, 'each cache is what the room leaves')
        call assert_true(plan%cache_limit >= GB / 2_int64 .and. plan%cache_limit < GB, 'between half and whole')
        call plan%new(allowed, 3, part, part, master, 1.0, 1.0, 1000, .true., cache_least=0.9)
        call assert_false(plan%fits(), 'with nine tenths of each cache they do not')
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
    end subroutine test_admission_released

    ! On unified memory the master's device work is host memory, taken in turn with the lanes': 4 GB of host and 20 GB of
    ! device beside lanes of 20.5 GB of host and 2 GB of device. 60 GB of headroom admits one lane (44.5 GB), not two
    ! (65 GB); 44.5 GB exactly admits one, a byte less none. A spare 10 GB of cache takes what is left and refuses no
    ! lane: nothing at 44.5 GB, 5.5 GB at 50 GB, all of it beside three lanes (85.5 GB) at 100 GB. A master with less
    ! device work than its lanes is charged none; a device with its own memory sets the master no limit
    subroutine test_admission_master_device()
        integer(int64), parameter :: ONE_LANE = 44500000000_int64
        type(resource_plan) :: plan
        type(allowance)     :: allowed
        type(demand)        :: part, master
        integer             :: n
        write(*,'(A)') 'test_admission_master_device'
        call make_case(30, 103079215104_int64, 0_int64, 1, 77800000000_int64, .true., 0, -1, allowed, part, master)
        call master%add_device('PCG device', 20_int64 * GB, DEMAND_FIXED)
        call plan_most(plan, allowed, part, master, .true.)
        call assert_true(plan%fits(), 'the M5 plans with the master''s device work')
        n = plan%admit(60_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(1, n, '60 GB of headroom admits one lane beside the master')
        n = plan%admit(ONE_LANE, part, part, master, 1.0, 1.0)
        call assert_int(1, n, 'the master and one lane fit 44.5 GB exactly')
        n = plan%admit(ONE_LANE - 1_int64, part, part, master, 1.0, 1.0)
        call assert_int(0, n, 'a byte less admits none')
        call assert_true(master%spare_bytes() == 0_int64, 'a fixed device term is not spare')
        call master%add_device('PCG MLX cache', 10_int64 * GB, DEMAND_SPARE)
        call assert_true(master%device_bytes(0) == 30_int64 * GB, 'the record holds the spare cache in full')
        call assert_true(master%spare_bytes() == 10_int64 * GB, 'the cache is spare')
        call plan_most(plan, allowed, part, master, .true.)
        n = plan%admit(ONE_LANE, part, part, master, 1.0, 1.0)
        call assert_int(1, n, 'the cache takes no lane')
        call assert_true(plan%master_cache_bytes() == 0_int64, 'and none is left for it')
        n = plan%admit(50_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(1, n, '50 GB admits one lane')
        call assert_true(plan%master_cache_bytes() == 5500000000_int64, 'and leaves 5.5 GB of cache')
        n = plan%admit(100_int64 * GB, part, part, master, 1.0, 1.0)
        call assert_int(3, n, '100 GB admits three lanes')
        call assert_true(plan%master_cache_bytes() == 10_int64 * GB, 'and the whole cache')
        call plan_most(plan, allowed, part, master, .true.)
        call assert_shares_fit(plan, allowed, 'the M5 with the master''s device work')
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
        ! 1 GB of device work beside three lanes of 2 GB
        call make_case(30, 103079215104_int64, 0_int64, 1, 77800000000_int64, .true., 0, -1, allowed, part, master)
        call master%add_device('PCG device', GB, DEMAND_FIXED)
        call plan_most(plan, allowed, part, master, .true.)
        call assert_true(plan%charged_master == 4_int64 * GB, 'device work within the lanes'' adds nothing')
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
        call make_case(96, 256_int64 * GB, 0_int64, 1, 51324859187_int64, .false., 0, -1, allowed, part, master)
        call master%add_device('PCG MLX cache', 10_int64 * GB, DEMAND_SPARE)
        call plan_most(plan, allowed, part, master, .true.)
        call assert_true(plan%charged_master == 4_int64 * GB, 'a device with its own memory: the host bytes alone')
        call assert_true(plan%master_cache_bytes() == -1_int64, 'and no limit on the master''s cache')
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
    end subroutine test_admission_master_device

    ! The PCG's fit, one predicate for the planner and the device's setup: a share of the padded peak and the
    ! resident vectors fits with no cache, a byte less does not, a byte more leaves one byte of cache; the planner
    ! charges the master what the setup needs, the operators it may keep and the cache it may keep until released
    subroutine test_pcg_fit_agreement()
        use simple_parameters,         only: parameters
        use simple_refine3D_demand,    only: refine3D_master_demand
        use simple_rec_device,         only: rec_device_peak_bytes, rec_device_resident_bytes, rec_device_cache_bytes, &
            &rec_device_held_bytes
        use simple_rec_device_factory, only: plan_rec_fft
        use simple_gpu_budget,         only: gpu_budget, gpu_runtime_reserve
        use simple_compute_route,      only: compute_route
        integer,           parameter   :: PADDED = 320
        class(parameters), allocatable :: params
        type(demand)        :: master
        type(gpu_budget)    :: budget
        type(compute_route) :: route
        character(len=:), allocatable :: name
        integer(int64) :: need, cache, nbytes, pcg
        integer        :: i, delta
        logical        :: l_device
        write(*,'(A)') 'test_pcg_fit_agreement'
        need = rec_device_peak_bytes(PADDED) + rec_device_resident_bytes(PADDED)
        do delta = -1, 1
            call budget%new(need + int(delta, int64) + gpu_runtime_reserve(.false.), -1_int64, 1, .false.)
            call route%new('yes', .true.)
            call route%look(.true., .true., .true., '')
            call plan_rec_fft(PADDED, budget, route, cache)
            if( delta < 0 )then
                call assert_false(route%on_gpu(), 'the PCG does not fit a byte below its peak and resident vectors')
                call assert_false(route%refused(), 'and solves on the host under mlx=yes: '//route%why())
            else
                call assert_true(route%on_gpu(), 'the PCG fits its peak and resident vectors '//int2str(delta)//' byte(s) over')
                call assert_true(cache == int(delta, int64), 'and keeps the cache that is left: '//int2str(delta))
            endif
            call route%kill
            call budget%kill
        end do
        allocate(params)
        params%nptcls    = 16832
        params%nspace    = 5000
        params%box       = 300
        params%smpd      = 1.035
        params%box_crop  = PADDED / 2
        params%smpd_crop = 1.940625
        params%pftsz     = 132
        params%kfromto   = [2,78]
        params%pgrp      = 'c1'
        params%nstates   = 1
        call refine3D_master_demand(params, params%nptcls, .true., .false., .false., 0_int64, master)
        pcg = 0_int64
        do i = 1, master%nterms_held()
            call master%term(i, 1, 1, name, nbytes, l_device)
            if( l_device .and. index(name, 'PCG') == 1 ) pcg = pcg + nbytes
        end do
        need = need + rec_device_held_bytes(PADDED)
        call assert_true(pcg == need + rec_device_cache_bytes(PADDED), 'the planner charges the PCG its peak, resident '//&
            &'vectors, kept operators and kept cache: '//int2str(int(pcg/1000000_int64))//' MB against '//&
            &int2str(int((need + rec_device_cache_bytes(PADDED))/1000000_int64))//' MB')
        call master%kill
    end subroutine test_pcg_fit_agreement

    ! The PCG device's allowance against the library's allocator peaks measured on the M5 Ultra: the master's
    ! assembly at five boxes (the start-up reconstruction's and every iteration's alike) and a lane's assembly of one
    ! state with the nonuniform filter at three. With a state's operators kept the peak lies within the peak, the
    ! resident vectors and the kept operators; without them within the peak and the resident vectors. The allowance
    ! is 128 bytes a voxel of the twice padded box: without kept operators these peaks are 73 to 76, CUDA's up to 118
    subroutine test_pcg_measured_peaks()
        use simple_rec_device, only: rec_device_peak_bytes, rec_device_resident_bytes, rec_device_held_bytes
        integer,        parameter :: BOXES(5) = [88, 162, 256, 288, 364]
        integer(int64), parameter :: KEPT(5)     = [456655576_int64, 2836301096_int64, 10903095308_int64, &
            &15519156492_int64, 31316003692_int64]
        integer(int64), parameter :: STEPWISE(5) = [412582612_int64, 2562917668_int64, 9826207752_int64, &
            &13986351368_int64, 28222966632_int64]
        integer,        parameter :: LANE_BOXES(3) = [88, 128, 160]
        integer(int64), parameter :: LANE_KEPT(3)  = [532351624_int64, 1576012424_int64, 2732442904_int64]
        integer :: i, padded
        write(*,'(A)') 'test_pcg_measured_peaks'
        call assert_true(rec_device_peak_bytes(512) == 17179869184_int64, 'the allowance at a padded box of 512: 128 bytes a voxel')
        call assert_true(rec_device_resident_bytes(512) == 1075838976_int64, 'its resident vectors: 1.08 GB')
        call assert_true(rec_device_held_bytes(512) == 1547698176_int64, 'a state''s kept operators: 1.55 GB')
        do i = 1, size(BOXES)
            padded = 2 * BOXES(i)
            call assert_true(STEPWISE(i) <= rec_device_peak_bytes(padded) + rec_device_resident_bytes(padded), &
                &'box '//int2str(BOXES(i))//': the measured peak without kept operators is within its charge')
            call assert_true(KEPT(i) <= rec_device_peak_bytes(padded) + rec_device_resident_bytes(padded) + &
                &rec_device_held_bytes(padded), 'box '//int2str(BOXES(i))//': the measured peak with kept operators is within its charge')
        end do
        do i = 1, size(LANE_BOXES)
            padded = 2 * LANE_BOXES(i)
            call assert_true(real(LANE_KEPT(i)) <= 0.9 * real(rec_device_peak_bytes(padded) + rec_device_resident_bytes(padded) + &
                &rec_device_held_bytes(padded)), 'box '//int2str(LANE_BOXES(i))//': a lane''s measured peak with the filter '//&
                &'is within nine tenths of its charge')
        end do
    end subroutine test_pcg_measured_peaks

    ! The processes that solve a state each on one card at once, at a padded box of 512 (the solve needs 18255708160
    ! bytes of a share, with the operators kept 19803406336; a card of its own keeps 1 GiB a process): all three while
    ! each share keeps the operators; a byte less and two take the card, the third after them; in turn before the
    ! stepwise route; the stepwise route at once where no share keeps the operators; none where the solve fits no share
    subroutine test_sharers()
        use simple_rec_device_factory, only: rec_device_sharers
        integer(int64), parameter :: GIB1 = 1073741824_int64, SOLVE = 18255708160_int64, HOLD = 19803406336_int64
        integer(int64), parameter :: BANK = 3355443200_int64
        write(*,'(A)') 'test_sharers'
        call assert_int(3, rec_device_sharers(3_int64 * (HOLD + GIB1), -1_int64, .false., 512, BANK, 3), &
            &'three shares that keep the operators: three at once')
        call assert_int(2, rec_device_sharers(3_int64 * (HOLD + GIB1) - 3_int64, -1_int64, .false., 512, BANK, 3), &
            &'a byte short in each of three shares: two at once')
        call assert_int(2, rec_device_sharers(3_int64 * (SOLVE + GIB1), -1_int64, .false., 512, BANK, 3), &
            &'three shares hold the solve but only two keep the operators: in turn before the stepwise route')
        call assert_int(1, rec_device_sharers(HOLD + GIB1, -1_int64, .false., 512, BANK, 3), &
            &'the card alone keeps the operators: one at a time')
        call assert_int(1, rec_device_sharers(HOLD + GIB1 - 1_int64, -1_int64, .false., 512, BANK, 3), &
            &'the card alone holds the solve without the operators: one at a time, stepwise')
        call assert_int(2, rec_device_sharers(2_int64 * (SOLVE + GIB1), -1_int64, .false., 512, 40_int64 * GB, 3), &
            &'no share keeps the operators beside a bank of 40 GB: the two that hold the solve at once')
        call assert_int(0, rec_device_sharers(SOLVE + GIB1 - 1_int64, -1_int64, .false., 512, BANK, 3), &
            &'the solve fits no share: none')
        call assert_int(0, rec_device_sharers(3_int64 * (HOLD + GIB1), 8_int64 * 512_int64**3 - 1_int64, .false., 512, BANK, 3), &
            &'a largest buffer below one complex padded volume: none')
        call assert_int(3, rec_device_sharers(-1_int64, -1_int64, .false., 512, BANK, 3), 'an unknown card refuses nothing')
        call assert_int(2, rec_device_sharers(2_int64 * (HOLD + 4_int64 * GIB1), -1_int64, .true., 512, BANK, 3), &
            &'memory shared with the host keeps 4 GiB a process: two at once')
        call assert_int(1, rec_device_sharers(2_int64 * (HOLD + 4_int64 * GIB1) - 2_int64, -1_int64, .true., 512, BANK, 3), &
            &'and a byte short in each of two: one')
    end subroutine test_sharers

    ! A lane's assembly of one state against the master's of three, at a cropped box of 160 with trailing chains: a
    ! third of the master's accumulators, halves and solutions, the chains of the states the lane keeps, the same
    ! device terms; and the master of a run whose lanes assemble keeps the model's cube alone
    subroutine test_state_demand()
        use simple_parameters,       only: parameters
        use simple_refine3D_demand,  only: refine3D_master_demand, refine3D_state_demand
        use simple_projector_device, only: projector_volume_bytes
        use simple_defs,             only: KBWINSZ
        class(parameters), allocatable :: params
        type(demand) :: master, lane, alone
        write(*,'(A)') 'test_state_demand'
        allocate(params)
        params%nptcls    = 16832
        params%nspace    = 5000
        params%box       = 300
        params%smpd      = 1.035
        params%box_crop  = 160
        params%smpd_crop = 1.940625
        params%pftsz     = 132
        params%kfromto   = [2,78]
        params%pgrp      = 'c1'
        params%nstates   = 3
        call refine3D_master_demand(params, params%nptcls, .true., .true., .false., 0_int64, master)
        call refine3D_state_demand(params, 2, .true., .true., 0_int64, lane)
        call refine3D_master_demand(params, params%nptcls, .true., .true., .true., 0_int64, alone)
        call assert_true(term_bytes(master, 'accumulators') == 3_int64 * term_bytes(lane, 'accumulators') .and. &
            &term_bytes(lane, 'accumulators') > 0_int64, 'a state''s accumulators are a third of three states''')
        call assert_true(term_bytes(master, 'finalized halves') == 3_int64 * term_bytes(lane, 'finalized halves'), &
            &'so are its finalized halves')
        call assert_true(term_bytes(lane, 'solutions') == 2_int64 * 8_int64 * 160_int64**3, 'a state''s two solutions: 65.5 MB')
        call assert_true(3_int64 * term_bytes(lane, 'trailing chain') == 2_int64 * term_bytes(master, 'trailing chain'), &
            &'a lane that keeps two of three states holds two thirds of the chains')
        call assert_true(term_bytes(lane, 'PCG device') == term_bytes(master, 'PCG device') .and. &
            &term_bytes(lane, 'PCG kept operators') == term_bytes(master, 'PCG kept operators') .and. &
            &term_bytes(lane, 'PCG kept operators') > 0_int64, 'the device solves one state at a time in either')
        call assert_true(term_bytes(alone, 'accumulators') == 0_int64 .and. term_bytes(alone, 'PCG device') == 0_int64 .and. &
            &term_bytes(alone, 'trailing chain') == 0_int64, 'the master of a run whose lanes assemble is charged no assembly')
        call assert_true(term_bytes(alone, 'model cube') == projector_volume_bytes(160, 320, KBWINSZ), &
            &'and the model''s cube whole')
        call assert_true(term_bytes(alone, 'reference bank') == term_bytes(master, 'reference bank') .and. &
            &term_bytes(alone, 'reference bank') > 0_int64, 'with its model as before')
        call master%kill
        call lane%kill
        call alone%kill
    end subroutine test_state_demand

    ! Three lanes on the M5's shared memory (77.8 GB of device, 4 GiB a process kept back) whose part is charged 22.5 GB
    ! and whose state's assembly takes 12 GB of host and 30 GB of the device. Three at once: each takes its device
    ! share of 21638366037 bytes, so a lane is charged 33638366037. One at a time: the 30 GB are spread over the three
    ! lanes, 22 GB a lane, and the part's 22.5 GB is the charge. Admission counts the same
    subroutine test_lane_assembly_charge()
        type(resource_plan) :: plan
        type(allowance)     :: allowed
        type(demand)        :: part, master, assembly
        integer             :: n
        write(*,'(A)') 'test_lane_assembly_charge'
        call make_case(30, 256_int64 * GB, 0_int64, 1, 77800000000_int64, .true., 0, -1, allowed, part, master)
        call assembly%new('state assembly')
        call assembly%add_host('halves', 12_int64 * GB, DEMAND_FIXED)
        call assembly%add_device('PCG', 30_int64 * GB, DEMAND_FIXED)
        call plan%new(allowed, 3, part, part, master, 1.0, 1.0, 1000, .true.)
        call assert_true(plan%fits() .and. plan%charged == 22500000000_int64, 'a part alone is charged 22.5 GB')
        call assert_int(0, plan%assembling(), 'and the master assembles')
        call assert_true(index(plan%describe(), 'assembly by the master') > 0, 'as the plan''s line says: '//plan%describe())
        call plan%new(allowed, 3, part, part, master, 1.0, 1.0, 1000, .true., assembly=assembly, at_once=3)
        call assert_true(plan%fits(), 'three lanes that assemble at once fit 256 GB')
        call assert_true(plan%charged == 33638366037_int64, 'each is charged its assembly with its device share: 33.6 GB')
        call assert_int(3, plan%assembling(), 'three lanes assemble at once')
        call assert_true(index(plan%describe(), 'assembly on 3 lane(s) at once') > 0, 'as the plan''s line says: '//plan%describe())
        n = plan%admit(4_int64 * GB + 3_int64 * 33638366037_int64, part, part, master, 1.0, 1.0, assembly)
        call assert_int(3, n, 'the master''s 4 GB and three such lanes are admitted at their sum')
        n = plan%admit(4_int64 * GB + 3_int64 * 33638366037_int64 - 1_int64, part, part, master, 1.0, 1.0, assembly)
        call assert_int(2, n, 'a byte less admits two')
        n = plan%admit(88_int64 * GB - 1_int64, part, part, master, 1.0, 1.0, assembly)
        call assert_int(1, n, 'two assemblies now need 42 GB each beside the master')
        call assert_true(plan%exchange_room() == 42_int64 * GB - 1_int64, 'one 42 GB assembly leaves only the balance')
        call plan%new(allowed, 3, part, part, master, 1.0, 1.0, 1000, .true., assembly=assembly, at_once=1)
        call assert_true(plan%fits() .and. plan%charged == 22500000000_int64, 'one at a time: the part''s 22.5 GB is the larger charge')
        call assert_int(1, plan%assembling(), 'one lane assembles at a time')
        call plan%new(allowed, 3, part, part, master, 1.0, 1.0, 1000, .true., assembly=assembly, at_once=7)
        call assert_int(3, plan%assembling(), 'never more lanes at once than the plan has')
        call plan%kill
        call part%kill
        call master%kill
        call assembly%kill
        call allowed%kill
    end subroutine test_lane_assembly_charge

    ! A three-state refine3D iteration at a cropped box of 160 on the M5 (30 cores, 256 GB, 83.5 GB of device shared
    ! with the host), teams of ten: with the states on the lanes the plan has three GPU lanes that assemble at once,
    ! the master stays charged its own assembly (an iteration with a handshake is its), and a lane no less than its
    ! part alone
    subroutine test_planned_states()
        use simple_parameters,      only: parameters
        use simple_refine3D_demand, only: plan_allowed
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: by_master, by_lanes
        write(*,'(A)') 'test_planned_states'
        allocate(params)
        params%nptcls      = 35645
        params%nspace      = 1000
        params%box         = 256
        params%smpd        = 1.2156
        params%box_crop    = 160
        params%box_croppd  = 320
        params%smpd_crop   = 1.94496
        params%pftsz       = 132
        params%kfromto     = [2,78]
        params%msk_crop    = 41.2
        params%trs         = 6.
        params%shift_sigma = 3.
        params%fromp       = 1
        params%top         = params%nptcls
        params%pgrp        = 'c2'
        params%refine      = 'prob_neigh'
        params%nstates     = 3
        params%mlx         = 'yes'
        params%nthr        = 10
        params%l_nthr_absent = .false.
        params%l_trail_rec = .true.
        call described%new_described(30, 256_int64 * GB, 0_int64, 1, 83500000000_int64, .true.)
        call allowed%new(described, 0, -1)
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .false., .false., by_master, described%gpu_why_not())
        call plan_allowed(params, allowed, 2_int64 * GB, params%nptcls, .false., .true., by_lanes, described%gpu_why_not())
        write(*,'(A)') 'by the master: '//by_master%describe()
        write(*,'(A)') 'by the lanes:  '//by_lanes%describe()
        call assert_true(by_master%fits() .and. by_lanes%fits(), 'the M5 holds the three states either way')
        call assert_int(3, by_lanes%gpu_lanes(), 'three GPU lanes of ten threads')
        call assert_int(0, by_master%assembling(), 'without the states on the lanes the master assembles')
        call assert_int(3, by_lanes%assembling(), 'the card holds the three states'' assemblies at once')
        call assert_true(by_lanes%charged_master == by_master%charged_master, 'the master stays charged its assembly')
        call assert_true(by_lanes%charged >= by_master%charged, 'a lane is charged no less than its part')
        call by_master%kill
        call by_lanes%kill
        call allowed%kill
        call described%kill
    end subroutine test_planned_states

    ! Three states of 2500 directions at a box of 128 in one part on the M5 (30 cores, 96 GiB, 83.5 GB of it the
    ! device's). With every chunk of the screen in flight the match would take 9675267584 bytes, but the device never
    ! puts more than 4 GiB in flight: the part is charged that, above the largest allocator peak measured on the M5, and
    ! fits 47 GB of headroom. One state of 500 directions takes less than the cap and is charged its own work
    subroutine test_match_work_cap()
        use simple_parameters,         only: parameters
        use simple_refine3D_demand,    only: plan_allowed, refine3D_part_demand
        use simple_polarft_calc,       only: match_work_bytes
        use simple_eul_prob_tab_utils, only: disk_radius_px
        integer(int64),    parameter   :: MEM = 103079215104_int64, MEASURED_PEAK = 7018083468_int64
        integer(int64),    parameter   :: PTCL  = 12_int64 * 160_int64 * 63_int64 ! a held particle: shells 2 to 64
        integer,           parameter   :: BATCH = 1500
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: plan
        type(demand)        :: part
        integer(int64)      :: work
        write(*,'(A)') 'test_match_work_cap'
        allocate(params)
        params%nptcls        = 80000
        params%nspace        = 2500
        params%box           = 128
        params%smpd          = 3.
        params%lpstop        = 6.
        params%box_crop      = 128
        params%box_croppd    = 256
        params%smpd_crop     = 3.
        params%pftsz         = 160
        params%kfromto       = [2,63]
        params%msk_crop      = 50.
        params%trs           = 4.
        params%shift_sigma   = 10.
        params%fromp         = 1
        params%top           = params%nptcls
        params%pgrp          = 'c1'
        params%refine        = 'prob'
        params%nstates       = 3
        params%mlx           = 'yes'
        params%l_nthr_absent = .true.
        work = whole_work()
        call part_terms()
        call assert_true(work == 9675267584_int64, 'three states: the match''s work with every chunk in flight')
        call assert_true(term_bytes(part, 'GPU work') == 4294967296_int64, 'is charged the 4 GiB the device takes at most')
        call assert_true(term_bytes(part, 'GPU references') == 2872760320_int64, 'beside its references')
        call assert_true(part%device_bytes(BATCH) >= MEASURED_PEAK, 'the measured peak of the device is within the charge')
        ! 45.77 GB in use and a tenth of the memory kept back leave 47 GB
        call described%new_described(30, MEM, 45770000000_int64, 1, 83500000000_int64, .true.)
        call allowed%new(described, 0, -1)
        call plan_allowed(params, allowed, 281000000_int64, params%nptcls, .false., .true., plan, described%gpu_why_not())
        if( plan%fits() )then
            write(*,'(A)') 'three states: '//plan%describe()
        else
            write(*,'(A)') 'three states, no plan: '//plan%why_not()
        endif
        call assert_true(plan%fits(), '47 GB of headroom hold the part beside the master')
        params%nstates = 1
        params%nspace  = 500
        work = whole_work()
        call part_terms()
        call assert_true(work + 3_int64 * BATCH * PTCL < 4294967296_int64, 'one state of 500 directions stays below the cap')
        call assert_true(term_bytes(part, 'GPU work') == work + 3_int64 * BATCH * PTCL, &
            &'and is charged its own work with its held batch three times in it')
        call plan%kill
        call part%kill
        call allowed%kill
        call described%kill

    contains

        ! the match's work with every chunk of the screen in flight
        integer(int64) function whole_work()
            whole_work = match_work_bytes(params%pftsz, [2,64], params%box, params%box_crop, params%msk_crop, params%trs, &
                &disk_radius_px(params%shift_sigma, params%smpd, params%box), params%nspace, params%nstates)
        end function whole_work

        ! the part's demand on the GPU at the batch, no cache counted
        subroutine part_terms()
            call refine3D_part_demand(params, params%nptcls, BATCH, 54, 30, .true., .true., .false., .true., 0_int64, &
                &0_int64, .true., part)
        end subroutine part_terms

    end subroutine test_match_work_cap

    ! Stage 5 of a ribosome's solve3D: three states of 2500 directions at a box of 336 cropped to 240, one lane of 112
    ! threads, on a card with 40.2 GB free. The batch of 5600 was charged beside the work's cap, a part 45.1 GB, and
    ! the plan refused; the device takes the held batch within the cap, so the size of a batch adds nothing to it
    subroutine test_match_held_in_cap()
        use simple_parameters,      only: parameters
        use simple_refine3D_demand, only: plan_allowed, refine3D_part_demand
        integer(int64),    parameter   :: NODE_MEM = 270000000000_int64, CARD = 40200000000_int64
        class(parameters), allocatable :: params
        type(node)          :: described
        type(allowance)     :: allowed
        type(resource_plan) :: plan
        type(demand)        :: small, large
        write(*,'(A)') 'test_match_held_in_cap'
        allocate(params)
        params%nptcls        = 589179
        params%update_frac   = 30000. / 589179.
        params%l_update_frac = .true.
        params%nspace        = 2500
        params%nstates       = 3
        params%box           = 336
        params%smpd          = 1.464
        params%lpstop        = 2.928
        params%box_crop      = 240
        params%box_croppd    = 480
        params%smpd_crop     = 2.0496
        params%pftsz         = 288
        params%kfromto       = [2,81]
        params%msk_crop      = 88.
        params%trs           = 5.855
        params%shift_sigma   = 10.
        params%fromp         = 1
        params%top           = params%nptcls
        params%pgrp          = 'c1'
        params%refine        = 'prob'
        params%mlx           = 'yes'
        params%l_nthr_absent = .true.
        call refine3D_part_demand(params, 30000, 3000, 10, 112, .true., .true., .true., .true., 0_int64, 0_int64, .true., small)
        call refine3D_part_demand(params, 30000, 5600, 6,  112, .true., .true., .true., .true., 0_int64, 0_int64, .true., large)
        call assert_true(term_bytes(large, 'GPU work') == 4294967296_int64, 'the held batch and the work are within the cap')
        call assert_true(large%device_bytes(5600) == small%device_bytes(3000), 'no batch is charged beyond it')
        call described%new_described(112, NODE_MEM, 0_int64, 1, CARD, .false.)
        call allowed%new(described, 0, -1)
        call plan_allowed(params, allowed, 4_int64 * GB, params%nptcls, .false., .true., plan, described%gpu_why_not())
        write(*,'(A)') 'stage 5: '//plan%describe()//' '//plan%why_not()
        call assert_true(plan%fits(), 'the card holds the part')
        call assert_int(1, plan%gpu_lanes(), 'in one lane')
        ! the same stage with continuous views on 1000 directions a state: the edge shell 120, padded twice
        ! and one point more, is a window of 241 points: six half cubes of 8*242*483**2 bytes are charged, and
        ! 12*288*119 bytes a particle of the batch (shells 2 to 120)
        params%nspace          = 1000
        params%refine          = 'prob_neigh'
        params%prob_neigh_mode = 'state'
        params%l_cont_view     = .true.
        call refine3D_part_demand(params, 30000, 3000, 10, 112, .true., .true., .true., .true., 0_int64, 0_int64, .true., small)
        call assert_true(term_bytes(small, 'GPU view references') == 6_int64 * 8_int64 * 242_int64 * 483_int64**2, &
            &'the view solve is charged both halves of every state')
        call assert_true(term_bytes(small, 'GPU view particles') == 12_int64 * 288_int64 * 119_int64, &
            &'and its copy of the batch')
        call plan_allowed(params, allowed, 4_int64 * GB, params%nptcls, .false., .true., plan, described%gpu_why_not())
        write(*,'(A)') 'stage 5, continuous views: '//plan%describe()//' '//plan%why_not()
        call assert_true(plan%fits(), 'the card holds the part that solves views')
        call assert_true(small%device_bytes(5600) < large%device_bytes(5600), 'on less of it than 2500 directions take')
        call five_states
        params%nthr          = 112
        params%l_nthr_absent = .false.
        call block_work('yes')
        call block_work('no')
        call plan%kill
        call small%kill
        call large%kill
        call allowed%kill
        call described%kill

    contains

        ! Five states with 38.7 GB of the card free: charged to the cropped box's edge (shell 120) the part was refused,
        ! at 38.8 GB. The run's lpstop of 6 A ends its band at shell 82: nint(336*1.464/6)
        subroutine five_states()
            integer(int64), parameter :: LEFT = 38700000000_int64
            type(node)          :: card
            type(allowance)     :: free
            type(resource_plan) :: to_edge, to_lpstop
            type(demand)        :: part
            params%nstates = 5
            call card%new_described(112, NODE_MEM, 0_int64, 1, LEFT, .false.)
            call free%new(card, 0, -1)
            call plan_allowed(params, free, 4_int64 * GB, params%nptcls, .false., .true., to_edge, card%gpu_why_not())
            call assert_false(to_edge%fits(), 'five states to the edge of the cropped box do not fit')
            params%lpstop = 6.
            call refine3D_part_demand(params, 30000, 3000, 10, 112, .true., .true., .true., .true., 0_int64, 0_int64, .true., part)
            call assert_true(term_bytes(part, 'GPU view references') == 10_int64 * 8_int64 * 166_int64 * 331_int64**2, &
                &'the view references end a point after twice the shell of lpstop')
            call assert_true(term_bytes(part, 'GPU view particles') == 12_int64 * 288_int64 * 81_int64, &
                &'and the view particles at it')
            call plan_allowed(params, free, 4_int64 * GB, params%nptcls, .false., .true., to_lpstop, card%gpu_why_not())
            write(*,'(A)') 'five states to the edge:   '//to_edge%why_not()
            write(*,'(A)') 'five states to lpstop 6 A: '//to_lpstop%describe()//' '//to_lpstop%why_not()
            call assert_true(to_lpstop%fits(), 'to lpstop they do')
            params%nstates = 3
            params%lpstop  = 2. * params%smpd
            call part%kill
            call to_edge%kill
            call to_lpstop%kill
            call free%kill
            call card%kill
        end subroutine five_states

        ! The plan charges the state mode, which scores its representatives with the block kernel, that kernel's work
        ! on 112 threads and shells 2 to 81, and the geom mode none: a thread's 8*(160*16*289 + 160*32 + 2*16*32*289)
        ! + 8*288*32*16 + 8*16 bytes. Nothing else tells the two modes' host memory apart in a pass without centring
        subroutine block_work( mlx )
            character(len=*), intent(in) :: mlx
            integer(int64), parameter :: WORK = 112_int64 * 9506944_int64
            type(resource_plan) :: state, geom
            params%mlx = mlx
            params%prob_neigh_mode = 'state'
            call plan_allowed(params, allowed, 4_int64 * GB, params%nptcls, .false., .true., state, described%gpu_why_not())
            params%prob_neigh_mode = 'geom'
            call plan_allowed(params, allowed, 4_int64 * GB, params%nptcls, .false., .true., geom, described%gpu_why_not())
            params%prob_neigh_mode = 'state'
            write(*,'(A,2I14)') 'mlx='//mlx//', state and geom host bytes: ', state%charged, geom%charged
            call assert_true(state%fits() .and. geom%fits(), 'mlx='//mlx//': the node holds either mode')
            call assert_int(geom%lanes(), state%lanes(), 'mlx='//mlx//': in the same lanes')
            call assert_true(state%charged - geom%charged >= WORK, 'mlx='//mlx//': the state mode is charged its block work')
            call assert_true(state%charged - geom%charged < 2_int64 * WORK, 'mlx='//mlx//': and no more than its safety factor on it')
            call state%kill
            call geom%kill
        end subroutine block_work

    end subroutine test_match_held_in_cap

    ! An iteration's admissions on the M5's three GPU lanes beside the master's 20 GB of device work, each against the
    ! headroom handed to it (never the start's): full, reduced, full, none. The parts and the lanes stay; the lane
    ! table admits what the plan admits, and the log line says the same
    subroutine test_admission_sequence()
        use simple_qsys_lanes, only: qsys_lanes
        type(resource_plan) :: plan
        type(allowance)     :: allowed
        type(demand)        :: part, master
        type(qsys_lanes)    :: table
        integer(int64)      :: headrooms(4)
        integer             :: expected(4), i, n, nparts0, nlanes0
        write(*,'(A)') 'test_admission_sequence'
        headrooms = [1000_int64 * GB, 60_int64 * GB, 1000_int64 * GB, 10_int64 * GB]
        expected  = [3, 1, 3, 0]
        call make_case(30, 103079215104_int64, 0_int64, 1, 77800000000_int64, .true., 0, -1, allowed, part, master)
        call master%add_device('PCG device', 20_int64 * GB, DEMAND_FIXED)
        call plan_most(plan, allowed, part, master, .true.)
        nparts0 = plan%parts()
        nlanes0 = plan%lanes()
        call assert_int(3, nlanes0, 'the M5 plans three GPU lanes beside the master''s device work')
        do i = 1, 4
            n = plan%admit(headrooms(i), part, part, master, 1.0, 1.0)
            call assert_int(expected(i), n, 'admission '//int2str(i)//' against '//int2str(int(headrooms(i)/GB))//' GB')
            call assert_int(nparts0, plan%parts(), 'admission '//int2str(i)//': the parts stay')
            call assert_int(nlanes0, plan%lanes(), 'admission '//int2str(i)//': the lanes stay')
            call plan%fill_lanes(table)
            call assert_int(n, table%admitted(), 'admission '//int2str(i)//': the lane table admits as the plan')
            call assert_true(index(plan%describe(), 'admitted '//int2str(n)//',') > 0, &
                &'admission '//int2str(i)//': the log line says it')
        end do
        call table%kill
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
    end subroutine test_admission_sequence

    ! A synthetic plan fills the lane table and the records its lanes' JOBs carry.
    subroutine test_allocation_records()
        use simple_qsys_lanes, only: qsys_lanes
        type(qsys_lanes)        :: lanes
        type(resource_plan)     :: plan
        type(allowance)         :: allowed
        type(demand)            :: part, master
        type(allocation_record) :: expected, got
        type(string)            :: cwd_saved, root
        integer                 :: nfail0, status
        write(*,'(A)') 'test_allocation_records'
        nfail0 = tests_failed
        call enter_fixture('resource_plan_records', cwd_saved, root)
        ! ten of the M5's cores: two GPU lanes of five threads
        call make_case(30, 103079215104_int64, 0_int64, 1, 77800000000_int64, .true., 10, -1, allowed, part, master)
        call plan_most(plan, allowed, part, master, .true.)
        call plan%fill_lanes(lanes)
        call assert_int(2, lanes%admitted(), 'the table admits the plan''s two lanes')
        call assert_int(5, lanes%threads(), 'of five threads each')
        ! the text a resident lane's JOB carries reads back to the parts' allocation
        call plan%allocation(expected)
        call got%read_text(lanes%lane_record(), status)
        call assert_int(0, status, 'the record text reads back whole')
        call assert_true(got%to_text() == expected%to_text(), 'and is the parts'' allocation')
        call assert_true(got%is_gpu() .and. got%gpu_lanes() == 2, 'on the GPU, which the two lanes share')
        call got%read_text('GPU: no'//new_line('a')//'threads: 4', status)
        call assert_int(1, status, 'a record text with fields missing does not read')
        call got%kill
        call expected%kill
        call lanes%kill
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_allocation_records

    ! ---- fixtures ----

    ! the bytes of the demand's term of that name for one particle and one thread, 0 when it has none
    integer(int64) function term_bytes( d, name ) result( nbytes )
        type(demand),     intent(in) :: d
        character(len=*), intent(in) :: name
        character(len=:), allocatable :: tname
        integer(int64) :: tbytes
        integer        :: i
        logical        :: l_device
        nbytes = 0_int64
        do i = 1, d%nterms_held()
            call d%term(i, 1, 1, tname, tbytes, l_device)
            if( tname == name ) nbytes = nbytes + tbytes
        end do
    end function term_bytes

    ! a described node under the caps, a part of 20 GB fixed and 1 MB per particle (1 GB on the device) and a master
    ! of 4 GB
    subroutine make_case( ncores, mem, in_use, ngpus_node, gpu_mem, unified, ncpus, ngpus, allowed, part, master )
        integer,         intent(in)    :: ncores, ngpus_node, ncpus, ngpus
        integer(int64),  intent(in)    :: mem, in_use, gpu_mem
        logical,         intent(in)    :: unified
        type(allowance), intent(inout) :: allowed
        type(demand),    intent(inout) :: part, master
        type(node) :: described
        call described%new_described(ncores, mem, in_use, ngpus_node, gpu_mem, unified)
        call allowed%new(described, ncpus, ngpus)
        call described%kill
        call part%new('part')
        call part%add_host('fixed', 20_int64 * GB, DEMAND_FIXED)
        call part%add_host('per particle', 1000000_int64, DEMAND_PER_PTCL)
        call part%add_device('device', GB, DEMAND_FIXED)
        call master%new('master')
        call master%add_host('fixed', 4_int64 * GB, DEMAND_FIXED)
    end subroutine make_case

    ! the plan of the most lanes that fit, from one per RES_LANE_MIN_NTHR cores (or per team threads, where given)
    ! down, at 1000 particles a part and safety factors of one (the fixture's demands hold at any team)
    subroutine plan_most( plan, allowed, part, master, l_gpu_route, team )
        type(resource_plan), intent(inout) :: plan
        type(allowance),     intent(in)    :: allowed
        type(demand),        intent(in)    :: part, master
        logical,             intent(in)    :: l_gpu_route
        integer, optional,   intent(in)    :: team
        integer :: nlanes
        do nlanes = most_lanes(allowed, team), 1, -1
            call plan%new(allowed, nlanes, part, part, master, 1.0, 1.0, 1000, l_gpu_route, team)
            if( plan%fits() ) exit
        end do
    end subroutine plan_most

    subroutine check_case( label, ncores, mem, in_use, ngpus_node, gpu_mem, unified, ncpus, ngpus, nlanes, team, ngpu )
        character(len=*), intent(in) :: label
        integer,          intent(in) :: ncores, ngpus_node, ncpus, ngpus, nlanes, team, ngpu
        integer(int64),   intent(in) :: mem, in_use, gpu_mem
        logical,          intent(in) :: unified
        type(resource_plan)     :: plan
        type(allowance)         :: allowed
        type(demand)            :: part, master
        type(allocation_record) :: rec
        call make_case(ncores, mem, in_use, ngpus_node, gpu_mem, unified, ncpus, ngpus, allowed, part, master)
        call plan_most(plan, allowed, part, master, allowed%gpus() > 0)
        call assert_int(nlanes, plan%lanes(), label//': lanes')
        call assert_int(team, plan%lane_threads(), label//': threads of a lane')
        call assert_int(ngpu, plan%gpu_lanes(), label//': GPU lanes')
        call assert_int(allowed%cores(), plan%master_threads(), label//': the master has every core')
        call assert_int(nlanes, plan%parts(), label//': one part per lane')
        call assert_true(plan%on_gpu() .eqv. (ngpu > 0), label//': whether the plan is on the GPU')
        call assert_shares_fit(plan, allowed, label)
        call plan%allocation(rec)
        call assert_true(rec%is_gpu() .eqv. (ngpu > 0), label//': the parts'' record names the route')
        call assert_int(ngpu, rec%gpu_lanes(), label//': and the lanes that share the device')
        call rec%kill
        call plan%kill
        call part%kill
        call master%kill
        call allowed%kill
    end subroutine check_case

    ! the host shares of a layout that fits lie within the headroom beside the master's, and on the GPU each device share
    ! holds a part's charged device demand and the shares lie within the device
    subroutine assert_shares_fit( plan, allowed, label )
        use simple_gpu_budget, only: gpu_runtime_reserve
        type(resource_plan), intent(in) :: plan
        type(allowance),     intent(in) :: allowed
        character(len=*),    intent(in) :: label
        call assert_true(plan%charged_master + int(plan%nlanes, int64) * plan%lane_host_bytes() <= allowed%host_bytes(),&
            &label//': the host shares fit the headroom')
        if( .not. plan%l_gpu ) return
        call assert_true(plan%device_share >= plan%charged_device, label//': a device share holds a part')
        call assert_true(int(plan%nlanes, int64) * (plan%device_share + gpu_runtime_reserve(allowed%shares_host())) <=&
            &allowed%device_bytes(), label//': the device shares fit the device')
    end subroutine assert_shares_fit

end submodule simple_resource_plan_tester
