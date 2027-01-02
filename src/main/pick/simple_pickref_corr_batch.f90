!@descr: bounded BLAS-backed Pearson correlation for reference picking
module simple_pickref_corr_batch
use, intrinsic :: iso_c_binding, only: c_float
use simple_defs,                 only: dp, TINY, logfhandle
use simple_image,                only: image
use simple_pickref_bank,         only: pickref_bank
implicit none
private

public :: pickref_corr_batch

integer, parameter :: DEFAULT_BATCH_SIZE = 256

! the work arrays for references of one box and number, whatever the micrograph, and the last positions' counts and seconds
type :: pickref_corr_batch
    private
    integer               :: box = 0, npix = 0, nrefs = 0, batch_size = 0
    real,     allocatable :: windows(:,:,:), dots(:,:,:) ! (npix|nrefs, batch_size, team) per thread
    real(dp), allocatable :: sigmas(:,:)                 ! (batch_size, team): a window's standard deviation, 0 where refused
    real(dp)              :: gather_seconds    = 0.0_dp, gemm_seconds = 0.0_dp, reduce_seconds = 0.0_dp
    integer               :: candidates_scored = 0
    logical               :: exists            = .false.
  contains
    procedure :: new
    procedure :: score_positions
    procedure :: report_stats
    procedure :: bytes
    procedure :: get_seconds
    procedure :: clear_stats
    procedure :: kill
end type pickref_corr_batch

