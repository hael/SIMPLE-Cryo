!@descr: particle image batch I/O routines shared by matcher workflows
module simple_matcher_ptcl_io
use simple_pftc_srch_api
use simple_builder,                only: builder
use simple_stack_read_session,     only: stack_read_session, stack_read_counts
use simple_ptcl_spectra,           only: ptcl_spectra, ptcl_spectra_key, ptcl_spectra_bytes, ptcl_spectra_fit, &
    &SPECTRA_OVER_BUDGET, SPECTRA_NO_MEMORY
use simple_qsys_resident_lane,     only: in_resident_lane
use simple_syslib,                 only: get_peak_rss_bytes, get_node_mem_in_use_bytes
use simple_image_slab,             only: image_slab, SLAB_OK, SLAB_OVER_BUDGET, SLAB_NO_MEMORY
use simple_image,                  only: image
use simple_cartesian_fourier,      only: extract_native_fourier_plane
use, intrinsic :: iso_fortran_env, only: int64
!$ use omp_lib,                    only: omp_get_max_threads, omp_get_thread_num
implicit none
#include "simple_local_flags.inc"

public :: prepimgbatch, killimgbatch, read_imgbatch, ptcl_read_session
public :: prep_rec_observation, prep_rec_observation_ptcl
public :: rec_state_half, rec_obs_oris, rec_obs_arrays, read_rec_obs_batch
public :: ptcl_read_counts, ptcl_read_counts_now, ptcl_read_counts_since
public :: write_ptcl_read_bench_context, write_mem_bench_context
public :: fill_pass_buffer, release_pass_buffer, pass_buffer_status_name, pass_buffer_bytes
public :: open_spectra, spectra_hold, drop_kept_spectra, rest_kept_spectra, wake_kept_spectra, take_records, get_rec_observation, pass_spectra
public :: BUFFER_FILLED, BUFFER_OFF, BUFFER_OVER_BUDGET, BUFFER_NO_MEMORY, BUFFER_SPECTRA, BUFFER_PART
public :: pass_team
public :: imgbatch_bytes, pass_buffer_need_bytes, pass_buffer_fit, run_all_matcher_ptcl_io_tests
private

! outcomes of filling the particle buffer, or of opening the kept spectra; BUFFER_PART: the budget holds the first
! particles of the pass, the others are read a batch at a time
integer, parameter :: BUFFER_FILLED  = 0, BUFFER_OFF = 1, BUFFER_OVER_BUDGET = 2, BUFFER_NO_MEMORY = 3
integer, parameter :: BUFFER_SPECTRA = 4, BUFFER_PART = 5

interface read_imgbatch
    module procedure read_imgbatch_1
    module procedure read_imgbatch_2
    module procedure read_imgbatch_3
end interface read_imgbatch

type(stack_io) :: stkio_r

! The particle reads of every read session, cumulative over the process and updated by the
! master thread; a pass's counts are the difference of two snapshots (ptcl_read_counts_since).
type :: ptcl_read_counts
    integer(int64) :: nopens              = 0_int64 ! stacks opened
    integer(int64) :: nrequests           = 0_int64 ! read requests
    integer(int64) :: bytes_req           = 0_int64 ! file bytes of the images delivered
    integer(int64) :: bytes_read          = 0_int64 ! file bytes read, the gaps spans bridge and the window included
    integer(int64) :: bytes_prefetched    = 0_int64 ! file bytes read ahead into the prefetch window
    integer(int64) :: bytes_prefetch_used = 0_int64 ! window bytes images were decoded from
    integer(int64) :: bytes_advised       = 0_int64 ! file bytes hinted to the kernel beyond the window
    integer(int64) :: nbuffered           = 0_int64 ! images copied from the particle buffer, no file touched
    real(dp)       :: rt_read             = 0.      ! wall time reading stacks (L_BENCH_GLOB)
end type ptcl_read_counts

type(ptcl_read_counts) :: read_totals

! The particle buffer of one search pass: its share's images, as many of the first as its budget holds, read once
! into an immutable slab and copied from it by the batches of the same process, the search's and the reconstruction's;
! a batch with a particle outside it is read from the stacks.
! A cropped polar 3D pass keeps each particle's normalized, cropped, unshifted spectrum instead: the search shifts
! it, the reconstruction's observation (prep_rec_observation) is its inverse transform. A resident lane keeps the
! spectra for its next pass, the next run's too, until a run cannot use them or has no part for the lane.
type(image_slab) :: pass_slab
integer, allocatable :: pass_slot(:) ! slab slot of particle p at pass_slot(p - pass_lo + 1), 0 when absent
integer            :: pass_lo      = 0
integer            :: pass_box     = 0
logical            :: l_pass_ready = .false.
type(ptcl_spectra) :: pass_spectra
logical            :: l_pass_spectra = .false. ! the pass in hand prepares from them
logical            :: l_lane_rested  = .false. ! the lane's run is over and no part of another has come since
logical            :: l_lane_2D      = .false. ! the lane's run has parts of refine2D

