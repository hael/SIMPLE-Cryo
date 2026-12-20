!@descr: double-precision reference of the distributed refine3D master's steps (the model's cube, the half maps' FSC, cFAR and mask correction, the PCG operator's finalize, the NU filter's stages) on plain arrays
! Transforms are double-precision FFTW on whole complex cubes; a spectrum is SIMPLE's convention (the origin at the
! centre voxel, forward divided by the voxel count) and a half spectrum turned back to real space reads its h = 0 and
! Nyquist planes as the host's real transform does (their Hermitian part). Shell indices, cut-offs, label ladders and
! windows are the host's definitions; every sum, transform and comparison is in double precision.
module simple_test_master_ref_fixture
use, intrinsic :: iso_c_binding,   only: c_ptr, c_int, c_double_complex
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: dp, TINY, DPI, TWOPI
implicit none

public :: ref_spectrum, ref_real_from_half, ref_pad_cube, ref_fsc, ref_cfar, ref_phase_rand_fsc
public :: ref_rec_fold_rhs, ref_rec_deapod, ref_rec_density, ref_rec_khat, ref_rec_ml_prior
public :: ref_nu_taper, ref_nu_butterworth, ref_nu_candidate, ref_nu_sigma0, ref_nu_unary, ref_nu_smooth
public :: ref_nu_levels, ref_nu_beta, ref_nu_potts, ref_nu_compose
public :: rel_rms, rel_rms_c, max_abs_diff, ref_cube_rounding_bound
public :: REF_PLANT_NONE, REF_PLANT_CUBE_CENTRE, REF_PLANT_FSC_SHELL, REF_PLANT_PRECOND_HALF, REF_PLANT_POTTS_COLOUR
public :: REF_PLANT_COMPOSE_LABEL, REF_PLANT_TENT_WIDTH, REF_PLANT_PHASE_ONSET
private

! the planted errors the reference can carry: each must turn its comparison red
integer, parameter :: REF_PLANT_NONE          = 0
integer, parameter :: REF_PLANT_CUBE_CENTRE   = 1 ! the padded volume one voxel off centre
integer, parameter :: REF_PLANT_FSC_SHELL     = 2 ! a shell index off by one in the FSC
integer, parameter :: REF_PLANT_PRECOND_HALF  = 3 ! the preconditioner's floors from the shell before
integer, parameter :: REF_PLANT_POTTS_COLOUR  = 4 ! a Potts colour that holds two neighbours
integer, parameter :: REF_PLANT_COMPOSE_LABEL = 5 ! a label off by one in the composition
integer, parameter :: REF_PLANT_TENT_WIDTH    = 6 ! the tent's width off by one
integer, parameter :: REF_PLANT_PHASE_ONSET   = 7 ! phases randomized from the shell before the onset

! the host's constants of the steps (their definitions, not tunables of the reference)
real(dp), parameter :: NU_UNARY_CAP    = 1._dp / real(epsilon(1.), dp)
integer,  parameter :: NU_POTTS_MAXITS = 6
real(dp), parameter :: NU_TIE_EPS      = 1.e-6_dp
real(dp), parameter :: NU_BETA_FRAC    = 2._dp
real(dp), parameter :: NU_STEP_TOL     = 1._dp
real(dp), parameter :: PCG_FLOOR_FRAC  = 0.01_dp, PCG_SAMPLED_FRAC = 0.1_dp
integer,  parameter :: FFTW_FORWARD_ = -1, FFTW_BACKWARD_ = 1
integer,  parameter :: FFTW_ESTIMATE_ = 64

interface
    type(c_ptr) function fftw_plan_dft_3d_dp( n0, n1, n2, in, out, sign, flags ) bind(C, name='fftw_plan_dft_3d')
        import c_ptr, c_int, c_double_complex
        integer(c_int), value :: n0, n1, n2, sign, flags
        complex(c_double_complex), dimension(*), intent(inout) :: in, out
    end function fftw_plan_dft_3d_dp
    subroutine fftw_execute_dft_dp( p, in, out ) bind(C, name='fftw_execute_dft')
        import c_ptr, c_double_complex
        type(c_ptr), value :: p
        complex(c_double_complex), dimension(*), intent(inout) :: in, out
    end subroutine fftw_execute_dft_dp
    subroutine fftw_destroy_plan_dp( p ) bind(C, name='fftw_destroy_plan')
        import c_ptr
        type(c_ptr), value :: p
    end subroutine fftw_destroy_plan_dp
end interface

