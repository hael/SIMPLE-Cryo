!@descr: the stage-1 starts of solve3D: their directories and runs, docked map agreement, the weighted starting volume
! Stage 1 is run from 2 to STARTS_MAX random starts, each in a directory of its own with its own project file, side
! by side where the node holds them; the stage maps are docked pairwise in both hands; the pair agreements give each
! start's signal fraction and weight. The best start's state continues, its volumes replaced by the weighted average
! of all starts in its frame. The directories are removed once the average is made.
module simple_solve3D_starts
use simple_core_module_api
use simple_cmdline,         only: cmdline
use simple_commander_base,  only: commander_base
use simple_image,           only: image
use simple_bench_io,        only: BENCH_DIR
use simple_dock_vols,       only: dock_vols
use simple_volpair_metrics, only: compare_volpair
use simple_defs_solve3D,    only: STARTS_MAX, STARTS_DIR_BODY, STARTS_DISPLAY, STARTS_REPORT_FNAME, STARTS_DOCK_HP, &
    &STARTS_AGREE_HP, STARTS_AGREE_MIN, STARTS_SIGNAL_MAX
implicit none

public :: solve3D_starts
public :: run_all_solve3D_starts_tests
private
#include "simple_local_flags.inc"

character(len=*), parameter :: TMP_MIRR = 'stage1_starts_tmp_mirr.mrc'
character(len=*), parameter :: TMP_ROT  = 'stage1_starts_tmp_rot'

