!@descr: a part's share of the GPU's memory, and from it its tiles' size, a match's work and the cap of MLX's cache
! The device's memory divided by the parts that share the device, less a reserve for each part's runtime: 4 GiB where
! the device's memory is the host's, 1 GiB on a card with its own. At most half of the share is a tile's arrays or a
! match's work in flight, each capped; the rest is for what stays resident and for MLX's cache, whose limit follows
! what is resident. The budget shapes tiles and the cache; it never chooses the route. It computes and speaks to no
! library: the device that counts on it sets the cache's cap there.
module simple_gpu_budget
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: GIB
implicit none

public :: gpu_budget, gpu_runtime_reserve, gpu_cache_cap, gpu_cache_threshold, gpu_work_charge, gpu_share_count, gpu_share_bytes
public :: gpu_plan_bytes, gpu_library_host_bytes
private

! what a part's runtime takes of the device beside MLX's arrays: of memory the device shares with the host, and of a
! card's own, where a part's context was measured at 0.4 to 0.7 GiB
integer(int64), parameter :: RUNTIME_RESERVE_HOST = 4_int64 * GIB
integer(int64), parameter :: RUNTIME_RESERVE_OWN  = 1_int64 * GIB
! what loading the GPU's library adds to a process's host memory where the card has its own: a lane of refine2D held 0.72 to
! 0.75 GB more at its second pass than before it had opened the card (MLX on CUDA 13.0)
integer(int64), parameter :: LIBRARY_HOST_OWN     = 800000000_int64
integer(int64), parameter :: TILE_CAP             = 1_int64 * GIB  ! a tile's arrays are never larger
integer(int64), parameter :: TILE_FLOOR           = GIB / 16_int64 ! nor smaller: a share too small still gets a tile
integer(int64), parameter :: GPU_WORK_CAP         = 4_int64 * GIB  ! the work of a match in flight is never larger
integer(int64), parameter :: CACHE_FLOOR          = GIB / 4_int64  ! the cache is never capped below this

type :: gpu_budget
    private
    integer(int64) :: device    = -1_int64 ! the device's memory (bytes); -1 unknown
    integer(int64) :: largest   = -1_int64 ! the largest single buffer the device allocates; -1 unknown
    integer(int64) :: share     = 0_int64  ! this part's share
    integer(int64) :: tile      = 0_int64  ! the bytes a tile's arrays may take
    integer(int64) :: resident  = 0_int64  ! the bytes that stay on the device across the part's calls
    integer(int64) :: top       = 0_int64  ! the most that stayed there at once since the budget was made
    integer(int64) :: cache     = 0_int64  ! the cap of MLX's cache
    integer(int64) :: cache_cap = -1_int64 ! a cap the caller set on the cache; -1 none
    integer        :: nparts    = 1
    logical        :: l_host    = .false.  ! the device's memory is the host's
    logical        :: exists    = .false.
  contains
    procedure :: new
    procedure :: hold_resident
    procedure :: cap_cache
    procedure :: device_memory
    procedure :: shares_host
    procedure :: share_bytes
    procedure :: tile_bytes
    procedure :: work_bytes
    procedure :: resident_bytes
    procedure :: room_bytes
    procedure :: resident_top_bytes
    procedure :: cache_bytes
    procedure :: cache_beside
    procedure :: largest_buffer
    procedure :: describe
    procedure :: kill
end type gpu_budget

