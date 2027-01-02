!@descr: the segmentation's filter cascade: a micrograph at the picking sampling denoised, then reduced to levels
module simple_cascade_filter
use simple_defs,             only: dp
use simple_error,            only: simple_exception
use simple_image,            only: image, nlmean2D_kernel, icm2D_kernel, median2D_kernel
use simple_bspline_smoother, only: bspline_smoother
use simple_timer,            only: timer_int_kind, clock_count, clock_seconds_since
implicit none

public :: cascade_filter
private
#include "simple_local_flags.inc"

real,             parameter :: LP_UB      = 15.  ! the low-pass limit (A)
real,             parameter :: DAMP       = 10.  ! the damping of what lies below the edges' level
real,             parameter :: LAM_TV     = 7.   ! the B-spline smoother's weight
real,             parameter :: LAM_ICM    = 100. ! ICM's weight of the neighbours
integer,          parameter :: ICM_LEVELS = 256  ! ICM's levels
integer,          parameter :: ICM_SWEEPS = 3
integer,          parameter :: WINSZ_MED  = 3    ! the median's half-width (pixels)
integer,          parameter :: NLM_PATCH  = 1    ! non-local means' patch half-width (pixels)
integer,          parameter :: NLM_SEARCH = 10   ! non-local means' window half-width (pixels)
! a median window's values and 64 spare, which keep each thread's window off the cache lines of its neighbours'
integer,          parameter :: MEDIAN_WIN = (2*WINSZ_MED+1)**2 + 64
! the steps of apply, in the order of the SEGPICK record
character(len=*), parameter :: STEPS(6) = [character(len=26) :: 'cascade edge and damping', 'cascade fused filter',&
    &'cascade copy for viewing', 'cascade non-local means', 'cascade ICM', 'cascade median']

! the cascade for micrographs of one size: the smoother's kernels, made at the first denoising, and the work arrays of
! the steps after it, made at the first apply
type :: cascade_filter
    private
    integer                :: ldim(2) = 0 ! the micrographs' size (pixels)
    type(bspline_smoother) :: bs
    ! non-local means' work arrays: the micrograph with its margin, the patches' means, an offset's squared
    ! differences, the weights and the weighted values summed
    real, allocatable      :: xpad(:,:), pmeans(:,:), dsq(:,:), wsum(:,:), wacc(:,:)
    real, allocatable      :: work(:,:)   ! ICM's levels of the previous sweep, then the median's input
    real, allocatable      :: filt(:,:)   ! the median's output
    real, allocatable      :: win(:,:)    ! the median's windows, a thread's a column
    real(dp)               :: rt_steps(size(STEPS)) = 0._dp ! wall seconds of the last apply, step by step
  contains
    procedure :: new
    procedure :: denoise
    procedure :: apply
    procedure, private :: make_work
    procedure, private :: nlmean
    procedure, private :: icm
    procedure, private :: median
    procedure :: bytes
    procedure :: bench_timings
    procedure :: clear_timings
    procedure :: kill
end type cascade_filter

