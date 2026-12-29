!@descr: symmetry search using polar volume representation
module simple_volpft_symsrch
use simple_core_module_api
use simple_volpft_corrcalc, only: volpft_corrcalc
implicit none

public :: volpft_symsrch_init, volpft_srch4symaxis
public :: run_all_volpft_symsrch_tests, run_all_volpft_symsrch_lib_tests
! Public for tester-submodule linkage on gfortran before 16.
public :: fill_symaxis_candidates, volpft_symsrch_kill
private
#include "simple_local_flags.inc"

integer, parameter :: NPROJ      = 1000  ! axis directions of the grid, on the whole sphere
integer, parameter :: NBEST      = 10    ! grid directions refined
integer, parameter :: NINPL      = 72    ! angles about the axis in a full turn, tried on each grid direction
integer, parameter :: MAXEVALS   = 600   ! score evaluations one local refinement may spend
real,    parameter :: STEP_START = 4.    ! first step of the local refinement in degrees, above half the grid spacing
real,    parameter :: STEP_STOP  = 0.05  ! the refinement ends when its step is below this
real,    parameter :: ZROT_TOL   = 1.e-4 ! an operation whose matrix has 1 at (3,3) within this is a rotation about z

real, allocatable :: sym_rmats(:,:,:) ! symmetry operations rotation matrices
type(volpft_corrcalc) :: vpftc             ! corr calculator
type(ori)             :: saxis_glob        ! best symaxis solution found so far
integer               :: nsym          = 0 ! # symmetry ops
integer               :: nspace        = 0 ! # complex vectors in vpftc
integer               :: nspace_nonred = 0 ! # nonredundant complex vectors in vpftc
integer               :: kfromto(2)        ! Fourier index range
integer               :: ninpl_grid = 1    ! # angles about the axis the grid scores on each direction

interface
    module subroutine run_all_volpft_symsrch_tests()
    end subroutine run_all_volpft_symsrch_tests
    module subroutine run_all_volpft_symsrch_lib_tests()
    end subroutine run_all_volpft_symsrch_lib_tests
end interface

