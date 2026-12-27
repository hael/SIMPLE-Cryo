!@descr: this process's one pool of resident lanes, borrowed by the queue environments and stopped at the program's end
! A lane keeps its process, and so its process id, from its start to the end of the program: every run on the local
! queue borrows the same lanes, one pass at a time, in the layout it asks for. The programs stop the pool as their
! last step; where one ends without it, the end of the JOB pipes and the lanes' watchdog end them.
module simple_qsys_process_pool
use, intrinsic :: iso_fortran_env, only: int64
use simple_error,                  only: simple_exception
use simple_string,                 only: string
use simple_defs_qsys,              only: RESIDENT_REST_TIMEOUT_MS
use simple_qsys_resident,          only: qsys_resident
implicit none

public :: borrow_process_pool, process_pool_footprint, process_pool_exchange_bytes, rest_process_pool, stop_process_pool
public :: process_pool_exchange_resident
public :: forget_process_pool
private
#include "simple_local_flags.inc"

type(qsys_resident), allocatable, target, save :: process_pool

contains

    ! the process's lanes of the program argv, nlanes of them taking parts of nthr threads; the lanes missing are
    ! started, and all of them when the pool runs another program. nstarted: the lanes started now; nlanes_was and
    ! nthr_was: those that took parts before and their threads. A lane that cannot start stops the program
    subroutine borrow_process_pool( argv, nlanes, nthr, pool, nstarted, nlanes_was, nthr_was )
        class(string),                intent(in)  :: argv(:)
        integer,                      intent(in)  :: nlanes, nthr
        type(qsys_resident), pointer, intent(out) :: pool
        integer,                      intent(out) :: nstarted, nlanes_was, nthr_was
        integer :: nspawned
        logical :: ok
        if( allocated(process_pool) )then
            if( .not. process_pool%runs(argv) ) call stop_process_pool
        endif
        nspawned   = 0
        nlanes_was = 0
        nthr_was   = 0
        if( allocated(process_pool) )then
            nspawned   = process_pool%get_nspawned()
            nlanes_was = process_pool%get_nlanes()
            nthr_was   = process_pool%get_nthr()
            call process_pool%set_layout(nlanes, ok, nthr)
        else
            allocate(process_pool)
            call process_pool%new(argv, nlanes, ok, nthr=nthr)
        endif
        if( .not. ok ) THROW_HARD(process_pool%get_failure())
        nstarted = process_pool%get_nspawned() - nspawned
        pool => process_pool
    end subroutine borrow_process_pool

    ! the memory this process's waiting lanes hold (bytes): its next parts run in them
    integer(int64) function process_pool_footprint()
        process_pool_footprint = 0_int64
        if( allocated(process_pool) ) process_pool_footprint = process_pool%get_idle_footprint()
    end function process_pool_footprint

    ! the bytes of the shared exchange backing this process's pool holds, 0 for none
    integer(int64) function process_pool_exchange_bytes()
        process_pool_exchange_bytes = 0_int64
        if( allocated(process_pool) ) process_pool_exchange_bytes = process_pool%get_exchange_bytes()
    end function process_pool_exchange_bytes

    ! what of that backing counts in this process's footprint (bytes)
    integer(int64) function process_pool_exchange_resident()
        process_pool_exchange_resident = 0_int64
        if( allocated(process_pool) ) process_pool_exchange_resident = process_pool%get_exchange_resident()
    end function process_pool_exchange_resident

    ! a run is over: its lanes give back what it left them and wait for the next one; they have when this returns
    subroutine rest_process_pool
        if( allocated(process_pool) ) call process_pool%rest(RESIDENT_REST_TIMEOUT_MS)
    end subroutine rest_process_pool

    ! the program's end: every lane is stopped and reaped; harmless without a pool and when repeated
    subroutine stop_process_pool
        if( .not. allocated(process_pool) ) return
        call process_pool%kill
        deallocate(process_pool)
    end subroutine stop_process_pool

    ! in a forked child: the parent's lanes are not this process's; a run of its own starts its own
    subroutine forget_process_pool
        if( .not. allocated(process_pool) ) return
        call process_pool%forget
        deallocate(process_pool)
    end subroutine forget_process_pool

end module simple_qsys_process_pool
