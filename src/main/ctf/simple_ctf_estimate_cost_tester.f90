!@descr: unit tests for the CTF fit's costs on rows: the evolution's scores, the continuous cost's curvature, the blocks' sums
! A synthetic |CTF| spectrum on the fit's layout (h, k from -box/2, the resolution annulus without the central
! cross): at a zero residual (data proportional to the model) the continuous cost's curvature is its Hessian;
! without astigmatism the angle has neither gradient nor curvature; the sums over blocks do not change with the team.
submodule (simple_ctf_estimate_cost) simple_ctf_estimate_cost_tester
use simple_test_utils
use simple_memoize_ft_maps, only: memoize_ft_maps, ft_map_spafreqsq, ft_map_astigang
use simple_linalg,          only: cholesky
implicit none

integer,  parameter :: CBOX = 128
real,     parameter :: CSMPD          = 1.5, CKV = 300., CCS = 2.7, CFRACA = 0.1, CHP = 30., CLP = 5.
real,     parameter :: TRUE_DFX       = 2.0, TRUE_DFY = 2.3, TRUE_ANGAST = 27., CASTIGTOL = 0.05
real(dp), parameter :: ORACLE_RTOL = 1.d-3 ! guessed: the ftexp gradient check's relative tolerance
! starts inside the cost's capture basin, as the grid search leaves them: at CLP the phase moves about 25 rad per um
real,     parameter :: ISO_OFFSET  = 0.02  ! um

