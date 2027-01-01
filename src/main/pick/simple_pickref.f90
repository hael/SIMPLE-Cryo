!@descr: the abstract data type implementing particle picking using templates
module simple_pickref
use simple_core_module_api
use simple_image, only: image
use simple_segmentation
use simple_pickref_corr_batch, only: pickref_corr_batch
use simple_pickref_bank,       only: pickref_bank
use simple_pick_mic,           only: pick_mic
implicit none

public :: pickref, multiref_merge
private
#include "simple_local_flags.inc"

! class constants
real, parameter :: LP_PICK = 15.

! instance
type pickref
    private
    ! control parameters
    real                             :: smpd_raw         = 0., smpd_shrink = 0., maxdiam = 0., t = 0.
    real                             :: dist_thres = 0.
    integer                          :: ldim_raw(3), ldim(3), ldim_box(3), ldim_raw_box(3), nboxes = 0, nboxes_ub = 0, nx = 0, ny = 0
    integer                          :: nx_offset        = 0, ny_offset = 0, npeaks = 0, offset = 0, offset_ub = 0
    integer                          :: peak_thres_level = 2, nboxes_max = 0
    ! peak stats
    real                             :: smd_corr    = 0., ksstat_corr = 0., prob_corr = 0.
    real                             :: a_corr_peak = 0., s_corr_peak = 0., a_corr_nonpeak = 0., s_corr_nonpeak = 0.
    ! the references at the grid's sampling, the caller's
    class(pickref_bank), pointer     :: bank => null()
    ! images
    type(image)                      :: mic_shrink, mic_roi, mic_copy
    ! masks
    logical,             allocatable :: l_mic_mask(:,:)
    ! indices
    integer,             allocatable :: positions(:,:), inds_offset(:,:)
    ! scores
    real,                allocatable :: box_scores(:,:), box_scores_mem(:,:)
    ! flags
    logical                          :: l_black_ptcls_input = .true.
    logical                          :: l_roi               = .false.
    logical                          :: exists              = .false.
    ! benchmarking (L_BENCH_GLOB): wall seconds of new's and refpick's steps on this object's grid, and the
    ! correlation's own
    real(dp)                         :: rt_refs = 0._dp, rt_mic = 0._dp, rt_grid = 0._dp, rt_ice = 0._dp, rt_carbon = 0._dp
    real(dp)                         :: rt_corr = 0._dp, rt_peaks = 0._dp, corr_seconds(4) = 0._dp
  contains
    procedure          :: new
    procedure          :: refpick
    procedure, private :: setup_iterators
    procedure, private :: match_boximgs
    procedure, private :: detect_peaks
    procedure, private :: limit_nboxes
    procedure, private :: distance_filter
    procedure, private :: peak_vs_nonpeak_stats
    procedure          :: get_positions
    procedure          :: get_scores
    procedure          :: get_nboxes
    procedure          :: get_box
    procedure          :: get_maxdiam
    procedure, private :: write_boxfile
    procedure          :: report_thumb_den
    procedure          :: report_boxfile
    procedure, private :: refine_upscaled
    procedure          :: bench_context
    procedure          :: bench_timings
    procedure          :: bench_threads
    procedure          :: kill
end type

