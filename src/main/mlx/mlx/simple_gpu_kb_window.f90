!@descr: the three-tap gridding window for the devices that spread samples over a lattice: its fit and its kernel text
module simple_gpu_kb_window
use, intrinsic :: iso_fortran_env, only: real32, real64
implicit none

public :: kb_window_fit, GPU_KB_TAP
private

character(len=1), parameter :: NL = achar(10)

! After a kernel's prefix: the normalised weight of tap j (-1, 0 or 1) for a sample at offset t from its lattice
! point. w3 is kb_window_fit's: the outer tap's weight is E(t^2) + j t O(t^2), the centre's what is left of one
character(len=*), parameter :: GPU_KB_TAP = &
    &'inline float kb_tap(const device float* w3, float j, float t) {'//NL// &
    &'  const float u = t*t;'//NL// &
    &'  const float E = ((((w3[5]*u + w3[4])*u + w3[3])*u + w3[2])*u + w3[1])*u + w3[0];'//NL// &
    &'  const float O = ((((w3[13]*u + w3[12])*u + w3[11])*u + w3[10])*u + w3[9])*u + w3[8];'//NL// &
    &'  return j == 0.0f ? 1.0f - 2.0f*E : E + j*t*O;'//NL// &
    &'}'//NL

contains

    ! the window as the host evaluates it (three taps, oversampling 2)
    pure real(real64) function apod( x )
        real(real64), intent(in) :: x
        real(real64), parameter :: c(0:14) = [1.0000000d0, 1.0517297d1, 2.7653385d1, 3.2315430d1, 2.1241936d1, 8.9363103d0,&
            &2.6107175d0, 5.6036106d-1, 9.2085685d-2, 1.1956698d-2, 1.2575214d-3, 1.0930353d-4, 7.9831782d-6, 4.9681336d-7, 2.6658846d-8]
        real(real64) :: u
        integer      :: i
        apod = 0.d0
        if( abs(x) > 1.5d0 ) return
        u    = max(0.d0, 1.d0 - (x/1.5d0)**2)
        apod = c(14)
        do i = 13, 0, -1
            apod = apod*u + c(i)
        enddo
        apod = apod/3.d0
    end function apod

    pure real(real64) function w1( t )
        real(real64), intent(in) :: t
        w1 = apod(1.d0 - t)/(apod(1.d0 - t) + apod(-t) + apod(-1.d0 - t))
    end function w1

    ! the outer tap's normalised weight at offset t of the sample from its lattice point, E(t^2) + t O(t^2): six
    ! numbers of E from the first place, six of O from the ninth
    subroutine kb_window_fit( w3 )
        real(real32), intent(out) :: w3(16)
        real(real64) :: a(6,6), b(6,2), t, u, e
        integer      :: i, j, k
        do i = 1, 6
            u = 0.125d0*(1.d0 + cos(acos(-1.d0)*(2*i - 1)/12.d0))
            t = sqrt(u)
            do j = 1, 6
                a(i,j) = u**(j-1)
            enddo
            b(i,1) = 0.5d0*(w1(t) + w1(-t))
            b(i,2) = (w1(t) - w1(-t))/(2.d0*t)
        enddo
        do k = 1, 6
            do i = k + 1, 6
                e      = a(i,k)/a(k,k)
                a(i,:) = a(i,:) - e*a(k,:)
                b(i,:) = b(i,:) - e*b(k,:)
            enddo
        enddo
        do k = 6, 1, -1
            do i = 1, 2
                b(k,i) = (b(k,i) - dot_product(a(k,k+1:), b(k+1:,i)))/a(k,k)
            enddo
        enddo
        w3       = 0.
        w3(1:6)  = real(b(:,1), real32)
        w3(9:14) = real(b(:,2), real32)
    end subroutine kb_window_fit

end module simple_gpu_kb_window
