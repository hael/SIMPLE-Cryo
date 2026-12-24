!@descr: host-backed devices for a deterministic paired FLEX fit without a GPU
module simple_test_flex_device_fixture
use, intrinsic :: iso_fortran_env,    only: int64
use simple_gpu_budget,                only: gpu_runtime_reserve
use simple_test_utils,                only: assert_true
use simple_flex_gpu_pass,             only: flex_gpu_pass
use simple_flex_insert_device,        only: flex_insert_source, flex_insert_tile, flex_insert_device
use simple_flex_insert_device_tester, only: host_tile_insert
use simple_flex_estep_device,         only: flex_estep_device, flex_estep_batch, flex_estep_model
use simple_flex_solve_device,         only: flex_solve_device, flex_solve_system
implicit none
private
public :: fixture_pass, fit_calls, test_stage_admission

type :: fit_calls
    integer :: batches(2) = 0, folds(2) = 0, projections = 0, solves = 0, releases = 0
end type fit_calls

type, extends(flex_gpu_pass) :: fixture_pass
    logical                  :: tiles = .true.
    type(fit_calls), pointer :: calls => null()
  contains
    procedure :: new => fixture_new
end type fixture_pass

type, extends(host_tile_insert) :: fixture_insert
    type(fit_calls), pointer :: calls => null()
    integer                  :: slot
  contains
    procedure :: add
    procedure :: fetch
    procedure :: kill => kill_insert
end type fixture_insert

type, extends(flex_estep_device) :: fixture_estep
    type(fit_calls), pointer :: calls => null()
  contains
    procedure :: project
    procedure :: load => load_estep
    procedure :: kill => kill_estep
end type fixture_estep

type, extends(flex_solve_device) :: fixture_solve
    type(fit_calls), pointer :: calls => null()
  contains
    procedure :: load
    procedure :: finish
    procedure :: kill => kill_solve
end type fixture_solve

