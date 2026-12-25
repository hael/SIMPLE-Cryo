!@descr: the class sums' port to a device: a pass's observations at their in-plane poses into every class's two half sums on a GPU
! The host opens a pass's sums with the classes' box and the samples' table, adds batches of poses (each naming the
! plane of its observation, on the host or held on the device, its class and half, its rotation and its weight) and
! fetches every class's sums once. Plain arrays of default kinds: no name of a host class and none of a GPU library
! appears here.
module simple_cavg_sum_device
use, intrinsic :: iso_fortran_env, only: int64
use simple_gpu_array_device,       only: gpu_array
implicit none

public :: cavg_sum_setup, cavg_sum_device, cavg_sum_resident_bytes, cavg_sum_batch_bytes, cavg_sum_fit
public :: cavg_sum_grid_bytes, cavg_sum_plane_bytes, cavg_sum_batch_room
public :: CSUM_NPLANE, CSUM_PL_SHX, CSUM_PL_SHY, CSUM_PL_WL, CSUM_PL_CS, CSUM_PL_DFSUM, CSUM_PL_DFDIFF, CSUM_PL_ANGAST
public :: CSUM_PL_PHSHIFT, CSUM_PL_AMP, CSUM_PL_CTF, CSUM_PL_HALF
public :: CSUM_NPOSE, CSUM_PS_PLANE, CSUM_PS_SLOT, CSUM_PS_COS, CSUM_PS_SIN, CSUM_PS_WEIGHT
public :: CSUM_CTF_NONE, CSUM_CTF_SIGNED, CSUM_CTF_ABS
private

! A plane's numbers, those of its particle: the phase a step of h and of k of its shift (radians); the wavelength
! in pixels, half its square times the spherical aberration, the defoci's sum and difference, the astigmatism's
! angle, the phase shift and the amplitude contrast's phase; the transfer function's form; its half (0 even, 1 odd)
integer, parameter :: CSUM_NPLANE = 12
integer, parameter :: CSUM_PL_SHX    = 1, CSUM_PL_SHY = 2, CSUM_PL_WL = 3, CSUM_PL_CS = 4, CSUM_PL_DFSUM = 5
integer, parameter :: CSUM_PL_DFDIFF = 6, CSUM_PL_ANGAST = 7, CSUM_PL_PHSHIFT = 8, CSUM_PL_AMP = 9
integer, parameter :: CSUM_PL_CTF    = 10, CSUM_PL_HALF = 11
! A pose's numbers: its observation's plane, from 0; its sum's slot, from 0 (twice the class from 0, plus its
! plane's half); the cosine and the sine of its rotation; its weight
integer, parameter :: CSUM_NPOSE = 8
integer, parameter :: CSUM_PS_PLANE = 1, CSUM_PS_SLOT = 2, CSUM_PS_COS = 3, CSUM_PS_SIN = 4, CSUM_PS_WEIGHT = 5
! the transfer function's forms: none; its value; its magnitude
real,    parameter :: CSUM_CTF_NONE  = 0., CSUM_CTF_SIGNED = 1., CSUM_CTF_ABS = 2.

! A pass's numbers: the classes, their box (even; the observations' box) and the most planes a batch hands, and a
! sample's table lut (4, -box/2:box/2, 0:box/2, 2) with k first, then h, then the half (even, odd): its squared
! spatial frequency, its angle, and its two weights, on the value and on the squared transfer (zero for a sample that
! does not count). l_fill: an observation's image was padded with its edge's mean, which its sample at the origin
! holds three times
type :: cavg_sum_setup
    real, allocatable :: lut(:,:,:,:)
    integer           :: ncls = 0, box = 0, nbatch = 0
    logical           :: l_fill = .true.
end type cavg_sum_setup

type, abstract :: cavg_sum_device
  contains
    procedure(csum_open_port),     deferred :: open
    procedure(csum_add_port),      deferred :: add
    procedure(csum_add_held_port), deferred :: add_held
    procedure(csum_fetch_port),    deferred :: fetch
    procedure(csum_describe_port), deferred :: describe
    procedure(csum_kill_port),     deferred :: kill
end type cavg_sum_device

