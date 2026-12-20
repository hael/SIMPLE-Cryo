!@descr: constructs the reconstruction master's device behind the PCG port within the route and budget opened for it
module simple_rec_device_factory
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: logfhandle
use simple_compute_route,          only: compute_route
use simple_gpu_device,             only: gpu_session
use simple_gpu_traffic,            only: gpu_traffic
use simple_gpu_budget,             only: gpu_budget
use simple_rec_device,             only: rec_device, rec_device_resident_bytes, rec_device_cache_bytes
#ifdef USE_MLX
use simple_rec_device_mlx, only: rec_device_mlx
#endif
implicit none
private
public :: make_rec_device, plan_rec_fft

contains

    ! The device of a padded lattice of padded voxels a side, on a GPU route opened for the master (open_gpu_route)
    ! within its budget and the step's session, counting on traffic; all three must outlive it. A padded set that the
    ! budget does not hold, or a device the library refuses, falls back (a refusal under mlx=yes): device is then not
    ! allocated, and the session's owner still closes it
    subroutine make_rec_device( session, route, budget, padded, traffic, device )
        type(gpu_session), target,      intent(inout) :: session
        type(compute_route),            intent(inout) :: route
        type(gpu_budget),               intent(inout) :: budget
        integer,                        intent(in)    :: padded
        type(gpu_traffic), target,      intent(inout) :: traffic
        class(rec_device), allocatable, intent(out)   :: device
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
        call made%new(session, padded, cache, traffic, status, message)
        if( status == 0 )then
            call move_alloc(made, device)
            write(logfhandle,'(A,I0,A,I0)') '>>> PCG GPU padded FFT side=', padded, ' cache bytes=', cache
        else
            call made%kill()
            call route%fall_back(message)
        endif
#else
        call route%fall_back('built without MLX')
#endif
    end subroutine make_rec_device

    ! A single half on the budget: the fit (rec_device_fit) of the padded set within the share and the largest buffer,
    ! the resident vectors held, and the cap of the cache it keeps, what the share leaves (zero at an exact fit); the
    ! route falls back, with the bytes, where the padded set does not fit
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
                    call route%fall_back('padded FFT working set exceeds the byte counter')
                endif
            case( REC_FIT_BUFFER )
                call route%fall_back('padded FFT exceeds the maximum GPU buffer size')
            case( REC_FIT_SHARE )
                call route%fall_back('padded reconstruction exceeds the GPU memory budget: the master step (PCG) needs '//&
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
