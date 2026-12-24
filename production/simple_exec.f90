!@descr: executes SIMPLE: public, stream and internal programs, resident lanes, the persistent worker, tests (test=)
program simple_exec
use simple_exec_api
use simple_parameters,               only: parameters
use simple_persistent_worker_server, only: persistent_worker
use simple_memory_monitor,           only: mem_monitor_init, mem_monitor_finish
use simple_qsys_process_pool,        only: stop_process_pool
use simple_exec_role,                only: set_exec_role, EXEC_ROLE_STREAM
#ifdef SIMPLE_TESTS
use simple_test_exec_api, only: make_test_ui, list_simple_test_prgs_in_ui, get_test_prg_ptr,&
    &exec_test_class_commander, exec_test_highlevel_commander, exec_test_single_commander, exec_test_stream_commander
use simple_test_utils,    only: fix_test_seed, set_test_seed_offset
#endif
implicit none
#include "simple_local_flags.inc"
type(ui_program), pointer :: ptr2prg
character(len=STDLEN)      :: xarg, prg
character(len=XLONGSTRLEN) :: entire_line
type(cmdline)              :: cline
integer                    :: cmdstat, cmdlen, pos
integer(timer_int_kind)    :: t0
real(dp)                   :: rt_exec
logical                    :: l_silent, l_did_execute
! start timer
t0 = tic()
! parse command-line
call get_command_argument(1, xarg, cmdlen, cmdstat)
if( cmdstat == 0 .and. trim(xarg) == '--resident' )then
    ! a resident lane of a master's local queue, started with its pipes; it ends the process
    call run_resident_lane
else if( cmdstat == 0 .and. trim(xarg) == 'prg=persistent_worker' )then
    ! the persistent worker reads its own arguments (server, port, worker_id, nthr), which are no command-line keys
    call run_persistent_worker
else
    call get_command(entire_line)
    pos = index(xarg, '=') ! position of '='
    call cmdline_err( cmdstat, cmdlen, xarg, pos )
    prg = xarg(pos+1:) ! this is the program name
    ! a test names itself first (test=), before any UI is made
    if( xarg(:pos) == 'test=' )then
#ifdef SIMPLE_TESTS
        call run_test
