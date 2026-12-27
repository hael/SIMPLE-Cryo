!@descr: what one process of one role needs for one step: named host and device terms
! A term is fixed, per batch particle or per thread, or spare: taken up to its bytes where there is room. The terms
! are sizes the modules that allocate them own; a demand only names and adds them.
module simple_resource_demand
use, intrinsic :: iso_fortran_env, only: int64, real64
implicit none

public :: byte_sum, byte_product, byte_charge
public :: demand, DEMAND_FIXED, DEMAND_PER_PTCL, DEMAND_PER_THREAD, DEMAND_SPARE
public :: lane_held_bytes
private

integer,        parameter :: DEMAND_FIXED = 1, DEMAND_PER_PTCL = 2, DEMAND_PER_THREAD = 3, DEMAND_SPARE = 4
! what a part's process holds before its first pass, its project and builder among it: 0.33 GB at 16,905 particles and
! 0.39 GB at 57,970 were measured
integer(int64), parameter :: LANE_START_BYTES   = 320000000_int64
integer(int64), parameter :: LANE_PROJECT_BYTES = 1500_int64 ! more for each of the project's particles
integer,        parameter :: NAME_LEN           = 40

type :: demand
    private
    character(len=:),        allocatable :: role
    character(len=NAME_LEN), allocatable :: names(:)
    integer(int64),          allocatable :: bytes(:)
    integer,                 allocatable :: scaling(:)
    logical,                 allocatable :: on_device(:)
    integer                              :: nterms = 0
    logical                              :: exists = .false.
  contains
    procedure :: new
    procedure :: add_host
    procedure :: add_device
    procedure :: add_demand
    procedure :: role_name
    procedure :: host_bytes
    procedure :: device_bytes
    procedure :: spare_bytes
    procedure :: spare_host_bytes
    procedure :: nterms_held
    procedure :: term
    procedure :: largest_term
    procedure :: kill
    procedure, private :: add_term
    procedure, private :: sum_spare
end type demand

