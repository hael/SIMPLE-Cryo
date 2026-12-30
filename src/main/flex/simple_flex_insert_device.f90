!@descr: FLEX insertion of a batch into the two halves of one fit and retrieval of its packed sums
module simple_flex_insert_device
use, intrinsic :: iso_fortran_env, only: int64, real64
use simple_defs,                   only: MAXIMGBATCHSZ
use simple_gpu_array_device,       only: gpu_array
implicit none
private
public :: flex_insert_device, flex_insert_source, flex_insert_tile

public :: flex_insert_lattice_fit, flex_insert_fit, FLEX_INSERT_SAMPLES, FLEX_INSERT_POSES

! Keep sample numbers exactly representable in the float32 tap buffer.
integer, parameter :: FLEX_INSERT_SAMPLES = 524288
integer, parameter :: FLEX_INSERT_POSES   = 8192 ! a tile's planes, each symmetry mate one

! One ordered gather list per packed slot and half. Offsets and sample numbers
! are zero based. A sample holds the particle number, squared transfer and complex datum.
! A device that gathers gets the planes' geometry instead of offsets and taps, the even half's planes first.
type :: flex_insert_tile
    integer, allocatable :: offsets(:)
    real,    allocatable :: taps(:,:), samples(:,:), scales(:,:)
    real,    allocatable :: axes(:,:)      ! (12,planes) the plane's two axes and its normal, each with its 1-norm
    integer, allocatable :: disks(:,:)     ! (8,planes) sample at the origin, squared radius, limits of h and k, two unused
    integer              :: nplanes(2) = 0 ! planes of the even and of the odd half
    integer              :: pitch      = 0 ! samples from one k to the next
    integer              :: npairs     = 0
end type flex_insert_tile

! A borrowed view. Batch weights and half masks live through add only. The packed outputs
! live through fetch. Every device consumes the same ordered tiles.
type :: flex_insert_source
    type(flex_insert_tile) :: tile
    real(real64), pointer  :: z(:,:) => null(), density(:,:,:) => null()
    logical,      pointer  :: even(:) => null(), odd(:) => null()
    real,         pointer  :: gram_e(:,:) => null(), gram_o(:,:) => null()
    complex,      pointer  :: rhs_e(:,:) => null(), rhs_o(:,:) => null()
  contains
    procedure :: add_packed
end type flex_insert_source

type, abstract :: flex_insert_device
    class(gpu_array), allocatable :: residual
    integer,          allocatable :: position(:)
    integer                       :: pitch   = 0
    logical                       :: gathers = .false. ! finds a slot's samples itself, from the planes' geometry
    logical                       :: placed  = .false. ! a device that gathers has the iteration's lattice
    integer(int64)                :: peak_bound = 0_int64, room = 0_int64
  contains
    procedure :: end_batch
    procedure :: place
    procedure(tile_port), deferred :: add
    procedure(batch_port), deferred :: fetch
    procedure(kill_port), deferred :: kill
end type flex_insert_device

abstract interface
    subroutine tile_port( self, tile )
        import :: flex_insert_device, flex_insert_tile
        class(flex_insert_device), intent(inout) :: self
        type(flex_insert_tile),    intent(in)    :: tile
    end subroutine tile_port
    subroutine batch_port( self, source )
        import :: flex_insert_device, flex_insert_source
        class(flex_insert_device), intent(inout) :: self
        class(flex_insert_source), intent(inout) :: source
    end subroutine batch_port
    subroutine kill_port( self )
        import :: flex_insert_device
        class(flex_insert_device), intent(inout) :: self
    end subroutine kill_port
end interface

