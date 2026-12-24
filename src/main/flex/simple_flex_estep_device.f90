!@descr: FLEX E-step over one merged batch of interleaved fit owners
module simple_flex_estep_device
use, intrinsic :: iso_fortran_env, only: int64, real64
use simple_gpu_array_device,       only: gpu_array
implicit none
private
public :: flex_estep_device, flex_estep_batch

public :: flex_estep_model, flex_estep_rows, flex_estep_fit

! The exact disc starts with the inner shells. Spans are zero-based, end exclusive.
type :: flex_estep_model
    real,    allocatable :: volumes(:,:,:,:), window(:,:,:), rotations(:,:), polar(:,:), disc(:,:)
    integer, allocatable :: spans(:,:), lookup(:)
    integer              :: width=0, hlo=0, klo=0, inner=0, low=0
    real,    pointer     :: audit_bank(:,:,:,:) => null()
end type flex_estep_model

type :: flex_estep_rows
    real,             allocatable :: planes(:,:,:), pose(:,:), partial(:,:,:), contrast(:)
    integer,          allocatable :: index(:)
    class(gpu_array), allocatable :: residual
    logical                       :: keep = .false.
end type flex_estep_rows

! Owner and row map each plane to the fit and posterior row that consume it.
type, abstract :: flex_estep_batch
    type(flex_estep_rows) :: rows(2)
    integer               :: nfits
    logical               :: last
    integer, pointer      :: owner(:) => null(), row(:) => null()
  contains
    procedure(host_port), deferred :: project_host
    procedure(posterior_port), deferred :: posterior
end type flex_estep_batch

type, abstract :: flex_estep_device
    logical        :: resident = .false., active = .false.
    integer(int64) :: peak_bound = 0_int64, measured_peak = 0_int64
    real(real64)   :: seconds(5) = 0.d0
  contains
    procedure(load_port), deferred :: load
    procedure(project_port), deferred :: project
    procedure(kill_port), deferred :: kill
end type flex_estep_device

abstract interface
    subroutine load_port( self, slot, model )
        import :: flex_estep_device, flex_estep_model
        class(flex_estep_device), intent(inout) :: self
        integer,                  intent(in)    :: slot
        type(flex_estep_model),   intent(in)    :: model
    end subroutine load_port
    subroutine posterior_port( self, f )
        import :: flex_estep_batch
        class(flex_estep_batch), intent(inout) :: self
        integer,                 intent(in)    :: f
    end subroutine posterior_port
    subroutine host_port( self )
        import :: flex_estep_batch
        class(flex_estep_batch), intent(inout) :: self
    end subroutine host_port
    subroutine project_port( self, batch )
        import :: flex_estep_device, flex_estep_batch
        class(flex_estep_device), intent(inout) :: self
        class(flex_estep_batch),  intent(inout) :: batch
    end subroutine project_port
    subroutine kill_port( self )
        import :: flex_estep_device
        class(flex_estep_device), intent(inout) :: self
    end subroutine kill_port
end interface
contains

    ! Cumulative resident model and maximum transient allocation, in bytes. Each
    ! fit keeps one half spectrum, bank, ring products and geometry. Transforms
    ! run serially, as do the two owners' batches. Both residuals can coexist.
    pure subroutine flex_estep_fit( box, channels, dirs, polar, rings, area, low, batch, resident, scratch, largest, ok, upload, rows )
        integer,                  intent(in)    :: box, channels, dirs, polar, rings, area, low, batch
        integer(int64),           intent(inout) :: resident, scratch, largest
        integer(int64), optional, intent(out)   :: upload, rows
        logical,                  intent(out)   :: ok
        integer(int64) :: n, c, pairs, samples, gram, plane, native, cube, partial, exact, nbytes, increment
        ok = .false.
        if( present(upload) ) upload = 0
        if( present(rows) ) rows = 0
        if( min(box,channels,dirs,polar,rings,area,batch) < 1 .or. low < 0 ) return
        if( rings > polar+int(box,int64)+1 .or. box > 1024 .or. channels > 1024 .or. dirs > 1000000 .or. polar > 10000000 ) return
        if( int(area,int64)*batch > 2_int64**24 .or. low > area ) return
        n = box
        c = channels
        pairs = c*(c+1)/2
        samples = 2*c*polar*dirs
        gram = pairs*rings*dirs
        plane = int(batch,int64)*area
        native = n**3*c
        cube = 2*(n+1)*(2*n)**2*c
        exact = 2*(area+(c-1)*low)*batch
        partial = (pairs+c)*rings*batch
        nbytes = max(samples,gram,cube,4*n**2,6_int64*dirs,10_int64*batch,exact,partial,5*plane,3_int64*polar*batch)
        if( nbytes > huge(1)-255 ) return
        increment = 4*(cube+samples+gram+4_int64*area+4_int64*polar+2_int64*rings+4*plane+64)
        if( resident < 0 .or. resident > huge(resident)-increment ) return
        largest = max(largest,4*nbytes)
        resident = resident+increment
        ! Host model upload and batch staging. The two fitted subsets partition the batch.
        if( present(upload) ) upload = 4*(native+n**3+6_int64*dirs+4_int64*polar+2_int64*rings+4_int64*area)
        if( present(rows) ) rows = 4*(5*plane+13_int64*batch+partial)
        ! Transform scratch: native input, envelope, quotient, the x and xy
        ! transforms (one quarter and one half of the final spectrum), phases
        ! and direction matrices. The xyz result already counts as resident.
        ! Batch scratch includes observations and their staging, Cartesian and
        ! polar samples, partials and their copy, poses, contrasts and shapes.
        scratch = max(scratch,4*(2*native+n**3+3*cube/4+4*n**2+6_int64*dirs+32), &
            &4*(10*plane+exact+2*partial+3_int64*polar*batch+12_int64*batch+32))
        ok = .true.
    end subroutine flex_estep_fit
end module simple_flex_estep_device
