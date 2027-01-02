!@descr: the abstract data type implementing particle picking using templates
module simple_pickref
use simple_core_module_api
use simple_image, only: image
use simple_segmentation
use simple_pickref_corr_batch, only: pickref_corr_batch
use simple_pickref_bank,       only: pickref_bank
use simple_pick_mic,           only: pick_mic
use simple_carbon_flags,       only: carbon_flags
use simple_cascade_filter,     only: cascade_filter
implicit none

public :: pickref, multiref_merge, run_all_pickref_tests
private
#include "simple_local_flags.inc"

! class constants
real,    parameter :: LP_PICK   = 15.        ! the low-pass of the micrograph scored (A)
integer, parameter :: OFFSET    = 3          ! the coarse grid's spacing (pixels)
integer, parameter :: OFFSET_UB = 2 * OFFSET ! the spacing of the positions that bound the peaks' number (pixels)

interface
    module subroutine run_all_pickref_tests()
    end subroutine run_all_pickref_tests
end interface

! the picker of a job's micrographs: each is picked on two grids, a coarse one scored at every position and a fine one
! scored around the coarse grid's peaks
type pickref
    private
    ! the job's settings
    real                     :: thres = 0. ! the least distance between picks (A), a third of the diameter if 0
    integer                  :: peak_thres_level = 2, nboxes_max = 0
    logical                  :: l_roi = .false.
    ! the geometry: the micrographs' size and sampling (A), the references' box at it and their diameter (A)
    integer                  :: ldim_raw(3) = 0, box_raw = 0
    real                     :: smpd_raw = 0., maxdiam = 0.
    ! the coarse grid: its sampling (A), size, box, references, the separation of peaks (pixels) and the positions a side
    real                     :: smpd_shrink = 0., dist_thres = 0.
    integer                  :: ldim(3) = 0, box = 0, nrefs = 0, nx = 0, ny = 0, nx_offset = 0, ny_offset = 0
    ! the fine grid likewise
    real                     :: smpd_fine = 0., dist_thres_fine = 0.
    integer                  :: ldim_fine(3) = 0, box_fine = 0, nrefs_fine = 0, nx_fine = 0, ny_fine = 0
    ! the micrograph low-passed at the coarse grid's sampling and at the fine's, and as it is at the coarse grid's, for
    ! the region of interest and the thumbnail
    type(image)              :: mic_shrink, mic_fine, mic_copy
    type(carbon_flags)       :: carbon
    type(cascade_filter)     :: cascade    ! denoises the thumbnail
    type(pickref_corr_batch) :: corr, corr_fine
    ! the region of interest on the coarse grid, the carbon's part of it, the positions in it, their index map and scores
    logical, allocatable     :: l_mic_mask(:,:), carbon_free(:,:)
    integer, allocatable     :: positions(:,:), inds_offset(:,:)
    real,    allocatable     :: scores(:), box_scores(:,:), box_scores_mem(:,:)
    ! the last micrograph: its positions scored on the coarse grid, their bound on the peaks, the peaks and their
    ! threshold, and the candidates scored on the fine grid
    integer                  :: nboxes = 0, nboxes_ub = 0, npeaks = 0, ncands = 0
    real                     :: t                   = 0.
    logical                  :: l_black_ptcls_input = .true.
    ! its picks: positions on the fine grid ((picks, 2), pixels, base 0) and scores, by row, then column
    integer, allocatable     :: picks(:,:)
    real,    allocatable     :: pick_scores(:)
    ! benchmarking (L_BENCH_GLOB): its wall seconds on each grid, rt_mic those of building the geometry
    real(dp)                 :: rt_refs = 0._dp, rt_mic = 0._dp, rt_grid = 0._dp, rt_ice = 0._dp, rt_carbon = 0._dp
    real(dp)                 :: rt_corr = 0._dp, rt_peaks = 0._dp
    real(dp)                 :: rt_refs_fine = 0._dp, rt_mic_fine = 0._dp, rt_grid_fine = 0._dp
    real(dp)                 :: rt_corr_fine = 0._dp, rt_peaks_fine = 0._dp
    ! the geometries built and the micrographs picked over the picker's life
    integer                  :: ngeom_builds = 0, nmics = 0
    logical                  :: exists = .false.
  contains
    procedure                  :: new
    procedure                  :: pick
    procedure, private         :: fit
    procedure, private         :: clear
    procedure, private         :: flag_region
    procedure, private         :: setup_iterators
    procedure, private         :: match_boximgs
    procedure, private         :: detect_peaks
    procedure, private         :: limit_nboxes
    procedure, private         :: distance_filter
    procedure, private         :: peak_vs_nonpeak_stats
    procedure, private         :: peak_positions
    procedure, private         :: refine_peaks
    procedure, private         :: separate_picks
    procedure, private         :: keep_picks
    procedure, private, nopass :: fine_candidates
    procedure, private, nopass :: fine_winners
    procedure, private, nopass :: cap
    procedure                  :: get_nboxes
    procedure                  :: get_box
    procedure                  :: get_maxdiam
    procedure                  :: get_geometry_builds
    procedure                  :: bytes
    procedure                  :: report_thumb_den
    procedure                  :: report_boxfile
    procedure                  :: bench_context
    procedure                  :: bench_timings
    procedure                  :: bench_threads
    procedure                  :: free_storage
    procedure                  :: kill
