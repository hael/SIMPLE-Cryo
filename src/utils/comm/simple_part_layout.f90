!@descr: the fields of one contribution of a part: kinds, capacities and aligned offsets, sized in checked arithmetic
! A slot is a header of PX_HEADER_BYTES, a table of PX_FIELD_BYTES a field and the payload, every field at a multiple
! of PX_ALIGNMENT; both its writer and its reader build the layout from their own parameters and compare the table. A
! size that overflows a 64-bit integer, or a capacity below zero, makes the layout invalid: its sizes are then -1.
module simple_part_layout
use, intrinsic :: iso_fortran_env, only: int64
implicit none

public :: part_layout, px_kind_bytes, px_sum, px_product, px_align
public :: PX_I4, PX_I8, PX_R4, PX_R8, PX_C4, PX_CH, PX_ALIGNMENT, PX_HEADER_BYTES, PX_FIELD_BYTES
private

! the kinds of a field's elements: 32- and 64-bit integers, single and double reals, single complex, characters
integer, parameter :: PX_I4 = 1, PX_I8 = 2, PX_R4 = 3, PX_R8 = 4, PX_C4 = 5, PX_CH = 6
integer, parameter :: PX_ALIGNMENT    = 64 ! every field, and every slot of a shared exchange, starts at a multiple
integer, parameter :: PX_HEADER_BYTES = 64 ! a slot's fixed header
integer, parameter :: PX_FIELD_BYTES  = 32 ! a row of a slot's field table: id, kind, capacity, length, offset
integer, parameter :: PX_MAX_FIELDS   = 32

type :: part_layout
    private
    integer,        allocatable :: id(:), kind(:)
    integer(int64), allocatable :: cap(:)      ! capacity of each field in elements
    integer(int64), allocatable :: off(:)      ! offset of each field in the payload (bytes)
    integer(int64)              :: payload = 0 ! bytes of the payload; -1 for an invalid layout
    integer                     :: family  = 0
    integer                     :: n       = 0
  contains
    procedure :: new
    procedure :: add
    procedure :: get_family
    procedure :: nfields
    procedure :: field
    procedure :: index_of
    procedure :: is_valid
    procedure :: table_bytes
    procedure :: payload_bytes
    procedure :: slot_bytes
    procedure :: same
    procedure :: kill
end type part_layout

