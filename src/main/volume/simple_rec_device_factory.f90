!@descr: constructs the reconstruction master's device behind the PCG port within the route and budget opened for it
module simple_rec_device_factory
use, intrinsic :: iso_fortran_env, only: int64
use simple_compute_route,          only: compute_route
use simple_gpu_device,             only: gpu_session
use simple_gpu_traffic,            only: gpu_traffic
use simple_gpu_budget,             only: gpu_budget
use simple_rec_device,             only: rec_device, rec_device_resident_bytes, rec_device_cache_bytes, rec_device_held_bytes,&
    &rec_device_hold_fit
#ifdef USE_MLX
use simple_rec_device_mlx, only: rec_device_mlx
#endif
implicit none
private
public :: make_rec_device, plan_rec_fft, allow_rec_hold, release_rec_hold, rec_device_sharers

contains

    ! The device of a padded lattice of padded voxels a side, on a GPU route opened for the master (open_gpu_route)
    ! within its budget and the step's session, counting on traffic; all three must outlive it. A padded set that the
    ! budget does not hold solves on the host under any key; a device the library refuses falls back (a refusal under
    ! mlx=yes). device is then not allocated, and the session's owner still closes it
    subroutine make_rec_device( session, route, budget, padded, traffic, device, proven )
        type(gpu_session), target,      intent(inout) :: session
        type(compute_route),            intent(inout) :: route
        type(gpu_budget),               intent(inout) :: budget
        integer,                        intent(in)    :: padded
        type(gpu_traffic), target,      intent(inout) :: traffic
        class(rec_device), allocatable, intent(out)   :: device
        logical,           optional,    intent(in)    :: proven ! a device of this size opened in this process before
#ifdef USE_MLX
        type(rec_device_mlx), allocatable :: made
        character(len=:),     allocatable :: message
        integer(int64) :: cache
        integer        :: status
#endif
        if( .not. route%on_gpu() ) return
#ifdef USE_MLX
        call plan_rec_fft(padded, budget, route, cache)
        if( .not. route%on_gpu() ) return
        allocate(made)
        call made%new(session, padded, cache, traffic, status, message, proven)
        if( status == 0 )then
            call move_alloc(made, device)
        else
            call made%kill()
            call route%fall_back(message)
        endif
#else
        call route%fall_back('built without MLX')
#endif
    end subroutine make_rec_device

    ! Lets the device keep a state's operators from their finalize to their last solve where they fit: beside the
    ! solve's peak, and beside the bytes another device takes while they live (beside: the nonuniform filter's bank;
    ! 0 without). held: the bytes put on the budget for them, 0 when the device keeps none; an unknown share refuses
    ! nothing. release_rec_hold takes them back
    subroutine allow_rec_hold( device, budget, padded, beside, held )
        class(rec_device), intent(inout) :: device
        type(gpu_budget),  intent(inout) :: budget
        integer,           intent(in)    :: padded
        integer(int64),    intent(in)    :: beside
        integer(int64),    intent(out)   :: held
        held = 0_int64
        if( .not. rec_device_hold_fit(padded, budget%room_bytes(), beside) ) return
        call device%allow_hold(.true.)
        if( .not. device%holds() ) return
        held = rec_device_held_bytes(padded)
        call budget%hold_resident(held)
    end subroutine allow_rec_hold

    ! the kept operators released on the device and their bytes on the budget
    subroutine release_rec_hold( device, budget, held )
        class(rec_device), intent(inout) :: device
        type(gpu_budget),  intent(inout) :: budget
        integer(int64),    intent(inout) :: held
        call device%allow_hold(.false.)
        if( held > 0_int64 ) call budget%hold_resident(-held)
        held = 0_int64
    end subroutine release_rec_hold

    ! The processes that may each solve a state on a device of device_bytes at once (largest buffer largest; a device
    ! below 1 byte is unknown and refuses nothing), of at most `most`: the most whose share holds the solve with the
    ! state's operators kept beside what another device takes meanwhile (beside); where no count keeps them, the most
    ! whose share holds the solve; 0 where the solve fits no share, not even the device alone
    pure integer function rec_device_sharers( device_bytes, largest, shares_host, padded, beside, most ) result( k )
        use simple_gpu_budget, only: gpu_share_bytes
        use simple_rec_device, only: rec_device_fit, REC_FIT_OK
        integer(int64), intent(in) :: device_bytes, largest, beside
        logical,        intent(in) :: shares_host
        integer,        intent(in) :: padded, most
        integer(int64) :: share, need, room
        integer        :: status, ksolve
        k = max(1, most)
        if( device_bytes < 1_int64 ) return
        ksolve = 0
        do k = max(1, most), 1, -1
            share = gpu_share_bytes(device_bytes, k, shares_host)
            call rec_device_fit(padded, share, largest, status, need, room)
            if( status /= REC_FIT_OK ) cycle
            if( ksolve == 0 ) ksolve = k
            if( rec_device_hold_fit(padded, share - rec_device_resident_bytes(padded), beside) ) return
        end do
        k = ksolve
    end function rec_device_sharers

    ! A single half on the budget: the fit (rec_device_fit) of the padded set within the share and the largest buffer,
    ! the resident vectors held, and the cap of the cache it keeps, what the share leaves (zero at an exact fit); where
    ! the padded set does not fit, the master solves on the host under any key (no_room), with the bytes
    subroutine plan_rec_fft( padded, budget, route, cache )
        use simple_rec_device, only: rec_device_fit, REC_FIT_COUNTER, REC_FIT_BUFFER, REC_FIT_SHARE
        integer,             intent(in)    :: padded
        type(gpu_budget),    intent(inout) :: budget
        type(compute_route), intent(inout) :: route
        integer(int64),      intent(out)   :: cache
        integer(int64) :: share, need, room
        integer        :: status
        cache = 0
        share = -1_int64
        if( budget%device_memory() > 0 ) share = budget%share_bytes()
        call rec_device_fit(padded, share, budget%largest_buffer(), status, need, room)
        select case( status )
            case( REC_FIT_COUNTER )
                if( padded < 1 )then
                    call route%fall_back('invalid padded FFT size')
                else
                    call route%no_room('padded FFT working set exceeds the byte counter')
                endif
            case( REC_FIT_BUFFER )
                call route%no_room('padded FFT exceeds the maximum GPU buffer size')
            case( REC_FIT_SHARE )
                call route%no_room('padded reconstruction exceeds the GPU memory budget: the master step (PCG) needs '//&
                    &bytes_gb(need)//' GB against a share of '//bytes_gb(share)//' GB')
            case DEFAULT
                call budget%hold_resident(rec_device_resident_bytes(padded))
                cache = min(rec_device_cache_bytes(padded), budget%cache_bytes())
                if( room >= 0_int64 ) cache = min(cache, room)
        end select

    contains

        function bytes_gb( n ) result( str )
            integer(int64), intent(in) :: n
            character(len=:), allocatable :: str
            character(len=16) :: buf
            write(buf,'(f0.2)') real(n) / 1.e9
            str = trim(buf)
        end function bytes_gb

    end subroutine plan_rec_fft

end module simple_rec_device_factory