end type

contains

    ! a picker of a job's micrographs: the first one picked builds the state of its geometry, one of another size or
    ! sampling, or references of another box, sampling or number, builds it anew
    subroutine new( self, pdensity, roi, nboxes_max, thres )
        class(pickref),    intent(inout) :: self
        character(len=*),  intent(in)    :: pdensity   ! low|optimal|high: the level of the peaks' threshold
        logical, optional, intent(in)    :: roi        ! pick off ice and carbon alone
        integer, optional, intent(in)    :: nboxes_max ! the most picks a micrograph, no limit if 0
        real,    optional, intent(in)    :: thres      ! the least distance between picks (A), a third of the diameter if 0
        call self%kill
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
        if( present(roi)        ) self%l_roi      = roi
        if( present(nboxes_max) ) self%nboxes_max = nboxes_max
        if( present(thres)      ) self%thres      = thres
        allocate(self%picks(0,2), self%pick_scores(0))
        self%exists = .true.
    end subroutine new

    ! picks mic with the references at the coarse grid's sampling (bank) and at the fine grid's: the coarse grid's peaks
    ! in the region of interest, each refined on the fine grid to the best position around it, kept apart by the
    ! separation and at most nboxes_max of them
    subroutine pick( self, mic, bank, bank_fine )
        class(pickref),      intent(inout) :: self
        class(pick_mic),     intent(inout) :: mic
        class(pickref_bank), intent(inout) :: bank, bank_fine
        integer(timer_int_kind) :: t
        if( .not. self%exists ) THROW_HARD('the picker is not made; pick')
        call self%clear
        self%nmics = self%nmics + 1
        call check_references
        self%l_black_ptcls_input = mic%black_particles()
        ! the micrograph on each grid, particles white (it times its resamplings)
        call mic%resample(bank%get_smpd(), self%mic_shrink, LP_PICK)
        call mic%resample(bank%get_smpd(), self%mic_copy)
        call mic%resample(bank_fine%get_smpd(), self%mic_fine, LP_PICK)
        call self%fit(mic, bank, bank_fine)
        call self%flag_region(mic)
        if( count(self%l_mic_mask) < nint(0.01*product(self%ldim)) ) return
        ! the coarse grid
        if( L_BENCH_GLOB ) t = tic()
        call self%setup_iterators
        if( L_BENCH_GLOB )then
            self%rt_grid = toc(t)
            t = tic()
        endif
        call self%match_boximgs(bank)
        if( L_BENCH_GLOB )then
            self%rt_corr = toc(t)
            t = tic()
        endif
        call self%detect_peaks
        if( L_BENCH_GLOB ) self%rt_peaks = toc(t)
        if( self%npeaks == 0 ) return
        if( L_BENCH_GLOB ) t = tic()
        call self%peak_vs_nonpeak_stats
        if( L_BENCH_GLOB ) self%rt_peaks = self%rt_peaks + toc(t)
        ! the fine grid
        call self%refine_peaks(bank_fine)
        if( L_BENCH_GLOB ) t = tic()
        call self%separate_picks
        if( L_BENCH_GLOB ) self%rt_peaks_fine = toc(t)

    contains

        ! both grids' references made from the same ones at the micrograph's sampling
        subroutine check_references
            if( .not. bank%is_made() ) THROW_HARD('the references are not made; pick')
            if( .not. bank_fine%is_made() ) THROW_HARD('the fine grid''s references are not made; pick')
            if( mic%get_smpd() /= bank%get_smpd_raw() ) THROW_HARD('the micrograph and the references differ in sampling; pick')
            if( bank_fine%get_smpd_raw() /= bank%get_smpd_raw() ) THROW_HARD('the grids'' references differ in sampling; pick')
            if( bank_fine%get_box_raw() /= bank%get_box_raw() ) THROW_HARD('the grids'' references differ in box; pick')
            if( L_BENCH_GLOB )then
                call bank%take_seconds(self%rt_refs)
                call bank_fine%take_seconds(self%rt_refs_fine)
            endif
        end subroutine check_references

    end subroutine pick

    ! the state of the geometry of mic, resampled for both grids, and the references: the one at hand if it is theirs,
    ! else the grids, their masks, positions and scores, and the storage of the flags, the cascade and the correlations
    subroutine fit( self, mic, bank, bank_fine )
        class(pickref),      intent(inout) :: self
        class(pick_mic),     intent(in)    :: mic
        class(pickref_bank), intent(in)    :: bank, bank_fine
        integer(timer_int_kind) :: t
        integer                 :: sizes(6)
        real                    :: smpds(3)
        sizes = [mic%get_ldim(), bank%get_box_raw(), bank%get_nrefs(), bank_fine%get_nrefs()]
        smpds = [mic%get_smpd(), bank%get_smpd(), bank_fine%get_smpd()]
        if( all(sizes == [self%ldim_raw, self%box_raw, self%nrefs, self%nrefs_fine]) .and.&
            &all(smpds == [self%smpd_raw, self%smpd_shrink, self%smpd_fine]) ) return
        if( L_BENCH_GLOB ) t = tic()
        self%ngeom_builds = self%ngeom_builds + 1
        self%ldim_raw     = mic%get_ldim()
        self%smpd_raw     = mic%get_smpd()
        self%box_raw      = bank%get_box_raw()
        self%maxdiam      = self%smpd_raw * real(self%box_raw)
        ! the coarse grid
        self%smpd_shrink  = bank%get_smpd()
        self%dist_thres   = separation(self%smpd_shrink)
        self%ldim         = self%mic_shrink%get_ldim()
        self%box          = bank%get_box()
        self%nrefs        = bank%get_nrefs()
        self%nx           = self%ldim(1) - self%box
        self%ny           = self%ldim(2) - self%box
        self%nx_offset    = max(0, (self%nx + OFFSET) / OFFSET) ! positions 0, OFFSET, .. up to nx
        self%ny_offset    = max(0, (self%ny + OFFSET) / OFFSET)
        if( allocated(self%l_mic_mask) ) deallocate(self%l_mic_mask, self%positions, self%inds_offset, self%scores,&
            &self%box_scores, self%box_scores_mem)
        allocate(self%l_mic_mask(self%ldim(1),self%ldim(2)), self%positions(self%nx_offset*self%ny_offset,2),&
            &self%inds_offset(self%nx_offset,self%ny_offset), self%scores(self%nx_offset*self%ny_offset),&
            &self%box_scores(self%nx_offset,self%ny_offset), self%box_scores_mem(self%nx_offset,self%ny_offset))
        if( self%l_roi )then
            if( allocated(self%carbon_free) ) deallocate(self%carbon_free)
            allocate(self%carbon_free(self%ldim(1),self%ldim(2)))
            call self%carbon%new(self%ldim(1:2), self%mic_copy%get_smpd())
        endif
        call self%cascade%new(self%ldim(1:2))
        call self%corr%new(self%box, self%nrefs)
        if( L_BENCH_GLOB )then
            self%rt_mic = toc(t)
            t = tic()
        endif
        ! the fine grid
        self%smpd_fine       = bank_fine%get_smpd()
        self%dist_thres_fine = separation(self%smpd_fine)
        self%ldim_fine       = self%mic_fine%get_ldim()
        self%box_fine        = bank_fine%get_box()
        self%nrefs_fine      = bank_fine%get_nrefs()
        self%nx_fine         = self%ldim_fine(1) - self%box_fine
        self%ny_fine         = self%ldim_fine(2) - self%box_fine
        call self%corr_fine%new(self%box_fine, self%nrefs_fine)
        if( L_BENCH_GLOB ) self%rt_mic_fine = toc(t)

    contains

        ! the least distance between peaks on a grid of sampling smpd (pixels): the user's, else a third of the diameter
        real function separation( smpd )
            real, intent(in) :: smpd
            if( self%thres > 0.0 )then
                separation = self%thres / smpd
                write(logfhandle,'(a,1x,f5.2)') 'distance threshold (user-defined):       ', separation
            else
                separation = (self%maxdiam/3.)/smpd
                write(logfhandle,'(a,1x,f5.2)') 'distance threshold (default):            ', separation
            endif
        end function separation

    end subroutine fit

    ! the last micrograph's values go
    subroutine clear( self )
        class(pickref), intent(inout) :: self
        if( allocated(self%picks) ) deallocate(self%picks, self%pick_scores)
        allocate(self%picks(0,2), self%pick_scores(0))
        call self%corr%clear_stats
        call self%corr_fine%clear_stats
        self%nboxes        = 0
        self%nboxes_ub     = 0
        self%npeaks        = 0
        self%ncands        = 0
        self%t             = 0.
        self%rt_refs       = 0._dp
        self%rt_mic        = 0._dp
        self%rt_grid       = 0._dp
        self%rt_ice        = 0._dp
        self%rt_carbon     = 0._dp
        self%rt_corr       = 0._dp
        self%rt_peaks      = 0._dp
        self%rt_refs_fine  = 0._dp
        self%rt_mic_fine   = 0._dp
        self%rt_grid_fine  = 0._dp
        self%rt_corr_fine  = 0._dp
        self%rt_peaks_fine = 0._dp
    end subroutine clear

    ! the pixels to pick: all of them, or with the region of interest those of mic free of ice and of amorphous carbon,
    ! its name keying the carbon clustering's draws
    subroutine flag_region( self, mic )
        class(pickref),  intent(inout) :: self
        class(pick_mic), intent(inout) :: mic
        integer(timer_int_kind) :: t
        self%l_mic_mask = .true.
        if( .not. self%l_roi ) return
        if( L_BENCH_GLOB ) t = tic()
        call mic%flag_ice(self%l_mic_mask)
        if( L_BENCH_GLOB )then
            self%rt_ice = toc(t)
            t = tic()
        endif
        call self%carbon%flag(self%mic_copy, mic%get_name(), self%carbon_free)
        self%l_mic_mask = self%l_mic_mask .and. self%carbon_free
        if( L_BENCH_GLOB ) self%rt_carbon = toc(t)
    end subroutine flag_region

    ! the coarse grid's positions in the region of interest and their index map
    subroutine setup_iterators( self )
        class(pickref), intent(inout) :: self
        integer :: xind, yind, ioff, joff
        self%inds_offset = 0
        self%nboxes      = 0
        do ioff = 1,self%nx_offset
            xind = (ioff-1) * OFFSET
            do joff = 1,self%ny_offset
                yind = (joff-1) * OFFSET
                if( .not. self%l_mic_mask(xind+1,yind+1) ) cycle
                self%nboxes                   = self%nboxes + 1
                self%positions(self%nboxes,:) = [xind,yind]
                self%inds_offset(ioff,joff)   = self%nboxes
            end do
        end do
        ! count # boxes, upper bound
        self%nboxes_ub = 0
        do xind = 0,self%nx,OFFSET_UB
            do yind = 0,self%ny,OFFSET_UB
                if( self%l_mic_mask(xind+1,yind+1) ) self%nboxes_ub = self%nboxes_ub + 1
            end do
        end do
    end subroutine setup_iterators

    subroutine match_boximgs( self, bank )
        class(pickref),      intent(inout) :: self
        class(pickref_bank), intent(in)    :: bank
        integer :: ioff, joff, ipos
        call self%corr%score_positions(self%mic_shrink, bank, self%positions(:self%nboxes,:), self%scores(:self%nboxes))
        call self%corr%report_stats('coarse')
        self%box_scores = -1.
        do ioff = 1,self%nx_offset
            do joff = 1,self%ny_offset
                ipos = self%inds_offset(ioff,joff)
                if( ipos > 0 ) self%box_scores(ioff,joff) = self%scores(ipos)
            end do
        end do
        self%box_scores_mem = self%box_scores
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

    ! the coarse grid's peaks, at most nboxes_max of them: those of the highest scores
    subroutine limit_nboxes( self )
        class(pickref), intent(inout) :: self
        logical, allocatable :: candidate_mask(:,:), keep_mask(:,:), selected(:)
        if( self%nboxes_max <= 0 .or. self%npeaks <= self%nboxes_max ) return
        candidate_mask = self%box_scores >= self%t
        allocate(selected(count(candidate_mask)))
        call self%cap(pack(self%box_scores, mask=candidate_mask), self%nboxes_max, selected)
        keep_mask = unpack(selected, candidate_mask, .false.)
        where( .not. keep_mask ) self%box_scores = -1.
        self%t      = minval(self%box_scores, mask=keep_mask)
        self%npeaks = count(keep_mask)
        write(logfhandle,'(a,1x,I5)') '# peaks retained by nboxes_max:         ', self%npeaks
    end subroutine limit_nboxes

    ! the coarse grid's positions above the threshold that score above every other within dist_thres of them stay peaks
    subroutine distance_filter( self )
        use simple_segmentation, only: local_maxima
        class(pickref), intent(inout) :: self
        logical, allocatable :: valid(:,:), keep(:)
        integer :: nbox
        valid = self%box_scores >= self%t .and. self%inds_offset > 0
        nbox  = count(valid)
        if( nbox == 0 )then
            self%box_scores = -1.
            self%npeaks     = 0
            return
        endif
        allocate(keep(nbox))
        call local_maxima(self%positions(pack(self%inds_offset, valid),:), pack(self%box_scores, valid), self%dist_thres,&
            &keep)
        write(logfhandle,'(a,1x,I5)') '# positions before distance filtering: ', nbox
        write(logfhandle,'(a,1x,I5)') '# positions after  distance filtering: ', count(keep)
        where( .not. unpack(keep, valid, .false.) ) self%box_scores = -1.
        self%npeaks = count(self%box_scores >= self%t .and. self%inds_offset > 0)
    end subroutine distance_filter

    subroutine peak_vs_nonpeak_stats( self )
        class(pickref), intent(inout) :: self
        real,    allocatable :: corrs_peak(:), corrs_nonpeak(:)
        integer, allocatable :: pos(:,:)
        real    :: pixrad_shrink, rpos(2), a_peak, s_peak, a_nonpeak, s_nonpeak, smd, ksstat, prob
        integer :: xrange(2), yrange(2), ibox, xind, yind, nx_offset, ny_offset, mask_count
        logical :: mask_backgr(0:self%nx,0:self%ny), mask_backgr_offset(self%nx_offset,self%ny_offset)
        ! prepare background mask
        call self%peak_positions(pos)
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
        do xind = 0,self%nx,OFFSET
            nx_offset = nx_offset + 1
            ny_offset = 0
            do yind = 0,self%ny,OFFSET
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
        call avg_sdev(corrs_peak,    a_peak,    s_peak)
        call avg_sdev(corrs_nonpeak, a_nonpeak, s_nonpeak)
        smd = std_mean_diff(a_peak, a_nonpeak, s_peak, s_nonpeak)
        call kstwo(corrs_peak, size(corrs_peak), corrs_nonpeak, size(corrs_nonpeak), ksstat, prob)
        write(logfhandle,'(a,1x,f4.2)') 'A_PEAK        = ', a_peak
        write(logfhandle,'(a,1x,f4.2)') 'A_NONPEAK     = ', a_nonpeak
        write(logfhandle,'(a,1x,f4.2)') 'S_PEAK        = ', s_peak
        write(logfhandle,'(a,1x,f4.2)') 'S_NONPEAK     = ', s_nonpeak
        write(logfhandle,'(a,1x,f4.2)') 'SMD           = ', smd
        write(logfhandle,'(a,1x,f4.2)') 'K-S statistic = ', ksstat
        write(logfhandle,'(a,1x,f4.2)') 'P             = ', prob
        if( smd < 0.2 .and. prob > 0.5 ) write(logfhandle,'(a)') 'peak and non-peak distributions of CORRS are similar'
    end subroutine peak_vs_nonpeak_stats

    ! the coarse grid's peaks (pixels, base 0, (peaks, 2)) by row, then column, at the sampling smpd_new if given
    subroutine peak_positions( self, pos, smpd_new )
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
    end subroutine peak_positions

    integer function get_box( self )
        class(pickref), intent(in) :: self
        get_box = self%box_raw
    end function get_box

    real function get_maxdiam( self )
        class(pickref), intent(in) :: self
        get_maxdiam = self%maxdiam
    end function get_maxdiam

    ! the geometries built and the micrographs picked over the picker's life
    function get_geometry_builds( self ) result( counts )
        class(pickref), intent(in) :: self
        integer :: counts(2)
        counts = [self%ngeom_builds, self%nmics]
    end function get_geometry_builds

    ! the bytes of the arrays the picker holds: the geometry's and the last micrograph's
    function bytes( self ) result( nbytes )
        use simple_imgarr_utils, only: image_bytes
        class(pickref), intent(in) :: self
        integer(int64) :: nbytes(2)
        nbytes(1) = image_bytes(self%mic_shrink) + image_bytes(self%mic_fine) + image_bytes(self%mic_copy) +&
            &self%carbon%bytes() + self%cascade%bytes() + self%corr%bytes() + self%corr_fine%bytes()
        if( allocated(self%l_mic_mask) )then
            nbytes(1) = nbytes(1) + storage_size(self%l_mic_mask,     int64) / 8 * size(self%l_mic_mask,     kind=int64)
            nbytes(1) = nbytes(1) + storage_size(self%positions,      int64) / 8 * size(self%positions,      kind=int64)
            nbytes(1) = nbytes(1) + storage_size(self%inds_offset,    int64) / 8 * size(self%inds_offset,    kind=int64)
            nbytes(1) = nbytes(1) + storage_size(self%scores,         int64) / 8 * size(self%scores,         kind=int64)
            nbytes(1) = nbytes(1) + storage_size(self%box_scores,     int64) / 8 * size(self%box_scores,     kind=int64)
            nbytes(1) = nbytes(1) + storage_size(self%box_scores_mem, int64) / 8 * size(self%box_scores_mem, kind=int64)
        endif
        if( allocated(self%carbon_free) )then
            nbytes(1) = nbytes(1) + storage_size(self%carbon_free, int64) / 8 * size(self%carbon_free, kind=int64)
        endif
        nbytes(2) = 0_int64
        if( allocated(self%picks) )then
            nbytes(2) = storage_size(self%picks, int64) / 8 * size(self%picks, kind=int64) +&
                &storage_size(self%pick_scores, int64) / 8 * size(self%pick_scores, kind=int64)
        endif
    end function bytes

    ! the number of picks
    pure elemental function get_nboxes( self ) result( nboxes )
        class(pickref), intent(in) :: self
        integer :: nboxes
        nboxes = 0
        if( allocated(self%pick_scores) ) nboxes = size(self%pick_scores)
    end function get_nboxes

    subroutine report_thumb_den( self, fname_thumb_den )
        use simple_gui_utils, only: mic2thumb
        class(pickref), intent(inout) :: self
        class(string),  intent(in)    :: fname_thumb_den
        call self%cascade%denoise(self%mic_copy)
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
        nptcls  = size(self%pick_scores)
        allocate(boxes(4,0))
        if( nptcls == 0 ) return
        pos = nint((self%smpd_fine / smpd) * real(self%picks))
        if( box == self%box_raw )then
            ! nothing to adjust
            updated_pos = pos
        else
            ! transform
            updated_pos = nint(real(pos) - real(box-self%box_raw)/2.)
            ! to remove positions outside micrograph
            if( l_write_outside )then
                ! flag positions
                allocate(mask(nptcls),source=.true.)
                do i = 1,nptcls
                    if( any(updated_pos(i,:) < 0) ) mask(i) = .false.
                    if( updated_pos(i,1)+self%box_raw-1 >= self%ldim_raw(1)) mask(i) = .false.
                    if( updated_pos(i,2)+self%box_raw-1 >= self%ldim_raw(2)) mask(i) = .false.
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

    ! the fine search: around each coarse peak the positions of the fine grid within the coarse grid's spacing scored, and
    ! each peak's best position a pick
    subroutine refine_peaks( self, bank )
        class(pickref),      intent(inout) :: self
        class(pickref_bank), intent(in)    :: bank ! at the fine grid's sampling
        integer, allocatable :: peaks(:,:), cands(:,:), first(:)
        real,    allocatable :: scores(:)
        integer(timer_int_kind) :: t
        if( L_BENCH_GLOB ) t = tic()
        call self%peak_positions(peaks, self%smpd_fine)
        call self%fine_candidates(peaks, real(OFFSET) * (self%smpd_shrink/self%smpd_fine), self%nx_fine, self%ny_fine,&
            &cands, first)
        self%ncands = size(cands,1)
        if( L_BENCH_GLOB )then
            self%rt_grid_fine = toc(t)
            t = tic()
        endif
        allocate(scores(self%ncands))
        call self%corr_fine%score_positions(self%mic_fine, bank, cands, scores)
        call self%corr_fine%report_stats('fine')
        call self%fine_winners(cands, first, scores, self%picks, self%pick_scores)
        write(logfhandle,'(a,1x,I5)') '# positions after refining upscaled:   ', size(self%pick_scores)
        if( L_BENCH_GLOB ) self%rt_corr_fine = toc(t)
    end subroutine refine_peaks

    ! the picks apart: a pick stays where none within the separation scores higher, of equal scores the one of the lower
    ! row, then column (the distance filter); then at most nboxes_max of them, those of the highest scores
    subroutine separate_picks( self )
        use simple_segmentation, only: local_maxima
        class(pickref), intent(inout) :: self
        logical, allocatable :: keep(:)
        integer :: npicks
        npicks = size(self%pick_scores)
        if( npicks == 0 ) return
        allocate(keep(npicks))
        call local_maxima(self%picks, self%pick_scores, self%dist_thres_fine, keep)
        write(logfhandle,'(a,1x,I5)') '# positions before distance filtering: ', npicks
        write(logfhandle,'(a,1x,I5)') '# positions after  distance filtering: ', count(keep)
        call self%keep_picks(keep)
        deallocate(keep)
        npicks = size(self%pick_scores)
        if( self%nboxes_max <= 0 .or. npicks <= self%nboxes_max ) return
        allocate(keep(npicks))
        call self%cap(self%pick_scores, self%nboxes_max, keep)
        call self%keep_picks(keep)
        write(logfhandle,'(a,1x,I5)') '# peaks retained by nboxes_max:         ', size(self%pick_scores)
    end subroutine separate_picks

    ! the picks that keep flags, in their order
    subroutine keep_picks( self, keep )
        class(pickref), intent(inout) :: self
        logical,        intent(in)    :: keep(:)
        integer, allocatable :: inds(:)
        integer :: i
        inds             = pack([(i, i = 1,size(keep))], keep)
        self%picks       = self%picks(inds,:)
        self%pick_scores = self%pick_scores(inds)
    end subroutine keep_picks

    ! the candidates of the fine search: the positions within reach (pixels) of each peak ((peaks, 2), pixels, base 0)
    ! on the grid [0,nx] x [0,ny]; peak i's are cands(first(i):first(i+1)-1,:), by column, then row
    subroutine fine_candidates( peaks, reach, nx, ny, cands, first )
        integer,              intent(in)  :: peaks(:,:)
        real,                 intent(in)  :: reach
        integer,              intent(in)  :: nx, ny
        integer, allocatable, intent(out) :: cands(:,:), first(:)
        integer :: xrange(2), yrange(2), npeaks, ipeak, n, x, y
        npeaks = size(peaks,1)
        allocate(first(npeaks+1))
        n = 0
        do ipeak = 1,npeaks
            call ranges(ipeak)
            first(ipeak) = n + 1
            n = n + max(0,xrange(2)-xrange(1)+1) * max(0,yrange(2)-yrange(1)+1)
        end do
        first(npeaks+1) = n + 1
        allocate(cands(n,2))
        n = 0
        do ipeak = 1,npeaks
            call ranges(ipeak)
            do x = xrange(1),xrange(2)
                do y = yrange(1),yrange(2)
                    n = n + 1
                    cands(n,:) = [x,y]
                end do
            end do
        end do

    contains

        subroutine ranges( i )
            integer, intent(in) :: i
            xrange = [max(0,nint(real(peaks(i,1))-reach)), min(nx,nint(real(peaks(i,1))+reach))]
            yrange = [max(0,nint(real(peaks(i,2))-reach)), min(ny,nint(real(peaks(i,2))+reach))]
        end subroutine ranges

    end subroutine fine_candidates

    ! each peak's winner, the first of its candidates (fine_candidates) of the highest score, none where no candidate has
    ! a window of variance (every score -1); the winners are the picks, one a position, the last peak's where two peaks
    ! win one, by row, then column
    subroutine fine_winners( cands, first, scores, picks, pick_scores )
        integer,              intent(in)  :: cands(:,:), first(:)
        real,                 intent(in)  :: scores(:)
        integer, allocatable, intent(out) :: picks(:,:)
        real,    allocatable, intent(out) :: pick_scores(:)
        integer, allocatable :: win(:), wins(:), order(:), start(:), chosen(:)
        real    :: best
        integer :: npeaks, ipeak, icand, i
        npeaks = size(first) - 1
        allocate(win(npeaks), source=0)
        do ipeak = 1,npeaks
            best = -1.
            do icand = first(ipeak),first(ipeak+1)-1
                if( scores(icand) > best )then
                    best       = scores(icand)
                    win(ipeak) = icand
                endif
            end do
            if( best <= -1. + TINY ) win(ipeak) = 0
        end do
        wins = pack(win, win > 0)
        call group_positions(cands(wins,:), order, start)
        chosen      = [(wins(maxval(order(start(i):start(i+1)-1))), i = 1,size(start)-1)]
        picks       = cands(chosen,:)
        pick_scores = scores(chosen)
    end subroutine fine_winners

    ! keep: the nmax highest of the scores, all of them where nmax is not positive or there are no more; of equal scores
    ! at the bound, those the heap sort puts last
    subroutine cap( scores, nmax, keep )
        real,    intent(in)  :: scores(:)
        integer, intent(in)  :: nmax
        logical, intent(out) :: keep(:)
        real,    allocatable :: sorted(:)
        integer, allocatable :: order(:)
        integer :: n, i
        n    = size(scores)
        keep = .true.
        if( nmax <= 0 .or. n <= nmax ) return
        sorted = scores
        order  = [(i, i = 1,n)]
        call hpsort(sorted, order)
        keep = .false.
        keep(order(n-nmax+1:n)) = .true.
    end subroutine cap

    ! The picker's part of a micrograph's benchmark record, the coarse grid's lines, then the fine grid's; rt_sum is what
    ! the written steps add up to

    subroutine bench_context( self, fnr, prefix )
        class(pickref),   intent(in) :: self
        integer,          intent(in) :: fnr
        character(len=*), intent(in) :: prefix
        call grid_lines(prefix//' coarse grid', self%ldim, self%box, self%nrefs, self%nboxes)
        call grid_lines(prefix//' fine grid', self%ldim_fine, self%box_fine, self%nrefs_fine, self%ncands)

    contains

        ! positions: those scored
        subroutine grid_lines( grid, ldim, box, nrefs, npositions )
            character(len=*), intent(in) :: grid
            integer,          intent(in) :: ldim(3), box, nrefs, npositions
            write(fnr,'(a,i0,a,i0)') grid//' size                 : ', ldim(1), ' x ', ldim(2)
            write(fnr,'(a,i0)')      grid//' box                  : ', box
            write(fnr,'(a,i0)')      grid//' references           : ', nrefs
            write(fnr,'(a,i0)')      grid//' positions            : ', npositions
        end subroutine grid_lines

    end subroutine bench_context

    subroutine bench_timings( self, fnr, prefix, rt_sum )
        class(pickref),   intent(in)  :: self
        integer,          intent(in)  :: fnr
        character(len=*), intent(in)  :: prefix
        real(dp),         intent(out) :: rt_sum
        write(fnr,'(a,1x,f0.3)') prefix//' coarse references           :', self%rt_refs
        write(fnr,'(a,1x,f0.3)') prefix//' coarse micrograph           :', self%rt_mic
        write(fnr,'(a,1x,f0.3)') prefix//' coarse position grid        :', self%rt_grid
        if( self%l_roi )then
            write(fnr,'(a,1x,f0.3)') prefix//' coarse ice                  :', self%rt_ice
            write(fnr,'(a,1x,f0.3)') prefix//' coarse carbon               :', self%rt_carbon
        endif
        write(fnr,'(a,1x,f0.3)') prefix//' coarse correlation          :', self%rt_corr
        write(fnr,'(a,1x,f0.3)') prefix//' coarse peaks                :', self%rt_peaks
        write(fnr,'(a,1x,f0.3)') prefix//' fine references           :', self%rt_refs_fine
        write(fnr,'(a,1x,f0.3)') prefix//' fine micrograph           :', self%rt_mic_fine
        write(fnr,'(a,1x,f0.3)') prefix//' fine position grid        :', self%rt_grid_fine
        write(fnr,'(a,1x,f0.3)') prefix//' fine correlation          :', self%rt_corr_fine
        write(fnr,'(a,1x,f0.3)') prefix//' fine peaks                :', self%rt_peaks_fine
        rt_sum = self%rt_refs + self%rt_mic + self%rt_grid + self%rt_ice + self%rt_carbon + self%rt_corr + self%rt_peaks +&
            &self%rt_refs_fine + self%rt_mic_fine + self%rt_grid_fine + self%rt_corr_fine + self%rt_peaks_fine
    end subroutine bench_timings

    subroutine bench_threads( self, fnr, prefix )
        class(pickref),   intent(in) :: self
        integer,          intent(in) :: fnr
        character(len=*), intent(in) :: prefix
        call grid_lines(prefix//' coarse', self%corr%get_seconds(), self%rt_corr)
        call grid_lines(prefix//' fine', self%corr_fine%get_seconds(), self%rt_corr_fine)

    contains

        ! seconds: the correlation's window gathering, matrix product and reduction (summed over threads)
        subroutine grid_lines( grid, seconds, rt_corr )
            use simple_bench_io, only: write_bench_team
            character(len=*), intent(in) :: grid
            real(dp),         intent(in) :: seconds(3), rt_corr
            call write_bench_team(fnr, grid//' correlation', sum(seconds), rt_corr, nthr_glob)
            write(fnr,'(a,1x,f0.3)') grid//' window gathering     :', seconds(1)
            write(fnr,'(a,1x,f0.3)') grid//' matrix product       :', seconds(2)
            write(fnr,'(a,1x,f0.3)') grid//' reduction            :', seconds(3)
        end subroutine grid_lines

    end subroutine bench_threads

    ! the storage of the geometry goes, the last micrograph's picks and the fine grid's sizes stay; the next pick builds it
    ! anew
    subroutine free_storage( self )
        class(pickref), intent(inout) :: self
        call self%mic_shrink%kill
        call self%mic_copy%kill
        call self%mic_fine%kill
        call self%carbon%kill
        call self%cascade%kill
        call self%corr%kill
        call self%corr_fine%kill
        if( allocated(self%l_mic_mask) ) deallocate(self%l_mic_mask, self%positions, self%inds_offset, self%scores,&
            &self%box_scores, self%box_scores_mem)
        if( allocated(self%carbon_free) ) deallocate(self%carbon_free)
        self%ldim_raw = 0 ! no micrograph's
    end subroutine free_storage

    subroutine kill( self )
        class(pickref), intent(inout) :: self
        call self%free_storage
        call self%clear
        deallocate(self%picks, self%pick_scores)
        self%thres               = 0.
        self%peak_thres_level    = 2
        self%nboxes_max          = 0
        self%l_roi               = .false.
        self%l_black_ptcls_input = .true.
        self%box_raw             = 0
        self%smpd_raw            = 0.
        self%maxdiam             = 0.
        self%ngeom_builds        = 0
        self%nmics               = 0
        self%exists              = .false.
    end subroutine kill

    ! PUBLIC UTILITY

    ! Competitive reference picking: the picks of np pickers of one micrograph merged, at a position the best score and
    ! its picker (the first of equal scores), kept apart by the first picker's separation; the first picker holds them.
    ! pickind: the picker of the most kept picks, the first of equal counts, 0 where none is kept
    subroutine multiref_merge( np, pickers, pickind )
        use simple_segmentation, only: local_maxima
        integer,        intent(in)    :: np
        class(pickref), intent(inout) :: pickers(np)
        integer,        intent(out)   :: pickind
        integer, allocatable :: xs(:), ys(:), pos(:,:), owner(:), order(:), start(:), shared(:), chosen(:)
        real,    allocatable :: scores(:)
        logical, allocatable :: keep(:)
        integer :: ipick, i, nchosen, c, cmax
        pickind = 0
        if( np < 1 ) return
        if( .not. pickers(1)%exists ) return
        ! every picker's picks, picker after picker
        allocate(xs(0), ys(0), owner(0), scores(0))
        do ipick = 1,np
            if( .not. pickers(ipick)%exists ) cycle
            if( pickers(ipick)%nx_fine /= pickers(1)%nx_fine .or. pickers(ipick)%ny_fine /= pickers(1)%ny_fine )then
                THROW_HARD('Incompatible fine grids in multiref_merge')
            endif
            xs     = [xs, pickers(ipick)%picks(:,1)]
            ys     = [ys, pickers(ipick)%picks(:,2)]
            owner  = [owner, spread(ipick, 1, size(pickers(ipick)%pick_scores))]
            scores = [scores, pickers(ipick)%pick_scores]
        enddo
        pos = reshape([xs, ys], [size(owner), 2])
        ! one a position: the best score, the first picker's of equal ones
        call group_positions(pos, order, start)
        nchosen = size(start) - 1
        allocate(chosen(nchosen))
        do i = 1,nchosen
            shared    = order(start(i):start(i+1)-1)
            chosen(i) = minval(shared, mask=scores(shared) == maxval(scores(shared)))
        enddo
        pickers(1)%picks       = pos(chosen,:)
        pickers(1)%pick_scores = scores(chosen)
        owner = owner(chosen)
        if( nchosen == 0 ) return
        ! apart by the first picker's separation
        allocate(keep(nchosen))
        call local_maxima(pickers(1)%picks, pickers(1)%pick_scores, pickers(1)%dist_thres_fine, keep)
        write(logfhandle,'(a,1x,I5)') '# positions before distance filtering: ', nchosen
        write(logfhandle,'(a,1x,I5)') '# positions after  distance filtering: ', count(keep)
        call pickers(1)%keep_picks(keep)
        owner = pack(owner, keep)
        if( size(owner) == 0 ) return
        ! vote for reference
        cmax = -1
        do ipick = 1,np
            c = count(owner == ipick)
            if( c > cmax )then
                cmax    = c
                pickind = ipick
            endif
        enddo
    end subroutine multiref_merge

    ! PRIVATE UTILITY

    ! the distinct positions of pos (pixels, base 0, (entries, 2)) by row, then column: the entries at the i-th are
    ! order(start(i):start(i+1)-1), in no order of their own
    subroutine group_positions( pos, order, start )
        integer,              intent(in)  :: pos(:,:)
        integer, allocatable, intent(out) :: order(:), start(:)
        integer, allocatable :: keys(:)
        integer :: n, i
        n     = size(pos,1)
        keys  = pos(:,2) * (maxval(pos(:,1)) + 1) + pos(:,1)
        order = [(i, i = 1,n)]
        if( n > 1 ) call hpsort(keys, order)
        start = [pack([(i, i = 1,n)], [(i == 1 .or. keys(max(1,i-1)) /= keys(i), i = 1,n)]), n + 1]
    end subroutine group_positions

end module simple_pickref
