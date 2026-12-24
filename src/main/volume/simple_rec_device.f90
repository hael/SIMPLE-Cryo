!@descr: host interface to the reconstruction device for padded transforms and one half's resident PCG vectors
module simple_rec_device
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: OSMPL_PAD_FAC
use simple_defs_volume,            only: REC_REAL_BYTES, REC_FFT_PEAK_BYTES, REC_CACHE_SETS, REC_NATIVE_VECTORS,&
    &REC_PACKED_DIAGONALS, REC_COMPLEX_BYTES
use simple_pcg_workspace,          only: pcg_workspace, pcg_step_norms
use simple_gpu_array_device,       only: gpu_array
implicit none
private
public :: rec_device, pcg_step_norms, rec_device_peak_bytes, rec_device_resident_bytes, rec_device_cache_bytes
public :: rec_device_buffer_bytes, rec_device_held_bytes, rec_device_hold_fit, REC_HELD_SLOTS
public :: rec_device_fit, REC_FIT_OK, REC_FIT_COUNTER, REC_FIT_BUFFER, REC_FIT_SHARE

! rec_device_fit's verdicts: the PCG fits; its working set would overflow the byte counter; one complex padded volume
! exceeds the largest buffer; the padded peak and the resident vectors exceed the share
integer, parameter :: REC_FIT_OK = 0, REC_FIT_COUNTER = 1, REC_FIT_BUFFER = 2, REC_FIT_SHARE = 3
! the operators a device keeps at once from their finalize to their last solve: a state's even and odd halves
integer, parameter :: REC_HELD_SLOTS = 2

type, abstract, extends(pcg_workspace) :: rec_device
  contains
    procedure(rhs_i),    deferred :: fold_rhs
    procedure(kernel_i), deferred :: finalize_kernel
    procedure(filter_i), deferred :: filter
    ! load clears the previous solve's vectors and weights. Call set_weights afterward when needed.
    procedure(load_i),   deferred :: load
    procedure(weights_i), deferred :: set_weights
    procedure(finish_i), deferred :: finish
    procedure(kill_i),   deferred :: kill
    ! An operator kept on the device from its finalize to its last solve, in a slot (1 to REC_HELD_SLOTS) under the
    ! token its right-hand side was kept with. A device that keeps none answers holds() with .false., gives token 0
    ! and does nothing in the others; one that keeps them overrides all of these
    procedure :: holds               => holds_nothing
    procedure :: allow_hold          => allow_hold_nothing
    procedure :: fold_rhs_held       => fold_rhs_held_nothing
    procedure :: finalize_kernel_held => finalize_kernel_held_nothing
    procedure :: hold_weights        => hold_weights_nothing
    procedure :: load_held           => load_held_nothing
    procedure :: finish_kept         => finish_kept_nothing
    procedure :: held_kernel_sums    => held_kernel_sums_nothing
    procedure :: release_held        => release_held_nothing
end type

abstract interface
    subroutine rhs_i(self, packed, rhs)
        import rec_device
        class(rec_device),   intent(inout) :: self
        complex, contiguous, intent(in)    :: packed(:,:,:)
        real,    contiguous, intent(out)   :: rhs(:,:,:)
    end subroutine
    subroutine kernel_i(self, kernel, dep, floor)
        import rec_device
        class(rec_device), intent(inout) :: self
        real, contiguous,  intent(inout) :: kernel(:,:,:)
        real,              intent(in)    :: dep(:), floor
    end subroutine
    subroutine filter_i(self, x, diagonal)
        import rec_device
        class(rec_device), intent(inout) :: self
        real, contiguous,  intent(inout) :: x(:,:,:)
        real, contiguous,  intent(in)    :: diagonal(:,:,:)
    end subroutine
    subroutine load_i(self, b, x, khat, lambda, ml_prior)
        import rec_device
        class(rec_device),          intent(inout) :: self
        real, contiguous,           intent(in)    :: b(:,:,:), x(:,:,:), khat(:,:,:)
        real,                       intent(in)    :: lambda
        real, optional, contiguous, intent(in)    :: ml_prior(:,:,:)
    end subroutine
    subroutine weights_i(self, env, precond, mask)
        import rec_device
        class(rec_device),          intent(inout) :: self
        real, contiguous,           intent(in)    :: env(:,:,:)
        real, optional, contiguous, intent(in)    :: precond(:,:,:), mask(:,:,:)
    end subroutine
    subroutine finish_i(self, x)
        import rec_device
        class(rec_device), intent(inout) :: self
        real, contiguous,  intent(out)   :: x(:,:,:)
    end subroutine
    subroutine kill_i(self)
        import rec_device
        class(rec_device), intent(inout) :: self
    end subroutine