! The particle images of one pass (a search, a reconstruction, a probability table), read through a
! stack read session. One per pass: new before its first batch, kill after its last. After each batch
! the session reads the next one ahead: the batch after batchlims when read is given the pass's whole
! index list, or the next batch of the list given to expect.
type :: ptcl_read_session
    private
    type(stack_read_session) :: stacks
    integer, allocatable     :: pass(:) ! the pass's particles in read order (expect)
    integer                  :: cursor = 1
  contains
    procedure :: new    => new_ptcl_read_session
    procedure :: expect => expect_ptcl_pass
    procedure :: read   => read_ptcl_batch
    procedure :: kill   => kill_ptcl_read_session
end type ptcl_read_session

interface
    module subroutine run_all_matcher_ptcl_io_tests()
    end subroutine run_all_matcher_ptcl_io_tests
end interface

contains

    ! the team the pass's parallel regions run, by which its per-thread state is sized
    integer function pass_team()
        pass_team = nthr_glob
        !$ pass_team = omp_get_max_threads()
    end function pass_team

    type(ptcl_read_counts) function ptcl_read_counts_now()
        ptcl_read_counts_now = read_totals
    end function ptcl_read_counts_now

    ! The reads since the snapshot t0
    type(ptcl_read_counts) function ptcl_read_counts_since( t0 ) result( d )
        type(ptcl_read_counts), intent(in) :: t0
        d%nopens     = read_totals%nopens     - t0%nopens
        d%nrequests  = read_totals%nrequests  - t0%nrequests
        d%bytes_req  = read_totals%bytes_req  - t0%bytes_req
        d%bytes_read = read_totals%bytes_read - t0%bytes_read
        d%bytes_prefetched    = read_totals%bytes_prefetched    - t0%bytes_prefetched
        d%bytes_prefetch_used = read_totals%bytes_prefetch_used - t0%bytes_prefetch_used
        d%bytes_advised       = read_totals%bytes_advised       - t0%bytes_advised
        d%nbuffered           = read_totals%nbuffered           - t0%nbuffered
        d%rt_read    = read_totals%rt_read    - t0%rt_read
    end function ptcl_read_counts_since

    ! Context lines of a pass's particle reads for a bench file
    subroutine write_ptcl_read_bench_context( fnr, prefix, counts )
        integer,                intent(in) :: fnr
        character(len=*),       intent(in) :: prefix
        type(ptcl_read_counts), intent(in) :: counts
        write(fnr,'(a,i0)') prefix//' particle stacks opened      : ', counts%nopens
        write(fnr,'(a,i0)') prefix//' particle read requests      : ', counts%nrequests
        write(fnr,'(a,i0)') prefix//' particle bytes requested    : ', counts%bytes_req
        write(fnr,'(a,i0)') prefix//' particle bytes read         : ', counts%bytes_read
        write(fnr,'(a,i0)') prefix//' particle bytes prefetched   : ', counts%bytes_prefetched
        write(fnr,'(a,i0)') prefix//' particle bytes prefetch used: ', counts%bytes_prefetch_used
        write(fnr,'(a,i0)') prefix//' particle bytes advised      : ', counts%bytes_advised
        write(fnr,'(a,i0)') prefix//' particle images from buffer : ', counts%nbuffered
    end subroutine write_ptcl_read_bench_context

    ! Context lines of the process's peak RSS and the node's memory in use, sampled together
    subroutine write_mem_bench_context( fnr, prefix )
        integer,          intent(in) :: fnr
        character(len=*), intent(in) :: prefix
        write(fnr,'(a,i0)') prefix//' peak RSS (bytes)            : ', get_peak_rss_bytes()
        write(fnr,'(a,i0)') prefix//' node memory in use (bytes)  : ', get_node_mem_in_use_bytes()
    end subroutine write_mem_bench_context

    subroutine prepimgbatch( params, build, batchsz, box, smpd )
        class(parameters), intent(in)    :: params
        class(builder),    intent(inout) :: build
        integer,           intent(in)    :: batchsz
        integer, optional, intent(in)    :: box
        real,    optional, intent(in)    :: smpd
        integer :: currsz, ibatch, box_here, ldim_curr(3)
        real    :: smpd_here
        logical :: doprep
        box_here  = params%box
        smpd_here = params%smpd
        if( present(box)  ) box_here  = box
        if( present(smpd) ) smpd_here = smpd
        if( .not. allocated(build%imgbatch) )then
            doprep = .true.
        else
            currsz    = size(build%imgbatch)
            ldim_curr = build%imgbatch(1)%get_ldim()
            ! a batch of cropped particles needs box_crop buffers at smpd_crop, so both
            ! have to be honoured on reuse, not just the batch size
            if( batchsz > currsz .or. ldim_curr(1) /= box_here .or. &
                &abs(build%imgbatch(1)%get_smpd() - smpd_here) > 1.e-6 )then
                call killimgbatch(build)
                doprep = .true.
            else
                doprep = .false.
            endif
        endif
        if( doprep )then
            allocate(build%imgbatch(batchsz))
            !$omp parallel do default(shared) private(ibatch) schedule(static) proc_bind(close)
            do ibatch = 1,batchsz
                call build%imgbatch(ibatch)%new([box_here, box_here, 1], smpd_here, wthreads=.false.)
            end do
            !$omp end parallel do
        endif
    end subroutine prepimgbatch

    subroutine killimgbatch( build )
        type(builder), intent(inout) :: build
        call dealloc_imgarr(build%imgbatch)
    end subroutine killimgbatch

    subroutine read_imgbatch_1( params, build, fromptop )
        class(parameters), intent(in)    :: params
        class(builder),    intent(inout) :: build
        integer,           intent(in)    :: fromptop(2)
        type(string) :: stkname
        integer      :: iptcl, ind_in_batch, ind_in_stk
        do iptcl=fromptop(1),fromptop(2)
            ind_in_batch = iptcl - fromptop(1) + 1
            call build%spproj%get_stkname_and_ind(params%oritype, iptcl, stkname, ind_in_stk)
            if( .not. stkio_r%stk_is_open() )then
                call stkio_r%open(stkname, params%smpd, 'read')
            else if( .not. stkio_r%same_stk(stkname, [params%box,params%box,1]) )then
                call stkio_r%close
                call stkio_r%open(stkname, params%smpd, 'read')
            endif
            call stkio_r%read(ind_in_stk, build%imgbatch(ind_in_batch))
        end do
        call stkio_r%close
    end subroutine read_imgbatch_1

    subroutine read_imgbatch_2( params, build, n, pinds, batchlims )
        class(parameters), intent(in)    :: params
        class(builder),    intent(inout) :: build
        integer,           intent(in)    :: n, pinds(n), batchlims(2)
        type(string) :: stkname
        integer      :: ind_in_stk, i, ii
        do i=batchlims(1),batchlims(2)
            ii = i - batchlims(1) + 1
            call build%spproj%get_stkname_and_ind(params%oritype, pinds(i), stkname, ind_in_stk)
            if( .not. stkio_r%stk_is_open() )then
                call stkio_r%open(stkname, params%smpd, 'read')
            else if( .not. stkio_r%same_stk(stkname, [params%box,params%box,1]) )then
                call stkio_r%close
                call stkio_r%open(stkname, params%smpd, 'read')
            endif
            call stkio_r%read(ind_in_stk, build%imgbatch(ii))
        end do
        call stkio_r%close
    end subroutine read_imgbatch_2

    subroutine read_imgbatch_3( params, build, iptcl, img )
        class(parameters), intent(in)    :: params
        class(builder),    intent(inout) :: build
        integer,           intent(in)    :: iptcl
        class(image),      intent(inout) :: img
        type(string) :: stkname
        integer      :: ind_in_stk
        call build%spproj%get_stkname_and_ind(params%oritype, iptcl, stkname, ind_in_stk)
        if( .not. stkio_r%stk_is_open() )then
            call stkio_r%open(stkname, params%smpd, 'read')
        else if( .not. stkio_r%same_stk(stkname, [params%box,params%box,1]) )then
            call stkio_r%close
            call stkio_r%open(stkname, params%smpd, 'read')
        endif
        call stkio_r%read(ind_in_stk, img)
        call stkio_r%close
    end subroutine read_imgbatch_3

    subroutine new_ptcl_read_session( self, params )
        class(ptcl_read_session), intent(inout) :: self
        class(parameters),        intent(in)    :: params
        call self%stacks%new(params%box, params%smpd, report=params%part == 1)
        if( allocated(self%pass) ) deallocate(self%pass)
        self%cursor = 1
    end subroutine new_ptcl_read_session

    ! The pass's particles in the order its batches will ask for them, for reading ahead
    subroutine expect_ptcl_pass( self, pinds )
        class(ptcl_read_session), intent(inout) :: self
        integer,                  intent(in)    :: pinds(:)
        self%pass   = pinds
        self%cursor = 1
    end subroutine expect_ptcl_pass

    ! build%imgbatch(1:batchlims(2)-batchlims(1)+1) receives the particles pinds(batchlims(1):batchlims(2))
    subroutine read_ptcl_batch( self, params, build, n, pinds, batchlims )
        class(ptcl_read_session), intent(inout) :: self
        class(parameters),        intent(in)    :: params
        class(builder),           intent(inout) :: build
        integer,                  intent(in)    :: n, pinds(n), batchlims(2)
        type(stack_read_counts) :: c0, c1
        integer(timer_int_kind) :: t_read
        integer                 :: nbatch, nexp
        if( batchlims(1) < 1 .or. batchlims(2) > n .or. batchlims(1) > batchlims(2) )then
            write(logfhandle,*) 'batchlims: ', batchlims
            write(logfhandle,*) 'n        : ', n
            THROW_HARD('invalid batchlims; read_ptcl_batch')
        endif
        if( L_BENCH_GLOB ) t_read = tic()
        nbatch = batchlims(2) - batchlims(1) + 1
        if( buffer_covers(params, pinds(batchlims(1):batchlims(2))) )then
            call pass_slab%get_many(pass_slot(pinds(batchlims(1):batchlims(2)) - pass_lo + 1), build%imgbatch(1:nbatch))
            read_totals%nbuffered = read_totals%nbuffered + int(nbatch,int64)
            if( L_BENCH_GLOB ) read_totals%rt_read = read_totals%rt_read + toc(t_read)
            return
        endif
        c0 = self%stacks%get_counts()
        call read_particles(pinds(batchlims(1):batchlims(2)), .false.)
        ! the next batch: the rest of a whole-pass list, or the next stretch of the expected pass
        if( allocated(self%pass) )then
            nexp = size(self%pass)
            ! a batch off the expected order finds its place in the pass again
            if( self%cursor + nbatch - 1 > nexp .or. self%cursor < 1 )then
                self%cursor = findloc(self%pass, pinds(batchlims(1)), dim=1)
            else if( self%pass(self%cursor) /= pinds(batchlims(1)) )then
                self%cursor = findloc(self%pass, pinds(batchlims(1)), dim=1)
            endif
            if( self%cursor >= 1 .and. self%cursor + nbatch - 1 <= nexp )then
                if( all(self%pass(self%cursor:self%cursor+nbatch-1) == pinds(batchlims(1):batchlims(2))) )then
                    self%cursor = self%cursor + nbatch
                    if( self%cursor <= nexp ) call read_particles(self%pass(self%cursor:min(nexp,self%cursor+nbatch-1)), .true.)
                endif
            endif
        else if( batchlims(2) < n )then
            call read_particles(pinds(batchlims(2)+1:min(n,batchlims(2)+nbatch)), .true.)
        endif
        c1 = self%stacks%get_counts()
        read_totals%nopens     = read_totals%nopens     + c1%nopens     - c0%nopens
        read_totals%nrequests  = read_totals%nrequests  + c1%nrequests  - c0%nrequests
        read_totals%bytes_req  = read_totals%bytes_req  + c1%bytes_req  - c0%bytes_req
        read_totals%bytes_read = read_totals%bytes_read + c1%bytes_read - c0%bytes_read
        read_totals%bytes_prefetched    = read_totals%bytes_prefetched    + c1%bytes_prefetched    - c0%bytes_prefetched
        read_totals%bytes_prefetch_used = read_totals%bytes_prefetch_used + c1%bytes_prefetch_used - c0%bytes_prefetch_used
        read_totals%bytes_advised       = read_totals%bytes_advised       + c1%bytes_advised       - c0%bytes_advised
        if( L_BENCH_GLOB ) read_totals%rt_read = read_totals%rt_read + toc(t_read)

    contains

        ! reads the particles into build%imgbatch, or (ahead) opens their stacks and reads them into the window
        subroutine read_particles( pinds_here, l_ahead )
            integer, intent(in) :: pinds_here(:)
            logical, intent(in) :: l_ahead
            type(string), allocatable :: stknames(:)
            integer,      allocatable :: inds_in_stk(:)
            integer :: i
            allocate(stknames(size(pinds_here)), inds_in_stk(size(pinds_here)))
            do i = 1, size(pinds_here)
                call build%spproj%get_stkname_and_ind(params%oritype, pinds_here(i), stknames(i), inds_in_stk(i))
            end do
            if( l_ahead )then
                call self%stacks%prefetch(stknames, inds_in_stk)
            else
                call self%stacks%read(stknames, inds_in_stk, build%imgbatch(1:size(pinds_here)))
            endif
            call stknames(:)%kill
        end subroutine read_particles

    end subroutine read_ptcl_batch

    ! Reads the first of pinds(1:n) that budget holds into the particle buffer, once and in order through reads. Returns
    ! BUFFER_FILLED (all of them) or BUFFER_PART (reads then expects the others); with the buffer left empty BUFFER_OFF
    ! (no budget or no particle), BUFFER_OVER_BUDGET (not one particle) or BUFFER_NO_MEMORY
    integer function fill_pass_buffer( params, build, reads, n, pinds, budget ) result( status )
        class(parameters),        intent(in)    :: params
        class(builder),           intent(inout) :: build
        class(ptcl_read_session), intent(inout) :: reads
        integer,                  intent(in)    :: n, pinds(n)
        integer(int64),           intent(in)    :: budget
        integer :: slab_status, i, k, nb, ldim(3), nheld
        call release_slab
        call drop_kept_spectra
        status = BUFFER_OFF
        if( n < 1 .or. budget <= 0_int64 ) return
        status = BUFFER_FILLED
        if( .not. allocated(build%imgbatch) ) THROW_HARD('the image batch is not allocated; fill_pass_buffer')
        ldim = build%imgbatch(1)%get_ldim()
        if( ldim(1) /= params%box ) THROW_HARD('the image batch is not at the particle box; fill_pass_buffer')
        nheld = pass_buffer_fit(params%box, n, maxval(pinds) - minval(pinds) + 1, budget)
        if( nheld < 1 )then
            status = BUFFER_OVER_BUDGET
            return
        endif
        call pass_slab%new(params%box, nheld, budget, slab_status)
        select case(slab_status)
            case(SLAB_OVER_BUDGET)
                status = BUFFER_OVER_BUDGET
                return
            case(SLAB_NO_MEMORY)
                status = BUFFER_NO_MEMORY
                return
        end select
        pass_lo = minval(pinds)
        allocate(pass_slot(maxval(pinds) - pass_lo + 1), source=0)
        nb = size(build%imgbatch)
        do i = 1, nheld, nb
            call reads%read(params, build, nheld, pinds(1:nheld), [i, min(nheld, i + nb - 1)])
            do k = i, min(nheld, i + nb - 1)
                call pass_slab%put(k, build%imgbatch(k - i + 1))
                pass_slot(pinds(k) - pass_lo + 1) = k
            end do
        end do
        call pass_slab%seal
        pass_box     = params%box
        l_pass_ready = .true.
        if( nheld == n ) return
        status = BUFFER_PART
        call reads%expect(pinds(nheld+1:n))
    end function fill_pass_buffer

    ! the pass's end: its images go, and its spectra where no resident lane may run a next pass on them
    subroutine release_pass_buffer
        call release_slab
        l_pass_spectra = .false.
        if( .not. in_resident_lane() ) call drop_kept_spectra
    end subroutine release_pass_buffer

    subroutine release_slab
        call pass_slab%kill
        if( allocated(pass_slot) ) deallocate(pass_slot)
        pass_lo      = 0
        pass_box     = 0
        l_pass_ready = .false.
    end subroutine release_slab

    ! A cropped pass begins on the first of its particles pinds(1:n) that budget holds: the spectra the process kept that
    ! still hold are taken, the others' slots are empty for the caller to put (pass_spectra). l_region: the box's noise
    ! region, by particle; l_device: a device makes and takes them; l_both: of both noise regions, where the budget holds
    ! those of every particle, for a run whose particles change theirs; nroom: the particles its passes draw from, whose
    ! spectra stay while a pass leaves them out, where the budget holds them all. BUFFER_SPECTRA (all of the pass) or
    ! BUFFER_PART, or BUFFER_OFF (no budget or no particle), BUFFER_OVER_BUDGET or BUFFER_NO_MEMORY with nothing kept
    ! and every batch read from the stacks.
    integer function open_spectra( params, build, n, pinds, l_region, l_device, l_both, budget, nroom ) result( status )
        class(parameters), intent(in)    :: params
        class(builder),    intent(inout) :: build
        integer,           intent(in)    :: n, pinds(n)
        logical,           intent(in)    :: l_region(n), l_device, l_both
        integer(int64),    intent(in)    :: budget
        integer, optional, intent(in)    :: nroom
        type(ptcl_spectra_key) :: key
        type(string), allocatable :: names(:)
        integer,      allocatable :: stk(:), place(:)
        integer :: i, spectra_status, nheld
        call release_slab
        l_pass_spectra = .false.
        status         = BUFFER_OFF
        if( n < 1 .or. budget <= 0_int64 )then
            call pass_spectra%kill
            return
        endif
        if( params%box_crop >= params%box ) THROW_HARD('kept spectra are cropped; open_spectra')
        ! the first particles of the pass that the budget holds
        nheld = ptcl_spectra_fit(params%box_crop, n, maxval(pinds), budget)
        if( nheld < 1 )then
            call pass_spectra%kill
            status = BUFFER_OVER_BUDGET
            return
        endif
        key%box      = params%box
        key%box_crop = params%box_crop
        key%msk      = [params%msk, params%msk_box]
        key%l_device = l_device
        if( l_both ) key%l_both = ptcl_spectra_bytes(params%box_crop, n, maxval(pinds), .true.) <= budget
        allocate(stk(n), place(n), names(build%spproj%get_nstks()))
        do i = 1, n
            call build%spproj%map_ptcl_ind2stk_ind(params%oritype, pinds(i), stk(i), place(i))
            if( names(stk(i))%strlen() == 0 ) names(stk(i)) = build%spproj%os_stk%get_str(stk(i), 'stk')
        end do
        call pass_spectra%begin(key, pinds(1:nheld), stk(1:nheld), place(1:nheld), l_region(1:nheld), names, budget, &
            &spectra_status, nroom)
        call names(:)%kill
        select case(spectra_status)
            case(SPECTRA_OVER_BUDGET)
                status = BUFFER_OVER_BUDGET
            case(SPECTRA_NO_MEMORY)
                status = BUFFER_NO_MEMORY
            case default
                status         = merge(BUFFER_SPECTRA, BUFFER_PART, nheld == n)
                l_pass_spectra = .true.
        end select
    end function open_spectra

    ! does the pass in hand prepare every one of these particles from a kept spectrum; a batch with one outside the
    ! store is read from the stacks
    logical function spectra_hold( pinds )
        integer, intent(in) :: pinds(:)
        integer :: i
        spectra_hold = .false.
        if( .not. l_pass_spectra ) return
        do i = 1, size(pinds)
            if( .not. pass_spectra%has(pinds(i)) ) return
        end do
        spectra_hold = .true.
    end function spectra_hold

    ! the spectra a process keeps between its passes are given back
    subroutine drop_kept_spectra
        call pass_spectra%kill
        l_pass_spectra = .false.
    end subroutine drop_kept_spectra

    ! A resident lane's run is over. After a run of refine2D the spectra stay, since the next stage's passes take those
    ! that still hold; any other run's are given back, and so are those of a lane without a part since its last rest,
    ! which is out of the layout
    subroutine rest_kept_spectra
        if( l_lane_rested .or. .not. l_lane_2D ) call drop_kept_spectra
        l_lane_rested = .true.
    end subroutine rest_kept_spectra

    ! a part comes to a resident lane, of refine2D (l_2D) or of another program: the first of another program's run
    ! cannot use the spectra kept, which are given back
    subroutine wake_kept_spectra( l_2D )
        logical, intent(in) :: l_2D
        if( l_lane_rested )then
            if( .not. l_2D ) call drop_kept_spectra
            l_lane_2D = .false.
        endif
        l_lane_2D     = l_lane_2D .or. l_2D
        l_lane_rested = .false.
    end subroutine wake_kept_spectra

    ! Does the pass keep the spectrum of every one of these particles, made on the route that asks (l_device: a
    ! device); when it does, the particles count as images from the buffer and the caller takes their spectra
    logical function take_records( pinds, l_device )
        integer, intent(in) :: pinds(:)
        logical, intent(in) :: l_device
        take_records = .false.
        if( .not. l_pass_spectra ) return
        if( .not. pass_spectra%serves(pinds, l_device) ) return
        take_records = .true.
        read_totals%nbuffered = read_totals%nbuffered + int(size(pinds),int64)
    end function take_records

    ! obs (box_crop) receives the reconstruction observation of particle iptcl from its kept spectrum: what
    ! prep_rec_observation makes of the particle, bit for bit, tapered at the cropped box if l_taper. Only for
    ! particles take_records accepted; thread-safe, so a reconstruction's threads take their particles concurrently.
    subroutine get_rec_observation( iptcl, obs, l_taper )
        integer,      intent(in)    :: iptcl
        class(image), intent(inout) :: obs
        logical,      intent(in)    :: l_taper
        real :: edge_mean
        call pass_spectra%get(pass_spectra%slot(iptcl), obs)
        call obs%ifft
        if( l_taper ) call obs%taper_edges_particle(nint(COSMSKHALFWIDTH), edge_mean)
    end subroutine get_rec_observation

    integer(int64) function pass_buffer_bytes()
        pass_buffer_bytes = pass_slab%bytes() + pass_spectra%bytes()
    end function pass_buffer_bytes

    ! the bytes prepimgbatch allocates for n images at the box: one in-place transform buffer each
    integer(int64) function imgbatch_bytes( box, n )
        integer, intent(in) :: box, n
        imgbatch_bytes = 8_int64 * int(box / 2 + 1, int64) * int(box, int64) * int(max(0, n), int64)
    end function imgbatch_bytes

    ! the most of n particles at the box, their indices spanning span, that a particle buffer of budget bytes holds
    pure integer function pass_buffer_fit( box, n, span, budget ) result( nfit )
        integer,        intent(in) :: box, n, span
        integer(int64), intent(in) :: budget
        nfit = int(max(0_int64, min(int(n, int64), (budget - 4_int64 * int(span, int64)) / (4_int64 * int(box, int64)**2))))
    end function pass_buffer_fit

    ! the bytes a pass buffer of n particles at the box holds whose indices span span particles: the slab and the slot
    ! table
    integer(int64) function pass_buffer_need_bytes( box, n, span )
        integer, intent(in) :: box, n, span
        pass_buffer_need_bytes = 4_int64 * int(box, int64)**2 * int(n, int64) + 4_int64 * int(span, int64)
    end function pass_buffer_need_bytes

    function pass_buffer_status_name( status ) result( name )
        integer, intent(in) :: status
        character(len=:), allocatable :: name
        select case(status)
            case(BUFFER_FILLED);      name = 'filled'
            case(BUFFER_SPECTRA);     name = 'cropped spectra'
            case(BUFFER_OFF);         name = 'off, batch reads'
            case(BUFFER_OVER_BUDGET); name = 'over budget, batch reads'
            case(BUFFER_PART);        name = 'filled in part, the rest in batch reads'
            case default;             name = 'allocation failed, batch reads'
        end select
    end function pass_buffer_status_name

    ! Does the particle buffer hold every one of these particles at this box, as read
    logical function buffer_covers( params, pinds )
        class(parameters), intent(in) :: params
        integer,           intent(in) :: pinds(:)
        integer :: i, j
        buffer_covers = .false.
        if( .not. l_pass_ready ) return
        if( params%box /= pass_box ) return
        do i = 1, size(pinds)
            j = pinds(i) - pass_lo + 1
            if( j < 1 .or. j > size(pass_slot) ) return
            if( pass_slot(j) < 1 ) return
        end do
        buffer_covers = .true.
    end function buffer_covers

    subroutine kill_ptcl_read_session( self )
        class(ptcl_read_session), intent(inout) :: self
        call self%stacks%kill
        if( allocated(self%pass) ) deallocate(self%pass)
        self%cursor = 1
    end subroutine kill_ptcl_read_session

    ! The reconstruction observation of both backends. Cropped: noise-normalized at the native box against lmsk,
    ! Fourier-cropped to obs, back in real space, then tapered at the cropped box if l_taper; uncropped: tapered,
    ! then normalized, as in the fused gridding routine. Cropping and tapering do not commute, so all backends use it.
    ! A cropped 3D pass takes it from the particle's kept spectrum (get_rec_observation).
    ! prep_rec_observation under the mask particle iptcl's preparation in this process normalised it under (the box's
    ! for a particle on the disk, build%obs_on_box), so an observation read again agrees with its kept spectrum
    subroutine prep_rec_observation_ptcl( build, iptcl, ptcl_img, obs, l_taper )
        class(builder), intent(in)    :: build
        integer,        intent(in)    :: iptcl
        class(image),   intent(inout) :: ptcl_img
        class(image),   intent(inout) :: obs
        logical,        intent(in)    :: l_taper
        if( build%obs_on_box(iptcl) )then
            call prep_rec_observation(ptcl_img, build%lmsk_box, obs, l_taper)
        else
            call prep_rec_observation(ptcl_img, build%lmsk, obs, l_taper)
        endif
    end subroutine prep_rec_observation_ptcl

    subroutine prep_rec_observation( ptcl_img, lmsk, obs, l_taper )
        class(image), intent(inout) :: ptcl_img
        logical,      intent(in)    :: lmsk(:,:,:)
        class(image), intent(inout) :: obs
        logical,      intent(in)    :: l_taper
        integer :: ldim(3), ldim_obs(3)
        real    :: sdev_noise, edge_mean
        ldim     = ptcl_img%get_ldim()
        ldim_obs = obs%get_ldim()
        if( ldim_obs(1) > ldim(1) ) THROW_HARD('observation box exceeds the particle box; prep_rec_observation')
        if( ldim_obs(1) < ldim(1) )then
            call ptcl_img%norm_noise_fft_clip_shift(lmsk, obs, [0.,0.])
            call obs%ifft
            if( l_taper ) call obs%taper_edges_particle(nint(COSMSKHALFWIDTH), edge_mean)
        else
            call obs%copy(ptcl_img)
            if( l_taper ) call obs%taper_edges_particle(nint(COSMSKHALFWIDTH), edge_mean)
            call obs%norm_noise(lmsk, sdev_noise)
        endif
    end subroutine prep_rec_observation

    ! THE OBSERVATION-BATCH FRAME OF RECONSTRUCTION: the particles of a state's half, their orientations
    ! and CTF at the cropped box, the half's noise spectrum at the native shells, and batches of their
    ! observations as native Fourier planes. The PCG worker accumulates from it, the wave objective
    ! evaluates its passes on it.

    ! The particles of pinds in state state_here and half eo_here, in the order of pinds
    subroutine rec_state_half( build, state_here, eo_here, pinds, selected )
        class(builder),       intent(in)  :: build
        integer,              intent(in)  :: state_here, eo_here, pinds(:)
        integer, allocatable, intent(out) :: selected(:)
        integer :: i, n, p
        n = 0
        do i = 1, size(pinds)
            p = pinds(i)
            if( build%spproj_field%get_state(p) /= state_here ) cycle
            if( build%spproj_field%get_half(p) /= eo_here ) cycle
            n = n + 1
        enddo
        allocate(selected(n))
        n = 0
        do i = 1, size(pinds)
            p = pinds(i)
            if( build%spproj_field%get_state(p) /= state_here ) cycle
            if( build%spproj_field%get_half(p) /= eo_here ) cycle
            n = n + 1
            selected(n) = p
        enddo
    end subroutine rec_state_half

    ! selection(i) is particle pinds(i)'s orientation with its CTF at the cropped sampling and its
    ! shift scaled to the cropped box: what a reconstruction at box_crop models
    subroutine rec_obs_oris( params, build, pinds, selection )
        class(parameters), intent(in)    :: params
        class(builder),    intent(inout) :: build
        integer,           intent(in)    :: pinds(:)
        class(oris),       intent(inout) :: selection
        type(ori)       :: orientation
        type(ctfparams) :: ctfparms
        real            :: shift(2), crop_factor
        integer         :: i, iptcl
        call selection%new(size(pinds), .true.)
        call orientation%new(.false.)
        crop_factor = real(params%box_crop) / real(params%box)
        do i = 1, size(pinds)
            iptcl = pinds(i)
            call build%spproj_field%get_ori(iptcl, orientation)
            ctfparms      = build%spproj%get_ctfparams(params%oritype, iptcl)
            ctfparms%smpd = params%smpd_crop
            shift         = build%spproj_field%get_2Dshift(iptcl) * crop_factor
            call orientation%set_ctfvars(ctfparms)
            call orientation%set_shift(shift)
            call selection%set_ori(i, orientation)
        enddo
        call orientation%kill
    end subroutine rec_obs_oris

    ! rec_obs_oris' quantities of the particles pinds as a reconstructor's set_particles takes them, without the
    ! orientation copies: rotation matrices, CTF parameters at the cropped sampling and shifts scaled to the cropped
    ! box, equal to what an ori's set_ctfvars and set_shift then get_ctfvars and get_2Dshift give
    subroutine rec_obs_arrays( params, build, pinds, rotmats, ctfvars, shifts )
        use simple_type_defs, only: canonical_phshift
        class(parameters), intent(in)    :: params
        class(builder),    intent(inout) :: build
        integer,           intent(in)    :: pinds(:)
        real,              intent(out)   :: rotmats(:,:,:), shifts(:,:)
        type(ctfparams),   intent(out)   :: ctfvars(:)
        type(ctfparams) :: ctfparms
        real            :: crop_factor
        integer         :: i, iptcl
        crop_factor = real(params%box_crop) / real(params%box)
        do i = 1, size(pinds)
            iptcl = pinds(i)
            rotmats(:,:,i) = build%spproj_field%get_mat(iptcl)
            ctfparms = build%spproj%get_ctfparams(params%oritype, iptcl)
            ! an ori makes the phase shift canonical when it is set and again when it is read
            ctfvars(i) = ctfparams(ctfflag=ctfparms%ctfflag, smpd=params%smpd_crop, kv=ctfparms%kv, cs=ctfparms%cs, &
                &fraca=ctfparms%fraca, dfx=ctfparms%dfx, dfy=ctfparms%dfy, angast=ctfparms%angast, &
                &phshift=canonical_phshift(canonical_phshift(ctfparms%phshift)))
            shifts(:,i) = build%spproj_field%get_2Dshift(iptcl) * crop_factor
        enddo
    end subroutine rec_obs_arrays

    ! y_batch(:,:,ii) receives the native Fourier plane (the disk lims2, h^2+k^2 <= sqlp) of the
    ! reconstruction observation of particle pinds(batchlims(1)+ii-1): from the pass's kept spectra when
    ! it has them, else read through rsess (which then reads the next batch ahead) and
    ! prepared by prep_rec_observation, tapered, the batch in parallel over the work images obs (one
    ! per thread at box_crop, sized by omp_get_max_threads at their allocation); rt_prep accumulates
    ! the preparation's wall time (L_BENCH_GLOB)
    subroutine read_rec_obs_batch( params, build, rsess, pinds, batchlims, obs, lims2, sqlp, y_batch, rt_prep )
        class(parameters),        intent(in)    :: params
        class(builder),           intent(inout) :: build
        class(ptcl_read_session), intent(inout) :: rsess
        integer,                  intent(in)    :: pinds(:), batchlims(2), lims2(2,2), sqlp
        class(image),             intent(inout) :: obs(:)
        complex,                  intent(inout) :: y_batch(lims2(1,1):,lims2(2,1):,:)
        real(dp),                 intent(inout) :: rt_prep
        integer(timer_int_kind) :: t_prep
        integer                 :: ii, ithr, nthr, batchsz
        logical                 :: l_records
        batchsz = batchlims(2) - batchlims(1) + 1
        if( size(y_batch,3) < batchsz ) THROW_HARD('the plane batch is smaller than the particle batch; read_rec_obs_batch')
        if( size(obs) < 1 ) THROW_HARD('no observation work images; read_rec_obs_batch')
        l_records = take_records(pinds(batchlims(1):batchlims(2)), .false.)
        if( .not. l_records ) call rsess%read(params, build, size(pinds), pinds, batchlims)
        if( L_BENCH_GLOB ) t_prep = tic()
        nthr = 1
        !$ nthr = min(size(obs), omp_get_max_threads())
        !$omp parallel do default(shared) private(ii,ithr) schedule(static) num_threads(nthr) proc_bind(close)
        do ii = 1, batchsz
            ithr = 1
            !$ ithr = omp_get_thread_num() + 1
            ! the backend-neutral observation (normalize, crop, taper), see prep_rec_observation
            if( l_records )then
                call get_rec_observation(pinds(batchlims(1)+ii-1), obs(ithr), .true.)
            else
                call prep_rec_observation_ptcl(build, pinds(batchlims(1)+ii-1), build%imgbatch(ii), obs(ithr), .true.)
            endif
            call obs(ithr)%fft
            y_batch(:,:,ii) = extract_native_fourier_plane(obs(ithr), lims2, sqlp)
        enddo
        !$omp end parallel do
        if( L_BENCH_GLOB ) rt_prep = rt_prep + toc(t_prep)
    end subroutine read_rec_obs_batch

end module simple_matcher_ptcl_io
