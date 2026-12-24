!@descr: padded reconstruction transforms and PCG vectors resident on the MLX GPU for one half at a time
module simple_rec_device_mlx
use, intrinsic :: iso_fortran_env, only: int64, real64
use omp_lib,                       only: omp_get_wtime
use simple_gpu_device,             only: gpu_session
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_VOLUMES, GPU_FETCHED_VOLUMES, GPU_FETCHED_SOLVE_SUMS, &
    &GPU_START_DEVICE
use simple_rec_device,             only: rec_device, pcg_step_norms, REC_HELD_SLOTS, rec_device_buffer_bytes
use simple_gpu_array_device,       only: gpu_array
use simple_gpu_array_mlx,          only: hold_array
use simple_error,                  only: simple_exception
use mlxf,                          only: mlx_array, mlx_from, mlx_to, mlx_eval, mlx_async_eval, mlx_rfftn, mlx_irfftn, mlx_slice, mlx_zeros_like, mlx_ones_like, &
    &mlx_last_error, MLX_FFT_NORMS, &
    &mlx_reset_peak_memory, mlx_peak_memory, mlx_active_memory, mlx_cache_memory, &
    &mlx_fftshift, mlx_is_live, sum, real, cmplx, reshape, abs, merge
implicit none
private
public :: rec_device_mlx
#include "simple_local_flags.inc"

integer(int64), parameter :: REAL_BYTES = 4_int64 ! a default real, the device's element

type, extends(rec_device) :: rec_device_mlx
    private
    type(gpu_traffic), pointer :: traffic => null()
    type(gpu_session), pointer :: session => null()
    integer                    :: n, m
    real                       :: lambda
    type(mlx_array)            :: b, x, khat, env, pre, mask, r, p, hp, z
    type(mlx_array)            :: window  ! a kept load's soft output window: the shipped map is window times x
    ! the operators kept from their finalize to their last solve: a slot's right-hand side before its support, its
    ! calibrated kernel and its preconditioner, under the slot's token; the envelope and its inverse of box held_n
    type(mlx_array)            :: held_b(REC_HELD_SLOTS), held_k(REC_HELD_SLOTS), held_pre(REC_HELD_SLOTS)
    type(mlx_array)            :: held_env, held_invenv
    integer(int64)             :: tokens(REC_HELD_SLOTS) = 0_int64, ntokens = 0_int64
    integer                    :: held_n = 0, held_m = 0
    logical                    :: l_hold = .false.
    type(mlx_array)            :: started ! a step started and not yet waited for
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
    procedure :: holds
    procedure :: allow_hold
    procedure :: fold_rhs_held
    procedure :: finalize_kernel_held
    procedure :: hold_weights
    procedure :: load_held
    procedure :: finish_kept
    procedure :: held_kernel_sums
    procedure :: release_held
    procedure, private :: check_held
    procedure, private :: apply_normal
    procedure, private :: apply_precond
    procedure, private :: clear_vectors
    procedure, private :: sent
    procedure, private :: fetch
    procedure, private :: evaluate
    procedure, private :: start
    procedure, private :: settle
    procedure, private :: total
end type

