!@descr: the segmentation's filter cascade: a micrograph at the picking sampling denoised, then reduced to levels
module simple_cascade_filter
use simple_defs,             only: dp
use simple_image,            only: image
use simple_bspline_smoother, only: bspline_smoother
use simple_timer,            only: timer_int_kind, clock_count, clock_seconds_since
implicit none

public :: cascade_filter
private

real,             parameter :: LP_UB     = 15.  ! the low-pass limit (A)
real,             parameter :: DAMP      = 10.  ! the damping of what lies below the edges' level
real,             parameter :: LAM_TV    = 7.   ! the B-spline smoother's weight
real,             parameter :: LAM_ICM   = 100. ! ICM's weight of the neighbours
integer,          parameter :: WINSZ_MED = 3    ! the median's half-width (pixels)
! the steps of apply, in the order of the SEGPICK record
character(len=*), parameter :: STEPS(6) = [character(len=26) :: 'cascade edge and damping', 'cascade fused filter',&
    &'cascade copy for viewing', 'cascade non-local means', 'cascade ICM', 'cascade median']

type :: cascade_filter
    private
    type(bspline_smoother) :: bs                            ! the smoother's kernels, made at the first denoising for its size
    real(dp)               :: rt_steps(size(STEPS)) = 0._dp ! wall seconds of the last apply, step by step
  contains
    procedure :: new
    procedure :: denoise
    procedure :: apply
    procedure :: bench_timings
    procedure :: kill
end type cascade_filter

contains

    subroutine new( self )
        class(cascade_filter), intent(inout) :: self
        call self%kill
        call self%bs%new
    end subroutine new

    ! mic in real space: its zero level set to the average of its edges, what lies below it damped, then low-passed and
    ! smoothed by the B-spline smoother in one transform pair
    subroutine denoise( self, mic )
        class(cascade_filter), intent(inout) :: self
        class(image),          intent(inout) :: mic
        integer(timer_int_kind) :: t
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

    ! mic, the micrograph at the picking sampling with its particles white, filtered in place: denoised, then
    ! non-local means, ICM on its levels and the median; mic_den, the denoised micrograph for viewing
    subroutine apply( self, mic, mic_den )
        class(cascade_filter), intent(inout) :: self
        class(image),          intent(inout) :: mic, mic_den
        integer(timer_int_kind) :: t
        call self%denoise(mic)
        t = clock_count()
        call mic_den%copy(mic)
        self%rt_steps(3) = clock_seconds_since(t)
        t = clock_count()
        call mic%NLmean2D
        self%rt_steps(4) = clock_seconds_since(t)
        t = clock_count()
        call mic%ICM2D(LAM_ICM)
        self%rt_steps(5) = clock_seconds_since(t)
        t = clock_count()
        call mic%real_space_filter(WINSZ_MED, 'median')
        self%rt_steps(6) = clock_seconds_since(t)
    end subroutine apply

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

    subroutine kill( self )
        class(cascade_filter), intent(inout) :: self
        call self%bs%kill
        self%rt_steps = 0._dp
    end subroutine kill

end module simple_cascade_filter
