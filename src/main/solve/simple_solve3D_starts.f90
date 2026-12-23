!@descr: the stage-1 starts of solve3D: their directories and runs, their pose agreement, the consensus poses
! Stage 1 is run from 2 to STARTS_MAX random starts, each in a directory of its own with its own project file, side
! by side where the node holds them. The starts search the same particles: the one that matches them best is the
! reference, whose files and frame continue, and the poses alone give the rotation and hand between two starts. A
! start counts as far as it agrees with the reference, and each particle takes the pose on which the most worth agrees.
module simple_solve3D_starts
use simple_core_module_api
use simple_cmdline,        only: cmdline
use simple_commander_base, only: commander_base
use simple_bench_io,       only: BENCH_DIR
use simple_defs_consensus, only: pose_observation, consensus_fit
use simple_defs_solve3D,   only: STARTS_MAX, STARTS_DIR_BODY, STARTS_REPORT_FNAME, STARTS_WORTH_MIN, STARTS_WORTH_MAX, &
    &STARTS_NOISE
implicit none

public :: solve3D_starts
public :: run_all_solve3D_starts_tests
private
#include "simple_local_flags.inc"

type :: solve3D_starts
    private
    integer                    :: n      = 0    ! number of starts
    integer                    :: iref   = 0    ! the start whose state continues
    integer                    :: npair  = 0    ! searched particles whose pose is a mean of two starts or more
    integer                    :: nall   = 0    ! ... on which every start agrees
    integer                    :: nptcls = 0    ! searched particles
    character(len=3)           :: pgrp   = 'c1' ! the starts' point group
    real,          allocatable :: agree(:,:)    ! share of the particles on which a pair agrees, the better hand
    real,          allocatable :: other(:,:)    ! the same in the other hand
    logical,       allocatable :: l_mirr(:,:)   ! the better hand of the pair is the mirrored one
    real,          allocatable :: match(:)      ! a start's mean matching score over the particles all searched
    real,          allocatable :: worth(:)      ! share of a start's particles that are in the reference's solution
    integer,       allocatable :: rows(:)       ! the searched particles
    type(consensus_fit)        :: solution      ! their consensus poses, in the best start's frame
    type(cmdline), allocatable :: clines(:)     ! each start's stage command line, after its run as the run left it
    type(string),  allocatable :: dirs(:)       ! each start's directory, absolute
    type(string)               :: rundir        ! the run's directory, absolute
    type(string)               :: projfile      ! the project file's name in each of them
    logical                    :: l_scored = .false.
  contains
    procedure :: new
    procedure :: prepare
    procedure :: enter
    procedure :: leave
    procedure :: run
    procedure :: score
    procedure :: set_poses
    procedure :: adopt
    procedure :: get_ref
    procedure :: write_report
    procedure :: remove_dirs
    procedure :: kill
    procedure, private         :: find_consensus
end type solve3D_starts

interface
    ! white-box tests (submodule simple_solve3D_starts_tester, built only with BUILD_TESTS=ON)
    module subroutine run_all_solve3D_starts_tests()
    end subroutine run_all_solve3D_starts_tests
end interface

