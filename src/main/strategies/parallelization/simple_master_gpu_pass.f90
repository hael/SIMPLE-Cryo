!@descr: the distributed refine3D master's GPU pass: one route, session, budget and traffic record for its step's devices
! The only place the master's devices are made. Opened at the first device a step asks for (the assembly's PCG
! device, or the next iteration's reprojection model when no assembly ran), it lives from the assembly to the next
! iteration's model and is closed before the parts are dispatched: the devices killed in reverse order, the library's
! cache given back, the session closed last. Every device borrows the pass's session and is counted on its traffic.
module simple_master_gpu_pass
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: logfhandle, KBWINSZ, KBALPHA
use simple_error,                  only: simple_exception
use simple_compute_route,          only: compute_route
use simple_gpu_budget,             only: gpu_budget
use simple_gpu_device,             only: gpu_session, release_gpu_cache, gpu_memory_now
use simple_gpu_traffic,            only: gpu_traffic
use simple_rec_device,             only: rec_device, rec_device_resident_bytes
use simple_projector_device,       only: projector_device, projector_volume_fit, projector_fit_refusal, &
    &PROJECTOR_DEVICE_TILE_BYTES, PROJ_FIT_OK
use simple_nu_filter_device,       only: nu_filter_device, nu_filter_device_fit, NU_FIT_OK
implicit none

public :: master_gpu_pass
private
#include "simple_local_flags.inc"

type :: master_gpu_pass
    private
    type(compute_route)                  :: route
    type(gpu_budget)                     :: budget
    type(gpu_traffic)                    :: traffic
    type(gpu_session)                    :: session
    class(rec_device),       allocatable :: rec                    ! the PCG's device, lent to the assembly
    class(projector_device), allocatable :: proj                   ! the reprojection model's device, lent to the model
    class(nu_filter_device), allocatable :: nu                     ! the nonuniform filter's device, lent to the assembly
    integer(int64)                       :: rec_held     = 0_int64 ! the PCG's resident bytes held in the budget
    integer                              :: rec_padded   = 0
    logical                              :: l_open       = .false.
    logical                              :: l_log        = .false. ! the key asks for the GPU: the pass writes its lines
    logical                              :: l_rec_made   = .false. ! the PCG's device was asked for in this pass
    logical                              :: l_proj_tried = .false. ! the projector was asked for in this pass
    logical                              :: l_nu_tried   = .false. ! the filter's device was asked for in this pass
  contains
    procedure :: open
    procedure :: is_open
    procedure :: route_line
    procedure :: expect_rec_device
    procedure :: lend_rec_device
    procedure :: return_rec_device
    procedure :: lend_projector
    procedure :: return_projector
    procedure :: lend_nu_filter
    procedure :: return_nu_filter
    procedure :: memory_now
    procedure :: close
    procedure :: kill
end type master_gpu_pass

