!@descr: unit tests for persistent-worker wire message modules
! Pins the message-type enum values and, per message type, new/kill and the raw serialise/transfer
! round trip (buffer length = sizeof), and which script paths a task may carry.
module simple_persistent_worker_message_tester
use simple_defs,                                only: STDLEN
use simple_string,                              only: string
use simple_string_utils,                        only: int2str
use simple_syslib,                              only: simple_getcwd, get_process_id, del_file
use simple_timer,                               only: timer_int_kind
use simple_test_utils,                          only: assert_true, assert_int
use simple_persistent_worker_message_types,     only: WORKER_TERMINATE_MSG, WORKER_HEARTBEAT_MSG, WORKER_TASK_MSG, WORKER_STATUS_MSG, WORKER_NEW_TASK_MSG
use simple_persistent_worker_message_base,      only: qsys_persistent_worker_message_base
use simple_persistent_worker_message_heartbeat, only: qsys_persistent_worker_message_heartbeat
use simple_persistent_worker_message_task,      only: qsys_persistent_worker_message_task
use simple_persistent_worker_message_status,    only: qsys_persistent_worker_message_status
use simple_persistent_worker_message_terminate, only: qsys_persistent_worker_message_terminate
implicit none

public  :: run_all_persistent_worker_message_tests
private
#include "simple_local_flags.inc"

