!@descr: FLEX fit route, one session from paired setup through embedding, and the devices borrowed by the fits
module simple_flex_gpu_pass
use, intrinsic :: iso_fortran_env,     only: int64, real64
use simple_defs,                       only: logfhandle
use simple_defs_resources,             only: RES_SAFETY_FLEX_MASTER
use simple_error,                      only: simple_exception
use simple_compute_route,              only: compute_route
use simple_gpu_open,                   only: open_gpu_route
use simple_gpu_device,                 only: gpu_session, release_gpu_buffers
use simple_gpu_budget,                 only: gpu_budget, gpu_cache_cap
use simple_gpu_traffic,                only: gpu_traffic
use simple_flex_insert_device,         only: flex_insert_device, flex_insert_lattice_fit
use simple_flex_estep_device_factory,  only: make_flex_estep_device
use simple_flex_estep_device,          only: flex_estep_device
use simple_flex_solve_device,          only: flex_solve_device, flex_solve_fit
use simple_flex_solve_device_factory,  only: make_flex_solve_device
use simple_flex_insert_device_factory, only: make_flex_insert_device
implicit none
private
#include "simple_local_flags.inc"

public :: flex_gpu_pass, flex_solve_room, write_flex_backends

type :: insert_slot
    class(flex_insert_device), allocatable :: device
end type insert_slot

type :: flex_gpu_pass
    integer(int64)                        :: worker_room = -1
    logical                               :: worker      = .false.
    logical                               :: master      = .false.
    integer(int64)                        :: solve_bound = 0
    type(compute_route)                   :: route
    type(gpu_session)                     :: session
    type(gpu_budget)                      :: budget
    type(gpu_traffic)                     :: traffic
    type(insert_slot)                     :: insertion(2)
    class(flex_solve_device), allocatable :: solver
    class(flex_estep_device), allocatable :: estep
  contains
    procedure :: new
    procedure :: new_worker
    procedure :: new_master
    procedure :: finish_solve
    procedure :: lend
    procedure :: admit_estep
    procedure :: release
    procedure :: kill
end type flex_gpu_pass

