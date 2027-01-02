!@descr: the references of reference picking at a grid's sampling, prepared once for every micrograph of a process
module simple_pickref_bank
use simple_defs,  only: dp
use simple_error, only: simple_exception
use simple_image, only: image
implicit none

public :: pickref_bank
private
#include "simple_local_flags.inc"

type :: pickref_bank
    private
    real                 :: smpd_raw = 0.  ! the references' sampling as given, the micrographs' (A)
    real                 :: smpd     = 0.  ! the bank's, the grid's: never finer than smpd_raw (A)
    integer              :: box_raw  = 0   ! the references' box as given (pixels)
    integer              :: box      = 0   ! their box at smpd (pixels)
    integer              :: nrefs    = 0
    real,    allocatable :: refs(:,:)      ! (box*box, nrefs): each at smpd, zero mean and unit variance, flattened
    logical, allocatable :: valid(:)       ! .false. for a reference without variance
    real(dp)             :: rt_new = 0._dp ! wall seconds of new, until a record takes them
    logical              :: exists = .false.
  contains
    procedure :: new
    procedure :: products
    procedure :: get_smpd_raw
    procedure :: get_smpd
    procedure :: get_box_raw
    procedure :: get_box
    procedure :: get_nrefs
    procedure :: get_valid
    procedure :: is_made
    procedure :: bytes
    procedure :: take_seconds
    procedure :: kill
end type pickref_bank

contains

    ! imgs: square 2D references at the micrographs' sampling smpd_raw, whatever their headers say; each is taken to
    ! the grid's sampling smpd by a crop of its spectrum, then given zero mean and unit variance; imgs stay as given
    subroutine new( self, imgs, smpd_raw, smpd )
        use, intrinsic :: iso_c_binding, only: c_float
        use simple_imgarr_utils,         only: alloc_imgarr, dealloc_imgarr
        use simple_math,                 only: round2even
        use simple_timer,                only: timer_int_kind, clock_count, clock_seconds_since
        !$ use omp_lib,                  only: omp_get_max_threads, omp_get_thread_num
        class(pickref_bank), intent(inout) :: self
        class(image),        intent(in)    :: imgs(:)
        real,                intent(in)    :: smpd_raw, smpd
        type(image),        allocatable         :: ref_ft(:) ! a thread's reference transformed
        type(image),        allocatable, target :: boxref(:) ! and at the grid's sampling
        real(kind=c_float), pointer             :: rmat(:,:,:)
        integer(timer_int_kind) :: t
        integer                 :: ldim(3), iref, ithr, nthr, j
        logical                 :: err
        call self%kill
        if( size(imgs) == 0 ) THROW_HARD('no references; new')
        t    = clock_count()
        ldim = imgs(1)%get_ldim()
        if( ldim(3) /= 1 ) THROW_HARD('box references must be 2D')
        self%smpd_raw = smpd_raw
        self%smpd     = max(smpd_raw, smpd)
        if( self%smpd <= 0. ) THROW_HARD('the sampling of a grid must be positive; new')
        self%box_raw  = ldim(1)
        self%box      = round2even(real(self%box_raw) * (self%smpd_raw / self%smpd))
        self%nrefs    = size(imgs)
        allocate(self%refs(self%box*self%box,self%nrefs), self%valid(self%nrefs))
        nthr = 1
        !$ nthr = omp_get_max_threads()
        call alloc_imgarr(nthr, ldim, imgs(1)%get_smpd(), ref_ft)
        call alloc_imgarr(nthr, [self%box,self%box,1], self%smpd, boxref)
        !$omp parallel do schedule(static) default(shared) private(iref,ithr,rmat,j,err) proc_bind(close)
        do iref = 1,self%nrefs
            ithr = 1
            !$ ithr = omp_get_thread_num() + 1
            call ref_ft(ithr)%copy_fast(imgs(iref))
            call ref_ft(ithr)%fft
            call boxref(ithr)%zero_and_flag_ft
            call ref_ft(ithr)%clip(boxref(ithr))
            call boxref(ithr)%ifft
            call boxref(ithr)%prenorm4real_corr(err)
            self%valid(iref) = .not. err
            call boxref(ithr)%get_rmat_ptr(rmat)
            do j = 1,self%box
                self%refs((j-1)*self%box+1:j*self%box,iref) = rmat(1:self%box,j,1)
            enddo
        end do
        !$omp end parallel do
        call dealloc_imgarr(ref_ft)
        call dealloc_imgarr(boxref)
        self%rt_new = clock_seconds_since(t)
        self%exists = .true.
    end subroutine new

    ! dots = transpose(refs) windows: windows (box*box, n) of a micrograph, dots (nrefs, n)
    subroutine products( self, windows, dots )
        use simple_linalg, only: gemm_tn
        class(pickref_bank), intent(in)  :: self
        real, contiguous,    intent(in)  :: windows(:,:)
        real, contiguous,    intent(out) :: dots(:,:)
        call gemm_tn(self%refs, windows, dots)
    end subroutine products

    real function get_smpd_raw( self )
        class(pickref_bank), intent(in) :: self
        get_smpd_raw = self%smpd_raw
    end function get_smpd_raw

    real function get_smpd( self )
        class(pickref_bank), intent(in) :: self
        get_smpd = self%smpd
    end function get_smpd

    integer function get_box_raw( self )
        class(pickref_bank), intent(in) :: self
        get_box_raw = self%box_raw
    end function get_box_raw

    integer function get_box( self )
        class(pickref_bank), intent(in) :: self
        get_box = self%box
    end function get_box

    integer function get_nrefs( self )
        class(pickref_bank), intent(in) :: self
        get_nrefs = self%nrefs
    end function get_nrefs

    function get_valid( self ) result( valid )
        class(pickref_bank), intent(in) :: self
        logical, allocatable :: valid(:)
        valid = self%valid
    end function get_valid

    logical function is_made( self )
        class(pickref_bank), intent(in) :: self
        is_made = self%exists
    end function is_made

    ! the bytes of the arrays the bank holds
    function bytes( self ) result( nbytes )
        use, intrinsic :: iso_fortran_env, only: int64
        class(pickref_bank), intent(in) :: self
        integer(int64) :: nbytes
        nbytes = 0_int64
        if( allocated(self%refs)     ) nbytes = nbytes + storage_size(self%refs,     int64) / 8 * size(self%refs,     kind=int64)
        if( allocated(self%valid)    ) nbytes = nbytes + storage_size(self%valid,    int64) / 8 * size(self%valid,    kind=int64)
    end function bytes

    ! the wall seconds of new for the record of the micrograph it was made for; 0 for every later one
    subroutine take_seconds( self, seconds )
        class(pickref_bank), intent(inout) :: self
        real(dp),            intent(out)   :: seconds
        seconds     = self%rt_new
        self%rt_new = 0._dp
    end subroutine take_seconds

    subroutine kill( self )
        class(pickref_bank), intent(inout) :: self
        if( allocated(self%refs)     ) deallocate(self%refs)
        if( allocated(self%valid)    ) deallocate(self%valid)
        self%smpd_raw = 0.
        self%smpd     = 0.
        self%box_raw  = 0
        self%box      = 0
        self%nrefs    = 0
        self%rt_new   = 0._dp
        self%exists   = .false.
    end subroutine kill

end module simple_pickref_bank
