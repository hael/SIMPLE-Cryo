!@descr: unit tests for extreme deconvolution (simple_xd_gmm): noise-free mixture recovery, K selection, posterior
! 3000 planar points v from 0.6 N((0,0), 0.25 I) + 0.4 N((5,0), 0.25 I), each observed as x = r v + e with
! r in {1, 0.8} and e ~ N(0, s^2 I), s in {0.3, 0.6}, all known. Fitted with two components the means,
! proportions and the noise-free covariances (0.25 I, not the inflated observed spread) fall within a few
! sampling errors, the heavier component first. Held-out K selection prefers two components clearly
! over one. Density, posterior and one EM step are checked against the moment form written out here.
module simple_xd_gmm_tester
use simple_core_module_api, only: dp, dpi
!$ use omp_lib,             only: omp_get_max_threads, omp_set_num_threads
use simple_test_utils
use simple_linalg, only: chol_forward, cholesky, spd_inverse
use simple_rnd,    only: gasdev
use simple_xd_gmm, only: xd_gmm, xd_points, xd_select_k
implicit none
private
public :: run_all_xd_gmm_tests

integer, parameter :: NPTS = 3000

contains

    subroutine run_all_xd_gmm_tests()
        write(*,'(A)') '**** running all xd_gmm tests ****'
        call test_xd_gmm_recovery()
        call test_xd_gmm_select_k()
        call test_xd_gmm_moment_form()
        call test_xd_gmm_unmeasured()
        call test_xd_gmm_threads()
    end subroutine run_all_xd_gmm_tests

    ! the fixture: X(NPTS,2), R(2,2,NPTS), Nz(2,2,NPTS), the first 1800 points from component 1
    subroutine fixture( X, R, Nz, vnoise )
        real(dp), intent(out) :: X(NPTS,2), R(2,2,NPTS), Nz(2,2,NPTS)
        real(dp), intent(out) :: vnoise ! mean trace of the noise covariance of v, (sd/rs)^2 per axis
        real(dp) :: v(2), rs, sd
        integer  :: i
        call set_fixed_seed(20261010)
        vnoise = 0._dp
        do i = 1, NPTS
            v = 0.5_dp*[real(gasdev(),dp), real(gasdev(),dp)]
            if( i > 1800 ) v(1) = v(1) + 5._dp
            rs = merge(1._dp, 0.8_dp, mod(i,2) == 0)
            sd = merge(0.3_dp, 0.6_dp, mod(i,3) == 0)
            R(:,:,i)  = 0._dp
            R(1,1,i)  = rs
            R(2,2,i)  = rs
            Nz(:,:,i) = 0._dp
            Nz(1,1,i) = sd*sd
            Nz(2,2,i) = sd*sd
            X(i,:)    = rs*v + sd*[real(gasdev(),dp), real(gasdev(),dp)]
            vnoise    = vnoise + 2._dp*(sd/rs)**2
        end do
        vnoise = vnoise/real(NPTS,dp)
    end subroutine fixture

    subroutine test_xd_gmm_recovery()
        real(dp), allocatable :: X(:,:), R(:,:,:), Nz(:,:,:), xhat(:,:), xcov(:,:,:), resp(:,:)
        real(dp)        :: mu(2,2), Sig(2,2,2), pik(2), vnoise, trpost
        integer         :: i
        type(xd_points) :: pts
        type(xd_gmm)    :: xd
        write(*,'(A)') 'test_xd_gmm_recovery'
        allocate(X(NPTS,2), R(2,2,NPTS), Nz(2,2,NPTS))
        call fixture(X, R, Nz, vnoise)
        call xd%new(2, 2, 150, 1.e-6_dp, 1.e-4_dp)
        call pts%new(X, R, Nz)
        call xd%init(pts)
        call xd%fit(pts)
        call xd%get_means(mu)
        call xd%get_covs(Sig)
        call xd%get_pi(pik)
        call assert_true(abs(pik(1) - 0.6_dp) < 0.04_dp, 'xd_gmm recovers the proportions, the heavier component first')
        call assert_true(maxval(abs(mu(:,1) - [0._dp,0._dp])) < 0.15_dp, 'xd_gmm recovers the mean of component 1')
        call assert_true(maxval(abs(mu(:,2) - [5._dp,0._dp])) < 0.15_dp, 'xd_gmm recovers the mean of component 2')
        call assert_true(abs(Sig(1,1,1) - 0.25_dp) < 0.08_dp .and. abs(Sig(2,2,1) - 0.25_dp) < 0.08_dp .and. &
            &abs(Sig(1,1,2) - 0.25_dp) < 0.08_dp .and. abs(Sig(2,2,2) - 0.25_dp) < 0.08_dp, &
            &'xd_gmm recovers the noise-free covariances')
        call assert_true(abs(Sig(1,2,1)) < 0.06_dp .and. abs(Sig(1,2,2)) < 0.06_dp, 'xd_gmm covariances stay diagonal')
        allocate(xhat(NPTS,2), xcov(2,2,NPTS), resp(NPTS,2))
        call xd%posterior(pts, xhat, xcov, resp)
        call assert_true(maxval(abs(sum(resp, dim=2) - 1._dp)) < 1.e-10_dp, 'xd_gmm responsibilities sum to one')
        call assert_true(count(maxloc(resp(1:1800,:), dim=2) == 1) + count(maxloc(resp(1801:NPTS,:), dim=2) == 2) &
            &>= NPTS - 30, 'xd_gmm responsibilities assign the points to their components')
        trpost = 0._dp
        do i = 1, NPTS
            trpost = trpost + xcov(1,1,i) + xcov(2,2,i)
        end do
        trpost = trpost/real(NPTS,dp)
        call assert_true(trpost > 0._dp .and. trpost < vnoise, 'xd_gmm posterior covariances shrink the noise')
        call xd%kill
        call pts%kill
        deallocate(X, R, Nz, xhat, xcov, resp)
    end subroutine test_xd_gmm_recovery

    subroutine test_xd_gmm_select_k()
        real(dp), allocatable :: X(:,:), R(:,:,:), Nz(:,:,:)
        type(xd_points) :: pts
        real(dp)        :: scores(3), vnoise
        integer         :: kbest
        write(*,'(A)') 'test_xd_gmm_select_k'
        allocate(X(NPTS,2), R(2,2,NPTS), Nz(2,2,NPTS))
        call fixture(X, R, Nz, vnoise)
        call pts%new(X, R, Nz)
        call xd_select_k(pts, 3, NPTS, 150, 1.e-6_dp, 1.e-4_dp, kbest, scores)
        call assert_true(kbest >= 2, 'xd_select_k chooses more than one component for a two-component mixture')
        call assert_true(scores(2) > scores(1) + 0.1_dp, 'xd_select_k held-out likelihood rises clearly from K = 1 to 2')
        call pts%kill
        deallocate(X, R, Nz)
    end subroutine test_xd_gmm_select_k

    ! n points of three groups on a line in three dimensions, seen through full projections and noise covariances
    subroutine full_fixture( X, R, Nz )
        real(dp), intent(out) :: X(:,:), R(:,:,:), Nz(:,:,:)
        real(dp) :: B(3,3), L(3,3), v(3), e(3)
        integer  :: i, q, p
        logical  :: ok
        call set_fixed_seed(20261230)
        do i = 1, size(X,1)
            do q = 1, 3
                do p = 1, 3
                    R(p,q,i) = 0.2_dp*real(gasdev(),dp)
                    B(p,q)   = 0.3_dp*real(gasdev(),dp)
                end do
                R(q,q,i) = R(q,q,i) + 0.9_dp
                v(q)     = 0.6_dp*real(gasdev(),dp)
                e(q)     = real(gasdev(),dp)
            end do
            v(1)      = v(1) + 3._dp*real(mod(i,3),dp)
            Nz(:,:,i) = matmul(B, transpose(B))
            do q = 1, 3
                Nz(q,q,i) = Nz(q,q,i) + 0.05_dp
            end do
            call cholesky(Nz(:,:,i), L, 3, ok)
            X(i,:) = matmul(R(:,:,i), v) + matmul(L, e)
        end do
    end subroutine full_fixture

    ! one point under the model by the moments of x: T_k = R Sigma_k R' + N, its log-density, responsibilities and the
    ! conditional moments mu_k + Sigma_k R' T_k^-1 (x - R mu_k), Sigma_k - Sigma_k R' T_k^-1 R Sigma_k
    subroutine moment_form( x, R, N, mu, Sig, pik, lse, resp, b, Bcov )
        real(dp), intent(in)  :: x(3), R(3,3), N(3,3), mu(:,:), Sig(:,:,:), pik(:)
        real(dp), intent(out) :: lse, resp(:), b(:,:), Bcov(:,:,:)
        real(dp) :: T(3,3), Tinv(3,3), L(3,3), G(3,3), rx(3), y(3), logp(size(pik))
        integer  :: k, q
        logical  :: ok
        do k = 1, size(pik)
            T  = matmul(matmul(R, Sig(:,:,k)), transpose(R)) + N
            rx = x - matmul(R, mu(:,k))
            call cholesky(T, L, 3, ok)
            call chol_forward(L, rx, y, 3)
            call spd_inverse(T, Tinv, 3, ok)
            G           = matmul(matmul(Sig(:,:,k), transpose(R)), Tinv)
            b(:,k)      = mu(:,k) + matmul(G, rx)
            Bcov(:,:,k) = Sig(:,:,k) - matmul(G, matmul(R, Sig(:,:,k)))
            logp(k)     = log(pik(k)) - 0.5_dp*(sum(y*y) + 3._dp*log(2._dp*DPI)) - sum([(log(L(q,q)), q=1,3)])
        end do
        lse  = maxval(logp) + log(sum(exp(logp - maxval(logp))))
        resp = exp(logp - lse)
    end subroutine moment_form

    ! log-likelihood, posterior and the parameters after one EM step equal the moment form's to rounding; the start
    ! of the second run sits on the ridge in a direction oblique to the axes, which an inverse of Sigma_k would not survive
    subroutine test_xd_gmm_moment_form()
        integer,  parameter :: N = 403, K = 3
        real(dp), parameter :: TOL = 1.e-12_dp
        real(dp)        :: X(N,3), R(3,3,N), Nz(3,3,N), xhat(N,3), xcov(3,3,N), resp(N,K), means0(3,K)
        real(dp)        :: U(3,3), mu(3,K), Sig(3,3,K), pik(K), rk(K), b(3,K), Bcov(3,3,K), xi(3), Ci(3,3), lse, ll
        real(dp)        :: sw(K), sb(3,K), sBB(3,3,K), mu1(3,K), Sig1(3,3,K), pik1(K), err_x, err_c, err_r, err_m, err_s
        type(xd_points) :: pts
        type(xd_gmm)    :: xd
        integer         :: i, c, q, p, irun
        write(*,'(A)') 'test_xd_gmm_moment_form'
        call full_fixture(X, R, Nz)
        do irun = 1, 2
            if( irun == 2 )then
                ! the noise exceeds what is seen on the third axis; then a reflection of the observations
                U = -2._dp/3._dp
                do q = 1, 3
                    U(q,q) = U(q,q) + 1._dp
                end do
                do i = 1, N
                    X(i,3)    = 0.01_dp*X(i,3)
                    R(3,:,i)  = 0.01_dp*R(3,:,i)
                    X(i,:)    = matmul(U, X(i,:))
                    R(:,:,i)  = matmul(U, R(:,:,i))
                    Nz(:,:,i) = matmul(matmul(U, Nz(:,:,i)), U)
                end do
            endif
            means0      = 0._dp
            means0(1,:) = [6._dp, 3._dp, 0._dp]
            call pts%new(X, R, Nz)
            call assert_int(0, pts%get_nlow(), 'xd_points: every direction of the full fixture is measured')
            call xd%new(3, K, 1, 1.e-6_dp, 1.e-4_dp)
            call xd%init(pts, means0)
            call xd%get_means(mu)
            call xd%get_covs(Sig)
            call xd%get_pi(pik)
            call xd%posterior(pts, xhat, xcov, resp)
            ll    = 0._dp
            err_x = 0._dp; err_c = 0._dp; err_r = 0._dp
            sw    = 0._dp; sb    = 0._dp; sBB   = 0._dp
            do i = 1, N
                call moment_form(X(i,:), R(:,:,i), Nz(:,:,i), mu, Sig, pik, lse, rk, b, Bcov)
                ll = ll + lse
                xi = matmul(b, rk)
                Ci = 0._dp
                do c = 1, K
                    sw(c)   = sw(c) + rk(c)
                    sb(:,c) = sb(:,c) + rk(c)*b(:,c)
                    do q = 1, 3
                        do p = 1, 3
                            Ci(p,q)    = Ci(p,q) + rk(c)*(Bcov(p,q,c) + (b(p,c)-xi(p))*(b(q,c)-xi(q)))
                            sBB(p,q,c) = sBB(p,q,c) + rk(c)*(Bcov(p,q,c) + b(p,c)*b(q,c))
                        end do
                    end do
                end do
                err_x = max(err_x, maxval(abs(xhat(i,:) - xi)))
                err_c = max(err_c, maxval(abs(xcov(:,:,i) - Ci)))
                err_r = max(err_r, maxval(abs(resp(i,:) - rk)))
            end do
            call assert_true(abs(xd%loglik(pts) - ll) < TOL*real(N,dp), 'xd_gmm log-likelihood equals the moment form')
            call assert_true(err_x < TOL, 'xd_gmm posterior means equal the moment form')
            call assert_true(err_c < TOL, 'xd_gmm posterior covariances equal the moment form')
            call assert_true(err_r < TOL, 'xd_gmm responsibilities equal the moment form')
            call xd%fit(pts)
            call assert_true(abs(xd%get_loglik() - ll) < TOL*real(N,dp), 'xd_gmm one step: its log-likelihood is the start model''s')
            call xd%get_means(mu1)
            call xd%get_covs(Sig1)
            call xd%get_pi(pik1)
            err_m = 0._dp
            err_s = 0._dp
            do c = 1, K
                ! the fit orders by weight: the component of the nearest mean
                p     = minloc([(abs(sb(1,c)/sw(c) - mu1(1,q)), q=1,K)], dim=1)
                err_m = max(err_m, maxval(abs(mu1(:,p) - sb(:,c)/sw(c))), abs(pik1(p) - sw(c)/real(N,dp)))
                do q = 1, 3
                    err_s = max(err_s, maxval(abs(Sig1(:,q,p) - (sBB(:,q,c)/sw(c) - sb(:,c)*sb(q,c)/sw(c)**2))))
                end do
            end do
            call assert_true(err_m < TOL, 'xd_gmm one step: means and proportions equal the moment form')
            if( irun == 1 ) call assert_true(err_s < TOL, 'xd_gmm one step: covariances equal the moment form')
            call xd%kill
            call pts%kill
        end do
    end subroutine test_xd_gmm_moment_form

    ! information that misses a direction, by a zero or by a slightly negative eigenvalue: the likelihood is that of the
    ! measured coordinate alone, and the posterior keeps the prior in the other
    subroutine test_xd_gmm_unmeasured()
        integer,  parameter   :: N = 200
        real(dp), parameter   :: TOL = 1.e-10_dp, S2 = 0.4_dp
        real(dp), allocatable :: Nz(:,:,:), J(:,:,:), h(:,:), logjac(:)
        real(dp)        :: X(N,2), xhat(N,2), xcov(2,2,N), means0(2,1), mu(2,1), Sig(2,2,1), ll, gain, var
        type(xd_points) :: pts
        type(xd_gmm)    :: xd
        integer         :: i, irun
        write(*,'(A)') 'test_xd_gmm_unmeasured'
        call set_fixed_seed(20261231)
        do i = 1, N
            X(i,:) = [real(gasdev(),dp), 2._dp*real(gasdev(),dp)]
        end do
        do irun = 1, 2
            allocate(Nz(2,2,N), J(2,2,N), h(2,N), logjac(N), source=0._dp)
            Nz(1,1,:) = S2
            J(1,1,:)  = 1._dp/S2
            J(2,2,:)  = merge(0._dp, -1.e-14_dp, irun == 1)
            h(1,:)    = X(:,1)/S2
            h(2,:)    = merge(0._dp, 1.e-14_dp, irun == 1)
            logjac    = -log(S2)
            call pts%new_information(X, Nz, J, h, logjac)
            call assert_int(N, pts%get_nlow(), 'xd_points counts the points with an unmeasured direction')
            means0 = reshape([0.1_dp, -0.2_dp], [2,1])
            call xd%new(2, 1, 1, 1.e-6_dp, 1.e-4_dp)
            call xd%init(pts, means0)
            call xd%get_means(mu)
            call xd%get_covs(Sig)
            call xd%posterior(pts, xhat, xcov)
            var  = Sig(1,1,1) + S2
            gain = Sig(1,1,1)/var
            ll   = -0.5_dp*sum((X(:,1) - mu(1,1))**2)/var - 0.5_dp*real(N,dp)*log(2._dp*DPI*var)
            call assert_true(abs(xd%loglik(pts) - ll) < TOL*real(N,dp), 'xd_gmm unmeasured direction: the marginal likelihood')
            call assert_true(maxval(abs(xhat(:,1) - mu(1,1) - gain*(X(:,1) - mu(1,1)))) < TOL .and. &
                &maxval(abs(xhat(:,2) - mu(2,1) - Sig(2,1,1)/var*(X(:,1) - mu(1,1)))) < TOL, &
                &'xd_gmm unmeasured direction: the posterior mean follows the measured one through the prior')
            call assert_true(maxval(abs(xcov(2,2,:) - Sig(2,2,1) + Sig(2,1,1)**2/var)) < TOL, &
                &'xd_gmm unmeasured direction: the posterior variance is the prior''s')
            call xd%kill
            call pts%kill
        end do
    end subroutine test_xd_gmm_unmeasured

    ! a fit by four threads equals the fit by one up to the order of its sums
    subroutine test_xd_gmm_threads()
        real(dp), allocatable :: X(:,:), R(:,:,:), Nz(:,:,:)
        real(dp)        :: mu(2,2,2), Sig(2,2,2,2), vnoise, ll(2)
        type(xd_points) :: pts
        type(xd_gmm)    :: xd
        integer         :: nthr, irun
        write(*,'(A)') 'test_xd_gmm_threads'
        allocate(X(NPTS,2), R(2,2,NPTS), Nz(2,2,NPTS))
        call fixture(X, R, Nz, vnoise)
        nthr = 1
        !$ nthr = omp_get_max_threads()
        do irun = 1, 2
            !$ call omp_set_num_threads(merge(1, 4, irun == 1))
            call pts%new(X, R, Nz)
            call xd%new(2, 2, 20, 0._dp, 1.e-4_dp)
            call xd%init(pts)
            call xd%fit(pts)
            call xd%get_means(mu(:,:,irun))
            call xd%get_covs(Sig(:,:,:,irun))
            ll(irun) = xd%get_loglik()
            call xd%kill
            call pts%kill
        end do
        !$ call omp_set_num_threads(nthr)
        call assert_true(abs(ll(2) - ll(1)) < 1.e-10_dp*abs(ll(1)), 'xd_gmm log-likelihood does not depend on the team')
        call assert_true(maxval(abs(mu(:,:,2) - mu(:,:,1))) < 1.e-10_dp .and. &
            &maxval(abs(Sig(:,:,:,2) - Sig(:,:,:,1))) < 1.e-10_dp, 'xd_gmm parameters do not depend on the team')
        deallocate(X, R, Nz)
    end subroutine test_xd_gmm_threads

end module simple_xd_gmm_tester
