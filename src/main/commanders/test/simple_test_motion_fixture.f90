!@descr: movie test fixture shared by the motion testers: a random scene in closed form, seen through a displacement field, with noise
! The scene is a sum of plane waves, so a frame is its values at displaced coordinates and no interpolation or
! transform stands between a planted displacement and the pixels. Its draws come from a generator of its own.
! Beside it the definitions the testers hold the code against: the polynomial model of local motion, a Fourier
! component of an image, the half spectra of frames as the image type makes them, and the planted movie: one
! scene under one drift and one local field in native pixels, which each tester takes through its own part.
module simple_test_motion_fixture
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: dp
use simple_image,                  only: image
implicit none
private
public :: motion_scene, planted_movie, planted_field, dft_component, spectra_of

real(dp),       parameter :: TWOPI_DP = 6.283185307179586476925286766559_dp
integer(int64), parameter :: LCG_MUL = 48271_int64, LCG_MOD = 2147483647_int64
! The planted movie. Its detector is not square and neither side is a product of 2, 3, 5 and 7 alone. Its
! correction pads each side to such a product, sums at the even size nearest the padded one times the scale, works
! on the smallest such product at or above that, and trims its sums to the detector's share: the two axes have
! different ratios at every step
integer,        parameter :: PLANTED_LDIM(2) = [362,238], PLANTED_NFRAMES = 8, PLANTED_FIXED = 4
integer,        parameter :: PLANTED_PADDED(2) = [378,240], PLANTED_WORK(2) = [280,180], PLANTED_OUT(2) = [272,172], PLANTED_MIC(2) = [260,170]
integer,        parameter :: PLANTED_NWAVES = 32, PLANTED_SEED = 73
real,           parameter :: PLANTED_SCALE = 0.72
! the scene's band in cycles a native pixel, and the native pixels over which a frame fades out at its border
real(dp),       parameter :: PLANTED_FMIN = 0.02_dp, PLANTED_FMAX = 0.12_dp, PLANTED_FADE = 6._dp
! native pixels a frame
real(dp),       parameter :: PLANTED_DRIFT(2) = [0.9_dp, -0.5_dp]
! The field of local motion in native pixels: the terms of planted_field over the native field, time from the
! fixed frame. Its constant terms take the quadratic ones' mean over the field away, so that it holds no drift
real(dp),       parameter :: PLANTED_CX(18) = [-0.0083_dp, 0._dp, 0._dp, 0.75_dp, -0.030_dp, 0._dp, 0.40_dp, 0._dp, 0._dp, &
    &-0.50_dp, 0.025_dp, 0._dp, -0.30_dp, 0._dp, 0._dp, 0.60_dp, 0._dp, 0._dp]
real(dp),       parameter :: PLANTED_CY(18) = [-0.0083_dp, 0._dp, 0._dp, -0.55_dp, 0.020_dp, 0._dp, -0.35_dp, 0._dp, 0._dp, &
    &0.70_dp, -0.025_dp, 0._dp, 0.45_dp, 0._dp, 0._dp, -0.50_dp, 0._dp, 0._dp]

type :: motion_scene
    private
    real(dp), allocatable :: u(:), v(:), amp(:), phase(:) ! the waves: cycles a pixel along x and y, amplitude, phase
    integer(int64)        :: state = 1_int64              ! of the generator
  contains
    procedure          :: new
    procedure          :: frame
    procedure          :: kill
    procedure, private :: uniform
    procedure, private :: gauss
end type motion_scene

! One movie for the motion testers. A place is a one-based position in native pixels and a displacement is in
! native pixels, whatever grid a frame is sampled on. The scene's point at a place of the fixed frame is found
! in frame i at that place less the drift and the local motion of frame i there, as the sums and particles read
type :: planted_movie
    private
    type(motion_scene) :: scene
    real(dp)           :: rate(2)   = 0._dp ! the drift, native pixels a frame
    real(dp)           :: cx(18)    = 0._dp ! the local field along x
    real(dp)           :: cy(18)    = 0._dp
    integer            :: ldim(2)   = 0     ! of the detector
    integer            :: padded(2) = 0     ! of its correction: padded, work, output, micrograph
    integer            :: work(2)   = 0
    integer            :: out(2)    = 0
    integer            :: mic(2)    = 0
    integer            :: nframes   = 0
    integer            :: fixed     = 0
    real               :: scale     = 1.
  contains
    procedure          :: new         => new_planted_movie
    procedure          :: get_ldim
    procedure          :: get_sizes
    procedure          :: get_nframes
    procedure          :: get_fixed_frame
    procedure          :: get_scale
    procedure          :: drift
    procedure          :: local
    procedure          :: frame       => planted_frame
    procedure          :: rest
    procedure          :: rest_from
    procedure          :: kill        => kill_planted_movie
    procedure, private :: sample