end interface

contains

    ! The device's sizes on a padded lattice of padded voxels a side, one formula for the device and the plan: its
    ! live allowance (resident vectors, transform scratch and transient graphs), what stays resident of one half's
    ! solve, and the cache of freed buffers it keeps for the transforms' reuse
    pure integer(int64) function rec_device_buffer_bytes( padded )
        integer, intent(in) :: padded
        rec_device_buffer_bytes = REC_COMPLEX_BYTES * int(padded,int64)**3
    end function rec_device_buffer_bytes

    pure integer(int64) function rec_device_peak_bytes( padded )
        integer, intent(in) :: padded
        rec_device_peak_bytes = REC_FFT_PEAK_BYTES * int(padded, int64)**3
    end function rec_device_peak_bytes

    pure integer(int64) function rec_device_resident_bytes( padded )
        integer, intent(in) :: padded
        integer(int64) :: m
        m = int(padded, int64)
        rec_device_resident_bytes = REC_REAL_BYTES * (REC_NATIVE_VECTORS * (m / int(OSMPL_PAD_FAC, int64))**3 +&
            &REC_PACKED_DIAGONALS * (m / 2_int64 + 1_int64) * m**2)
    end function rec_device_resident_bytes

    ! what a device keeps beside a solve's vectors when it holds both halves' operators of a state: a half's
    ! right-hand side before its support and its shipped map left for another device (native), its kernel and its
    ! preconditioner (packed), and once the envelope, its inverse and a solve's window (native)
    pure integer(int64) function rec_device_held_bytes( padded )
        integer, intent(in) :: padded
        integer(int64) :: m, native, packed
        m      = int(padded, int64)
        native = (m / int(OSMPL_PAD_FAC, int64))**3
        packed = (m / 2_int64 + 1_int64) * m**2
        rec_device_held_bytes = REC_REAL_BYTES * (int(REC_HELD_SLOTS, int64) * 2_int64 * (native + packed) + 3_int64 * native)
    end function rec_device_held_bytes

    pure integer(int64) function rec_device_cache_bytes( padded )
        integer, intent(in) :: padded
        rec_device_cache_bytes = REC_CACHE_SETS * rec_device_peak_bytes(padded)
    end function rec_device_cache_bytes

    ! The PCG device's fit on a padded lattice, one predicate for the plan and the device's setup: the padded peak and
    ! the resident vectors (need) within the share, one complex padded volume within the largest buffer; a share or a
    ! largest buffer below zero is unknown and refuses nothing. room is what the share leaves the cache of freed
    ! buffers (zero at an exact fit; -1 when the share is unknown). status is one of REC_FIT_*
    pure subroutine rec_device_fit( padded, share, largest, status, need, room )
        integer,        intent(in)  :: padded
        integer(int64), intent(in)  :: share, largest
        integer,        intent(out) :: status
        integer(int64), intent(out) :: need, room
        integer(int64) :: m
        m      = int(padded, int64)
        need   = 0_int64
        room   = -1_int64
        status = REC_FIT_COUNTER
        if( m < 1 ) return
        ! the largest count a padded box takes is its cache, a multiple of its peak
        if( m > huge(m) / m / m / rec_device_cache_bytes(1) ) return
        need   = rec_device_peak_bytes(padded) + rec_device_resident_bytes(padded)
        status = REC_FIT_BUFFER
        if( largest >= 0_int64 .and. rec_device_buffer_bytes(padded) > largest ) return
        status = REC_FIT_SHARE
        if( share >= 0_int64 .and. need > share ) return
        status = REC_FIT_OK
        if( share >= 0_int64 ) room = share - need
    end subroutine rec_device_fit

    ! Whether a state's operators stay on the device from their finalize to their last solve, one predicate for the
    ! device's owner and the plan: the kept operators and the larger of the solve's peak and what another device
    ! takes while they live (beside) within room, the share less the solve's resident vectors; a room below zero is
    ! unknown and refuses nothing
    pure logical function rec_device_hold_fit( padded, room, beside ) result( l_fits )
        integer,        intent(in) :: padded
        integer(int64), intent(in) :: room, beside
        l_fits = .true.
        if( room < 0_int64 ) return
        l_fits = rec_device_held_bytes(padded) + max(rec_device_peak_bytes(padded), beside) <= room
    end function rec_device_hold_fit

    ! whether the device keeps operators on it: none unless a device says so
    logical function holds_nothing( self )
        class(rec_device), intent(in) :: self
        holds_nothing = .false.
    end function holds_nothing

    ! the owner's word that the kept operators fit beside the solve: a device that keeps none has nothing to allow
    subroutine allow_hold_nothing( self, l_allow )
        class(rec_device), intent(inout) :: self
        logical,           intent(in)    :: l_allow
    end subroutine allow_hold_nothing

    ! The cropped right-hand side of the packed half lattice times invenv, kept in slot before its support; token
    ! names what the slot holds from now on. Nothing comes back to the host
    subroutine fold_rhs_held_nothing( self, slot, packed, invenv, token )
        class(rec_device),   intent(inout) :: self
        integer,             intent(in)    :: slot
        complex, contiguous, intent(in)    :: packed(:,:,:)
        real,    contiguous, intent(in)    :: invenv(:,:,:)
        integer(int64),      intent(out)   :: token
        token = 0_int64
    end subroutine fold_rhs_held_nothing

    ! finalize_kernel's corrected kernel times scale, kept in slot under token. Nothing comes back to the host
    subroutine finalize_kernel_held_nothing( self, slot, token, kernel, dep, floor, scale )
        class(rec_device), intent(inout) :: self
        integer,           intent(in)    :: slot
        integer(int64),    intent(in)    :: token
        real, contiguous,  intent(in)    :: kernel(:,:,:)
        real,              intent(in)    :: dep(:), floor, scale
    end subroutine finalize_kernel_held_nothing

    ! the solve's envelope (one for the device) and the slot's preconditioner, replacing the one it held
    subroutine hold_weights_nothing( self, slot, token, env, precond )
        class(rec_device), intent(inout) :: self
        integer,           intent(in)    :: slot
        integer(int64),    intent(in)    :: token
        real, contiguous,  intent(in)    :: env(:,:,:), precond(:,:,:)
    end subroutine hold_weights_nothing

    ! Load from the slot's kept operator: its right-hand side on the support, where the soft output window is
    ! positive (no window: the whole), its kernel (plus ml_prior), its preconditioner and the envelope. The
    ! window and x come from the host, x only when it is not cold (all zero): a cold start is made on the device
    subroutine load_held_nothing( self, slot, token, x, cold, lambda, window, ml_prior )
        class(rec_device),          intent(inout) :: self
        integer,                    intent(in)    :: slot
        integer(int64),             intent(in)    :: token
        real, contiguous,           intent(in)    :: x(:,:,:)
        logical,                    intent(in)    :: cold
        real,                       intent(in)    :: lambda
        real, optional, contiguous, intent(in)    :: window(:,:,:), ml_prior(:,:,:)
    end subroutine load_held_nothing

    ! finish, and the map the host ships (a kept load's window times the solution) left on the device in kept for
    ! another device to take; a device that keeps none leaves kept holding nothing
    subroutine finish_kept_nothing( self, x, kept )
        class(rec_device),             intent(inout) :: self
        real,             contiguous,  intent(out)   :: x(:,:,:)
        class(gpu_array), allocatable, intent(inout) :: kept
        call self%finish(x)
        if( allocated(kept) )then
            call kept%kill
            deallocate(kept)
        endif
    end subroutine finish_kept_nothing

    ! the sums of |kernel| and kernel**2 of the slot's kept kernel over the voxels where ml_prior is positive
    subroutine held_kernel_sums_nothing( self, slot, token, ml_prior, sum_abs, sum_sq )
        use, intrinsic :: iso_fortran_env, only: real64
        class(rec_device), intent(inout) :: self
        integer,           intent(in)    :: slot
        integer(int64),    intent(in)    :: token
        real, contiguous,  intent(in)    :: ml_prior(:,:,:)
        real(real64),      intent(out)   :: sum_abs, sum_sq
        sum_abs = 0._real64
        sum_sq  = 0._real64
    end subroutine held_kernel_sums_nothing

    ! what slot holds is released (slot 0: every slot and the envelopes); harmless on an empty slot
    subroutine release_held_nothing( self, slot )
        class(rec_device), intent(inout) :: self
        integer,           intent(in)    :: slot
    end subroutine release_held_nothing

end module simple_rec_device
