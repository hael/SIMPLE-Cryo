!@descr: unit tests of the segmentation cascade: its kernels against their definitions and a team of three against one
module simple_cascade_filter_tester
use simple_image,             only: image, icm2D_kernel, median2D_kernel
use simple_cascade_filter,    only: cascade_filter
use simple_test_pick_fixture, only: nlmean2D_definition, icm2D_definition, median2D_definition, denoise_definition
use simple_test_utils,        only: assert_true, set_fixed_seed
implicit none
private
public :: run_all_cascade_filter_tests

contains

    subroutine run_all_cascade_filter_tests()
        write(*,'(A)') '**** running all cascade_filter tests ****'
        call test_nlmean_kernel()
        call test_icm_kernel()
        call test_median_kernel()
        call test_cascade()
    end subroutine run_all_cascade_filter_tests

    ! The cascade on a micrograph of blobs: its denoising is its definition, step by step, within 1.e-5 of the range;
    ! the copy for viewing is the denoising alone, bit for bit; the filtered micrograph holds at most 256 values; a later
    ! micrograph is its steps through the image's methods, bit for bit, and so for a cascade made anew for another size
    subroutine test_cascade()
        integer, parameter :: NX = 120, NY = 100
        real,    parameter :: SMPD = 4.
        type(cascade_filter) :: cascade
        type(image)          :: mic, den, alone, expected
        real, allocatable :: x(:,:), r(:,:,:), rexp(:,:,:), vals(:)
        integer :: nvals, i
        write(*,'(A)') 'test_cascade'
        call structured_noise(NX, NY, 1., 20261241, x)
        call mic%new([NX,NY,1], SMPD)
        call mic%set_rmat(reshape(x, [NX,NY,1]), .false.)
        call alone%copy(mic)
        call expected%copy(mic)
        call denoise_definition(expected)
        call cascade%new([NX,NY])
        call cascade%denoise(alone)
        r    = alone%get_rmat()
        rexp = expected%get_rmat()
        call assert_true(maxval(abs(r - rexp)) <= 1.e-5 * maxval(abs(rexp)),&
            &'the denoising is its definition within 1.e-5 of the range')
        call den%new([NX,NY,1], SMPD)
        call cascade%apply(mic, den)
        call assert_true(all(den%get_rmat() == alone%get_rmat()), 'the copy for viewing is the denoising alone')
        r    = mic%get_rmat()
        vals = pack(r(:NX,:NY,1), .true.)
        nvals = 0
        do i = 1,size(vals)
            if( all(vals(:i-1) /= vals(i)) ) nvals = nvals + 1
            if( nvals > 256 ) exit
        enddo
        call assert_true(nvals <= 256, 'the filtered micrograph holds at most 256 values')
        call assert_true(steps_alike(NX, NY), 'a later micrograph is its steps through the image''s methods, bit for bit')
        call cascade%new([NX+24,NY+16])
        call assert_true(steps_alike(NX+24, NY+16), 'and so for the cascade made anew for a larger micrograph')
        call cascade%new([NX,NY])
        call assert_true(team_alike(), 'the cascade on a team of three is one thread''s, bit for bit')
        call cascade%kill
        call mic%kill
        call den%kill
        call alone%kill
        call expected%kill

    contains

        ! the cascade's filtering of the ramp and blobs at nx x ny against its steps through the image's methods: the
        ! denoising, non-local means with the method's defaults, ICM of weight 100 and the median of half-width 3
        logical function steps_alike( nx, ny )
            integer, intent(in) :: nx, ny
            type(image) :: img, steps, den
            real, allocatable :: xs(:,:)
            call structured_noise(nx, ny, 1., 20261243, xs)
            call img%new([nx,ny,1], SMPD)
            call img%set_rmat(reshape(xs, [nx,ny,1]), .false.)
            call steps%copy(img)
            call den%new([nx,ny,1], SMPD)
            call cascade%apply(img, den)
            call cascade%denoise(steps)
            call steps%NLmean2D
            call steps%ICM2D(100.)
            call steps%real_space_filter(3, 'median')
            steps_alike = all(img%get_rmat() == steps%get_rmat())
            call img%kill
            call steps%kill
            call den%kill
        end function steps_alike

        logical function team_alike()
            !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
            type(image) :: one, three, den_one, den_three
            integer     :: nthr_prev
            nthr_prev = 1
            !$ nthr_prev = omp_get_max_threads()
            call one%new([NX,NY,1], SMPD)
            call one%set_rmat(reshape(x, [NX,NY,1]), .false.)
            call three%copy(one)
            call den_one%new([NX,NY,1], SMPD)
            call den_three%new([NX,NY,1], SMPD)
            !$ call omp_set_num_threads(1)
            call cascade%apply(one, den_one)
            !$ call omp_set_num_threads(3)
            call cascade%apply(three, den_three)
            !$ call omp_set_num_threads(nthr_prev)
            team_alike = all(one%get_rmat() == three%get_rmat())
            if( team_alike ) team_alike = all(den_one%get_rmat() == den_three%get_rmat())
            call one%kill
            call three%kill
            call den_one%kill
            call den_three%kill
        end function team_alike

    end subroutine test_cascade

    ! Non-local means through the image's method against its definition (the weights summed in double), within a
    ! tolerance of the definition's largest magnitude: the default 3 x 3 patch in a 21 x 21 window, and a Gaussian 7 x 7
    ! patch in a 23 x 23 window; each on a team of three as on one thread, bit for bit, also at an odd width
    subroutine test_nlmean_kernel()
        integer, parameter   :: NX = 48, NY = 40, NX_ODD = 47, NY_ODD = 39
        real,    parameter   :: SIGMA = 0.5
        real,    parameter   :: TOL_UNIFORM = 1.75e-6, TOL_GAUSSIAN = 1.30e-6 ! of the definition's largest magnitude
        real,    allocatable :: x(:,:), x_odd(:,:), one(:,:), three(:,:)
        logical :: l_team
        write(*,'(A)') 'test_nlmean_kernel'
        call structured_noise(NX, NY, SIGMA, 20261238, x)
        call check_patch(3, 10, .false., TOL_UNIFORM, 'the default 3 x 3 patch')
        call check_patch(7, 11, .true., TOL_GAUSSIAN, 'a Gaussian 7 x 7 patch')
        call structured_noise(NX_ODD, NY_ODD, SIGMA, 20261242, x_odd)
        call filter_on_team(x_odd, 1, 3, 10, .false., one)
        call filter_on_team(x_odd, 3, 3, 10, .false., three)
        l_team = all(one == three)
        call filter_on_team(x_odd, 1, 7, 11, .true., one)
        call filter_on_team(x_odd, 3, 7, 11, .true., three)
        if( l_team ) l_team = all(one == three)
        call assert_true(l_team, 'both patches at an odd width: a team of three as one thread, bit for bit')

    contains

        subroutine check_patch( patch_size, search_radius, l_gaussian, tol, what )
            integer,          intent(in) :: patch_size, search_radius
            logical,          intent(in) :: l_gaussian
            real,             intent(in) :: tol
            character(len=*), intent(in) :: what
            real, allocatable :: one(:,:), three(:,:)
            real    :: pweights(patch_size,patch_size), expected(NX,NY)
            integer :: pr, a, b
            pr       = patch_size / 2
            pweights = 1.
            if( l_gaussian )then
                do b = -pr,pr
                    do a = -pr,pr
                        pweights(a+pr+1,b+pr+1) = exp(-0.5 * real(a**2 + b**2) / real(pr)**2)
                    enddo
                enddo
                pweights = pweights * real(patch_size**2) / sum(pweights)
            endif
            call nlmean2D_definition(x, SIGMA, search_radius, pweights, expected)
            call filter_on_team(x, 1, patch_size, search_radius, l_gaussian, one)
            call filter_on_team(x, 3, patch_size, search_radius, l_gaussian, three)
            call assert_true(maxval(abs(one - expected)) <= tol * maxval(abs(expected)),&
                &what//': non-local means is its definition')
            call assert_true(any(abs(one - x) > SIGMA), what//': non-local means changes the image')
            call assert_true(all(one == three), what//': on a team of three as on one thread, bit for bit')
        end subroutine check_patch

        subroutine filter_on_team( xin, nthr, patch_size, search_radius, l_gaussian, filt )
            !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
            real,              intent(in)  :: xin(:,:)
            integer,           intent(in)  :: nthr, patch_size, search_radius
            logical,           intent(in)  :: l_gaussian
            real, allocatable, intent(out) :: filt(:,:)
            type(image) :: img
            real, allocatable :: r(:,:,:)
            integer :: nthr_prev
            nthr_prev = 1
            !$ nthr_prev = omp_get_max_threads()
            !$ call omp_set_num_threads(nthr)
            call img%new([size(xin,1),size(xin,2),1], 1.)
            call img%set_rmat(reshape(xin, [size(xin,1),size(xin,2),1]), .false.)
            call img%NLmean2D(sdev_noise=SIGMA, patch_size=patch_size, search_radius=search_radius,&
                &gaussian_patch=l_gaussian)
            r    = img%get_rmat()
            filt = r(:,:,1)
            call img%kill
            !$ call omp_set_num_threads(nthr_prev)
        end subroutine filter_on_team

    end subroutine test_nlmean_kernel

    ! ICM's closed minimum, searched on the levels around it, is the search over every level bit for bit, at three
    ! weights of the neighbours, and on a team of three as on one thread
    subroutine test_icm_kernel()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        integer, parameter   :: NX = 96, NY = 80, NLEVELS = 256, NSWEEPS = 3
        real,    parameter   :: LAMBDAS(3) = [0.5, 100., 1.e4]
        real,    allocatable :: x(:,:), expected(:,:), got(:,:), three(:,:), prev(:,:)
        logical :: l_same, l_team
        integer :: il, nthr_prev
        write(*,'(A)') 'test_icm_kernel'
        call structured_noise(NX, NY, 30., 20261239, x)
        x = real(min(NLEVELS-1, max(0, nint(x + 127.))))
        allocate(prev(NX,NY))
        l_same = .true.
        l_team = .true.
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        do il = 1,size(LAMBDAS)
            expected = x
            call icm2D_definition(expected, LAMBDAS(il), NLEVELS, NSWEEPS)
            got = x
            !$ call omp_set_num_threads(1)
            call icm2D_kernel(got, LAMBDAS(il), NLEVELS, NSWEEPS, prev)
            three = x
            !$ call omp_set_num_threads(3)
            call icm2D_kernel(three, LAMBDAS(il), NLEVELS, NSWEEPS, prev)
            !$ call omp_set_num_threads(nthr_prev)
            l_same = l_same .and. all(got == expected)
            l_team = l_team .and. all(three == got)
        enddo
        call assert_true(l_same, 'ICM on the levels around the closed minimum is the search over every level')
        call assert_true(l_team, 'ICM on a team of three is one thread''s, bit for bit')
    end subroutine test_icm_kernel

    ! The median filter against its definition (the window sorted), with the image periodic at its border, for two
    ! windows, and on a team of three as on one thread
    subroutine test_median_kernel()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        integer, parameter   :: NX = 37, NY = 29
        real,    allocatable :: x(:,:)
        real    :: expected(NX,NY), got(NX,NY), three(NX,NY), win(49,3)
        logical :: l_same, l_team
        integer :: winsz, nthr_prev
        write(*,'(A)') 'test_median_kernel'
        call structured_noise(NX, NY, 1., 20261240, x)
        l_same = .true.
        l_team = .true.
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        do winsz = 1,3,2
            call median2D_definition(x, winsz, expected)
            !$ call omp_set_num_threads(1)
            call median2D_kernel(NX, NY, winsz, x, got, win)
            !$ call omp_set_num_threads(3)
            call median2D_kernel(NX, NY, winsz, x, three, win)
            !$ call omp_set_num_threads(nthr_prev)
            l_same = l_same .and. all(got == expected)
            l_team = l_team .and. all(three == got)
        enddo
        call assert_true(l_same, 'the median filter is its definition')
        call assert_true(l_team, 'the median filter on a team of three is one thread''s, bit for bit')
    end subroutine test_median_kernel

    ! a smooth ramp and two blobs under Gaussian noise of standard deviation sdev
    subroutine structured_noise( nx, ny, sdev, seed, x )
        integer,           intent(in)  :: nx, ny, seed
        real,              intent(in)  :: sdev
        real, allocatable, intent(out) :: x(:,:)
        type(image) :: noise
        real, allocatable :: r(:,:,:)
        integer :: i, j
        call set_fixed_seed(seed)
        call noise%new([nx,ny,1], 1., wthreads=.false.)
        call noise%gauran(0., sdev)
        r = noise%get_rmat()
        allocate(x(nx,ny))
        do j = 1,ny
            do i = 1,nx
                x(i,j) = r(i,j,1) + 0.02 * sdev * real(i + j) + 4. * sdev * exp(-real((i-nx/3)**2 + (j-ny/3)**2) / 30.)&
                    &- 3. * sdev * exp(-real((i-2*nx/3)**2 + (j-2*ny/3)**2) / 50.)
            enddo
        enddo
        call noise%kill
    end subroutine structured_noise

end module simple_cascade_filter_tester