end type planted_movie

contains

    ! nwaves waves of unit variance in sum, their frequencies between fmin and fmax cycles a pixel in any direction
    subroutine new( self, nwaves, fmin, fmax, seed )
        class(motion_scene), intent(inout) :: self
        integer,             intent(in)    :: nwaves, seed
        real(dp),            intent(in)    :: fmin, fmax
        real(dp) :: f, angle
        integer  :: i
        call self%kill
        self%state = int(max(1, seed), int64)
        allocate(self%u(nwaves), self%v(nwaves), self%amp(nwaves), self%phase(nwaves))
        do i = 1,nwaves
            f             = fmin + (fmax - fmin)*self%uniform()
            angle         = TWOPI_DP*self%uniform()
            self%u(i)     = f*cos(angle)
            self%v(i)     = f*sin(angle)
            self%phase(i) = TWOPI_DP*self%uniform()
            self%amp(i)   = sqrt(2._dp/real(nwaves,dp))
        end do
    end subroutine new

    ! The scene at (x + dx(x,y), y + dy(x,y)) for every pixel (x,y), plus white noise of standard deviation
    ! noise; times signal (a factor a pixel) when given. Successive calls draw successive noise
    subroutine frame( self, dx, dy, noise, vals, signal )
        class(motion_scene), intent(inout) :: self
        real(dp),            intent(in)    :: dx(:,:), dy(:,:), noise
        real,                intent(out)   :: vals(:,:)
        real, optional,      intent(in)    :: signal(:,:)
        real(dp) :: val, x, y
        integer  :: i, j, k
        do j = 1,size(vals,2)
            do i = 1,size(vals,1)
                x   = real(i,dp) + dx(i,j)
                y   = real(j,dp) + dy(i,j)
                val = 0._dp
                do k = 1,size(self%u)
                    val = val + self%amp(k)*cos(TWOPI_DP*(self%u(k)*x + self%v(k)*y) + self%phase(k))
                end do
                if( present(signal) ) val = val*real(signal(i,j),dp)
                vals(i,j) = real(val + noise*self%gauss())
            end do
        end do
    end subroutine frame

    ! a number in (0,1)
    real(dp) function uniform( self )
        class(motion_scene), intent(inout) :: self
        self%state = modulo(self%state*LCG_MUL, LCG_MOD)
        uniform    = real(self%state,dp)/real(LCG_MOD,dp)
    end function uniform

    ! a standard normal number
    real(dp) function gauss( self )
        class(motion_scene), intent(inout) :: self
        real(dp) :: r1, r2
        r1    = self%uniform()
        r2    = self%uniform()
        gauss = sqrt(-2._dp*log(r1))*cos(TWOPI_DP*r2)
    end function gauss

    subroutine kill( self )
        class(motion_scene), intent(inout) :: self
        if( allocated(self%u) ) deallocate(self%u, self%v, self%amp, self%phase)
        self%state = 1_int64
    end subroutine kill

    subroutine new_planted_movie( self )
        class(planted_movie), intent(inout) :: self
        call self%kill
        call self%scene%new(PLANTED_NWAVES, PLANTED_FMIN, PLANTED_FMAX, PLANTED_SEED)
        self%rate    = PLANTED_DRIFT
        self%cx      = PLANTED_CX
        self%cy      = PLANTED_CY
        self%ldim    = PLANTED_LDIM
        self%padded  = PLANTED_PADDED
        self%work    = PLANTED_WORK
        self%out     = PLANTED_OUT
        self%mic     = PLANTED_MIC
        self%nframes = PLANTED_NFRAMES
        self%fixed   = PLANTED_FIXED
        self%scale   = PLANTED_SCALE
    end subroutine new_planted_movie

    ! the detector's size in native pixels
    pure function get_ldim( self ) result( ldim )
        class(planted_movie), intent(in) :: self
        integer :: ldim(2)
        ldim = self%ldim
    end function get_ldim

    ! the sizes of the movie's correction, worked out by hand from its rule: padded, work, output, micrograph
    pure subroutine get_sizes( self, padded, work, out, mic )
        class(planted_movie), intent(in)  :: self
        integer,              intent(out) :: padded(2), work(2), out(2), mic(2)
        padded = self%padded
        work   = self%work
        out    = self%out
        mic    = self%mic
    end subroutine get_sizes

    pure integer function get_nframes( self )
        class(planted_movie), intent(in) :: self
        get_nframes = self%nframes
    end function get_nframes

    pure integer function get_fixed_frame( self )
        class(planted_movie), intent(in) :: self
        get_fixed_frame = self%fixed
    end function get_fixed_frame

    ! the scale the movie is corrected at
    pure real function get_scale( self )
        class(planted_movie), intent(in) :: self
        get_scale = self%scale
    end function get_scale

    ! the drift of frame iframe from the fixed frame
    pure function drift( self, iframe ) result( d )
        class(planted_movie), intent(in) :: self
        integer,              intent(in) :: iframe
        real(dp) :: d(2)
        d = self%rate*real(iframe - self%fixed,dp)
    end function drift

    ! the local motion of frame iframe from the fixed frame at the place (x,y)
    pure function local( self, x, y, iframe ) result( d )
        class(planted_movie), intent(in) :: self
        real(dp),             intent(in) :: x, y
        integer,              intent(in) :: iframe
        real(dp) :: d(2), u, v, t
        u    = (x - 1._dp)/real(self%ldim(1)-1,dp) - 0.5_dp
        v    = (y - 1._dp)/real(self%ldim(2)-1,dp) - 0.5_dp
        t    = real(iframe - self%fixed,dp)
        d(1) = planted_field(self%cx, u, v, t)
        d(2) = planted_field(self%cy, u, v, t)
    end function local

    ! Frame iframe under noise, sampled every pitch native pixels an axis from the field's first sample; beyond
    ! the field's last sample it is empty. Without drifting it is the frame after its drift was taken away
    subroutine planted_frame( self, iframe, noise, drifting, pitch, vals )
        class(planted_movie), intent(inout) :: self
        integer,              intent(in)    :: iframe
        real(dp),             intent(in)    :: noise, pitch(2)
        logical,              intent(in)    :: drifting
        real,                 intent(out)   :: vals(:,:)
        call self%sample(iframe, noise, drifting, .true., [1._dp,1._dp], pitch, vals)
    end subroutine planted_frame

    ! the scene as the fixed frame holds it, without noise, sampled every pitch native pixels an axis
    subroutine rest( self, pitch, vals )
        class(planted_movie), intent(inout) :: self
        real(dp),             intent(in)    :: pitch(2)
        real,                 intent(out)   :: vals(:,:)
        call self%sample(self%fixed, 0._dp, .false., .false., [1._dp,1._dp], pitch, vals)
    end subroutine rest

    ! the same scene sampled every pitch native pixels an axis from the place first, which need be no whole pixel
    subroutine rest_from( self, first, pitch, vals )
        class(planted_movie), intent(inout) :: self
        real(dp),             intent(in)    :: first(2), pitch(2)
        real,                 intent(out)   :: vals(:,:)
        call self%sample(self%fixed, 0._dp, .false., .false., first, pitch, vals)
    end subroutine rest_from

    ! The scene's point that a sample of the frame shows is its place plus the drift and the local motion at
    ! that point: three rounds of the fixed point, which the field's small gradient contracts by a hundredth each
    subroutine sample( self, iframe, noise, drifting, moving, first, pitch, vals )
        class(planted_movie), intent(inout) :: self
        integer,              intent(in)    :: iframe
        real(dp),             intent(in)    :: noise, first(2), pitch(2)
        logical,              intent(in)    :: drifting, moving
        real,                 intent(out)   :: vals(:,:)
        real(dp), allocatable :: dx(:,:), dy(:,:)
        real,     allocatable :: fade(:,:)
        real(dp) :: place(2), point(2), whole(2)
        integer  :: i, j, round
        allocate(dx(size(vals,1),size(vals,2)), dy(size(vals,1),size(vals,2)), fade(size(vals,1),size(vals,2)))
        whole = 0._dp
        if( drifting ) whole = self%drift(iframe)
        do j = 1,size(vals,2)
            do i = 1,size(vals,1)
                place = first + real([i-1,j-1],dp)*pitch
                point = place + whole
                if( moving )then
                    do round = 1,3
                        point = place + whole + self%local(point(1), point(2), iframe)
                    end do
                endif
                ! the scene counts its coordinates in native pixels from the sample's own index
                dx(i,j)   = point(1) - real(i,dp)
                dy(i,j)   = point(2) - real(j,dp)
                fade(i,j) = real(border(place(1), self%ldim(1))*border(place(2), self%ldim(2)))
            end do
        end do
        call self%scene%frame(dx, dy, noise, vals, fade)

      contains

        ! one inside the field, falling smoothly to zero over the fade at either end of n native pixels
        pure function border( x, n ) result( w )
            real(dp), intent(in) :: x
            integer,  intent(in) :: n
            real(dp) :: w, d
            d = min(x - 1._dp, real(n,dp) - x)/PLANTED_FADE
            w = 1._dp
            if( d < 1._dp ) w = 0.5_dp - 0.5_dp*cos(0.5_dp*TWOPI_DP*max(d, 0._dp))
        end function border

    end subroutine sample

    subroutine kill_planted_movie( self )
        class(planted_movie), intent(inout) :: self
        call self%scene%kill
        self%rate    = 0._dp
        self%cx      = 0._dp
        self%cy      = 0._dp
        self%ldim    = 0
        self%padded  = 0
        self%work    = 0
        self%out     = 0
        self%mic     = 0
        self%nframes = 0
        self%fixed   = 0
        self%scale   = 1.
    end subroutine kill_planted_movie

    ! The 18-term model of local motion on one axis: for each spatial monomial in the order 1, x, x^2, y, y^2, x*y
    ! the coefficients of t, t^2 and t^3; x and y from -0.5 to 0.5 over the frame, t in frames from the reference
    pure function planted_field( coeffs, x, y, t ) result( d )
        real(dp), intent(in) :: coeffs(18), x, y, t
        real(dp) :: d, mono(6)
        integer  :: m
        mono = [1._dp, x, x*x, y, y*y, x*y]
        d    = 0._dp
        do m = 1,6
            d = d + mono(m)*(coeffs(3*m-2)*t + coeffs(3*m-1)*t*t + coeffs(3*m)*t*t*t)
        end do
    end function planted_field

    ! Fourier component (h,k) of vals with the origin at pixel (ox,oy), over the pixel count: the definition
    pure function dft_component( vals, ox, oy, h, k ) result( c )
        real,    intent(in) :: vals(:,:)
        integer, intent(in) :: ox, oy, h, k
        complex(dp) :: c
        real(dp)    :: arg
        integer     :: i, j
        c = cmplx(0._dp, 0._dp, dp)
        do j = 1,size(vals,2)
            do i = 1,size(vals,1)
                arg = -TWOPI_DP*(real(h*(i-ox),dp)/real(size(vals,1),dp) + real(k*(j-oy),dp)/real(size(vals,2),dp))
                c   = c + real(vals(i,j),dp)*cmplx(cos(arg), sin(arg), dp)
            end do
        end do
        c = c/real(size(vals),dp)
    end function dft_component

    ! the half spectra of the frames vals as fft leaves an image: the origin at the centre pixel, over the pixel count
    subroutine spectra_of( vals, spectra )
        real,                 intent(in)  :: vals(:,:,:)
        complex, allocatable, intent(out) :: spectra(:,:,:)
        complex, allocatable :: cmat(:,:,:)
        type(image) :: frame
        integer     :: i
        allocate(spectra(size(vals,1)/2+1,size(vals,2),size(vals,3)))
        call frame%new([size(vals,1),size(vals,2),1], 1., wthreads=.false.)
        do i = 1,size(vals,3)
            call frame%set_rmat(vals(:,:,i:i), .false.)
            call frame%fft
            cmat = frame%get_cmat()
            spectra(:,:,i) = cmat(:,:,1)
        end do
        call frame%kill
    end subroutine spectra_of

end module simple_test_motion_fixture
