!@descr: the role of the program a process runs (public, stream or internal), set once by its front door
module simple_exec_role
implicit none

public :: EXEC_ROLE_PUBLIC, EXEC_ROLE_STREAM, EXEC_ROLE_INTERNAL, set_exec_role, exec_role
private

integer, parameter :: EXEC_ROLE_PUBLIC   = 1 ! a program of the public UI: its run directory, log and job history
integer, parameter :: EXEC_ROLE_STREAM   = 2 ! a stream program: dir_exec names its run directory as given
integer, parameter :: EXEC_ROLE_INTERNAL = 3 ! a part, a lane or an internal job: no run directory, log or history

! every parameters setup of the process reads it, and so do the processes forked from it
integer :: process_role = EXEC_ROLE_PUBLIC

contains

    ! the front door's choice, from the entry of the program it runs, before the command line is parsed
    subroutine set_exec_role( role )
        integer, intent(in) :: role
        process_role = role
    end subroutine set_exec_role

    integer function exec_role()
        exec_role = process_role
    end function exec_role

end module simple_exec_role
