!@descr: extreme deconvolution: a full-covariance Gaussian mixture fitted to noisy, projected observations
! Point i is observed as x_i = R_i v_i + e_i, e_i ~ N(0, N_i), with v_i drawn from sum_k pi_k N(mu_k, Sigma_k), fitted
! by EM (Bovy, Hogg & Roweis 2011). xd_points holds what an observation says about v: J_i = R_i' N_i^-1 R_i and
! h_i = R_i' N_i^-1 x_i. With Sigma_k = C C' and v = mu_k + C w a component needs one factor, of M = I + C' J_i C: w given
! x has the covariance M^-1 and the mean M^-1 C' (h_i - J_i mu_k). No Sigma_k is inverted, so one on its ridge loses no
! digits. xd_select_k chooses the number of components by held-out likelihood.
module simple_xd_gmm
!$ use omp_lib,              only: omp_get_max_threads, omp_get_thread_num
use simple_core_module_api,  only: dp, dpi, dtiny, logfhandle, simple_exception
use simple_linalg,           only: cholesky, chol_backward, chol_forward, jacobi
use simple_stat,             only: logsumexp
use simple_clustering_utils, only: equal_mass_quantile_start
implicit none

public :: xd_gmm, xd_points, xd_select_k
private
#include "simple_local_flags.inc"

real(dp), parameter :: XD_RIDGE_REL = 1.d-6  ! Sigma_k ridge, relative to the mean variance
real(dp), parameter :: XD_RANK_REL  = 1.d-12 ! a direction of J below this fraction of its largest is unmeasured

integer, parameter :: NLANE = 8 ! points factored together, one vector lane each

! The team of a fit: beyond these a short iteration is spent at the barrier. Work is n k d**3
integer,  parameter :: TEAM_LEAST  = 4
real(dp), parameter :: THREAD_WORK = 2.d6

type xd_points
    private
    integer               :: d    = 0
    integer               :: n    = 0
    integer               :: nlow = 0  ! points with unmeasured directions
    real(dp), allocatable :: X(:,:)    ! (n,d) observations
    real(dp), allocatable :: Nz(:,:,:) ! (d,d,n) noise covariances
    real(dp), allocatable :: J(:,:,:)  ! (d,d,n) R' N^-1 R, positive semidefinite
    real(dp), allocatable :: h(:,:)    ! (d,n) R' N^-1 x, in the range of J
    real(dp), allocatable :: lconst(:) ! (n) the terms of the log-likelihood no component enters
    logical               :: exists = .false.
  contains
    procedure :: new                 => new_points
    procedure :: new_information
    procedure :: get_nlow
    procedure :: kill                => kill_points
    procedure, private :: new_subset
    procedure, private :: keep_measured
    procedure, private :: get_lanes
end type xd_points

type xd_gmm
    private
    integer               :: d      = 0
    integer               :: k      = 0
    integer               :: maxits = 0
    real(dp)              :: tol    = 0._dp   ! relative log-likelihood change of convergence
    real(dp)              :: pi_min = 0._dp   ! mixing floor: a component below it freezes
    real(dp)              :: ll     = 0._dp   ! log-likelihood of the last fit (sum over points)
    integer               :: nits   = 0       ! iterations of the last fit
    logical               :: l_conv = .false. ! the last fit converged before maxits
    real(dp), allocatable :: mu(:,:)          ! (d,k)
    real(dp), allocatable :: Sig(:,:,:)       ! (d,d,k)
    real(dp), allocatable :: pik(:)           ! (k)
    logical               :: exists = .false.
  contains
    procedure          :: new
    procedure          :: init
    procedure          :: fit
    procedure          :: loglik
    procedure          :: posterior
    procedure          :: get_means
    procedure          :: get_covs
    procedure          :: get_pi
    procedure          :: get_loglik
    procedure          :: get_nits
    procedure          :: converged
    procedure          :: kill
    procedure, private :: order_by_weight
    procedure, private :: prior_terms
end type xd_gmm

