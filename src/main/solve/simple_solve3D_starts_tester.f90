!@descr: unit tests of the stage-1 starts' directories: what a start is given, and what the run takes back from it
! One small project in a fixture directory; no reconstruction and no job.
submodule (simple_solve3D_starts) simple_solve3D_starts_tester
use simple_test_utils, only: assert_true, assert_false, assert_int, assert_real, assert_char, tests_failed, &
    &enter_fixture, leave_fixture
use simple_sp_project, only: sp_project
implicit none

character(len=*), parameter :: PROJ = 'starts.simple', VOL = 'recvol_state01.mrc'

contains

    module subroutine run_all_solve3D_starts_tests()
        write(*,'(A)') '**** running all solve3D stage-1 starts tests ****'
        call test_start_directories()
    end subroutine run_all_solve3D_starts_tests

    ! Two starts: each project and command line name the start's own files, a write to one start's project leaves the
    ! others alone, and the start that continues gives its files, poses and paths back to the run's directory
    subroutine test_start_directories()
        class(sp_project), allocatable :: spproj, back
        type(solve3D_starts) :: starts
        type(cmdline)        :: cline
        type(string)         :: cwd, root, rundir, val, outside
        integer              :: nfail0, k
        real                 :: eul(3)
        write(*,'(A)') 'test_start_directories'
        nfail0 = tests_failed
        call enter_fixture('solve3D_starts', cwd, root)
        call simple_getcwd(rundir)
        ! a file of another directory keeps its path
        call simple_mkdir(string('elsewhere'))
        outside = rundir//'/elsewhere/mask.mrc'
        call put_text(outside%to_char(), 'mask')
        call put_text('startvol_state01.mrc', 'noise of start 1')
        call put_text('stale.txt', 'gone after the stage')
        allocate(spproj, back)
        call spproj%os_ptcl3D%new(3, is_ptcl=.true.)
        call spproj%os_ptcl3D%set_euler(1, [10.,20.,30.])
        call spproj%update_projinfo(rundir//'/'//PROJ)
        call spproj%write(rundir//'/'//PROJ)
        call cline%set('projfile', rundir//'/'//PROJ)
        call cline%set('vol1',     rundir//'/startvol_state01.mrc')
        call cline%set('mskfile',  outside)
        call cline%set('maxits',   20)
        call cline%set('endit',    7)
        call starts%new(2, rundir//'/'//PROJ)
        do k = 1, 2
            call starts%prepare(k, cline)
        enddo
        val = starts%clines(2)%get_carg('projfile')
        call assert_char(rundir%to_char()//'/stage1_start2/'//PROJ, val%to_char(), 'a start''s project is its own')
        val = starts%clines(2)%get_carg('vol1')
        call assert_char(rundir%to_char()//'/stage1_start2/startvol_state01.mrc', val%to_char(), 'and its starting volume')
        val = starts%clines(2)%get_carg('mskfile')
        call assert_char(outside%to_char(), val%to_char(), 'a file outside the run keeps its path')
        call assert_int(20, starts%clines(2)%get_iarg('maxits'), 'a number is kept')
        call assert_false(starts%clines(2)%defined('endit'), 'no last iteration before the run')
        call back%read_segment('projinfo', starts%dirs(2)//'/'//PROJ)
        call back%projinfo%getter(1, 'cwd', val)
        call assert_char(starts%dirs(2)%to_char(), val%to_char(), 'the project knows its directory')
        ! what a run does in start 2's directory
        call starts%enter(2)
        call assert_char(starts%dirs(2)%to_char(), trim(CWD_GLOB), 'the working directory is the start''s')
        call spproj%os_ptcl3D%set_euler(1, [40.,50.,60.])
        call spproj%write_segment_inside('ptcl3D', string(PROJ))
        call put_text(VOL, 'map of start 2')
        call put_text('fsc_state01.bin', 'curve of start 2')
        call del_file(string('stale.txt'))
        call back%os_out%new(1, is_ptcl=.false.)
        call back%os_out%set(1, 'imgkind', 'vol')
        call back%os_out%set(1, 'vol', starts%dirs(2)//'/'//VOL)
        call back%write_segment_inside('out', string(PROJ))
        call starts%leave
        call starts%clines(2)%set('endit', 9)
        call starts%clines(2)%set('vol1', starts%dirs(2)//'/'//VOL)
        call assert_char(rundir%to_char(), trim(CWD_GLOB), 'and the run''s again')
        call back%read_segment('ptcl3D', rundir//'/'//PROJ)
        eul = back%os_ptcl3D%get_euler(1)
        call assert_real(10., eul(1), 1.e-3, 'the run''s project is unchanged by a start')
        call back%read_segment('ptcl3D', starts%dirs(1)//'/'//PROJ)
        eul = back%os_ptcl3D%get_euler(1)
        call assert_real(10., eul(1), 1.e-3, 'and so is another start''s')
        ! start 2 continues
        starts%iref     = 2
        starts%l_scored = .true.
        call starts%adopt(cline)
        call assert_true(file_exists(string(VOL)), 'the continuing start''s map is the run''s')
        call assert_false(file_exists(string('stale.txt')), 'a file the start lacks is gone')
        call assert_int(9, cline%get_iarg('endit'), 'its last iteration')
        val = cline%get_carg('vol1')
        call assert_char(rundir%to_char()//'/'//VOL, val%to_char(), 'the command line names the map here')
        val = cline%get_carg('projfile')
        call assert_char(rundir%to_char()//'/'//PROJ, val%to_char(), 'and the project')
        call back%kill
        call back%read(rundir//'/'//PROJ)
        eul = back%os_ptcl3D%get_euler(1)
        call assert_real(40., eul(1), 1.e-3, 'the poses are the start''s')
        val = back%os_out%get_str(1, 'vol')
        call assert_char(rundir%to_char()//'/'//VOL, val%to_char(), 'the project registers the map here')
        call back%projinfo%getter(1, 'cwd', val)
        call assert_char(rundir%to_char(), val%to_char(), 'and knows its directory')
        call starts%remove_dirs
        call assert_false(dir_exists(string('stage1_start1')), 'the directories are gone')
        call starts%kill
        call spproj%kill
        call back%kill
        call cline%kill
        call leave_fixture(cwd, root, nfail0)
    end subroutine test_start_directories

    subroutine put_text( fname, text )
        character(len=*), intent(in) :: fname, text
        integer :: funit, io_stat
        call fopen(funit, file=string(fname), status='REPLACE', action='WRITE', iostat=io_stat)
        call fileiochk('put_text; solve3D_starts_tester', io_stat)
        write(funit,'(A)') text
        call fclose(funit)
    end subroutine put_text

end submodule simple_solve3D_starts_tester
