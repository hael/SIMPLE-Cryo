!@descr: planted micrographs for the pickers' tests and the plain definitions of the segmentation cascade's kernels
module simple_test_pick_fixture
use simple_defs,               only: dp
use simple_image,              only: image
use simple_test_image_fixture, only: draw_square
implicit none
private
public :: make_asymmetric_reference, plant_copies, plant_discs, count_matches
public :: nlmean2D_definition, icm2D_definition, median2D_definition, denoise_definition
public :: erode_definition, distance_filter_definition, ramp_definition

contains

    ! a reference without symmetry: a centred square of half side 7 pixels and one of half side 3 shifted by
    ! (11,-7) pixels, the overlap twice as bright, all scaled by 5
    subroutine make_asymmetric_reference( ref, box, smpd )
        class(image), intent(inout) :: ref
        integer,      intent(in)    :: box
        real,         intent(in)    :: smpd
        type(image) :: feature
        call ref%new([box, box, 1], smpd, wthreads=.false.)
        call draw_square(ref, 7)
        call feature%new([box, box, 1], smpd, wthreads=.false.)
        call draw_square(feature, 3)
        call feature%shift([11., -7., 0.])
        call ref%add(feature)
        call ref%mul(5.)
        call feature%kill
    end subroutine make_asymmetric_reference

    ! a micrograph of Gaussian noise (mean 0, standard deviation sdev) with ref added at each window corner
    ! (pixels, base 0)
    subroutine plant_copies( mic, box, smpd, sdev, ref, corners )
        class(image), intent(inout) :: mic
        integer,      intent(in)    :: box
        real,         intent(in)    :: smpd, sdev
        class(image), intent(inout) :: ref
        integer,      intent(in)    :: corners(:,:) ! (2, number of copies)
        integer :: i
        call mic%new([box, box, 1], smpd, wthreads=.false.)
        call mic%gauran(0., sdev)
        do i = 1, size(corners, 2)
            call mic%add_window(ref, corners(:, i))
        enddo
    end subroutine plant_copies

    ! a micrograph of Gaussian noise (mean 0, standard deviation sdev) with discs of value -contrast added: the
    ! pixels whose centres lie within diams/2 (A) of the disc's centre (pixels, base 0)
    subroutine plant_discs( mic, box, smpd, sdev, contrast, centres, diams )
        class(image), intent(inout) :: mic
        integer,      intent(in)    :: box
        real,         intent(in)    :: smpd, sdev, contrast
        real,         intent(in)    :: centres(:,:) ! (2, number of discs)
        real,         intent(in)    :: diams(:)
        real, allocatable :: rmat(:,:,:)
        integer :: i, x, y
        call mic%new([box, box, 1], smpd, wthreads=.false.)
        call mic%gauran(0., sdev)
        rmat = mic%get_rmat()
        do i = 1, size(diams)
            do y = 0, box - 1
                do x = 0, box - 1
                    if( norm2(real([x, y]) - centres(:, i)) * smpd <= diams(i) / 2. )then
                        rmat(x+1, y+1, 1) = rmat(x+1, y+1, 1) - contrast
                    endif
                enddo
            enddo
        enddo
        call mic%set_rmat(rmat, .false.)
    end subroutine plant_discs

    ! The number of planted points with an observed point within tol, each observed point used once. The planted
    ! points lie more than 2*tol apart, so an observed point is within tol of one planted point at most and taking
    ! the nearest free one gives the largest matching.
    integer function count_matches( observed, truth, tol ) result( nmatched )
        real, intent(in) :: observed(:,:), truth(:,:) ! (2, number of points)
        real, intent(in) :: tol
        logical :: used(size(observed, 2))
        real    :: dist, best
        integer :: i, j, jbest
        nmatched = 0
        used     = .false.
        do i = 1, size(truth, 2)
            jbest = 0
            best  = huge(best)
            do j = 1, size(observed, 2)
                if( used(j) ) cycle
                dist = norm2(observed(:, j) - truth(:, i))
                if( dist <= tol .and. dist < best )then
                    best  = dist
                    jbest = j
                endif
            enddo
            if( jbest > 0 )then
                used(jbest) = .true.
                nmatched    = nmatched + 1
            endif
        enddo
    end function count_matches

    ! Non-local means a pixel at a time, the weights summed in double: 3 x 3 patches, a 21 x 21 window, the border
    ! reflected; a candidate counts with patch means within 3*sqrt(18)*sigma/9 and its weight
    ! exp(-max(ssd - 18*sigma**2, 0)/(4*sigma)**2) at least 1.e-3; a pixel without weight keeps its value
    subroutine nlmean2D_definition( x, sigma, xfilt )
        real, intent(in)  :: x(:,:), sigma
        real, intent(out) :: xfilt(:,:)
        integer, parameter :: PR = 1, SR = 10
        real     :: pm, pmc, ssd, w, h_sq, mean_gate, noise_bias
        real(dp) :: wsum, xsum
        integer  :: nx, ny, m, n, i, j, a, b
        nx         = size(x,1)
        ny         = size(x,2)
        h_sq       = (4.*sigma)**2
        mean_gate  = 3. * sqrt(2.0 * 9.) * sigma / 9.
        noise_bias = 2. * sigma**2 * 9.
        do n = 1,ny
            do m = 1,nx
                pm   = patch_mean(m, n)
                wsum = 0._dp
                xsum = 0._dp
                do j = -SR,SR
                    !GCC$ novector
                    do i = -SR,SR
                        pmc = patch_mean(m+i, n+j)
                        if( abs(pm - pmc) > mean_gate ) cycle
                        ssd = 0.
                        do b = -PR,PR
                            do a = -PR,PR
                                ssd = ssd + (refl(m+a, n+b) - refl(m+i+a, n+j+b))**2
                            enddo
                        enddo
                        w = exp(-max(ssd - noise_bias, 0.) / h_sq)
                        if( w < 1.e-3 ) cycle
                        wsum = wsum + real(w,dp)
                        xsum = xsum + real(w,dp) * real(refl(m+i, n+j),dp)
                    enddo
                enddo
                if( wsum > 1.e-7_dp )then
                    xfilt(m,n) = real(xsum / wsum)
                else
                    xfilt(m,n) = x(m,n)
                endif
            enddo
        enddo

    contains

        real function refl( i, j )
            integer, intent(in) :: i, j
            refl = x(reflect(i, nx), reflect(j, ny))
        end function refl

        real function patch_mean( i, j )
            integer, intent(in) :: i, j
            integer :: a, b
            patch_mean = 0.
            do b = -PR,PR
                do a = -PR,PR
                    patch_mean = patch_mean + refl(i+a, j+b)
                enddo
            enddo
            patch_mean = patch_mean / 9.
        end function patch_mean

        integer function reflect( i, n )
            integer, intent(in) :: i, n
            reflect = i
            do while( reflect < 1 .or. reflect > n )
                if( reflect < 1 )then
                    reflect = 2 - reflect
                else
                    reflect = 2 * n - reflect
                endif
            enddo
        end function reflect

    end subroutine nlmean2D_definition

    ! Iterated conditional modes by their definition: nsweeps Jacobi sweeps, each pixel of the levels 0 to nlevels-1
    ! taking the first level of least energy (pix - x)**2/10 + lambda*sum over its neighbours (the image's border
    ! bounding them) of (y - x)**2, every level tried
    subroutine icm2D_definition( x, lambda, nlevels, nsweeps )
        real,    intent(inout) :: x(:,:)
        real,    intent(in)    :: lambda
        integer, intent(in)    :: nlevels, nsweeps
        real, allocatable :: prev(:,:)
        real    :: pix, y, sy, syy, rnsz, emin, energy, xk, diff
        integer :: isweep, m, n, mm, nn, k, nsz
        do isweep = 1,nsweeps
            prev = x
            do n = 1,size(x,2)
                do m = 1,size(x,1)
                    pix = prev(m,n)
                    sy  = 0.
                    syy = 0.
                    nsz = 0
                    do nn = max(1,n-1),min(size(x,2),n+1)
                        do mm = max(1,m-1),min(size(x,1),m+1)
                            if( mm == m .and. nn == n ) cycle
                            y   = prev(mm,nn)
                            sy  = sy  + y
                            syy = syy + y*y
                            nsz = nsz + 1
                        enddo
                    enddo
                    rnsz = real(nsz)
                    emin = (pix * pix) / 10. + lambda * syy
                    x(m,n) = 0.
                    do k = 1,nlevels-1
                        xk     = real(k)
                        diff   = pix - xk
                        energy = (diff * diff) / 10. + lambda * (syy + rnsz*xk*xk - 2.0*sy*xk)
                        if( emin > energy )then
                            emin   = energy
                            x(m,n) = xk
                        endif
                    enddo
                enddo
            enddo
        enddo
    end subroutine icm2D_definition

    ! The cascade's denoising by its definition, a step at a time: the zero level at the edges' average, what lies
    ! below it divided by 10, the low-pass at 15 A and the B-spline smoother of weight 7, each with its own transforms
    subroutine denoise_definition( mic )
        use simple_bspline_smoother, only: bspline_smoother
        class(image), intent(inout) :: mic
        type(bspline_smoother) :: bs
        call mic%zero_edgeavg
        call mic%div_below(0., 10.)
        call mic%bp(0., 15.)
        call bs%new
        call bs%smooth(mic, 7.)
        call bs%kill
    end subroutine denoise_definition

    ! Erosion of a 2D binary image by its definition, npass times: a foreground pixel with a background pixel among its
    ! eight neighbours inside the image becomes background
    subroutine erode_definition( bin, npass )
        integer, intent(inout) :: bin(:,:)
        integer, intent(in)    :: npass
        integer, allocatable :: prev(:,:)
        integer :: ipass, i, j, nx, ny
        nx = size(bin,1)
        ny = size(bin,2)
        do ipass = 1,npass
            prev = bin
            do j = 1,ny
                do i = 1,nx
                    if( prev(i,j) /= 1 ) cycle
                    if( any(prev(max(1,i-1):min(nx,i+1),max(1,j-1):min(ny,j+1)) < 1) ) bin(i,j) = 0
                enddo
            enddo
        enddo
    end subroutine erode_definition

    ! The median filter by its definition: the (2*winsz+1)**2 values around a pixel, the image taken as periodic,
    ! sorted, the middle one
    subroutine median2D_definition( x, winsz, xfilt )
        use simple_srch_sort_loc, only: hpsort
        real,    intent(in)  :: x(:,:)
        integer, intent(in)  :: winsz
        real,    intent(out) :: xfilt(:,:)
        real    :: win((2*winsz+1)**2)
        integer :: nx, ny, i, j, s, t, cnt
        nx = size(x,1)
        ny = size(x,2)
        do j = 1,ny
            do i = 1,nx
                cnt = 0
                do s = i-winsz,i+winsz
                    do t = j-winsz,j+winsz
                        cnt = cnt + 1
                        win(cnt) = x(modulo(s-1,nx)+1, modulo(t-1,ny)+1)
                    enddo
                enddo
                call hpsort(win)
                xfilt(i,j) = win((size(win)+1)/2)
            enddo
        enddo
    end subroutine median2D_definition

    ! The distance filter of reference picking by its definition: the candidates at pos (n,2) taken from the highest
    ! score down, each still selected one clears every other candidate within radius but the best of those
    subroutine distance_filter_definition( pos, scores, radius, selected )
        use simple_linalg,        only: euclid
        use simple_srch_sort_loc, only: hpsort
        integer, intent(in)  :: pos(:,:)
        real,    intent(in)  :: scores(:), radius
        logical, intent(out) :: selected(:)
        integer, allocatable :: order(:)
        real,    allocatable :: sorted(:)
        logical, allocatable :: mask(:)
        integer :: n, i, j, ibox, loc
        n        = size(scores)
        selected = .true.
        allocate(mask(n))
        order  = [(i, i = 1,n)]
        sorted = scores
        call hpsort(sorted, order)
        do i = n,1,-1
            ibox = order(i)
            if( .not. selected(ibox) ) cycle
            do j = 1,n
                mask(j) = euclid(real(pos(ibox,:)), real(pos(j,:))) <= radius
            enddo
            loc       = maxloc(scores, mask=mask, dim=1)
            mask(loc) = .false.
            where( mask ) selected = .false.
        enddo
    end subroutine distance_filter_definition

    ! The background ramp's subtraction by its definition, an image at a time: the least-squares plane fit to the
    ! background (msk .false.), its pixels packed in column order, subtracted from every pixel
    subroutine ramp_definition( x, msk )
        use simple_linalg, only: fit_lsq_plane
        real,    intent(inout) :: x(:,:)
        logical, intent(in)    :: msk(:,:)
        real, allocatable :: xyz(:,:)
        real    :: a, b, c, d
        integer :: cen(2), i, j, npix
        logical :: err
        npix = count(.not. msk)
        if( npix < 2 ) return
        allocate(xyz(npix,3))
        cen  = shape(x)/2 + 1
        npix = 0
        do j = 1,size(x,2)
            do i = 1,size(x,1)
                if( msk(i,j) ) cycle
                npix = npix + 1
                xyz(npix,:) = [real(i-cen(1)), real(j-cen(2)), x(i,j)]
            enddo
        enddo
        call fit_lsq_plane(npix, xyz, a, b, c, err)
        if( err ) return
        do j = 1,size(x,2)
            d = b*real(j-cen(2)) + c
            do i = 1,size(x,1)
                x(i,j) = x(i,j) - (d + a*real(i-cen(1)))
            enddo
        enddo
    end subroutine ramp_definition

end module simple_test_pick_fixture
