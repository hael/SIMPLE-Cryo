!@descr: tests of the resident lanes: frames, command bounds and DONE validation in one process, and the supervised process cases
! The process cases run a forked master (its own session) whose pool starts fixture lanes: this program again, as
! 'test=forked_process dir=<case> --resident', serving parts through the production lane loop with a handler that leaves
! markers, waits at hold markers and, in the exchange cases, publishes through its JOB's exchange ('--part-writer' runs
! it as a script's part). The supervisor acts on the markers, owns every deadline, kills by the recorded pids only and
! checks that no process is left in the case. A fixture part declares itself finished unless marked undeclared.
submodule (simple_qsys_resident) simple_qsys_resident_tester
use, intrinsic :: iso_c_binding,   only: c_char, c_size_t, c_loc
use simple_posix,                  only: c_write, SIGHUP
use simple_defs,                   only: CWD_GLOB
use simple_qsys_resident_frame,    only: DECODE_BAD_SIZE, DECODE_BAD_KIND, DECODE_BAD_FIELD
use simple_defs_qsys,              only: RESIDENT_MAX_COMMAND_CHARS, RESIDENT_MAX_COMMAND_ARGS, RESIDENT_SHUTDOWN_DEADLINE_MS,&
    &RESIDENT_FRAME_JOB, RESIDENT_FRAME_REST, RESIDENT_FRAME_STOP, RESIDENT_JOB_OK, RESIDENT_JOB_REJECTED, RESIDENT_JOB_UNDECLARED,&
    &RESIDENT_ORPHAN_EXIT_CODE, RESIDENT_PART_LOG_FBODY, RESIDENT_FRAME_RESTED
use simple_string_utils,           only: int2str, int2str_pad, posix_quote
use simple_syslib,                 only: self_exe_path, allowed_cpus, cpu_list, file_exists, exec_cmdline, simple_getcwd,&
    &get_process_id, simple_mkdir, simple_rmdir, simple_chmod, del_file
use simple_fileio,                 only: stemname
use simple_cmdline,                only: cmdline
use simple_chash,                  only: chash
use simple_map_reduce,             only: split_nobjs_even
use simple_qsys_local,             only: qsys_local
use simple_qsys_ctrl,              only: qsys_ctrl, dealt_log_name
use simple_qsys_lanes,             only: qsys_lanes
use simple_qsys_resident_lane,     only: qsys_resident_lane, declare_resident_part_finished, LANE_EXIT_OK, LANE_EXIT_CHANNEL
use simple_forked_process,         only: forked_process, FORK_STATUS_RUNNING, FORK_STATUS_STOPPED
use, intrinsic :: iso_fortran_env, only: int8, int32, real32
use simple_defs_fname,             only: JOB_FINISHED_FBODY
use simple_part_layout,            only: part_layout, PX_I4, PX_R4
use simple_part_exchange,          only: part_exchange, part_slot, exchange_bytes
use simple_qsys_resident_lane,     only: resident_job_exchange
use simple_defs_qsys,              only: RESIDENT_JOB_NO_EXCHANGE, RESIDENT_EXCH_WAIT_MS, RESIDENT_MAX_EXCH_CHARS
use simple_test_utils
implicit none
#include "simple_local_flags.inc"

integer, parameter :: NLANES      = 2
integer, parameter :: NPARTS_CASE = 6
integer, parameter :: NPTCLS_CASE = 600
integer, parameter :: NDEALT      = 3     ! the dealt jobs of a round: lane 1 takes jobs 1 and 3, lane 2 job 2
integer, parameter :: IDLE_MS     = 300   ! how long a free lane is watched for a job that is not its own
integer, parameter :: WAIT_MS     = 60000 ! the longest the supervisor waits for one event of a case
integer, parameter :: MARKER_US   = 10000 ! between two looks for a marker
integer, parameter :: REST_US     = 20000 ! how long a fixture lane takes to rest
integer, parameter :: REST_OUT_MS = 50    ! the wait for lanes that do not answer a run's end
! the exchange cases: a part's contribution, its two fields, and the masters' scenarios
integer, parameter :: PX_FAMILY = 9, PX_NELEM = 4096, PX_F_VAL = 1, PX_F_N = 2
integer, parameter :: PX_CARRIERS = 1, PX_ONE_PASS = 2, PX_FAMILIES = 3
! the layout families of the three applications' parts (3D raw parts, 2D class sums, FLEX probe parts) and the
! sizes the families case alternates them at
integer, parameter :: PX_FAM_3D = 3, PX_FAM_2D = 2, PX_FAM_FLEX = 4
integer, parameter :: PX_FAM_SEQ(5)   = [PX_FAM_3D, PX_FAM_2D, PX_FAM_FLEX, PX_FAM_3D, PX_FAM_2D]
integer, parameter :: PX_FAM_NELEM(5) = [4096, 6144, 2048, 4096, 4096]

! the master of a process case, forked: its pool of lanes and the scheduler over six parts
type, extends(forked_process) :: fixture_master
    character(len=:), allocatable :: ctl               ! the case directory: markers and the lanes' working directory
    logical                       :: l_dealt = .false. ! two rounds of dealt jobs instead of a pass of parts
    integer                       :: at_once = NLANES  ! the lanes that run a dealt job at a time
    integer                       :: px_plan = 0       ! an exchange scenario instead (PX_CARRIERS, PX_ONE_PASS, PX_FAMILIES)
  contains
    procedure :: execute => run_fixture_master
end type fixture_master

! a forked child of a master that holds a shared backing: what it maps before and after forgetting the pool
type, extends(forked_process) :: px_child
    type(qsys_resident), pointer     :: pool => null()
    character(len=:),    allocatable :: ctl
  contains
    procedure :: execute => run_px_child
end type px_child

integer, save :: njobs_since_rest = 0 ! of this process, a fixture lane