contains

    ! mic is the micrograph self was made of: its ice, and its name keys the carbon clustering's draws
    subroutine refpick( self, mic, self_refine )
        use simple_micproc, only: flag_amorphous_carbon, carbon_draw_scope
        class(pickref),           intent(inout) :: self
        class(pick_mic),          intent(inout) :: mic
        class(pickref), optional, intent(inout) :: self_refine
        integer, allocatable :: pos(:,:)
        logical, allocatable :: carbon_free(:,:)
        integer(timer_int_kind) :: t
        if( L_BENCH_GLOB ) t = tic()
        if( present(self_refine) )then
            call self_refine%setup_iterators
            if( L_BENCH_GLOB )then
                self_refine%rt_grid = toc(t)
                t = tic()
            endif
        endif
        if( self%l_roi )then
            ! the region of interest: the positions free of ice and free of amorphous carbon
            call mic%flag_ice(self%l_mic_mask)
            if( L_BENCH_GLOB )then
                self%rt_ice = toc(t)
                t = tic()
            endif
            call flag_amorphous_carbon(self%mic_roi, carbon_free, carbon_draw_scope(mic%get_name()))
            self%l_mic_mask = self%l_mic_mask .and. carbon_free
            if( L_BENCH_GLOB )then
                self%rt_carbon = toc(t)
                t = tic()
            endif
            if( count(self%l_mic_mask) < nint(0.01*product(self%ldim)) )then
                self%npeaks = 0
                if( present(self_refine) ) self_refine%npeaks = 0
                return
            endif
        endif
        ! establish iterators
        call self%setup_iterators
        if( L_BENCH_GLOB )then
            self%rt_grid = toc(t)
            t = tic()
        endif
        ! matching
        call self%match_boximgs
        if( L_BENCH_GLOB )then
            self%rt_corr = toc(t)
            t = tic()
        endif
        call self%detect_peaks
        if( L_BENCH_GLOB ) self%rt_peaks = toc(t)
        if( self%npeaks == 0 )then
            if( present(self_refine) ) self_refine%npeaks = 0
            return
        endif
        if( L_BENCH_GLOB ) t = tic()
        call self%peak_vs_nonpeak_stats
        if( L_BENCH_GLOB ) self%rt_peaks = self%rt_peaks + toc(t)
        if( present(self_refine) )then
            if( L_BENCH_GLOB ) t = tic()
            call self%get_positions(pos, self_refine%smpd_shrink)
            call self_refine%refine_upscaled(pos, self%smpd_shrink, self%offset)
            if( L_BENCH_GLOB )then
                self_refine%rt_corr = toc(t)
                t = tic()
            endif
            call self_refine%distance_filter
            call self_refine%limit_nboxes
            if( L_BENCH_GLOB ) self_refine%rt_peaks = toc(t)
            deallocate(pos)
        endif
    end subroutine refpick

    ! the grid of the bank's sampling on mic; bank, the references at that sampling, stays the caller's for self's life
    subroutine new( self, mic, pdensity, bank, offset, roi, nboxes_max, thres )
        class(pickref),                intent(inout) :: self
        class(pick_mic),               intent(inout) :: mic
        character(len=*),              intent(in)    :: pdensity
        class(pickref_bank), target,   intent(inout) :: bank
        integer,                       intent(in)    :: offset ! the grid's spacing (pixels)
        real,                optional, intent(in)    :: thres  ! distance threshold in A for peak separation
        logical,             optional, intent(in)    :: roi
        integer,             optional, intent(in)    :: nboxes_max
        real                    :: threshold
        integer(timer_int_kind) :: t
        if( self%exists ) call self%kill
        self%l_roi = .false.
        if( present(roi) ) self%l_roi = roi
        threshold = 0.0
        if( present(thres) ) threshold = thres
        self%ldim_raw = mic%get_ldim()
        self%smpd_raw = mic%get_smpd()
        if( .not. bank%is_made() ) THROW_HARD('the references are not made; new')
        if( self%smpd_raw /= bank%get_smpd_raw() ) THROW_HARD('the micrograph and the references differ in sampling; new')
        self%bank         => bank
        self%smpd_shrink  = bank%get_smpd()
        self%ldim_raw_box = [bank%get_box_raw(), bank%get_box_raw(), 1]
        self%maxdiam      = self%smpd_raw * real(self%ldim_raw_box(1))
        self%ldim_box     = [bank%get_box(), bank%get_box(), 1]
        if( threshold > 0.0 ) then
            self%dist_thres = threshold / self%smpd_shrink
            write(logfhandle,'(a,1x,f5.2)') 'distance threshold (user-defined):       ', self%dist_thres
        else
            self%dist_thres = (self%maxdiam/3.)/self%smpd_shrink
            write(logfhandle,'(a,1x,f5.2)') 'distance threshold (default):            ', self%dist_thres
        end if
        if( L_BENCH_GLOB ) call bank%take_seconds(self%rt_refs)
        ! set peak threshold level
        select case(trim(pdensity))
            case('low')
                self%peak_thres_level = 1
            case('optimal')
                self%peak_thres_level = 2
            case('high')
                self%peak_thres_level = 3
            case DEFAULT
                THROW_HARD('Unsupported particle density level')
        end select
        self%offset    = offset
        self%offset_ub = self%offset * 2
        ! the micrograph at the grid's sampling, particles white: it sets the grid's size
        call mic%resample(self%smpd_shrink, self%mic_shrink)
        if( L_BENCH_GLOB ) t = tic() ! the micrograph times its resampling
        self%ldim = self%mic_shrink%get_ldim()
        self%nx   = self%ldim(1) - self%ldim_box(1)
        self%ny   = self%ldim(2) - self%ldim_box(2)
        self%l_black_ptcls_input = mic%black_particles()
        if( self%l_roi )then
            ! backup of shrunken micrograph
            call self%mic_roi%copy(self%mic_shrink)
        endif
        ! low-pass filter mic_shrink
        call self%mic_copy%copy(self%mic_shrink)
        call self%mic_shrink%bp(0.,LP_PICK)
        if( allocated(self%l_mic_mask) ) deallocate(self%l_mic_mask)
        allocate(self%l_mic_mask(self%ldim(1),self%ldim(2)), source=.true.)
        if( present(nboxes_max) ) self%nboxes_max = nboxes_max
        if( L_BENCH_GLOB ) self%rt_mic = toc(t)
        ! flag existence
        self%exists = .true.
    end subroutine new

    subroutine setup_iterators( self )
        class(pickref), intent(inout) :: self
        integer :: xind, yind
        self%nboxes    = 0
        self%nx_offset = 0
        do xind = 0,self%nx,self%offset
            self%nx_offset = self%nx_offset + 1
            self%ny_offset = 0
            do yind = 0,self%ny,self%offset
                self%ny_offset = self%ny_offset + 1
                if( self%l_mic_mask(xind+1,yind+1) ) self%nboxes = self%nboxes + 1
            end do
        end do
        ! count # boxes, upper bound
        self%nboxes_ub = 0
        do xind = 0,self%nx,self%offset_ub
            do yind = 0,self%ny,self%offset_ub
                if( self%l_mic_mask(xind+1,yind+1) ) self%nboxes_ub = self%nboxes_ub + 1
            end do
        end do
        ! allocate and set positions and inds_offset
        if( allocated(self%positions)   ) deallocate(self%positions)
        if( allocated(self%inds_offset) ) deallocate(self%inds_offset)
        allocate(self%positions(self%nboxes,2), self%inds_offset(self%nx_offset,self%ny_offset), source=0)
        ! calculate total # boxes
        self%nboxes    = 0
        self%nx_offset = 0
        do xind = 0,self%nx,self%offset
            self%nx_offset = self%nx_offset + 1
            self%ny_offset = 0
            do yind = 0,self%ny,self%offset
                self%ny_offset = self%ny_offset + 1
                if( self%l_mic_mask(xind+1,yind+1) )then
                    self%nboxes = self%nboxes + 1
                    self%positions(self%nboxes,:) = [xind,yind]
                    self%inds_offset(self%nx_offset,self%ny_offset) = self%nboxes
                endif
            end do
        end do
        ! allocate box_scores
        if( allocated(self%box_scores) ) deallocate(self%box_scores)
        allocate(self%box_scores(self%nx_offset,self%ny_offset), source = -1.)
    end subroutine setup_iterators

    subroutine match_boximgs( self )
        class(pickref), intent(inout) :: self
        real, allocatable :: scores(:)
        type(pickref_corr_batch) :: corr
        integer                  :: ioff, joff, ipos
        call corr%new(self%mic_shrink, self%bank)
        allocate(scores(self%nboxes), source=-1.)
        call corr%score_positions(self%positions(:self%nboxes,:), scores)
        call corr%report_stats('coarse')
        self%corr_seconds = corr%get_seconds()
        self%box_scores = -1.
        do ioff = 1,self%nx_offset
            do joff = 1,self%ny_offset
                ipos = self%inds_offset(ioff,joff)
                if( ipos > 0 ) self%box_scores(ioff,joff) = scores(ipos)
            end do
        end do
        if( allocated(self%box_scores_mem) ) deallocate(self%box_scores_mem)
        allocate(self%box_scores_mem(self%nx_offset,self%ny_offset), source=self%box_scores)
        deallocate(scores)
        call corr%kill
    end subroutine match_boximgs

    subroutine detect_peaks( self )
        class(pickref), intent(inout) :: self
        real, allocatable :: tmp(:)
        integer :: n
        n = count(self%box_scores > 0.)
        if( n == 0 )then
            self%npeaks = 0
            return
        endif
        ! select peak targets > 0
        tmp = pack(self%box_scores, mask=(self%box_scores > 0.))
        ! upper bound thresholding
        call detect_peak_thres(n, self%nboxes_ub, 0, tmp, self%t)
        ! modify box_scores accordingly
        where( self%box_scores >= self%t )
            ! there's a peak
        elsewhere
            self%box_scores = -1.
        end where
        ! apply distance filter
        call self%distance_filter
        ! peak detection
        n = count(self%box_scores > 0.)
        if( n == 0 )then
            self%npeaks = 0
            return
        endif
        deallocate(tmp)
        tmp = pack(self%box_scores, mask=(self%box_scores > 0.))
        ! Otsu thres (level=1)
        call detect_peak_thres(n, 1, tmp, self%t)
        call refine_peak_thres_sortmeans(n, self%peak_thres_level, tmp, self%t)
        where( self%box_scores >= self%t )
            ! there's a peak
        elsewhere
            self%box_scores = -1.
        end where
        self%npeaks = count(self%box_scores >= self%t)
        call self%limit_nboxes
        write(logfhandle,'(a,1x,f5.2)') 'peak threshold identified:             ', self%t
        write(logfhandle,'(a,1x,I5)'  ) '# peaks detected:                      ', self%npeaks
        deallocate(tmp)
    end subroutine detect_peaks

    subroutine limit_nboxes( self )
        class(pickref), intent(inout) :: self
        real,    allocatable :: scores(:)
        integer, allocatable :: order(:)
        logical, allocatable :: candidate_mask(:,:), keep_mask(:,:), selected(:)
        integer :: i, npeaks
        if( self%nboxes_max <= 0 .or. self%npeaks <= self%nboxes_max ) return
        candidate_mask = self%box_scores >= self%t
        scores          = pack(self%box_scores, mask=candidate_mask)
        npeaks          = size(scores)
        order           = [(i, i=1,npeaks)]
        allocate(selected(npeaks), source=.false.)
        call hpsort(scores, order)
        selected(order(npeaks-self%nboxes_max+1:npeaks)) = .true.
        keep_mask = unpack(selected, candidate_mask, .false.)
        where( .not. keep_mask ) self%box_scores = -1.
        self%t      = minval(self%box_scores, mask=keep_mask)
        self%npeaks = count(keep_mask)
        write(logfhandle,'(a,1x,I5)') '# peaks retained by nboxes_max:         ', self%npeaks
    end subroutine limit_nboxes

    ! the positions above the threshold that score above every other within dist_thres of them stay peaks
    subroutine distance_filter( self )
        class(pickref), intent(inout) :: self
        logical, allocatable :: valid(:,:), keep(:,:)
        integer :: nbox
        valid = self%box_scores >= self%t .and. self%inds_offset > 0
        nbox  = count(valid)
        if( nbox == 0 )then
            self%box_scores = -1.
            self%npeaks     = 0
            return
        endif
        allocate(keep, mold=valid)
        call local_max_on_grid(self%box_scores, valid, self%offset, self%dist_thres, keep)
        write(logfhandle,'(a,1x,I5)') '# positions before distance filtering: ', nbox
        write(logfhandle,'(a,1x,I5)') '# positions after  distance filtering: ', count(keep)
        where( .not. keep ) self%box_scores = -1.
        self%npeaks = count(self%box_scores >= self%t .and. self%inds_offset > 0)
    end subroutine distance_filter

    subroutine peak_vs_nonpeak_stats( self )
        class(pickref), intent(inout) :: self
        real,    allocatable :: corrs_peak(:), corrs_nonpeak(:)
        integer, allocatable :: pos(:,:)
        real    :: pixrad_shrink, rpos(2)
        integer :: xrange(2), yrange(2), ibox, xind, yind, nx_offset, ny_offset, mask_count
        logical :: mask_backgr(0:self%nx,0:self%ny), mask_backgr_offset(self%nx_offset,self%ny_offset)
        ! prepare background mask
        call self%get_positions(pos)
        mask_backgr   = .true. 
        pixrad_shrink = (self%maxdiam / 2.) / self%smpd_shrink
        do ibox = 1,size(pos,dim=1)
            rpos      = real(pos(ibox,:))
            xrange(1) = max(0,       nint(rpos(1) - pixrad_shrink))
            xrange(2) = min(self%nx, nint(rpos(1) + pixrad_shrink))
            yrange(1) = max(0,       nint(rpos(2) - pixrad_shrink))
            yrange(2) = min(self%ny, nint(rpos(2) + pixrad_shrink))
            do xind = xrange(1),xrange(2)
                do yind = yrange(1),yrange(2)
                    mask_backgr(xind,yind) = .false.
                end do
            end do
        end do
        ! translate background mask to offset coordinates
        mask_backgr_offset = .false.
        mask_count = 0
        nx_offset = 0
        do xind = 0,self%nx,self%offset
            nx_offset = nx_offset + 1
            ny_offset = 0
            do yind = 0,self%ny,self%offset
                ny_offset = ny_offset + 1
                if( mask_backgr(xind,yind) .and. self%box_scores_mem(nx_offset,ny_offset) > -1. + TINY )then
                    mask_backgr_offset(nx_offset,ny_offset) = .true.
                    mask_count = mask_count + 1 ! not currently detecting any background coordinates
                endif
            end do
        end do
        ! extract scores
        corrs_peak        = pack(self%box_scores_mem, mask=self%box_scores >= self%t)
        corrs_nonpeak     = pack(self%box_scores_mem, mask=mask_backgr_offset)
        ! calc stats
        call avg_sdev(corrs_peak,        self%a_corr_peak,        self%s_corr_peak)
        call avg_sdev(corrs_nonpeak,     self%a_corr_nonpeak,     self%s_corr_nonpeak)
        self%smd_corr = std_mean_diff(self%a_corr_peak, self%a_corr_nonpeak, self%s_corr_peak, self%s_corr_nonpeak)
        call kstwo(corrs_peak, size(corrs_peak), corrs_nonpeak, size(corrs_nonpeak), self%ksstat_corr, self%prob_corr)
        write(logfhandle,'(a,1x,f4.2)') 'A_PEAK        = ', self%a_corr_peak
        write(logfhandle,'(a,1x,f4.2)') 'A_NONPEAK     = ', self%a_corr_nonpeak
        write(logfhandle,'(a,1x,f4.2)') 'S_PEAK        = ', self%s_corr_peak
        write(logfhandle,'(a,1x,f4.2)') 'S_NONPEAK     = ', self%s_corr_nonpeak
        write(logfhandle,'(a,1x,f4.2)') 'SMD           = ', self%smd_corr
        write(logfhandle,'(a,1x,f4.2)') 'K-S statistic = ', self%ksstat_corr
        write(logfhandle,'(a,1x,f4.2)') 'P             = ', self%prob_corr
        if( self%smd_corr < 0.2 .and. self%prob_corr > 0.5 ) write(logfhandle,'(a)') 'peak and non-peak distributions of CORRS are similar'
    end subroutine peak_vs_nonpeak_stats

    subroutine get_positions( self, pos, smpd_new )
        class(pickref),       intent(in)    :: self
        integer, allocatable, intent(inout) :: pos(:,:)
        real,    optional,    intent(in)    :: smpd_new
        integer, allocatable :: pos_inds(:)
        real    :: scale
        integer :: nbox, ibox
        pos_inds = pack(self%inds_offset(:,:), mask=self%box_scores(:,:) >= self%t)
        nbox     = size(pos_inds)
        if( allocated(pos) ) deallocate(pos)
        allocate( pos(nbox,2),  source=0 )
        if( present(smpd_new) )then
            scale = self%smpd_shrink / smpd_new
        else
            scale = 1.
        endif
        do ibox = 1,nbox
            pos(ibox,:) = nint(scale * real(self%positions(pos_inds(ibox),:)))
        end do
    end subroutine get_positions

    subroutine get_scores( self, scores )
        class(pickref),    intent(in)    :: self
        real, allocatable, intent(inout) :: scores(:)
        if( allocated(scores) ) deallocate(scores)
        scores = pack(self%box_scores(:,:), mask=self%box_scores(:,:) >= self%t)
    end subroutine get_scores

    integer function get_box( self )
        class(pickref), intent(in) :: self
        get_box = self%ldim_raw_box(1)
    end function get_box

    real function get_maxdiam( self )
        class(pickref), intent(in) :: self
        get_maxdiam = self%maxdiam
    end function get_maxdiam

    pure elemental function get_nboxes( self ) result( nboxes )
        class(pickref), intent(in) :: self
        integer :: nboxes
        nboxes = self%npeaks
    end function get_nboxes

    ! for writing boxes with picking box size
    subroutine write_boxfile( self, fname )
        class(pickref), intent(in) :: self
        class(string),  intent(in) :: fname
        integer, allocatable :: pos(:,:)
        integer :: funit, ibox, iostat
        call self%get_positions(pos)
        call fopen(funit, status='REPLACE', action='WRITE', file=fname, iostat=iostat)
        call fileiochk('simple_pickref; write_boxfile ', iostat)
        do ibox = 1,size(pos,dim=1)
            write(funit,'(I7,I7,I7,I7,I7)') pos(ibox,1), pos(ibox,2), self%ldim_box(1), self%ldim_box(1), -3
        end do
        call fclose(funit)
    end subroutine write_boxfile

    subroutine report_thumb_den( self, fname_thumb_den )
        use simple_cascade_filter, only: cascade_filter
        use simple_gui_utils,      only: mic2thumb
        class(pickref), intent(inout) :: self
        class(string),  intent(in)    :: fname_thumb_den
        type(cascade_filter) :: cascade
        call cascade%new
        call cascade%denoise(self%mic_copy)
        call cascade%kill
        call mic2thumb(self%mic_copy, fname_thumb_den, l_neg=self%l_black_ptcls_input) ! particles black
    end subroutine report_thumb_den
    
    ! for writing boxes with arbitrary box size; boxes: the file's lines, x y box box a column
    subroutine report_boxfile( self, box, smpd, fname, nptcls, boxes )
        class(pickref),       intent(in)  :: self
        integer,              intent(in)  :: box
        real,                 intent(in)  :: smpd
        class(string),        intent(in)  :: fname
        integer,              intent(out) :: nptcls
        integer, allocatable, intent(out) :: boxes(:,:)
        logical, parameter   :: l_write_outside = .false.
        integer, allocatable :: pos(:,:), updated_pos(:,:)
        logical, allocatable :: mask(:)
        integer :: i,j, ninside, funit, iostat
        nptcls  = self%npeaks
        allocate(boxes(4,0))
        if( nptcls == 0 ) return
        call self%get_positions(pos, smpd_new=smpd)
        if( box == self%ldim_raw_box(1) )then
            ! nothing to adjust
            updated_pos = pos
        else
            ! transform
            updated_pos = nint(real(pos) - real(box-self%ldim_raw_box(1))/2.)
            ! to remove positions outside micrograph
            if( l_write_outside )then
                ! flag positions
                allocate(mask(nptcls),source=.true.)
                do i = 1,nptcls
                    if( any(updated_pos(i,:) < 0) ) mask(i) = .false.
                    if( updated_pos(i,1)+self%ldim_raw_box(1)-1 >= self%ldim_raw(1)) mask(i) = .false.
                    if( updated_pos(i,2)+self%ldim_raw_box(2)-1 >= self%ldim_raw(2)) mask(i) = .false.
                enddo
                ninside = count(mask)
                if( ninside == 0 )then
                    ! all outside
                    nptcls = 0
                else if( ninside == nptcls )then
                    ! all inside
                else
                    ! some outside
                    deallocate(pos)
                    allocate(pos(ninside,2),source=0)
                    j = 0
                    do i = 1,nptcls
                        if( mask(i) ) then
                            j = j+1
                            pos(j,:) = updated_pos(i,:)
                        endif
                    enddo
                    updated_pos = pos
                    nptcls      = ninside
                endif
            endif
        endif
        ! write
        if( nptcls == 0 )then
            return
        else
            call fopen(funit, status='REPLACE', action='WRITE', file=fname, iostat=iostat)
            call fileiochk('simple_pickref; report_boxfile ', iostat)
            do i = 1,nptcls
                write(funit,'(I7,I7,I7,I7,I7)')updated_pos(i,1),updated_pos(i,2),box,box,-3
            end do
            call fclose(funit)
            boxes = reshape([(updated_pos(i,1), updated_pos(i,2), box, box, i = 1,nptcls)], [4,nptcls])
        endif
    end subroutine report_boxfile

    subroutine refine_upscaled( self, pos, smpd_old, offset_old )
        class(pickref), intent(inout) :: self
        integer,        intent(in)    :: pos(:,:)
        real,           intent(in)    :: smpd_old
        integer,        intent(in)    :: offset_old
        call refine_upscaled_batch(self, pos, smpd_old, offset_old)
    end subroutine refine_upscaled

    subroutine refine_upscaled_batch( self, pos, smpd_old, offset_old )
        class(pickref), intent(inout) :: self
        integer,        intent(in)    :: pos(:,:)
        real,           intent(in)    :: smpd_old
        integer,        intent(in)    :: offset_old
        integer, allocatable :: candidates(:,:), starts(:), ends(:), pos_refined(:,:)
        real,    allocatable :: candidate_scores(:), scores_refined(:)
        logical, allocatable :: valid_refined(:)
        type(pickref_corr_batch) :: corr
        real                     :: factor, rpos(2), best_score
        integer                  :: nbox, ibox, icand, ind, xrange(2), yrange(2), xind, yind, ioff, joff, nx_cand, ny_cand
        if( self%offset /= 1 ) THROW_HARD('Pixel offset in reference refinement must be 1')
        nbox = size(pos,dim=1)
        self%box_scores = -1.
        if( nbox == 0 )then
            self%npeaks = 0
            return
        endif
        factor = real(offset_old) * (smpd_old/self%smpd_shrink)
        allocate(starts(nbox), ends(nbox))
        icand = 0
        do ibox = 1,nbox
            rpos = real(pos(ibox,:))
            xrange = [max(0,nint(rpos(1)-factor)), min(self%nx,nint(rpos(1)+factor))]
            yrange = [max(0,nint(rpos(2)-factor)), min(self%ny,nint(rpos(2)+factor))]
            nx_cand = max(0,xrange(2)-xrange(1)+1)
            ny_cand = max(0,yrange(2)-yrange(1)+1)
            starts(ibox) = icand+1
            icand = icand + nx_cand*ny_cand
            ends(ibox) = icand
        end do
        allocate(candidates(icand,2), source=0)
        allocate(candidate_scores(icand), source=-1.)
        ind = 0
        do ibox = 1,nbox
            rpos = real(pos(ibox,:))
            xrange = [max(0,nint(rpos(1)-factor)), min(self%nx,nint(rpos(1)+factor))]
            yrange = [max(0,nint(rpos(2)-factor)), min(self%ny,nint(rpos(2)+factor))]
            do xind = xrange(1),xrange(2)
                do yind = yrange(1),yrange(2)
                    ind = ind+1
                    candidates(ind,:) = [xind,yind]
                end do
            end do
        end do
        call corr%new(self%mic_shrink, self%bank)
        call corr%score_positions(candidates, candidate_scores)
        call corr%report_stats('fine')
        allocate(pos_refined(nbox,2), source=0)
        allocate(scores_refined(nbox), source=-1.)
        allocate(valid_refined(nbox), source=.false.)
        do ibox = 1,nbox
            best_score = -1.
            do icand = starts(ibox),ends(ibox)
                if( candidate_scores(icand) > best_score )then
                    best_score = candidate_scores(icand)
                    pos_refined(ibox,:) = candidates(icand,:)
                endif
            end do
            scores_refined(ibox) = best_score
            valid_refined(ibox) = best_score > -1.+TINY
        end do
        if( count(valid_refined) == 0 )then
            self%t = 0.
            self%npeaks = 0
        else
            self%t = minval(scores_refined, mask=valid_refined)
            do ibox = 1,nbox
                if( .not. valid_refined(ibox) ) cycle
                ioff = pos_refined(ibox,1)+1
                joff = pos_refined(ibox,2)+1
                if( ioff < 1 .or. ioff > self%nx_offset ) cycle
                if( joff < 1 .or. joff > self%ny_offset ) cycle
                if( self%inds_offset(ioff,joff) <= 0 ) cycle
                self%box_scores(ioff,joff) = scores_refined(ibox)
            end do
            self%npeaks = count(self%box_scores >= self%t .and. self%inds_offset > 0)
        endif
        write(logfhandle,'(a,1x,I5)') '# positions after refining upscaled:   ', self%npeaks
        self%corr_seconds = corr%get_seconds()
        call corr%kill
        deallocate(candidates, candidate_scores, starts, ends, pos_refined, scores_refined, valid_refined)
    end subroutine refine_upscaled_batch

    ! This grid's part of a micrograph's benchmark record; rt_sum is what the written steps add up to

    subroutine bench_context( self, fnr, prefix )
        class(pickref),   intent(in) :: self
        integer,          intent(in) :: fnr
        character(len=*), intent(in) :: prefix
        write(fnr,'(a,i0,a,i0)') prefix//' size                 : ', self%ldim(1), ' x ', self%ldim(2)
        write(fnr,'(a,i0)')      prefix//' box                  : ', self%ldim_box(1)
        write(fnr,'(a,i0)')      prefix//' references           : ', self%bank%get_nrefs()
        write(fnr,'(a,i0)')      prefix//' positions            : ', self%nboxes
    end subroutine bench_context

    subroutine bench_timings( self, fnr, prefix, rt_sum )
        class(pickref),   intent(in)  :: self
        integer,          intent(in)  :: fnr
        character(len=*), intent(in)  :: prefix
        real(dp),         intent(out) :: rt_sum
        write(fnr,'(a,1x,f0.3)') prefix//' references           :', self%rt_refs
        write(fnr,'(a,1x,f0.3)') prefix//' micrograph           :', self%rt_mic
        write(fnr,'(a,1x,f0.3)') prefix//' position grid        :', self%rt_grid
        if( self%l_roi )then
            write(fnr,'(a,1x,f0.3)') prefix//' ice                  :', self%rt_ice
            write(fnr,'(a,1x,f0.3)') prefix//' carbon               :', self%rt_carbon
        endif
        write(fnr,'(a,1x,f0.3)') prefix//' correlation          :', self%rt_corr
        write(fnr,'(a,1x,f0.3)') prefix//' peaks                :', self%rt_peaks
        rt_sum = self%rt_refs + self%rt_mic + self%rt_grid + self%rt_ice + self%rt_carbon + self%rt_corr + self%rt_peaks
    end subroutine bench_timings

    subroutine bench_threads( self, fnr, prefix )
        use simple_bench_io, only: write_bench_team
        class(pickref),   intent(in) :: self
        integer,          intent(in) :: fnr
        character(len=*), intent(in) :: prefix
        call write_bench_team(fnr, prefix//' correlation', sum(self%corr_seconds(2:4)), &
            &max(0._dp, self%rt_corr - self%corr_seconds(1)), nthr_glob)
        write(fnr,'(a,1x,f0.3)') prefix//' window gathering     :', self%corr_seconds(2)
        write(fnr,'(a,1x,f0.3)') prefix//' matrix product       :', self%corr_seconds(3)
        write(fnr,'(a,1x,f0.3)') prefix//' reduction            :', self%corr_seconds(4)
    end subroutine bench_threads

    subroutine kill( self )
        class(pickref), intent(inout) :: self
        if( self%exists )then
            call self%mic_shrink%kill
            call self%mic_roi%kill
            call self%mic_copy%kill
            if( allocated(self%l_mic_mask)     ) deallocate(self%l_mic_mask)
            if( allocated(self%positions)      ) deallocate(self%positions)
            if( allocated(self%inds_offset)    ) deallocate(self%inds_offset)
            if( allocated(self%box_scores)     ) deallocate(self%box_scores)
            if( allocated(self%box_scores_mem) ) deallocate(self%box_scores_mem)
            self%bank         => null()
            self%rt_refs      = 0._dp
            self%rt_mic       = 0._dp
            self%rt_grid      = 0._dp
            self%rt_ice       = 0._dp
            self%rt_carbon    = 0._dp
            self%rt_corr      = 0._dp
            self%rt_peaks     = 0._dp
            self%corr_seconds = 0._dp
            self%l_roi        = .false.
            self%exists       = .false.
        endif
    end subroutine kill

    ! PUBLIC UTILITY

    ! Competitive reference picking
    ! the first picker contains the positions
    subroutine multiref_merge( np, pickers, pickind )
        integer,        intent(in)    :: np
        class(pickref), intent(inout) :: pickers(np)
        integer,        intent(out)   :: pickind
        real,    allocatable :: scores(:,:)
        integer, allocatable :: map(:,:)
        integer :: nx, ny, ioff, joff, ipick, c, cmax
        pickind = 0
        if( np < 1 ) return
        if( .not. pickers(1)%exists ) return
        do ipick = 1,np
            if( .not. pickers(ipick)%exists ) cycle
            if( .not. allocated(pickers(ipick)%box_scores) ) call pickers(ipick)%setup_iterators
        enddo
        nx = size(pickers(1)%box_scores, dim=1)
        ny = size(pickers(1)%box_scores, dim=2)
        if( nx == 0 .or. ny == 0 )then
            pickers(1)%npeaks = 0
            pickers(1)%t      = 0.
            return
        endif
        do ipick = 1,np
            if( .not. pickers(ipick)%exists ) cycle
            if( any(shape(pickers(ipick)%box_scores) /= [nx,ny]) )then
                write(logfhandle,'(a,5(i0,1x))') 'multiref_merge grid mismatch: ', ipick, nx, ny, &
                    size(pickers(ipick)%box_scores,dim=1), size(pickers(ipick)%box_scores,dim=2)
                THROW_HARD('Incompatible score grids in multiref_merge')
            endif
        enddo
        allocate(map(nx,ny),    source=0)
        allocate(scores(nx,ny), source=-1.0)
        do ioff = 1,nx
            do joff = 1,ny
                do ipick = 1,np
                    if( .not. pickers(ipick)%exists ) cycle
                    if( pickers(ipick)%box_scores(ioff,joff) > -1. + TINY )then
                        if( pickers(ipick)%box_scores(ioff,joff) > scores(ioff,joff) )then
                            scores(ioff,joff) = pickers(ipick)%box_scores(ioff,joff)
                            map(ioff,joff)    = ipick
                        endif
                    endif
                end do
            end do
        end do
        if( .not. any(map > 0) )then
            pickers(1)%box_scores = -1.
            pickers(1)%npeaks     = 0
            pickers(1)%t          = 0.
            deallocate(scores,map)
            return
        endif
        ! output is first in the vector
        pickers(1)%box_scores(:,:) = scores
        pickers(1)%t = minval(scores, mask=map > 0)
        ! apply distance filter to merged
        call pickers(1)%distance_filter
        if( pickers(1)%npeaks > 0 )then
            ! vote for reference
            where( pickers(1)%box_scores(:,:) < pickers(1)%t ) map = 0
            cmax    = -1
            do ipick = 1,np
                c = count(map==ipick)
                if( c > cmax )then
                    cmax    = c
                    pickind = ipick
                endif
            enddo
        endif
        ! cleanup
        deallocate(scores,map)
    end subroutine multiref_merge

end module simple_pickref
