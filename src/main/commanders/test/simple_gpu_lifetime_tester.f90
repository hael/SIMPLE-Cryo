!@descr: the GPU session's hold on the library's process state: the default device and the cache limit across a pass's overlapping devices, their kills in either order and twice, and a second job in the same process
! The process starts each job on the CPU default with a cache limit of its own. The job's session selects the GPU;
! while it is open the GPU is the default whatever device is killed first; after the session's kill the CPU default
! and that limit are back, and a second kill and a second job change nothing. A device refused at its making, or
! made without a session, leaves the state as found.
module simple_gpu_lifetime_tester
use, intrinsic :: iso_fortran_env,    only: int64
use simple_gpu_device,                only: gpu_device, gpu_session, gpu_library_state, set_gpu_library_state, &
    &release_gpu_cache
use simple_gpu_budget,                only: gpu_budget, gpu_runtime_reserve
use simple_gpu_traffic,               only: gpu_traffic
use simple_pftc_device,               only: pftc_match_device
use simple_pftc_device_factory,       only: make_pftc_match_device
use simple_pftc_view_device,          only: pftc_view_device
use simple_pftc_view_device_factory,  only: make_pftc_view_device
use simple_ptcl_prep_device,          only: ptcl_prep_device
use simple_ptcl_prep_device_factory,  only: make_ptcl_prep_device
use simple_rec_insert_device,         only: rec_insert_device
use simple_rec_insert_device_factory, only: make_rec_insert_device
use simple_rec_device,                only: rec_device, rec_device_peak_bytes, rec_device_resident_bytes
use simple_rec_device_factory,        only: make_rec_device, plan_rec_fft
use simple_compute_route,             only: compute_route
use simple_test_utils,                only: assert_true, assert_false
implicit none

public :: run_gpu_lifetime_tests
private

! two cache limits no device chooses, the state each job starts from
integer(int64), parameter :: START_CAP(2) = [123456789_int64, 987654321_int64]
integer,        parameter :: NDEV         = 4