contains

    ! ================================================================================================
    ! UNIT TESTS (one process)
    ! ================================================================================================

    module subroutine run_all_qsys_resident_tests()
        write(*,'(A)') '**** running all qsys resident tests ****'
        call test_frames()
        call test_command_bounds()
        call test_done_validation()
        call test_last_done_then_hangup()
        call test_dispatch_refuses()
        call test_lane_ended_without_eof()
        call test_schedule_without_lanes()
        call test_repeated_stop()
        call test_layout_of_the_pool()
        call test_rest_is_answered()
        call test_forget()
        call test_allowed_cpus()
        call test_even_lanes()
    end subroutine run_all_qsys_resident_tests

    ! the command line's layout: lanes of the same threads, without an allocation record
    subroutine test_even_lanes()
        type(qsys_lanes) :: lanes
        write(*,'(A)') 'test_even_lanes'
        call lanes%new(3, 4, '')
        call assert_int(3, lanes%lanes(), 'three lanes')
        call assert_int(3, lanes%admitted(), 'all admitted')
        call assert_int(4, lanes%threads(), 'of four threads each')
        call assert_true(lanes%lane_record() == '', 'without an allocation record')
        call lanes%set_admitted(5)
        call assert_int(3, lanes%admitted(), 'never more admitted than lanes')
        call lanes%new(2, 0, 'GPU: yes')
        call assert_int(1, lanes%threads(), 'a lane has one thread at least')
        call assert_true(lanes%lane_record() == 'GPU: yes', 'and carries the record it is given')
        call lanes%kill
    end subroutine test_even_lanes

    ! a lane whose process ended while another holds its DONE pipe sends no end of file: the pool still sees it end
    subroutine test_lane_ended_without_eof()
        type(qsys_resident)       :: pool
        type(framed_pipe)         :: lane_out(NLANES)
        type(qsys_resident_frame) :: none
        type(string)              :: argv(1)
        integer(c_int)            :: lane_ends(2, NLANES)
        integer                   :: kind, ilane, state, code, i
        write(*,'(A)') 'test_lane_ended_without_eof'
        call fake_pool(pool, lane_ends, lane_out)
        argv(1) = 'true'
        pool%slots(1)%pid = spawn_lane(argv, int(lane_ends(1,1)), int(lane_ends(2,1)), -1)
        call assert_true(pool%slots(1)%pid > 0, 'a process takes lane 1''s ends and ends at once')
        call assert_true(pool%dispatch(1, 1_int64, 1, '', 'prg=x', .false., 0_int64), 'lane 1 is given a part')
        ! the end shows after a wait that times out (check_alive): short waits, at most a second in all
        do i = 1, 100
            call pool%wait_event(10, kind, ilane, none)
            if( kind /= RESIDENT_EVENT_NONE ) exit
        enddo
        call assert_true(kind == RESIDENT_EVENT_FAILED .and. ilane == 1, 'its end is seen without an end of file')
        call assert_true(index(pool%get_failure(), 'ended') > 0 .and. index(pool%get_failure(), 'part 1') > 0,&
            &'while it ran part 1')
        call pool%get_lane_exit(1, state, code)
        call assert_true(state == 1 .and. code == 0, 'and it is reaped')
        call close_fake(pool, lane_ends, lane_out)
    end subroutine test_lane_ended_without_eof

    ! the scheduler on a pool without a lane ends at once with a failure instead of waiting
    subroutine test_schedule_without_lanes()
        type(qsys_resident) :: pool
        type(qsys_local), target :: qloc
        type(qsys_ctrl) :: ctrl
        type(chash)     :: job
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: failure
        logical :: ok
        write(*,'(A)') 'test_schedule_without_lanes'
        parts = split_nobjs_even(NPTCLS_CASE, NPARTS_CASE)
        call qloc%new()
        call ctrl%new(string('unused'), qloc, parts, [1, NPARTS_CASE], NLANES, .false.)
        call job%new(4)
        call job%set('prg', 'refine3D')
        call ctrl%schedule_resident(pool, job, ok, failure)
        call assert_false(ok, 'a pool without lanes runs no pass')
        call assert_true(index(failure, 'no idle lane') > 0, 'and says why')
        call job%kill()
        call ctrl%kill()
        call qloc%kill()
        call pool%kill()
    end subroutine test_schedule_without_lanes

    ! every frame decodes to what was encoded; a payload of the wrong size or kind, or with strings outside their
    ! bounds, does not decode
    subroutine test_frames()
        type(qsys_resident_frame) :: a, b
        character(len=:), allocatable :: p
        write(*,'(A)') 'test_frames'
        call a%new_ready(2, 4242)
        call assert_int(DECODE_OK, b%decode(a%encode()), 'READY decodes')
        call assert_true(b%get_kind() == RESIDENT_FRAME_READY .and. b%get_lane() == 2 .and. b%get_pid() == 4242, 'its fields')
        call a%new_job(7_int64, 3, .true., 1234567890123_int64, '/run/RESIDENT_PART_3.log', 'kind: gpu'//new_line('a')//'batch: 8',&
            &'prg=refine3D fromp=201 top=300')
        p = a%encode()
        call assert_int(DECODE_OK, b%decode(p), 'JOB decodes')
        call assert_true(b%get_pass_id() == 7_int64 .and. b%get_part() == 3 .and. b%has_seed(), 'its pass, part and seed flag')
        call assert_true(b%get_seed() == 1234567890123_int64, 'its 64-bit seed')
        call assert_true(b%get_log() == '/run/RESIDENT_PART_3.log', 'its log')
        call assert_true(b%get_allocation() == 'kind: gpu'//new_line('a')//'batch: 8', 'its allocation record')
        call assert_true(b%get_command() == 'prg=refine3D fromp=201 top=300', 'its command')
        call assert_int(DECODE_BAD_SIZE, b%decode(p//'x'), 'a JOB with a byte more does not decode')
        call assert_int(DECODE_BAD_SIZE, b%decode(p(1:len(p)-1)), 'a JOB with a byte less does not decode')
        call a%new_job(7_int64, 3, .false., 0_int64, '', '', 'prg=x', exch='px 12 3 4096')
        call assert_int(DECODE_OK, b%decode(a%encode()), 'a JOB naming a shared exchange decodes')
        call assert_true(b%get_exchange() == 'px 12 3 4096' .and. b%get_command() == 'prg=x', 'its identity, the command last')
        call a%new_job(7_int64, 3, .false., 0_int64, '', '', 'prg=x', exch=repeat('x', RESIDENT_MAX_EXCH_CHARS + 1))
        call assert_int(DECODE_BAD_FIELD, b%decode(a%encode()), 'an exchange identity beyond its bound does not decode')
        call a%new_job(7_int64, 3, .false., 0_int64, '', '', 'prg=x')
        call assert_int(DECODE_OK, b%decode(a%encode()), 'a JOB without a log decodes')
        call assert_true(b%get_allocation() == '', 'nor an allocation record')
        call assert_true(b%get_exchange() == '', 'nor an exchange')
        call assert_false(b%has_seed(), 'and without a seed')
        call a%new_done(7_int64, 3, RESIDENT_JOB_OK, 100_int64, 200_int64, 11_int64, 22_int64, 33_int64, 4096_int64,&
            &-1_int64)
        call assert_int(DECODE_OK, b%decode(a%encode()), 'DONE decodes')
        call assert_true(b%get_part() == 3 .and. b%get_status() == RESIDENT_JOB_OK .and. b%get_rss_end() == 200_int64, 'its fields')
        call assert_true(b%get_t_entry() == 11_int64 .and. b%get_t_return() == 22_int64 .and. b%get_t_release() == 33_int64,&
            &'and its times')
        call assert_true(b%get_gpu_active() == 4096_int64 .and. b%get_gpu_cached() == -1_int64,&
            &'and its GPU sizes, one of them not measured')
        call a%new_stop()
        call assert_int(DECODE_OK, b%decode(a%encode()), 'STOP decodes')
        call assert_int(RESIDENT_FRAME_STOP, b%get_kind(), 'as STOP')
        call a%new_rested()
        call assert_int(DECODE_OK, b%decode(a%encode()), 'RESTED decodes')
        call assert_int(RESIDENT_FRAME_RESTED, b%get_kind(), 'as RESTED')
        call assert_int(DECODE_BAD_SIZE, b%decode(a%encode()//'x'), 'and not with a byte more')
        call assert_int(DECODE_BAD_KIND, b%decode(transfer(99, 'abcd')), 'an unknown kind does not decode')
        call assert_int(DECODE_BAD_SIZE, b%decode('ab'), 'nor a payload shorter than a kind')
        call a%kill()
        call b%kill()
    end subroutine test_frames

    ! a command fits the private parser up to its length and argument count, not one beyond either
    subroutine test_command_bounds()
        type(qsys_resident_frame) :: job
        write(*,'(A)') 'test_command_bounds'
        call job%new_job(1_int64, 1, .false., 0_int64, '', '', command_of(RESIDENT_MAX_COMMAND_ARGS, RESIDENT_MAX_COMMAND_CHARS))
        call assert_true(job%command_fits(), 'a command of the longest length and the most arguments fits')
        call job%new_job(1_int64, 1, .false., 0_int64, '', '', command_of(RESIDENT_MAX_COMMAND_ARGS, RESIDENT_MAX_COMMAND_CHARS + 1))
        call assert_false(job%command_fits(), 'one character more does not')
        call job%new_job(1_int64, 1, .false., 0_int64, '', '', command_of(RESIDENT_MAX_COMMAND_ARGS + 1, 1000))
        call assert_false(job%command_fits(), 'one argument more does not')
        call job%new_job(1_int64, 1, .false., 0_int64, '', '', 'prg=x'//achar(9)//'a=1   b=2')
        call assert_true(job%command_fits(), 'tabs and runs of blanks separate arguments')
        call job%kill()
    end subroutine test_command_bounds

    ! on lanes played by this test: the DONE of the outstanding part counts once; a duplicate, another part's and
    ! an earlier pass's are rejected and complete nothing
    subroutine test_done_validation()
        type(qsys_resident)       :: pool
        type(framed_pipe)         :: lane_out(NLANES)
        type(qsys_resident_frame) :: done
        integer(c_int)            :: lane_ends(2, NLANES)
        integer                   :: kind, ilane
        write(*,'(A)') 'test_done_validation'
        call fake_pool(pool, lane_ends, lane_out)
        call assert_true(pool%dispatch(1, 5_int64, 3, '', 'prg=x part=3', .false., 0_int64), 'part 3 of pass 5 goes to lane 1')
        call send_done(lane_out(1), 5_int64, 4)
        call send_done(lane_out(1), 4_int64, 3)
        call pool%wait_event(1000, kind, ilane, done)
        call assert_int(RESIDENT_EVENT_NONE, kind, 'another part''s and an earlier pass''s DONE complete nothing')
        call assert_int(2, pool%get_nrejected(), 'both are rejected')
        call send_done(lane_out(1), 5_int64, 3)
        call send_done(lane_out(1), 5_int64, 3)
        call pool%wait_event(1000, kind, ilane, done)
        call assert_int(RESIDENT_EVENT_DONE, kind, 'the outstanding part''s DONE completes it')
        call assert_true(ilane == 1 .and. done%get_part() == 3, 'on its lane')
        ! the duplicate was read with the DONE before it: nothing is left to wait for
        call pool%wait_event(0, kind, ilane, done)
        call assert_int(RESIDENT_EVENT_NONE, kind, 'its duplicate completes nothing')
        call assert_int(3, pool%get_nrejected(), 'and is rejected')
        call assert_true(pool%is_idle(1), 'the lane is idle again')
        call close_fake(pool, lane_ends, lane_out)
    end subroutine test_done_validation

    ! a DONE followed by the lane's end: the DONE is returned first, then the failure
    subroutine test_last_done_then_hangup()
        type(qsys_resident)       :: pool
        type(framed_pipe)         :: lane_out(NLANES)
        type(qsys_resident_frame) :: done
        integer(c_int)            :: lane_ends(2, NLANES), rc
        integer                   :: kind, ilane
        write(*,'(A)') 'test_last_done_then_hangup'
        call fake_pool(pool, lane_ends, lane_out)
        call assert_true(pool%dispatch(2, 1_int64, 6, '/x/RESIDENT_PART_6.log', 'prg=x', .false., 0_int64), 'part 6 to lane 2')
        call send_done(lane_out(2), 1_int64, 6)
        call lane_out(2)%kill()
        rc = c_close(lane_ends(2,2))
        lane_ends(2,2) = -1
        call pool%wait_event(1000, kind, ilane, done)
        call assert_int(RESIDENT_EVENT_DONE, kind, 'the last DONE comes first')
        call pool%wait_event(1000, kind, ilane, done)
        call assert_int(RESIDENT_EVENT_FAILED, kind, 'then the end of the lane')
        call assert_true(index(pool%get_failure(), 'lane 2') > 0 .and. index(pool%get_failure(), 'idle') > 0,&
            &'named, ended while idle')
        call close_fake(pool, lane_ends, lane_out)
    end subroutine test_last_done_then_hangup

    ! a command that does not fit, or a lane that is not idle, is refused before anything is written
    subroutine test_dispatch_refuses()
        type(qsys_resident) :: pool
        type(framed_pipe)   :: lane_out(NLANES)
        type(framed_pipe)   :: lane_in
        character(len=:), allocatable :: got
        integer(c_int) :: lane_ends(2, NLANES)
        write(*,'(A)') 'test_dispatch_refuses'
        call fake_pool(pool, lane_ends, lane_out)
        call assert_false(pool%dispatch(1, 1_int64, 1, '', command_of(RESIDENT_MAX_COMMAND_ARGS + 1, 500), .false., 0_int64),&
            &'a command of too many arguments is refused')
        call assert_true(index(pool%get_failure(), 'does not fit') > 0, 'and said so')
        call assert_false(pool%dispatch(1, 1_int64, 1, repeat('l', RESIDENT_MAX_LOG_CHARS + 1), 'prg=x', .false., 0_int64),&
            &'a log path beyond its bound is refused')
        call lane_in%new(int(lane_ends(1,1)), -1, RESIDENT_MAX_FRAME_BYTES)
        call assert_int(FRAME_NONE, lane_in%receive_frame(got), 'nothing reached the lane')
        call assert_true(pool%is_idle(1), 'which stays idle')
        call assert_true(pool%dispatch(1, 1_int64, 1, '', 'prg=x', .false., 0_int64), 'a command that fits is sent')
        call assert_false(pool%dispatch(1, 1_int64, 2, '', 'prg=x', .false., 0_int64), 'a busy lane takes no second part')
        call lane_in%kill()
        call close_fake(pool, lane_ends, lane_out)
    end subroutine test_dispatch_refuses

    ! stopping a pool that never started, or twice, is harmless
    subroutine test_repeated_stop()
        type(qsys_resident) :: pool
        type(string)        :: argv(1)
        logical             :: ok
        write(*,'(A)') 'test_repeated_stop'
        call pool%kill()
        call pool%kill()
        argv(1) = 'true'
        call pool%new(argv, 0, ok)
        call assert_false(ok, 'a pool of no lanes does not start')
        call pool%kill()
        call pool%kill()
        call assert_int(0, pool%get_nlanes(), 'and stops twice without harm')
    end subroutine test_repeated_stop

    ! fewer lanes than were started: the others keep their processes, idle, and take no part of a pass; the layout does
    ! not change while a lane runs a part; a run's end reaches every idle lane as one REST, and the lane stays idle
    subroutine test_layout_of_the_pool()
        type(qsys_resident)       :: pool
        type(framed_pipe)         :: lane_out(NLANES), lane_in(NLANES)
        type(qsys_resident_frame) :: got
        type(string)              :: argv(1)
        character(len=:), allocatable :: payload
        integer(c_int) :: lane_ends(2, NLANES)
        integer        :: i
        logical        :: ok
        write(*,'(A)') 'test_layout_of_the_pool'
        call fake_pool(pool, lane_ends, lane_out)
        call pool%set_layout(1, ok, nthr=7)
        call assert_true(ok, 'the pool takes a layout of one lane')
        call assert_int(1, pool%get_nlanes(), 'one lane takes parts')
        call assert_int(7, pool%get_nthr(), 'of the threads asked for')
        call assert_int(NLANES, pool%get_nstarted(), 'every lane started is still there')
        call assert_true(pool%is_idle(NLANES), 'the last one idle')
        call assert_true(pool%dispatch(1, 1_int64, 1, '', 'prg=x', .false., 0_int64), 'lane 1 takes a part')
        call pool%set_layout(NLANES, ok, nthr=3)
        call assert_false(ok, 'the layout does not change while a lane runs a part')
        call assert_int(1, pool%get_nlanes(), 'and stays what it was')
        call pool%rest(0)
        do i = 1, NLANES
            call lane_in(i)%new(int(lane_ends(1,i)), -1, RESIDENT_MAX_FRAME_BYTES)
        enddo
        call assert_int(FRAME_OK, lane_in(NLANES)%receive_frame(payload), 'a run''s end reaches the idle lane')
        call assert_int(DECODE_OK, got%decode(payload), 'as a frame')
        call assert_int(RESIDENT_FRAME_REST, got%get_kind(), 'REST')
        call assert_true(pool%is_idle(NLANES), 'and the lane stays idle')
        call assert_int(FRAME_OK, lane_in(1)%receive_frame(payload), 'the busy lane has its JOB')
        call assert_int(FRAME_NONE, lane_in(1)%receive_frame(payload), 'and nothing else')
        argv(1) = 'played by the test'
        call assert_true(pool%runs(argv), 'the pool knows its program')
        argv(1) = 'another'
        call assert_false(pool%runs(argv), 'from another')
        call close_fake(pool, lane_ends, lane_out)
    end subroutine test_layout_of_the_pool

    ! a run's end takes the idle lanes' answers before it returns; one that does not come ends the wait at its time
    ! and is taken when it comes, the lane working meanwhile; an answer to no REST fails the lane
    subroutine test_rest_is_answered()
        type(qsys_resident)       :: pool
        type(framed_pipe)         :: lane_out(NLANES)
        type(qsys_resident_frame) :: rested, done
        integer(c_int)            :: lane_ends(2, NLANES)
        integer(int64)            :: t0
        integer                   :: i, kind, ilane
        write(*,'(A)') 'test_rest_is_answered'
        call fake_pool(pool, lane_ends, lane_out)
        call rested%new_rested()
        do i = 1, NLANES
            call assert_int(SEND_OK, lane_out(i)%send_frame(rested%encode()), 'lane '//int2str(i)//' answers')
        enddo
        t0 = monotonic_ns()
        call pool%rest(WAIT_MS)
        call assert_true(monotonic_ns() - t0 < int(WAIT_MS, int64) * 500000_int64, 'a run''s end returns once every lane answered')
        call assert_true(all(pool%slots(:)%nresting == 0), 'with every answer taken')
        t0 = monotonic_ns()
        call pool%rest(REST_OUT_MS)
        call assert_true(monotonic_ns() - t0 >= int(REST_OUT_MS, int64) * 1000000_int64, 'it waits its time for lanes that do not')
        call assert_true(all(pool%slots(:)%nresting == 1), 'which owe their answers')
        call assert_true(pool%dispatch(1, 1_int64, 1, '', 'prg=x', .false., 0_int64), 'a lane that owes one takes a part')
        call assert_int(SEND_OK, lane_out(1)%send_frame(rested%encode()), 'answers late')
        call send_done(lane_out(1), 1_int64, 1)
        call pool%wait_event(0, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. ilane == 1, 'and its DONE is accepted after the late answer')
        call assert_int(0, pool%slots(1)%nresting, 'which is taken')
        call assert_int(SEND_OK, lane_out(1)%send_frame(rested%encode()), 'a lane answers a REST it was not sent')
        call pool%wait_event(0, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_FAILED .and. ilane == 1, 'and is failed')
        call assert_true(index(pool%get_failure(), 'answered a REST it was not sent') > 0, 'for that reason')
        call rested%kill()
        call done%kill()
        call close_fake(pool, lane_ends, lane_out)
    end subroutine test_rest_is_answered

    ! a pool that is forgotten closes its pipes, sends nothing and signals no process: the lane's process lives on
    subroutine test_forget()
        type(qsys_resident) :: pool
        type(framed_pipe)   :: lane_out(NLANES), lane_in
        type(string)        :: argv(2)
        character(len=:), allocatable :: payload
        integer(c_int) :: lane_ends(2, NLANES), state, code, rc
        integer        :: pid
        write(*,'(A)') 'test_forget'
        call fake_pool(pool, lane_ends, lane_out)
        argv(1) = 'sleep'
        argv(2) = '30'
        pid = spawn_lane(argv, int(lane_ends(1,2)), int(lane_ends(2,2)), -1)
        call assert_true(pid > 0, 'a process stands for lane 2')
        pool%slots(2)%pid = pid
        call pool%forget()
        call assert_int(0, pool%get_nstarted(), 'the pool is empty')
        call lane_in%new(int(lane_ends(1,1)), -1, RESIDENT_MAX_FRAME_BYTES)
        call assert_int(FRAME_EOF, lane_in%receive_frame(payload), 'its pipes are closed, without a STOP')
        if( pid > 0 )then
            rc = reap_child(int(pid, c_int), 1_c_int, state, code)
            call assert_int(0, int(rc), 'the process of lane 2 still runs')
            rc = c_kill(pid, SIGKILL)
            rc = reap_child(int(pid, c_int), 0_c_int, state, code)
        endif
        call close_fake(pool, lane_ends, lane_out)
    end subroutine test_forget

    ! on Linux the allowed CPUs are at least one, increasing; elsewhere there is no mask
    subroutine test_allowed_cpus()
        integer, allocatable :: cpus(:)
#if defined(__linux__)
        character(len=:), allocatable :: list
        integer :: n
#endif
        write(*,'(A)') 'test_allowed_cpus'
        cpus = allowed_cpus()
#if defined(__linux__)
        call assert_true(size(cpus) >= 1, 'Linux has an allowed CPU mask of at least one CPU')
        if( size(cpus) > 1 ) call assert_true(all(cpus(2:) > cpus(:size(cpus)-1)), 'listed in increasing order')
        ! the range list is the same mask: it opens with the first CPU and closes with the last
        list = cpu_list(.false.)
        call assert_true(index(list, int2str(cpus(1))) == 1, 'the range list opens with the first allowed CPU')
        n = len(int2str(cpus(size(cpus))))
        call assert_true(list(len(list)-n+1:) == int2str(cpus(size(cpus))), 'and closes with the last')
        call assert_true(size(allowed_cpus(threads=.true.)) >= 1, 'the threads'' union holds a CPU')
#else
        call assert_int(0, size(cpus), 'no allowed CPU mask on this platform: an empty list')
        call assert_int(0, len(cpu_list(.false.)), 'and an empty range list')
#endif
    end subroutine test_allowed_cpus

    ! a pool of NLANES idle lanes played by the caller: lane_ends(1,i) reads lane i's JOBs, lane_out(i) writes its DONEs
    subroutine fake_pool( pool, lane_ends, lane_out )
        type(qsys_resident), intent(inout) :: pool
        integer(c_int),      intent(out)   :: lane_ends(2, NLANES)
        type(framed_pipe),   intent(inout) :: lane_out(NLANES)
        integer(c_int) :: to_lane(2), from_lane(2), rc
        integer        :: i
        call pool%kill()
        allocate(pool%slots(NLANES), pool%events(0), pool%argv(1))
        pool%argv(1)   = 'played by the test'
        pool%nused     = NLANES
        pool%nthr      = 0
        pool%failure   = ''
        pool%existence = .true.
        do i = 1, NLANES
            rc = pipe_cloexec(to_lane)
            rc = pipe_cloexec(from_lane)
            rc = fd_set_nonblock(to_lane(2),   1_c_int)
            rc = fd_set_nonblock(from_lane(1), 1_c_int)
            rc = fd_set_nonblock(to_lane(1),   1_c_int)
            pool%slots(i)%fd_to   = int(to_lane(2))
            pool%slots(i)%fd_from = int(from_lane(1))
            pool%slots(i)%state   = SLOT_IDLE
            call pool%slots(i)%chan%new(int(from_lane(1)), int(to_lane(2)), RESIDENT_MAX_FRAME_BYTES, no_sigpipe=.true.)
            lane_ends(1,i) = to_lane(1)
            lane_ends(2,i) = from_lane(2)
            call lane_out(i)%new(-1, int(from_lane(2)), RESIDENT_MAX_FRAME_BYTES, no_sigpipe=.true.)
        enddo
    end subroutine fake_pool

    subroutine close_fake( pool, lane_ends, lane_out )
        type(qsys_resident), intent(inout) :: pool
        integer(c_int),      intent(inout) :: lane_ends(2, NLANES)
        type(framed_pipe),   intent(inout) :: lane_out(NLANES)
        integer(c_int) :: rc
        integer        :: i
        call pool%kill()
        do i = 1, NLANES
            call lane_out(i)%kill()
            if( lane_ends(1,i) >= 0 ) rc = c_close(lane_ends(1,i))
            if( lane_ends(2,i) >= 0 ) rc = c_close(lane_ends(2,i))
        enddo
        lane_ends = -1
    end subroutine close_fake

    subroutine send_done( chan, pass_id, part )
        type(framed_pipe), intent(inout) :: chan
        integer(int64),    intent(in)    :: pass_id
        integer,           intent(in)    :: part
        type(qsys_resident_frame) :: done
        call done%new_done(pass_id, part, RESIDENT_JOB_OK, 0_int64, 0_int64, 0_int64, 0_int64, 0_int64, -1_int64, -1_int64)
        call assert_int(SEND_OK, chan%send_frame(done%encode()), 'the lane sends DONE')
        call done%kill()
    end subroutine send_done

    ! 'prg=print_ui_json' and nargs - 1 more arguments, exactly nchars long (the last one padded)
    function command_of( nargs, nchars ) result( command )
        integer, intent(in) :: nargs, nchars
        character(len=:), allocatable :: command
        integer :: i
        command = 'prg=print_ui_json'
        do i = 2, nargs - 1
            command = command//' nthr=1'
        enddo
        if( nargs > 1 ) command = command//' tag='
        if( len(command) < nchars ) command = command//repeat('x', nchars - len(command))
    end function command_of

    ! ================================================================================================
    ! THE FIXTURE LANE (runs in its own process)
    ! ================================================================================================

    module logical function is_resident_fixture_lane()
        character(len=32) :: arg
        integer           :: i
        is_resident_fixture_lane = .false.
        do i = 1, command_argument_count()
            call get_command_argument(i, arg)
            if( trim(arg) == '--resident' ) is_resident_fixture_lane = .true.
        enddo
    end function is_resident_fixture_lane

    module integer function serve_resident_fixture_lane( ctl_dir ) result( status )
        character(len=*), intent(in) :: ctl_dir
        type(qsys_resident_lane) :: lane
        call lane%new(status)
        if( status == LANE_EXIT_OK ) status = lane%serve(fixture_job, fixture_rest)
        call lane%kill()
    end function serve_resident_fixture_lane

    ! what a run leaves in the lane goes at REST, which takes a while: a marker once it is done
    subroutine fixture_rest()
        integer(c_int) :: rc
        njobs_since_rest = 0
        rc = c_usleep(REST_US)
        call put_marker(fixture_dir(), 'rested_'//int2str(get_process_id()), 'rested')
    end subroutine fixture_rest

    ! a fixture part: an enter marker (pass, part, range, pid, time), a wait while the part is held, an exit marker,
    ! and its declaration unless the part is marked undeclared
    subroutine fixture_job( frame, status, gpu_active, gpu_cached )
        class(qsys_resident_frame), intent(in)  :: frame
        integer,                    intent(out) :: status
        integer(int64),             intent(out) :: gpu_active, gpu_cached
        character(len=:), allocatable :: ctl, command
        character(len=256) :: line
        integer            :: part, fromp, top, rc
        status     = RESIDENT_JOB_OK
        gpu_active = -1_int64
        gpu_cached = -1_int64
        ctl        = fixture_dir()
        part    = frame%get_part()
        njobs_since_rest = njobs_since_rest + 1
        call put_marker(ctl, 'since_rest_'//int2str(part), int2str(njobs_since_rest))
        command = ' '//frame%get_command()//' '
        fromp   = key_int(command, 'fromp')
        top     = key_int(command, 'top')
        if( file_exists(ctl//'/enter_'//int2str(part)) ) call put_marker(ctl, 'duplicate_'//int2str(part), 'twice')
        write(line,'(i0,1x,i0,1x,i0,1x,i0,1x,i0,1x,i0)') frame%get_pass_id(), part, fromp, top, get_process_id(), monotonic_ns()
        call put_marker(ctl, 'enter_'//int2str(part), trim(line))
        if( file_exists(ctl//'/hold_'//int2str(part)) )then
            do while( .not. file_exists(ctl//'/release_'//int2str(part)) )
                rc = c_usleep(MARKER_US)
            enddo
        endif
        if( key_int(command, 'pxread') > 0 ) call px_read(ctl, part, key_int(command, 'pxn'))
        if( key_int(command, 'px') > 0 )then
            call px_publish(ctl, part, key_int(command, 'pxn'), key_int(command, 'pxf'))
            if( file_exists(ctl//'/hold2_'//int2str(part)) )then
                call put_marker(ctl, 'held2_'//int2str(part), int2str(get_process_id()))
                do while( .not. file_exists(ctl//'/release2_'//int2str(part)) )
                    rc = c_usleep(MARKER_US)
                enddo
            endif
        endif
        write(line,'(i0,1x,i0)') get_process_id(), monotonic_ns()
        call put_marker(ctl, 'exit_'//int2str(part), trim(line))
        call put_marker(ctl, 'seed_'//int2str(part), seed_state())
        call put_marker(ctl, 'log_'//int2str(part), frame%get_log())
        if( .not. file_exists(ctl//'/undeclared_'//int2str(part)) ) call declare_resident_part_finished()
    end subroutine fixture_job

    ! what a part sees of the run's seed: SIMPLE_SEED as set or 'unset', then the first draw of its generator
    function seed_state() result( text )
        use simple_rnd, only: ran3
        character(len=:), allocatable :: text
        character(len=64) :: val
        character(len=32) :: draw
        integer           :: status
        call get_environment_variable('SIMPLE_SEED', value=val, status=status)
        if( status /= 0 .or. len_trim(val) == 0 ) val = 'unset'
        write(draw,'(es24.16)') ran3()
        text = trim(val)//' '//trim(adjustl(draw))
    end function seed_state

    ! the control directory a fixture lane was started with (dir=)
    function fixture_dir() result( dir )
        character(len=:), allocatable :: dir
        character(len=4096) :: arg
        integer             :: i
        dir = '.'
        do i = 1, command_argument_count()
            call get_command_argument(i, arg)
            if( index(arg, 'dir=') == 1 ) dir = trim(arg(5:))
        enddo
    end function fixture_dir

    ! the integer value of ' key=' in a blank-delimited command (0 when absent)
    integer function key_int( command, key ) result( val )
        character(len=*), intent(in) :: command, key
        integer :: pos, last, ios
        val = 0
        pos = index(command, ' '//key//'=')
        if( pos == 0 ) return
        pos  = pos + len(key) + 2
        last = pos + index(command(pos:), ' ') - 2
        read(command(pos:last), *, iostat=ios) val
    end function key_int

    ! ================================================================================================
    ! THE PROCESS CASES (this process supervises)
    ! ================================================================================================

    module subroutine run_qsys_resident_process_cases()
        write(*,'(A)') '**** running all resident lane process cases ****'
        call case_six_parts_two_lanes()
        call case_master_killed_during_work()
        call case_lane_killed_sibling_held()
        call case_part_undeclared()
        call case_dealt_jobs()
        call case_dealt_in_turn()
        call case_dealt_lane_killed()
        call case_master_group_cancelled()
        call case_loss_before_ready()
        call case_idle_eof()
        call case_lanes_outlive_runs()
        call case_second_spawn_fails()
        call case_reader_gone_during_job()
        call case_seed_propagation()
        call case_real_lanes()
        call case_px_carriers()
        call case_px_families()
        call case_px_lane_killed(.false.)
        call case_px_lane_killed(.true.)
        call case_px_master_killed()
        call case_px_descriptors()
        call case_px_child()
        call case_px_script()
    end subroutine run_qsys_resident_process_cases

    ! six parts on two lanes, both held at their first part: lane B, released, takes part 3 while lane A still
    ! holds part 1; then A is released and the pass drains. Every part runs once, on its range, in one pass, never
    ! more than two at once, and the master returns only after the last exit
    subroutine case_six_parts_two_lanes()
        class(fixture_master), allocatable :: master
        type(string)   :: cwd_saved, root
        integer        :: nfail0, pid_a, pid_b, ip, pass_id, p_pass, p_part, p_from, p_top, p_pid, nover
        integer(int64) :: t_enter(NPARTS_CASE), t_exit(NPARTS_CASE), t_returned
        integer, allocatable :: parts(:,:)
        logical :: ok
        write(*,'(A)') 'case_six_parts_two_lanes'
        nfail0 = tests_failed
        call enter_case('resident_six_parts', cwd_saved, root)
        call put_marker(root%to_char(), 'hold_1', 'hold')
        call put_marker(root%to_char(), 'hold_2', 'hold')
        call start_master(master, root)
        ok = await_marker(root, 'enter_1') .and. await_marker(root, 'enter_2')
        call assert_true(ok, 'both lanes entered their first part')
        pid_a = marker_int(root, 'enter_1', 5)
        pid_b = marker_int(root, 'enter_2', 5)
        call assert_true(pid_a > 0 .and. pid_b > 0 .and. pid_a /= pid_b, 'two lanes, two processes')
        call assert_false(file_exists(root%to_char()//'/exit_1') .or. file_exists(root%to_char()//'/exit_2'),&
            &'both are busy at the barrier')
        call put_marker(root%to_char(), 'release_2', 'go')
        ok = await_marker(root, 'enter_3')
        call assert_true(ok, 'the lane that finished takes the next part')
        call assert_int(pid_b, marker_int(root, 'enter_3', 5), 'lane B runs part 3')
        call assert_false(file_exists(root%to_char()//'/exit_1'), 'while lane A still holds part 1')
        call put_marker(root%to_char(), 'release_1', 'go')
        call assert_int(FORK_STATUS_STOPPED, await_master(master), 'the master ends normally')
        ok = await_marker(root, 'record')
        call assert_true(ok, 'and records its pass')
        parts      = split_nobjs_even(NPTCLS_CASE, NPARTS_CASE)
        pass_id    = marker_int(root, 'record', 1)
        t_returned = marker_int8(root, 'record', 2)
        do ip = 1, NPARTS_CASE
            p_pass = marker_int(root, 'enter_'//int2str(ip), 1)
            p_part = marker_int(root, 'enter_'//int2str(ip), 2)
            p_from = marker_int(root, 'enter_'//int2str(ip), 3)
            p_top  = marker_int(root, 'enter_'//int2str(ip), 4)
            p_pid  = marker_int(root, 'enter_'//int2str(ip), 5)
            t_enter(ip) = marker_int8(root, 'enter_'//int2str(ip), 6)
            t_exit(ip)  = marker_int8(root, 'exit_'//int2str(ip), 2)
            call assert_true(p_pass == pass_id .and. p_part == ip, 'part '//int2str(ip)//' ran in the pass')
            call assert_true(p_from == parts(ip,1) .and. p_top == parts(ip,2), 'on its range')
            call assert_true(p_pid == pid_a .or. p_pid == pid_b, 'on one of the two lanes')
            call assert_false(file_exists(root%to_char()//'/duplicate_'//int2str(ip)), 'once')
            call assert_true(t_exit(ip) > 0_int64 .and. t_exit(ip) <= t_returned, 'and ended before the master returned')
        enddo
        nover = max_overlap(t_enter, t_exit)
        call assert_int(NLANES, nover, 'two parts at most at once, and two at once')
        call assert_true(marker_int(root, 'record', 3) == NPARTS_CASE, 'six completions accepted')
        call assert_true(marker_int(root, 'record', 4) == 0, 'no DONE rejected')
        call assert_lanes_gone(root, [pid_a, pid_b])
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_six_parts_two_lanes

    ! the master killed while both lanes are inside a part: both lanes end on their own within the deadline
    subroutine case_master_killed_during_work()
        class(fixture_master), allocatable :: master
        type(string)   :: cwd_saved, root
        integer        :: nfail0, pids(2)
        integer(c_int) :: rc
        integer(int64) :: t0
        logical        :: ok
        write(*,'(A)') 'case_master_killed_during_work'
        nfail0 = tests_failed
        call enter_case('resident_master_killed', cwd_saved, root)
        call put_marker(root%to_char(), 'hold_1', 'hold')
        call put_marker(root%to_char(), 'hold_2', 'hold')
        call start_master(master, root)
        ok = await_marker(root, 'enter_1') .and. await_marker(root, 'enter_2')
        call assert_true(ok, 'both lanes are inside a part')
        pids = [marker_int(root, 'enter_1', 5), marker_int(root, 'enter_2', 5)]
        t0 = monotonic_ns()
        rc = c_kill(master%get_pid(), SIGKILL)
        call assert_true(await_master(master) /= FORK_STATUS_STOPPED, 'the master is killed')
        call assert_true(pids_gone(pids, RESIDENT_SHUTDOWN_DEADLINE_MS), 'both lanes end within the shutdown deadline')
        call report_ms('lanes inside a part gone after their master was killed', t0)
        call assert_lanes_gone(root, pids)
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_master_killed_during_work

    ! a lane killed inside its part while the other is held: the master stops the other, reaps both, names the
    ! lane, part and log, never reaches its merge and ends with a non-zero status
    subroutine case_lane_killed_sibling_held()
        class(fixture_master), allocatable :: master
        type(string) :: cwd_saved, root
        character(len=:), allocatable :: failure
        integer        :: nfail0, pids(2), status
        integer(c_int) :: rc
        integer(int64) :: t0
        logical        :: ok
        write(*,'(A)') 'case_lane_killed_sibling_held'
        nfail0 = tests_failed
        call enter_case('resident_lane_killed', cwd_saved, root)
        call put_marker(root%to_char(), 'hold_1', 'hold')
        call put_marker(root%to_char(), 'hold_2', 'hold')
        call start_master(master, root)
        ok = await_marker(root, 'enter_1') .and. await_marker(root, 'enter_2')
        call assert_true(ok, 'both lanes are inside a part')
        pids = [marker_int(root, 'enter_1', 5), marker_int(root, 'enter_2', 5)]
        t0 = monotonic_ns()
        rc = c_kill(pids(2), SIGKILL)
        status = await_master(master)
        call report_ms('the master ended after one of its lanes was killed', t0)
        call assert_true(status /= FORK_STATUS_STOPPED .and. status /= FORK_STATUS_RUNNING, 'the master fails')
        call assert_true(master%get_exit_code() /= 0, 'with a non-zero status')
        failure = marker_text(root, 'failure')
        call assert_true(index(failure, 'lane 2') > 0 .and. index(failure, 'pid '//int2str(pids(2))) > 0, 'naming the lane')
        call assert_true(index(failure, 'part 2') > 0, 'the part')
        call assert_true(index(failure, RESIDENT_PART_LOG_FBODY//'2.log') > 0, 'and its log')
        call assert_false(file_exists(root%to_char()//'/merged'), 'the merge is never entered')
        call assert_true(marker_text(root, 'lane_exits') /= '', 'the master reaped its lanes')
        call assert_true(pids_gone(pids, RESIDENT_SHUTDOWN_DEADLINE_MS), 'the held sibling is stopped too')
        call report_ms('the held sibling gone after its neighbour was killed', t0)
        call assert_lanes_gone(root, pids)
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_lane_killed_sibling_held

    ! a part that returns without declaring itself finished fails the pass: the master names the part and its log,
    ! never reaches its merge and ends with a non-zero status
    subroutine case_part_undeclared()
        class(fixture_master), allocatable :: master
        type(string) :: cwd_saved, root
        character(len=:), allocatable :: failure
        integer :: nfail0, status
        write(*,'(A)') 'case_part_undeclared'
        nfail0 = tests_failed
        call enter_case('resident_part_undeclared', cwd_saved, root)
        call put_marker(root%to_char(), 'undeclared_3', 'undeclared')
        call start_master(master, root)
        status = await_master(master)
        call assert_true(status /= FORK_STATUS_STOPPED .and. status /= FORK_STATUS_RUNNING,&
            &'the master fails on a part that did not declare itself finished')
        call assert_true(master%get_exit_code() /= 0, 'with a non-zero status')
        failure = marker_text(root, 'failure')
        call assert_true(index(failure, 'part 3') > 0 .and. index(failure, 'without declaring') > 0,&
            &'naming the part and the missing declaration')
        call assert_true(index(failure, RESIDENT_PART_LOG_FBODY//'3.log') > 0, 'and its log')
        call assert_false(file_exists(root%to_char()//'/merged'), 'the merge is never entered')
        call assert_lanes_gone(root, [marker_int(root, 'enter_1', 5), marker_int(root, 'enter_2', 5)])
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_part_undeclared

    ! Three dealt jobs on two lanes, twice: job j runs on lane dealt_lane(j) in both rounds, so what a lane holds for
    ! a job stays with it; lane 1's second job waits for its own lane while lane 2 is free; the lanes work at once
    subroutine case_dealt_jobs()
        class(fixture_master), allocatable :: master
        type(string)   :: cwd_saved, root
        integer        :: nfail0, pid_a, pid_b, j, pids(NDEALT)
        integer(c_int) :: rc
        logical        :: ok
        write(*,'(A)') 'case_dealt_jobs'
        nfail0 = tests_failed
        call enter_case('resident_dealt', cwd_saved, root)
        call put_marker(root%to_char(), 'hold_1', 'hold')
        call put_marker(root%to_char(), 'hold_2', 'hold')
        call start_master(master, root, l_dealt=.true.)
        ok = await_marker(root, 'enter_1') .and. await_marker(root, 'enter_2')
        call assert_true(ok, 'both lanes entered their first job at once')
        pid_a = marker_int(root, 'enter_1', 5)
        pid_b = marker_int(root, 'enter_2', 5)
        call assert_int(marker_int(root, 'lanes', 1), pid_a, 'job 1 is on lane 1')
        call assert_int(marker_int(root, 'lanes', 2), pid_b, 'job 2 is on lane 2')
        call put_marker(root%to_char(), 'release_2', 'go')
        ok = await_marker(root, 'exit_2')
        call assert_true(ok, 'lane 2 finished its job')
        rc = c_usleep(int(IDLE_MS * 1000, c_int))
        call assert_false(file_exists(root%to_char()//'/enter_3'), 'job 3 waits for lane 1 while lane 2 is free')
        call put_marker(root%to_char(), 'release_1', 'go')
        call assert_int(FORK_STATUS_STOPPED, await_master(master), 'the master ends normally')
        call assert_true(file_exists(root%to_char()//'/dealt_done'), 'after both rounds')
        pids = [pid_a, pid_b, pid_a]
        do j = 1, NDEALT
            call assert_int(pids(j), marker_int(root, 'first_enter_'//int2str(j), 5), 'round 1, job '//int2str(j)//' on its lane')
            call assert_int(pids(j), marker_int(root, 'enter_'//int2str(j), 5), 'round 2, job '//int2str(j)//' on the same lane')
            call assert_int(1, marker_int(root, 'first_enter_'//int2str(j), 3), 'round 1 ran the first round''s command')
            call assert_int(2, marker_int(root, 'enter_'//int2str(j), 3), 'round 2 the second''s')
            call assert_char(root%to_char()//'/job_dir_'//int2str(j)//'/'//dealt_log_name('fixture job', j),&
                &marker_text(root, 'log_'//int2str(j)), 'round 2''s log lies in the job''s directory')
            call assert_false(file_exists(root%to_char()//'/duplicate_'//int2str(j)), 'once a round')
        enddo
        call assert_true(marker_int8(root, 'first_enter_3', 6) >= marker_int8(root, 'first_exit_1', 2),&
            &'a lane''s jobs run one after another, in their order')
        call assert_lanes_gone(root, [pid_a, pid_b])
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_dealt_jobs

    ! The same three dealt jobs with one lane at a time: lane 2 is idle and still waits while lane 1 holds job 1, the
    ! turn passes to lane 2 before lane 1 takes its second job, no two jobs are ever inside at once, and each job is
    ! on the lane it is dealt to
    subroutine case_dealt_in_turn()
        class(fixture_master), allocatable :: master
        type(string)   :: cwd_saved, root
        integer        :: nfail0, pid_a, pid_b, j, pids(NDEALT)
        integer(c_int) :: rc
        logical        :: ok
        write(*,'(A)') 'case_dealt_in_turn'
        nfail0 = tests_failed
        call enter_case('resident_dealt_turn', cwd_saved, root)
        call put_marker(root%to_char(), 'hold_1', 'hold')
        call put_marker(root%to_char(), 'hold_2', 'hold')
        call start_master(master, root, l_dealt=.true., at_once=1)
        ok = await_marker(root, 'enter_1')
        call assert_true(ok, 'lane 1 entered job 1')
        rc = c_usleep(int(IDLE_MS * 1000, c_int))
        call assert_false(file_exists(root%to_char()//'/enter_2'), 'job 2 waits for its turn while its lane is idle')
        call put_marker(root%to_char(), 'release_1', 'go')
        ok = await_marker(root, 'enter_2')
        call assert_true(ok, 'the turn passes to lane 2')
        rc = c_usleep(int(IDLE_MS * 1000, c_int))
        call assert_false(file_exists(root%to_char()//'/enter_3'), 'job 3 waits for the turn while its lane is idle')
        call put_marker(root%to_char(), 'release_2', 'go')
        call assert_int(FORK_STATUS_STOPPED, await_master(master), 'the master ends normally')
        call assert_true(file_exists(root%to_char()//'/dealt_done'), 'after both rounds')
        pid_a = marker_int(root, 'lanes', 1)
        pid_b = marker_int(root, 'lanes', 2)
        pids  = [pid_a, pid_b, pid_a]
        do j = 1, NDEALT
            call assert_int(pids(j), marker_int(root, 'first_enter_'//int2str(j), 5), 'round 1, job '//int2str(j)//' on its lane')
            call assert_int(pids(j), marker_int(root, 'enter_'//int2str(j), 5), 'round 2, job '//int2str(j)//' on the same lane')
            call assert_false(file_exists(root%to_char()//'/duplicate_'//int2str(j)), 'once a round')
        enddo
        do j = 2, NDEALT
            call assert_true(marker_int8(root, 'first_enter_'//int2str(j), 6) >= marker_int8(root, 'first_exit_'//int2str(j-1), 2),&
                &'round 1: job '//int2str(j)//' entered after job '//int2str(j-1)//' left')
            call assert_true(marker_int8(root, 'enter_'//int2str(j), 6) >= marker_int8(root, 'exit_'//int2str(j-1), 2),&
                &'round 2: job '//int2str(j)//' entered after job '//int2str(j-1)//' left')
        enddo
        call assert_lanes_gone(root, [pid_a, pid_b])
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_dealt_in_turn

    ! a lane killed inside a dealt job fails the round: the master names the lane and the kind of job, stops the
    ! other lane and ends with a non-zero status before its second round
    subroutine case_dealt_lane_killed()
        class(fixture_master), allocatable :: master
        type(string) :: cwd_saved, root
        character(len=:), allocatable :: failure
        integer        :: nfail0, pids(2), status
        integer(c_int) :: rc
        logical        :: ok
        write(*,'(A)') 'case_dealt_lane_killed'
        nfail0 = tests_failed
        call enter_case('resident_dealt_killed', cwd_saved, root)
        call put_marker(root%to_char(), 'hold_1', 'hold')
        call put_marker(root%to_char(), 'hold_2', 'hold')
        call start_master(master, root, l_dealt=.true.)
        ok = await_marker(root, 'enter_1') .and. await_marker(root, 'enter_2')
        call assert_true(ok, 'both lanes are inside a dealt job')
        pids = [marker_int(root, 'enter_1', 5), marker_int(root, 'enter_2', 5)]
        ! a lane that never entered its job has no pid here, and pid 0 would be this process's own group
        if( pids(2) > 0 ) rc = c_kill(pids(2), SIGKILL)
        status = await_master(master)
        call assert_true(status /= FORK_STATUS_STOPPED .and. status /= FORK_STATUS_RUNNING, 'the master fails')
        call assert_true(master%get_exit_code() /= 0, 'with a non-zero status')
        failure = marker_text(root, 'failure')
        call assert_true(index(failure, 'lane 2') > 0 .and. index(failure, 'pid '//int2str(pids(2))) > 0, 'naming the lane')
        call assert_true(index(failure, 'FIXTURE JOB FAILED') > 0, 'and the kind of job that failed')
        call assert_false(file_exists(root%to_char()//'/dealt_done'), 'the rounds are not completed')
        call assert_true(pids_gone(pids, RESIDENT_SHUTDOWN_DEADLINE_MS), 'the held sibling is stopped too')
        call assert_lanes_gone(root, pids)
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_dealt_lane_killed

    ! a cancel signals the master's process group while both lanes are inside a part: all end within the deadline
    subroutine case_master_group_cancelled()
        class(fixture_master), allocatable :: master
        type(string)   :: cwd_saved, root
        integer        :: nfail0, pids(2)
        integer(int64) :: t0
        logical        :: ok
        write(*,'(A)') 'case_master_group_cancelled'
        nfail0 = tests_failed
        call enter_case('resident_master_cancelled', cwd_saved, root)
        call put_marker(root%to_char(), 'hold_1', 'hold')
        call put_marker(root%to_char(), 'hold_2', 'hold')
        call start_master(master, root)
        ok = await_marker(root, 'enter_1') .and. await_marker(root, 'enter_2')
        call assert_true(ok, 'both lanes are inside a part')
        pids = [marker_int(root, 'enter_1', 5), marker_int(root, 'enter_2', 5)]
        t0 = monotonic_ns()
        call master%signal_group(SIGTERM)
        call assert_true(await_master(master) /= FORK_STATUS_STOPPED, 'the master is cancelled')
        call assert_true(pids_gone(pids, RESIDENT_SHUTDOWN_DEADLINE_MS), 'its lanes end within the shutdown deadline')
        call report_ms('lanes gone after their master''s process group was cancelled', t0)
        call assert_lanes_gone(root, pids)
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_master_group_cancelled

    ! lanes that end before READY: the start fails, says so, and every lane is reaped
    subroutine case_loss_before_ready()
        type(qsys_resident) :: pool
        type(string)        :: argv(1)
        logical             :: ok
        integer             :: state, code, i
        write(*,'(A)') 'case_loss_before_ready'
        argv(1) = 'false'
        call pool%new(argv, NLANES, ok, ready_timeout_ms=RESIDENT_SHUTDOWN_DEADLINE_MS)
        call assert_false(ok, 'lanes that end at once do not start')
        call assert_true(index(pool%get_failure(), 'before READY') > 0, 'they ended before READY')
        do i = 1, NLANES
            call pool%get_lane_exit(i, state, code)
            call assert_true(state /= 0, 'lane '//int2str(i)//' is reaped')
        enddo
        call pool%kill()
        call pool%kill()
    end subroutine case_loss_before_ready

    ! a JOB pipe closed under an idle lane: the lane ends with status 0, the pool reports it, the other stops in order
    subroutine case_idle_eof()
        type(qsys_resident)       :: pool
        type(qsys_resident_frame) :: none
        type(string)              :: cwd_saved, root
        integer(c_int)            :: rc
        integer                   :: nfail0, kind, ilane, state, code, pids(NLANES)
        logical                   :: ok
        write(*,'(A)') 'case_idle_eof'
        nfail0 = tests_failed
        call enter_fixture('resident_idle_eof', cwd_saved, root)
        call pool%new(fixture_argv(root), NLANES, ok, ready_timeout_ms=WAIT_MS)
        call assert_true(ok, 'two fixture lanes start')
        pids = [pool%get_lane_pid(1), pool%get_lane_pid(2)]
        rc = c_kill(pids(1), SIGHUP)
        rc = c_kill(pids(2), SIGHUP)
        call pool%wait_event(300, kind, ilane, none)
        call assert_int(RESIDENT_EVENT_NONE, kind, 'a hang-up does not end the lanes')
        rc = c_close(int(pool%slots(1)%fd_to, c_int))
        pool%slots(1)%fd_to = -1
        call pool%wait_event(WAIT_MS, kind, ilane, none)
        call assert_true(kind == RESIDENT_EVENT_FAILED .and. ilane == 1, 'the pool sees lane 1 end')
        call assert_true(index(pool%get_failure(), 'idle') > 0, 'while idle')
        call pool%stop()
        call pool%get_lane_exit(1, state, code)
        call assert_true(state == 1 .and. code == LANE_EXIT_OK, 'lane 1 ended with status 0 on the end of its JOB pipe')
        call pool%get_lane_exit(2, state, code)
        call assert_true(state == 1 .and. code == LANE_EXIT_OK, 'lane 2 ended with status 0 on STOP')
        call pool%kill()
        call assert_lanes_gone(root, pids)
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine case_idle_eof

    ! runs on one pool, of two lanes, then one, three, one and three: a lane started once keeps its process, only the
    ! missing lane is started, each run's parts come after the REST of the run before, and a run's end returns when
    ! its idle lanes have rested. Lane 3 is killed while run 4
    ! leaves it idle: the run does not fail, and run 5 replaces that lane alone. Every lane ends on STOP
    subroutine case_lanes_outlive_runs()
        integer, parameter :: LAYOUTS(5) = [2, 1, 3, 1, 3], NSPAWNED(5) = [2, 2, 3, 3, 4], VICTIM = 3
        type(qsys_resident)       :: pool
        type(qsys_resident_frame) :: done
        type(string)              :: cwd_saved, root
        integer                   :: nfail0, irun, i, kind, ilane, state, code, pids(3), part, itry, rc
        logical                   :: ok
        character(len=:), allocatable :: rested
        write(*,'(A)') 'case_lanes_outlive_runs'
        nfail0 = tests_failed
        pids   = 0
        call enter_fixture('resident_outlive', cwd_saved, root)
        call simple_getcwd(root)
        part = 0
        do irun = 1, size(LAYOUTS)
            if( irun == 1 )then
                call pool%new(fixture_argv(root), LAYOUTS(irun), ok, ready_timeout_ms=WAIT_MS)
            else
                call pool%set_layout(LAYOUTS(irun), ok, ready_timeout_ms=WAIT_MS)
            endif
            call assert_true(ok, 'the lanes of run '//int2str(irun)//' are there')
            if( .not. ok ) exit
            call assert_int(NSPAWNED(irun), pool%get_nspawned(), 'run '//int2str(irun)//' starts the missing lanes only')
            if( irun == 4 )then
                rc = c_kill(pids(VICTIM), SIGKILL)
                do itry = 1, 200
                    if( pool%has_ended(VICTIM) ) exit
                    rc = c_usleep(10000)
                enddo
                pids(VICTIM) = 0
            endif
            do i = 1, pool%get_nstarted()
                if( irun == 4 .and. i == VICTIM ) cycle
                if( pids(i) == 0 ) pids(i) = pool%get_lane_pid(i)
                call assert_int(pids(i), pool%get_lane_pid(i), 'run '//int2str(irun)//': lane '//int2str(i)//' has its process')
            enddo
            do i = 1, LAYOUTS(irun)
                part = part + 1
                call assert_true(pool%dispatch(i, pool%next_pass_id(), part, '', 'prg=x part='//int2str(part), .false.,&
                    &0_int64), 'part '//int2str(part)//' is sent')
                ! a lane lost while idle ends a wait without an event
                do itry = 1, 3
                    call pool%wait_event(WAIT_MS, kind, ilane, done)
                    if( kind /= RESIDENT_EVENT_NONE ) exit
                enddo
                call assert_true(kind == RESIDENT_EVENT_DONE .and. ilane == i, 'and done')
                call assert_int(pids(i), marker_int(root, 'enter_'//int2str(part), 5), 'in the lane''s process')
                call assert_int(1, marker_int(root, 'since_rest_'//int2str(part), 1), 'which rested since the run before')
            enddo
            call pool%rest(WAIT_MS)
            do i = 1, pool%get_nstarted()
                if( .not. pool%is_idle(i) ) cycle
                rested = root%to_char()//'/rested_'//int2str(pool%get_lane_pid(i))
                call assert_true(file_exists(rested), 'run '//int2str(irun)//': lane '//int2str(i)//' had rested at the run''s end')
                call del_file(rested)
            enddo
        enddo
        call assert_int(3, pool%get_nstarted(), 'three lanes are there at the end')
        call assert_true(pool%get_idle_footprint() > 0_int64, 'the waiting lanes'' memory is read')
        call pool%stop()
        do i = 1, pool%get_nstarted()
            call pool%get_lane_exit(i, state, code)
            call assert_true(state == 1 .and. code == LANE_EXIT_OK, 'lane '//int2str(i)//' ends on STOP')
        enddo
        call pool%kill()
        call assert_lanes_gone(root, pids)
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine case_lanes_outlive_runs

    ! the second lane cannot be started: the first, started, is stopped and reaped, and the failure names lane 2
    subroutine case_second_spawn_fails()
        type(qsys_resident) :: pool
        type(string)        :: cwd_saved, root
        type(string), allocatable :: argv(:)
        integer :: nfail0, state, code, pid1, i
        write(*,'(A)') 'case_second_spawn_fails'
        nfail0 = tests_failed
        call enter_fixture('resident_second_spawn', cwd_saved, root)
        argv = fixture_argv(root)
        allocate(pool%slots(NLANES), pool%events(0), pool%argv(size(argv)))
        do i = 1, size(argv)
            pool%argv(i) = argv(i)
        enddo
        pool%nused     = NLANES
        pool%nthr      = 0
        pool%failure   = ''
        pool%existence = .true.
        call assert_true(pool%spawn_slot(1), 'the first lane starts')
        pid1 = pool%get_lane_pid(1)
        pool%argv(1) = root%to_char()//'/no_such_program'
        call assert_false(pool%spawn_slot(2), 'the second cannot')
        call assert_true(index(pool%get_failure(), 'lane 2') > 0, 'and the failure names it')
        call pool%terminate()
        call pool%get_lane_exit(1, state, code)
        call assert_true(state /= 0, 'the first lane is stopped and reaped')
        call pool%kill()
        call pool%kill()
        call assert_lanes_gone(root, [pid1])
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine case_second_spawn_fails

    ! a JOB to a lane that is gone: the write is reported, the lane failed, and this process lives on
    subroutine case_reader_gone_during_job()
        type(qsys_resident) :: pool
        type(string)        :: cwd_saved, root
        integer(c_int)      :: rc
        integer             :: nfail0, pid, state, code
        logical             :: ok
        write(*,'(A)') 'case_reader_gone_during_job'
        nfail0 = tests_failed
        call enter_fixture('resident_reader_gone', cwd_saved, root)
        call pool%new(fixture_argv(root), 1, ok, ready_timeout_ms=WAIT_MS)
        call assert_true(ok, 'a fixture lane starts')
        pid = pool%get_lane_pid(1)
        rc  = c_kill(pid, SIGKILL)
        call assert_true(job_pipe_unread(pool, 1, RESIDENT_SHUTDOWN_DEADLINE_MS), 'it is killed')
        call assert_false(pool%dispatch(1, pool%next_pass_id(), 1, '', 'prg=x part=1', .false., 0_int64),&
            &'a JOB to it is not delivered')
        call assert_true(index(pool%get_failure(), 'gone') > 0, 'the lane is reported gone')
        call pool%stop()
        call pool%get_lane_exit(1, state, code)
        call assert_true(state == 2 .and. code == int(SIGKILL), 'and reaped as killed; this process lives on')
        call pool%kill()
        call assert_lanes_gone(root, [pid])
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine case_reader_gone_during_job

    ! two lanes of simple_exec: READY; a command of the longest length and the most arguments runs through
    ! the private parser and is answered UNDECLARED, as it declares no part finished; one beyond is refused by the master, and by the lane when it arrives; a part whose log
    ! lies in another directory runs there, one whose directory does not exist is refused; an oversized frame ends the lane that reads it; STOP ends the other
    subroutine case_real_lanes()
        type(qsys_resident)       :: pool
        type(qsys_resident_frame) :: done, job
        type(string)              :: cwd_saved, root, exe, lane_exec, argv(1)
        character(len=:), allocatable :: log
        character(len=4) :: header
        integer          :: nfail0, kind, ilane, state, code, status, pids(NLANES)
        logical          :: ok
        write(*,'(A)') 'case_real_lanes'
        nfail0 = tests_failed
        exe = self_exe_path()
        if( exe%strlen_trim() == 0 )then
            write(*,'(A)') 'no path of this program on this platform: the real-lane case is skipped'
            return
        endif
        lane_exec = stemname(exe)//'/simple_exec'
        if( .not. file_exists(lane_exec) )then
            write(*,'(A)') 'no simple_exec beside '//exe%to_char()//': the real-lane case is skipped'
            return
        endif
        call enter_fixture('resident_real_lanes', cwd_saved, root)
        argv(1) = lane_exec
        call pool%new(argv, NLANES, ok, ready_timeout_ms=WAIT_MS)
        call assert_true(ok, 'two lanes of simple_exec announce themselves')
        if( .not. ok )then
            call pool%kill()
            call leave_fixture(cwd_saved, root, nfail0)
            return
        endif
        pids = [pool%get_lane_pid(1), pool%get_lane_pid(2)]
        log  = cwd_of_case(root)//'/'//RESIDENT_PART_LOG_FBODY//'1.log'
        ok   = pool%dispatch(1, pool%next_pass_id(), 1, log,&
            &command_of(RESIDENT_MAX_COMMAND_ARGS, RESIDENT_MAX_COMMAND_CHARS), .true., 20261219_int64)
        call assert_true(ok, 'a command at both bounds is sent')
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. done%get_status() == RESIDENT_JOB_UNDECLARED,&
            &'and runs, undeclared: print_ui_json is no part and does not declare itself finished')
        call assert_true(file_exists(log), 'its output in the part''s log')
        call assert_false(pool%dispatch(1, pool%next_pass_id(), 2, log,&
            &command_of(RESIDENT_MAX_COMMAND_ARGS, RESIDENT_MAX_COMMAND_CHARS + 1), .false., 0_int64),&
            &'one character beyond is refused by the master')
        ! the same command reaches the lane when the master's check is passed by
        call job%new_job(9_int64, 3, .false., 0_int64, log, '', command_of(RESIDENT_MAX_COMMAND_ARGS + 1, 1000))
        status = pool%slots(1)%chan%send_frame(job%encode())
        pool%slots(1)%state   = SLOT_BUSY
        pool%slots(1)%pass_id = 9_int64
        pool%slots(1)%part    = 3
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. done%get_status() == RESIDENT_JOB_REJECTED,&
            &'one argument beyond is refused by the lane, unrun')
        ! another run's directory: its program writes there
        call simple_mkdir(cwd_of_case(root)//'/other_run')
        call assert_true(pool%dispatch(1, pool%next_pass_id(), 5, cwd_of_case(root)//'/other_run/part5.log',&
            &'prg=write_ui_json', .false., 0_int64), 'a part of a run in another directory is sent')
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. done%get_status() == RESIDENT_JOB_UNDECLARED, 'and runs')
        call assert_true(file_exists(cwd_of_case(root)//'/other_run/part5.log') .and.&
            &file_exists(cwd_of_case(root)//'/other_run/simple_ui.json'), 'in that directory')
        ! that run removes its directory, where the lane still stands: the next job finds its own
        call simple_rmdir(string(cwd_of_case(root)//'/other_run'))
        call simple_mkdir(cwd_of_case(root)//'/third_run')
        call assert_true(pool%dispatch(1, pool%next_pass_id(), 6, cwd_of_case(root)//'/third_run/part6.log',&
            &'prg=write_ui_json', .false., 0_int64), 'a part is sent to a lane whose directory is gone')
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. done%get_status() == RESIDENT_JOB_UNDECLARED, 'and runs')
        call assert_true(file_exists(cwd_of_case(root)//'/third_run/simple_ui.json'), 'in its own directory')
        call assert_true(pool%dispatch(1, pool%next_pass_id(), 4, '/no_such_directory/'//RESIDENT_PART_LOG_FBODY//'4.log',&
            &'prg=print_ui_json', .false., 0_int64), 'a part whose log''s directory does not exist is sent')
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. done%get_status() == RESIDENT_JOB_REJECTED,&
            &'and refused: it has no directory to run in')
        ! an outer frame beyond the bound ends the lane that reads it
        header = transfer(int(RESIDENT_MAX_FRAME_BYTES + 1, c_int), header)
        call raw_write(int(pool%slots(2)%fd_to, c_int), header)
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_FAILED .and. ilane == 2, 'an oversized frame ends lane 2')
        call pool%stop()
        call pool%get_lane_exit(1, state, code)
        call assert_true(state == 1 .and. code == LANE_EXIT_OK, 'lane 1 ends on STOP with status 0')
        call pool%get_lane_exit(2, state, code)
        call assert_true(state == 1 .and. code == LANE_EXIT_CHANNEL, 'lane 2 with the status of a broken channel')
        call pool%kill()
        call assert_lanes_gone(root, pids)
        call job%kill()
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine case_real_lanes

    ! one lane, four jobs: without a seed, with a 64-bit seed, without again, with another; a part sees SIMPLE_SEED
    ! exactly as its JOB carries it (unset after a seeded job) and every part starts from the lane's starting draw
    subroutine case_seed_propagation()
        integer(int64), parameter :: SEED64 = 4611686018427400000_int64, SEED32 = 20261019_int64
        type(qsys_resident)       :: pool
        type(qsys_resident_frame) :: done
        type(string)              :: cwd_saved, root
        character(len=:), allocatable :: draw1
        integer :: nfail0, kind, ilane, pids(1), ipart
        logical :: ok
        write(*,'(A)') 'case_seed_propagation'
        nfail0 = tests_failed
        call enter_fixture('resident_seed_propagation', cwd_saved, root)
        call pool%new(fixture_argv(root), 1, ok, ready_timeout_ms=WAIT_MS)
        call assert_true(ok, 'a fixture lane starts')
        if( .not. ok )then
            call pool%kill()
            call leave_fixture(cwd_saved, root, nfail0)
            return
        endif
        pids = [pool%get_lane_pid(1)]
        call run_part(1, .false., 0_int64)
        call run_part(2, .true.,  SEED64)
        call run_part(3, .false., 0_int64)
        call run_part(4, .true.,  SEED32)
        call assert_string_eq('unset', string(word(1, 1)), 'a JOB without a seed: SIMPLE_SEED unset')
        call assert_string_eq(int2str_i8(SEED64), string(word(2, 1)), 'a 64-bit seed reaches the part unchanged')
        call assert_string_eq('unset', string(word(3, 1)), 'unset again after a seeded job')
        call assert_string_eq(int2str_i8(SEED32), string(word(4, 1)), 'another seed replaces it')
        draw1 = word(1, 2)
        do ipart = 2, 4
            call assert_string_eq(draw1, string(word(ipart, 2)), 'part '//int2str(ipart)//' starts from the lane''s starting draw')
        enddo
        call pool%kill()
        call assert_lanes_gone(root, pids)
        call leave_fixture(cwd_saved, root, nfail0)

    contains

        subroutine run_part( part, l_seed, seed )
            integer,        intent(in) :: part
            logical,        intent(in) :: l_seed
            integer(int64), intent(in) :: seed
            ok = pool%dispatch(1, pool%next_pass_id(), part, cwd_of_case(root)//'/'//RESIDENT_PART_LOG_FBODY//&
                &int2str(part)//'.log', 'prg=refine3D part='//int2str(part)//' fromp=1 top=1', l_seed, seed)
            call assert_true(ok, 'part '//int2str(part)//' is sent')
            call pool%wait_event(WAIT_MS, kind, ilane, done)
            call assert_true(kind == RESIDENT_EVENT_DONE, 'part '//int2str(part)//' is done')
        end subroutine run_part

        ! the k-th blank-separated word of the part's seed marker
        function word( part, k ) result( w )
            integer, intent(in) :: part, k
            character(len=:), allocatable :: w, text
            integer :: i, pos
            text = adjustl(marker_text(root, 'seed_'//int2str(part)))
            do i = 1, k - 1
                pos  = index(text, ' ')
                text = adjustl(text(pos+1:))
            enddo
            pos = index(text, ' ')
            if( pos == 0 ) pos = len(text) + 1
            w = text(1:pos-1)
        end function word

        function int2str_i8( v ) result( str )
            integer(int64), intent(in) :: v
            character(len=:), allocatable :: str
            character(len=24) :: buf
            write(buf,'(i0)') v
            str = trim(buf)
        end function int2str_i8

    end subroutine case_seed_propagation

    ! ---- the forked master ----

    ! the pool of two lanes and the resident scheduler over six parts of a refine3D description; records the pass,
    ! enters the merge only after a pass that completed, and on failure leaves the reason and ends non-zero
    subroutine run_fixture_master( self, cline )
        class(fixture_master), intent(inout) :: self
        class(cmdline),        intent(inout) :: cline
        type(qsys_resident) :: pool
        type(qsys_local), target :: qloc
        type(qsys_ctrl) :: ctrl
        type(chash)     :: job
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: failure, record, exits
        character(len=64) :: buf
        integer           :: ip, lane, pid, state, code, i
        integer(int64)    :: t_sent, t_done
        logical           :: ok
        if( self%px_plan > 0 )then
            call run_px_master(self)
            return
        endif
        call pool%new(fixture_argv(string(self%ctl)), NLANES, ok, ready_timeout_ms=WAIT_MS)
        if( .not. ok )then
            call put_marker(self%ctl, 'failure', pool%get_failure())
            call exit(4)
        endif
        call put_marker(self%ctl, 'lanes', int2str(pool%get_lane_pid(1))//' '//int2str(pool%get_lane_pid(2)))
        parts = split_nobjs_even(NPTCLS_CASE, NPARTS_CASE)
        call qloc%new()
        call ctrl%new(string('unused'), qloc, parts, [1, NPARTS_CASE], NLANES, .false.)
        call job%new(10)
        call job%set('prg',      'refine3D')
        call job%set('projfile', 'fixture.simple')
        call job%set('nthr',     '1')
        if( self%l_dealt )then
            call run_dealt_rounds(self, pool, ctrl, job)
            return
        endif
        call ctrl%schedule_resident(pool, job, ok, failure)
        if( .not. ok )then
            exits = ''
            do i = 1, NLANES
                call pool%get_lane_exit(i, state, code)
                exits = exits//int2str(state)//':'//int2str(code)//' '
            enddo
            call put_marker(self%ctl, 'lane_exits', exits)
            call put_marker(self%ctl, 'failure', failure)
            call pool%kill()
            call exit(3)
        endif
        write(buf,'(i0,1x,i0,1x,i0,1x,i0)') ctrl%get_resident_pass_id(), monotonic_ns(), NPARTS_CASE, pool%get_nrejected()
        record = trim(buf)
        do ip = 1, NPARTS_CASE
            call ctrl%get_resident_assignment(ip, lane, pid, t_sent, t_done)
            write(buf,'(i0,1x,i0,1x,i0,1x,i0,1x,i0)') ip, lane, pid, t_sent, t_done
            record = record//new_line('a')//trim(buf)
        enddo
        call put_marker(self%ctl, 'record', record)
        ! the merge would begin here
        call put_marker(self%ctl, 'merged', 'merged')
        call pool%stop()
        exits = ''
        do i = 1, NLANES
            call pool%get_lane_exit(i, state, code)
            exits = exits//int2str(state)//':'//int2str(code)//' '
        enddo
        call put_marker(self%ctl, 'lane_exits', exits)
        call pool%kill()
        call ctrl%kill()
        call qloc%kill()
        call job%kill()
    end subroutine run_fixture_master

    ! two rounds of NDEALT dealt jobs, the round riding in each job's fromp; after the first its markers are put
    ! aside under first_, and the second round gives each job a directory of its own; a failed round leaves the reason and ends non-zero
    subroutine run_dealt_rounds( self, pool, ctrl, job )
        class(fixture_master), intent(inout) :: self
        type(qsys_resident),   intent(inout) :: pool
        type(qsys_ctrl),       intent(inout) :: ctrl
        type(chash),           intent(in)    :: job
        type(qsys_lanes), target  :: plan
        type(qsys_lanes), pointer :: lanes
        type(chash)  :: descrs(NDEALT)
        type(string) :: dirs(NDEALT)
        character(len=:), allocatable :: failure
        integer :: iround, j, status
        logical :: ok
        do iround = 1, 2
            do j = 1, NDEALT
                descrs(j) = job
                call descrs(j)%set('fromp', int2str(iround))
            enddo
            if( iround == 1 )then
                ! Admission alone limits the first round while the supervisor holds each job.
                call plan%new(NLANES, 1, '')
                call plan%set_admitted(self%at_once)
                lanes => plan
                call ctrl%set_lanes(lanes)
                call ctrl%schedule_dealt(pool, descrs, 'fixture job', NLANES, ok, failure)
                nullify(lanes)
                call ctrl%set_lanes(lanes)
                call plan%kill()
            else
                do j = 1, NDEALT
                    dirs(j) = self%ctl//'/job_dir_'//int2str(j)
                    call simple_mkdir(dirs(j))
                enddo
                call ctrl%schedule_dealt(pool, descrs, 'fixture job', self%at_once, ok, failure, dirs)
            endif
            do j = 1, NDEALT
                call descrs(j)%kill
            enddo
            if( .not. ok )then
                call put_marker(self%ctl, 'failure', failure)
                call pool%kill()
                call exit(3)
            endif
            if( iround == 1 )then
                do j = 1, NDEALT
                    call rename(self%ctl//'/exit_'//int2str(j),  self%ctl//'/first_exit_'//int2str(j),  status)
                    call rename(self%ctl//'/enter_'//int2str(j), self%ctl//'/first_enter_'//int2str(j), status)
                enddo
            endif
        enddo
        call put_marker(self%ctl, 'dealt_done', 'done')
        call pool%kill()
        call ctrl%kill()
    end subroutine run_dealt_rounds

    ! ================================================================================================
    ! THE EXCHANGE CASES
    ! ================================================================================================

    ! one pass's layout of the fixture parts' contributions: nelem values and their count, of family (PX_FAMILY where
    ! absent or 0)
    type(part_layout) function px_layout( nelem, family ) result( lay )
        integer,           intent(in) :: nelem
        integer, optional, intent(in) :: family
        integer :: fam
        fam = PX_FAMILY
        if( present(family) )then
            if( family > 0 ) fam = family
        endif
        call lay%new(fam)
        call lay%add(PX_F_VAL, PX_R4, int(nelem, int64))
        call lay%add(PX_F_N,   PX_I4, 1_int64)
    end function px_layout

    ! the values part publishes: part 2 none (an empty contribution), every other fewer than nelem
    integer function px_len( part, nelem )
        integer, intent(in) :: part, nelem
        px_len = 0
        if( part /= 2 ) px_len = nelem - 10 * part
    end function px_len

    real(real32) function px_value( part, i )
        integer, intent(in) :: part, i
        px_value = real(modulo(i * 7919 + part * 104729, 997)) * 0.01 + real(part)
    end function px_value

    ! the parts' sums added directly, in part order
    function px_reference( nparts, nelem ) result( sums )
        integer, intent(in) :: nparts, nelem
        real(real32), allocatable :: sums(:)
        integer :: ip, i
        allocate(sums(nelem), source=0.)
        do ip = 1, nparts
            do i = 1, px_len(ip, nelem)
                sums(i) = sums(i) + px_value(ip, i)
            enddo
        enddo
    end function px_reference

    ! a fixture part's contribution through the exchange of the job this process runs (files outside a JOB that
    ! names one), with what it saw: its carrier and the mappings of the exchange it holds
    subroutine px_publish( ctl, part, nelem, family )
        character(len=*), intent(in) :: ctl
        integer,          intent(in) :: part, nelem, family
        type(part_exchange), pointer :: exch
        type(part_layout) :: lay
        type(part_slot)   :: slot
        real(real32),   pointer :: v(:)
        integer(int32), pointer :: n(:)
        integer :: i, nused
        logical :: ok
        lay  =  px_layout(nelem, family)
        exch => resident_job_exchange()
        call exch%create_slot(part, 1, lay, string(ctl//'/px_part'//int2str(part)//'.bin'), slot, ok)
        if( .not. ok )then
            call put_marker(ctl, 'pxfail_'//int2str(part), exch%why())
            return
        endif
        nused = px_len(part, nelem)
        v => slot%r4(PX_F_VAL)
        n => slot%i4(PX_F_N)
        do i = 1, nused
            v(i) = px_value(part, i)
        enddo
        n(1) = nused
        call slot%set_len(PX_F_VAL, int(nused, int64))
        call slot%publish(ok)
        if( .not. ok ) call put_marker(ctl, 'pxfail_'//int2str(part), slot%why())
        call slot%kill()
        call put_marker(ctl, 'pxmode_'//int2str(part), trim(merge('shared', 'files ', exch%is_shared()))//' '//&
            &int2str(exchange_mappings(get_process_id())))
        call lay%kill()
    end subroutine px_publish

    ! what exchange_mappings reports for n mappings: n where they can be read (Linux), -1 elsewhere
    integer function mapped( n )
        integer, intent(in) :: n
        mapped = -1
#if defined(__linux__)
        mapped = n
#endif
    end function mapped

    ! a dealt job's read of part's slot through its JOB's exchange: its carrier and whether it holds the values the
    ! part published
    subroutine px_read( ctl, part, nelem )
        character(len=*), intent(in) :: ctl
        integer,          intent(in) :: part, nelem
        type(part_exchange), pointer :: exch
        type(part_layout) :: lay
        type(part_slot)   :: slot
        real(real32), pointer :: v(:)
        integer :: i
        logical :: ok, l_same
        lay  =  px_layout(nelem)
        exch => resident_job_exchange()
        call exch%open_slot(part, 1, lay, string(ctl//'/px_part'//int2str(part)//'.bin'), slot, ok)
        if( .not. ok )then
            call put_marker(ctl, 'pxread_'//int2str(part), 'fail '//exch%why())
            return
        endif
        v => slot%r4(PX_F_VAL)
        l_same = size(v) == px_len(part, nelem)
        if( l_same )then
            do i = 1, size(v)
                if( v(i) /= px_value(part, i) ) l_same = .false.
            enddo
        endif
        call slot%kill()
        call put_marker(ctl, 'pxread_'//int2str(part), trim(merge('shared', 'files ', exch%is_shared()))//' '//&
            &merge('same', 'diff', l_same))
        call lay%kill()
    end subroutine px_read

    ! the mappings of a shared exchange in process pid (Linux), -1 where they cannot be read
    integer function exchange_mappings( pid ) result( n )
        integer, intent(in) :: pid
        character(len=1024) :: line
        integer             :: funit, ios
        n = -1
        open(newunit=funit, file='/proc/'//int2str(pid)//'/maps', status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        n = 0
        do
            read(funit,'(a)', iostat=ios) line
            if( ios /= 0 ) exit
            if( index(line, 'memfd:simple_exchange') > 0 .or. index(line, '/spx.') > 0 ) n = n + 1
        enddo
        close(funit)
    end function exchange_mappings

    ! A master of exchange passes (PX_CARRIERS, PX_ONE_PASS), each pass leaving its marker: carrier, sealed, sums
    ! equal the direct ones, contribution files in the directory, the lanes' and the master's exchange mappings
    subroutine run_px_master( self )
        class(fixture_master), intent(inout) :: self
        type(qsys_resident), target :: pool
        type(qsys_local),    target :: qloc
        type(qsys_ctrl)     :: ctrl
        type(chash)         :: job
        type(part_exchange) :: exch
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: failure
        integer :: i, ifam
        logical :: ok
        call pool%new(fixture_argv(string(self%ctl)), NLANES, ok, ready_timeout_ms=WAIT_MS)
        if( .not. ok )then
            call put_marker(self%ctl, 'failure', pool%get_failure())
            call exit(4)
        endif
        call put_marker(self%ctl, 'lanes', int2str(pool%get_lane_pid(1))//' '//int2str(pool%get_lane_pid(2)))
        parts = split_nobjs_even(NPTCLS_CASE, NPARTS_CASE)
        call qloc%new()
        call ctrl%new(string('unused'), qloc, parts, [1, NPARTS_CASE], NLANES, .false.)
        call job%new(10)
        call job%set('prg',      'refine3D')
        call job%set('projfile', 'fixture.simple')
        call job%set('nthr',     '1')
        call job%set('px',       '1')
        if( self%px_plan == PX_ONE_PASS )then
            call px_pass(.true., PX_NELEM, 'pass1', .false.)
        else if( self%px_plan == PX_FAMILIES )then
            ! the three families in turn on the one pool, every pass shared: the backing replaced at each new size,
            ! reused by another family at the same size
            do ifam = 1, size(PX_FAM_SEQ)
                call px_pass(.true., PX_FAM_NELEM(ifam), 'fam'//int2str(ifam), .false., family=PX_FAM_SEQ(ifam))
                call put_marker(self%ctl, 'fam'//int2str(ifam)//'_backing', int2str(int(pool%get_exchange_bytes())))
            enddo
            call pool%rest(WAIT_MS)
            call put_marker(self%ctl, 'fam_rested', int2str(exchange_mappings(get_process_id())))
        else
            call px_pass(.true., PX_NELEM, 'pass1', .false.)
            call pool%set_layout(3, ok)
            call px_pass(.true., PX_NELEM, 'pass2', .false.)
            call pool%set_layout(1, ok)
            call px_pass(.false., PX_NELEM, 'pass3', .false.)
            call pool%set_layout(2, ok)
            call px_pass(.true., PX_NELEM, 'pass4', .true.)
            call px_pass(.true., 2 * PX_NELEM, 'pass5', .false., l_dealt=.true.)
            call job%delete('px')
            call ctrl%schedule_resident(pool, job, ok, failure)
            call put_marker(self%ctl, 'pass6', trim(merge('ok  ', 'fail', ok))//' '//int2str(lane_mappings()))
            call put_marker(self%ctl, 'before_rest', int2str(exchange_mappings(get_process_id())))
            call pool%rest(WAIT_MS)
            call put_marker(self%ctl, 'rested', int2str(exchange_mappings(get_process_id())))
        endif
        call pool%kill()
        call ctrl%kill()
        call qloc%kill()
        call job%kill()
        call exch%kill()

    contains

        ! one pass of the six parts, on a shared backing (l_shared; l_none asks one too large to be made) or files;
        ! with l_dealt the lanes read every part's slot back in dealt jobs before the pass ends
        subroutine px_pass( l_shared, nelem, tag, l_none, l_dealt, family )
            logical,           intent(in) :: l_shared, l_none
            integer,           intent(in) :: nelem
            character(len=*),  intent(in) :: tag
            logical, optional, intent(in) :: l_dealt
            integer, optional, intent(in) :: family
            type(chash) :: readers(NPARTS_CASE)
            type(part_layout),   allocatable :: lay(:,:)
            type(string),        allocatable :: fn(:,:)
            type(shared_memory), pointer     :: backing
            type(part_slot) :: slot
            real(real32), allocatable :: sums(:), ref(:)
            real(real32), pointer     :: v(:)
            integer :: ip, j, nfiles
            logical :: l_sealed
            allocate(lay(1, NPARTS_CASE), fn(1, NPARTS_CASE))
            do ip = 1, NPARTS_CASE
                lay(1,ip) = px_layout(nelem, family)
                fn(1,ip)  = self%ctl//'/px_part'//int2str(ip)//'.bin'
            enddo
            backing => null()
            if( l_shared )then
                if( l_none )then
                    backing => pool%exchange_backing(2_int64**62)
                else
                    backing => pool%exchange_backing(exchange_bytes(lay))
                endif
            endif
            call exch%begin_pass(lay, fn, backing)
            call job%set('pxn', int2str(nelem))
            call job%delete('pxf')
            if( present(family) ) call job%set('pxf', int2str(family))
            call ctrl%schedule_resident(pool, job, ok, failure, exchange=exch)
            if( .not. ok )then
                call put_marker(self%ctl, 'failure', failure)
                call pool%kill()
                call exit(3)
            endif
            call exch%seal(l_sealed)
            allocate(sums(nelem), source=0.)
            if( l_sealed )then
                do ip = 1, NPARTS_CASE
                    call exch%open_slot(ip, 1, lay(1,ip), fn(1,ip), slot)
                    v => slot%r4(PX_F_VAL)
                    do j = 1, size(v)
                        sums(j) = sums(j) + v(j)
                    enddo
                    call slot%kill()
                enddo
            endif
            if( present(l_dealt) )then
                do ip = 1, NPARTS_CASE
                    readers(ip) = job
                    call readers(ip)%delete('px')
                    call readers(ip)%set('pxread', '1')
                enddo
                call ctrl%schedule_dealt(pool, readers, 'px reader', NLANES, ok, failure, exchange=exch)
                nfiles = 0
                do ip = 1, NPARTS_CASE
                    if( index(marker_text(string(self%ctl), 'pxread_'//int2str(ip)), 'shared same') == 1 ) nfiles = nfiles + 1
                enddo
                call put_marker(self%ctl, tag//'_dealt', trim(merge('ok  ', 'fail', ok))//' '//int2str(nfiles))
            endif
            ref    = px_reference(NPARTS_CASE, nelem)
            nfiles = 0
            do ip = 1, NPARTS_CASE
                if( file_exists(fn(1,ip)) ) nfiles = nfiles + 1
            enddo
            call put_marker(self%ctl, tag, trim(merge('shared', 'files ', exch%is_shared()))//' '//&
                &trim(merge('sealed  ', 'unsealed', l_sealed))//' '//merge('same', 'diff', all(sums == ref))//' '//&
                &int2str(nfiles)//' '//int2str(lane_mappings())//' '//int2str(exchange_mappings(get_process_id())))
            call exch%finish_pass()
            nfiles = 0
            do ip = 1, NPARTS_CASE
                if( file_exists(fn(1,ip)) ) nfiles = nfiles + 1
            enddo
            call put_marker(self%ctl, tag//'_after', int2str(nfiles))
        end subroutine px_pass

        ! the exchange mappings every started lane holds
        integer function lane_mappings() result( n )
            n = 0
            do i = 1, pool%get_nstarted()
                if( pool%slots(i)%state == SLOT_IDLE ) n = n + max(0, exchange_mappings(pool%get_lane_pid(i)))
            enddo
        end function lane_mappings

    end subroutine run_px_master

    ! the forked child: the exchange mappings it inherited, and after it forgot its parent's pool
    subroutine run_px_child( self, cline )
        class(px_child), intent(inout) :: self
        class(cmdline),  intent(inout) :: cline
        integer :: n_before
        n_before = exchange_mappings(get_process_id())
        call self%pool%forget()
        call put_marker(self%ctl, 'child', int2str(n_before)//' '//int2str(exchange_mappings(get_process_id())))
    end subroutine run_px_child

    ! six parts on 2 lanes on shared memory, warm on 3 (one late), on files on 1 (two surplus), files where no
    ! backing can be made, a larger backing read back by dealt jobs on the lanes, a pass without exchange, then
    ! REST: the direct sums everywhere, no file of a shared pass, no lane mapping after a JOB, none at REST
    subroutine case_px_carriers()
        class(fixture_master), allocatable :: master
        type(string) :: cwd_saved, root
        character(len=:), allocatable :: m
        integer :: nfail0, pids(2)
        write(*,'(A)') 'case_px_carriers'
        nfail0 = tests_failed
        call enter_case('resident px carriers', cwd_saved, root)
        allocate(master)
        master%ctl     = root%to_char()
        master%px_plan = PX_CARRIERS
        call master%start(name=string('resident px master'), new_session=.true.)
        call assert_int(FORK_STATUS_STOPPED, await_master(master), 'the master ends normally')
        call assert_false(file_exists(root%to_char()//'/failure'), 'no pass failed: '//marker_text(root, 'failure'))
        pids = [marker_int(root, 'lanes', 1), marker_int(root, 'lanes', 2)]
        m = marker_text(root, 'pass1')
        call assert_true(index(m, 'shared sealed same 0 0 '//int2str(mapped(1))) == 1, 'shared memory, two lanes: sealed, the sums, no file, '//&
            &'no lane mapping, the master''s one ('//m//')')
        m = marker_text(root, 'pass2')
        call assert_true(index(m, 'shared sealed same 0 0 '//int2str(mapped(1))) == 1, 'warm on three lanes, the third late ('//m//')')
        m = marker_text(root, 'pass3')
        call assert_true(index(m, 'files sealed same 6 0 '//int2str(mapped(1))) == 1, 'files on one lane: six files, the master still '//&
            &'holding the backing for the next pass ('//m//')')
        call assert_true(index(marker_text(root, 'pass3_after'), '0') == 1, 'the files gone with the pass')
        call assert_true(index(marker_text(root, 'pass1_after'), '0') == 1, 'and none after a shared pass')
        m = marker_text(root, 'pass4')
        call assert_true(index(m, 'files sealed same 6 0 '//int2str(mapped(0))) == 1, 'no backing to be had: the whole '//&
            &'pass on files, the old backing given up ('//m//')')
        m = marker_text(root, 'pass5')
        call assert_true(index(m, 'shared sealed same 0 0 '//int2str(mapped(1))) == 1, 'a larger layout makes a new '//&
            &'backing ('//m//')')
        call assert_true(index(marker_text(root, 'pass5_dealt'), 'ok 6') == 1, 'and dealt jobs on the lanes read every '//&
            &'part''s slot back from it: '//marker_text(root, 'pass5_dealt'))
        call assert_true(index(marker_text(root, 'pass6'), 'ok 0') == 1, 'a pass without exchange runs as before')
        call assert_true(index(marker_text(root, 'before_rest'), int2str(mapped(1))) == 1, 'the master holds the '//&
            &'backing until REST')
        call assert_true(index(marker_text(root, 'rested'), int2str(mapped(0))) == 1, 'REST leaves the master no mapping')
        call assert_false(file_exists(root%to_char()//'/pxfail_1') .or. file_exists(root%to_char()//'/pxfail_2'),&
            &'no part failed to publish')
        call assert_lanes_gone(root, pids)
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_px_carriers

    ! the three applications' layout families in turn on one pool, six parts on two lanes, every pass on shared
    ! memory: 3D, 2D at a larger size, FLEX at a smaller, 3D at the first size, then 2D at that same size. Each pass
    ! seals with the direct sums, writes no file and leaves no lane a mapping, the master one, its backing exactly the
    ! pass's (replaced at each new size, kept by another family at the same size); REST leaves no mapping
    subroutine case_px_families()
        class(fixture_master), allocatable :: master
        type(string)      :: cwd_saved, root
        type(part_layout) :: lays(1,NPARTS_CASE)
        character(len=:), allocatable :: m
        integer :: nfail0, pids(2), i, ip
        write(*,'(A)') 'case_px_families'
        nfail0 = tests_failed
        call enter_case('resident px families', cwd_saved, root)
        allocate(master)
        master%ctl     = root%to_char()
        master%px_plan = PX_FAMILIES
        call master%start(name=string('resident px families master'), new_session=.true.)
        call assert_int(FORK_STATUS_STOPPED, await_master(master), 'the families master ends normally')
        call assert_false(file_exists(root%to_char()//'/failure'), 'no family''s pass failed: '//marker_text(root, 'failure'))
        pids = [marker_int(root, 'lanes', 1), marker_int(root, 'lanes', 2)]
        do i = 1, size(PX_FAM_SEQ)
            m = marker_text(root, 'fam'//int2str(i))
            call assert_true(index(m, 'shared sealed same 0 0 '//int2str(mapped(1))) == 1, 'family '//int2str(PX_FAM_SEQ(i))//&
                &' at '//int2str(PX_FAM_NELEM(i))//': shared, sealed, the sums, no file, no lane mapping, the master''s one ('//m//')')
            do ip = 1, NPARTS_CASE
                lays(1,ip) = px_layout(PX_FAM_NELEM(i), PX_FAM_SEQ(i))
            enddo
            call assert_true(trim(marker_text(root, 'fam'//int2str(i)//'_backing')) == int2str(int(exchange_bytes(lays))), &
                &'the backing is the pass''s, '//int2str(int(exchange_bytes(lays)))//' bytes ('//&
                &marker_text(root, 'fam'//int2str(i)//'_backing')//')')
        enddo
        call assert_true(index(marker_text(root, 'fam_rested'), int2str(mapped(0))) == 1, 'REST leaves the master no mapping')
        call assert_false(file_exists(root%to_char()//'/pxfail_1') .or. file_exists(root%to_char()//'/pxfail_2'),&
            &'no part failed to publish')
        call assert_lanes_gone(root, pids)
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_px_families

    ! a lane killed inside its part, before it publishes (l_after .false.) or between its publication and its DONE:
    ! the pass fails, nothing is sealed, and no process or mapping of the case is left
    subroutine case_px_lane_killed( l_after )
        logical, intent(in) :: l_after
        class(fixture_master), allocatable :: master
        type(string)   :: cwd_saved, root
        integer        :: nfail0, pid
        integer(c_int) :: rc
        logical        :: ok
        write(*,'(A,L1)') 'case_px_lane_killed after publication: ', l_after
        nfail0 = tests_failed
        call enter_case('resident_px_killed', cwd_saved, root)
        if( l_after )then
            call put_marker(root%to_char(), 'hold2_1', 'hold')
        else
            call put_marker(root%to_char(), 'hold_1', 'hold')
        endif
        allocate(master)
        master%ctl     = root%to_char()
        master%px_plan = PX_ONE_PASS
        call master%start(name=string('resident px master'), new_session=.true.)
        if( l_after )then
            ok = await_marker(root, 'held2_1')
            call assert_true(ok .and. index(marker_text(root, 'pxmode_1'), 'shared '//int2str(mapped(1))) == 1, 'part 1 published on '//&
                &'its mapping and is held before DONE')
            pid = marker_int(root, 'held2_1', 1)
        else
            ok = await_marker(root, 'enter_1')
            call assert_true(ok, 'part 1 is held before it publishes')
            pid = marker_int(root, 'enter_1', 5)
        endif
        rc = c_kill(pid, SIGKILL)
        call assert_true(await_master(master) /= FORK_STATUS_STOPPED, 'the master fails')
        call assert_true(index(marker_text(root, 'failure'), 'part 1') > 0, 'naming the part: '//marker_text(root, 'failure'))
        call assert_false(file_exists(root%to_char()//'/pass1'), 'the set was never sealed')
        call assert_lanes_gone(root, [pid, marker_int(root, 'lanes', 1), marker_int(root, 'lanes', 2)])
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_px_lane_killed

    ! the master killed while both lanes hold their exchange mapping after publishing: both lanes end on their own
    subroutine case_px_master_killed()
        class(fixture_master), allocatable :: master
        type(string)   :: cwd_saved, root
        integer        :: nfail0, pids(2)
        integer(c_int) :: rc
        logical        :: ok
        write(*,'(A)') 'case_px_master_killed'
        nfail0 = tests_failed
        call enter_case('resident_px_master_killed', cwd_saved, root)
        call put_marker(root%to_char(), 'hold2_1', 'hold')
        call put_marker(root%to_char(), 'hold2_2', 'hold')
        allocate(master)
        master%ctl     = root%to_char()
        master%px_plan = PX_ONE_PASS
        call master%start(name=string('resident px master'), new_session=.true.)
        ok = await_marker(root, 'held2_1')
        if( ok ) ok = await_marker(root, 'held2_2')
        call assert_true(ok, 'both lanes hold a published slot')
        pids = [marker_int(root, 'held2_1', 1), marker_int(root, 'held2_2', 1)]
        rc = c_kill(master%get_pid(), SIGKILL)
        call assert_true(await_master(master) /= FORK_STATUS_STOPPED, 'the master is killed')
        call assert_true(pids_gone(pids, RESIDENT_SHUTDOWN_DEADLINE_MS), 'both lanes end, and their mappings with them')
        call assert_lanes_gone(root, pids)
        call leave_case(master, cwd_saved, root, nfail0)
    end subroutine case_px_master_killed

    ! one fixture lane and JOBs of a shared exchange whose descriptor is wrong: of another key only (it is closed
    ! and the one named never comes), of another size; then the right one and a JOB without exchange. The lane
    ! answers NO_EXCHANGE without running the part, stays, keeps no descriptor, and holds no mapping after a JOB
    subroutine case_px_descriptors()
        type(qsys_resident), target :: pool
        type(qsys_resident_frame) :: done, job
        type(part_exchange)       :: exch
        type(shared_memory)       :: other
        type(shared_memory), pointer :: backing
        type(part_layout) :: lay(1,1)
        type(string)      :: cwd_saved, root, fn(1,1)
        integer(int64)    :: pass_id, t0
        integer           :: nfail0, kind, ilane, status, nfd0, pid
        logical           :: ok
        write(*,'(A)') 'case_px_descriptors'
        nfail0 = tests_failed
        call enter_case('resident_px_descriptors', cwd_saved, root)
        call pool%new(fixture_argv(root), 1, ok, ready_timeout_ms=WAIT_MS)
        call assert_true(ok, 'a fixture lane starts')
        pid      = pool%get_lane_pid(1)
        nfd0     = open_fds(pid)
        lay(1,1) = px_layout(64)
        fn(1,1)  = root%to_char()//'/px_part1.bin'
        backing => pool%exchange_backing(exchange_bytes(lay))
        call assert_true(associated(backing), 'the pool makes a backing')
        if( .not. associated(backing) )then
            call pool%kill()
            call leave_fixture(cwd_saved, root, nfail0)
            return
        endif
        call exch%begin_pass(lay, fn, backing)
        ! a descriptor of another key: closed by the lane, which then waits in vain for its own
        pass_id = pool%next_pass_id()
        ok = backing%send(pool%slots(1)%fd_x, pass_id + 1_int64, 1_int64)
        call send_job(pass_id)
        t0 = monotonic_ns()
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. done%get_status() == RESIDENT_JOB_NO_EXCHANGE,&
            &'a JOB whose descriptor never comes is answered NO_EXCHANGE')
        call assert_true(monotonic_ns() - t0 >= int(RESIDENT_EXCH_WAIT_MS - 1000, int64) * 1000000_int64, 'after the wait')
        call assert_false(file_exists(root%to_char()//'/enter_1'), 'and its part never ran')
        ! a descriptor of the right key but another object
        call other%new(backing%bytes() + 4096_int64, ok)
        pass_id = pool%next_pass_id()
        ok = other%send(pool%slots(1)%fd_x, pass_id, 1_int64)
        call send_job(pass_id)
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. done%get_status() == RESIDENT_JOB_NO_EXCHANGE,&
            &'an object of another size is refused')
        call other%kill()
        ! the right one, then a JOB without exchange
        ok = pool%dispatch(1, pool%next_pass_id(), 1, root%to_char()//'/px.log', 'prg=refine3D px=1 pxn=64', .false.,&
            &0_int64, exchange=exch)
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. done%get_status() == RESIDENT_JOB_OK, 'the right descriptor runs')
        call exch%seal(ok)
        call assert_true(ok, 'and its slot seals')
        call assert_true(index(marker_text(root, 'pxmode_1'), 'shared '//int2str(mapped(1))) == 1, 'the part mapped the backing')
        call assert_int(mapped(0), exchange_mappings(pid), 'the lane holds no mapping after its JOB')
        call del_file(root%to_char()//'/enter_1')
        ok = pool%dispatch(1, pool%next_pass_id(), 1, root%to_char()//'/px.log', 'prg=refine3D', .false., 0_int64)
        call pool%wait_event(WAIT_MS, kind, ilane, done)
        call assert_true(kind == RESIDENT_EVENT_DONE .and. done%get_status() == RESIDENT_JOB_OK, 'a JOB without exchange '//&
            &'runs as before on the same lane')
        call assert_int(nfd0, open_fds(pid), 'the lane keeps no descriptor of the JOBs')
        call exch%kill()
        call pool%kill()
        call job%kill()
        call assert_lanes_gone(root, [pid])
        call leave_fixture(cwd_saved, root, nfail0)

    contains

        ! a JOB that names the exchange, sent raw: the master's own descriptor is not sent with it
        subroutine send_job( pid_pass )
            integer(int64), intent(in) :: pid_pass
            call job%new_job(pid_pass, 1, .false., 0_int64, root%to_char()//'/px.log', '', 'prg=refine3D px=1 pxn=64',&
                &exch=exch%job_text())
            status = pool%slots(1)%chan%send_frame(job%encode())
            pool%slots(1)%state   = SLOT_BUSY
            pool%slots(1)%pass_id = pid_pass
            pool%slots(1)%part    = 1
        end subroutine send_job

    end subroutine case_px_descriptors

    ! a forked child of a master that holds a shared backing: it inherits the mapping and drops it when it forgets
    ! the pool, while the parent's mapping stays and goes at the pool's end
    subroutine case_px_child()
        type(qsys_resident), target :: pool
        type(px_child) :: child
        type(shared_memory), pointer :: backing
        type(string) :: cwd_saved, root
        integer(int8), pointer :: b(:)
        integer :: nfail0, pid
        logical :: ok
        write(*,'(A)') 'case_px_child'
        nfail0 = tests_failed
        call enter_case('resident_px_child', cwd_saved, root)
        call pool%new(fixture_argv(root), 1, ok, ready_timeout_ms=WAIT_MS)
        pid = pool%get_lane_pid(1)
        backing => pool%exchange_backing(1048576_int64)
        call assert_true(associated(backing), 'a backing of 1 MiB')
        if( .not. associated(backing) )then
            call pool%kill()
            call leave_fixture(cwd_saved, root, nfail0)
            return
        endif
        b => backing%view(0_int64, 8_int64)
        b = 7_int8
        child%pool => pool
        child%ctl  =  root%to_char()
        call child%start(name=string('px child'))
        call child%await_final_status()
        call assert_true(index(marker_text(root, 'child'), int2str(mapped(1))//' '//int2str(mapped(0))) == 1, 'the child inherits the mapping and drops it: '//&
            &marker_text(root, 'child'))
        call assert_int(mapped(1), exchange_mappings(get_process_id()), 'the parent keeps its own')
        call assert_true(all(backing%view(0_int64, 8_int64) == 7_int8), 'and its contents')
        call pool%release_exchange()
        call assert_true(pool%get_exchange_bytes() == 0_int64, 'a released backing is gone')
        call assert_int(mapped(0), exchange_mappings(get_process_id()), 'with its mapping')
        call pool%release_exchange()
        backing => pool%exchange_backing(1048576_int64)
        call assert_true(associated(backing), 'and a later pass makes another')
        call pool%kill()
        call assert_int(mapped(0), exchange_mappings(get_process_id()), 'and drops it at the pool''s end')
        call child%destroy()
        call assert_lanes_gone(root, [pid])
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine case_px_child

    ! three parts of a generated script on the local queue in a directory whose path holds a blank: each script runs
    ! this program as a part writer, which publishes to the part's name on files; the master seals and reads them
    subroutine case_px_script()
        type(qsys_local), target :: qloc
        type(qsys_ctrl)     :: ctrl
        type(chash)         :: job, q_descr
        type(part_exchange) :: exch
        type(part_slot)     :: slot
        type(shared_memory), pointer             :: none
        type(part_layout),   allocatable         :: lay(:,:)
        type(string),        allocatable         :: fn(:,:)
        integer,             allocatable, target :: parts(:,:)
        real(real32),        allocatable         :: sums(:), ref(:)
        real(real32),        pointer             :: v(:)
        type(string) :: cwd_saved, root, stand_in, exe
        integer      :: nfail0, ip, j, funit, ios
        logical      :: ok
        integer, parameter :: NSCRIPT = 3
        write(*,'(A)') 'case_px_script'
        nfail0 = tests_failed
        call enter_case('resident px script', cwd_saved, root)
        exe = self_exe_path()
        if( exe%strlen_trim() == 0 ) call get_command_argument_string(exe)
        stand_in = root//'/part writer.sh'
        open(newunit=funit, file=stand_in%to_char(), status='replace', action='write', iostat=ios)
        write(funit,'(a)') '#!/bin/bash'
        write(funit,'(a)') 'part=""; for a in "$@"; do case "$a" in part=*) part="${a#part=}";; esac; done'
        write(funit,'(a)') posix_quote(exe%to_char())//' test=forked_process '//posix_quote('dir='//root%to_char())//&
            &' --part-writer "$part" || exit $?'
        write(funit,'(a)') 'touch "'//JOB_FINISHED_FBODY//'$part"'
        close(funit)
        ios = simple_chmod(stand_in, '+x')
        allocate(lay(1, NSCRIPT), fn(1, NSCRIPT))
        do ip = 1, NSCRIPT
            lay(1,ip) = px_layout(PX_NELEM)
            fn(1,ip)  = root%to_char()//'/px_part'//int2str(ip)//'.bin'
        enddo
        none => null()
        call exch%begin_pass(lay, fn, none)
        parts = split_nobjs_even(NPTCLS_CASE, NSCRIPT)
        call qloc%new()
        call ctrl%new(stand_in, qloc, parts, [1, NSCRIPT], NSCRIPT, .false.)
        call job%new(4)
        call job%set('prg',  'refine3D')
        call job%set('nthr', '1')
        call q_descr%new(4)
        call q_descr%set('qsys_name', 'local')
        call ctrl%prep_part_jobs(job, string('.simple'), q_descr)
        call ctrl%schedule_jobs
        call assert_true(all([(file_exists(root%to_char()//'/'//JOB_FINISHED_FBODY//int2str(ip)), ip = 1, NSCRIPT)]),&
            &'the three scripts finish')
        call exch%seal(ok)
        call assert_true(ok, 'their files seal: '//exch%why())
        allocate(sums(PX_NELEM), source=0.)
        if( ok )then
            do ip = 1, NSCRIPT
                call exch%open_slot(ip, 1, lay(1,ip), fn(1,ip), slot)
                v => slot%r4(PX_F_VAL)
                do j = 1, size(v)
                    sums(j) = sums(j) + v(j)
                enddo
                call slot%kill()
            enddo
        endif
        ref = px_reference(NSCRIPT, PX_NELEM)
        call assert_true(all(sums == ref), 'and give the direct sums')
        call exch%finish_pass()
        call assert_false(file_exists(fn(1,1)), 'the files go with the pass')
        call ctrl%kill()
        call qloc%kill()
        call job%kill()
        call q_descr%kill()
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine case_px_script

    ! whether this process runs as a script's part writer ('--part-writer <part>' on its command line)
    module logical function is_part_writer_fixture()
        character(len=32) :: arg
        integer           :: i
        is_part_writer_fixture = .false.
        do i = 1, command_argument_count()
            call get_command_argument(i, arg)
            if( trim(arg) == '--part-writer' ) is_part_writer_fixture = .true.
        enddo
    end function is_part_writer_fixture

    ! publishes the part after '--part-writer' to ctl_dir on files, as a script's part does; its exit status
    module integer function serve_part_writer_fixture( ctl_dir ) result( status )
        character(len=*), intent(in) :: ctl_dir
        character(len=32) :: arg
        integer           :: i, part, ios
        status = 2
        do i = 1, command_argument_count() - 1
            call get_command_argument(i, arg)
            if( trim(arg) /= '--part-writer' ) cycle
            call get_command_argument(i + 1, arg)
            read(arg, *, iostat=ios) part
            if( ios /= 0 ) return
            call px_publish(ctl_dir, part, PX_NELEM, 0)
            status = 0
            if( file_exists(ctl_dir//'/pxfail_'//int2str(part)) ) status = 1
            return
        enddo
    end function serve_part_writer_fixture

    ! the descriptors process pid holds (Linux), -1 where they cannot be counted
    integer function open_fds( pid ) result( n )
        integer, intent(in) :: pid
        character(len=:), allocatable :: listing
        character(len=64) :: line
        integer           :: funit, ios
        n = -1
        if( .not. file_exists('/proc/'//int2str(pid)//'/maps') ) return
        listing = cwd_of_case(string(CWD_GLOB))//'/.fds_'//int2str(pid)
        call exec_cmdline('ls /proc/'//int2str(pid)//'/fd > '//posix_quote(listing)//' 2>/dev/null', suppress_errors=.true.)
        open(newunit=funit, file=listing, status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        n = 0
        do
            read(funit,'(a)', iostat=ios) line
            if( ios /= 0 ) exit
            n = n + 1
        enddo
        close(funit, status='delete')
    end function open_fds

    ! ---- the supervisor's helpers ----

    ! a case directory, which is also the master's and the lanes' working directory
    subroutine enter_case( tag, cwd_saved, root )
        character(len=*), intent(in)    :: tag
        type(string),     intent(inout) :: cwd_saved, root
        call enter_fixture(tag, cwd_saved, root)
        call simple_getcwd(root)
        CWD_GLOB = root%to_char()
    end subroutine enter_case

    ! a forked master in its own session over the case directory, started with the fixture lanes
    subroutine start_master( master, root, l_dealt, at_once )
        class(fixture_master), allocatable, intent(inout) :: master
        type(string),                       intent(in)    :: root
        logical,               optional,    intent(in)    :: l_dealt
        integer,               optional,    intent(in)    :: at_once
        allocate(master)
        master%ctl = root%to_char()
        if( present(l_dealt) ) master%l_dealt = l_dealt
        if( present(at_once) ) master%at_once = at_once
        call master%start(name=string('resident master'), new_session=.true.)
    end subroutine start_master

    ! the master's final status, waiting at most WAIT_MS; on time-out its session is killed and the case fails
    integer function await_master( master ) result( status )
        class(fixture_master), intent(inout) :: master
        integer(int64) :: t_end
        integer(c_int) :: rc
        t_end = monotonic_ns() + int(WAIT_MS, int64) * 1000000_int64
        do
            status = master%status()
            if( status /= FORK_STATUS_RUNNING ) return
            if( monotonic_ns() > t_end ) exit
            rc = c_usleep(MARKER_US)
        enddo
        call assert_true(.false., 'the master ended within its deadline')
        call master%signal_group(SIGKILL)
        call master%await_final_status()
        status = master%status()
    end function await_master

    ! leaves a case: a master still running is killed with its session, then the case directory goes unless a check
    ! failed
    subroutine leave_case( master, cwd_saved, root, nfail0 )
        class(fixture_master), allocatable, intent(inout) :: master
        type(string),                       intent(in)    :: cwd_saved, root
        integer,                            intent(in)    :: nfail0
        if( allocated(master) )then
            if( master%status() == FORK_STATUS_RUNNING )then
                call master%signal_group(SIGKILL)
                call master%await_final_status()
            endif
            call master%destroy()
            deallocate(master)
        endif
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine leave_case

    ! this program as a fixture lane over the control directory ctl
    function fixture_argv( ctl ) result( argv )
        class(string), intent(in) :: ctl
        type(string), allocatable :: argv(:)
        type(string) :: exe
        exe = self_exe_path()
        if( exe%strlen_trim() == 0 )then
            call get_command_argument_string(exe)
        endif
        allocate(argv(3))
        argv(1) = exe
        argv(2) = 'test=forked_process'
        argv(3) = 'dir='//ctl%to_char()
    end function fixture_argv

    ! argument 0 when the platform does not tell this program's path
    subroutine get_command_argument_string( exe )
        type(string), intent(inout) :: exe
        character(len=4096) :: arg0
        call get_command_argument(0, arg0)
        exe = trim(arg0)
    end subroutine get_command_argument_string

    ! the resolved working directory of the case
    function cwd_of_case( root ) result( dir )
        class(string), intent(in) :: root
        character(len=:), allocatable :: dir
        dir = root%to_char()
    end function cwd_of_case

    ! writes text to dir/name through a temporary and a rename: a reader sees all of it or nothing
    subroutine put_marker( dir, name, text )
        character(len=*), intent(in) :: dir, name, text
        character(len=:), allocatable :: tmp
        integer :: funit, ios, status
        tmp = dir//'/.'//name//'.'//int2str(get_process_id())
        open(newunit=funit, file=tmp, status='replace', action='write', iostat=ios)
        if( ios /= 0 ) return
        write(funit,'(a)') text
        close(funit)
        call rename(tmp, dir//'/'//name, status)
    end subroutine put_marker

    ! whether dir/name appears within WAIT_MS
    logical function await_marker( root, name ) result( found )
        class(string),    intent(in) :: root
        character(len=*), intent(in) :: name
        integer(int64) :: t_end
        integer(c_int) :: rc
        t_end = monotonic_ns() + int(WAIT_MS, int64) * 1000000_int64
        do
            found = file_exists(root%to_char()//'/'//name)
            if( found ) return
            if( monotonic_ns() > t_end ) return
            rc = c_usleep(MARKER_US)
        enddo
    end function await_marker

    ! the whole text of dir/name ('' when absent)
    function marker_text( root, name ) result( text )
        class(string),    intent(in) :: root
        character(len=*), intent(in) :: name
        character(len=:), allocatable :: text
        character(len=4096) :: line
        integer             :: funit, ios
        text = ''
        open(newunit=funit, file=root%to_char()//'/'//name, status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        do
            read(funit,'(a)', iostat=ios) line
            if( ios /= 0 ) exit
            text = text//trim(line)//' '
        enddo
        close(funit)
    end function marker_text

    ! the k-th integer of dir/name's first line (0 when absent)
    integer function marker_int( root, name, k ) result( val )
        class(string),    intent(in) :: root
        character(len=*), intent(in) :: name
        integer,          intent(in) :: k
        val = int(marker_int8(root, name, k))
    end function marker_int

    integer(int64) function marker_int8( root, name, k ) result( val )
        class(string),    intent(in) :: root
        character(len=*), intent(in) :: name
        integer,          intent(in) :: k
        integer(int64)     :: vals(8)
        character(len=512) :: line
        integer            :: funit, ios
        val  = 0_int64
        vals = 0_int64
        open(newunit=funit, file=root%to_char()//'/'//name, status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        read(funit,'(a)', iostat=ios) line
        close(funit)
        if( ios /= 0 ) return
        read(line, *, iostat=ios) vals(1:k)
        val = vals(k)
    end function marker_int8

    ! prints what happened and the milliseconds since t0
    subroutine report_ms( what, t0 )
        character(len=*), intent(in) :: what
        integer(int64),   intent(in) :: t0
        write(*,'(A,I0,A)') '>>> '//what//': ', (monotonic_ns() - t0) / 1000000_int64, ' ms'
    end subroutine report_ms

    ! the largest number of parts between their enter and exit at one enter
    integer function max_overlap( t_enter, t_exit ) result( nmax )
        integer(int64), intent(in) :: t_enter(:), t_exit(:)
        integer :: i, j, n
        nmax = 0
        do i = 1, size(t_enter)
            n = 0
            do j = 1, size(t_enter)
                if( t_enter(j) <= t_enter(i) .and. t_exit(j) > t_enter(i) ) n = n + 1
            enddo
            nmax = max(nmax, n)
        enddo
    end function max_overlap

    ! whether every pid has ended (no such process) within deadline_ms
    logical function pids_gone( pids, deadline_ms ) result( gone )
        integer, intent(in) :: pids(:), deadline_ms
        integer(int64) :: t_end
        integer(c_int) :: rc
        integer        :: i
        t_end = monotonic_ns() + int(deadline_ms, int64) * 1000000_int64
        do
            gone = .true.
            do i = 1, size(pids)
                if( pids(i) > 0 )then
                    if( c_kill(pids(i), 0_c_int) == 0 ) gone = .false.
                endif
            enddo
            if( gone ) return
            if( monotonic_ns() > t_end ) return
            rc = c_usleep(MARKER_US)
        enddo
    end function pids_gone

    ! whether nobody can read lane ilane's JOB pipe any more, within deadline_ms: every thread of the lane has ended
    logical function job_pipe_unread( pool, ilane, deadline_ms ) result( unread )
        type(qsys_resident), intent(in) :: pool
        integer,             intent(in) :: ilane, deadline_ms
        type(c_pollfd) :: fds(1)
        integer        :: nready
        fds(1)%fd = int(pool%slots(ilane)%fd_to, c_int)
        call poll_fds(fds, 1, deadline_ms, nready)
        unread = iand(fds(1)%revents, ior(POLLERR, POLLHUP)) /= 0_c_short
    end function job_pipe_unread

    ! after a case: none of its lanes alive, and on Linux no process at all working in the case directory; a lane
    ! still alive after the deadline fails the case and is killed by its recorded pid
    subroutine assert_lanes_gone( root, pids )
        class(string), intent(in) :: root
        integer,       intent(in) :: pids(:)
        integer(c_int) :: rc
        integer        :: i
        logical        :: gone
        gone = pids_gone(pids, RESIDENT_SHUTDOWN_DEADLINE_MS)
        call assert_true(gone, 'no lane of the case is left')
        if( .not. gone )then
            do i = 1, size(pids)
                if( pids(i) > 0 ) rc = c_kill(pids(i), SIGKILL)
            enddo
        endif
#if defined(__linux__)
        call assert_int(0, processes_in(root%to_char()), 'no process of the case is left in its directory')
#endif
    end subroutine assert_lanes_gone

    ! the processes other than this one whose working directory is dir (Linux)
    integer function processes_in( dir ) result( n )
        character(len=*), intent(in) :: dir
        character(len=:), allocatable :: listing
        character(len=64) :: line
        integer           :: funit, ios, pid
        n       = 0
        listing = dir//'/.processes_left'
        call exec_cmdline('cd / && for p in /proc/[0-9]*; do [ "$(readlink $p/cwd 2>/dev/null)" = '//posix_quote(dir)//&
            &' ] && echo ${p#/proc/}; done > '//posix_quote(listing)//' 2>/dev/null', suppress_errors=.true.)
        open(newunit=funit, file=listing, status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        do
            read(funit,'(a)', iostat=ios) line
            if( ios /= 0 ) exit
            read(line, *, iostat=ios) pid
            if( ios /= 0 ) cycle
            if( pid /= get_process_id() )then
                n = n + 1
                write(*,'(A)') 'a process is left in the case directory: '//trim(line)
            endif
        enddo
        close(funit, status='delete')
    end function processes_in

    subroutine raw_write( fd, bytes )
        integer(c_int),   intent(in) :: fd
        character(len=*), intent(in) :: bytes
        character(kind=c_char), allocatable, target :: buf(:)
        integer(c_size_t) :: n
        allocate(buf(len(bytes)))
        buf = transfer(bytes, buf)
        n = c_write(fd, c_loc(buf(1)), int(len(bytes), c_size_t))
        deallocate(buf)
    end subroutine raw_write

end submodule simple_qsys_resident_tester
