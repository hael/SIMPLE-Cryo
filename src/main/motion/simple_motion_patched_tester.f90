!@descr: unit tests for the patch model of motion correction: a planted field of local motion comes back from the patches' shifts
module simple_motion_patched_tester
use simple_defs,                 only: dp
use simple_string,               only: string
use simple_syslib,               only: del_file
use simple_type_defs,            only: UNIFORM_CRIT
use simple_parameters,           only: parameters
use simple_motion_patched,       only: motion_patched
use simple_motion_correct_utils, only: apply_patch_poly, pix2polycoords, fit_patch_poly
use simple_rnd,                  only: rnd_scope_key, RND_PROG_MOTION, RND_PASS_PATCH
use simple_test_motion_fixture,  only: motion_scene, planted_field
use simple_test_utils,           only: assert_true
implicit none
private
public :: run_all_motion_patched_tests

! Truth tolerance in pixels: the error measured on this fixture with the solver of one frame at a time, from
! three seeds of its start shifts, plus the margin
real, parameter :: ERR_FIELD = 7.3067e-2, TRUTH_MARGIN = 0.02

contains

    subroutine run_all_motion_patched_tests()
        write(*,'(A)') '**** running all motion patch tests ****'
        call test_planted_field()
        call test_fit_with_wrong_shifts()
    end subroutine run_all_motion_patched_tests

    ! A scene seen through a planted field of all 18 terms on both axes, on a grid of 4 x 3 patches of a
    ! frame that is not square, with the sixth of twelve frames as reference: the fitted model gives the planted
    ! displacements over the frame and at every frame
    subroutine test_planted_field()
        integer,               parameter           :: LDIM(2) = [320,216], NF = 12, FIXED = 6, NPATCH(2) = [4,3], NWAVES = 32
        real(dp),              parameter           :: CX(18) = [ 0.20_dp,  0.010_dp, -0.0010_dp,  0.12_dp, -0.012_dp, 0.0008_dp, -0.10_dp, 0.008_dp, 0._dp, &
            &-0.08_dp, 0.006_dp, 0.0005_dp,  0.06_dp, -0.004_dp, 0._dp,  0.09_dp, -0.005_dp, 0._dp]
        real(dp),              parameter           :: CY(18) = [-0.15_dp,  0.008_dp,  0.0012_dp, -0.07_dp,  0.009_dp, 0._dp,  0.05_dp, -0.006_dp, 0.0004_dp, &
            & 0.11_dp, -0.010_dp, 0._dp, -0.09_dp, 0.007_dp, 0._dp, -0.06_dp, 0.004_dp, 0.0003_dp]
        class(parameters),     allocatable, target :: params
        class(motion_patched), allocatable         :: patched
        real(dp),              allocatable         :: p(:)
        real,                  allocatable         :: weights(:), vals(:,:,:)
        type(motion_scene) :: scene
        type(string)       :: fname
        real(dp)           :: dx(LDIM(1),LDIM(2)), dy(LDIM(1),LDIM(2)), x, y, t, fx, fy
        real               :: err, moved, rmsd(2)
        integer            :: i, j, iframe
        write(*,'(A)') 'test_planted_field'
        allocate(params, patched, vals(LDIM(1),LDIM(2),NF))
        params%hp           = 60.
        params%lpstart      = 8.
        params%lpstop       = 5.3
        params%trs          = 8.
        params%scale_movies = 1.
        params%wcrit_enum   = UNIFORM_CRIT
        params%mcconvention = 'simple'
        call scene%new(NWAVES, 0.03_dp, 0.17_dp, 81)
        do iframe = 1,NF
            t = real(iframe - FIXED,dp)
            do j = 1,LDIM(2)
                do i = 1,LDIM(1)
                    x = real(i-1,dp)/real(LDIM(1)-1,dp) - 0.5_dp
                    y = real(j-1,dp)/real(LDIM(2)-1,dp) - 0.5_dp
                    dx(i,j) = planted_field(CX, x, y, t)
                    dy(i,j) = planted_field(CY, x, y, t)
                end do
            end do
            call scene%frame(dx, dy, 0.2_dp, vals(:,:,iframe))
        end do
        call scene%kill
        allocate(weights(NF), source=1./real(NF))
        fname = 'test_planted_field_shifts.eps'
        call patched%new(params, NPATCH, params%scale_movies*params%trs)
        call patched%set_fitshifts(.true.)
        call patched%set_frameweights(weights)
        call patched%set_fixed_frame(FIXED)
        call patched%set_interp_fixed_frame(FIXED)
        call patched%set_bfactor(-1.)
        call patched%correct(60., 1., vals, fname, rnd_scope_key(20261229_8, RND_PROG_MOTION, RND_PASS_PATCH, 7))
        call patched%get_poly_coeffs(p)
        rmsd  = patched%get_polyfit_rmsd()
        err   = 0.
        moved = 0.
        do iframe = 1,NF
            t = real(iframe - FIXED,dp)
            do j = 1,4
                do i = 1,5
                    x     = real(1 + (i-1)*(LDIM(1)-1)/4,dp)
                    y     = real(1 + (j-1)*(LDIM(2)-1)/3,dp)
                    fx    = apply_patch_poly(p(1:18),  pix2polycoords(x, LDIM(1)), pix2polycoords(y, LDIM(2)), t)
                    fy    = apply_patch_poly(p(19:36), pix2polycoords(x, LDIM(1)), pix2polycoords(y, LDIM(2)), t)
                    dx(1,1) = planted_field(CX, (x-1._dp)/real(LDIM(1)-1,dp) - 0.5_dp, (y-1._dp)/real(LDIM(2)-1,dp) - 0.5_dp, t)
                    dy(1,1) = planted_field(CY, (x-1._dp)/real(LDIM(1)-1,dp) - 0.5_dp, (y-1._dp)/real(LDIM(2)-1,dp) - 0.5_dp, t)
                    err   = max(err, real(abs(fx - dx(1,1))), real(abs(fy - dy(1,1))))
                    moved = max(moved, real(abs(dx(1,1))), real(abs(dy(1,1))))
                end do
            end do
        end do
        call assert_true(moved > 1., 'the planted field moves the scene by more than a pixel')
        call assert_true(err <= ERR_FIELD + TRUTH_MARGIN, 'the fitted model gives the planted local displacements')
        call assert_true(all(rmsd < 0.5), 'and fits the patches'' shifts closely')
        call patched%kill
        ! the plot's name came back ending in a null character; where ghostscript is installed there is a PDF too
        call del_file('test_planted_field_shifts.eps')
        call del_file('test_planted_field_shifts.pdf')
    end subroutine test_planted_field

    ! Shifts of a planted field on 6 x 5 patches and 24 frames, each patch off by a constant of its own, its shift in
    ! the reference frame wrong, and one shift in seven wrong by many pixels: the fit gives the field all the same,
    ! about any reference frame, and counts the wrong shifts in its RMSD
    subroutine test_fit_with_wrong_shifts()
        integer,  parameter :: NX = 6, NY = 5, NF = 24, REFS(2) = [12,1]
        real(dp), parameter :: CX(18) = [ 0.05_dp,  0.004_dp, -0.0003_dp,  0.12_dp, -0.006_dp, 0.0002_dp, -0.10_dp, 0.003_dp, 0._dp, &
            &-0.08_dp, 0.002_dp, 0.0001_dp,  0.06_dp, -0.002_dp, 0._dp,  0.09_dp, -0.001_dp, 0._dp]
        real(dp), parameter :: CY(18) = [-0.04_dp,  0.002_dp,  0.0002_dp, -0.07_dp,  0.004_dp, 0._dp,  0.05_dp, -0.003_dp, 0.0001_dp, &
            & 0.11_dp, -0.005_dp, 0._dp, -0.09_dp, 0.003_dp, 0._dp, -0.06_dp, 0.002_dp, 0.0001_dp]
        real,     parameter :: WRONG = 8.
        real(dp) :: x(NX*NY), y(NX*NY), coeffs(18,2), t, truth(2)
        real     :: shifts(NF,2,NX*NY), rmsd(2), err
        integer  :: i, j, ip, iframe, iref, nwrong
        write(*,'(A)') 'test_fit_with_wrong_shifts'
        nwrong = 0
        do j = 1,NY
            do i = 1,NX
                ip    = (j-1)*NX + i
                x(ip) = (real(i,dp)-0.5_dp)/real(NX,dp) - 0.5_dp
                y(ip) = (real(j,dp)-0.5_dp)/real(NY,dp) - 0.5_dp
                do iframe = 1,NF
                    t = real(iframe-REFS(1),dp)
                    shifts(iframe,1,ip) = real(planted_field(CX, x(ip), y(ip), t)) + 0.5*real(mod(ip,3)-1)
                    shifts(iframe,2,ip) = real(planted_field(CY, x(ip), y(ip), t)) - 0.7*real(mod(ip,4)-1)
                    if( mod(5*iframe+3*ip,7) == 0 .or. iframe == REFS(1) )then
                        nwrong = nwrong + 1
                        shifts(iframe,:,ip) = shifts(iframe,:,ip) + WRONG*[real(1-2*mod(iframe+ip,2)), real(1-2*mod(iframe/2+ip,2))]
                    endif
                enddo
            enddo
        enddo
        do iref = 1,size(REFS)
            call fit_patch_poly(x, y, REFS(iref), shifts, coeffs, rmsd)
            err = 0.
            do ip = 1,NX*NY
                do iframe = 1,NF
                    t        = real(iframe-REFS(1),dp)
                    truth(1) = planted_field(CX, x(ip), y(ip), t) - planted_field(CX, x(ip), y(ip), real(REFS(iref)-REFS(1),dp))
                    truth(2) = planted_field(CY, x(ip), y(ip), t) - planted_field(CY, x(ip), y(ip), real(REFS(iref)-REFS(1),dp))
                    t        = real(iframe-REFS(iref),dp)
                    err      = max(err, abs(apply_patch_poly(coeffs(:,1), x(ip), y(ip), t) - real(truth(1))), &
                        &abs(apply_patch_poly(coeffs(:,2), x(ip), y(ip), t) - real(truth(2))))
                enddo
            enddo
            call assert_true(err < 1.e-4, 'wrong shifts and the patches'' offsets do not reach the fitted field')
            call assert_true(all(abs(rmsd - WRONG*sqrt(real(nwrong)/real(NF*NX*NY))) < 1.e-3), 'the fit''s RMSD counts the wrong shifts')
        enddo
    end subroutine test_fit_with_wrong_shifts

end module simple_motion_patched_tester
