!@descr: tests of the record a lane leaves for a state it assembled: its round trip to the bit and the stops of its reader
! A record that is missing, or of another state or iteration, stops the reader: each of these is read in a process of
! its own, beside one that reads the record it was written for.
module simple_rec3D_exec_tester
use simple_string,          only: string
use simple_cmdline,         only: cmdline
use simple_syslib,          only: file_exists
use simple_refine3D_fnames, only: refine3D_rec_state_record_fname
use simple_rec3D_exec,      only: rec_state_outcome, write_rec_state_record, read_rec_state_record
use simple_forked_process,  only: forked_process, FORK_STATUS_FAILED, FORK_STATUS_STOPPED
use simple_test_utils,      only: assert_true, assert_false, assert_int, enter_fixture, leave_fixture, tests_failed
implicit none

public :: run_all_rec3D_exec_tests
private

integer, parameter :: STATE_REC = 2, ITER_REC = 7

! reads the record of a state and iteration in a process of its own
type, extends(forked_process) :: record_reader
    integer :: state = 0, iter = 0
  contains
    procedure :: execute => read_in_child
end type record_reader

contains

    subroutine run_all_rec3D_exec_tests()
        write(*,'(A)') '**** running all state assembly record tests ****'
        call test_state_record_round_trip()
        call test_state_record_stops()
    end subroutine run_all_rec3D_exec_tests

    ! what a lane made of a state comes back to the bit, whatever the reals, and the record goes once read
    subroutine test_state_record_round_trip()
        type(rec_state_outcome) :: made(2), back
        type(string)            :: cwd_saved, root, fname
        integer                 :: nfail0, i
        write(*,'(A)') 'test_state_record_round_trip'
        nfail0 = tests_failed
        call enter_fixture('rec_state_record', cwd_saved, root)
        made(1)%res0143   = nearest(5.8671875, 1.)
        made(1)%res05     = 7.04
        made(1)%cfar      = 0.5517
        made(1)%align_lp  = tiny(1.)
        made(1)%npop      = [172, 163]
        made(1)%l_written = .true.
        made(2)%res0143   = 0.
        made(2)%res05     = -1.5e-7
        made(2)%cfar      = huge(1.)
        made(2)%align_lp  = 12.3456789
        made(2)%npop      = [0, 1000000]
        made(2)%l_carried = .true.
        fname = refine3D_rec_state_record_fname(STATE_REC)
        do i = 1, 2
            call write_rec_state_record(STATE_REC, ITER_REC, made(i))
            call assert_true(file_exists(fname), 'the record is under its state''s name')
            call read_rec_state_record(STATE_REC, ITER_REC, back)
            call assert_true(transfer(back%res0143, 1) == transfer(made(i)%res0143, 1) .and.&
                &transfer(back%res05, 1) == transfer(made(i)%res05, 1), 'both resolutions to the bit')
            call assert_true(transfer(back%cfar, 1) == transfer(made(i)%cfar, 1) .and.&
                &transfer(back%align_lp, 1) == transfer(made(i)%align_lp, 1), 'cfar and the matching low-pass to the bit')
            call assert_true(all(back%npop == made(i)%npop), 'the halves'' particles')
            call assert_true((back%l_written .eqv. made(i)%l_written) .and. (back%l_carried .eqv. made(i)%l_carried),&
                &'written and carried')
            call assert_false(file_exists(fname), 'the record goes once it was read')
        enddo
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_state_record_round_trip

    ! the reader takes the record of its state and iteration and stops on any other: an earlier iteration's, another
    ! state's name, none
    subroutine test_state_record_stops()
        integer,           parameter :: NREADERS         = 4
        integer,           parameter :: STATES(NREADERS) = [STATE_REC, STATE_REC, STATE_REC + 1, STATE_REC]
        integer,           parameter :: ITERS(NREADERS)  = [ITER_REC + 1, ITER_REC - 1, ITER_REC, ITER_REC]
        integer,           parameter :: EXPECTED(NREADERS) = [FORK_STATUS_FAILED, FORK_STATUS_FAILED, FORK_STATUS_FAILED,&
            &FORK_STATUS_STOPPED]
        character(len=56), parameter :: SAYS(NREADERS) = [character(len=56) ::&
            &'a record of the iteration before stops the reader',&
            &'a record of a later iteration stops it',&
            &'a state without a record stops it',&
            &'the record of its state and iteration is read']
        type(record_reader)     :: readers(NREADERS)
        type(rec_state_outcome) :: made
        class(cmdline), allocatable :: cline
        type(string) :: cwd_saved, root
        integer      :: nfail0, i
        write(*,'(A)') 'test_state_record_stops'
        nfail0 = tests_failed
        call enter_fixture('rec_state_record_stops', cwd_saved, root)
        made%l_written = .true.
        call write_rec_state_record(STATE_REC, ITER_REC, made)
        allocate(cline)
        do i = 1, NREADERS
            readers(i)%state = STATES(i)
            readers(i)%iter  = ITERS(i)
            call readers(i)%start(name=string('REC_STATE_RECORD_READER'), cline=cline)
            call readers(i)%await_final_status()
            call assert_int(EXPECTED(i), readers(i)%status(), trim(SAYS(i)))
            call readers(i)%destroy
        enddo
        call cline%kill
        deallocate(cline)
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_state_record_stops

    subroutine read_in_child( self, cline )
        class(record_reader), intent(inout) :: self
        class(cmdline),       intent(inout) :: cline
        type(rec_state_outcome) :: back
        call read_rec_state_record(self%state, self%iter, back)
    end subroutine read_in_child

end module simple_rec3D_exec_tester
