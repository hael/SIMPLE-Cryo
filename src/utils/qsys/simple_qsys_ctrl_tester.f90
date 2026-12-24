!@descr: unit tests for the job controller of the queue systems (simple_qsys_ctrl) on the local backend
! The unit tests build the controller over the local backend and read its state and the scripts it writes
! (partition scripts carrying fromp/top/part/nparts, single-job scripts from a chash or a cmdline, a multi-job
! script), the job-status round trip, the computing-unit bookkeeping and the streaming stack (size, particle range,
! done/fail stacks), and the batch parts that failed (any exit status without the finished sentinel, a lost one, or
! a refused submission). The platform suite also submits real local jobs.
! The script regressions pin the part scripts of the local queue and of the persistent workers' dispatch
! byte for byte, and run real local parts through a stand-in executable: ranges, records, statuses,
! sentinels and computing units, and a part that fails before its sentinel. A server and a real worker process
! run and refuse jobs in a directory with a space in its name. A resident lane's command equals
! the part script's, its thread count applied only when the lane's team differs from the described one.
! Scripts are written in the suite's directory and deleted.
submodule (simple_qsys_ctrl) simple_qsys_ctrl_tester
use simple_qsys_job_record, only: cancel_unfinished_jobs, job_left_unfinished, fresh_job_dir, query_job, JOB_ALIVE,&
    &JOB_GONE, JOB_UNKNOWN
use simple_syslib,          only: self_exe_path
use simple_test_utils
implicit none

integer,        parameter :: NPARTS       = 4           ! partitions
integer,        parameter :: NPTCLS       = 100         ! particles, split evenly: 1-25, 26-50, 51-75, 76-100
integer,        parameter :: NCUNITS      = 2           ! computing units (< NPARTS)
integer(c_int), parameter :: PART_POLL_US = 20000_c_int ! the stand-in parts' scheduler and checks pause 20 ms