contains

    ! the step's route under key, one look at the node and, on the GPU route, the session; a route the key requires
    ! and cannot have stops. A second open of an open pass does nothing
    subroutine open( self, key )
        use simple_gpu_open, only: open_gpu_route
        class(master_gpu_pass), intent(inout) :: self
        character(len=*),       intent(in)    :: key
        character(len=:), allocatable :: message
        integer :: status
        if( self%l_open ) return
        call self%traffic%new
        ! the master runs alone while its step runs: no part shares the device then
        call open_gpu_route(key, .false., 1, self%route, self%budget, self%traffic)
        if( self%route%on_gpu() )then
            call self%session%new(status, message)
            if( status /= 0 ) call self%route%fall_back(message)
        endif
        if( self%route%refused() ) THROW_HARD(self%route%why())
        self%l_open = .true.
        ! a key that asks for no GPU leaves the log as it was
        self%l_log  = trim(key) /= 'no'
        if( self%l_log ) write(logfhandle,'(A)') '>>> MASTER GPU PASS '//self%route%describe()
    end subroutine open

    logical function is_open( self )
        class(master_gpu_pass), intent(in) :: self
        is_open = self%l_open
    end function is_open

    ! the pass's route and its reason, as a step logs it
    function route_line( self ) result( line )
        class(master_gpu_pass), intent(in) :: self
        character(len=:), allocatable :: line
        line = self%route%describe()
    end function route_line

    ! The PCG's device of the padded box will be asked of this run's passes: where it does not fit the device alone
    ! the route falls back now (a required route stops), so the model and the assembly take one route from the first
    ! iteration; where it fits, its resident vectors are held, and the model's cube is fitted beside them
    subroutine expect_rec_device( self, padded )
        use simple_rec_device_factory, only: plan_rec_fft
        class(master_gpu_pass), intent(inout) :: self
        integer,                intent(in)    :: padded
        integer(int64) :: cache
        if( .not. self%l_open ) THROW_HARD('the master''s GPU pass is not open; expect_rec_device')
        if( .not. self%route%on_gpu() ) return
        if( self%l_rec_made .or. self%rec_held > 0_int64 ) return
        call plan_rec_fft(padded, self%budget, self%route, cache)
        if( self%route%on_gpu() )then
            self%rec_held = rec_device_resident_bytes(padded)
            return
        endif
        ! no device of the pass lives yet: nothing holds the GPU
        call self%session%kill
        if( self%route%refused() ) THROW_HARD(self%route%why())
        write(logfhandle,'(A)') '>>> MASTER GPU PASS '//self%route%describe()
    end subroutine expect_rec_device

    ! The PCG's device of the padded box, moved to device: made at the pass's first request, kept across the
    ! assembly's calls of one step; not allocated on the host route or when the device was refused (the assembly
    ! then solves on the host, a required route stops). return_rec_device takes it back
    subroutine lend_rec_device( self, padded, device )
        use simple_rec_device_factory, only: make_rec_device
        class(master_gpu_pass),         intent(inout) :: self
        integer,                        intent(in)    :: padded
        class(rec_device), allocatable, intent(inout) :: device
        if( .not. self%l_open ) THROW_HARD('the master''s GPU pass is not open; lend_rec_device')
        if( allocated(device) ) THROW_HARD('a PCG device is already lent; lend_rec_device')
        if( allocated(self%rec) .and. self%rec_padded /= padded )then
            call self%rec%kill()
            deallocate(self%rec)
            self%l_rec_made = .false.
        endif
        if( .not. self%l_rec_made .and. self%route%on_gpu() )then
            ! the vectors of a device expected or replaced are held no longer: the new device's setup holds its own
            call self%budget%hold_resident(-self%rec_held)
            self%rec_held   = 0_int64
            self%l_rec_made = .true.
            self%rec_padded = padded
            call make_rec_device(self%session, self%route, self%budget, padded, self%traffic, self%rec)
            if( self%route%refused() ) THROW_HARD(self%route%why())
            if( allocated(self%rec) )then
                self%rec_held = rec_device_resident_bytes(padded)
            else if( .not. (allocated(self%proj) .or. allocated(self%nu)) )then
                ! refused: the step runs on the host, and no device of the pass holds the GPU
                call self%session%kill
            endif
        endif
        if( allocated(self%rec) ) call move_alloc(self%rec, device)
    end subroutine lend_rec_device

    subroutine return_rec_device( self, device )
        class(master_gpu_pass),         intent(inout) :: self
        class(rec_device), allocatable, intent(inout) :: device
        if( allocated(device) ) call move_alloc(device, self%rec)
    end subroutine return_rec_device

    ! The reprojection model's device for volumes of box n padded to padded, moved to device: made at the pass's
    ! first request and fitted to the share less what the PCG's device holds; not allocated on the host route, without
    ! a GPU form (no_form), or when the device was refused (a required route stops). return_projector takes it back
    subroutine lend_projector( self, n, padded, device, no_form )
        use simple_projector_device_factory, only: make_projector_device
        class(master_gpu_pass),               intent(inout) :: self
        integer,                              intent(in)    :: n, padded
        class(projector_device), allocatable, intent(inout) :: device
        character(len=*),        optional,    intent(in)    :: no_form
        character(len=:), allocatable :: message
        integer(int64) :: room, need
        integer        :: status, fit
        if( .not. self%l_open ) THROW_HARD('the master''s GPU pass is not open; lend_projector')
        if( allocated(device) ) THROW_HARD('a projector is already lent; lend_projector')
        if( .not. self%route%on_gpu() )then
            ! every model logs its route, the host's with its reason
            write(logfhandle,'(A)') '>>> REPROJECTION COMPUTE ROUTE '//self%route%describe()
            return
        endif
        if( present(no_form) )then
            write(logfhandle,'(A)') '>>> REPROJECTION COMPUTE ROUTE CPU ('//trim(no_form)//' has no GPU form)'
            return
        endif
        if( .not. (allocated(self%proj) .or. self%l_proj_tried) )then
            self%l_proj_tried = .true.
            room = self%budget%room_bytes()
            call projector_volume_fit(n, padded, KBWINSZ, room, self%budget%largest_buffer(), fit, need)
            status  = merge(0, 1, fit == PROJ_FIT_OK)
            message = projector_fit_refusal(fit, need, room)
            if( status == 0 ) call make_projector_device(KBWINSZ, KBALPHA, PROJECTOR_DEVICE_TILE_BYTES, &
                &self%budget%largest_buffer(), self%traffic, self%proj, status, message)
            if( status /= 0 )then
                if( allocated(self%proj) ) deallocate(self%proj)
                if( self%route%required() ) THROW_HARD('the reprojection model''s device: '//message)
                write(logfhandle,'(A)') '>>> REPROJECTION COMPUTE ROUTE CPU (the device was refused: '//message//')'
                return
            endif
        endif
        if( allocated(self%proj) )then
            write(logfhandle,'(A)') '>>> REPROJECTION COMPUTE ROUTE '//self%route%describe()
            call move_alloc(self%proj, device)
        endif
    end subroutine lend_projector

    subroutine return_projector( self, device )
        class(master_gpu_pass),               intent(inout) :: self
        class(projector_device), allocatable, intent(inout) :: device
        if( allocated(device) ) call move_alloc(device, self%proj)
    end subroutine return_projector

    ! The nonuniform filter's device for a bank of up to nlab labels at box n, moved to device: made at the pass's
    ! first request and fitted to the share less what the PCG's device holds; not allocated on the host route or when
    ! it was refused (a required route stops). return_nu_filter takes it back
    subroutine lend_nu_filter( self, n, nlab, device )
        use simple_nu_filter_device_factory, only: make_nu_filter_device
        class(master_gpu_pass),               intent(inout) :: self
        integer,                              intent(in)    :: n, nlab
        class(nu_filter_device), allocatable, intent(inout) :: device
        character(len=:), allocatable :: message
        character(len=64) :: sizes
        integer(int64)    :: room, need
        integer           :: status, fit
        if( .not. self%l_open ) THROW_HARD('the master''s GPU pass is not open; lend_nu_filter')
        if( allocated(device) ) THROW_HARD('a nonuniform filter''s device is already lent; lend_nu_filter')
        if( .not. self%route%on_gpu() ) return
        if( .not. (allocated(self%nu) .or. self%l_nu_tried) )then
            self%l_nu_tried = .true.
            room = self%budget%room_bytes()
            call nu_filter_device_fit(n, nlab, room, self%budget%largest_buffer(), fit, need)
            if( fit /= NU_FIT_OK )then
                status = 1
                write(sizes,'(I0,A,I0)') need, ' bytes needed, available ', room
                message = 'the bank does not fit beside the PCG''s device: '//trim(sizes)
            else
                call make_nu_filter_device(self%budget%largest_buffer(), self%traffic, self%nu, status, message)
            endif
            if( status /= 0 )then
                if( allocated(self%nu) ) deallocate(self%nu)
                if( self%route%required() ) THROW_HARD('the nonuniform filter''s device: '//message)
                write(logfhandle,'(A)') '>>> NU FILTER COMPUTE ROUTE CPU (the device was refused: '//message//')'
                return
            endif
            write(logfhandle,'(A)') '>>> NU FILTER COMPUTE ROUTE GPU (the master''s pass)'
        endif
        if( allocated(self%nu) ) call move_alloc(self%nu, device)
    end subroutine lend_nu_filter

    subroutine return_nu_filter( self, device )
        class(master_gpu_pass),               intent(inout) :: self
        class(nu_filter_device), allocatable, intent(inout) :: device
        if( allocated(device) ) call move_alloc(device, self%nu)
    end subroutine return_nu_filter

    ! What the pass's devices took so far: the larger of the peak they noted and the library's peak now, and the
    ! library's cache now; -1 each on the host route. A step reads it at its end, before the next device resets the
    ! library's peak
    subroutine memory_now( self, dev_peak, dev_cache )
        class(master_gpu_pass), intent(in)  :: self
        integer(int64),         intent(out) :: dev_peak, dev_cache
        integer(int64) :: peak, active, cached
        dev_peak  = -1_int64
        dev_cache = -1_int64
        if( .not. self%l_open ) return
        if( .not. self%route%on_gpu() ) return
        call gpu_memory_now(peak, active, cached)
        dev_peak  = max(self%traffic%peak_bytes(), peak)
        dev_cache = max(self%traffic%cache_bytes(), cached)
    end subroutine memory_now

    ! Ends the pass: the devices killed in reverse order of their making, the library's cache given back, the session
    ! closed last. dev_peak, dev_cache: the largest MLX peak and cache the pass's devices noted, -1 without a device
    subroutine close( self, dev_peak, dev_cache )
        class(master_gpu_pass),   intent(inout) :: self
        integer(int64), optional, intent(out)   :: dev_peak, dev_cache
        integer(int64) :: active, cached
        if( present(dev_peak) )  dev_peak  = -1_int64
        if( present(dev_cache) ) dev_cache = -1_int64
        if( .not. self%l_open ) return
        if( allocated(self%proj) )then
            write(logfhandle,'(A)') '>>> REPROJECTION DEVICE '//self%proj%describe()
            call self%proj%kill()
            deallocate(self%proj)
        endif
        if( allocated(self%nu) )then
            write(logfhandle,'(A)') '>>> NU FILTER DEVICE '//self%nu%describe()
            call self%nu%kill()
            deallocate(self%nu)
        endif
        if( allocated(self%rec) )then
            call self%rec%kill()
            deallocate(self%rec)
        endif
        call release_gpu_cache(active, cached)
        call self%session%kill
        ! what the library still holds when the parts are dispatched: nothing of the master's
        if( self%l_log ) write(logfhandle,'(A,I0,A,I0)') '>>> MASTER GPU PASS CLOSED  MLX active bytes ', active, &
            &', cached bytes ', cached
        if( present(dev_peak) )  dev_peak  = self%traffic%peak_bytes()
        if( present(dev_cache) ) dev_cache = self%traffic%cache_bytes()
        call self%budget%kill
        call self%route%kill
        call self%traffic%kill
        self%rec_held     = 0_int64
        self%rec_padded   = 0
        self%l_rec_made   = .false.
        self%l_proj_tried = .false.
        self%l_nu_tried   = .false.
        self%l_log        = .false.
        self%l_open       = .false.
    end subroutine close

    subroutine kill( self )
        class(master_gpu_pass), intent(inout) :: self
        call self%close
    end subroutine kill

end module simple_master_gpu_pass
