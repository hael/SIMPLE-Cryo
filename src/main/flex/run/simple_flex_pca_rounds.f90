!@descr: flex_pca distribution contract: the role/round object handed down by the strategy
! The flex modules ask a flex_pca_rounds only for the master/worker role, the part count, each part's rows, part
! file names, the exchange the parts publish through and how to run one qsys round for a typed flex_stage_request
! (simple_flex_pca_stages). The strategies extend it: the master implements rounds on its qsys context, shared
! memory and workers refuse them. Part naming lives in simple_flex_pca_artifacts.
module simple_flex_pca_rounds
use, intrinsic :: iso_fortran_env, only: int64
use simple_core_module_api,        only: simple_exception, string
use simple_timer,                  only: timer_int_kind
use simple_builder,                only: builder
use simple_cmdline,                only: cmdline
use simple_parameters,             only: parameters
use simple_flex_pca_stages,        only: flex_stage_request, FLEX_FIT_ALL
use simple_flex_pca_artifacts,     only: flex_pca_artifact_catalog
use simple_part_exchange,          only: part_exchange
use simple_part_layout,            only: part_layout
implicit none
private
#include "simple_local_flags.inc"

public :: flex_pca_rounds, flex_pca_rounds_shmem, flex_fit_shape, flex_round_shape

! Allocation owners publish plain dimensions. Only the strategy installs a consumer.
type :: flex_fit_shape
    integer        :: rank=0, rows=0, slots=0, expanded=0, mixture=0
    integer        :: dirs=0, polar=0, rings=0, low=0, area=0, band=0
    integer(int64) :: lattice=0, packed=0, accum=0, bank=0, bank_thread=0
end type flex_fit_shape

type :: flex_round_shape
    type(flex_fit_shape)    :: fit(2)
    integer                 :: nfits=0, box=0, crop=0, team=0, sym=1, states=0, part=0, numlen=0, iter=0
    integer(timer_int_kind) :: last = 0
    integer(int64)          :: held=0, entry=0, carry=0, plane=0, cache=0, idle=0, delivery=0, device_held=0
    integer(int64)          :: solve_room = -1 ! device bytes lent to the master's solve, negative: not known
    logical                 :: gpu_worker = .false., gpu_master = .false.
    character(len=16)       :: stage = 'setup'
end type flex_round_shape

abstract interface
    subroutine report_iface( shape, interval )
        import :: flex_round_shape
        type(flex_round_shape), intent(inout) :: shape
        character(len=*),       intent(in)    :: interval
    end subroutine report_iface
end interface

type, abstract :: flex_pca_rounds
    type(flex_round_shape)                           :: sizes
    integer                                          :: gpu_shares   = 0
    logical                                          :: solve_on_gpu = .false.
    integer(int64)                                   :: cache_cap = -1, device_cap = -1
    procedure(report_iface),         pointer, nopass :: report         => null()
    logical                                          :: l_master       = .false.
    logical                                          :: l_worker       = .false.
    integer                                          :: nparts_run     = 1
    integer                                          :: worker_request = -1           ! zero divides the cores, negative inherits the shared team
    integer                                          :: fit_sel        = FLEX_FIT_ALL ! the fit every scheduled round serves (two-fit harnesses)
    integer,                         allocatable     :: part_ends(:)                  ! the last selected particle of each part's slice
    type(part_exchange),             pointer         :: exch => null()                ! the round's parts: the master's pass, a worker's JOB's
    type(flex_pca_artifact_catalog), private         :: artifacts
  contains
    procedure(plan_iface), deferred :: plan_partitions
    procedure(run_iface),  deferred :: run_stage
    procedure                       :: is_master      => rounds_is_master
    procedure                       :: is_worker      => rounds_is_worker
    procedure                       :: nparts         => rounds_nparts
    procedure                       :: part_rows      => rounds_part_rows
    procedure                       :: distributed    => rounds_distributed
    procedure                       :: part_fname     => rounds_part_fname
    procedure                       :: part_path      => rounds_part_path
    procedure                       :: set_part_dir   => rounds_set_part_dir
    procedure                       :: kill_artifacts => rounds_kill_artifacts
end type flex_pca_rounds

! Shared memory and workers: no partitions, no rounds. Workers set l_worker.
type, extends(flex_pca_rounds) :: flex_pca_rounds_shmem
  contains
    procedure :: plan_partitions => shmem_plan_partitions
    procedure :: run_stage       => shmem_run_stage