contains

    ! nstarts starts of the project file projfile in the working directory, which is the run's
    subroutine new( self, nstarts, projfile )
        class(solve3D_starts), intent(inout) :: self
        integer,               intent(in)    :: nstarts
        class(string),         intent(in)    :: projfile
        integer :: k
        if( nstarts < 2 .or. nstarts > STARTS_MAX ) THROW_HARD('number of starts out of range; new')
        call self%kill
        self%n = nstarts
        allocate(self%agree(self%n,self%n), source=1.)
        allocate(self%l_mirr(self%n,self%n), source=.false.)
        allocate(self%other(self%n,self%n), source=0.)
        allocate(self%match(self%n), source=0.)
        allocate(self%worth(self%n), source=0.)
        allocate(self%clines(self%n), self%dirs(self%n))
        call simple_getcwd(self%rundir)
        self%projfile = basename(projfile)
        do k = 1, self%n
            self%dirs(k) = self%rundir//'/'//STARTS_DIR_BODY//int2str(k)
            call simple_rmdir(self%dirs(k))
        enddo
    end subroutine new

    type(string) function start_dir( k ) result( dir )
        integer, intent(in) :: k
        dir = STARTS_DIR_BODY//int2str(k)//'/'
    end function start_dir

    ! start k's directory: a copy of every regular file of the run directory, the project file made its own, and the
    ! stage's command line with the files it names in the run directory replaced by the copies
    subroutine prepare( self, k, cline )
        class(solve3D_starts), intent(inout) :: self
        integer,               intent(in)    :: k
        class(cmdline),        intent(in)    :: cline
        type(string), allocatable :: files(:)
        integer :: i
        if( k < 1 .or. k > self%n ) THROW_HARD('start out of range; prepare')
        call simple_mkdir(self%dirs(k))
        call simple_list_files('*', files)
        do i = 1, size(files)
            call simple_copy_file(files(i), self%dirs(k)//'/'//files(i))
        enddo
        call move_project(self%dirs(k)//'/'//self%projfile, self%rundir, self%dirs(k))
        self%clines(k) = cline
        call move_cline(self%clines(k), self%rundir, self%dirs(k))
        call self%clines(k)%set('projfile', self%dirs(k)//'/'//self%projfile)
        call self%clines(k)%delete('endit')
    end subroutine prepare

    ! the working directory becomes start k's until leave
    subroutine enter( self, k )
        class(solve3D_starts), intent(in) :: self
        integer,               intent(in) :: k
        if( k < 1 .or. k > self%n ) THROW_HARD('start out of range; enter')
        call simple_chdir(self%dirs(k))
        CWD_GLOB = self%dirs(k)%to_char()
    end subroutine enter

    subroutine leave( self )
        class(solve3D_starts), intent(in) :: self
        call simple_chdir(self%rundir)
        CWD_GLOB = self%rundir%to_char()
    end subroutine leave

    ! Every start's refine3D in its directory: side by side on the resident lanes where at least two fit at once, in
    ! turn in this process's layout otherwise
    subroutine run( self, xrefine3D )
        use simple_refine3D_starts, only: run_refine3D_starts
        class(solve3D_starts), intent(inout) :: self
        class(commander_base), intent(inout) :: xrefine3D
        type(string), allocatable :: logs(:)
        integer :: k
        logical :: l_ran
        call run_refine3D_starts(self%dirs, self%clines, logs, l_ran)
        do k = 1, self%n
            write(logfhandle,'(A)') '>>>'
            write(logfhandle,'(A,I2,A,I2)') '>>> SOLVE3D STAGE-1 START ', k, ' OF ', self%n
            if( l_ran )then
                call show_log(logs(k))
                call del_file(logs(k))
            else
                call self%enter(k)
                call xrefine3D%execute(self%clines(k))
                call self%leave
            endif
        enddo
    end subroutine run

    ! the text of a start's log in this run's
    subroutine show_log( fname )
        class(string), intent(in) :: fname
        character(len=XLONGSTRLEN) :: line
        integer                    :: funit, io_stat
        call fopen(funit, file=fname, status='OLD', action='READ', iostat=io_stat)
        if( io_stat /= 0 ) return
        do
            read(funit,'(A)',iostat=io_stat) line
            if( io_stat /= 0 ) exit
            write(logfhandle,'(A)') trim(line)
        enddo
        call fclose(funit)
    end subroutine show_log

    ! The continuing start's state becomes the run's: the regular files of the run directory are made those of the
    ! start's (files it lacks are removed, files that differ copied), the project and the command line name them here,
    ! and the project holds the consensus poses
    subroutine adopt( self, cline )
        use simple_sp_project, only: sp_project
        class(solve3D_starts), intent(in)    :: self
        type(cmdline),         intent(inout) :: cline
        type(string), allocatable :: files(:)
        type(sp_project) :: spproj
        type(string)     :: dir, fname
        integer          :: i
        if( .not. self%l_scored ) THROW_HARD('the starts are not scored; adopt')
        dir = start_dir(self%iref)
        if( .not. dir_exists(dir) ) THROW_HARD('directory of a start missing; adopt')
        call simple_list_files('*', files)
        do i = 1, size(files)
            if( .not. file_exists(dir//files(i)) ) call del_file(files(i))
        enddo
        call simple_list_files(dir%to_char()//'*', files)
        do i = 1, size(files)
            fname = basename(files(i))
            if( files_identical(files(i), fname) ) cycle
            call simple_copy_file(files(i), fname)
        enddo
        call move_project(self%rundir//'/'//self%projfile, self%dirs(self%iref), self%rundir)
        call spproj%read_segment('ptcl3D', self%rundir//'/'//self%projfile)
        call self%set_poses(spproj%os_ptcl3D)
        call spproj%write_segment_inside('ptcl3D', self%rundir//'/'//self%projfile)
        call spproj%kill
        cline = self%clines(self%iref)
        call move_cline(cline, self%dirs(self%iref), self%rundir)
        call cline%set('projfile', self%rundir//'/'//self%projfile)
    end subroutine adopt

    ! the project file, copied from directory from to directory to, belongs to the latter: its own path and those of
    ! the maps and curves it registers there
    subroutine move_project( projfile, from, to )
        use simple_projfile_utils, only: remap_project_paths
        use simple_sp_project,     only: sp_project
        class(string), intent(in) :: projfile, from, to
        type(sp_project) :: spproj
        integer          :: nmoved
        call spproj%read_segment('projinfo', projfile)
        call spproj%read_segment('out',      projfile)
        call spproj%update_projinfo(projfile)
        call spproj%write_segment_inside('projinfo', projfile)
        if( spproj%os_out%get_noris() > 0 )then
            call remap_project_paths(spproj, from, to, nmoved, scope='vol', require_match=.false., quiet=.true.)
            if( nmoved > 0 ) call spproj%write_segment_inside('out', projfile)
        endif
        call spproj%kill
    end subroutine move_project

    ! the values of cline that name a file of directory from name its copy in directory to
    subroutine move_cline( cline, from, to )
        class(cmdline), intent(inout) :: cline
        class(string),  intent(in)    :: from, to
        type(string), allocatable :: keys(:)
        type(string) :: val, path, copy
        integer      :: i
        keys = cline%get_keys()
        do i = 1, size(keys)
            if( .not. cline%is_text(keys(i)%to_char()) ) cycle
            val = cline%get_carg(keys(i)%to_char())
            if( index(val%to_char(), '/') == 0 ) cycle
            if( .not. file_exists(val) ) cycle
            path = simple_abspath(val)
            if( stemname(path) /= from ) cycle
            copy = to//'/'//basename(path)
            if( file_exists(copy) ) call cline%set(keys(i)%to_char(), copy)
        enddo
    end subroutine move_cline

    ! Reads the starts' poses, scores the starts and makes the consensus. lp: the stage's low-pass limit (A)
    subroutine score( self, lp, mskdiam, smpd, pgrp )
        use simple_ptcl_consensus, only: read_pose
        use simple_sp_project,     only: sp_project
        class(solve3D_starts), intent(inout) :: self
        real,                  intent(in)    :: lp, mskdiam, smpd
        character(len=*),      intent(in)    :: pgrp
        type(pose_observation), allocatable :: obs(:,:)
        logical,                allocatable :: l_row(:)
        real,                   allocatable :: scores(:,:)
        type(sp_project) :: spproj
        integer          :: k, i, n
        self%pgrp = pgrp
        do k = 1, self%n
            call spproj%read_segment('ptcl3D', self%dirs(k)//'/'//self%projfile)
            n = spproj%os_ptcl3D%get_noris()
            if( k == 1 ) allocate(obs(self%n,n), scores(self%n,n))
            if( n /= size(obs,2) ) THROW_HARD('the starts have different numbers of particles; score')
            scores(k,:) = spproj%os_ptcl3D%get_all('corr')
            do i = 1, n
                if( spproj%os_ptcl3D%get_state(i) > 0 ) call read_pose(spproj%os_ptcl3D, i, .true., .false., obs(k,i))
            enddo
        enddo
        call spproj%kill
        l_row = all(obs%valid, dim=1)
        if( .not. any(l_row) ) THROW_HARD('no particle was searched by every start; score')
        do k = 1, self%n
            self%match(k) = real(sum(real(scores(k,:),dp), mask=l_row) / real(count(l_row),dp))
        enddo
        l_row     = any(obs%valid, dim=1)
        self%rows = pack([(i, i=1,size(l_row))], l_row)
        obs = obs(:,self%rows)
        call self%find_consensus(obs, lp, mskdiam, smpd)
    end subroutine score

    ! Every pair's common frame, each start's worth, and the consensus poses in the frame of the best matching start. Two
    ! poses agree when they move the particle's rim and centre by less than two poses each off by one resolution element
    ! do. Starts right about independent shares p of the particles agree on the product of the two; chance and
    ! pseudo-symmetry give a pair the share found in its other hand
    subroutine find_consensus( self, obs, lp, mskdiam, smpd )
        use simple_defs_consensus, only: consensus_frame, MAX_FRAME_ANGLE
        use simple_ptcl_consensus, only: common_frame, weighted_consensus, agreement_radius
        use simple_sym,            only: sym
        class(solve3D_starts),  intent(inout) :: self
        type(pose_observation), intent(in)    :: obs(:,:)
        real,                   intent(in)    :: lp, mskdiam, smpd
        type(consensus_frame) :: frame
        type(sym)             :: group
        real(dp)              :: radius, shift_radius, chance, weights(self%n)
        integer               :: i, j, k, order(self%n)
        radius       = min(MAX_FRAME_ANGLE, sqrt(2._dp) * real(lp,dp) / (0.5_dp * real(mskdiam,dp)))
        shift_radius = sqrt(2._dp) * real(lp,dp) / real(smpd,dp)
        call group%new(self%pgrp)
        call agreement_radius(group, radius, chance)
        do i = 1, self%n - 1
            do j = i + 1, self%n
                call common_frame(obs(j,:), obs(i,:), group, radius, frame)
                self%other(i,j)  = real(frame%score(1-frame%hand))
                self%agree(i,j)  = real((frame%score(frame%hand) - frame%score(1-frame%hand)) / (1._dp - frame%score(1-frame%hand)))
                self%agree(i,j)  = max(0., self%agree(i,j))
                self%l_mirr(i,j) = frame%hand == 1
                self%agree(j,i)  = self%agree(i,j)
                self%other(j,i)  = self%other(i,j)
                self%l_mirr(j,i) = self%l_mirr(i,j)
            enddo
        enddo
        ! the starts score the same particles against references of the same limit: starts of a wrong solution may agree
        ! with each other, but they match worse
        self%iref  = maxloc(self%match, dim=1)
        self%worth = self%agree(:,self%iref) - STARTS_NOISE * sqrt(2. * self%other(:,self%iref) / real(max(1,size(obs,2))))
        self%worth(self%iref) = 0.
        self%worth(self%iref) = min(STARTS_WORTH_MAX, max(STARTS_WORTH_MIN, sqrt(max(0., maxval(self%worth)))))
        do k = 1, self%n
            if( k /= self%iref ) self%worth(k) = min(STARTS_WORTH_MAX, max(0., self%worth(k)) / self%worth(self%iref))
        enddo
        ! the reference is the first set: its frame is the consensus's
        order(1) = self%iref
        order(2:) = pack([(k, k=1,self%n)], [(k /= self%iref, k=1,self%n)])
        if( allocated(self%solution%frames) ) deallocate(self%solution%frames)
        allocate(self%solution%frames(self%n))
        do k = 1, self%n
            ! the log-likelihood ratio, for a pose near the start's, of being right against agreeing by chance
            weights(k) = log(1._dp + real(self%worth(order(k)),dp) / ((1._dp - real(self%worth(order(k)),dp)) * chance))
            if( k > 1 ) call common_frame(obs(order(k),:), obs(self%iref,:), group, radius, self%solution%frames(k))
        enddo
        call weighted_consensus(obs(order,:), weights, group, radius, shift_radius, self%solution)
        call group%kill
        self%nptcls   = size(obs,2)
        self%npair    = count(self%solution%poses%support >= 2)
        self%nall     = count(self%solution%poses%support == self%n)
        self%l_scored = .true.
    end subroutine find_consensus

    ! the searched particles of field in their consensus poses, in the asymmetric unit the searches work in
    subroutine set_poses( self, field )
        use simple_ori,       only: ori
        use simple_oris,      only: oris
        use simple_ori_utils, only: dm2euler
        use simple_sym,       only: sym
        class(solve3D_starts), intent(in)    :: self
        class(oris),           intent(inout) :: field
        type(sym) :: group
        type(ori) :: o
        integer   :: i
        if( .not. self%l_scored ) THROW_HARD('the starts are not scored; set_poses')
        call group%new(self%pgrp)
        do i = 1, size(self%rows)
            call field%get_ori(self%rows(i), o)
            call o%set_euler(real(dm2euler(self%solution%poses(i)%r)))
            if( self%pgrp /= 'c1' ) call group%rot_to_asym(o)
            call field%set_euler(self%rows(i), o%get_euler())
            call field%set_shift(self%rows(i), real(self%solution%poses(i)%xy))
        enddo
        call o%kill
        call group%kill
    end subroutine set_poses

    integer function get_ref( self )
        class(solve3D_starts), intent(in) :: self
        get_ref = self%iref
    end function get_ref

    ! the agreements, the starts' worths and what the consensus rests on, to the log and STARTS_REPORT_FNAME
    subroutine write_report( self )
        class(solve3D_starts), intent(in) :: self
        character(len=*), parameter :: COLUMNS = 'share of particles agreeing with each start beyond chance, chance, matching score, worth'
        integer :: i, funit, io_stat
        if( .not. self%l_scored ) return
        write(logfhandle,'(A)') '>>> SOLVE3D STAGE-1 STARTS: '//upperCase(COLUMNS)
        do i = 1, self%n
            write(logfhandle,'(A,I2,A,*(1X,F7.4))') '>>> START ', i, ':', self%agree(i,:), maxval(self%other(i,:)), self%match(i), self%worth(i)
        enddo
        write(logfhandle,'(A,I2)') '>>> SOLVE3D STAGE-1 STARTS: FRAME AND STATE CONTINUE FROM START ', self%iref
        write(logfhandle,'(A,I0,A,I0,A,I0,A)') '>>> SOLVE3D STAGE-1 STARTS: ', self%nptcls, ' PARTICLES, ', self%npair, &
            &' WITH A CONSENSUS OF TWO STARTS OR MORE, ', self%nall, ' OF ALL'
        call fopen(funit, file=string(STARTS_REPORT_FNAME), status='REPLACE', action='WRITE', iostat=io_stat)
        call fileiochk('write_report; solve3D_starts', io_stat)
        write(funit,'(A)') '# start, '//COLUMNS
        do i = 1, self%n
            write(funit,'(I2,*(1X,F7.4))') i, self%agree(i,:), maxval(self%other(i,:)), self%match(i), self%worth(i)
        enddo
        write(funit,'(A,I2)') '# frame and state continue from start ', self%iref
        write(funit,'(A,3(1X,I0))') '# particles, with a consensus of two starts or more, of all:', self%nptcls, self%npair, self%nall
        call fclose(funit)
    end subroutine write_report

    ! the starts' directories go; each start's bench records stay under the run's
    subroutine remove_dirs( self )
        class(solve3D_starts), intent(in) :: self
        type(string) :: bench
        integer      :: k
        do k = 1, self%n
            bench = start_dir(k)//BENCH_DIR
            if( dir_exists(bench) )then
                call simple_mkdir(string(BENCH_DIR))
                call simple_rmdir(string(BENCH_DIR//'/'//STARTS_DIR_BODY//int2str(k)))
                call simple_rename(bench, string(BENCH_DIR//'/'//STARTS_DIR_BODY//int2str(k)))
            endif
            call simple_rmdir(self%dirs(k))
        enddo
    end subroutine remove_dirs

    subroutine kill( self )
        class(solve3D_starts), intent(inout) :: self
        integer :: k
        if( allocated(self%clines) )then
            do k = lbound(self%clines,1), ubound(self%clines,1)
                call self%clines(k)%kill
            enddo
            deallocate(self%clines)
        endif
        if( allocated(self%dirs)    ) deallocate(self%dirs)
        if( allocated(self%agree)   ) deallocate(self%agree)
        if( allocated(self%l_mirr)  ) deallocate(self%l_mirr)
        if( allocated(self%other)   ) deallocate(self%other)
        if( allocated(self%match)   ) deallocate(self%match)
        if( allocated(self%worth)   ) deallocate(self%worth)
        if( allocated(self%rows)    ) deallocate(self%rows)
        self%solution = consensus_fit()
        self%n        = 0
        self%iref     = 0
        self%l_scored = .false.
    end subroutine kill

end module simple_solve3D_starts