contains

    subroutine run_all_persistent_worker_message_tests()
        write(*,'(A)') '**** running all persistent worker message tests ****'
        call test_message_type_enum_values()
        call test_base_message_new_kill_and_serialise()
        call test_heartbeat_new_kill_and_serialise()
        call test_task_new_kill_and_serialise()
        call test_task_path_fault()
        call test_status_new_kill_and_serialise()
        call test_terminate_new_kill_and_serialise()
        write(*,'(A)') '**** persistent worker message tests done ****'
    end subroutine run_all_persistent_worker_message_tests

    subroutine test_message_type_enum_values()
        write(*,'(A)') 'test_message_type_enum_values'
        call assert_int(1, WORKER_TERMINATE_MSG, 'WORKER_TERMINATE_MSG == 1')
        call assert_int(2, WORKER_HEARTBEAT_MSG, 'WORKER_HEARTBEAT_MSG == 2')
        call assert_int(3, WORKER_TASK_MSG,      'WORKER_TASK_MSG == 3')
        call assert_int(4, WORKER_NEW_TASK_MSG,  'WORKER_NEW_TASK_MSG == 4')
        call assert_int(5, WORKER_STATUS_MSG,    'WORKER_STATUS_MSG == 5')
    end subroutine test_message_type_enum_values

    subroutine test_base_message_new_kill_and_serialise()
        character(len=:), allocatable :: buffer
        type(qsys_persistent_worker_message_base) :: msg, decoded
        write(*,'(A)') 'test_base_message_new_kill_and_serialise'

        msg%msg_type = 99
        call msg%new() ! intentional no-op in base class
        call assert_int(99, msg%msg_type, 'base new() is no-op and preserves msg_type')

        call msg%kill() ! intentional no-op in base class
        call assert_int(99, msg%msg_type, 'base kill() is no-op and preserves msg_type')

        call msg%serialise(buffer)
        call assert_int(int(sizeof(msg), kind=4), len(buffer), 'base serialise buffer length equals sizeof(base)')
        decoded = transfer(buffer, decoded)
        call assert_int(msg%msg_type, decoded%msg_type, 'base serialise/transfer roundtrip preserves msg_type')
    end subroutine test_base_message_new_kill_and_serialise

    subroutine test_heartbeat_new_kill_and_serialise()
        character(len=:), allocatable :: buffer
        type(qsys_persistent_worker_message_heartbeat) :: msg, decoded
        write(*,'(A)') 'test_heartbeat_new_kill_and_serialise'

        call msg%new()
        call assert_int(WORKER_HEARTBEAT_MSG, msg%msg_type, 'heartbeat new() sets msg_type')
        call assert_int(0, msg%worker_id,                'heartbeat new() resets worker_id')
        call assert_true(msg%heartbeat_time == 0, 'heartbeat new() resets heartbeat_time')
        call assert_int(0, msg%nthr_used,                'heartbeat new() resets nthr_used')
        call assert_int(0, msg%nthr_total,               'heartbeat new() resets nthr_total')
        call assert_int(0, msg%fd,                       'heartbeat new() resets fd')
        call assert_true(len_trim(msg%worker_uid) == 0,  'heartbeat new() resets worker_uid')

        msg%worker_id      = 7
        msg%heartbeat_time = 2224713600_timer_int_kind
        msg%nthr_used      = 3
        msg%nthr_total     = 8
        msg%fd             = 42
        msg%worker_uid     = 'nodeA_4242'
        call msg%serialise(buffer)
        call assert_int(int(sizeof(msg), kind=4), len(buffer), 'heartbeat serialise buffer length equals sizeof(heartbeat)')
        decoded = transfer(buffer, decoded)
        call assert_int(WORKER_HEARTBEAT_MSG, decoded%msg_type, 'heartbeat roundtrip msg_type')
        call assert_int(7, decoded%worker_id, 'heartbeat roundtrip worker_id')
        call assert_true(decoded%heartbeat_time == 2224713600_timer_int_kind, 'heartbeat preserves a 2040 timestamp')
        call assert_int(3, decoded%nthr_used, 'heartbeat roundtrip nthr_used')
        call assert_int(8, decoded%nthr_total, 'heartbeat roundtrip nthr_total')
        call assert_int(42, decoded%fd, 'heartbeat roundtrip fd')
        call assert_true(trim(decoded%worker_uid) == 'nodeA_4242', 'heartbeat roundtrip worker_uid')

        call msg%kill()
        call assert_int(0, msg%msg_type,               'heartbeat kill() resets msg_type')
        call assert_int(0, msg%worker_id,              'heartbeat kill() resets worker_id')
        call assert_true(msg%heartbeat_time == 0, 'heartbeat kill() resets heartbeat_time')
        call assert_int(0, msg%nthr_used,              'heartbeat kill() resets nthr_used')
        call assert_int(0, msg%nthr_total,             'heartbeat kill() resets nthr_total')
        call assert_int(0, msg%fd,                     'heartbeat kill() resets fd')
        call assert_true(len_trim(msg%worker_uid) == 0,'heartbeat kill() resets worker_uid')
    end subroutine test_heartbeat_new_kill_and_serialise

    subroutine test_task_new_kill_and_serialise()
        character(len=:), allocatable :: buffer
        type(qsys_persistent_worker_message_task) :: msg, decoded
        write(*,'(A)') 'test_task_new_kill_and_serialise'

        call msg%new()
        call assert_int(WORKER_TASK_MSG, msg%msg_type, 'task new() sets msg_type')
        call assert_int(0, msg%job_id,                 'task new() resets job_id')
        call assert_int(0, msg%queue_time,             'task new() resets queue_time')
        call assert_int(0, msg%start_time,             'task new() resets start_time')
        call assert_int(0, msg%end_time,               'task new() resets end_time')
        call assert_int(0, msg%exit_code,              'task new() resets exit_code')
        call assert_int(0, msg%nthr,                   'task new() resets nthr')
        call assert_true(.not. msg%submitted,          'task new() resets submitted')
        call assert_true(.not. msg%priority,           'task new() resets priority')
        call assert_true(len_trim(msg%script_path) == 0, 'task new() resets script_path')

        msg%job_id     = 21
        msg%queue_time = 100
        msg%start_time = 101
        msg%end_time   = 102
        msg%exit_code  = 0
        msg%nthr       = 4
        msg%submitted  = .true.
        msg%priority   = .true.
        msg%script_path = '/tmp/task_0021.sh'
        msg%exit_code_path = '/tmp/EXIT_CODE_JOB_21'
        call msg%serialise(buffer)
        call assert_int(int(sizeof(msg), kind=4), len(buffer), 'task serialise buffer length equals sizeof(task)')
        decoded = transfer(buffer, decoded)
        call assert_int(WORKER_TASK_MSG, decoded%msg_type, 'task roundtrip msg_type')
        call assert_int(21, decoded%job_id, 'task roundtrip job_id')
        call assert_int(100, decoded%queue_time, 'task roundtrip queue_time')
        call assert_int(101, decoded%start_time, 'task roundtrip start_time')
        call assert_int(102, decoded%end_time, 'task roundtrip end_time')
        call assert_int(0, decoded%exit_code, 'task roundtrip exit_code')
        call assert_int(4, decoded%nthr, 'task roundtrip nthr')
        call assert_true(decoded%submitted, 'task roundtrip submitted')
        call assert_true(decoded%priority, 'task roundtrip priority')
        call assert_true(trim(decoded%script_path) == '/tmp/task_0021.sh', 'task roundtrip script_path')
        call assert_true(trim(decoded%exit_code_path) == '/tmp/EXIT_CODE_JOB_21', 'task roundtrip exit_code_path')
        call assert_true(len(buffer) <= 1460, 'a task fits the 1460-byte socket buffer')

        call msg%kill()
        call assert_int(0, msg%msg_type,                'task kill() resets msg_type')
        call assert_int(0, msg%job_id,                  'task kill() resets job_id')
        call assert_int(0, msg%queue_time,              'task kill() resets queue_time')
        call assert_int(0, msg%start_time,              'task kill() resets start_time')
        call assert_int(0, msg%end_time,                'task kill() resets end_time')
        call assert_int(0, msg%exit_code,               'task kill() resets exit_code')
        call assert_int(0, msg%nthr,                    'task kill() resets nthr')
        call assert_true(.not. msg%submitted,           'task kill() resets submitted')
        call assert_true(.not. msg%priority,            'task kill() resets priority')
        call assert_true(len_trim(msg%script_path) == 0,'task kill() resets script_path')
        call assert_true(len_trim(msg%exit_code_path) == 0,'task kill() resets exit_code_path')
    end subroutine test_task_new_kill_and_serialise

    ! which script paths a worker may run: spaces, quotes and accented letters are part of folder names, and bash
    ! gets the path as one argument
    subroutine test_task_path_fault()
        type(qsys_persistent_worker_message_task) :: msg
        character(len=:), allocatable :: cwd, script
        type(string) :: dir
        integer      :: unit
        write(*,'(A)') 'test_task_path_fault'
        call simple_getcwd(dir)
        cwd    = dir%to_char()
        script = 'worker task''s é+~ '//int2str(get_process_id())//'.sh'
        open(newunit=unit, file=script, status='new', action='write')
        close(unit)
        call msg%new()
        call assert_true(len(msg%path_fault()) > 0, 'a task without a script is refused')
        msg%script_path = cwd//'/'//script
        call assert_true(len(msg%path_fault()) == 0, 'a script with spaces, a quote and other characters may run')
        msg%script_path = script
        call assert_true(len(msg%path_fault()) > 0, 'a relative path is refused, though the file is there')
        msg%script_path = cwd//'/'//script//'.none'
        call assert_true(len(msg%path_fault()) > 0, 'a script that does not exist is refused')
        msg%script_path = cwd//'/'//script//achar(10)
        call assert_true(index(msg%path_fault(), 'control character') > 0, 'a line break is refused')
        msg%script_path = '/'//repeat('a', STDLEN-1)
        call assert_true(index(msg%path_fault(), 'too long') > 0, 'a path that fills its field is refused')
        msg%script_path    = cwd//'/'//script
        msg%exit_code_path = '/'//repeat('a', STDLEN-1)
        call assert_true(index(msg%path_fault(), 'too long') > 0, 'an exit-status path that fills its field is refused')
        call del_file(script)
    end subroutine test_task_path_fault

    subroutine test_status_new_kill_and_serialise()
        character(len=:), allocatable :: buffer
        type(qsys_persistent_worker_message_status) :: msg, decoded
        write(*,'(A)') 'test_status_new_kill_and_serialise'

        call msg%new()
        call assert_int(WORKER_STATUS_MSG, msg%msg_type, 'status new() sets msg_type')
        call assert_int(0, msg%status,                   'status new() resets status')
        call assert_true(len_trim(msg%message) == 0,     'status new() resets message')

        msg%status  = 2
        msg%message = 'busy'
        call msg%serialise(buffer)
        call assert_int(int(sizeof(msg), kind=4), len(buffer), 'status serialise buffer length equals sizeof(status)')
        decoded = transfer(buffer, decoded)
        call assert_int(WORKER_STATUS_MSG, decoded%msg_type, 'status roundtrip msg_type')
        call assert_int(2, decoded%status, 'status roundtrip status')
        call assert_true(trim(decoded%message) == 'busy', 'status roundtrip message')

        call msg%kill()
        call assert_int(0, msg%msg_type,             'status kill() resets msg_type')
        call assert_int(0, msg%status,               'status kill() resets status')
        call assert_true(len_trim(msg%message) == 0, 'status kill() resets message')
    end subroutine test_status_new_kill_and_serialise

    subroutine test_terminate_new_kill_and_serialise()
        character(len=:), allocatable :: buffer
        type(qsys_persistent_worker_message_terminate) :: msg, decoded
        write(*,'(A)') 'test_terminate_new_kill_and_serialise'

        call msg%new()
        call assert_int(WORKER_TERMINATE_MSG, msg%msg_type, 'terminate new() sets msg_type')
        call assert_int(0, msg%terminate_time,              'terminate new() resets terminate_time')
        call assert_true(len_trim(msg%reason) == 0,         'terminate new() resets reason')

        msg%terminate_time = 555
        msg%reason         = 'shutdown'
        call msg%serialise(buffer)
        call assert_int(int(sizeof(msg), kind=4), len(buffer), 'terminate serialise buffer length equals sizeof(terminate)')
        decoded = transfer(buffer, decoded)
        call assert_int(WORKER_TERMINATE_MSG, decoded%msg_type, 'terminate roundtrip msg_type')
        call assert_int(555, decoded%terminate_time, 'terminate roundtrip terminate_time')
        call assert_true(trim(decoded%reason) == 'shutdown', 'terminate roundtrip reason')

        call msg%kill()
        call assert_int(0, msg%msg_type,                 'terminate kill() resets msg_type')
        call assert_int(0, msg%terminate_time,           'terminate kill() resets terminate_time')
        call assert_true(len_trim(msg%reason) == 0,      'terminate kill() resets reason')
    end subroutine test_terminate_new_kill_and_serialise

end module simple_persistent_worker_message_tester