end type flex_pca_rounds_shmem

abstract interface
    ! Partition the master's particle selection into one list per part (no-op unless distributed)
    subroutine plan_iface( self, params, build, cline, pinds, rank, states )
        import :: flex_pca_rounds, parameters, builder, cmdline
        class(flex_pca_rounds), intent(inout) :: self
        type(parameters),       intent(inout) :: params
        integer,                intent(in)    :: pinds(:), rank, states
        type(builder),          intent(inout) :: build
        class(cmdline),         intent(inout) :: cline
    end subroutine plan_iface
    ! One qsys round: every worker runs the requested stage over its own particle list and publishes
    ! its part; returns when all parts are published. layouts (item, part): the parts' slots, in the
    ! sealed pass of exch; a round without them publishes nothing through the exchange
    subroutine run_iface( self, params, req, layouts )
        import :: flex_pca_rounds, parameters, flex_stage_request, part_layout
        class(flex_pca_rounds),      intent(inout) :: self
        type(parameters),            intent(in)    :: params
        type(flex_stage_request),    intent(in)    :: req
        type(part_layout), optional, intent(in)    :: layouts(:,:)
    end subroutine run_iface
end interface

contains

    logical function rounds_is_master( self )
        class(flex_pca_rounds), intent(in) :: self
        rounds_is_master = self%l_master
    end function rounds_is_master

    logical function rounds_is_worker( self )
        class(flex_pca_rounds), intent(in) :: self
        rounds_is_worker = self%l_worker
    end function rounds_is_worker

    integer function rounds_nparts( self )
        class(flex_pca_rounds), intent(in) :: self
        rounds_nparts = self%nparts_run
    end function rounds_nparts

    ! the entries of an ascending particle list in part ipart's contiguous slice of the ascending selection
    integer function rounds_part_rows( self, ipart, pinds ) result( n )
        class(flex_pca_rounds), intent(in) :: self
        integer,                intent(in) :: ipart, pinds(:)
        integer :: last_before
        last_before = 0
        if( ipart > 1 ) last_before = self%part_ends(ipart-1)
        n = count(pinds > last_before .and. pinds <= self%part_ends(ipart))
    end function rounds_part_rows

    ! A distributable phase fans out iff this is the master of a multi-part run
    logical function rounds_distributed( self )
        class(flex_pca_rounds), intent(in) :: self
        rounds_distributed = self%l_master
    end function rounds_distributed

    function rounds_part_fname( self, prefix, part, numlen ) result( fname )
        class(flex_pca_rounds), intent(in) :: self
        character(len=*),       intent(in) :: prefix
        integer,                intent(in) :: part, numlen
        type(string) :: fname
        fname = self%artifacts%part_fname(prefix, part, numlen)
    end function rounds_part_fname

    function rounds_part_path( self, name ) result( path )
        class(flex_pca_rounds), intent(in) :: self
        character(len=*),       intent(in) :: name
        type(string) :: path
        path = self%artifacts%part_path(name)
    end function rounds_part_path

    subroutine rounds_set_part_dir( self, dir )
        class(flex_pca_rounds), intent(inout) :: self
        character(len=*),       intent(in)    :: dir
        call self%artifacts%new(dir)
    end subroutine rounds_set_part_dir

    subroutine rounds_kill_artifacts( self )
        class(flex_pca_rounds), intent(inout) :: self
        call self%artifacts%kill
    end subroutine rounds_kill_artifacts

    subroutine shmem_plan_partitions( self, params, build, cline, pinds, rank, states )
        class(flex_pca_rounds_shmem), intent(inout) :: self
        type(parameters),             intent(inout) :: params
        integer,                      intent(in)    :: pinds(:), rank, states
        type(builder),                intent(inout) :: build
        class(cmdline),               intent(inout) :: cline
    end subroutine shmem_plan_partitions

    subroutine shmem_run_stage( self, params, req, layouts )
        class(flex_pca_rounds_shmem), intent(inout) :: self
        type(parameters),             intent(in)    :: params
        type(flex_stage_request),     intent(in)    :: req
        type(part_layout), optional,  intent(in)    :: layouts(:,:)
        THROW_HARD('flex_pca round requested outside the distributed master: '//trim(req%label))
    end subroutine shmem_run_stage

end module simple_flex_pca_rounds