contains

    ! the cascade for micrographs of ldim pixels
    subroutine new( self, ldim )
        class(cascade_filter), intent(inout) :: self
        integer,               intent(in)    :: ldim(2)
        call self%kill
        call self%bs%new
        self%ldim = ldim
    end subroutine new

    ! mic in real space: its zero level set to the average of its edges, what lies below it damped, then low-passed and
    ! smoothed by the B-spline smoother in one transform pair
    subroutine denoise( self, mic )
        class(cascade_filter), intent(inout) :: self
        class(image),          intent(inout) :: mic
        integer(timer_int_kind) :: t
        integer                 :: ldim(3)
        ldim = mic%get_ldim()
        if( any(ldim(1:2) /= self%ldim) ) THROW_HARD('a micrograph of another size; denoise')
        t = clock_count()
        call mic%zero_edgeavg
        call mic%div_below(0., DAMP)
        self%rt_steps(1) = clock_seconds_since(t)
        t = clock_count()
        call mic%fft
        call mic%bp(0., LP_UB)
        call self%bs%smooth(mic, LAM_TV)
        call mic%ifft
        self%rt_steps(2) = clock_seconds_since(t)
    end subroutine denoise

    ! mic, the micrograph at the picking sampling with its particles white, of the cascade's size, filtered in place:
    ! denoised, then non-local means, ICM on its levels and the median; mic_den, of mic's size and sampling, the
    ! denoised micrograph for viewing
    subroutine apply( self, mic, mic_den )
        class(cascade_filter), intent(inout) :: self
        class(image),          intent(inout) :: mic, mic_den
        integer(timer_int_kind) :: t
        integer                 :: ldim(3)
        ldim = mic%get_ldim()
        if( any(mic_den%get_ldim() /= ldim) ) THROW_HARD('a denoised micrograph of another size; apply')
        if( mic%is_ft() )                     THROW_HARD('a micrograph in real space only; apply')
        if( .not. allocated(self%wsum) ) call self%make_work
        call self%denoise(mic)
        t = clock_count()
        call mic_den%copy_fast(mic)
        self%rt_steps(3) = clock_seconds_since(t)
        t = clock_count()
        call self%nlmean(mic)
        self%rt_steps(4) = clock_seconds_since(t)
        t = clock_count()
        call self%icm(mic)
        self%rt_steps(5) = clock_seconds_since(t)
        t = clock_count()
        call self%median(mic)
        self%rt_steps(6) = clock_seconds_since(t)
    end subroutine apply

    ! the work arrays of non-local means, ICM and the median, the windows for the team at hand
    subroutine make_work( self )
        !$ use omp_lib, only: omp_get_max_threads
        class(cascade_filter), intent(inout) :: self
        integer :: nx, ny, pad, nthr
        nx   = self%ldim(1)
        ny   = self%ldim(2)
        pad  = NLM_SEARCH + NLM_PATCH
        nthr = 1
        !$ nthr = omp_get_max_threads()
        allocate(self%xpad(1-pad:nx+pad,1-pad:ny+pad),&
            &self%pmeans(1-NLM_SEARCH:nx+NLM_SEARCH,1-NLM_SEARCH:ny+NLM_SEARCH),&
            &self%dsq(1-NLM_PATCH:nx+NLM_PATCH,1-NLM_PATCH:ny+NLM_PATCH), self%wsum(nx,ny), self%wacc(nx,ny),&
            &self%work(nx,ny), self%filt(nx,ny), self%win(MEDIAN_WIN,nthr))
    end subroutine make_work

    ! non-local means of mic, a patch of 2*NLM_PATCH+1 pixels a side in a window of 2*NLM_SEARCH+1, at the noise
    ! outside the largest centred circle less a patch
    subroutine nlmean( self, mic )
        class(cascade_filter), intent(inout) :: self
        class(image),          intent(inout) :: mic
        real, parameter :: PWEIGHTS(-NLM_PATCH:NLM_PATCH,-NLM_PATCH:NLM_PATCH) = 1.
        real, pointer   :: rmat(:,:,:)
        real :: sigma
        sigma = mic%noisesdev(real(minval(self%ldim)) / 2. - real(2 * NLM_PATCH + 1))
        call mic%get_rmat_ptr(rmat)
        call nlmean2D_kernel(self%ldim(1), self%ldim(2), NLM_PATCH, NLM_SEARCH, PWEIGHTS, sigma,&
            &rmat(:self%ldim(1),:self%ldim(2),1), self%xpad, self%pmeans, self%dsq, self%wsum, self%wacc)
    end subroutine nlmean

    ! ICM on ICM_LEVELS levels of mic, ICM_SWEEPS sweeps, the levels then mapped back to the means of their pixels
    subroutine icm( self, mic )
        class(cascade_filter), intent(inout) :: self
        class(image),          intent(inout) :: mic
        real, pointer :: rmat(:,:,:)
        real :: transl_tab(ICM_LEVELS)
        call mic%quantize_fwd(ICM_LEVELS, transl_tab)
        call mic%get_rmat_ptr(rmat)
        call icm2D_kernel(rmat(:self%ldim(1),:self%ldim(2),1), LAM_ICM, ICM_LEVELS, ICM_SWEEPS, self%work)
        call mic%quantize_bwd(ICM_LEVELS, transl_tab)
    end subroutine icm

    ! the median of the window of 2*WINSZ_MED+1 pixels a side around every pixel of mic, taken as periodic
    subroutine median( self, mic )
        !$ use omp_lib, only: omp_get_max_threads
        class(cascade_filter), intent(inout) :: self
        class(image),          intent(inout) :: mic
        real, pointer :: rmat(:,:,:)
        integer :: nthr
        nthr = 1
        !$ nthr = omp_get_max_threads()
        if( size(self%win,2) < nthr )then
            deallocate(self%win)
            allocate(self%win(MEDIAN_WIN,nthr))
        endif
        call mic%get_rmat_ptr(rmat)
        self%work = rmat(:self%ldim(1),:self%ldim(2),1)
        call median2D_kernel(self%ldim(1), self%ldim(2), WINSZ_MED, self%work, self%filt, self%win)
        rmat(:self%ldim(1),:self%ldim(2),1) = self%filt
    end subroutine median

    ! the bytes of the arrays the cascade holds: the smoother's kernels and its steps' work arrays
    function bytes( self ) result( nbytes )
        use, intrinsic :: iso_fortran_env, only: int64
        use simple_imgarr_utils,           only: image_bytes
        class(cascade_filter), intent(in) :: self
        integer(int64) :: nbytes
        nbytes = image_bytes(self%bs%r_img) + image_bytes(self%bs%b_img)
        if( .not. allocated(self%wsum) ) return
        nbytes = nbytes + storage_size(self%wsum, int64) / 8 * (size(self%xpad, kind=int64) +&
            &size(self%pmeans, kind=int64) + size(self%dsq, kind=int64) + size(self%wsum, kind=int64) +&
            &size(self%wacc, kind=int64) + size(self%work, kind=int64) + size(self%filt, kind=int64) +&
            &size(self%win, kind=int64))
    end function bytes

    ! the cascade's lines of the SEGPICK record: the wall seconds of the last apply's steps
    subroutine bench_timings( self, fnr, prefix, rt_sum )
        class(cascade_filter), intent(in)  :: self
        integer,               intent(in)  :: fnr
        character(len=*),      intent(in)  :: prefix
        real(dp),              intent(out) :: rt_sum
        integer :: i
        do i = 1,size(STEPS)
            write(fnr,'(a,1x,f0.3)') prefix//' '//STEPS(i)//'  :', self%rt_steps(i)
        end do
        rt_sum = sum(self%rt_steps)
    end subroutine bench_timings

    ! no seconds: a micrograph the cascade does not filter
    subroutine clear_timings( self )
        class(cascade_filter), intent(inout) :: self
        self%rt_steps = 0._dp
    end subroutine clear_timings

    subroutine kill( self )
        class(cascade_filter), intent(inout) :: self
        call self%bs%kill
        if( allocated(self%wsum) )then
            deallocate(self%xpad, self%pmeans, self%dsq, self%wsum, self%wacc, self%work, self%filt, self%win)
        endif
        self%ldim     = 0
        self%rt_steps = 0._dp
    end subroutine kill

end module simple_cascade_filter