contains

    ! an empty layout of the contributions of family (the caller's number for what the parts publish)
    subroutine new( self, family )
        class(part_layout), intent(inout) :: self
        integer,            intent(in)    :: family
        call self%kill()
        self%family = family
        allocate(self%id(0), self%kind(0), self%cap(0), self%off(0))
    end subroutine new

    ! appends field id of kind and capacity elements at the next aligned offset; an id already there, an unknown
    ! kind, a negative capacity, more than PX_MAX_FIELDS fields or a size that overflows invalidates the layout
    subroutine add( self, id, kind, capacity )
        class(part_layout), intent(inout) :: self
        integer,            intent(in)    :: id, kind
        integer(int64),     intent(in)    :: capacity
        integer(int64) :: start, nbytes
        if( .not. allocated(self%id) ) call self%new(0)
        if( self%payload < 0_int64 ) return
        if( self%index_of(id) > 0 .or. px_kind_bytes(kind) < 1 .or. capacity < 0_int64 .or. self%n >= PX_MAX_FIELDS )then
            self%payload = -1_int64
            return
        endif
        start  = px_align(self%payload)
        nbytes = px_product(capacity, int(px_kind_bytes(kind), int64))
        self%id   = [self%id,   id]
        self%kind = [self%kind, kind]
        self%cap  = [self%cap,  capacity]
        self%off  = [self%off,  start]
        self%n    = self%n + 1
        self%payload = px_sum(start, nbytes)
    end subroutine add

    integer function get_family( self )
        class(part_layout), intent(in) :: self
        get_family = self%family
    end function get_family

    integer function nfields( self )
        class(part_layout), intent(in) :: self
        nfields = self%n
    end function nfields

    ! field i: its id, kind, capacity (elements) and offset in the payload (bytes)
    subroutine field( self, i, id, kind, capacity, offset )
        class(part_layout), intent(in)  :: self
        integer,            intent(in)  :: i
        integer,            intent(out) :: id, kind
        integer(int64),     intent(out) :: capacity, offset
        id       = self%id(i)
        kind     = self%kind(i)
        capacity = self%cap(i)
        offset   = self%off(i)
    end subroutine field

    ! the position of field id in the table, 0 when it is not there
    pure integer function index_of( self, id )
        class(part_layout), intent(in) :: self
        integer,            intent(in) :: id
        integer :: i
        index_of = 0
        do i = 1, self%n
            if( self%id(i) == id )then
                index_of = i
                return
            endif
        enddo
    end function index_of

    pure logical function is_valid( self )
        class(part_layout), intent(in) :: self
        is_valid = allocated(self%id) .and. self%payload >= 0_int64
    end function is_valid

    ! the header and the field table, aligned: where the payload starts in a slot
    integer(int64) function table_bytes( self )
        class(part_layout), intent(in) :: self
        table_bytes = px_align(int(PX_HEADER_BYTES, int64) + int(PX_FIELD_BYTES, int64) * int(self%n, int64))
    end function table_bytes

    integer(int64) function payload_bytes( self )
        class(part_layout), intent(in) :: self
        payload_bytes = -1_int64
        if( self%is_valid() ) payload_bytes = px_align(self%payload)
    end function payload_bytes

    ! the bytes one slot of this layout occupies, a multiple of PX_ALIGNMENT; -1 for an invalid layout
    integer(int64) function slot_bytes( self )
        class(part_layout), intent(in) :: self
        slot_bytes = -1_int64
        if( self%is_valid() ) slot_bytes = px_sum(self%table_bytes(), self%payload_bytes())
    end function slot_bytes

    ! whether other has the same family and the same fields in the same order, kinds, capacities and offsets
    logical function same( self, other )
        class(part_layout), intent(in) :: self, other
        same = .false.
        if( .not. (self%is_valid() .and. other%is_valid()) ) return
        if( self%family /= other%family .or. self%n /= other%n ) return
        if( any(self%id /= other%id) .or. any(self%kind /= other%kind) ) return
        if( any(self%cap /= other%cap) .or. any(self%off /= other%off) ) return
        same = .true.
    end function same

    subroutine kill( self )
        class(part_layout), intent(inout) :: self
        if( allocated(self%id)   ) deallocate(self%id)
        if( allocated(self%kind) ) deallocate(self%kind)
        if( allocated(self%cap)  ) deallocate(self%cap)
        if( allocated(self%off)  ) deallocate(self%off)
        self%payload = 0_int64
        self%family  = 0
        self%n       = 0
    end subroutine kill

    ! ---- sizes ----

    ! the bytes of one element of kind, 0 for an unknown kind
    pure integer function px_kind_bytes( kind )
        integer, intent(in) :: kind
        select case( kind )
            case( PX_I4, PX_R4 )
                px_kind_bytes = 4
            case( PX_I8, PX_R8, PX_C4 )
                px_kind_bytes = 8
            case( PX_CH )
                px_kind_bytes = 1
            case DEFAULT
                px_kind_bytes = 0
        end select
    end function px_kind_bytes

    ! a + b, -1 when either is negative or the sum overflows
    pure integer(int64) function px_sum( a, b )
        integer(int64), intent(in) :: a, b
        px_sum = -1_int64
        if( a < 0_int64 .or. b < 0_int64 ) return
        if( a > huge(a) - b ) return
        px_sum = a + b
    end function px_sum

    ! a * b, -1 when either is negative or the product overflows
    pure integer(int64) function px_product( a, b )
        integer(int64), intent(in) :: a, b
        px_product = -1_int64
        if( a < 0_int64 .or. b < 0_int64 ) return
        if( b > 0_int64 )then
            if( a > huge(a) / b ) return
        endif
        px_product = a * b
    end function px_product

    ! a raised to the next multiple of PX_ALIGNMENT, -1 when a is negative or that overflows
    pure integer(int64) function px_align( a )
        integer(int64), intent(in) :: a
        integer(int64) :: up
        px_align = -1_int64
        up = px_sum(a, int(PX_ALIGNMENT - 1, int64))
        if( up < 0_int64 ) return
        px_align = (up / int(PX_ALIGNMENT, int64)) * int(PX_ALIGNMENT, int64)
    end function px_align

end module simple_part_layout