contains

    subroutine new( self, key )
        class(flex_gpu_pass), target, intent(inout) :: self
        character(len=*),             intent(in)    :: key
        call open_pass(self,key,1,.false.,.false.)
    end subroutine new

    subroutine new_worker( self, shares, cache_cap, device_cap )
        class(flex_gpu_pass), target, intent(inout) :: self
        integer,                      intent(in)    :: shares
        integer(int64),               intent(in)    :: cache_cap, device_cap
        if( shares < 1 ) THROW_HARD('FLEX GPU worker requires an admitted share')
        call open_pass(self,'yes',shares,.true.,.false.,cache_cap,device_cap)
    end subroutine new_worker

    ! The workers have returned their workspaces by the time the master loads a system.
    subroutine new_master( self, key )
        class(flex_gpu_pass), target, intent(inout) :: self
        character(len=*),             intent(in)    :: key
        call open_pass(self,key,1,.false.,.true.)
    end subroutine new_master

    subroutine open_pass( self, key, shares, worker, master, cache_cap, device_cap )
        class(flex_gpu_pass), target, intent(inout) :: self
        character(len=*),             intent(in)    :: key
        character(len=:), allocatable :: message, kernel_cache
        integer,                  intent(in) :: shares
        logical,                  intent(in) :: worker, master
        integer(int64), optional, intent(in) :: cache_cap, device_cap
        integer :: status, f
        call self%kill
        self%worker = worker
        self%master = master
        call self%traffic%new
        call open_gpu_route(key, .true., shares, self%route, self%budget, self%traffic, cache_cap=cache_cap, &
            &kernel_cache=kernel_cache)
        if( self%route%on_gpu() )then
            call self%session%new(status, message)
            if( status /= 0 )then
                call self%release
                call self%route%fall_back(message)
            else
                ! Fewer concurrent jobs can enlarge the physical share, never the original JOB.
                if( present(device_cap) )then
                    if( device_cap >= 0 )then
                        self%worker_room = min(device_cap,self%budget%room_bytes()) - self%budget%cache_bytes()
                        if( self%worker_room <= 0 ) THROW_HARD('FLEX JOB leaves no device room')
                    endif
                endif
                call self%session%set_cache_limit(self%budget%cache_bytes(),0_int64,self%traffic)
                if( .not.master )then
                    do f = 1, size(self%insertion)
                        call make_flex_insert_device(self%session,self%budget,self%traffic,self%insertion(f)%device,status,message)
                        if( status /= 0 )then
                            call refuse_stage(self,'insertion',message)
                            call release_insertion(self)
                            exit
                        endif
                    end do
                endif
                if( .not. worker )then
                    call make_flex_solve_device(self%session,self%budget,self%traffic,self%solver,status,message)
                    if( status /= 0 ) call refuse_stage(self,'solve',message)
                endif
                if( .not.master )then
                    call make_flex_estep_device(self%session,self%budget,self%traffic,self%estep,status,message)
                    if( status /= 0 ) call refuse_stage(self,'E-step',message)
                endif
                if( .not. allocated(self%solver) .and. .not. allocated(self%insertion(1)%device) .and. &
                    &.not. allocated(self%estep) )then
                    call self%release
                    call self%route%fall_back('no FLEX device available')
                endif
            endif
        endif
        if( self%route%refused() ) THROW_HARD(self%route%why())
        write(logfhandle,'(a)') '>>> FLEX COMPUTE ROUTE '//self%route%describe()
        ! on CUDA, where a process without a directory compiles every kernel it evaluates
        if( self%route%on_gpu() )then
            if( len(kernel_cache) > 0 ) write(logfhandle,'(a)') '>>> GPU KERNEL CACHE '//kernel_cache
        endif
    end subroutine open_pass

    ! A refusal belongs to one stage. Keep the session and the other factories available.
    subroutine refuse_stage( self, name, reason )
        class(flex_gpu_pass), intent(in) :: self
        character(len=*),     intent(in) :: name, reason
        type(compute_route) :: stage
        stage = self%route
        call stage%fall_back('FLEX '//name//' '//reason)
        if( stage%refused() ) THROW_HARD(stage%why())
        write(logfhandle,'(a)') '>>> FLEX '//name//' '//stage%describe()
    end subroutine refuse_stage

    ! Reconsider the actual lattice before the first batch. Both packed slots may
    ! be live together. Both are fetched before the first (serial) solve.
    subroutine lend( self, slot, box, k, npk, insertion, solver )
        class(flex_gpu_pass),      target,  intent(inout) :: self
        integer,                            intent(in)    :: slot, box, k, npk
        class(flex_insert_device), pointer, intent(out)   :: insertion
        class(flex_solve_device),  pointer, intent(out)   :: solver
        integer(int64)     :: room, largest, need, buffer
        logical            :: fits
        character(len=128) :: detail
        nullify(insertion,solver)
        room = self%budget%room_bytes()
        if( self%worker_room >= 0 ) room = min(room,self%worker_room)
        largest = self%budget%largest_buffer()
        if( allocated(self%insertion(slot)%device) )then
            call flex_insert_lattice_fit(box,k,npk,room,largest,fits,need,buffer)
            if( fits )then
                insertion => self%insertion(slot)%device
                insertion%peak_bound = need
                insertion%room = room
                call self%session%set_cache_limit(self%budget%cache_bytes(),buffer,self%traffic)
            else
                write(detail,'(a,i0,a,i0,a,i0)') 'resident, buffer or tile limit. Bytes needed ',need, &
                    &', room ',room,', largest buffer ',largest
                call refuse_stage(self,'insertion',trim(detail))
            endif
        endif
        if( allocated(self%solver) )then
            call flex_solve_fit(box,k,npk,flex_solve_room(room),largest,fits,need,buffer)
            if( fits )then
                solver => self%solver
                solver%peak_bound = need
                solver%room = flex_solve_room(room)
                if( self%master )then
                    self%solve_bound = max(self%solve_bound,need)
                    call self%budget%cap_cache(min(gpu_cache_cap(need),max(0_int64,room-need)))
                endif
                call self%session%set_cache_limit(self%budget%cache_bytes(),buffer,self%traffic)
            else
                write(detail,'(a,i0,a,i0,a,i0)') 'resident, buffer or index limit. Bytes needed ',need, &
                    &', room ',room,', largest buffer ',largest
                call refuse_stage(self,'solve',trim(detail))
            endif
        endif
    end subroutine lend

    ! What a solve may be sized to in a room: its peak under the safety factor stays within it. The solve splits its
    ! transform batch before it uses that margin up. A negative room is not known
    pure integer(int64) function flex_solve_room( room )
        integer(int64), intent(in) :: room
        flex_solve_room = room
        if( room > 0 ) flex_solve_room = int(real(room,real64)/real(RES_SAFETY_FLEX_MASTER,real64),int64)
    end function flex_solve_room

    ! The PCG finish has fetched the solution and freed its workspace. Sample the
    ! allocator without adding evaluations inside the recurrence, then return the
    ! cached buffers before the next worker dispatch. Peak is cumulative since new.
    subroutine finish_solve( self, stage )
        use simple_gpu_device, only: gpu_memory_now
        class(flex_gpu_pass), intent(inout) :: self
        character(len=*),     intent(in)    :: stage
        integer(int64) :: peak, active, cache
        if( .not.self%master .or. .not.allocated(self%solver) ) return
        call release_gpu_buffers()
        call gpu_memory_now(peak,active,cache)
        write(logfhandle,'(a,5(a,i0))') '>>> FLEX master GPU '//stage, ' peak=',peak,' bound=',self%solve_bound, &
            &' cache peak sample=',self%traffic%cache_bytes(),' active after release=',active,' cache after release=',cache
    end subroutine finish_solve

    ! Keep the admitted insertion when the two stages do not fit together.
    subroutine admit_estep( self, valid, need, largest, insertion )
        class(flex_gpu_pass), intent(inout) :: self
        logical,              intent(in)    :: valid
        integer(int64),       intent(in)    :: need, largest, insertion
        integer(int64) :: room, limit, cache
        room = self%budget%room_bytes()
        if( self%worker_room >= 0 ) room = min(room,self%worker_room)
        limit = self%budget%largest_buffer()
        self%estep%peak_bound = need+insertion
        self%estep%active = valid .and. (room<0 .or. need+insertion<=room) .and. (limit<0 .or. largest<=limit)
        if( .not.self%estep%active )then
            call refuse_stage(self,'E-step','resident memory, buffer or sample index limit')
        else
            if( self%worker )then
                cache = min(self%budget%cache_bytes(),gpu_cache_cap(need+insertion))
                if( room >= 0 ) cache = min(cache,self%budget%room_bytes()-need-insertion)
                call self%budget%cap_cache(cache)
            endif
            call self%session%set_cache_limit(self%budget%cache_bytes(),largest,self%traffic)
        endif
    end subroutine admit_estep

    subroutine write_flex_backends( u, nfits, ninsert, nsolve, worker, master, pass )
        logical,                        intent(in) :: worker, master
        integer,                        intent(in) :: u, nfits, ninsert, nsolve
        class(flex_gpu_pass), optional, intent(in) :: pass
        integer          :: active(3)
        character(len=5) :: backend(3)
        active = 0
        if( present(pass) )then
            if( pass%route%on_gpu() )then
                active(:2) = [ninsert,nsolve]
                if( allocated(pass%estep) )then
                    if( pass%estep%active )then
                        active(3) = nfits
                        write(u,'(a,i0)') 'E-step sampled peak (bytes) : ',pass%estep%measured_peak
                        write(u,'(a,f12.7)') 'nested E-step Cartesian (s) : ',pass%estep%seconds(1)
                        write(u,'(a,f12.7)') 'nested E-step polar (s) : ',pass%estep%seconds(2)
                        write(u,'(a,f12.7)') 'nested E-step products (s) : ',pass%estep%seconds(3)
                        write(u,'(a,f12.7)') 'nested E-step posterior (s) : ',pass%estep%seconds(4)
                        write(u,'(a,f12.7)') 'nested E-step residual (s) : ',pass%estep%seconds(5)
                    endif
                    write(u,'(a,i0)') 'E-step including insertion bound (bytes) : ',pass%estep%peak_bound
                endif
            endif
            if( worker ) write(u,'(a,i0)') 'worker MLX cache threshold (bytes) : ',pass%session%cache_threshold()
            write(u,'(a)') 'fit route : '//pass%route%describe()
        endif
        backend = 'mixed'
        where( active == nfits ) backend = 'GPU'
        where( active == 0 ) backend = 'CPU'
        if( worker )then
            write(u,'(a)') 'fit backend : '//trim(merge(backend(1),'mixed',backend(1)==backend(3)))
            backend(2) = 'none'
        else if( master )then
            backend(1) = 'none'
            backend(3) = 'none'
            write(u,'(a)') 'fit backend : '//trim(backend(2))
        else
            write(u,'(a)') 'fit backend : '//trim(merge(backend(1),'mixed',all(backend == backend(1))))
        endif
        write(u,'(a)') 'insertion backend : '//trim(backend(1))
        write(u,'(a)') 'solve backend : '//trim(backend(2))
        write(u,'(a)') 'E-step backend : '//trim(backend(3))
    end subroutine write_flex_backends

    subroutine release_insertion( self )
        class(flex_gpu_pass), intent(inout) :: self
        integer :: f
        do f = 1, size(self%insertion)
            if( allocated(self%insertion(f)%device) )then
                call self%insertion(f)%device%kill
                deallocate(self%insertion(f)%device)
            endif
        end do
    end subroutine release_insertion

    ! Drop borrowers' storage before the session restores the process's device and cache limit.
    subroutine release( self )
        class(flex_gpu_pass), intent(inout) :: self
        call release_insertion(self)
        if( allocated(self%solver) )then
            call self%solver%kill
            deallocate(self%solver)
        endif
        if( allocated(self%estep) )then
            call self%estep%kill
            deallocate(self%estep)
        endif
        if( self%session%is_open() ) call release_gpu_buffers()
        call self%session%kill
    end subroutine release

    subroutine kill( self )
        class(flex_gpu_pass), intent(inout) :: self
        call self%release
        call self%route%kill
        call self%traffic%kill
        call self%budget%kill
        self%worker_room = -1
        self%worker = .false.
        self%master = .false.
        self%solve_bound = 0
    end subroutine kill

end module simple_flex_gpu_pass