#else
        THROW_HARD('test='//trim(prg)//' needs a build with the tests; configure with BUILD_TESTS=ON')
#endif
        call finish_run
    else if( is_internal_program(trim(prg)) )then
        ! a program of the private table, or the entry of a cluster part's command, as its worker runs it
        call run_internal_program(trim(prg))
    else
        call run_program
        call finish_run
    endif
endif

contains

    ! the end of a public program or a test
    subroutine finish_run
        ! kill any persistent worker server if it was launched by this execution
        if( associated(persistent_worker%server) )then
            call persistent_worker%server%kill()
        endif
        ! the resident lanes of this execution's runs end with it
        call stop_process_pool
        call mem_monitor_finish
        ! close log file
        if( logfhandle .ne. OUTPUT_UNIT )then
            if( is_open(logfhandle) ) call fclose(logfhandle)
        endif
        if( .not. l_silent )then
            call simple_print_git_version(SIMPLE_GIT_VERSION)
            ! end timer and print
            rt_exec = toc(t0)
            call simple_print_timer(rt_exec)
        endif
    end subroutine finish_run

    ! a program of the public UI (prg=), in the stream role for a stream program
    subroutine run_program
        ! make UI
        call make_ui
        if( trim(prg) == 'print_ui_json' )then
            call print_ui_json
            stop
        endif
        if( str_has_substr(entire_line, 'prg=list') )then
            call list_simple_prgs_in_ui
            stop
        endif
        ! validate program name before parsing (gives a friendly error for typos)
        ptr2prg => null()
        call get_prg_ptr(string(trim(prg)), ptr2prg)
        if( .not. associated(ptr2prg) )then
            THROW_HARD('Program "'//trim(prg)//'" not recognized. Use prg=list to see available programs.')
        endif
        if( is_stream_program(ptr2prg) ) call set_exec_role(EXEC_ROLE_STREAM)
        ! parse command line into cline object
        call cline%parse
        ! generate script for queue submission?
        call script_exec(cline, string(trim(prg)), string('simple_exec'))
        call mem_monitor_init(cline, 'simple_exec:'//trim(prg))
        l_silent      = .false.
        l_did_execute = .false. ! will be set to true if one program was executed
        call exec_project_commander(   trim(prg), cline, l_silent, l_did_execute)
        call exec_preproc_commander(   trim(prg), cline, l_silent, l_did_execute)
        call exec_refine2D_commander(  trim(prg), cline, l_silent, l_did_execute)
        call exec_cavgproc_commander(  trim(prg), cline, l_silent, l_did_execute)
        call exec_solve3D_commander(   trim(prg), cline, l_silent, l_did_execute)
        call exec_refine3D_commander(  trim(prg), cline, l_silent, l_did_execute)
        call exec_denoise_commander(   trim(prg), cline, l_silent, l_did_execute)
        call exec_filter_commander(    trim(prg), cline, l_silent, l_did_execute)
        call exec_image_commander(     trim(prg), cline, l_silent, l_did_execute)
        call exec_mask_commander(      trim(prg), cline, l_silent, l_did_execute)
        call exec_ori_commander(       trim(prg), cline, l_silent, l_did_execute)
        call exec_print_commander(     trim(prg), cline, l_silent, l_did_execute)
        call exec_sim_commander(       trim(prg), cline, l_silent, l_did_execute)
        call exec_volume_commander(    trim(prg), cline, l_silent, l_did_execute)
        call exec_sieve_commander(     trim(prg), cline, l_silent, l_did_execute)
        call exec_sym_commander(       trim(prg), cline, l_silent, l_did_execute)
        call exec_res_commander(       trim(prg), cline, l_silent, l_did_execute)
        call exec_dock_commander(      trim(prg), cline, l_silent, l_did_execute)
        call exec_validate_commander(  trim(prg), cline, l_silent, l_did_execute)
        call exec_other_commander(     trim(prg), cline, l_silent, l_did_execute)
        call exec_stream_commander(    trim(prg), cline, l_silent, l_did_execute)
        if( .not. l_did_execute )then
            THROW_HARD('Program "'//trim(prg)//'" not recognized. Use prg=list to see available programs.')
        endif
        call update_job_descriptions_in_project(string(trim(prg)), cline)
    end subroutine run_program

#ifdef SIMPLE_TESTS
    ! a test of the test UI (test=), with the one fixed seed of every test run, inherited by the commanders
    ! and the distributed workers
    subroutine run_test
        call fix_test_seed
        ! make UI
        call make_test_ui
        if( str_has_substr(entire_line, 'test=list') )then
            call list_simple_test_prgs_in_ui
            stop
        endif
        ! validate program name before parsing (gives a friendly error for typos)
        ptr2prg => null()
        call get_test_prg_ptr(string(trim(prg)), ptr2prg)
        if( .not. associated(ptr2prg) )then
            THROW_HARD('Program test "'//trim(prg)//'" not recognized. Use test=list to see available programs.')
        endif
        ! parse command line into cline object
        call cline%parse
        ! The parameter lifecycle is shared with production commands and keys its execution context from prg: carry
        ! the test's name into the standard program field before any commander constructs parameters.
        call cline%set('prg', trim(prg))
        ! seed_offset=<n> moves every fixed seed of the test: a key of this front door, which no commander
        ! sees; a queue resubmission (script_exec) keeps it on the command line it writes
        if( cline%defined('seed_offset') )then
            call set_test_seed_offset(cline%get_iarg('seed_offset'))
            call fix_test_seed
        endif
        ! generate script for queue submission?
        call script_exec(cline, string(trim(prg)), string('simple_exec'))
        if( cline%defined('seed_offset') ) call cline%delete('seed_offset')
        call mem_monitor_init(cline, 'simple_exec:'//trim(prg))
        l_silent      = .false.
        l_did_execute = .false. ! will be set to true if one program was executed
        call exec_test_class_commander(    trim(prg), cline, l_silent, l_did_execute)
        call exec_test_highlevel_commander(trim(prg), cline, l_silent, l_did_execute)
        call exec_test_single_commander(   trim(prg), cline, l_silent, l_did_execute)
        call exec_test_stream_commander(   trim(prg), cline, l_silent, l_did_execute)
        if( .not. l_did_execute )then
            THROW_HARD('Program test "'//trim(prg)//'" not recognized. Use test=list to see available programs.')
        endif
    end subroutine run_test
#endif

end program simple_exec