contains

    ! the work arrays for nrefs references of box pixels a side
    subroutine new( self, box, nrefs, batch_size )
        !$ use omp_lib, only: omp_get_max_threads
        class(pickref_corr_batch), intent(inout) :: self
        integer,                   intent(in)    :: box, nrefs
        integer, optional,         intent(in)    :: batch_size
        integer :: nthr
        call self%kill
        if( nrefs == 0 ) error stop 'pickref_corr_batch: empty reference bank'
        self%box   = box
        self%npix  = box * box
        self%nrefs = nrefs
        self%batch_size = DEFAULT_BATCH_SIZE
        if( present(batch_size) ) self%batch_size = max(1, batch_size)
        nthr = 1
        !$ nthr = omp_get_max_threads()
        call team_arrays(self, nthr)
        self%exists = .true.
    end subroutine new

    ! a thread's arrays for a team of nthr
    subroutine team_arrays( self, nthr )
        class(pickref_corr_batch), intent(inout) :: self
        integer,                   intent(in)    :: nthr
        if( allocated(self%windows) ) deallocate(self%windows, self%dots, self%sigmas)
        allocate(self%windows(self%npix,self%batch_size,nthr), self%dots(self%nrefs,self%batch_size,nthr),&
            &self%sigmas(self%batch_size,nthr))
    end subroutine team_arrays

    ! the best Pearson correlation over the valid references of each position's window of mic, a micrograph in real space
    ! at the sampling of bank; -1 where there is none or the window reaches outside mic or has no variance
    subroutine score_positions( self, mic, bank, positions, scores )
        use simple_timer, only: clock_count, clock_seconds_since, timer_int_kind
        !$ use omp_lib,   only: omp_get_max_threads, omp_get_thread_num
        class(pickref_corr_batch), intent(inout) :: self
        class(image),              intent(in)    :: mic
        class(pickref_bank),       intent(in)    :: bank
        integer,                   intent(in)    :: positions(:,:)
        real,                      intent(out)   :: scores(size(positions,1))
        real(c_float), pointer             :: rmat(:,:,:)
        real(c_float), pointer, contiguous :: pixels(:,:)
        logical,       allocatable         :: ref_valid(:)
        real(dp),      allocatable         :: tgather(:), tgemm(:), treduce(:)
        integer(timer_int_kind) :: t0
        logical                 :: have_score
        real(dp)                :: variance
        real                    :: score, best_score
        integer                 :: ldim(3), nthr, ithr, nbatches, ib, ibeg, iend, nbatch, icol, ipos, iref, x, y
        if( .not. self%exists ) error stop 'pickref_corr_batch: score_positions before new'
        if( size(positions,2) /= 2 ) error stop 'pickref_corr_batch: positions must have two columns'
        ldim = mic%get_ldim()
        if( ldim(3) /= 1 ) error stop 'pickref_corr_batch: micrograph must be 2D'
        if( mic%is_ft()  ) error stop 'pickref_corr_batch: micrograph must be in real space'
        if( bank%get_box()   /= self%box   ) error stop 'pickref_corr_batch: references of another box'
        if( bank%get_nrefs() /= self%nrefs ) error stop 'pickref_corr_batch: another number of references'
        ! the whole buffer, whose columns are contiguous
        call mic%get_rmat_ptr_padded(rmat)
        pixels => rmat(:,:,1)
        ref_valid = bank%get_valid()
        scores    = -1.0
        ! the windows and products of each thread of the team that runs
        nthr = 1
        !$ nthr = omp_get_max_threads()
        if( size(self%windows,3) < nthr ) call team_arrays(self, nthr)
        allocate(tgather(nthr), tgemm(nthr), treduce(nthr), source=0.0_dp)
        ! the references have zero mean and unit variance: the correlation is their product with the window less its mean,
        ! over the window's pixels and standard deviation; a batch's product is the same on any thread
        nbatches = (size(positions,1) + self%batch_size - 1) / self%batch_size
        !$omp parallel do default(shared) schedule(dynamic) proc_bind(close) &
        !$omp& private(ib,ithr,ibeg,iend,nbatch,icol,ipos,iref,x,y,variance,score,best_score,have_score,t0)
        do ib = 1,nbatches
            ithr = 1
            !$ ithr = omp_get_thread_num() + 1
            ibeg   = (ib - 1) * self%batch_size + 1
            iend   = min(size(positions,1), ibeg + self%batch_size - 1)
            nbatch = iend - ibeg + 1
            self%sigmas(:nbatch,ithr) = 0.0_dp
            t0 = clock_count()
            do icol = 1,nbatch
                ipos = ibeg+icol-1
                x = positions(ipos,1)
                y = positions(ipos,2)
                if( x < 0 .or. y < 0 .or. x+self%box > ldim(1) .or. y+self%box > ldim(2) )then
                    self%windows(:,icol,ithr) = 0.0
                    cycle
                endif
                call centred_window(pixels, x, y, self%box, self%windows(:,icol,ithr), variance)
                if( variance > real(TINY,dp) ) self%sigmas(icol,ithr) = sqrt(variance)
            end do
            tgather(ithr) = tgather(ithr) + clock_seconds_since(t0)
            t0 = clock_count()
            call bank%products(self%windows(:,:nbatch,ithr), self%dots(:,:nbatch,ithr))
            tgemm(ithr) = tgemm(ithr) + clock_seconds_since(t0)
            t0 = clock_count()
            do icol = 1,nbatch
                if( .not. self%sigmas(icol,ithr) > 0.0_dp ) cycle
                best_score = -huge(best_score)
                have_score = .false.
                do iref = 1,self%nrefs
                    if( .not. ref_valid(iref) ) cycle
                    score = self%dots(iref,icol,ithr) / (real(self%npix)*real(self%sigmas(icol,ithr)))
                    if( .not. have_score .or. score > best_score )then
                        best_score = score
                        have_score = .true.
                    endif
                end do
                if( have_score ) scores(ibeg+icol-1) = best_score
            end do
            treduce(ithr) = treduce(ithr) + clock_seconds_since(t0)
        end do
        !$omp end parallel do
        ! thread-seconds
        self%gather_seconds    = sum(tgather)
        self%gemm_seconds      = sum(tgemm)
        self%reduce_seconds    = sum(treduce)
        self%candidates_scored = size(positions,1)
    end subroutine score_positions

    ! the window of box pixels a side at corner (x,y) of mic (base 0), its mean taken off, and its variance: the mean
    ! first, then the deviations from it, each summed along the rows, then over them
    pure subroutine centred_window( mic, x, y, box, window, variance )
        real(c_float), contiguous, intent(in)  :: mic(:,:)
        integer,                   intent(in)  :: x, y, box
        real,                      intent(out) :: window(box,box)
        real(dp),                  intent(out) :: variance
        real(dp) :: row_sums(box), mean
        integer  :: i, j
        row_sums = 0.0_dp
        do j = 1,box
            do i = 1,box
                row_sums(i) = row_sums(i) + real(mic(x+i,y+j),dp)
            end do
        end do
        mean     = sum(row_sums) / real(box*box,dp)
        row_sums = 0.0_dp
        do j = 1,box
            do i = 1,box
                window(i,j) = real(real(mic(x+i,y+j),dp) - mean)
                row_sums(i) = row_sums(i) + real(window(i,j),dp)**2
            end do
        end do
        variance = sum(row_sums) / real(box*box,dp)
    end subroutine centred_window

    subroutine report_stats( self, label )
        class(pickref_corr_batch), intent(in) :: self
        character(len=*),          intent(in) :: label
        if( .not. self%exists ) return
        write(logfhandle,'(a,1x,a,1x,a,i0,1x,a,i0,1x,a,i0,1x,a,f8.2)') 'refpick correlation', trim(label), &
            'candidates=', self%candidates_scored, 'refs=', self%nrefs, 'batch=', self%batch_size, &
            'workspace_mb=', real(self%bytes(),dp)/(1024.0_dp*1024.0_dp)
        write(logfhandle,'(a,1x,a,3(1x,a,es10.3))') 'refpick correlation', trim(label), &
            'gather=', self%gather_seconds, 'gemm=', self%gemm_seconds, 'reduce=', self%reduce_seconds
    end subroutine report_stats

    ! the bytes of the arrays held
    function bytes( self ) result( nbytes )
        use, intrinsic :: iso_fortran_env, only: int64
        class(pickref_corr_batch), intent(in) :: self
        integer(int64) :: nbytes
        nbytes = 0_int64
        if( .not. allocated(self%windows) ) return
        nbytes = nbytes + storage_size(self%windows, int64) / 8 * size(self%windows, kind=int64)
        nbytes = nbytes + storage_size(self%dots,    int64) / 8 * size(self%dots,    kind=int64)
        nbytes = nbytes + storage_size(self%sigmas,  int64) / 8 * size(self%sigmas,  kind=int64)
    end function bytes

    ! the last positions' seconds summed over the threads of gathering, product and reduction
    pure function get_seconds( self ) result( seconds )
        class(pickref_corr_batch), intent(in) :: self
        real(dp) :: seconds(3)
        seconds = [self%gather_seconds, self%gemm_seconds, self%reduce_seconds]
    end function get_seconds

    ! for a micrograph that scores no position
    subroutine clear_stats( self )
        class(pickref_corr_batch), intent(inout) :: self
        self%gather_seconds    = 0.0_dp
        self%gemm_seconds      = 0.0_dp
        self%reduce_seconds    = 0.0_dp
        self%candidates_scored = 0
    end subroutine clear_stats

    subroutine kill( self )
        class(pickref_corr_batch), intent(inout) :: self
        if( allocated(self%windows) ) deallocate(self%windows, self%dots, self%sigmas)
        call self%clear_stats
        self%box        = 0
        self%npix       = 0
        self%nrefs      = 0
        self%batch_size = 0
        self%exists     = .false.
    end subroutine kill

end module simple_pickref_corr_batch
