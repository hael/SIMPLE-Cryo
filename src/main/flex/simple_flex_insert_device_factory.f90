!@descr: construction of the FLEX M-step insertion device for an open pass
module simple_flex_insert_device_factory
use simple_flex_insert_device, only: flex_insert_device
use simple_gpu_device,         only: gpu_session
use simple_gpu_budget,         only: gpu_budget
use simple_gpu_traffic,        only: gpu_traffic
#ifdef USE_MLX
use simple_flex_insert_device_mlx, only: flex_insert_device_mlx
#endif
implicit none
private
public :: make_flex_insert_device

contains

    subroutine make_flex_insert_device( session, budget, traffic, device, status, message )
        type(gpu_session),         target,      intent(inout) :: session
        type(gpu_budget),          target,      intent(inout) :: budget
        type(gpu_traffic),         target,      intent(inout) :: traffic
        class(flex_insert_device), allocatable, intent(out)   :: device
        integer,                                intent(out)   :: status
        character(len=:),          allocatable, intent(out)   :: message
#ifdef USE_MLX
        type(flex_insert_device_mlx), allocatable :: impl
        status = 1
        message = 'no open GPU session for FLEX insertion'
        if( .not. session%is_open() ) return
        allocate(impl)
        call impl%new(budget, traffic, status, message)
        if( status == 0 ) call move_alloc(impl,device)
#else
        status = 1
        message = 'built without MLX'
#endif
    end subroutine make_flex_insert_device

end module simple_flex_insert_device_factory
