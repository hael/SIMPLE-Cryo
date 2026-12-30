!@descr: movie test fixture shared by the motion testers: a random scene in closed form, seen through a displacement field, with noise
! The scene is a sum of plane waves, so a frame is its values at displaced coordinates and no interpolation or
! transform stands between a planted displacement and the pixels. Its draws come from a generator of its own.
! Beside it the definitions the testers hold the code against: the polynomial model of local motion, a Fourier
! component of an image, and the half spectra of frames as the image type makes them.
module simple_test_motion_fixture
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: dp
use simple_image,                  only: image
implicit none
private
public :: motion_scene, planted_field, dft_component, spectra_of

real(dp),       parameter :: TWOPI_DP = 6.283185307179586476925286766559_dp
integer(int64), parameter :: LCG_MUL = 48271_int64, LCG_MOD = 2147483647_int64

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