contains

    ! OBSERVATIONS

    ! n observations X (n,d) through the projections R under the noise covariances Nz, which must be positive definite
    subroutine new_points( self, X, R, Nz )
        class(xd_points), intent(inout) :: self
        real(dp),         intent(in)    :: X(:,:), R(:,:,:), Nz(:,:,:)
        real(dp) :: L(size(X,2),size(X,2)), W(size(X,2),size(X,2)), u(size(X,2)), xi(size(X,2))
        integer  :: i, q, r2, d, n, nbad
        logical  :: ok
        call self%kill
        n = size(X,1)
        d = size(X,2)
        if( size(R,1) /= d .or. size(R,3) /= n .or. size(Nz,1) /= d .or. size(Nz,3) /= n )then
            THROW_HARD('inconsistent data dimensions; new_points')
        endif
        self%n = n
        self%d = d
        allocate(self%X(n,d),    source=X)
        allocate(self%Nz(d,d,n), source=Nz)
        allocate(self%J(d,d,n), self%h(d,n), self%lconst(n))
        nbad = 0
        !$omp parallel do default(shared) private(i,q,r2,L,W,u,xi,ok) schedule(static) proc_bind(close) reduction(+:nbad)
        do i = 1, n
            call cholesky(Nz(:,:,i), L, d, ok)
            if( .not. ok )then
                nbad = nbad + 1
                cycle
            endif
            ! with W = L^-1 R and u = L^-1 x: J = W'W, h = W'u and x' N^-1 x = u'u
            xi = X(i,:)
            call chol_forward(L, xi, u, d)
            do q = 1, d
                call chol_forward(L, R(:,q,i), W(:,q), d)
            end do
            do q = 1, d
                do r2 = 1, d
                    self%J(r2,q,i) = sum(W(:,r2)*W(:,q))
                end do
                self%h(q,i) = sum(W(:,q)*u)
            end do
            self%lconst(i) = -0.5_dp*(real(d,dp)*log(2._dp*DPI) + 2._dp*sum([(log(L(q,q)), q=1,d)]) + sum(u*u))
        end do
        !$omp end parallel do
        if( nbad > 0 ) THROW_HARD('noise covariances must be positive definite; new_points')
        self%exists = .true.
    end subroutine new_points

    ! n observations X (n,d) given by their information J (d,d,n) and h (d,n), the noise covariances Nz of X (read by the
    ! start alone) and logjac = log|det dh/dx|. J, h, Nz and logjac move in. Directions J does not measure are dropped.
    subroutine new_information( self, X, Nz, J, h, logjac )
        class(xd_points),      intent(inout) :: self
        real(dp),              intent(in)    :: X(:,:)
        real(dp), allocatable, intent(inout) :: Nz(:,:,:), J(:,:,:), h(:,:), logjac(:)
        real(dp) :: L(size(X,2),size(X,2)), u(size(X,2)), jmax
        logical, allocatable :: low(:)
        logical :: ok
        integer :: i, q, d, n
        call self%kill
        n = size(X,1)
        d = size(X,2)
        if( size(Nz,1) /= d .or. size(Nz,3) /= n .or. size(J,1) /= d .or. size(J,3) /= n .or. &
            &size(h,1) /= d .or. size(h,2) /= n .or. size(logjac) /= n )then
            THROW_HARD('inconsistent data dimensions; new_information')
        endif
        self%n = n
        self%d = d
        allocate(self%X(n,d), source=X)
        allocate(low(n))
        call move_alloc(Nz,     self%Nz)
        call move_alloc(J,      self%J)
        call move_alloc(h,      self%h)
        call move_alloc(logjac, self%lconst)
        ! h given v is N(J v, J), so the likelihood of x is that of h times |det dh/dx|
        !$omp parallel do default(shared) private(i,q,L,u,jmax,ok) schedule(static) proc_bind(close)
        do i = 1, n
            jmax = maxval([(self%J(q,q,i), q=1,d)])
            call cholesky(self%J(:,:,i), L, d, ok, tol=XD_RANK_REL*max(jmax, 0._dp))
            low(i) = .not. ok
            if( low(i) ) cycle
            call chol_forward(L, self%h(:,i), u, d)
            self%lconst(i) = self%lconst(i) - 0.5_dp*(real(d,dp)*log(2._dp*DPI) + &
                &2._dp*sum([(log(L(q,q)), q=1,d)]) + sum(u*u))
        end do
        !$omp end parallel do
        do i = 1, n
            if( low(i) ) call self%keep_measured(i)
        end do
        self%nlow   = count(low)
        self%exists = .true.
    end subroutine new_information

    ! J and h of point i on the directions J measures, the density of h taken on them
    subroutine keep_measured( self, i )
        class(xd_points), intent(inout) :: self
        integer,          intent(in)    :: i
        real(dp) :: A(self%d,self%d), ev(self%d), evec(self%d,self%d), hi(self%d), hq, evmin
        integer  :: nrot, q
        A = self%J(:,:,i)
        call jacobi(A, self%d, self%d, ev, evec, nrot)
        evmin = XD_RANK_REL*max(maxval(ev), 0._dp)
        hi    = self%h(:,i)
        self%J(:,:,i) = 0._dp
        self%h(:,i)   = 0._dp
        do q = 1, self%d
            if( .not. ev(q) > evmin ) cycle
            hq = sum(evec(:,q)*hi)
            self%J(:,:,i)  = self%J(:,:,i) + ev(q)*outer(evec(:,q), evec(:,q), self%d)
            self%h(:,i)    = self%h(:,i) + hq*evec(:,q)
            self%lconst(i) = self%lconst(i) - 0.5_dp*(log(2._dp*DPI) + log(ev(q)) + hq*hq/ev(q))
        end do
    end subroutine keep_measured

    ! the points of src flagged in sel
    subroutine new_subset( self, src, sel )
        class(xd_points), intent(inout) :: self
        class(xd_points), intent(in)    :: src
        logical,          intent(in)    :: sel(:)
        integer :: i, m
        call self%kill
        self%d = src%d
        self%n = count(sel)
        allocate(self%X(self%n,self%d), self%Nz(self%d,self%d,self%n), self%J(self%d,self%d,self%n),&
            &self%h(self%d,self%n), self%lconst(self%n))
        m = 0
        do i = 1, src%n
            if( .not. sel(i) ) cycle
            m = m + 1
            self%X(m,:)    = src%X(i,:)
            self%Nz(:,:,m) = src%Nz(:,:,i)
            self%J(:,:,m)  = src%J(:,:,i)
            self%h(:,m)    = src%h(:,i)
            self%lconst(m) = src%lconst(i)
        end do
        self%exists = .true.
    end subroutine new_subset

    ! J and h of the points of block ib, lane first; lanes beyond the last point hold no information
    subroutine get_lanes( self, ib, nl, J, h )
        class(xd_points), intent(in)  :: self
        integer,          intent(in)  :: ib
        integer,          intent(out) :: nl ! points of the block
        real(dp),         intent(out) :: J(NLANE,self%d,self%d), h(NLANE,self%d)
        integer :: i0, l, q
        i0 = (ib - 1)*NLANE
        nl = min(NLANE, self%n - i0)
        if( nl < NLANE )then
            J = 0._dp
            h = 0._dp
        endif
        do l = 1, nl
            do q = 1, self%d
                J(l,:,q) = self%J(:,q,i0+l)
            end do
            h(l,:) = self%h(:,i0+l)
        end do
    end subroutine get_lanes

    ! points with directions their J does not measure
    pure integer function get_nlow( self )
        class(xd_points), intent(in) :: self
        get_nlow = self%nlow
    end function get_nlow

    subroutine kill_points( self )
        class(xd_points), intent(inout) :: self
        if( allocated(self%X)      ) deallocate(self%X)
        if( allocated(self%Nz)     ) deallocate(self%Nz)
        if( allocated(self%J)      ) deallocate(self%J)
        if( allocated(self%h)      ) deallocate(self%h)
        if( allocated(self%lconst) ) deallocate(self%lconst)
        self%d      = 0
        self%n      = 0
        self%nlow   = 0
        self%exists = .false.
    end subroutine kill_points

    ! MIXTURE

    ! is a constructor
    subroutine new( self, d, k, maxits, tol, pi_min )
        class(xd_gmm), intent(inout) :: self
        integer,       intent(in)    :: d, k, maxits
        real(dp),      intent(in)    :: tol, pi_min
        call self%kill
        if( d < 1 .or. k < 1 ) THROW_HARD('d and k must be >= 1; new')
        self%d      = d
        self%k      = k
        self%maxits = max(1, maxits)
        self%tol    = tol
        self%pi_min = pi_min
        allocate(self%mu(d,k), self%Sig(d,d,k), self%pik(k), source=0._dp)
        self%exists = .true.
    end subroutine new

    ! start: equal-mass quantile means along the axis of largest observed variance (or the means the
    ! caller supplies), every Sigma_k the observed covariance minus the mean noise (PSD-clipped),
    ! uniform mixing proportions
    subroutine init( self, pts, means0 )
        class(xd_gmm),      intent(inout) :: self
        class(xd_points),   intent(in)    :: pts
        real(dp), optional, intent(in)    :: means0(:,:) ! (d,k) initial means
        real(dp) :: cobs(self%d,self%d), xmean(self%d), S(self%d,self%d), Nbar(self%d,self%d), ridge
        integer  :: n, i, q, r, jbest
        n = pts%n
        if( pts%d /= self%d ) THROW_HARD('inconsistent data dimensions; init')
        if( n < self%k ) THROW_HARD('fewer points than components; init')
        do q = 1, self%d
            xmean(q) = sum(pts%X(:,q))/real(n,dp)
        end do
        do q = 1, self%d
            do r = 1, self%d
                cobs(q,r) = sum((pts%X(:,q)-xmean(q))*(pts%X(:,r)-xmean(r)))/real(n,dp)
            end do
        end do
        if( present(means0) )then
            if( size(means0,1) /= self%d .or. size(means0,2) /= self%k ) THROW_HARD('means0 must be (d,k); init')
            self%mu = means0
        else
            jbest = maxloc([(cobs(q,q), q=1,self%d)], dim=1)
            call equal_mass_quantile_start(pts%X, pts%X(:,jbest), self%k, self%mu)
        endif
        Nbar = 0._dp
        do i = 1, n
            Nbar = Nbar + pts%Nz(:,:,i)
        end do
        Nbar  = Nbar/real(n,dp)
        S     = cobs - Nbar
        ridge = XD_RIDGE_REL*max(sum([(cobs(q,q), q=1,self%d)])/real(self%d,dp), DTINY)
        call psd_clip(S, self%d, ridge)
        do q = 1, self%k
            self%Sig(:,:,q) = S
            self%pik(q)     = 1._dp/real(self%k,dp)
        end do
    end subroutine init

    ! extreme-deconvolution EM from the current model
    subroutine fit( self, pts )
        class(xd_gmm),    intent(inout) :: self
        class(xd_points), intent(in)    :: pts
        real(dp), allocatable :: sw(:,:), sb(:,:,:,:), sBB(:,:,:,:,:) ! sums per lane and thread
        real(dp) :: Ck(self%d,self%d,self%k), lprior(self%k), J(NLANE,self%d,self%d), h(NLANE,self%d)
        real(dp) :: Lk(NLANE,self%d,self%d,self%k), yk(NLANE,self%d,self%k), logp(NLANE,self%k), rk(self%k)
        real(dp) :: rl(NLANE,self%k), wi(self%d), Winv(self%d,self%d), ll, ll_prev, ridge, trc, wk
        integer  :: n, d, nk, it, ib, nl, l, c, ithr, nthr, q, r, nbad
        n  = pts%n
        d  = self%d
        nk = self%k
        if( pts%d /= d ) THROW_HARD('inconsistent data dimensions; fit')
        nthr = 1
        !$ nthr = min(omp_get_max_threads(), max(TEAM_LEAST, int(min(1.d6, real(n,dp)*real(nk*d**3,dp)/THREAD_WORK))))
        allocate(sw(nk,nthr), sb(NLANE,d,nk,nthr), sBB(NLANE,d,d,nk,nthr))
        trc = 0._dp
        do c = 1, nk
            trc = trc + sum([(self%Sig(q,q,c), q=1,d)])
        end do
        ridge   = XD_RIDGE_REL*max(trc/real(d*nk,dp), DTINY)
        ll      = 0._dp
        ll_prev = -huge(0._dp)
        do it = 1, self%maxits
            call self%prior_terms(Ck, lprior)
            sw   = 0._dp
            sb   = 0._dp
            sBB  = 0._dp
            ll   = 0._dp
            nbad = 0
            !$omp parallel do num_threads(nthr) default(shared) private(ib,nl,l,c,ithr,J,h,Lk,yk,logp,rk,rl) &
            !$omp& schedule(static) proc_bind(close) reduction(+:ll,nbad)
            do ib = 1, (n + NLANE - 1)/NLANE
                ithr = 1
                !$ ithr = omp_get_thread_num() + 1
                call pts%get_lanes(ib, nl, J, h)
                do c = 1, nk
                    call lane_factor(J, h, self%mu(:,c), Ck(:,:,c), d, lprior(c), logp(:,c), Lk(:,:,:,c), yk(:,:,c))
                end do
                if( .not. all(abs(logp) <= huge(0._dp)) ) nbad = nbad + 1
                rl = 0._dp
                do l = 1, nl
                    ll      = ll + logsumexp(logp(l,:), rk) + pts%lconst((ib-1)*NLANE + l)
                    rl(l,:) = merge(rk, 0._dp, rk >= 1.d-12)
                end do
                do c = 1, nk
                    if( all(rl(:,c) <= 0._dp) ) cycle
                    sw(c,ithr) = sw(c,ithr) + sum(rl(:,c))
                    call lane_sums(Lk(:,:,:,c), yk(:,:,c), rl(:,c), d, sb(:,:,c,ithr), sBB(:,:,:,c,ithr))
                end do
            end do
            !$omp end parallel do
            if( nbad > 0 ) THROW_HARD('points without a finite likelihood; fit')
            ! M step, the sums being those of w in v = mu + C w
            do c = 1, nk
                wk = sum(sw(c,:))
                if( wk <= self%pi_min*real(n,dp) )then
                    self%pik(c) = self%pi_min
                    cycle
                endif
                self%pik(c)     = wk/real(n,dp)
                do q = 1, d
                    wi(q) = sum(sb(:,q,c,:))/wk
                    do r = q, d
                        Winv(r,q) = sum(sBB(:,r,q,c,:))/wk
                        Winv(q,r) = Winv(r,q)
                    end do
                end do
                Winv            = Winv - outer(wi, wi, d)
                self%mu(:,c)    = self%mu(:,c) + matmul(Ck(:,:,c), wi)
                self%Sig(:,:,c) = matmul(matmul(Ck(:,:,c), Winv), transpose(Ck(:,:,c)))
                self%Sig(:,:,c) = 0.5_dp*(self%Sig(:,:,c) + transpose(self%Sig(:,:,c)))
                call psd_clip(self%Sig(:,:,c), d, ridge)
            end do
            self%pik = self%pik/sum(self%pik)
            self%l_conv = abs(ll - ll_prev) <= self%tol*abs(ll)
            if( self%l_conv ) exit
            ll_prev = ll
        end do
        self%nits = min(it, self%maxits)
        self%ll   = ll
        deallocate(sw, sb, sBB)
        call self%order_by_weight
    end subroutine fit

    ! orders the components by decreasing mixing proportion, ties by lower index (stable)
    subroutine order_by_weight( self )
        class(xd_gmm), intent(inout) :: self
        integer,  allocatable :: order(:)
        real(dp), allocatable :: tmu(:,:), tSig(:,:,:), tpik(:)
        integer :: i, j, tmp
        allocate(order(self%k))
        order = [(i, i=1,self%k)]
        do i = 2, self%k
            j = i
            do while( j > 1 )
                if( self%pik(order(j-1)) >= self%pik(order(j)) ) exit
                tmp        = order(j-1)
                order(j-1) = order(j)
                order(j)   = tmp
                j = j - 1
            end do
        end do
        tmu  = self%mu(:,order)
        tSig = self%Sig(:,:,order)
        tpik = self%pik(order)
        self%mu  = tmu
        self%Sig = tSig
        self%pik = tpik
        deallocate(order, tmu, tSig, tpik)
    end subroutine order_by_weight

    ! what the components contribute to every point: the Cholesky factor C of Sigma_k and lprior = log pi_k
    subroutine prior_terms( self, Ck, lprior )
        class(xd_gmm), intent(in)  :: self
        real(dp),      intent(out) :: Ck(self%d,self%d,self%k), lprior(self%k)
        integer :: c
        logical :: ok
        do c = 1, self%k
            call cholesky(self%Sig(:,:,c), Ck(:,:,c), self%d, ok)
            if( .not. ok ) THROW_HARD('a component covariance is not positive definite; prior_terms')
            lprior(c) = log(max(self%pik(c), self%pi_min))
        end do
    end subroutine prior_terms

    ! log-likelihood (sum over points) of an observation set under the model
    function loglik( self, pts ) result( ll )
        class(xd_gmm),    intent(in) :: self
        class(xd_points), intent(in) :: pts
        real(dp) :: ll, Ck(self%d,self%d,self%k), lprior(self%k), J(NLANE,self%d,self%d), h(NLANE,self%d)
        real(dp) :: logp(NLANE,self%k), L(NLANE,self%d,self%d), y(NLANE,self%d)
        integer  :: ib, nl, m, c, nbad
        if( pts%d /= self%d ) THROW_HARD('inconsistent data dimensions; loglik')
        call self%prior_terms(Ck, lprior)
        ll   = 0._dp
        nbad = 0
        !$omp parallel do default(shared) private(ib,nl,m,c,J,h,logp,L,y) schedule(static) proc_bind(close) &
        !$omp& reduction(+:ll,nbad)
        do ib = 1, (pts%n + NLANE - 1)/NLANE
            call pts%get_lanes(ib, nl, J, h)
            do c = 1, self%k
                call lane_factor(J, h, self%mu(:,c), Ck(:,:,c), self%d, lprior(c), logp(:,c), L, y)
            end do
            if( .not. all(abs(logp) <= huge(0._dp)) ) nbad = nbad + 1
            do m = 1, nl
                ll = ll + logsumexp(logp(m,:)) + pts%lconst((ib-1)*NLANE + m)
            end do
        end do
        !$omp end parallel do
        if( nbad > 0 ) THROW_HARD('points without a finite likelihood; loglik')
    end function loglik

    ! posterior mean and covariance of every underlying point, and its component responsibilities
    subroutine posterior( self, pts, xhat, xcov, resp )
        class(xd_gmm),      intent(in)  :: self
        class(xd_points),   intent(in)  :: pts
        real(dp),           intent(out) :: xhat(:,:)   ! (n,d)
        real(dp),           intent(out) :: xcov(:,:,:) ! (d,d,n)
        real(dp), optional, intent(out) :: resp(:,:)   ! (n,k)
        real(dp) :: Ck(self%d,self%d,self%k), lprior(self%k), J(NLANE,self%d,self%d), h(NLANE,self%d)
        real(dp) :: L(NLANE,self%d,self%d,self%k), y(NLANE,self%d,self%k), logp(NLANE,self%k), lse, rk(self%k)
        real(dp) :: b(self%d,self%k), Bk(self%d,self%d,self%k), xi(self%d)
        integer  :: ib, nl, m, i, c, nbad
        if( pts%d /= self%d ) THROW_HARD('inconsistent data dimensions; posterior')
        call self%prior_terms(Ck, lprior)
        nbad = 0
        !$omp parallel do default(shared) private(ib,nl,m,i,c,J,h,L,y,b,Bk,logp,lse,rk,xi) schedule(static) &
        !$omp& proc_bind(close) reduction(+:nbad)
        do ib = 1, (pts%n + NLANE - 1)/NLANE
            call pts%get_lanes(ib, nl, J, h)
            do c = 1, self%k
                call lane_factor(J, h, self%mu(:,c), Ck(:,:,c), self%d, lprior(c), logp(:,c), L(:,:,:,c), y(:,:,c))
            end do
            if( .not. all(abs(logp) <= huge(0._dp)) ) nbad = nbad + 1
            do m = 1, nl
                i   = (ib-1)*NLANE + m
                lse = logsumexp(logp(m,:), rk)
                if( present(resp) ) resp(i,:) = rk
                xi = 0._dp
                do c = 1, self%k
                    call component_moments(L(m,:,:,c), y(m,:,c), self%mu(:,c), Ck(:,:,c), self%d, b(:,c), Bk(:,:,c))
                    xi = xi + rk(c)*b(:,c)
                end do
                xhat(i,:)   = xi
                xcov(:,:,i) = 0._dp
                do c = 1, self%k
                    xcov(:,:,i) = xcov(:,:,i) + rk(c)*(Bk(:,:,c) + outer(b(:,c)-xi, b(:,c)-xi, self%d))
                end do
            end do
        end do
        !$omp end parallel do
        if( nbad > 0 ) THROW_HARD('points without a finite likelihood; posterior')
    end subroutine posterior

    subroutine get_means( self, mu )
        class(xd_gmm), intent(in)  :: self
        real(dp),      intent(out) :: mu(:,:) ! (d,k)
        mu = self%mu
    end subroutine get_means

    subroutine get_covs( self, Sig )
        class(xd_gmm), intent(in)  :: self
        real(dp),      intent(out) :: Sig(:,:,:) ! (d,d,k)
        Sig = self%Sig
    end subroutine get_covs

    subroutine get_pi( self, pik )
        class(xd_gmm), intent(in)  :: self
        real(dp),      intent(out) :: pik(:) ! (k)
        pik = self%pik
    end subroutine get_pi

    ! log-likelihood (sum over points) of the last fit
    pure real(dp) function get_loglik( self )
        class(xd_gmm), intent(in) :: self
        get_loglik = self%ll
    end function get_loglik

    ! iterations of the last fit
    pure integer function get_nits( self )
        class(xd_gmm), intent(in) :: self
        get_nits = self%nits
    end function get_nits

    ! whether the last fit ended before its limit of iterations
    pure logical function converged( self )
        class(xd_gmm), intent(in) :: self
        converged = self%l_conv
    end function converged

    subroutine kill( self )
        class(xd_gmm), intent(inout) :: self
        if( self%exists )then
            deallocate(self%mu, self%Sig, self%pik)
            self%d = 0; self%k = 0; self%maxits = 0
            self%ll = 0._dp
            self%exists = .false.
        endif
    end subroutine kill

    ! K SELECTION

    ! the number of components by held-out log-likelihood: two disjoint strided halves of about
    ! nsub points together (every point when nsub >= n); for K = 1, 2, ... each half is fitted and
    ! scored on the other, and the ladder stops after two consecutive decreases or at kmax. kbest
    ! maximizes the score (mean held-out log-likelihood per point); scores beyond the stop are -huge
    subroutine xd_select_k( pts, kmax, nsub, maxits, tol, pi_min, kbest, scores )
        class(xd_points), intent(in)  :: pts
        integer,          intent(in)  :: kmax, nsub, maxits
        real(dp),         intent(in)  :: tol, pi_min
        integer,          intent(out) :: kbest
        real(dp),         intent(out) :: scores(:) ! (kmax)
        type(xd_points) :: half(2)
        logical, allocatable :: inA(:), inB(:)
        integer :: n, i, kcv, ndrop, stride, nits(2)
        logical :: conv(2)
        n = pts%n
        if( kmax < 1 .or. size(scores) < kmax ) THROW_HARD('kmax must be >= 1 and scores hold kmax entries; xd_select_k')
        allocate(inA(n), inB(n))
        stride = max(1, nint(real(n,dp)/real(max(1,nsub),dp)))
        do i = 1, n
            inA(i) = mod(i, 2*stride) == 1
            inB(i) = mod(i, 2*stride) == mod(stride + 1, 2*stride)
        end do
        call half(1)%new_subset(pts, inA)
        call half(2)%new_subset(pts, inB)
        scores = -huge(0._dp)
        ndrop  = 0
        do kcv = 1, kmax
            scores(kcv) = (fit_half(kcv, half(1), half(2), nits(1), conv(1)) + &
                &fit_half(kcv, half(2), half(1), nits(2), conv(2))) / real(half(1)%n + half(2)%n,dp)
            write(logfhandle,'(A,I2,A,F14.6,A,I0,A,I0,A)') '>>> XD K=', kcv, '  held-out loglik/point=', scores(kcv), &
                &'  iterations=', nits(1), ', ', nits(2), trim(merge('                 ', ' (limit reached) ', all(conv)))
            call flush(logfhandle)
            if( kcv >= 2 )then
                if( scores(kcv) < scores(kcv-1) )then
                    ndrop = ndrop + 1
                else
                    ndrop = 0
                endif
                if( ndrop >= 2 ) exit
            endif
        end do
        kbest = maxloc(scores(1:min(kcv,kmax)), dim=1)
        call half(1)%kill
        call half(2)%kill
        deallocate(inA, inB)

    contains

        ! fit nk components on the points sel, return the log-likelihood of the points tst
        real(dp) function fit_half( nk, sel, tst, nit, conv ) result( ll_held )
            integer,          intent(in)  :: nk
            class(xd_points), intent(in)  :: sel, tst
            integer,          intent(out) :: nit
            logical,          intent(out) :: conv
            type(xd_gmm) :: xd
            call xd%new(pts%d, nk, maxits, tol, pi_min)
            call xd%init(sel)
            call xd%fit(sel)
            ll_held = xd%loglik(tst)
            nit     = xd%get_nits()
            conv    = xd%converged()
            call xd%kill
        end function fit_half

    end subroutine xd_select_k

    ! NUMERICS

    ! for a block of points: lprior plus the part of log N(x; R mu, R Sigma R' + N) that depends on the component, from
    ! the information J, h and Sigma = C C'; the Cholesky factor L of M = I + C' J C and y = L^-1 C' (h - J mu)
    pure subroutine lane_factor( J, h, muk, C, d, lprior, logp, L, y )
        integer,  intent(in)  :: d
        real(dp), intent(in)  :: J(NLANE,d,d), h(NLANE,d), muk(d), C(d,d), lprior
        real(dp), intent(out) :: logp(NLANE), L(NLANE,d,d), y(NLANE,d)
        real(dp) :: JC(NLANE,d), g(NLANE,d), rdiag(NLANE)
        integer  :: p, q, r, i
        ! the lower triangle of M by columns, C being lower triangular
        do q = 1, d
            JC       = 0._dp
            L(:,:,q) = 0._dp
            do r = q, d
                do p = q, d
                    !$omp simd
                    do i = 1, NLANE
                        JC(i,p) = JC(i,p) + J(i,p,r)*C(r,q)
                    end do
                end do
            end do
            do r = q, d
                do p = q, r
                    !$omp simd
                    do i = 1, NLANE
                        L(i,p,q) = L(i,p,q) + C(r,p)*JC(i,r)
                    end do
                end do
            end do
            L(:,q,q) = L(:,q,q) + 1._dp
        end do
        g = h
        do q = 1, d
            do p = 1, d
                !$omp simd
                do i = 1, NLANE
                    g(i,p) = g(i,p) - J(i,p,q)*muk(q)
                end do
            end do
        end do
        logp = 0._dp
        y    = 0._dp
        do q = 1, d
            logp = logp + 0.5_dp*muk(q)*(h(:,q) + g(:,q))
            do p = 1, q
                y(:,p) = y(:,p) + C(q,p)*g(:,q)
            end do
        end do
        ! factor M in place and solve forward
        do q = 1, d
            do r = 1, q - 1
                do p = q, d
                    !$omp simd
                    do i = 1, NLANE
                        L(i,p,q) = L(i,p,q) - L(i,p,r)*L(i,q,r)
                    end do
                end do
            end do
            L(:,q,q) = sqrt(L(:,q,q))
            logp     = logp - log(L(:,q,q))
            rdiag    = 1._dp/L(:,q,q)
            y(:,q)   = y(:,q)*rdiag
            logp     = logp + 0.5_dp*y(:,q)**2
            do p = q + 1, d
                L(:,p,q) = L(:,p,q)*rdiag
                y(:,p)   = y(:,p) - L(:,p,q)*y(:,q)
            end do
        end do
        logp = logp + lprior
    end subroutine lane_factor

    ! adds a block's r w and, on the lower triangle, r (M^-1 + w w') to the sums, w = L'^-1 y
    pure subroutine lane_sums( L, y, r, d, sb, sBB )
        integer,  intent(in)    :: d
        real(dp), intent(in)    :: L(NLANE,d,d), y(NLANE,d), r(NLANE)
        real(dp), intent(inout) :: sb(NLANE,d), sBB(NLANE,d,d)
        real(dp) :: X(NLANE,d,d), w(NLANE,d), rx(NLANE)
        integer  :: i, p, q, k
        ! X = L^-1 by columns, w = X' y
        do q = 1, d
            X(:,q:d,q) = 0._dp
            X(:,q,q)   = 1._dp
            w(:,q)     = 0._dp
            do k = q, d
                X(:,k,q) = X(:,k,q)/L(:,k,k)
                w(:,q)   = w(:,q) + X(:,k,q)*y(:,k)
                do p = k + 1, d
                    !$omp simd
                    do i = 1, NLANE
                        X(i,p,q) = X(i,p,q) - L(i,p,k)*X(i,k,q)
                    end do
                end do
            end do
        end do
        do q = 1, d
            rx      = r*w(:,q)
            sb(:,q) = sb(:,q) + rx
            do p = q, d
                sBB(:,p,q) = sBB(:,p,q) + rx*w(:,p)
            end do
        end do
        ! M^-1 = X' X
        do k = 1, d
            do q = 1, k
                rx = r*X(:,k,q)
                do p = q, k
                    !$omp simd
                    do i = 1, NLANE
                        sBB(i,p,q) = sBB(i,p,q) + X(i,k,p)*rx(i)
                    end do
                end do
            end do
        end do
    end subroutine lane_sums

    ! mean and covariance of v given x under one component, from the L and y of lane_factor: mu + C w and C M^-1 C'
    pure subroutine component_moments( L, y, muk, C, d, bvec, Bcov )
        integer,  intent(in)  :: d
        real(dp), intent(in)  :: L(d,d), y(d), muk(d), C(d,d)
        real(dp), intent(out) :: bvec(d), Bcov(d,d)
        real(dp) :: w(d), W1(d,d)
        integer  :: q
        call chol_backward(L, y, w, d)
        bvec = muk + matmul(C, w)
        do q = 1, d
            call chol_forward(L, C(q,:), W1(:,q), d)
        end do
        Bcov = matmul(transpose(W1), W1)
    end subroutine component_moments

    pure function outer( u, v, d ) result( M )
        integer,  intent(in) :: d
        real(dp), intent(in) :: u(d), v(d)
        real(dp) :: M(d,d)
        integer  :: q
        do q = 1, d
            M(:,q) = u*v(q)
        end do
    end function outer

    ! clips a symmetric matrix to eigenvalues >= ridge (Jacobi)
    subroutine psd_clip( S, d, ridge )
        integer,  intent(in)    :: d
        real(dp), intent(inout) :: S(d,d)
        real(dp), intent(in)    :: ridge
        real(dp) :: A(d,d), ev(d), evec(d,d)
        integer  :: nrot, q
        A = S
        call jacobi(A, d, d, ev, evec, nrot)
        do q = 1, d
            ev(q) = max(ev(q), ridge)
        end do
        S = 0._dp
        do q = 1, d
            S = S + ev(q)*outer(evec(:,q), evec(:,q), d)
        end do
        S = 0.5_dp*(S + transpose(S))
    end subroutine psd_clip

end module simple_xd_gmm