contains

    subroutine end_batch( self )
        class(flex_insert_device), intent(inout) :: self
        if( allocated(self%position) ) deallocate(self%position)
        if( allocated(self%residual) )then
            call self%residual%kill
            deallocate(self%residual)
        endif
    end subroutine end_batch

    ! The lattice point of every packed slot, its period and the farthest squared radius a stencil reaches.
    ! Only a device that gathers keeps them
    subroutine place( self, points, period, reach )
        class(flex_insert_device), intent(inout) :: self
        integer,                   intent(in)    :: points(:,:), period, reach
        if( self%gathers ) self%placed = size(points,2) > 0 .and. period > 0 .and. reach > 0
    end subroutine place

    subroutine add_packed( source, packed )
        class(flex_insert_source), intent(inout) :: source
        real,                      intent(in)    :: packed(:,:)
        integer :: i, j, q, p, np, nc, n
        np = size(source%gram_e,1)
        nc = size(source%rhs_e,1)
        n = size(source%gram_e,2)
        !$omp parallel do default(shared) private(i,j,q,p) schedule(static)
        do i = 1, n
            j = i+n
            source%gram_e(:,i) = source%gram_e(:,i) + packed(1:np,i)
            source%gram_o(:,i) = source%gram_o(:,i) + packed(1:np,j)
            do q = 1, nc
                p = np+2*q-1
                source%rhs_e(q,i) = source%rhs_e(q,i) + cmplx(packed(p,i),packed(p+1,i))
                source%rhs_o(q,i) = source%rhs_o(q,i) + cmplx(packed(p,j),packed(p+1,j))
            end do
        end do
        !$omp end parallel do
    end subroutine add_packed

    ! The same tile, addressing and two-slot reservation at planning and at dispatch.
    pure subroutine flex_insert_lattice_fit( box, k, npk, room, largest, fits, need, buffer )
        integer,        intent(in)  :: box, k, npk
        integer(int64), intent(in)  :: room, largest
        logical,        intent(out) :: fits
        integer(int64), intent(out) :: need, buffer
        integer(int64) :: width
        fits = .false.
        need = 0
        buffer = 0
        if( min(box,k,npk) < 1 .or. (box+1_int64)**2 > FLEX_INSERT_SAMPLES ) return
        width = int(k,int64)*(k+1_int64)/2+2_int64*k
        if( max(width,2_int64*npk) > huge(1) ) return
        call flex_insert_fit(int(width),2*npk,FLEX_INSERT_SAMPLES,27*FLEX_INSERT_SAMPLES, &
            &MAXIMGBATCHSZ,room,largest,fits,need,buffer)
    end subroutine flex_insert_lattice_fit

    ! Bound the live pass for two fits. Each can hold the previous and next packed sums, counts and offsets,
    ! taps, samples, channel scales, the lattice points of one half, the planes' geometry and sixteen numbers
    pure subroutine flex_insert_fit( width, slots, samples, taps, particles, room, largest, fits, need, buffer )
        integer,                  intent(in)  :: width, slots, samples, taps, particles
        integer(int64),           intent(in)  :: room, largest
        logical,                  intent(out) :: fits
        integer(int64),           intent(out) :: need
        integer(int64), optional, intent(out) :: buffer
        integer(int64) :: buffers(8)
        if( present(buffer) ) buffer = 0
        fits = .false.
        need = 0_int64
        if( min(width,slots,samples,taps,particles) < 1 .or. samples > FLEX_INSERT_SAMPLES ) return
        buffers = [int(width,int64)*slots, int(slots,int64)+1, 2_int64*taps, 4_int64*samples, &
            &int(width,int64)*particles, 3_int64*((slots+1_int64)/2), 20_int64*FLEX_INSERT_POSES, 16_int64]
        if( maxval(buffers) > huge(1)-255 ) return
        if( present(buffer) ) buffer = 4_int64*maxval(buffers)
        need = 8_int64*(sum(buffers)+buffers(1)+buffers(2))
        fits = (room < 0 .or. need <= room) .and. (largest < 0 .or. 4_int64*maxval(buffers) <= largest)
    end subroutine flex_insert_fit

end module simple_flex_insert_device