contains

    ! mlx=yes requires a usable GPU with custom kernels; under mlx=auto a node without one skips the suite
    subroutine run_gpu_lifetime_tests( node_key )
        character(len=*), intent(in) :: node_key
        type(gpu_device) :: gpu
        integer          :: i
        write(*,'(A)') '**** running the GPU lifetime tests (mlx='//trim(node_key)//') ****'
        call gpu%new
        if( .not. (gpu%is_usable() .and. gpu%has_kernels()) )then
            call assert_true(trim(node_key) /= 'yes', 'mlx=yes: the lifetime tests need a usable GPU: '//gpu%why_not())
            call gpu%kill
            return
        endif
        call test_pass(gpu, 'production order', [1,2,3,4], START_CAP(1))
        call test_pass(gpu, 'reverse order',    [4,3,2,1], START_CAP(2))
        call test_pass(gpu, 'a second job',     [1,2,3,4], START_CAP(1))
        do i = 1, NDEV
            call test_alone(gpu, i)
            call test_pass(gpu, 'the job after '//trim(name_of(i))//' alone', [1,2,3,4], START_CAP(2))
        end do
        call test_pcg_alone(gpu, gpu%memory_bytes())
        ! a share of three working sets, about that of the CI's macOS runner: what stays resident then bounds the cache
        if( gpu%memory_bytes() > 0_int64 ) call test_pcg_alone(gpu, min(gpu%memory_bytes(), &
            &gpu_runtime_reserve(gpu%shares_host_memory()) + 3_int64 * rec_device_peak_bytes(128)))
        call test_master_pass('the master''s pass', START_CAP(1))
        call test_master_pass('the master''s next pass', START_CAP(2))
        call test_master_pass_model_first
        call test_master_pass_no_fit('auto')
        call test_master_pass_no_fit('yes')
        call test_master_pass_small_share(gpu, 'yes')
        call test_master_pass_small_share(gpu, 'auto')
        call test_release_nested
        call test_no_session(gpu)
        call gpu%kill
    end subroutine run_gpu_lifetime_tests

    ! one pass's devices made in production order (view, match, preparation, insertion) and killed in the given order
    subroutine test_pass( gpu, label, order, cap )
        type(gpu_device), intent(in) :: gpu
        character(len=*), intent(in) :: label
        integer,          intent(in) :: order(NDEV)
        integer(int64),   intent(in) :: cap
        type(gpu_budget),         target      :: budget
        type(gpu_traffic),        target      :: traffic
        type(gpu_session),        target      :: session
        class(pftc_view_device),  allocatable :: view
        class(pftc_match_device), allocatable :: match
        class(ptcl_prep_device),  allocatable :: prep
        class(rec_insert_device), allocatable :: insert
        character(len=:),         allocatable :: message
        integer(int64) :: limit
        integer        :: status(NDEV), i, st
        logical        :: on_gpu
        call set_gpu_library_state(.false., cap)
        call check_state(label//', the start', .false., cap)
        call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        call traffic%new
        call session%new(st, message)
        call assert_true(st == 0, label//': the session opens')
        call make_pftc_view_device(session, budget, traffic, view, status(1), message)
        call make_pftc_match_device(session, budget, traffic, match, status(2), message)
        call make_ptcl_prep_device(budget, traffic, prep, status(3), message)
        call make_rec_insert_device(budget, traffic, insert, status(4), message)
        call assert_true(all(status == 0), label//': the four devices are made')
        call gpu_library_state(on_gpu, limit)
        call assert_true(on_gpu, label//': the GPU is the default while the devices live')
        call assert_true(limit < budget%cache_bytes(),label//': the matcher keeps the view trial margin')
        call session%set_cache_limit(8388608_int64,1048577_int64,traffic)
        call assert_true(session%cache_threshold() == 7323648_int64,label//': reports the threshold sent to MLX')
        call check_state(label//', rounded free',.true.,7323648_int64)
        call session%set_cache_limit(8388608_int64,1_int64,traffic)
        call check_state(label//', smaller device preserves margin',.true.,7323648_int64)
        call session%set_cache_limit(16384_int64,1_int64,traffic)
        call check_state(label//', no room for the last free',.true.,0_int64)
        do i = 1, NDEV
            call kill_one(order(i))
            call gpu_library_state(on_gpu, limit)
            call assert_true(on_gpu, label//': the GPU stays the default through the last device (after kill '//&
                &trim(name_of(order(i)))//')')
        end do
        call session%kill
        call check_state(label//', after the session''s kill', .false., cap)
        do i = 1, NDEV
            call kill_one(order(i))
        end do
        call session%kill
        call check_state(label//', after a second kill', .false., cap)
        call traffic%kill
        call budget%kill

    contains

        subroutine kill_one( which )
            integer, intent(in) :: which
            select case( which )
                case(1)
                    if( allocated(view) ) call view%kill
                case(2)
                    if( allocated(match) ) call match%kill
                case(3)
                    if( allocated(prep) ) call prep%kill
                case(4)
                    if( allocated(insert) ) call insert%kill
            end select
        end subroutine kill_one

    end subroutine test_pass

    ! one device made alone in its session: refused or killed, the session's kill leaves the state as it found it
    subroutine test_alone( gpu, which )
        type(gpu_device), intent(in) :: gpu
        integer,          intent(in) :: which
        type(gpu_budget),         target      :: budget
        type(gpu_traffic),        target      :: traffic
        type(gpu_session),        target      :: session
        class(pftc_view_device),  allocatable :: view
        class(pftc_match_device), allocatable :: match
        class(ptcl_prep_device),  allocatable :: prep
        class(rec_insert_device), allocatable :: insert
        character(len=:),         allocatable :: message
        integer :: status
        call set_gpu_library_state(.false., START_CAP(1))
        call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        call traffic%new
        call session%new(status, message)
        select case( which )
            case(1)
                call make_pftc_view_device(session, budget, traffic, view, status, message)
                if( allocated(view) ) call view%kill
            case(2)
                call make_pftc_match_device(session, budget, traffic, match, status, message)
                if( allocated(match) ) call match%kill
            case(3)
                call make_ptcl_prep_device(budget, traffic, prep, status, message)
                if( allocated(prep) ) call prep%kill
            case DEFAULT
                call make_rec_insert_device(budget, traffic, insert, status, message)
                if( allocated(insert) ) call insert%kill
        end select
        if( status /= 0 ) write(*,'(A)') trim(name_of(which))//' refused: '//message
        call session%kill
        call check_state(trim(name_of(which))//' alone, '//trim(merge('refused','killed ',status /= 0)), .false., START_CAP(1))
        call traffic%kill
        call budget%kill
    end subroutine test_alone

    ! the PCG's device, which sets the cache limit too, made and killed alone on a device of device_bytes
    subroutine test_pcg_alone( gpu, device_bytes )
        type(gpu_device), intent(in) :: gpu
        integer(int64),   intent(in) :: device_bytes
        type(gpu_budget),  target :: budget
        type(gpu_traffic), target :: traffic
        type(gpu_session), target :: session
        type(compute_route) :: route
        class(rec_device), allocatable :: pcg
        character(len=:),  allocatable :: message
        integer(int64) :: cache, limit
        integer        :: status
        logical        :: on_gpu
        call set_gpu_library_state(.false., START_CAP(1))
        call budget%new(device_bytes, gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        call traffic%new
        call route%new('yes', .true.)
        call route%look(.true., .true., .true., '')
        call plan_rec_fft(128, budget, route, cache)
        ! the resident vectors just held are released, or the device's setup would hold them twice
        call budget%hold_resident(-rec_device_resident_bytes(128))
        call session%new(status, message)
        call make_rec_device(session, route, budget, 128, traffic, pcg)
        call assert_true(allocated(pcg), 'the PCG device is made')
        call gpu_library_state(on_gpu, limit)
        call assert_true(on_gpu, 'the GPU is the default while the PCG device lives')
        call assert_true(limit == max(0_int64,cache-8_int64*128**3),'one complex FFT buffer below the PCG reservation')
        if( allocated(pcg) ) call pcg%kill
        call session%kill
        call check_state('the PCG device alone, killed', .false., START_CAP(1))
        if( allocated(pcg) ) call pcg%kill
        call session%kill
        call check_state('the PCG device alone, killed twice', .false., START_CAP(1))
        call route%kill
        call traffic%kill
        call budget%kill
    end subroutine test_pcg_alone

    ! The refine3D master's pass: the PCG's device lent to the assembly and returned, then the model's projector beside
    ! it; the GPU is the default while the pass is open, and its close (and a second close) puts the CPU default and
    ! the job's cache limit back, having noted the devices' peak
    subroutine test_master_pass( label, cap )
        use simple_master_gpu_pass,  only: master_gpu_pass
        use simple_projector_device, only: projector_device
        use simple_nu_filter_device, only: nu_filter_device, NU_DEVICE_LABELS
        character(len=*), intent(in) :: label
        integer(int64),   intent(in) :: cap
        type(master_gpu_pass) :: pass
        class(rec_device),       allocatable :: pcg
        class(projector_device), allocatable :: proj
        class(nu_filter_device), allocatable :: nud
        type(gpu_traffic) :: tally
        integer(int64)    :: limit, peak, cached
        logical           :: on_gpu
        call set_gpu_library_state(.false., cap)
        call pass%open('yes')
        call assert_true(pass%is_open(), label//': the pass opens')
        call pass%lend_rec_device(128, pcg)
        call assert_true(allocated(pcg), label//': it lends the PCG device')
        call pass%return_rec_device(pcg)
        call assert_false(allocated(pcg), label//': and takes it back')
        call pass%lend_rec_device(128, pcg)
        call assert_true(allocated(pcg), label//': the same device a second time in one step')
        call pass%return_rec_device(pcg)
        call pass%lend_nu_filter(64, NU_DEVICE_LABELS, nud)
        call assert_true(allocated(nud), label//': the nonuniform filter''s device is made beside it')
        call pass%return_nu_filter(nud)
        call assert_false(allocated(nud), label//': and taken back')
        call pass%lend_nu_filter(64, NU_DEVICE_LABELS, nud)
        call assert_true(allocated(nud), label//': the same filter''s device for a second state')
        call pass%return_nu_filter(nud)
        ! what the assembly reports at its end, before the model's projector resets the library's peak
        tally = pass%tally()
        call assert_true(tally%peak_bytes() > 0_int64, label//': the open pass reports its devices'' peak')
        call assert_true(tally%cache_bytes() >= 0_int64, label//': and the library''s cache')
        call pass%lend_projector(64, 128, proj)
        call assert_true(allocated(proj), label//': the model''s projector is made beside them')
        call pass%return_projector(proj)
        call assert_false(allocated(proj), label//': and taken back')
        call gpu_library_state(on_gpu, limit)
        call assert_true(on_gpu, label//': the GPU is the default while the pass is open')
        call pass%close(peak, cached)
        call assert_true(peak > 0_int64, label//': the close reports the devices'' peak')
        tally = pass%tally()
        call assert_true(tally%peak_bytes() == -1_int64 .and. tally%cache_bytes() == -1_int64, &
            &label//': a closed pass reports no memory')
        call assert_true(tally%calls() == 0_int64, label//': and no calls')
        call assert_false(pass%is_open(), label//': the pass is closed')
        call check_state(label//', closed', .false., cap)
        call pass%close(peak, cached)
        call assert_true(peak == -1_int64, label//': a second close reports nothing')
        call check_state(label//', closed twice', .false., cap)
    end subroutine test_master_pass

    ! the first iteration's order: the model comes before any assembly, the PCG's device is expected, and the
    ! projector and then the PCG's device are made beside what was held for it
    subroutine test_master_pass_model_first
        use simple_master_gpu_pass,  only: master_gpu_pass
        use simple_projector_device, only: projector_device
        character(len=*), parameter :: LABEL = 'the model before the assembly'
        type(master_gpu_pass) :: pass
        class(rec_device),       allocatable :: pcg
        class(projector_device), allocatable :: proj
        integer(int64) :: peak, cached
        call set_gpu_library_state(.false., START_CAP(1))
        call pass%open('yes')
        call pass%expect_rec_device(128)
        call pass%expect_rec_device(128)
        call pass%lend_projector(64, 128, proj)
        call assert_true(allocated(proj), LABEL//': the projector is made beside the expected PCG device')
        call pass%return_projector(proj)
        call pass%lend_rec_device(128, pcg)
        call assert_true(allocated(pcg), LABEL//': the expected PCG device is made')
        call pass%return_rec_device(pcg)
        call pass%close(peak, cached)
        call assert_true(peak > 0_int64, LABEL//': the close reports the devices'' peak')
        call check_state(LABEL//', closed', .false., START_CAP(1))
    end subroutine test_master_pass_model_first

    ! a PCG that cannot fit the device decides the pass's route at the model, under mlx=auto and mlx=yes alike: no
    ! device is made, the GPU is given back at once, and the model and the assembly both run on the host
    subroutine test_master_pass_no_fit( key )
        use simple_master_gpu_pass,  only: master_gpu_pass
        use simple_projector_device, only: projector_device
        character(len=*), intent(in) :: key
        integer, parameter :: PADDED = 8192 ! its padded set is tens of terabytes
        type(master_gpu_pass) :: pass
        class(rec_device),       allocatable :: pcg
        class(projector_device), allocatable :: proj
        character(len=:),        allocatable :: label
        type(gpu_traffic) :: tally
        integer(int64)    :: limit, peak, cached
        logical           :: on_gpu
        label = 'a PCG too large for the device (mlx='//key//')'
        call set_gpu_library_state(.false., START_CAP(2))
        call pass%open(key)
        call gpu_library_state(on_gpu, limit)
        call assert_true(on_gpu, label//': the pass opens on the GPU')
        call pass%expect_rec_device(PADDED)
        call check_state(label//', after the fit', .false., START_CAP(2))
        call pass%lend_projector(PADDED / 2, PADDED, proj)
        call assert_false(allocated(proj), label//': no projector on the host route')
        call pass%lend_rec_device(PADDED, pcg)
        call assert_false(allocated(pcg), label//': no PCG device on the host route')
        tally = pass%tally()
        call assert_true(tally%peak_bytes() == -1_int64 .and. tally%cache_bytes() == -1_int64, &
            &label//': the host route reports no device memory')
        call pass%close(peak, cached)
        call assert_true(peak == -1_int64, label//': the close reports no peak')
        call check_state(label//', closed', .false., START_CAP(2))
    end subroutine test_master_pass_no_fit

    ! A planted small share under key (yes or auto): the device over so many sharers that a share is small, at the
    ! largest padded box whose solve that share holds. The pass lends the PCG's device, cannot keep a state's operators
    ! there, and makes the filter's device beside the solve. The full FFT projector can need a larger share
    ! at the same box. Test its admission separately from the number of sharers that keep the operators.
    subroutine test_master_pass_small_share( gpu, key )
        use simple_defs,             only: KBWINSZ
        use simple_master_gpu_pass,  only: master_gpu_pass
        use simple_projector_device, only: projector_device, projector_volume_fit, PROJ_FIT_OK
        use simple_nu_filter_device, only: nu_filter_device, nu_filter_device_bytes, NU_DEVICE_LABELS
        use simple_gpu_budget,       only: gpu_share_bytes
        use simple_rec_device,       only: rec_device_fit, rec_device_hold_fit, REC_FIT_OK
        use simple_string_utils,     only: int2str
        type(gpu_device), intent(in) :: gpu
        character(len=*), intent(in) :: key
        integer(int64), parameter :: SMALL_SHARE = 469762048_int64
        type(master_gpu_pass) :: pass
        class(rec_device),       allocatable :: pcg
        class(projector_device), allocatable :: proj
        class(nu_filter_device), allocatable :: nud
        character(len=:),        allocatable :: label
        integer(int64) :: share, need, room, peak, cached, model_share
        integer        :: nshare, padded, m, n, status, k, model_sharers
        label = 'a small share (mlx='//key//')'
        if( gpu%memory_bytes() < 1_int64 )then
            write(*,'(A)') label//': the device does not report its memory, nothing to plant'
            return
        endif
        nshare = 1
        do while( gpu_share_bytes(gpu%memory_bytes(), nshare + 1, gpu%shares_host_memory()) >= SMALL_SHARE )
            nshare = nshare + 1
        end do
        share  = gpu_share_bytes(gpu%memory_bytes(), nshare, gpu%shares_host_memory())
        padded = 0
        do m = 64, 1024, 4
            call rec_device_fit(m, share, gpu%largest_buffer_bytes(), status, need, room)
            if( status /= REC_FIT_OK ) exit
            padded = m
        end do
        n = padded / 2
        ! three sharers at least, so that fewer can keep the operators: a device too small for three such shares has
        ! nothing to plant, which is the machine's and no fault of the pass
        if( nshare < 3 )then
            write(*,'(A)') label//': the device holds '//int2str(nshare)//' share(s) of the planted size, three are needed: '//&
                &'nothing to plant'
            return
        endif
        call assert_true(padded >= 104, label//': '//int2str(nshare)//' sharers leave a share that holds a solve at a '//&
            &'padded box of '//int2str(padded))
        if( padded < 104 ) return
        call assert_false(rec_device_hold_fit(padded, share - rec_device_resident_bytes(padded), &
            &nu_filter_device_bytes(n, NU_DEVICE_LABELS)), label//': that share has no room for a state''s operators')
        call set_gpu_library_state(.false., START_CAP(1))
        call pass%open(key, nshare)
        call pass%lend_rec_device(padded, pcg)
        call assert_true(allocated(pcg), label//': the solve stays on the card')
        if( allocated(pcg) )then
            call pass%hold_rec_operators(padded, n, NU_DEVICE_LABELS, pcg)
            call assert_false(pcg%holds(), label//': the operators are not kept, each solve loads its own')
            call pass%release_rec_operators(pcg)
        endif
        call pass%return_rec_device(pcg)
        call pass%lend_nu_filter(n, NU_DEVICE_LABELS, nud)
        call assert_true(allocated(nud), label//': the filter''s bank fits beside the solve''s resident vectors')
        call pass%return_nu_filter(nud)
        ! Find the tightest share for this model while the solve's vectors are still resident.
        do model_sharers = nshare, 1, -1
            model_share = gpu_share_bytes(gpu%memory_bytes(), model_sharers, gpu%shares_host_memory())
            room = model_share - rec_device_resident_bytes(padded)
            call projector_volume_fit(n, padded, KBWINSZ, room, gpu%largest_buffer_bytes(), status, need)
            if( status == PROJ_FIT_OK ) exit
        end do
        call assert_true(model_sharers > 0, label//': the model fits on the device')
        if( model_sharers < nshare .and. key == 'auto' )then
            call pass%lend_projector(n, padded, proj)
            call assert_false(allocated(proj), label//': the projector falls back on the smaller share')
            call pass%return_projector(proj)
        endif
        k = pass%assemble_at_once(n, NU_DEVICE_LABELS, nshare)
        call assert_true(k >= 1 .and. k < nshare, label//': fewer sharers, '//int2str(k)//', keep the operators')
        call pass%close(peak, cached)
        call assert_true(peak > 0_int64 .and. peak <= share, label//': the library''s peak is within the planted share')
        call check_state(label//', closed', .false., START_CAP(1))
        if( model_sharers > 0 )then
            call pass%open(key, model_sharers)
            call pass%lend_rec_device(padded, pcg)
            call assert_true(allocated(pcg), label//': the solve stays on the card at the model share')
            call pass%return_rec_device(pcg)
            call pass%lend_projector(n, padded, proj)
            call assert_true(allocated(proj), label//': the model fits beside the solve''s resident vectors')
            call pass%return_projector(proj)
            call pass%close(peak, cached)
            call assert_true(peak > 0_int64 .and. peak <= model_share, label//': the peak is within the model share')
            call check_state(label//', after the model', .false., START_CAP(1))
        endif
        if( k < 1 .or. k >= nshare ) return
        call pass%open(key, k)
        call pass%lend_rec_device(padded, pcg)
        call assert_true(allocated(pcg), label//': '//int2str(k)//' sharers: the solve is on the card')
        if( allocated(pcg) )then
            call pass%hold_rec_operators(padded, n, NU_DEVICE_LABELS, pcg)
            call assert_true(pcg%holds(), label//': and its operators are kept, as the pass answered')
            call pass%release_rec_operators(pcg)
        endif
        call pass%return_rec_device(pcg)
        call pass%close(peak, cached)
        call pass%open(key, k + 1)
        call pass%lend_rec_device(padded, pcg)
        call assert_true(allocated(pcg), label//': one sharer more: the solve is on the card')
        if( allocated(pcg) )then
            call pass%hold_rec_operators(padded, n, NU_DEVICE_LABELS, pcg)
            call assert_false(pcg%holds(), label//': without its operators')
            call pass%release_rec_operators(pcg)
        endif
        call pass%return_rec_device(pcg)
        call pass%close(peak, cached)
        call check_state(label//', after the counts', .false., START_CAP(1))
    end subroutine test_master_pass_small_share

    ! the cache is given back while a session is open and again after it: a release between two sessions' kills does
    ! not make the next one skip the library
    subroutine test_release_nested
        character(len=*), parameter :: LABEL = 'a release under an open session'
        type(gpu_session) :: outer, inner
        character(len=:), allocatable :: message
        integer(int64) :: active, cached
        integer        :: st
        call set_gpu_library_state(.false., START_CAP(1))
        call release_gpu_cache(active, cached)
        call release_gpu_cache(active, cached)
        call assert_true(active == -1_int64, LABEL//': no session since the last release, no call')
        call outer%new(st, message)
        call assert_true(st == 0, LABEL//': the outer session opens')
        call inner%new(st, message)
        call assert_true(st == 0, LABEL//': the inner session opens')
        call inner%kill
        call release_gpu_cache(active, cached)
        call assert_true(active >= 0_int64, LABEL//': the cache is given back after the inner session')
        call release_gpu_cache(active, cached)
        call assert_true(active >= 0_int64, LABEL//': and again while the outer session is open')
        call outer%kill
        call release_gpu_cache(active, cached)
        call assert_true(active >= 0_int64, LABEL//': and once after the outer session''s kill')
        call release_gpu_cache(active, cached)
        call assert_true(active == -1_int64, LABEL//': then no more')
        call check_state(LABEL//', after both kills', .false., START_CAP(1))
    end subroutine test_release_nested

    ! a device whose owner opened no session is refused and changes nothing
    subroutine test_no_session( gpu )
        type(gpu_device), intent(in) :: gpu
        type(gpu_budget),        target      :: budget
        type(gpu_traffic),       target      :: traffic
        class(ptcl_prep_device), allocatable :: prep
        character(len=:),        allocatable :: message
        integer :: status
        call set_gpu_library_state(.false., START_CAP(2))
        call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        call traffic%new
        call make_ptcl_prep_device(budget, traffic, prep, status, message)
        call assert_true(status /= 0 .and. .not. allocated(prep), 'a device without a session is refused: '//message)
        call check_state('a device without a session', .false., START_CAP(2))
        call traffic%kill
        call budget%kill
    end subroutine test_no_session

    subroutine check_state( label, expect_gpu, expect_cap )
        character(len=*), intent(in) :: label
        logical,          intent(in) :: expect_gpu
        integer(int64),   intent(in) :: expect_cap
        integer(int64) :: limit
        logical        :: on_gpu
        call gpu_library_state(on_gpu, limit)
        call assert_true(on_gpu .eqv. expect_gpu, label//': the default device as expected')
        call assert_true(limit == expect_cap, label//': the cache limit as expected')
    end subroutine check_state

    function name_of( which ) result( name )
        integer, intent(in) :: which
        character(len=12) :: name
        select case( which )
            case(1)
                name = 'view'
            case(2)
                name = 'match'
            case(3)
                name = 'preparation'
            case DEFAULT
                name = 'insertion'
        end select
    end function name_of

end module simple_gpu_lifetime_tester
