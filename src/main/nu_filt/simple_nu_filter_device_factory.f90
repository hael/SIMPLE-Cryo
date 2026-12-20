!@descr: makes the nonuniform filter's device behind its port; the one file of this folder that knows the build option
module simple_nu_filter_device_factory
use, intrinsic :: iso_fortran_env, only: int64
use simple_nu_filter_device,       only: nu_filter_device
use simple_gpu_traffic,            only: gpu_traffic
#ifdef USE_MLX
use simple_nu_filter_device_mlx, only: nu_filter_device_mlx
#endif
implicit none

public :: make_nu_filter_device
private

contains

    ! The filter's device on the GPU, a spectrum at most largest_buffer bytes (negative: unknown); it counts on
    ! traffic, which must outlive it. status 0: device is allocated; otherwise it is not and message says why (a
    ! build without MLX, no session holding the GPU)
    subroutine make_nu_filter_device( largest_buffer, traffic, device, status, message )
        integer(int64),                       intent(in)    :: largest_buffer
        type(gpu_traffic),       target,      intent(inout) :: traffic
        class(nu_filter_device), allocatable, intent(out)   :: device
        integer,                              intent(out)   :: status
        character(len=:),        allocatable, intent(out)   :: message
#ifdef USE_MLX
        type(nu_filter_device_mlx), allocatable :: made
        allocate(made)
        call made%new(largest_buffer, traffic, status, message)
        if( status == 0 )then
            call move_alloc(made, device)
        else
            call made%kill
            deallocate(made)
        endif
#else
        status  = 1
        message = 'built without MLX'
#endif
    end subroutine make_nu_filter_device

end module simple_nu_filter_device_factory
