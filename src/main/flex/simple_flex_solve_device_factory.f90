!@descr: construction of the FLEX M-step solve device for an open pass
module simple_flex_solve_device_factory
use simple_flex_solve_device, only: flex_solve_device
use simple_gpu_device,        only: gpu_session
use simple_gpu_budget,        only: gpu_budget
use simple_gpu_traffic,       only: gpu_traffic
#ifdef USE_MLX
use simple_flex_solve_device_mlx, only: flex_solve_device_mlx, test_solve_action
#else
use simple_flex_solve_device, only: pcg_workspace
#endif
implicit none
private
public :: make_flex_solve_device, test_solve_action

contains

    subroutine make_flex_solve_device( session, budget, traffic, device, status, message )
        type(gpu_session),        target,      intent(inout) :: session
        type(gpu_budget),         target,      intent(inout) :: budget
        type(gpu_traffic),        target,      intent(inout) :: traffic
        class(flex_solve_device), allocatable, intent(out)   :: device
        integer,                               intent(out)   :: status
        character(len=:),         allocatable, intent(out)   :: message
#ifdef USE_MLX
        type(flex_solve_device_mlx), allocatable :: impl
        status = 1
        message = 'no open GPU session for FLEX solve'
        if( .not. session%is_open() ) return
        allocate(impl)
        call impl%new(budget, traffic, status, message)
        if( status == 0 ) call move_alloc(impl,device)
#else
        status = 1
        message = 'built without MLX'
#endif
    end subroutine make_flex_solve_device

#ifndef USE_MLX
    subroutine test_solve_action( work, probe, response, pre, gram, folded )
        class(pcg_workspace),       intent(inout) :: work
        real, contiguous,           intent(in)    :: probe(:,:,:,:)
        real, contiguous,           intent(out)   :: response(:,:,:,:)
        real, contiguous, optional, intent(out)   :: pre(:,:,:,:), gram(:,:,:,:), folded(:,:,:,:)
        error stop 'FLEX device action requested without MLX'
    end subroutine test_solve_action
#endif

end module simple_flex_solve_device_factory
