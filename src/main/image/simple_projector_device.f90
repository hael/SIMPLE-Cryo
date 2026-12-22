!@descr: the batch projector's port to a device: what the polar projection of a volume asks of a GPU, in host terms
! The batch projection is handed one object of this type and calls it in place of its own loop. Plain arrays of
! default kinds: no name of a host class and none of a GPU library appears here.
module simple_projector_device
use, intrinsic :: iso_fortran_env, only: int64
implicit none

public :: projector_device, PROJECTOR_DEVICE_TILE_BYTES
public :: projector_cube_reach, projector_volume_bytes, projector_volume_fit, projector_fit_refusal
public :: PROJ_FIT_OK, PROJ_FIT_COUNTER, PROJ_FIT_BUFFER, PROJ_FIT_ROOM
private

! the bytes of the bank one tile of directions may take on the device
integer(int64), parameter :: PROJECTOR_DEVICE_TILE_BYTES = 268435456_int64
! projector_volume_fit's verdicts: the cube fits; its working set would overflow the byte counter; the cube exceeds
! the largest buffer; the working set exceeds the room
integer,        parameter :: PROJ_FIT_OK = 0, PROJ_FIT_COUNTER = 1, PROJ_FIT_BUFFER = 2, PROJ_FIT_ROOM = 3
! the complex cubes alive at once while the device builds one from a volume: the gathers of both signs of h, their
! merge and its real and imaginary parts, and what the library's graph keeps until the build is evaluated
integer(int64), parameter :: CUBES_LIVE = 10_int64
integer(int64), parameter :: MAX_SIDE   = 400000_int64

type, abstract :: projector_device
  contains
    procedure(project_port),  deferred :: project
    procedure(volume_port),   deferred :: project_volume
    procedure(cube_port),     deferred :: expanded_cube
    procedure(describe_port), deferred :: describe
    procedure(kill_port),     deferred :: kill
end type projector_device