abstract interface

    ! opens a pass's sums, all zero; sums that were open are dropped. status 0, or message says why not (no room for
    ! the sums or for one batch's work among them)
    subroutine csum_open_port( self, setup, status, message )
        import :: cavg_sum_device, cavg_sum_setup
        class(cavg_sum_device),        intent(inout) :: self
        type(cavg_sum_setup),          intent(in)    :: setup
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine csum_open_port

    ! np poses of the nplanes host planes y (box/2+1, box, nplanes), the transforms of images of box pixels with
    ! their centres in the middle of the box (k from 0, then the negative ones): edge (nplanes) the means of the
    ! images' edges, pl (CSUM_NPLANE, nplanes) the planes' numbers, ps (CSUM_NPOSE, np) the poses'
    subroutine csum_add_port( self, nplanes, y, edge, pl, np, ps, status, message )
        import :: cavg_sum_device
        class(cavg_sum_device),        intent(inout) :: self
        integer,                       intent(in)    :: nplanes, np
        complex,                       intent(in)    :: y(:,:,:)
        real,                          intent(in)    :: edge(:), pl(:,:), ps(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine csum_add_port

    ! np poses of the nplanes observations held on the device (obs, of images of box pixels), whose edges' means
    ! are taken there
    subroutine csum_add_held_port( self, obs, box, nplanes, pl, np, ps, status, message )
        import :: cavg_sum_device, gpu_array
        class(cavg_sum_device),        intent(inout) :: self
        class(gpu_array),              intent(in)    :: obs
        integer,                       intent(in)    :: box, nplanes, np
        real,                          intent(in)    :: pl(:,:), ps(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine csum_add_held_port

    ! Every class's sums (3, box/2+1, box, 2, ncls): the weighted values' real and imaginary parts and the squared
    ! transfer's, at h from 0 and k from 0 then the negative ones, of the even and the odd half. The sums are closed
    subroutine csum_fetch_port( self, sums, status, message )
        import :: cavg_sum_device
        class(cavg_sum_device),        intent(inout) :: self
        real,                          intent(out)   :: sums(:,:,:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine csum_fetch_port

    ! one line for the log: what the device holds
    function csum_describe_port( self ) result( line )
        import :: cavg_sum_device
        class(cavg_sum_device), intent(in) :: self
        character(len=:), allocatable :: line
    end function csum_describe_port

    subroutine csum_kill_port( self )
        import :: cavg_sum_device
        class(cavg_sum_device), intent(inout) :: self
    end subroutine csum_kill_port

end interface

contains

    ! the bytes of the sums of ncls classes of box pixels, on the device or fetched: three 4-byte values a point of
    ! both halves
    pure integer(int64) function cavg_sum_grid_bytes( ncls, box ) result( nbytes )
        integer, intent(in) :: ncls, box
        nbytes = 12_int64 * int(box/2 + 1, int64) * int(box, int64) * 2_int64 * int(ncls, int64)
    end function cavg_sum_grid_bytes

    ! the device bytes one observation of box pixels takes until its poses are in: three 4-byte values a sample of
    ! its plane, and the observation, which a waiting batch keeps
    pure integer(int64) function cavg_sum_plane_bytes( box ) result( nbytes )
        integer, intent(in) :: box
        nbytes = (12_int64 * int(box + 1, int64) + 8_int64 * int(box, int64)) * int(box/2 + 1, int64)
    end function cavg_sum_plane_bytes

    ! the device bytes a pass's sums of ncls classes of box pixels hold from the open to the fetch: the sums and the
    ! samples' table
    pure integer(int64) function cavg_sum_resident_bytes( ncls, box ) result( nbytes )
        integer, intent(in) :: ncls, box
        nbytes = cavg_sum_grid_bytes(ncls, box) + 16_int64 * int(box + 1, int64) * int(box/2 + 1, int64) * 2_int64
    end function cavg_sum_resident_bytes

    ! the device bytes a batch of nplanes observations of box pixels takes until its poses are in: the sums once
    ! more and every plane's bytes
    pure integer(int64) function cavg_sum_batch_bytes( ncls, box, nplanes ) result( nbytes )
        integer, intent(in) :: ncls, box, nplanes
        nbytes = cavg_sum_grid_bytes(ncls, box) + cavg_sum_plane_bytes(box) * int(max(1, nplanes), int64)
    end function cavg_sum_batch_bytes

    ! The sums' fit, one predicate for a plan and the device's open: one batch's work (need) within the work share; a
    ! work share below zero is unknown and refuses nothing
    pure subroutine cavg_sum_fit( ncls, box, nplanes, work, l_fits, need )
        integer,        intent(in)  :: ncls, box, nplanes
        integer(int64), intent(in)  :: work
        logical,        intent(out) :: l_fits
        integer(int64), intent(out) :: need
        need   = cavg_sum_batch_bytes(ncls, box, nplanes)
        l_fits = work < 0_int64 .or. need <= work
    end subroutine cavg_sum_fit

    ! the most planes a batch hands that cavg_sum_fit takes: its need solved for them; 0 where not one fits
    pure integer function cavg_sum_batch_room( ncls, box, work ) result( nplanes )
        integer,        intent(in) :: ncls, box
        integer(int64), intent(in) :: work
        nplanes = huge(nplanes)
        if( work < 0_int64 ) return
        nplanes = int(min(int(huge(nplanes), int64), &
            &max(0_int64, work - cavg_sum_grid_bytes(ncls, box)) / cavg_sum_plane_bytes(box)))
    end function cavg_sum_batch_room

end module simple_cavg_sum_device
