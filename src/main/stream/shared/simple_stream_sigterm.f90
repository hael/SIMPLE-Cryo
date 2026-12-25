!@descr: SIGTERM for the stream stages: a handler that only records the request, polled by the commanders and long stage steps
! The flag lets stages finish a write before stopping. A forked stage keeps the
! handler until exit so a repeated stop cannot interrupt cleanup. In-process
! callers restore the default. The master also handles Ctrl-C this way.
module simple_stream_sigterm
use, intrinsic :: iso_c_binding, only: c_funptr, c_null_funptr
use simple_posix,                only: SIGTERM, SIGINT, c_signal
implicit none

public :: install_sigterm_handler, restore_sigterm_handler, sigterm_received, retain_stage_sigterm_handler
private

logical, volatile :: l_sigterm = .false. ! set asynchronously by on_sigterm
logical :: l_forked_stage = .false.
logical :: l_sigint       = .false. ! SIGINT is routed to on_sigterm too

contains

    subroutine install_sigterm_handler( also_sigint )
        logical, optional, intent(in) :: also_sigint
        l_sigterm = .false.
        l_sigint  = .false.
        if( present(also_sigint) ) l_sigint = also_sigint
        call signal(SIGTERM, on_sigterm)
        if( l_sigint ) call signal(SIGINT, on_sigterm)
    end subroutine install_sigterm_handler

    ! Only the forked stage calls this. The master can repeat SIGTERM while the
    ! child closes its log and finishes memory monitoring after the commander returns.
    subroutine retain_stage_sigterm_handler()
        l_forked_stage = .true.
    end subroutine retain_stage_sigterm_handler

    ! Restore the defaults for the master and commanders called in process.
    subroutine restore_sigterm_handler()
        type(c_funptr) :: previous
        if( l_forked_stage ) return
        previous = c_signal(SIGTERM, c_null_funptr)
        if( l_sigint ) previous = c_signal(SIGINT, c_null_funptr)
        l_sigint = .false.
    end subroutine restore_sigterm_handler

    logical function sigterm_received()
        sigterm_received = l_sigterm
    end function sigterm_received

    subroutine on_sigterm()
        l_sigterm = .true.
    end subroutine on_sigterm

end module simple_stream_sigterm