contains

    subroutine test_stage_admission
        type(fixture_pass),        target    :: pass
        class(flex_insert_device), pointer   :: insertion
        class(flex_solve_device),  pointer   :: solver
        integer(int64),            parameter :: GIB = 1024_int64**3
        integer(int64) :: reserve
        reserve = gpu_runtime_reserve(.false.)
        call pass%new('auto')
        call pass%route%new('auto',.true.)
        call pass%route%look(.true.,.true.,.true.,'')
        call pass%budget%new(reserve+8*GIB,2*GIB,1,.false.)
        call pass%lend(1,128,10,3000000,insertion,solver)
        call assert_true(associated(insertion) .and. .not.associated(solver),'FLEX large solve falls back independently')
        if( associated(insertion) )then
            call assert_true(insertion%peak_bound > pass%budget%work_bytes(),'FLEX resident insertion can exceed work cap')
        endif
        call pass%budget%new(reserve+GIB/16,GIB,1,.false.)
        call pass%lend(2,16,2,2000,insertion,solver)
        call assert_true(associated(solver) .and. .not.associated(insertion),'FLEX insertion refusal preserves solve')
        call pass%lend(1,128,10,3000000,insertion,solver)
        call assert_true(.not.associated(insertion) .and. .not.associated(solver),'FLEX neither fits in small room')
        call pass%budget%new(reserve+8*GIB,2*GIB,1,.false.)
        call pass%lend(1,64,10,294320,insertion,solver)
        call assert_true(associated(insertion) .and. associated(solver),'FLEX smaller lattice readmitted')
        call pass%solver%kill
        deallocate(pass%solver)
        call pass%lend(1,64,10,294320,insertion,solver)
        call assert_true(associated(insertion) .and. .not.associated(solver),'FLEX missing solve keeps insertion')
        call pass%budget%new(2*(reserve+8*GIB),2*GIB,2,.false.)
        pass%worker = .true.
        pass%worker_room = GIB
        call pass%lend(1,128,10,3000000,insertion,solver)
        call assert_true(.not.associated(insertion),'smaller JOB limits a readmitted worker')
        call pass%admit_estep(.true.,GIB-1,1_int64,2_int64)
        call assert_true(.not.pass%estep%active,'insertion counts against worker E-step room')
        pass%worker_room = 6*GIB
        call pass%lend(2,64,10,294320,insertion,solver)
        call pass%budget%cap_cache(2*GIB)
        call pass%admit_estep(.true.,GIB,GIB-1,GIB)
        call assert_true(pass%budget%cache_bytes()==2*GIB,'worker keeps the JOB reservation separate from the MLX threshold')
        call assert_true(associated(insertion) .and. pass%estep%active .and. .not.associated(solver),'worker borrows no solve')
        call pass%kill
        call assert_true(pass%worker_room < 0,'job limit cleared for lane reuse')
    end subroutine test_stage_admission

    subroutine fixture_new( self, key )
        class(fixture_pass), target, intent(inout) :: self
        character(len=*),            intent(in)    :: key
        integer :: f
        call self%kill
        call self%traffic%new
        call self%route%new(key, .false.)
        do f = 1, 2
            if( .not. self%tiles ) exit
            allocate(fixture_insert :: self%insertion(f)%device)
            select type(d => self%insertion(f)%device)
                type is(fixture_insert)
                    d%slot = f
                    d%calls => self%calls
            end select
        end do
        allocate(fixture_estep :: self%estep)
        select type(d => self%estep)
            type is(fixture_estep)
                d%calls => self%calls
        end select
        allocate(fixture_solve :: self%solver)
        select type(d => self%solver)
            type is(fixture_solve)
                d%calls => self%calls
        end select
    end subroutine fixture_new

    subroutine add( self, tile )
        class(fixture_insert),  intent(inout) :: self
        type(flex_insert_tile), intent(in)    :: tile
        self%calls%batches(self%slot) = self%calls%batches(self%slot) + 1
        call self%host_tile_insert%add(tile)
    end subroutine add

    subroutine fetch( self, source )
        class(fixture_insert),     intent(inout) :: self
        class(flex_insert_source), intent(inout) :: source
        self%calls%folds(self%slot) = self%calls%folds(self%slot) + 1
        call self%host_tile_insert%fetch(source)
    end subroutine fetch

    subroutine load_estep( self, slot, model )
        class(fixture_estep),   intent(inout) :: self
        integer,                intent(in)    :: slot
        type(flex_estep_model), intent(in)    :: model
        call assert_true(.false.,'host stand-in requires no device model')
    end subroutine load_estep

    subroutine project( self, batch )
        class(fixture_estep),    intent(inout) :: self
        class(flex_estep_batch), intent(inout) :: batch
        self%calls%projections = self%calls%projections + 1
        call batch%project_host
    end subroutine project

    subroutine kill_insert( self )
        class(fixture_insert), intent(inout) :: self
        call self%host_tile_insert%kill
        if( associated(self%calls) ) self%calls%releases = self%calls%releases + 1
        nullify(self%calls)
    end subroutine kill_insert

    subroutine kill_estep( self )
        class(fixture_estep), intent(inout) :: self
        if( associated(self%calls) ) self%calls%releases = self%calls%releases + 1
        nullify(self%calls)
    end subroutine kill_estep

    subroutine kill_solve( self )
        class(fixture_solve), intent(inout) :: self
        call self%finish
        if( associated(self%calls) ) self%calls%releases = self%calls%releases + 1
        nullify(self%calls)
    end subroutine kill_solve

    subroutine load( self, system )
        class(fixture_solve),     intent(inout) :: self
        class(flex_solve_system), intent(in)    :: system
        self%calls%solves = self%calls%solves + 1
        call system%make_host(self%work)
    end subroutine load

    subroutine finish( self )
        class(fixture_solve), intent(inout) :: self
        if( allocated(self%work) ) deallocate(self%work)
    end subroutine finish

end module simple_test_flex_device_fixture
