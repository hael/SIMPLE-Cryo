!@descr: cost functions for CTF fitting, on rows: a spectrum is its values over the pixels of the resolution mask
! A row comes with two more of the same length, the squared spatial frequency and the angle of every pixel.
module simple_ctf_estimate_cost
use simple_core_module_api
use simple_ctf,      only: ctf
use simple_math_ctf, only: electron_wavelength
use simple_math,     only: nsum_blocks, sum_block_range
implicit none

public :: ctf_grid_costs, ctf_abs_costs, ctf_abs_sums, ctf_fit_sums, ctf_fit_terms
public :: run_all_ctf_estimate_cost_tests
private
#include "simple_local_flags.inc"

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

    ! THE EVOLUTIONS

    ! The evolution's cost of every vector of vecs, (dfx, dfy, angast[, phshift]) in microns, degrees and radians,
    ! on a spectrum's row of zero mean and unit variance: the astigmatism's penalty less the correlation of |CTF|
    ! with the row. Without a fourth component the phase shift is phshift. A vector whose defoci differ by more
    ! than twice astigtol costs 1 and is not scored; nscored counts the others. A thread sums whole blocks of
    ! pixels and a vector's blocks are added in their order, so a cost is the same in any batch and for any team.
    subroutine ctf_abs_costs( parms, astigtol, phshift, vecs, sq, ang, row, costs, nscored )
        class(ctfparams), intent(in)  :: parms
        real,             intent(in)  :: astigtol, phshift, vecs(:,:), sq(:), ang(:), row(:)
        real,             intent(out) :: costs(:)
        integer,          intent(out) :: nscored
        type(ctf), allocatable :: tfuns(:)
        real(dp),  allocatable :: blocks(:,:,:)
        logical,   allocatable :: scored(:)
        real(dp) :: sums(2), corr, fpen, rn
        real     :: phase
        integer  :: i, iblock, lo, hi, n, nvecs, nblocks
        n       = size(row)
        nvecs   = size(vecs,2)
        nblocks = nsum_blocks(n)
        allocate(tfuns(nvecs), blocks(2,nblocks,nvecs), scored(nvecs))
        do i = 1,nvecs
            scored(i) = abs(vecs(1,i)-vecs(2,i)) <= 2.*astigtol
            tfuns(i)  = ctf(parms%smpd, parms%kV, parms%Cs, parms%fraca)
            call tfuns(i)%init(vecs(1,i), vecs(2,i), vecs(3,i))
        end do
        !$omp parallel do collapse(2) default(shared) private(i,iblock,lo,hi,phase) schedule(static) proc_bind(close)
        do i = 1,nvecs
            do iblock = 1,nblocks
                if( .not. scored(i) ) cycle
                phase = phshift
                if( size(vecs,1) == 4 ) phase = vecs(4,i)
                call sum_block_range(iblock, n, lo, hi)
                call ctf_abs_sums(tfuns(i), phase, sq(lo:hi), ang(lo:hi), row(lo:hi), blocks(1,iblock,i), blocks(2,iblock,i))
            end do
        end do
        !$omp end parallel do
        rn    = real(n,dp)
        costs = 1.
        do i = 1,nvecs
            if( .not. scored(i) ) cycle
            sums = sum(blocks(:,:,i), dim=2)
            ! because the row is normalized (zero-mean, unit variance)
            corr = sums(2) / dsqrt(sums(1)*rn)
            fpen = ((vecs(1,i)-vecs(2,i))/astigtol)**2.d0 / (2.d0*rn)
            costs(i) = -real(corr-fpen,sp)
        end do
        nscored = count(scored)
    end subroutine ctf_abs_costs

    ! |CTF| of an initialised transfer function at pixels of squared spatial frequency sq and angle ang: its
    ! energy, and its product with a spectrum's row at those pixels, summed in the pixels' order
    pure subroutine ctf_abs_sums( tfun, phshift, sq, ang, row, ctf_sqsum, dotproduct )
        type(ctf), intent(in)  :: tfun
        real,      intent(in)  :: phshift, sq(:), ang(:), row(:)
        real(dp),  intent(out) :: ctf_sqsum, dotproduct
        real(dp) :: tval
        integer  :: l
        ctf_sqsum  = 0.d0
        dotproduct = 0.d0
        do l = 1,size(row)
            ! |CTF|
            tval       = real(tfun%eval_canonical(sq(l), ang(l), phshift),dp)
            tval       = min(1.d0,max(abs(tval),DSMALL))
            ! correlation sums
            ctf_sqsum  = ctf_sqsum  + tval*tval
            dotproduct = dotproduct + tval*real(row(l),dp)
        end do
    end subroutine ctf_abs_sums

    ! THE CONTINUOUS FITS

    ! The continuous cost of a fit from its sums over the mask's n pixels (ctf_fit_sums, added over the blocks in
    ! their order): the astigmatism's penalty less the correlation, its gradient, and as curvature the normalised
    ! model's Gauss-Newton matrix plus the penalty's Hessian (the cost's Hessian where the normalised model equals
    ! the normalised data). vec is (dfx, dfy[, angast[, phshift]]) in microns and radians
    subroutine ctf_fit_terms( parms, astigtol, D, vec, n, ctfsq_sum, dotproduct, dcc, sum_jj, sum_ja, f, grad, curv )
        class(ctfparams), intent(in)  :: parms
        real,             intent(in)  :: astigtol
        integer,          intent(in)  :: D, n
        real(dp),         intent(in)  :: vec(D), ctfsq_sum, dotproduct, dcc(2,4), sum_jj(4,4), sum_ja(4)
        real(dp),         intent(out) :: f, grad(D), curv(D,D)
        real(dp) :: gpen(2), hpen, rn, denom, denomsq, corr, fpen, A, conversionfactor, tol
        integer  :: m
        rn               = real(n,dp)
        tol              = real(astigtol,dp)
        conversionfactor = 1.d4/real(parms%smpd,dp) ! microns to pixels
        denomsq = rn * ctfsq_sum
        denom   = dsqrt(denomsq)
        A       = dotproduct*rn/denomsq**1.5d0
        ! correlation & gradients
        corr    = dotproduct / denom
        grad(1) = conversionfactor * (dcc(1,1)/denom - dcc(2,1)*A)
        grad(2) = conversionfactor * (dcc(1,2)/denom - dcc(2,2)*A)
        if( D >= 3 )then
            grad(3) = dcc(1,3)/denom - dcc(2,3)*A
            if( D == 4 ) grad(4) = dcc(1,4)/denom - dcc(2,4)*A
        endif
        ! atigmatism penalty term
        fpen    = ((vec(1)-vec(2))/tol)**2.d0 / (2.d0*rn)
        gpen(1) = (vec(1)-vec(2)) / (rn*tol**2.d0)
        gpen(2) = -gpen(1)
        ! the end
        f         = fpen-corr
        grad(1:2) = grad(1:2)-gpen
        grad      = -grad
        ! J_n^T J_n of the normalised model a/|a|: (J^T J)/P - (J^T a)(J^T a)^T/P^2, P = sum a^2
        do m = 1, D
            curv(:,m) = sum_jj(1:D,m)/ctfsq_sum - sum_ja(1:D)*sum_ja(m)/(ctfsq_sum*ctfsq_sum)
        end do
        hpen = 1.d0/(rn*tol**2.d0)
        curv(1,1) = curv(1,1) + hpen
        curv(2,2) = curv(2,2) + hpen
        curv(1,2) = curv(1,2) - hpen
        curv(2,1) = curv(2,1) - hpen
    end subroutine ctf_fit_terms

    ! One block of the continuous cost's sums, over pixels of the mask in their order (sq, ang and the spectrum's
    ! row there): the model's energy, its product with the spectrum, for each parameter the derivative's product
    ! with the spectrum and with the model (dcc), and with l_curv the Gauss-Newton sums of the model's
    ! derivatives. parms gives the microscope and what vec does not hold of the angle and the phase.
    subroutine ctf_fit_sums( parms, D, vec, l_curv, sq, ang, row, ctfsq_sum, dotproduct, dcc, sum_jj, sum_ja )
        class(ctfparams), intent(in)  :: parms
        integer,          intent(in)  :: D
        real(dp),         intent(in)  :: vec(D)
        logical,          intent(in)  :: l_curv
        real,             intent(in)  :: sq(:), ang(:), row(:)
        real(dp),         intent(out) :: ctfsq_sum, dotproduct, dcc(2,4), sum_jj(4,4), sum_ja(4)
        real(dp) :: dfx,dfy,dfdiff,angast,phshift, df_eff,angle,spaFreqSq,costerm,signctf
        real(dp) :: abstval,tval,tvalsh,ddf_dangast
        real(dp) :: dabsctf_ddf,ddf_ddfx,ddf_ddfy,phshift_eff,absctf_obs,dabsctf_dphshift
        real(dp) :: jac(4), smpd, conversionfactor, wl, wlsq, cs, amp_contr, amp_contr_const
        integer  :: l, m
        ! constants, cf. ctf type
        smpd             = real(parms%smpd,dp)
        conversionfactor = 1.d4/smpd ! microns to pixels
        wl               = electron_wavelength(real(parms%kV,dp)) / smpd
        wlsq             = wl*wl
        cs               = real(parms%Cs,dp)*1.d7 / smpd
        amp_contr        = real(parms%fraca,dp)
        amp_contr_const  = datan(amp_contr / dsqrt(1.d0-amp_contr*amp_contr))
        ! variables
        dfx = vec(1) * conversionfactor ! pixels
        dfy = vec(2) * conversionfactor ! pixels
        ! the difference of the inputs, not of the two products: exactly zero without astigmatism, whatever
        ! the compiler fuses, so that the angle's derivatives vanish there
        dfdiff = (vec(1) - vec(2)) * conversionfactor
        angast = real(parms%angast,dp)*DPI/180.d0 ! astigmatism in radians
        if( D >= 3 ) angast = vec(3) ! radians
        phshift = real(parms%phshift,dp)
        if( D == 4 ) phshift = vec(4) ! radians
        phshift = phshift + amp_contr_const
        ! init
        ctfsq_sum  = 0.d0
        dotproduct = 0.d0
        dcc        = 0.d0
        sum_jj     = 0.d0
        sum_ja     = 0.d0
        do l = 1,size(row)
            ! |CTF|
            spaFreqSq   = real(sq(l),dp)
            angle       = real(ang(l),dp)
            costerm     = dcos(2.d0*(angle-angast))
            df_eff      = 0.5d0*(dfx+dfy + costerm*dfdiff)
            phshift_eff = DPI*wl*spaFreqSq*(df_eff-0.5d0*wlsq*spaFreqSq*cs) + phshift
            tval        = dsin(phshift_eff)
            tvalsh      = dcos(phshift_eff)
            abstval     = dabs(tval)
            absctf_obs  = real(row(l),dp)
            ! sums
            dotproduct = dotproduct + abstval*absctf_obs
            ctfsq_sum  = ctfsq_sum  + abstval*abstval
            ! gradients
            signctf     = dsign(1.d0, tval)
            dabsctf_ddf = signctf * DPI*wl*spaFreqSq * tvalsh
            ! gradients defocus
            ddf_ddfx    = 0.5d0*(1.d0+costerm)
            ddf_ddfy    = 0.5d0*(1.d0-costerm) ! also = 1 - ddf_ddfx
            dcc(1,1)    = dcc(1,1) + dabsctf_ddf*ddf_ddfx*absctf_obs
            dcc(2,1)    = dcc(2,1) + dabsctf_ddf*ddf_ddfx*abstval
            dcc(1,2)    = dcc(1,2) + dabsctf_ddf*ddf_ddfy*absctf_obs
            dcc(2,2)    = dcc(2,2) + dabsctf_ddf*ddf_ddfy*abstval
            if( D >= 3 )then
                ! gradients astigmatism
                ddf_dangast = dfdiff * dsin(2.d0*(angle-angast))
                dcc(1,3)    = dcc(1,3) + dabsctf_ddf*ddf_dangast*absctf_obs
                dcc(2,3)    = dcc(2,3) + dabsctf_ddf*ddf_dangast*abstval
                if( D == 4 )then
                    ! gradients phase shift
                    dabsctf_dphshift = signctf * tvalsh
                    dcc(1,4)         = dcc(1,4) + dabsctf_dphshift*absctf_obs
                    dcc(2,4)         = dcc(2,4) + dabsctf_dphshift*abstval
                endif
            endif
            if( l_curv )then
                ! the model's derivatives in the optimiser's units (microns, radians)
                jac    = 0.d0
                jac(1) = conversionfactor*dabsctf_ddf*ddf_ddfx
                jac(2) = conversionfactor*dabsctf_ddf*ddf_ddfy
                if( D >= 3 ) jac(3) = dabsctf_ddf*dfdiff*dsin(2.d0*(angle-angast))
                if( D == 4 ) jac(4) = signctf*tvalsh
                do m = 1, D
                    sum_jj(1:D,m) = sum_jj(1:D,m) + jac(1:D)*jac(m)
                end do
                sum_ja(1:D) = sum_ja(1:D) + jac(1:D)*abstval
            endif
        end do
    end subroutine ctf_fit_sums

end module simple_ctf_estimate_cost
