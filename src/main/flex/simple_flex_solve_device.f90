!@descr: workspace of a coupled FLEX solve, reused sequentially for the halves and the merge
module simple_flex_solve_device
use, intrinsic :: iso_fortran_env, only: int64
use simple_pcg_workspace,          only: pcg_workspace, pcg_step_norms
implicit none
private
public :: flex_solve_device, flex_solve_system, flex_solve_fit, pcg_workspace, pcg_step_norms
public :: solve_lap

abstract interface
    subroutine solve_lap( name )
        character(len=*), intent(in) :: name
    end subroutine solve_lap
    subroutine make_workspace( work )
        import :: pcg_workspace
        class(pcg_workspace), allocatable, intent(out) :: work
    end subroutine make_workspace
end interface

! A zero-start system, borrowed from load through finish. The solution is returned in x.
type :: flex_solve_system
    real,                      contiguous, pointer :: b(:) => null(), x(:) => null()
    procedure(make_workspace), pointer, nopass     :: make_host => null()
    procedure(solve_lap),      pointer, nopass     :: lap       => null()
    integer,                   contiguous, pointer :: slots(:,:,:) => null(), pairs(:,:) => null()
    real,                      contiguous, pointer :: density(:,:) => null(), inverse(:,:) => null(), lambda(:) => null()
    real,                      contiguous, pointer :: dep(:) => null(), crop(:,:,:) => null(), mask(:,:,:) => null(), ridge(:,:) => null()
    complex,                   contiguous, pointer :: rhs(:,:)  => null()
    real                                           :: dep_floor = 0.
end type flex_solve_system

type, abstract :: flex_solve_device
    logical                           :: resident   = .false.
    integer(int64)                    :: peak_bound = 0_int64
    integer(int64)                    :: room       = -1_int64 ! device bytes lent to a solve, negative: the budget's room
    integer                           :: group      = 0        ! components a transform of the last loaded solve takes
    class(pcg_workspace), allocatable :: work
  contains
    procedure(load_port), deferred :: load
    procedure(close_port), deferred :: finish
    procedure(close_port), deferred :: kill
end type flex_solve_device

abstract interface
    subroutine load_port( self, system )
        import :: flex_solve_device, flex_solve_system
        class(flex_solve_device), intent(inout) :: self
        class(flex_solve_system), intent(in)    :: system
    end subroutine load_port
    subroutine close_port( self )
        import :: flex_solve_device
        class(flex_solve_device), intent(inout) :: self
    end subroutine close_port
end interface
contains

    ! Count both copies of the Gram bank while joining slabs, the packed inputs,
    ! tables, twelve native fields and one forward/inverse batch including casts
    ! and stride copies. Small ranks peaked higher relative to that estimate.
    ! Allow extra scratch for up to four components or the calibrated percentage,
    ! whichever is larger. See the distributed FLEX note for measurements.
    ! A batch transforms all k components where room holds that solve. Where it does
    ! not, k is split over the fewest batches that fit: group components in
    ! each, with the spectra of all k held on both sides of the coupled product.
    pure subroutine flex_solve_fit( box, k, slots, room, largest, fits, need, buffer, group )
        integer,                  intent(in)  :: box, k, slots
        integer(int64),           intent(in)  :: room, largest
        logical,                  intent(out) :: fits
        integer(int64),           intent(out) :: need
        integer(int64), optional, intent(out) :: buffer
        integer,        optional, intent(out) :: group
        integer(int64), parameter :: MARGIN_PERCENT = 29_int64, BATCH_WORDS = 24_int64, HELD_WORDS = 2_int64
        integer(int64), parameter :: EXTRA_WORDS = 20_int64, EXTRA_RANK = 4_int64
        integer(int64) :: n, m, half, pairs, dense, packed, words, biggest
        integer        :: nbatches, g
        if( present(buffer) ) buffer = 0
        if( present(group) ) group = 0
        fits = .false.
        need = 0_int64
        if( min(box,k,slots) < 1 .or. mod(box,2) /= 0 ) return
        if( box > 1024 .or. k > 65535 ) return
        n = int(box,int64)**3
        m = 8*n
        half = (box+1_int64)*(2*box)**2
        pairs = int(k,int64)*(k+1)/2
        if( pairs > (huge(1)-255)/max(half,slots+1_int64) ) return
        dense = pairs*half
        packed = pairs*slots
        do nbatches = 1, k
            g = (k+nbatches-1)/nbatches
            words = BATCH_WORDS*g
            if( g < k ) words = words + HELD_WORDS*k
            biggest = 4*max(dense,packed,2*m*g,half*k,2_int64*k*(slots+1_int64))
            need = 4*(2*dense + 2*packed + 2_int64*k*slots + 12*n*k + 2*half + m + words*m)
            need = need + max(4*EXTRA_WORDS*m*min(int(g,int64),EXTRA_RANK), (MARGIN_PERCENT*need + 99_int64)/100_int64)
            fits = (room < 0 .or. need <= room) .and. (largest < 0 .or. biggest <= largest)
            if( fits ) exit
        end do
        if( present(buffer) ) buffer = biggest
        if( present(group) ) group = g
    end subroutine flex_solve_fit
end module simple_flex_solve_device
