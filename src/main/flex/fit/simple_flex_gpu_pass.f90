!@descr: FLEX fit route, one session from paired setup through embedding, and the devices borrowed by the fits
module simple_flex_gpu_pass
use, intrinsic :: iso_fortran_env,     only: int64
use simple_defs,                       only: logfhandle, MAXIMGBATCHSZ
use simple_error,                      only: simple_exception
use simple_compute_route,              only: compute_route
use simple_gpu_open,                   only: open_gpu_route
use simple_gpu_device,                 only: gpu_session, release_gpu_buffers
use simple_gpu_budget,                 only: gpu_budget
use simple_gpu_traffic,                only: gpu_traffic
use simple_flex_insert_device,         only: flex_insert_device, flex_insert_fit, FLEX_INSERT_SAMPLES
use simple_flex_estep_device_factory,  only: make_flex_estep_device
use simple_flex_estep_device,          only: flex_estep_device
use simple_flex_solve_device,          only: flex_solve_device, flex_solve_fit
use simple_flex_solve_device_factory,  only: make_flex_solve_device
use simple_flex_insert_device_factory, only: make_flex_insert_device
implicit none
private
#include "simple_local_flags.inc"

public :: flex_gpu_pass, write_flex_backends

type :: insert_slot
    class(flex_insert_device), allocatable :: device
end type insert_slot

type :: flex_gpu_pass
    type(compute_route)                   :: route
    type(gpu_session)                     :: session
    type(gpu_budget)                      :: budget
    type(gpu_traffic)                     :: traffic
    type(insert_slot)                     :: insertion(2)
    class(flex_solve_device), allocatable :: solver
    class(flex_estep_device), allocatable :: estep
  contains
    procedure :: new
    procedure :: lend
    procedure :: admit_estep
    procedure :: release
    procedure :: kill
end type flex_gpu_pass

contains

    subroutine new( self, key )
        class(flex_gpu_pass), target, intent(inout) :: self
        character(len=*),             intent(in)    :: key
        character(len=:), allocatable :: message
        integer :: status, f
        call self%kill
        call self%traffic%new
        call open_gpu_route(key, .true., 1, self%route, self%budget, self%traffic)
        if( self%route%on_gpu() )then
            call self%session%new(status, message)
            if( status /= 0 )then
                call self%release
                call self%route%fall_back(message)
            else
                call self%session%set_cache_limit(self%budget%cache_bytes())
                do f = 1, size(self%insertion)
                    call make_flex_insert_device(self%session,self%budget,self%traffic,self%insertion(f)%device,status,message)
                    if( status /= 0 )then
                        call refuse_stage(self,'insertion',message)
                        call release_insertion(self)
                        exit
                    endif
                end do
                call make_flex_solve_device(self%session,self%budget,self%traffic,self%solver,status,message)
                if( status /= 0 ) call refuse_stage(self,'solve',message)
                call make_flex_estep_device(self%session,self%budget,self%traffic,self%estep,status,message)
                if( status /= 0 ) call refuse_stage(self,'E-step',message)
                if( .not. allocated(self%solver) .and. .not. allocated(self%insertion(1)%device) .and. &
                    &.not. allocated(self%estep) )then
                    call self%release
                    call self%route%fall_back('no FLEX device available')
                endif
            endif
        endif
        if( self%route%refused() ) THROW_HARD(self%route%why())
        write(logfhandle,'(a)') '>>> FLEX COMPUTE ROUTE '//self%route%describe()
    end subroutine new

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
        integer(int64)     :: room, largest, need
        logical            :: fits
        character(len=128) :: detail
        nullify(insertion,solver)
        room = self%budget%room_bytes()
        largest = self%budget%largest_buffer()
        if( allocated(self%insertion(slot)%device) )then
            call flex_insert_fit(k*(k+1)/2+2*k,2*npk,FLEX_INSERT_SAMPLES,27*FLEX_INSERT_SAMPLES, &
                &MAXIMGBATCHSZ,room,largest,fits,need)
            if( fits .and. (box+1_int64)**2 <= FLEX_INSERT_SAMPLES )then
                insertion => self%insertion(slot)%device
                insertion%peak_bound = need
                insertion%room = room
            else
                write(detail,'(a,i0,a,i0,a,i0)') 'resident, buffer or tile limit. Bytes needed ',need, &
                    &', room ',room,', largest buffer ',largest
                call refuse_stage(self,'insertion',trim(detail))
            endif
        endif
        if( allocated(self%solver) )then
            call flex_solve_fit(box,k,npk,room,largest,fits,need)
            if( fits )then
                solver => self%solver
                solver%peak_bound = need
            else
                write(detail,'(a,i0,a,i0,a,i0)') 'resident, buffer or index limit. Bytes needed ',need, &
                    &', room ',room,', largest buffer ',largest
                call refuse_stage(self,'solve',trim(detail))
            endif
        endif
    end subroutine lend

    ! Keep the admitted insertion when the two stages do not fit together.
    subroutine admit_estep( self, valid, need, largest, insertion )
        class(flex_gpu_pass), intent(inout) :: self
        logical,              intent(in)    :: valid
        integer(int64),       intent(in)    :: need, largest, insertion
        integer(int64) :: room, limit
        room = self%budget%room_bytes()
        limit = self%budget%largest_buffer()
        self%estep%peak_bound = need+insertion
        self%estep%active = valid .and. (room<0 .or. need+insertion<=room) .and. (limit<0 .or. largest<=limit)
        if( .not.self%estep%active ) call refuse_stage(self,'E-step','resident memory, buffer or sample index limit')
    end subroutine admit_estep

    subroutine write_flex_backends( u, nfits, ninsert, nsolve, pass )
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
            write(u,'(a)') 'fit route : '//pass%route%describe()
        endif
        backend = 'mixed'
        where( active == nfits ) backend = 'GPU'
        where( active == 0 ) backend = 'CPU'
        write(u,'(a)') 'fit backend : '//trim(merge(backend(1),'mixed',all(backend == backend(1))))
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
    end subroutine kill

end module simple_flex_gpu_pass
