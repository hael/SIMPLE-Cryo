!@descr: the kernels of the movie aligner: procedures on rows of Fourier components and on correlation maps, and the lists of a band's components
! Each takes arrays and scalars only, a row or a map at a time, so that the same arithmetic can be given to a
! device in batches. The aligner calls them in loops over the rows of a batch.
submodule (simple_motion_align_batch) simple_motion_align_batch_kernels
use simple_math,    only: parabolic_peak_offset
use simple_math_ft, only: csq_fast
implicit none

contains

    ! every component (h,k) with 0 <= h <= hmax and |k| <= kmax but the origin, in a band's order: the line
    ! h = 0 first, then k from 0 up and from -kmax up, as a half spectrum's second index runs, h rising within
    module subroutine all_components( hmax, kmax, hk )
        integer,              intent(in)  :: hmax, kmax
        integer, allocatable, intent(out) :: hk(:,:)
        integer :: pass, kk, k, h, n
        allocate(hk(2,(hmax+1)*(2*kmax+1)-1))
        n = 0
        do pass = 1,2
            do kk = 0,2*kmax
                k = kk
                if( kk > kmax ) k = kk - 2*kmax - 1
                if( pass == 1 )then
                    if( k == 0 ) cycle
                    n       = n + 1
                    hk(:,n) = [0,k]
                else
                    do h = 1,hmax
                        n       = n + 1
                        hk(:,n) = [h,k]
                    end do
                endif
            end do
        end do
    end subroutine all_components

    ! the band of the components of hk that keep is true for, hk being in a band's order
    module subroutine make_band( hk, keep, band )
        integer,         intent(in)  :: hk(:,:)
        logical,         intent(in)  :: keep(:)
        type(band_list), intent(out) :: band
        integer :: i, n
        band%ncomp = count(keep)
        band%nh0   = count(keep .and. hk(1,:) == 0)
        allocate(band%hk(2,band%ncomp), band%runs(4,band%ncomp - band%nh0))
        band%hk(1,:) = pack(hk(1,:), keep)
        band%hk(2,:) = pack(hk(2,:), keep)
        if( band%ncomp == 0 ) return
        band%hmax = maxval(band%hk(1,:))
        band%kmax = maxval(abs(band%hk(2,:)))
        n = 0
        do i = band%nh0+1,band%ncomp
            if( i > band%nh0+1 )then
                if( band%hk(2,i) == band%hk(2,i-1) .and. band%hk(1,i) == band%hk(1,i-1)+1 )then
                    band%runs(4,n) = band%runs(4,n) + 1
                    cycle
                endif
            endif
            n              = n + 1
            band%runs(:,n) = [band%hk(2,i), i, band%hk(1,i), 1]
        end do
        band%runs = band%runs(:,:n)
    end subroutine make_band

    ! A row with its content moved by -shvec pixels: each component times exp(i (h, k).(shvec*shconst)), shconst
    ! being 2 pi over the grid's size
    pure module subroutine shift_row( nh0, hk, runs, hmax, kmax, shconst, shvec, row, row_sh )
        integer, intent(in)  :: nh0, hk(:,:), runs(:,:), hmax, kmax
        real,    intent(in)  :: shconst(2), shvec(2)
        complex, intent(in)  :: row(:)
        complex, intent(out) :: row_sh(:)
        real(dp) :: hcos(0:hmax), hsin(0:hmax), kcos(-kmax:kmax), ksin(-kmax:kmax), sh(2), arg, ck, sk
        integer  :: h, k, i, irun, first, h0
        sh = real(shvec * shconst,dp)
        do h = 0,hmax
            arg     = real(h,dp)*sh(1)
            hcos(h) = dcos(arg)
            hsin(h) = dsin(arg)
        end do
        do k = -kmax,kmax
            arg     = real(k,dp)*sh(2)
            kcos(k) = dcos(arg)
            ksin(k) = dsin(arg)
        end do
        do i = 1,nh0
            ck = kcos(hk(2,i))
            sk = ksin(hk(2,i))
            row_sh(i) = row(i) * cmplx(ck*hcos(0)-sk*hsin(0), ck*hsin(0)+sk*hcos(0),sp)
        end do
        do irun = 1,size(runs,2)
            ck    = kcos(runs(1,irun))
            sk    = ksin(runs(1,irun))
            first = runs(2,irun)
            h0    = runs(3,irun)
            do i = 0,runs(4,irun)-1
                row_sh(first+i) = row(first+i) * cmplx(ck*hcos(h0+i)-sk*hsin(h0+i), ck*hsin(h0+i)+sk*hcos(h0+i),sp)
            end do
        end do
    end subroutine shift_row

    ! The half spectrum of the correlation map of a shifted row with its patch's reference less the row itself
    ! (ref is the weighted sum of the patch's rows, fw the row's weight in it), and the two weighted energies that
    ! normalise the map: of the row and of that reference. Components of h = 0 count once, the others twice
    pure module subroutine row_corr_spectrum( nh0, runs, kmap, w, fw, ref, row_sh, cmap, sqsum_row, sqsum_ref )
        integer, intent(in)  :: nh0, runs(:,:), kmap(:)
        real,    intent(in)  :: w(:), fw
        complex, intent(in)  :: ref(:), row_sh(:)
        complex, intent(out) :: cmap(:,:)
        real,    intent(out) :: sqsum_row, sqsum_ref
        real    :: s
        integer :: i, irun, first, h0, k
        sqsum_row = 0.
        do i = 1,nh0
            sqsum_row = sqsum_row + w(i) * csq_fast(row_sh(i))
        end do
        s = 0.
        do i = nh0+1,size(w)
            s = s + w(i) * csq_fast(row_sh(i))
        end do
        sqsum_row = sqsum_row + 2.0 * s
        sqsum_ref = 0.
        do i = 1,nh0
            sqsum_ref = sqsum_ref + w(i) * csq_fast(ref(i) - fw * row_sh(i))
        end do
        s = 0.
        do i = nh0+1,size(w)
            s = s + w(i) * csq_fast(ref(i) - fw * row_sh(i))
        end do
        sqsum_ref = sqsum_ref + 2.0 * s
        cmap = cmplx(0.,0.)
        do i = 1,nh0
            cmap(1,kmap(i)) = w(i) * (ref(i) - fw * row_sh(i)) * conjg(row_sh(i))
        end do
        do irun = 1,size(runs,2)
            first = runs(2,irun)
            h0    = runs(3,irun)
            k     = kmap(first)
            do i = 0,runs(4,irun)-1
                cmap(h0+i+1,k) = w(first+i) * (ref(first+i) - fw * row_sh(first+i)) * conjg(row_sh(first+i))
            end do
        end do
    end subroutine row_corr_spectrum

    ! The largest value of a correlation map within trs pixels of its origin (the first pixel; the indices wrap),
    ! and where it is: the offset in pixels, moved along each axis to the top of the parabola through the peak
    ! and its two neighbours when both are lower
    pure module subroutine map_peak( rmap, trs, peak, dshift )
        real,     intent(in)  :: rmap(:,:)
        integer,  intent(in)  :: trs(2)
        real,     intent(out) :: peak
        real(dp), intent(out) :: dshift(2)
        real(dp) :: alpha, beta, gamma
        real     :: window(-trs(1):trs(1),-trs(2):trs(2))
        integer  :: pos(2), i, j, nx, ny
        nx = size(rmap,1)
        ny = size(rmap,2)
        do j = -trs(2),trs(2)
            do i = -trs(1),trs(1)
                window(i,j) = rmap(modulo(i,nx)+1, modulo(j,ny)+1)
            end do
        end do
        pos    = maxloc(window) - trs - 1
        peak   = maxval(window)
        dshift = real(pos,dp)
        beta   = real(window(pos(1),pos(2)),dp)
        if( nx > 2 )then
            alpha = real(rmap(modulo(pos(1)-1,nx)+1, modulo(pos(2),ny)+1),dp)
            gamma = real(rmap(modulo(pos(1)+1,nx)+1, modulo(pos(2),ny)+1),dp)
            if( alpha<beta .and. gamma<beta ) dshift(1) = dshift(1) + parabolic_peak_offset(alpha, beta, gamma)
        endif
        if( ny > 2 )then
            alpha = real(rmap(modulo(pos(1),nx)+1, modulo(pos(2)-1,ny)+1),dp)
            gamma = real(rmap(modulo(pos(1),nx)+1, modulo(pos(2)+1,ny)+1),dp)
            if( alpha<beta .and. gamma<beta ) dshift(2) = dshift(2) + parabolic_peak_offset(alpha, beta, gamma)
        endif
    end subroutine map_peak

    ! The energies that normalise a row's correlation with its patch's reference less the row itself: of the
    ! shifted row and of that reference, components of h = 0 counted once and the others twice
    pure module subroutine row_energies( nh0, fw, ref, row_sh, e_row, e_ref )
        integer,  intent(in)  :: nh0
        real,     intent(in)  :: fw
        complex,  intent(in)  :: ref(:), row_sh(:)
        real(dp), intent(out) :: e_row, e_ref
        complex(dp) :: a, b
        real(dp)    :: s_row, s_ref
        integer     :: i
        e_row = 0._dp
        e_ref = 0._dp
        do i = 1,nh0
            a     = cmplx(row_sh(i),kind=dp)
            b     = cmplx(ref(i),kind=dp) - real(fw,dp)*a
            e_row = e_row + real(a*conjg(a),dp)
            e_ref = e_ref + real(b*conjg(b),dp)
        end do
        s_row = 0._dp
        s_ref = 0._dp
        do i = nh0+1,size(ref)
            a     = cmplx(row_sh(i),kind=dp)
            b     = cmplx(ref(i),kind=dp) - real(fw,dp)*a
            s_row = s_row + real(a*conjg(a),dp)
            s_ref = s_ref + real(b*conjg(b),dp)
        end do
        e_row = e_row + 2._dp*s_row
        e_ref = e_ref + 2._dp*s_ref
    end subroutine row_energies

    ! The sums over the band from which a row's correlation with its reference follows at one more shift of v
    ! pixels, with its first and second derivatives. With T = (ref - fw*row) conjg(row), t = (h,k)*shconst and
    ! z = T exp(i t.v), counted once at h = 0 and twice beyond: s(1) the sum of Re z, s(2:3) of t Im z, s(4:6) of
    ! Re z times t1 t1, t1 t2 and t2 t2. The correlation is s(1) over the row's normaliser; the row moves by -v
    pure module subroutine row_shift_terms( nh0, hk, runs, hmax, kmax, shconst, fw, ref, row_sh, v, s )
        integer,  intent(in)  :: nh0, hk(:,:), runs(:,:), hmax, kmax
        real,     intent(in)  :: shconst(2), fw
        complex,  intent(in)  :: ref(:), row_sh(:)
        real(dp), intent(in)  :: v(2)
        real(dp), intent(out) :: s(6)
        complex(dp) :: a, z
        real(dp)    :: hcos(0:hmax), hsin(0:hmax), th(0:hmax), kcos(-kmax:kmax), ksin(-kmax:kmax)
        real(dp)    :: arg, ck, sk, tk, sr, sq, sqh, srh, srhh, w
        integer     :: h, k, i, irun, first, h0
        w = real(fw,dp)
        do h = 0,hmax
            th(h)   = real(h,dp)*real(shconst(1),dp)
            arg     = th(h)*v(1)
            hcos(h) = cos(arg)
            hsin(h) = sin(arg)
        end do
        do k = -kmax,kmax
            arg     = real(k,dp)*real(shconst(2),dp)*v(2)
            kcos(k) = cos(arg)
            ksin(k) = sin(arg)
        end do
        s = 0._dp
        do i = 1,nh0
            k    = hk(2,i)
            tk   = real(k,dp)*real(shconst(2),dp)
            a    = cmplx(row_sh(i),kind=dp)
            z    = (cmplx(ref(i),kind=dp) - w*a) * conjg(a) * cmplx(kcos(k), ksin(k), dp)
            s(1) = s(1) + real(z,dp)
            s(3) = s(3) + aimag(z)*tk
            s(6) = s(6) + real(z,dp)*tk*tk
        end do
        do irun = 1,size(runs,2)
            k     = runs(1,irun)
            first = runs(2,irun)
            h0    = runs(3,irun)
            ck    = kcos(k)
            sk    = ksin(k)
            tk    = real(k,dp)*real(shconst(2),dp)
            sr    = 0._dp
            sq    = 0._dp
            sqh   = 0._dp
            srh   = 0._dp
            srhh  = 0._dp
            do i = 0,runs(4,irun)-1
                a    = cmplx(row_sh(first+i),kind=dp)
                z    = (cmplx(ref(first+i),kind=dp) - w*a) * conjg(a) * &
                    &cmplx(ck*hcos(h0+i)-sk*hsin(h0+i), ck*hsin(h0+i)+sk*hcos(h0+i), dp)
                sr   = sr   + real(z,dp)
                sq   = sq   + aimag(z)
                sqh  = sqh  + aimag(z)*th(h0+i)
                srh  = srh  + real(z,dp)*th(h0+i)
                srhh = srhh + real(z,dp)*th(h0+i)*th(h0+i)
            end do
            s(1) = s(1) + 2._dp*sr
            s(2) = s(2) + 2._dp*sqh
            s(3) = s(3) + 2._dp*sq*tk
            s(4) = s(4) + 2._dp*srhh
            s(5) = s(5) + 2._dp*srh*tk
            s(6) = s(6) + 2._dp*sr*tk*tk
        end do
    end subroutine row_shift_terms

    ! The sums of |T| times t1 t1, t1 t2 and t2 t2 over the band, T and t as in row_shift_terms: over the row's
    ! normaliser they bound the Hessian of minus the correlation from above at every shift
    pure module subroutine row_major_curv( nh0, hk, runs, shconst, fw, ref, row_sh, c )
        integer,  intent(in)  :: nh0, hk(:,:), runs(:,:)
        real,     intent(in)  :: shconst(2), fw
        complex,  intent(in)  :: ref(:), row_sh(:)
        real(dp), intent(out) :: c(3)
        complex(dp) :: a
        real(dp)    :: tk, th, absval, w
        integer     :: i, irun, first, h0
        w = real(fw,dp)
        c = 0._dp
        do i = 1,nh0
            tk   = real(hk(2,i),dp)*real(shconst(2),dp)
            a    = cmplx(row_sh(i),kind=dp)
            c(3) = c(3) + abs((cmplx(ref(i),kind=dp) - w*a) * conjg(a))*tk*tk
        end do
        do irun = 1,size(runs,2)
            first = runs(2,irun)
            h0    = runs(3,irun)
            tk    = real(runs(1,irun),dp)*real(shconst(2),dp)
            do i = 0,runs(4,irun)-1
                th     = real(h0+i,dp)*real(shconst(1),dp)
                a      = cmplx(row_sh(first+i),kind=dp)
                absval = 2._dp*abs((cmplx(ref(first+i),kind=dp) - w*a) * conjg(a))
                c(1)   = c(1) + absval*th*th
                c(2)   = c(2) + absval*th*tk
                c(3)   = c(3) + absval*tk*tk
            end do
        end do
    end subroutine row_major_curv

end submodule simple_motion_align_batch_kernels