contains

    subroutine volpft_symsrch_init( vol, pgrp, hp, lp )
        use simple_projector, only: projector
        class(projector), intent(in) :: vol
        character(len=*), intent(in) :: pgrp
        real,             intent(in) :: hp, lp
        type(ori) :: o
        type(sym) :: symobj
        integer   :: isym, nzrot
        call volpft_symsrch_kill
        ! create the correlator
        call vpftc%new(vol, hp, lp, KBALPHA)
        nspace        = vpftc%get_nspace()
        nspace_nonred = vpftc%get_nspace_nonred()
        kfromto       = vpftc%get_kfromto()
        ! create the symmetry object
        call symobj%new(pgrp)
        nsym = symobj%get_nsym()
        ! allocate
        allocate(sym_rmats(nsym,3,3), source=0.0)
        ! extract the rotation matrices for the symops
        do isym=1,nsym
            call symobj%get_symori(isym, o)
            sym_rmats(isym,:,:) = o%get_mat()
        end do
        ! a cyclic group is unchanged by a rotation about its axis: only the axis direction is searched. Any other
        ! group is unchanged by its own rotations about z, so the score repeats after the smallest of them
        ninpl_grid = 1
        if( .not. symobj%is_circular() )then
            nzrot = count(sym_rmats(:,3,3) > 1. - ZROT_TOL)
            ninpl_grid = ceiling(real(NINPL) / real(nzrot))
        endif
        ! create global symaxis
        call saxis_glob%new(is_ptcl=.false.)
        call o%kill
        call symobj%kill
    end subroutine volpft_symsrch_init

    ! The frame of the point group in the volume: a grid of axis directions, each scored at its best angle about the
    ! axis (its score at one angle says little about that best), then a local refinement of all three angles from the
    ! NBEST best. No random number is drawn, so the same volume gives the same frame on any number of threads
    subroutine volpft_srch4symaxis( symaxis_best )
        class(ori), intent(inout) :: symaxis_best
        real,    allocatable :: rmats(:,:,:), corrs(:)
        integer, allocatable :: order(:)
        type(oris) :: espace, cand_axes
        integer    :: fromto(2), iproj, istop, iloc, inpl
        real       :: eul(3), rmat(3,3), rmat_try(3,3), corr, corr_try
        ! set range
        fromto(1) = 1
        fromto(2) = NPROJ
        ! projection directions in discrete search
        call espace%new(NPROJ, is_ptcl=.false.)
        call espace%spiral
        ! only consider the northern hemisphere
        do iproj = 1, NPROJ
            if (espace%e2get(iproj) < 90.) then
                fromto(2) = iproj
                exit
            end if
        end do
        ! allocate
        allocate(rmats(fromto(1):fromto(2),3,3),corrs(fromto(1):fromto(2)))
        ! fill-in the rotation matrices
        do iproj=fromto(1),fromto(2)
            eul = espace%get_euler(iproj)
            rmats(iproj,:,:) = euler2m(eul)
        end do
        ! grid search using the spiral geometry, which holds no rotation about the axis
        corrs = -1.
        !$omp parallel do schedule(static) default(shared) private(iproj,inpl,rmat,rmat_try,corr_try) proc_bind(close)
        do iproj=fromto(1),fromto(2)
            rmat         = rmats(iproj,:,:)
            corrs(iproj) = volpft_symsrch_scorefun(rmat)
            do inpl = 1, ninpl_grid - 1
                rmat_try = matmul(axis_rotmat(real(inpl) * 360. / real(NINPL), 3), rmat)
                corr_try = volpft_symsrch_scorefun(rmat_try)
                if( corr_try > corrs(iproj) )then
                    corrs(iproj)     = corr_try
                    rmats(iproj,:,:) = rmat_try
                endif
            end do
        end do
        !$omp end parallel do
        if( ninpl_grid > 1 )then
            do iproj=fromto(1),fromto(2)
                call espace%set_euler(iproj, m2euler(rmats(iproj,:,:)))
            end do
        endif
        call fill_symaxis_candidates(espace, fromto, corrs, cand_axes)
        ! refine local optima
        ! order the local optima according to correlation
        order = cand_axes%order()
        ! determine end of range
        istop = min(fromto(2) - fromto(1) + 1,NBEST)
        !$omp parallel do schedule(static) default(shared) private(iloc,rmat,corr) proc_bind(close)
        do iloc=1,istop
            rmat = rmats(order(iloc),:,:)
            call refine_symaxis(rmat, corr)
            rmats(order(iloc),:,:) = rmat
            corrs(order(iloc))     = corr
        end do
        !$omp end parallel do
        do iloc=1,istop
            call cand_axes%set_euler(order(iloc), m2euler(rmats(order(iloc),:,:)))
            call cand_axes%set(order(iloc), 'corr', corrs(order(iloc)))
        end do
        ! order the local optima according to correlation
        order = cand_axes%order()
        ! update global symaxis
        call cand_axes%get_ori(order(1), saxis_glob)
        ! return best
        call cand_axes%get_ori(order(1), symaxis_best)
        call espace%kill
        call cand_axes%kill
    end subroutine volpft_srch4symaxis

    ! Refines one frame of the grid: steps of one size about the three axes are tried in turn, each better frame is
    ! taken, and the step is halved when none of the six improves the score
    subroutine refine_symaxis( rmat, corr )
        real, intent(inout) :: rmat(3,3)
        real, intent(out)   :: corr
        real    :: rmat_try(3,3), corr_try, step
        integer :: iax, isgn, nevals
        logical :: l_improved
        corr   = volpft_symsrch_scorefun(rmat)
        step   = STEP_START
        nevals = 0
        do while( step >= STEP_STOP .and. nevals < MAXEVALS )
            l_improved = .false.
            do iax = 1, 3
                do isgn = -1, 1, 2
                    rmat_try = matmul(axis_rotmat(real(isgn) * step, iax), rmat)
                    corr_try = volpft_symsrch_scorefun(rmat_try)
                    nevals   = nevals + 1
                    if( corr_try > corr )then
                        corr       = corr_try
                        rmat       = rmat_try
                        l_improved = .true.
                    endif
                end do
            end do
            if( .not. l_improved ) step = step / 2.
        end do
    end subroutine refine_symaxis

    ! the rotation by ang degrees about x, y or z (iax 1, 2 or 3); the sense of rotation is not fixed
    pure function axis_rotmat( ang, iax ) result( rmat )
        real,    intent(in) :: ang
        integer, intent(in) :: iax
        real :: rmat(3,3)
        select case(iax)
            case(1)
                rmat = euler2m([90., ang, 270.])
            case(2)
                rmat = euler2m([0., ang, 0.])
            case default
                rmat = euler2m([ang, 0., 0.])
        end select
    end function axis_rotmat

    subroutine fill_symaxis_candidates( espace, fromto, corrs, cand_axes )
        class(oris), intent(in)    :: espace
        integer,     intent(in)    :: fromto(2)
        real,        intent(in)    :: corrs(fromto(1):fromto(2))
        class(oris), intent(inout) :: cand_axes
        type(ori) :: symaxis
        integer   :: iproj
        call cand_axes%new(espace%get_noris(), is_ptcl=.false.)
        call cand_axes%set_all2single('corr', -1.)
        ! Keep each axis paired with its own score; running maxima duplicate refinement starts.
        do iproj = fromto(1), fromto(2)
            call espace%get_ori(iproj, symaxis)
            call symaxis%set('corr', corrs(iproj))
            call cand_axes%set_ori(iproj, symaxis)
        enddo
        call symaxis%kill
    end subroutine fill_symaxis_candidates

    function volpft_symsrch_scorefun( rmat_symaxis ) result( cc )
        real, intent(in) :: rmat_symaxis(3,3)
        real    :: cc, rmat(3,3)
        complex :: sym_targets(nsym,kfromto(1):kfromto(2),nspace_nonred)
        complex :: sum_of_sym_targets(kfromto(1):kfromto(2),nspace_nonred)
        complex :: tmpmat(kfromto(1):kfromto(2),nspace_nonred)
        real    :: sqsum_targets(nsym), sqsum_sum
        integer :: isym
        sum_of_sym_targets = cmplx(0.,0.)
        do isym=1,nsym
            ! extracts Fourier component distribution @ symaxis @ symop isym
            ! ROTATION MATRICES DO NOT COMMUTE
            ! this is the correct order
            rmat   = matmul(sym_rmats(isym,:,:), rmat_symaxis)
            call vpftc%extract_target(rmat, tmpmat, sqsum_targets(isym))
            sym_targets(isym,:,:) = tmpmat
            sum_of_sym_targets = sum_of_sym_targets + sym_targets(isym,:,:)
        end do
        ! correlate with the average to score the symmetry axis
        sqsum_sum = sum(csq(sum_of_sym_targets))
        cc = 0.
        do isym=1,nsym
            cc = cc + sum(real(sum_of_sym_targets * conjg(sym_targets(isym,:,:))))&
                &/ sqrt(sqsum_sum * sqsum_targets(isym))
        end do
        cc = cc / real(nsym)
    end function volpft_symsrch_scorefun

    subroutine volpft_symsrch_kill
        if( allocated(sym_rmats) ) deallocate(sym_rmats)
        call vpftc%kill
        call saxis_glob%kill
    end subroutine volpft_symsrch_kill

end module simple_volpft_symsrch