abstract interface

    ! The polar sections of nproj directions from the expanded Fourier volume cmat_exp (bounds lb:ub), by the
    ! interpolation window of half-width winsz and oversampling alpha: sample (irot, k, iproj) is read at the padded
    ! coordinate hkcoords(:,irot,k) under rotmats(:,:,iproj), the first two rows of the direction's rotation matrix,
    ! and written to refs(irot,k,iproj). status 0: refs(:,:,:nproj) is the bank; otherwise refs is untouched and
    ! message says why
    subroutine project_port( self, lb, ub, cmat_exp, winsz, alpha, pftsz, nk, hkcoords, nproj, rotmats, refs, status, message )
        import :: projector_device
        class(projector_device),       intent(inout) :: self
        integer,                       intent(in)    :: lb(3), ub(3), pftsz, nk, nproj
        complex,          target,      intent(in)    :: cmat_exp(lb(1):ub(1),lb(2):ub(2),lb(3):ub(3))
        real,                          intent(in)    :: winsz, alpha, hkcoords(2,pftsz,nk), rotmats(2,3,nproj)
        complex,                       intent(inout) :: refs(:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine project_port

    ! The polar sections as project gives them, from a real volume vol of box n (n even, its centre at n/2+1): the
    ! device embeds it centred in the padded box, transforms it, scaled by the padded box's voxel count, and expands
    ! the half spectrum into the cube of project's arguments, -reach:reach on every axis, the first axis cyclic over
    ! -padded/2:padded/2, the others over -padded/2:padded/2-1, the mates of negative first indices conjugated
    subroutine volume_port( self, vol, padded, winsz, alpha, pftsz, nk, hkcoords, nproj, rotmats, refs, status, message )
        import :: projector_device
        class(projector_device),       intent(inout) :: self
        real,                          intent(in)    :: vol(:,:,:)
        integer,                       intent(in)    :: padded, pftsz, nk, nproj
        real,                          intent(in)    :: winsz, alpha, hkcoords(2,pftsz,nk), rotmats(2,3,nproj)
        complex,                       intent(inout) :: refs(:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine volume_port

    ! The cube project_volume builds from vol, fetched to the host: cube(-r:r,-r:r,-r:r) with r the reach of the
    ! window at the padded box
    subroutine cube_port( self, vol, padded, winsz, cube, status, message )
        import :: projector_device
        class(projector_device),       intent(inout) :: self
        real,                          intent(in)    :: vol(:,:,:)
        integer,                       intent(in)    :: padded
        real,                          intent(in)    :: winsz
        complex,          allocatable, intent(out)   :: cube(:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine cube_port

    ! one line for the log: what the device is and what it has projected
    function describe_port( self ) result( line )
        import :: projector_device
        class(projector_device), intent(in) :: self
        character(len=:), allocatable :: line
    end function describe_port

    subroutine kill_port( self )
        import :: projector_device
        class(projector_device), intent(inout) :: self
    end subroutine kill_port

end interface

contains

    ! the expanded cube's last index on each axis at a padded box: the largest logical index and the window's reach
    pure integer function projector_cube_reach( padded, winsz ) result( r )
        integer, intent(in) :: padded
        real,    intent(in) :: winsz
        r = padded/2 + ceiling(winsz)
    end function projector_cube_reach

    ! the device bytes a cube's build from a volume of box n takes at its peak: the volume, the padded box, its half
    ! spectrum and the cubes alive at once; 0 for sizes the byte counter cannot hold
    pure integer(int64) function projector_volume_bytes( n, padded, winsz ) result( nbytes )
        integer, intent(in) :: n, padded
        real,    intent(in) :: winsz
        integer(int64) :: m, c
        nbytes = 0_int64
        if( n < 1 .or. padded < n ) return
        m = int(padded, int64)
        c = 2_int64 * int(projector_cube_reach(padded, winsz), int64) + 1_int64
        ! above this side the terms below pass the byte counter's range
        if( c > MAX_SIDE ) return
        nbytes = 4_int64 * int(n, int64)**3 + 4_int64 * m**3 + 8_int64 * (m/2_int64 + 1_int64) * m**2 + &
            &8_int64 * CUBES_LIVE * c**3
    end function projector_volume_bytes

    ! Whether the build of a cube from a volume of box n fits: one cube within the largest buffer, the working set
    ! within room; a negative limit is unknown and refuses nothing. need: the working set's bytes
    pure subroutine projector_volume_fit( n, padded, winsz, room, largest, status, need )
        integer,        intent(in)  :: n, padded
        real,           intent(in)  :: winsz
        integer(int64), intent(in)  :: room, largest
        integer,        intent(out) :: status
        integer(int64), intent(out) :: need
        integer(int64) :: c
        need   = projector_volume_bytes(n, padded, winsz)
        status = PROJ_FIT_COUNTER
        if( need <= 0_int64 ) return
        c      = 2_int64 * int(projector_cube_reach(padded, winsz), int64) + 1_int64
        status = PROJ_FIT_BUFFER
        if( largest >= 0_int64 .and. 8_int64 * c**3 > largest ) return
        status = PROJ_FIT_ROOM
        if( room >= 0_int64 .and. need > room ) return
        status = PROJ_FIT_OK
    end subroutine projector_volume_fit

    ! why projector_volume_fit refused a cube's build, with the bytes it needs and the room it was given; empty where
    ! it fits
    pure function projector_fit_refusal( status, need, room ) result( message )
        integer,        intent(in) :: status
        integer(int64), intent(in) :: need, room
        character(len=:), allocatable :: message
        character(len=64) :: sizes
        select case( status )
            case( PROJ_FIT_OK )
                message = ''
            case( PROJ_FIT_COUNTER )
                message = 'the model''s cube exceeds the byte counter'
            case( PROJ_FIT_BUFFER )
                message = 'the model''s cube exceeds the GPU''s largest buffer'
            case DEFAULT
                write(sizes,'(I0,A,I0)') need, ' bytes needed, available ', room
                message = 'the model''s cube does not fit the GPU''s share: '//trim(sizes)
        end select
    end function projector_fit_refusal

end module simple_projector_device
