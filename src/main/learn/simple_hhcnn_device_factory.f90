!@descr: construction of the students' network device for an open GPU session
module simple_hhcnn_device_factory
use simple_hhcnn_device, only: hhcnn_device
use simple_gpu_device,   only: gpu_session
use simple_gpu_budget,   only: gpu_budget
use simple_gpu_traffic,  only: gpu_traffic
#ifdef USE_MLX
use simple_hhcnn_device_mlx, only: hhcnn_device_mlx
#endif
implicit none

public :: make_hhcnn_device
private

contains

    ! The device of a network for the session's pass, charging budget and counting on traffic; status 0, or a
    ! refusal with its reason and device left unallocated
    subroutine make_hhcnn_device( session, budget, traffic, device, status, message )
        type(gpu_session),   target,      intent(inout) :: session
        type(gpu_budget),    target,      intent(inout) :: budget
        type(gpu_traffic),   target,      intent(inout) :: traffic
        class(hhcnn_device), allocatable, intent(out)   :: device
        integer,                          intent(out)   :: status
        character(len=:),    allocatable, intent(out)   :: message
#ifdef USE_MLX
        type(hhcnn_device_mlx), allocatable :: impl
        allocate(impl)
        call impl%new(session, budget, traffic, status, message)
        if( status == 0 ) call move_alloc(impl, device)
#else
        status  = 1
        message = 'built without MLX'
#endif
    end subroutine make_hhcnn_device

end module simple_hhcnn_device_factory