contains

    ! what a part's runtime takes of the device beside MLX's arrays
    pure integer(int64) function gpu_runtime_reserve( shares_host )
        logical, intent(in) :: shares_host
        gpu_runtime_reserve = merge(RUNTIME_RESERVE_HOST, RUNTIME_RESERVE_OWN, shares_host)
    end function gpu_runtime_reserve

    ! What a process that uses the device holds of the host's memory for the device's library, beside MLX's arrays: nothing
    ! more where the device shares the host's memory, whose reserve has it
    pure integer(int64) function gpu_library_host_bytes( shares_host )
        logical, intent(in) :: shares_host
        gpu_library_host_bytes = merge(0_int64, LIBRARY_HOST_OWN, shares_host)
    end function gpu_library_host_bytes

    ! The processes that share one device: those of nparts parts that run at once (nconcurrent: the lanes or computing
    ! units; below 1, all of them), or the nconcurrent whole runs side by side of which one without parts is one
    pure integer function gpu_share_count( nparts, nconcurrent )
        integer, intent(in) :: nparts, nconcurrent
        gpu_share_count = max(1, nparts)
        if( nconcurrent < 1 ) return
        gpu_share_count = nconcurrent
        if( nparts > 1 ) gpu_share_count = min(nparts, nconcurrent)
    end function gpu_share_count

    ! One part's share of a device of device_bytes that nparts parts use at once: its even part less the runtime's
    ! reserve, never below zero. One rule for a part's budget, the plan and the lanes that assemble at once
    pure integer(int64) function gpu_share_bytes( device_bytes, nparts, shares_host )
        integer(int64), intent(in) :: device_bytes
        integer,        intent(in) :: nparts
        logical,        intent(in) :: shares_host
        gpu_share_bytes = max(0_int64, device_bytes / int(max(1, nparts), int64) - gpu_runtime_reserve(shares_host))
    end function gpu_share_bytes

    ! The bytes of a device a layout may divide: its memory, or on a card with its own what is free (free_bytes, -1 or 0
    ! unknown) with the bytes own_bytes this process gives back before its parts start
    pure integer(int64) function gpu_plan_bytes( device_bytes, free_bytes, own_bytes, shares_host )
        integer(int64), intent(in) :: device_bytes, free_bytes, own_bytes
        logical,        intent(in) :: shares_host
        gpu_plan_bytes = device_bytes
        if( shares_host .or. device_bytes <= 0_int64 .or. free_bytes <= 0_int64 ) return
        gpu_plan_bytes = min(device_bytes, free_bytes + max(0_int64, own_bytes))
    end function gpu_plan_bytes

    ! the cap of a planned part's MLX cache, which the part's budget takes as its cap: one more working set of its device
    ! demand (what stays resident and the work in flight), so that a pass reuses what the last one freed; never below
    ! the cache's floor
    pure integer(int64) function gpu_cache_cap( demand_bytes )
        integer(int64), intent(in) :: demand_bytes
        gpu_cache_cap = max(CACHE_FLOOR, demand_bytes)
    end function gpu_cache_cap

    ! MLX tests the cache before adding the freed buffer. Both GPU allocators round large
    ! buffers to pages. Subtract the rounded margin without rounding a huge buffer upward.
    pure integer(int64) function gpu_cache_threshold( reservation, buffer ) result( threshold )
        integer(int64), intent(in) :: reservation, buffer
        integer(int64), parameter :: PAGE_BYTES = 16384_int64
        integer(int64) :: padding
        threshold = 0_int64
        if( buffer < 0 .or. buffer >= reservation ) return
        padding = modulo(-buffer,PAGE_BYTES)
        threshold = max(0_int64,reservation-buffer-padding)
    end function gpu_cache_threshold

    ! what a plan charges a match whose work takes nbytes with every chunk of its screen in flight: the matching
    ! device takes chunks out of flight until the work is within its budget's work share, never above the cap
    pure integer(int64) function gpu_work_charge( nbytes )
        integer(int64), intent(in) :: nbytes
        gpu_work_charge = min(nbytes, GPU_WORK_CAP)
    end function gpu_work_charge

    ! the share of one of nparts parts on a device of device_bytes whose largest buffer is largest_bytes (either
    ! -1 when the device does not say), and the cache's cap with nothing resident. shares_host: the device's memory
    ! is the host's (the larger reserve). share_bytes: the share a plan gave the part, which holds instead
    subroutine new( self, device_bytes, largest_bytes, nparts, shares_host, share_bytes )
        class(gpu_budget),        intent(inout) :: self
        integer(int64),           intent(in)    :: device_bytes, largest_bytes
        integer,                  intent(in)    :: nparts
        logical,                  intent(in)    :: shares_host
        integer(int64), optional, intent(in)    :: share_bytes
        call self%kill
        self%device  = device_bytes
        self%largest = largest_bytes
        self%nparts  = max(1, nparts)
        self%l_host  = shares_host
        if( device_bytes > 0 )then
            self%share = gpu_share_bytes(device_bytes, self%nparts, shares_host)
            if( present(share_bytes) )then
                if( share_bytes > 0_int64 ) self%share = min(self%share, share_bytes)
            endif
            self%tile  = min(max(self%share / 2_int64, TILE_FLOOR), TILE_CAP)
        else
            ! a device that does not report its memory: the measured tile, and the cache at its floor
            self%share = 0_int64
            self%tile  = TILE_CAP
        endif
        self%exists = .true.
        call self%hold_resident(0_int64)
    end subroutine new

    ! nbytes more stay on the device across the part's calls (negative: released); the cache's cap follows, and
    ! the device that holds them sets it in its library
    subroutine hold_resident( self, nbytes )
        class(gpu_budget), intent(inout) :: self
        integer(int64),    intent(in)    :: nbytes
        self%resident = max(0_int64, self%resident + nbytes)
        self%top      = max(self%top, self%resident)
        self%cache    = max(CACHE_FLOOR, self%share - self%tile - self%resident)
        if( self%cache_cap >= 0_int64 ) self%cache = min(self%cache, self%cache_cap)
    end subroutine hold_resident

    ! caps MLX's cache at nbytes from now on, below the share's remainder
    subroutine cap_cache( self, nbytes )
        class(gpu_budget), intent(inout) :: self
        integer(int64),    intent(in)    :: nbytes
        self%cache_cap = max(0_int64, nbytes)
        call self%hold_resident(0_int64)
    end subroutine cap_cache

    ! the device's memory (bytes); -1 unknown
    integer(int64) function device_memory( self )
        class(gpu_budget), intent(in) :: self
        device_memory = self%device
    end function device_memory

    ! whether the device's memory is the host's
    logical function shares_host( self )
        class(gpu_budget), intent(in) :: self
        shares_host = self%l_host
    end function shares_host

    integer(int64) function share_bytes( self )
        class(gpu_budget), intent(in) :: self
        share_bytes = self%share
    end function share_bytes

    ! the bytes the arrays of one tile may take
    integer(int64) function tile_bytes( self )
        class(gpu_budget), intent(in) :: self
        tile_bytes = self%tile
    end function tile_bytes

    ! The bytes the work in flight of a match may take (its tiles' rows and its chunks of the screen): half the
    ! share between the tile's floor and the work's cap; the tile's where the device does not report its memory
    integer(int64) function work_bytes( self )
        class(gpu_budget), intent(in) :: self
        work_bytes = self%tile
        if( self%device > 0 ) work_bytes = min(max(self%share / 2_int64, TILE_FLOOR), GPU_WORK_CAP)
    end function work_bytes

    ! the bytes that stay on the device across the part's calls
    integer(int64) function resident_bytes( self )
        class(gpu_budget), intent(in) :: self
        resident_bytes = self%resident
    end function resident_bytes

    ! what the share leaves a device beside the resident bytes; -1 where the device does not report its memory (a
    ! fit then refuses nothing)
    integer(int64) function room_bytes( self )
        class(gpu_budget), intent(in) :: self
        room_bytes = -1_int64
        if( self%device > 0 ) room_bytes = max(0_int64, self%share - self%resident)
    end function room_bytes

    ! the most that stayed on the device at once since the budget was made: what a pass's record sets its peak against
    integer(int64) function resident_top_bytes( self )
        class(gpu_budget), intent(in) :: self
        resident_top_bytes = self%top
    end function resident_top_bytes

    integer(int64) function cache_bytes( self )
        class(gpu_budget), intent(in) :: self
        cache_bytes = self%cache
    end function cache_bytes

    ! the cache's cap while a step of work bytes runs beside what is resident: what the share leaves, at most `most`
    integer(int64) function cache_beside( self, work, most )
        class(gpu_budget), intent(in) :: self
        integer(int64),    intent(in) :: work, most
        cache_beside = min(self%cache, max(0_int64, most))
        if( self%device > 0 ) cache_beside = min(cache_beside, max(0_int64, self%share - self%resident - work))
    end function cache_beside

    ! the largest single buffer the device allocates (bytes); -1 unknown
    integer(int64) function largest_buffer( self )
        class(gpu_budget), intent(in) :: self
        largest_buffer = self%largest
    end function largest_buffer

    ! the budget's line for a log or a bench record
    function describe( self ) result( line )
        use simple_string_utils, only: int2str, bytes2str
        class(gpu_budget), intent(in) :: self
        character(len=:), allocatable :: line
        if( .not. self%exists )then
            line = 'no budget'
            return
        endif
        line = 'share '//bytes2str(self%share)//' of '//bytes2str(self%device)//' over '//int2str(self%nparts)//&
            &' part(s), tile '//bytes2str(self%tile)//', resident '//bytes2str(self%resident)//&
            &', cache cap '//bytes2str(self%cache)
    end function describe

    subroutine kill( self )
        class(gpu_budget), intent(inout) :: self
        self%device   = -1_int64
        self%largest  = -1_int64
        self%share    = 0_int64
        self%tile     = 0_int64
        self%resident = 0_int64
        self%top      = 0_int64
        self%cache    = 0_int64
        self%cache_cap = -1_int64
        self%nparts   = 1
        self%l_host   = .false.
        self%exists   = .false.
    end subroutine kill

end module simple_gpu_budget
