!@descr: unit tests for the patch model of motion correction: a planted field of local motion comes back from the patches' shifts, on square pixels and on the planted movie's
module simple_motion_patched_tester
use simple_defs,                 only: dp
use simple_string,               only: string
use simple_syslib,               only: del_file
use simple_type_defs,            only: UNIFORM_CRIT
use simple_parameters,           only: parameters
use simple_motion_patched,       only: motion_patched
use simple_motion_correct_utils, only: apply_patch_poly, pix2polycoords, fit_patch_poly
use simple_rnd,                  only: rnd_scope_key, RND_PROG_MOTION, RND_PASS_PATCH
use simple_test_motion_fixture,  only: motion_scene, planted_movie, planted_field
use simple_test_utils,           only: assert_true, assert_real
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
        call test_one_patch_axis()
        call test_round_trip_field()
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
        call patched%new(params, NPATCH, real(LDIM-1,dp), [1.,1.])
        call patched%set_fitshifts(.true.)
        call patched%set_frameweights(weights)
        call patched%set_fixed_frame(FIXED)
        call patched%set_interp_fixed_frame(FIXED)
        call patched%set_bfactor(-1.)
        call patched%correct(60., [1.,1.], vals, fname, rnd_scope_key(20261229_8, RND_PROG_MOTION, RND_PASS_PATCH, 7))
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
                    fx    = apply_patch_poly(p(1:18),  pix2polycoords(x, real(LDIM(1)-1,dp)), pix2polycoords(y, real(LDIM(2)-1,dp)), t)
                    fy    = apply_patch_poly(p(19:36), pix2polycoords(x, real(LDIM(1)-1,dp)), pix2polycoords(y, real(LDIM(2)-1,dp)), t)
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
    ! about any reference frame, and counts the wrong shifts in its RMSD. On pixels that are not square, 4 by 0.25
    ! movie pixels, it is the same fit: errors of 0.03 movie pixels along x, which the fit keeps, are longer in
    ! those pixels than what is left out, and are kept all the same
    subroutine test_fit_with_wrong_shifts()
        integer,  parameter :: NX = 6, NY = 5, NF = 24, REFS(2) = [12,1]
        real(dp), parameter :: CX(18) = [ 0.05_dp,  0.004_dp, -0.0003_dp,  0.12_dp, -0.006_dp, 0.0002_dp, -0.10_dp, 0.003_dp, 0._dp, &
            &-0.08_dp, 0.002_dp, 0.0001_dp,  0.06_dp, -0.002_dp, 0._dp,  0.09_dp, -0.001_dp, 0._dp]
        real(dp), parameter :: CY(18) = [-0.04_dp,  0.002_dp,  0.0002_dp, -0.07_dp,  0.004_dp, 0._dp,  0.05_dp, -0.003_dp, 0.0001_dp, &
            & 0.11_dp, -0.005_dp, 0._dp, -0.09_dp, 0.003_dp, 0._dp, -0.06_dp, 0.002_dp, 0.0001_dp]
        real,     parameter :: WRONG = 8., SMALL = 0.03, STRETCH(2) = [4.,0.25]
        real(dp) :: x(NX*NY), y(NX*NY), coeffs(18,2), stretched_coeffs(18,2), t, truth(2)
        real     :: shifts(NF,2,NX*NY), stretched(NF,2,NX*NY), rmsd(2), stretched_rmsd(2), err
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
            call fit_patch_poly(x, y, REFS(iref), shifts, [1.,1.], coeffs, rmsd)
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
        do ip = 1,NX*NY
            do iframe = 1,NF
                if( mod(3*iframe+5*ip,11) == 0 ) shifts(iframe,1,ip) = shifts(iframe,1,ip) + SMALL
            enddo
        enddo
        call fit_patch_poly(x, y, REFS(1), shifts, [1.,1.], coeffs, rmsd)
        ! the stretches are powers of two: the fit of the stretched shifts is the other one to the last bit
        stretched(:,1,:) = STRETCH(1)*shifts(:,1,:)
        stretched(:,2,:) = STRETCH(2)*shifts(:,2,:)
        call fit_patch_poly(x, y, REFS(1), stretched, 1./STRETCH, stretched_coeffs, stretched_rmsd)
        call assert_true(maxval(abs(stretched_coeffs(:,1)/real(STRETCH(1),dp) - coeffs(:,1))) < 1.e-12_dp .and. &
            &maxval(abs(stretched_coeffs(:,2)/real(STRETCH(2),dp) - coeffs(:,2))) < 1.e-12_dp, &
            &'the fit on pixels that are not square leaves out the shifts that the fit in movie pixels leaves out')
        call assert_true(all(abs(stretched_rmsd/STRETCH - rmsd) < 1.e-6), 'and its RMSD is the other one in its own pixels')
    end subroutine test_fit_with_wrong_shifts

    ! An axis of one patch on frames wider than the native field (150 x 120 pixels, the field's last sample at
    ! 138.4 and 112.6): the patch is no larger than the field and lies inside it, as the two patches of the other
    ! axis do
    subroutine test_one_patch_axis()
        integer,               parameter           :: LDIM(2) = [150,120], NF = 4, NPATCH(2) = [1,2], NWAVES = 32
        real(dp),              parameter           :: REACH(2) = [137.4_dp, 111.6_dp]
        class(parameters),     allocatable, target :: params
        class(motion_patched), allocatable         :: patched
        real(dp),              allocatable         :: polyn(:), patch_shifts(:,:,:,:), centers(:,:,:)
        integer,               allocatable         :: lims(:,:,:,:)
        real,                  allocatable         :: weights(:), vals(:,:,:)
        type(motion_scene) :: scene
        type(string)       :: fname
        real(dp)           :: dx(LDIM(1),LDIM(2)), dy(LDIM(1),LDIM(2))
        integer            :: iframe
        write(*,'(A)') 'test_one_patch_axis'
        allocate(params, patched, vals(LDIM(1),LDIM(2),NF))
        params%hp           = 60.
        params%lpstart      = 8.
        params%lpstop       = 5.3
        params%trs          = 8.
        params%scale_movies = 1.
        params%wcrit_enum   = UNIFORM_CRIT
        params%mcconvention = 'simple'
        call scene%new(NWAVES, 0.03_dp, 0.17_dp, 83)
        dx = 0._dp
        dy = 0._dp
        do iframe = 1,NF
            call scene%frame(dx, dy, 0.2_dp, vals(:,:,iframe))
        end do
        call scene%kill
        allocate(weights(NF), source=1./real(NF))
        fname = 'test_one_patch_axis_shifts.eps'
        call patched%new(params, NPATCH, REACH, [1.,1.])
        call patched%set_fitshifts(.true.)
        call patched%set_frameweights(weights)
        call patched%set_fixed_frame(2)
        call patched%set_interp_fixed_frame(2)
        call patched%set_bfactor(-1.)
        call patched%correct(60., [1.,1.], vals, fname, rnd_scope_key(20261230_8, RND_PROG_MOTION, RND_PASS_PATCH, 12))
        call patched%get_poly4star(polyn, patch_shifts, centers, lims)
        call assert_true(all(lims(1,:,1,1) == 1) .and. all(lims(1,:,1,2) == 138), 'the one patch of an axis is the field, 138 pixels, and no more')
        call assert_true(minval(lims(:,:,2,1)) == 1 .and. maxval(lims(:,:,2,2)) == 112 .and. all(lims(:,:,2,2) - lims(:,:,2,1) < 112), &
            &'the two patches of the other axis lie inside the field''s 112 pixels')
        call patched%kill
        call del_file('test_one_patch_axis_shifts.eps')
        call del_file('test_one_patch_axis_shifts.pdf')
    end subroutine test_one_patch_axis

    ! The planted movie's frames without their drift, on the grid its correction works on, whose pixels are not
    ! square. Given the native field's extent in that grid's pixels, the model's coordinates are the field's own:
    ! it gives the planted local motion at a native place, in pixels of the grid by the sizes' ratio of each axis
    subroutine test_round_trip_field()
        integer, parameter :: NPATCH(2) = [3,3]
        ! in the grid's pixels, where the patches' centres span the field
        real,                  parameter           :: TOL_FIELD = 0.15
        class(parameters),     allocatable, target :: params
        class(motion_patched), allocatable         :: patched
        real(dp),              allocatable         :: p(:), polyn(:), patch_shifts(:,:,:,:), centers(:,:,:)
        integer,               allocatable         :: lims(:,:,:,:)
        real,                  allocatable         :: weights(:), vals(:,:,:)
        type(planted_movie) :: movie
        type(string)        :: fname
        real(dp)            :: ratio(2), extent(2), place(2), work(2), found(2), planted(2), t
        real                :: err, moved, rmsd(2)
        integer             :: ldim(2), padded(2), grid(2), out(2), mic(2), nframes, fixed, i, j, iframe
        write(*,'(A)') 'test_round_trip_field'
        allocate(params, patched)
        call movie%new
        ldim    = movie%get_ldim()
        call movie%get_sizes(padded, grid, out, mic)
        nframes = movie%get_nframes()
        fixed   = movie%get_fixed_frame()
        ratio   = real(padded,dp)/real(grid,dp)
        ! the first to the last native sample, in the grid's pixels
        extent  = real(ldim-1,dp)/ratio
        params%hp           = 60.
        params%lpstart      = 8.
        params%lpstop       = 5.
        params%trs          = 8.
        params%scale_movies = movie%get_scale()
        params%wcrit_enum   = UNIFORM_CRIT
        params%mcconvention = 'simple'
        allocate(vals(grid(1),grid(2),nframes), weights(nframes))
        do iframe = 1,nframes
            call movie%frame(iframe, 0.2_dp, .false., ratio, vals(:,:,iframe))
        end do
        weights = 1./real(nframes)
        fname   = 'test_round_trip_field_shifts.eps'
        call patched%new(params, NPATCH, extent, real(1._dp/ratio))
        call patched%set_fitshifts(.true.)
        call patched%set_frameweights(weights)
        call patched%set_fixed_frame(fixed)
        call patched%set_interp_fixed_frame(fixed)
        call patched%set_bfactor(-1.)
        call patched%correct(60., real(ratio), vals, fname, rnd_scope_key(20261230_8, RND_PROG_MOTION, RND_PASS_PATCH, 11))
        call patched%get_poly_coeffs(p)
        rmsd  = patched%get_polyfit_rmsd()
        ! the frames hold a padded margin beyond the native field's last sample: no patch reaches into it
        call assert_true(all(padded > ldim) .and. all(real(grid,dp) > extent + 2._dp), 'the frames are wider than the native field on both axes')
        call patched%get_poly4star(polyn, patch_shifts, centers, lims)
        ! by hand: 361 native pixels are 267.4 of the grid's along x, 237 are 177.75 along y
        call assert_true(minval(lims(:,:,1,1)) == 1 .and. maxval(lims(:,:,1,2)) == 268 .and. &
            &minval(lims(:,:,2,1)) == 1 .and. maxval(lims(:,:,2,2)) == 178, &
            &'the patches are laid from the field''s first sample to its last and take none of the margin')
        err   = 0.
        moved = 0.
        do iframe = 1,nframes
            t = real(iframe - fixed,dp)
            do j = 1,4
                do i = 1,5
                    ! From a fifth to four fifths of the field, which the patches' centres span: nearer the border
                    ! the model of 3 x 3 patches is an extrapolation, which this case does not judge
                    place    = 1._dp + (0.2_dp + 0.6_dp*real([i-1,j-1],dp)/[4._dp,3._dp])*real(ldim-1,dp)
                    work     = 1._dp + (place - 1._dp)/ratio
                    found(1) = real(apply_patch_poly(p(1:18),  pix2polycoords(work(1), extent(1)), pix2polycoords(work(2), extent(2)), t),dp)
                    found(2) = real(apply_patch_poly(p(19:36), pix2polycoords(work(1), extent(1)), pix2polycoords(work(2), extent(2)), t),dp)
                    planted  = movie%local(place(1), place(2), iframe)/ratio
                    err      = max(err, real(maxval(abs(found - planted))))
                    moved    = max(moved, real(maxval(abs(planted))))
                end do
            end do
        end do
        call assert_true(moved > 1., 'the planted field moves the scene by more than a pixel of the grid')
        call assert_real(0., err, TOL_FIELD, 'the fitted model gives the planted local motion on pixels that are not square')
        call assert_true(all(rmsd < 0.5), 'and fits the patches'' shifts closely')
        call patched%kill
        call movie%kill
        call del_file('test_round_trip_field_shifts.eps')
        call del_file('test_round_trip_field_shifts.pdf')
    end subroutine test_round_trip_field

end module simple_motion_patched_tester
