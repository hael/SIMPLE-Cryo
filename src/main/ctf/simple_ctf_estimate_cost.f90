!@descr: cost functions for CTF fitting, on rows: a spectrum is its values over half the pixels of the resolution mask
! A row holds one pixel of every Friedel pair. The fits' costs take the phase of the transfer function at its pixels
! as a table that is linear in what is fitted (ctf_phase_basis): the mean defocus, the two components (a1, a2) of the
! astigmatism at twice the angle and the phase shift. dfx-dfy is 2*sqrt(a1**2+a2**2), so that no fit has the angle
! as a parameter, which the cost does not depend on where the two defoci are equal.
module simple_ctf_estimate_cost
use simple_core_module_api
use simple_ctf,      only: ctf
use simple_linalg,   only: cholesky
use simple_math_ctf, only: electron_wavelength
use simple_math,     only: nsum_blocks, sum_block_range
implicit none

public :: CTF_NSUMS, ctf_grid_costs, ctf_phase_basis, ctf_row_costs, ctf_row_sums, ctf_fit_sums, ctf_fit_terms
public :: run_all_ctf_estimate_cost_tests
private
#include "simple_local_flags.inc"

integer,  parameter :: CTF_NSUMS  = 40           ! the sums of a continuous fit
real(dp), parameter :: KINK_WIDTH = 0.1_dp       ! radians to either side over which the second derivative is averaged
real(dp), parameter :: KINK_SIN   = sin(KINK_WIDTH), KINK_BEND = cos(KINK_WIDTH)/KINK_WIDTH, ARC_BEND = KINK_SIN/KINK_WIDTH
real(dp), parameter :: CORR_FLOOR     = 0.05_dp  ! the least scale of the Gauss-Newton matrix
real(dp), parameter :: DEFINITE_FLOOR = 1.e-3_dp ! the least eigenvalue of a definite Hessian, in Gauss-Newton scale

interface
    ! white-box tests (submodule simple_ctf_estimate_cost_tester, built only with BUILD_TESTS=ON)
    module subroutine run_all_ctf_estimate_cost_tests()
    end subroutine run_all_ctf_estimate_cost_tests
end interface

