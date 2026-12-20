!@descr: padded reconstruction transforms and PCG vectors resident on the MLX GPU for one half at a time
module simple_rec_device_mlx
use, intrinsic :: iso_fortran_env, only: int64, real64
use omp_lib,                       only: omp_get_wtime
use simple_gpu_device,             only: gpu_session
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_VOLUMES, GPU_FETCHED_VOLUMES, GPU_FETCHED_SOLVE_SUMS, &
    &GPU_START_DEVICE
use simple_rec_device,             only: rec_device, pcg_step_norms
use mlxf,                          only: mlx_array, mlx_from, mlx_to, mlx_eval, mlx_rfftn, mlx_irfftn, mlx_slice, mlx_zeros_like, &
    &mlx_last_error, MLX_FFT_NORMS, &
    &mlx_reset_peak_memory, mlx_peak_memory, mlx_active_memory, mlx_cache_memory, &
    &mlx_fftshift, mlx_is_live, sum, real, cmplx, reshape, abs, merge
implicit none
private
public :: rec_device_mlx

integer(int64), parameter :: REAL_BYTES = 4_int64 ! a default real, the device's element

type, extends(rec_device) :: rec_device_mlx
    private
    type(gpu_traffic), pointer :: traffic => null()
    type(gpu_session), pointer :: session => null()
    integer                    :: n, m
    real                       :: lambda
    type(mlx_array)            :: b, x, khat, env, pre, mask, r, p, hp, z
  contains
    procedure :: new
    procedure :: fold_rhs
    procedure :: finalize_kernel
    procedure :: filter
    procedure :: load
    procedure :: set_weights
    procedure :: norms
    procedure :: residual
    procedure :: zero_start
    procedure :: rescale
    procedure :: precondition
    procedure :: first_direction
    procedure :: direction
    procedure :: curvature
    procedure :: advance
    procedure :: finish
    procedure :: kill
    procedure, private :: apply_normal
    procedure, private :: apply_precond
    procedure, private :: clear_vectors
    procedure, private :: sent
    procedure, private :: fetch
    procedure, private :: evaluate
    procedure, private :: total
end type