contains

    subroutine new(self, session, padded, cache, traffic, status, message, proven)
        class(rec_device_mlx),          intent(inout) :: self
        type(gpu_session), target,      intent(inout) :: session
        integer,                        intent(in)    :: padded
        integer(int64),                 intent(in)    :: cache
        integer,                        intent(out)   :: status
        character(len=:),  allocatable, intent(out)   :: message
        type(gpu_traffic), target,      intent(inout) :: traffic
        logical,           optional,    intent(in)    :: proven ! the size's transforms ran before: started, not waited for
        type(mlx_array) :: seed, spectrum, trial
        real(real64)    :: t0
        logical         :: l_proven
        l_proven = .false.
        if( present(proven) ) l_proven = proven
        self%session => session
        if( .not. session%is_open() )then
            status  = 1
            message = 'no GPU session holds the GPU'
            return
        endif
        t0 = omp_get_wtime()
        self%traffic => traffic
        call mlx_reset_peak_memory()
        call session%set_cache_limit(cache,rec_device_buffer_bytes(padded),traffic)
        ! Exercise both transforms at the requested size while auto can still take the host route.
        seed     = mlx_from(reshape([1.0], [1,1,1]))
        spectrum = mlx_rfftn(seed, n=[padded,padded,padded])
        trial    = mlx_irfftn(spectrum, n=[padded,padded,padded])
        if( l_proven )then
            status = 0
            call self%start(trial)
        else
            call mlx_eval(trial, status=status)
        endif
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
        call self%settle()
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
        call self%settle()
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
        call self%settle()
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

    logical function holds(self)
        class(rec_device_mlx), intent(in) :: self
        holds = self%l_hold
    end function holds

    subroutine allow_hold(self, l_allow)
        class(rec_device_mlx), intent(inout) :: self
        logical,               intent(in)    :: l_allow
        self%l_hold = l_allow
        if( .not. l_allow ) call self%release_held(0)
    end subroutine allow_hold

    ! the slot is one of the device's and, with a token, holds what the token names: another half's or an earlier
    ! operator's arrays never pass for the caller's
    subroutine check_held(self, slot, token)
        class(rec_device_mlx),    intent(in) :: self
        integer,                  intent(in) :: slot
        integer(int64), optional, intent(in) :: token
        if( .not. self%l_hold ) THROW_HARD('the device was not allowed to keep operators')
        if( slot < 1 .or. slot > REC_HELD_SLOTS ) THROW_HARD('no such slot of kept operators')
        if( present(token) )then
            if( token < 1_int64 .or. token /= self%tokens(slot) ) THROW_HARD('the slot keeps another operator than the caller''s')
        endif
    end subroutine check_held

    ! fold_rhs with the cropped volume times the inverse envelope left in the slot, started here and waited for by the
    ! next step, so that no two steps' big transients are live
    subroutine fold_rhs_held(self, slot, packed, invenv, token)
        class(rec_device_mlx), intent(inout) :: self
        integer,               intent(in)    :: slot
        complex, contiguous,   intent(in)    :: packed(:,:,:)
        real,    contiguous,   intent(in)    :: invenv(:,:,:)
        integer(int64),        intent(out)   :: token
        type(mlx_array) :: spectrum, volume, centered, crop
        real(real64)    :: t0
        integer         :: m, n, lo(3)
        call self%check_held(slot)
        call self%settle()
        call self%release_held(slot)
        m  = size(packed,2)
        n  = size(invenv,1)
        lo = (m - shape(invenv)) / 2 + 1
        if( self%held_n /= n )then
            ! another box: the envelopes of the last one are not this one's
            call self%held_env%kill()
            call self%held_invenv%kill()
            self%held_n = n
        endif
        if( .not. mlx_is_live(self%held_invenv) )then
            t0 = omp_get_wtime()
            self%held_invenv = mlx_from(invenv)
            call self%sent(REAL_BYTES * size(invenv, kind=int64), 1, t0)
        endif
        t0       = omp_get_wtime()
        spectrum = mlx_from(packed)
        call self%sent(2_int64 * REAL_BYTES * size(packed, kind=int64), 1, t0)
        volume   = mlx_irfftn(spectrum, n=[m,m,m], norm=MLX_FFT_NORMS%forward)
        centered = mlx_fftshift(volume)
        crop     = mlx_slice(centered, lo, lo + shape(invenv) - 1)
        self%held_b(slot) = crop * self%held_invenv
        call self%start(self%held_b(slot))
        self%ntokens      = self%ntokens + 1_int64
        self%tokens(slot) = self%ntokens
        token             = self%ntokens
    end subroutine fold_rhs_held

    ! finalize_kernel with the corrected kernel times scale left in the slot, started as fold_rhs_held
    subroutine finalize_kernel_held(self, slot, token, kernel, dep, floor, scale)
        class(rec_device_mlx), intent(inout) :: self
        integer,               intent(in)    :: slot
        integer(int64),        intent(in)    :: token
        real, contiguous,      intent(in)    :: kernel(:,:,:)
        real,                  intent(in)    :: dep(:), floor, scale
        type(mlx_array) :: d, line, envelope, psf, divided, spectrum, result
        real(real64)    :: t0
        integer         :: m
        call self%check_held(slot, token)
        call self%settle()
        m  = size(dep)
        t0 = omp_get_wtime()
        d  = mlx_from(kernel)
        call self%sent(REAL_BYTES * size(kernel, kind=int64), 1, t0)
        psf  = mlx_irfftn(cmplx(d, mlx_zeros_like(d)), n=[m,m,m])
        t0   = omp_get_wtime()
        line = mlx_from(cshift(dep, m/2))
        call self%sent(REAL_BYTES * int(m, int64), 1, t0)
        envelope = reshape(line,[m,1,1]) * reshape(line,[1,m,1]) * reshape(line,[1,1,m])
        divided  = merge(psf / envelope, mlx_zeros_like(psf), abs(envelope) > floor)
        spectrum = mlx_rfftn(divided)
        result   = real(spectrum)
        call self%held_k(slot)%kill()
        self%held_k(slot) = result * scale
        self%held_m       = m
        call self%start(self%held_k(slot))
    end subroutine finalize_kernel_held

    subroutine hold_weights(self, slot, token, env, precond)
        class(rec_device_mlx), intent(inout) :: self
        integer,               intent(in)    :: slot
        integer(int64),        intent(in)    :: token
        real, contiguous,      intent(in)    :: env(:,:,:), precond(:,:,:)
        integer(int64) :: nbytes
        real(real64)   :: t0
        integer        :: ncopies
        call self%check_held(slot, token)
        if( size(env,1) /= self%held_n ) THROW_HARD('the envelope is not of the kept operators'' box')
        t0      = omp_get_wtime()
        nbytes  = REAL_BYTES * size(precond, kind=int64)
        ncopies = 1
        if( .not. mlx_is_live(self%held_env) )then
            self%held_env = mlx_from(env)
            nbytes        = nbytes + REAL_BYTES * size(env, kind=int64)
            ncopies       = 2
        endif
        call self%held_pre(slot)%kill()
        self%held_pre(slot) = mlx_from(precond)
        call self%sent(nbytes, ncopies, t0)
    end subroutine hold_weights

    subroutine load_held(self, slot, token, x, cold, lambda, window, ml_prior)
        class(rec_device_mlx),      intent(inout) :: self
        integer,                    intent(in)    :: slot
        integer(int64),             intent(in)    :: token
        real, contiguous,           intent(in)    :: x(:,:,:)
        logical,                    intent(in)    :: cold
        real,                       intent(in)    :: lambda
        real, optional, contiguous, intent(in)    :: window(:,:,:), ml_prior(:,:,:)
        integer(int64) :: nbytes
        real(real64)   :: t0
        integer        :: ncopies
        call self%check_held(slot, token)
        call self%settle()
        if( .not. mlx_is_live(self%held_b(slot)) .or. .not. mlx_is_live(self%held_k(slot)) .or.&
            &.not. mlx_is_live(self%held_pre(slot)) ) THROW_HARD('the slot''s operator is not whole')
        call self%clear_vectors()
        self%n      = size(x,1)
        self%m      = self%held_m
        self%lambda = lambda
        t0      = omp_get_wtime()
        nbytes  = 0_int64
        ncopies = 0
        if( cold )then
            self%x = mlx_zeros_like(self%held_b(slot))
        else
            self%x  = mlx_from(x)
            nbytes  = REAL_BYTES * size(x, kind=int64)
            ncopies = 1
        endif
        if( present(window) )then
            ! the support is where the window is positive
            self%window = mlx_from(window)
            self%mask   = merge(mlx_ones_like(self%window), mlx_zeros_like(self%window), self%window > 0.0)
            self%b      = self%held_b(slot) * self%mask
            nbytes      = nbytes + REAL_BYTES * size(window, kind=int64)
            ncopies     = ncopies + 1
        else
            self%b = self%held_b(slot)
        endif
        if( present(ml_prior) )then
            self%khat = self%held_k(slot) + mlx_from(ml_prior)
            nbytes    = nbytes + REAL_BYTES * size(ml_prior, kind=int64)
            ncopies   = ncopies + 1
        else
            self%khat = self%held_k(slot)
        endif
        self%env = self%held_env
        self%pre = self%held_pre(slot)
        if( ncopies > 0 ) call self%sent(nbytes, ncopies, t0)
    end subroutine load_held

    ! The fetched solution stays on the device in kept as the map the host ships, the kept load's window times
    ! it, for another device of this library
    subroutine finish_kept(self, x, kept)
        class(rec_device_mlx),         intent(inout) :: self
        real,             contiguous,  intent(out)   :: x(:,:,:)
        class(gpu_array), allocatable, intent(inout) :: kept
        type(mlx_array) :: shipped
        call self%fetch(x, self%x, GPU_FETCHED_VOLUMES)
        if( self%l_hold )then
            if( mlx_is_live(self%window) )then
                shipped = self%x * self%window
                call self%evaluate([shipped])
            else
                shipped = self%x
            endif
            call hold_array(kept, shipped, 1, REAL_BYTES * size(x, kind=int64))
            call shipped%kill()
        else if( allocated(kept) )then
            call kept%kill
            deallocate(kept)
        endif
        call self%clear_vectors()
    end subroutine finish_kept

    ! per x-line float32 partials of both sums, added on the host in double
    subroutine held_kernel_sums(self, slot, token, ml_prior, sum_abs, sum_sq)
        class(rec_device_mlx), intent(inout) :: self
        integer,               intent(in)    :: slot
        integer(int64),        intent(in)    :: token
        real, contiguous,      intent(in)    :: ml_prior(:,:,:)
        real(real64),          intent(out)   :: sum_abs, sum_sq
        type(mlx_array) :: prior, kept, da, ds
        real(real64)    :: t0
        call self%check_held(slot, token)
        if( .not. mlx_is_live(self%held_k(slot)) ) THROW_HARD('the slot keeps no kernel')
        t0    = omp_get_wtime()
        prior = mlx_from(ml_prior)
        call self%sent(REAL_BYTES * size(ml_prior, kind=int64), 1, t0)
        kept = merge(self%held_k(slot), mlx_zeros_like(prior), prior > 0.0)
        da   = sum(abs(kept), dim=1)
        ds   = sum(kept * kept, dim=1)
        call self%evaluate([da,ds])
        sum_abs = self%total(da)
        sum_sq  = self%total(ds)
    end subroutine held_kernel_sums

    subroutine release_held(self, slot)
        class(rec_device_mlx), intent(inout) :: self
        integer,               intent(in)    :: slot
        integer :: i
        call self%settle()
        do i = 1, REC_HELD_SLOTS
            if( slot /= 0 .and. slot /= i ) cycle
            call self%held_b(i)%kill()
            call self%held_k(i)%kill()
            call self%held_pre(i)%kill()
            self%tokens(i) = 0_int64
        enddo
        if( slot == 0 )then
            call self%held_env%kill()
            call self%held_invenv%kill()
            self%held_n = 0
            self%held_m = 0
        endif
    end subroutine release_held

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
        call self%window%kill()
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

    ! the device's work up to a, started and not waited for: the host goes on until settle
    subroutine start(self, a)
        class(rec_device_mlx), intent(inout) :: self
        type(mlx_array),       intent(in)    :: a
        call mlx_async_eval([a])
        self%started = a
        if( associated(self%traffic) ) call self%traffic%called(1)
    end subroutine

    ! what start started is waited for; nothing when nothing is under way
    subroutine settle(self)
        class(rec_device_mlx), intent(inout) :: self
        real(real64) :: t0
        if( .not. mlx_is_live(self%started) ) return
        t0 = omp_get_wtime()
        call mlx_eval([self%started])
        call self%started%kill()
        if( associated(self%traffic) ) call self%traffic%add_wait(omp_get_wtime() - t0)
    end subroutine

    subroutine kill(self)
        class(rec_device_mlx), intent(inout) :: self
        call self%settle()
        if( associated(self%traffic) )then
            call self%traffic%note_memory(mlx_peak_memory(), mlx_active_memory(), cache=mlx_cache_memory())
            nullify(self%traffic)
        endif
        call self%clear_vectors()
        call self%release_held(0)
        self%l_hold  = .false.
        self%session => null()
    end subroutine
end module simple_rec_device_mlx