type :: solve3D_starts
    private
    integer                    :: n    = 0    ! number of starts
    integer                    :: iref = 0    ! the start whose state continues
    real,          allocatable :: agree(:,:)  ! pair agreement, the better hand
    logical,       allocatable :: l_mirr(:,:) ! the better hand of the pair is the mirrored one
    real,          allocatable :: signal(:)   ! a start's signal fraction, from the pair agreements
    real,          allocatable :: weights(:)  ! normalized weights of the average
    type(cmdline), allocatable :: clines(:)   ! each start's stage command line, after its run as the run left it
    type(string),  allocatable :: dirs(:)     ! each start's directory, absolute
    type(string)               :: rundir      ! the run's directory, absolute
    type(string)               :: projfile    ! the project file's name in each of them
    logical                    :: l_scored = .false.
  contains
    procedure :: new
    procedure :: prepare
    procedure :: enter
    procedure :: leave
    procedure :: run
    procedure :: score
    procedure :: adopt
    procedure :: blend
    procedure :: get_ref
    procedure :: write_report
    procedure :: remove_dirs
    procedure :: kill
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
        allocate(self%signal(self%n),  source=0.)
        allocate(self%weights(self%n), source=0.)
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
        type(string) :: display
        integer      :: k
        logical      :: l_ran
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
            ! the starts may end at different iterations: their displays are averaged under one name
            display = start_dir(k)//last_display(self%clines(k))
            if( file_exists(display) ) call simple_copy_file(display, start_dir(k)//STARTS_DISPLAY)
        enddo
    end subroutine run

    ! the display the last iteration of the run that left cline wrote
    type(string) function last_display( cline ) result( fname )
        use simple_refine3D_fnames, only: refine3D_iter_vol_fname
        class(cmdline), intent(in) :: cline
        fname = refine3D_iter_vol_fname(1, cline%get_iarg('endit'), PPROC_SUFFIX)
    end function last_display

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
    ! start's (files it lacks are removed, files that differ copied), the project and the command line name them here
    subroutine adopt( self, cline )
        class(solve3D_starts), intent(in)    :: self
        type(cmdline),         intent(inout) :: cline
        type(string), allocatable :: files(:)
        type(string) :: dir, fname
        integer      :: i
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

    ! Pair agreements of the starts' stage maps (the stage-1 state map in each directory), each start's signal fraction and
    ! weight, and the start that continues. With maps of one signal and independent errors the agreement of a
    ! pair is the product of the two signal amplitudes c: log agree(i,j) = log c(i) + log c(j), solved by least
    ! squares (exact for three starts: signal(i) = agree(i,j)*agree(i,k)/agree(j,k)); two starts share theirs.
    subroutine score( self, snapshot, smpd, lp, mskdiam )
        class(solve3D_starts), intent(inout) :: self
        class(string),         intent(in)    :: snapshot
        real,                  intent(in)    :: smpd, lp, mskdiam
        type(dock_vols) :: docker
        real            :: a, logsum(self%n), total
        integer         :: i, j
        logical         :: l_m
        do i = 1, self%n - 1
            do j = i + 1, self%n
                call dock_pair(docker, start_dir(i)//snapshot, start_dir(j)//snapshot, smpd, lp, mskdiam, a, l_m)
                call docker%kill
                a = min(1., max(STARTS_AGREE_MIN, a))
                self%agree(i,j)  = a
                self%agree(j,i)  = a
                self%l_mirr(i,j) = l_m
                self%l_mirr(j,i) = l_m
            enddo
        enddo
        if( self%n == 2 )then
            self%signal = self%agree(1,2)
        else
            ! the diagonal is 1, so it adds nothing to the row sums of the logarithms
            logsum = sum(log(self%agree), dim=2)
            total  = sum(logsum)
            do i = 1, self%n
                self%signal(i) = exp(2. * (logsum(i) - total / real(2 * (self%n - 1))) / real(self%n - 2))
            enddo
        endif
        self%signal = min(STARTS_SIGNAL_MAX, self%signal)
        ! weight of a unit-signal map of signal amplitude c and error variance 1 - c**2
        self%weights  = sqrt(self%signal) / (1. - self%signal)
        self%weights  = self%weights / sum(self%weights)
        self%iref     = maxloc(self%signal, dim=1)
        self%l_scored = .true.
        call remove_tmp_files
    end subroutine score

    ! Dock the map in tgt onto the one in ref, as it is and mirrored in x; agreement is the better hand's and
    ! docker is left holding that hand's transform
    subroutine dock_pair( docker, ref, tgt, smpd, lp, mskdiam, agreement, l_mirrored )
        type(dock_vols), intent(inout) :: docker
        class(string),   intent(in)    :: ref, tgt
        real,            intent(in)    :: smpd, lp, mskdiam
        real,            intent(out)   :: agreement
        logical,         intent(out)   :: l_mirrored
        type(string) :: rot, mirr
        real         :: a_plain, a_mirr
        if( .not. file_exists(ref) ) THROW_HARD('stage map of a start missing; dock_pair')
        if( .not. file_exists(tgt) ) THROW_HARD('stage map of a start missing; dock_pair')
        rot  = string(TMP_ROT)//MRC_EXT
        mirr = TMP_MIRR
        call mirror_vol(tgt, mirr)
        call docker%new(ref, mirr, smpd, STARTS_DOCK_HP, lp, mskdiam)
        call docker%srch()
        call docker%rotate_target(mirr, rot)
        a_mirr = band_agreement(ref, rot, lp, mskdiam)
        call docker%kill
        call docker%new(ref, tgt, smpd, STARTS_DOCK_HP, lp, mskdiam)
        call docker%srch()
        call docker%rotate_target(tgt, rot)
        a_plain = band_agreement(ref, rot, lp, mskdiam)
        l_mirrored = a_mirr > a_plain
        agreement  = max(a_plain, a_mirr)
        if( l_mirrored )then
            call docker%kill
            call docker%new(ref, mirr, smpd, STARTS_DOCK_HP, lp, mskdiam)
            call docker%srch()
        endif
    end subroutine dock_pair

    ! mean FSC of two maps in one frame over the shells from STARTS_AGREE_HP to lp (A)
    real function band_agreement( fname1, fname2, lp, mskdiam ) result( a )
        class(string), intent(in) :: fname1, fname2
        real,          intent(in) :: lp, mskdiam
        real, allocatable :: fsc(:), res(:)
        real    :: corr
        integer :: k, nk
        logical :: ok
        a = 0.
        call compare_volpair(fname1, fname2, mskdiam, lp, corr, fsc, res, ok)
        if( .not. ok ) return
        nk = 0
        do k = 1, size(fsc)
            if( res(k) < lp .or. res(k) > STARTS_AGREE_HP ) cycle
            a  = a + fsc(k)
            nk = nk + 1
        enddo
        if( nk > 0 )then
            a = a / real(nk)
        else
            a = corr
        endif
    end function band_agreement

    subroutine remove_tmp_files
        if( file_exists(string(TMP_MIRR)) )         call del_file(string(TMP_MIRR))
        if( file_exists(string(TMP_ROT)//MRC_EXT) ) call del_file(string(TMP_ROT)//MRC_EXT)
    end subroutine remove_tmp_files

    subroutine mirror_vol( fname_in, fname_out )
        class(string), intent(in) :: fname_in, fname_out
        type(image) :: vol
        integer     :: ldim(3), nptcls
        call find_ldim_nptcls(fname_in, ldim, nptcls)
        call vol%new(ldim, find_img_smpd(fname_in))
        call vol%read(fname_in)
        call vol%mirror('x')
        if( file_exists(fname_out) ) call del_file(fname_out)
        call vol%write(fname_out)
        call vol%kill
    end subroutine mirror_vol

    ! Replace each volume of vols in the run directory, which holds the continuing start's state, by the
    ! weighted average of the starts' volumes in that start's frame; a volume a start lacks is left as it is
    subroutine blend( self, snapshot, vols, smpd, lp, mskdiam )
        class(solve3D_starts), intent(inout) :: self
        class(string),         intent(in)    :: snapshot, vols(:)
        real,                  intent(in)    :: smpd, lp, mskdiam
        type(dock_vols) :: docker
        type(image)     :: vol_sum, vol_rot
        type(string)    :: src, rot, mirr
        real            :: a
        integer         :: j, iv, ldim(3), ldim_snap(3), nptcls
        logical         :: l_m, l_all
        if( .not. self%l_scored ) THROW_HARD('the starts are not scored; blend')
        mirr = TMP_MIRR
        call find_ldim_nptcls(snapshot, ldim_snap, nptcls)
        do j = 1, self%n
            if( j == self%iref ) cycle
            call dock_pair(docker, snapshot, start_dir(j)//snapshot, smpd, lp, mskdiam, a, l_m)
            do iv = 1, size(vols)
                src = start_dir(j)//vols(iv)
                rot = rot_fname(j, iv)
                if( .not. file_exists(src) ) cycle
                call find_ldim_nptcls(src, ldim, nptcls)
                if( any(ldim /= ldim_snap) ) cycle
                if( l_m )then
                    call mirror_vol(src, mirr)
                    call docker%rotate_target(mirr, rot)
                else
                    call docker%rotate_target(src, rot)
                endif
            enddo
            call docker%kill
        enddo
        do iv = 1, size(vols)
            l_all = file_exists(vols(iv))
            do j = 1, self%n
                if( j == self%iref ) cycle
                if( .not. file_exists(rot_fname(j, iv)) ) l_all = .false.
            enddo
            if( l_all )then
                call find_ldim_nptcls(vols(iv), ldim, nptcls)
                call vol_sum%new(ldim, find_img_smpd(vols(iv)))
                call vol_rot%new(ldim, find_img_smpd(vols(iv)))
                call vol_sum%read(vols(iv))
                call vol_sum%mul(self%weights(self%iref))
                do j = 1, self%n
                    if( j == self%iref ) cycle
                    call vol_rot%read(rot_fname(j, iv))
                    call vol_sum%add(vol_rot, self%weights(j))
                enddo
                call del_file(vols(iv))
                call vol_sum%write(vols(iv))
                write(logfhandle,'(A,A)') '>>> SOLVE3D STAGE-1 STARTS: WEIGHTED AVERAGE WRITTEN TO ', vols(iv)%to_char()
            endif
            do j = 1, self%n
                if( file_exists(rot_fname(j, iv)) ) call del_file(rot_fname(j, iv))
            enddo
        enddo
        call remove_tmp_files
        call vol_sum%kill
        call vol_rot%kill
    end subroutine blend

    type(string) function rot_fname( j, iv ) result( fname )
        integer, intent(in) :: j, iv
        fname = string(TMP_ROT)//'_'//int2str(j)//'_'//int2str(iv)//MRC_EXT
    end function rot_fname

    integer function get_ref( self )
        class(solve3D_starts), intent(in) :: self
        get_ref = self%iref
    end function get_ref

    ! the agreement matrix, signal fractions, weights and the continuing start, to the log and STARTS_REPORT_FNAME
    subroutine write_report( self )
        class(solve3D_starts), intent(in) :: self
        integer :: i, funit, io_stat
        if( .not. self%l_scored ) return
        write(logfhandle,'(A)') '>>> SOLVE3D STAGE-1 STARTS: AGREEMENT WITH EACH START (BETTER HAND), SIGNAL FRACTION, WEIGHT'
        do i = 1, self%n
            write(logfhandle,'(A,I2,A,*(1X,F6.3))') '>>> START ', i, ':', self%agree(i,:), &
                &self%signal(i), self%weights(i)
        enddo
        write(logfhandle,'(A,I2)') '>>> SOLVE3D STAGE-1 STARTS: PARTICLE POSES CONTINUE FROM START ', self%iref
        call fopen(funit, file=string(STARTS_REPORT_FNAME), status='REPLACE', action='WRITE', iostat=io_stat)
        call fileiochk('write_report; solve3D_starts', io_stat)
        write(funit,'(A)') '# start, agreement with each start (better hand), signal fraction, weight'
        do i = 1, self%n
            write(funit,'(I2,*(1X,F7.4))') i, self%agree(i,:), self%signal(i), self%weights(i)
        enddo
        write(funit,'(A,I2)') '# poses continue from start ', self%iref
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
        if( allocated(self%signal)  ) deallocate(self%signal)
        if( allocated(self%weights) ) deallocate(self%weights)
        self%n        = 0
        self%iref     = 0
        self%l_scored = .false.
    end subroutine kill

end module simple_solve3D_starts
