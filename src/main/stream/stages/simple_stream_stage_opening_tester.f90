!@descr: stream opening boundaries, resolved-set admission and final evidence checks
module simple_stream_stage_opening_tester
use simple_test_utils,           only: assert_int, assert_true, assert_false, enter_fixture, leave_fixture, tests_failed
use simple_string,               only: string
use simple_cmdline,              only: cmdline
use simple_defs_stream,          only: DIR_STREAM, DIR_STREAM_COMPLETED, STREAM_FINISHED_MARKER, STREAM_IDLE_MARKER
use simple_syslib,               only: simple_mkdir
use simple_fileio,               only: simple_touch, del_file
use simple_stream_mic_intake,    only: stream_mic_intake
use simple_stream_job_sets,      only: set_number, write_resolved_sets
use simple_segdiam_bin_picker,   only: run_opening_picker_tests
use simple_stream_stage_opening, only: opening_states, next_states, sufficient, read_populations, opening_start, reached_reconstruction,&
    &stream_stage_opening
use simple_sp_project,           only: sp_project
use simple_stream_utils,         only: read_mic_source
implicit none
public :: run_opening_tests
private

contains

    subroutine run_opening_tests()
        call run_opening_picker_tests()
        call assert_false(sufficient(99,24999),'neither threshold')
        call assert_true(sufficient(99,25000),'dense prefix before one hundred')
        call assert_false(sufficient(100,2999),'a boundary window was lost')
        call assert_true(sufficient(100,3000),'first hundred with enough particles')
        call assert_false(sufficient(108,2999),'sparse feed continues')
        call assert_true(sufficient(109,3000),'sparse feed reaches the floor')
        call assert_true(opening_start(120.) == 12.,'small mask keeps a flat ladder')
        call assert_true(opening_start(144.) == 0.,'leave start to solve3D from 144 A')
        call assert_int(0,opening_states(0),'no windows')
        call assert_int(1,opening_states(1),'take even a very small finished input')
        call assert_int(1,opening_states(1999),'too few for a split')
        call assert_int(2,opening_states(2000),'two-state boundary')
        call assert_int(2,opening_states(2999),'too few for three')
        call assert_int(3,opening_states(3000),'three-state boundary')
        call assert_int(3,opening_states(25000),'cap at three')
        call assert_int(2,next_states([3228,0,479]),'collapse reduces the next attempt')
        call assert_int(1,next_states([1001,999]),'underfilled but populated state')
        call assert_int(2,next_states([1000,1000]),'inclusive per-state threshold')
        call assert_int(1,next_states([500]),'no retry below one state')
        call test_admission()
        call test_active_rows()
        call test_labels()
        call test_failed_solve()
        call test_solve_command()
    end subroutine run_opening_tests

    subroutine test_solve_command()
        class(stream_stage_opening), allocatable :: stage
        class(cmdline),              allocatable :: child
        integer :: n
        allocate(stage,child)
        allocate(stage%params)
        stage%work = 'opening_run'
        stage%mask = 180.
        stage%params%ncpus = 8
        stage%nstates = 3
        call stage%solve_command(child)
        call assert_true(child%get_carg('mlx') == 'no','opening defaults to the CPU')
        call assert_false(child%defined('ngpus'),'leave an omitted GPU cap to the solver')
        call child%kill()
        stage%params%mlx = 'yes'
        stage%params%ngpus = 1
        do n=3,1,-1
            stage%nstates = n
            call stage%solve_command(child)
            call assert_int(n,child%get_iarg('nstates'),'each attempt gets its own state count')
            call assert_int(0,child%get_iarg('nparts'),'let the solver plan each grid')
            call assert_true(child%get_carg('mlx') == 'yes','require MLX on every attempt')
            call assert_int(1,child%get_iarg('ngpus'),'keep the GPU cap across retries')
            call child%kill()
        enddo
        stage%params%mlx = 'auto'
        stage%params%ngpus = 0
        call stage%solve_command(child)
        call assert_true(child%get_carg('mlx') == 'auto','let the solver resolve auto')
        call assert_int(0,child%get_iarg('ngpus'),'preserve an explicit zero GPU cap')
        call child%kill()
        call stage%kill()
    end subroutine test_solve_command

    subroutine test_active_rows()
        class(sp_project), allocatable :: project
        type(string) :: saved, root, path
        integer      :: before
        before = tests_failed
        call enter_fixture('opening_active',saved,root)
        allocate(project)
        path = root//'/source.simple'
        call project%os_mic%new(2,is_ptcl=.false.)
        call project%os_mic%set(1,'intg',root//'/ignored.mrc')
        call project%os_mic%set(1,'state',0)
        call project%os_mic%set(2,'intg',root//'/kept.mrc')
        call project%os_mic%set(2,'state',1)
        call project%update_projinfo(path)
        call project%write(path)
        call read_mic_source(path,project)
        call assert_int(1,project%os_mic%get_noris(),'omit rejected micrographs')
        if( project%os_mic%get_noris() == 1 )then
            call assert_true(project%os_mic%get_str(1,'intg') == root//'/kept.mrc','retain the accepted row')
        endif
        call project%kill()
        call leave_fixture(saved,root,before)
    end subroutine test_active_rows

    subroutine test_failed_solve()
        type(string) :: saved, root, path
        integer      :: unit,before
        character(len=*), parameter :: COVERAGE = '>>> SOLVE3D ASSIGNMENT COVERAGE NSTATES=3 UPDATED/ACTIVE/MISSING: 3707/3707/0'
        before = tests_failed
        call enter_fixture('opening_failed_solve',saved,root)
        path = root//'/solve.log'
        open(newunit=unit,file=path%to_char(),status='new',action='write')
        write(unit,'(A)') COVERAGE, '>>> SOLVE3D MULTISTATE FINAL ASSIGNMENT AT PROB_BETA=1 NSTATES=3 ACTIVE/ITER: 3707/68'
        close(unit)
        call assert_false(reached_reconstruction(path,3,3707),'stage coverage predates the final assignment')
        open(newunit=unit,file=path%to_char(),status='old',position='append',action='write')
        write(unit,'(A)') COVERAGE, '>>> RECONSTRUCTION AT ORIGINAL SAMPLING'
        close(unit)
        call assert_true(reached_reconstruction(path,3,3707),'complete final pass survives a native memory refusal')
        call assert_false(reached_reconstruction(path,3,3708),'coverage must match the frozen count')
        call assert_false(reached_reconstruction(path,2,3707),'coverage must match this attempt')
        call leave_fixture(saved,root,before)
    end subroutine test_failed_solve

    subroutine test_admission()
        class(stream_mic_intake), allocatable :: a
        type(string) :: saved, root, source, dir
        integer      :: before
        logical      :: settled, ok
        before = tests_failed
        call enter_fixture('opening_order',saved,root)
        allocate(a)
        call a%new()
        a%settle_s = -1
        dir = root//'/'//DIR_STREAM_COMPLETED
        call simple_mkdir(root//'/'//DIR_STREAM)
        call simple_mkdir(dir)
        call write_resolved_sets(root,[logical ::])
        call simple_touch(dir//'00003.simple')
        call simple_touch(root//'/'//STREAM_IDLE_MARKER)
        call a%discover(root,settled,ok)
        call assert_true(ok .and. .not. settled,'idle is not finished')
        call a%admit(.false.,settled,source,ok)
        call assert_true(ok .and. source%strlen() == 0,'three waits for one')
        call simple_touch(dir//'00001.simple')
        call write_resolved_sets(root,[.true.,.false.,.true.])
        call a%discover(root,settled,ok)
        call assert_true(ok,'resume after an idle feed')
        call a%admit(.false.,settled,source,ok)
        call assert_int(1,set_number(source),'first set admitted before early tail')
        call assert_int(1,size(a%pending),'tail not consumed at an early close')
        call a%admit(.false.,settled,source,ok)
        call assert_int(3,set_number(source),'explicit gap contributes no row')
        call simple_touch(dir//'00001.simple')
        call del_file(root//'/'//STREAM_IDLE_MARKER)
        call simple_touch(root//'/'//STREAM_FINISHED_MARKER)
        call a%discover(root,settled,ok)
        call a%admit(.true.,settled,source,ok)
        call assert_true(ok .and. source%strlen() == 0,'redelivery ignored')
        call assert_int(2,size(a%taken),'exactly two sets')
        call a%kill()
        call a%new()
        a%settle_s = 60
        call a%discover(root,settled,ok)
        call assert_false(settled,'finish cannot bypass file settling')
        call a%kill()
        call leave_fixture(saved,root,before)
    end subroutine test_admission

    subroutine test_labels()
        type(string) :: saved,root,path
        integer      :: unit,pop(3),before
        logical      :: ok
        before = tests_failed
        call enter_fixture('opening_labels',saved,root)
        path = root//'/states.txt'
        open(newunit=unit,file=path%to_char(),status='new',action='write')
        write(unit,'(I0)') 1,1,2,3
        close(unit)
        ok = read_populations(path,4,pop)
        call assert_true(ok .and. all(pop == [2,1,1]),'stage counts use this label file')
        call assert_false(read_populations(path,5,pop),'torn assignment')
        call assert_false(read_populations(path,3,pop),'extra assignment')
        open(newunit=unit,file=path%to_char(),status='replace',action='write')
        write(unit,'(I0)') 1,1,2,2
        close(unit)
        ok = read_populations(path,4,pop)
        call assert_true(ok .and. all(pop == [2,2,0]),'empty intermediate state is evidence only')
        open(newunit=unit,file=path%to_char(),status='replace',action='write')
        write(unit,'(I0)') 1,1,2,4
        close(unit)
        call assert_false(read_populations(path,4,pop),'out of range label')
        call leave_fixture(saved,root,before)
    end subroutine test_labels

end module simple_stream_stage_opening_tester