contains

    module subroutine run_all_qsys_ctrl_tests()
        write(*,'(A)') '**** running all qsys control tests ****'
        call test_constructor_and_kill()
        call test_jobs_status_round_trip()
        call test_computing_units()
        call test_prep_part_jobs()
        call test_single_job_scripts()
        call test_multi_job_script()
        call test_streaming_stack()
        call test_async_job_record_and_fresh_dir()
        call test_cancel_unfinished_jobs()
        call test_job_liveness()
        call test_failed_parts()
        call test_worker_tasks()
        call test_worker_refused_parts()
        call test_part_script_bytes()
        call test_assignment_line_threads()
        call test_dealt_lane()
        call test_local_parts_run()
        call test_local_part_fails_before_sentinel()
        call test_local_job_cancel_in_allocation()
    end subroutine run_all_qsys_ctrl_tests

    ! the dealing rule: the jobs go to the lanes in turn, a job has the same lane whenever it is dealt, and with
    ! more jobs than lanes a lane takes every nlanes-th job
    subroutine test_dealt_lane()
        integer :: ijob
        write(*,'(A)') 'test_dealt_lane'
        call assert_true(all([(dealt_lane(ijob, 3), ijob=1,7)] == [1, 2, 3, 1, 2, 3, 1]), 'three lanes take the jobs in turn')
        call assert_true(all([(dealt_lane(ijob, 2), ijob=1,3)] == [1, 2, 1]), 'two lanes: lane 1 takes jobs 1 and 3')
        call assert_true(all([(dealt_lane(ijob, 1), ijob=1,4)] == 1), 'one lane takes them all')
        call assert_int(1, dealt_lane(2, 0), 'no lane count: the first lane')
    end subroutine test_dealt_lane

    ! the second part's script of the local queue and of the persistent workers' dispatch, line for line;
    ! only the local one is made executable (a worker runs its script through bash)
    ! a lane of the described team runs the description's command byte for byte; another team is applied
    subroutine test_assignment_line_threads()
        integer,          allocatable, target :: parts(:,:)
        type(qsys_local), target              :: local_obj
        type(qsys_ctrl) :: ctrl
        type(chash)     :: job_descr
        type(string)    :: described, same, other
        write(*,'(A)') 'test_assignment_line_threads'
        parts = split_nobjs_even(NPTCLS, NPARTS)
        call job_descr%new(10)
        call job_descr%set('prg',  'refine3D')
        call job_descr%set('nthr', '4.0000000000000000')
        call local_obj%new()
        call ctrl%new(string('/opt/simple/bin/simple_exec'), local_obj, parts, [1, NPARTS], NCUNITS, .false.)
        described = ctrl%assignment_line(job_descr, 2, 0, string('algndoc_'))
        same      = ctrl%assignment_line(job_descr, 2, 4, string('algndoc_'))
        other     = ctrl%assignment_line(job_descr, 2, 6, string('algndoc_'))
        call assert_true(described%has_substr(string('nthr=4.0000000000000000')), 'the described team as written')
        call assert_true(described%has_substr(string('fromp=26')) .and. described%has_substr(string('part=2')),&
            &'the part''s range and number')
        call assert_true(same == described, 'a lane of the described team: the same bytes')
        call assert_true(other%has_substr(string('nthr=6')), 'a lane of another team: its thread count')
        call assert_false(other%has_substr(string('nthr=4')), 'and not the described one')
        call assert_false(described%has_substr(string('mlx=')), 'the route is the description''s alone')
        call ctrl%kill
        call local_obj%kill
        call job_descr%kill
    end subroutine test_assignment_line_threads

    subroutine test_part_script_bytes()
        character(len=*), parameter           :: EXEC = '/opt/simple/bin/simple_exec'
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: cwd_glob_saved
        character(len=64) :: seed_line
        type(string),                 allocatable :: expected(:)
        type(qsys_local),             target      :: local_obj
        type(qsys_persistent_worker), target      :: worker_obj
        type(qsys_ctrl) :: ctrl
        type(chash)     :: job_descr, q_descr
        type(string)    :: cwd_saved, root
        integer         :: nfail0, exitstat, ip
        write(*,'(A)') 'test_part_script_bytes'
        nfail0 = tests_failed
        call enter_fixture('qsys_part_script_bytes', cwd_saved, root)
        call move_alloc(CWD_GLOB, cwd_glob_saved)
        CWD_GLOB = root%to_char()
        seed_line = ''
        if( has_global_seed() ) write(seed_line,'(a,i0)') 'export SIMPLE_SEED=', rnd_run_seed()
        parts = split_nobjs_even(NPTCLS, NPARTS)
        call job_descr%new(10)
        call job_descr%set('prg',      'refine3D')
        call job_descr%set('projfile', 'p.simple')
        call job_descr%set('nthr',     '1')
        call q_descr%new(10)
        ! the local queue
        call local_obj%new()
        call ctrl%new(string(EXEC), local_obj, parts, [1, NPARTS], NCUNITS, .false.)
        call q_descr%set('qsys_name', 'local')
        call ctrl%prep_part_jobs(job_descr, string(METADATA_EXT), q_descr, outfile_body=string('algndoc_'))
        expected = part_script_lines('', trim(seed_line), .true.)
        call assert_true(file_lines_equal('distr_simple_script_2', expected), 'the local part script, line for line')
        call exec_cmdline('test -x distr_simple_script_2', exitstat=exitstat, suppress_errors=.true.)
        call assert_int(0, exitstat, 'the local part script is executable')
        call ctrl%kill
        call local_obj%kill
        ! the persistent workers' dispatch, on fresh files (a rewritten file keeps its mode)
        do ip = 1, NPARTS
            call del_file('distr_simple_script_'//int2str(ip))
        end do
        call worker_obj%new()
        call ctrl%new(string(EXEC), worker_obj, parts, [1, NPARTS], NCUNITS, .false.)
        call q_descr%set('qsys_name', 'slurm_worker')
        call ctrl%prep_part_jobs(job_descr, string(METADATA_EXT), q_descr, outfile_body=string('algndoc_'))
        expected = part_script_lines('#WRITTEN FOR EXECUTION BY SIMPLE_WORKER', trim(seed_line), .false.)
        call assert_true(file_lines_equal('distr_simple_script_2', expected), 'the worker part script, line for line')
        call exec_cmdline('test -x distr_simple_script_2', exitstat=exitstat, suppress_errors=.true.)
        call assert_true(exitstat /= 0, 'the worker part script is not made executable')
        call ctrl%kill
        call worker_obj%kill
        call move_alloc(cwd_glob_saved, CWD_GLOB)
        call job_descr%kill
        call q_descr%kill
        call leave_fixture(cwd_saved, root, nfail0)

    contains

        ! the expected lines of part 2 of four (particles 26-50) after the optional dispatch header; a part of the
        ! local backend records its own process group, a dispatched one the scheduler it runs under
        function part_script_lines( header, seed, l_local ) result( lines )
            character(len=*), intent(in) :: header, seed
            logical,          intent(in) :: l_local
            type(string),     allocatable :: lines(:)
            character(len=*), parameter   :: REC = 'EXIT_CODE_JOB_2.job'
            integer :: n
            allocate(lines(11))
            n = 1
            lines(n) = '#!/bin/bash'
            if( len(header) > 0 )then
                n = n + 1
                lines(n) = header
            endif
            if( len(seed) > 0 )then
                n = n + 1
                lines(n) = seed
            endif
            lines(n+1) = 'cd '''//trim(CWD_GLOB)//''''
            lines(n+2) = ''
            if( l_local )then
                lines(n+3) = '{ echo $$; hostname; echo "local $(ps -o pgid= -p $$ | tr -d '' '')"; } > '//REC//&
                    &'.tmp && mv '//REC//'.tmp '//REC
            else
                lines(n+3) = '{ echo $$; hostname; if [ -n "${SLURM_JOB_ID:-}" ]; then echo "slurm ${SLURM_JOB_ID}";'//&
                    &' elif [ -n "${LSB_JOBID:-}" ]; then echo "lsf ${LSB_JOBID}"; elif [ -n "${PBS_JOBID:-}" ];'//&
                    &' then echo "pbs ${PBS_JOBID}"; else echo "none 0"; fi; } > '//REC//'.tmp && mv '//REC//'.tmp '//REC
            endif
            lines(n+4) = ''
            lines(n+5) = "'"//EXEC//"' prg=refine3D_part projfile=p.simple nthr=1 fromp=26 top=50 part=2 nparts=4"//&
                &' outfile=algndoc_2'//METADATA_EXT//' >> SIMPLE_SUBPROC_OUTPUT 2>&1'
            lines(n+6) = 'echo $? > EXIT_CODE_JOB_2'
            lines(n+7) = ''
            lines(n+8) = 'exit'
            lines = lines(1:n+8)
        end function part_script_lines

    end subroutine test_part_script_bytes

    ! four local parts on two computing units through a stand-in executable that records its command and
    ! times and declares its part finished: every part runs once with its range, records itself, exits 0 and
    ! leaves its sentinel, at most two run at once, and no persistent worker server is started
    subroutine test_local_parts_run()
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: cwd_glob_saved, txt
        logical,          allocatable         :: done(:), submitted(:)
        integer,          allocatable         :: failed(:)
        type(qsys_local), target              :: qsys_obj
        type(qsys_ctrl) :: ctrl
        type(string)    :: cwd_saved, root
        integer         :: nfail0, ip, code, it
        integer(c_int)  :: rc
        logical         :: err, l_ranges, l_records
        write(*,'(A)') 'test_local_parts_run'
        nfail0 = tests_failed
        call enter_fixture('qsys_local_parts_run', cwd_saved, root)
        call move_alloc(CWD_GLOB, cwd_glob_saved)
        CWD_GLOB = root%to_char()
        call run_stand_in_parts(qsys_obj, parts, ctrl, root, done, submitted, failed)
        call assert_true(all(done), 'every part is seen finished before the deadline')
        call assert_int(0, size(failed), 'no part failed')
        ! a script writes its exit status after the program that left the sentinel has ended
        do it = 1, 250 ! five seconds
            if( all([(file_exists('EXIT_CODE_JOB_'//int2str(ip)), ip = 1, NPARTS)]) ) exit
            rc = c_usleep(PART_POLL_US)
        end do
        l_ranges  = .true.
        l_records = .true.
        do ip = 1, NPARTS
            txt = file_text('args_part'//int2str(ip)//'.txt')
            l_ranges = l_ranges .and. index(txt, 'prg=refine3D') > 0 .and. index(txt, ' fromp='//int2str(parts(ip,1))) > 0
            l_ranges = l_ranges .and. index(txt, ' top='//int2str(parts(ip,2))) > 0 .and. index(txt, ' part='//int2str(ip)) > 0
            l_ranges = l_ranges .and. index(txt, ' nparts='//int2str(NPARTS)) > 0
            call read_exit_code(string('EXIT_CODE_JOB_'//int2str(ip)), code, err)
            l_records = l_records .and. (.not. err) .and. code == 0
            l_records = l_records .and. file_exists('EXIT_CODE_JOB_'//int2str(ip)//JOB_INFO_EXT)
            l_records = l_records .and. file_exists(JOB_FINISHED_FBODY//int2str(ip))
        end do
        call assert_true(l_ranges, 'each part ran the job description with its own particle range')
        call assert_true(l_records, 'each part recorded itself, wrote exit status 0 and left its sentinel')
        call assert_int(NPARTS, count_lines('part_times.txt', 'start '), 'each part started once')
        call assert_true(max_concurrency('part_times.txt') <= NCUNITS, 'no more parts ran at once than computing units')
        call assert_true(max_concurrency('part_times.txt') == NCUNITS, 'and the units were used together')
        call assert_false(associated(persistent_worker%server), 'no persistent worker server was started')
        call move_alloc(cwd_glob_saved, CWD_GLOB)
        call ctrl%kill
        call qsys_obj%kill
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_local_parts_run

    ! the third part's stand-in exits 3 before its sentinel: the master sees that part fail with its non-zero
    ! status and no sentinel, and the parts already running end normally
    subroutine test_local_part_fails_before_sentinel()
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: cwd_glob_saved
        logical,          allocatable         :: done(:), submitted(:)
        integer,          allocatable         :: failed(:)
        type(qsys_local), target              :: qsys_obj
        type(qsys_ctrl) :: ctrl
        type(string)    :: cwd_saved, root
        integer         :: nfail0, code, it
        integer(c_int)  :: rc
        logical         :: err
        write(*,'(A)') 'test_local_part_fails_before_sentinel'
        nfail0 = tests_failed
        call enter_fixture('qsys_local_part_fails', cwd_saved, root)
        call move_alloc(CWD_GLOB, cwd_glob_saved)
        CWD_GLOB = root%to_char()
        call write_lines('fail_part.txt', '3')
        call run_stand_in_parts(qsys_obj, parts, ctrl, root, done, submitted, failed)
        call assert_int(1, size(failed), 'one part has failed')
        if( size(failed) == 1 ) call assert_int(3, failed(1), 'the third')
        call read_exit_code(string('EXIT_CODE_JOB_3'), code, err)
        call assert_true((.not. err) .and. code == 3, 'its exit status is the stand-in''s')
        call assert_false(file_exists(JOB_FINISHED_FBODY//'3'), 'it left no sentinel')
        call assert_false(done(3), 'and is not done')
        ! the parts still running end before the fixture goes
        do it = 1, 500 ! ten seconds
            call ctrl%get_jobs_status(done, submitted)
            failed = ctrl%failed_parts()
            if( count(submitted .and. .not. done) == 1 ) exit
            rc = c_usleep(PART_POLL_US)
        end do
        call assert_int(1, count(submitted .and. .not. done), 'every other submitted part finished')
        call move_alloc(cwd_glob_saved, CWD_GLOB)
        call ctrl%kill
        call qsys_obj%kill
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_local_part_fails_before_sentinel

    ! NPARTS local parts of a refine3D job description run by a stand-in executable written in root, through
    ! the blocking scheduler's steps (queue update, failure check, submission, pause) until every part is
    ! done, one has failed, or 30 s have passed; a part named in fail_part.txt exits 3 before its sentinel
    subroutine run_stand_in_parts( qsys_obj, parts, ctrl, root, done, submitted, failed )
        type(qsys_local),     intent(out), target :: qsys_obj
        integer, allocatable, intent(out), target :: parts(:,:)
        type(qsys_ctrl),      intent(out)         :: ctrl
        type(string),         intent(in)          :: root
        logical, allocatable, intent(inout)       :: done(:), submitted(:)
        integer, allocatable, intent(inout)       :: failed(:)
        integer, parameter :: DEADLINE_POLLS = 1500 ! thirty seconds
        type(chash)    :: job_descr, q_descr
        type(string)   :: stand_in
        integer        :: funit, it, ios
        integer(c_int) :: rc
        stand_in = root//"/stand in's part.sh"
        open(newunit=funit, file=stand_in%to_char(), status='replace', action='write', iostat=ios)
        write(funit,'(a)') '#!/bin/bash'
        write(funit,'(a)') 'part=""; for a in "$@"; do case "$a" in part=*) part="${a#part=}";; esac; done'
        write(funit,'(a)') 'echo "start $part $(date +%s.%N)" >> part_times.txt'
        write(funit,'(a)') 'echo "$*" > "args_part$part.txt"'
        write(funit,'(a)') 'sleep 0.1'
        write(funit,'(a)') 'if [ -f fail_part.txt ] && [ "$(cat fail_part.txt)" = "$part" ]; then '//&
            &'echo "end $part $(date +%s.%N)" >> part_times.txt; exit 3; fi'
        write(funit,'(a)') 'touch "'//JOB_FINISHED_FBODY//'$part"'
        write(funit,'(a)') 'echo "end $part $(date +%s.%N)" >> part_times.txt'
        close(funit)
        ios = simple_chmod(stand_in, '+x')
        call qsys_obj%new()
        parts = split_nobjs_even(NPTCLS, NPARTS)
        call ctrl%new(stand_in, qsys_obj, parts, [1, NPARTS], NCUNITS, .false.)
        call job_descr%new(10)
        call job_descr%set('prg',  'refine3D')
        call job_descr%set('nthr', '1')
        call q_descr%new(10)
        call q_descr%set('qsys_name', 'local')
        call ctrl%prep_part_jobs(job_descr, string(METADATA_EXT), q_descr)
        allocate(failed(0))
        do it = 1, DEADLINE_POLLS
            failed = ctrl%failed_parts()
            call ctrl%get_jobs_status(done, submitted)
            if( all(done) .or. size(failed) > 0 ) exit
            call ctrl%submit_scripts
            rc = c_usleep(PART_POLL_US)
        end do
        call job_descr%kill
        call q_descr%kill
    end subroutine run_stand_in_parts

    ! the largest number of parts running at one start, from the start and end lines of fname
    integer function max_concurrency( fname ) result( nmax )
        character(len=*), intent(in) :: fname
        real(dp)         :: tstart(NPARTS), tend(NPARTS), t
        integer          :: funit, ios, ip, iq, n
        character(len=8) :: what
        tstart = huge(1._dp)
        tend   = huge(1._dp)
        nmax   = 0
        open(newunit=funit, file=fname, status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        do
            read(funit, *, iostat=ios) what, ip, t
            if( ios /= 0 ) exit
            if( ip < 1 .or. ip > NPARTS ) cycle
            if( what == 'start' ) tstart(ip) = t
            if( what == 'end'   ) tend(ip)   = t
        end do
        close(funit)
        do ip = 1, NPARTS
            if( tstart(ip) == huge(1._dp) ) cycle
            n = 0
            do iq = 1, NPARTS
                if( tstart(iq) <= tstart(ip) .and. tend(iq) > tstart(ip) ) n = n + 1
            end do
            nmax = max(nmax, n)
        end do
    end function max_concurrency

    ! the lines of fname that begin with prefix
    integer function count_lines( fname, prefix ) result( n )
        character(len=*), intent(in) :: fname, prefix
        character(len=512) :: line
        integer            :: funit, ios
        n = 0
        open(newunit=funit, file=fname, status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        do
            read(funit, '(a)', iostat=ios) line
            if( ios /= 0 ) exit
            if( index(line, prefix) == 1 ) n = n + 1
        end do
        close(funit)
    end function count_lines

    ! whether the file holds exactly the expected lines; the first difference is printed
    logical function file_lines_equal( fname, expected ) result( same )
        character(len=*), intent(in) :: fname
        type(string),     intent(in) :: expected(:)
        character(len=4096) :: line
        integer             :: funit, ios, i
        same = .false.
        open(newunit=funit, file=fname, status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        do i = 1, size(expected)
            read(funit, '(a)', iostat=ios) line
            if( ios /= 0 )then
                write(*,'(a,i0)') 'the script ends before line ', i
                close(funit)
                return
            endif
            if( trim(line) /= expected(i)%to_char() )then
                write(*,'(a,i0,a)') 'line ', i, ' differs:'
                write(*,'(a)') '  found    '//trim(line)
                write(*,'(a)') '  expected '//expected(i)%to_char()
                close(funit)
                return
            endif
        end do
        read(funit, '(a)', iostat=ios) line
        close(funit)
        same = ios /= 0
        if( .not. same ) write(*,'(a)') 'the script has more lines than expected'
    end function file_lines_equal

    ! a partition script records itself and writes its exit status; a part is done if and only if it left its
    ! finished sentinel: one without it fails on any status, zero included, and none fails while it wrote none
    subroutine test_failed_parts()
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: txt
        logical,          allocatable         :: done(:), submitted(:)
        integer,          allocatable         :: failed(:)
        type(qsys_local) :: qsys_obj
        type(qsys_ctrl)  :: ctrl
        type(chash)      :: job_descr, q_descr
        type(string)     :: cwd_saved, root
        integer          :: nfail0
        write(*,'(A)') 'test_failed_parts'
        nfail0 = tests_failed
        call enter_fixture('qsys_failed_parts', cwd_saved, root)
        call make_ctrl(qsys_obj, parts, ctrl)
        call job_descr%new(10)
        call job_descr%set('prg',  'refine2D')
        call job_descr%set('nthr', '1')
        call q_descr%new(10)
        call q_descr%set('qsys_name', 'local')
        call ctrl%prep_part_jobs(job_descr, string('.mrc'), q_descr)
        txt = file_text('distr_simple_script_2')
        call assert_true(index(txt, 'EXIT_CODE_JOB_2'//JOB_INFO_EXT) > 0, 'a partition script records itself')
        call assert_true(index(txt, 'echo $? > EXIT_CODE_JOB_2') > 0, 'and writes its exit status')
        call ctrl%get_jobs_status(done, submitted)
        done      = .false.
        submitted = .true.
        call ctrl%set_jobs_status(done, submitted)
        failed = ctrl%failed_parts()
        call assert_int(0, size(failed), 'no part has failed while none wrote a status')
        call write_lines('EXIT_CODE_JOB_1', '0')
        call write_lines('EXIT_CODE_JOB_2', '1')
        call write_lines('EXIT_CODE_JOB_3', int2str(JOB_LOST_EXIT_CODE))
        call write_lines(JOB_FINISHED_FBODY//'4', 'done')
        call write_lines('EXIT_CODE_JOB_4', '0')
        failed = ctrl%failed_parts()
        call assert_int(3, size(failed), 'three parts have failed')
        if( size(failed) == 3 ) call assert_true(all(failed == [1,2,3]),&
            &'the zero status without the sentinel, the non-zero and the lost one')
        call ctrl%get_jobs_status(done, submitted)
        call assert_true(done(4) .and. .not. any(done(1:3)), 'only the part that left its sentinel is done')
        call job_descr%kill
        call q_descr%kill
        call ctrl%kill
        call qsys_obj%kill
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_failed_parts

    ! a server and a real worker process, in a directory with a space in its name: a job runs in that directory
    ! and writes its status, one whose script is gone when the worker gets it is reported refused by the worker,
    ! and one that never had a script is refused before it is queued
    subroutine test_worker_tasks()
        character(len=*),             parameter           :: STAND_IN = 'stand_in.sh', RAN = 'ran.txt'
        integer,                      parameter           :: NPOLLS = 750 ! fifteen seconds
        integer,                      allocatable, target :: parts(:,:)
        type(qsys_persistent_worker), target              :: worker_obj
        character(len=:),             allocatable         :: cwd_glob_saved
        type(qsys_ctrl) :: ctrl
        type(chash)     :: job_descr, q_descr
        type(string)    :: cwd_saved, root, exe, worker
        integer, allocatable :: claims(:)
        integer        :: nfail0, funit, ios, it, code, nclaims
        integer(c_int) :: rc
        logical        :: err
        write(*,'(A)') 'test_worker_tasks'
        nfail0 = tests_failed
        ! Preserve the allocation state as well as the path.
        call move_alloc(CWD_GLOB, cwd_glob_saved)
        call assert_false(associated(persistent_worker%server), 'no persistent worker server runs before the test')
        exe    = self_exe_path()
        worker = get_fpath(exe)//'simple_exec'
        call enter_fixture('qsys worker tasks', cwd_saved, root)
        CWD_GLOB = root%to_char()
        open(newunit=funit, file=STAND_IN, status='new', action='write')
        write(funit,'(a)') '#!/bin/bash'
        write(funit,'(a)') 'pwd > '//RAN
        close(funit)
        ios = simple_chmod(STAND_IN, '+x')
        allocate(persistent_worker%server)
        call persistent_worker%server%new(1, 1)
        call assert_true(persistent_worker%server%is_running(), 'the server runs')
        allocate(persistent_worker%server%startup_status(1))
        persistent_worker%server%startup_status(1) = root//'/worker.exit'
        call persistent_worker%server%claim_warmup_worker_ids(claims, nclaims)
        call assert_true(allocated(persistent_worker%server%startup_status), 'a queued worker can still register')
        parts = split_nobjs_even(NPTCLS, NPARTS)
        call worker_obj%new()
        call ctrl%new(string('./'//STAND_IN), worker_obj, parts, [1, NPARTS], NCUNITS, .false.)
        call job_descr%new(10)
        call job_descr%set('prg', 'refine3D')
        call q_descr%new(10)
        call q_descr%set('qsys_name', 'slurm_worker')
        call ctrl%generate_script(job_descr, q_descr, string('./'//STAND_IN), string('good.sh'), exit_code_fname=string('EXIT_GOOD'))
        call ctrl%generate_script(job_descr, q_descr, string('./'//STAND_IN), string('gone.sh'), exit_code_fname=string('EXIT_GONE'))
        call ctrl%submit_script(string('never.sh'), exit_code_fname=string('EXIT_NEVER'))
        call read_exit_code(string('EXIT_NEVER'), code, err)
        call assert_true((.not. err) .and. code == JOB_REFUSED_EXIT_CODE, 'a job without a script is refused at once')
        call ctrl%submit_script(string('gone.sh'), exit_code_fname=string('EXIT_GONE'))
        call ctrl%submit_script(string('good.sh'), exit_code_fname=string('EXIT_GOOD'))
        call assert_false(file_exists('EXIT_GONE'), 'a queued job has no status yet')
        call del_file('gone.sh')
        call exec_cmdline('cd / && '//posix_quote(worker%to_char())//' prg=persistent_worker server=127.0.0.1 port='//&
            &int2str(persistent_worker%server%get_port())//' worker_id=1 nthr=1 > '//posix_quote(root%to_char()//'/worker.log')//' 2>&1 &')
        do it = 1, NPOLLS
            if( file_exists('EXIT_GONE') .and. file_exists('EXIT_GOOD') ) exit
            rc = c_usleep(PART_POLL_US)
        end do
        rc = c_usleep(PART_POLL_US) ! the shell makes the status file before it writes it
        call read_exit_code(string('EXIT_GONE'), code, err)
        call assert_true((.not. err) .and. code == JOB_REFUSED_EXIT_CODE, 'the worker reports a job it cannot start as refused')
        call read_exit_code(string('EXIT_GOOD'), code, err)
        call assert_true((.not. err) .and. code == 0, 'a job in a directory with a space in its name succeeds')
        call assert_true(file_exists(RAN), 'and runs in that directory')
        call persistent_worker%server%claim_warmup_worker_ids(claims, nclaims)
        call assert_false(allocated(persistent_worker%server%startup_status), 'registration ends the wait for the pool')
        call persistent_worker%server%kill()
        deallocate(persistent_worker%server)
        nullify(persistent_worker%server)
        call job_descr%kill
        call q_descr%kill
        call ctrl%kill
        call worker_obj%kill
        call move_alloc(cwd_glob_saved, CWD_GLOB)
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_worker_tasks

    ! parts the persistent workers' queue refuses (here no server runs) fail at once with the refused status
    subroutine test_worker_refused_parts()
        integer,                      allocatable, target :: parts(:,:)
        integer,                      allocatable         :: failed(:)
        type(qsys_persistent_worker), target              :: worker_obj
        type(qsys_ctrl) :: ctrl
        type(chash)     :: job_descr, q_descr
        type(string)    :: cwd_saved, root
        integer         :: nfail0, code
        logical         :: err
        write(*,'(A)') 'test_worker_refused_parts'
        nfail0 = tests_failed
        call enter_fixture('qsys_worker_refused', cwd_saved, root)
        call assert_false(associated(persistent_worker%server), 'no persistent worker server runs')
        parts = split_nobjs_even(NPTCLS, NPARTS)
        call worker_obj%new()
        call ctrl%new(string('simple_exec'), worker_obj, parts, [1, NPARTS], NCUNITS, .false.)
        call job_descr%new(10)
        call job_descr%set('prg',  'refine3D')
        call job_descr%set('nthr', '1')
        call q_descr%new(10)
        call q_descr%set('qsys_name', 'slurm_worker')
        call ctrl%prep_part_jobs(job_descr, string(METADATA_EXT), q_descr)
        call ctrl%submit_scripts
        failed = ctrl%failed_parts()
        call assert_int(NCUNITS, size(failed), 'every part submitted to a refusing queue has failed')
        if( size(failed) == NCUNITS ) call assert_true(all(failed == [1,2]), 'the first two, one per computing unit')
        call read_exit_code(string('EXIT_CODE_JOB_1'), code, err)
        call assert_true((.not. err) .and. code == JOB_REFUSED_EXIT_CODE, 'with the refused status')
        call job_descr%kill
        call q_descr%kill
        call ctrl%kill
        call worker_obj%kill
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_worker_refused_parts

    ! Local part scripts whose executable fails, submitted for real on two computing units: the master sees both
    ! failures, each part registered itself and published the worker's own status, and the third part waits.
    module subroutine run_local_submission_tests()
        integer,          parameter           :: WAIT_S = 30
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: cwd_glob_saved
        integer,          allocatable         :: failed(:)
        type(qsys_local), target              :: qsys_obj
        type(qsys_ctrl) :: ctrl
        type(chash)     :: job_descr, q_descr
        type(string)    :: cwd_saved, root, exit_file
        integer         :: nfail0, it, ipart, code, ios
        logical         :: err
        write(*,'(A)') '**** running local submission tests ****'
        nfail0 = tests_failed
        call enter_fixture('qsys_failed_local_parts', cwd_saved, root)
        ! the scripts change to CWD_GLOB before they run
        call move_alloc(CWD_GLOB, cwd_glob_saved)
        CWD_GLOB = root%to_char()
        call qsys_obj%new()
        parts = split_nobjs_even(NPTCLS, NPARTS)
        call write_lines('failing worker', '#!/bin/sh', 'exit 23')
        ios = simple_chmod('failing worker', '+x')
        call ctrl%new(string('./failing worker'), qsys_obj, parts, [1, NPARTS], NCUNITS, .false.)
        call job_descr%new(10)
        call job_descr%set('prg', 'none')
        call q_descr%new(10)
        call q_descr%set('qsys_name', 'local')
        call ctrl%prep_part_jobs(job_descr, string('.mrc'), q_descr)
        call ctrl%submit_scripts
        allocate(failed(0))
        do it = 1, WAIT_S
            failed = ctrl%failed_parts()
            if( size(failed) == NCUNITS ) exit
            call sleep(1)
        end do
        call assert_int(NCUNITS, size(failed), 'the master sees both submitted failures')
        do ipart = 1, NCUNITS
            exit_file = 'EXIT_CODE_JOB_'//int2str(ipart)
            call assert_true(file_exists(exit_file//JOB_INFO_EXT), 'the part registered itself')
            call read_exit_code(exit_file, code, err)
            call assert_false(err, 'the part published an exit status')
            call assert_int(23, code, 'the worker returned its own status')
        end do
        call assert_false(file_exists(string('EXIT_CODE_JOB_'//int2str(NCUNITS + 1)//JOB_INFO_EXT)), &
            &'the next part waits for a computing unit')
        call move_alloc(cwd_glob_saved, CWD_GLOB)
        call job_descr%kill
        call q_descr%kill
        call ctrl%kill
        call qsys_obj%kill
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine run_local_submission_tests

    ! a local job of this host is alive while its process is, gone once it is not; one of another
    ! host cannot be told; a job gone at two checks in a row gets the lost status written
    subroutine test_job_liveness()
        character(len=*), parameter :: EXIT_CODE = 'EXIT_CODE_live'
        type(string)            :: cwd_saved, root, host
        integer                 :: nfail0, nmisses, code
        integer(timer_int_kind) :: last_check
        logical                 :: l_lost, err
        write(*,'(A)') 'test_job_liveness'
        nfail0 = tests_failed
        call enter_fixture('qsys_job_liveness', cwd_saved, root)
        call exec_cmdline('hostname > host.txt', suppress_errors=.true.)
        host = file_text('host.txt')
        host = trim(adjustl(host%to_char()))
        ! this process: alive
        call write_lines(EXIT_CODE//JOB_INFO_EXT, int2str(get_process_id()), host%to_char(), 'none 0')
        call assert_int(JOB_ALIVE, query_job(string(EXIT_CODE)), 'a local job whose process runs is alive')
        ! a process that does not exist: gone
        call write_lines(EXIT_CODE//JOB_INFO_EXT, '4194303', host%to_char(), 'none 0')
        call assert_int(JOB_GONE, query_job(string(EXIT_CODE)), 'one whose process is gone is gone')
        ! another host: cannot be told
        call write_lines(EXIT_CODE//JOB_INFO_EXT, '12345', 'no-such-host.invalid', 'none 0')
        call assert_int(JOB_UNKNOWN, query_job(string(EXIT_CODE)), 'a local job of another host cannot be told')
        ! gone at two checks in a row: lost
        call write_lines(EXIT_CODE//JOB_INFO_EXT, '4194303', host%to_char(), 'none 0')
        last_check = 0
        nmisses    = 0
        l_lost = check_job_lost(string(EXIT_CODE), last_check, nmisses, interval_s=0)
        call assert_false(l_lost, 'one miss is not enough')
        call assert_int(1, nmisses, 'it is counted')
        l_lost = check_job_lost(string(EXIT_CODE), last_check, nmisses, interval_s=0)
        call assert_true(l_lost, 'two in a row: lost')
        call assert_true(file_exists(string(EXIT_CODE)), 'its exit status is written')
        call read_exit_code(string(EXIT_CODE), code, err)
        call assert_int(JOB_LOST_EXIT_CODE, code, 'as the lost status')
        call assert_int(JOB_UNKNOWN, query_job(string(EXIT_CODE)), 'a job with a status is not queried')
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_job_liveness

    ! the jobs recorded at any depth under a folder that wrote no exit status are sent a cancel
    ! (a stage the master had to kill); finished ones are left alone
    subroutine test_cancel_unfinished_jobs()
        type(string) :: cwd_saved, root
        integer      :: nfail0, ncancelled
        write(*,'(A)') 'test_cancel_unfinished_jobs'
        nfail0 = tests_failed
        call enter_fixture('qsys_cancel_unfinished', cwd_saved, root)
        call simple_mkdir(string('stage'))
        call simple_mkdir(string('stage/a'))
        call simple_mkdir(string('stage/a/b'))
        call simple_mkdir(string('stage/c'))
        ! records of another host without a scheduler id: the cancel acts there only
        call write_lines('stage/EXIT_CODE_top'//JOB_INFO_EXT,     '12345', 'no-such-host.invalid', 'none 0')
        call write_lines('stage/a/b/EXIT_CODE_deep'//JOB_INFO_EXT, '12346', 'no-such-host.invalid', 'none 0')
        call write_lines('stage/c/EXIT_CODE_done'//JOB_INFO_EXT,  '12347', 'no-such-host.invalid', 'none 0')
        call write_lines('stage/c/EXIT_CODE_done', '0')
        call cancel_unfinished_jobs(string('stage'), ncancelled)
        call assert_int(2, ncancelled, 'the two unfinished jobs, at any depth, are sent a cancel')
        call cancel_unfinished_jobs(string('no_such_stage'), ncancelled)
        call assert_int(0, ncancelled, 'a folder that does not exist has none')
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_cancel_unfinished_jobs

    ! a directory whose job recorded itself and wrote no exit status is moved aside before a new
    ! job starts there; a finished job is never cancelled and its directory is kept
    subroutine test_async_job_record_and_fresh_dir()
        character(len=*), parameter :: EXIT_CODE = 'job/EXIT_CODE_test'
        type(string) :: cwd_saved, root
        integer      :: nfail0
        write(*,'(A)') 'test_async_job_record_and_fresh_dir'
        nfail0 = tests_failed
        call enter_fixture('qsys_async_fresh_dir', cwd_saved, root)
        call simple_mkdir(string('job'))
        call assert_false(job_left_unfinished(string(EXIT_CODE)), 'a job that has not recorded itself is not unfinished')
        call write_lines(EXIT_CODE//JOB_INFO_EXT, '12345', 'no-such-host.invalid', 'none 0')
        call assert_true(job_left_unfinished(string(EXIT_CODE)), 'a recorded job without an exit status is unfinished')
        call fresh_job_dir(string('job'), 'test')
        call assert_true(dir_exists(string('job_unfinished1')), 'the directory of an unfinished job is moved aside')
        call assert_true(dir_exists(string('job')), 'and made afresh')
        call assert_false(job_left_unfinished(string(EXIT_CODE)), 'without the record')
        ! a finished job
        call write_lines(EXIT_CODE//JOB_INFO_EXT, '12345', 'no-such-host.invalid', 'none 0')
        call write_lines(EXIT_CODE, '0')
        call assert_false(job_left_unfinished(string(EXIT_CODE)), 'a recorded job with an exit status is finished')
        call assert_false(cancel_queued_job(string(EXIT_CODE)), 'and is never cancelled')
        call fresh_job_dir(string('job'), 'test')
        call assert_false(dir_exists(string('job_unfinished2')), 'its directory is kept')
        ! a running job of another host without a scheduler id: the cancel is sent, and acts there only
        call del_file(EXIT_CODE)
        call assert_true(cancel_queued_job(string(EXIT_CODE)), 'a recorded running job is sent a cancel')
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_async_job_record_and_fresh_dir

    ! a local job started inside a scheduler's allocation (SLURM_JOB_ID set) records no scheduler id; cancelling it
    ! ends the script and its child through its own process group and never calls scancel, which a stand-in first
    ! in PATH would log
    subroutine test_local_job_cancel_in_allocation()
        use, intrinsic :: iso_c_binding, only: c_char, c_null_char
        interface
            function c_setenv( name, value, overwrite ) bind(C, name='setenv') result( ierr )
                import :: c_char, c_int
                character(kind=c_char), intent(in) :: name(*), value(*)
                integer(c_int), value :: overwrite
                integer(c_int) :: ierr
            end function c_setenv
            function c_unsetenv( name ) bind(C, name='unsetenv') result( ierr )
                import :: c_char, c_int
                character(kind=c_char), intent(in) :: name(*)
                integer(c_int) :: ierr
            end function c_unsetenv
        end interface
        character(len=*), parameter           :: EXIT_CODE = 'EXIT_CODE_alloc'
        character(len=*), parameter           :: JOB_PATH  = './standin/sleeper'
        integer,          parameter           :: NPOLLS    = 500 ! ten seconds at PART_POLL_US
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: cwd_glob_saved, path_saved, jobid_saved, line
        character(len=256) :: kind_rec
        type(qsys_local), target :: qsys_obj
        type(qsys_ctrl) :: ctrl
        type(chash)     :: job_descr, q_descr
        type(string)    :: cwd_saved, root
        integer         :: nfail0, it, plen, pid, pgid, child, ios, istat, has_setsid, funit
        integer(c_int)  :: rc
        logical         :: l_sent, l_gone, l_jobid_set
        write(*,'(A)') 'test_local_job_cancel_in_allocation'
        nfail0 = tests_failed
        call enter_fixture('qsys_local_job_cancel', cwd_saved, root)
        call move_alloc(CWD_GLOB, cwd_glob_saved)
        CWD_GLOB = root%to_char()
        ! a stand-in scancel that only logs its call, first in PATH; the allocation's id in the environment
        call simple_mkdir(string('standin'))
        call write_lines('standin/scancel', '#!/bin/bash', 'echo "$@" >> '''//root%to_char()//'/scancel_calls.txt''')
        call exec_cmdline('chmod +x standin/scancel', suppress_errors=.true.)
        call get_environment_variable('PATH', length=plen)
        allocate(character(len=plen) :: path_saved)
        call get_environment_variable('PATH', path_saved)
        call get_environment_variable('SLURM_JOB_ID', length=plen, status=istat)
        l_jobid_set = istat == 0
        allocate(character(len=max(plen,0)) :: jobid_saved)
        if( l_jobid_set ) call get_environment_variable('SLURM_JOB_ID', jobid_saved)
        rc = c_setenv('PATH'//c_null_char, root%to_char()//'/standin:'//path_saved//c_null_char, 1_c_int)
        rc = c_setenv('SLURM_JOB_ID'//c_null_char, '4242'//c_null_char, 1_c_int)
        ! one asynchronous job on the local backend: a script whose child sleeps
        call write_lines(JOB_PATH, '#!/bin/bash', 'echo $$ > child.pid; exec sleep 600')
        ios = simple_chmod(string(JOB_PATH), '+x')
        call qsys_obj%new()
        parts = split_nobjs_even(NPTCLS, NPARTS)
        call ctrl%new(string(JOB_PATH), qsys_obj, parts, [1, NPARTS], NCUNITS, .false.)
        call job_descr%new(4)
        call job_descr%set('prg', 'none')
        call q_descr%new(4)
        call q_descr%set('qsys_name', 'local')
        call ctrl%generate_script(job_descr, q_descr, string(JOB_PATH), string('alloc_job.sh'),&
            &outfile=string('alloc_job.log'), exit_code_fname=string(EXIT_CODE))
        call ctrl%submit_script(string('alloc_job.sh'), exit_code_fname=string(EXIT_CODE))
        do it = 1, NPOLLS
            if( file_exists(EXIT_CODE//JOB_INFO_EXT) .and. file_exists('child.pid') ) exit
            rc = c_usleep(PART_POLL_US)
        end do
        pid      = 0
        child    = 0
        pgid     = -1
        kind_rec = ''
        open(newunit=funit, file=EXIT_CODE//JOB_INFO_EXT, status='old', action='read', iostat=ios)
        if( ios == 0 )then
            read(funit,*,iostat=ios) pid
            if( ios == 0 ) read(funit,*,iostat=ios)
            if( ios == 0 ) read(funit,*,iostat=ios) kind_rec, pgid
            close(funit)
        endif
        call assert_true(ios == 0 .and. pid > 0, 'the local job recorded itself')
        call assert_string_eq('local', string(trim(kind_rec)), 'it records no scheduler id it inherits')
        call exec_cmdline('command -v setsid > /dev/null', suppress_errors=.true., exitstat=has_setsid)
        if( has_setsid == 0 ) call assert_int(pid, pgid, 'it records its own process group, which its script leads')
        if( file_exists('child.pid') )then
            line = file_text('child.pid')
            read(line,*,iostat=ios) child
        endif
        call assert_true(child > 0, 'the job started its child')
        ! the cancel
        l_sent = cancel_queued_job(string(EXIT_CODE))
        call assert_true(l_sent, 'the running local job is sent a cancel')
        l_gone = .false.
        do it = 1, NPOLLS
            call exec_cmdline('kill -0 '//int2str(pid)//' 2> /dev/null || kill -0 '//int2str(child)//' 2> /dev/null',&
                &suppress_errors=.true., exitstat=istat)
            l_gone = istat /= 0
            if( l_gone ) exit
            rc = c_usleep(PART_POLL_US)
        end do
        call exec_cmdline('kill -0 '//int2str(child)//' 2> /dev/null', suppress_errors=.true., exitstat=istat)
        l_gone = l_gone .and. istat /= 0
        call assert_true(l_gone, 'its script and its child end')
        call assert_false(file_exists('scancel_calls.txt'), 'and scancel is never called')
        ! nothing of the job is left running, whatever the checks found
        if( pid > 0 ) call exec_cmdline('kill -KILL -- -'//int2str(pid)//' '//int2str(pid)//' 2> /dev/null',&
            &suppress_errors=.true.)
        if( child > 0 ) call exec_cmdline('kill -KILL '//int2str(child)//' 2> /dev/null', suppress_errors=.true.)
        rc = c_setenv('PATH'//c_null_char, path_saved//c_null_char, 1_c_int)
        if( l_jobid_set )then
            rc = c_setenv('SLURM_JOB_ID'//c_null_char, jobid_saved//c_null_char, 1_c_int)
        else
            rc = c_unsetenv('SLURM_JOB_ID'//c_null_char)
        endif
        call move_alloc(cwd_glob_saved, CWD_GLOB)
        call ctrl%kill
        call qsys_obj%kill
        call job_descr%kill
        call q_descr%kill
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_local_job_cancel_in_allocation

    ! writes up to three lines to fname
    subroutine write_lines( fname, line1, line2, line3 )
        character(len=*),           intent(in) :: fname, line1
        character(len=*), optional, intent(in) :: line2, line3
        integer :: funit, ios
        open(newunit=funit, file=fname, status='replace', action='write', iostat=ios)
        if( ios /= 0 ) return
        write(funit,'(a)') line1
        if( present(line2) ) write(funit,'(a)') line2
        if( present(line3) ) write(funit,'(a)') line3
        close(funit)
    end subroutine write_lines

    ! a local backend, the even parts table and a controller over all partitions
    subroutine make_ctrl( qsys_obj, parts, ctrl, stream )
        type(qsys_local),     intent(out), target :: qsys_obj
        integer, allocatable, intent(out), target :: parts(:,:)
        type(qsys_ctrl),      intent(out)         :: ctrl
        logical, optional,    intent(in)          :: stream
        logical :: sstream
        sstream = .false.
        if( present(stream) ) sstream = stream
        call qsys_obj%new()
        parts = split_nobjs_even(NPTCLS, NPARTS)
        call ctrl%new(string('simple_exec'), qsys_obj, parts, [1, NPARTS], NCUNITS, sstream)
    end subroutine make_ctrl

    ! the whole text of a small file, lines joined by blanks ('' when it cannot be read)
    function file_text( fname ) result( txt )
        character(len=*), intent(in) :: fname
        character(len=:), allocatable :: txt
        character(len=4096) :: line
        integer             :: funit, ios
        txt = ''
        open(newunit=funit, file=fname, status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        do
            read(funit, '(a)', iostat=ios) line
            if( ios /= 0 ) exit
            txt = txt//' '//trim(line)
        end do
        close(funit)
    end function file_text

    subroutine test_constructor_and_kill()
        integer, allocatable, target :: parts(:,:)
        type(qsys_local) :: qsys_obj
        type(qsys_ctrl)  :: ctrl
        write(*,'(A)') 'test_constructor_and_kill'
        call make_ctrl(qsys_obj, parts, ctrl)
        call assert_true(ctrl%exists(), 'the controller exists after new')
        call ctrl%kill
        call assert_false(ctrl%exists(), 'the controller does not exist after kill')
        call ctrl%kill ! a second kill is a no-op
        call assert_false(ctrl%exists(), 'a second kill is harmless')
        call qsys_obj%kill
    end subroutine test_constructor_and_kill

    ! a fresh controller has nothing done or submitted; set/get round-trips per partition
    subroutine test_jobs_status_round_trip()
        integer, allocatable, target :: parts(:,:)
        logical, allocatable         :: done(:), submitted(:)
        type(qsys_local) :: qsys_obj
        type(qsys_ctrl)  :: ctrl
        write(*,'(A)') 'test_jobs_status_round_trip'
        call make_ctrl(qsys_obj, parts, ctrl)
        call ctrl%get_jobs_status(done, submitted)
        call assert_int(NPARTS, size(done), 'one job status per partition')
        call assert_true(count(done) == 0 .and. count(submitted) == 0, 'a fresh controller has nothing done or submitted')
        done(1) = .true.; submitted(1) = .true.
        done(3) = .true.; submitted(3) = .true.
        call ctrl%set_jobs_status(done, submitted)
        deallocate(done, submitted)
        call ctrl%get_jobs_status(done, submitted)
        call assert_true(all(done .eqv. [.true.,.false.,.true.,.false.]), 'done flags round-trip per partition')
        call assert_true(all(submitted .eqv. [.true.,.false.,.true.,.false.]), 'submitted flags round-trip per partition')
        call ctrl%kill
        call qsys_obj%kill
    end subroutine test_jobs_status_round_trip

    subroutine test_computing_units()
        integer, allocatable, target :: parts(:,:)
        type(qsys_local) :: qsys_obj
        type(qsys_ctrl)  :: ctrl
        write(*,'(A)') 'test_computing_units'
        call make_ctrl(qsys_obj, parts, ctrl)
        call assert_int(NCUNITS, ctrl%get_ncomputing_units_avail(), 'every computing unit is free after new')
        call ctrl%kill
        call qsys_obj%kill
    end subroutine test_computing_units

    ! one script per partition carrying its particle range; the job description is restored
    subroutine test_prep_part_jobs()
        integer,          allocatable, target :: parts(:,:)
        character(len=:), allocatable         :: txt
        type(qsys_local) :: qsys_obj
        type(qsys_ctrl)  :: ctrl
        type(chash)      :: job_descr, q_descr
        integer          :: ip, nmissing
        write(*,'(A)') 'test_prep_part_jobs'
        call make_ctrl(qsys_obj, parts, ctrl)
        call job_descr%new(20)
        call job_descr%set('prg',  'refine2D')
        call job_descr%set('nthr', '1')
        call job_descr%set('ncls', '50')
        call q_descr%new(10)
        call q_descr%set('qsys_name', 'local')
        call ctrl%prep_part_jobs(job_descr, string('.mrc'), q_descr)
        nmissing = 0
        do ip = 1, NPARTS
            if( .not. file_exists('distr_simple_script_'//int2str(ip)) ) nmissing = nmissing + 1
        end do
        call assert_int(0, nmissing, 'prep_part_jobs writes one script per partition')
        txt = file_text('distr_simple_script_2')
        call assert_true(index(txt, 'simple_exec') > 0 .and. index(txt, 'prg=refine2D') > 0, &
            &'a partition script runs the executable with the job description')
        call assert_true(index(txt, 'fromp=26') > 0 .and. index(txt, 'top=50') > 0 .and. index(txt, 'part=2') > 0 &
            &.and. index(txt, 'nparts=4') > 0, 'the second partition script carries particles 26-50 of four parts')
        call assert_false(job_descr%isthere('part'), 'the job description is restored after the partitions')
        call assert_int(NCUNITS, ctrl%get_ncomputing_units_avail(), 'preparing partition jobs frees every computing unit')
        do ip = 1, NPARTS
            call del_file('distr_simple_script_'//int2str(ip))
        end do
        call job_descr%kill
        call q_descr%kill
        call ctrl%kill
        call qsys_obj%kill
    end subroutine test_prep_part_jobs

    ! a single-job script from a chash (explicit executable) and from a cmdline
    subroutine test_single_job_scripts()
        integer,          allocatable, target :: parts(:,:)
        character(len=*), parameter           :: SNAME2 = 'test_single_script_2', SNAME3 = 'test_single_script_3'
        type(qsys_local) :: qsys_obj
        type(qsys_ctrl)  :: ctrl
        type(chash)      :: job_descr, q_descr
        type(cmdline)    :: cline
        write(*,'(A)') 'test_single_job_scripts'
        call make_ctrl(qsys_obj, parts, ctrl)
        call job_descr%new(10)
        call job_descr%set('prg',  'refine2D')
        call job_descr%set('nthr', '2')
        call q_descr%new(10)
        call q_descr%set('qsys_name', 'local')
        call ctrl%generate_script(job_descr, q_descr, string('install path/simple_exec'), string(SNAME2), &
            &outfile=string('test_single_output_2.log'), exit_code_fname=string('test_exit_code_2'))
        call assert_true(file_exists(SNAME2), 'a single-job script is written from a job description')
        call assert_true(index(file_text(SNAME2), "'install path/simple_exec' prg=refine2D") > 0, &
            &'the single-job script quotes the executable path')
        call assert_true(index(file_text(SNAME2), 'test_exit_code_2'//JOB_INFO_EXT) > 0,&
            &'an asynchronous job''s script records the job next to its exit status')
        call cline%set('prg',  'refine2D')
        call cline%set('nthr', 4.)
        call cline%set('ncls', 50.)
        call ctrl%generate_script(cline, q_descr, string(SNAME3), string('test_prg_output_3.log'))
        call assert_true(file_exists(SNAME3), 'a single-job script is written from a command line')
        call assert_true(index(file_text(SNAME3), "'simple_exec' prg=refine2D") > 0, 'the command-line script quotes the executable')
        call del_file(SNAME2)
        call del_file(SNAME3)
        call job_descr%kill
        call q_descr%kill
        call cline%kill
        call ctrl%kill
        call qsys_obj%kill
    end subroutine test_single_job_scripts

    ! three job descriptions packed into one sequential script
    subroutine test_multi_job_script()
        integer,          allocatable, target :: parts(:,:)
        type(chash),      allocatable         :: jobs(:)
        character(len=*), parameter           :: SNAME = 'test_multi_script_4'
        character(len=:), allocatable         :: txt
        type(qsys_local) :: qsys_obj
        type(qsys_ctrl)  :: ctrl
        type(chash)      :: q_descr
        integer          :: ij
        write(*,'(A)') 'test_multi_job_script'
        call make_ctrl(qsys_obj, parts, ctrl)
        allocate(jobs(3))
        do ij = 1, 3
            call jobs(ij)%new(10)
            call jobs(ij)%set('prg',  'refine2D')
            call jobs(ij)%set('ncls', int2str(ij*50))
        end do
        call q_descr%new(10)
        call q_descr%set('qsys_name', 'local')
        call ctrl%generate_script(jobs, q_descr, string('install path/simple_exec'), string(SNAME), string('test_multi_output_4.log'))
        call assert_true(file_exists(SNAME), 'a multi-job script is written')
        txt = file_text(SNAME)
        call assert_true(index(txt, "'install path/simple_exec' prg=refine2D ncls=50") > 0 .and. &
            &index(txt, "'install path/simple_exec' prg=refine2D ncls=150") > 0, 'packed jobs quote the first and last executable')
        call assert_true(index(txt, 'ncls=50') > 0 .and. index(txt, 'ncls=100') > 0 .and. index(txt, 'ncls=150') > 0, &
            &'the multi-job script runs all three jobs')
        call assert_true(index(txt, 'EXIT_CODE') == 0, 'without an exit-status file, no status is written')
        call del_file(SNAME)
        ! with an exit-status file: the job records itself, a failed job ends the script with its status
        call ctrl%generate_script(jobs, q_descr, string('simple_exec'), string(SNAME), string('test_multi_output_4.log'),&
            &exit_code_fname=string('test_multi_EXIT_CODE'))
        txt = file_text(SNAME)
        call assert_true(index(txt, 'test_multi_EXIT_CODE'//JOB_INFO_EXT) > 0, 'the multi-job script records the job')
        call assert_true(index(txt, 'rc=${PIPESTATUS[0]}; if [ $rc -ne 0 ]; then echo $rc > test_multi_EXIT_CODE; exit; fi') > 0,&
            &'a failed job ends the script with its status')
        call assert_true(index(txt, 'echo ${PIPESTATUS[0]} > test_multi_EXIT_CODE') > 0, 'the last job''s status is written')
        call del_file(SNAME)
        do ij = 1, 3
            call jobs(ij)%kill
        end do
        call q_descr%kill
        call ctrl%kill
        call qsys_obj%kill
    end subroutine test_multi_job_script

    ! the streaming job pool, exercised without scheduling
    subroutine test_streaming_stack()
        integer,        allocatable, target :: parts(:,:)
        class(cmdline), allocatable         :: done_stack(:), fail_stack(:)
        type(qsys_local) :: qsys_obj
        type(qsys_ctrl)  :: ctrl
        type(cmdline)    :: cline1, cline2, cline3
        integer          :: nfail
        write(*,'(A)') 'test_streaming_stack'
        call make_ctrl(qsys_obj, parts, ctrl, stream=.true.)
        call cline1%set('prg', 'refine2D'); call cline1%set('fromp',   1.); call cline1%set('top', 25.)
        call cline2%set('prg', 'refine2D'); call cline2%set('fromp', 26.); call cline2%set('top', 50.)
        call cline3%set('prg', 'refine2D'); call cline3%set('fromp', 51.); call cline3%set('top', 75.)
        call ctrl%add_to_streaming(cline1)
        call ctrl%add_to_streaming(cline2)
        call ctrl%add_to_streaming(cline3)
        call assert_int(3, ctrl%get_stacksz(), 'three jobs wait on the streaming stack')
        ! (25+50+75) - (1+26+51) + 3
        call assert_int(75, ctrl%get_stack_range(), 'the stack spans 75 particles')
        call assert_int(0, ctrl%get_done_stacksz(),   'no job is done before scheduling')
        call assert_int(0, ctrl%get_failed_stacksz(), 'no job has failed before scheduling')
        call assert_int(NCUNITS, ctrl%get_ncomputing_units_avail(), 'every computing unit is free before scheduling')
        call ctrl%get_stream_done_stack(done_stack)
        call ctrl%get_stream_fail_stack(fail_stack, nfail)
        call assert_true(.not. allocated(done_stack) .and. nfail == 0, 'the done and fail stacks come back empty')
        call cline1%kill
        call cline2%kill
        call cline3%kill
        call ctrl%kill
        call qsys_obj%kill
    end subroutine test_streaming_stack

end submodule simple_qsys_ctrl_tester