contains

    module subroutine run_all_ctf_estimate_cost_tests()
        write(*,'(A)') '**** running all continuous CTF cost tests ****'
        call test_evolution_costs()
        call test_cont_curvature_oracle()
        call test_cont_isotropic_terms()
        call test_block_sums()
    end subroutine run_all_ctf_estimate_cost_tests

    ! The evolution's cost sums over the mask in fixed blocks, so a forced team gives the serial bits. The plant is
    ! the same sum in a team's grouping, one partial sum a thread added in thread order, which changes with the team.
    subroutine test_block_sums()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        integer, parameter   :: NVECS = 8
        real,    allocatable :: row(:), sq(:), ang(:)
        type(ctfparams) :: parms
        type(ctf)       :: tfun
        real(dp)        :: grouped(2,2:3), part(2), blocked(2)
        real            :: vecs(4,NVECS), costs(NVECS), serial(NVECS), alone(1)
        integer         :: team, ithr, lo, hi, n, i, iblock, nscored
        !$ integer :: nthr_saved
        write(*,'(A)') 'test_block_sums'
        call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, 0.6, .false.)
        call set_parms(parms, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, 0.6, .true.)
        n = size(row)
        call assert_true(nsum_blocks(n) >= 3, 'the fixture''s mask spans several blocks')
        do i = 1,NVECS
            vecs(:,i) = [TRUE_DFX + 0.013*real(i), TRUE_DFX + 0.02*real(i) - 0.07, TRUE_ANGAST + 3.*real(i), 0.6 + 0.01*real(i)]
        enddo
        grouped = 0._dp
        !$ nthr_saved = omp_get_max_threads()
        do team = 1,5
            !$ call omp_set_num_threads(team)
            call ctf_abs_costs(parms, CASTIGTOL, 0., vecs, sq, ang, row, costs, nscored)
            if( team == 1 ) serial = costs
            call assert_true(all(costs == serial), 'a block of vectors has the serial costs for a forced team')
            do i = 1,NVECS,3
                call ctf_abs_costs(parms, CASTIGTOL, 0., vecs(:,i:i), sq, ang, row, alone, nscored)
                call assert_true(alone(1) == costs(i), 'a vector scored alone has the cost it has in a block')
            enddo
        enddo
        !$ call omp_set_num_threads(nthr_saved)
        call assert_int(1, nscored, 'one vector scored alone is one score')
        tfun = ctf(CSMPD, CKV, CCS, CFRACA)
        call tfun%init(vecs(1,1), vecs(2,1), vecs(3,1))
        blocked = 0._dp
        do iblock = 1,nsum_blocks(n)
            call sum_block_range(iblock, n, lo, hi)
            call ctf_abs_sums(tfun, vecs(4,1), sq(lo:hi), ang(lo:hi), row(lo:hi), part(1), part(2))
            blocked = blocked + part
        enddo
        do team = 2,3
            do ithr = 1,team
                lo = (ithr - 1) * (n / team) + min(ithr - 1, mod(n, team)) + 1
                hi = ithr * (n / team) + min(ithr, mod(n, team))
                call ctf_abs_sums(tfun, vecs(4,1), sq(lo:hi), ang(lo:hi), row(lo:hi), part(1), part(2))
                grouped(:,team) = grouped(:,team) + part
            enddo
        enddo
        call assert_true(any(grouped(:,2) /= grouped(:,3)), 'plant: the cost''s sums grouped by the team change with it')
        call assert_true(all(abs(grouped(:,2) - blocked) <= 1.d-12 * abs(blocked)), 'and they are the same sums to rounding')
    end subroutine test_block_sums

    ! A block of vectors through the batch cost: a proposal of excessive astigmatism costs 1 and is not scored; on
    ! a spectrum that is the model itself the truth costs -1, the correlation's bound, and any other vector more
    subroutine test_evolution_costs()
        real, allocatable :: row(:), sq(:), ang(:)
        type(ctfparams) :: parms
        real            :: vecs(3,4), costs(4)
        integer         :: nscored
        write(*,'(A)') 'test_evolution_costs'
        call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFX, TRUE_ANGAST, 0., .true.)
        call set_parms(parms, TRUE_DFX, TRUE_DFX, TRUE_ANGAST, 0., .false.)
        vecs(:,1) = [TRUE_DFX, TRUE_DFY, TRUE_ANGAST]
        vecs(:,2) = [TRUE_DFX, TRUE_DFX, TRUE_ANGAST]
        vecs(:,3) = [TRUE_DFX + 0.01, TRUE_DFX + 0.01, TRUE_ANGAST]
        vecs(:,4) = [TRUE_DFX + 0.02, TRUE_DFX - 0.02, TRUE_ANGAST]
        call ctf_abs_costs(parms, CASTIGTOL, 0., vecs, sq, ang, row, costs, nscored)
        call assert_true(costs(1) == 1. .and. nscored == 3, 'rejecting excessive astigmatism skips the spectrum')
        call assert_true(abs(costs(2) + 1.) <= 1.e-5, 'on the model''s own spectrum the truth costs -1')
        call assert_true(costs(3) > costs(2) .and. costs(4) > costs(2), 'and every other vector costs more')
    end subroutine test_evolution_costs

    ! the fit's pixel set as rows (the spectrum, the squared spatial frequencies, the angles) for a synthetic spectrum of the model at (dfx, dfy, angast, phshift): zero_residual gives
    ! the model scaled to the norm sqrt(n), else the fit's normalisation (zero mean, unit variance over the pixels)
    subroutine build_spectrum( row, sq, ang, dfx, dfy, angast, phshift, zero_residual )
        real, allocatable, intent(out) :: row(:), sq(:), ang(:)
        real,              intent(in)  :: dfx, dfy, angast, phshift
        logical,           intent(in)  :: zero_residual
        real(dp), allocatable :: vals(:)
        real(dp) :: wl, cs, amp, df_eff, phi, s2, angle, mean, sdev
        integer  :: h, k, l, n, sh, kfrom, kto
        call memoize_ft_maps([CBOX,CBOX,1], CSMPD)
        kfrom = int(real(CBOX)*CSMPD/CHP)
        kto   = min(int(real(CBOX)*CSMPD/CLP), CBOX/2 - 1)
        n = 0
        do h = -CBOX/2, CBOX/2
            do k = -CBOX/2, CBOX/2 - 1
                if( in_fit(h, k) ) n = n + 1
            enddo
        enddo
        allocate(row(n), sq(n), ang(n), vals(n))
        wl  = 0.019687488996516036_dp / real(CSMPD,dp) ! Angstrom at 300 kV
        cs  = real(CCS,dp)*1.d7 / real(CSMPD,dp)
        amp = datan(real(CFRACA,dp) / dsqrt(1.d0 - real(CFRACA,dp)**2))
        l = 0
        do h = -CBOX/2, CBOX/2
            do k = -CBOX/2, CBOX/2 - 1
                if( .not. in_fit(h, k) ) cycle
                l = l + 1
                sq(l)  = ft_map_spafreqsq(h, k)
                ang(l) = ft_map_astigang(h, k)
                s2     = real(sq(l), dp)
                angle  = real(ang(l), dp)
                df_eff = 0.5d0*(real(dfx+dfy,dp) + dcos(2.d0*(angle - real(angast,dp)*DPI/180.d0))*real(dfx-dfy,dp)) &
                    &* 1.d4/real(CSMPD,dp)
                phi    = DPI*wl*s2*(df_eff - 0.5d0*wl*wl*s2*cs) + real(phshift,dp) + amp
                vals(l) = dabs(dsin(phi))
            enddo
        enddo
        if( zero_residual )then
            vals = vals * dsqrt(real(n,dp)) / dsqrt(sum(vals**2))
        else
            mean = sum(vals) / real(n,dp)
            sdev = dsqrt(sum((vals - mean)**2) / real(n,dp))
            vals = (vals - mean) / sdev
        endif
        row = real(vals)

    contains

        logical function in_fit( h, k )
            integer, intent(in) :: h, k
            real :: r
            r      = sqrt(real(h*h + k*k))
            sh     = nint(r)
            in_fit = h /= 0 .and. k /= 0 .and. r >= real(kfrom) .and. r <= real(int(real(CBOX)*CSMPD/CLP)) .and. &
                &sh >= kfrom .and. sh <= kto
        end function in_fit

    end subroutine build_spectrum

    subroutine set_parms( parms, dfx, dfy, angast, phshift, fit_phshift )
        type(ctfparams), intent(out) :: parms
        real,            intent(in)  :: dfx, dfy, angast, phshift
        logical,         intent(in)  :: fit_phshift
        parms%smpd    = CSMPD
        parms%kv      = CKV
        parms%cs      = CCS
        parms%fraca   = CFRACA
        parms%dfx     = dfx
        parms%dfy     = dfy
        parms%angast  = angast
        parms%phshift = phshift
        parms%l_fit_phshift = fit_phshift
    end subroutine set_parms

    ! the continuous cost, its gradient and its curvature at vec from the kernels, the row as one block
    subroutine fit_terms( parms, ndim, vec, row, sq, ang, f, grad, curv )
        type(ctfparams), intent(in)  :: parms
        integer,         intent(in)  :: ndim
        real(dp),        intent(in)  :: vec(ndim)
        real,            intent(in)  :: row(:), sq(:), ang(:)
        real(dp),        intent(out) :: f, grad(ndim), curv(ndim,ndim)
        real(dp) :: sqsum, dotsum, dcc(2,4), jj(4,4), ja(4)
        call ctf_fit_sums(parms, ndim, vec, .true., sq, ang, row, sqsum, dotsum, dcc, jj, ja)
        call ctf_fit_terms(parms, CASTIGTOL, ndim, vec, size(row), sqsum, dotsum, dcc, jj, ja, f, grad, curv)
    end subroutine fit_terms

    ! at a zero residual (3 and 4 parameters) the curvature equals the central-difference Hessian of the
    ! analytic gradient within ORACLE_RTOL, and it is symmetric positive semi-definite
    subroutine test_cont_curvature_oracle()
        real,     allocatable :: row(:), sq(:), ang(:)
        real(dp), allocatable :: vec(:), g(:), gp(:), gm(:), curv(:,:), hfd(:,:), chol(:,:), ridge(:,:), unused(:,:)
        type(ctfparams) :: parms
        real(dp)        :: f, err, step
        real            :: phshift
        integer         :: ndim, d, j
        logical         :: ok
        write(*,'(A)') 'test_cont_curvature_oracle'
        do ndim = 3, 4
            phshift = merge(0.6, 0., ndim == 4)
            call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, phshift, .true.)
            call set_parms(parms, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, phshift, ndim == 4)
            allocate(vec(ndim), g(ndim), gp(ndim), gm(ndim), curv(ndim,ndim), hfd(ndim,ndim), chol(ndim,ndim), &
                &ridge(ndim,ndim), unused(ndim,ndim))
            vec(1:3) = [real(TRUE_DFX,dp), real(TRUE_DFY,dp), real(TRUE_ANGAST,dp)*DPI/180.d0]
            if( ndim == 4 ) vec(4) = real(phshift,dp)
            step = 1.d-5
            do j = 1, ndim
                vec(j) = vec(j) + step
                call fit_terms(parms, ndim, vec, row, sq, ang, f, gp, unused)
                vec(j) = vec(j) - 2.d0*step
                call fit_terms(parms, ndim, vec, row, sq, ang, f, gm, unused)
                vec(j) = vec(j) + step
                hfd(:,j) = (gp - gm) / (2.d0*step)
            enddo
            call fit_terms(parms, ndim, vec, row, sq, ang, f, g, curv)
            err = maxval(abs(curv - hfd)) / maxval(abs(hfd))
            write(*,'(A,I0,A,ES12.4,A,ES10.3)') '  CTF oracle ndim ', ndim, ': cost ', f, &
                &', max relative difference to the Hessian ', err
            call assert_true(err <= ORACLE_RTOL, 'the CTF curvature is the Hessian at zero residual')
            ridge = 0.d0
            do d = 1, ndim
                ridge(d,d) = 1.d-12*maxval(abs(curv))
            enddo
            call cholesky(curv + ridge, chol, ndim, ok)
            call assert_true(ok .and. all(curv == transpose(curv)), 'the CTF curvature is symmetric positive semi-definite')
            deallocate(vec, g, gp, gm, curv, hfd, chol, ridge, unused)
        enddo
    end subroutine test_cont_curvature_oracle

    ! isotropic truth and start (dfx = dfy): the angle has no gradient and no curvature, so that a solve leaves
    ! it where it is, and the gradient lowers both defoci toward the truth below them
    subroutine test_cont_isotropic_terms()
        real, allocatable :: row(:), sq(:), ang(:)
        type(ctfparams) :: parms
        real(dp)        :: vec(3), f, g(3), curv(3,3)
        write(*,'(A)') 'test_cont_isotropic_terms'
        call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFX, TRUE_ANGAST, 0., .false.)
        call set_parms(parms, TRUE_DFX + ISO_OFFSET, TRUE_DFX + ISO_OFFSET, TRUE_ANGAST, 0., .false.)
        vec = [real(parms%dfx,dp), real(parms%dfy,dp), real(TRUE_ANGAST,dp)*DPI/180.d0]
        call fit_terms(parms, 3, vec, row, sq, ang, f, g, curv)
        call assert_true(g(3) == 0.d0 .and. all(curv(:,3) == 0.d0) .and. all(curv(3,:) == 0.d0), &
            &'without astigmatism the angle has neither gradient nor curvature')
        call assert_true(g(1) > 0.d0 .and. g(2) > 0.d0, 'above an isotropic truth the cost falls with both defoci')
    end subroutine test_cont_isotropic_terms

end submodule simple_ctf_estimate_cost_tester