contains

    subroutine new( self, role )
        class(demand),    intent(inout) :: self
        character(len=*), intent(in)    :: role
        call self%kill
        self%role = trim(role)
        allocate(self%names(0), self%bytes(0), self%scaling(0), self%on_device(0))
        self%exists = .true.
    end subroutine new

    ! What a lane of a run on a project of nptcls particles holds when a pass starts, without its particle store: its
    ! process with the project, and on the GPU route (l_gpu) the device's library (shares_host: the device's memory is
    ! the host's)
    integer(int64) function lane_held_bytes( nptcls, l_gpu, shares_host ) result( held )
        use simple_gpu_budget, only: gpu_library_host_bytes
        integer, intent(in) :: nptcls
        logical, intent(in) :: l_gpu, shares_host
        held = LANE_START_BYTES + LANE_PROJECT_BYTES * int(max(0, nptcls), int64)
        if( l_gpu ) held = held + gpu_library_host_bytes(shares_host)
    end function lane_held_bytes

    ! a host term of nbytes, fixed, per batch particle, per thread or spare
    subroutine add_host( self, name, nbytes, scaling )
        class(demand),    intent(inout) :: self
        character(len=*), intent(in)    :: name
        integer(int64),   intent(in)    :: nbytes
        integer,          intent(in)    :: scaling
        call self%add_term(name, nbytes, scaling, .false.)
    end subroutine add_host

    ! a device term of nbytes, fixed, per batch particle or spare
    subroutine add_device( self, name, nbytes, scaling )
        class(demand),    intent(inout) :: self
        character(len=*), intent(in)    :: name
        integer(int64),   intent(in)    :: nbytes
        integer,          intent(in)    :: scaling
        call self%add_term(name, nbytes, scaling, .true.)
    end subroutine add_device

    ! every term of other, for a process that takes both roles
    subroutine add_demand( self, other )
        class(demand), intent(inout) :: self
        class(demand), intent(in)    :: other
        integer :: i
        do i = 1, other%nterms
            call self%add_term(trim(other%names(i)), other%bytes(i), other%scaling(i), other%on_device(i))
        end do
    end subroutine add_demand

    subroutine add_term( self, name, nbytes, scaling, l_device )
        class(demand),    intent(inout) :: self
        character(len=*), intent(in)    :: name
        integer(int64),   intent(in)    :: nbytes
        integer,          intent(in)    :: scaling
        logical,          intent(in)    :: l_device
        character(len=NAME_LEN) :: nm
        nm = name
        self%names     = [self%names, nm]
        self%bytes     = [self%bytes, max(0_int64, nbytes)]
        self%scaling   = [self%scaling, scaling]
        self%on_device = [self%on_device, l_device]
        self%nterms    = self%nterms + 1
    end subroutine add_term

    function role_name( self ) result( role )
        class(demand), intent(in) :: self
        character(len=:), allocatable :: role
        role = ''
        if( allocated(self%role) ) role = self%role
    end function role_name

    ! the host bytes of a batch of nptcls particles at nthr threads
    integer(int64) function host_bytes( self, nptcls, nthr )
        class(demand), intent(in) :: self
        integer,       intent(in) :: nptcls, nthr
        host_bytes = sum_terms(self, .false., nptcls, nthr)
    end function host_bytes

    ! the device bytes of a batch of nptcls particles, the spare ones in full
    integer(int64) function device_bytes( self, nptcls )
        class(demand), intent(in) :: self
        integer,       intent(in) :: nptcls
        device_bytes = sum_terms(self, .true., nptcls, 1)
    end function device_bytes

    ! of the device bytes, those it takes only where there is room
    integer(int64) function spare_bytes( self )
        class(demand), intent(in) :: self
        spare_bytes = self%sum_spare(.true.)
    end function spare_bytes

    ! of the host bytes, those it takes only where there is room
    integer(int64) function spare_host_bytes( self )
        class(demand), intent(in) :: self
        spare_host_bytes = self%sum_spare(.false.)
    end function spare_host_bytes

    integer function nterms_held( self )
        class(demand), intent(in) :: self
        nterms_held = self%nterms
    end function nterms_held

    ! term i: its name, its bytes at a batch of nptcls and nthr threads, whether it is on the device
    subroutine term( self, i, nptcls, nthr, name, nbytes, l_device )
        class(demand),                 intent(in)  :: self
        integer,                       intent(in)  :: i, nptcls, nthr
        character(len=:), allocatable, intent(out) :: name
        integer(int64),                intent(out) :: nbytes
        logical,                       intent(out) :: l_device
        name     = trim(self%names(i))
        nbytes   = scaled(self%bytes(i), self%scaling(i), nptcls, nthr)
        l_device = self%on_device(i)
    end subroutine term

    ! the name of the term with the most bytes at a batch of nptcls and nthr threads; empty without terms
    function largest_term( self, nptcls, nthr ) result( name )
        class(demand), intent(in) :: self
        integer,       intent(in) :: nptcls, nthr
        character(len=:), allocatable :: name
        integer(int64) :: best, b
        integer        :: i
        name = ''
        best = -1_int64
        do i = 1, self%nterms
            ! a spare host term is charged to no layout
            if( self%scaling(i) == DEMAND_SPARE .and. .not. self%on_device(i) ) cycle
            b = scaled(self%bytes(i), self%scaling(i), nptcls, nthr)
            if( b > best )then
                best = b
                name = trim(self%names(i))
            endif
        end do
    end function largest_term

    subroutine kill( self )
        class(demand), intent(inout) :: self
        if( allocated(self%role)      ) deallocate(self%role)
        if( allocated(self%names)     ) deallocate(self%names)
        if( allocated(self%bytes)     ) deallocate(self%bytes)
        if( allocated(self%scaling)   ) deallocate(self%scaling)
        if( allocated(self%on_device) ) deallocate(self%on_device)
        self%nterms = 0
        self%exists = .false.
    end subroutine kill

    ! the sum of the host's (l_device false) or the device's spare terms
    integer(int64) function sum_spare( self, l_device ) result( s )
        class(demand), intent(in) :: self
        logical,       intent(in) :: l_device
        integer :: i
        s = 0_int64
        do i = 1, self%nterms
            if( (self%on_device(i) .eqv. l_device) .and. self%scaling(i) == DEMAND_SPARE ) s = byte_sum(s, self%bytes(i))
        end do
    end function sum_spare

    ! the sum of the host (l_device false) or device terms at a batch of nptcls and nthr threads
    integer(int64) function sum_terms( self, l_device, nptcls, nthr ) result( s )
        class(demand), intent(in) :: self
        logical,       intent(in) :: l_device
        integer,       intent(in) :: nptcls, nthr
        integer :: i
        s = 0_int64
        do i = 1, self%nterms
            if( self%on_device(i) .neqv. l_device ) cycle
            s = byte_sum(s, scaled(self%bytes(i), self%scaling(i), nptcls, nthr))
        end do
    end function sum_terms

    pure integer(int64) function scaled( nbytes, scaling, nptcls, nthr )
        integer(int64), intent(in) :: nbytes
        integer,        intent(in) :: scaling, nptcls, nthr
        select case(scaling)
            case(DEMAND_PER_PTCL)
                scaled = byte_product(nbytes, int(max(0, nptcls), int64))
            case(DEMAND_PER_THREAD)
                scaled = byte_product(nbytes, int(max(1, nthr), int64))
            case DEFAULT
                scaled = nbytes
        end select
    end function scaled

    ! Saturation is a refusal, never a negative term that looks like free space.
    pure integer(int64) function byte_sum( a, b )
        integer(int64), intent(in) :: a, b
        byte_sum = huge(a)
        if( min(a,b) < 0 ) return
        if( a <= huge(a)-b ) byte_sum = a+b
    end function byte_sum

    pure integer(int64) function byte_product( a, b )
        integer(int64), intent(in) :: a, b
        byte_product = huge(a)
        if( min(a,b) < 0 ) return
        if( a <= huge(a)/max(1_int64,b) ) byte_product = a*b
    end function byte_product

    pure integer(int64) function byte_charge( safety, nbytes )
        real,           intent(in) :: safety
        integer(int64), intent(in) :: nbytes
        real(real64) :: amount
        byte_charge = huge(nbytes)
        if( nbytes < 0 ) return
        if( safety <= 1.0 )then
            byte_charge = nbytes
            return
        endif
        amount = real(safety,real64)*real(nbytes,real64)
        if( amount < real(huge(nbytes),real64) ) byte_charge = int(amount,int64)
    end function byte_charge

end module simple_resource_demand