contains

    ! THE GRID

    ! For every defocus of dfs and every phase shift of phases, the negated correlation of |CTF| without
    ! astigmatism with a 1D spectrum over its shells, into costs(phase, defocus). sq is the squared spatial
    ! frequency of a shell, resmsk says which shells count, and spec has zero mean and unit variance over them
    subroutine ctf_grid_costs( parms, sq, spec, resmsk, dfs, phases, costs )
        class(ctfparams), intent(in)  :: parms
        real,             intent(in)  :: sq(:), spec(:), dfs(:), phases(:)
        logical,          intent(in)  :: resmsk(:)
        real,             intent(out) :: costs(:,:)
        type(ctf) :: tfun
        real(dp)  :: ctf_sqsum, dotproduct, tval, corr, ctf_sum
        integer   :: i, iph, h
        !$omp parallel do default(shared) private(i,iph,h,tfun,ctf_sqsum,dotproduct,tval,corr,ctf_sum) &
        !$omp schedule(static) proc_bind(close)
        do i = 1,size(dfs)
            tfun = ctf(parms%smpd, parms%kV, parms%Cs, parms%fraca)
            call tfun%init(dfs(i), dfs(i), 0.)
            do iph = 1,size(phases)
                ctf_sqsum  = 0.d0
                dotproduct = 0.d0
                ctf_sum    = 0.d0
                do h = 1,size(sq)
                    if( .not.resmsk(h) ) cycle
                    ! |CTF|
                    tval       = real(tfun%eval_canonical(sq(h), 0., phases(iph)),dp)
                    tval       = min(1.d0,max(abs(tval),DSMALL))
                    ! correlation sums
                    ctf_sum    = ctf_sum    + tval
                    ctf_sqsum  = ctf_sqsum  + tval*tval
                    dotproduct = dotproduct + tval*real(spec(h),dp)
                end do
                ! one pass correlation
                corr          = dotproduct / dsqrt(real(size(sq),dp)*ctf_sqsum-ctf_sum*ctf_sum)
                costs(iph,i)  = -real(corr,sp)
            end do
        end do
        !$omp end parallel do
    end subroutine ctf_grid_costs

    ! THE FITS

    ! The phase of the transfer function at every pixel of a row, linear in what a fit adjusts: chi0 plus the
    ! phase shift plus basis times (mean, a1, a2) in microns, where the defocus at angle t is
    ! mean + a1*cos(2(t-axis)) + a2*sin(2(t-axis)) and axis is in degrees
    subroutine ctf_phase_basis( parms, axis, sq, ang, chi0, basis )
        class(ctfparams),      intent(in)    :: parms
        real,                  intent(in)    :: axis, sq(:), ang(:)
        real(dp), allocatable, intent(inout) :: chi0(:), basis(:,:)
        real(dp) :: smpd, wl, cs, fraca, amp_contr_const, slope, twice
        integer  :: l
        smpd  = real(parms%smpd,dp)
        wl    = electron_wavelength(real(parms%kV,dp)) / smpd
        cs    = real(parms%Cs,dp)*1.d7 / smpd
        fraca = real(parms%fraca,dp)
        amp_contr_const = datan(fraca / dsqrt(1.d0-fraca*fraca))
        if( allocated(chi0) ) deallocate(chi0, basis)
        allocate(chi0(size(sq)), basis(size(sq),3))
        do l = 1,size(sq)
            slope      = DPI*wl*real(sq(l),dp)*1.d4/smpd ! radians per micron
            twice      = 2.d0*(real(ang(l),dp) - real(axis,dp)*DPI/180.d0)
            chi0(l)    = amp_contr_const - 0.5d0*DPI*wl**3*real(sq(l),dp)**2*cs
            basis(l,1) = slope
            basis(l,2) = slope*dcos(twice)
            basis(l,3) = slope*dsin(twice)
        end do
    end subroutine ctf_phase_basis

    ! The cost of every vector of vecs, (mean, a1, a2[, phshift]), on a row: what ctf_fit_terms gives as f. A
    ! thread sums whole blocks of pixels and a vector's blocks are added in their order, so a cost is the same
    ! in any batch and for any team
    subroutine ctf_row_costs( astigtol, vecs, phshift, chi0, basis, row, costs )
        real,             intent(in)  :: astigtol, phshift
        real(dp),         intent(in)  :: vecs(:,:), chi0(:), basis(:,:)
        real, contiguous, intent(in)  :: row(:)
        real(dp),         intent(out) :: costs(:)
        real(dp), allocatable :: blocks(:,:,:)
        real(dp) :: phase
        integer  :: i, iblock, lo, hi, n, nblocks
        n       = size(row)
        nblocks = nsum_blocks(n)
        allocate(blocks(2,nblocks,size(vecs,2)))
        !$omp parallel do collapse(2) default(shared) private(i,iblock,lo,hi,phase) schedule(static) proc_bind(close)
        do i = 1,size(vecs,2)
            do iblock = 1,nblocks
                phase = real(phshift,dp)
                if( size(vecs,1) == 4 ) phase = vecs(4,i)
                call sum_block_range(iblock, n, lo, hi)
                call ctf_row_sums(n, vecs(1:3,i), phase, chi0, basis, row, lo, hi, blocks(1,iblock,i), blocks(2,iblock,i))
            end do
        end do
        !$omp end parallel do
        do i = 1,size(vecs,2)
            costs(i) = row_cost(vecs(1:3,i), astigtol, n, sum(blocks(1,:,i)), sum(blocks(2,:,i)))
        end do
    end subroutine ctf_row_costs

    ! the energy of |CTF| over the pixels lo:hi of a row, and its product with the row
    pure subroutine ctf_row_sums( n, vec, phase, chi0, basis, row, lo, hi, energy, dotproduct )
        integer,  intent(in)  :: n, lo, hi
        real(dp), intent(in)  :: vec(3), phase, chi0(n), basis(n,3)
        real,     intent(in)  :: row(n)
        real(dp), intent(out) :: energy, dotproduct
        real(dp) :: a(lo:hi)
        integer  :: l
        do l = lo,hi
            a(l) = abs(sin(phase + chi0(l) + vec(1)*basis(l,1) + vec(2)*basis(l,2) + vec(3)*basis(l,3)))
        end do
        energy     = 0.d0
        dotproduct = 0.d0
        !$omp simd reduction(+:energy,dotproduct)
        do l = lo,hi
            energy     = energy     + a(l)*a(l)
            dotproduct = dotproduct + a(l)*real(row(l),dp)
        end do
    end subroutine ctf_row_sums

    ! The astigmatism's penalty less the correlation of |CTF| with a row of zero mean and unit variance. The
    ! penalty is ((dfx-dfy)/astigtol)**2 over twice the annulus's pixels, of which a row holds half
    pure real(dp) function row_cost( vec, astigtol, n, energy, dotproduct )
        real(dp), intent(in) :: vec(3), energy, dotproduct
        real,     intent(in) :: astigtol
        integer,  intent(in) :: n
        row_cost = (vec(2)**2 + vec(3)**2)/(real(n,dp)*real(astigtol,dp)**2) - dotproduct/dsqrt(energy*real(n,dp))
    end function row_cost

    ! The sums of a continuous fit over the pixels lo:hi of a row. The fit adjusts the first D of (mean, a1, a2,
    ! phshift). In sums, a = |CTF| and d a parameter's derivative of the phase: a*a and a*row; for every parameter
    ! a*a'*d and row*a'*d; for every pair, packed by columns, a'*a'*d*d, a*a*d*d and row*a''*d*d
    pure subroutine ctf_fit_sums( D, n, vec, phase, chi0, basis, row, lo, hi, sums )
        integer,  intent(in)  :: D, n, lo, hi
        real(dp), intent(in)  :: vec(3), phase, chi0(n), basis(n,3)
        real,     intent(in)  :: row(n)
        real(dp), intent(out) :: sums(CTF_NSUMS)
        real(dp), dimension(lo:hi) :: chi, sn, cs, model, energy, slope, bend
        real(dp) :: deriv(lo:hi,4), s1, s2, s3
        integer  :: l, i, j, k
        do l = lo,hi
            chi(l) = phase + chi0(l) + vec(1)*basis(l,1) + vec(2)*basis(l,2) + vec(3)*basis(l,3)
        end do
        do l = lo,hi
            sn(l) = sin(chi(l))
        end do
        do l = lo,hi
            cs(l) = cos(chi(l))
        end do
        do l = lo,hi
            model(l) = abs(sn(l))
            slope(l) = sign(1.d0, sn(l))*cs(l)
            ! the model's second derivative averaged over KINK_WIDTH to either side, which holds the kink at its zeros
            bend(l)  = merge(abs(cs(l))*KINK_BEND, -model(l)*ARC_BEND, model(l) < KINK_SIN)*real(row(l),dp)
            deriv(l,1:3) = basis(l,:)
            deriv(l,4)   = 1.d0
        end do
        sums = 0.d0
        s1 = 0.d0; s2 = 0.d0
        !$omp simd reduction(+:s1,s2)
        do l = lo,hi
            s1 = s1 + model(l)*model(l)
            s2 = s2 + model(l)*real(row(l),dp)
        end do
        sums(1:2) = [s1, s2]
        do j = 1,D
            s1 = 0.d0; s2 = 0.d0
            !$omp simd reduction(+:s1,s2)
            do l = lo,hi
                s1 = s1 + model(l)*slope(l)*deriv(l,j)
                s2 = s2 + real(row(l),dp)*slope(l)*deriv(l,j)
            end do
            sums(2+j) = s1
            sums(6+j) = s2
        end do
        do l = lo,hi
            energy(l) = model(l)*model(l)
            slope(l)  = slope(l)*slope(l)
        end do
        k = 0
        do j = 1,D
            do i = 1,j
                k = k + 1
                s1 = 0.d0; s2 = 0.d0; s3 = 0.d0
                !$omp simd reduction(+:s1,s2,s3)
                do l = lo,hi
                    s1 = s1 + slope(l) *deriv(l,i)*deriv(l,j)
                    s2 = s2 + energy(l)*deriv(l,i)*deriv(l,j)
                    s3 = s3 + bend(l)  *deriv(l,i)*deriv(l,j)
                end do
                sums(10+k) = s1
                sums(20+k) = s2
                sums(30+k) = s3
            end do
        end do
    end subroutine ctf_fit_sums

    ! The cost of a continuous fit at vec, its gradient and a positive definite curvature, from the sums over a
    ! row's n pixels (ctf_fit_sums, its blocks added in their order). The curvature is the cost's Hessian where
    ! that is definite, else the Gauss-Newton matrix of the normalised model scaled by the correlation
    pure subroutine ctf_fit_terms( D, vec, astigtol, n, sums, f, grad, curv )
        integer,  intent(in)  :: D, n
        real(dp), intent(in)  :: vec(3), sums(CTF_NSUMS)
        real,     intent(in)  :: astigtol
        real(dp), intent(out) :: f, grad(D), curv(D,D)
        real(dp) :: gauss_newton(D,D), scaled(D,D), chol(D,D), diag(D), energy, corr, norm, pen, jj, ee, hh, ja, jr
        integer  :: i, j, k
        logical  :: definite
        energy = sums(1)
        norm   = 1.d0/dsqrt(energy*real(n,dp))
        corr   = sums(2)*norm
        pen    = 2.d0/(real(n,dp)*real(astigtol,dp)**2)
        f      = row_cost(vec, astigtol, n, sums(1), sums(2))
        k = 0
        do j = 1,D
            grad(j) = corr*sums(2+j)/energy - sums(6+j)*norm
            if( j == 2 .or. j == 3 ) grad(j) = grad(j) + pen*vec(j)
            do i = 1,j
                k  = k + 1
                jj = sums(10+k)
                ee = sums(20+k)
                hh = sums(30+k)
                ja = sums(2+i)*sums(2+j)/energy**2
                jr = (sums(6+i)*sums(2+j) + sums(2+i)*sums(6+j))/energy
                gauss_newton(i,j) = (jj/energy - ja)*max(corr, CORR_FLOOR)
                curv(i,j)         = norm*(jr - hh) + corr*((jj - ee)/energy - 3.d0*ja)
            end do
            if( j == 2 .or. j == 3 )then
                gauss_newton(j,j) = gauss_newton(j,j) + pen
                curv(j,j)         = curv(j,j) + pen
            endif
        end do
        do j = 1,D
            diag(j) = dsqrt(max(gauss_newton(j,j), DTINY))
            do i = 1,j
                gauss_newton(j,i) = gauss_newton(i,j)
                curv(j,i)         = curv(i,j)
            end do
        end do
        do j = 1,D
            scaled(:,j) = curv(:,j)/(diag*diag(j))
            scaled(j,j) = scaled(j,j) - DEFINITE_FLOOR
        end do
        call cholesky(scaled, chol, D, definite)
        if( .not. definite ) curv = gauss_newton
    end subroutine ctf_fit_terms

end module simple_ctf_estimate_cost