contains

    ! ---------------------------------------------------------------- transforms

    ! in-place unnormalized double-precision DFT of a cube, sign -1 forward and +1 backward
    subroutine dft3( a, sign )
        complex(dp), intent(inout) :: a(:,:,:)
        integer,     intent(in)    :: sign
        complex(dp), allocatable :: work(:,:,:)
        type(c_ptr) :: plan
        integer     :: n
        n = size(a,1)
        allocate(work(n,n,n))
        plan = fftw_plan_dft_3d_dp(int(n,c_int), int(n,c_int), int(n,c_int), work, work, int(sign,c_int), &
            &int(FFTW_ESTIMATE_,c_int))
        work = a
        call fftw_execute_dft_dp(plan, work, work)
        call fftw_destroy_plan_dp(plan)
        a = work
        deallocate(work)
    end subroutine dft3

    ! the logical frequency of array index i of an n-periodic axis (0..n/2-1, then -n/2..-1)
    pure integer function lfreq( i, n )
        integer, intent(in) :: i, n
        lfreq = i - 1
        if( lfreq >= n/2 ) lfreq = lfreq - n
    end function lfreq

    ! the array index of logical frequency h of an n-periodic axis
    pure integer function pidx( h, n )
        integer, intent(in) :: h, n
        pidx = modulo(h, n) + 1
    end function pidx

    ! the whole spectrum of a real cube in SIMPLE's convention: origin at voxel n/2+1, divided by n**3
    function ref_spectrum( v ) result( f )
        real, intent(in) :: v(:,:,:)
        complex(dp), allocatable :: f(:,:,:)
        integer  :: n, i, j, k
        real(dp) :: s
        n = size(v,1)
        allocate(f(n,n,n))
        f = cmplx(real(v,dp), 0._dp, dp)
        call dft3(f, FFTW_FORWARD_)
        s = 1._dp / real(n,dp)**3
        do k = 1, n
            do j = 1, n
                do i = 1, n
                    ! the phase of the centre origin: (-1)**(h+k+l) for an even box
                    if( modulo(i+j+k-3, 2) == 1 )then
                        f(i,j,k) = -f(i,j,k) * s
                    else
                        f(i,j,k) =  f(i,j,k) * s
                    endif
                end do
            end do
        end do
    end function ref_spectrum

    ! real space from a half spectrum fh(0:n/2, k, l) (k, l array indices of n-periodic axes), unnormalized, the origin
    ! at voxel n/2+1: the host's c2r and its origin shift, which take the h = 0 and h = n/2 planes' Hermitian part
    function ref_real_from_half( fh ) result( v )
        complex(dp), intent(in) :: fh(0:,:,:)
        real(dp),    allocatable :: v(:,:,:)
        complex(dp), allocatable :: f(:,:,:)
        integer :: n, h, j, k, jm, km
        n = size(fh,2)
        allocate(f(n,n,n))
        do k = 1, n
            km = pidx(-lfreq(k,n), n)
            do j = 1, n
                jm = pidx(-lfreq(j,n), n)
                do h = 0, n/2
                    if( h == 0 .or. h == n/2 )then
                        f(pidx(h,n),j,k) = 0.5_dp * (fh(h,j,k) + conjg(fh(h,jm,km)))
                    else
                        f(pidx(h,n),j,k)  = fh(h,j,k)
                        f(pidx(-h,n),jm,km) = conjg(fh(h,j,k))
                    endif
                end do
            end do
        end do
        do k = 1, n
            do j = 1, n
                do h = 1, n
                    if( modulo(h+j+k-3, 2) == 1 ) f(h,j,k) = -f(h,j,k)
                end do
            end do
        end do
        call dft3(f, FFTW_BACKWARD_)
        allocate(v(n,n,n))
        v = real(f, dp)
        deallocate(f)
    end function ref_real_from_half

    ! ---------------------------------------------------------------- the model's cube

    ! the expanded cube of a volume padded twice: the centred embed, its spectrum and the expansion's index wrap (h has
    ! N+1 values, so its period is N+1; k and m are N-periodic). cube(-L:L,-L:L,-L:L), L = N/2 + 2
    subroutine ref_pad_cube( v, cube, plant )
        real,                     intent(in)  :: v(:,:,:)
        complex(dp), allocatable, intent(out) :: cube(:,:,:)
        integer,                  intent(in)  :: plant
        real,        allocatable :: p(:,:,:)
        complex(dp), allocatable :: f(:,:,:)
        integer :: n, nn, off, l, h, k, m, hw, kw, mw
        n   = size(v,1)
        nn  = 2*n
        off = (nn - n)/2
        if( plant == REF_PLANT_CUBE_CENTRE ) off = off + 1
        allocate(p(nn,nn,nn), source=0.)
        p(off+1:off+n,off+1:off+n,off+1:off+n) = v
        f = ref_spectrum(p)
        deallocate(p)
        l = nn/2 + 2
        allocate(cube(-l:l,-l:l,-l:l))
        do m = -l, l
            mw = wrap(m, -nn/2, nn/2-1)
            do k = -l, l
                kw = wrap(k, -nn/2, nn/2-1)
                do h = -l, l
                    hw = wrap(h, -nn/2, nn/2)
                    cube(h,k,m) = f(pidx(hw,nn), pidx(kw,nn), pidx(mw,nn))
                end do
            end do
        end do
        deallocate(f)

    contains

        pure integer function wrap( i, a, b )
            integer, intent(in) :: i, a, b
            wrap = i
            if( i > b ) wrap = a + (i - b) - 1
            if( i < a ) wrap = b - (a - i) + 1
        end function wrap

    end subroutine ref_pad_cube

    ! ---------------------------------------------------------------- FSC, cFAR, mask correction

    ! the shell of a Fourier voxel as the host counts it (a single-precision root, rounded to the nearest)
    pure integer function shell_of( h, k, l )
        integer, intent(in) :: h, k, l
        shell_of = nint(sqrt(real(h*h + k*k + l*l)))
    end function shell_of

    ! the FSC of two whole spectra over the host's half space (h = 0 .. n/2, every k and l), shells 1 .. n/2
    subroutine ref_fsc( fe, fo, corrs, plant )
        complex(dp), intent(in)  :: fe(:,:,:), fo(:,:,:)
        real(dp),    intent(out) :: corrs(:)
        integer,     intent(in)  :: plant
        real(dp), allocatable :: num(:), sa(:), sb(:)
        complex(dp) :: a, b
        integer     :: n, nsh, h, k, l, sh
        n   = size(fe,1)
        nsh = size(corrs)
        allocate(num(nsh), sa(nsh), sb(nsh), source=0._dp)
        do l = -n/2, n/2-1
            do k = -n/2, n/2-1
                do h = 0, n/2
                    sh = shell_of(h,k,l)
                    if( plant == REF_PLANT_FSC_SHELL ) sh = sh + 1
                    if( sh == 0 .or. sh > nsh ) cycle
                    a = fe(pidx(h,n),pidx(k,n),pidx(l,n))
                    b = fo(pidx(h,n),pidx(k,n),pidx(l,n))
                    num(sh) = num(sh) + real(a*conjg(b), dp)
                    sa(sh)  = sa(sh)  + real(a*conjg(a), dp)
                    sb(sh)  = sb(sh)  + real(b*conjg(b), dp)
                end do
            end do
        end do
        corrs = 0._dp
        where( sa > 0._dp .and. sb > 0._dp ) corrs = num / sqrt(sa*sb)
    end subroutine ref_fsc

    ! cFAR: the conical FSC in 256 Fibonacci directions (20 degree double cones; dirs, the host's single-precision
    ! directions; curves(shell, direction)), each curve's area weighted by the shell squared up to its first fall to
    ! 0.143, the least area over the largest
    subroutine ref_cfar( fe, fo, nsh, dirs, curves, counts, cfar )
        complex(dp),           intent(in)  :: fe(:,:,:), fo(:,:,:)
        integer,               intent(in)  :: nsh
        real,     allocatable, intent(out) :: dirs(:,:)
        real(dp), allocatable, intent(out) :: curves(:,:)
        integer,  allocatable, intent(out) :: counts(:,:)
        real(dp),              intent(out) :: cfar
        integer,  parameter   :: NDIRS = 256
        real(dp), parameter   :: HALF_ANGLE = 20._dp, THRESH = 0.143_dp
        real(dp), allocatable :: num(:), sa(:), sb(:), area(:)
        real(dp)    :: d(3), z, rho, phi, cos_half, dot, nrm
        complex(dp) :: a, b
        integer     :: n, idir, h, k, l, sh, kk
        n = size(fe,1)
        cos_half = cos(HALF_ANGLE * DPI / 180._dp)
        allocate(num(nsh), sa(nsh), sb(nsh), area(NDIRS), dirs(3,NDIRS), curves(nsh,NDIRS), counts(nsh,NDIRS))
        do idir = 1, NDIRS
            z   = 1._dp - 2._dp*(real(idir,dp) - 0.5_dp)/real(NDIRS,dp)
            rho = sqrt(max(0._dp, 1._dp - z*z))
            phi = real(idir-1,dp) * DPI * (3._dp - sqrt(5._dp))
            ! the host keeps the directions in single precision: the cone's edge follows them
            dirs(:,idir) = real([rho*cos(phi), rho*sin(phi), z])
            d   = real(dirs(:,idir), dp)
            num = 0._dp
            sa  = 0._dp
            sb  = 0._dp
            counts(:,idir) = 0
            do l = -n/2, n/2-1
                do k = -n/2, n/2-1
                    do h = 0, n/2
                        sh = shell_of(h,k,l)
                        if( sh == 0 .or. sh > nsh ) cycle
                        nrm = sqrt(real(h*h + k*k + l*l, dp))
                        dot = abs((real(h,dp)*d(1) + real(k,dp)*d(2) + real(l,dp)*d(3)) / nrm)
                        if( dot < cos_half ) cycle
                        a = fe(pidx(h,n),pidx(k,n),pidx(l,n))
                        b = fo(pidx(h,n),pidx(k,n),pidx(l,n))
                        num(sh) = num(sh) + real(a*conjg(b), dp)
                        sa(sh)  = sa(sh)  + real(a*conjg(a), dp)
                        sb(sh)  = sb(sh)  + real(b*conjg(b), dp)
                        counts(sh,idir) = counts(sh,idir) + 1
                    end do
                end do
            end do
            curves(:,idir) = 0._dp
            where( counts(:,idir) >= 1 .and. sa > 0._dp .and. sb > 0._dp ) curves(:,idir) = num / sqrt(sa*sb)
            area(idir) = 0._dp
            do kk = 1, nsh
                if( counts(kk,idir) < 1 ) cycle
                if( curves(kk,idir) <= THRESH ) exit
                area(idir) = area(idir) + curves(kk,idir) * real(kk,dp)**2
            end do
        end do
        cfar = 0._dp
        if( maxval(area) > 0._dp ) cfar = minval(area) / maxval(area)
    end subroutine ref_cfar

    ! the phase-randomization-corrected FSC of a half pair in a mask applied by multiplication: the unmasked curve u
    ! sets the onset (the first shell from 2 below 0.8), the masked curve t, the curve n of the pair whose phases
    ! beyond the onset's low-pass are the host's keyed draws, and the corrected curve c
    subroutine ref_phase_rand_fsc( e, o, mask, smpd, state, seed, fsc_u, fsc_t, fsc_n, fsc_c, onset, plant )
        use simple_rnd, only: rnd_key, rnd_scope, rnd_keyed, RND_PROG_FSC, RND_PASS_DIAG
        real,           intent(in)  :: e(:,:,:), o(:,:,:), mask(:,:,:)
        real,           intent(in)  :: smpd
        integer,        intent(in)  :: state
        integer(int64), intent(in)  :: seed
        real(dp),       intent(out) :: fsc_u(:), fsc_t(:), fsc_n(:), fsc_c(:)
        integer,        intent(out) :: onset
        integer,        intent(in)  :: plant
        real(dp),    parameter   :: ONSET_THRESH = 0.8_dp
        complex(dp), allocatable :: fe(:,:,:), fo(:,:,:)
        real(dp),    allocatable :: re(:,:,:), ro(:,:,:)
        integer :: n, nsh, k
        n   = size(e,1)
        nsh = size(fsc_u)
        fe  = ref_spectrum(e)
        fo  = ref_spectrum(o)
        call ref_fsc(fe, fo, fsc_u, REF_PLANT_NONE)
        onset = 0
        do k = 2, nsh
            if( fsc_u(k) < ONSET_THRESH )then
                onset = k
                exit
            endif
        end do
        fsc_t = 0._dp
        fsc_n = 0._dp
        call masked(real(e,dp), real(o,dp), fsc_t)
        if( onset >= 2 .and. onset <= nsh-2 )then
            re = randomized(fe, 1)
            ro = randomized(fo, 2)
            call masked(re, ro, fsc_n)
        endif
        fsc_c = fsc_t
        if( onset < 2 .or. onset > nsh-2 )then
            fsc_c = fsc_u
        else
            do k = onset+2, nsh
                if( fsc_n(k) > fsc_t(k) .or. 1._dp - fsc_n(k) <= real(TINY,dp) )then
                    fsc_c(k) = 0._dp
                else
                    fsc_c(k) = max(0._dp, min(1._dp, (fsc_t(k) - fsc_n(k)) / (1._dp - fsc_n(k))))
                endif
            end do
        endif

    contains

        subroutine masked( a, b, curve )
            real(dp), intent(in)    :: a(:,:,:), b(:,:,:)
            real(dp), intent(inout) :: curve(:)
            complex(dp), allocatable :: ga(:,:,:), gb(:,:,:)
            ga = spectrum_dp(a * real(mask,dp))
            gb = spectrum_dp(b * real(mask,dp))
            call ref_fsc(ga, gb, curve, REF_PLANT_NONE)
        end subroutine masked

        ! the host's phase randomization of a whole spectrum's half space, back to real space
        function randomized( f, family ) result( r )
            complex(dp), intent(in) :: f(:,:,:)
            integer,     intent(in) :: family
            real(dp),    allocatable :: r(:,:,:)
            complex(dp), allocatable :: fh(:,:,:)
            type(rnd_key) :: key
            real          :: lp, lp_freq
            integer       :: h, kk, l, ons
            ons = onset
            if( plant == REF_PLANT_PHASE_ONSET ) ons = onset - 1
            lp      = real(n) * smpd / real(ons)
            lp_freq = real(int(real(n) * smpd / lp))
            allocate(fh(0:n/2,n,n))
            do l = 1, n
                do kk = 1, n
                    do h = 0, n/2
                        fh(h,kk,l) = f(pidx(h,n),kk,l)
                    end do
                end do
            end do
            key%seed      = seed
            key%scope     = rnd_scope(RND_PROG_FSC, RND_PASS_DIAG)
            key%reference = state
            key%family    = family
            do l = -n/2, n/2-1
                do kk = -n/2, n/2-1
                    do h = 0, n/2
                        if( sqrt(real(h*h + kk*kk + l*l)) > lp_freq )then
                            key%iteration = h
                            key%particle  = kk
                            key%ordinal   = l
                            fh(h,pidx(kk,n),pidx(l,n)) = abs(fh(h,pidx(kk,n),pidx(l,n))) * &
                                &exp(cmplx(0._dp, rnd_keyed(key) * real(TWOPI,dp), dp))
                        endif
                    end do
                end do
            end do
            r = ref_real_from_half(fh)
        end function randomized

    end subroutine ref_phase_rand_fsc

    ! the spectrum of a double-precision cube in SIMPLE's convention
    function spectrum_dp( v ) result( f )
        real(dp), intent(in) :: v(:,:,:)
        complex(dp), allocatable :: f(:,:,:)
        integer :: n, i, j, k
        n = size(v,1)
        allocate(f(n,n,n))
        f = cmplx(v, 0._dp, dp)
        call dft3(f, FFTW_FORWARD_)
        do k = 1, n
            do j = 1, n
                do i = 1, n
                    if( modulo(i+j+k-3, 2) == 1 )then
                        f(i,j,k) = -f(i,j,k) / real(n,dp)**3
                    else
                        f(i,j,k) =  f(i,j,k) / real(n,dp)**3
                    endif
                end do
            end do
        end do
    end function spectrum_dp

    ! ---------------------------------------------------------------- the PCG operator's finalize

    ! the right-hand side's fold: the summed half accumulator's rows h = 0 .. N/2 (row N/2 the wrapped Nyquist mate),
    ! to real space unnormalized with the origin at N/2+1, cropped to the native box about the centre
    function ref_rec_fold_rhs( b, box ) result( z )
        complex, intent(in) :: b(0:,:,:)
        integer, intent(in) :: box
        real(dp),    allocatable :: z(:,:,:)
        complex(dp), allocatable :: fh(:,:,:)
        real(dp),    allocatable :: r(:,:,:)
        integer :: nn, off
        nn  = size(b,2)
        off = box/2
        allocate(fh(0:nn/2,nn,nn))
        fh = cmplx(b(0:nn/2,:,:), kind=dp)
        r  = ref_real_from_half(fh)
        z  = r(off+1:off+box, off+1:off+box, off+1:off+box)
    end function ref_rec_fold_rhs

    ! the deapodization of the right-hand side: the reciprocal of the KB stencil's envelope at the padded period, its
    ! weights apod (the host's window at the stencil's offsets), zero where the envelope vanishes
    subroutine ref_rec_deapod( z, apod, nn )
        real(dp), intent(inout) :: z(:,:,:)
        real(dp), intent(in)    :: apod(:)
        integer,  intent(in)    :: nn
        real(dp), allocatable :: inv(:)
        integer :: box, i, j, k
        box = size(z,1)
        inv = inv_envelope(apod, nn, box)
        do k = 1, box
            do j = 1, box
                do i = 1, box
                    z(i,j,k) = z(i,j,k) * inv(i) * inv(j) * inv(k)
                end do
            end do
        end do
    end subroutine ref_rec_deapod

    ! the KB stencil's envelope at period nn, normalized at the centre
    function envelope( apod, nn ) result( env )
        real(dp), intent(in) :: apod(:)
        integer,  intent(in) :: nn
        real(dp), allocatable :: env(:)
        real(dp) :: w(size(apod))
        integer  :: x, i, q, c, iw
        iw = (size(apod) - 1)/2
        w  = apod / sum(apod)
        c  = nn/2 + 1
        allocate(env(nn), source=0._dp)
        do x = 1, nn
            do i = 1, size(apod)
                q = i - iw - 1
                env(x) = env(x) + w(i) * cos(2._dp * DPI * real(q*(x-c),dp) / real(nn,dp))
            end do
        end do
        env = env / env(c)
    end function envelope

    function inv_envelope( apod, nn, box ) result( inv )
        real(dp), intent(in) :: apod(:)
        integer,  intent(in) :: nn, box
        real(dp), allocatable :: inv(:), env(:)
        integer :: i, off
        env = envelope(apod, nn)
        off = (nn - box)/2
        allocate(inv(box), source=0._dp)
        do i = 1, box
            if( abs(env(off+i)) >= 1.e-8_dp ) inv(i) = 1._dp / env(off+i)
        end do
    end function inv_envelope

    ! the density's finalize: the data scale (the mean density of the seven lowest native shells, times the padding
    ! factor squared), and the preconditioner of the sampled voxels (shell floors from the mean positive density of
    ! each padded shell; an ML prior adds its density), on the packed half (h = 0 .. N/2)
    subroutine ref_rec_density( d, box, data_scale, precond, plant, ml_prior )
        real,                  intent(in)  :: d(0:,:,:)
        integer,               intent(in)  :: box
        real(dp),              intent(out) :: data_scale
        real(dp), allocatable, intent(out) :: precond(:,:,:)
        integer,               intent(in)  :: plant
        real(dp), optional,    intent(in)  :: ml_prior(0:,:,:)
        integer,        parameter   :: PADF = 2
        real(dp),       allocatable :: ssum(:), sfl(:), shfloor(:), shthr(:)
        integer(int64), allocatable :: scnt(:), cfl(:)
        real(dp) :: rval, denom, num, den, padsc2
        integer  :: nn, nsh, rho_lim, h, k, m, rsq, sh, kk, mm, nb, shf
        nn      = size(d,2)
        nsh     = box/2
        rho_lim = nn/2
        padsc2  = real(PADF,dp)**6
        allocate(ssum(0:nsh), source=0._dp)
        allocate(scnt(0:nsh), source=0_int64)
        allocate(sfl(0:rho_lim), shfloor(0:rho_lim), shthr(0:rho_lim), source=0._dp)
        allocate(cfl(0:rho_lim), source=0_int64)
        do m = 1, nn
            mm = lfreq(m, nn)
            do k = 1, nn
                kk = lfreq(k, nn)
                do h = 0, nn/2
                    rsq  = h*h + kk*kk + mm*mm
                    rval = real(d(h,k,m), dp)
                    if( rsq <= (PADF*nsh)**2 )then
                        sh = min(ceiling(sqrt(real(rsq))/real(PADF)), nsh)
                        ssum(sh) = ssum(sh) + rval
                        scnt(sh) = scnt(sh) + 1
                    endif
                    if( rval > 0._dp )then
                        shf = nint(sqrt(real(rsq)))
                        if( shf <= rho_lim )then
                            sfl(shf) = sfl(shf) + rval
                            cfl(shf) = cfl(shf) + 1
                        endif
                    endif
                end do
            end do
        end do
        nb = 6
        do
            num = sum(ssum(0:nb))
            den = real(sum(scnt(0:nb)), dp)
            if( num > 0._dp .or. nb >= nsh ) exit
            nb = nb + 1
        end do
        data_scale = 0._dp
        if( den > 0._dp ) data_scale = num / den * padsc2
        do sh = 0, rho_lim
            if( cfl(sh) > 0 )then
                shfloor(sh) = PCG_FLOOR_FRAC   * sfl(sh) / real(cfl(sh),dp)
                shthr(sh)   = PCG_SAMPLED_FRAC * sfl(sh) / real(cfl(sh),dp)
            endif
        end do
        allocate(precond(0:nn/2,nn,nn), source=0._dp)
        do m = 1, nn
            mm = lfreq(m, nn)
            do k = 1, nn
                kk = lfreq(k, nn)
                do h = 0, nn/2
                    sh = nint(sqrt(real(h*h + kk*kk + mm*mm)))
                    if( sh > rho_lim ) cycle
                    shf = sh
                    if( plant == REF_PLANT_PRECOND_HALF ) shf = max(0, sh - 1)
                    rval  = max(real(d(h,k,m),dp), 0._dp)
                    denom = 0._dp
                    if( rval >= shthr(shf) ) denom = rval + shfloor(shf)
                    if( present(ml_prior) ) denom = denom + ml_prior(h,k,m) / padsc2
                    if( denom > 0._dp ) precond(h,k,m) = 1._dp / denom
                end do
            end do
        end do
    end subroutine ref_rec_density

    ! the kernel: the density within the kernel's radius, to real space, divided by the KB stencil's envelope at the
    ! padded period (the deposition), back to its spectrum, the real part times padf**6
    function ref_rec_khat( d, apod ) result( khat )
        real,     intent(in) :: d(0:,:,:)
        real(dp), intent(in) :: apod(:)
        real(dp),    allocatable :: khat(:,:,:)
        integer,     parameter   :: PADF = 2
        complex(dp), allocatable :: fh(:,:,:), f(:,:,:)
        real(dp),    allocatable :: r(:,:,:), dep(:)
        integer :: nn, khat_lim, h, k, m, i, j, l
        nn       = size(d,2)
        khat_lim = nn/2 + ceiling(sqrt(3.) * (1. + 0.5))
        allocate(fh(0:nn/2,nn,nn), source=cmplx(0._dp,0._dp,dp))
        do m = 1, nn
            do k = 1, nn
                do h = 0, nn/2
                    if( nint(sqrt(real(h*h + lfreq(k,nn)**2 + lfreq(m,nn)**2))) <= khat_lim ) &
                        &fh(h,k,m) = cmplx(real(d(h,k,m),dp), 0._dp, dp)
                end do
            end do
        end do
        r   = ref_real_from_half(fh)
        dep = envelope(apod, nn)
        do l = 1, nn
            do j = 1, nn
                do i = 1, nn
                    if( abs(dep(i)*dep(j)*dep(l)) > 1.e-8_dp )then
                        r(i,j,l) = r(i,j,l) / (dep(i)*dep(j)*dep(l))
                    else
                        r(i,j,l) = 0._dp
                    endif
                end do
            end do
        end do
        f = spectrum_dp(r)
        allocate(khat(0:nn/2,nn,nn))
        do m = 1, nn
            do k = 1, nn
                do h = 0, nn/2
                    khat(h,k,m) = real(f(pidx(h,nn),k,m), dp) * real(PADF,dp)**6
                end do
            end do
        end do
    end function ref_rec_khat

    ! the ML prior's density: from the base density's mean per native shell (positive voxels, native shell the padded
    ! shell halved) and the FSC's SSNR, beyond max(6, the high-pass shell)
    function ref_rec_ml_prior( d, box, fsc, tau, reslim ) result( prior )
        real,    intent(in) :: d(0:,:,:)
        integer, intent(in) :: box
        real,    intent(in) :: fsc(:)
        real,    intent(in) :: tau
        integer, intent(in) :: reslim
        real(dp),       allocatable :: prior(:,:,:)
        integer,        parameter   :: PADF = 2
        real(dp),       allocatable :: ssum(:)
        integer(int64), allocatable :: scnt(:)
        real(dp) :: cc, ssnr
        integer  :: nn, sz, h, k, m, kk, mm, shpd, sh
        nn = size(d,2)
        sz = min(size(fsc), box/2)
        allocate(ssum(0:sz), source=0._dp)
        allocate(scnt(0:sz), source=0_int64)
        do m = 1, nn
            mm = lfreq(m, nn)
            do k = 1, nn
                kk = lfreq(k, nn)
                do h = 0, nn/2
                    if( d(h,k,m) <= 0. ) cycle
                    sh = nint(real(nint(sqrt(real(h*h + kk*kk + mm*mm))))/real(PADF))
                    if( sh > sz ) cycle
                    ssum(sh) = ssum(sh) + real(d(h,k,m),dp)
                    scnt(sh) = scnt(sh) + 1
                end do
            end do
        end do
        allocate(prior(0:nn/2,nn,nn), source=0._dp)
        do m = 1, nn
            mm = lfreq(m, nn)
            do k = 1, nn
                kk = lfreq(k, nn)
                do h = 0, nn/2
                    shpd = nint(sqrt(real(h*h + kk*kk + mm*mm)))
                    sh   = nint(real(shpd)/real(PADF))
                    if( sh < reslim .or. sh > sz ) cycle
                    if( scnt(sh) < 1 .or. ssum(sh) <= 1.e-10_dp ) cycle
                    cc   = min(0.999_dp, max(0.001_dp, real(fsc(sh),dp)))
                    ssnr = cc / (1._dp - cc)
                    prior(h,k,m) = ssum(sh) / real(scnt(sh),dp) / (real(tau,dp) * ssnr) * real(PADF,dp)**6
                end do
            end do
        end do
    end function ref_rec_ml_prior

    ! ---------------------------------------------------------------- the NU filter

    ! the edge taper of a candidate's source (the host's, winsz 6): per axis X, Y, Z the edge planes' deviations from
    ! their mean, smoothed 3 by 3 over the other two axes, subtracted with a linear weight over the first and last six
    subroutine ref_nu_taper( v, winsz )
        real(dp), intent(inout) :: v(:,:,:)
        integer,  intent(in)    :: winsz
        real(dp), allocatable :: s(:,:), t(:,:), ss(:,:), st(:,:)
        integer :: n, w, ax, i, a, b, a1, a2, b1, b2
        n = size(v,1)
        w = min(max(winsz,0), n/2)
        if( w <= 0 ) return
        allocate(s(n,n), t(n,n), ss(n,n), st(n,n))
        do ax = 1, 3
            select case(ax)
                case(1)
                    s = v(1,:,:)
                    t = v(n,:,:)
                case(2)
                    s = v(:,1,:)
                    t = v(:,n,:)
                case(3)
                    s = v(:,:,1)
                    t = v(:,:,n)
            end select
            ss = 0.5_dp*(s + t)
            s  = s - ss
            t  = t - ss
            do b = 1, n
                do a = 1, n
                    a1 = max(1,a-1)
                    a2 = min(n,a+1)
                    b1 = max(1,b-1)
                    b2 = min(n,b+1)
                    ss(a,b) = sum(s(a1:a2,b1:b2)) / real((a2-a1+1)*(b2-b1+1),dp)
                    st(a,b) = sum(t(a1:a2,b1:b2)) / real((a2-a1+1)*(b2-b1+1),dp)
                end do
            end do
            do i = 1, w
                select case(ax)
                    case(1)
                        v(i,:,:)     = v(i,:,:)     - ss * real(w-i+1,dp)/real(w,dp)
                        v(n-w+i,:,:) = v(n-w+i,:,:) - st * real(i,dp)/real(w,dp)
                    case(2)
                        v(:,i,:)     = v(:,i,:)     - ss * real(w-i+1,dp)/real(w,dp)
                        v(:,n-w+i,:) = v(:,n-w+i,:) - st * real(i,dp)/real(w,dp)
                    case(3)
                        v(:,:,i)     = v(:,:,i)     - ss * real(w-i+1,dp)/real(w,dp)
                        v(:,:,n-w+i) = v(:,:,n-w+i) - st * real(i,dp)/real(w,dp)
                end select
            end do
        end do
    end subroutine ref_nu_taper

    ! the eighth-order Butterworth's magnitude at frequency s of cut-off fc, the host's coefficient row
    real(dp) function ref_nu_butterworth( s, fc )
        real(dp), intent(in) :: s, fc
        real(dp), parameter :: AN(0:8) = [1._dp, real(5.1258,dp), real(13.1371,dp), real(21.8462,dp), &
            &real(25.6884,dp), real(21.8462,dp), real(13.1371,dp), real(5.1258,dp), 1._dp]
        complex(dp) :: bn, js
        integer     :: k
        if( s/fc >= 100._dp )then
            ref_nu_butterworth = real(epsilon(1.), dp)
        else
            js = cmplx(0._dp, s/fc, dp)
            bn = (0._dp, 0._dp)
            do k = 0, 8
                bn = bn + AN(k) * js**k
            end do
            ref_nu_butterworth = abs(1._dp/bn)
        endif
        ref_nu_butterworth = min(1._dp, max(0._dp, ref_nu_butterworth))
    end function ref_nu_butterworth

    ! one candidate: the tapered source's spectrum times the Butterworth at the cut-off find (shell sh read at
    ! frequency sh-1, the origin at the filter's largest value), back to real space
    function ref_nu_candidate( v, find ) result( c )
        real,    intent(in) :: v(:,:,:)
        integer, intent(in) :: find
        real(dp),    allocatable :: c(:,:,:)
        complex(dp), allocatable :: f(:,:,:), fh(:,:,:)
        real(dp),    allocatable :: t(:,:,:), filt(:)
        integer :: n, h, k, l, sh
        n = size(v,1)
        t = real(v,dp)
        call ref_nu_taper(t, 6)
        f = spectrum_dp(t)
        allocate(filt(n))
        do sh = 1, n
            filt(sh) = ref_nu_butterworth(real(sh-1,dp), real(find,dp))
        end do
        allocate(fh(0:n/2,n,n))
        do l = 1, n
            do k = 1, n
                do h = 0, n/2
                    sh = shell_of(h, lfreq(k,n), lfreq(l,n))
                    if( sh == 0 )then
                        fh(h,k,l) = f(pidx(h,n),k,l) * maxval(filt)
                    else
                        fh(h,k,l) = f(pidx(h,n),k,l) * filt(sh)
                    endif
                end do
            end do
        end do
        c = ref_real_from_half(fh)
    end function ref_nu_candidate

    ! the noise level: 1.4826 times the median absolute deviation of the half difference over the observed support
    real(dp) function ref_nu_sigma0( e, o, lmask )
        real,    intent(in) :: e(:,:,:), o(:,:,:)
        logical, intent(in) :: lmask(:,:,:)
        real(dp), allocatable :: dlist(:)
        real(dp) :: med, mad, rms
        integer  :: n, i, j, k, nobs
        n = size(e,1)
        allocate(dlist(count(lmask)))
        nobs = 0
        do k = 1, n
            do j = 1, n
                do i = 1, n
                    if( .not. lmask(i,j,k) ) cycle
                    if( e(i,j,k) == 0. .and. o(i,j,k) == 0. ) cycle
                    nobs = nobs + 1
                    dlist(nobs) = real(e(i,j,k) - o(i,j,k), dp)
                end do
            end do
        end do
        ref_nu_sigma0 = 1._dp
        if( nobs == 0 ) return
        rms = sqrt(sum(dlist(1:nobs)**2) / real(nobs,dp))
        med = median(dlist(1:nobs))
        dlist(1:nobs) = abs(dlist(1:nobs) - med)
        mad = median(dlist(1:nobs))
        ref_nu_sigma0 = 1.4826_dp * mad
        ! the host's fallbacks: the half difference's rms, then one
        if( ref_nu_sigma0 <= real(TINY,dp) ) ref_nu_sigma0 = rms
        if( ref_nu_sigma0 <= real(TINY,dp) ) ref_nu_sigma0 = 1._dp

    contains

        real(dp) function median( x )
            real(dp), intent(inout) :: x(:)
            integer :: m
            m = size(x)
            call sort_dp(x)
            if( mod(m,2) == 0 )then
                median = 0.5_dp * (x(m/2) + x(m/2+1))
            else
                median = x(nint(real(m)/2.))
            endif
        end function median

    end function ref_nu_sigma0

    ! ascending heap sort in place
    subroutine sort_dp( x )
        real(dp), intent(inout) :: x(:)
        integer  :: n, i, ir, j, l
        real(dp) :: ra
        n = size(x)
        if( n < 2 ) return
        l  = n/2 + 1
        ir = n
        do
            if( l > 1 )then
                l  = l - 1
                ra = x(l)
            else
                ra = x(ir)
                x(ir) = x(1)
                ir = ir - 1
                if( ir == 1 )then
                    x(1) = ra
                    return
                endif
            endif
            i = l
            j = l + l
            do while( j <= ir )
                if( j < ir )then
                    if( x(j) < x(j+1) ) j = j + 1
                endif
                if( ra < x(j) )then
                    x(i) = x(j)
                    i = j
                    j = j + j
                else
                    j = ir + 1
                endif
            end do
            x(i) = ra
        end do
    end subroutine sort_dp

    ! a candidate's unary on the support: the two cross-half residuals' squares over twice the noise variance, capped
    function ref_nu_unary( e, o, ce, co, lmask, sigma0 ) result( u )
        real,     intent(in) :: e(:,:,:), o(:,:,:)
        real(dp), intent(in) :: ce(:,:,:), co(:,:,:)
        logical,  intent(in) :: lmask(:,:,:)
        real(dp), intent(in) :: sigma0
        real(dp), allocatable :: u(:,:,:)
        real(dp) :: r1, r2
        integer  :: n, i, j, k
        n = size(e,1)
        allocate(u(n,n,n), source=0._dp)
        do k = 1, n
            do j = 1, n
                do i = 1, n
                    if( .not. lmask(i,j,k) ) cycle
                    r1 = real(e(i,j,k),dp) - co(i,j,k)
                    r2 = ce(i,j,k) - real(o(i,j,k),dp)
                    u(i,j,k) = min(0.5_dp/sigma0**2 * (r1*r1 + r2*r2), NU_UNARY_CAP)
                end do
            end do
        end do
    end function ref_nu_unary

    ! the support-normalized tent smoothing at a low-pass limit: a box of width r+1 twice along each axis (the
    ! second with its offsets swapped), clamped at the edges, of the capped unary over that of the support
    function ref_nu_smooth( u, lmask, lp, smpd, plant ) result( s )
        real(dp), intent(in) :: u(:,:,:)
        logical,  intent(in) :: lmask(:,:,:)
        real,     intent(in) :: lp, smpd
        integer,  intent(in) :: plant
        real(dp), allocatable :: s(:,:,:), num(:,:,:), den(:,:,:)
        real    :: rad
        integer :: n, r
        n   = size(u,1)
        rad = max(smpd, min(30., 0.5 * 3.0 * max(lp, smpd)))
        r   = max(1, nint(rad/smpd))
        if( plant == REF_PLANT_TENT_WIDTH ) r = r + 1
        allocate(num(n,n,n), den(n,n,n))
        where( lmask )
            num = max(0._dp, min(u, NU_UNARY_CAP))
            den = 1._dp
        elsewhere
            num = 0._dp
            den = 0._dp
        end where
        call tent(num, r)
        call tent(den, r)
        allocate(s(n,n,n))
        where( lmask )
            s = NU_UNARY_CAP
        elsewhere
            s = huge(1._dp)
        end where
        where( lmask .and. den > real(TINY,dp) ) s = max(0._dp, min(num/den, NU_UNARY_CAP))
    end function ref_nu_smooth

    ! the host's tent: along each axis two clamped box means of width r+1, offsets (r/2, r-r/2) then swapped
    subroutine tent( a, r )
        real(dp), intent(inout) :: a(:,:,:)
        integer,  intent(in)    :: r
        integer :: ax, ipass, lext, rext
        do ax = 1, 3
            do ipass = 1, 2
                lext = r/2
                rext = r - lext
                if( ipass == 2 )then
                    lext = r - r/2
                    rext = r/2
                endif
                call box_axis(a, ax, lext, rext)
            end do
        end do
    end subroutine tent

    subroutine box_axis( a, ax, lext, rext )
        real(dp), intent(inout) :: a(:,:,:)
        integer,  intent(in)    :: ax, lext, rext
        real(dp), allocatable :: line(:), out(:)
        integer :: n, i, p, q, jj
        n = size(a,1)
        allocate(line(n), out(n))
        do q = 1, n
            do p = 1, n
                select case(ax)
                    case(1)
                        line = a(:,p,q)
                    case(2)
                        line = a(p,:,q)
                    case(3)
                        line = a(p,q,:)
                end select
                do i = 1, n
                    out(i) = 0._dp
                    do jj = i - lext, i + rext
                        out(i) = out(i) + line(min(n, max(1, jj)))
                    end do
                    out(i) = out(i) / real(lext + rext + 1, dp)
                end do
                select case(ax)
                    case(1)
                        a(:,p,q) = out
                    case(2)
                        a(p,:,q) = out
                    case(3)
                        a(p,q,:) = out
                end select
            end do
        end do
    end subroutine box_axis

    ! the level loop: every voxel starts at label 1; each finer label challenges the incumbent with both smoothed at
    ! the challenger's radius (strictly smaller wins); raw(:,:,:,l) the raw unaries, lp(l) the labels' limits
    function ref_nu_levels( raw, own, lmask, lp, smpd ) result( sel )
        real(dp), intent(in) :: raw(:,:,:,:), own(:,:,:,:)
        logical,  intent(in) :: lmask(:,:,:)
        real,     intent(in) :: lp(:), smpd
        integer,  allocatable :: sel(:,:,:)
        real(dp), allocatable :: lvl(:,:,:,:)
        integer :: n, nlab, il, c, i, j, k
        n    = size(raw,1)
        nlab = size(raw,4)
        allocate(sel(n,n,n), source=0)
        where( lmask ) sel = 1
        allocate(lvl(n,n,n,nlab))
        do il = 2, nlab
            do c = 1, il-1
                lvl(:,:,:,c) = ref_nu_smooth(raw(:,:,:,c), lmask, lp(il), smpd, REF_PLANT_NONE)
            end do
            lvl(:,:,:,il) = own(:,:,:,il)
            do k = 1, n
                do j = 1, n
                    do i = 1, n
                        if( .not. lmask(i,j,k) ) cycle
                        if( lvl(i,j,k,il) < lvl(i,j,k,sel(i,j,k)) ) sel(i,j,k) = il
                    end do
                end do
            end do
        end do
    end function ref_nu_levels

    ! the Potts weight: twice the mean margin of each support voxel's best label over its second
    real(dp) function ref_nu_beta( own, lmask )
        real(dp), intent(in) :: own(:,:,:,:)
        logical,  intent(in) :: lmask(:,:,:)
        real(dp)       :: best, second, cur, total
        integer        :: n, nlab, i, j, k, l
        integer(int64) :: nvox
        n     = size(own,1)
        nlab  = size(own,4)
        total = 0._dp
        nvox  = 0
        ref_nu_beta = 0._dp
        if( nlab < 2 ) return
        do k = 1, n
            do j = 1, n
                do i = 1, n
                    if( .not. lmask(i,j,k) ) cycle
                    best   = huge(1._dp)
                    second = huge(1._dp)
                    do l = 1, nlab
                        cur = own(i,j,k,l)
                        if( cur < best )then
                            second = best
                            best   = cur
                        else if( cur < second )then
                            second = cur
                        endif
                    end do
                    total = total + max(0._dp, second - best)
                    nvox  = nvox + 1
                end do
            end do
        end do
        if( nvox > 0 ) ref_nu_beta = NU_BETA_FRAC * total / real(nvox, dp)
    end function ref_nu_beta

    ! the ordered-label Potts sweeps: eight parity colours of the 26-neighbourhood, at most six iterations, labels
    ! tried ascending up to the voxel's level-loop label, accepted below the incumbent's energy less a relative tie
    subroutine ref_nu_potts( sel, own, lmask, coords, beta, plant )
        integer,  intent(inout) :: sel(:,:,:)
        real(dp), intent(in)    :: own(:,:,:,:)
        logical,  intent(in)    :: lmask(:,:,:)
        real(dp), intent(in)    :: coords(:), beta
        integer,  intent(in)    :: plant
        integer, allocatable :: cap(:,:,:)
        real(dp) :: e, best
        integer  :: n, nlab, iter, colour, i, j, k, l, cur, bestl, nchanged
        n    = size(sel,1)
        nlab = size(own,4)
        if( beta <= real(TINY,dp) .or. nlab < 2 ) return
        cap = sel
        do iter = 1, NU_POTTS_MAXITS
            nchanged = 0
            do colour = 0, 7
                do k = 1, n
                    do j = 1, n
                        do i = 1, n
                            if( .not. lmask(i,j,k) ) cycle
                            if( colour_of(i,j,k) /= colour ) cycle
                            cur   = sel(i,j,k)
                            bestl = cur
                            best  = own(i,j,k,cur) + beta * neigh_cost(cur, i, j, k)
                            do l = 1, nlab
                                if( l == cur .or. l > cap(i,j,k) ) cycle
                                e = own(i,j,k,l) + beta * neigh_cost(l, i, j, k)
                                if( e < best - NU_TIE_EPS * max(1._dp, abs(best)) )then
                                    best  = e
                                    bestl = l
                                endif
                            end do
                            if( bestl /= cur )then
                                sel(i,j,k) = bestl
                                nchanged = nchanged + 1
                            endif
                        end do
                    end do
                end do
            end do
            if( nchanged == 0 ) exit
        end do

    contains

        integer function colour_of( i, j, k )
            integer, intent(in) :: i, j, k
            colour_of = mod(i,2) + 2*mod(j,2) + 4*mod(k,2)
            if( plant == REF_PLANT_POTTS_COLOUR ) colour_of = mod(i,2) + 2*mod(j,2)
        end function colour_of

        real(dp) function neigh_cost( lab, i, j, k )
            integer, intent(in) :: lab, i, j, k
            real(dp) :: dc, s
            integer  :: di, dj, dk, ni, nj, nk, deg
            neigh_cost = 0._dp
            deg = 0
            do dk = -1, 1
                do dj = -1, 1
                    do di = -1, 1
                        if( di == 0 .and. dj == 0 .and. dk == 0 ) cycle
                        ni = i + di
                        nj = j + dj
                        nk = k + dk
                        if( ni < 1 .or. nj < 1 .or. nk < 1 ) cycle
                        if( ni > n .or. nj > n .or. nk > n ) cycle
                        if( .not. lmask(ni,nj,nk) ) cycle
                        deg = deg + 1
                        dc  = abs(coords(lab) - coords(sel(ni,nj,nk)))
                        if( dc > real(TINY,dp) )then
                            s = max(0._dp, dc - NU_STEP_TOL)
                            neigh_cost = neigh_cost + s + s*s
                        endif
                    end do
                end do
            end do
            if( deg > 0 ) neigh_cost = neigh_cost / real(deg, dp)
        end function neigh_cost

    end subroutine ref_nu_potts

    ! the composition of one half: label 1's candidate everywhere, then each finer label's at its voxels, or, with
    ! soft labels, the blend of the two labels about the soft coordinate
    function ref_nu_compose( cands, sel, lmask, plant, soft ) result( out )
        real(dp),           intent(in) :: cands(:,:,:,:)
        integer,            intent(in) :: sel(:,:,:)
        logical,            intent(in) :: lmask(:,:,:)
        integer,            intent(in) :: plant
        real(dp), optional, intent(in) :: soft(:,:,:)
        real(dp), allocatable :: out(:,:,:)
        real(dp) :: f
        integer  :: n, nlab, i, j, k, lab, lo
        n    = size(cands,1)
        nlab = size(cands,4)
        out  = cands(:,:,:,1)
        do k = 1, n
            do j = 1, n
                do i = 1, n
                    if( .not. lmask(i,j,k) ) cycle
                    lab = sel(i,j,k)
                    if( plant == REF_PLANT_COMPOSE_LABEL ) lab = min(nlab, lab + 1)
                    if( present(soft) )then
                        lo = int(soft(i,j,k))
                        if( plant == REF_PLANT_COMPOSE_LABEL ) lo = min(nlab, lo + 1)
                        f  = soft(i,j,k) - real(lo,dp)
                        out(i,j,k) = cands(i,j,k,lo)
                        if( f > 0._dp .and. lo < nlab ) out(i,j,k) = (1._dp - f) * out(i,j,k) + f * cands(i,j,k,lo+1)
                    else
                        out(i,j,k) = cands(i,j,k,lab)
                    endif
                end do
            end do
        end do
    end function ref_nu_compose

    ! ---------------------------------------------------------------- comparisons

    ! the relative root mean square difference of a against the reference r
    real(dp) function rel_rms( a, r, lmask )
        real,              intent(in) :: a(:,:,:)
        real(dp),          intent(in) :: r(:,:,:)
        logical, optional, intent(in) :: lmask(:,:,:)
        real(dp) :: num, den
        if( present(lmask) )then
            num = sum((real(a,dp) - r)**2, mask=lmask)
            den = sum(r**2, mask=lmask)
        else
            num = sum((real(a,dp) - r)**2)
            den = sum(r**2)
        endif
        rel_rms = 0._dp
        if( den > 0._dp ) rel_rms = sqrt(num/den)
        if( den <= 0._dp .and. num > 0._dp ) rel_rms = huge(1._dp)
    end function rel_rms

    real(dp) function rel_rms_c( a, r )
        complex,     intent(in) :: a(:,:,:)
        complex(dp), intent(in) :: r(:,:,:)
        real(dp) :: num, den
        num = sum(abs(cmplx(a,kind=dp) - r)**2)
        den = sum(abs(r)**2)
        rel_rms_c = 0._dp
        if( den > 0._dp ) rel_rms_c = sqrt(num/den)
    end function rel_rms_c

    ! The bound of a single-precision transform of a cube of side points an axis against the reference's, as a
    ! relative rms: one unit roundoff for each of its log2(side**3) levels, the rate at which a transform's worst
    ! case grows
    pure real(dp) function ref_cube_rounding_bound( side )
        integer, intent(in) :: side
        ref_cube_rounding_bound = 0.5_dp * real(epsilon(1.), dp) * 3._dp * log(real(side, dp)) / log(2._dp)
    end function ref_cube_rounding_bound

    real(dp) function max_abs_diff( a, r )
        real,     intent(in) :: a(:)
        real(dp), intent(in) :: r(:)
        max_abs_diff = maxval(abs(real(a,dp) - r))
    end function max_abs_diff

end module simple_test_master_ref_fixture
