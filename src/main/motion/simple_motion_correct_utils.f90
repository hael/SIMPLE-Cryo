!@descr: utility functions for motion correction
module simple_motion_correct_utils
use simple_core_module_api
use simple_image,       only: image
use simple_eer_factory, only: eer_decoder
implicit none

public :: correct_gain, flip_gain, calc_eer_fraction, pix2polycoords, patch_poly, apply_patch_poly, fit_patch_poly
public :: eer_scale_movie_convention, motion_align_weights, motion_align_row_weights, shifts_rmsd
private
#include "simple_local_flags.inc"

contains

    ! Return decoded EER sampling and dimensions from physical input values.
    ! Mode 1 leaves both unchanged; mode 2 doubles X/Y and halves sampling.
    subroutine eer_scale_movie_convention( smpd, ldim, eer_upsampling, smpd_out, ldim_out )
        real,    intent(in)  :: smpd
        integer, intent(in)  :: ldim(2), eer_upsampling
        real,    intent(out) :: smpd_out
        integer, intent(out) :: ldim_out(2)
        if( any(ldim < 1) .or. smpd <= 0. ) THROW_HARD('Invalid movie dimensions or sampling!')
        select case(eer_upsampling)
            case(1)
                ldim_out = ldim
                smpd_out = smpd
            case(2)
                ldim_out = 2 * ldim
                smpd_out = smpd / 2.
            case DEFAULT
                THROW_HARD('Unsupported EER up-sampling: '//int2str(eer_upsampling))
        end select
    end subroutine eer_scale_movie_convention

    ! A one-based position as the polynomial's coordinate, from -0.5 at the first native sample to 0.5 at the last.
    ! extent is the distance between those two in the pixels the position is given in: the native size less one
    ! for a native position, and that times a grid's size over the padded size for a position on that grid
    pure real(dp) function pix2polycoords( pixel_coord, extent )
        real(dp), intent(in) :: pixel_coord, extent
        pix2polycoords = (pixel_coord-1.d0) / extent - 0.5d0
    end function pix2polycoords

    ! Polynomial basis for the 18-parameter local-motion model
    pure function patch_poly( p, n ) result( res )
        real(dp), intent(in) :: p(:)
        integer,  intent(in) :: n
        real(dp) :: res(n)
        real(dp) :: x, y, t
        x = p(1)
        y = p(2)
        t = p(3)
        res(    1) = t
        res(    2) = t**2
        res(    3) = t**3
        res( 4: 6) = x * res( 1: 3) ! x   * {t,t^2,t^3}
        res( 7: 9) = x * res( 4: 6) ! x^2 * {t,t^2,t^3}
        res(10:12) = y * res( 1: 3) ! y   * {t,t^2,t^3}
        res(13:15) = y * res(10:12) ! y^2 * {t,t^2,t^3}
        res(16:18) = y * res( 4: 6) ! x*y * {t,t^2,t^3}
    end function patch_poly

    ! Evaluates the 18-parameter local-motion polynomial
    pure function apply_patch_poly( c, x, y, t ) result( res_sp )
        real(dp), intent(in) :: c(18), x, y, t
        real(sp) :: res_sp
        real(dp) :: res
        real(dp) :: x2, y2, xy, t2, t3
        x2 = x * x
        y2 = y * y
        xy = x * y
        t2 = t * t
        t3 = t2 * t
        res =       c( 1) * t      + c( 2) * t2      + c( 3) * t3
        res = res + c( 4) * t * x  + c( 5) * t2 * x  + c( 6) * t3 * x
        res = res + c( 7) * t * x2 + c( 8) * t2 * x2 + c( 9) * t3 * x2
        res = res + c(10) * t * y  + c(11) * t2 * y  + c(12) * t3 * y
        res = res + c(13) * t * y2 + c(14) * t2 * y2 + c(15) * t3 * y2
        res = res + c(16) * t * xy + c(17) * t2 * xy + c(18) * t3 * xy
        res_sp = real(res)
    end function apply_patch_poly

    ! The local-motion polynomial of the patches' measured shifts (frame, axis, patch), the patches at the
    ! normalized coordinates x and y, time counted from ref_frame, where the polynomial is zero. A patch's shifts
    ! are known up to a constant, so each patch has a free offset: no single frame's error moves its track.
    ! The shifts, the polynomial and rmsd are in the caller's pixels, which need not be square. A shift is left out
    ! by its distance from the fit in movie pixels, movie_per_pixel(axis) of which make a pixel of the shifts: the
    ! fit on a grid of the correction then leaves out the shifts that the fit of the saved model leaves out.
    subroutine fit_patch_poly( x, y, ref_frame, shifts, movie_per_pixel, coeffs, rmsd )
        use simple_linalg, only: svbksb
        real(dp), intent(in)  :: x(:), y(:)
        integer,  intent(in)  :: ref_frame
        real,     intent(in)  :: shifts(:,:,:), movie_per_pixel(2)
        real(dp), intent(out) :: coeffs(18,2)
        real,     intent(out) :: rmsd(2) ! over all shifts, the rejected ones included
        integer,  parameter :: MAXITS      = 20         ! rounds of rejection
        real(dp), parameter :: NSIGMAS_REJ = 4._dp      ! a shift further than this from the fit is left out
        real(dp), parameter :: SIGMA_MIN   = 1.e-2_dp   ! in movie pixels: shifts that fit closer than this are all kept
        real(dp), parameter :: MEDIAN2D    = 1.17741_dp ! median length of a 2D normal vector over its sigma
        real(dp), parameter :: SVTOL       = 1.e-10_dp
        real(dp) :: t(3,size(shifts,1)), spatial(6,size(x)), res(size(shifts,1),2,size(x)), dist(size(shifts,1),size(x))
        real(dp) :: amat(18,18), rhs(18,2), scales(18), v(18,18), w(18), step(18), tscale
        integer  :: iter, istep, iframe, ip, axis, nframes, npatches
        logical  :: keep(size(shifts,1),size(x)), keep_prev(size(shifts,1),size(x))
        nframes  = size(shifts,1)
        npatches = size(x)
        ! the time in units of the movie's length keeps the three powers of one size
        tscale   = real(nframes,dp)
        do iframe = 1,nframes
            t(1,iframe) = real(iframe-ref_frame,dp) / tscale
        enddo
        t(2,:) = t(1,:)**2
        t(3,:) = t(1,:)**3
        do ip = 1,npatches
            spatial(:,ip) = [1._dp, x(ip), x(ip)**2, y(ip), y(ip)**2, x(ip)*y(ip)]
        enddo
        keep = .true.
        do iter = 1,MAXITS
            call normal_matrix
            ! two steps: the second takes out the rounding error of the first
            coeffs = 0._dp
            do istep = 1,2
                call residuals
                call right_sides
                do axis = 1,2
                    call svbksb(amat, w, v, rhs(:,axis)*scales, step)
                    coeffs(:,axis) = coeffs(:,axis) + step*scales
                enddo
            enddo
            call residuals
            dist      = sqrt((movie_per_pixel(1)*res(:,1,:))**2 + (movie_per_pixel(2)*res(:,2,:))**2)
            keep_prev = keep
            keep      = dist <= NSIGMAS_REJ * max(SIGMA_MIN, median(reshape(dist, [nframes*npatches])) / MEDIAN2D)
            if( all(keep .eqv. keep_prev) ) exit
        enddo
        rmsd(1) = real(sqrt(sum(res(:,1,:)**2) / real(nframes*npatches,dp)))
        rmsd(2) = real(sqrt(sum(res(:,2,:)**2) / real(nframes*npatches,dp)))
        ! back to time in frames
        do iter = 1,16,3
            coeffs(iter,  :) = coeffs(iter,  :) / tscale
            coeffs(iter+1,:) = coeffs(iter+1,:) / tscale**2
            coeffs(iter+2,:) = coeffs(iter+2,:) / tscale**3
        enddo

    contains

        ! The least-squares matrix of the kept shifts, a patch's offset taken out by centring its times. The basis
        ! is a product of space and time, so a patch adds a 3 x 3 matrix times its spatial terms' products.
        subroutine normal_matrix
            real(dp) :: tc(3,nframes), m(3,3)
            integer  :: i, j, k
            amat = 0._dp
            do ip = 1,npatches
                tc = centred_times(ip)
                do i = 1,3
                    do j = 1,3
                        m(i,j) = sum(tc(i,:)*tc(j,:), mask=keep(:,ip))
                    enddo
                enddo
                do j = 1,6
                    do i = 1,6
                        amat(3*i-2:3*i,3*j-2:3*j) = amat(3*i-2:3*i,3*j-2:3*j) + spatial(i,ip)*spatial(j,ip)*m
                    enddo
                enddo
            enddo
            scales = 0._dp
            do k = 1,18
                if( amat(k,k) > 0._dp ) scales(k) = 1._dp / sqrt(amat(k,k))
            enddo
            do k = 1,18
                amat(:,k) = amat(:,k) * scales * scales(k)
            enddo
            call svdcmp(amat, w, v)
            ! terms the patches cannot tell apart, as on a grid of two patches
            where( w < SVTOL*maxval(w) ) w = 0._dp
        end subroutine normal_matrix

        subroutine right_sides
            real(dp) :: tc(3,nframes), b
            integer  :: i, j
            rhs = 0._dp
            do ip = 1,npatches
                tc = centred_times(ip)
                do axis = 1,2
                    do j = 1,3
                        b = sum(tc(j,:)*res(:,axis,ip), mask=keep(:,ip))
                        do i = 1,6
                            rhs(3*(i-1)+j,axis) = rhs(3*(i-1)+j,axis) + spatial(i,ip)*b
                        enddo
                    enddo
                enddo
            enddo
        end subroutine right_sides

        ! the shifts less the polynomial and the patches' offsets, the means over their kept frames
        subroutine residuals
            real(dp) :: ct(3)
            integer  :: j
            do ip = 1,npatches
                do axis = 1,2
                    do j = 1,3
                        ct(j) = sum(coeffs(j:15+j:3,axis)*spatial(:,ip))
                    enddo
                    res(:,axis,ip) = real(shifts(:,axis,ip),dp) - (ct(1)*t(1,:) + ct(2)*t(2,:) + ct(3)*t(3,:))
                    if( any(keep(:,ip)) )then
                        res(:,axis,ip) = res(:,axis,ip) - sum(res(:,axis,ip), mask=keep(:,ip)) / real(count(keep(:,ip)),dp)
                    else
                        res(:,axis,ip) = res(:,axis,ip) - sum(res(:,axis,ip)) / real(nframes,dp)
                    endif
                enddo
            enddo
        end subroutine residuals

        function centred_times( jp ) result( tc )
            integer, intent(in) :: jp
            real(dp) :: tc(3,nframes)
            integer  :: j
            do j = 1,3
                tc(j,:) = t(j,:) - sum(t(j,:), mask=keep(:,jp)) / real(max(1,count(keep(:,jp))),dp)
            enddo
        end function centred_times

    end subroutine fit_patch_poly

    ! gain correction, calculate image sum and identify outliers
    subroutine correct_gain( frames_here, gainref_fname, gainimg, eerdecoder, frames_range, flipgain )
        type(image),        allocatable, intent(inout) :: frames_here(:)
        class(string),                   intent(in)    :: gainref_fname
        class(image),                    intent(inout) :: gainimg
        class(eer_decoder), optional,    intent(in)    :: eerdecoder
        integer,            optional,    intent(in)    :: frames_range(2)
        character(len=*),   optional,    intent(in)    :: flipgain
        integer :: ldim_here(3), ldim_gain(3), iframe, ifoo, nframes_here, from, to
        write(logfhandle,'(a)') '>>> PERFORMING GAIN CORRECTION'
        nframes_here = size(frames_here)
        if( present(frames_range) )then
            from = frames_range(1)
            to   = frames_range(2)
        else
            from = 1
            to   = nframes_here
        endif
        if( to > nframes_here ) THROW_HARD('Invalid frame range 1; correct_gain')
        if( (from < 1) .or. (from > to) ) THROW_HARD('Invalid frame range 2; correct_gain')
        if( present(eerdecoder) )then
            call eerdecoder%prep_gainref(gainref_fname, gainimg)
        else
            if( fname2format(gainref_fname)=='L' )then
                THROW_HARD('''.gain'' files only for use with EER movies! correct_gain')
            endif
            ldim_here = frames_here(from)%get_ldim()
            call find_ldim_nptcls(gainref_fname,ldim_gain,ifoo)
            if( ldim_gain(1).ne.ldim_here(1) .or. ldim_gain(2).ne.ldim_here(2) )then
                THROW_HARD('Inconsistent dimensions between movie frames & gain reference! correct_gain')
            endif
            call gainimg%new(ldim_gain, frames_here(from)%get_smpd())
            call gainimg%read(gainref_fname)
        endif
        ! Orient the loaded/prepared gain before applying it to any frame. Keep
        ! gainimg in this orientation so EER defect coordinates use the same axes.
        if( present(flipgain) )then
            write(logfhandle,'(a,a)') '>>> GAIN FLIPPING: ', trim(flipgain)
            if( trim(uppercase(flipgain)) /= 'NO' ) call gainimg%flip(flipgain)
        endif
        !$omp parallel do schedule(static) default(shared) private(iframe) proc_bind(close)
        do iframe = from,to
            call frames_here(iframe)%mul(gainimg)
        enddo
        !$omp end parallel do
    end subroutine correct_gain

    ! flips, writes gain reference & update command line
    subroutine flip_gain( cline, gainref_fname, mode )
        use simple_cmdline, only: cmdline
        class(cmdline),   intent(inout) :: cline
        class(string),    intent(inout) :: gainref_fname
        character(len=*), intent(in)    :: mode
        type(image)  :: gain
        type(string) :: new_fname, ext
        real         :: smpd
        integer      :: ldim(3), n
        if( .not.cline%defined('gainref') ) return
        if( .not.cline%defined('flipgain') ) return
        select case(trim(uppercase(mode)))
            case('NO')
                return
            case('X','Y','XY','YX')
                ! supported
            case DEFAULT
                THROW_HARD('UNSUPPORTED GAIN REFERENCE FLIPPING MODE: '//trim(mode))
        end select
        if( .not.file_exists(gainref_fname) )then
            THROW_HARD('Could not find gain reference: '//gainref_fname%to_char())
        endif
        call find_ldim_nptcls(gainref_fname, ldim, n)
        smpd = find_img_smpd(gainref_fname)
        ldim(3) = 1
        call gain%new(ldim, smpd, wthreads=.false.)
        call gain%read(gainref_fname)
        call gain%flip(mode)
        gainref_fname = basename(gainref_fname)
        ext           = fname2ext(gainref_fname)
        gainref_fname = get_fbody(gainref_fname, ext, separator=.true.)
        gainref_fname = './'//gainref_fname%to_char()//'_flip'//trim(uppercase(mode))//'.mrc'
        call gain%write(gainref_fname)
        new_fname     = simple_abspath(gainref_fname)
        gainref_fname = new_fname%to_char()
        call cline%set('gainref', gainref_fname%to_char())
        call gain%kill
        call new_fname%kill
        call ext%kill
    end subroutine flip_gain

    !  Utility to calculate the number fractions, # eer frames per fraction and adjusted total_dose
    !   while minimizing the number of leftover frames given total dose, total # of eer frames & a dose target
    subroutine calc_eer_fraction(n_eer_frames, fraction_dose_target, tot_dose, nfractions, eerfraction)
        integer, intent(in)    :: n_eer_frames
        real,    intent(in)    :: fraction_dose_target
        real,    intent(inout) :: tot_dose
        integer, intent(out)   :: nfractions, eerfraction
        real    :: dose_per_eer_frame
        integer :: ffloor, fceil, nffloor, nfceil
        ffloor  = floor(real(n_eer_frames) / (tot_dose / fraction_dose_target))
        fceil   = ffloor+1
        nffloor = floor(real(n_eer_frames) / real(ffloor))
        nfceil  = floor(real(n_eer_frames) / real(fceil))
        if( nffloor*ffloor > nfceil*fceil )then
            nfractions  = nffloor
            eerfraction = ffloor
        else
            nfractions  = nfceil
            eerfraction = fceil
        endif
        ! adjusting total dose
        dose_per_eer_frame = tot_dose / real(n_eer_frames)
        tot_dose           = dose_per_eer_frame * real(eerfraction) * real(nfractions)
    end subroutine calc_eer_fraction

    ! The alignment weights of the frame aligners on the Fourier grid of `reference` (frames of
    ! ldim at smpd): motion_align_row_weights of every component the grid holds
    subroutine motion_align_weights( reference, ldim, smpd, hp, lp, bfactor, weights )
        class(image), intent(in)    :: reference
        integer,      intent(in)    :: ldim(3)
        real,         intent(in)    :: smpd, hp, lp, bfactor
        real,         intent(inout) :: weights(:,:)
        integer, allocatable :: hk(:,:)
        real,    allocatable :: w(:)
        integer :: phys(3), nr_lims(3,2), h, k, i
        nr_lims = reference%loop_lims(2)
        allocate(hk(2,(nr_lims(1,2)-nr_lims(1,1)+1)*(nr_lims(2,2)-nr_lims(2,1)+1)))
        i = 0
        do k = nr_lims(2,1),nr_lims(2,2)
            do h = nr_lims(1,1),nr_lims(1,2)
                i       = i + 1
                hk(:,i) = [h,k]
            end do
        end do
        allocate(w(size(hk,2)))
        call motion_align_row_weights(ldim(1:2), smpd, real(ldim(1:2))*smpd, hp, lp, bfactor, minval(nr_lims(1:2,2)), hk, w)
        weights = 0.
        do i = 1,size(hk,2)
            phys = reference%comp_addr_phys(hk(1,i),hk(2,i),0)
            weights(phys(1),phys(2)) = w(i)
        end do
    end subroutine motion_align_weights

    ! The alignment weights of components hk ((h,k), one a column) of frames of ldim: the squared B-factor weight at
    ! the frequency h and k give over their sides in A (lengths), times the squared band-pass from hp to lp, a circle
    ! of indices counted at smpd on the shorter axis with 3-index cosine edges; top bounds the low-pass edge's start
    subroutine motion_align_row_weights( ldim, smpd, lengths, hp, lp, bfactor, top, hk, weights )
        integer, intent(in)  :: ldim(2), top, hk(:,:)
        real,    intent(in)  :: smpd, lengths(2), hp, lp, bfactor
        real,    intent(out) :: weights(:)
        integer, parameter :: BPWIDTH = 3
        real    :: w, bfacw, rsh, rhplim, rlplim, width, spafreqsq,spafreqh,spafreqk
        integer :: bphplimsq,hplimsq,bplplimsq,lplimsq, shsq, h,k, hplim,lplim, i
        width     = real(BPWIDTH)
        hplim     = max(1,calc_fourier_index(hp,minval(ldim),smpd))
        rhplim    = real(hplim)
        hplimsq   = hplim*hplim
        bphplimsq = max(0,hplim+BPWIDTH)**2
        lplim     = calc_fourier_index(lp,minval(ldim),smpd)
        rlplim    = real(lplim)
        lplimsq   = lplim*lplim
        bplplimsq = min(top,lplim-BPWIDTH)**2
        !$omp parallel do schedule(static) default(shared) proc_bind(close)&
        !$omp private(i,h,k,shsq,rsh,bfacw,w,spafreqsq,spafreqh,spafreqk)
        do i = 1,size(hk,2)
            weights(i) = 0.
            h    = hk(1,i)
            k    = hk(2,i)
            shsq = h*h+k*k
            if( shsq < hplimsq ) cycle
            if( shsq > lplimsq ) cycle
            if( shsq == 0 )      cycle
            ! B-factor weight
            spafreqh  = real(h) / lengths(1)
            spafreqk  = real(k) / lengths(2)
            spafreqsq = spafreqh*spafreqh + spafreqk*spafreqk
            bfacw     = max(0.,exp(-spafreqsq*bfactor/4.))
            ! filter weight
            w = 1.
            if( shsq < bphplimsq )then
                ! high-pass
                rsh = sqrt(real(shsq))
                w   = 0.5 * (1.-cos(PI*(rsh-rhplim)/width))
            else if( shsq > bplplimsq )then
                ! low_pass
                rsh = sqrt(real(shsq))
                w   = 0.5*(1.+cos(PI*(rsh-(rlplim-width))/width))
            endif
            weights(i) = bfacw*bfacw * w*w
        end do
        !$omp end parallel do
    end subroutine motion_align_row_weights

    ! root mean square over frames of the change between two shift tracks (frames x 2, pixels)
    pure real function shifts_rmsd( prev_shifts, shifts )
        real, intent(in) :: prev_shifts(:,:), shifts(:,:)
        integer :: iframe
        shifts_rmsd = 0.
        do iframe = 1,size(shifts,1)
            shifts_rmsd = shifts_rmsd + sum((shifts(iframe,:)-prev_shifts(iframe,:))**2.)
        enddo
        shifts_rmsd = sqrt(shifts_rmsd/real(size(shifts,1)))
    end function shifts_rmsd

end module simple_motion_correct_utils