contains

    subroutine new(self, session, padded, cache, traffic, status, message)
        class(rec_device_mlx),          intent(inout) :: self
        type(gpu_session), target,      intent(inout) :: session
        integer,                        intent(in)    :: padded
        integer(int64),                 intent(in)    :: cache
        integer,                        intent(out)   :: status
        character(len=:),  allocatable, intent(out)   :: message
        type(gpu_traffic), target,      intent(inout) :: traffic
        type(mlx_array) :: seed, spectrum, trial
        real(real64)    :: t0
        self%session => session
        if( .not. session%is_open() )then
            status  = 1
            message = 'no GPU session holds the GPU'
            return
        endif
        t0 = omp_get_wtime()
        self%traffic => traffic
        call mlx_reset_peak_memory()
        call session%set_cache_limit(cache)
        ! Exercise both transforms at the requested size while auto can still take the host route.
        seed     = mlx_from(reshape([1.0], [1,1,1]))
        spectrum = mlx_rfftn(seed, n=[padded,padded,padded])
        trial    = mlx_irfftn(spectrum, n=[padded,padded,padded])
        call mlx_eval(trial, status=status)
        call traffic%called(4)
        call traffic%add_startup(GPU_START_DEVICE, omp_get_wtime() - t0)
        message = ''
        if( status /= 0 ) message = 'padded reconstruction FFT: '//mlx_last_error()
    end subroutine

    subroutine fold_rhs(self, packed, rhs)
        class(rec_device_mlx), intent(inout) :: self
        complex, contiguous,   intent(in)    :: packed(:,:,:)
        real,    contiguous,   intent(out)   :: rhs(:,:,:)
        type(mlx_array) :: spectrum, volume, centered, crop
        real(real64)    :: t0
        integer         :: m, lo(3)
        m        = size(packed,2)
        lo       = (m - shape(rhs)) / 2 + 1
        t0       = omp_get_wtime()
        spectrum = mlx_from(packed)
        call self%sent(2_int64 * REAL_BYTES * size(packed, kind=int64), 1, t0)
        volume   = mlx_irfftn(spectrum, n=[m,m,m], norm=MLX_FFT_NORMS%forward)
        centered = mlx_fftshift(volume)
        crop     = mlx_slice(centered, lo, lo + shape(rhs) - 1)
        call self%fetch(rhs, crop, GPU_FETCHED_VOLUMES)
    end subroutine

    subroutine finalize_kernel(self, kernel, dep, floor)
        class(rec_device_mlx), intent(inout) :: self
        real, contiguous,      intent(inout) :: kernel(:,:,:)
        real,                  intent(in)    :: dep(:), floor
        type(mlx_array) :: d, line, envelope, psf, divided, spectrum, result
        real(real64)    :: t0
        integer         :: m
        m  = size(dep)
        t0 = omp_get_wtime()
        d  = mlx_from(kernel)
        call self%sent(REAL_BYTES * size(kernel, kind=int64), 1, t0)
        psf = mlx_irfftn(cmplx(d, mlx_zeros_like(d)), n=[m,m,m])
        ! SIMPLE tabulates its envelope around the central voxel. The MLX inverse starts at the origin.
        t0   = omp_get_wtime()
        line = mlx_from(cshift(dep, m/2))
        call self%sent(REAL_BYTES * int(m, int64), 1, t0)
        envelope = reshape(line,[m,1,1]) * reshape(line,[1,m,1]) * reshape(line,[1,1,m])
        divided = merge(psf / envelope, mlx_zeros_like(psf), abs(envelope) > floor)
        spectrum = mlx_rfftn(divided)
        result = real(spectrum)
        call self%fetch(kernel, result, GPU_FETCHED_VOLUMES)
    end subroutine

    subroutine load(self, b, x, khat, lambda, ml_prior)
        class(rec_device_mlx),      intent(inout) :: self
        real, contiguous,           intent(in)    :: b(:,:,:), x(:,:,:), khat(:,:,:)
        real,                       intent(in)    :: lambda
        real, optional, contiguous, intent(in)    :: ml_prior(:,:,:)
        integer(int64) :: nbytes
        real(real64)   :: t0
        integer        :: ncopies
        call self%clear_vectors()
        self%n = size(b,1)
        self%m = size(khat,2)
        self%lambda = lambda
        t0      = omp_get_wtime()
        self%b = mlx_from(b)
        self%x = mlx_from(x)
        self%khat = mlx_from(khat)
        nbytes  = REAL_BYTES * (size(b, kind=int64) + size(x, kind=int64) + size(khat, kind=int64))
        ncopies = 3
        if( present(ml_prior) )then
            self%khat = self%khat + mlx_from(ml_prior)
            nbytes    = nbytes + REAL_BYTES * size(ml_prior, kind=int64)
            ncopies   = 4
        endif
        call self%sent(nbytes, ncopies, t0)
    end subroutine

    subroutine set_weights(self, env, precond, mask)
        class(rec_device_mlx),      intent(inout) :: self
        real, contiguous,           intent(in)    :: env(:,:,:)
        real, optional, contiguous, intent(in)    :: precond(:,:,:), mask(:,:,:)
        integer(int64) :: nbytes
        real(real64)   :: t0
        integer        :: ncopies
        t0      = omp_get_wtime()
        nbytes  = 0_int64
        ncopies = 0
        if( present(precond) )then
            self%env = mlx_from(env)
            self%pre = mlx_from(precond)
            nbytes   = REAL_BYTES * (size(env, kind=int64) + size(precond, kind=int64))
            ncopies  = 2
        endif
        if( present(mask) )then
            self%mask = mlx_from(mask)
            nbytes    = nbytes + REAL_BYTES * size(mask, kind=int64)
            ncopies   = ncopies + 1
        endif
        if( ncopies > 0 ) call self%sent(nbytes, ncopies, t0)
    end subroutine

    ! A translation of both the embedding and crop commutes with the Fourier multiplier.
    function convolve(v, diagonal, n, m) result(crop)
        type(mlx_array), intent(in) :: v, diagonal
        integer,         intent(in) :: n, m
        type(mlx_array) :: spectrum, padded, crop
        spectrum = mlx_rfftn(v, n=[m,m,m])
        padded   = mlx_irfftn(spectrum * diagonal, n=[m,m,m])
        crop     = mlx_slice(padded, [1,1,1], [n,n,n])
    end function

    subroutine filter(self, x, diagonal)
        class(rec_device_mlx), intent(inout) :: self
        real, contiguous,      intent(inout) :: x(:,:,:)
        real, contiguous,      intent(in)    :: diagonal(:,:,:)
        type(mlx_array) :: xv, dv, result
        real(real64)    :: t0
        t0 = omp_get_wtime()
        xv = mlx_from(x)
        dv = mlx_from(diagonal)
        call self%sent(REAL_BYTES * (size(x, kind=int64) + size(diagonal, kind=int64)), 2, t0)
        result = convolve(xv, dv, size(x,1), size(diagonal,2))
        call self%fetch(x, result, GPU_FETCHED_VOLUMES)
    end subroutine

    function apply_normal(self, v) result(hv)
        class(rec_device_mlx), intent(in) :: self
        type(mlx_array),       intent(in) :: v
        type(mlx_array) :: u, hv
        u = v
        if( mlx_is_live(self%mask) ) u = v * self%mask
        hv = convolve(u, self%khat, self%n, self%m) + self%lambda * u
        if( mlx_is_live(self%mask) ) hv = hv * self%mask
    end function

    subroutine apply_precond(self)
        class(rec_device_mlx), intent(inout) :: self
        if( mlx_is_live(self%pre) )then
            self%z = convolve(self%env * self%r, self%pre, self%n, self%m) * self%env
        else
            self%z = self%r
        endif
        if( mlx_is_live(self%mask) ) self%z = self%z * self%mask
    end subroutine

    ! One float32 sum per x-line. Only those partials cross to the host for the double sum.
    function lines(a,b) result(d)
        type(mlx_array), intent(in) :: a, b
        type(mlx_array) :: d
        d = sum(a*b, dim=1)
    end function

    function total(self, d) result(value)
        class(rec_device_mlx), intent(inout) :: self
        type(mlx_array),       intent(in)    :: d
        real(real64) :: value
        real, allocatable :: partials(:)
        allocate(partials(d%size()))
        call self%fetch(partials, d, GPU_FETCHED_SOLVE_SUMS)
        value = sum(real(partials, real64))
    end function

    subroutine norms(self, bb, xx)
        class(rec_device_mlx), intent(inout) :: self
        real(real64),          intent(out)   :: bb, xx
        type(mlx_array) :: db, dx
        db = lines(self%b,self%b)
        dx = lines(self%x,self%x)
        call self%evaluate([db,dx])
        bb = self%total(db)
        xx = self%total(dx)
    end subroutine

    subroutine residual(self, warm, rr, hh, bh)
        class(rec_device_mlx), intent(inout) :: self
        logical,               intent(in)    :: warm
        real(real64),          intent(out)   :: rr, hh, bh
        type(mlx_array) :: dr, dh, dbh
        if( warm )then
            self%hp = self%apply_normal(self%x)
            self%r  = self%b - self%hp
            dh  = lines(self%hp,self%hp)
            dbh = lines(self%b,self%hp)
            dr  = lines(self%r,self%r)
            call self%evaluate([self%hp,self%r,dh,dbh,dr])
            hh = self%total(dh)
            bh = self%total(dbh)
        else
            self%r = self%b
            dr = lines(self%r,self%r)
            hh = 0.0_real64
            bh = 0.0_real64
        endif
        rr = self%total(dr)
    end subroutine

    subroutine zero_start(self)
        class(rec_device_mlx), intent(inout) :: self
        self%x = mlx_zeros_like(self%b)
        self%r = self%b
    end subroutine

    subroutine rescale(self, scale, rr, xx)
        class(rec_device_mlx), intent(inout) :: self
        real,                  intent(in)    :: scale
        real(real64),          intent(out)   :: rr, xx
        type(mlx_array) :: dr, dx
        self%x  = scale * self%x
        self%hp = scale * self%hp
        self%r  = self%b - self%hp
        dr = lines(self%r,self%r)
        dx = lines(self%x,self%x)
        call self%evaluate([self%x,self%r,dr,dx])
        rr = self%total(dr)
        xx = self%total(dx)
    end subroutine

    function precondition(self) result(value)
        class(rec_device_mlx), intent(inout) :: self
        real(real64)    :: value
        type(mlx_array) :: d
        call self%apply_precond()
        d = lines(self%r,self%z)
        call self%evaluate([self%z,d])
        value = self%total(d)
    end function

    subroutine first_direction(self)
        class(rec_device_mlx), intent(inout) :: self
        self%p = self%z
    end subroutine

    subroutine direction(self, beta)
        class(rec_device_mlx), intent(inout) :: self
        real,                  intent(in)    :: beta
        self%p = self%z + beta * self%p
    end subroutine

    function curvature(self) result(value)
        class(rec_device_mlx), intent(inout) :: self
        real(real64)    :: value
        type(mlx_array) :: d
        self%hp = self%apply_normal(self%p)
        d = lines(self%p,self%hp)
        call self%evaluate([self%p,self%hp,d])
        value = self%total(d)
    end function

    subroutine advance(self, alpha, replace, need_z, norms)
        class(rec_device_mlx), intent(inout) :: self
        real,                  intent(in)    :: alpha
        logical,               intent(in)    :: replace, need_z
        type(pcg_step_norms),  intent(out)   :: norms
        type(mlx_array) :: dr, dx, dp, dz
        self%x = self%x + alpha * self%p
        if( replace )then
            self%r = self%b - self%apply_normal(self%x)
        else
            self%r = self%r - alpha * self%hp
        endif
        dr = lines(self%r,self%r)
        dx = lines(self%x,self%x)
        dp = lines(self%p,self%p)
        if( need_z )then
            call self%apply_precond()
            dz = lines(self%r,self%z)
            call self%evaluate([self%x,self%r,self%z,dr,dx,dp,dz])
            norms%rz = self%total(dz)
        else
            call self%evaluate([self%x,self%r,dr,dx,dp])
            norms%rz = 0.0_real64
        endif
        norms%rr = self%total(dr)
        norms%xx = self%total(dx)
        norms%pp = self%total(dp)
    end subroutine

    subroutine finish(self, x)
        class(rec_device_mlx), intent(inout) :: self
        real, contiguous,      intent(out)   :: x(:,:,:)
        call self%fetch(x, self%x, GPU_FETCHED_VOLUMES)
        call self%clear_vectors()
    end subroutine

    subroutine clear_vectors(self)
        class(rec_device_mlx), intent(inout) :: self
        call self%b%kill()
        call self%x%kill()
        call self%khat%kill()
        call self%env%kill()
        call self%pre%kill()
        call self%mask%kill()
        call self%r%kill()
        call self%p%kill()
        call self%hp%kill()
        call self%z%kill()
    end subroutine

    ! Uploads of nbytes begun at t0 on the pass's record. The device's copies and evaluations, the points where the
    ! host meets the library, are the calls it counts
    subroutine sent(self, nbytes, ncopies, t0)
        class(rec_device_mlx), intent(inout) :: self
        integer(int64),        intent(in)    :: nbytes
        integer,               intent(in)    :: ncopies
        real(real64),          intent(in)    :: t0
        if( .not. associated(self%traffic) ) return
        call self%traffic%called(ncopies)
        call self%traffic%add_sent(GPU_SENT_VOLUMES, nbytes)
        call self%traffic%add_copies(omp_get_wtime() - t0)
    end subroutine

    ! a evaluated, then copied into host: the evaluation is the pass's wait, the copy alone its copy seconds
    subroutine fetch(self, host, a, what)
        class(rec_device_mlx), intent(inout) :: self
        real, contiguous,      intent(inout) :: host(..)
        type(mlx_array),       intent(in)    :: a
        integer,               intent(in)    :: what
        real(real64) :: t0, t1
        t0 = omp_get_wtime()
        call mlx_eval(a)
        t1 = omp_get_wtime()
        call mlx_to(host, a)
        if( .not. associated(self%traffic) ) return
        call self%traffic%called(2)
        call self%traffic%add_wait(t1 - t0)
        call self%traffic%add_copies(omp_get_wtime() - t1)
        call self%traffic%add_fetched(what, REAL_BYTES * size(host, kind=int64))
    end subroutine

    ! the device's work up to the arrays a, waited for
    subroutine evaluate(self, a)
        class(rec_device_mlx), intent(inout) :: self
        type(mlx_array),       intent(in)    :: a(:)
        real(real64) :: t0
        t0 = omp_get_wtime()
        call mlx_eval(a)
        if( .not. associated(self%traffic) ) return
        call self%traffic%called(1)
        call self%traffic%add_wait(omp_get_wtime() - t0)
    end subroutine

    subroutine kill(self)
        class(rec_device_mlx), intent(inout) :: self
        if( associated(self%traffic) )then
            call self%traffic%note_memory(mlx_peak_memory(), mlx_active_memory(), cache=mlx_cache_memory())
            nullify(self%traffic)
        endif
        call self%clear_vectors()
        self%session => null()
    end subroutine
end module simple_rec_device_mlx
