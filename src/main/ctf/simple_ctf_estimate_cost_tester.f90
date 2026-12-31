!@descr: unit tests for the CTF fit's costs on rows: the costs of a batch, the continuous cost's derivatives, the blocks' sums
! A synthetic |CTF| spectrum on the fit's layout (h below zero, the resolution annulus without the central cross),
! made here from the defoci and the angle: the truth costs -1, the sums and the gradient are checked by central
! differences and the curvature where no pixel is near a zero of the model; without astigmatism the cost still falls
! towards the truth's; the sums over blocks do not change with the team.
submodule (simple_ctf_estimate_cost) simple_ctf_estimate_cost_tester
use simple_test_utils
use simple_memoize_ft_maps, only: memoize_ft_maps, ft_map_spafreqsq, ft_map_astigang
implicit none

integer, parameter :: CBOX = 128
real,    parameter :: CSMPD = 1.5, CKV = 300., CCS = 2.7, CFRACA = 0.1, CHP = 30., CLP = 5.
real,    parameter :: TRUE_DFX = 2.34, TRUE_DFY = 2.3, TRUE_ANGAST = 27., TRUE_PHASE = 0.6, CASTIGTOL = 0.05

contains

    module subroutine run_all_ctf_estimate_cost_tests()
        write(*,'(A)') '**** running all continuous CTF cost tests ****'
        call test_row_costs()
        call test_fit_derivatives()
        call test_fit_curvature()
        call test_isotropic_slope()
        call test_block_sums()
    end subroutine run_all_ctf_estimate_cost_tests

    ! the defoci (microns) and the angle (degrees) as (mean, a1, a2), and the phase shift
    pure function as_vec( dfx, dfy, angast, phshift ) result( vec )
        real, intent(in) :: dfx, dfy, angast, phshift
        real(dp) :: vec(4), twice
        twice = 2._dp*real(angast,dp)*DPI/180._dp
        vec   = [0.5_dp*real(dfx+dfy,dp), 0.5_dp*real(dfx-dfy,dp)*cos(twice), 0.5_dp*real(dfx-dfy,dp)*sin(twice), real(phshift,dp)]
    end function as_vec

    ! On a spectrum that is the model itself the truth costs -1, the correlation's bound, and the astigmatism's
    ! penalty; any other vector costs more. The phase shift is the vector's fourth component or the argument
    subroutine test_row_costs()
        real,     allocatable :: row(:), sq(:), ang(:)
        real(dp), allocatable :: chi0(:), basis(:,:)
        type(ctfparams) :: parms
        real(dp)        :: vecs(4,4), costs(4), costs3(4), penalty
        write(*,'(A)') 'test_row_costs'
        call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, TRUE_PHASE, .true.)
        call set_parms(parms)
        call ctf_phase_basis(parms, 0., sq, ang, chi0, basis)
        vecs(:,1) = as_vec(TRUE_DFX, TRUE_DFY, TRUE_ANGAST, TRUE_PHASE)
        vecs(:,2) = as_vec(TRUE_DFX + 0.01, TRUE_DFY + 0.01, TRUE_ANGAST, TRUE_PHASE)
        vecs(:,3) = as_vec(TRUE_DFY, TRUE_DFX, TRUE_ANGAST, TRUE_PHASE)
        vecs(:,4) = as_vec(TRUE_DFX, TRUE_DFY, TRUE_ANGAST + 90., TRUE_PHASE)
        call ctf_row_costs(CASTIGTOL, vecs, 0., chi0, basis, row, costs)
        penalty = (real(TRUE_DFX-TRUE_DFY,dp)/real(CASTIGTOL,dp))**2 / (4._dp*real(size(row),dp))
        call assert_true(abs(costs(1) + 1._dp - penalty) <= 1.e-6_dp, 'on the model''s own spectrum the truth costs -1 and its penalty')
        call assert_true(all(costs(2:) > costs(1) + 1.e-3_dp), 'and every other vector costs more')
        call assert_true(abs(costs(3) - costs(4)) <= 1.e-6_dp, 'the defoci swapped are the angle turned by 90 degrees')
        call ctf_row_costs(CASTIGTOL, vecs(1:3,:), TRUE_PHASE, chi0, basis, row, costs3)
        call assert_true(all(costs3 == costs), 'a phase shift that is not fitted enters as the argument')
        ! along the angle of the astigmatism the second component is zero
        call ctf_phase_basis(parms, TRUE_ANGAST, sq, ang, chi0, basis)
        vecs(2:3,1) = [0.5_dp*real(TRUE_DFX-TRUE_DFY,dp), 0._dp]
        call ctf_row_costs(CASTIGTOL, vecs(:,1:1), 0., chi0, basis, row, costs3(1:1))
        call assert_true(abs(costs3(1) - costs(1)) <= 1.e-6_dp, 'a basis along the astigmatism''s axis has the same cost')
    end subroutine test_row_costs

    ! the cost, its gradient, its curvature and the sums at vec over a row as one block
    subroutine terms_at( ndim, vec, chi0, basis, row, f, grad, curv, sums )
        integer,  intent(in)  :: ndim
        real(dp), intent(in)  :: vec(4), chi0(:), basis(:,:)
        real,     intent(in)  :: row(:)
        real(dp), intent(out) :: f, grad(ndim), curv(ndim,ndim), sums(CTF_NSUMS)
        call ctf_fit_sums(ndim, size(row), vec(1:3), vec(4), chi0, basis, row, 1, size(row), sums)
        call ctf_fit_terms(ndim, vec(1:3), CASTIGTOL, size(row), sums, f, grad, curv)
    end subroutine terms_at

    ! Central differences on a spectrum away from its truth: the gradient of the cost, and of the model's products
    ! their derivatives, whose kinks cancel. The second derivative along the phase is the slope's secant over
    ! KINK_WIDTH to either side.
    subroutine test_fit_derivatives()
        real(dp), parameter   :: STEP = 1.e-6_dp, RTOL = 1.e-5_dp
        real,     allocatable :: row(:), sq(:), ang(:)
        real(dp), allocatable :: chi0(:), basis(:,:)
        type(ctfparams) :: parms
        real(dp)        :: vec(4), g(4), gp(4), gm(4), curv(4,4), unused(4,4), f, fp, fm
        real(dp)        :: sums(CTF_NSUMS), up(CTF_NSUMS), down(CTF_NSUMS), dg(4), dmodel(10), secant(4), curvature(10)
        integer         :: i, j, k
        write(*,'(A)') 'test_fit_derivatives'
        call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, TRUE_PHASE, .false.)
        call set_parms(parms)
        call ctf_phase_basis(parms, 0., sq, ang, chi0, basis)
        vec = as_vec(TRUE_DFX + 0.015, TRUE_DFY + 0.005, TRUE_ANGAST + 10., TRUE_PHASE + 0.1)
        call terms_at(4, vec, chi0, basis, row, f, g, curv, sums)
        k = 0
        do j = 1,4
            vec(j) = vec(j) + STEP
            call terms_at(4, vec, chi0, basis, row, fp, gp, unused, up)
            vec(j) = vec(j) - 2._dp*STEP
            call terms_at(4, vec, chi0, basis, row, fm, gm, unused, down)
            vec(j) = vec(j) + STEP
            dg(j)  = (fp - fm)/(2._dp*STEP)
            do i = 1,j
                k = k + 1
                dmodel(k)    = (up(2+i) - down(2+i))/(2._dp*STEP)
                curvature(k) = sums(10+k) - sums(20+k)
            enddo
        enddo
        call assert_true(all(abs(dg - g) <= RTOL*maxval(abs(g))), 'the gradient is the cost''s')
        call assert_true(all(abs(dmodel - curvature) <= 1.e-4_dp*maxval(abs(curvature))), 'the model''s energy has its second derivatives')
        vec(4) = vec(4) + KINK_WIDTH
        call terms_at(4, vec, chi0, basis, row, fp, gp, unused, up)
        vec(4) = vec(4) - 2._dp*KINK_WIDTH
        call terms_at(4, vec, chi0, basis, row, fm, gm, unused, down)
        secant = (up(7:10) - down(7:10))/(2._dp*KINK_WIDTH)
        call assert_true(all(abs(secant - sums(37:40)) <= 1.e-9_dp*maxval(abs(secant))), &
            &'the averaged second derivative is the slope''s secant, kinks included')
        ! two and three parameters have the leading part of the four
        call terms_at(3, vec, chi0, basis, row, f, g(1:3), curv(1:3,1:3), up)
        call terms_at(4, vec, chi0, basis, row, f, gp, unused, down)
        call assert_true(all(up(1:5) == down(1:5)) .and. all(g(1:3) == gp(1:3)), 'a fit without the phase has the same gradient')
    end subroutine test_fit_derivatives

    ! Where no pixel is near a zero of the model the curvature is the cost's Hessian, to the average over
    ! KINK_WIDTH. Anywhere it is symmetric and positive definite, where the Hessian is not as well
    subroutine test_fit_curvature()
        real(dp), parameter   :: STEP = 1.e-5_dp, RTOL = 5.e-3_dp
        real,     allocatable :: row(:), sq(:), ang(:)
        real(dp), allocatable :: chi0(:), basis(:,:)
        logical,  allocatable :: far(:)
        type(ctfparams) :: parms
        real(dp)        :: vec(4), g(4), gp(4), gm(4), curv(4,4), hess(4,4), unused(4,4), f, sums(CTF_NSUMS), chol(4,4)
        integer         :: ndim, i, j, nanti
        logical         :: ok
        write(*,'(A)') 'test_fit_curvature'
        call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, TRUE_PHASE, .true.)
        call set_parms(parms)
        call ctf_phase_basis(parms, 0., sq, ang, chi0, basis)
        vec = as_vec(TRUE_DFX + 0.003, TRUE_DFY, TRUE_ANGAST, TRUE_PHASE)
        allocate(far(size(row)))
        far = abs(sin(vec(4) + chi0 + matmul(basis, vec(1:3)))) > 0.3_dp
        call subset(far, row, chi0, basis)
        do ndim = 3,4
            do j = 1,ndim
                vec(j) = vec(j) + STEP
                call terms_at(ndim, vec, chi0, basis, row, f, gp(:ndim), unused(:ndim,:ndim), sums)
                vec(j) = vec(j) - 2._dp*STEP
                call terms_at(ndim, vec, chi0, basis, row, f, gm(:ndim), unused(:ndim,:ndim), sums)
                vec(j) = vec(j) + STEP
                hess(:ndim,j) = (gp(:ndim) - gm(:ndim))/(2._dp*STEP)
            enddo
            call terms_at(ndim, vec, chi0, basis, row, f, g(:ndim), curv(:ndim,:ndim), sums)
            call assert_true(all(abs(curv(:ndim,:ndim) - hess(:ndim,:ndim)) <= RTOL*maxval(abs(hess(:ndim,:ndim)))), &
                &'near the truth the curvature is the cost''s Hessian')
        enddo
        ! across a stretch of defocus, over maxima and minima of the cost
        call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, TRUE_PHASE, .false.)
        call ctf_phase_basis(parms, 0., sq, ang, chi0, basis)
        nanti = 0
        ok    = .true.
        do i = -40,40
            vec = as_vec(TRUE_DFX + 0.005*real(i), TRUE_DFY + 0.005*real(i), TRUE_ANGAST, TRUE_PHASE)
            call terms_at(4, vec, chi0, basis, row, f, g, curv, sums)
            if( ok ) call cholesky(curv, chol, 4, ok)
            if( .not. all(curv == transpose(curv)) ) ok = .false.
            if( f > 0._dp ) nanti = nanti + 1
        enddo
        call assert_true(nanti > 5, 'the stretch crosses defoci that anticorrelate with the spectrum')
        call assert_true(ok, 'the curvature is symmetric positive definite everywhere')
    end subroutine test_fit_curvature

    ! the pixels of a row that keep marks
    subroutine subset( keep, row, chi0, basis )
        logical,               intent(in)    :: keep(:)
        real,     allocatable, intent(inout) :: row(:)
        real(dp), allocatable, intent(inout) :: chi0(:), basis(:,:)
        real(dp), allocatable :: kept(:,:)
        integer :: i
        allocate(kept(count(keep),3))
        do i = 1,3
            kept(:,i) = pack(basis(:,i), keep)
        enddo
        row  = pack(row,  keep)
        chi0 = pack(chi0, keep)
        call move_alloc(kept, basis)
    end subroutine subset

    ! At a start without astigmatism, where the angle means nothing, the cost falls along the truth's components
    subroutine test_isotropic_slope()
        real,     allocatable :: row(:), sq(:), ang(:)
        real(dp), allocatable :: chi0(:), basis(:,:)
        type(ctfparams) :: parms
        real(dp)        :: vec(4), truth(4), f, g(3), curv(3,3), sums(CTF_NSUMS), cosine
        write(*,'(A)') 'test_isotropic_slope'
        call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, 0., .false.)
        call set_parms(parms)
        call ctf_phase_basis(parms, 0., sq, ang, chi0, basis)
        truth = as_vec(TRUE_DFX, TRUE_DFY, TRUE_ANGAST, 0.)
        vec   = [truth(1), 0._dp, 0._dp, 0._dp]
        call terms_at(3, vec, chi0, basis, row, f, g, curv, sums)
        cosine = -dot_product(g(2:3), truth(2:3))/(norm2(g(2:3))*norm2(truth(2:3)))
        call assert_true(cosine > 0.95_dp, 'without astigmatism the cost falls towards the truth''s')
        call assert_true(curv(2,2) > 0._dp .and. curv(3,3) > 0._dp, 'and both components have a curvature')
    end subroutine test_isotropic_slope

    ! A cost sums over the row in fixed blocks, so a forced team gives the serial bits.
    subroutine test_block_sums()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        integer,  parameter   :: NVECS = 8
        real,     allocatable :: row(:), sq(:), ang(:)
        real(dp), allocatable :: chi0(:), basis(:,:)
        type(ctfparams) :: parms
        real(dp)        :: vecs(4,NVECS), costs(NVECS), serial(NVECS), alone(1), grouped(2,2:3), part(2), blocked(2)
        integer         :: team, lo, hi, n, i, iblock, mid
        !$ integer :: nthr_saved
        write(*,'(A)') 'test_block_sums'
        call build_spectrum(row, sq, ang, TRUE_DFX, TRUE_DFY, TRUE_ANGAST, TRUE_PHASE, .false.)
        call set_parms(parms)
        call ctf_phase_basis(parms, 0., sq, ang, chi0, basis)
        n = size(row)
        call assert_true(nsum_blocks(n) >= 3, 'the fixture''s row spans several blocks')
        do i = 1,NVECS
            vecs(:,i) = as_vec(TRUE_DFX + 0.013*real(i), TRUE_DFX + 0.02*real(i) - 0.07, TRUE_ANGAST + 3.*real(i), 0.6 + 0.01*real(i))
        enddo
        !$ nthr_saved = omp_get_max_threads()
        do team = 1,5
            !$ call omp_set_num_threads(team)
            call ctf_row_costs(CASTIGTOL, vecs, 0., chi0, basis, row, costs)
            if( team == 1 ) serial = costs
            call assert_true(all(costs == serial), 'a block of vectors has the serial costs for a forced team')
            do i = 1,NVECS,3
                call ctf_row_costs(CASTIGTOL, vecs(:,i:i), 0., chi0, basis, row, alone)
                call assert_true(alone(1) == costs(i), 'a vector scored alone has the cost it has in a block')
            enddo
        enddo
        !$ call omp_set_num_threads(nthr_saved)
        blocked = 0._dp
        do iblock = 1,nsum_blocks(n)
            call sum_block_range(iblock, n, lo, hi)
            call ctf_row_sums(n, vecs(1:3,1), vecs(4,1), chi0, basis, row, lo, hi, part(1), part(2))
            blocked = blocked + part
        enddo
        call group_by_team()
        do team = 2,3
            call assert_true(all(abs(grouped(:,team) - blocked) <= 1.d-12 * abs(blocked)), 'team and block sums agree to rounding')
        enddo
        ! The spectrum can round identically for both teams. With |CTF| = 1, two chunks cancel
        ! 1 and -1 before adding the small term. In three chunks the middle one loses it to -1.
        mid = (n + 1) / 2
        chi0 = 0.5_dp * DPI
        basis = 0._dp
        vecs(:,1) = 0._dp
        row = 0.
        row(1) = 1.
        row(mid) = -1.
        row(mid + 1) = 2.**(-56)
        call group_by_team()
        call assert_true(grouped(2,2) > 0._dp .and. grouped(2,3) == 0._dp, 'plant: only two chunks retain the small term')

    contains

        subroutine group_by_team()
            integer :: ithr
            grouped = 0._dp
            do team = 2,3
                do ithr = 1,team
                    lo = (ithr - 1) * (n / team) + min(ithr - 1, mod(n, team)) + 1
                    hi = ithr * (n / team) + min(ithr, mod(n, team))
                    call ctf_row_sums(n, vecs(1:3,1), vecs(4,1), chi0, basis, row, lo, hi, part(1), part(2))
                    grouped(:,team) = grouped(:,team) + part
                enddo
            enddo
        end subroutine group_by_team

    end subroutine test_block_sums

    ! the fit's row for a synthetic spectrum of the model at (dfx, dfy, angast, phshift), with its pixels' squared
    ! spatial frequencies and angles: zero_residual gives the model scaled to the norm sqrt(n), else the fit's
    ! normalisation (zero mean, unit variance over the pixels)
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
        do h = -CBOX/2, -1
            do k = -CBOX/2, CBOX/2 - 1
                if( in_fit(h, k) ) n = n + 1
            enddo
        enddo
        allocate(row(n), sq(n), ang(n), vals(n))
        wl  = 0.019687488996516036_dp / real(CSMPD,dp) ! Angstrom at 300 kV
        cs  = real(CCS,dp)*1.d7 / real(CSMPD,dp)
        amp = datan(real(CFRACA,dp) / dsqrt(1.d0 - real(CFRACA,dp)**2))
        l = 0
        do h = -CBOX/2, -1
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
            in_fit = k /= 0 .and. r >= real(kfrom) .and. r <= real(int(real(CBOX)*CSMPD/CLP)) .and. &
                &sh >= kfrom .and. sh <= kto
        end function in_fit

    end subroutine build_spectrum

    subroutine set_parms( parms )
        type(ctfparams), intent(out) :: parms
        parms%smpd  = CSMPD
        parms%kv    = CKV
        parms%cs    = CCS
        parms%fraca = CFRACA
    end subroutine set_parms

end submodule simple_ctf_estimate_cost_tester
