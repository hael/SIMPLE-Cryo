!@descr: unit tests of the stage-1 starts' directories: what a start is given, and what the run takes back from it
! One small project in a fixture directory; no reconstruction and no job.
submodule (simple_solve3D_starts) simple_solve3D_starts_tester
use simple_test_utils,     only: assert_true, assert_false, assert_int, assert_real, assert_char, tests_failed, &
    &enter_fixture, leave_fixture, set_fixed_seed
use simple_defs_consensus, only: ID_ROT
use simple_ori_utils,      only: euler2m, m2euler
use simple_rnd,            only: ran3
use simple_sp_project,     only: sp_project
implicit none

character(len=*), parameter :: PROJ = 'starts.simple', VOL = 'recvol_state01.mrc'

contains

    module subroutine run_all_solve3D_starts_tests()
        write(*,'(A)') '**** running all solve3D stage-1 starts tests ****'
        call test_start_directories()
        call test_bad_start('c1')
        call test_bad_start('c2')
        call test_bad_start('d2')
        call test_wrong_pair()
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
        ! start 2 continues; one particle's consensus differs from its pose there
        starts%iref     = 2
        starts%l_scored = .true.
        starts%rows     = [2]
        allocate(starts%solution%poses(1))
        starts%solution%poses(1)%r  = euler2m([70.,80.,90.])
        starts%solution%poses(1)%xy = [1.5_dp,-2.5_dp]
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
        call assert_real(40., eul(1), 1.e-3, 'a particle no start searched keeps the start''s pose')
        eul = back%os_ptcl3D%get_euler(2)
        call assert_true(maxval(abs(eul - [70.,80.,90.])) < 1.e-3, 'a searched one has the consensus pose')
        call assert_true(maxval(abs(back%os_ptcl3D%get_2Dshift(2) - [1.5,-2.5])) < 1.e-4, 'and its shift')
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

    ! Five starts of planted poses: the first is wrong for every particle; the others are right for 70, 60, 50 and 40 %
    ! of them, each in a frame, a hand and with an origin of its own and with a small error. The wrong start is
    ! found out, the best one leads, and the consensus is right for more particles than the best start is
    subroutine test_bad_start( pgrp )
        use simple_sym, only: sym
        character(len=*), intent(in) :: pgrp
        integer,                parameter   :: N = 1500, NS = 5
        real,                   parameter   :: SHARE(NS)    = [0., 0.7, 0.6, 0.5, 0.4]
        real(dp),               parameter   :: ORIGIN(3,NS) = reshape([0.,0.,0., 0.,0.,0., 3.,-2.,5., -4.,1.,2., 2.,6.,-3.], [3,NS])
        type(pose_observation), allocatable :: obs(:,:)
        type(solve3D_starts) :: starts
        real(dp), allocatable :: truths(:,:,:), shifts(:,:)
        real(dp) :: truth(3,3), r(3,3), q(3,3,NS), t(2), err(3,3)
        integer  :: i, k, nbest, ncons, nshift
        real(dp), allocatable :: ops(:,:,:), bases(:,:,:)
        type(sym) :: group
        real(dp)  :: origins(3,NS), best
        integer   :: nfree, m
        logical   :: l_right, l_best, l_cyclic
        integer   :: nboth(NS)
        real      :: expect(NS)
        write(*,'(A)') 'test_bad_start, '//pgrp
        call group%new(pgrp)
        call group%pose_frames(ops, bases, nfree, l_cyclic)
        ! an origin moves only where the group leaves it free
        origins = ORIGIN
        if( nfree < 3 ) origins(1:2,:) = 0._dp
        if( nfree < 1 ) origins = 0._dp
        call set_fixed_seed(20261222)
        allocate(obs(NS,N), truths(3,3,N), shifts(2,N))
        do k = 1, NS
            q(:,:,k) = random_rotation()
            if( nfree == 3 ) cycle
            q(:,:,k) = ID_ROT
            if( l_cyclic ) q(:,:,k) = euler2m([360. * ran3(), 0., 0.])
            q(:,:,k) = matmul(bases(:,:,1 + mod(k, size(bases,3))), q(:,:,k))
        enddo
        q(:,:,2) = ID_ROT
        starts%n    = NS
        starts%pgrp = pgrp
        allocate(starts%agree(NS,NS), starts%other(NS,NS), source=1.)
        allocate(starts%l_mirr(NS,NS), source=.false.)
        allocate(starts%worth(NS), source=0.)
        starts%match = [0.430, 0.434, 0.433, 0.432, 0.431]
        nbest = 0
        nboth = 0
        do i = 1, N
            truth = euler2m(m2euler(real(random_rotation())))
            t     = [real(ran3(),dp), real(ran3(),dp)]
            do k = 1, NS
                obs(k,i)%valid = .true.
                l_right = ran3() < SHARE(k)
                if( k == 2 ) l_best = l_right
                if( k == 2 .and. l_right ) nbest = nbest + 1
                if( k > 2 .and. l_right .and. l_best ) nboth(k) = nboth(k) + 1
                r = random_rotation()
                if( l_right ) r = matmul(small_rotation(4.), truth)
                ! a mate, start k's frame, and the hand of the third and fifth
                m = min(size(ops,3), 1 + int(ran3() * size(ops,3)))
                r = matmul(matmul(r, ops(:,:,m)), transpose(q(:,:,k)))
                if( k == 3 .or. k == 5 ) r(1:2,:) = -r(1:2,:)
                obs(k,i)%r  = r
                obs(k,i)%xy = t + matmul(r(1:2,:), origins(:,k))
            enddo
            ! the consensus is expected in the second start's frame, which is the truth's
            truths(:,:,i)  = truth
            shifts(:,i)    = t
        enddo
        call starts%find_consensus(obs, 20., 160., 1.3)
        call assert_int(2, starts%iref, 'the best matching start leads')
        call assert_true(starts%worth(1) < 0.02, 'the wrong start is worth nothing')
        write(*,'(A,5F7.3)') 'worth of the starts:', starts%worth
        ! the reference's share is taken as its best partner's; a start's agreement loses three deviations of chance
        expect    = real(nboth) / real(N)
        expect(2) = sqrt(maxval(expect(3:)))
        expect(3:) = expect(3:) / expect(2)
        call assert_true(all(abs(starts%worth(2:) - expect(2:)) < 0.04), 'the others are worth what is right in both')
        call assert_true(starts%l_mirr(2,3) .and. .not. starts%l_mirr(2,4) .and. starts%l_mirr(2,5), 'their hands')
        ncons  = 0
        nshift = 0
        do i = 1, N
            best = -1._dp
            do m = 1, size(ops,3)
                err  = matmul(matmul(starts%solution%poses(i)%r, ops(:,:,m)), transpose(truths(:,:,i)))
                best = max(best, err(1,1) + err(2,2) + err(3,3))
            enddo
            if( best < 1._dp + 2._dp * cos(10._dp * dpi / 180._dp) ) cycle
            ncons = ncons + 1
            if( norm2(starts%solution%poses(i)%xy - shifts(:,i)) < 0.5_dp ) nshift = nshift + 1
        enddo
        write(*,'(A,2I6)') 'particles right in the best start, in the consensus:', nbest, ncons
        call assert_true(real(ncons) > real(nbest) + 3. * sqrt(real(N)), 'the consensus is right for more particles than the reference')
        call assert_true(nshift == ncons, 'with the shifts of the best start''s origin')
        call assert_true(starts%npair > N / 2 .and. starts%nall < N / 10, 'most rest on two starts or more, few on all')
        call group%kill
        call starts%kill
    end subroutine test_bad_start

    ! Two starts of one wrong solution agree on many particles, the best matching start with neither: it leads, the
    ! others are worth nothing, and every particle keeps the pose it has there
    subroutine test_wrong_pair()
        integer,                parameter   :: N = 1500, NS = 3
        type(pose_observation), allocatable :: obs(:,:)
        type(solve3D_starts) :: starts
        real(dp)             :: r(3,3), moved
        integer              :: i, k
        write(*,'(A)') 'test_wrong_pair'
        call set_fixed_seed(20261223)
        allocate(obs(NS,N))
        do i = 1, N
            r = random_rotation()
            do k = 1, NS
                obs(k,i)%valid = .true.
                obs(k,i)%r     = random_rotation()
                if( k /= 2 .and. ran3() < 0.7 ) obs(k,i)%r = matmul(small_rotation(4.), r)
            enddo
        enddo
        starts%n = NS
        allocate(starts%agree(NS,NS), starts%other(NS,NS), source=1.)
        allocate(starts%l_mirr(NS,NS), source=.false.)
        allocate(starts%worth(NS), source=0.)
        starts%match = [0.430, 0.434, 0.431]
        call starts%find_consensus(obs, 20., 160., 1.3)
        call assert_int(2, starts%iref, 'the best matching start leads')
        call assert_true(starts%agree(1,3) > 0.4, 'the wrong starts agree')
        call assert_true(starts%worth(1) + starts%worth(3) < 0.02, 'and are worth nothing')
        moved = 0._dp
        do i = 1, N
            moved = max(moved, maxval(abs(starts%solution%poses(i)%r - obs(2,i)%r)))
        enddo
        call assert_true(moved < 1.e-6_dp, 'no particle leaves its pose for theirs')
        call starts%kill
    end subroutine test_wrong_pair

    function random_rotation() result( r )
        real(dp) :: r(3,3)
        real     :: u(3)
        u = [ran3(), ran3(), ran3()]
        r = euler2m([360. * u(1), rad2deg(acos(1. - 2. * u(2))), 360. * u(3)])
    end function random_rotation

    ! a rotation by up to about deg in each of three angles
    function small_rotation( deg ) result( r )
        real, intent(in) :: deg
        real(dp) :: r(3,3), a(3,3)
        a = euler2m([90., deg * (ran3() - 0.5), 0.])
        r = matmul(a, transpose(real(euler2m([90., 0., 0.]),dp)))
        r = matmul(real(euler2m([deg * (ran3() - 0.5), deg * (ran3() - 0.5), 0.]),dp), r)
    end function small_rotation

    subroutine put_text( fname, text )
        character(len=*), intent(in) :: fname, text
        integer :: funit, io_stat
        call fopen(funit, file=string(fname), status='REPLACE', action='WRITE', iostat=io_stat)
        call fileiochk('put_text; solve3D_starts_tester', io_stat)
        write(funit,'(A)') text
        call fclose(funit)
    end subroutine put_text

end submodule simple_solve3D_starts_tester
